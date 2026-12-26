"""Grava as rodadas do monitor de GEO no Supabase, no esquema ``geo``.

``python -m motim_crawler.geo.banco [--dados DIR [--rodada NOME ...]] [--paineis DIR_PAINEIS]``
``python -m motim_crawler.geo.banco --ja-coletadas``

Com ``--dados``, lê ``DIR/rodadas/<rodada>.jsonl`` e
``DIR/rodadas/<rodada>.falhas.jsonl`` (o formato de ``rodadas.py``) e grava, por
marca e rodada, uma linha em ``geo.rodadas``, uma em ``geo.respostas`` por
coleta (pergunta, motor e hora da coleta, com a linha inteira do arquivo em
``registro``) e as fontes de cada resposta em ``geo.fontes``. Sem ``--rodada``,
grava todas as rodadas da pasta.

Com ``--paineis``, lê cada ``DIR_PAINEIS/<posição da marca>.json`` (o que
``python -m motim_crawler.geo painel --json`` grava) e grava em ``geo.paineis``
a leitura do painel, presa à rodada ``cobertura.ultima`` da marca (a última da
série), que já tem que estar no banco. Uma linha por rodada e
``versao_calculo`` (``v<versao dos dados>-<12 primeiros do GITHUB_SHA>``):
gravar de novo a mesma versão atualiza a linha, com ``gerado_em`` novo, porque
o app lê o painel de ``gerado_em`` mais novo da rodada (``geo.ler_painel``).
O ``gerado_em`` vai explícito, a hora UTC da gravação: o ``default now()`` da
coluna não vale no upsert. Painel com versão dos dados mais velha que um já
gravado na rodada não grava (código velho reexecutado). Depois de gravar, lê de
volta e confere que o painel desta gravação é o que o app vai ler.

Só grava painel o cálculo do topo da main. Uma reexecução de uma execução
antiga calcula com o código velho sobre o histórico de agora, e o painel dela,
com ``gerado_em`` mais novo, passaria a ser o que o app lê. O workflow lê o topo
(``MAIN_SHA``) e compara com este commit o que entra no cálculo: as árvores
``src/motim_crawler`` e ``config/geo`` e o arquivo do workflow
(``CALCULO_DO_TOPO``, ``igual`` ou ``diferente``). Commit do topo, ou outro com o
mesmo cálculo (um merge que não mexeu nele entrou durante a execução): grava.
Cálculo diferente: o painel não vai ao banco e a saída é falha, pedindo o "só
gravar" na main, porque o app esconde a rodada sem painel.

Subir ``VERSAO_DADOS`` pede o app pronto antes (``VERSOES_CONHECIDAS`` em
``app/src/painel/tipos.ts``): a trava acima não deixa voltar à versão anterior
gravando de novo, e o app recusa versão que não conhece.

Regra do Felipe (16/12/2026): tudo sempre é gravado no banco. Por isso:
- toda coleta entra, com qualquer desfecho e o custo. A pergunta que ficou sem
  resposta (erro, falta de crédito, erro passageiro esgotado, motor parado,
  erro interno) vem do arquivo de falhas da rodada e entra com o desfecho
  dela, sem texto e sem fontes: quem lê ``geo.respostas`` conta como resposta
  só ``recebida``, ``truncada`` e ``recusada``. Uma reexecução da mesma rodada paga as IAs de novo e vira outra
  linha, porque a chave única de ``geo.respostas`` inclui a hora da coleta
  (migração ``saas_geo_2``). A primeira coleta de cada pergunta é a de menor
  ``coletado_em``, como na leitura do painel;
- linha que o banco não consegue guardar (JSON cortado, mesmo no meio de um
  caractere, sem marca, pergunta, motor, desfecho ou hora com fuso) não para a
  gravação das outras, mas a saída é 5, e o workflow fica vermelho. Rodada sem
  nenhuma linha gravável é falha (1);
- erro da API numa marca não para as outras marcas e rodadas: elas são
  gravadas, e a saída é 1 no fim.

Outras regras:
- gravar de novo a mesma linha do arquivo não duplica nada e não muda o que
  já está no banco: cada tabela tem chave única, e o pedido diz para ignorar a
  linha que já existe. Uma gravação que caiu no meio se completa gravando
  de novo o mesmo arquivo: no workflow, pelo "Re-run job" só do job gravar,
  enquanto existe o artefato cifrado da execução (7 dias). Nunca o "Re-run
  failed jobs": com o job rodar também vermelho, ele roda as IAs de novo e
  paga outra vez (MOT-442). Com a gravação vermelha, o workflow não remonta o
  painel;
- no fim de cada rodada, o que foi gravado é lido de volta e conferido: cada
  coleta e cada fonte do arquivo tem que estar no banco, presa à coleta certa.
  Faltou alguma, é falha;
- a chave é a ``sb_secret_`` do projeto (a chave de serviço, que passa por cima
  das regras de acesso por linha). Vai só no cabeçalho ``apikey``, só para o
  endereço do projeto (``https://<ref>.supabase.co``), nunca no log. O
  transporte não segue redirecionamento;
- o Postgres não aceita o caractere nulo nem metade de um par de substitutos
  (surrogate) em texto, e o jsonb não aceita ``NaN``. Os dois primeiros viram
  ``U+FFFD`` e o número vira nulo antes de gravar, e a saída diz em quantas
  linhas isso aconteceu;
- nunca imprime a chave nem o conteúdo das respostas: só contagens, e do erro
  da API só o status HTTP e o código do PostgREST, sem a mensagem, que pode
  citar o valor recusado (MOT-434). Nem o nome da marca: o log é público, e
  cada mensagem diz a posição dela na pasta dos pools (``log_publico``). Marca
  sem pool é gravada do mesmo jeito e sai como "marca fora dos pools".

Com ``--ja-coletadas`` (MOT-452), só lê: imprime numa linha só, separadas por
espaço, as ``posição:rodada`` dos últimos ``JANELA_JA_COLETADAS`` dias (rodada sem
sufixo, a data pura; a posição é a da marca na pasta dos pools, porque o Actions
imprime a lista no log público) que já têm ao menos uma resposta recebida, truncada ou
recusada no banco. É o que o job ``conferir`` passa ao ``rodar``, para a
execução agendada (e a manual sem sufixo) não pagar as IAs de novo por um dia
que já foi coletado. Rodada só com falhas não conta: o dia em que tudo falhou
pode ser coletado de novo. Marca do banco sem pool não entra (não há o que
coletar), e a pasta de pools vazia é falha: sem posição, a lista sairia vazia e o
dia seria pago de novo.

Códigos de saída: 0 certo; 1 falha (API, conferência, painel ilegível ou nada
para gravar); 2 argumento; 5 gravou o resto, mas ficaram linhas de fora
(ilegíveis ou sem o mínimo); 7 variável de ambiente ausente ou fora do formato
(``SUPABASE_URL``, ``SUPABASE_SECRET_KEY`` e, com ``--paineis``, ``GITHUB_SHA`` e
``MAIN_SHA``). Com ``--paineis`` fora do topo, a saída é 1 se o cálculo do topo
for outro.
"""

