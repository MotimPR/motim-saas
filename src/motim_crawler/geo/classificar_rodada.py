"""A rodada grava os rótulos do classificador de recomendação e tom (MOT-437, do desenho do MOT-431).

``python -m motim_crawler.geo.classificar_rodada classificar --dados DIR [--apply]`` (job ``rodar``)
``python -m motim_crawler.geo.classificar_rodada gravar --dados DIR`` (job ``gravar``)

- ``classificar``: para cada resposta das rodadas em ``DIR/rodadas/`` que tem texto e cita ao menos um nome do pool
  (``classificacao.nomes_a_classificar``), pede a classificação ao Haiku 5.5 e ao GPT-6 Luna (``classificadores.py``)
  e grava uma linha por chamada em ``DIR/rodadas/<rodada>.classificacoes.jsonl``. Esse arquivo vai no artefato cifrado
  com as respostas. Sem ``--apply``, só conta o que seria pedido e o pior caso do custo: nenhuma API é chamada;
- ``gravar``: lê esses arquivos e grava em ``geo.chamadas_classificacao`` (uma linha por chamada) e em
  ``geo.classificacoes`` (uma linha por nome de chamada sem erro), presas à resposta que o ``banco.py`` acabou de
  gravar. Depois lê de volta e confere.

Decisões do Felipe em 17/12/2026 (MOT-437):
- "Job rodar, mesmas chaves": a classificação roda no job ``rodar``, com as mesmas variáveis de chave dos motores
  (``MOTIM_ANTHROPIC_TOKEN`` e ``MOTIM_OPENAI_TOKEN``), e a chave do banco fica só no job ``gravar``;
- "Interruptor desligado": o workflow só chama o ``classificar`` com a variável do repositório ``GEO_CLASSIFICAR``
  igual a ``true``;
- "Grava a coleta, fica vermelho": a falha do classificador (API, chave, teto) vira uma linha com erro e é gravada; o
  ``classificar`` termina com 1 e deixa a execução vermelha, mas a coleta e os rótulos que deram certo seguem para o
  banco. A saída inválida do modelo não é falha: vai ao banco como chamada com erro, e os nomes ficam para revisão
  humana. Erro nunca vira zero nem "sem classificação".

Regras:
- gravar de novo não duplica: as duas tabelas têm chave única, e o pedido ignora a linha que já existe. A
  ``service_role`` não tem update nem delete nelas (``saas_geo_5``);
- retomada (revisão da #115, achado 80; Felipe: "Não: refazer na próxima"): a chamada que falhou (API, chave, teto)
  não conta como feita, e o ``classificar`` seguinte na mesma pasta a refaz. No arquivo, a mesma chamada pode aparecer
  mais de uma vez; o ``gravar`` leva a última, que é o desfecho final;
- se o banco já tem a chamada com erro e o arquivo a traz sem erro, o banco fica como está (sem update): o ``gravar``
  conta essas chamadas no log e sai com 5 (decisão do Felipe de 17/12/2026, "Fica o erro, aviso e saída 5"). O
  contrário (sem erro no banco e com erro no arquivo) não acontece numa retomada, que não refaz chamada certa: é erro;
- a chave da API e o texto das respostas e dos rótulos nunca vão para o log, que é público: só contagens e o tipo da
  falha (o desfecho de ``motores``). O detalhe da falha vai só ao banco. O nome da marca também não: o log diz a posição
  dela na pasta dos pools (``log_publico``);
- retomada: rodar o ``classificar`` de novo na mesma pasta só faz as chamadas que faltam no arquivo;
- resposta repetida no arquivo da rodada (a mesma coleta: marca, pergunta, motor e hora; o mesmo artefato juntado duas
  vezes) é classificada uma vez só, como o ``banco.py``, que grava a primeira (revisão da #115, achado 35);
- a linha da rodada que o ``banco.py`` descarta (sem desfecho em texto ou sem hora com fuso) não é classificada nem
  conta como a coleta: a linha válida seguinte da mesma coleta, que é a que o banco grava, ganha o rótulo (revisão da
  #135, achado 20);
- no ``gravar``, a linha com falha (API, chave, teto) não substitui a mesma chamada já lida sem falha: a retomada nunca
  escreve uma falha depois de um desfecho, então só um arquivo juntado à mão chega aqui (achado 35);
- caractere substituto solto (U+D800 a U+DFFF) no nome ou no trecho vira U+FFFD, como o ``banco.py`` faz com o
  texto da resposta: o JSON do pedido não o codifica em UTF-8 (achado 30).

Códigos de saída: 0 certo; 1 falha (no ``classificar``, alguma chamada falhou; no ``gravar``, API, conferência ou
chamada sem erro no banco com erro no arquivo); 2 argumento; 5 (no ``gravar``) gravou o resto, mas linhas ilegíveis ou
fora do formato, ou chamadas que o banco já tem com erro, ficaram de fora; 7 chave ausente ou fora do formato.
"""

