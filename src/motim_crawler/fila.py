"""Gate de ENTRADA NA FILA de abordagem.

Há dois gates separados:
- entrar no BANCO (descoberta.py): só a âncora de ex-aluno descarta (escola e
  curso no trecho, perfil de verdade, sem lápide). Cargo, setor e escritório
  viram rótulo (marcas e funções) e a pessoa entra.
- entrar na FILA de abordagem: ``elegivel_para_abordar(pessoa, lista)``, a
  única função que decide, usada por tudo (fila, status, relatórios). Alargar
  o banco não alarga a fila, porque a fila só aceita quem passa aqui.

Ordem fixa de avaliação, gravando o motivo decisivo e todos os que dispararam:
exclusões e pedido de saída, vetos permanentes, cargo e setor, transitórios,
a janela de reabordagem e, por último, a sincronia das exclusões do CRM.

Exclusão ausente bloqueia a abordagem (decisão de 13/11/2026, falha fechado):
sem sincronização das exclusões do HubSpot, ou com a última mais velha que
``HORAS_VALIDADE_EXCLUSOES``, ninguém entra na fila nem na leva. O bloqueio
não muda status: só recusa, como a janela de reabordagem.

Confirmado é o fim da linha no banco local (decisão de 13/11/2026): daí em
diante o relacionamento mora no HubSpot. ``status_a_gravar`` é a regra que
toda etapa do crawler usa para decidir o que gravar a partir da elegibilidade;
de confirmado, só a reconfirmação de cargo tira (para pausado ou a_confirmar).

A leva é montada depois da elegibilidade e da ordem pela nota
(``montar_leva``): por empresa, no máximo um decisor e uma ponte, contando
quem já foi abordado na mesma empresa dentro da janela de reabordagem. Quem
sobra fica para a leva seguinte, sem mudar de status.
"""

from __future__ import annotations

import json
import sqlite3
from collections import Counter
from collections.abc import Iterable, Mapping
from dataclasses import dataclass, field
from datetime import datetime, timedelta
from enum import StrEnum
from types import MappingProxyType

from motim_crawler.evidencia import Forca
from motim_crawler.motivos import CATEGORIA, CATEGORIAS_FORA_DO_BANCO, STATUS_POR_CATEGORIA, Motivo, Status
from motim_crawler.normalizacao import normalizar_empresa
from motim_crawler.papel import Papel
from motim_crawler.relogio import Relogio, ler_iso

# Provisório até a F0, como todo número do GTM.
DIAS_VALIDADE_CARGO = 60

# Janela de reabordagem, decisão 13/11/2026. Quem foi abordado, em qualquer
# lista, há 180 dias ou menos não volta à fila. Como na validade do cargo, o
# último dia ainda conta: no dia 180 a pessoa está dentro; no 181, fora.
JANELA_REABORDAGEM_DIAS = 180

# Teto por empresa em cada leva, decisão 13/11/2026: no máximo 2 pessoas da
# mesma empresa por leva, sendo um decisor e uma ponte. Papel fora daqui tem
# teto zero.
TETO_POR_EMPRESA_NA_LEVA: Mapping[Papel, int] = MappingProxyType({Papel.DECISOR: 1, Papel.PONTE: 1})

# Validade das exclusões sincronizadas do HubSpot, decisão 13/11/2026. Depois
# disso a fila fica bloqueada até a próxima sincronização. Como nas outras
# validades, o limite ainda vale: com exatamente 24 horas, a sincronização
# serve; com um segundo a mais, não. O config/hubspot.toml pode trocar o valor.
HORAS_VALIDADE_EXCLUSOES = 24

FONTE_EXCLUSOES = "hubspot"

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
    # Data da última sincronização das exclusões do CRM que deu certo. None é
    # nunca sincronizado, que bloqueia a fila (falha fechado).
    exclusoes_sincronizadas_em: datetime | None = None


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


def bloqueio_por_exclusoes(sincronizadas_em: datetime | None, agora: datetime,
                           horas_validade: int = HORAS_VALIDADE_EXCLUSOES) -> Motivo | None:
    """Motivo que bloqueia a fila por causa das exclusões do CRM, ou None se estão frescas."""
    if horas_validade <= 0:
        raise ValueError("a validade das exclusões precisa ser positiva")
    if sincronizadas_em is None:
        return Motivo.EXCLUSOES_AUSENTES
    if agora - sincronizadas_em > timedelta(hours=horas_validade):
        return Motivo.EXCLUSOES_DESATUALIZADAS
    return None


