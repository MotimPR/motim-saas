"""Carga da matriz de veículos da operação no tier dos veículos, ``clipping.veiculos`` (MOT-517).

``python -m motim_crawler.clipping carregar-matriz --arquivo ARQ.csv [--sem-tier ARQ.csv] [--gravar]``

A matriz mora em planilhas do time e é dado da operação: ela, o CSV e as listas ficam fora do repositório, que é público.
A saída e os erros falam por linha do arquivo, id e contagem, nunca pelo nome do veículo.

O arquivo é um CSV em UTF-8 com quatro colunas, uma linha por veículo do banco:
- ``veiculo``: o nome. O do veículo que já existe é o que está no banco (vale outra caixa);
- ``tier``: 1, 2 ou 3;
- ``subtipo``: ``especializado`` ou ``regional_premium``, obrigatório no tier 2 e vazio nos outros (o check
  ``veiculos_subtipo_tier2`` do banco recusa o resto);
- ``situacao``: ``existente``, ``novo`` ou ``novo-distinto``. Quem prepara o arquivo já decidiu, com uma pessoa, que
  grafias são o mesmo veículo; a coluna faz a carga conferir essa decisão contra o banco.

Regras:
- ``existente`` que não está no banco para a carga: é grafia errada, e criar daria um veículo repetido;
- ``novo`` parecido com outro veículo (o mesmo nome sem acento, espaço e pontuação) para a carga, esteja o outro no
  banco ou no arquivo. ``novo`` que já está no banco pelo nome é a segunda rodada da mesma carga;
- ``novo-distinto`` é o ``novo`` que uma pessoa conferiu: tem grafia parecida com a de outro, mas é outro veículo. Não
  para a carga, nem ele nem o parecido;
- veículo que já tem no banco um tier diferente do arquivo para a carga: alguém mudou a régua, e quem decide é uma
  pessoa. A carga só preenche tier vazio, e o próprio pedido confere isso no banco (``tier_padrao=is.null``): o tier
  definido por alguém durante a carga fica, e a conferência do fim falha com a linha;
- tudo isso é conferido antes de gravar a primeira linha;
- idempotente: manda só o que falta, e uma carga que caiu no meio se completa na seguinte. O veículo e o tier vão no
  mesmo pedido, então não fica veículo criado sem tier;
- no fim lê tudo de volta e confere cada linha do arquivo;
- o veículo que não está no arquivo não é tocado. ``--sem-tier`` grava a lista dos que ficam sem tier, e a saída avisa,
  pelo id, quando um deles tem grafia parecida com a de uma linha do arquivo.

O gatilho ``veiculos_tier_historico`` (saas_clipping_4) grava uma linha por tier definido, com origem ``direto`` e
``mudado_por`` nulo, porque a chave secreta não tem conta.

Sem ``--gravar`` é simulação: lê o banco (só GET), faz as mesmas conferências e conta o que seria gravado. O sha256 do
arquivo sai nas duas, para conferir que o arquivo gravado é o que foi aprovado.
"""

from __future__ import annotations

import csv
import hashlib
import io
import re
import unicodedata
from collections import Counter
from collections.abc import Sequence
from dataclasses import dataclass
from pathlib import Path
from typing import TextIO

from motim_crawler.clipping.api import ClienteApi, ErroApi
from motim_crawler.clipping.carga import ErroCarga, _chave_do_veiculo, _id, _pedacos

COLUNAS = ("veiculo", "tier", "subtipo", "situacao")
SUBTIPOS = ("especializado", "regional_premium")
DISTINTO = "novo-distinto"
SITUACOES = ("existente", "novo", DISTINTO)
NOME_MAXIMO = 200


@dataclass(frozen=True)
class Linha:
    numero: int  # a linha no arquivo, para as mensagens
    veiculo: str
    tier: int
    subtipo: str | None
    situacao: str