from __future__ import annotations

import argparse
import json
import math
import os
import re
import sys
import time
from collections.abc import Callable, Mapping, Sequence
from dataclasses import dataclass, field
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import TextIO
from urllib.parse import urlencode

from motim_crawler.geo import motores, rodadas
from motim_crawler.geo.config import PASTA_POOLS_PADRAO, pastas_do_cadastro
from motim_crawler.geo.log_publico import executar, rotulo
from motim_crawler.geo.pool import ErroPool, conferir_cadastro
from motim_crawler.geo.pool import posicoes as posicoes_dos_pools
from motim_crawler.http import (FalhaRede, Requisicao, RespostaHttp, Transporte, cabecalho, chave_bem_formada,
                                ler_retry_after, transporte_urllib)
from motim_crawler.relogio import Relogio, relogio_sistema

SAIDA_OK, SAIDA_FALHA, SAIDA_ARGUMENTO, SAIDA_DESCARTOU, SAIDA_SEM_CONFIGURAR = 0, 1, 2, 5, 7

ESQUEMA = "geo"
PREFIXO_CHAVE = "sb_secret_"
_URL_PROJETO = re.compile(r"^https://[a-z0-9]{20}\.supabase\.co$")
TIMEOUT = 60.0
TENTATIVAS = 3
ESPERA_MAXIMA = 60.0
POR_PAGINA = 500
# Um pedido de respostas leva até 50 linhas ou ~4 MiB: a linha guarda o corpo cru da API (perto de 200 KiB em média).
RESPOSTAS_POR_PEDIDO = 50
BYTES_POR_PEDIDO = 4 * 1024 * 1024
FONTES_POR_PEDIDO = 1000
IDS_POR_LEITURA = 50
CUSTO_MAXIMO = 999_999  # numeric(12, 6)
# O índice btree de fontes.dominio recusa valor acima de ~2,7 KB; um nome de domínio tem no máximo 253 caracteres.
DOMINIO_MAXIMO = 253
_TROCAR = re.compile("[\x00\ud800-\udfff]")
_SHA = re.compile(r"^[0-9a-f]{40}$")
_SLUG = re.compile(r"^[a-z0-9-]+$")
# A rodada agendada leva o dia da hora marcada, no máximo 7 dias antes (rodadas.rodada_agendada): 8 cobre a virada do dia.
JANELA_JA_COLETADAS = 8
_DATA_PURA = re.compile(r"[0-9]{4}-[0-9]{2}-[0-9]{2}", re.ASCII)


class ErroBanco(Exception):
    """Falha que derruba a gravação. A mensagem já vem sem segredo nem conteúdo de resposta."""


# ---------------------------------------------------------------------------------------------------------------------
# Do arquivo da rodada para as linhas das tabelas


def _limpo(valor: object, trocas: list[int]) -> object:
    """O valor com o nulo e o substituto solto trocados por U+FFFD, em toda string (chaves de objeto inclusive).

    Número que não é finito (o ``json`` do Python lê ``NaN`` e ``Infinity``) vira nulo: o jsonb não o aceita.
    """
    if isinstance(valor, str):
        novo, quantas = _TROCAR.subn("�", valor)
        trocas[0] += quantas
        return novo
    if isinstance(valor, float) and not math.isfinite(valor):
        trocas[0] += 1
        return None
    if isinstance(valor, list):
        return [_limpo(v, trocas) for v in valor]
    if isinstance(valor, dict):
        return {_limpo(k, trocas): _limpo(v, trocas) for k, v in valor.items()}
    return valor


def _texto(valor: object) -> str | None:
    return valor if isinstance(valor, str) else None


def _instante(valor: object) -> datetime | None:
    """A hora da coleta, com fuso, em UTC; sem fuso ou ilegível, None."""
    if not isinstance(valor, str):
        return None
    try:
        lido = datetime.fromisoformat(valor)
    except ValueError:
        return None
    return lido.astimezone(timezone.utc) if lido.tzinfo is not None else None


def _custo(valor: object) -> float | int | None:
    if isinstance(valor, bool) or not isinstance(valor, (int, float)):
        return None
    if not math.isfinite(valor) or abs(valor) > CUSTO_MAXIMO:
        return None
    return valor


def _fontes(lista: object) -> list[dict]:
    """As fontes válidas, com a posição em que a IA as devolveu (começa em 1; a inválida deixa o buraco)."""
    if not isinstance(lista, list):
        return []
    fontes = []
    for posicao, fonte in enumerate(lista, 1):
        if not isinstance(fonte, dict):
            continue
        url = fonte.get("url")
        if not isinstance(url, str) or not url.strip():
            continue
        citada = fonte.get("citada")
        dominio = _texto(fonte.get("dominio"))
        if dominio is not None and len(dominio) > DOMINIO_MAXIMO:
            dominio = None
        fontes.append({"posicao": posicao, "url": url, "dominio": dominio,
                       "titulo": _texto(fonte.get("titulo")), "citada": citada if isinstance(citada, bool) else None})
    return fontes


@dataclass
class Resposta:
    motor: str
    prompt_id: str
    coletado_em: datetime  # em UTC
    linha: dict
    fontes: list[dict]

    @property
    def chave(self) -> tuple[str, str, datetime]:
        return (self.motor, self.prompt_id, self.coletado_em)


