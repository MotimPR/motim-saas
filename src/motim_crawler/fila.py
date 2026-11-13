"""Gate de ENTRADA NA FILA de abordagem.

Há dois gates separados:
- entrar no BANCO (descoberta.py): só a âncora de ex-aluno descarta (escola e
  curso no trecho, perfil de verdade, sem lápide). Cargo, setor e escritório
  viram rótulo (marcas e funções) e a pessoa entra.
- entrar na FILA de abordagem: ``elegivel_para_abordar(pessoa, lista)``, a
  única função que decide, usada por tudo (fila, status, relatórios). Alargar
  o banco não alarga a fila, porque a fila só aceita quem passa aqui.

Ordem fixa de avaliação, gravando o motivo decisivo e todos os que dispararam:
exclusões e pedido de saída, vetos permanentes, cargo e setor, transitórios e,
por último, a janela de reabordagem.

Confirmado é o fim da linha no banco local (decisão de 13/11/2026): daí em
diante o relacionamento mora no HubSpot. ``status_a_gravar`` é a regra que
toda etapa do crawler usa para decidir o que gravar a partir da elegibilidade;
de confirmado, só a reconfirmação de cargo tira (para pausado ou a_confirmar).
"""

from __future__ import annotations

import json
import sqlite3
from dataclasses import dataclass, field
from datetime import datetime, timedelta

from motim_crawler.evidencia import Forca
from motim_crawler.motivos import CATEGORIA, CATEGORIAS_FORA_DO_BANCO, STATUS_POR_CATEGORIA, Motivo, Status
from motim_crawler.papel import Papel
from motim_crawler.relogio import Relogio, ler_iso

# Provisório até a F0, como todo número do GTM.
DIAS_VALIDADE_CARGO = 60

# Janela de reabordagem, decisão 13/11/2026. Quem foi abordado, em qualquer
# lista, há 180 dias ou menos não volta à fila. Como na validade do cargo, o
# último dia ainda conta: no dia 180 a pessoa está dentro; no 181, fora.
JANELA_REABORDAGEM_DIAS = 180

# Ordem das exclusões: pedido de saída antes de tudo.
ORDEM_EXCLUSOES: tuple[Motivo, ...] = (
    Motivo.PEDIU_NAO_ABORDAR,
    Motivo.ELIMINACAO_LGPD,
    Motivo.PROXIMO_DEMAIS,
    Motivo.CONTATO_PILOTO,
    Motivo.CLIENTE,
    Motivo.EX_CLIENTE,
    Motivo.NEGOCIACAO_ABERTA,
)


@dataclass(frozen=True)
class Lista:
    codigo: str
    papeis_aceitos: frozenset[Papel] = frozenset({Papel.DECISOR, Papel.PONTE})


LISTA_DIREITO_USP = Lista("direito_usp")


@dataclass(frozen=True)
class PessoaParaFila:
    status_lista: Status
    papel: Papel | None = None
    # Categorias do pré-filtro marcadas no cargo ATUAL (sem "ex-").
    marcas_atuais: frozenset[str] = frozenset()
    funcoes: frozenset[str] = frozenset()
    forca_escola: Forca | None = None
    unidade: str | None = None
    evidencia_contraria: bool = False
    exclusoes: frozenset[Motivo] = frozenset()
    obituario: bool = False
    ja_confirmada: bool = False
    cargo_conferido_em: datetime | None = None
    # Datas de abordagem em qualquer lista. None é abordado sem data conhecida
    # (está no HubSpot, mas a data não veio), que conta como dentro da janela.
    abordagens: tuple[datetime | None, ...] = ()


@dataclass(frozen=True)
class Elegibilidade:
    elegivel: bool
    motivo: Motivo | None
    disparados: tuple[Motivo, ...] = field(default_factory=tuple)
    # Status que o gate gravaria; quem chama decide se grava.
    status_sugerido: Status = Status.QUALIFICADO


