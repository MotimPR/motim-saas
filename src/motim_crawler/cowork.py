"""Conferência perfil a perfil pelo Cowork, na conta do LinkedIn do Gaba.

Decisões de 13 e 14/11/2026: quem confere os perfis é o Cowork, na conta do
Gaba, com o Gaba revisando cada linha. É uma etapa supervisionada, FORA do
código do crawler. Nenhum código daqui abre o LinkedIn: o crawler só gera a
lista do dia (um CSV em ``data/cowork/``) e importa o resultado preenchido.

O fluxo diário:
1. ``cowork gerar --data AAAA-MM-DD --apply`` grava a lista do dia na tabela
   ``conferencias`` e escreve o CSV;
2. o Cowork abre cada perfil na conta do Gaba e preenche as colunas de
   resultado, e o Gaba revisa;
3. ``cowork importar --arquivo <csv> --apply`` grava o resultado, tudo ou nada.

A lista tem no máximo ``CAPACIDADE_DIARIA.total`` perfis, sempre nesta ordem:
primeiro as reconfirmações de cargo de quem vai receber mensagem (até
``CAPACIDADE_DIARIA.reconfirmacoes``), depois as confirmações novas. Sem
reconfirmação pendente, as vagas vão para os novos. A sobra dos novos não
vai para as reconfirmações: a leva leva no máximo uma pessoa por
reconfirmação do dia. A divisão, a ordem (Brasil primeiro, depois a nota) e o
teto de 2 pessoas da mesma empresa no dia moram em ``fila``
(``montar_lista_do_dia``), a mesma regra da leva.

Regras da importação:
- confirmação válida (Direito, Largo, graduação) grava evidência do Cowork,
  com força forte, e leva a pessoa a ``confirmado`` por transição registrada,
  só se os campos mínimos fecharem (curso e unidade confirmados, cargo e
  empresa atuais);
- Ribeirão Preto, fora da USP, só pós ou outro curso descartam, sempre com o
  motivo próprio; sem motivo, nada é descartado (a linha é erro). Só pós
  deixa a lápide das chaves da pessoa (decisão 26), pelo mesmo caminho do
  enriquecimento (``banco.gravar_lapides_da_pessoa``), na mesma transação;
- confirmação inconclusiva (inconclusivo ou perfil que não abriu) de quem
  estava em análise ou qualificado leva a ``a_confirmar`` com
  ``conferencia_inconclusiva``: inconclusivo nunca descarta;
- reconfirmação com o cargo igual atualiza a data da última conferência; com o
  cargo mudado, reabre o gate (``a_confirmar``) ou pausa, pela regra que já
  existe em ``fila.status_a_gravar``;
- pausado volta à lista como reconfirmação depois do prazo
  (``fila.pausado_volta_a_reconfirmar``: motivo, quem pausou e
  ``DIAS_PARA_REVER_PAUSADO``), atrás das reconfirmações de quem vai receber
  mensagem. Na importação, a mesma ``status_a_gravar`` decide: cargo igual e
  ainda fora do perfil segue pausado (e o prazo recomeça), cargo que serve
  volta a confirmado, cargo mudado reabre o gate ou pausa de novo;
- inconclusivo ou perfil que não abriu somam tentativa, não mudam data,
  nunca descartam, e tiram a pessoa da lista diária até chegar evidência
  nova de outra fonte.
"""

from __future__ import annotations

import csv
import io
import json
from collections import Counter
from collections.abc import Iterable, Sequence
from dataclasses import dataclass, field, replace
from datetime import date, datetime, timedelta
from enum import StrEnum
from pathlib import Path
from urllib.parse import quote

from motim_crawler import VERSAO_REGRAS
from motim_crawler.banco import Conexao, Linha, gravar_lapides_da_pessoa, mesclar_na_rodada, transacao
from motim_crawler.chave import TIPO_CHAVE_FORTE
from motim_crawler.etapas import nota_a_partir_do_banco
from motim_crawler.fila import (
    CAPACIDADE_DIARIA,
    MOTIVO_VALOR_RECONFIRMACAO,
    CandidatoLeva,
    CapacidadeDiaria,
    Lista,
    Selecao,
    _abordados_recentes,
    candidato_do_banco,
    carregar_para_fila,
    chave_de_ordem,
    elegivel_para_abordar,
    montar_leva,
    montar_lista_do_dia,
    mudar_status_na_lista,
    pausado_volta_a_reconfirmar,
    status_a_gravar,
)
from motim_crawler.empresas import reconciliar_vinculos
from motim_crawler.higiene import higienizar
from motim_crawler.motivos import CATEGORIA, Categoria, Motivo, Status
from motim_crawler.normalizacao import normalizar_chave, normalizar_empresa, normalizar_regra
from motim_crawler.papel import classificar_papel
from motim_crawler.prefiltro import marcar
from motim_crawler.relogio import Relogio, agora_iso, ler_iso
from motim_crawler.rodada import Contadores, Contexto, Plano, StatusRodada
from motim_crawler.titulo import TituloLinkedIn


# A capacidade diária (CAPACIDADE_DIARIA, CapacidadeDiaria), a Selecao e a
# divisão do dia moram em fila.py, uma regra só para a leva e a lista do dia;
# o import acima as deixa disponíveis daqui para quem já as usava.
_REEXPORTADAS = (CAPACIDADE_DIARIA, CapacidadeDiaria, Selecao)

FONTE_COWORK = "cowork"
ETAPA_CONFIRMACAO = "confirmacao"
PASTA_COWORK = "cowork"
# Cargo e empresa vão no arquivo só para comparação: nada de trecho longo.
TAMANHO_MAXIMO_CAMPO = 120
# Tolerância de fuso: as datas do banco são UTC e o Gaba trabalha em Brasília.
TOLERANCIA_DATA = timedelta(days=1)


class Tipo(StrEnum):
    RECONFIRMAR = "reconfirmar"
    CONFIRMAR = "confirmar"


class Estado(StrEnum):
    PENDENTE = "pendente"
    CONFERIDA = "conferida"
    INCONCLUSIVA = "inconclusiva"
    NAO_ABERTA = "nao_aberta"


class Resultado(StrEnum):
    CONFERE = "confere"
    NAO_CONFERE = "nao_confere"
    INCONCLUSIVO = "inconclusivo"
    NAO_ABRIU = "nao_abriu"


class Curso(StrEnum):
    DIREITO = "Direito"
    OUTRO = "outro"


class Unidade(StrEnum):
    LARGO = "Largo"
    RIBEIRAO_PRETO = "Ribeirão Preto"
    OUTRA_USP = "outra USP"
    NAO_USP = "não USP"


class Nivel(StrEnum):
    GRADUACAO = "graduação"
    POS = "pós"