@dataclass
class Lote:
    """As coletas de uma marca numa rodada, já sem linha repetida."""

    marca: str
    rodada: str
    respostas: list[Resposta] = field(default_factory=list)


@dataclass
class Leitura:
    lotes: list[Lote]
    descartadas: int = 0
    ilegiveis: int = 0
    repetidas: int = 0
    trocas: int = 0
    falhas: int = 0


def ler_lotes(dados: Path, rodada: str) -> Leitura:
    """Os lotes de uma rodada, por marca, na ordem do arquivo.

    Cada coleta (marca, pergunta, motor e hora da coleta) entra uma vez: a mesma linha repetida no arquivo (o mesmo
    artefato juntado duas vezes) conta como repetida. Duas coletas da mesma pergunta (reexecução) entram as duas.
    """
    linhas, ilegiveis = rodadas.ler_rodada(dados, rodada)
    falhas, ilegiveis_falhas = rodadas.ler_falhas(dados, rodada)
    # As respostas vêm antes das falhas: na mesma coleta repetida, vale a resposta.
    linhas = linhas + falhas
    leitura = Leitura([], ilegiveis=ilegiveis + ilegiveis_falhas, falhas=len(falhas))
    por_marca: dict[str, Lote] = {}
    vistas: set[tuple[str, str, str, datetime]] = set()
    for linha in linhas:
        trocas = [0]
        limpa = _limpo(linha, trocas)
        marca, prompt_id, motor = limpa["marca"], limpa["prompt_id"], limpa["motor"]
        instante = _instante(limpa.get("coletado_em"))
        desfecho = limpa.get("desfecho")
        if not marca or not prompt_id or not motor or not isinstance(desfecho, str) or not desfecho or instante is None:
            leitura.descartadas += 1
            continue
        if (marca, prompt_id, motor, instante) in vistas:
            leitura.repetidas += 1
            continue
        vistas.add((marca, prompt_id, motor, instante))
        leitura.trocas += 1 if trocas[0] else 0
        lote = por_marca.get(marca)
        if lote is None:
            lote = por_marca[marca] = Lote(marca, rodada)
            leitura.lotes.append(lote)
        lote.respostas.append(Resposta(motor, prompt_id, instante, limpa, _fontes(limpa.get("fontes"))))
    return leitura


def linha_de_resposta(resposta: Resposta, rodada_id: int) -> dict:
    linha = resposta.linha
    # A hora vai normalizada: o Python lê formatos ISO que o Postgres recusa (data por semana, por exemplo).
    return {"rodada_id": rodada_id, "motor": resposta.motor, "prompt_id": resposta.prompt_id,
            "coletado_em": resposta.coletado_em.isoformat(), "desfecho": linha["desfecho"], "texto": _texto(linha.get("texto")),
            "custo_usd": _custo(linha.get("custo_usd")), "registro": linha}


# ---------------------------------------------------------------------------------------------------------------------
# A API do Supabase (PostgREST)


def _mensagem_da_api(resposta: RespostaHttp) -> str:
    """``HTTP <status>`` e, quando há, o código do PostgREST (``HTTP 400 22P02``). Nada do texto da resposta.

    O log do Actions é público. A mensagem, os detalhes e a dica do Postgres podem citar o valor recusado (o 22P02 vem
    como ``invalid input syntax for type …: "<valor>"``), e o valor pode ser trecho de dado de cliente (MOT-434). O
    código basta para achar o erro na documentação do PostgREST e do Postgres.
    """
    detalhe = f"HTTP {resposta.status}"
    try:
        lido = json.loads(resposta.corpo.decode("utf-8"))
    except (UnicodeDecodeError, ValueError):
        return detalhe
    codigo = lido.get("code") if isinstance(lido, dict) else None
    if isinstance(codigo, str) and re.fullmatch(r"[A-Z0-9]{1,10}", codigo):
        detalhe += f" {codigo}"
    return detalhe


_FAIXA = re.compile(r"^(?:\*|\d+-\d+)/(\d+)$")


def _total_da_faixa(faixa: str | None, onde: str) -> int:
    """O total do ``Content-Range`` do PostgREST (``0-99/1234`` ou ``*/0``). Sem o total, é erro: não dá para conferir."""
    achado = _FAIXA.fullmatch((faixa or "").strip())
    if not achado:
        raise ErroBanco(f"{onde}: o servidor não devolveu o total das linhas")
    return int(achado.group(1))


