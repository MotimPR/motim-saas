"""O dia do Cowork com as duas listas: Direito USP primeiro, warm leads nas vagas que sobrarem.

Decisão 35 (17/11/2026): os warm leads são a segunda lista do crawler, e a
Direito USP vem primeiro nos 10 perfis por dia. A divisão do dia:

1. a lista do dia da Direito USP, como sempre (``cowork.planejar_lista``):
   reconfirmações primeiro (até ``CAPACIDADE_DIARIA.reconfirmacoes``), depois
   as confirmações;
2. as vagas que sobraram vão para os warm leads: primeiro as reconfirmações
   de quem já foi achado (dentro do que sobrou do teto de reconfirmações),
   depois o levantamento de empresas sem pessoa;
3. o teto de 2 pessoas por empresa no dia vale para as duas listas juntas.

Ordem dentro dos warm leads: prioridade (P1, P2, P3), depois os sinais (viu o
perfil do CEO, histórico na caixa, gatilho, decisor ativo) e depois o grau do
decisor (``empresas.chave_de_ordem_empresa``).

O levantamento é a tarefa de achar, no Sales Navigator e pela empresa e pelo
cargo, o decisor e a ponte de uma empresa da fila de venda que ainda não tem
pessoa. Cada vaga é um perfil do dia (no máximo 2 por empresa). Os perfis do
dia vão num CSV (``cowork-<data>.csv``, o mesmo formato de sempre) e as
tarefas de levantamento noutro (``cowork-levantamento-<data>.csv``). Na volta,
``cowork importar`` reconhece o arquivo pelo cabeçalho: o levantamento cria a
pessoa na lista warm_leads pela chave forte (``/in/``), com o vínculo com a
empresa, e a confirma pela conferência do próprio Cowork (ele viu o perfil na
empresa, com o cargo). A regra da lista decide depois, no gate.

A fila de parceria (as possíveis parceiras) não entra aqui: ela não ocupa vaga
de venda nem vaga do Cowork (``empresas.fila_de_parceria``).
"""

from __future__ import annotations

import csv
import io
import json
import re
from collections import Counter
from collections.abc import Iterable, Sequence
from dataclasses import dataclass
from datetime import date, timedelta
from pathlib import Path

from motim_crawler import VERSAO_REGRAS, cowork
from motim_crawler.banco import Conexao, Linha, mesclar_na_rodada, tem_lapide, transacao
from motim_crawler.chave import TIPO_CHAVE_FORTE, VERSAO_CHAVE, chave_forte
from motim_crawler.empresas import (
    EmpresaNaFila,
    Fila,
    empresas_da_fila,
    gravar_vinculo,
    tem_pessoa_na_lista,
)
from motim_crawler.etapas import nota_a_partir_do_banco
from motim_crawler.fila import (
    CAPACIDADE_DIARIA,
    LISTA_DIREITO_USP,
    LISTA_WARM_LEADS,
    CandidatoLeva,
    CapacidadeDiaria,
    Lista,
    candidato_do_banco,
    carregar_para_fila,
    elegivel_para_abordar,
    montar_lista_do_dia,
    mudar_status_na_lista,
    status_a_gravar,
)
from motim_crawler.higiene import higienizar
from motim_crawler.motivos import CATEGORIA, Categoria, Motivo, Status
from motim_crawler.normalizacao import empresa_para_chave, normalizar_nome, normalizar_regra
from motim_crawler.papel import classificar_papel
from motim_crawler.prefiltro import marcar
from motim_crawler.relogio import Relogio, agora_iso
from motim_crawler.rodada import Contadores, Contexto, Plano, StatusRodada
from motim_crawler.titulo import TituloLinkedIn

# Nome do dia com as duas listas (o arquivo é cowork-<data>.csv).
DIA = cowork.DIA_COM_AS_LISTAS
# Uma empresa que já teve levantamento só volta depois disto (provisório até a
# F0, como todo número do GTM): sem pessoa achada, a tarefa não se repete todo dia.
DIAS_ENTRE_LEVANTAMENTOS = 90
# No máximo 2 perfis por empresa no dia: o decisor e a ponte.
VAGAS_POR_EMPRESA = 2
BUSCAR_POR_VAGA = {1: "decisor", 2: "ponte"}
# Texto do levantamento que vai à planilha, para o Cowork saber o que procurar.
TAMANHO_MAXIMO_CONTEXTO = 400

