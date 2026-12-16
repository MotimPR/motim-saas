"""O painel do monitor de GEO: um arquivo HTML, sem nenhuma requisição externa.

``montar_dados`` lê todas as rodadas gravadas de uma marca e devolve um
dicionário serializável em JSON com tudo que a tela mostra. ``montar_html``
embute esse JSON numa página só. A estatística e a agregação ficam aqui, no
Python, testadas; o JavaScript da página só desenha e filtra.

A leitura reaproveita ``leitura.celulas_da_rodada`` (dedupe por marca,
pergunta e motor, valendo a primeira linha) e as regras de ``leitura.placar``
(recusada fora do denominador), para o painel e o comando ``resumo`` darem o
mesmo número.

A série usa só as rodadas sem sufixo. Rodada com sufixo é teste manual e
aparece só na saúde da coleta.
"""

from __future__ import annotations

import base64
import json
import re
import tomllib
from collections import Counter, defaultdict
from collections.abc import Iterable
from dataclasses import dataclass, field
from datetime import date, datetime, timedelta
from pathlib import Path
from urllib.parse import parse_qsl, urlencode, urlsplit

from motim_crawler.geo import estatistica as est
from motim_crawler.geo import leitura
from motim_crawler.geo.mencao import dominio_casa, dominio_de, posicoes
from motim_crawler.geo.pool import Pool
from motim_crawler.geo.rodadas import listar_rodadas
from motim_crawler.relogio import Relogio, iso

VERSAO_DADOS = 1
REDIRECIONADOR_GEMINI = "vertexaisearch.cloud.google.com"
JANELAS = ("ultima", "4sem", "tudo")
FILTROS = ("sem_marca", "com_marca", "todas")
METRICAS = ("mencionada", "nas_fontes", "citada")
SOMA = "soma"  # o filtro "todos os motores", só para tabelas
DIAS_MEDIA_MOVEL = 5
POSICAO_MIN_APARICOES = 10
POSICAO_MIN_PRESENCA = 0.10
LIMITE_DOMINIOS = 120
LIMITE_LINKS = 150

TIPOS_DO_DICIONARIO = ("jornalismo", "sala_de_imprensa", "lista_ranking", "reputacao", "enciclopedia", "forum",
                       "video", "rede_social", "governo_academia")
TIPOS_DE_FONTE = ("site_proprio", "concorrente", *TIPOS_DO_DICIONARIO, "nao_classificado", "sem_dominio")
TIPOS_DE_LINK = ("materia", "conteudo_de_marca", "release")
_DOMINIO = re.compile(r"^[a-z0-9-]+(?:\.[a-z0-9-]+)+$")


class ErroPainel(ValueError):
    """Dado ou configuração que impede gerar o painel."""


class SemRodada(ErroPainel):
    """Nenhuma rodada legível: não há painel a gerar."""


# --------------------------------------------------------------------------- configuração


@dataclass(frozen=True)
class TiposDeFonte:
    versao: str
    dominios: dict[str, str]

    def tipo(self, host: str) -> str | None:
        melhor = None
        for dominio, tipo in self.dominios.items():
            if dominio_casa(host, (dominio,)) and (melhor is None or len(dominio) > len(melhor[0])):
                melhor = (dominio, tipo)
        return melhor[1] if melhor else None


def carregar_tipos(caminho: Path | str) -> TiposDeFonte:
    destino = Path(caminho)
    try:
        dados = tomllib.loads(destino.read_bytes().decode("utf-8"))
    except FileNotFoundError:
        raise ErroPainel(f"dicionário de tipos de fonte não encontrado em {destino}") from None
    except (UnicodeDecodeError, tomllib.TOMLDecodeError) as exc:
        raise ErroPainel(f"dicionário de tipos de fonte ilegível em {destino}: {exc}") from None
    sobram = set(dados) - {"versao", "dominios"}
    if sobram:
        raise ErroPainel(f"{destino.name}: chaves desconhecidas: {', '.join(sorted(sobram))}")
    versao = dados.get("versao")
    if not isinstance(versao, str) or not versao.strip():
        raise ErroPainel(f"{destino.name}: versao precisa ser texto não vazio")
    dominios = dados.get("dominios")
    if not isinstance(dominios, dict):
        raise ErroPainel(f"{destino.name}: falta a tabela [dominios]")
    for dominio, tipo in dominios.items():
        if not _DOMINIO.match(dominio) or dominio.startswith("www."):
            raise ErroPainel(f"{destino.name}: domínio inválido: {dominio!r} (minúsculas, sem http, sem www)")
        if tipo not in TIPOS_DO_DICIONARIO:
            raise ErroPainel(f"{destino.name}: tipo inválido para {dominio}: {tipo!r} "
                             f"(aceitos: {', '.join(TIPOS_DO_DICIONARIO)})")
    return TiposDeFonte(versao.strip(), dict(dominios))


@dataclass(frozen=True)
class LinkDePr:
    url: str
    veiculo: str
    tipo: str
    publicado: date
    titulo: str


