"""Monta o histórico do painel a partir do banco (esquema ``geo``), e não dos artefatos do Actions.

``python -m motim_crawler.geo.historico_banco --destino DIR [--marca SLUG ...] [--pools DIR]``

Sem ``--marca``, todas as marcas da pasta dos pools: é assim que o workflow chama, para nenhum nome de marca passar pelo
bash nem pelo log, que é público. As mensagens dizem a posição da marca (``log_publico``).

Escreve ``DIR/rodadas/<rodada>.jsonl`` no mesmo formato que a rodada grava e que o painel lê. Assim, o painel não
muda: só muda de onde vêm as linhas. Roda no job ``gravar`` do ``geo-monitor.yml``, o único com a chave do banco, e
depois de a rodada do dia ter sido gravada, então o histórico já a traz. Num repositório público, os artefatos do
Actions podem ser baixados por qualquer um, e por isso o histórico não sai mais deles (MOT-418, PR B).

O que entra, para dar o mesmo painel que os arquivos davam:
- só as linhas com desfecho que vira resposta (``motores.GRAVAVEIS``). As falhas também estão em ``geo.respostas``,
  mas o painel nunca as leu (elas iam num arquivo à parte). Sem esse filtro, uma falha mais antiga tomaria o lugar
  da resposta na escolha da "primeira";
- em cada rodada, as linhas em ordem de coleta (``coletado_em`` e, no empate, ``id``): o painel fica com a primeira
  de cada pergunta e motor, como o banco documenta;
- os campos da linha saem do ``registro`` (a linha inteira, como foi coletada), por caminho JSON, menos o ``cru``,
  que é o corpo da API (~200 KiB por linha) e o painel não usa;
- rodada sem nenhuma resposta (só falhas) não ganha arquivo, como antes.

Diferença conhecida: linha ilegível e linha de outra marca não existem no banco (o gravador as descarta ou as liga à
marca certa), então a saúde do painel passa a contar 0 nas duas.

A leitura das respostas é em 2 passos (MOT-442): primeiro as chaves (``id``, ``rodada_id`` e ``coletado_em``),
paginadas por id; depois os campos do ``registro`` só dos ids de cada página (``id=in.(...)``). Assim o custo não
depende do plano que o Postgres escolhe: os campos do jsonb são calculados só para as linhas lidas.

Cada leitura de chaves confere o total que o servidor contou (``Prefer: count=exact``), e o 2º passo exige de volta
exatamente os ids pedidos. Qualquer erro deixa a saída vermelha e nada é escrito: um painel com dias faltando não passa
por completo.

Na máquina: o antigo ``python -m motim_crawler.geo.historico`` (que baixava os artefatos e aceitava ``--juntar`` com
uma pasta local) não existe mais. Para montar o histórico localmente agora são dois caminhos:
- do banco, com este módulo, o que pede ``SUPABASE_URL`` e a chave de serviço ``SUPABASE_SECRET_KEY`` no ambiente;
- sem banco, de uma pasta com ``rodadas/<rodada>.jsonl`` que já esteja na máquina: ``python -m motim_crawler.geo
  painel --dados <pasta> --marca <slug>`` continua lendo os arquivos direto, como antes.

Códigos de saída: 0 certo; 1 falha na leitura; 2 argumento; 7 sem a configuração do banco.
"""

from __future__ import annotations

import argparse
import json
import os
import sys
import time
from collections.abc import Callable, Mapping, Sequence
from datetime import datetime
from pathlib import Path
from typing import TextIO

from motim_crawler.geo import rodadas
from motim_crawler.geo.banco import _SLUG, IDS_POR_LEITURA, ErroBanco, _Cliente, cliente_do_ambiente
from motim_crawler.geo.config import PASTA_POOLS_PADRAO, pastas_do_cadastro
from motim_crawler.geo.log_publico import executar, rotulo
from motim_crawler.geo.motores import GRAVAVEIS
from motim_crawler.geo.pool import ErroPool, carregar_pools
from motim_crawler.geo.pool import posicoes as posicoes_dos_pools
from motim_crawler.http import Transporte, transporte_urllib

SAIDA_OK, SAIDA_FALHA, SAIDA_ARGUMENTO, SAIDA_SEM_CONFIGURAR = 0, 1, 2, 7