from __future__ import annotations

import argparse
import math
import os
import re
import sys
import threading
import time
from collections.abc import Callable, Mapping, Sequence
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from datetime import datetime, timezone
from pathlib import Path
from typing import TextIO

from motim_crawler.geo import banco, classificacao, classificadores, leitura, motores, rodadas
from motim_crawler.geo.config import PASTA_POOLS_PADRAO, VARIAVEIS_MOTOR, pasta_dados, pastas_do_cadastro
from motim_crawler.geo.log_publico import executar, rotulo
from motim_crawler.geo.pool import ErroPool, Pool, carregar_pools
from motim_crawler.geo.pool import posicoes as posicoes_dos_pools
from motim_crawler.http import Transporte, chave_bem_formada, transporte_urllib
from motim_crawler.relogio import Relogio, relogio_sistema

SAIDA_OK, SAIDA_FALHA, SAIDA_ARGUMENTO, SAIDA_DESCARTOU, SAIDA_SEM_CONFIGURAR = 0, 1, 2, 5, 7

VERSAO_LINHA = 1
# Chamadas em paralelo: cada trabalhador tem o seu par de classificadores, e os pares dividem o mesmo orçamento.
TRABALHADORES = 4
CHAVES_DOS_CLASSIFICADORES = (VARIAVEIS_MOTOR["claude"], VARIAVEIS_MOTOR["chatgpt"])

# Os checks de geo.chamadas_classificacao e de geo.classificacoes (saas_geo_5), conferidos antes de mandar: uma linha
# fora do formato faria o PostgREST recusar o pedido inteiro.
_CLASSIFICADOR = re.compile(r"[a-z0-9][a-z0-9._-]{0,63}", re.ASCII)
_VERSAO_REGRA = re.compile(r"[0-9a-f]{12}", re.ASCII)
_MODELO = re.compile(r"[A-Za-z0-9][A-Za-z0-9._:/-]{0,99}", re.ASCII)
ERRO_MAXIMO = 500
NOME_MAXIMO = 200
PAPEIS = ("marca", "concorrente")


# ---------------------------------------------------------------------------------------------------------------------
# classificar (job rodar)


@dataclass(frozen=True)
class Tarefa:
    """Uma resposta a classificar e os classificadores que ainda faltam nela."""

    rodada: str
    linha: dict
    pedido: classificacao.Pedido
    papeis: Mapping[str, str]
    faltam: tuple[str, ...]


def _chave_da_resposta(linha: dict) -> tuple[str, str, str, str]:
    return (linha["marca"], linha["prompt_id"], linha["motor"], str(linha.get("coletado_em")))


def _chave_da_coleta(linha: dict) -> tuple[str, str, str, datetime] | None:
    """A coleta como o ``banco.ler_lotes`` a vê: a hora lida em UTC (``Z`` e ``+00:00`` são a mesma).

    None na linha que o banco descarta (sem marca, pergunta ou motor, sem desfecho em texto ou sem hora com fuso): ela
    não vai ao banco, então não toma o lugar da coleta nem é paga (revisão da #135, achado 20, MOT-498).
    """
    instante = banco._instante(linha.get("coletado_em"))
    desfecho = linha.get("desfecho")
    if not linha["marca"] or not linha["prompt_id"] or not linha["motor"] or not isinstance(desfecho, str) or (
            not desfecho) or instante is None:
        return None
    return (linha["marca"], linha["prompt_id"], linha["motor"], instante)


