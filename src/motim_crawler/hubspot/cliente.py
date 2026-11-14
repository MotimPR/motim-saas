"""Cliente HTTP da API do HubSpot (CRM v3), só com a biblioteca padrão.

Decisões de 13/11/2026: o HubSpot é o CRM da Motim. O crawler lê dele as
exclusões e, na abordagem, cria o contato e o negócio de quem foi abordado.
Nada além disso é escrito.

Regras deste cliente:
- Token Bearer lido de ``MOTIM_HUBSPOT_TOKEN``. Ele nunca aparece em mensagem
  de erro nem em log, e nenhum corpo de requisição ou resposta (que pode ter
  nome de pessoa) entra numa mensagem: só método, caminho sem consulta,
  status HTTP e a categoria de erro do HubSpot.
- Transporte injetável, para os testes nunca tocarem a rede.
- Timeout explícito em toda chamada.
- Desfechos tipados: ``Resposta`` (ok) ou uma exceção com tipo
  (transitório, limite, conta, resposta inválida, requisição recusada).
  Nunca devolve vazio em silêncio.
- 429 respeita o ``Retry-After``; sem ele, espera crescente com teto. Até
  ``TENTATIVAS`` no total. Só transitório e 429 são repetidos, e criação
  (POST que não é busca) só repete o 429: um timeout depois de criar pode ter
  criado, e repetir duplicaria. A reconciliação da abordagem cobre esse caso.
- Erro de conta (401, 403) aborta: o cliente se recusa a chamar de novo.
- Disjuntor: ``FALHAS_PARA_ABRIR_DISJUNTOR`` falhas seguidas param o cliente
  na rodada (um cliente vale uma rodada).
- Teto de chamadas por rodada (``TETO_CHAMADAS_POR_RODADA``).
- Paginação pelo cursor ``paging.next.after`` até o fim. A lista só volta
  inteira; falha em qualquer página invalida a carga toda.
- Redirecionamento não é seguido: um 3xx levaria o cabeçalho com o token
  para outro endereço.
"""

from __future__ import annotations

import json
import logging
import os
import time
import urllib.error
import urllib.parse
import urllib.request
from collections.abc import Callable, Iterable, Mapping, Sequence
from dataclasses import dataclass, field
from typing import Any

BASE_URL = "https://api.hubapi.com"
VARIAVEL_TOKEN = "MOTIM_HUBSPOT_TOKEN"

# Segundos por chamada. Toda requisição leva este timeout explícito.
TIMEOUT_SEGUNDOS = 20.0
# Tentativas no total (a primeira e as repetições), só para transitório e 429.
TENTATIVAS = 3
# Espera crescente sem Retry-After: 1 s, 2 s, 4 s..., nunca acima do teto.
ESPERA_INICIAL_SEGUNDOS = 1.0
ESPERA_TETO_SEGUNDOS = 30.0
# Retry-After acima disto não é esperado: o cliente desiste com ErroLimite em
# vez de travar a rodada (e nunca chama antes do prazo pedido).
RETRY_AFTER_MAXIMO_SEGUNDOS = 60.0
# Falhas seguidas (transitório ou 429) que abrem o disjuntor na rodada.
FALHAS_PARA_ABRIR_DISJUNTOR = 5
# Chamadas HTTP por rodada, contando cada tentativa. A sincronização de
# exclusões lê 100 objetos por página; 300 chamadas cobrem ~29 mil objetos.
TETO_CHAMADAS_POR_RODADA = 300
# Itens por página na listagem (máximo da API de CRM v3).
ITENS_POR_PAGINA = 100

log = logging.getLogger("motim_crawler.hubspot")


# Transporte

@dataclass(frozen=True)
class Requisicao:
    metodo: str
    url: str
    cabecalhos: Mapping[str, str]
    corpo: bytes | None
    timeout: float


@dataclass(frozen=True)
class RespostaHttp:
    status: int
    cabecalhos: Mapping[str, str]
    corpo: bytes


class FalhaRede(Exception):
    """Timeout ou falha de rede no transporte. Vira ErroTransitorio no cliente."""


Transporte = Callable[[Requisicao], RespostaHttp]


class _SemRedirecionamento(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):  # noqa: D401
        # Devolver None faz o urllib levantar HTTPError com o 3xx, que o
        # cliente trata como resposta inválida. O token não sai do host.
        return None


