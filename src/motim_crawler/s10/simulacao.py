"""Simulação do S10: lê as fontes, classifica, junta e conta. Não grava em banco.

Produz um relatório em Markdown e o lote no formato que a função
``banco_central.s10_carga`` recebe. Fonte que falha aparece no relatório com o
motivo: erro de fonte nunca vira "nenhuma matéria".
"""

from __future__ import annotations

from collections import Counter
from dataclasses import dataclass, field
from datetime import date, timedelta

from motim_crawler.s10 import VERSAO_REGRA, brave_news, leitura_ia
from motim_crawler.s10.cliente import LIDA, ClienteFeeds
from motim_crawler.s10.config import ConfigS10
from motim_crawler.s10.cvm import CvmLayout, ler_ipe
from motim_crawler.s10.dedup import Lida, Operacao, juntar
from motim_crawler.s10.feeds import FeedIlegivel, Materia, ler_feed, ler_google_news, url_google_news
from motim_crawler.s10.regra import MA, ler_materia
from motim_crawler.s10.texto import nome_chave, para_o_log, url_chave

FAIXAS_IDADE = ((7, "1. até 7 dias"), (30, "2. de 8 a 30 dias"), (60, "3. de 31 a 60 dias"), (90, "4. de 61 a 90 dias"),
                (365, "5. de 91 a 365 dias"))
ULTIMA_FAIXA = "6. mais de 365 dias"
# O que cada subtipo vira antes da qualificação de ICP (aba Tipos de rodada).
ACAO = {"anjo": "acompanhar", "pre_semente": "acompanhar", "semente": "acompanhar", "serie_a": "abordar",
        "serie_b": "abordar", "serie_c_mais": "abordar", "crescimento": "abordar", "private_equity": "abordar",
        "corporate": "abordar se houver parceria", "divida": "registrar", "abertura_capital": "registrar",
        "ma_aquisicao": "abordar", "ma_fusao": "abordar", None: "revisar"}


def faixa_idade(dias: int) -> str:
    return next((nome for teto, nome in FAIXAS_IDADE if dias <= teto), ULTIMA_FAIXA)


def janela_dias(familia: str) -> int:
    return 60 if familia == MA else 30


@dataclass(frozen=True)
class SituacaoFonte:
    fonte: str
    pedidos: int
    lidos: int
    materias: int
    falhas: tuple[str, ...] = ()


@dataclass
class Resultado:
    hoje: date
    dias: int
    fontes: list[SituacaoFonte] = field(default_factory=list)
    lidas: list[Lida] = field(default_factory=list)
    operacoes: list[Operacao] = field(default_factory=list)
    sobra: list[Lida] = field(default_factory=list)
    ia: leitura_ia.SituacaoIA | None = None

    @property
    def houve_falha(self) -> bool:
        return any(f.falhas for f in self.fontes)

    @property
    def nada_lido(self) -> bool:
        return not any(f.lidos for f in self.fontes)


def _meses(desde: date, hoje: date) -> list[tuple[date, date]]:
    """Janelas de até 31 dias, da mais antiga para a mais nova, cobrindo o período.

    Na consulta cada janela vai com um dia de folga de cada lado, porque não está
    confirmado se os filtros de data da busca incluem o próprio dia. A matéria
    repetida entre duas janelas sai na junção por URL.
    """
    janelas, inicio = [], desde
    while inicio <= hoje:
        fim = min(inicio + timedelta(days=30), hoje)
        janelas.append((inicio, fim))
        inicio = fim + timedelta(days=1)
    return janelas