@dataclass(frozen=True)
class Matriz:
    linhas: tuple[Linha, ...]
    sha256: str


@dataclass(frozen=True)
class NoBanco:
    id: int
    nome: str
    tier: int | None
    subtipo: str | None


@dataclass(frozen=True)
class Plano:
    criar: tuple[Linha, ...]
    preencher: tuple[tuple[Linha, NoBanco], ...]
    iguais: int
    sem_tier: tuple[NoBanco, ...]  # os veículos do banco que seguem sem tier depois da carga
    esquecidos: tuple[int, ...]  # os ids de sem_tier com grafia parecida com a de uma linha do arquivo


def chave_frouxa(nome: str) -> str:
    """O nome sem acento, caixa, espaço e pontuação, com ``&`` igual a ``e``: duas grafias do mesmo nome dão a mesma
    chave. Nome só de símbolos ou de outro alfabeto fica com a chave sem caixa, para não casar com os outros."""
    base = unicodedata.normalize("NFKD", nome.replace("&", " e ")).lower()
    return re.sub(r"[^a-z0-9]", "", base) or _chave_do_veiculo(nome)


def _numeros(linhas: Sequence[int]) -> str:
    return ", ".join(str(n) for n in linhas[:20]) + ("…" if len(linhas) > 20 else "")


def ler_matriz(caminho: Path) -> Matriz:
    """O arquivo como linhas. ``ErroCarga`` com todas as linhas fora do formato, pelo número."""
    try:
        bruto = caminho.read_bytes()
    except OSError:
        raise ErroCarga("arquivo da matriz não encontrado ou ilegível") from None
    try:
        texto = bruto.decode("utf-8-sig")
    except UnicodeDecodeError:
        raise ErroCarga("o arquivo da matriz não está em UTF-8") from None
    leitor = csv.DictReader(io.StringIO(texto, newline=""))
    if tuple(leitor.fieldnames or ()) != COLUNAS:
        raise ErroCarga(f"o cabeçalho do arquivo precisa ser {','.join(COLUNAS)}")
    linhas, erros, vistos = [], [], {}
    for registro in leitor:
        numero = leitor.line_num
        if None in registro or any(valor is None for valor in registro.values()):
            erros.append(f"linha {numero}: número de colunas diferente do cabeçalho")
            continue
        veiculo, tier, subtipo, situacao = (registro[c].strip() for c in COLUNAS)
        if not veiculo or len(veiculo) > NOME_MAXIMO or not veiculo.isprintable():
            erros.append(f"linha {numero}: veículo vazio, com mais de {NOME_MAXIMO} caracteres ou com caractere invisível")
        elif tier not in ("1", "2", "3"):
            erros.append(f"linha {numero}: tier precisa ser 1, 2 ou 3")
        elif tier == "2" and subtipo not in SUBTIPOS:
            erros.append(f"linha {numero}: tier 2 pede subtipo {' ou '.join(SUBTIPOS)}")
        elif tier != "2" and subtipo:
            erros.append(f"linha {numero}: subtipo só existe no tier 2")
        elif situacao not in SITUACOES:
            erros.append(f"linha {numero}: situacao precisa ser {' ou '.join(SITUACOES)}")
        elif _chave_do_veiculo(veiculo) in vistos:
            erros.append(f"linha {numero}: o mesmo veículo da linha {vistos[_chave_do_veiculo(veiculo)]}")
        else:
            vistos[_chave_do_veiculo(veiculo)] = numero
            linhas.append(Linha(numero, veiculo, int(tier), subtipo or None, situacao))
    if erros:
        raise ErroCarga("; ".join(erros[:20]) + (f"; e mais {len(erros) - 20}" if len(erros) > 20 else ""))
    if not linhas:
        raise ErroCarga("o arquivo da matriz não tem nenhum veículo")
    return Matriz(tuple(linhas), hashlib.sha256(bruto).hexdigest())