def planejar(dados: Path, pools: Mapping[str, Pool], nomes: Sequence[str]) -> tuple[list[Tarefa], dict[str, int]]:
    """As respostas a classificar em todas as rodadas da pasta, e as contagens do que ficou de fora (e por quê)."""
    contagem = {"respostas": 0, "sem_texto": 0, "sem_nome": 0, "sem_pool": 0, "ja_feitas": 0, "repetidas": 0,
                "descartadas": 0}
    tarefas: list[Tarefa] = []
    for rodada in rodadas.listar_rodadas(dados):
        feitas: dict[tuple[str, str, str, str], set[str]] = {}
        for linha in rodadas.ler_classificacoes(dados, rodada)[0]:
            # A chamada que falhou não conta como feita: a retomada a refaz (achado 80 da #115).
            if linha.get("versao_regra") == classificacao.VERSAO_REGRA and linha.get("falha") is None:
                feitas.setdefault(_chave_da_resposta(linha), set()).add(str(linha.get("classificador")))
        vistas: set[tuple[str, str, str, datetime]] = set()
        for linha in rodadas.ler_rodada(dados, rodada)[0]:
            coleta = _chave_da_coleta(linha)
            if coleta is None:
                contagem["descartadas"] += 1
                continue
            # A mesma coleta repetida no arquivo: vale a primeira, como no banco.py, e não se paga duas vezes. A coleta
            # é vista antes do filtro de desfecho: a 1ª linha é a que o banco grava, mesmo que não seja gravável.
            if coleta in vistas:
                contagem["repetidas"] += 1
                continue
            vistas.add(coleta)
            if linha.get("desfecho") not in motores.GRAVAVEIS:
                continue
            contagem["respostas"] += 1
            texto = linha.get("texto")
            if not isinstance(texto, str) or not texto.strip():
                contagem["sem_texto"] += 1
                continue
            pool = pools.get(linha["marca"])
            if pool is None:
                contagem["sem_pool"] += 1
                continue
            mencoes = leitura.celula(linha, pool).mencoes
            achados = classificacao.nomes_a_classificar(mencoes)
            if not achados:
                contagem["sem_nome"] += 1
                continue
            faltam = tuple(n for n in nomes if n not in feitas.get(_chave_da_resposta(linha), set()))
            if not faltam:
                contagem["ja_feitas"] += 1
                continue
            prompt = linha.get("prompt")
            pergunta = prompt.get("texto") if isinstance(prompt, dict) else None
            pedido = classificacao.montar_pedido(pergunta if isinstance(pergunta, str) else "", texto, achados)
            tarefas.append(Tarefa(rodada, linha, pedido, {m.nome: m.papel for m in mencoes}, faltam))
    return tarefas, contagem


def _agora(relogio: Relogio) -> str:
    return relogio().astimezone(timezone.utc).isoformat()


def _linha(tarefa: Tarefa, classificador: str, modelo: str, relogio: Relogio, *, erro: str | None, falha: str | None,
           chamada: classificadores.Chamada | None = None,
           lidas: Sequence[classificacao.Classificacao] = ()) -> dict:
    """A linha do arquivo de classificações: a chave da resposta, a chamada e o que ela disse de cada nome.

    ``falha`` é o desfecho de ``motores`` quando a chamada não trouxe saída (API, chave, teto); ``erro`` é o motivo
    que vai a ``geo.chamadas_classificacao.erro``, com falha ou com saída inválida.
    """
    origem = tarefa.linha
    if erro is not None:
        erro = erro.strip()[:ERRO_MAXIMO].strip() or "sem detalhe"
    return {
        "v": VERSAO_LINHA, "rodada": tarefa.rodada, "marca": origem["marca"], "prompt_id": origem["prompt_id"],
        "motor": origem["motor"], "coletado_em": origem.get("coletado_em"), "classificador": classificador,
        "versao_regra": tarefa.pedido.versao_regra, "modelo": modelo, "erro": erro, "falha": falha,
        "tokens_entrada": chamada.tokens_entrada if chamada else None,
        "tokens_saida": chamada.tokens_saida if chamada else None,
        "custo_usd": chamada.custo_usd if chamada else None,
        "parada": chamada.parada if chamada else None, "classificado_em": _agora(relogio),
        "classificacoes": [{"nome": c.nome, "papel": tarefa.papeis.get(c.nome), "recomendacao": c.recomendacao,
                            "tom": c.tom, "trecho": c.trecho} for c in lidas]}


