"""As chamadas ao PostgREST do projeto no esquema ``clipping``, com a chave secreta.

As mesmas regras do ``geo.banco``:
- a chave é a ``sb_secret_`` do projeto. Vai só no cabeçalho ``apikey``, só para o endereço do projeto
  (``https://<ref>.supabase.co``), nunca no log; o transporte não segue redirecionamento;
- erro passageiro (rede, 429 e 5xx) ganha nova tentativa, com espera; o resto derruba a chamada;
- da mensagem de erro da API sai só o código e a mensagem, sem o que parece chave.

O esquema ``clipping`` tem de estar em "Exposed schemas" nas configurações da API do projeto.
"""

from __future__ import annotations

import json
import re
from collections.abc import Callable, Mapping, Sequence
from urllib.parse import urlencode

from motim_crawler.geo.banco import _mensagem_da_api
from motim_crawler.http import (FalhaRede, Requisicao, RespostaHttp, Transporte, cabecalho, chave_bem_formada,
                                ler_retry_after)

ESQUEMA = "clipping"
PREFIXO_CHAVE = "sb_secret_"
URL_PROJETO = re.compile(r"^https://[a-z0-9]{20}\.supabase\.co$")
TIMEOUT = 60.0
TENTATIVAS = 3
ESPERA_MAXIMA = 60.0
POR_PAGINA = 500
# Erro do Postgres: a transação foi desfeita. O 08 e o 57P são de conexão perdida, que pode vir depois do commit
DESFEITO_NO_BANCO = re.compile(r" (?!08|57P)[0-9A-Z]{5}$")


class ErroApi(Exception):
    """Falha que derruba a gravação. A mensagem já vem sem segredo."""


class PedidoRecusado(ErroApi):
    """A API respondeu, a cada tentativa, que não atendeu o pedido. Nas outras falhas, ele pode ter sido atendido."""


def conferir_ambiente(ambiente: Mapping[str, str]) -> tuple[str, str] | str:
    """(url, chave) do projeto, ou o texto do erro quando falta variável ou ela está fora do formato."""
    url = ambiente.get("SUPABASE_URL", "").strip().rstrip("/")
    chave = ambiente.get("SUPABASE_SECRET_KEY", "").strip()
    faltam = [nome for nome, valor in (("SUPABASE_URL", url), ("SUPABASE_SECRET_KEY", chave)) if not valor]
    if faltam:
        return f"variável de ambiente ausente: {', '.join(faltam)}"
    if not URL_PROJETO.match(url):
        return "SUPABASE_URL fora do formato https://<ref>.supabase.co"
    if not chave_bem_formada(chave) or not chave.startswith(PREFIXO_CHAVE):
        return f"SUPABASE_SECRET_KEY fora do formato: tem que ser uma chave {PREFIXO_CHAVE}… sem espaço"
    return url, chave