def carregar_links(caminho: Path | str) -> tuple[LinkDePr, ...]:
    """O cadastro de links de PR da marca. Arquivo ausente é cadastro vazio; arquivo fora do formato é erro."""
    destino = Path(caminho)
    try:
        dados = tomllib.loads(destino.read_bytes().decode("utf-8"))
    except FileNotFoundError:
        return ()
    except (UnicodeDecodeError, tomllib.TOMLDecodeError) as exc:
        raise ErroPainel(f"cadastro de links ilegível em {destino}: {exc}") from None
    sobram = set(dados) - {"links"}
    if sobram:
        raise ErroPainel(f"{destino.name}: chaves desconhecidas: {', '.join(sorted(sobram))}")
    itens = dados.get("links", [])
    if not isinstance(itens, list):
        raise ErroPainel(f"{destino.name}: links precisa ser uma lista de [[links]]")
    chaves = {"url", "veiculo", "tipo", "publicado", "titulo"}
    saida, vistos = [], set()
    for i, item in enumerate(itens, 1):
        onde = f"{destino.name} link {i}"
        if not isinstance(item, dict):
            raise ErroPainel(f"{onde} precisa ser uma tabela")
        faltam, desconhecidas = chaves - set(item), set(item) - chaves
        if faltam:
            raise ErroPainel(f"{onde} sem as chaves: {', '.join(sorted(faltam))}")
        if desconhecidas:
            raise ErroPainel(f"{onde} com chaves desconhecidas: {', '.join(sorted(desconhecidas))}")
        url = item["url"]
        if not isinstance(url, str) or not url.startswith(("http://", "https://")) or not dominio_de(url):
            raise ErroPainel(f"{onde}: url precisa começar com http:// ou https:// e ter domínio")
        for campo in ("veiculo", "titulo"):
            if not isinstance(item[campo], str) or not item[campo].strip():
                raise ErroPainel(f"{onde}: {campo} precisa ser texto não vazio")
        if item["tipo"] not in TIPOS_DE_LINK:
            raise ErroPainel(f"{onde}: tipo precisa ser um de: {', '.join(TIPOS_DE_LINK)}")
        publicado = item["publicado"]
        if isinstance(publicado, datetime) or not isinstance(publicado, date):
            raise ErroPainel(f"{onde}: publicado precisa ser uma data sem aspas (AAAA-MM-DD)")
        chave = chave_de_url(url)
        if chave in vistos:
            raise ErroPainel(f"{onde}: link repetido no cadastro")
        vistos.add(chave)
        saida.append(LinkDePr(url.strip(), item["veiculo"].strip(), item["tipo"], publicado, item["titulo"].strip()))
    return tuple(saida)


def chave_de_url(url: str) -> str:
    """A mesma chave que a coleta usa para não repetir uma página: domínio, caminho e consulta sem utm_."""
    try:
        partes = urlsplit(url.strip())
    except ValueError:
        return url
    consulta = urlencode([(k, v) for k, v in parse_qsl(partes.query, keep_blank_values=True)
                          if not k.lower().startswith("utm_")])
    return f"{dominio_de(url)}{partes.path.rstrip('/')}?{consulta}"


# --------------------------------------------------------------------------- leitura


@dataclass
class Fonte:
    host: str          # domínio real; vazio quando não há domínio legível
    tipo: str
    citada: bool
    url: str
    titulo: str
    chave: str | None  # chave do link; None para o redirecionador do Gemini


@dataclass
class Registro:
    dia: str
    pid: str
    motor: str
    linha: dict
    recusada: bool
    mencionada: bool
    nas_fontes: bool
    citada: bool
    link_pr: bool
    concorrentes: tuple[str, ...]
    posicoes: dict[str, int]
    fontes: list[Fonte] = field(default_factory=list)
    celula: leitura.Celula | None = None

    @property
    def modelo(self) -> str:
        return str(self.linha.get("modelo") or self.linha.get("modelo_pedido") or "?")


def _host_da_fonte(fonte: dict) -> tuple[str, bool]:
    """O domínio real e se a URL é o redirecionador do Gemini (o domínio vem no título)."""
    url = str(fonte.get("url") or "")
    host_url = dominio_de(url)
    redirecionador = host_url == REDIRECIONADOR_GEMINI
    host = str(fonte.get("dominio") or "") or host_url
    if host == REDIRECIONADOR_GEMINI:
        host = ""
    return host.lower(), redirecionador


def _tipo(host: str, pool: Pool, tipos: TiposDeFonte) -> str:
    if not host:
        return "sem_dominio"
    if dominio_casa(host, pool.marca.dominios):
        return "site_proprio"
    if any(dominio_casa(host, c.dominios) for c in pool.concorrentes if c.dominios):
        return "concorrente"
    return tipos.tipo(host) or "nao_classificado"


def _registro(dia: str, celula: leitura.Celula, pool: Pool, tipos: TiposDeFonte, links: set[str]) -> Registro:
    linha = celula.linha
    fontes = []
    for bruta in linha.get("fontes") or []:
        if not isinstance(bruta, dict):
            continue
        host, redirecionador = _host_da_fonte(bruta)
        url = str(bruta.get("url") or "")
        fontes.append(Fonte(host, _tipo(host, pool, tipos), bool(bruta.get("citada")), url,
                            str(bruta.get("titulo") or ""), None if redirecionador else chave_de_url(url)))
    com_link = any(f.chave in links for f in fontes if f.chave)
    return Registro(
        dia=dia, pid=linha["prompt_id"], motor=linha["motor"], linha=linha,
        recusada=linha.get("desfecho") == "recusada", mencionada=celula.mencionada,
        nas_fontes=celula.marca.nas_fontes, citada=celula.marca.citada,
        link_pr=celula.mencionada and com_link,
        concorrentes=tuple(m.nome for m in celula.concorrentes),
        posicoes={m.nome: m.posicao for m in celula.mencoes if m.posicao is not None},
        fontes=fontes, celula=celula)


# --------------------------------------------------------------------------- agregação


def _intervalo(registros: list[Registro], metrica: str, dias: int) -> dict:
    """Taxa de uma métrica sobre as respostas válidas. Um dia: Wilson. Mais de um dia: bootstrap por pergunta."""
    validos = [r for r in registros if not r.recusada]
    if dias <= 1:
        return est.wilson(sum(getattr(r, metrica) for r in validos), len(validos)).como_dict()
    por_pergunta: dict[str, list[int]] = defaultdict(lambda: [0, 0])
    for r in validos:
        par = por_pergunta[r.pid]
        par[0] += getattr(r, metrica)
        par[1] += 1
    return est.bootstrap_razao({k: (v[0], v[1]) for k, v in por_pergunta.items()}).como_dict()