# Categorias que impedem a confirmação pelo levantamento: o veto, o cargo e
# o rótulo da empresa não são conferência que falta. O resto (CRM, pendência,
# reabordagem) não impede: só segura a fila.
CATEGORIAS_QUE_NAO_CONFIRMAM = frozenset({
    Categoria.PERMANENTE, Categoria.ANCORA, Categoria.CARGO_ATUAL, Categoria.EMPRESA,
})


# ---------------------------------------------------------------------------
# Planejamento do dia
# ---------------------------------------------------------------------------

@dataclass(frozen=True)
class TarefaLevantamento:
    data: str
    ordem: int
    empresa_id: int
    empresa: str
    prioridade: str
    vagas: int
    cargos_decisores: str
    caminho_apresentacao: str
    fundador_ou_ceo: str


@dataclass(frozen=True)
class DiaCowork:
    perfis: cowork.ListaDoDia
    levantamentos: tuple[TarefaLevantamento, ...]

    @property
    def existente(self) -> bool:
        return self.perfis.existente

    @property
    def vagas_de_levantamento(self) -> int:
        return sum(t.vagas for t in self.levantamentos)


def _lista_existe(conn: Conexao, lista: Lista) -> bool:
    return conn.execute("SELECT 1 FROM listas WHERE codigo = ?", (lista.codigo,)).fetchone() is not None


def _tarefa_do_banco(conn: Conexao, linha: Linha) -> TarefaLevantamento:
    dados = conn.execute(
        "SELECT e.nome, el.prioridade, d.cargos_decisores, d.caminho_apresentacao, d.fundador_ou_ceo "
        "FROM empresas e JOIN empresa_lista el ON el.empresa_id = e.id AND el.lista_id = ? "
        "JOIN dados_empresa d ON d.id = el.dados_id WHERE e.id = ?",
        (linha["lista_id"], linha["empresa_id"])).fetchone()

    def contexto(valor: str | None) -> str:
        return higienizar((valor or "")[:TAMANHO_MAXIMO_CONTEXTO])

    return TarefaLevantamento(linha["data"], int(linha["ordem"]), int(linha["empresa_id"]), dados["nome"],
                              dados["prioridade"], int(linha["vagas"]), contexto(dados["cargos_decisores"]),
                              contexto(dados["caminho_apresentacao"]), contexto(dados["fundador_ou_ceo"]))


def dia_existente(conn: Conexao, data: str) -> DiaCowork | None:
    """O dia já gerado (perfis e levantamentos), ou None. A geração é idempotente."""
    linhas = conn.execute(
        "SELECT c.pessoa_id, c.tipo, l.codigo FROM conferencias c JOIN listas l ON l.id = c.lista_id "
        "WHERE c.data = ? ORDER BY c.ordem, c.id", (data,)).fetchall()
    tarefas = conn.execute("SELECT * FROM levantamentos WHERE data = ? ORDER BY ordem", (data,)).fetchall()
    if not linhas and not tarefas:
        return None
    perfis = tuple(cowork._linha_do_dia(conn, data, r["pessoa_id"], cowork.Tipo(r["tipo"]), r["codigo"])
                   for r in linhas)
    return DiaCowork(cowork.ListaDoDia(data, DIA, perfis, True), tuple(_tarefa_do_banco(conn, t) for t in tarefas))


def empresas_para_levantar(conn: Conexao, lista: Lista, *, relogio: Relogio) -> list[EmpresaNaFila]:
    """Empresas da fila de venda sem pessoa achada, na ordem dos warm leads.

    Ficam de fora a empresa com levantamento pendente e a que teve um
    levantamento há ``DIAS_ENTRE_LEVANTAMENTOS`` dias ou menos. A exclusão do
    HubSpot já vale em ``empresas_da_fila``.
    """
    desde = (relogio().date() - timedelta(days=DIAS_ENTRE_LEVANTAMENTOS)).isoformat()
    saida = []
    for empresa in empresas_da_fila(conn, lista.codigo, Fila.VENDA):
        if tem_pessoa_na_lista(conn, empresa.empresa_id, lista.codigo):
            continue
        recente = conn.execute(
            "SELECT 1 FROM levantamentos WHERE empresa_id = ? AND (estado = 'pendente' OR data >= ?) LIMIT 1",
            (empresa.empresa_id, desde)).fetchone()
        if recente is None:
            saida.append(empresa)
    return saida