def _tipo(exc: classificadores.FalhaClassificador) -> str:
    """O tipo da falha para o log e para a contagem: ``teto`` ou o desfecho de ``motores``."""
    return "teto" if isinstance(exc, classificadores.TetoDeCusto) else exc.desfecho


def classificar_tarefa(tarefa: Tarefa, par: Sequence[classificadores._Classificador], relogio: Relogio) -> list[dict]:
    """As linhas das chamadas que faltam numa resposta. Falha de uma chamada vira linha com erro, e a outra segue."""
    pendentes = [c for c in par if c.nome in tarefa.faltam]
    try:
        # O pior caso de todas as que faltam cabe? Senão nenhuma sai, para a resposta não ficar com um modelo só.
        par[0].orcamento.conferir("+".join(c.nome for c in pendentes),
                                  sum(c.pior_caso(tarefa.pedido) for c in pendentes))
    except classificadores.TetoDeCusto as exc:
        return [_linha(tarefa, c.nome, c.modelo, relogio, erro=str(exc), falha=_tipo(exc)) for c in pendentes]
    linhas = []
    for c in pendentes:
        antes = len(c.chamadas)
        try:
            bruta = c(tarefa.pedido)
        except classificadores.FalhaClassificador as exc:
            linhas.append(_linha(tarefa, c.nome, c.modelo, relogio, erro=str(exc), falha=_tipo(exc)))
            continue
        chamada = c.chamadas[-1] if len(c.chamadas) > antes else None
        modelo = chamada.modelo if chamada is not None and _MODELO.fullmatch(chamada.modelo or "") else c.modelo
        try:
            lidas = classificacao.ler_saida(bruta, tarefa.pedido)
        except classificacao.ErroSaida as exc:
            linhas.append(_linha(tarefa, c.nome, modelo, relogio, erro=f"saída inválida: {exc}", falha=None,
                                 chamada=chamada))
            continue
        linhas.append(_linha(tarefa, c.nome, modelo, relogio, erro=None, falha=None, chamada=chamada, lidas=lidas))
    return linhas


def _classificar(args: argparse.Namespace, ambiente: Mapping[str, str], saida: TextIO, erro: TextIO,
                 transporte: Transporte, relogio: Relogio) -> int:
    dados = pasta_dados(args.dados)
    pools = {p.slug: p for p in carregar_pools(pastas_do_cadastro(args.pools or PASTA_POOLS_PADRAO), ())}
    nomes = (classificadores.NOME_HAIKU, classificadores.NOME_LUNA)
    tarefas, contagem = planejar(dados, pools, nomes)
    chamadas = sum(len(t.faltam) for t in tarefas)
    pior = sum(classificadores._pior_caso(t.pedido, classificadores.PRECO_HAIKU_LONGO if n == nomes[0]
                                          else classificadores.PRECO_LUNA_LONGO)
               for t in tarefas for n in t.faltam)
    print(f"classificação em {dados} (regra {classificacao.VERSAO_REGRA}): {contagem['respostas']} respostas, "
          f"{len(tarefas)} a classificar, {chamadas} chamadas; fora: {contagem['sem_texto']} sem texto, "
          f"{contagem['sem_nome']} sem nome do pool no texto, {contagem['sem_pool']} de marca sem pool, "
          f"{contagem['ja_feitas']} já classificadas, {contagem['repetidas']} repetidas (vale a primeira), "
          f"{contagem['descartadas']} descartadas (o banco não as grava); "
          f"pior caso US$ {pior:.4f} (teto US$ "
          f"{classificadores.TETO_RODADA_USD:.2f})", file=saida)
    if not tarefas:
        return SAIDA_OK
    if not args.apply:
        print("simulação: nenhuma API foi chamada. Para classificar de verdade, repita com --apply.", file=saida)
        return SAIDA_OK
    faltam = [v for v in CHAVES_DOS_CLASSIFICADORES if not chave_bem_formada(ambiente.get(v, "").strip())]
    if faltam:
        # Nenhuma chamada sai: com uma chave só, a resposta ficaria com um modelo só e sem decisão.
        print(f"chave de API ausente ou fora do formato no ambiente: {', '.join(faltam)}", file=erro)
        return SAIDA_SEM_CONFIGURAR
    orcamento = classificadores.Orcamento()
    local = threading.local()

    def par() -> tuple[classificadores.Haiku, classificadores.Luna]:
        if not hasattr(local, "par"):
            local.par = classificadores.classificadores(ambiente, transporte, orcamento)
        return local.par

    gravadores = {r: rodadas.Gravador(dados, r, classificacoes=True) for r in {t.rodada for t in tarefas}}
    placar: dict[str, dict[str, int]] = {n: {"validas": 0, "invalidas": 0} for n in nomes}
    falhas: dict[str, int] = {}
    trava = threading.Lock()

    def uma(tarefa: Tarefa) -> None:
        for linha in classificar_tarefa(tarefa, par(), relogio):
            gravadores[tarefa.rodada].gravar(linha)
            with trava:
                if linha["falha"] is not None:
                    falhas[linha["falha"]] = falhas.get(linha["falha"], 0) + 1
                else:
                    placar[linha["classificador"]]["invalidas" if linha["erro"] else "validas"] += 1

    with ThreadPoolExecutor(max_workers=TRABALHADORES) as executor:
        for futuro in [executor.submit(uma, t) for t in tarefas]:
            futuro.result()
    for nome, p in placar.items():
        print(f"  {nome}: {p['validas']} saídas válidas, {p['invalidas']} inválidas (vão para revisão humana)",
              file=saida)
    print(f"custo estimado US$ {orcamento.gasto_usd:.4f} de {chamadas} chamadas", file=saida)
    if falhas:
        # Só o tipo da falha: o detalhe vai ao banco, nunca ao log público.
        print("erro: chamadas que falharam, gravadas com o erro: "
              + ", ".join(f"{n} {d}" for d, n in sorted(falhas.items())), file=erro)
        return SAIDA_FALHA
    return SAIDA_OK