def ler_banco(cliente: ClienteApi) -> list[NoBanco]:
    return [NoBanco(_id(linha, "ler veículos"), linha["nome"], linha.get("tier_padrao"), linha.get("subtipo_tier2"))
            for linha in cliente.ler("veiculos", "id,nome,tier_padrao,subtipo_tier2", [], "ler veículos")]


def planejar(matriz: Matriz, banco: Sequence[NoBanco]) -> Plano:
    """O que falta gravar. ``ErroCarga`` quando o arquivo e o banco não combinam; nada foi gravado até aqui."""
    por_nome = {_chave_do_veiculo(v.nome): v for v in banco}
    # O novo-distinto não conta como parecido de ninguém, nem depois de criado (a rodada que completa outra que caiu).
    distintos = {_chave_do_veiculo(linha.veiculo) for linha in matriz.linhas if linha.situacao == DISTINTO}
    frouxas_no_banco: dict[str, list[int]] = {}
    for v in banco:
        if _chave_do_veiculo(v.nome) not in distintos:
            frouxas_no_banco.setdefault(chave_frouxa(v.nome), []).append(v.id)
    frouxas_no_arquivo: dict[str, list[int]] = {}
    for linha in matriz.linhas:
        if linha.situacao != DISTINTO:
            frouxas_no_arquivo.setdefault(chave_frouxa(linha.veiculo), []).append(linha.numero)

    criar, preencher, iguais = [], [], 0
    faltando, parecidos, divergentes = [], [], []
    for linha in matriz.linhas:
        atual = por_nome.get(_chave_do_veiculo(linha.veiculo))
        if atual is not None:
            if atual.tier is None:
                preencher.append((linha, atual))
            elif (atual.tier, atual.subtipo) == (linha.tier, linha.subtipo):
                iguais += 1
            else:
                divergentes.append((linha.numero, atual.id))
        elif linha.situacao == "existente":
            faltando.append(linha.numero)
        elif linha.situacao == DISTINTO:
            criar.append(linha)
        else:
            chave = chave_frouxa(linha.veiculo)
            if chave in frouxas_no_banco or len(frouxas_no_arquivo[chave]) > 1:
                parecidos.append(linha.numero)
            else:
                criar.append(linha)
    erros = []
    if faltando:
        erros.append(f"{len(faltando)} linhas de veículo existente que não estão no banco (linhas {_numeros(faltando)})")
    if parecidos:
        erros.append(f"{len(parecidos)} linhas de veículo novo com outro de grafia parecida no banco ou no arquivo "
                     f"(linhas {_numeros(parecidos)})")
    if divergentes:
        pares = ", ".join(f"linha {n} e id {i}" for n, i in divergentes[:20]) + ("…" if len(divergentes) > 20 else "")
        erros.append(f"{len(divergentes)} veículos já têm no banco um tier diferente do arquivo ({pares})")
    if erros:
        raise ErroCarga("; ".join(erros) + "; nada foi gravado")
    no_arquivo = {_chave_do_veiculo(linha.veiculo) for linha in matriz.linhas}
    sem_tier = tuple(v for v in banco if v.tier is None and _chave_do_veiculo(v.nome) not in no_arquivo)
    esquecidos = tuple(v.id for v in sem_tier if chave_frouxa(v.nome) in frouxas_no_arquivo)
    return Plano(tuple(criar), tuple(preencher), iguais, sem_tier, esquecidos)


