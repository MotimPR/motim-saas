"""Sincronização das exclusões do HubSpot (decisões de 13/11/2026).

O crawler lê do HubSpot quem não abordar: clientes, ex-clientes e quem está
em negociação aberta. Os critérios moram no ``config/hubspot.toml``:

- cliente: empresa com ``lifecyclestage`` num dos estágios de cliente ou com
  uma das propriedades de cliente verdadeira;
- ex-cliente: empresa com uma das propriedades de ex-cliente preenchida;
- negociação aberta: negócio em estágio fora da lista de estágios fechados.
  A exclusão vai para as empresas associadas e para as pessoas do banco local
  cujo contato está associado ao negócio.

Tudo ou nada: a carga inteira é lida antes de qualquer gravação, e a troca do
conjunto anterior acontece numa transação só, junto com a linha da
sincronização. Falha de página, associação incompleta ou carga abaixo do piso
de sanidade levantam erro e não gravam nada; a fila continua presa à
sincronização anterior, que envelhece até bloquear.
"""

from __future__ import annotations

import logging
import sqlite3
from collections.abc import Mapping
from dataclasses import dataclass
from datetime import datetime
from typing import Any

from motim_crawler.fila import FONTE_EXCLUSOES
from motim_crawler.hubspot.cliente import ClienteHubSpot, ErroRespostaInvalida
from motim_crawler.hubspot.config import ConfigExclusoes
from motim_crawler.motivos import Motivo
from motim_crawler.normalizacao import normalizar_empresa
from motim_crawler.relogio import Relogio, iso

log = logging.getLogger("motim_crawler.hubspot")

# Motivos que esta sincronização produz e, portanto, substitui a cada carga.
# Exclusão de outro motivo com fonte hubspot (pedido de saída lançado à mão)
# não é apagada.
MOTIVOS_SINCRONIZADOS: tuple[Motivo, ...] = (Motivo.CLIENTE, Motivo.EX_CLIENTE, Motivo.NEGOCIACAO_ABERTA)

TIPO_EMPRESA = "empresa"
TIPO_PESSOA = "pessoa"


class ErroSincronizacao(RuntimeError):
    """A carga veio, mas não pode valer como completa (piso, associação desconhecida)."""


@dataclass(frozen=True)
class ExclusaoHubSpot:
    tipo: str
    motivo: Motivo
    # Id do objeto do HubSpot que gerou a linha: a empresa ou o negócio.
    hubspot_id: str
    empresa: str | None = None
    empresa_chave: str | None = None
    pessoa_id: int | None = None


@dataclass(frozen=True)
class CargaExclusoes:
    exclusoes: tuple[ExclusaoHubSpot, ...]
    empresas_lidas: int
    negocios_lidos: int
    clientes: int
    ex_clientes: int
    negocios_abertos: int
    # Empresa excluída sem nome utilizável: não casa com ninguém do banco.
    excluidas_sem_nome: int
    # Negócio aberto sem empresa nem contato associado.
    abertos_sem_associacao: int
    # Contato de negócio aberto que não está no banco local (não há quem excluir).
    contatos_fora_do_banco: int
    chamadas: int

    def por_motivo(self) -> dict[Motivo, int]:
        return {m: sum(1 for e in self.exclusoes if e.motivo == m) for m in MOTIVOS_SINCRONIZADOS}

    def linhas_de_resumo(self) -> list[str]:
        """Só números agregados: nenhum nome de empresa nem de pessoa."""
        por = self.por_motivo()
        return [
            f"empresas lidas: {self.empresas_lidas}; negócios lidos: {self.negocios_lidos}; chamadas: {self.chamadas}",
            f"clientes: {self.clientes}; ex-clientes: {self.ex_clientes}; negócios abertos: {self.negocios_abertos}",
            "exclusões: " + "; ".join(f"{m.value}={n}" for m, n in por.items()) + f" (total {len(self.exclusoes)})",
            f"empresas excluídas sem nome (não casam com ninguém): {self.excluidas_sem_nome}",
            f"negócios abertos sem empresa nem contato: {self.abertos_sem_associacao}",
            f"contatos de negócio aberto fora do banco local: {self.contatos_fora_do_banco}",
        ]