# 1º passo: as chaves das respostas, só com colunas da tabela (nada do jsonb), paginadas por id.
CHAVES_POR_PAGINA = 500
# 2º passo: um pedido por id leva o texto e as fontes (sem o cru) de até 100 linhas, bem abaixo de alguns MiB.
RESPOSTAS_POR_PAGINA = 100
# Os campos da linha de resposta (coleta.py), menos o "cru". A ordem é a do arquivo que a rodada grava.
CAMPOS = ("v", "rodada", "marca", "prompt_id", "motor", "coletado_em", "origem", "modelo_pedido", "modelo", "prompt",
          "desfecho", "detalhe", "texto", "fontes", "consultas", "buscas", "tokens_entrada", "tokens_saida",
          "custo_usd", "custo_origem", "config_versao", "pool_versao", "tentativas", "duracao_ms")
# id, rodada_id e instante (a coluna coletado_em, em UTC) só agrupam e ordenam; não entram na linha.
CHAVES = "id,rodada_id,instante:coletado_em"
COLUNAS = "id," + ",".join(f"{c}:registro->{c}" for c in CAMPOS)


def _instante(valor: object, onde: str) -> datetime:
    if isinstance(valor, str):
        try:
            lido = datetime.fromisoformat(valor)
        except ValueError:
            lido = None
        if lido is not None and lido.tzinfo is not None:
            return lido
    raise ErroBanco(f"{onde}: coletado_em fora do formato")


def _id(valor: object, onde: str) -> int:
    if isinstance(valor, int) and not isinstance(valor, bool):
        return valor
    raise ErroBanco(f"{onde}: id fora do formato")


def ler_marca(cliente: _Cliente, marca: str, no_log: str) -> dict[str, list[dict]]:
    """As linhas de cada rodada da marca, em ordem de coleta: ``{rodada: [linha, ...]}``. Rodada sem resposta fica fora.

    ``no_log`` é como o log público chama a marca (``log_publico.rotulo``).
    """
    onde = f"histórico da {no_log}"
    nomes: dict[int, str] = {}
    for linha in cliente.ler("rodadas", "id,rodada", [("marca", f"eq.{marca}")], onde, contar=True):
        nome = linha.get("rodada")
        if not isinstance(nome, str):
            raise ErroBanco(f"{onde}: rodada fora do formato")
        try:
            nomes[_id(linha.get("id"), onde)] = rodadas.conferir_rodada(nome)
        except rodadas.ErroRodada:
            raise ErroBanco(f"{onde}: nome de rodada inválido no banco") from None
    # Em 2 passos (MOT-442, achado 75 da revisão da #91). Pedir os 24 registro->campo junto com a paginação deixa o
    # custo nas mãos do plano: com um filtro seletivo (outra marca na tabela, ou mais de IDS_POR_LEITURA rodadas), o
    # Postgres escolhe Seq Scan + Sort e calcula os campos de todo o resto do grupo antes de cortar a página (medido:
    # 85 ms e 9.814 buffers para limit 1). Por isso: 1º, a página de chaves, só com colunas da tabela e com a contagem
    # conferida; 2º, os campos do registro só dos ids dessa página, pela chave primária.
    chaves: dict[int, tuple[int, datetime]] = {}
    ids = sorted(nomes)
    desfechos = ",".join(GRAVAVEIS)
    for inicio in range(0, len(ids), IDS_POR_LEITURA):
        grupo = ids[inicio:inicio + IDS_POR_LEITURA]
        filtros = [("rodada_id", f"in.({','.join(map(str, grupo))})"), ("desfecho", f"in.({desfechos})")]
        for linha in cliente.ler("respostas", CHAVES, filtros, onde, por_pagina=CHAVES_POR_PAGINA, contar=True):
            rodada_id = _id(linha.get("rodada_id"), onde)
            if rodada_id not in grupo:
                raise ErroBanco(f"{onde}: resposta de rodada fora do pedido")
            chaves[_id(linha.get("id"), onde)] = (rodada_id, _instante(linha.get("instante"), onde))
    por_rodada: dict[int, list[tuple[datetime, int, dict]]] = {}
    ordem = sorted(chaves)
    for inicio in range(0, len(ordem), RESPOSTAS_POR_PAGINA):
        for linha in cliente.ler_por_ids("respostas", COLUNAS, ordem[inicio:inicio + RESPOSTAS_POR_PAGINA], onde):
            ident = _id(linha.get("id"), onde)
            rodada_id, instante = chaves[ident]
            por_rodada.setdefault(rodada_id, []).append((instante, ident, {c: linha.get(c) for c in CAMPOS}))
    return {nomes[rodada_id]: [linha for _, _, linha in sorted(linhas, key=lambda t: (t[0], t[1]))]
            for rodada_id, linhas in por_rodada.items()}


