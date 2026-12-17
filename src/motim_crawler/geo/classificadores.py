"""Os dois classificadores pagos do MOT-431: o Claude Haiku 5.5 e o GPT-6 Luna (card MOT-435).

Cada classificador é uma função ``Pedido -> str`` (o protocolo ``Classificador`` de ``classificacao.py``): manda a
regra como instrução e a pergunta, os nomes e a resposta como dado, e devolve o texto cru da saída do modelo. Quem lê
e valida a saída é o ``classificacao.ler_saida``. Este módulo só chama a API, conta tokens e custo e para no teto.

Decisões do Felipe em 17/12/2026:
- os modelos, os preços, o esforço e os tetos são constantes deste módulo, fora do ``config/geo.toml``, que entra no
  hash da versão da série;
- as chamadas passam pelo mesmo transporte dos motores (``motores._enviar``), sem pacote novo; os testes só usam
  transporte falso;
- esforço baixo e teto de saída fixo nos dois modelos: o raciocínio é cobrado como saída, e a estimativa de custo do
  desenho não o contava;
- teto de gasto por rodada (``TETO_RODADA_USD``): a chamada que passaria do teto não sai.

O teto (revisão da PR 109):
- antes de cada chamada, o orçamento reserva o pior caso dela (``_pior_caso``) e recusa se o gasto mais o reservado
  mais esse pior caso passar do teto; depois da chamada, a reserva vira o custo de verdade;
- falha que pode ter sido cobrada conta: rede ou tempo esgotado, 5xx e 200 que não é JSON somam o pior caso; o 200 do
  Luna com ``failed`` ou ``cancelled`` soma o uso que veio, ou o pior caso. 4xx (pedido recusado antes de rodar) não
  soma nada;
- reserva e acerto ficam sob uma trava, para chamadas em paralelo não passarem juntas pelo mesmo resto de teto;
- ``conferir_par`` confere, antes do Haiku, que o Haiku e o Luna cabem juntos, para a resposta não ficar com um
  classificador só.

Regras:
- falha da API (rede, cota, chave, corpo recusado) vira ``FalhaClassificador`` e sobe para quem chamou: o
  ``classificar`` não a transforma em "a revisar";
- saída cortada no teto ou recusada pelo modelo volta como texto (vazio ou incompleto). O ``ler_saida`` a invalida, e
  o motivo da parada fica em ``Chamada.parada``;
- o Haiku não recebe ``thinking`` (o padrão do 5.5 é adaptativo) nem ``temperature``; o Luna vai com ``store: false``,
  para a OpenAI não guardar a resposta coletada.
"""

from __future__ import annotations

import math
import threading
from collections.abc import Mapping
from dataclasses import dataclass

from motim_crawler.geo import motores
from motim_crawler.geo.classificacao import Pedido
from motim_crawler.geo.config import VARIAVEIS_MOTOR
from motim_crawler.http import Transporte, chave_bem_formada

MODELO_HAIKU = "claude-haiku-5-5"
MODELO_LUNA = "gpt-6-luna"
# O nome gravado em geo.classificacoes.classificador.
NOME_HAIKU = "haiku-5-5"
NOME_LUNA = "gpt-6-luna"
ESFORCO = "low"
# Saída e raciocínio juntos. O JSON de uma resposta com 5 nomes fica perto de 500 tokens.
MAX_SAIDA = 1500
TIMEOUT_SEGUNDOS = 60.0
TETO_RODADA_USD = 0.50

# US$ por milhão de tokens (entrada, saída), conferidos em 17/12/2026. Acima do limite de entrada a tarifa muda.
# - Haiku 5.5: tabela de modelos da skill da API da Anthropic (cache de 03/11/2026): 0,10 e 0,50; acima de 100 mil
#   tokens de entrada, 0,50 e 2,50. Esforço: o padrão do Haiku 5.5 é medium, e low é aceito.
# - GPT-6 Luna: https://developers.openai.com/api/docs/models/gpt-6-luna (id gpt-6-luna; reasoning.effort aceita
#   none a max, padrão medium; 0,10 de entrada e 0,50 de saída; acima de 272 mil tokens de entrada, 2x a entrada e
#   1,5x a saída) e https://developers.openai.com/api/docs/pricing. O id foi conferido também na API pelo Felipe em
#   17/12 (GET /v1/models/gpt-6-luna, sem data de desligamento). O preço igual ao do Haiku é coincidência das tabelas.
PRECO_HAIKU = (0.10, 0.50)
PRECO_HAIKU_LONGO = (0.50, 2.50)
LIMITE_HAIKU = 100_000
PRECO_LUNA = (0.10, 0.50)
PRECO_LUNA_LONGO = (0.20, 0.75)
LIMITE_LUNA = 272_000
# O detalhe de uma falha vai para geo.chamadas_classificacao.erro, que aceita até 500 caracteres.
MAX_DETALHE = 500