def elegivel_para_abordar(pessoa: PessoaParaFila, lista: Lista, *, relogio: Relogio,
                          horas_validade_exclusoes: int = HORAS_VALIDADE_EXCLUSOES) -> Elegibilidade:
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

    # Também por último e também sem mudar o status: sem exclusões frescas,
    # ninguém entra na fila.
    bloqueio = bloqueio_por_exclusoes(pessoa.exclusoes_sincronizadas_em, agora, horas_validade_exclusoes)
    if bloqueio is not None:
        disparados.append(bloqueio)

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
    # Empresa casa pelo texto exato ou pela chave canônica (linhas do HubSpot).
    chave_empresa = normalizar_empresa(linha["empresa"])
    exclusoes = frozenset(Motivo(r[0]) for r in conn.execute(
        """
        SELECT motivo FROM exclusoes WHERE tipo = 'pessoa' AND pessoa_id = ?
        UNION
        SELECT motivo FROM exclusoes
         WHERE tipo = 'empresa'
           AND ((? IS NOT NULL AND empresa = ?) OR (? IS NOT NULL AND empresa_chave = ?))
        """,
        (pessoa_id, linha["empresa"], linha["empresa"], chave_empresa, chave_empresa),
    ))
    return PessoaParaFila(
        exclusoes_sincronizadas_em=ultima_sincronizacao_exclusoes(conn),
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


def ultima_sincronizacao_exclusoes(conn: sqlite3.Connection) -> datetime | None:
    """Data da última sincronização das exclusões do HubSpot que deu certo, ou None."""
    texto = conn.execute("SELECT max(sincronizada_em) FROM sincronizacoes_exclusoes WHERE fonte = ?",
                         (FONTE_EXCLUSOES,)).fetchone()[0]
    return ler_iso(texto) if texto else None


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


def fila_de_abordagem(conn: sqlite3.Connection, lista: Lista, *, relogio: Relogio,
                      horas_validade_exclusoes: int = HORAS_VALIDADE_EXCLUSOES) -> list[int]:
    """Ids elegíveis, sempre pela mesma função de elegibilidade."""
    ids = [r[0] for r in conn.execute(
        "SELECT pl.pessoa_id FROM pessoa_lista pl JOIN listas l ON l.id = pl.lista_id "
        "WHERE l.codigo = ? ORDER BY pl.pessoa_id", (lista.codigo,))]
    return [i for i in ids if elegivel_para_abordar(
        carregar_para_fila(conn, i, lista), lista, relogio=relogio,
        horas_validade_exclusoes=horas_validade_exclusoes).elegivel]


class ForaDaLeva(StrEnum):
    """Por que um elegível ficou fora desta leva. Não é motivo de status: a pessoa espera a próxima."""

    # Empresa atual é campo obrigatório para entrar na fila.
    SEM_EMPRESA = "sem_empresa"
    # A empresa já tem, nesta leva ou abordado na janela, alguém do mesmo papel.
    TETO_EMPRESA = "teto_empresa"
    # As exclusões do CRM não estão frescas: a leva inteira fica bloqueada.
    SEM_EXCLUSOES = "sem_exclusoes"


@dataclass(frozen=True)
class CandidatoLeva:
    pessoa_id: int
    empresa: str | None
    papel: Papel | None
    nota: int | None


@dataclass(frozen=True)
class AbordadoRecente:
    """Alguém abordado dentro da janela, que ocupa a vaga do seu papel na empresa."""

    empresa: str | None
    papel: Papel | None


@dataclass(frozen=True)
class Leva:
    entram: tuple[int, ...]
    ficam: tuple[tuple[int, ForaDaLeva], ...] = ()
    # Por que a leva inteira ficou bloqueada (exclusões do CRM), ou None.
    bloqueio: Motivo | None = None


def montar_leva(candidatos: Iterable[CandidatoLeva], abordados_recentes: Iterable[AbordadoRecente] = (), *,
                exclusoes_sincronizadas_em: datetime | None, agora: datetime,
                horas_validade_exclusoes: int = HORAS_VALIDADE_EXCLUSOES) -> Leva:
    """Aplica o teto por empresa aos elegíveis, do maior para o menor nota.

    A empresa conta pela chave canônica (``normalizar_empresa``). Nota
    desconhecida vai para o fim; empate desempata pelo id, para a leva ser
    sempre a mesma com os mesmos dados.

    Sem exclusões frescas do CRM, ninguém entra: todos ficam com
    ``SEM_EXCLUSOES`` e a leva leva o motivo do bloqueio.
    """
    candidatos = list(candidatos)
    bloqueio = bloqueio_por_exclusoes(exclusoes_sincronizadas_em, agora, horas_validade_exclusoes)
    if bloqueio is not None:
        ordem = sorted(candidatos, key=lambda c: c.pessoa_id)
        return Leva((), tuple((c.pessoa_id, ForaDaLeva.SEM_EXCLUSOES) for c in ordem), bloqueio)
    ocupadas: Counter[tuple[str, Papel]] = Counter()
    for abordado in abordados_recentes:
        chave = normalizar_empresa(abordado.empresa)
        if chave is not None and abordado.papel is not None:
            ocupadas[(chave, abordado.papel)] += 1
    entram: list[int] = []
    ficam: list[tuple[int, ForaDaLeva]] = []
    for c in sorted(candidatos, key=lambda c: (c.nota is None, -(c.nota or 0), c.pessoa_id)):
        chave = normalizar_empresa(c.empresa)
        if chave is None:
            ficam.append((c.pessoa_id, ForaDaLeva.SEM_EMPRESA))
            continue
        teto = TETO_POR_EMPRESA_NA_LEVA.get(c.papel, 0) if c.papel is not None else 0
        if ocupadas[(chave, c.papel)] >= teto:
            ficam.append((c.pessoa_id, ForaDaLeva.TETO_EMPRESA))
            continue
        ocupadas[(chave, c.papel)] += 1
        entram.append(c.pessoa_id)
    return Leva(tuple(entram), tuple(ficam))


def _abordados_recentes(conn: sqlite3.Connection, agora: datetime) -> list[AbordadoRecente]:
    """Quem foi abordado, em qualquer lista, dentro da janela. Uma entrada por pessoa.

    Id do HubSpot sem linha de abordagem conta como abordado sem data, dentro
    da janela, como em ``_abordagens``.
    """
    linhas = conn.execute(
        """
        SELECT p.id, p.empresa, p.papel, pl.abordado_em
          FROM pessoa_lista pl JOIN pessoas p ON p.id = pl.pessoa_id
         WHERE pl.abordado_em IS NOT NULL
        UNION ALL
        SELECT p.id, p.empresa, p.papel, NULL
          FROM identificadores i JOIN pessoas p ON p.id = i.pessoa_id
         WHERE i.tipo = 'hubspot'
           AND NOT EXISTS (SELECT 1 FROM pessoa_lista pl WHERE pl.pessoa_id = i.pessoa_id AND pl.hubspot_id = i.valor)
        """
    ).fetchall()
    recentes: dict[int, AbordadoRecente] = {}
    for linha in linhas:
        quando = ler_iso(linha["abordado_em"]) if linha["abordado_em"] else None
        if abordado_na_janela(quando, agora):
            papel = Papel(linha["papel"]) if linha["papel"] else None
            recentes[linha["id"]] = AbordadoRecente(linha["empresa"], papel)
    return list(recentes.values())


def montar_leva_do_banco(conn: sqlite3.Connection, lista: Lista, *, relogio: Relogio,
                         horas_validade_exclusoes: int = HORAS_VALIDADE_EXCLUSOES) -> Leva:
    """A leva de abordagem: elegíveis, pela nota, com o teto por empresa."""
    ids = fila_de_abordagem(conn, lista, relogio=relogio, horas_validade_exclusoes=horas_validade_exclusoes)
    candidatos = []
    for pessoa_id in ids:
        linha = conn.execute("SELECT empresa, papel, nota FROM pessoas WHERE id = ?", (pessoa_id,)).fetchone()
        papel = Papel(linha["papel"]) if linha["papel"] else None
        candidatos.append(CandidatoLeva(pessoa_id, linha["empresa"], papel, linha["nota"]))
    agora = relogio()
    return montar_leva(candidatos, _abordados_recentes(conn, agora),
                       exclusoes_sincronizadas_em=ultima_sincronizacao_exclusoes(conn), agora=agora,
                       horas_validade_exclusoes=horas_validade_exclusoes)