def transporte_urllib(req: Requisicao) -> RespostaHttp:
    """Transporte real, com urllib. Os testes nunca o usam (há fixture que o barra)."""
    pedido = urllib.request.Request(req.url, data=req.corpo, method=req.metodo, headers=dict(req.cabecalhos))
    abridor = urllib.request.build_opener(_SemRedirecionamento)
    try:
        with abridor.open(pedido, timeout=req.timeout) as resposta:
            return RespostaHttp(resposta.status, dict(resposta.headers.items()), resposta.read())
    except urllib.error.HTTPError as exc:
        try:
            corpo = exc.read() or b""
        except Exception:
            corpo = b""
        cabecalhos = dict(exc.headers.items()) if exc.headers is not None else {}
        return RespostaHttp(exc.code, cabecalhos, corpo)
    except (urllib.error.URLError, TimeoutError, OSError) as exc:
        # Só o tipo do erro: a mensagem do sistema pode trazer o endereço.
        raise FalhaRede(type(exc).__name__) from None


# Desfechos

@dataclass(frozen=True)
class Resposta:
    """Desfecho ok: status 2xx e o corpo JSON já lido (None quando vazio)."""

    status: int
    dados: Any


class ErroHubSpot(Exception):
    """Base dos desfechos de erro. A mensagem não leva token nem dado pessoal."""

    def __init__(self, mensagem: str, *, http_status: int | None = None) -> None:
        super().__init__(mensagem)
        self.http_status = http_status


class ErroTransitorio(ErroHubSpot):
    """5xx, timeout ou rede. Repetido até o limite de tentativas."""


class ErroLimite(ErroHubSpot):
    """429. Repetido respeitando o Retry-After (em segundos, quando veio)."""

    def __init__(self, mensagem: str, *, http_status: int | None = 429, retry_after: float | None = None) -> None:
        super().__init__(mensagem, http_status=http_status)
        self.retry_after = retry_after


class ErroConta(ErroHubSpot):
    """401 ou 403: token inválido, revogado ou sem escopo. Aborta."""


class ErroRespostaInvalida(ErroHubSpot):
    """Status bom com forma errada, JSON ilegível, 3xx ou lista incompleta."""


class ErroRequisicao(ErroHubSpot):
    """Outro 4xx (400, 404, 409): a API recusou o pedido. Não é repetido."""


class ErroDisjuntor(ErroHubSpot):
    """O disjuntor abriu nesta rodada: falhas seguidas demais."""


class ErroTetoChamadas(ErroHubSpot):
    """O teto de chamadas da rodada acabou antes do fim do trabalho."""


class ErroConfiguracao(ErroHubSpot):
    """Token ausente ou malformado. Nenhuma chamada é feita."""


def token_do_ambiente() -> str:
    token = os.environ.get(VARIAVEL_TOKEN, "").strip()
    if not token:
        raise ErroConfiguracao(f"{VARIAVEL_TOKEN} não definido: crie o app privado no HubSpot e preencha o .env")
    return token


def _cabecalho(cabecalhos: Mapping[str, str], nome: str) -> str | None:
    alvo = nome.lower()
    for chave, valor in cabecalhos.items():
        if chave.lower() == alvo:
            return valor
    return None


def _categoria(corpo: bytes) -> str:
    """Categoria de erro do HubSpot (ex.: VALIDATION_ERROR). Nunca a mensagem, que pode ecoar dados."""
    try:
        dados = json.loads(corpo.decode("utf-8"))
    except (UnicodeDecodeError, ValueError):
        return ""
    categoria = dados.get("category") if isinstance(dados, dict) else None
    if isinstance(categoria, str) and categoria.replace("_", "").isalnum() and len(categoria) <= 64:
        return f" ({categoria})"
    return ""