class FalhaClassificador(RuntimeError):
    """A chamada não trouxe saída do modelo. ``desfecho`` é o de ``motores`` (transitório, erro de conta, erro)."""

    def __init__(self, classificador: str, desfecho: str, detalhe: str) -> None:
        detalhe = detalhe.strip()[:MAX_DETALHE] or "sem detalhe"
        super().__init__(f"{classificador}: {desfecho}: {detalhe}"[:MAX_DETALHE])
        self.classificador = classificador
        self.desfecho = desfecho
        self.detalhe = detalhe


class TetoDeCusto(FalhaClassificador):
    """O gasto da rodada chegou ao teto: a chamada não saiu."""


@dataclass(frozen=True)
class Chamada:
    """Uma chamada a um classificador: o que a API disse do modelo, dos tokens e da parada, e o custo calculado."""

    classificador: str
    modelo: str
    tokens_entrada: int | None
    tokens_saida: int | None
    custo_usd: float | None
    parada: str


class Orcamento:
    """O gasto da rodada, somado entre os classificadores. Cada chamada reserva o pior caso antes de sair e acerta o
    custo de verdade depois; a chamada que poderia passar do teto não sai. Seguro entre threads."""

    def __init__(self, teto_usd: float = TETO_RODADA_USD) -> None:
        if not (isinstance(teto_usd, (int, float)) and math.isfinite(teto_usd) and teto_usd > 0):
            raise ValueError("o teto precisa ser um número finito e positivo")
        self.teto_usd = float(teto_usd)
        self.gasto_usd = 0.0
        self.reservado_usd = 0.0
        self._trava = threading.Lock()

    def _recusar_se_passa(self, classificador: str, valor_usd: float) -> None:
        # Chamado com a trava. Igual ao teto cabe; acima, não.
        if self.gasto_usd + self.reservado_usd + valor_usd > self.teto_usd:
            raise TetoDeCusto(classificador, motores.ERRO,
                              f"teto da rodada: gasto US$ {self.gasto_usd:.6f}, reservado US$ "
                              f"{self.reservado_usd:.6f}, a chamada pode custar US$ {valor_usd:.6f}, teto US$ "
                              f"{self.teto_usd:.2f}")

    def conferir(self, classificador: str, valor_usd: float) -> None:
        """Recusa (``TetoDeCusto``) se ``valor_usd`` não cabe no que sobra, sem reservar nada."""
        with self._trava:
            self._recusar_se_passa(classificador, valor_usd)

    def reservar(self, classificador: str, valor_usd: float) -> float:
        """Reserva ``valor_usd`` para uma chamada, ou recusa com ``TetoDeCusto``. Devolve a reserva, para o acerto."""
        with self._trava:
            self._recusar_se_passa(classificador, valor_usd)
            self.reservado_usd += valor_usd
            return valor_usd

    def acertar(self, reserva_usd: float, custo_usd: float) -> None:
        """Troca a reserva pelo custo de verdade (zero quando a chamada não foi cobrada)."""
        with self._trava:
            self.reservado_usd = max(0.0, self.reservado_usd - reserva_usd)
            self.gasto_usd += custo_usd


def _custo(entrada: int | None, saida: int | None, preco: tuple[float, float], preco_longo: tuple[float, float],
           limite: int) -> float | None:
    if entrada is None or saida is None:
        return None
    por_entrada, por_saida = preco_longo if entrada > limite else preco
    return (entrada * por_entrada + saida * por_saida) / 1_000_000


def _pior_caso(pedido: Pedido, preco_longo: tuple[float, float]) -> float:
    """O custo a somar no orçamento quando a API não diz os tokens: um token por caractere, o teto de saída e a
    tarifa mais cara. Fica acima do real, para o teto nunca deixar passar."""
    entrada = len(pedido.sistema) + len(pedido.usuario)
    return (entrada * preco_longo[0] + MAX_SAIDA * preco_longo[1]) / 1_000_000


