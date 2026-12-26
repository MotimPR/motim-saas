"""Planeja e roda uma rodada: cada pergunta ativa de cada marca em cada motor.

- a rodada é retomável: o que já tem linha gravada não roda de novo;
- erro transitório (429, 5xx, rede) tem nova tentativa, com a espera que a API
  pedir ou uma espera crescente;
- erro de conta (chave, saldo, corpo recusado) para o motor na rodada: as
  outras perguntas dele não são tentadas, porque dariam o mesmo erro;
- o motor também para depois de algumas perguntas seguidas sem resposta,
  seja por esgotar as tentativas (cota vencida chega como erro passageiro, o
  429 do Gemini), seja por erro na resposta (vazia, malformada, busca que não
  terminou), seja por uma resposta que o código não conseguiu ler ou gravar:
  insistir gasta tempo e, nos dois últimos casos, dinheiro;
- chamada cobrada que não virou resposta (resposta vazia, busca que não
  terminou) entra no balanço como custo sem resposta;
- pergunta que falhou não ganha linha de resposta. Ela aparece na lista de
  falhas, a rodada sai como parcial, e ela ganha uma linha no arquivo de falhas
  da rodada (``<rodada>.falhas.jsonl``), com o desfecho, o motivo e o custo
  perdido, que vai ao banco com as respostas (regra do Felipe de 16/12/2026:
  tudo sempre é gravado no banco). A retomada não lê esse arquivo: a pergunta
  que falhou é refeita.
"""

from __future__ import annotations

import re
import threading
import time
from collections import Counter
from collections.abc import Callable, Iterable, Mapping
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass, field

from motim_crawler.geo import motores
from motim_crawler.geo.config import ConfigGeo, ConfigMotor
from motim_crawler.geo.log_publico import rotulo
from motim_crawler.geo.pool import Pool, Prompt
from motim_crawler.geo.rodadas import VERSAO_LINHA, Chave, Gravador
from motim_crawler.http import Transporte
from motim_crawler.relogio import Relogio, iso

ESPERA_MAXIMA = 60.0
# Perguntas seguidas de um motor sem resposta (tentativas esgotadas ou erro na resposta) antes de ele parar na rodada.
FALHAS_SEGUIDAS_MAX = 3
# Desfechos que só existem na linha de falha: o motor já tinha parado (a pergunta nem saiu) e o erro do próprio código.
PARADO, ERRO_INTERNO = "parado", "erro_interno"
TETO_TIPO = 60
_FORA_DO_TIPO = re.compile(r"[^A-Za-z0-9 _.-]")


def so_o_tipo(motivo: str) -> str:
    """O motivo de uma falha cortado no tipo, para o log, que é público.

    O detalhe da API (o que vem depois do primeiro ``:``, ou o ``[cota: …]``) pode ecoar a pergunta ou o corpo do
    pedido. O detalhe inteiro continua na linha de falha, que vai cifrada ao banco. Mesmo o pedaço de antes do corte
    pode trazer campo do corpo de erro da API (``HTTP <status> <type> <code>``, ``parada <finishReason>``): fica só
    o que um código de máquina usa (letra ASCII, dígito, espaço, ``_ . -``), com no máximo ``TETO_TIPO`` caracteres.
    """
    tipo = motivo.split(":", 1)[0].split("[", 1)[0].split(";", 1)[0]
    tipo = " ".join(_FORA_DO_TIPO.sub(" ", tipo).split())[:TETO_TIPO].strip()
    return tipo or "sem tipo"


@dataclass(frozen=True)
class Tarefa:
    pool: Pool
    prompt: Prompt
    motor: ConfigMotor

    @property
    def chave(self) -> Chave:
        return (self.pool.slug, self.prompt.id, self.motor.nome)