# ---------------------------------------------------------------------------------------------------------------------
# gravar (job gravar)


class LinhaInvalida(ValueError):
    """A linha do arquivo não cabe nas tabelas: fica de fora, e a saída é 5."""


def _inteiro(valor: object) -> int | None:
    if valor is None:
        return None
    if isinstance(valor, bool) or not isinstance(valor, int) or not 0 <= valor <= 2_147_483_647:
        raise LinhaInvalida("tokens fora do formato")
    return valor


def _custo(valor: object) -> float | int | None:
    if valor is None:
        return None
    if isinstance(valor, bool) or not isinstance(valor, (int, float)) or not math.isfinite(valor) or not (
            0 <= valor <= banco.CUSTO_MAXIMO):
        raise LinhaInvalida("custo fora do formato")
    return valor


_SUBSTITUTO = re.compile("[\ud800-\udfff]")


def _texto_limpo(valor: object, campo: str, maximo: int) -> str:
    if not isinstance(valor, str) or not valor or valor != valor.strip() or len(valor) > maximo or "\x00" in valor:
        raise LinhaInvalida(f"{campo} fora do formato")
    # Substituto solto não vai em UTF-8 e derrubaria o pedido: vira U+FFFD, com o mesmo tamanho (achado 30 da #115).
    return _SUBSTITUTO.sub("\N{REPLACEMENT CHARACTER}", valor)


