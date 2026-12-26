"""Um cliente por motor de IA, todos com a mesma forma de resposta.

Cada função recebe a pergunta e devolve uma ``Resposta``: o texto, as fontes
(consultadas e citadas), as consultas de busca, a contagem de tokens e o corpo
cru. Só biblioteca padrão; o transporte é injetável.

Formatos conferidos na documentação oficial de cada API em 15/12/2026:
- Claude: Messages API com a ferramenta ``web_search_20260318``;
- ChatGPT: Responses API com a ferramenta ``web_search``;
- Perplexity: Agent API (``/v1/agent``) com a ferramenta ``web_search``;
- Gemini: ``generateContent`` com a ferramenta ``google_search``.

Regras:
- o modelo que responde é o que foi pedido. Não há troca automática de
  modelo: uma recusa é gravada como recusa, porque o modelo é a variável
  medida;
- a busca é pedida, e onde a API não deixa forçá-la a resposta sem busca é
  gravada com ``buscas = 0``;
- a mensagem de erro da API só é guardada no erro 400 (o que explica um corpo
  recusado). Nos erros de chave, só o tipo: a mensagem pode repetir a chave;
- os campos cifrados do corpo cru (conteúdo de página, índice de citação,
  assinatura de raciocínio) são cortados antes de gravar: são grandes e não
  se leem.
"""

from __future__ import annotations

import json
import re
from collections.abc import Callable, Mapping
from dataclasses import dataclass, replace
from urllib.parse import parse_qsl, quote, urlencode, urlsplit

from motim_crawler.geo.config import ConfigGeo, ConfigMotor
from motim_crawler.geo.mencao import dominio_de
from motim_crawler.http import (FalhaRede, Requisicao, RespostaHttp, RespostaMalformada, Transporte, cabecalho,
                                chave_bem_formada, ler_retry_after)

RECEBIDA, TRUNCADA, RECUSADA = "recebida", "truncada", "recusada"
TRANSITORIO, ERRO_CONTA, ERRO = "transitorio", "erro_conta", "erro"
# Só estes desfechos viram linha gravada. Os outros são falha: a pergunta fica sem resposta.
GRAVAVEIS = (RECEBIDA, TRUNCADA, RECUSADA)

URL_CLAUDE = "https://api.anthropic.com/v1/messages"
VERSAO_API_CLAUDE = "2026-10-21"
FERRAMENTA_BUSCA_CLAUDE = "web_search_20260318"
URL_CHATGPT = "https://api.openai.com/v1/responses"
URL_PERPLEXITY = "https://api.perplexity.ai/v1/agent"
URL_GEMINI = "https://generativelanguage.googleapis.com/v1beta/models/{modelo}:generateContent"

# A busca do Claude pode pausar a resposta (pause_turn); a mensagem volta igual para continuar.
RETOMADAS_MAX = 2
_TRANSITORIOS = frozenset({408, 409, 425, 429})
# No ChatGPT o 429 também é saldo ou teto de gasto: tentar de novo não resolve.
_CODIGOS_DE_SALDO = ("insufficient_quota", "credit_balance_exhausted", "spend_limit_exceeded",
                     "usage_limit_exceeded", "billing")
# A mensagem da API entra no detalhe quando explica a recusa (corpo, permissão, modelo, cota). No 401 não: é a
# chave errada, e a mensagem pode repeti-la. Nas outras, o que parece chave é trocado antes de gravar.
_COM_MENSAGEM = frozenset({400, 403, 404, 429})
# Três formas: o prefixo de chave de cada provedor seguido de um trecho com número (chave tem número; "task-specific"
# não tem e fica), mesmo colado depois de letra; o trecho mascarado com asteriscos; e a sequência longa de letras e
# números sem hífen (o identificador de modelo tem hífen e fica).
_PARECE_CHAVE = re.compile(r"(?:sk-|pplx-|AIza)(?=\S*\d)\S{8,}|\S*\*{3,}\S*|(?=[A-Za-z_]*\d)(?=[\d_]*[A-Za-z])[A-Za-z0-9_]{20,}")
_CORTAR_DO_CRU = frozenset({"encrypted_content", "encrypted_index", "signature", "renderedContent", "sdkBlob"})
_HOST_REDIRECIONADOR_GEMINI = "vertexaisearch.cloud.google.com"
_DOMINIO = re.compile(r"^[a-z0-9-]+(?:\.[a-z0-9-]+)+$")
_MARCADOR_PERPLEXITY = re.compile(r"\[(?:web:)?(\d{1,3})\]")
# O link em Markdown do texto, [nome](endereço): é como a Perplexity cita na resposta real (16/12/2026).
_LINK_NO_TEXTO = re.compile(r"\]\((https?://[^\s()<>\"]+)\)")


