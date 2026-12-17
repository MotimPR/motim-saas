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

Regras:
- falha da API (rede, cota, chave, corpo recusado) vira ``FalhaClassificador`` e sobe para quem chamou: o
  ``classificar`` não a transforma em "a revisar";
- saída cortada no teto ou recusada pelo modelo volta como texto (vazio ou incompleto). O ``ler_saida`` a invalida, e
  o motivo da parada fica em ``Chamada.parada``;
- o Haiku não recebe ``thinking`` (o padrão do 5.5 é adaptativo) nem ``temperature``; o Luna vai com ``store: false``,
  para a OpenAI não guardar a resposta coletada.
"""

from __future__ import annotations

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

# US$ por milhão de tokens (entrada, saída), conferidos em 17/12/2026: Haiku 5.5 pela tabela da skill da API da
# Anthropic (cache de 03/11/2026); GPT-6 Luna pela página do modelo na OpenAI. Acima do limite de entrada a tarifa
# muda: Haiku US$ 0,50 e 2,50 acima de 100 mil tokens; Luna 2x a entrada e 1,5x a saída acima de 272 mil.
PRECO_HAIKU = (0.10, 0.50)
PRECO_HAIKU_LONGO = (0.50, 2.50)
LIMITE_HAIKU = 100_000
PRECO_LUNA = (0.10, 0.50)
PRECO_LUNA_LONGO = (0.20, 0.75)
LIMITE_LUNA = 272_000


class FalhaClassificador(RuntimeError):
    """A chamada não trouxe saída do modelo. ``desfecho`` é o de ``motores`` (transitório, erro de conta, erro)."""

    def __init__(self, classificador: str, desfecho: str, detalhe: str) -> None:
        super().__init__(f"{classificador}: {desfecho}: {detalhe}")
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
    """O gasto da rodada, somado entre os classificadores. Antes de cada chamada, confere o teto."""

    def __init__(self, teto_usd: float = TETO_RODADA_USD) -> None:
        if teto_usd <= 0:
            raise ValueError("o teto precisa ser positivo")
        self.teto_usd = teto_usd
        self.gasto_usd = 0.0

    def conferir(self, classificador: str) -> None:
        if self.gasto_usd >= self.teto_usd:
            raise TetoDeCusto(classificador, motores.ERRO,
                              f"teto da rodada atingido: US$ {self.gasto_usd:.4f} de US$ {self.teto_usd:.2f}")

    def somar(self, valor_usd: float) -> None:
        self.gasto_usd += valor_usd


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

    def __call__(self, pedido: Pedido) -> str:
        if not chave_bem_formada(self._chave):
            raise FalhaClassificador(self.nome, motores.ERRO_CONTA, "chave ausente ou malformada")
        self.orcamento.conferir(self.nome)
        dados, falha = motores._enviar(self._transporte, self.url, self._cabecalhos(), self._corpo(pedido),
                                       TIMEOUT_SEGUNDOS)
        if falha is not None:
            raise FalhaClassificador(self.nome, falha.desfecho, falha.detalhe)
        assert dados is not None
        texto, modelo, entrada, saida, parada = self._ler(dados)
        custo = _custo(entrada, saida, self.preco, self.preco_longo, self.limite)
        self.orcamento.somar(custo if custo is not None else _pior_caso(pedido, self.preco_longo))
        self.chamadas.append(Chamada(self.nome, modelo or self.modelo, entrada, saida, custo, parada))
        return texto

    def _cabecalhos(self) -> dict[str, str]:
        raise NotImplementedError

    def _corpo(self, pedido: Pedido) -> dict:
        raise NotImplementedError

    def _ler(self, dados: dict) -> tuple[str, str, int | None, int | None, str]:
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

    def _ler(self, dados: dict) -> tuple[str, str, int | None, int | None, str]:
        # Os blocos de raciocínio ficam de fora: a saída é só o texto.
        texto = "".join(motores._texto(b.get("text")) for b in motores._lista(dados.get("content"))
                        if isinstance(b, dict) and b.get("type") == "text")
        uso = motores._dict(dados.get("usage"))
        entrada = motores._soma(uso.get("input_tokens"), uso.get("cache_read_input_tokens"),
                                uso.get("cache_creation_input_tokens"))
        parada = str(dados.get("stop_reason"))
        if parada == "refusal":
            parada += ": " + str(motores._dict(dados.get("stop_details")).get("category", "sem categoria"))
        return texto, motores._texto(dados.get("model")), entrada, motores._inteiro(uso.get("output_tokens")), parada


class Luna(_Classificador):
    """GPT-6 Luna pela Responses API, sem ferramenta, com esforço baixo e sem guardar a resposta na OpenAI."""

    nome, modelo, url = NOME_LUNA, MODELO_LUNA, motores.URL_CHATGPT
    preco, preco_longo, limite = PRECO_LUNA, PRECO_LUNA_LONGO, LIMITE_LUNA

    def _cabecalhos(self) -> dict[str, str]:
        return {"authorization": f"Bearer {self._chave}"}

    def _corpo(self, pedido: Pedido) -> dict:
        return {"model": self.modelo, "instructions": pedido.sistema, "input": pedido.usuario,
                "max_output_tokens": MAX_SAIDA, "reasoning": {"effort": ESFORCO}, "store": False}

    def _ler(self, dados: dict) -> tuple[str, str, int | None, int | None, str]:
        situacao = dados.get("status")
        if situacao not in ("completed", "incomplete"):
            codigo = motores._dict(dados.get("error")).get("code", "sem código")
            raise FalhaClassificador(self.nome, motores.ERRO, f"situação {situacao}: {codigo}")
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
        uso = motores._dict(dados.get("usage"))
        # Na OpenAI os tokens de raciocínio já estão dentro de output_tokens.
        return ("".join(texto), motores._texto(dados.get("model")), motores._inteiro(uso.get("input_tokens")),
                motores._inteiro(uso.get("output_tokens")), parada)


def classificadores(chaves: Mapping[str, str], transporte: Transporte,
                    orcamento: Orcamento | None = None) -> tuple[Haiku, Luna]:
    """Os dois classificadores, com as chaves das mesmas variáveis de ambiente dos motores e um orçamento comum.

    ``chaves`` é o ambiente (``os.environ``) ou um mapa com as mesmas variáveis. Chave ausente não falha aqui: falha
    na primeira chamada, como ``FalhaClassificador`` de conta.
    """
    comum = orcamento if orcamento is not None else Orcamento()
    return (Haiku(chaves.get(VARIAVEIS_MOTOR["claude"], "").strip(), transporte, comum),
            Luna(chaves.get(VARIAVEIS_MOTOR["chatgpt"], "").strip(), transporte, comum))