def ler_chamada(linha: dict) -> tuple[tuple[str, str, datetime], dict, list[dict], bool]:
    """A chave da resposta (motor, pergunta, hora da coleta em UTC), a linha de ``chamadas_classificacao`` (sem o id da
    resposta), as de ``classificacoes`` (sem o id da chamada) e se a chamada falhou (API, chave, teto). Fora do formato
    das tabelas: ``LinhaInvalida``."""
    motor, prompt_id = linha.get("motor"), linha.get("prompt_id")
    instante = banco._instante(linha.get("coletado_em"))
    if not isinstance(motor, str) or not isinstance(prompt_id, str) or instante is None:
        raise LinhaInvalida("sem a chave da resposta")
    classificador, versao, modelo = linha.get("classificador"), linha.get("versao_regra"), linha.get("modelo")
    if not isinstance(classificador, str) or not _CLASSIFICADOR.fullmatch(classificador):
        raise LinhaInvalida("classificador fora do formato")
    if not isinstance(versao, str) or not _VERSAO_REGRA.fullmatch(versao):
        raise LinhaInvalida("versão da regra fora do formato")
    if not isinstance(modelo, str) or not _MODELO.fullmatch(modelo):
        raise LinhaInvalida("modelo fora do formato")
    motivo = linha.get("erro")
    if motivo is not None:
        if not isinstance(motivo, str) or not motivo.strip() or len(motivo) > ERRO_MAXIMO:
            raise LinhaInvalida("erro fora do formato")
        motivo = banco._TROCAR.sub("\N{REPLACEMENT CHARACTER}", motivo)
    falhou = linha.get("falha") is not None
    if falhou and motivo is None:
        raise LinhaInvalida("falha sem erro")
    classificado_em = banco._instante(linha.get("classificado_em"))
    if classificado_em is None:
        raise LinhaInvalida("hora da classificação fora do formato")
    chamada = {"classificador": classificador, "versao_regra": versao, "modelo": modelo, "erro": motivo,
               "tokens_entrada": _inteiro(linha.get("tokens_entrada")),
               "tokens_saida": _inteiro(linha.get("tokens_saida")), "custo_usd": _custo(linha.get("custo_usd")),
               "classificado_em": classificado_em.isoformat()}
    lidas = linha.get("classificacoes")
    if not isinstance(lidas, list) or (motivo is not None and lidas) or (motivo is None and not lidas):
        # Chamada com erro não tem nome; chamada sem erro tem ao menos um (só vai ao modelo resposta com nome).
        raise LinhaInvalida("classificações fora do formato")
    nomes = []
    for item in lidas:
        if not isinstance(item, dict):
            raise LinhaInvalida("classificação fora do formato")
        nome = _texto_limpo(item.get("nome"), "nome", NOME_MAXIMO)
        trecho = _texto_limpo(item.get("trecho"), "trecho", classificacao.TRECHO_MAX)
        recomendacao, tom, papel = item.get("recomendacao"), item.get("tom"), item.get("papel")
        if len(trecho) < classificacao.TRECHO_MIN or papel not in PAPEIS or recomendacao not in classificacao.RECOMENDACOES:
            raise LinhaInvalida("classificação fora do formato")
        if (tom is not None) if recomendacao == classificacao.NAO_E_A_MARCA else tom not in classificacao.TONS:
            raise LinhaInvalida("tom fora do formato")
        nomes.append({"nome": nome, "papel": papel, "recomendacao": recomendacao, "tom": tom, "trecho": trecho})
    if len({n["nome"] for n in nomes}) != len(nomes):
        raise LinhaInvalida("nome repetido")
    return (motor, prompt_id, instante), chamada, nomes, falhou


def _chamadas_no_banco(cliente: banco._Cliente, ids: Sequence[int], onde: str) -> dict[tuple[int, str, str], dict]:
    mapa: dict[tuple[int, str, str], dict] = {}
    for inicio in range(0, len(ids), banco.IDS_POR_LEITURA):
        grupo = ",".join(str(i) for i in ids[inicio:inicio + banco.IDS_POR_LEITURA])
        for linha in cliente.ler("chamadas_classificacao", "id,resposta_id,classificador,versao_regra,erro",
                                 [("resposta_id", f"in.({grupo})")], onde):
            chave = (linha.get("resposta_id"), linha.get("classificador"), linha.get("versao_regra"))
            if not isinstance(chave[0], int) or not isinstance(chave[1], str) or not isinstance(chave[2], str):
                raise banco.ErroBanco(f"{onde}: chamada fora do formato")
            banco._id(linha, onde)
            mapa[chave] = linha
    return mapa