def coletar(cliente: ClienteFeeds, config: ConfigS10, *, hoje: date, dias: int) -> tuple[list[Materia], list[SituacaoFonte]]:
    desde = hoje - timedelta(days=dias)
    materias: list[Materia] = []
    situacoes: list[SituacaoFonte] = []

    for portal in config.portais:
        resposta = cliente.ler(portal.url)
        if resposta.desfecho != LIDA:
            situacoes.append(SituacaoFonte(portal.codigo, 1, 0, 0, (f"{resposta.desfecho}: {resposta.detalhe}",)))
            continue
        try:
            itens = ler_feed(resposta.corpo, fonte=portal.codigo, veiculo=portal.veiculo)
        except FeedIlegivel as exc:
            situacoes.append(SituacaoFonte(portal.codigo, 1, 0, 0, (f"feed ilegível: {exc}",)))
            continue
        materias.extend(itens)
        situacoes.append(SituacaoFonte(portal.codigo, 1, 1, len(itens)))

    if config.google_news_ligada:
        pedidos = lidos = achadas = 0
        falhas: Counter[str] = Counter()
        for termo in config.termos:
            for inicio, fim in _meses(desde, hoje):
                pedidos += 1
                resposta = cliente.ler(url_google_news(termo, desde=inicio - timedelta(days=1), ate=fim + timedelta(days=1)))
                if resposta.desfecho != LIDA:
                    falhas[f"{resposta.desfecho}: {resposta.detalhe}"] += 1
                    continue
                try:
                    itens = ler_google_news(resposta.corpo, consulta=termo)
                except FeedIlegivel as exc:
                    falhas[f"feed ilegível: {exc}"] += 1
                    continue
                lidos += 1
                achadas += len(itens)
                materias.extend(itens)
        situacoes.append(SituacaoFonte("google_news", pedidos, lidos, achadas,
                                       tuple(f"{motivo} ({n} pedidos)" for motivo, n in falhas.most_common())))

    if config.brave_ligada:
        itens, sb = brave_news.buscar(cliente.transporte, config.termos, desde=desde, ate=hoje, quantos=config.brave_quantos,
                                      teto_consultas=config.brave_teto_consultas, user_agent=cliente.user_agent,
                                      timeout=cliente.timeout, dormir=cliente.dormir)
        materias.extend(itens)
        if sb.sem_chave:
            # Sem a chave (é o caso do Actions), a fonte não roda: não é falha da fonte.
            situacoes.append(SituacaoFonte(f"{brave_news.FONTE} (sem a chave {brave_news.VARIAVEL_TOKEN}: não rodou)", 0, 0, 0))
        else:
            falhas_brave = tuple(sb.falhas) + ((f"{sb.pendentes} termos pendentes",) if sb.pendentes else ())
            situacoes.append(SituacaoFonte(brave_news.FONTE, sb.pedidos, sb.lidos, sb.materias, falhas_brave))

    if config.cvm_ligada:
        pedidos = lidos = achadas = 0
        falhas_cvm: list[str] = []
        for ano in range(desde.year, hoje.year + 1):
            pedidos += 1
            resposta = cliente.ler(config.cvm_url.format(ano=ano), teto_bytes=config.cvm_teto_bytes)
            if resposta.desfecho != LIDA:
                falhas_cvm.append(f"{ano}: {resposta.desfecho}: {resposta.detalhe}")
                continue
            try:
                itens = ler_ipe(resposta.corpo, config.cvm_layout, ano=ano, desde=desde)
            except CvmLayout as exc:
                falhas_cvm.append(f"{ano}: layout: {exc}")
                continue
            lidos += 1
            achadas += len(itens)
            materias.extend(itens)
        situacoes.append(SituacaoFonte("cvm", pedidos, lidos, achadas, tuple(falhas_cvm)))

    # A mesma matéria pode vir do feed do portal e da busca: fica a primeira.
    unicas: dict[str, Materia] = {}
    for materia in materias:
        if materia.publicado_em is None or desde <= materia.publicado_em <= hoje:
            unicas.setdefault(url_chave(materia.url), materia)
    return list(unicas.values()), situacoes


def classificar(materias: list[Materia], config: ConfigS10) -> list[Lida]:
    da_lista = {p.codigo for p in config.portais} | {"cvm"}
    lidas = []
    for materia in materias:
        # O registro oficial traz a empresa à parte: a regra lê só o assunto.
        titulo = materia.trecho if materia.fonte == "cvm" else materia.titulo
        lidas.append(Lida(materia, ler_materia(titulo, "" if materia.fonte == "cvm" else materia.trecho, config.faixas),
                          materia.fonte in da_lista))
    return lidas


def simular(cliente: ClienteFeeds, config: ConfigS10, *, hoje: date, dias: int, cliente_ia=None,
            ia_sem_chave: bool = False) -> Resultado:
    materias, situacoes = coletar(cliente, config, hoje=hoje, dias=dias)
    lidas = classificar(materias, config)
    ia = None
    if config.ia_ligada:
        lidas, ia = leitura_ia.revisar(lidas, cliente_ia, tamanho_lote=config.ia_tamanho_lote,
                                       teto_chamadas=config.ia_teto_chamadas, sem_chave=ia_sem_chave)
    operacoes, sobra = juntar(lidas)
    return Resultado(hoje, dias, situacoes, lidas, operacoes, sobra, ia)


def _partes(operacao: Operacao) -> list[dict]:
    cnpj = next((l.materia.cnpj for l in operacao.lidas if l.materia.cnpj), None)
    principal = {"nome": operacao.empresa} | ({"cnpj": cnpj} if cnpj else {})
    if operacao.familia != MA:
        return [principal | {"papel": "captou"}]
    # Contraparte cujo nome não vira chave (alfabeto não latino) não vai como parte: duas delas
    # cairiam na mesma chave. A matéria continua no lote, com o título.
    outra = operacao.contraparte if operacao.contraparte and nome_chave(operacao.contraparte) else None
    if operacao.subtipo == "ma_fusao":
        partes = [principal | {"papel": "fusao"}]
        return partes + ([{"papel": "fusao", "nome": outra}] if outra else [])
    partes = [principal | {"papel": "comprada"}]
    return partes + ([{"papel": "compradora", "nome": outra}] if outra else [])


