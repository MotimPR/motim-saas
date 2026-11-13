"""Gate de ENTRADA NA FILA de abordagem.

Há dois gates separados:
- entrar no BANCO (descoberta.py): só a âncora de ex-aluno descarta (escola e
  curso no trecho, perfil de verdade, sem lápide). Cargo, setor e escritório
  viram rótulo (marcas e funções) e a pessoa entra.
- entrar na FILA de abordagem: ``elegivel_para_abordar(pessoa, lista)``, a
  única função que decide, usada por tudo (fila, status, relatórios). Alargar
  o banco não alarga a fila, porque a fila só aceita quem passa aqui.

Ordem fixa de avaliação, gravando o motivo decisivo e todos os que dispararam:
exclusões e pedido de saída, vetos permanentes, cargo e setor, transitórios.
"""

from __future__ import annotations

import json
import sqlite3
from dataclasses import dataclass, field
from datetime import datetime, timedelta

from motim_crawler.evidencia import Forca
from motim_crawler.motivos import CATEGORIA, STATUS_POR_CATEGORIA, Motivo, Status
from motim_crawler.papel import Papel
from motim_crawler.relogio import Relogio, ler_iso

# Provisório até a F0, como todo número do GTM.
DIAS_VALIDADE_CARGO = 60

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

    if disparados:
        decisivo = disparados[0]
        return Elegibilidade(False, decisivo, tuple(disparados), STATUS_POR_CATEGORIA[CATEGORIA[decisivo]])
    # Passou em tudo: só entra na fila quem já foi confirmado nesta lista.
    return Elegibilidade(pessoa.status_lista == Status.CONFIRMADO, None, (), Status.QUALIFICADO)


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


def fila_de_abordagem(conn: sqlite3.Connection, lista: Lista, *, relogio: Relogio) -> list[int]:
    """Ids elegíveis, sempre pela mesma função de elegibilidade."""
    ids = [r[0] for r in conn.execute(
        "SELECT pl.pessoa_id FROM pessoa_lista pl JOIN listas l ON l.id = pl.lista_id "
        "WHERE l.codigo = ? ORDER BY pl.pessoa_id", (lista.codigo,))]
    return [i for i in ids if elegivel_para_abordar(carregar_para_fila(conn, i, lista), lista, relogio=relogio).elegivel]