def planejar_dia(conn: Conexao, data: date, *, relogio: Relogio,
                 capacidade: CapacidadeDiaria = CAPACIDADE_DIARIA) -> DiaCowork:
    """O dia sem gravar nada: o existente, ou o que seria criado."""
    texto = data.isoformat()
    existente = dia_existente(conn, texto)
    if existente is not None:
        return existente
    direito = cowork.planejar_lista(conn, LISTA_DIREITO_USP, data, relogio=relogio, capacidade=capacidade)
    no_dia: list[CandidatoLeva] = [candidato_do_banco(conn, linha.pessoa_id) for linha in direito.linhas]
    sobra = capacidade.total - len(direito.linhas)
    reconfirmar_w: tuple[int, ...] = ()
    tarefas: list[TarefaLevantamento] = []
    if sobra > 0 and _lista_existe(conn, LISTA_WARM_LEADS):
        warm = LISTA_WARM_LEADS
        teto_reconfirmar = max(0, capacidade.reconfirmacoes - direito.contar(cowork.Tipo.RECONFIRMAR))
        selecao = montar_lista_do_dia(
            cowork.candidatos_reconfirmar(conn, warm, relogio=relogio), [],
            CapacidadeDiaria(total=sobra, reconfirmacoes=min(teto_reconfirmar, sobra)), ja_no_dia=no_dia)
        reconfirmar_w = selecao.reconfirmar
        no_dia += [candidato_do_banco(conn, i, warm) for i in reconfirmar_w]
        sobra -= len(reconfirmar_w)
        por_empresa = Counter(empresa_para_chave(c.empresa) for c in no_dia)
        ordem = 0
        id_lista = cowork._id_lista(conn, warm)
        for empresa in empresas_para_levantar(conn, warm, relogio=relogio):
            if sobra <= 0:
                break
            vagas = min(VAGAS_POR_EMPRESA - por_empresa[empresa_para_chave(empresa.nome)], sobra)
            if vagas <= 0:
                continue
            ordem += 1
            sobra -= vagas
            tarefas.append(_tarefa_do_banco(conn, {"data": texto, "ordem": ordem, "empresa_id": empresa.empresa_id,
                                                   "vagas": vagas, "lista_id": id_lista}))
    reconfirmacoes = [l for l in direito.linhas if l.tipo == cowork.Tipo.RECONFIRMAR]
    confirmacoes = [l for l in direito.linhas if l.tipo == cowork.Tipo.CONFIRMAR]
    # As reconfirmações das duas listas vêm primeiro no arquivo.
    linhas = reconfirmacoes + [cowork._linha_do_dia(conn, texto, i, cowork.Tipo.RECONFIRMAR, LISTA_WARM_LEADS.codigo)
                               for i in reconfirmar_w] + confirmacoes
    return DiaCowork(cowork.ListaDoDia(texto, DIA, tuple(linhas), False), tuple(tarefas))


def gravar_dia(conn: Conexao, dia: DiaCowork, *, relogio: Relogio) -> None:
    """Grava as conferências e os levantamentos do dia novo, numa transação só."""
    if dia.existente:
        return
    agora = agora_iso(relogio)
    with transacao(conn):
        cowork.gravar_lista(conn, dia.perfis, relogio=relogio)
        id_lista = cowork._id_lista(conn, LISTA_WARM_LEADS) if dia.levantamentos else None
        for tarefa in dia.levantamentos:
            conn.execute("INSERT INTO levantamentos (empresa_id, lista_id, data, ordem, vagas, criado_em) "
                         "VALUES (?, ?, ?, ?, ?, ?)",
                         (tarefa.empresa_id, id_lista, tarefa.data, tarefa.ordem, tarefa.vagas, agora))