# Rótulo aceito no arquivo para cada resultado (o valor do enum é o do banco).
ROTULO_RESULTADO: dict[Resultado, str] = {
    Resultado.CONFERE: "confere",
    Resultado.NAO_CONFERE: "não confere",
    Resultado.INCONCLUSIVO: "inconclusivo",
    Resultado.NAO_ABRIU: "perfil não abriu",
}

ESTADO_POR_RESULTADO: dict[Resultado, Estado] = {
    Resultado.CONFERE: Estado.CONFERIDA,
    Resultado.NAO_CONFERE: Estado.CONFERIDA,
    Resultado.INCONCLUSIVO: Estado.INCONCLUSIVA,
    Resultado.NAO_ABRIU: Estado.NAO_ABERTA,
}

# O que o Cowork confere em cada tipo, na ordem da coluna "conferir".
CONFERIR: dict[Tipo, str] = {
    Tipo.RECONFIRMAR: "cargo; empresa",
    Tipo.CONFIRMAR: "curso; unidade; nível; ano; cargo; empresa",
}

COLUNAS_PREENCHIDAS = ("data", "pessoa_id", "tipo", "url_perfil", "conferir",
                       "cargo_declarado", "empresa_declarada", "declarado_em")
COLUNAS_RESULTADO = ("curso", "unidade", "nivel", "ano", "cargo_atual", "empresa_atual", "resultado")
COLUNAS = COLUNAS_PREENCHIDAS + COLUNAS_RESULTADO

# Status de quem pode ser confirmado: ainda não confirmado e fora dos status
# finais (descartado, pausado, estacionado).
STATUS_A_CONFIRMAR = (Status.CANDIDATO, Status.EM_ANALISE, Status.QUALIFICADO, Status.A_CONFIRMAR)
# Categorias de veto que a conferência não resolve: a pessoa não gasta vaga
# do dia enquanto disparar uma delas.
CATEGORIAS_FORA_DA_CONFIRMACAO = frozenset({
    Categoria.PERMANENTE, Categoria.ANCORA, Categoria.CARGO_ATUAL, Categoria.CRM, Categoria.REABORDAGEM,
    Categoria.EMPRESA,
})
# O pausado volta justamente para conferir o cargo: o cargo fora do recorte
# não o segura. Os outros vetos seguram, como na confirmação.
CATEGORIAS_FORA_DA_VOLTA_DO_PAUSADO = CATEGORIAS_FORA_DA_CONFIRMACAO - {Categoria.CARGO_ATUAL}


# ---------------------------------------------------------------------------
# Geração da lista do dia
# ---------------------------------------------------------------------------

@dataclass(frozen=True)
class LinhaDoDia:
    """Uma linha do arquivo do dia. Só o necessário para conferir e comparar."""

    data: str
    pessoa_id: int
    tipo: Tipo
    url_perfil: str
    cargo_declarado: str
    empresa_declarada: str
    declarado_em: str
    # A lista da conferência. Não vai ao arquivo: o que se confere já está
    # na coluna "conferir", e a importação acha a lista pela conferência.
    lista: str = "direito_usp"

    def como_dict(self) -> dict[str, str]:
        base = {
            "data": self.data,
            "pessoa_id": str(self.pessoa_id),
            "tipo": self.tipo.value,
            "url_perfil": self.url_perfil,
            "conferir": CONFERIR[self.tipo],
            # Texto livre da fonte passa pelo higienizador: e-mail ou telefone
            # que alguém pôs no cargo não vai à planilha (decisão 34).
            "cargo_declarado": higienizar(self.cargo_declarado),
            "empresa_declarada": higienizar(self.empresa_declarada),
            "declarado_em": self.declarado_em,
        }
        base.update({coluna: "" for coluna in COLUNAS_RESULTADO})
        return base


@dataclass(frozen=True)
class ListaDoDia:
    data: str
    lista: str
    linhas: tuple[LinhaDoDia, ...]
    # A lista já existia para esta data (a geração é idempotente).
    existente: bool

    def contar(self, tipo: Tipo) -> int:
        return sum(1 for linha in self.linhas if linha.tipo == tipo)


def url_do_perfil(slug: str) -> str:
    return f"https://www.linkedin.com/in/{quote(slug, safe='-_.~')}/"


def _slug(conn: Conexao, pessoa_id: int) -> str | None:
    linha = conn.execute(
        "SELECT valor FROM identificadores WHERE pessoa_id = ? AND tipo = ? AND ate IS NULL "
        "ORDER BY desde DESC, id DESC LIMIT 1", (pessoa_id, TIPO_CHAVE_FORTE)).fetchone()
    return linha[0] if linha else None


def _id_lista(conn: Conexao, lista: Lista) -> int:
    linha = conn.execute("SELECT id FROM listas WHERE codigo = ?", (lista.codigo,)).fetchone()
    if linha is None:
        raise LookupError(f"lista desconhecida: {lista.codigo}")
    return int(linha[0])


def _fora_ate_evidencia_nova(conn: Conexao, pessoa_id: int, confirmada: bool) -> bool:
    """A última conferência concluída não deu em nada e não chegou evidência nova depois.

    Vale para inconclusivo e perfil que não abriu, e para a confirmação que
    não fechou os campos mínimos (a pessoa segue sem confirmar). Evidência nova
    é a de outra fonte, coletada depois da conferência.
    """
    ultima = conn.execute(
        "SELECT tipo, estado, conferida_em FROM conferencias WHERE pessoa_id = ? AND estado <> ? "
        "ORDER BY conferida_em DESC NULLS LAST, id DESC LIMIT 1", (pessoa_id, Estado.PENDENTE.value)).fetchone()
    if ultima is None:
        return False
    sem_efeito = ultima["estado"] in (Estado.INCONCLUSIVA.value, Estado.NAO_ABERTA.value) or (
        ultima["tipo"] == Tipo.CONFIRMAR.value and not confirmada)
    if not sem_efeito:
        return False
    nova = conn.execute(
        "SELECT 1 FROM evidencias WHERE pessoa_id = ? AND fonte <> ? AND coletada_em > ? LIMIT 1",
        (pessoa_id, FONTE_COWORK, ultima["conferida_em"])).fetchone()
    return nova is None


def _disponivel(conn: Conexao, pessoa_id: int, confirmada: bool) -> bool:
    """Tem perfil para abrir, não está numa lista em aberto e não espera evidência nova."""
    if _slug(conn, pessoa_id) is None:
        return False
    pendente = conn.execute("SELECT 1 FROM conferencias WHERE pessoa_id = ? AND estado = ?",
                            (pessoa_id, Estado.PENDENTE.value)).fetchone()
    if pendente is not None:
        return False
    return not _fora_ate_evidencia_nova(conn, pessoa_id, confirmada)