@dataclass
class ClienteHubSpot:
    """Cliente de uma rodada. Contadores, disjuntor e teto valem para a instância."""

    token: str
    transporte: Transporte = transporte_urllib
    dormir: Callable[[float], None] = time.sleep
    timeout: float = TIMEOUT_SEGUNDOS
    teto_chamadas: int = TETO_CHAMADAS_POR_RODADA
    falhas_para_abrir: int = FALHAS_PARA_ABRIR_DISJUNTOR
    base_url: str = BASE_URL
    chamadas: int = field(default=0, init=False)
    falhas_seguidas: int = field(default=0, init=False)
    disjuntor_aberto: bool = field(default=False, init=False)
    conta_recusada: bool = field(default=False, init=False)

    def __post_init__(self) -> None:
        token = (self.token or "").strip()
        if not token:
            raise ErroConfiguracao(f"{VARIAVEL_TOKEN} vazio")
        if any(c.isspace() or ord(c) < 33 for c in token):
            # Quebra de linha no token injetaria cabeçalho. Sem eco do valor.
            raise ErroConfiguracao(f"{VARIAVEL_TOKEN} malformado (tem espaço ou caractere de controle)")
        self.token = token
        if self.timeout <= 0:
            raise ValueError("o timeout precisa ser positivo")

    @classmethod
    def do_ambiente(cls, **opcoes: Any) -> ClienteHubSpot:
        return cls(token_do_ambiente(), **opcoes)

    def __repr__(self) -> str:
        # Nunca mostra o token, nem em traceback de dataclass.
        return f"ClienteHubSpot(chamadas={self.chamadas}, disjuntor_aberto={self.disjuntor_aberto})"

    # Chamada com repetição

    def chamar(self, metodo: str, caminho: str, *, parametros: Sequence[tuple[str, str]] | None = None,
               corpo: Any = None, idempotente: bool = True) -> Resposta:
        """Faz uma chamada e devolve ``Resposta`` ou levanta um erro com tipo.

        ``idempotente=False`` (criação): só o 429 é repetido.
        """
        rotulo = f"{metodo} {caminho}"
        if not caminho.startswith("/"):
            raise ValueError("caminho da API começa com /")
        url = self.base_url + caminho
        if parametros:
            url += "?" + urllib.parse.urlencode(list(parametros))
        cabecalhos = {"Authorization": f"Bearer {self.token}", "Accept": "application/json"}
        dados_corpo = None
        if corpo is not None:
            dados_corpo = json.dumps(corpo, ensure_ascii=False).encode("utf-8")
            cabecalhos["Content-Type"] = "application/json"
        requisicao = Requisicao(metodo, url, cabecalhos, dados_corpo, self.timeout)

        espera = ESPERA_INICIAL_SEGUNDOS
        for tentativa in range(1, TENTATIVAS + 1):
            try:
                return self._uma_tentativa(requisicao, rotulo)
            except ErroLimite as exc:
                ultima = tentativa == TENTATIVAS
                pausa = self._espera_do_limite(exc, espera, rotulo, ultima)
            except ErroTransitorio:
                if not idempotente or tentativa == TENTATIVAS:
                    raise
                pausa = min(espera, ESPERA_TETO_SEGUNDOS)
            log.info("%s: nova tentativa em %.1f s (%d de %d)", rotulo, pausa, tentativa + 1, TENTATIVAS)
            self.dormir(pausa)
            espera = min(espera * 2, ESPERA_TETO_SEGUNDOS)
        raise AssertionError("inalcançável")  # pragma: no cover

    def _espera_do_limite(self, exc: ErroLimite, espera: float, rotulo: str, ultima: bool) -> float:
        if ultima:
            raise exc
        pedido = exc.retry_after
        if pedido is None:
            return min(espera, ESPERA_TETO_SEGUNDOS)
        if pedido > RETRY_AFTER_MAXIMO_SEGUNDOS:
            raise ErroLimite(f"{rotulo}: HTTP 429 com Retry-After de {pedido:.0f} s, acima do máximo de "
                             f"{RETRY_AFTER_MAXIMO_SEGUNDOS:.0f} s", http_status=429) from None
        return pedido

    def _uma_tentativa(self, requisicao: Requisicao, rotulo: str) -> Resposta:
        if self.conta_recusada:
            raise ErroConta(f"{rotulo}: cliente parado por erro de conta nesta rodada")
        if self.disjuntor_aberto:
            raise ErroDisjuntor(f"{rotulo}: disjuntor aberto nesta rodada ({self.falhas_seguidas} falhas seguidas)")
        if self.chamadas >= self.teto_chamadas:
            raise ErroTetoChamadas(f"{rotulo}: teto de {self.teto_chamadas} chamadas da rodada atingido")
        self.chamadas += 1
        try:
            resposta = self.transporte(requisicao)
        except FalhaRede as exc:
            self._falhou()
            log.warning("%s: falha de rede (%s)", rotulo, exc)
            raise ErroTransitorio(f"{rotulo}: falha de rede ou timeout ({exc})") from None
        status = resposta.status
        log.info("%s -> HTTP %d", rotulo, status)
        if 200 <= status < 300:
            dados = self._ler_json(resposta, rotulo)
            self.falhas_seguidas = 0
            return Resposta(status, dados)
        detalhe = _categoria(resposta.corpo)
        if status == 429:
            self._falhou()
            raise ErroLimite(f"{rotulo}: HTTP 429{detalhe}",
                             retry_after=_ler_retry_after(_cabecalho(resposta.cabecalhos, "Retry-After")))
        if status in (401, 403):
            self.conta_recusada = True
            raise ErroConta(f"{rotulo}: HTTP {status}{detalhe}; confira o token e os escopos do app privado",
                            http_status=status)
        if status >= 500:
            self._falhou()
            raise ErroTransitorio(f"{rotulo}: HTTP {status}{detalhe}", http_status=status)
        if 300 <= status < 400:
            raise ErroRespostaInvalida(f"{rotulo}: HTTP {status} (redirecionamento não é seguido)", http_status=status)
        raise ErroRequisicao(f"{rotulo}: HTTP {status}{detalhe}", http_status=status)

    def _falhou(self) -> None:
        self.falhas_seguidas += 1
        if self.falhas_seguidas >= self.falhas_para_abrir:
            self.disjuntor_aberto = True

    @staticmethod
    def _ler_json(resposta: RespostaHttp, rotulo: str) -> Any:
        if not resposta.corpo:
            return None
        try:
            return json.loads(resposta.corpo.decode("utf-8"))
        except (UnicodeDecodeError, ValueError):
            raise ErroRespostaInvalida(f"{rotulo}: corpo que não é JSON", http_status=resposta.status) from None

    # Operações de CRM v3

    def listar_todos(self, objeto: str, propriedades: Iterable[str],
                     associacoes: Iterable[str] = ()) -> list[dict[str, Any]]:
        """Lista todos os objetos de um tipo, página por página, e só devolve a lista inteira.

        Falha em qualquer página levanta e descarta o que já veio: lista
        parcial nunca vale como completa.
        """
        caminho = f"/crm/v3/objects/{objeto}"
        base: list[tuple[str, str]] = [("limit", str(ITENS_POR_PAGINA)), ("archived", "false")]
        base += [("properties", p) for p in propriedades]
        base += [("associations", a) for a in associacoes]
        todos: list[dict[str, Any]] = []
        vistos: set[str] = set()
        depois: str | None = None
        while True:
            parametros = base + ([("after", depois)] if depois else [])
            dados = self.chamar("GET", caminho, parametros=parametros).dados
            todos.extend(validar_pagina(dados, f"GET {caminho}"))
            depois = proximo_cursor(dados, f"GET {caminho}")
            if depois is None:
                return todos
            if depois in vistos:
                raise ErroRespostaInvalida(f"GET {caminho}: cursor de paginação repetido")
            vistos.add(depois)

    def buscar(self, objeto: str, grupos_de_filtros: Sequence[Sequence[Mapping[str, str]]],
               propriedades: Iterable[str], limite: int = 20) -> list[dict[str, Any]]:
        """Busca (POST /search, só leitura). Mais resultados que o limite é erro, nunca corte calado."""
        caminho = f"/crm/v3/objects/{objeto}/search"
        corpo = {
            "filterGroups": [{"filters": [dict(f) for f in grupo]} for grupo in grupos_de_filtros],
            "properties": list(propriedades),
            "limit": limite,
        }
        dados = self.chamar("POST", caminho, corpo=corpo, idempotente=True).dados
        resultados = validar_pagina(dados, f"POST {caminho}")
        total = dados.get("total")
        if not isinstance(total, int) or isinstance(total, bool) or total < len(resultados):
            raise ErroRespostaInvalida(f"POST {caminho}: campo total ausente ou incoerente")
        if total > len(resultados) or proximo_cursor(dados, f"POST {caminho}") is not None:
            raise ErroRespostaInvalida(f"POST {caminho}: {total} resultados, acima do limite de {limite}")
        return resultados

    def criar(self, objeto: str, propriedades: Mapping[str, str],
              associacoes: Sequence[Mapping[str, Any]] = ()) -> dict[str, Any]:
        """Cria um objeto. Não repete em transitório (ver docstring do módulo)."""
        caminho = f"/crm/v3/objects/{objeto}"
        corpo: dict[str, Any] = {"properties": dict(propriedades)}
        if associacoes:
            corpo["associations"] = [dict(a) for a in associacoes]
        dados = self.chamar("POST", caminho, corpo=corpo, idempotente=False).dados
        return validar_objeto(dados, f"POST {caminho}")

    def ler(self, objeto: str, objeto_id: str, propriedades: Iterable[str]) -> dict[str, Any]:
        caminho = f"/crm/v3/objects/{objeto}/{_id_seguro(objeto_id)}"
        parametros = [("properties", p) for p in propriedades]
        dados = self.chamar("GET", caminho, parametros=parametros).dados
        return validar_objeto(dados, f"GET {caminho}")

    def associados(self, objeto: str, objeto_id: str, para: str) -> list[str]:
        """Ids associados, por todas as páginas (API de associações v3)."""
        caminho = f"/crm/v3/objects/{objeto}/{_id_seguro(objeto_id)}/associations/{para}"
        ids: list[str] = []
        vistos: set[str] = set()
        depois: str | None = None
        while True:
            parametros = [("limit", str(ITENS_POR_PAGINA))] + ([("after", depois)] if depois else [])
            dados = self.chamar("GET", caminho, parametros=parametros).dados
            for item in validar_pagina(dados, f"GET {caminho}", exige_propriedades=False):
                if item["id"] not in ids:
                    ids.append(item["id"])
            depois = proximo_cursor(dados, f"GET {caminho}")
            if depois is None:
                return ids
            if depois in vistos:
                raise ErroRespostaInvalida(f"GET {caminho}: cursor de paginação repetido")
            vistos.add(depois)

    def existe_propriedade(self, objeto: str, nome: str) -> bool:
        """Confere no esquema que a propriedade existe (404 é não existe; outro erro levanta)."""
        caminho = f"/crm/v3/properties/{objeto}/{urllib.parse.quote(nome, safe='')}"
        try:
            dados = self.chamar("GET", caminho).dados
        except ErroRequisicao as exc:
            if exc.http_status == 404:
                return False
            raise
        if not isinstance(dados, dict) or dados.get("name") != nome:
            raise ErroRespostaInvalida(f"GET {caminho}: esquema da propriedade fora do formato")
        return True