class _Cliente:
    """As chamadas ao PostgREST do projeto, no esquema ``geo``, com nova tentativa no erro passageiro."""

    def __init__(self, url: str, chave: str, transporte: Transporte, dormir: Callable[[float], None]) -> None:
        self._base = f"{url}/rest/v1"
        self._chave = chave
        self._transporte = transporte
        self._dormir = dormir

    def _chamar(self, metodo: str, tabela: str, consulta: Sequence[tuple[str, str]], corpo: bytes | None,
                extra: Mapping[str, str], onde: str) -> RespostaHttp:
        # Só o apikey: a chave nova não vai no authorization (a API recusa), e sem ele o gateway usa o papel da chave.
        cabecalhos = {"apikey": self._chave, "accept": "application/json", "user-agent": "motim-geo-banco", **extra}
        url = f"{self._base}/{tabela}" + (f"?{urlencode(consulta)}" if consulta else "")
        motivo = ""
        for tentativa in range(1, TENTATIVAS + 1):
            espera: float | None = None
            try:
                resposta = self._transporte(Requisicao(metodo, url, cabecalhos, corpo, TIMEOUT))
            except FalhaRede as exc:
                motivo = f"falha de rede: {exc}"
            else:
                if 200 <= resposta.status < 300:
                    return resposta
                motivo = _mensagem_da_api(resposta)
                # 3xx também é erro: o transporte não segue redirecionamento, e a chave não sai do projeto.
                if resposta.status != 429 and resposta.status < 500:
                    raise ErroBanco(f"{onde}: {motivo}")
                espera = ler_retry_after(cabecalho(resposta.cabecalhos, "retry-after"))
            if tentativa < TENTATIVAS:
                self._dormir(min(espera if espera is not None else 2.0 ** tentativa, ESPERA_MAXIMA))
        raise ErroBanco(f"{onde}: {motivo} ({TENTATIVAS} tentativas)")

    def inserir(self, tabela: str, linhas: list[dict], conflito: str, onde: str, *, atualizar: bool = False) -> None:
        """POST que ignora a linha cuja chave única já existe. Repetir o pedido (nova tentativa) não duplica nada.

        Com ``atualizar``, a linha que já existe é atualizada com as colunas mandadas (upsert).
        """
        corpo = json.dumps(linhas, ensure_ascii=False, separators=(",", ":"), allow_nan=False).encode("utf-8")
        resolucao = "merge-duplicates" if atualizar else "ignore-duplicates"
        self._chamar("POST", f"{tabela}", [("on_conflict", conflito)], corpo,
                     {"content-type": "application/json", "content-profile": ESQUEMA,
                      "prefer": f"resolution={resolucao},return=minimal"}, onde)

    def ler(self, tabela: str, colunas: str, filtros: Sequence[tuple[str, str]], onde: str, *,
            por_pagina: int = POR_PAGINA, contar: bool = False) -> list[dict]:
        """Todas as linhas do filtro, página por página, em ordem de id.

        A página seguinte pede ``id=gt.<último id lido>``, e não ``offset``: com offset o Postgres calcula as colunas de
        todas as linhas puladas (cada ``registro->campo`` relê o jsonb), e o custo da leitura cresce ao quadrado. Por
        isso toda leitura seleciona ``id``. Com ``contar``, a primeira página pede ao servidor o total (``Prefer: count=exact``), e o lido tem que bater
        com ele: um teto de linhas do servidor ou uma página perdida no meio viram erro, e não um histórico mais curto.
        """
        linhas: list[dict] = []
        ultimo: object = None
        total: int | None = None
        while True:
            depois = [] if ultimo is None else [("id", f"gt.{ultimo}")]
            consulta = [("select", colunas), *filtros, *depois, ("order", "id"), ("limit", str(por_pagina))]
            extra = {"accept-profile": ESQUEMA}
            if contar and total is None:
                extra["prefer"] = "count=exact"
            resposta = self._chamar("GET", tabela, consulta, None, extra, onde)
            if contar and total is None:
                total = _total_da_faixa(cabecalho(resposta.cabecalhos, "content-range"), onde)
            try:
                pagina = json.loads(resposta.corpo.decode("utf-8"))
            except (UnicodeDecodeError, ValueError):
                raise ErroBanco(f"{onde}: resposta que não é JSON") from None
            if not isinstance(pagina, list) or not all(isinstance(p, dict) for p in pagina):
                raise ErroBanco(f"{onde}: resposta fora do formato")
            # Só a página vazia é o fim: o servidor pode ter um teto de linhas por pedido abaixo de POR_PAGINA.
            if not pagina:
                if total is not None and len(linhas) != total:
                    raise ErroBanco(f"{onde}: o servidor contou {total} linhas e vieram {len(linhas)}")
                return linhas
            ultimo_da_pagina = pagina[-1].get("id")
            if not isinstance(ultimo_da_pagina, int) or isinstance(ultimo_da_pagina, bool) or (
                    ultimo is not None and ultimo_da_pagina <= ultimo):
                raise ErroBanco(f"{onde}: página sem id crescente")
            linhas.extend(pagina)
            ultimo = ultimo_da_pagina

    def algum(self, tabela: str, filtros: Sequence[tuple[str, str]], onde: str) -> bool:
        """Se o filtro acha ao menos uma linha: um pedido só, com ``limit=1``, sem ler o resto."""
        consulta = [("select", "id"), *filtros, ("order", "id"), ("limit", "1")]
        resposta = self._chamar("GET", tabela, consulta, None, {"accept-profile": ESQUEMA}, onde)
        try:
            pagina = json.loads(resposta.corpo.decode("utf-8"))
        except (UnicodeDecodeError, ValueError):
            raise ErroBanco(f"{onde}: resposta que não é JSON") from None
        if not isinstance(pagina, list) or len(pagina) > 1 or not all(isinstance(p, dict) for p in pagina):
            raise ErroBanco(f"{onde}: resposta fora do formato")
        if pagina:
            _id(pagina[0], onde)
        return bool(pagina)

    def ler_por_ids(self, tabela: str, colunas: str, ids: Sequence[int], onde: str) -> list[dict]:
        """As linhas destes ids (``id=in.(...)``), em ordem de id, cada id exatamente uma vez.

        É o 2º passo de uma leitura cara (MOT-442, achado 75 da revisão da #91): a página de chaves sai de ``ler`` só com
        colunas baratas, e as colunas caras (``registro->campo``) são pedidas só para os ids dela, pela chave primária.
        Com um filtro seletivo, o Postgres pode preferir Seq Scan + Sort e calcular as colunas de todo o resto do grupo
        antes de cortar no ``limit``; pedindo por id, ele calcula só as linhas da página. Um teto de linhas do servidor
        menor que a página é coberto pedindo de novo os ids que faltaram. Id que volta sem ter sido pedido, repetido ou
        que nunca volta é ``ErroBanco``.
        """
        pedidos = list(dict.fromkeys(ids))
        if len(pedidos) != len(ids) or not all(isinstance(i, int) and not isinstance(i, bool) for i in pedidos):
            raise ErroBanco(f"{onde}: ids pedidos fora do formato")
        achadas: dict[int, dict] = {}
        faltam = sorted(pedidos)
        while faltam:
            consulta = [("select", colunas), ("id", f"in.({','.join(map(str, faltam))})"), ("order", "id"),
                        ("limit", str(len(faltam)))]
            resposta = self._chamar("GET", tabela, consulta, None, {"accept-profile": ESQUEMA}, onde)
            try:
                pagina = json.loads(resposta.corpo.decode("utf-8"))
            except (UnicodeDecodeError, ValueError):
                raise ErroBanco(f"{onde}: resposta que não é JSON") from None
            if not isinstance(pagina, list) or not all(isinstance(p, dict) for p in pagina):
                raise ErroBanco(f"{onde}: resposta fora do formato")
            if not pagina:
                raise ErroBanco(f"{onde}: {len(faltam)} de {len(pedidos)} linhas pedidas por id não voltaram")
            for linha in pagina:
                ident = _id(linha, onde)
                if ident not in faltam or ident in achadas:
                    raise ErroBanco(f"{onde}: voltou uma linha que não foi pedida")
                achadas[ident] = linha
            faltam = [i for i in faltam if i not in achadas]
        return [achadas[i] for i in sorted(achadas)]