def candidatos_reconfirmar(conn: Conexao, lista: Lista, *, relogio: Relogio) -> list[CandidatoLeva]:
    """Quem precisa do cargo reconfirmado: primeiro quem vai receber mensagem, depois os pausados de volta.

    Quem vai receber mensagem: já confirmado na lista (ou de volta a
    ``a_confirmar`` por cargo desatualizado), e elegível para a abordagem em
    tudo, menos na validade do cargo, na ordem da leva (nota e teto por
    empresa). A sincronia das exclusões não pesa aqui: a abordagem confere de
    novo. Depois vêm os pausados cujo prazo venceu
    (``candidatos_pausados_de_volta``), na ordem única da fila: eles não vão
    receber mensagem, então só ocupam vaga de reconfirmação que sobrar.
    """
    agora = relogio()
    linhas = conn.execute(
        """
        SELECT p.id
          FROM pessoa_lista pl
          JOIN listas l ON l.id = pl.lista_id AND l.codigo = ?
          JOIN pessoas p ON p.id = pl.pessoa_id
         WHERE p.confirmado_em IS NOT NULL
           AND (pl.status = ? OR (pl.status = ? AND pl.motivo = ?))
         ORDER BY p.id
        """,
        (lista.codigo, Status.CONFIRMADO.value, Status.A_CONFIRMAR.value, Motivo.CARGO_DESATUALIZADO.value),
    ).fetchall()
    candidatos: list[CandidatoLeva] = []
    for linha in linhas:
        if not _disponivel(conn, linha["id"], confirmada=True):
            continue
        pessoa = replace(carregar_para_fila(conn, linha["id"], lista), status_lista=Status.CONFIRMADO,
                         exclusoes_sincronizadas_em=agora)
        elegibilidade = elegivel_para_abordar(pessoa, lista, relogio=relogio)
        if elegibilidade.disparados != (Motivo.CARGO_DESATUALIZADO,):
            continue
        candidatos.append(candidato_do_banco(conn, linha["id"], lista))
    leva = montar_leva(candidatos, _abordados_recentes(conn, agora), exclusoes_sincronizadas_em=agora, agora=agora)
    por_id = {c.pessoa_id: c for c in candidatos}
    return [por_id[i] for i in leva.entram] + candidatos_pausados_de_volta(conn, lista, relogio=relogio)


def _quando(texto: str | None) -> datetime | None:
    return ler_iso(texto) if texto else None


def candidatos_pausados_de_volta(conn: Conexao, lista: Lista, *, relogio: Relogio) -> list[CandidatoLeva]:
    """Pausados que voltam à reconfirmação, na ordem única da fila (``chave_de_ordem``).

    A regra é ``fila.pausado_volta_a_reconfirmar``. A data da pausa é a da
    última transição para pausado (gravada pelo gatilho), ou a última
    atualização da linha se a transição não existir; a reconfirmação conta só
    se concluída (conferida). Ficam de fora, como na confirmação, quem
    dispara um veto que a conferência não resolve, menos o cargo fora do
    recorte, que é o que a reconfirmação vem conferir.
    """
    agora = relogio()
    linhas = conn.execute(
        """
        SELECT pl.pessoa_id, pl.motivo, pl.motivo_valor,
               coalesce((SELECT max(t.em) FROM transicoes_lista t
                          WHERE t.pessoa_id = pl.pessoa_id AND t.lista_id = pl.lista_id
                            AND t.evento = 'status' AND t.para = ?), pl.atualizado_em) AS pausado_em,
               (SELECT max(c.conferida_em) FROM conferencias c
                 WHERE c.pessoa_id = pl.pessoa_id AND c.lista_id = pl.lista_id
                   AND c.tipo = ? AND c.estado = ?) AS reconferido_em
          FROM pessoa_lista pl
          JOIN listas l ON l.id = pl.lista_id AND l.codigo = ?
          JOIN pessoas p ON p.id = pl.pessoa_id
         WHERE pl.status = ? AND p.confirmado_em IS NOT NULL
         ORDER BY pl.pessoa_id
        """,
        (Status.PAUSADO.value, Tipo.RECONFIRMAR.value, Estado.CONFERIDA.value, lista.codigo,
         Status.PAUSADO.value),
    ).fetchall()
    escolhidos: list[CandidatoLeva] = []
    for linha in linhas:
        motivo = Motivo(linha["motivo"]) if linha["motivo"] else None
        if not pausado_volta_a_reconfirmar(motivo, linha["motivo_valor"], _quando(linha["pausado_em"]),
                                           _quando(linha["reconferido_em"]), agora):
            continue
        if not _disponivel(conn, linha["pessoa_id"], confirmada=True):
            continue
        pessoa = replace(carregar_para_fila(conn, linha["pessoa_id"], lista), status_lista=Status.CONFIRMADO,
                         exclusoes_sincronizadas_em=agora)
        elegibilidade = elegivel_para_abordar(pessoa, lista, relogio=relogio)
        if any(CATEGORIA[m] in CATEGORIAS_FORA_DA_VOLTA_DO_PAUSADO for m in elegibilidade.disparados):
            continue
        escolhidos.append(candidato_do_banco(conn, linha["pessoa_id"], lista))
    return sorted(escolhidos, key=chave_de_ordem)


def candidatos_confirmar(conn: Conexao, lista: Lista, *, relogio: Relogio) -> list[CandidatoLeva]:
    """Quem ainda não foi confirmado, na ordem única da fila (Brasil primeiro, depois a nota e o id).

    Fica de fora quem dispara um veto que a conferência não resolve (exclusão,
    veto permanente, cargo fora do recorte, negociação aberta, abordado na
    janela): a vaga do dia é curta.
    """
    linhas = conn.execute(
        f"""
        SELECT p.id
          FROM pessoa_lista pl
          JOIN listas l ON l.id = pl.lista_id AND l.codigo = ?
          JOIN pessoas p ON p.id = pl.pessoa_id
         WHERE p.confirmado_em IS NULL
           AND pl.status IN ({", ".join("?" for _ in STATUS_A_CONFIRMAR)})
         ORDER BY p.id
        """,
        (lista.codigo, *(s.value for s in STATUS_A_CONFIRMAR)),
    ).fetchall()
    escolhidos: list[CandidatoLeva] = []
    for linha in linhas:
        if not _disponivel(conn, linha["id"], confirmada=False):
            continue
        elegibilidade = elegivel_para_abordar(carregar_para_fila(conn, linha["id"], lista), lista, relogio=relogio)
        if any(CATEGORIA[m] in CATEGORIAS_FORA_DA_CONFIRMACAO for m in elegibilidade.disparados):
            continue
        escolhidos.append(candidato_do_banco(conn, linha["id"], lista))
    return sorted(escolhidos, key=chave_de_ordem)


# A divisão do dia é a de fila.py: uma função só, com a ordem e o teto por empresa.
selecionar = montar_lista_do_dia