@dataclass(frozen=True)
class Pedido:
    pergunta: str
    config: ConfigGeo
    motor: ConfigMotor
    chave: str


@dataclass(frozen=True)
class Fonte:
    url: str
    titulo: str
    dominio: str
    citada: bool

    def como_dict(self) -> dict[str, object]:
        return {"url": self.url, "titulo": self.titulo, "dominio": self.dominio, "citada": self.citada}


@dataclass(frozen=True)
class Resposta:
    desfecho: str
    texto: str = ""
    fontes: tuple[Fonte, ...] = ()
    consultas: tuple[str, ...] = ()
    buscas: int | None = None
    modelo: str = ""
    tokens_entrada: int | None = None
    tokens_saida: int | None = None
    custo_informado: float | None = None
    status: int | None = None
    detalhe: str = ""
    espera: float | None = None
    cru: object = None


class _Fontes:
    """Junta as fontes de uma resposta sem repetir a mesma página."""

    def __init__(self) -> None:
        self._itens: dict[str, dict[str, object]] = {}

    @staticmethod
    def _chave(url: str) -> str:
        try:
            partes = urlsplit(url)
        except ValueError:  # endereço malformado numa fonte não derruba a resposta
            return url
        consulta = urlencode([(k, v) for k, v in parse_qsl(partes.query, keep_blank_values=True)
                              if not k.lower().startswith("utm_")])
        return f"{dominio_de(url)}{partes.path.rstrip('/')}?{consulta}"

    def juntar(self, url: object, titulo: object = "", *, citada: bool = False, dominio: str = "") -> None:
        if not isinstance(url, str) or not url.startswith(("http://", "https://")):
            return
        chave = self._chave(url)
        nome = titulo.strip() if isinstance(titulo, str) else ""
        atual = self._itens.get(chave)
        if atual is None:
            self._itens[chave] = {"url": url, "titulo": nome, "dominio": dominio or dominio_de(url), "citada": citada}
            return
        atual["citada"] = bool(atual["citada"]) or citada
        atual["titulo"] = atual["titulo"] or nome

    def lista(self) -> tuple[Fonte, ...]:
        return tuple(Fonte(str(i["url"]), str(i["titulo"]), str(i["dominio"]), bool(i["citada"]))
                     for i in self._itens.values())


def _cru(valor: object) -> object:
    """O corpo da resposta sem os campos cifrados, que são grandes e ilegíveis."""
    if isinstance(valor, dict):
        return {k: _cru(v) for k, v in valor.items() if k not in _CORTAR_DO_CRU}
    if isinstance(valor, list):
        return [_cru(v) for v in valor]
    return valor


def _lista(valor: object) -> list:
    return valor if isinstance(valor, list) else []


def _dict(valor: object) -> dict:
    return valor if isinstance(valor, dict) else {}


def _texto(valor: object) -> str:
    """O texto de um campo da API; campo nulo ou de outro tipo é vazio, e não a palavra "None"."""
    return valor if isinstance(valor, str) else ""


def _inteiro(valor: object) -> int | None:
    return valor if isinstance(valor, int) and not isinstance(valor, bool) and valor >= 0 else None


def _soma(*valores: object) -> int | None:
    validos = [v for v in map(_inteiro, valores) if v is not None]
    return sum(validos) if validos else None


def _sem_repetir(itens: list[object]) -> tuple[str, ...]:
    vistos: dict[str, None] = {}
    for item in itens:
        if isinstance(item, str) and item.strip():
            vistos.setdefault(item.strip(), None)
    return tuple(vistos)