def gravar_marca(cliente: banco._Cliente, marca: str, rodada: str, lidas: list[tuple], saida: TextIO,
                 no_log: str) -> int:
    """Grava as chamadas e as classificações de uma marca numa rodada, que já tem que estar no banco, e confere.

    Devolve quantas chamadas ficaram de fora porque o banco já as tem com erro e o arquivo as traz sem erro.
    ``no_log`` é como o log público chama a marca (``log_publico.rotulo``).
    """
    onde = f"{no_log} {rodada}: classificações"
    achadas = cliente.ler("rodadas", "id", [("marca", f"eq.{marca}"), ("rodada", f"eq.{rodada}")], onde)
    if len(achadas) != 1:
        raise banco.ErroBanco(f"{onde}: a rodada não está no banco ({len(achadas)} linhas)")
    respostas = banco._respostas_no_banco(cliente, banco._id(achadas[0], onde), onde)
    sem_resposta = [c for c, _, _, _ in lidas if c not in respostas]
    if sem_resposta:
        raise banco.ErroBanco(f"{onde}: {len(sem_resposta)} chamadas de respostas que não estão no banco")
    chamadas: dict[tuple[int, str, str], tuple[dict, list[dict]]] = {}
    sem_falha: set[tuple[int, str, str]] = set()
    for chave, chamada, nomes, falhou in lidas:
        linha = {"resposta_id": respostas[chave], **chamada}
        ident = (linha["resposta_id"], chamada["classificador"], chamada["versao_regra"])
        # A mesma chamada mais de uma vez no arquivo (a retomada refez a que falhou): vale a última, o desfecho final.
        # Só a falha não substitui um desfecho já lido sem falha (arquivo juntado à mão; achado 35 da #115).
        if falhou and ident in sem_falha:
            continue
        if not falhou:
            sem_falha.add(ident)
        chamadas[ident] = (linha, nomes)
    linhas = [linha for linha, _ in chamadas.values()]
    for inicio in range(0, len(linhas), banco.FONTES_POR_PEDIDO):
        cliente.inserir("chamadas_classificacao", linhas[inicio:inicio + banco.FONTES_POR_PEDIDO],
                        "resposta_id,classificador,versao_regra", f"{onde}: gravar as chamadas")
    no_banco = _chamadas_no_banco(cliente, sorted({k[0] for k in chamadas}), f"{onde}: conferir as chamadas")
    classificacoes, esperadas, presas_no_erro = [], set(), []
    for chave, (linha, nomes) in chamadas.items():
        gravada = no_banco.get(chave)
        if gravada is None:
            raise banco.ErroBanco(f"{onde}: {sum(1 for k in chamadas if k not in no_banco)} de {len(chamadas)} "
                                  "chamadas não estão no banco depois de gravar")
        if gravada.get("erro") is not None and linha["erro"] is None:
            # Sem update nem delete: o erro fica no banco, e a chamada conta como de fora (saída 5).
            presas_no_erro.append(chave)
            continue
        if gravada.get("erro") is None and linha["erro"] is not None:
            raise banco.ErroBanco(f"{onde}: chamada sem erro no banco e com erro no arquivo; nada foi trocado")
        ident = banco._id(gravada, onde)
        for nome in nomes:
            classificacoes.append({"chamada_id": ident, **nome})
            esperadas.add((ident, nome["nome"]))
    for inicio in range(0, len(classificacoes), banco.FONTES_POR_PEDIDO):
        cliente.inserir("classificacoes", classificacoes[inicio:inicio + banco.FONTES_POR_PEDIDO], "chamada_id,nome",
                        f"{onde}: gravar os nomes")
    ids = sorted(banco._id(no_banco[chave], onde) for chave in chamadas if chave not in presas_no_erro)
    lidos: set[tuple[int, str]] = set()
    for inicio in range(0, len(ids), banco.IDS_POR_LEITURA):
        grupo = ",".join(str(i) for i in ids[inicio:inicio + banco.IDS_POR_LEITURA])
        for linha in cliente.ler("classificacoes", "id,chamada_id,nome", [("chamada_id", f"in.({grupo})")],
                                 f"{onde}: conferir os nomes"):
            lidos.add((linha.get("chamada_id"), linha.get("nome")))
    if lidos - esperadas:
        raise banco.ErroBanco(f"{onde}: {len(lidos - esperadas)} nomes no banco que este arquivo não traz, nas mesmas "
                              "chamadas")
    if esperadas - lidos:
        raise banco.ErroBanco(f"{onde}: {len(esperadas - lidos)} de {len(esperadas)} nomes não estão no banco depois de "
                              "gravar")
    com_erro = sum(1 for linha, _ in chamadas.values() if linha["erro"] is not None)
    print(f"{onde}: {len(chamadas)} chamadas no banco ({com_erro} com erro), {len(esperadas)} nomes conferidos",
          file=saida)
    return len(presas_no_erro)