def _declarado(conn: Conexao, pessoa_id: int) -> tuple[str, str, str]:
    linha = conn.execute("SELECT cargo, empresa, cargo_conferido_em, criado_em FROM pessoas WHERE id = ?",
                         (pessoa_id,)).fetchone()
    quando = linha["cargo_conferido_em"]
    if quando is None:
        quando = conn.execute(
            "SELECT max(coalesce(fato_em, coletada_em)) FROM evidencias WHERE pessoa_id = ? AND prova = 'cargo'",
            (pessoa_id,)).fetchone()[0]
    if quando is None:
        # O cargo veio com a pessoa (título da busca).
        quando = linha["criado_em"]
    return ((linha["cargo"] or "")[:TAMANHO_MAXIMO_CAMPO], (linha["empresa"] or "")[:TAMANHO_MAXIMO_CAMPO],
            quando[:10])


def _linha_do_dia(conn: Conexao, data: str, pessoa_id: int, tipo: Tipo, lista: str = "direito_usp") -> LinhaDoDia:
    slug = _slug(conn, pessoa_id)
    if slug is None:
        raise LookupError(f"pessoa {pessoa_id} sem perfil do LinkedIn")
    cargo, empresa, quando = _declarado(conn, pessoa_id)
    return LinhaDoDia(data, pessoa_id, tipo, url_do_perfil(slug), cargo, empresa, quando, lista)


def lista_existente(conn: Conexao, lista: Lista, data: str) -> ListaDoDia | None:
    linhas = conn.execute(
        "SELECT c.pessoa_id, c.tipo FROM conferencias c JOIN listas l ON l.id = c.lista_id "
        "WHERE l.codigo = ? AND c.data = ? ORDER BY c.ordem", (lista.codigo, data)).fetchall()
    if not linhas:
        return None
    return ListaDoDia(data, lista.codigo, tuple(
        _linha_do_dia(conn, data, r["pessoa_id"], Tipo(r["tipo"]), lista.codigo) for r in linhas), True)


def planejar_lista(conn: Conexao, lista: Lista, data: date, *, relogio: Relogio,
                   capacidade: CapacidadeDiaria = CAPACIDADE_DIARIA) -> ListaDoDia:
    """A lista do dia sem gravar nada: a existente, ou a que seria criada."""
    existente = lista_existente(conn, lista, data.isoformat())
    if existente is not None:
        return existente
    if data < relogio().date() - TOLERANCIA_DATA:
        raise ValueError(f"a data {data.isoformat()} já passou: não se gera lista para trás")
    _id_lista(conn, lista)
    selecao = selecionar(candidatos_reconfirmar(conn, lista, relogio=relogio),
                         candidatos_confirmar(conn, lista, relogio=relogio), capacidade)
    texto = data.isoformat()
    linhas = [_linha_do_dia(conn, texto, i, Tipo.RECONFIRMAR, lista.codigo) for i in selecao.reconfirmar]
    linhas += [_linha_do_dia(conn, texto, i, Tipo.CONFIRMAR, lista.codigo) for i in selecao.confirmar]
    return ListaDoDia(texto, lista.codigo, tuple(linhas), False)


def gravar_lista(conn: Conexao, lista_do_dia: ListaDoDia, *, relogio: Relogio) -> None:
    """Grava as conferências pendentes da lista nova, numa transação só."""
    if lista_do_dia.existente:
        return
    agora = agora_iso(relogio)
    ids_lista = {codigo: _id_lista(conn, Lista(codigo)) for codigo in {linha.lista for linha in lista_do_dia.linhas}}
    with transacao(conn):
        for ordem, linha in enumerate(lista_do_dia.linhas, start=1):
            tentativas = conn.execute("SELECT coalesce(max(tentativas), 0) FROM conferencias WHERE pessoa_id = ?",
                                      (linha.pessoa_id,)).fetchone()[0]
            conn.execute(
                "INSERT INTO conferencias (pessoa_id, lista_id, data, tipo, ordem, tentativas, criada_em) "
                "VALUES (?, ?, ?, ?, ?, ?, ?)",
                (linha.pessoa_id, ids_lista[linha.lista], linha.data, linha.tipo.value, ordem, tentativas, agora))


def csv_da_lista(lista_do_dia: ListaDoDia) -> str:
    """O arquivo do dia. Com BOM, para a planilha do Windows ler os acentos."""
    buffer = io.StringIO()
    escritor = csv.DictWriter(buffer, fieldnames=COLUNAS, lineterminator="\n")
    escritor.writeheader()
    for linha in lista_do_dia.linhas:
        escritor.writerow(linha.como_dict())
    return "﻿" + buffer.getvalue()


# O dia com as duas listas (dia_cowork.planejar_dia) tem o arquivo sem o nome da lista.
DIA_COM_AS_LISTAS = "dia"


def caminho_do_arquivo(banco: Path, lista_do_dia: ListaDoDia) -> Path:
    # Ao lado do banco (data/, fora do git e do vault).
    nome = (f"cowork-{lista_do_dia.data}.csv" if lista_do_dia.lista == DIA_COM_AS_LISTAS
            else f"cowork-{lista_do_dia.lista}-{lista_do_dia.data}.csv")
    return banco.resolve().parent / PASTA_COWORK / nome


# ---------------------------------------------------------------------------
# Importação do resultado
# ---------------------------------------------------------------------------

class ArquivoRecusado(ValueError):
    """O arquivo inteiro foi recusado: nada é gravado. ``erros`` traz as linhas com problema."""

    def __init__(self, texto: str, erros: Sequence[str] = ()) -> None:
        super().__init__(texto)
        self.erros = tuple(erros)


@dataclass(frozen=True)
class LinhaResultado:
    """Uma linha do arquivo importado, já validada no vocabulário."""

    numero: int
    data: str
    pessoa_id: int
    tipo: Tipo
    curso: Curso | None
    unidade: Unidade | None
    nivel: Nivel | None
    ano: int | None
    cargo_atual: str | None
    empresa_atual: str | None
    resultado: Resultado


def _vocabulario(enum: type[StrEnum], rotulos: dict | None = None) -> dict[str, StrEnum]:
    return {normalizar_regra(rotulos[m] if rotulos else m.value): m for m in enum}


_VOC_CURSO = _vocabulario(Curso)
_VOC_UNIDADE = _vocabulario(Unidade)
_VOC_NIVEL = _vocabulario(Nivel)
_VOC_RESULTADO = _vocabulario(Resultado, ROTULO_RESULTADO)
_VOC_TIPO = _vocabulario(Tipo)