def _cota_do_erro(erro: dict) -> str:
    """Qual cota estourou, quando a API diz (o Google manda em ``details``): o nome da cota e o limite.

    A mensagem do 429 do Gemini é a mesma para cota gratuita zerada e para limite por minuto; o nome da cota é o
    que separa as duas.
    """
    achados: list[str] = []
    for item in _lista(erro.get("details")):
        if not isinstance(item, dict):
            continue
        if isinstance(item.get("reason"), str):
            achados.append(item["reason"])
        for violacao in _lista(item.get("violations")):
            if not isinstance(violacao, dict):
                continue
            nome = violacao.get("quotaId") or violacao.get("quotaMetric") or violacao.get("subject")
            if isinstance(nome, str) and nome:
                limite = violacao.get("quotaValue")
                achados.append(f"{nome} (limite {limite})" if isinstance(limite, (str, int)) else nome)
    return "; ".join(_sem_repetir(achados))[:240]


def _falha_http(resposta: RespostaHttp) -> Resposta:
    """Classifica uma resposta que não é 200. A mensagem da API entra no detalhe, menos no erro de chave (401)."""
    try:
        erro = _dict(_dict(json.loads(resposta.corpo.decode("utf-8"))).get("error"))
    except (UnicodeDecodeError, ValueError):
        erro = {}
    tipo = " ".join(str(erro[c]) for c in ("type", "code", "status") if isinstance(erro.get(c), (str, int)))
    detalhe = f"HTTP {resposta.status} {tipo}".strip()
    if resposta.status in _COM_MENSAGEM and isinstance(erro.get("message"), str):
        detalhe += ": " + _PARECE_CHAVE.sub("[oculto]", " ".join(erro["message"].split()))[:300]
    cota = _cota_do_erro(erro) if resposta.status == 429 else ""
    if cota:
        detalhe += " [cota: " + _PARECE_CHAVE.sub("[oculto]", cota) + "]"
    espera = ler_retry_after(cabecalho(resposta.cabecalhos, "retry-after"))
    de_saldo = any(codigo in tipo for codigo in _CODIGOS_DE_SALDO)
    if (resposta.status in _TRANSITORIOS or resposta.status >= 500) and not de_saldo:
        return Resposta(TRANSITORIO, status=resposta.status, detalhe=detalhe, espera=espera)
    if resposta.status in (400, 401, 402, 403, 404, 429):
        return Resposta(ERRO_CONTA, status=resposta.status, detalhe=detalhe)
    return Resposta(ERRO, status=resposta.status, detalhe=detalhe)


def _enviar(transporte: Transporte, url: str, cabecalhos: Mapping[str, str], corpo: dict,
            timeout: float) -> tuple[dict | None, Resposta | None]:
    """Uma chamada. Devolve o JSON da resposta 200, ou a falha já classificada."""
    try:
        dados = json.dumps(corpo, ensure_ascii=False).encode("utf-8")
    except UnicodeEncodeError:
        # A retomada do Claude devolve à API o que ela mandou: meio caractere (``\ud800``) vem em JSON e não vira UTF-8.
        return None, Resposta(ERRO, detalhe="pedido que não se escreve em UTF-8")
    try:
        resposta = transporte(Requisicao("POST", url, {"content-type": "application/json", **cabecalhos}, dados,
                                         timeout))
    except RespostaMalformada as exc:
        # O servidor respondeu, fora do padrão HTTP, e pode ter cobrado a chamada: é erro, e não falha passageira,
        # para a mesma pergunta não ser paga de novo e para contar na parada do motor. A mensagem traz só o tipo.
        return None, Resposta(ERRO, detalhe=f"resposta fora do padrão HTTP: {exc}")
    except FalhaRede as exc:
        return None, Resposta(TRANSITORIO, detalhe=f"falha de rede: {exc}")
    if resposta.status != 200:
        return None, _falha_http(resposta)
    try:
        lido = json.loads(resposta.corpo.decode("utf-8"))
    except (UnicodeDecodeError, ValueError):
        return None, Resposta(ERRO, status=200, detalhe="resposta 200 que não é JSON")
    if not isinstance(lido, dict):
        return None, Resposta(ERRO, status=200, detalhe="resposta 200 fora do formato")
    return lido, None


def _fechar(desfecho: str, texto: str, **campos: object) -> Resposta:
    """Resposta sem texto não é resposta: vira erro, para a pergunta não contar como 'não aparece'."""
    limpo = texto.strip()
    if desfecho in (RECEBIDA, TRUNCADA) and not limpo:
        # A chamada foi cobrada: os tokens seguem na falha, para o gasto aparecer no balanço.
        return Resposta(ERRO, status=200, detalhe="resposta sem texto", cru=campos.get("cru"),
                        tokens_entrada=campos.get("tokens_entrada"), tokens_saida=campos.get("tokens_saida"),  # type: ignore[arg-type]
                        buscas=campos.get("buscas"), custo_informado=campos.get("custo_informado"))  # type: ignore[arg-type]
    return Resposta(desfecho, limpo, **campos)  # type: ignore[arg-type]