def escrever(destino: Path, historico: Mapping[str, list[dict]]) -> int:
    """Grava ``destino/rodadas/<rodada>.jsonl``; devolve o número de linhas."""
    pasta = destino / "rodadas"
    pasta.mkdir(parents=True, exist_ok=True)
    total = 0
    for rodada in sorted(historico):
        with open(pasta / f"{rodadas.conferir_rodada(rodada)}.jsonl", "a", encoding="utf-8", newline="\n") as arquivo:
            for linha in historico[rodada]:
                arquivo.write(json.dumps(linha, ensure_ascii=False, separators=(",", ":")) + "\n")
                total += 1
    return total


def _argumentos() -> argparse.ArgumentParser:
    analisador = argparse.ArgumentParser(prog="python -m motim_crawler.geo.historico_banco",
                                         description="Monta o histórico do painel a partir do banco.")
    analisador.add_argument("--destino", required=True, help="pasta nova (ou vazia) que recebe rodadas/")
    analisador.add_argument("--marca", action="append", default=[],
                            help="slug da marca (pode repetir). Sem ele, todas as marcas dos pools")
    analisador.add_argument("--pools", help="pasta dos pools (padrão: config/geo)")
    return analisador


def main(argv: Sequence[str] | None = None, *, transporte: Transporte = transporte_urllib,
         ambiente: Mapping[str, str] | None = None, saida: TextIO | None = None, erro: TextIO | None = None,
         dormir: Callable[[float], None] | None = None) -> int:
    saida, erro = saida or sys.stdout, erro or sys.stderr
    ambiente = os.environ if ambiente is None else ambiente
    try:
        args = _argumentos().parse_args(argv)
    except SystemExit as exc:
        return SAIDA_OK if exc.code in (0, None) else SAIDA_ARGUMENTO
    marcas = list(dict.fromkeys(args.marca))
    for marca in marcas:
        if not _SLUG.fullmatch(marca) or len(marca) > 64:
            print("erro: marca inválida", file=erro)
            return SAIDA_ARGUMENTO
    destino = Path(args.destino)
    if destino.exists() and (not destino.is_dir() or any(destino.iterdir())):
        print(f"erro: {destino} já existe e não está vazia", file=erro)
        return SAIDA_ARGUMENTO
    cadastro = pastas_do_cadastro(args.pools or PASTA_POOLS_PADRAO)
    if not marcas:
        try:
            marcas = [p.slug for p in carregar_pools(cadastro)]
        except ErroPool as exc:
            print(f"erro: {exc}. Nada foi escrito.", file=erro)
            return SAIDA_FALHA
    posicoes = posicoes_dos_pools(cadastro)
    cliente = cliente_do_ambiente(ambiente, transporte, dormir or time.sleep, erro)
    if cliente is None:
        return SAIDA_SEM_CONFIGURAR
    lidos: dict[str, list[dict]] = {}
    try:
        for marca in marcas:
            no_log = rotulo(marca, posicoes)
            historico = ler_marca(cliente, marca, no_log)
            print(f"histórico da {no_log}: {len(historico)} rodadas, "
                  f"{sum(len(v) for v in historico.values())} respostas", file=saida)
            for rodada, linhas in historico.items():
                lidos.setdefault(rodada, []).extend(linhas)
    except ErroBanco as exc:
        print(f"erro: {exc}. Nada foi escrito.", file=erro)
        return SAIDA_FALHA
    escrever(destino, lidos)
    return SAIDA_OK


if __name__ == "__main__":
    raise SystemExit(executar(main))