def valores_aceitos() -> dict[str, tuple[str, ...]]:
    """O vocabulário do arquivo, para o README e a saída da CLI."""
    return {
        "curso": tuple(m.value for m in Curso),
        "unidade": tuple(m.value for m in Unidade),
        "nivel": tuple(m.value for m in Nivel),
        "resultado": tuple(ROTULO_RESULTADO.values()),
    }


def _texto(valor: str | None) -> str | None:
    texto = (valor or "").strip()
    return texto or None


def ler_arquivo(caminho: Path) -> list[dict[str, str]]:
    """Lê o CSV estrito em UTF-8 (com ou sem BOM). Cabeçalho tem de ser exatamente o do arquivo gerado."""
    try:
        texto = Path(caminho).read_text(encoding="utf-8-sig")
    except FileNotFoundError:
        raise ArquivoRecusado(f"arquivo não encontrado: {caminho}") from None
    except UnicodeDecodeError:
        raise ArquivoRecusado("o arquivo não está em UTF-8") from None
    leitor = csv.reader(io.StringIO(texto, newline=""), strict=True)
    try:
        linhas = list(leitor)
    except csv.Error as exc:
        raise ArquivoRecusado(f"CSV malformado: {exc}") from None
    linhas = [linha for linha in linhas if any(c.strip() for c in linha)]
    if not linhas:
        raise ArquivoRecusado("arquivo vazio")
    cabecalho = [c.strip() for c in linhas[0]]
    if tuple(cabecalho) != COLUNAS:
        raise ArquivoRecusado(f"cabeçalho diferente do arquivo gerado; esperado: {', '.join(COLUNAS)}")
    corpo: list[dict[str, str]] = []
    for numero, linha in enumerate(linhas[1:], start=2):
        if len(linha) != len(COLUNAS):
            raise ArquivoRecusado(f"linha {numero}: {len(linha)} colunas, esperadas {len(COLUNAS)}")
        corpo.append(dict(zip(COLUNAS, linha)) | {"_numero": str(numero)})
    if not corpo:
        raise ArquivoRecusado("arquivo sem linhas de resultado")
    return corpo


def validar_linha(bruta: dict[str, str]) -> tuple[LinhaResultado | None, list[str]]:
    """Confere o vocabulário e a coerência de uma linha. Devolve a linha ou os erros dela."""
    numero = int(bruta["_numero"])
    erros: list[str] = []

    def escolher(coluna: str, vocabulario: dict[str, StrEnum]):
        valor = _texto(bruta.get(coluna))
        if valor is None:
            return None
        achado = vocabulario.get(normalizar_regra(valor))
        if achado is None:
            erros.append(f"linha {numero}: {coluna} fora da lista ({valor[:30]!r})")
        return achado

    data = _texto(bruta.get("data")) or ""
    try:
        date.fromisoformat(data)
    except ValueError:
        erros.append(f"linha {numero}: data fora do formato AAAA-MM-DD")
    pessoa = _texto(bruta.get("pessoa_id")) or ""
    if not pessoa.isdigit():
        erros.append(f"linha {numero}: pessoa_id inválido")
    tipo = escolher("tipo", _VOC_TIPO)
    if tipo is None and not erros:
        erros.append(f"linha {numero}: tipo vazio")
    curso = escolher("curso", _VOC_CURSO)
    unidade = escolher("unidade", _VOC_UNIDADE)
    nivel = escolher("nivel", _VOC_NIVEL)
    resultado = escolher("resultado", _VOC_RESULTADO)
    if _texto(bruta.get("resultado")) is None:
        erros.append(f"linha {numero}: resultado vazio")
    ano: int | None = None
    texto_ano = _texto(bruta.get("ano"))
    if texto_ano is not None:
        if len(texto_ano) == 4 and texto_ano.isdigit() and 1900 <= int(texto_ano) <= 2100:
            ano = int(texto_ano)
        else:
            erros.append(f"linha {numero}: ano fora do formato AAAA")
    cargo = _texto(bruta.get("cargo_atual"))
    empresa = _texto(bruta.get("empresa_atual"))
    for coluna, valor in (("cargo_atual", cargo), ("empresa_atual", empresa)):
        if valor is not None and len(valor) > TAMANHO_MAXIMO_CAMPO:
            erros.append(f"linha {numero}: {coluna} com mais de {TAMANHO_MAXIMO_CAMPO} caracteres")
    if erros:
        return None, erros
    linha = LinhaResultado(numero, data, int(pessoa), tipo, curso, unidade, nivel, ano, cargo, empresa, resultado)
    return linha, _coerencia(linha)


def motivo_de_descarte(linha: LinhaResultado) -> Motivo | None:
    """Motivo próprio do descarte pela âncora, na ordem fixa; None se a âncora fecha."""
    if linha.unidade == Unidade.RIBEIRAO_PRETO:
        return Motivo.RIBEIRAO_PRETO_CONFIRMADA
    if linha.unidade == Unidade.NAO_USP:
        return Motivo.NAO_USP
    if linha.curso == Curso.OUTRO or linha.unidade == Unidade.OUTRA_USP:
        return Motivo.OUTRO_CURSO
    if linha.nivel == Nivel.POS:
        return Motivo.SO_POS
    return None


def ancora_fecha(linha: LinhaResultado) -> bool:
    """Só a graduação em Direito no Largo conta."""
    return (linha.curso, linha.unidade, linha.nivel) == (Curso.DIREITO, Unidade.LARGO, Nivel.GRADUACAO)


def _coerencia(linha: LinhaResultado) -> list[str]:
    erros: list[str] = []
    numero = linha.numero
    if linha.resultado in (Resultado.INCONCLUSIVO, Resultado.NAO_ABRIU):
        return erros
    if linha.tipo == Tipo.CONFIRMAR:
        motivo = motivo_de_descarte(linha)
        if linha.resultado == Resultado.CONFERE and not ancora_fecha(linha):
            erros.append(f"linha {numero}: 'confere' exige curso Direito, unidade Largo e nível graduação")
        if linha.resultado == Resultado.NAO_CONFERE and motivo is None:
            erros.append(f"linha {numero}: 'não confere' sem motivo de descarte (Ribeirão Preto, não USP, "
                         "outra USP, outro curso ou pós)")
    else:
        if linha.resultado == Resultado.NAO_CONFERE and (linha.cargo_atual is None or linha.empresa_atual is None):
            erros.append(f"linha {numero}: cargo mudado exige cargo_atual e empresa_atual")
    return erros


@dataclass
class Balanco:
    """O que a importação fez, por destino (só números)."""

    contagem: Counter[str] = field(default_factory=Counter)

    def __call__(self, chave: str) -> None:
        self.contagem[chave] += 1