def montar_lote(resultado: Resultado, lote: str) -> dict:
    """O lote da função ``banco_central.s10_carga``: operações com as partes e todas as matérias lidas."""
    chave_da_materia: dict[str, str] = {}
    operacoes = []
    for operacao in resultado.operacoes:
        com_valor = operacao.primeira_com_valor
        # Investidor com cara de pessoa física não leva o nome: entra como "investidores-anjo".
        investidor = operacao.contraparte if operacao.familia != MA else None
        if not investidor and operacao.familia != MA and operacao.investidor_pessoa:
            investidor = "investidores-anjo"
        operacoes.append({
            "chave": operacao.chave, "familia": operacao.familia, "empresa_chave": operacao.empresa_chave,
            "subtipo": operacao.subtipo,
            "classificacao_origem": operacao.origem, "inferido_por": operacao.inferido_por,
            "confianca": operacao.confianca, "tipo_dito": operacao.tipo_dito,
            "revisao_motivo": operacao.revisao_motivo,
            "data_primeira_materia": operacao.data_primeira_materia.isoformat(),
            "valor": com_valor.valor if com_valor else None, "moeda": com_valor.moeda if com_valor else None,
            "valor_brl": com_valor.valor_brl if com_valor else None,
            "investidores": [investidor] if investidor else [], "investidor_lider": None,
            "extensao": operacao.extensao, "regra_versao": VERSAO_REGRA, "partes": _partes(operacao)})
        for lida in operacao.lidas:
            chave_da_materia[url_chave(lida.materia.url)] = operacao.chave
    materias = []
    for lida in resultado.lidas:
        m, chave = lida.materia, url_chave(lida.materia.url)
        materias.append({
            "fonte": m.fonte, "descoberta": m.descoberta, "url": m.url, "url_chave": chave, "veiculo": m.veiculo,
            "titulo": m.titulo, "trecho": m.trecho, "publicado_em": m.publicado_em.isoformat() if m.publicado_em else None,
            "publicado_em_origem": m.publicado_em_origem, "consulta": m.consulta, "leitura": lida.leitura.leitura,
            "leitura_motivo": lida.leitura.motivo, "operacao_chave": chave_da_materia.get(chave)})
    # Quem gravou não vai no lote: a função de carga usa um autor fixo.
    return {"lote": lote, "operacoes": operacoes, "materias": materias}


def _tabela(cabecalho: list[str], linhas: list[list[object]]) -> list[str]:
    """Toda célula passa pelo saneamento: nome de empresa, link e motivo de falha vêm de fora."""
    saida = ["| " + " | ".join(cabecalho) + " |", "|" + "---|" * len(cabecalho)]
    return saida + ["| " + " | ".join(para_o_log(c) for c in linha) + " |" for linha in linhas]


def _valor(operacao: Operacao) -> str:
    com_valor = operacao.primeira_com_valor
    if not com_valor:
        return ""
    simbolo = {"BRL": "R$", "USD": "US$", "EUR": "EUR"}.get(com_valor.moeda, com_valor.moeda)
    milhoes = com_valor.valor / 1e6
    texto = f"{milhoes / 1000:.1f} bi" if milhoes >= 1000 else (f"{milhoes:.1f} mi" if milhoes >= 1 else f"{com_valor.valor / 1e3:.0f} mil")
    return f"{simbolo} {texto}".replace(".", ",") + (" (diverge)" if operacao.valor_divergente else "")