class _Classificador:
    nome: str
    modelo: str
    url: str
    preco: tuple[float, float]
    preco_longo: tuple[float, float]
    limite: int

    def __init__(self, chave: str, transporte: Transporte, orcamento: Orcamento) -> None:
        self._chave = chave
        self._transporte = transporte
        self.orcamento = orcamento
        self.chamadas: list[Chamada] = []

    @property
    def ultima(self) -> Chamada | None:
        """A chamada do último pedido: quem grava lê daqui o modelo, os tokens e o custo."""
        return self.chamadas[-1] if self.chamadas else None

    def pior_caso(self, pedido: Pedido) -> float:
        return _pior_caso(pedido, self.preco_longo)

    def __call__(self, pedido: Pedido) -> str:
        if not chave_bem_formada(self._chave):
            raise FalhaClassificador(self.nome, motores.ERRO_CONTA, "chave ausente ou malformada")
        pior = self.pior_caso(pedido)
        reserva = self.orcamento.reservar(self.nome, pior)
        # Até o acerto, o que conta é o pior caso: uma exceção no meio deixa a chamada cobrada pelo teto.
        cobrado = pior
        try:
            dados, falha = motores._enviar(self._transporte, self.url, self._cabecalhos(), self._corpo(pedido),
                                           TIMEOUT_SEGUNDOS)
            if falha is not None:
                # 4xx: a API recusou o pedido antes de rodar o modelo. O resto (rede, tempo esgotado, 5xx, 200 que
                # não é JSON) pode ter sido cobrado.
                if falha.status is not None and 400 <= falha.status < 500:
                    cobrado = 0.0
                raise FalhaClassificador(self.nome, falha.desfecho, falha.detalhe)
            assert dados is not None
            modelo, entrada, saida = self._uso(dados)
            custo = _custo(entrada, saida, self.preco, self.preco_longo, self.limite)
            cobrado = custo if custo is not None else pior
            ruim = self._falhou(dados)
            if ruim is not None:
                raise FalhaClassificador(self.nome, motores.ERRO, ruim)
            texto, parada = self._ler(dados)
            self.chamadas.append(Chamada(self.nome, modelo or self.modelo, entrada, saida, custo, parada))
            return texto
        finally:
            self.orcamento.acertar(reserva, cobrado)

    def _cabecalhos(self) -> dict[str, str]:
        raise NotImplementedError

    def _corpo(self, pedido: Pedido) -> dict:
        raise NotImplementedError

    def _uso(self, dados: dict) -> tuple[str, int | None, int | None]:
        """O modelo devolvido e os tokens de entrada e de saída (None quando a API não diz)."""
        raise NotImplementedError

    def _falhou(self, dados: dict) -> str | None:
        """O motivo, quando a resposta 200 diz que a geração falhou; None quando há saída para ler."""
        return None

    def _ler(self, dados: dict) -> tuple[str, str]:
        """O texto da saída e o motivo da parada."""
        raise NotImplementedError


class Haiku(_Classificador):
    """Claude Haiku 5.5 pela Messages API, sem ferramenta e com esforço baixo."""

    nome, modelo, url = NOME_HAIKU, MODELO_HAIKU, motores.URL_CLAUDE
    preco, preco_longo, limite = PRECO_HAIKU, PRECO_HAIKU_LONGO, LIMITE_HAIKU

    def _cabecalhos(self) -> dict[str, str]:
        return {"x-api-key": self._chave, "anthropic-version": motores.VERSAO_API_CLAUDE}

    def _corpo(self, pedido: Pedido) -> dict:
        return {"model": self.modelo, "max_tokens": MAX_SAIDA, "system": pedido.sistema,
                "messages": [{"role": "user", "content": pedido.usuario}],
                "output_config": {"effort": ESFORCO}}

    def _uso(self, dados: dict) -> tuple[str, int | None, int | None]:
        uso = motores._dict(dados.get("usage"))
        # Sem input_tokens válido, a entrada é desconhecida (o pior caso vale), mesmo que venham os de cache.
        entrada = None
        if motores._inteiro(uso.get("input_tokens")) is not None:
            entrada = motores._soma(uso.get("input_tokens"), uso.get("cache_read_input_tokens"),
                                    uso.get("cache_creation_input_tokens"))
        # output_tokens já inclui o raciocínio.
        return motores._texto(dados.get("model")), entrada, motores._inteiro(uso.get("output_tokens"))

    def _ler(self, dados: dict) -> tuple[str, str]:
        # Os blocos de raciocínio ficam de fora: a saída é só o texto.
        texto = "".join(motores._texto(b.get("text")) for b in motores._lista(dados.get("content"))
                        if isinstance(b, dict) and b.get("type") == "text")
        parada = str(dados.get("stop_reason"))
        if parada == "refusal":
            parada += ": " + str(motores._dict(dados.get("stop_details")).get("category", "sem categoria"))
        return texto, parada