def descricao_do_dia(dia: DiaCowork) -> Iterable[str]:
    perfis = dia.perfis
    por_lista = Counter(l.lista for l in perfis.linhas)
    yield (f"dia do Cowork de {perfis.data}: {len(perfis.linhas) + dia.vagas_de_levantamento} vaga(s): "
           f"{por_lista[LISTA_DIREITO_USP.codigo]} da direito_usp, {por_lista[LISTA_WARM_LEADS.codigo]} "
           f"reconfirmação(ões) da warm_leads e {dia.vagas_de_levantamento} de levantamento em "
           f"{len(dia.levantamentos)} empresa(s)" + (" (já existia; o mesmo dia)" if dia.existente else ""))
    if perfis.linhas:
        yield (f"perfis: {len(perfis.linhas)}, {perfis.contar(cowork.Tipo.RECONFIRMAR)} para reconfirmar e "
               f"{perfis.contar(cowork.Tipo.CONFIRMAR)} para confirmar")
        yield "ids, na ordem: " + ", ".join(f"{l.pessoa_id} ({l.lista}, {l.tipo.value})" for l in perfis.linhas)
    if dia.levantamentos:
        yield "levantamentos (empresa_id, vagas): " + ", ".join(
            f"{t.empresa_id} ({t.vagas})" for t in dia.levantamentos)


# ---------------------------------------------------------------------------
# Arquivo do levantamento
# ---------------------------------------------------------------------------

COLUNAS_LEVANTAMENTO_PREENCHIDAS = ("data", "tarefa", "vaga", "buscar", "empresa_id", "empresa", "prioridade",
                                    "cargos_decisores", "caminho_apresentacao", "fundador_ou_ceo")
COLUNAS_LEVANTAMENTO_RESULTADO = ("url_perfil", "nome", "cargo_atual", "empresa_atual", "no_cargo_desde", "resultado")
COLUNAS_LEVANTAMENTO = COLUNAS_LEVANTAMENTO_PREENCHIDAS + COLUNAS_LEVANTAMENTO_RESULTADO

ACHADO = "achado"
NAO_ACHADO = "não achado"
RESULTADOS_LEVANTAMENTO = (ACHADO, NAO_ACHADO)
_VOC_RESULTADO = {normalizar_regra(r): r for r in RESULTADOS_LEVANTAMENTO}


def csv_dos_levantamentos(dia: DiaCowork) -> str:
    """Uma linha por vaga (a 1 é o decisor, a 2 a ponte). Com BOM, para a planilha do Windows."""
    buffer = io.StringIO()
    escritor = csv.DictWriter(buffer, fieldnames=COLUNAS_LEVANTAMENTO, lineterminator="\n")
    escritor.writeheader()
    for tarefa in dia.levantamentos:
        for vaga in range(1, tarefa.vagas + 1):
            escritor.writerow({
                "data": tarefa.data, "tarefa": str(tarefa.ordem), "vaga": str(vaga), "buscar": BUSCAR_POR_VAGA[vaga],
                "empresa_id": str(tarefa.empresa_id), "empresa": higienizar(tarefa.empresa),
                "prioridade": tarefa.prioridade, "cargos_decisores": tarefa.cargos_decisores,
                "caminho_apresentacao": tarefa.caminho_apresentacao, "fundador_ou_ceo": tarefa.fundador_ou_ceo,
                **{coluna: "" for coluna in COLUNAS_LEVANTAMENTO_RESULTADO},
            })
    return "﻿" + buffer.getvalue()


def caminho_do_arquivo_de_levantamento(banco: Path, dia: DiaCowork) -> Path:
    return banco.resolve().parent / cowork.PASTA_COWORK / f"cowork-levantamento-{dia.perfis.data}.csv"


def cabecalho_do_arquivo(caminho: Path) -> tuple[str, ...] | None:
    """O cabeçalho do CSV, para a importação escolher o caminho; None se ilegível."""
    try:
        texto = Path(caminho).read_text(encoding="utf-8-sig")
    except (OSError, UnicodeDecodeError):
        return None
    primeira = next(csv.reader(io.StringIO(texto, newline="")), None)
    return tuple(c.strip() for c in primeira) if primeira else None


# ---------------------------------------------------------------------------
# Importação do levantamento
# ---------------------------------------------------------------------------

@dataclass(frozen=True)
class LinhaLevantamento:
    numero: int
    data: str
    tarefa: int
    vaga: int
    resultado: str
    slug: str | None
    nome: str | None
    cargo: str | None
    empresa: str | None
    inicio: str | None


_INICIO = (re.compile(r"^(\d{4})-(\d{2})$"), re.compile(r"^(\d{2})/(\d{4})$"), re.compile(r"^(\d{4})-(\d{2})-(\d{2})$"))