def _gravar(args: argparse.Namespace, cliente: banco._Cliente, saida: TextIO, erro: TextIO) -> int:
    dados = Path(args.dados)
    escolhidas = rodadas.listar_classificacoes(dados)
    if not escolhidas:
        print(f"nenhum arquivo de classificações em {dados}: nada a gravar", file=saida)
        return SAIDA_OK
    posicoes = posicoes_dos_pools(pastas_do_cadastro(args.pools or PASTA_POOLS_PADRAO))
    de_fora = com_erro = 0
    for rodada in escolhidas:
        linhas, ilegiveis = rodadas.ler_classificacoes(dados, rodada)
        de_fora += ilegiveis
        por_marca: dict[str, list[tuple]] = {}
        for linha in linhas:
            try:
                por_marca.setdefault(linha["marca"], []).append(ler_chamada(linha))
            except LinhaInvalida:
                de_fora += 1
        for marca, lidas in por_marca.items():
            no_log = rotulo(marca, posicoes)
            try:
                presas = gravar_marca(cliente, marca, rodada, lidas, saida, no_log)
            except banco.ErroBanco as exc:
                com_erro += 1
                print(f"erro: {exc}", file=erro)
                continue
            if presas:
                de_fora += presas
                print(f"aviso: {no_log} {rodada}: {presas} chamadas já estão no banco com erro e vieram sem erro no "
                      "arquivo; o erro fica no banco (sem update), e o rótulo novo não entra", file=erro)
    if com_erro:
        print(f"erro: {com_erro} marcas e rodadas sem as classificações gravadas por inteiro. Gravar de novo completa "
              "sem duplicar.", file=erro)
        return SAIDA_FALHA
    if de_fora:
        print(f"erro: {de_fora} linhas de classificação ficaram fora do banco (ilegíveis, fora do formato ou já com "
              "erro no banco)",
              file=erro)
        return SAIDA_DESCARTOU
    return SAIDA_OK


# ---------------------------------------------------------------------------------------------------------------------


def _argumentos() -> argparse.ArgumentParser:
    analisador = argparse.ArgumentParser(prog="python -m motim_crawler.geo.classificar_rodada",
                                         description="Classifica as respostas da rodada e grava os rótulos.")
    comandos = analisador.add_subparsers(dest="comando", required=True)
    classifica = comandos.add_parser("classificar", help="chama os classificadores (job rodar)")
    classifica.add_argument("--dados", help="pasta das rodadas (padrão: MOTIM_GEO_DADOS ou data/geo)")
    classifica.add_argument("--pools", help="pasta dos pools (padrão: config/geo)")
    classifica.add_argument("--apply", action="store_true", help="chama as APIs de verdade (pagas)")
    grava = comandos.add_parser("gravar", help="grava os rótulos no banco (job gravar)")
    grava.add_argument("--dados", required=True, help="pasta com rodadas/")
    grava.add_argument("--pools", help="pasta dos pools, que dá a posição de cada marca (padrão: config/geo)")
    return analisador


def main(argv: Sequence[str] | None = None, *, transporte: Transporte = transporte_urllib,
         ambiente: Mapping[str, str] | None = None, saida: TextIO | None = None, erro: TextIO | None = None,
         dormir: Callable[[float], None] | None = None, relogio: Relogio = relogio_sistema) -> int:
    saida, erro = saida or sys.stdout, erro or sys.stderr
    ambiente = os.environ if ambiente is None else ambiente
    try:
        args = _argumentos().parse_args(argv)
    except SystemExit as exc:
        return SAIDA_OK if exc.code in (0, None) else SAIDA_ARGUMENTO
    if args.comando == "classificar":
        try:
            return _classificar(args, ambiente, saida, erro, transporte, relogio)
        except ErroPool as exc:
            print(f"erro: {exc}", file=erro)
            return SAIDA_FALHA
    cliente = banco.cliente_do_ambiente(ambiente, transporte, dormir or time.sleep, erro)
    if cliente is None:
        return SAIDA_SEM_CONFIGURAR
    try:
        return _gravar(args, cliente, saida, erro)
    except ErroPool as exc:
        # No Actions, sem a origem do cadastro declarada (MOT-538): nenhum rótulo é gravado.
        print(f"erro: {exc}", file=erro)
        return SAIDA_FALHA


if __name__ == "__main__":
    raise SystemExit(executar(main))