def _pedacos_de_respostas(linhas: list[dict]) -> list[list[dict]]:
    """Pedidos de até RESPOSTAS_POR_PEDIDO linhas e ~BYTES_POR_PEDIDO; uma linha maior vai sozinha."""
    pedacos: list[list[dict]] = []
    atual: list[dict] = []
    tamanho = 0
    for linha in linhas:
        bytes_da_linha = len(json.dumps(linha, ensure_ascii=False, separators=(",", ":")).encode("utf-8"))
        if atual and (len(atual) >= RESPOSTAS_POR_PEDIDO or tamanho + bytes_da_linha > BYTES_POR_PEDIDO):
            pedacos.append(atual)
            atual, tamanho = [], 0
        atual.append(linha)
        tamanho += bytes_da_linha
    if atual:
        pedacos.append(atual)
    return pedacos


def _id(linha: dict, onde: str) -> int:
    ident = linha.get("id")
    if isinstance(ident, bool) or not isinstance(ident, int):
        raise ErroBanco(f"{onde}: linha sem id")
    return ident


def _respostas_no_banco(cliente: _Cliente, rodada_id: int, onde: str) -> dict[tuple[str, str, datetime], int]:
    """As coletas da rodada no banco, pela mesma chave do arquivo (a hora comparada como instante, não como texto)."""
    mapa: dict[tuple[str, str, datetime], int] = {}
    for linha in cliente.ler("respostas", "id,motor,prompt_id,coletado_em", [("rodada_id", f"eq.{rodada_id}")],
                             onde):
        motor, prompt_id, instante = linha.get("motor"), linha.get("prompt_id"), _instante(linha.get("coletado_em"))
        if not isinstance(motor, str) or not isinstance(prompt_id, str) or instante is None:
            raise ErroBanco(f"{onde}: resposta fora do formato")
        mapa[(motor, prompt_id, instante)] = _id(linha, onde)
    return mapa


def ja_coletadas(cliente: _Cliente, agora: datetime) -> list[tuple[str, str]]:
    """As (marca, rodada) sem sufixo dos últimos ``JANELA_JA_COLETADAS`` dias com ao menos uma resposta gravável.

    Ordenadas. Linha do banco fora do formato é ``ErroBanco``: quem chama decide o que fazer sem a lista (o job
    ``conferir`` deixa a rodada coletar, decisão do Felipe de 17/12/2026).
    """
    onde = "rodadas já coletadas"
    desde = (agora - timedelta(days=JANELA_JA_COLETADAS)).astimezone(rodadas.BRASILIA).strftime("%Y-%m-%d")
    achadas: list[tuple[str, str]] = []
    for linha in cliente.ler("rodadas", "id,marca,rodada", [("rodada", f"gte.{desde}")], onde, contar=True):
        marca, rodada, ident = linha.get("marca"), linha.get("rodada"), _id(linha, onde)
        # fullmatch: o "$" do match aceitaria um "\n" no fim, e a lista vai a uma linha só do GITHUB_OUTPUT.
        if not isinstance(marca, str) or not _SLUG.fullmatch(marca) or not isinstance(rodada, str):
            raise ErroBanco(f"{onde}: rodada fora do formato")
        if not _DATA_PURA.fullmatch(rodada):
            continue  # com sufixo: coletar de novo de propósito continua valendo
        if cliente.algum("respostas", [("rodada_id", f"eq.{ident}"),
                                       ("desfecho", f"in.({','.join(motores.GRAVAVEIS)})")], onde):
            achadas.append((marca, rodada))
    return sorted(set(achadas))


def gravar_lote(cliente: _Cliente, lote: Lote, execucao: int | None, saida: TextIO, onde: str) -> None:
    """Grava e confere o lote. ``onde`` é como o log público o chama: a posição da marca e a rodada."""
    cliente.inserir("rodadas", [{"marca": lote.marca, "rodada": lote.rodada, "execucao": execucao}], "marca,rodada",
                    f"{onde}: gravar a rodada")
    achadas = cliente.ler("rodadas", "id", [("marca", f"eq.{lote.marca}"), ("rodada", f"eq.{lote.rodada}")],
                          f"{onde}: ler a rodada")
    if len(achadas) != 1:
        raise ErroBanco(f"{onde}: a rodada não voltou na leitura ({len(achadas)} linhas)")
    rodada_id = _id(achadas[0], f"{onde}: ler a rodada")

    antes = _respostas_no_banco(cliente, rodada_id, f"{onde}: ler as respostas")
    novas = [linha_de_resposta(r, rodada_id) for r in lote.respostas if r.chave not in antes]
    for numero, pedaco in enumerate(_pedacos_de_respostas(novas), 1):
        cliente.inserir("respostas", pedaco, "rodada_id,motor,prompt_id,coletado_em",
                        f"{onde}: gravar as respostas ({numero})")
    depois = _respostas_no_banco(cliente, rodada_id, f"{onde}: conferir as respostas")
    faltam = [r for r in lote.respostas if r.chave not in depois]
    if faltam:
        raise ErroBanco(f"{onde}: {len(faltam)} de {len(lote.respostas)} respostas não estão no banco depois de gravar")

    # As fontes de todas as coletas do arquivo, novas ou não, cada uma presa ao id da sua coleta: completa uma gravação
    # que caiu entre as duas tabelas, sem misturar com as fontes de outra coleta da mesma pergunta.
    fontes = [{"resposta_id": depois[r.chave], **f} for r in lote.respostas for f in r.fontes]
    for inicio in range(0, len(fontes), FONTES_POR_PEDIDO):
        cliente.inserir("fontes", fontes[inicio:inicio + FONTES_POR_PEDIDO], "resposta_id,posicao",
                        f"{onde}: gravar as fontes ({inicio // FONTES_POR_PEDIDO + 1})")
    esperadas = {(f["resposta_id"], f["posicao"]) for f in fontes}
    ids = sorted({depois[r.chave] for r in lote.respostas})
    no_banco: set[tuple[int, int]] = set()
    for inicio in range(0, len(ids), IDS_POR_LEITURA):
        grupo = ",".join(str(i) for i in ids[inicio:inicio + IDS_POR_LEITURA])
        for linha in cliente.ler("fontes", "id,resposta_id,posicao", [("resposta_id", f"in.({grupo})")],
                                 f"{onde}: conferir as fontes"):
            no_banco.add((linha.get("resposta_id"), linha.get("posicao")))
    # Só as posições que o arquivo traz: outra fonte numa destas coletas seria gravação que não veio deste arquivo.
    sobram = no_banco - esperadas
    if sobram:
        raise ErroBanco(f"{onde}: {len(sobram)} fontes no banco que este arquivo não traz, nas mesmas coletas")
    if esperadas - no_banco:
        raise ErroBanco(f"{onde}: {len(esperadas - no_banco)} de {len(esperadas)} fontes não estão no banco depois de "
                        "gravar")
    print(f"{onde}: {len(lote.respostas)} coletas no banco ({len(novas)} novas), {len(esperadas)} fontes "
          "conferidas", file=saida)