def _inicio(texto: str | None) -> tuple[str | None, bool]:
    """'AAAA-MM', 'MM/AAAA' ou 'AAAA-MM-DD' -> forma ISO. (valor, válido)."""
    if not texto:
        return None, True
    if m := _INICIO[0].match(texto):
        return (f"{m.group(1)}-{m.group(2)}", 1 <= int(m.group(2)) <= 12)
    if m := _INICIO[1].match(texto):
        return (f"{m.group(2)}-{m.group(1)}", 1 <= int(m.group(1)) <= 12)
    if m := _INICIO[2].match(texto):
        try:
            return date.fromisoformat(texto).isoformat(), True
        except ValueError:
            return None, False
    return None, False


def ler_arquivo_levantamento(caminho: Path) -> list[dict[str, str]]:
    try:
        texto = Path(caminho).read_text(encoding="utf-8-sig")
    except FileNotFoundError:
        raise cowork.ArquivoRecusado(f"arquivo não encontrado: {caminho}") from None
    except UnicodeDecodeError:
        raise cowork.ArquivoRecusado("o arquivo não está em UTF-8") from None
    try:
        linhas = [l for l in csv.reader(io.StringIO(texto, newline=""), strict=True) if any(c.strip() for c in l)]
    except csv.Error as exc:
        raise cowork.ArquivoRecusado(f"CSV malformado: {exc}") from None
    if not linhas or tuple(c.strip() for c in linhas[0]) != COLUNAS_LEVANTAMENTO:
        raise cowork.ArquivoRecusado("cabeçalho diferente do arquivo de levantamento gerado; esperado: "
                                     + ", ".join(COLUNAS_LEVANTAMENTO))
    corpo = []
    for numero, linha in enumerate(linhas[1:], start=2):
        if len(linha) != len(COLUNAS_LEVANTAMENTO):
            raise cowork.ArquivoRecusado(f"linha {numero}: {len(linha)} colunas, esperadas {len(COLUNAS_LEVANTAMENTO)}")
        corpo.append(dict(zip(COLUNAS_LEVANTAMENTO, linha)) | {"_numero": str(numero)})
    if not corpo:
        raise cowork.ArquivoRecusado("arquivo sem linhas de resultado")
    return corpo


def validar_linha_levantamento(bruta: dict[str, str]) -> tuple[LinhaLevantamento | None, list[str]]:
    numero = int(bruta["_numero"])
    erros: list[str] = []

    def texto(coluna: str) -> str | None:
        return (bruta.get(coluna) or "").strip() or None

    data = texto("data") or ""
    try:
        date.fromisoformat(data)
    except ValueError:
        erros.append(f"linha {numero}: data fora do formato AAAA-MM-DD")
    tarefa, vaga = texto("tarefa") or "", texto("vaga") or ""
    if not tarefa.isdigit():
        erros.append(f"linha {numero}: tarefa inválida")
    if vaga not in ("1", "2"):
        erros.append(f"linha {numero}: vaga fora de 1 e 2")
    resultado = _VOC_RESULTADO.get(normalizar_regra(texto("resultado") or ""))
    if resultado is None:
        erros.append(f"linha {numero}: resultado fora da lista ({' | '.join(RESULTADOS_LEVANTAMENTO)})")
    slug = nome = cargo = empresa = inicio = None
    if resultado == ACHADO:
        slug = chave_forte(texto("url_perfil") or "")
        if slug is None:
            erros.append(f"linha {numero}: 'achado' exige url_perfil de um perfil do LinkedIn (linkedin.com/in/...)")
        nome, cargo, empresa = texto("nome"), texto("cargo_atual"), texto("empresa_atual")
        for coluna, valor in (("nome", nome), ("cargo_atual", cargo), ("empresa_atual", empresa)):
            if valor is None:
                erros.append(f"linha {numero}: 'achado' exige {coluna}")
            elif len(valor) > cowork.TAMANHO_MAXIMO_CAMPO:
                erros.append(f"linha {numero}: {coluna} com mais de {cowork.TAMANHO_MAXIMO_CAMPO} caracteres")
        inicio, valido = _inicio(texto("no_cargo_desde"))
        if not valido:
            erros.append(f"linha {numero}: no_cargo_desde fora do formato AAAA-MM ou MM/AAAA")
    if erros:
        return None, erros
    return LinhaLevantamento(numero, data, int(tarefa), int(vaga), resultado, slug, nome, cargo, empresa, inicio), []