class Luna(_Classificador):
    """GPT-6 Luna pela Responses API, sem ferramenta, com esforço baixo e sem guardar a resposta na OpenAI."""

    nome, modelo, url = NOME_LUNA, MODELO_LUNA, motores.URL_CHATGPT
    preco, preco_longo, limite = PRECO_LUNA, PRECO_LUNA_LONGO, LIMITE_LUNA

    def _cabecalhos(self) -> dict[str, str]:
        return {"authorization": f"Bearer {self._chave}"}

    def _corpo(self, pedido: Pedido) -> dict:
        return {"model": self.modelo, "instructions": pedido.sistema, "input": pedido.usuario,
                "max_output_tokens": MAX_SAIDA, "reasoning": {"effort": ESFORCO}, "store": False}

    def _uso(self, dados: dict) -> tuple[str, int | None, int | None]:
        uso = motores._dict(dados.get("usage"))
        # Na OpenAI os tokens de raciocínio já estão dentro de output_tokens.
        return (motores._texto(dados.get("model")), motores._inteiro(uso.get("input_tokens")),
                motores._inteiro(uso.get("output_tokens")))

    def _falhou(self, dados: dict) -> str | None:
        situacao = dados.get("status")
        if situacao in ("completed", "incomplete"):
            return None
        codigo = motores._dict(dados.get("error")).get("code", "sem código")
        return f"situação {situacao}: {codigo}"

    def _ler(self, dados: dict) -> tuple[str, str]:
        situacao = dados.get("status")
        texto, recusa = [], False
        for item in motores._lista(dados.get("output")):
            if not isinstance(item, dict) or item.get("type") != "message":
                continue
            for parte in motores._lista(item.get("content")):
                if isinstance(parte, dict) and parte.get("type") == "output_text":
                    texto.append(motores._texto(parte.get("text")))
                elif isinstance(parte, dict) and parte.get("type") == "refusal":
                    recusa = True
                    texto.append(motores._texto(parte.get("refusal")))
        parada = "refusal" if recusa else str(situacao)
        if situacao == "incomplete":
            parada += ": " + str(motores._dict(dados.get("incomplete_details")).get("reason", "sem motivo"))
        return "".join(texto), parada


def conferir_par(haiku: Haiku, luna: Luna, pedido: Pedido) -> None:
    """Antes do Haiku: recusa (``TetoDeCusto``) se o pior caso dos dois juntos não cabe no orçamento, para a resposta
    não ficar classificada por um só. Os dois precisam dividir o mesmo orçamento."""
    if haiku.orcamento is not luna.orcamento:
        raise ValueError("o Haiku e o Luna precisam do mesmo orçamento")
    haiku.orcamento.conferir(f"{haiku.nome}+{luna.nome}", haiku.pior_caso(pedido) + luna.pior_caso(pedido))


def classificadores(chaves: Mapping[str, str], transporte: Transporte,
                    orcamento: Orcamento | None = None) -> tuple[Haiku, Luna]:
    """Os dois classificadores, com as chaves das mesmas variáveis de ambiente dos motores e um orçamento comum.

    ``chaves`` é o ambiente (``os.environ``) ou um mapa com as mesmas variáveis. Chave ausente não falha aqui: falha
    na primeira chamada, como ``FalhaClassificador`` de conta.
    """
    comum = orcamento if orcamento is not None else Orcamento()
    return (Haiku(chaves.get(VARIAVEIS_MOTOR["claude"], "").strip(), transporte, comum),
            Luna(chaves.get(VARIAVEIS_MOTOR["chatgpt"], "").strip(), transporte, comum))