@dataclass
class Balanco:
    gravadas: int = 0
    desfechos: Counter = field(default_factory=Counter)
    sem_busca: int = 0
    custo_usd: float = 0.0
    sem_custo: int = 0
    falhas: list[tuple[Chave, str]] = field(default_factory=list)
    motores_parados: dict[str, str] = field(default_factory=dict)
    por_motor: Counter = field(default_factory=Counter)
    custo_sem_resposta: float = 0.0
    falhas_gravadas: int = 0
    falhas_sem_linha: int = 0


def planejar(pools: Iterable[Pool], motores_da_rodada: Iterable[ConfigMotor], feitas: set[Chave],
             limite: int | None = None) -> list[Tarefa]:
    """As chamadas que faltam, uma por (marca, pergunta, motor), mesmo que um motor ou uma marca venha repetido.

    ``limite`` corta o pool nas N primeiras perguntas ativas de cada marca.
    """
    lista_motores = list(motores_da_rodada)
    tarefas = []
    vistas = set(feitas)
    for pool in pools:
        ativos = pool.ativos()[:limite] if limite else pool.ativos()
        for prompt in ativos:
            for motor in lista_motores:
                tarefa = Tarefa(pool, prompt, motor)
                if tarefa.chave not in vistas:
                    vistas.add(tarefa.chave)
                    tarefas.append(tarefa)
    return tarefas


def teto_de_busca(tarefas: Iterable[Tarefa]) -> float:
    """O gasto com busca do plano, em dólar, com uma tentativa por pergunta.

    Os tokens entram por cima e dependem da resposta; nova tentativa e retomada de busca pausada também.
    """
    return round(sum(t.motor.buscas_max * t.motor.preco_busca for t in tarefas), 4)


def _linha(tarefa: Tarefa, rodada: str, config: ConfigGeo, resposta: motores.Resposta, coletado_em: str,
           tentativas: int, duracao_ms: int) -> dict:
    estimado = tarefa.motor.custo(resposta.tokens_entrada, resposta.tokens_saida, resposta.buscas)
    custo = resposta.custo_informado if resposta.custo_informado is not None else estimado
    prompt = tarefa.prompt
    return {
        "v": VERSAO_LINHA, "rodada": rodada, "marca": tarefa.pool.slug, "prompt_id": prompt.id,
        "motor": tarefa.motor.nome, "coletado_em": coletado_em,
        # A resposta da API não é a da tela do app: a origem fica em cada linha.
        "origem": "api", "modelo_pedido": tarefa.motor.modelo, "modelo": resposta.modelo,
        "prompt": {"texto": prompt.texto, "funcao": prompt.funcao, "tipo": prompt.tipo,
                   "territorio": prompt.territorio, "grupo": prompt.grupo},
        "desfecho": resposta.desfecho, "detalhe": resposta.detalhe, "texto": resposta.texto,
        "fontes": [f.como_dict() for f in resposta.fontes], "consultas": list(resposta.consultas),
        "buscas": resposta.buscas, "tokens_entrada": resposta.tokens_entrada, "tokens_saida": resposta.tokens_saida,
        "custo_usd": custo,
        "custo_origem": None if custo is None else ("api" if resposta.custo_informado is not None else "estimado"),
        "config_versao": config.versao, "pool_versao": tarefa.pool.versao, "tentativas": tentativas,
        "duracao_ms": duracao_ms, "cru": resposta.cru}