def validar_arquivo(conn: Conexao, brutas: Sequence[dict[str, str]], *,
                    relogio: Relogio) -> tuple[list[LinhaResultado], dict[int, Linha]]:
    """Valida o arquivo inteiro contra a lista do dia. Recusa tudo se algo não bater."""
    validas: list[LinhaResultado] = []
    erros: list[str] = []
    for bruta in brutas:
        linha, problemas = validar_linha(bruta)
        erros.extend(problemas)
        if linha is not None and not problemas:
            validas.append(linha)
    if erros:
        raise ArquivoRecusado(f"{len(erros)} erro(s) de linha; nada gravado", erros)
    datas = {linha.data for linha in validas}
    if len(datas) != 1:
        raise ArquivoRecusado(f"o arquivo mistura datas ({', '.join(sorted(datas))}); uma lista por arquivo")
    data = datas.pop()
    if date.fromisoformat(data) > relogio().date() + TOLERANCIA_DATA:
        raise ArquivoRecusado(f"a lista de {data} ainda não chegou: não se importa conferência do futuro")
    pendentes = {r["pessoa_id"]: r for r in conn.execute(
        "SELECT c.*, l.codigo AS lista FROM conferencias c JOIN listas l ON l.id = c.lista_id "
        "WHERE c.data = ? AND c.estado = ?", (data, Estado.PENDENTE.value))}
    if not pendentes:
        raise ArquivoRecusado(f"não há lista em aberto para {data} (já importada ou nunca gerada)")
    vistos: set[int] = set()
    for linha in validas:
        conferencia = pendentes.get(linha.pessoa_id)
        if conferencia is None:
            erros.append(f"linha {linha.numero}: a pessoa {linha.pessoa_id} não está em aberto na lista de {data}")
        elif conferencia["tipo"] != linha.tipo.value:
            erros.append(f"linha {linha.numero}: tipo diferente do da lista ({conferencia['tipo']})")
        elif linha.tipo == Tipo.RECONFIRMAR and linha.resultado == Resultado.CONFERE:
            erros.extend(_confere_com_o_banco(conn, linha))
        if linha.pessoa_id in vistos:
            erros.append(f"linha {linha.numero}: a pessoa {linha.pessoa_id} aparece mais de uma vez")
        vistos.add(linha.pessoa_id)
    faltam = sorted(set(pendentes) - vistos)
    if faltam:
        erros.append(f"faltam {len(faltam)} pessoa(s) da lista de {data}: {', '.join(map(str, faltam))}")
    if erros:
        raise ArquivoRecusado("o arquivo não bate com a lista do dia; nada gravado", erros)
    return validas, pendentes


def _confere_com_o_banco(conn: Conexao, linha: LinhaResultado) -> list[str]:
    """Reconfirmação 'confere' com cargo ou empresa preenchidos tem de repetir o que o banco sabe.

    A comparação ignora caixa, acento e pontuação (e a forma jurídica, na
    empresa). Diferente disso é cargo mudado: o resultado certo é 'não confere'.
    """
    atual = conn.execute("SELECT cargo, empresa FROM pessoas WHERE id = ?", (linha.pessoa_id,)).fetchone()
    erros: list[str] = []
    if linha.cargo_atual is not None and (
            atual["cargo"] is None or normalizar_chave(linha.cargo_atual) != normalizar_chave(atual["cargo"])):
        erros.append(f"linha {linha.numero}: 'confere' com cargo diferente do banco (cargo mudado é 'não confere')")
    if linha.empresa_atual is not None and normalizar_empresa(linha.empresa_atual) != normalizar_empresa(atual["empresa"]):
        erros.append(f"linha {linha.numero}: 'confere' com empresa diferente do banco (cargo mudado é 'não confere')")
    return erros


def _gravar_evidencia(conn: Conexao, pessoa_id: int, conferencia: Linha, *, prova: str,
                      trecho: str, url: str | None, rodada_id: int, agora: str) -> None:
    conn.execute(
        """
        INSERT INTO evidencias (pessoa_id, fonte, rodada_id, url, dominio, trecho, prova, forca, coletada_em,
                                fato_em, versao_regras, localizador, ref_origem)
        VALUES (?, ?, ?, ?, ?, ?, ?, (SELECT forca FROM fontes WHERE codigo = ?), ?, ?, ?, ?, ?)
        ON CONFLICT (chave_dedup) DO NOTHING
        """,
        (pessoa_id, FONTE_COWORK, rodada_id, url, "www.linkedin.com" if url else None, trecho[:TAMANHO_MAXIMO_CAMPO],
         prova, FONTE_COWORK, agora, conferencia["data"], VERSAO_REGRAS,
         f"lista do Cowork de {conferencia['data']}, linha {conferencia['ordem']}",
         f"conferencia:{conferencia['id']}"),
    )


def _atualizar_cargo(conn: Conexao, pessoa_id: int, cargo: str, empresa: str, agora: str) -> bool:
    """Grava o cargo e a empresa vistos pelo Cowork, com papel, funções, marcas e nota recalculados.

    As marcas que vieram de outro campo (o trecho da busca) ficam; as do cargo
    e da empresa são trocadas pelas do cargo novo. Devolve True se mudou algo.
    """
    atual = conn.execute("SELECT nome, cargo, empresa, marcas FROM pessoas WHERE id = ?", (pessoa_id,)).fetchone()
    mesmo_cargo = atual["cargo"] is not None and normalizar_chave(atual["cargo"]) == normalizar_chave(cargo)
    mesma_empresa = normalizar_empresa(atual["empresa"]) == normalizar_empresa(empresa)
    if mesmo_cargo and mesma_empresa:
        return False
    classificacao = classificar_papel(cargo)
    novas = marcar(TituloLinkedIn(atual["nome"] or "", cargo, empresa, False), None).marcas
    marcas = [m for m in json.loads(atual["marcas"]) if m.get("campo") not in ("cargo", "empresa")]
    marcas += [{"categoria": m.categoria, "termo": m.termo, "campo": m.campo, "atual": m.atual} for m in novas]
    conn.execute(
        "UPDATE pessoas SET cargo = ?, cargo_fonte = ?, empresa = ?, papel = ?, funcoes = ?, marcas = ?, "
        "atualizado_em = ? WHERE id = ?",
        (cargo, FONTE_COWORK, empresa, classificacao.papel.value, json.dumps(sorted(classificacao.funcoes)),
         json.dumps(marcas, ensure_ascii=False), agora, pessoa_id))
    nota = nota_a_partir_do_banco(conn, pessoa_id)
    conn.execute("UPDATE pessoas SET nota = ?, nota_detalhe = ?, nota_versao = ? WHERE id = ?",
                 (nota.total, nota.detalhe_json(), nota.versao, pessoa_id))
    # O vínculo com a empresa acompanha: mesma empresa ganha o cargo, outra fecha.
    reconciliar_vinculos(conn, pessoa_id, cargo=cargo, empresa_texto=empresa, agora=agora)
    return True