# --- Claude -----------------------------------------------------------------


def perguntar_claude(pedido: Pedido, transporte: Transporte) -> Resposta:
    config, motor = pedido.config, pedido.motor
    ferramenta = {"type": FERRAMENTA_BUSCA_CLAUDE, "name": "web_search", "max_uses": motor.buscas_max,
                  # Sem isto a busca roda dentro da execução de código, com filtragem dinâmica:
                  # outra forma de resposta, mais cara, que não é a do app.
                  "allowed_callers": ["direct"],
                  "user_location": {"type": "approximate", "country": config.pais, "timezone": config.fuso}}
    corpo: dict[str, object] = {"model": motor.modelo, "max_tokens": config.max_tokens, "tools": [ferramenta]}
    if config.instrucao:
        corpo["system"] = config.instrucao
    if "esforco" in motor.opcoes:
        corpo["output_config"] = {"effort": motor.opcoes["esforco"]}
    cabecalhos = {"x-api-key": pedido.chave, "anthropic-version": VERSAO_API_CLAUDE}
    mensagens: list[dict[str, object]] = [{"role": "user", "content": pedido.pergunta}]
    blocos: list[dict] = []
    crus: list[object] = []
    entrada = saida = buscas = None
    for _ in range(RETOMADAS_MAX + 1):
        dados, falha = _enviar(transporte, URL_CLAUDE, cabecalhos, {**corpo, "messages": mensagens},
                               config.timeout_segundos)
        if falha is not None:
            # As chamadas anteriores desta resposta já foram cobradas.
            return replace(falha, tokens_entrada=entrada, tokens_saida=saida, buscas=buscas) if crus else falha
        assert dados is not None
        conteudo = [b for b in _lista(dados.get("content")) if isinstance(b, dict)]
        blocos.extend(conteudo)
        crus.append(_cru(dados))
        uso = _dict(dados.get("usage"))
        entrada = _soma(entrada, uso.get("input_tokens"), uso.get("cache_read_input_tokens"),
                        uso.get("cache_creation_input_tokens"))
        saida = _soma(saida, uso.get("output_tokens"))
        buscas = _soma(buscas, _dict(uso.get("server_tool_use")).get("web_search_requests"))
        if dados.get("stop_reason") != "pause_turn":
            break
        mensagens = [*mensagens, {"role": "assistant", "content": dados.get("content")}]
    fontes, texto, consultas, avisos = _Fontes(), [], [], []
    for bloco in blocos:
        tipo = bloco.get("type")
        if tipo == "text":
            texto.append(_texto(bloco.get("text")))
            for citacao in _lista(bloco.get("citations")):
                if isinstance(citacao, dict):
                    fontes.juntar(citacao.get("url"), citacao.get("title"), citada=True)
        elif tipo == "server_tool_use":
            consultas.append(_dict(bloco.get("input")).get("query"))
        elif tipo == "web_search_tool_result":
            resultado = bloco.get("content")
            if isinstance(resultado, dict):
                avisos.append(f"busca com erro: {resultado.get('error_code', 'sem código')}")
            for item in _lista(resultado):
                if isinstance(item, dict):
                    fontes.juntar(item.get("url"), item.get("title"))
    parada = dados.get("stop_reason")
    if buscas is None:
        # Sem a contagem no uso, cada pedido de busca do modelo vale como piso.
        buscas = sum(1 for b in blocos if b.get("type") == "server_tool_use")
    if parada == "pause_turn":
        # A busca não terminou: o texto é só o começo. Não é resposta, e a pergunta volta na próxima rodada.
        return Resposta(ERRO, status=200, detalhe="a busca pausou mais vezes do que o limite de retomadas",
                        tokens_entrada=entrada, tokens_saida=saida, buscas=buscas, cru=crus)
    desfecho = {"end_turn": RECEBIDA, "stop_sequence": RECEBIDA, "max_tokens": TRUNCADA,
                "refusal": RECUSADA}.get(str(parada))
    if desfecho is None:
        return Resposta(ERRO, status=200, detalhe=f"parada desconhecida: {parada}", cru=crus[-1],
                        tokens_entrada=entrada, tokens_saida=saida, buscas=buscas)
    if parada == "refusal":
        avisos.append(f"recusa: {_dict(dados.get('stop_details')).get('category', 'sem categoria')}")
    return _fechar(desfecho, "".join(texto), fontes=fontes.lista(), consultas=_sem_repetir(consultas),
                   buscas=buscas, modelo=str(dados.get("model", "")),
                   tokens_entrada=entrada, tokens_saida=saida, status=200, detalhe="; ".join(avisos),
                   cru=crus[0] if len(crus) == 1 else crus)