def validar_arquivo_levantamento(conn: Conexao, brutas: Sequence[dict[str, str]], *,
                                 relogio: Relogio) -> tuple[list[LinhaLevantamento], dict[int, Linha]]:
    validas: list[LinhaLevantamento] = []
    erros: list[str] = []
    for bruta in brutas:
        linha, problemas = validar_linha_levantamento(bruta)
        erros.extend(problemas)
        if linha is not None:
            validas.append(linha)
    if erros:
        raise cowork.ArquivoRecusado(f"{len(erros)} erro(s) de linha; nada gravado", erros)
    datas = {l.data for l in validas}
    if len(datas) != 1:
        raise cowork.ArquivoRecusado(f"o arquivo mistura datas ({', '.join(sorted(datas))}); um dia por arquivo")
    data = datas.pop()
    if date.fromisoformat(data) > relogio().date() + cowork.TOLERANCIA_DATA:
        raise cowork.ArquivoRecusado(f"o levantamento de {data} ainda não chegou: não se importa o futuro")
    pendentes = {int(r["ordem"]): r for r in conn.execute(
        "SELECT * FROM levantamentos WHERE data = ? AND estado = 'pendente'", (data,))}
    if not pendentes:
        raise cowork.ArquivoRecusado(f"não há levantamento em aberto para {data} (já importado ou nunca gerado)")
    vistas: set[tuple[int, int]] = set()
    slugs: set[str] = set()
    for linha in validas:
        tarefa = pendentes.get(linha.tarefa)
        if tarefa is None:
            erros.append(f"linha {linha.numero}: a tarefa {linha.tarefa} não está em aberto no dia {data}")
            continue
        if linha.vaga > tarefa["vagas"]:
            erros.append(f"linha {linha.numero}: a tarefa {linha.tarefa} tem {tarefa['vagas']} vaga(s)")
        if (linha.tarefa, linha.vaga) in vistas:
            erros.append(f"linha {linha.numero}: a vaga {linha.vaga} da tarefa {linha.tarefa} aparece mais de uma vez")
        vistas.add((linha.tarefa, linha.vaga))
        if linha.slug is not None:
            if linha.slug in slugs:
                erros.append(f"linha {linha.numero}: o mesmo perfil aparece mais de uma vez")
            slugs.add(linha.slug)
    faltam = sorted(f"{o}/{v}" for o, t in pendentes.items() for v in range(1, t["vagas"] + 1) if (o, v) not in vistas)
    if faltam:
        erros.append(f"faltam {len(faltam)} vaga(s) do levantamento de {data} (tarefa/vaga): {', '.join(faltam)}")
    if erros:
        raise cowork.ArquivoRecusado("o arquivo não bate com o levantamento do dia; nada gravado", erros)
    return validas, pendentes


def _evidencia(conn: Conexao, pessoa_id: int, tarefa: Linha, linha: LinhaLevantamento, *, prova: str, trecho: str,
               url: str, rodada_id: int, agora: str) -> None:
    conn.execute(
        """
        INSERT INTO evidencias (pessoa_id, fonte, rodada_id, url, dominio, trecho, prova, forca, coletada_em,
                                fato_em, versao_regras, localizador, ref_origem)
        VALUES (?, ?, ?, ?, ?, ?, ?, (SELECT forca FROM fontes WHERE codigo = ?), ?, ?, ?, ?, ?)
        ON CONFLICT (chave_dedup) DO NOTHING
        """,
        (pessoa_id, cowork.FONTE_COWORK, rodada_id, url, "www.linkedin.com", trecho[:cowork.TAMANHO_MAXIMO_CAMPO],
         prova, cowork.FONTE_COWORK, agora, tarefa["data"], VERSAO_REGRAS,
         f"levantamento do Cowork de {tarefa['data']}, tarefa {tarefa['ordem']}, vaga {linha.vaga}",
         f"levantamento:{tarefa['id']}:{linha.vaga}"))