def _por_pergunta(registros: Iterable[Registro], metrica: str) -> dict[str, tuple[int, int]]:
    contas: dict[str, list[int]] = defaultdict(lambda: [0, 0])
    for r in registros:
        if r.recusada:
            continue
        contas[r.pid][0] += getattr(r, metrica)
        contas[r.pid][1] += 1
    return {k: (v[0], v[1]) for k, v in contas.items()}


def _modelos(registros: Iterable[Registro]) -> list[str]:
    return sorted({r.modelo for r in registros})


def _maioria(valores: Iterable[str]) -> str:
    contagem = Counter(valores)
    return contagem.most_common(1)[0][0] if contagem else ""


def _dias_uteis_faltando(dias: list[str]) -> list[str]:
    if len(dias) < 2:
        return []
    presentes = set(dias)
    inicio, fim = date.fromisoformat(dias[0]), date.fromisoformat(dias[-1])
    faltam, atual = [], inicio
    while atual <= fim:
        if atual.weekday() < 5 and atual.isoformat() not in presentes:
            faltam.append(atual.isoformat())
        atual += timedelta(days=1)
    return faltam


class _Base:
    """Os registros da série, indexados, com os recortes de janela, filtro e motor."""

    def __init__(self, registros: list[Registro], dias: list[str], motores: list[str],
                 grupos: dict[str, set[str]]) -> None:
        self.registros = registros
        self.dias = dias
        self.motores = motores
        self.grupos = grupos
        ultimo = date.fromisoformat(dias[-1])
        corte = (ultimo - timedelta(days=28)).isoformat()
        corte_anterior = (ultimo - timedelta(days=56)).isoformat()
        self.janelas = {
            "ultima": [dias[-1]],
            "4sem": [d for d in dias if d > corte],
            "tudo": list(dias),
        }
        self.anteriores = {
            "ultima": dias[-2:-1],
            "4sem": [d for d in dias if corte_anterior < d <= corte],
            "tudo": [],
        }
        self._por_dia: dict[str, list[Registro]] = defaultdict(list)
        for r in registros:
            self._por_dia[r.dia].append(r)

    def recorte(self, dias: Iterable[str], filtro: str, motor: str) -> list[Registro]:
        perguntas = self.grupos[filtro]
        saida = []
        for dia in dias:
            for r in self._por_dia.get(dia, ()):
                if r.pid in perguntas and (motor == SOMA or r.motor == motor):
                    saida.append(r)
        return saida


def _insuficiente_comparacao(base: _Base, janela: str) -> str | None:
    if janela == "tudo":
        return "sem janela anterior: a janela já cobre toda a série"
    if janela == "ultima":
        return None if len(base.dias) >= 2 else "dados insuficientes: falta 1 rodada da série para comparar"
    if base.anteriores["4sem"]:
        return None
    primeiro = date.fromisoformat(base.dias[0])
    limite = date.fromisoformat(base.dias[-1]) - timedelta(days=28)
    falta = (primeiro - limite).days
    return (f"dados insuficientes: a janela anterior de 4 semanas ainda não tem rodada; faltam {falta} dias "
            "corridos de coleta")


def _visao_geral(base: _Base) -> dict:
    saida: dict = {}
    for janela in JANELAS:
        dias = base.janelas[janela]
        anteriores = base.anteriores[janela]
        falta = _insuficiente_comparacao(base, janela)
        saida[janela] = {}
        for filtro in FILTROS:
            saida[janela][filtro] = {}
            for motor in [*base.motores, SOMA]:
                atuais = base.recorte(dias, filtro, motor)
                validas = [r for r in atuais if not r.recusada]
                item: dict = {
                    "respostas": len(validas), "recusadas": len(atuais) - len(validas),
                    "dias": len({r.dia for r in atuais}), "modelos": _modelos(atuais),
                    "metricas": {m: _intervalo(atuais, m, len(dias)) for m in METRICAS},
                }
                comparacao: dict = {}
                if falta:
                    comparacao = {"insuficiente": falta}
                else:
                    antigos = base.recorte(anteriores, filtro, motor)
                    for metrica in METRICAS:
                        a, b = _por_pergunta(antigos, metrica), _por_pergunta(atuais, metrica)
                        pares = {k: (*a[k], *b[k]) for k in a.keys() & b.keys()}
                        dif = est.bootstrap_diferenca(pares)
                        if dif.estimativa is None:
                            comparacao[metrica] = {"insuficiente": "dados insuficientes: nenhuma pergunta com "
                                                                  "resposta nas duas janelas"}
                            continue
                        d = dif.como_dict()
                        d["significativa"] = dif.baixo > 0 or dif.alto < 0
                        d["anterior"] = {"dias": anteriores[0] if len(anteriores) == 1 else
                                         f"{anteriores[0]} a {anteriores[-1]}"}
                        comparacao[metrica] = d
                    modelos_antes, modelos_agora = _modelos(antigos), _modelos(atuais)
                    if antigos and modelos_antes != modelos_agora:
                        comparacao["aviso_modelo"] = (f"o modelo mudou entre as janelas ({', '.join(modelos_antes)} "
                                                      f"para {', '.join(modelos_agora)}): a comparação mistura "
                                                      "modelos")
                item["comparacao"] = comparacao
                saida[janela][filtro][motor] = item
    return saida


def _eventos(base: _Base) -> dict:
    por_motor: dict[str, list[dict]] = {}
    for motor in base.motores:
        lista, anterior = [], None
        for dia in base.dias:
            do_dia = [r.modelo for r in base.recorte([dia], "todas", motor)]
            if not do_dia:
                continue
            atual = _maioria(do_dia)
            if anterior is not None and atual != anterior:
                lista.append({"dia": dia, "tipo": "modelo", "texto": f"modelo: {anterior} para {atual}"})
            anterior = atual
        por_motor[motor] = lista
    gerais = []
    for campo, nome in (("pool_versao", "pool de perguntas"), ("config_versao", "configuração")):
        anterior = None
        for dia in base.dias:
            valores = [str(r.linha.get(campo) or "?") for r in base.recorte([dia], "todas", SOMA)]
            if not valores:
                continue
            atual = _maioria(valores)
            if anterior is not None and atual != anterior:
                gerais.append({"dia": dia, "tipo": campo, "texto": f"{nome}: {anterior} para {atual}"})
            anterior = atual
    return {"por_motor": por_motor, "gerais": gerais}