# --- ChatGPT ----------------------------------------------------------------


def perguntar_chatgpt(pedido: Pedido, transporte: Transporte) -> Resposta:
    config, motor = pedido.config, pedido.motor
    ferramenta: dict[str, object] = {
        "type": "web_search",
        # Sem localização a API busca como se o usuário estivesse nos Estados Unidos.
        "user_location": {"type": "approximate", "country": config.pais, "timezone": config.fuso}}
    if "contexto_busca" in motor.opcoes:
        ferramenta["search_context_size"] = motor.opcoes["contexto_busca"]
    corpo: dict[str, object] = {
        "model": motor.modelo, "input": pedido.pergunta, "tools": [ferramenta],
        "tool_choice": "required" if motor.opcoes.get("forcar_busca") else "auto",
        "max_tool_calls": motor.buscas_max, "max_output_tokens": config.max_tokens,
        # Todas as páginas consultadas, e não só as citadas no texto.
        "include": ["web_search_call.action.sources"]}
    if config.instrucao:
        corpo["instructions"] = config.instrucao
    if "esforco" in motor.opcoes:
        corpo["reasoning"] = {"effort": motor.opcoes["esforco"]}
    dados, falha = _enviar(transporte, URL_CHATGPT, {"authorization": f"Bearer {pedido.chave}"}, corpo,
                           config.timeout_segundos)
    if falha is not None:
        return falha
    assert dados is not None
    fontes, texto, consultas, buscas, recusa = _Fontes(), [], [], 0, False
    for item in _lista(dados.get("output")):
        if not isinstance(item, dict):
            continue
        if item.get("type") == "web_search_call":
            acao = _dict(item.get("action"))
            # Só a ação de busca é cobrada; abrir página e procurar na página não são.
            if acao.get("type", "search") == "search":
                buscas += 1
            consultas.extend([acao.get("query"), *_lista(acao.get("queries"))])
            for fonte in _lista(acao.get("sources")):
                if isinstance(fonte, dict):
                    fontes.juntar(fonte.get("url"), fonte.get("title"))
        elif item.get("type") == "message":
            for parte in _lista(item.get("content")):
                if not isinstance(parte, dict):
                    continue
                if parte.get("type") == "refusal":
                    recusa = True
                    texto.append(_texto(parte.get("refusal")))
                elif parte.get("type") == "output_text":
                    texto.append(_texto(parte.get("text")))
                    for nota in _lista(parte.get("annotations")):
                        if isinstance(nota, dict) and nota.get("type") == "url_citation":
                            fontes.juntar(nota.get("url"), nota.get("title"), citada=True)
    situacao = dados.get("status")
    uso = _dict(dados.get("usage"))
    comuns = dict(fontes=fontes.lista(), consultas=_sem_repetir(consultas), buscas=buscas,
                  modelo=str(dados.get("model", "")), tokens_entrada=_inteiro(uso.get("input_tokens")),
                  tokens_saida=_inteiro(uso.get("output_tokens")), status=200, cru=_cru(dados))
    if recusa:
        return _fechar(RECUSADA, "".join(texto), detalhe="recusa", **comuns)
    if situacao == "incomplete":
        motivo = _dict(dados.get("incomplete_details")).get("reason", "sem motivo")
        # Cortada pelo filtro de conteúdo é recusa; cortada no teto de saída é resposta truncada.
        return _fechar(RECUSADA if motivo == "content_filter" else TRUNCADA, "".join(texto),
                       detalhe=f"incompleta: {motivo}", **comuns)
    if situacao != "completed":
        codigo = _dict(dados.get("error")).get("code", "sem código")
        return Resposta(ERRO, status=200, detalhe=f"situação {situacao}: {codigo}", cru=comuns["cru"])
    return _fechar(RECEBIDA, "".join(texto), **comuns)