# ---------------------------------------------------------------------------------------------------------------------
# O painel (geo.paineis)


@dataclass
class Painel:
    arquivo: str
    marca: str
    rodada: str
    versao: int
    leitura: dict
    trocas: int


def ler_painel(arquivo: Path, posicoes: Mapping[str, int]) -> Painel:
    """O JSON de ``python -m motim_crawler.geo painel --json``. Fora do formato, ``ErroBanco``.

    A rodada do painel é a última da série (``cobertura.ultima``): o painel é calculado com todo o histórico até ela.
    O nome do arquivo é a posição da marca nos pools, e a marca de dentro tem que ser a dessa posição.
    """
    if not re.fullmatch(r"[1-9][0-9]{0,5}", arquivo.stem):
        raise ErroBanco("arquivo de painel fora do padrão <posição da marca>.json")
    onde = arquivo.name
    try:
        leitura = json.loads(arquivo.read_bytes().decode("utf-8"))
    except (OSError, UnicodeDecodeError, ValueError):
        raise ErroBanco(f"{onde}: painel ilegível") from None
    if not isinstance(leitura, dict):
        raise ErroBanco(f"{onde}: o painel não é um objeto JSON")
    trocas = [0]
    leitura = _limpo(leitura, trocas)
    versao = leitura.get("versao")
    marca = leitura.get("marca") if isinstance(leitura.get("marca"), dict) else {}
    cobertura = leitura.get("cobertura") if isinstance(leitura.get("cobertura"), dict) else {}
    slug, rodada = marca.get("slug"), cobertura.get("ultima")
    if isinstance(versao, bool) or not isinstance(versao, int) or versao < 1:
        raise ErroBanco(f"{onde}: painel sem versão dos dados")
    if not isinstance(slug, str) or not _SLUG.match(slug):
        raise ErroBanco(f"{onde}: painel sem marca")
    if str(posicoes.get(slug)) != arquivo.stem:
        raise ErroBanco(f"{onde}: o arquivo é de outra marca ({rotulo(slug, posicoes)})")
    if not isinstance(rodada, str):
        raise ErroBanco(f"{onde}: painel sem rodada (cobertura.ultima)")
    try:
        rodadas.conferir_rodada(rodada)
    except rodadas.ErroRodada:
        raise ErroBanco(f"{onde}: painel com rodada fora do formato") from None
    return Painel(onde, slug, rodada, versao, leitura, trocas[0])


def _versao_dos_dados(valor: object) -> int | None:
    return valor if isinstance(valor, int) and not isinstance(valor, bool) else None


def gravar_painel(cliente: _Cliente, painel: Painel, versao_calculo: str, gerado_em: datetime, saida: TextIO) -> None:
    onde = f"marca {Path(painel.arquivo).stem} {painel.rodada}: painel"
    achadas = cliente.ler("rodadas", "id", [("marca", f"eq.{painel.marca}"), ("rodada", f"eq.{painel.rodada}")],
                          f"{onde}: ler a rodada")
    if not achadas:
        raise ErroBanco(f"{onde}: a rodada não está no banco (o painel vai preso a ela: grave as respostas antes)")
    if len(achadas) != 1:
        raise ErroBanco(f"{onde}: a rodada voltou {len(achadas)} vezes na leitura")
    rodada_id = _id(achadas[0], f"{onde}: ler a rodada")

    existentes = cliente.ler("paineis", "id,versao_calculo,versao:leitura->versao", [("rodada_id", f"eq.{rodada_id}")],
                             f"{onde}: ler os painéis da rodada")
    versoes = [v for v in (_versao_dos_dados(p.get("versao")) for p in existentes) if v is not None]
    if versoes and max(versoes) > painel.versao:
        raise ErroBanco(f"{onde}: a rodada já tem painel da versão {max(versoes)} dos dados, e este é da versão "
                        f"{painel.versao}: não grava por cima (código velho reexecutado?)")

    gerado_em = gerado_em.astimezone(timezone.utc)
    cliente.inserir("paineis", [{"rodada_id": rodada_id, "versao_calculo": versao_calculo, "leitura": painel.leitura,
                                 "gerado_em": gerado_em.isoformat()}], "rodada_id,versao_calculo", f"{onde}: gravar",
                    atualizar=True)

    # O que o app lê (geo.ler_painel): o de gerado_em mais novo da rodada; no empate, o de id maior.
    lidos: list[tuple[datetime, int, str]] = []
    for linha in cliente.ler("paineis", "id,versao_calculo,gerado_em", [("rodada_id", f"eq.{rodada_id}")],
                             f"{onde}: conferir"):
        instante, versao_lida = _instante(linha.get("gerado_em")), linha.get("versao_calculo")
        if instante is None or not isinstance(versao_lida, str):
            raise ErroBanco(f"{onde}: painel no banco fora do formato")
        lidos.append((instante, _id(linha, f"{onde}: conferir"), versao_lida))
    deste = [l for l in lidos if l[2] == versao_calculo]
    if len(deste) != 1 or deste[0][0] != gerado_em:
        raise ErroBanco(f"{onde}: o painel {versao_calculo} não está no banco com a hora desta gravação")
    if max(lidos)[2] != versao_calculo:
        raise ErroBanco(f"{onde}: o painel {versao_calculo} foi gravado, mas o app lê outro da mesma rodada, "
                        "com gerado_em mais novo")
    tamanho = len(json.dumps(painel.leitura, ensure_ascii=False, separators=(",", ":")).encode("utf-8"))
    print(f"{onde}: {versao_calculo} gravado ({tamanho // 1024} KB, gerado_em {gerado_em.isoformat()}), é o que o "
          "app lê", file=saida)