def _texto(propriedades: Mapping[str, Any], nome: str) -> str:
    valor = propriedades.get(nome)
    return valor.strip() if isinstance(valor, str) else ""


def _associados(objeto: Mapping[str, Any], tipo: str, rotulo: str) -> list[str]:
    """Ids associados vindos na listagem. Associação paginada (incompleta) é erro."""
    associacoes = objeto.get("associations")
    if associacoes is None:
        return []
    if not isinstance(associacoes, dict):
        raise ErroRespostaInvalida(f"{rotulo}: associations fora do formato")
    bloco = associacoes.get(tipo)
    if bloco is None:
        return []
    if not isinstance(bloco, dict) or not isinstance(bloco.get("results"), list):
        raise ErroRespostaInvalida(f"{rotulo}: associations.{tipo} fora do formato")
    paginacao = bloco.get("paging")
    if isinstance(paginacao, dict) and paginacao.get("next"):
        raise ErroRespostaInvalida(f"{rotulo}: associations.{tipo} paginada; a lista viria incompleta")
    ids: list[str] = []
    for item in bloco["results"]:
        valor = item.get("id") if isinstance(item, dict) else None
        if isinstance(valor, int) and not isinstance(valor, bool):
            valor = str(valor)
        if not isinstance(valor, str) or not valor.strip():
            raise ErroRespostaInvalida(f"{rotulo}: associação sem id")
        if valor not in ids:
            ids.append(valor.strip())
    return ids


def _eh_cliente(propriedades: Mapping[str, Any], config: ConfigExclusoes) -> bool:
    if _texto(propriedades, "lifecyclestage").lower() in config.estagios_cliente:
        return True
    return any(_texto(propriedades, p).lower() == "true" for p in config.propriedades_cliente)


def _eh_ex_cliente(propriedades: Mapping[str, Any], config: ConfigExclusoes) -> bool:
    return any(_texto(propriedades, p) for p in config.propriedades_ex_cliente)


def carregar_exclusoes(cliente: ClienteHubSpot, config: ConfigExclusoes,
                       contatos_locais: Mapping[str, int]) -> CargaExclusoes:
    """Lê empresas e negócios (só leitura) e monta o conjunto de exclusões, sem gravar.

    ``contatos_locais`` liga o id de contato do HubSpot à pessoa do banco.
    """
    propriedades_empresa = ["name", "lifecyclestage", *config.propriedades_cliente, *config.propriedades_ex_cliente]
    empresas = cliente.listar_todos("companies", list(dict.fromkeys(propriedades_empresa)))
    if len(empresas) < config.piso_empresas:
        raise ErroSincronizacao(f"carga com {len(empresas)} empresas, abaixo do piso de {config.piso_empresas}; "
                                "nada foi gravado")
    negocios = cliente.listar_todos("deals", ["dealstage", "pipeline"], associacoes=["companies", "contacts"])

    nomes: dict[str, str] = {}
    exclusoes: list[ExclusaoHubSpot] = []
    clientes = ex_clientes = sem_nome = 0
    ja_contadas_sem_nome: set[str] = set()

    def excluir_empresa(empresa_id: str, motivo: Motivo, origem_id: str) -> None:
        nonlocal sem_nome
        nome = nomes.get(empresa_id, "")
        chave = normalizar_empresa(nome)
        if chave is None:
            if empresa_id not in ja_contadas_sem_nome:
                ja_contadas_sem_nome.add(empresa_id)
                sem_nome += 1
            return
        exclusoes.append(ExclusaoHubSpot(TIPO_EMPRESA, motivo, origem_id, empresa=nome, empresa_chave=chave))

    for empresa in empresas:
        nomes[empresa["id"]] = _texto(empresa["properties"], "name")
    for empresa in empresas:
        propriedades = empresa["properties"]
        if _eh_cliente(propriedades, config):
            clientes += 1
            excluir_empresa(empresa["id"], Motivo.CLIENTE, empresa["id"])
        if _eh_ex_cliente(propriedades, config):
            ex_clientes += 1
            excluir_empresa(empresa["id"], Motivo.EX_CLIENTE, empresa["id"])

    abertos = sem_associacao = fora_do_banco = 0
    for negocio in negocios:
        estagio = _texto(negocio["properties"], "dealstage")
        # Estágio vazio conta como aberto: na dúvida, exclui.
        if estagio in config.estagios_fechados:
            continue
        abertos += 1
        rotulo = "GET /crm/v3/objects/deals"
        empresas_do_negocio = _associados(negocio, "companies", rotulo)
        contatos_do_negocio = _associados(negocio, "contacts", rotulo)
        if not empresas_do_negocio and not contatos_do_negocio:
            sem_associacao += 1
        for empresa_id in empresas_do_negocio:
            if empresa_id not in nomes:
                raise ErroSincronizacao("negócio aberto associado a uma empresa que não veio na listagem; "
                                        "a carga não vale como completa")
            excluir_empresa(empresa_id, Motivo.NEGOCIACAO_ABERTA, negocio["id"])
        for contato_id in contatos_do_negocio:
            pessoa_id = contatos_locais.get(contato_id)
            if pessoa_id is None:
                fora_do_banco += 1
                continue
            exclusoes.append(ExclusaoHubSpot(TIPO_PESSOA, Motivo.NEGOCIACAO_ABERTA, negocio["id"],
                                             pessoa_id=pessoa_id))

    unicas = tuple(dict.fromkeys(exclusoes))
    carga = CargaExclusoes(unicas, len(empresas), len(negocios), clientes, ex_clientes, abertos, sem_nome,
                           sem_associacao, fora_do_banco, cliente.chamadas)
    log.info("exclusões do HubSpot lidas: %d empresas, %d negócios, %d exclusões",
             carga.empresas_lidas, carga.negocios_lidos, len(carga.exclusoes))
    return carga