def _evolucao(base: _Base, eventos: dict, metricas: tuple[str, ...]) -> dict:
    saida: dict = {}
    for filtro in FILTROS:
        saida[filtro] = {}
        for motor in base.motores:
            trocas = {e["dia"] for e in eventos["por_motor"][motor]}
            por_dia = {dia: base.recorte([dia], filtro, motor) for dia in base.dias}
            pontos = []
            for dia in base.dias:
                registros = por_dia[dia]
                validos = [r for r in registros if not r.recusada]
                # Cada métrica do dia: [x, estimativa, baixo, alto] pelo Wilson.
                ponto = {"dia": dia, "n": len(validos), "recusadas": len(registros) - len(validos)}
                for metrica in metricas:
                    x = sum(getattr(r, metrica) for r in validos)
                    w = est.wilson(x, len(validos))
                    ponto[metrica] = [x, _r(w.estimativa), _r(w.baixo), _r(w.alto)]
                pontos.append(ponto)
            medias: dict = {}
            for metrica in metricas:
                serie: list = []
                for dia in base.dias:
                    validos = [r for r in por_dia[dia] if not r.recusada]
                    if dia in trocas:
                        serie.append(None)  # a média reinicia na troca de modelo
                    serie.append((sum(getattr(r, metrica) for r in validos), len(validos)))
                movel = est.media_movel(serie, DIAS_MEDIA_MOVEL)
                # Tira as posições de quebra para alinhar com os dias.
                alinhada = [valor for item, valor in zip(serie, movel) if item is not None]
                lista = []
                inicio_segmento = 0
                for i, dia in enumerate(base.dias):
                    if dia in trocas:
                        inicio_segmento = i
                    valor = alinhada[i]
                    if valor is None:
                        lista.append(None)
                        continue
                    janela_dias = base.dias[max(inicio_segmento, i - DIAS_MEDIA_MOVEL + 1):i + 1]
                    contas = _por_pergunta((r for d in janela_dias for r in por_dia[d]), metrica)
                    faixa = est.bootstrap_razao(contas)
                    # [estimativa, baixo, alto, x, n] da média móvel.
                    lista.append([_r(valor[0]), _r(faixa.baixo), _r(faixa.alto), valor[1], valor[2]])
                medias[metrica] = lista
            ultimo_segmento = len(base.dias) - max([base.dias.index(d) for d in trocas] or [0])
            falta = 0 if any(v is not None for v in medias[metricas[0]]) else DIAS_MEDIA_MOVEL - ultimo_segmento
            saida[filtro][motor] = {"pontos": pontos, "medias": medias, "falta_media": max(0, falta)}
    return saida


def _r(valor: float | None) -> float | None:
    return None if valor is None else round(valor, 4)


def _enxugar(objeto: object) -> object:
    """Arredonda os números da tela em 4 casas, para o arquivo ficar menor."""
    if isinstance(objeto, float):
        return round(objeto, 4)
    if isinstance(objeto, dict):
        return {k: _enxugar(v) for k, v in objeto.items()}
    if isinstance(objeto, (list, tuple)):
        return [_enxugar(v) for v in objeto]
    return objeto


def _classe(x: int, n: int) -> str:
    if n == 0:
        return "sem resposta"
    if x == 0:
        return "nunca"
    if x == n:
        return "sempre"
    return "às vezes"


def _perguntas(base: _Base, info: dict[str, dict]) -> tuple[list[dict], dict]:
    tabela = []
    mapa: dict[str, dict[str, str]] = {m: {} for m in base.motores}
    for pid in sorted(info):
        linha = dict(info[pid])
        por_janela: dict = {}
        for janela in JANELAS:
            por_janela[janela] = {}
            for motor in [*base.motores, SOMA]:
                registros = [r for r in base.recorte(base.janelas[janela], "todas", motor) if r.pid == pid]
                validos = [r for r in registros if not r.recusada]
                x = sum(r.mencionada for r in validos)
                ausentes = Counter(nome for r in validos if not r.mencionada for nome in r.concorrentes)
                intervalo = est.wilson(x, len(validos)).como_dict()
                intervalo["classe"] = _classe(x, len(validos))
                intervalo["recusadas"] = len(registros) - len(validos)
                intervalo["concorrentes_sem_marca"] = ausentes.most_common(6)
                por_janela[janela][motor] = intervalo
        linha["por_janela"] = por_janela
        recentes, consultas = {}, {}
        for motor in base.motores:
            registros = [r for r in base.recorte(base.dias, "todas", motor) if r.pid == pid]
            frequentes = Counter(c for r in registros for c in (r.linha.get("consultas") or []) if isinstance(c, str))
            consultas[motor] = frequentes.most_common(5)
            if registros:
                r = registros[-1]
                recentes[motor] = {
                    "dia": r.dia, "modelo": r.modelo, "desfecho": r.linha.get("desfecho"),
                    "texto": str(r.linha.get("texto") or ""), "mencionada": r.mencionada,
                    "consultas": [c for c in (r.linha.get("consultas") or []) if isinstance(c, str)],
                    "fontes": [{"url": f.url, "titulo": f.titulo, "dominio": f.host, "citada": f.citada,
                                "tipo": f.tipo} for f in r.fontes]}
            estados = []
            por_dia = {r.dia: r for r in registros}
            for dia in base.dias:
                r = por_dia.get(dia)
                estados.append("-" if r is None else "R" if r.recusada else "S" if r.mencionada else "N")
            mapa[motor][pid] = "".join(estados)
        linha["recentes"] = recentes
        linha["consultas_frequentes"] = consultas
        tabela.append(linha)
    return tabela, mapa