# --- Perplexity -------------------------------------------------------------


def perguntar_perplexity(pedido: Pedido, transporte: Transporte) -> Resposta:
    config, motor = pedido.config, pedido.motor
    corpo: dict[str, object] = {
        "model": motor.modelo, "input": pedido.pergunta, "max_output_tokens": config.max_tokens,
        # Com modelo fixo a Agent API só busca se a ferramenta for declarada.
        "tools": [{"type": "web_search", "user_location": {"country": config.pais}}]}
    if config.instrucao:
        corpo["instructions"] = config.instrucao
    if motor.buscas_max > 1:
        corpo["max_steps"] = motor.buscas_max
    dados, falha = _enviar(transporte, URL_PERPLEXITY, {"authorization": f"Bearer {pedido.chave}"}, corpo,
                           config.timeout_segundos)
    if falha is not None:
        return falha
    assert dados is not None
    fontes, texto, consultas, blocos_de_busca = _Fontes(), [], [], 0
    por_numero: dict[int, tuple[object, object]] = {}
    ambiguos: set[int] = set()
    for item in _lista(dados.get("output")):
        if not isinstance(item, dict):
            continue
        if item.get("type") == "search_results":
            blocos_de_busca += 1
            consultas.extend(_lista(item.get("queries")))
            for resultado in _lista(item.get("results")):
                if isinstance(resultado, dict):
                    fontes.juntar(resultado.get("url"), resultado.get("title"))
                    numero = _inteiro(resultado.get("id"))
                    if numero is not None:
                        # Dois blocos de busca podem repetir o número: aí o marcador não diz qual página é.
                        if numero in por_numero and por_numero[numero][0] != resultado.get("url"):
                            ambiguos.add(numero)
                        por_numero.setdefault(numero, (resultado.get("url"), resultado.get("title")))
        elif item.get("type") == "message":
            for parte in _lista(item.get("content")):
                if isinstance(parte, dict) and parte.get("type") == "output_text":
                    texto.append(_texto(parte.get("text")))
                    for nota in _lista(parte.get("annotations")):
                        if isinstance(nota, dict) and nota.get("type") == "url_citation":
                            fontes.juntar(nota.get("url"), nota.get("title"), citada=True)
    inteiro = "".join(texto)
    # Na resposta real as anotações vêm vazias e a citação é um link no texto. O link que não está entre os
    # resultados da busca entra como fonte citada do mesmo jeito: a IA mandou o leitor para lá.
    for endereco in _LINK_NO_TEXTO.findall(inteiro):
        fontes.juntar(endereco.rstrip(".,;:"), citada=True)
    # O marcador [n] do texto aponta para o resultado de número n.
    for numero in _MARCADOR_PERPLEXITY.findall(inteiro):
        if int(numero) in por_numero and int(numero) not in ambiguos:
            fontes.juntar(*por_numero[int(numero)], citada=True)
    uso = _dict(dados.get("usage"))
    invocacoes = _inteiro(_dict(_dict(uso.get("tool_calls_details")).get("search_web")).get("invocation"))
    custo = _dict(uso.get("cost")).get("total_cost")
    situacao = dados.get("status")
    if situacao in ("failed", "cancelled", "queued", "in_progress"):
        return Resposta(ERRO, status=200, detalhe=f"situação {situacao}", cru=_cru(dados))
    return _fechar(
        TRUNCADA if situacao == "incomplete" else RECEBIDA, inteiro, fontes=fontes.lista(),
        consultas=_sem_repetir(consultas), buscas=invocacoes if invocacoes is not None else blocos_de_busca,
        modelo=str(dados.get("model", "")), tokens_entrada=_inteiro(uso.get("input_tokens")),
        tokens_saida=_inteiro(uso.get("output_tokens")),
        custo_informado=float(custo) if isinstance(custo, (int, float)) and not isinstance(custo, bool) else None,
        status=200, cru=_cru(dados))


# --- Gemini -----------------------------------------------------------------