def _criar_pessoa(conn: Conexao, linha: LinhaLevantamento, agora: str) -> int:
    assert linha.nome and linha.cargo and linha.empresa and linha.slug
    classificacao = classificar_papel(linha.cargo)
    marcas = [{"categoria": m.categoria, "termo": m.termo, "campo": m.campo, "atual": m.atual}
              for m in marcar(TituloLinkedIn(linha.nome, linha.cargo, linha.empresa, False), None).marcas]
    pessoa_id = int(conn.execute(
        "INSERT INTO pessoas (nome, nome_canonico, cargo, cargo_fonte, empresa, papel, funcoes, marcas, status, "
        "criado_em, atualizado_em, cargo_conferido_em) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?) RETURNING id",
        (linha.nome, normalizar_nome(linha.nome), linha.cargo, cowork.FONTE_COWORK, linha.empresa,
         classificacao.papel.value, json.dumps(sorted(classificacao.funcoes)), json.dumps(marcas, ensure_ascii=False),
         Status.EM_ANALISE.value, agora, agora, agora)).fetchone()[0])
    conn.execute("INSERT INTO identificadores (pessoa_id, tipo, valor, versao_chave, fonte, desde) "
                 "VALUES (?, ?, ?, ?, ?, ?)",
                 (pessoa_id, TIPO_CHAVE_FORTE, linha.slug, VERSAO_CHAVE, cowork.FONTE_COWORK, agora))
    nota = nota_a_partir_do_banco(conn, pessoa_id)
    conn.execute("UPDATE pessoas SET nota = ?, nota_detalhe = ?, nota_versao = ? WHERE id = ?",
                 (nota.total, nota.detalhe_json(), nota.versao, pessoa_id))
    return pessoa_id


def _decidir_status(conn: Conexao, pessoa_id: int, lista: Lista, id_lista: int, *, relogio: Relogio, agora: str,
                    balanco: cowork.Balanco) -> None:
    """Confirma pela conferência do Cowork, salvo veto, cargo ou rótulo; a regra da lista decide."""
    atual = conn.execute("SELECT pl.status, pl.motivo, p.confirmado_em FROM pessoa_lista pl "
                         "JOIN pessoas p ON p.id = pl.pessoa_id WHERE pl.pessoa_id = ? AND pl.lista_id = ?",
                         (pessoa_id, id_lista)).fetchone()
    status = Status(atual["status"])
    if status not in cowork.STATUS_A_CONFIRMAR:
        balanco("status_mantido")
        return
    pessoa = carregar_para_fila(conn, pessoa_id, lista)
    eleg = elegivel_para_abordar(pessoa, lista, relogio=relogio)
    if any(CATEGORIA[m] in CATEGORIAS_QUE_NAO_CONFIRMAM for m in eleg.disparados):
        decisao = status_a_gravar(status, eleg)
        if decisao is not None and (decisao[0].value, decisao[1].value if decisao[1] else None) != (
                atual["status"], atual["motivo"]):
            mudar_status_na_lista(conn, pessoa_id, id_lista, decisao[0], decisao[1],
                                  "levantamento do Cowork" if decisao[1] else None, agora)
        balanco("nao_confirmados_pela_regra_da_lista")
        return
    em_outra_lista = conn.execute("SELECT 1 FROM pessoa_lista WHERE pessoa_id = ? AND lista_id <> ? LIMIT 1",
                                  (pessoa_id, id_lista)).fetchone()
    if atual["confirmado_em"] is None and em_outra_lista is not None:
        # A data de confirmação é da pessoa: confirmar aqui pularia a
        # confirmação da formação na outra lista. Fica qualificada até lá.
        if status != Status.QUALIFICADO:
            mudar_status_na_lista(conn, pessoa_id, id_lista, Status.QUALIFICADO, None, None, agora)
        balanco("aguardam_confirmacao_da_outra_lista")
        return
    mudar_status_na_lista(conn, pessoa_id, id_lista, Status.CONFIRMADO, None, None, agora)
    balanco("confirmados")