def _concorrentes(base: _Base, pool: Pool) -> dict:
    nomes = [pool.marca.nome, *(c.nome for c in pool.concorrentes)]
    saida: dict = {}
    for janela in JANELAS:
        saida[janela] = {}
        for filtro in FILTROS:
            saida[janela][filtro] = {}
            for motor in [*base.motores, SOMA]:
                validos = [r for r in base.recorte(base.janelas[janela], filtro, motor) if not r.recusada]
                total_por_pergunta: Counter = Counter()
                for r in validos:
                    total_por_pergunta[r.pid] += int(r.mencionada) + len(r.concorrentes)
                marcas = []
                for nome in nomes:
                    eh_marca = nome == pool.marca.nome
                    presente = [r for r in validos if (r.mencionada if eh_marca else nome in r.concorrentes)]
                    contas: Counter = Counter(r.pid for r in presente)
                    fatia = est.bootstrap_razao({pid: (contas[pid], total) for pid, total in total_por_pergunta.items()})
                    presenca = len(presente) / len(validos) if validos else None
                    lugares = [r.posicoes[nome] for r in presente if nome in r.posicoes]
                    if len(presente) >= POSICAO_MIN_APARICOES and presenca is not None and presenca > POSICAO_MIN_PRESENCA:
                        posicao: dict = {"media": round(sum(lugares) / len(lugares), 3), "n": len(lugares),
                                         "primeiro": sum(1 for p in lugares if p == 1)}
                    else:
                        posicao = {"insuficiente": f"amostra insuficiente: {len(presente)} aparições"
                                   + (f", {presenca:.0%} de presença" if presenca is not None else "")}
                    marcas.append({"nome": nome, "papel": "marca" if eh_marca else "concorrente",
                                   "aparicoes": len(presente), "respostas": len(validos),
                                   "fatia_de_mencoes": fatia.como_dict(), "posicao": posicao})
                saida[janela][filtro][motor] = {
                    "respostas": len(validos), "aparicoes_total": sum(total_por_pergunta.values()),
                    "sem_nenhuma_marca": sum(1 for r in validos if not r.mencionada and not r.concorrentes),
                    "marcas": marcas}
    return saida


def _fontes(base: _Base, pool: Pool, links: tuple[LinkDePr, ...], primeira_serie: str) -> dict:
    alvos = [(pool.marca.nome, "marca", pool.marca.dominios),
             *((c.nome, "concorrente", c.dominios) for c in pool.concorrentes if c.dominios)]
    mix: dict = {}
    fatias: dict = {}
    quadrantes: dict = {}
    dominios: dict = {}
    for janela in JANELAS:
        mix[janela], fatias[janela], quadrantes[janela], dominios[janela] = {}, {}, {}, {}
        for filtro in FILTROS:
            mix[janela][filtro], fatias[janela][filtro], quadrantes[janela][filtro] = {}, {}, {}
            for motor in [*base.motores, SOMA]:
                validos = [r for r in base.recorte(base.janelas[janela], filtro, motor) if not r.recusada]
                consultadas: Counter = Counter(f.tipo for r in validos for f in r.fontes)
                citadas: Counter = Counter(f.tipo for r in validos for f in r.fontes if f.citada)
                mix[janela][filtro][motor] = {
                    "tipos": {t: [consultadas[t], citadas[t]] for t in TIPOS_DE_FONTE if consultadas[t] or citadas[t]},
                    "total": [sum(consultadas.values()), sum(citadas.values())],
                    "respostas": len(validos)}
                linhas_fatia = []
                total_citacoes: Counter = Counter()
                for r in validos:
                    total_citacoes[r.pid] += sum(1 for f in r.fontes if f.citada)
                sem_dominio = sum(1 for r in validos for f in r.fontes if f.citada and not f.host)
                for nome, papel, doms in alvos:
                    contas: Counter = Counter()
                    for r in validos:
                        contas[r.pid] += sum(1 for f in r.fontes if f.citada and f.host and dominio_casa(f.host, doms))
                    fatia = est.bootstrap_razao({pid: (contas[pid], t) for pid, t in total_citacoes.items()})
                    linhas_fatia.append({"nome": nome, "papel": papel, "dominios": list(doms),
                                         "fatia_de_citacoes": fatia.como_dict()})
                fatias[janela][filtro][motor] = {"citacoes": sum(total_citacoes.values()),
                                                 "sem_dominio": sem_dominio, "linhas": linhas_fatia}
                a = sum(1 for r in validos if r.mencionada and r.citada)
                b = sum(1 for r in validos if r.mencionada and not r.citada)
                c = sum(1 for r in validos if not r.mencionada and r.citada)
                d = len(validos) - a - b - c
                quadrantes[janela][filtro][motor] = est.razao_de_chances(a, b, c, d).como_dict()
            # A tabela por domínio, com o filtro de perguntas e todos os motores na mesma linha.
            contagem: dict[str, dict] = {}
            for r in base.recorte(base.janelas[janela], filtro, SOMA):
                if r.recusada:
                    continue
                vistos: dict[str, bool] = {}
                for f in r.fontes:
                    if f.host:
                        vistos[f.host] = vistos.get(f.host, False) or f.citada
                for host, foi_citada in vistos.items():
                    item = contagem.setdefault(host, {"dominio": host, "tipo": "", "motores": {}, "respostas": 0,
                                                      "com_marca": 0})
                    item["tipo"] = next(f.tipo for f in r.fontes if f.host == host)
                    par = item["motores"].setdefault(r.motor, [0, 0])
                    par[0] += 1
                    par[1] += foi_citada
                    item["respostas"] += 1
                    item["com_marca"] += r.mencionada
            ordenados = sorted(contagem.values(), key=lambda i: (-i["respostas"], i["dominio"]))
            sem_tipo = sum(1 for i in ordenados if i["tipo"] == "nao_classificado")
            dominios[janela][filtro] = {"total": len(ordenados), "nao_classificados": sem_tipo,
                                        "linhas": ordenados[:LIMITE_DOMINIOS]}
    return {"mix": mix, "fatias_de_citacoes": fatias, "quadrantes": quadrantes, "dominios": dominios,
            "links": _links(base, links, primeira_serie)}