def relatorio(resultado: Resultado, *, limite_lista: int = 150) -> str:
    """O relatório da simulação, em Markdown.

    Traz só a empresa principal de cada operação (quem captou ou foi comprada),
    o tipo, o valor, a data e o link. Não traz título de matéria nem a
    contraparte, que podem citar nome de pessoa: o relatório vai para o resumo,
    para o log e para o artefato do GitHub Actions. O que vem de fora (empresa,
    link, motivo de falha) entra pelo ``para_o_log``, nunca cru.
    """
    r, hoje = resultado, resultado.hoje
    idade = lambda o: (hoje - o.data_primeira_materia).days  # noqa: E731
    na_janela = [o for o in r.operacoes if idade(o) <= janela_dias(o.familia)]
    leituras = Counter(l.leitura.leitura for l in r.lidas)
    linhas = [f"# S10: simulação da captação de investimento e M&A", "",
              f"Rodada de {hoje:%d/%m/%Y}, olhando {r.dias} dias para trás. Regra {VERSAO_REGRA}. Nada foi gravado em banco.",
              "", "## Fontes", ""]
    linhas += _tabela(["Fonte", "Pedidos", "Lidos", "Matérias", "Falhas"],
                      [[f.fonte, f.pedidos, f.lidos, f.materias, "; ".join(f.falhas) or "nenhuma"] for f in r.fontes])
    linhas += ["", "## Matérias", ""]
    linhas += _tabela(["Leitura", "Matérias"], [[nome, leituras.get(nome, 0)] for nome in ("operacao", "boato", "fora_do_tema", "sem_trecho")]
                      + [["sem data, sem empresa identificada ou com nome que não vira chave (para revisão)", len(r.sobra)]])
    por_origem = Counter(l.materia.publicado_em_origem for l in r.lidas)
    linhas += ["", "Data da matéria: " + ", ".join(f"{n} por {origem}" for origem, n in por_origem.most_common()) + "."]
    if r.ia is not None:
        ia = r.ia
        linhas += ["", "## Leitura por IA (matérias da Brave)", ""]
        if not ia.alvo:
            linhas += ["Nenhuma matéria da Brave nesta rodada."]
        elif ia.sem_chave:
            linhas += [f"Não rodou: sem a chave da API ({ia.alvo} matérias ficaram com a leitura da regra)."]
        else:
            linhas += [f"Modelo {para_o_log(ia.modelo)}. {ia.alvo} matérias, {ia.chamadas} chamadas, {ia.lidas} lidas pela IA, "
                       f"{ia.mudou_leitura} com a leitura mudada (operação, boato ou fora do tema), {ia.invalidas} "
                       f"respostas inválidas e {ia.pendentes} pendentes, que ficaram com a leitura da regra. "
                       f"Tokens: {ia.tokens_entrada} de entrada e {ia.tokens_saida} de saída."]
            if ia.falhas:
                linhas += ["Falhas: " + para_o_log("; ".join(ia.falhas)) + "."]

    linhas += ["", "## Operações por tipo e por idade", "",
               f"{len(r.operacoes)} operações únicas, {len(na_janela)} dentro da janela (30 dias; M&A, 60).", ""]
    faixas = [nome for _, nome in FAIXAS_IDADE] + [ULTIMA_FAIXA]
    contagem = Counter((o.subtipo or "sem subtipo", faixa_idade(idade(o))) for o in r.operacoes)
    subtipos = sorted({s for s, _ in contagem}, key=lambda s: -sum(contagem[(s, f)] for f in faixas))
    linhas += _tabela(["Subtipo", "Ação antes do ICP"] + [f.split(". ", 1)[1] for f in faixas] + ["Total"],
                      [[s, ACAO.get(None if s == "sem subtipo" else s, "revisar")] + [contagem[(s, f)] for f in faixas]
                       + [sum(contagem[(s, f)] for f in faixas)] for s in subtipos])
    confiancas = Counter(o.confianca for o in r.operacoes)
    linhas += ["", "Confiança: " + ", ".join(f"{confiancas.get(c, 0)} {c}" for c in ("alta", "media", "baixa")) + ". "
               f"Operações com duas ou mais matérias: {sum(len(o.lidas) > 1 for o in r.operacoes)}. "
               f"Com valor divergente entre matérias: {sum(o.valor_divergente for o in r.operacoes)}. "
               f"Com motivo de revisão (tipos que divergem ou chegam de matérias distantes): {sum(o.revisao_motivo is not None for o in r.operacoes)}."]

    linhas += ["", "## Operações na janela", ""]
    ordenadas = sorted(na_janela, key=lambda o: (idade(o), o.empresa.lower()))
    linhas += _tabela(["Empresa", "Subtipo", "Origem", "Confiança", "Valor", "Primeira matéria", "Idade", "Matérias", "Link"],
                      [[o.empresa, o.subtipo or "sem subtipo", o.origem, o.confianca, _valor(o),
                        f"{o.data_primeira_materia:%d/%m/%Y}", f"{idade(o)} dias", len(o.lidas), o.lidas[0].materia.url]
                       for o in ordenadas[:limite_lista]])
    if len(ordenadas) > limite_lista:
        linhas += ["", f"Lista cortada em {limite_lista} de {len(ordenadas)} operações."]
    linhas += ["", "## Limites desta leitura", "",
               "- O nome da empresa sai do título pela posição e pode vir errado ou faltar; matéria sem empresa não vira operação.",
               "- Nome com cara de pessoa não entra: a empresa fica sem identificar e a contraparte não aparece neste relatório. "
               "O filtro é uma lista de prenomes comuns e de cargos. Passam o prenome raro, o prenome sozinho e o sobrenome sozinho."]
    return "\n".join(linhas) + "\n"