class ImportarLevantamento:
    """Importa o resultado do levantamento do dia: tudo ou nada, numa transação só."""

    nome = cowork.ETAPA_CONFIRMACAO

    def __init__(self, caminho: Path) -> None:
        self.caminho = Path(caminho)
        self.erros: tuple[str, ...] = ()
        self.resultado: dict[str, int] = {}
        self.data: str | None = None

    def escopo(self, ctx: Contexto) -> str:
        return f"cowork_levantamento;arquivo={self.caminho.name}"

    def planejar(self, ctx: Contexto) -> Plano:  # pragma: no cover - a CLI simula numa cópia
        return Plano([f"importaria {self.caminho.name}"])

    def executar(self, ctx: Contexto, rodada_id: int, c: Contadores) -> StatusRodada:
        conn = ctx.conn
        agora = agora_iso(ctx.relogio)
        try:
            linhas, pendentes = validar_arquivo_levantamento(conn, ler_arquivo_levantamento(self.caminho),
                                                             relogio=ctx.relogio)
        except cowork.ArquivoRecusado as exc:
            self.erros = exc.erros
            raise
        self.data = linhas[0].data
        balanco = cowork.Balanco()
        achadas: Counter[int] = Counter()
        with transacao(conn):
            for linha in linhas:
                c.buscados += 1
                tarefa = pendentes[linha.tarefa]
                if linha.resultado == NAO_ACHADO:
                    balanco("vagas_sem_pessoa")
                    c.duplicados += 1
                    continue
                assert linha.slug is not None
                if tem_lapide(conn, TIPO_CHAVE_FORTE, linha.slug, ctx.segredo):
                    c.descartar(Motivo.LAPIDE)
                    continue
                self._pessoa(conn, ctx, rodada_id, tarefa, linha, agora, c, balanco)
                achadas[linha.tarefa] += 1
            for ordem, tarefa in pendentes.items():
                n = achadas[ordem]
                conn.execute("UPDATE levantamentos SET estado = ?, achadas = ?, rodada_id = ?, concluido_em = ? "
                             "WHERE id = ? AND estado = 'pendente'",
                             ("concluido" if n else "sem_resultado", n, rodada_id, agora, tarefa["id"]))
                balanco("empresas_com_pessoa" if n else "empresas_sem_resultado")
            destinos = c.novos + c.alterados + c.duplicados + c.descartados
            if destinos != c.buscados:
                raise RuntimeError(f"contadores não fecham: {destinos} destinos para {c.buscados} linhas")
            self.resultado = dict(sorted(balanco.contagem.items()))
            mesclar_na_rodada(conn, rodada_id, {"data": json.dumps(self.data, ensure_ascii=False),
                                                "resultado": json.dumps(self.resultado, sort_keys=True)})
        return StatusRodada.OK

    def _pessoa(self, conn: Conexao, ctx: Contexto, rodada_id: int, tarefa: Linha, linha: LinhaLevantamento,
                agora: str, c: Contadores, balanco: cowork.Balanco) -> None:
        assert linha.slug and linha.cargo and linha.empresa
        existente = conn.execute("SELECT pessoa_id FROM identificadores WHERE tipo = ? AND valor = ?",
                                 (TIPO_CHAVE_FORTE, linha.slug)).fetchone()
        if existente is None:
            pessoa_id = _criar_pessoa(conn, linha, agora)
            c.novos += 1
            balanco("pessoas_novas")
        else:
            pessoa_id = int(existente[0])
            # Quem já está no banco: o Cowork acabou de ver o perfil, então o
            # cargo e a empresa entram como na reconfirmação.
            cowork._atualizar_cargo(conn, pessoa_id, linha.cargo, linha.empresa, agora)
            conn.execute("UPDATE pessoas SET nome = coalesce(nome, ?), nome_canonico = coalesce(nome_canonico, ?), "
                         "cargo_conferido_em = ?, atualizado_em = ? WHERE id = ?",
                         (linha.nome, normalizar_nome(linha.nome or ""), agora, agora, pessoa_id))
            c.alterados += 1
            balanco("pessoas_ja_no_banco")
        url = cowork.url_do_perfil(linha.slug)
        _evidencia(conn, pessoa_id, tarefa, linha, prova="cargo", trecho=linha.cargo, url=url, rodada_id=rodada_id,
                   agora=agora)
        _evidencia(conn, pessoa_id, tarefa, linha, prova="empresa", trecho=linha.empresa, url=url,
                   rodada_id=rodada_id, agora=agora)
        gravar_vinculo(conn, pessoa_id, int(tarefa["empresa_id"]), cargo=linha.cargo, empresa_texto=linha.empresa,
                       inicio=linha.inicio, fonte=cowork.FONTE_COWORK, rodada_id=rodada_id, agora=agora)
        id_lista = int(tarefa["lista_id"])
        conn.execute("INSERT INTO pessoa_lista (pessoa_id, lista_id, status, atualizado_em) VALUES (?, ?, ?, ?) "
                     "ON CONFLICT (pessoa_id, lista_id) DO NOTHING",
                     (pessoa_id, id_lista, Status.EM_ANALISE.value, agora))
        _decidir_status(conn, pessoa_id, LISTA_WARM_LEADS, id_lista, relogio=ctx.relogio, agora=agora,
                        balanco=balanco)