def _vetos_de_cargo(pessoa: PessoaParaFila, lista: Lista) -> list[Motivo]:
    vetos: list[Motivo] = []
    rotulos = pessoa.marcas_atuais | pessoa.funcoes
    if "magistratura_mp" in rotulos:
        vetos.append(Motivo.SETOR_PUBLICO)
    if "advocacia" in pessoa.marcas_atuais or "escritorio" in pessoa.funcoes:
        vetos.append(Motivo.ESCRITORIO_ADVOCACIA)
    # Academia só veta quem não tem papel de decisão: o CEO que dá aula fica.
    if "academia" in rotulos and pessoa.papel not in lista.papeis_aceitos:
        vetos.append(Motivo.ACADEMIA)
    if pessoa.papel == Papel.NAO_DECISOR:
        vetos.append(Motivo.ABAIXO_NIVEL_DECISAO)
    return vetos


def abordado_na_janela(abordado_em: datetime | None, agora: datetime) -> bool:
    """Abordagem dentro da janela de reabordagem. Sem data conhecida, conta como dentro."""
    if abordado_em is None:
        return True
    return agora - abordado_em <= timedelta(days=JANELA_REABORDAGEM_DIAS)


def elegivel_para_abordar(pessoa: PessoaParaFila, lista: Lista, *, relogio: Relogio) -> Elegibilidade:
    disparados: list[Motivo] = [m for m in ORDEM_EXCLUSOES if m in pessoa.exclusoes]

    if pessoa.unidade == "ribeirao_preto":
        disparados.append(Motivo.RIBEIRAO_PRETO_CONFIRMADA)
    if pessoa.evidencia_contraria:
        disparados.append(Motivo.EVIDENCIA_CONTRARIA)
    if pessoa.obituario:
        disparados.append(Motivo.OBITUARIO)

    vetos_cargo = _vetos_de_cargo(pessoa, lista)
    if vetos_cargo and pessoa.ja_confirmada:
        # Quem já foi confirmado e mudou para uma posição que não serve vai
        # para pausado, não para descartado.
        disparados.append(Motivo.POSICAO_NOVA_FORA_DO_PERFIL)
    disparados.extend(vetos_cargo)

    if pessoa.forca_escola is None:
        disparados.append(Motivo.FALTA_CURSO)
    elif pessoa.forca_escola == Forca.FRACA and pessoa.unidade is None:
        disparados.append(Motivo.FALTA_UNIDADE)
    if pessoa.papel in (None, Papel.A_CLASSIFICAR, Papel.INDEFINIDO):
        disparados.append(Motivo.PAPEL_A_CLASSIFICAR)
    agora = relogio()
    if pessoa.cargo_conferido_em is None or agora - pessoa.cargo_conferido_em > timedelta(days=DIAS_VALIDADE_CARGO):
        disparados.append(Motivo.CARGO_DESATUALIZADO)

    # Por último: só decide quando nada mais disparou, e não muda o status.
    if any(abordado_na_janela(quando, agora) for quando in pessoa.abordagens):
        disparados.append(Motivo.JA_ABORDADO)

    if disparados:
        decisivo = disparados[0]
        # Categoria sem status próprio (reabordagem) deixa o status como está.
        status = STATUS_POR_CATEGORIA.get(CATEGORIA[decisivo], pessoa.status_lista)
        return Elegibilidade(False, decisivo, tuple(disparados), status)
    # Passou em tudo: só entra na fila quem já foi confirmado nesta lista.
    return Elegibilidade(pessoa.status_lista == Status.CONFIRMADO, None, (), Status.QUALIFICADO)


def status_a_gravar(atual: Status, elegibilidade: Elegibilidade) -> tuple[Status, Motivo | None] | None:
    """Status e motivo que uma etapa do crawler pode gravar; None quando nada muda.

    Confirmado é o fim da linha: exclusão, veto ou janela de reabordagem
    recusam a fila (a elegibilidade já diz isso), mas não mudam o status. A
    única saída é a reconfirmação de cargo: posição nova fora do perfil vai a
    pausado, cargo desatualizado vai a a_confirmar.
    """
    if atual == Status.CONFIRMADO:
        if Motivo.POSICAO_NOVA_FORA_DO_PERFIL in elegibilidade.disparados:
            return Status.PAUSADO, Motivo.POSICAO_NOVA_FORA_DO_PERFIL
        if Motivo.CARGO_DESATUALIZADO in elegibilidade.disparados:
            return Status.A_CONFIRMAR, Motivo.CARGO_DESATUALIZADO
        return None
    if elegibilidade.motivo is not None and CATEGORIA[elegibilidade.motivo] in CATEGORIAS_FORA_DO_BANCO:
        return None
    novo = (elegibilidade.status_sugerido, elegibilidade.motivo)
    return None if novo == (atual, None) else novo