def _linha_de_falha(tarefa: Tarefa, rodada: str, config: ConfigGeo, desfecho: str, detalhe: str, coletado_em: str,
                    resposta: motores.Resposta | None, custo: float | None, custo_origem: str | None, tentativas: int,
                    duracao_ms: int | None) -> dict:
    """A linha da pergunta que ficou sem resposta: as mesmas chaves da linha de resposta, sem texto e sem fontes.

    O corpo cru fica de fora: num erro ele pode repetir o pedido ou a mensagem da API. O detalhe já vem sem o que
    parece chave (``motores``).
    """
    prompt = tarefa.prompt
    return {
        "v": VERSAO_LINHA, "rodada": rodada, "marca": tarefa.pool.slug, "prompt_id": prompt.id,
        "motor": tarefa.motor.nome, "coletado_em": coletado_em,
        "origem": "api", "modelo_pedido": tarefa.motor.modelo, "modelo": resposta.modelo if resposta else None,
        "prompt": {"texto": prompt.texto, "funcao": prompt.funcao, "tipo": prompt.tipo,
                   "territorio": prompt.territorio, "grupo": prompt.grupo},
        "desfecho": desfecho, "detalhe": detalhe, "texto": None, "fontes": [], "consultas": [],
        "buscas": resposta.buscas if resposta else None,
        "tokens_entrada": resposta.tokens_entrada if resposta else None,
        "tokens_saida": resposta.tokens_saida if resposta else None,
        "custo_usd": None if custo is None else round(custo, 6), "custo_origem": None if custo is None else custo_origem,
        "config_versao": config.versao, "pool_versao": tarefa.pool.versao, "tentativas": tentativas,
        "duracao_ms": duracao_ms}


def _no_log(tarefa: Tarefa, posicoes: Mapping[str, int]) -> str:
    """A tarefa no log público, sem o nome da marca nem o id da pergunta, que começa por ele: só as posições."""
    pergunta = next((i for i, p in enumerate(tarefa.pool.prompts, 1) if p.id == tarefa.prompt.id), 0)
    return f"{rotulo(tarefa.pool.slug, posicoes)}, pergunta {pergunta}, {tarefa.motor.nome}"