# ---------------------------------------------------------------------------------------------------------------------
# Comando


def _argumentos() -> argparse.ArgumentParser:
    analisador = argparse.ArgumentParser(prog="python -m motim_crawler.geo.banco",
                                         description="Grava as rodadas e os painéis do monitor de GEO no Supabase "
                                                     "(esquema geo).")
    analisador.add_argument("--dados", help="pasta com rodadas/<rodada>.jsonl")
    analisador.add_argument("--rodada", action="append", default=[],
                            help="só esta rodada (pode repetir). Sem ela, todas as rodadas da pasta")
    analisador.add_argument("--paineis", help="pasta com <posição da marca>.json, o painel de cada marca (painel --json)")
    analisador.add_argument("--ja-coletadas", action="store_true",
                            help="só lê: as posição:rodada sem sufixo dos últimos dias que já têm resposta no banco")
    analisador.add_argument("--pools", help="pasta dos pools, que dá a posição de cada marca (padrão: config/geo)")
    return analisador


def _gravar_paineis(pasta: Path, cliente: _Cliente, sha: str, relogio: Relogio, saida: TextIO, erro: TextIO,
                    posicoes: Mapping[str, int]) -> int:
    arquivos = sorted(pasta.glob("*.json")) if pasta.is_dir() else []
    if not arquivos:
        print(f"erro: nenhum painel (<posição da marca>.json) em {pasta}", file=erro)
        return SAIDA_FALHA
    com_erro = 0
    for arquivo in arquivos:
        try:
            painel = ler_painel(arquivo, posicoes)
            if painel.trocas:
                print(f"aviso: {arquivo.name}: {painel.trocas} valores trocados (U+FFFD ou nulo)", file=erro)
            gravar_painel(cliente, painel, f"v{painel.versao}-{sha[:12]}", relogio(), saida)
        except ErroBanco as exc:
            # O painel da próxima marca é gravado do mesmo jeito; a saída é falha no fim.
            com_erro += 1
            print(f"erro: {exc}", file=erro)
    if com_erro:
        print(f"erro: {com_erro} painéis não foram gravados", file=erro)
        return SAIDA_FALHA
    return SAIDA_OK


def _gravar(args: argparse.Namespace, cliente: _Cliente, execucao: int | None, saida: TextIO, erro: TextIO,
            posicoes: Mapping[str, int]) -> int:
    dados = Path(args.dados)
    try:
        pedidas = [rodadas.conferir_rodada(r) for r in args.rodada]
    except rodadas.ErroRodada as exc:
        print(f"erro: {exc}", file=erro)
        return SAIDA_ARGUMENTO
    disponiveis = sorted(set(rodadas.listar_rodadas(dados)) | set(rodadas.listar_falhas(dados)))
    faltam = [r for r in pedidas if r not in disponiveis]
    if faltam:
        print(f"erro: rodada sem arquivo em {dados}: {', '.join(faltam)}", file=erro)
        return SAIDA_FALHA
    escolhidas = pedidas or disponiveis
    if not escolhidas:
        print(f"erro: nenhuma rodada para gravar em {dados}", file=erro)
        return SAIDA_FALHA
    de_fora = lotes = com_erro = 0
    for rodada in dict.fromkeys(escolhidas):
        leitura = ler_lotes(dados, rodada)
        de_fora += leitura.descartadas + leitura.ilegiveis
        lotes += len(leitura.lotes)
        avisos = [f"{n} {nome}" for n, nome in ((leitura.descartadas, "descartadas sem o mínimo"),
                                                (leitura.ilegiveis, "ilegíveis"),
                                                (leitura.repetidas, "repetidas (vale a primeira)"),
                                                (leitura.trocas, "com valor trocado (U+FFFD ou nulo)")) if n]
        if avisos:
            print(f"aviso: rodada {rodada}: linhas " + "; ".join(avisos), file=erro)
        if leitura.falhas:
            print(f"rodada {rodada}: {leitura.falhas} perguntas sem resposta no arquivo de falhas", file=saida)
        if not leitura.lotes:
            print(f"aviso: rodada {rodada} sem nenhuma resposta para gravar", file=erro)
        for lote in leitura.lotes:
            onde = f"{rotulo(lote.marca, posicoes)} {lote.rodada}"
            try:
                gravar_lote(cliente, lote, execucao, saida, onde)
            except ErroBanco as exc:
                # A próxima marca e a próxima rodada são gravadas do mesmo jeito; a saída é falha no fim.
                com_erro += 1
                print(f"erro: {exc}", file=erro)
    if com_erro:
        print(f"erro: {com_erro} marcas e rodadas não foram gravadas por inteiro. O que já foi gravado fica no banco; "
              "gravar de novo completa sem duplicar.", file=erro)
        return SAIDA_FALHA
    if not lotes:
        print("erro: nenhuma linha gravável nas rodadas escolhidas", file=erro)
        return SAIDA_FALHA
    if de_fora:
        print(f"erro: {de_fora} linhas ficaram fora do banco (ilegíveis ou sem o mínimo); o resto foi gravado", file=erro)
        return SAIDA_DESCARTOU
    return SAIDA_OK