def perguntar_gemini(pedido: Pedido, transporte: Transporte) -> Resposta:
    config, motor = pedido.config, pedido.motor
    geracao: dict[str, object] = {"maxOutputTokens": config.max_tokens}
    if "raciocinio" in motor.opcoes:
        geracao["thinkingConfig"] = {"thinkingLevel": motor.opcoes["raciocinio"]}
    # A busca do Google não recebe localização por esta API: o país sai do idioma da pergunta.
    corpo: dict[str, object] = {"contents": [{"role": "user", "parts": [{"text": pedido.pergunta}]}],
                                "tools": [{"google_search": {}}], "generationConfig": geracao}
    if config.instrucao:
        corpo["systemInstruction"] = {"parts": [{"text": config.instrucao}]}
    url = URL_GEMINI.format(modelo=quote(motor.modelo, safe=""))
    dados, falha = _enviar(transporte, url, {"x-goog-api-key": pedido.chave}, corpo, config.timeout_segundos)
    if falha is not None:
        return falha
    assert dados is not None
    uso = _dict(dados.get("usageMetadata"))
    comuns: dict[str, object] = dict(
        modelo=str(dados.get("modelVersion", "")), status=200, cru=_cru(dados),
        tokens_entrada=_soma(uso.get("promptTokenCount"), uso.get("toolUsePromptTokenCount")),
        # O raciocínio é cobrado como saída.
        tokens_saida=_soma(uso.get("candidatesTokenCount"), uso.get("thoughtsTokenCount")))
    candidatos = _lista(dados.get("candidates"))
    if not candidatos or not isinstance(candidatos[0], dict):
        bloqueio = _dict(dados.get("promptFeedback")).get("blockReason")
        if bloqueio:
            return Resposta(RECUSADA, detalhe=f"recusa: {bloqueio}", buscas=0, **comuns)  # type: ignore[arg-type]
        return Resposta(ERRO, status=200, detalhe="resposta sem candidato", cru=comuns["cru"])
    candidato = candidatos[0]
    texto = "".join(_texto(p.get("text")) for p in _lista(_dict(candidato.get("content")).get("parts"))
                    if isinstance(p, dict) and not p.get("thought"))
    base = _dict(candidato.get("groundingMetadata"))
    citados = {i for apoio in _lista(base.get("groundingSupports")) if isinstance(apoio, dict)
               for i in _lista(apoio.get("groundingChunkIndices"))}
    fontes = _Fontes()
    for indice, trecho in enumerate(_lista(base.get("groundingChunks"))):
        pagina = _dict(_dict(trecho).get("web"))
        titulo = pagina.get("title")
        # O endereço vem como redirecionador do Google; o domínio de verdade vem no título.
        dominio = ""
        if (isinstance(titulo, str) and _DOMINIO.match(titulo.strip().lower())
                and dominio_de(str(pagina.get("uri", ""))) == _HOST_REDIRECIONADOR_GEMINI):
            dominio = titulo.strip().lower().removeprefix("www.")
        fontes.juntar(pagina.get("uri"), titulo, citada=indice in citados, dominio=dominio)
    consultas = _sem_repetir(_lista(base.get("webSearchQueries")))
    # A lista de consultas não é a contagem cobrada (aviso da documentação): vale como piso.
    comuns.update(fontes=fontes.lista(), consultas=consultas, buscas=len(consultas))
    parada = str(candidato.get("finishReason", ""))
    if parada in ("STOP", ""):
        return _fechar(RECEBIDA, texto, **comuns)
    if parada == "MAX_TOKENS":
        return _fechar(TRUNCADA, texto, detalhe="cortada no teto de saída", **comuns)
    if parada in ("SAFETY", "RECITATION", "PROHIBITED_CONTENT", "BLOCKLIST", "SPII"):
        return _fechar(RECUSADA, texto, detalhe=f"recusa: {parada}", **comuns)
    return Resposta(ERRO, status=200, detalhe=f"parada {parada}", cru=comuns["cru"])


CLIENTES: Mapping[str, Callable[[Pedido, Transporte], Resposta]] = {
    "claude": perguntar_claude, "chatgpt": perguntar_chatgpt,
    "perplexity": perguntar_perplexity, "gemini": perguntar_gemini}


def perguntar(pedido: Pedido, transporte: Transporte) -> Resposta:
    """Faz a pergunta ao motor do pedido. Chave malformada não chega a sair para a rede."""
    if not chave_bem_formada(pedido.chave):
        return Resposta(ERRO_CONTA, detalhe="chave ausente ou malformada")
    return CLIENTES[pedido.motor.nome](pedido, transporte)