def rodar(tarefas: list[Tarefa], *, rodada: str, config: ConfigGeo, chaves: Mapping[str, str], gravador: Gravador,
          transporte: Transporte, relogio: Relogio, dormir: Callable[[float], None] = time.sleep,
          perguntar: Callable[[motores.Pedido, Transporte], motores.Resposta] = motores.perguntar,
          avisar: Callable[[str], None] | None = None, falhas: Gravador | None = None,
          posicoes: Mapping[str, int] | None = None) -> Balanco:
    """Faz as chamadas. ``gravador`` recebe as respostas; ``falhas``, quando há, uma linha por pergunta sem resposta.

    ``avisar`` escreve no log público: a marca vai pela posição (``posicoes``, de ``pool.posicoes``), nunca pelo nome.
    """
    balanco = Balanco()
    trava = threading.Lock()
    seguidas: Counter = Counter()

    def sem_resposta(nome: str, detalhe: str) -> None:
        """Conta a pergunta sem resposta do motor e o para quando as seguidas chegam ao limite."""
        with trava:
            seguidas[nome] += 1
            if seguidas[nome] >= FALHAS_SEGUIDAS_MAX:
                balanco.motores_parados.setdefault(
                    nome, f"{seguidas[nome]} perguntas seguidas sem resposta; a última: {detalhe}")

    def falhou(tarefa: Tarefa, motivo: str, desfecho: str, *, resposta: motores.Resposta | None = None,
               gasto: float | None = None, origem: str | None = None, tentativas: int = 0,
               inicio: float | None = None) -> None:
        with trava:
            balanco.falhas.append((tarefa.chave, motivo))
        if avisar:
            avisar(f"falhou {_no_log(tarefa, posicoes or {})}: {so_o_tipo(motivo)}")
        if falhas is None:
            return None
        duracao = None if inicio is None else int((time.monotonic() - inicio) * 1000)
        try:
            falhas.gravar(_linha_de_falha(tarefa, rodada, config, desfecho, motivo, iso(relogio()), resposta, gasto,
                                          origem, tentativas, duracao))
        except Exception as exc:  # a linha de falha que não foi escrita é contada e sai no balanço
            with trava:
                balanco.falhas_sem_linha += 1
            if avisar:
                avisar(f"linha de falha não gravada {_no_log(tarefa, posicoes or {})}: {type(exc).__name__}")
            return None
        with trava:
            balanco.falhas_gravadas += 1
        return None

    def uma(tarefa: Tarefa) -> None:
        nome = tarefa.motor.nome
        if nome in balanco.motores_parados:
            return falhou(tarefa, f"motor parado nesta rodada: {balanco.motores_parados[nome]}", PARADO)
        pedido = motores.Pedido(tarefa.prompt.texto, config, tarefa.motor, chaves.get(nome, ""))
        inicio = time.monotonic()
        # O que as tentativas sem resposta custaram: vai na linha de falha, se a pergunta acabar sem resposta.
        gasto, todas_informadas = 0.0, True
        for tentativa in range(1, config.tentativas + 1):
            resposta = perguntar(pedido, transporte)
            if resposta.desfecho not in motores.GRAVAVEIS:
                perdido = resposta.custo_informado
                if perdido is None:
                    todas_informadas = False
                    perdido = tarefa.motor.custo(resposta.tokens_entrada, resposta.tokens_saida, resposta.buscas or 0)
                gasto += perdido or 0.0
                if perdido:
                    with trava:
                        balanco.custo_sem_resposta += perdido
            if resposta.desfecho in motores.GRAVAVEIS:
                linha = _linha(tarefa, rodada, config, resposta, iso(relogio()), tentativa,
                               int((time.monotonic() - inicio) * 1000))
                gravador.gravar(linha)
                with trava:
                    balanco.gravadas += 1
                    balanco.por_motor[nome] += 1
                    seguidas[nome] = 0
                    balanco.desfechos[resposta.desfecho] += 1
                    balanco.sem_busca += 1 if not resposta.buscas else 0
                    if linha["custo_usd"] is None:
                        balanco.sem_custo += 1
                    else:
                        balanco.custo_usd += linha["custo_usd"]
                if avisar:
                    avisar(f"gravada {_no_log(tarefa, posicoes or {})}: {resposta.desfecho}, {len(resposta.fontes)} fontes")
                return None
            origem = "api" if todas_informadas else "estimado"
            if resposta.desfecho == motores.ERRO_CONTA:
                with trava:
                    balanco.motores_parados.setdefault(nome, resposta.detalhe)
                return falhou(tarefa, resposta.detalhe, motores.ERRO_CONTA, resposta=resposta, gasto=gasto,
                              origem=origem, tentativas=tentativa, inicio=inicio)
            if resposta.desfecho == motores.ERRO:
                sem_resposta(nome, resposta.detalhe)
                return falhou(tarefa, resposta.detalhe, motores.ERRO, resposta=resposta, gasto=gasto, origem=origem,
                              tentativas=tentativa, inicio=inicio)
            if tentativa < config.tentativas:
                espera = resposta.espera if resposta.espera is not None else 2.0 ** (tentativa + 1)
                dormir(min(espera, ESPERA_MAXIMA))
        sem_resposta(nome, resposta.detalhe)
        return falhou(tarefa, f"{resposta.detalhe} ({config.tentativas} tentativas)", resposta.desfecho,
                      resposta=resposta, gasto=gasto, origem="api" if todas_informadas else "estimado",
                      tentativas=config.tentativas, inicio=inicio)

    def protegida(tarefa: Tarefa) -> None:
        try:
            uma(tarefa)
        except Exception as exc:  # um formato inesperado numa resposta não derruba a rodada
            # A chamada pode ter sido cobrada: conta para a parada do motor, como a resposta com erro.
            motivo = f"erro interno: {type(exc).__name__}"
            sem_resposta(tarefa.motor.nome, motivo)
            falhou(tarefa, motivo, ERRO_INTERNO)

    with ThreadPoolExecutor(max_workers=config.paralelo) as executor:
        list(executor.map(protegida, tarefas))
    balanco.custo_usd = round(balanco.custo_usd, 4)
    balanco.custo_sem_resposta = round(balanco.custo_sem_resposta, 4)
    return balanco