def _links(base: _Base, links: tuple[LinkDePr, ...], primeira_serie: str) -> dict:
    cadastro = {chave_de_url(l.url): l for l in links}
    semanas = sorted({date.fromisoformat(d).isocalendar()[:2] for d in base.dias})
    indice_semana = {s: i for i, s in enumerate(semanas)}
    contagem: dict[str, dict] = {}
    for r in base.registros:
        if r.recusada:
            continue
        vistos: dict[str, Fonte] = {}
        for f in r.fontes:
            if f.chave is None:
                continue
            if f.chave in vistos:
                vistos[f.chave].citada = vistos[f.chave].citada or f.citada
            else:
                vistos[f.chave] = Fonte(f.host, f.tipo, f.citada, f.url, f.titulo, f.chave)
        for chave, f in vistos.items():
            item = contagem.setdefault(chave, {"url": f.url, "titulo": f.titulo, "dominio": f.host, "tipo": f.tipo,
                                               "motores": {}, "respostas": 0, "com_marca": 0, "primeira_vez": r.dia,
                                               "primeira_citacao": None, "semanas": [0] * len(semanas)})
            item["motores"][r.motor] = item["motores"].get(r.motor, 0) + 1
            item["respostas"] += 1
            item["com_marca"] += r.mencionada
            item["primeira_vez"] = min(item["primeira_vez"], r.dia)
            if f.citada and (item["primeira_citacao"] is None or r.dia < item["primeira_citacao"]):
                item["primeira_citacao"] = r.dia
            item["semanas"][indice_semana[date.fromisoformat(r.dia).isocalendar()[:2]]] += 1
            item["titulo"] = item["titulo"] or f.titulo
    ordenados = sorted(contagem.values(), key=lambda i: (-i["respostas"], i["url"]))
    mostrar = ordenados[:LIMITE_LINKS]
    escolhidos = {chave_de_url(i["url"]) for i in mostrar}
    for chave, link in cadastro.items():
        if chave in contagem and chave not in escolhidos:
            mostrar.append(contagem[chave])
            escolhidos.add(chave)
    for item in mostrar:
        link = cadastro.get(chave_de_url(item["url"]))
        if link:
            item["cadastro"] = _cadastro(link, item.get("primeira_citacao"), primeira_serie)
    nunca_vistos = [{"url": l.url, "titulo": l.titulo, "dominio": dominio_de(l.url), "respostas": 0,
                     "cadastro": _cadastro(l, None, primeira_serie)}
                    for chave, l in cadastro.items() if chave not in contagem]
    return {"total": len(ordenados), "linhas": mostrar, "cadastrados_sem_aparicao": nunca_vistos,
            "semanas": [f"{a}-S{s:02d}" for a, s in semanas], "cadastro_vazio": not links,
            "inicio_semanas": [date.fromisocalendar(a, s, 1).isoformat() for a, s in semanas]}


def _cadastro(link: LinkDePr, primeira_citacao: str | None, primeira_serie: str) -> dict:
    publicado = link.publicado.isoformat()
    dados = {"veiculo": link.veiculo, "tipo": link.tipo, "publicado": publicado, "titulo": link.titulo}
    if publicado <= primeira_serie:
        dados["tempo"] = "já era citado quando a medição começou" if primeira_citacao else \
            "publicado antes da primeira rodada; ainda não citado"
    elif primeira_citacao is None:
        dados["tempo"] = "ainda não citado"
    else:
        dias = (date.fromisoformat(primeira_citacao) - link.publicado).days
        dados["tempo"] = f"{dias} dias entre a publicação e a primeira citação"
        dados["dias_ate_citacao"] = dias
    return dados


def _saude(rodadas_lidas: list[dict], pool: Pool, motores: list[str], dias_serie: list[str]) -> dict:
    esperadas = len(pool.ativos())
    linhas = []
    total_ilegiveis = total_linhas = 0
    for rodada in rodadas_lidas:
        total_ilegiveis += rodada["ilegiveis"]
        total_linhas += len(rodada["registros"]) + rodada["sem_pool"] + rodada["ilegiveis"]
        por_motor = []
        motores_da_rodada = motores if rodada["serie"] else sorted({r.motor for r in rodada["registros"]})
        for motor in motores_da_rodada:
            regs = [r for r in rodada["registros"] if r.motor == motor]
            validos = [r for r in regs if not r.recusada]
            tokens_in = [r.linha.get("tokens_entrada") for r in regs]
            tokens_out = [r.linha.get("tokens_saida") for r in regs]
            custos = [r.linha.get("custo_usd") for r in regs]
            placar = leitura.placar(r.celula for r in regs if r.celula is not None)
            por_motor.append({
                "motor": motor, "esperadas": esperadas if rodada["serie"] else None, "recebidas": len(regs),
                "sem_resposta": max(esperadas - len(regs), 0) if rodada["serie"] else None,
                "recusadas": placar.recusadas,
                "truncadas": sum(1 for r in regs if r.linha.get("desfecho") == "truncada"),
                "sem_fonte": sum(1 for r in validos if not r.fontes),
                "sem_busca": placar.sem_busca,
                "modelos": _modelos(regs),
                "consultas": sum(len(r.linha.get("consultas") or []) for r in regs),
                "tokens_entrada": sum(t for t in tokens_in if isinstance(t, int)),
                "tokens_saida": sum(t for t in tokens_out if isinstance(t, int)),
                "sem_tokens": sum(1 for a, b in zip(tokens_in, tokens_out) if not isinstance(a, int) or not isinstance(b, int)),
                "custo_usd": placar.custo_usd,
                "sem_custo": sum(1 for c in custos if c is None)})
        linhas.append({"rodada": rodada["rodada"], "serie": rodada["serie"], "ilegiveis": rodada["ilegiveis"],
                       "sem_pool": rodada["sem_pool"], "motores": por_motor})
    return {"rodadas": linhas, "esperadas_por_motor": esperadas,
            "dias_uteis_sem_rodada": _dias_uteis_faltando(dias_serie),
            "ilegiveis": total_ilegiveis, "linhas_lidas": total_linhas,
            "taxa_ilegiveis": (total_ilegiveis / total_linhas) if total_linhas else None,
            "rodadas_de_teste": [r["rodada"] for r in rodadas_lidas if not r["serie"]]}