def cliente_do_ambiente(ambiente: Mapping[str, str], transporte: Transporte, dormir: Callable[[float], None],
                        erro: TextIO) -> _Cliente | None:
    """O cliente do projeto a partir de SUPABASE_URL e SUPABASE_SECRET_KEY, ou None (com o motivo em ``erro``)."""
    url = ambiente.get("SUPABASE_URL", "").strip().rstrip("/")
    chave = ambiente.get("SUPABASE_SECRET_KEY", "").strip()
    faltam = [nome for nome, valor in (("SUPABASE_URL", url), ("SUPABASE_SECRET_KEY", chave)) if not valor]
    if faltam:
        print(f"variável de ambiente ausente: {', '.join(faltam)}", file=erro)
        return None
    if not _URL_PROJETO.match(url):
        print("SUPABASE_URL fora do formato https://<ref>.supabase.co", file=erro)
        return None
    if not chave_bem_formada(chave) or not chave.startswith(PREFIXO_CHAVE):
        print(f"SUPABASE_SECRET_KEY fora do formato: tem que ser uma chave {PREFIXO_CHAVE}… sem espaço", file=erro)
        return None
    return _Cliente(url, chave, transporte, dormir)


def main(argv: Sequence[str] | None = None, *, transporte: Transporte = transporte_urllib,
         ambiente: Mapping[str, str] | None = None, saida: TextIO | None = None, erro: TextIO | None = None,
         dormir: Callable[[float], None] | None = None, relogio: Relogio = relogio_sistema) -> int:
    saida, erro = saida or sys.stdout, erro or sys.stderr
    ambiente = os.environ if ambiente is None else ambiente
    try:
        args = _argumentos().parse_args(argv)
    except SystemExit as exc:
        return SAIDA_OK if exc.code in (0, None) else SAIDA_ARGUMENTO
    if args.ja_coletadas and (args.dados is not None or args.paineis is not None or args.rodada):
        print("erro: --ja-coletadas só lê e não anda com --dados, --paineis nem --rodada", file=erro)
        return SAIDA_ARGUMENTO
    if args.dados is None and args.paineis is None and not args.ja_coletadas:
        print("erro: passe --dados, --paineis ou os dois", file=erro)
        return SAIDA_ARGUMENTO
    if args.rodada and args.dados is None:
        print("erro: --rodada vale só com --dados", file=erro)
        return SAIDA_ARGUMENTO
    cliente = cliente_do_ambiente(ambiente, transporte, dormir or time.sleep, erro)
    if cliente is None:
        return SAIDA_SEM_CONFIGURAR
    try:
        cadastro = pastas_do_cadastro(args.pools or PASTA_POOLS_PADRAO)
    except ErroPool as exc:
        # No Actions, sem a origem do cadastro declarada (MOT-538): nada é lido nem gravado.
        print(f"erro: {exc}", file=erro)
        return SAIDA_FALHA
    posicoes = posicoes_dos_pools(cadastro)
    if args.ja_coletadas:
        # A lista vai por posição ao job que paga: com o cadastro pela metade, cada posição seria de outra marca.
        try:
            conferir_cadastro(cadastro)
        except ErroPool as exc:
            print(f"erro: {exc}: sem a posição das marcas não há lista", file=erro)
            return SAIDA_FALHA
        if not posicoes:
            print("erro: nenhum pool na pasta dos pools: sem a posição das marcas não há lista", file=erro)
            return SAIDA_FALHA
        try:
            lista = ja_coletadas(cliente, relogio())
        except ErroBanco as exc:
            print(f"erro: {exc}", file=erro)
            return SAIDA_FALHA
        com_pool = sorted((posicoes[marca], rodada) for marca, rodada in lista if marca in posicoes)
        if len(com_pool) != len(lista):
            print(f"aviso: {len(lista) - len(com_pool)} dias já coletados são de marca fora dos pools e ficam fora da "
                  "lista", file=erro)
        print(" ".join(f"{posicao}:{rodada}" for posicao, rodada in com_pool), file=saida)
        return SAIDA_OK
    sha = ambiente.get("GITHUB_SHA", "").strip()
    if args.paineis is not None and not _SHA.match(sha):
        print("GITHUB_SHA ausente ou fora do formato (40 caracteres hexadecimais): o painel vai ao banco com a versão "
              "do código que o calculou", file=erro)
        return SAIDA_SEM_CONFIGURAR
    topo = ambiente.get("MAIN_SHA", "").strip()
    if args.paineis is not None and not _SHA.match(topo):
        print("MAIN_SHA ausente ou fora do formato (40 caracteres hexadecimais): sem o topo da main, não dá para saber "
              "se este commit é o mais novo", file=erro)
        return SAIDA_SEM_CONFIGURAR
    bruta = ambiente.get("GITHUB_RUN_ID", "").strip()
    execucao = int(bruta) if bruta.isascii() and bruta.isdigit() and len(bruta) <= 18 else None
    codigos = []
    if args.dados is not None:
        codigos.append(_gravar(args, cliente, execucao, saida, erro, posicoes))
        if codigos[-1] == SAIDA_ARGUMENTO:
            return SAIDA_ARGUMENTO
    if args.paineis is not None:
        mesmo_calculo = ambiente.get("CALCULO_DO_TOPO", "").strip() == "igual"
        if sha == topo or mesmo_calculo:
            if sha != topo:
                print(f"o commit desta execução ({sha[:12]}) não é o topo da main ({topo[:12]}), mas o cálculo do painel "
                      "é o mesmo: grava", file=saida)
            codigos.append(_gravar_paineis(Path(args.paineis), cliente, sha, relogio, saida, erro, posicoes))
        else:
            print(f"erro: o cálculo do painel mudou na main depois do commit desta execução ({sha[:12]}; topo "
                  f"{topo[:12]}): os painéis não vão ao banco, para o cálculo velho não passar à frente do novo. Dispare "
                  "o \"só gravar\" na main para gravar o painel desta rodada com o código do topo", file=erro)
            codigos.append(SAIDA_FALHA)
    for codigo in (SAIDA_FALHA, SAIDA_DESCARTOU):
        if codigo in codigos:
            return codigo
    return SAIDA_OK


if __name__ == "__main__":
    raise SystemExit(executar(main))