def _aplicar_confirmar(conn: Conexao, linha: LinhaResultado, conferencia: Linha, url: str | None,
                       rodada_id: int, agora: str, c: Contadores, balanco: Balanco,
                       segredo: bytes | None = None) -> None:
    pessoa_id, lista_id = linha.pessoa_id, conferencia["lista_id"]
    atual = conn.execute("SELECT status FROM pessoa_lista WHERE pessoa_id = ? AND lista_id = ?",
                         (pessoa_id, lista_id)).fetchone()
    status = Status(atual["status"])

    def evidencia(prova: str, trecho: str) -> None:
        _gravar_evidencia(conn, pessoa_id, conferencia, prova=prova, trecho=trecho, url=url, rodada_id=rodada_id,
                          agora=agora)

    motivo = motivo_de_descarte(linha)
    if linha.resultado == Resultado.NAO_CONFERE:
        assert motivo is not None  # garantido pela validação
        prova, trecho = {
            Motivo.RIBEIRAO_PRETO_CONFIRMADA: ("unidade", "Cowork: Direito na USP de Ribeirão Preto"),
            Motivo.NAO_USP: ("escola", "Cowork: graduação fora da USP"),
            Motivo.OUTRO_CURSO: ("curso", "Cowork: curso que não é Direito no Largo"),
            Motivo.SO_POS: ("curso", "Cowork: Largo só na pós"),
        }[motivo]
        evidencia(prova, trecho)
        if motivo == Motivo.RIBEIRAO_PRETO_CONFIRMADA:
            conn.execute("UPDATE pessoas SET unidade = 'ribeirao_preto' WHERE id = ?", (pessoa_id,))
        if motivo == Motivo.SO_POS:
            # Decisão 26: só pós deixa a lápide, para não ser redescoberto. O
            # mesmo caminho do enriquecimento; sem o segredo, a importação
            # inteira é recusada (falha fechado), nada descartado sem lápide.
            novas = gravar_lapides_da_pessoa(conn, pessoa_id, Motivo.SO_POS.value, agora, segredo)
            if novas:
                balanco.contagem["lapides_so_pos"] += novas
        if status == Status.DESCARTADO:
            balanco("ja_descartado")
            c.duplicados += 1
            return
        mudar_status_na_lista(conn, pessoa_id, lista_id, Status.DESCARTADO, motivo, "conferência do Cowork", agora)
        c.descartar(motivo)
        return

    # Confirmação válida: Direito, Largo, graduação.
    evidencia("escola_curso", "Cowork: Direito, Largo, graduação")
    if linha.ano is not None:
        evidencia("ano", f"Cowork: ingresso ou formatura em {linha.ano}")
    conn.execute("UPDATE pessoas SET unidade = 'largo' WHERE id = ?", (pessoa_id,))
    if linha.cargo_atual is None or linha.empresa_atual is None:
        # Campos mínimos não fecham: fica a evidência, o status não muda.
        balanco("confirmacao_incompleta")
        c.duplicados += 1
        return
    evidencia("cargo", linha.cargo_atual)
    evidencia("empresa", linha.empresa_atual)
    _atualizar_cargo(conn, pessoa_id, linha.cargo_atual, linha.empresa_atual, agora)
    conn.execute("UPDATE pessoas SET cargo_conferido_em = ? WHERE id = ?", (agora, pessoa_id))
    if status not in STATUS_A_CONFIRMAR:
        # Mudou de status desde a geração (descartado, pausado, estacionado ou
        # já confirmado): a evidência fica, o status não é atropelado.
        balanco("status_mudou_desde_a_geracao")
        c.duplicados += 1
        return
    mudar_status_na_lista(conn, pessoa_id, lista_id, Status.CONFIRMADO, None, None, agora)
    balanco("confirmados")
    c.alterados += 1


def _aplicar_inconclusivo(conn: Conexao, linha: LinhaResultado, conferencia: Linha, agora: str,
                          c: Contadores, balanco: Balanco) -> None:
    """Conferência sem conclusão: soma tentativa e nunca descarta.

    Na confirmação, quem estava em análise ou qualificado vai para
    ``a_confirmar`` (proposta: "qualificado -> a_confirmar, inconclusivo nunca
    descarta"). Candidato fica, porque ainda é do enriquecimento; quem já está
    em ``a_confirmar`` mantém o motivo que tinha; a reconfirmação não muda
    status (confirmado é o fim da linha).
    """
    balanco("inconclusivos" if linha.resultado == Resultado.INCONCLUSIVO else "perfil_nao_abriu")
    atual = conn.execute("SELECT status FROM pessoa_lista WHERE pessoa_id = ? AND lista_id = ?",
                         (linha.pessoa_id, conferencia["lista_id"])).fetchone()
    if linha.tipo == Tipo.CONFIRMAR and atual["status"] in (Status.EM_ANALISE.value, Status.QUALIFICADO.value):
        rotulo = "inconclusivo" if linha.resultado == Resultado.INCONCLUSIVO else "perfil não abriu"
        mudar_status_na_lista(conn, linha.pessoa_id, conferencia["lista_id"], Status.A_CONFIRMAR,
                      Motivo.CONFERENCIA_INCONCLUSIVA, f"conferência do Cowork: {rotulo}", agora)
        balanco("a_confirmar_por_conferencia_inconclusiva")
        c.alterados += 1
        return
    c.duplicados += 1


