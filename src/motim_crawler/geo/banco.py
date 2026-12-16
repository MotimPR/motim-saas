"""Grava as rodadas do monitor de GEO no Supabase, no esquema ``geo``.

``python -m motim_crawler.geo.banco --dados DIR [--rodada NOME ...]``

Lê ``DIR/rodadas/<rodada>.jsonl`` e ``DIR/rodadas/<rodada>.falhas.jsonl`` (o
formato de ``rodadas.py``) e grava, por marca e rodada, uma linha em
``geo.rodadas``, uma em ``geo.respostas`` por coleta (pergunta, motor e hora da
coleta, com a linha inteira do arquivo em ``registro``) e as fontes de cada
resposta em ``geo.fontes``. Sem ``--rodada``, grava todas as rodadas da pasta. A leitura do painel
(``geo.paineis``) fica para a PR 3b (MOT-418).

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
  linha que já existe. Uma gravação que caiu no meio se completa na seguinte;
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
- nunca imprime a chave nem o conteúdo das respostas: só contagens, e da
  mensagem de erro da API só o código e a mensagem, sem o que parece chave.

Códigos de saída: 0 certo; 1 falha (API, conferência ou nada para gravar); 2
argumento; 5 gravou o resto, mas ficaram linhas de fora (ilegíveis ou sem o
mínimo); 7 variável de ambiente ausente ou fora do formato (``SUPABASE_URL``
ou ``SUPABASE_SECRET_KEY``).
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
from datetime import datetime, timezone
from pathlib import Path
from typing import TextIO
from urllib.parse import urlencode

from motim_crawler.geo import rodadas
# O mesmo ocultador de texto com cara de chave que os clientes das IAs usam na mensagem de erro da API.
from motim_crawler.geo.motores import _PARECE_CHAVE
from motim_crawler.http import (FalhaRede, Requisicao, RespostaHttp, Transporte, cabecalho, chave_bem_formada,
                                ler_retry_after, transporte_urllib)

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
    """``HTTP <status>``, e o código e a mensagem do PostgREST quando há. Os detalhes ficam de fora: repetem valores."""
    detalhe = f"HTTP {resposta.status}"
    try:
        lido = json.loads(resposta.corpo.decode("utf-8"))
    except (UnicodeDecodeError, ValueError):
        return detalhe
    if not isinstance(lido, dict):
        return detalhe
    codigo, mensagem = lido.get("code"), lido.get("message")
    if isinstance(codigo, str) and re.fullmatch(r"[A-Z0-9]{1,10}", codigo):
        detalhe += f" {codigo}"
    if isinstance(mensagem, str) and mensagem.strip():
        detalhe += ": " + _PARECE_CHAVE.sub("[oculto]", " ".join(mensagem.split()))[:300]
    return detalhe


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

    def inserir(self, tabela: str, linhas: list[dict], conflito: str, onde: str) -> None:
        """POST que ignora a linha cuja chave única já existe. Repetir o pedido (nova tentativa) não duplica nada."""
        corpo = json.dumps(linhas, ensure_ascii=False, separators=(",", ":"), allow_nan=False).encode("utf-8")
        self._chamar("POST", f"{tabela}", [("on_conflict", conflito)], corpo,
                     {"content-type": "application/json", "content-profile": ESQUEMA,
                      "prefer": "resolution=ignore-duplicates,return=minimal"}, onde)

    def ler(self, tabela: str, colunas: str, filtros: Sequence[tuple[str, str]], onde: str) -> list[dict]:
        """Todas as linhas do filtro, página por página, em ordem de id."""
        linhas: list[dict] = []
        deslocamento = 0
        while True:
            consulta = [("select", colunas), *filtros, ("order", "id"), ("limit", str(POR_PAGINA)),
                        ("offset", str(deslocamento))]
            resposta = self._chamar("GET", tabela, consulta, None, {"accept-profile": ESQUEMA}, onde)
            try:
                pagina = json.loads(resposta.corpo.decode("utf-8"))
            except (UnicodeDecodeError, ValueError):
                raise ErroBanco(f"{onde}: resposta que não é JSON") from None
            if not isinstance(pagina, list) or not all(isinstance(p, dict) for p in pagina):
                raise ErroBanco(f"{onde}: resposta fora do formato")
            # Só a página vazia é o fim: o servidor pode ter um teto de linhas por pedido abaixo de POR_PAGINA.
            if not pagina:
                return linhas
            linhas.extend(pagina)
            deslocamento += len(pagina)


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


def gravar_lote(cliente: _Cliente, lote: Lote, execucao: int | None, saida: TextIO) -> None:
    onde = f"{lote.marca} {lote.rodada}"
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
# Comando


def _argumentos() -> argparse.ArgumentParser:
    analisador = argparse.ArgumentParser(prog="python -m motim_crawler.geo.banco",
                                         description="Grava as rodadas do monitor de GEO no Supabase (esquema geo).")
    analisador.add_argument("--dados", required=True, help="pasta com rodadas/<rodada>.jsonl")
    analisador.add_argument("--rodada", action="append", default=[],
                            help="só esta rodada (pode repetir). Sem ela, todas as rodadas da pasta")
    return analisador


def _gravar(args: argparse.Namespace, url: str, chave: str, execucao: int | None, transporte: Transporte,
            dormir: Callable[[float], None], saida: TextIO, erro: TextIO) -> int:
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
    cliente = _Cliente(url, chave, transporte, dormir)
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
            try:
                gravar_lote(cliente, lote, execucao, saida)
            except ErroBanco as exc:
                # A próxima marca e a próxima rodada são gravadas do mesmo jeito; a saída é falha no fim.
                com_erro += 1
                print(f"erro: {lote.marca} {lote.rodada}: {exc}", file=erro)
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


def main(argv: Sequence[str] | None = None, *, transporte: Transporte = transporte_urllib,
         ambiente: Mapping[str, str] | None = None, saida: TextIO | None = None, erro: TextIO | None = None,
         dormir: Callable[[float], None] | None = None) -> int:
    saida, erro = saida or sys.stdout, erro or sys.stderr
    ambiente = os.environ if ambiente is None else ambiente
    try:
        args = _argumentos().parse_args(argv)
    except SystemExit as exc:
        return SAIDA_OK if exc.code in (0, None) else SAIDA_ARGUMENTO
    url = ambiente.get("SUPABASE_URL", "").strip().rstrip("/")
    chave = ambiente.get("SUPABASE_SECRET_KEY", "").strip()
    faltam = [nome for nome, valor in (("SUPABASE_URL", url), ("SUPABASE_SECRET_KEY", chave)) if not valor]
    if faltam:
        print(f"variável de ambiente ausente: {', '.join(faltam)}", file=erro)
        return SAIDA_SEM_CONFIGURAR
    if not _URL_PROJETO.match(url):
        print("SUPABASE_URL fora do formato https://<ref>.supabase.co", file=erro)
        return SAIDA_SEM_CONFIGURAR
    if not chave_bem_formada(chave) or not chave.startswith(PREFIXO_CHAVE):
        print(f"SUPABASE_SECRET_KEY fora do formato: tem que ser uma chave {PREFIXO_CHAVE}… sem espaço", file=erro)
        return SAIDA_SEM_CONFIGURAR
    bruta = ambiente.get("GITHUB_RUN_ID", "").strip()
    execucao = int(bruta) if bruta.isascii() and bruta.isdigit() and len(bruta) <= 18 else None
    return _gravar(args, url, chave, execucao, transporte, dormir or time.sleep, saida, erro)


if __name__ == "__main__":
    raise SystemExit(main())