def contatos_locais(conn: sqlite3.Connection) -> dict[str, int]:
    """Id de contato do HubSpot para a pessoa do banco (tabela identificadores)."""
    return {r[0]: r[1] for r in conn.execute("SELECT valor, pessoa_id FROM identificadores WHERE tipo = 'hubspot'")}


def gravar_exclusoes(conn: sqlite3.Connection, carga: CargaExclusoes, quando: datetime) -> None:
    """Troca o conjunto anterior pelo novo e grava a sincronização, numa transação só."""
    agora = iso(quando)
    motivos = [m.value for m in MOTIVOS_SINCRONIZADOS]
    marcadores = ", ".join("?" for _ in motivos)
    conn.execute("BEGIN IMMEDIATE")
    try:
        conn.execute(f"DELETE FROM exclusoes WHERE fonte = ? AND motivo IN ({marcadores})",
                     (FONTE_EXCLUSOES, *motivos))
        conn.executemany(
            "INSERT INTO exclusoes (tipo, pessoa_id, empresa, empresa_chave, hubspot_id, motivo, fonte, "
            "sincronizada_em, criada_em) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
            [(e.tipo, e.pessoa_id, e.empresa, e.empresa_chave, e.hubspot_id, e.motivo.value, FONTE_EXCLUSOES,
              agora, agora) for e in carga.exclusoes],
        )
        conn.execute(
            "INSERT INTO sincronizacoes_exclusoes (fonte, sincronizada_em, empresas_lidas, negocios_lidos, "
            "exclusoes_gravadas, chamadas) VALUES (?, ?, ?, ?, ?, ?)",
            (FONTE_EXCLUSOES, agora, carga.empresas_lidas, carga.negocios_lidos, len(carga.exclusoes),
             carga.chamadas),
        )
        conn.execute("COMMIT")
    except BaseException:
        if conn.in_transaction:
            conn.execute("ROLLBACK")
        raise


def sincronizar_exclusoes(conn: sqlite3.Connection, cliente: ClienteHubSpot, config: ConfigExclusoes, *,
                          relogio: Relogio, gravar: bool) -> CargaExclusoes:
    """Lê a carga inteira e, com ``gravar``, troca o conjunto. Sem ``gravar``, só lê.

    A data gravada é a do início da leitura, a mais conservadora: o que mudou
    no HubSpot durante a carga conta como não visto.
    """
    inicio = relogio()
    carga = carregar_exclusoes(cliente, config, contatos_locais(conn))
    if gravar:
        gravar_exclusoes(conn, carga, inicio)
    return carga