def carregar(cliente: ClienteApi, matriz: Matriz) -> Plano:
    """Grava o que falta e confere de volta. ``ErroCarga`` antes de gravar; ``ErroApi`` na falha da gravação."""
    plano = planejar(matriz, ler_banco(cliente))
    # Nenhum pedido troca tier que já existe: o POST ignora o veículo que alguém criou depois da leitura, e o PATCH só
    # pega o que segue sem tier. O que sobrar aparece na conferência.
    for pedaco in _pedacos([{"nome": linha.veiculo, **_tier(linha)} for linha in plano.criar]):
        cliente.inserir("veiculos", pedaco, "nome", "criar veículos")
    por_tier: dict[tuple[int, str | None], list[dict]] = {}
    for linha, atual in plano.preencher:
        por_tier.setdefault((linha.tier, linha.subtipo), []).append({"id": atual.id, **_tier(linha)})
    for grupo in por_tier.values():
        for pedaco in _pedacos(grupo):
            valores = {coluna: valor for coluna, valor in pedaco[0].items() if coluna != "id"}
            ids = ",".join(str(v["id"]) for v in pedaco)
            cliente.atualizar("veiculos", valores, [("id", f"in.({ids})"), ("tier_padrao", "is.null")],
                              "gravar tier dos veículos")
    depois = {_chave_do_veiculo(v.nome): v for v in ler_banco(cliente)}
    errados = [linha.numero for linha in matriz.linhas
               if (v := depois.get(_chave_do_veiculo(linha.veiculo))) is None
               or (v.tier, v.subtipo) != (linha.tier, linha.subtipo)]
    if errados:
        raise ErroApi(f"conferência: {len(errados)} linhas do arquivo faltando ou diferentes no banco depois de gravar "
                      f"(linhas {_numeros(errados)})")
    return plano


def _tier(linha: Linha) -> dict:
    return {"tier_padrao": linha.tier, "subtipo_tier2": linha.subtipo}


def conferir_destino(destino: Path, arquivo: Path) -> None:
    """``ErroCarga`` quando a lista dos sem tier não pode ir para ``destino``. Roda antes de ler o banco: a lista só é
    gravada no fim, e aí o erro viria depois da carga."""
    if destino.is_dir() or not destino.parent.is_dir():
        raise ErroCarga("--sem-tier precisa ser um arquivo, numa pasta que existe")
    if destino.exists() and destino.samefile(arquivo):
        raise ErroCarga("--sem-tier é o mesmo arquivo de --arquivo e apagaria a matriz")


def gravar_sem_tier(plano: Plano, caminho: Path) -> None:
    try:
        with caminho.open("w", encoding="utf-8", newline="") as arquivo:
            escritor = csv.writer(arquivo)
            escritor.writerow(["id", "veiculo"])
            escritor.writerows([v.id, v.nome] for v in plano.sem_tier)
    except OSError:
        raise ErroCarga("a lista de --sem-tier não foi gravada (arquivo aberto ou sem permissão); o resto valeu, e "
                        "repetir o comando refaz a lista") from None


def relatar(matriz: Matriz, plano: Plano, gravou: bool, saida: TextIO) -> None:
    conta = Counter((linha.tier, linha.subtipo) for linha in matriz.linhas)
    print(f"arquivo: sha256 {matriz.sha256}; {len(matriz.linhas)} veículos; tier 1: {conta[1, None]}, "
          f"tier 2 especializado: {conta[2, 'especializado']}, tier 2 regional premium: {conta[2, 'regional_premium']}, "
          f"tier 3: {conta[3, None]}", file=saida)
    print(f"{'carga' if gravou else 'simulação'}: {len(plano.criar)} veículos novos, {len(plano.preencher)} do banco "
          f"{'receberam' if gravou else 'receberiam'} tier, {plano.iguais} já estavam iguais; {len(plano.sem_tier)} do "
          f"banco {'ficaram' if gravou else 'ficariam'} sem tier", file=saida)
    if plano.esquecidos:
        print(f"aviso: {len(plano.esquecidos)} dos sem tier têm grafia parecida com a de uma linha do arquivo "
              f"(ids {_numeros(plano.esquecidos)}); se forem o mesmo veículo, faltam no arquivo", file=saida)
    print("conferido no banco" if gravou else "nada foi gravado (passe --gravar para gravar)", file=saida)