def _aplicar_reconfirmar(conn: Conexao, linha: LinhaResultado, conferencia: Linha,
                         url: str | None, rodada_id: int, agora: str, relogio: Relogio, c: Contadores,
                         balanco: Balanco) -> None:
    pessoa_id, lista_id = linha.pessoa_id, conferencia["lista_id"]
    lista = Lista(conferencia["lista"])
    atual = conn.execute("SELECT pl.status, pl.motivo, p.cargo, p.empresa FROM pessoa_lista pl "
                         "JOIN pessoas p ON p.id = pl.pessoa_id WHERE pl.pessoa_id = ? AND pl.lista_id = ?",
                         (pessoa_id, lista_id)).fetchone()
    status = Status(atual["status"])

    def evidencia(prova: str, trecho: str) -> None:
        _gravar_evidencia(conn, pessoa_id, conferencia, prova=prova, trecho=trecho, url=url, rodada_id=rodada_id,
                          agora=agora)

    if linha.resultado == Resultado.CONFERE:
        # Cargo igual: atualiza a data da última conferência.
        cargo = linha.cargo_atual or atual["cargo"]
        empresa = linha.empresa_atual or atual["empresa"]
        if cargo:
            evidencia("cargo", cargo)
        if empresa:
            evidencia("empresa", empresa)
        conn.execute("UPDATE pessoas SET cargo_conferido_em = ?, atualizado_em = ? WHERE id = ?",
                     (agora, agora, pessoa_id))
        if status == Status.A_CONFIRMAR and atual["motivo"] == Motivo.CARGO_DESATUALIZADO.value:
            # O gate reaberto por cargo desatualizado fecha com o cargo conferido.
            mudar_status_na_lista(conn, pessoa_id, lista_id, Status.CONFIRMADO, None, None, agora)
            balanco("reconfirmados_de_volta_a_confirmado")
        elif status == Status.PAUSADO:
            # Pausado de volta, com o mesmo cargo: a mesma regra decide. Ainda
            # fora do perfil, segue pausado e o prazo recomeça desta
            # conferência; se o cargo agora serve, volta a confirmado.
            pessoa = replace(carregar_para_fila(conn, pessoa_id, lista), status_lista=Status.CONFIRMADO,
                             ja_confirmada=True)
            novo, motivo = status_a_gravar(Status.CONFIRMADO, elegivel_para_abordar(pessoa, lista, relogio=relogio)) \
                or (Status.CONFIRMADO, None)
            if (novo.value, motivo.value if motivo else None) != (atual["status"], atual["motivo"]):
                mudar_status_na_lista(conn, pessoa_id, lista_id, novo, motivo,
                                      MOTIVO_VALOR_RECONFIRMACAO if motivo else None, agora)
            balanco("pausados_de_volta_a_confirmado" if novo == Status.CONFIRMADO else "pausados_seguem_pausados")
        else:
            balanco("reconfirmados")
        c.alterados += 1
        return

    # Cargo mudado: o cargo novo entra, a data NÃO muda (ainda não foi
    # conferido no gate) e o gate reabre pela regra de status_a_gravar.
    assert linha.cargo_atual is not None and linha.empresa_atual is not None
    evidencia("cargo", linha.cargo_atual)
    evidencia("empresa", linha.empresa_atual)
    _atualizar_cargo(conn, pessoa_id, linha.cargo_atual, linha.empresa_atual, agora)
    if status not in (Status.CONFIRMADO, Status.A_CONFIRMAR, Status.PAUSADO):
        balanco("status_mudou_desde_a_geracao")
        c.duplicados += 1
        return
    pessoa = replace(carregar_para_fila(conn, pessoa_id, lista), status_lista=Status.CONFIRMADO,
                     ja_confirmada=True, cargo_conferido_em=None)
    decisao = status_a_gravar(Status.CONFIRMADO, elegivel_para_abordar(pessoa, lista, relogio=relogio))
    if decisao is None:  # pragma: no cover - cargo_conferido_em nulo sempre dispara
        raise RuntimeError("cargo mudado sem decisão de status")
    novo, motivo = decisao
    if (novo.value, motivo.value if motivo else None) != (atual["status"], atual["motivo"]):
        mudar_status_na_lista(conn, pessoa_id, lista_id, novo, motivo, MOTIVO_VALOR_RECONFIRMACAO, agora)
    balanco("cargo_mudou_pausado" if novo == Status.PAUSADO else "cargo_mudou_a_confirmar")
    c.alterados += 1


def _fechar_conferencia(conn: Conexao, conferencia: Linha, linha: LinhaResultado, rodada_id: int,
                        agora: str) -> None:
    estado = ESTADO_POR_RESULTADO[linha.resultado]
    tentativas = conferencia["tentativas"] + (0 if estado == Estado.CONFERIDA else 1)
    conn.execute("UPDATE conferencias SET estado = ?, resultado = ?, tentativas = ?, rodada_id = ?, "
                 "conferida_em = ? WHERE id = ? AND estado = ?",
                 (estado.value, linha.resultado.value, tentativas, rodada_id, agora, conferencia["id"],
                  Estado.PENDENTE.value))


class ImportarCowork:
    """Importa o resultado da lista do dia: tudo ou nada, numa transação só."""

    nome = ETAPA_CONFIRMACAO

    def __init__(self, caminho: Path) -> None:
        self.caminho = Path(caminho)
        self.erros: tuple[str, ...] = ()
        self.resultado: dict[str, int] = {}
        self.data: str | None = None

    def escopo(self, ctx: Contexto) -> str:
        return f"cowork;arquivo={self.caminho.name}"

    def planejar(self, ctx: Contexto) -> Plano:  # pragma: no cover - a CLI simula numa cópia
        return Plano([f"importaria {self.caminho.name}"])

    def executar(self, ctx: Contexto, rodada_id: int, c: Contadores) -> StatusRodada:
        conn = ctx.conn
        agora = agora_iso(ctx.relogio)
        try:
            brutas = ler_arquivo(self.caminho)
            linhas, pendentes = validar_arquivo(conn, brutas, relogio=ctx.relogio)
        except ArquivoRecusado as exc:
            self.erros = exc.erros
            raise
        self.data = linhas[0].data
        balanco = Balanco()
        with transacao(conn):
            for linha in linhas:
                c.buscados += 1
                conferencia = pendentes[linha.pessoa_id]
                slug = _slug(conn, linha.pessoa_id)
                url = url_do_perfil(slug) if slug else None
                if linha.resultado in (Resultado.INCONCLUSIVO, Resultado.NAO_ABRIU):
                    _aplicar_inconclusivo(conn, linha, conferencia, agora, c, balanco)
                elif linha.tipo == Tipo.CONFIRMAR:
                    _aplicar_confirmar(conn, linha, conferencia, url, rodada_id, agora, c, balanco, ctx.segredo)
                else:
                    _aplicar_reconfirmar(conn, linha, conferencia, url, rodada_id, agora, ctx.relogio, c, balanco)
                _fechar_conferencia(conn, conferencia, linha, rodada_id, agora)
            destinos = c.novos + c.alterados + c.duplicados + c.descartados
            if destinos != c.buscados:
                raise RuntimeError(f"contadores não fecham: {destinos} destinos para {c.buscados} linhas")
            self.resultado = dict(sorted(balanco.contagem.items()))
            mesclar_na_rodada(conn, rodada_id, {"data": json.dumps(self.data, ensure_ascii=False),
                                                "resultado": json.dumps(self.resultado, sort_keys=True)})
        return StatusRodada.OK


def descricao_da_lista(lista_do_dia: ListaDoDia) -> Iterable[str]:
    yield (f"lista do Cowork de {lista_do_dia.data} ({lista_do_dia.lista}): {len(lista_do_dia.linhas)} perfil(is), "
           f"{lista_do_dia.contar(Tipo.RECONFIRMAR)} para reconfirmar e {lista_do_dia.contar(Tipo.CONFIRMAR)} "
           f"para confirmar" + (" (já existia; a mesma lista)" if lista_do_dia.existente else ""))
    if lista_do_dia.linhas:
        yield "ids, na ordem: " + ", ".join(f"{l.pessoa_id} ({l.tipo.value})" for l in lista_do_dia.linhas)