class ClienteApi:
    """PostgREST do projeto, no esquema ``clipping``."""

    def __init__(self, url: str, chave: str, transporte: Transporte, dormir: Callable[[float], None],
                 agente: str = "motim-clipping") -> None:
        self._base = f"{url}/rest/v1"
        self._chave = chave
        self._transporte = transporte
        self._dormir = dormir
        self._agente = agente
        self.sem_resposta = 0  # tentativas que podem ter sido atendidas, sem que a API dissesse

    def _chamar(self, metodo: str, tabela: str, consulta: Sequence[tuple[str, str]], corpo: bytes | None,
                extra: Mapping[str, str], onde: str, definitivos: tuple[str, ...] = ()) -> RespostaHttp:
        # Só o apikey: a chave nova não vai no authorization (a API recusa), e sem ele o gateway usa o papel da chave.
        cabecalhos = {"apikey": self._chave, "accept": "application/json", "user-agent": self._agente, **extra}
        url = f"{self._base}/{tabela}" + (f"?{urlencode(consulta)}" if consulta else "")
        motivo, sem_resposta_antes = "", self.sem_resposta
        for tentativa in range(1, TENTATIVAS + 1):
            espera: float | None = None
            try:
                resposta = self._transporte(Requisicao(metodo, url, cabecalhos, corpo, TIMEOUT))
            except FalhaRede as exc:
                motivo = f"falha de rede: {exc}"
                self.sem_resposta += 1
            else:
                if 200 <= resposta.status < 300:
                    return resposta
                motivo = _mensagem_da_api(resposta)
                # 3xx também é erro: o transporte não segue redirecionamento, e a chave não sai do projeto.
                if (resposta.status != 429 and resposta.status < 500) or motivo.endswith(definitivos):
                    break
                self.sem_resposta += resposta.status >= 500 and not DESFEITO_NO_BANCO.search(motivo)
                espera = ler_retry_after(cabecalho(resposta.cabecalhos, "retry-after"))
            if tentativa < TENTATIVAS:
                self._dormir(min(espera if espera is not None else 2.0 ** tentativa, ESPERA_MAXIMA))
        # A recusa de agora não diz nada da tentativa que ficou sem resposta: aquela pode ter gravado
        erro = PedidoRecusado if self.sem_resposta == sem_resposta_antes else ErroApi
        raise erro(f"{onde}: {motivo}" + (f" ({tentativa} tentativas)" if tentativa > 1 else ""))

    def inserir(self, tabela: str, linhas: list[dict], conflito: str, onde: str, *, atualizar: bool = False) -> None:
        """POST que ignora a linha cuja chave única já existe; com ``atualizar``, atualiza as colunas mandadas.

        Repetir o pedido (nova tentativa) não duplica nada.
        """
        if not linhas:
            return
        corpo = json.dumps(linhas, ensure_ascii=False, separators=(",", ":"), allow_nan=False).encode("utf-8")
        resolucao = "merge-duplicates" if atualizar else "ignore-duplicates"
        self._chamar("POST", tabela, [("on_conflict", conflito)], corpo,
                     {"content-type": "application/json", "content-profile": ESQUEMA,
                      "prefer": f"resolution={resolucao},return=minimal"}, onde)

    def atualizar(self, tabela: str, valores: dict, filtros: Sequence[tuple[str, str]], onde: str) -> None:
        """PATCH das linhas do filtro. Sem filtro mudaria a tabela inteira, então é erro de quem chama.

        A linha que não passa no filtro fica como está, sem erro: quem chama lê de volta para saber.
        """
        if not filtros:
            raise ValueError("atualizar pede filtro")
        corpo = json.dumps(valores, ensure_ascii=False, separators=(",", ":"), allow_nan=False).encode("utf-8")
        self._chamar("PATCH", tabela, filtros, corpo,
                     {"content-type": "application/json", "content-profile": ESQUEMA, "prefer": "return=minimal"}, onde)

    def executar(self, funcao: str, argumentos: dict, onde: str, *, esquema: str = ESQUEMA) -> object:
        """POST numa função do esquema; devolve o JSON da resposta. A nova tentativa chama de novo: só para função que aguenta.

        O 57014 não ganha nova tentativa: a função passou do limite de tempo, foi desfeita, e de novo passaria.
        """
        corpo = json.dumps(argumentos, ensure_ascii=False, separators=(",", ":"), allow_nan=False).encode("utf-8")
        resposta = self._chamar("POST", f"rpc/{funcao}", [], corpo,
                                {"content-type": "application/json", "content-profile": esquema}, onde, definitivos=(" 57014",))
        try:
            return json.loads(resposta.corpo.decode("utf-8"))
        except (UnicodeDecodeError, ValueError):
            raise ErroApi(f"{onde}: resposta que não é JSON") from None

    def ler(self, tabela: str, colunas: str, filtros: Sequence[tuple[str, str]], onde: str, *,
            ordem: str = "id") -> list[dict]:
        """Todas as linhas do filtro, página por página, na ordem da coluna ``ordem`` (única, para a paginação não
        pular linha): ``id`` nas tabelas que têm, ``marca`` em ``clientes``."""
        linhas: list[dict] = []
        deslocamento = 0
        while True:
            consulta = [("select", colunas), *filtros, ("order", ordem), ("limit", str(POR_PAGINA)),
                        ("offset", str(deslocamento))]
            resposta = self._chamar("GET", tabela, consulta, None, {"accept-profile": ESQUEMA}, onde)
            try:
                pagina = json.loads(resposta.corpo.decode("utf-8"))
            except (UnicodeDecodeError, ValueError):
                raise ErroApi(f"{onde}: resposta que não é JSON") from None
            if not isinstance(pagina, list) or not all(isinstance(p, dict) for p in pagina):
                raise ErroApi(f"{onde}: resposta fora do formato")
            # Só a página vazia é o fim: o servidor pode ter um teto de linhas por pedido abaixo de POR_PAGINA.
            if not pagina:
                return linhas
            linhas.extend(pagina)
            deslocamento += len(pagina)