# --------------------------------------------------------------------------- montagem


TEXTO_LIMITES = (
    "Coleta pelas APIs com busca na web, sem login e sem a localização do usuário. Pode diferir do que a pessoa vê "
    "no aplicativo.",
    "Pool de {perguntas} perguntas: resultado exploratório.",
    "Uma execução por pergunta por dia. Leia a tendência de 4 semanas, não o dia.",
    "A posição entre as marcas é instável. Serve só como dado secundário.",
    "Troca de modelo, marcada nos gráficos, reinicia a comparação.",
)


def _glossario(n_marcas: int) -> list[dict]:
    return [
        {"termo": "Resposta válida", "definicao": "Resposta gravada que não é recusa. Pergunta sem resposta (erro "
         "na coleta) e recusa da IA ficam fora do denominador; a recusa é contada à parte."},
        {"termo": "Presença no texto", "definicao": "Respostas válidas em que a marca aparece no texto, sobre as "
         "respostas válidas do motor."},
        {"termo": "Site consultado", "definicao": "Respostas válidas com o domínio da marca entre as fontes que a "
         "IA consultou, sobre as respostas válidas."},
        {"termo": "Site citado", "definicao": "Respostas válidas com o domínio da marca entre as fontes que a IA "
         "citou no texto, sobre as respostas válidas."},
        {"termo": "Com link de PR", "definicao": "Respostas válidas em que a marca aparece e alguma fonte é um link "
         "do cadastro de PR, sobre as mesmas respostas válidas da presença."},
        {"termo": "Fatia de menções", "definicao": f"Respostas em que a marca aparece, sobre a soma das aparições "
         f"das {n_marcas} marcas acompanhadas (a marca e os concorrentes do pool), contando no máximo 1 por "
         "resposta. Marca que a IA cita e não está no pool não entra no denominador."},
        {"termo": "Fatia de citações", "definicao": "Fontes citadas do domínio da marca, sobre todas as fontes "
         "citadas na janela. Cada página citada numa resposta conta uma vez."},
        {"termo": "Fatia de recomendações", "definicao": "Ainda não existe: depende de classificar se a IA "
         "recomenda a marca ou só a menciona."},
        {"termo": "Posição", "definicao": "Ordem da marca entre as marcas do pool que aparecem no texto, só nas "
         f"respostas em que ela aparece. Só aparece com {POSICAO_MIN_APARICOES} aparições ou mais e presença acima "
         f"de {POSICAO_MIN_PRESENCA:.0%}."},
        {"termo": "Faixa de 95%", "definicao": "Um dia: intervalo de Wilson. Mais de um dia: bootstrap por "
         f"pergunta ({est.REAMOSTRAS} reamostras das perguntas, semente fixa). Na tabela por pergunta os dias "
         "da mesma pergunta entram no Wilson como sorteios independentes."},
        {"termo": "Comparação com a janela anterior", "definicao": "Média, entre as perguntas com resposta nas "
         "duas janelas, da diferença de taxa de cada pergunta, com bootstrap pareado. Só ganha cor quando a faixa "
         "da diferença não inclui zero."},
        {"termo": "Média móvel", "definicao": f"Razão somada dos últimos {DIAS_MEDIA_MOVEL} dias úteis com "
         "rodada, com faixa por bootstrap por pergunta. Reinicia na troca de modelo do motor."},
        {"termo": "Razão de chances", "definicao": "Associação entre a marca ser mencionada e o site ser citado "
         "na mesma resposta, com o intervalo de Woolf (0,5 somado a cada célula quando alguma é zero). Mostra "
         "associação, sem leitura de causa."},
    ]


