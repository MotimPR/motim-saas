"""CLI do monitor de GEO: ``python -m motim_crawler.geo <comando>``.

- ``validar``: lê a configuração e os pools e mostra o que seria rodado;
- ``rodada``: roda o pool nas IAs. Simulação por padrão; ``--apply`` chama as
  APIs, que são pagas;
- ``resumo``: a presença de cada marca numa rodada gravada;
- ``painel``: o painel em HTML, um arquivo só, com todas as rodadas gravadas; com
  ``--json``, os mesmos dados em JSON, que o job ``gravar`` leva a ``geo.paineis``;
- ``contar``: quantos pools há, depois de conferir todos. O job ``gravar`` monta o painel de cada um pela posição.

O log do monitor é público: ``rodada``, ``painel`` e ``contar`` nunca dizem o nome de uma marca, só a posição dela na
pasta dos pools (``log_publico``). ``validar`` e ``resumo`` dizem, e por isso nenhum workflow os chama (guarda em
``tests/test_geo_log_sem_marca.py``).

Códigos de saída: 0 certo; 1 falha (na rodada: nada gravado, motor parado ou
motor sem nenhuma resposta na rodada; no painel: nenhuma rodada legível); 2 argumento, inclusive rodada inválida;
3 nada coletado porque a rodada do dia já tem resposta no banco em toda marca (``--ja-coletadas``, MOT-452);
5 rodada parcial (todo motor tem resposta e parte das perguntas ficou sem); 7
chave de API ausente.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import sys
import threading
import time
from collections.abc import Sequence
from pathlib import Path
from typing import TextIO

from motim_crawler.geo import coleta, leitura, rodadas
from motim_crawler.geo.config import (MOTORES, PASTA_POOLS_PADRAO, VARIAVEIS_MOTOR, ConfigGeo, ErroConfigGeo,
                                      carregar_config, pasta_dados, pastas_do_cadastro)
from motim_crawler.geo.log_publico import executar, rotulo
from motim_crawler.geo.painel import ErroPainel
from motim_crawler.geo.painel_leitura import ErroTextoDaMarca, carregar_texto_da_marca
from motim_crawler.geo.pool import ErroPool, Pool, carregar_pools, pasta_da_marca
from motim_crawler.geo.pool import posicoes as posicoes_dos_pools
from motim_crawler.http import Transporte, transporte_urllib
from motim_crawler.relogio import Relogio, relogio_sistema

SAIDA_OK, SAIDA_FALHA, SAIDA_ARGUMENTO, SAIDA_JA_COLETADA, SAIDA_PARCIAL, SAIDA_SEM_CONFIGURAR = 0, 1, 2, 3, 5, 7
# "posição da marca:rodada", a rodada sem sufixo: o que ``python -m motim_crawler.geo.banco --ja-coletadas`` imprime.
_JA_COLETADA = re.compile(r"([1-9][0-9]{0,5}):([0-9]{4}-[0-9]{2}-[0-9]{2})", re.ASCII)


def _argumentos() -> argparse.ArgumentParser:
    comum = argparse.ArgumentParser(add_help=False)
    comum.add_argument("--config", help="caminho do geo.toml (padrão: config/geo.toml)")
    comum.add_argument("--pools", help="pasta dos pools (padrão: config/geo)")
    comum.add_argument("--dados", help="pasta das rodadas gravadas (padrão: MOTIM_GEO_DADOS ou data/geo)")
    comum.add_argument("--marca", action="append", default=[], help="só esta marca (pode repetir)")
    analisador = argparse.ArgumentParser(prog="python -m motim_crawler.geo", description="Monitor de GEO.")
    comandos = analisador.add_subparsers(dest="comando", required=True)
    comandos.add_parser("validar", parents=[comum], help="lê a configuração e os pools")
    rodada = comandos.add_parser("rodada", parents=[comum], help="roda o pool nas IAs")
    rodada.add_argument("--motor", action="append", default=[], choices=MOTORES,
                        help="só este motor, mesmo desligado na configuração (pode repetir)")
    rodada.add_argument("--limite", type=int, help="só as N primeiras perguntas ativas de cada marca")
    rodada.add_argument("--rodada", help="nome da rodada (padrão: o dia de hoje em Brasília)")
    rodada.add_argument("--agenda", help="o cron da execução agendada (github.event.schedule): a rodada leva o "
                        "dia, em Brasília, da hora marcada, e não o da hora em que roda")
    rodada.add_argument("--apply", action="store_true", help="chama as APIs de verdade (pagas)")
    rodada.add_argument("--ja-coletadas", default="",
                        help="posição da marca nos pools:rodada, separadas por espaço, as que já têm resposta no banco (o job conferir): a "
                        "rodada sem sufixo dessas marcas não é coletada de novo (MOT-452)")
    resumo = comandos.add_parser("resumo", parents=[comum], help="a presença numa rodada gravada")
    resumo.add_argument("--rodada", help="nome da rodada (padrão: a última gravada)")
    painel = comandos.add_parser("painel", parents=[comum], help="gera o painel em HTML e/ou em JSON")
    painel.add_argument("--posicao", type=int, help="a marca pela posição dela nos pools, a partir de 1 (em vez de --marca)")
    painel.add_argument("--saida", help="arquivo HTML a gravar")
    painel.add_argument("--json", help="arquivo JSON a gravar com os dados do painel (o que vai a geo.paineis)")
    painel.add_argument("--aviso", help="faixa fixa no topo da página (por exemplo, para dados de demonstração)")
    comandos.add_parser("contar", parents=[comum], help="confere todos os pools e diz quantos são")
    return analisador


def _painel(args: argparse.Namespace, saida: TextIO, erro: TextIO, relogio: Relogio) -> int:
    from motim_crawler.geo import painel

    marcas = tuple(dict.fromkeys(args.marca))
    if len(marcas) > 1:
        print("o painel é de uma marca só: passe um --marca", file=erro)
        return SAIDA_ARGUMENTO
    pasta_pools = Path(args.pools) if args.pools else PASTA_POOLS_PADRAO
    cadastro = pastas_do_cadastro(pasta_pools)
    posicoes = posicoes_dos_pools(cadastro)
    if args.posicao is not None:
        if marcas:
            print("--posicao e --marca não andam juntas", file=erro)
            return SAIDA_ARGUMENTO
        marcas = tuple(slug for slug, i in posicoes.items() if i == args.posicao)
        if not marcas:
            print(f"--posicao fora da pasta dos pools: há {len(posicoes)}", file=erro)
            return SAIDA_ARGUMENTO
    if marcas and marcas[0] not in posicoes:
        print(f"marca sem pool em {pasta_pools}", file=erro)
        return SAIDA_ARGUMENTO
    pools = carregar_pools(cadastro, marcas)
    if len(pools) != 1:
        print(f"há {len(pools)} pools em {pasta_pools}: escolha a marca com --marca", file=erro)
        return SAIDA_ARGUMENTO
    pool = pools[0]
    no_log = rotulo(pool.slug, posicoes)
    if not args.saida and not args.json:
        print("passe --saida (HTML), --json ou os dois", file=erro)
        return SAIDA_ARGUMENTO
    destino = Path(args.saida) if args.saida else None
    if destino is not None and destino.suffix.lower() not in (".html", ".htm"):
        print("--saida precisa terminar em .html", file=erro)
        return SAIDA_ARGUMENTO
    destino_json = Path(args.json) if args.json else None
    if destino_json is not None and destino_json.suffix.lower() != ".json":
        print("--json precisa terminar em .json", file=erro)
        return SAIDA_ARGUMENTO
    tipos = painel.carregar_tipos(pasta_pools / "tipos_de_fonte.toml")
    # Os links e o texto da marca ficam na pasta do cadastro que tem o pool dela; os tipos de fonte, na dos pools.
    pasta_marca = pasta_da_marca(cadastro, pool.slug)
    links = painel.carregar_links(pasta_marca / "links" / f"{pool.slug}.toml", f"links da {no_log}")
    texto = carregar_texto_da_marca(pasta_marca / "painel" / f"{pool.slug}.toml", pool.marca.nome,
                                    f"texto da {no_log}")
    dados = pasta_dados(args.dados)
    try:
        conteudo = painel.montar_dados(dados, pool, tipos, links, relogio=relogio, aviso=args.aviso, texto=texto)
    except painel.SemRodada as exc:
        print(f"{exc}. Nenhuma página foi gerada.", file=erro)
        return SAIDA_FALHA
    cobertura = conteudo["cobertura"]
    for alvo, texto in ((destino, painel.montar_html(conteudo) if destino is not None else None),
                        (destino_json, json.dumps(conteudo, ensure_ascii=False, separators=(",", ":"), allow_nan=False)
                         if destino_json is not None else None)):
        if alvo is None or texto is None:
            continue
        alvo.parent.mkdir(parents=True, exist_ok=True)
        temporario = alvo.with_name(alvo.name + ".parcial")
        temporario.write_text(texto, encoding="utf-8", newline="\n")
        temporario.replace(alvo)
        # Sem o nome da marca nem o caminho, que pode trazê-lo: o log é público.
        print(f"painel da {no_log} gravado em {alvo.suffix[1:].upper()}: {cobertura['rodadas']} rodada{'s' if cobertura['rodadas'] != 1 else ''}, de "
              f"{cobertura['primeira']} a {cobertura['ultima']}, {cobertura['respostas_validas']} respostas válidas, "
              f"{len(texto.encode('utf-8')) // 1024} KB", file=saida)
    return SAIDA_OK


def _carregar(args: argparse.Namespace) -> tuple[ConfigGeo, tuple[Pool, ...]]:
    config = carregar_config(args.config)
    pools = carregar_pools(pastas_do_cadastro(args.pools or PASTA_POOLS_PADRAO), tuple(args.marca))
    return config, pools


def _porcento(parte: int, todo: int) -> str:
    return f"{parte}/{todo} ({parte / todo:.0%})" if todo else "sem resposta"


def _validar(config: ConfigGeo, pools: tuple[Pool, ...], saida: TextIO) -> int:
    print(f"configuração {config.versao}: {len(config.ativos())} de {len(config.motores)} motores ligados", file=saida)
    for motor in config.motores.values():
        chave = "com chave" if os.environ.get(VARIAVEIS_MOTOR[motor.nome], "").strip() else "SEM CHAVE"
        print(f"  {motor.nome}: {'ligado' if motor.ativo else 'desligado'}, {motor.modelo} [{motor.selo}], "
              f"{chave} ({VARIAVEIS_MOTOR[motor.nome]})", file=saida)
    for pool in pools:
        ativos = pool.ativos()
        placar = sum(1 for p in ativos if p.funcao == "placar")
        print(f"pool {pool.slug} {pool.versao}: {len(ativos)} perguntas ativas ({placar} de placar, "
              f"{len(ativos) - placar} de radar), {len(pool.concorrentes)} concorrentes", file=saida)
    return SAIDA_OK


def _rodada(args: argparse.Namespace, config: ConfigGeo, pools: tuple[Pool, ...], saida: TextIO, erro: TextIO,
            transporte: Transporte, relogio: Relogio, dormir) -> int:
    if args.limite is not None and args.limite < 1:
        print("--limite precisa ser 1 ou mais", file=erro)
        return SAIDA_ARGUMENTO
    pedidos = tuple(dict.fromkeys(args.motor))
    fora = [m for m in pedidos if m not in config.motores]
    if fora:
        # Sem isto o motor pedido sumia e a rodada caía, calada, em todos os motores ligados.
        print(f"motor sem seção na configuração: {', '.join(fora)}", file=erro)
        return SAIDA_ARGUMENTO
    escolhidos = tuple(config.motores[m] for m in pedidos) or config.ativos()
    if not escolhidos:
        print("nenhum motor ligado na configuração", file=erro)
        return SAIDA_FALHA
    if args.rodada and args.agenda is not None:
        print("--rodada e --agenda não andam juntas: a agenda é só da execução agendada", file=erro)
        return SAIDA_ARGUMENTO
    # A execução agendada leva o dia da hora marcada: o agendador do GitHub atrasa até 21,6 h (MOT-445).
    if args.agenda is not None:
        nome = rodadas.rodada_agendada(relogio(), args.agenda)
        print(f"rodada agendada ({args.agenda.strip()}, UTC): leva o dia da hora marcada, em Brasília", file=saida)
    else:
        nome = args.rodada or rodadas.rodada_do_dia(relogio())
    rodada = rodadas.conferir_rodada(nome)
    posicoes = posicoes_dos_pools(pastas_do_cadastro(args.pools or PASTA_POOLS_PADRAO))
    ja = set()
    for i, item in enumerate(args.ja_coletadas.split(), 1):
        achado = _JA_COLETADA.fullmatch(item)
        if not achado:
            print(f"--ja-coletadas fora do formato posição:AAAA-MM-DD no item {i}", file=erro)
            return SAIDA_ARGUMENTO
        if int(achado.group(1)) > len(posicoes):
            # A lista saiu de outra pasta de pools: pular a marca errada deixaria um dia sem coleta.
            print(f"--ja-coletadas com a posição {achado.group(1)}, e há {len(posicoes)} pools", file=erro)
            return SAIDA_ARGUMENTO
        ja.add((int(achado.group(1)), achado.group(2)))
    # Só a rodada sem sufixo: o sufixo (2026-12-17-b) é o caminho para coletar de novo de propósito (MOT-452).
    puladas = [p.slug for p in pools if (posicoes[p.slug], rodada) in ja]
    if puladas:
        print(f"rodada {rodada} já tem resposta no banco, não é coletada de novo: {len(puladas)} de {len(pools)} marcas "
              f"({', '.join(rotulo(s, posicoes) for s in puladas)}). Para coletar "
              "de novo de propósito, dispare à mão com sufixo (por exemplo, "
              f"{rodada}-b).", file=saida)
        pools = tuple(p for p in pools if p.slug not in puladas)
        if not pools:
            return SAIDA_JA_COLETADA
    dados = pasta_dados(args.dados)
    gravadas, ilegiveis = rodadas.ler_rodada(dados, rodada)
    feitas = {rodadas.chave(l) for l in gravadas}
    tarefas = coleta.planejar(pools, escolhidos, feitas, args.limite)
    print(f"rodada {rodada} em {dados}: {len(tarefas)} chamadas a fazer, {len(feitas)} já gravadas"
          + (f", {ilegiveis} linhas ilegíveis no arquivo" if ilegiveis else ""), file=saida)
    for motor in escolhidos:
        print(f"  {motor.nome} ({motor.modelo}): {sum(1 for t in tarefas if t.motor.nome == motor.nome)}", file=saida)
    print(f"  busca prevista: US$ {coleta.teto_de_busca(tarefas):.2f} (uma tentativa por pergunta; os tokens e as "
          "novas tentativas entram por cima)", file=saida)
    if not tarefas:
        return SAIDA_OK
    if not args.apply:
        print("simulação: nenhuma API foi chamada. Para rodar de verdade, repita com --apply.", file=saida)
        return SAIDA_OK
    chaves = {m.nome: os.environ.get(VARIAVEIS_MOTOR[m.nome], "").strip() for m in escolhidos}
    faltam = [VARIAVEIS_MOTOR[nome] for nome, valor in chaves.items() if not valor]
    if faltam:
        print(f"chave de API ausente no ambiente: {', '.join(faltam)}", file=erro)
        return SAIDA_SEM_CONFIGURAR
    trava = threading.Lock()

    def avisar(texto: str) -> None:
        with trava:
            print(f"  {texto}", file=saida, flush=True)

    balanco = coleta.rodar(tarefas, rodada=rodada, config=config, chaves=chaves,
                           gravador=rodadas.Gravador(dados, rodada), transporte=transporte, relogio=relogio,
                           dormir=dormir, avisar=avisar, falhas=rodadas.Gravador(dados, rodada, falhas=True), posicoes=posicoes)
    desfechos = ", ".join(f"{n} {d}" for d, n in sorted(balanco.desfechos.items())) or "nenhuma"
    print(f"gravadas {balanco.gravadas} de {len(tarefas)} ({desfechos}); {balanco.sem_busca} sem busca; "
          f"custo estimado US$ {balanco.custo_usd:.4f}"
          + (f" ({balanco.sem_custo} sem estimativa)" if balanco.sem_custo else ""), file=saida)
    if balanco.custo_sem_resposta:
        print(f"chamadas cobradas que não viraram resposta: US$ {balanco.custo_sem_resposta:.4f} estimados", file=saida)
    if balanco.falhas_gravadas:
        print(f"{balanco.falhas_gravadas} perguntas sem resposta registradas em "
              f"{rodadas.arquivo_de_falhas(dados, rodada).name}, que vai ao banco", file=saida)
    for nome, motivo in balanco.motores_parados.items():
        # O log é público: só o tipo da última falha, nunca a mensagem da API (ver coleta.so_o_tipo).
        print(f"motor parado: {nome}: {coleta.so_o_tipo(motivo)}", file=erro)
    # O que conta é a rodada, e não só esta execução: na retomada, o motor que já tinha resposta não é mudo.
    com_resposta = {motor for _, _, motor in feitas} | {nome for nome, n in balanco.por_motor.items() if n}
    mudos = [m.nome for m in escolhidos
             if any(t.motor.nome == m.nome for t in tarefas) and m.nome not in com_resposta]
    for nome in mudos:
        print(f"motor sem nenhuma resposta na rodada: {nome}", file=erro)
    if balanco.falhas:
        print(f"{len(balanco.falhas)} perguntas ficaram sem resposta. Repetir a rodada, com as respostas gravadas na "
              "pasta de dados, faz só o que falta.", file=erro)
        if balanco.falhas_sem_linha:
            # Sem a linha, a pergunta sem resposta não chegaria ao banco: a rodada é falha, e não parcial.
            print(f"{balanco.falhas_sem_linha} delas não ganharam linha no arquivo de falhas", file=erro)
            return SAIDA_FALHA
        # Parcial é só quando todo motor tem resposta na rodada e nenhum parou: motor que não rodou é falha, para
        # não passar por rodada sem menção.
        return SAIDA_PARCIAL if com_resposta and not mudos and not balanco.motores_parados else SAIDA_FALHA
    return SAIDA_OK


def _resumo(args: argparse.Namespace, config: ConfigGeo, pools: tuple[Pool, ...], saida: TextIO, erro: TextIO) -> int:
    dados = pasta_dados(args.dados)
    rodada = args.rodada or leitura.ultima_rodada(dados)
    if not rodada:
        print(f"nenhuma rodada gravada em {dados}", file=erro)
        return SAIDA_FALHA
    por_slug = {p.slug: p for p in pools}
    celulas, sem_pool, ilegiveis = leitura.celulas_da_rodada(dados, rodadas.conferir_rodada(rodada), por_slug)
    print(f"rodada {rodada}: {len(celulas)} linhas"
          + (f", {sem_pool} de marca sem pool" if sem_pool else "")
          + (f", {ilegiveis} linhas ilegíveis" if ilegiveis else ""), file=saida)
    for pool in pools:
        da_marca = [c for c in celulas if c.linha["marca"] == pool.slug]
        print(f"{pool.marca.nome} ({len(pool.ativos())} perguntas ativas)", file=saida)
        for nome in sorted({c.linha["motor"] for c in da_marca}):
            p = leitura.placar(c for c in da_marca if c.linha["motor"] == nome)
            print(f"  {nome}: respostas {p.respostas}; marca no texto {_porcento(p.mencionada, p.respostas)}; "
                  f"site nas fontes {_porcento(p.nas_fontes, p.respostas)}; site citado "
                  f"{_porcento(p.citada, p.respostas)}; sem busca {p.sem_busca}; recusadas {p.recusadas}; "
                  f"US$ {p.custo_usd:.4f}", file=saida)
        geral = leitura.placar(da_marca)
        if geral.concorrentes:
            print("  concorrentes no texto: " + ", ".join(f"{n} {q}" for n, q in geral.concorrentes[:8]), file=saida)
        if not da_marca:
            print("  sem resposta nesta rodada", file=saida)
    return SAIDA_OK


def main(argv: Sequence[str] | None = None, *, transporte: Transporte = transporte_urllib,
         relogio: Relogio = relogio_sistema, saida: TextIO | None = None, erro: TextIO | None = None,
         dormir=None) -> int:
    saida, erro = saida or sys.stdout, erro or sys.stderr
    try:
        args = _argumentos().parse_args(argv)
    except SystemExit as exc:
        return SAIDA_OK if exc.code in (0, None) else SAIDA_ARGUMENTO
    try:
        if args.comando == "painel":
            return _painel(args, saida, erro, relogio)
        if args.comando == "contar":
            cadastro = pastas_do_cadastro(args.pools or PASTA_POOLS_PADRAO)
            print(len(carregar_pools(cadastro, tuple(args.marca))), file=saida)
            return SAIDA_OK
        config, pools = _carregar(args)
        if args.comando == "validar":
            return _validar(config, pools, saida)
        if args.comando == "rodada":
            return _rodada(args, config, pools, saida, erro, transporte, relogio, dormir or time.sleep)
        return _resumo(args, config, pools, saida, erro)
    except rodadas.ErroRodada as exc:
        print(f"erro: {exc}", file=erro)
        return SAIDA_ARGUMENTO
    except (ErroConfigGeo, ErroPool, ErroPainel, ErroTextoDaMarca) as exc:
        print(f"erro: {exc}", file=erro)
        return SAIDA_FALHA


if __name__ == "__main__":
    raise SystemExit(executar(main))