def carregar_para_fila(conn: sqlite3.Connection, pessoa_id: int, lista: Lista) -> PessoaParaFila:
    linha = conn.execute(
        """
        SELECT p.*, pl.status AS status_lista
          FROM pessoas p
          JOIN pessoa_lista pl ON pl.pessoa_id = p.id
          JOIN listas l ON l.id = pl.lista_id AND l.codigo = ?
         WHERE p.id = ?
        """,
        (lista.codigo, pessoa_id),
    ).fetchone()
    if linha is None:
        raise LookupError(f"pessoa {pessoa_id} fora da lista {lista.codigo}")
    marcas = json.loads(linha["marcas"])
    forcas = [r[0] for r in conn.execute(
        "SELECT forca FROM evidencias WHERE pessoa_id = ? AND prova = 'escola_curso'", (pessoa_id,))]
    forca = Forca.FORTE if "forte" in forcas else Forca.MEDIA if "media" in forcas else Forca.FRACA if forcas else None
    exclusoes = frozenset(Motivo(r[0]) for r in conn.execute(
        """
        SELECT motivo FROM exclusoes WHERE tipo = 'pessoa' AND pessoa_id = ?
        UNION
        SELECT motivo FROM exclusoes WHERE tipo = 'empresa' AND ? IS NOT NULL AND empresa = ?
        """,
        (pessoa_id, linha["empresa"], linha["empresa"]),
    ))
    return PessoaParaFila(
        abordagens=_abordagens(conn, pessoa_id),
        status_lista=Status(linha["status_lista"]),
        papel=Papel(linha["papel"]) if linha["papel"] else None,
        marcas_atuais=frozenset(m["categoria"] for m in marcas if m.get("atual")),
        funcoes=frozenset(json.loads(linha["funcoes"])),
        forca_escola=forca,
        unidade=linha["unidade"],
        evidencia_contraria=bool(linha["evidencia_contraria"]),
        exclusoes=exclusoes,
        obituario=any(m["categoria"] == "obituario" and m.get("atual") for m in marcas),
        ja_confirmada=linha["confirmado_em"] is not None,
        cargo_conferido_em=ler_iso(linha["cargo_conferido_em"]) if linha["cargo_conferido_em"] else None,
    )


def _abordagens(conn: sqlite3.Connection, pessoa_id: int) -> tuple[datetime | None, ...]:
    """Datas de abordagem da pessoa em todas as listas.

    Id do HubSpot que não está em nenhuma linha de abordagem (veio por outra
    via) é abordagem sem data conhecida: a pessoa só entra no HubSpot quando é
    abordada.
    """
    datas: list[datetime | None] = [ler_iso(r[0]) for r in conn.execute(
        "SELECT abordado_em FROM pessoa_lista WHERE pessoa_id = ? AND abordado_em IS NOT NULL", (pessoa_id,))]
    sem_data = conn.execute(
        """
        SELECT count(*) FROM identificadores i
         WHERE i.pessoa_id = ? AND i.tipo = 'hubspot'
           AND NOT EXISTS (SELECT 1 FROM pessoa_lista pl WHERE pl.pessoa_id = i.pessoa_id AND pl.hubspot_id = i.valor)
        """,
        (pessoa_id,),
    ).fetchone()[0]
    datas.extend([None] * sem_data)
    return tuple(datas)


def fila_de_abordagem(conn: sqlite3.Connection, lista: Lista, *, relogio: Relogio) -> list[int]:
    """Ids elegíveis, sempre pela mesma função de elegibilidade."""
    ids = [r[0] for r in conn.execute(
        "SELECT pl.pessoa_id FROM pessoa_lista pl JOIN listas l ON l.id = pl.lista_id "
        "WHERE l.codigo = ? ORDER BY pl.pessoa_id", (lista.codigo,))]
    return [i for i in ids if elegivel_para_abordar(carregar_para_fila(conn, i, lista), lista, relogio=relogio).elegivel]