def montar_dados(dados: Path | str, pool: Pool, tipos: TiposDeFonte, links: tuple[LinkDePr, ...] = (), *,
                 relogio: Relogio, aviso: str | None = None) -> dict:
    """Lê todas as rodadas de ``dados`` e devolve o dicionário da tela. Sem rodada legível, ``SemRodada``."""
    pasta = Path(dados)
    nomes = listar_rodadas(pasta)
    if not nomes:
        raise SemRodada(f"nenhuma rodada gravada em {pasta / 'rodadas'}")
    chaves_links = {chave_de_url(l.url) for l in links}
    lidas = []
    for nome in nomes:
        celulas, sem_pool, ilegiveis = leitura.celulas_da_rodada(pasta, nome, {pool.slug: pool})
        registros = [_registro(nome[:10], c, pool, tipos, chaves_links) for c in celulas]
        lidas.append({"rodada": nome, "serie": len(nome) == 10, "registros": registros, "sem_pool": sem_pool,
                      "ilegiveis": ilegiveis})
    serie = [l for l in lidas if l["serie"] and l["registros"]]
    if not serie:
        raise SemRodada(f"nenhuma rodada da série com resposta legível da marca {pool.slug} em {pasta / 'rodadas'}")
    registros = [r for l in serie for r in l["registros"]]
    dias = [l["rodada"] for l in serie]
    motores = sorted({r.motor for r in registros})

    info: dict[str, dict] = {}
    for p in pool.prompts:
        if p.ativo:
            info[p.id] = {"id": p.id, "texto": p.texto, "funcao": p.funcao, "tipo": p.tipo, "ativa": True}
    for r in registros:
        if r.pid not in info:
            prompt = r.linha.get("prompt") if isinstance(r.linha.get("prompt"), dict) else {}
            info[r.pid] = {"id": r.pid, "texto": str(prompt.get("texto") or r.pid),
                           "funcao": str(prompt.get("funcao") or ""), "tipo": str(prompt.get("tipo") or ""),
                           "ativa": False}
    for item in info.values():
        item["com_marca"] = bool(posicoes(item["texto"], pool.marca))
    grupos = {"todas": set(info), "com_marca": {k for k, v in info.items() if v["com_marca"]},
              "sem_marca": {k for k, v in info.items() if not v["com_marca"]}}

    base = _Base(registros, dias, motores, grupos)
    eventos = _eventos(base)
    metricas_evolucao = (*METRICAS, "link_pr") if links else METRICAS
    perguntas, mapa = _perguntas(base, info)
    validas = sum(1 for r in registros if not r.recusada)
    return _enxugar({
        "versao": VERSAO_DADOS,
        "gerado_em": iso(relogio()),
        "aviso": aviso or None,
        "marca": {"slug": pool.slug, "nome": pool.marca.nome, "dominios": list(pool.marca.dominios),
                  "pool_versao": pool.versao, "concorrentes": [c.nome for c in pool.concorrentes]},
        "cobertura": {"rodadas": len(dias), "primeira": dias[0], "ultima": dias[-1], "respostas_validas": validas,
                      "recusadas": len(registros) - validas},
        "motores": motores,
        "dias": dias,
        "janelas": {j: {"dias": base.janelas[j], "anteriores": base.anteriores[j]} for j in JANELAS},
        "grupos": {k: sorted(v) for k, v in grupos.items()},
        "tipos_de_fonte": {"versao": tipos.versao, "tipos": list(TIPOS_DE_FONTE)},
        "links_cadastrados": len(links),
        "visao_geral": _visao_geral(base),
        "eventos": eventos,
        "evolucao": _evolucao(base, eventos, metricas_evolucao),
        "metricas_evolucao": list(metricas_evolucao),
        "perguntas": perguntas,
        "mapa": mapa,
        "concorrentes": _concorrentes(base, pool),
        "fontes": _fontes(base, pool, links, dias[0]),
        "saude": _saude(lidas, pool, motores, dias),
        "limites": [t.format(perguntas=len(pool.ativos())) for t in TEXTO_LIMITES],
        "glossario": _glossario(1 + len(pool.concorrentes)),
        "parametros": {"reamostras": est.REAMOSTRAS, "semente": est.SEMENTE, "media_movel": DIAS_MEDIA_MOVEL,
                       "limite_dominios": LIMITE_DOMINIOS, "limite_links": LIMITE_LINKS},
    })


def json_embutido(dados: dict) -> str:
    """O JSON pronto para ir dentro de ``<script type="application/json">``: sem <, >, & nem U+2028/U+2029 crus."""
    texto = json.dumps(dados, ensure_ascii=False, separators=(",", ":"), allow_nan=False)
    return (texto.replace("&", "\\u0026").replace("<", "\\u003c").replace(">", "\\u003e")
            .replace("\u2028", "\\u2028").replace("\u2029", "\\u2029"))


PASTA = Path(__file__).resolve().parent
PESOS_DA_FONTE = (400, 700, 900)
_FAIXA_UNICODE = ("U+0000-00FF, U+0131, U+0152-0153, U+02BB-02BC, U+02C6, U+02DA, U+02DC, U+0304, U+0308, U+0329, "
                  "U+2000-206F, U+20AC, U+2122, U+2191, U+2193, U+2212, U+2215, U+FEFF, U+FFFD")


def estilo_do_design_system() -> str:
    """Os tokens copiados do design system e a Lato embutida, só nos pesos que a página usa."""
    partes = ["/* Lato: Copyright (c) 2010-2011 by tyPoland Lukasz Dziedzic (team@latofonts.com) with Reserved Font "
              "Name \"Lato\". Licensed under the SIL Open Font License, Version 1.1 (https://openfontlicense.org). "
              "Arquivos WOFF2 do design system da MOTIM, sem modificação; a licença está em "
              "src/motim_crawler/geo/fontes/OFL.txt. */"]
    for peso in PESOS_DA_FONTE:
        dados = base64.b64encode((PASTA / "fontes" / f"lato-latin-{peso}-normal.woff2").read_bytes()).decode("ascii")
        partes.append(f'@font-face {{ font-family: "Lato"; font-style: normal; font-weight: {peso}; font-display: swap; '
                      f'src: url("data:font/woff2;base64,{dados}") format("woff2"); unicode-range: {_FAIXA_UNICODE}; }}')
    partes.append((PASTA / "painel_tokens.css").read_text(encoding="utf-8"))
    return "\n".join(partes)


def pagina() -> str:
    """O modelo da página: HTML, CSS e JavaScript num arquivo só (``painel_pagina.html``).

    ``__ESTILO_DS__``, ``__TITULO__`` e ``__DADOS__`` são trocados por ``montar_html``. O JavaScript só desenha
    e filtra: todo número vem pronto do Python. O texto das respostas, os títulos e as URLs das fontes vêm da
    web: entram na página só por ``textContent`` e atributos via DOM, e link só com http ou https.
    """
    return (PASTA / "painel_pagina.html").read_text(encoding="utf-8")


def montar_html(dados: dict) -> str:
    titulo = f"Monitor de GEO, {dados['marca']['nome']}"
    titulo = titulo.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")
    # Os trocos são feitos em ordem: o JSON entra por último, para nenhum texto dele ser lido como marcador.
    return (pagina().replace("__ESTILO_DS__", estilo_do_design_system()).replace("__TITULO__", titulo)
            .replace("__DADOS__", json_embutido(dados)))