def _ler_retry_after(valor: str | None) -> float | None:
    if valor is None:
        return None
    try:
        segundos = float(valor.strip())
    except ValueError:
        return None
    return segundos if segundos >= 0 else None


def _id_seguro(objeto_id: str) -> str:
    texto = str(objeto_id).strip()
    if not texto or not texto.isdigit():
        raise ValueError("id de objeto do HubSpot é numérico")
    return texto


def validar_objeto(dados: Any, rotulo: str, *, exige_propriedades: bool = True) -> dict[str, Any]:
    if not isinstance(dados, dict):
        raise ErroRespostaInvalida(f"{rotulo}: objeto fora do formato")
    objeto_id = dados.get("id")
    if isinstance(objeto_id, int) and not isinstance(objeto_id, bool):
        objeto_id = str(objeto_id)
    if not isinstance(objeto_id, str) or not objeto_id.strip():
        raise ErroRespostaInvalida(f"{rotulo}: objeto sem id")
    if exige_propriedades and not isinstance(dados.get("properties"), dict):
        raise ErroRespostaInvalida(f"{rotulo}: objeto sem properties")
    return {**dados, "id": objeto_id.strip()}


def validar_pagina(dados: Any, rotulo: str, *, exige_propriedades: bool = True) -> list[dict[str, Any]]:
    """Confere a página pela estrutura (results, id), não só pelo status."""
    if not isinstance(dados, dict) or not isinstance(dados.get("results"), list):
        raise ErroRespostaInvalida(f"{rotulo}: página sem a lista results")
    return [validar_objeto(item, rotulo, exige_propriedades=exige_propriedades) for item in dados["results"]]


def proximo_cursor(dados: Mapping[str, Any], rotulo: str) -> str | None:
    """Cursor ``paging.next.after``, ou None no fim. Forma errada é erro, não fim."""
    paginacao = dados.get("paging")
    if paginacao is None:
        return None
    if not isinstance(paginacao, dict):
        raise ErroRespostaInvalida(f"{rotulo}: paging fora do formato")
    proxima = paginacao.get("next")
    if proxima is None:
        return None
    depois = proxima.get("after") if isinstance(proxima, dict) else None
    if isinstance(depois, int) and not isinstance(depois, bool):
        depois = str(depois)
    if not isinstance(depois, str) or not depois.strip():
        raise ErroRespostaInvalida(f"{rotulo}: paging.next sem after")
    return depois
