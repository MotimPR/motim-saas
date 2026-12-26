"""Linha de comando do S16: ``python -m motim_crawler.s16 simular [--saida pasta]``.

  simular    lê as vagas públicas da Sólides, aplica a regra de palavras e mostra as contagens de cada passo; não grava.
             Com --saida, o lote.json (formato s16-1, o que a banco_central.s16_carga recebe) vai para a pasta dita;
  comparar   compara os lote.json de duas simulações, para saber se o que falta é vaga perdida ou repetida;
  gravar     manda um lote.json para o banco central. Desligado em config/s16.toml: não abre conexão.

A tela só tem contagens, porque o log do Actions é público. A comparação do nome da empresa com as contas é da
banco_central.s16_compara: aqui ninguém lê conta.

Saídas: 0 ok; 1 a leitura falhou, foi recusada ou veio incompleta, ou a carga falhou; 2 argumento, arquivo ou
configuração inválida; 7 falta o contato do robô, ou a gravação está desligada ou sem o endereço do banco.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import sys
import tomllib
import traceback
from collections import Counter, defaultdict
from dataclasses import asdict
from datetime import date, datetime, timezone
from pathlib import Path

from motim_crawler.s10.config import ErroConfigS10, _contato, _https, _secao
from motim_crawler.s10.feeds import BRASILIA
from motim_crawler.s10.texto import nome_chave
from motim_crawler.s16 import gravar as gravacao
from motim_crawler.s16.comparar import compara
from motim_crawler.s16.regra import VERSAO, classifica, nivel
from motim_crawler.s16.solides import Leitura, Solides

CONFIG = Path(__file__).resolve().parents[3] / "config" / "s16.toml"
_UFS = frozenset("AC AL AP AM BA CE DF ES GO MA MT MS MG PA PB PR PE PI RJ RN RS RO RR SC SP SE TO".split())
_LINK = re.compile(r"https://([a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?)\.vagas\.solides\.com\.br/vaga/([a-z0-9]{1,40})", re.I)
# O endereço da empresa, mesmo num link fora do padrão
_ENDERECO = re.compile(r"(?:https?://)?([a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?)\.vagas\.solides\.com\.br(?![a-z0-9.-])", re.I)
# Motivo de formato: a vaga está na lista, só não deu para ler. O banco não pode concluir que ela saiu do ar.
_NAO_LIDA = frozenset({"titulo_sem_letra", "data_ilegivel", "local_ilegivel", "link_ilegivel", "com_contato"})
# O mesmo filtro da s16_carga: título ou cidade com e-mail, telefone ou link não sai daqui
_CONTATO = re.compile(r"@|https?:|www\.|[a-z0-9-]\.(?:com|br|net|org|io|ly|me|in|ee|app|link|site)/|(?:[0-9][ ().+-]{0,3}){8,}", re.I)
# "2026-2027" num título não é telefone, se não houver outro número colado
_ANOS = re.compile(r"(?<![0-9)+-])(?<![0-9)+-] )\b20[23][0-9] ?- ?20[23][0-9]\b(?![ ().+-]{0,3}[0-9])")


def vaga_do_lote(v: dict, *, hoje: date, dias: int) -> tuple[dict | None, str]:
    """A vaga no formato do lote ou, sem ela, o motivo de não entrar."""
    grupo, motivo = classifica(v["titulo"])
    sem_titulo = not any(c.isalpha() for c in v["titulo"])
    if grupo is None and not sem_titulo:
        return None, motivo
    try:
        idade = (hoje - date.fromisoformat(v["publicado_em"][:10])).days if v["publicado_em"] else 0
    except ValueError:
        return None, "data_ilegivel"
    if not 0 <= idade <= dias:
        return None, "fora_do_prazo" if idade > dias else "data_ilegivel"
    if sem_titulo:
        return None, "titulo_sem_letra"
    cidade, _, uf = v["local"].rpartition("/")
    remoto = not v["local"] or uf.strip().lower() == "remoto"
    if not remoto and uf.strip().upper() not in _UFS:
        # "Curitiba/BR" é do Brasil, sem dizer o estado
        return None, "fora_do_brasil" if cidade and re.fullmatch(r"(?!BR)[A-Z]{2}", uf.strip().upper()) else "local_ilegivel"
    link = _LINK.fullmatch(v["link_candidatura"].split("?")[0])
    if not link:
        # Em outro domínio não dá para saber a empresa, e é comum: não segura a fonte. O alerta é o número subir (comparar.py).
        return None, ("link_ilegivel" if _ENDERECO.match(v["link_candidatura"]) else "link_de_outro_dominio" if v["link_candidatura"] else "link_vazio")
    if _CONTATO.search(_ANOS.sub("", v["titulo"])) or _CONTATO.search(cidade) or re.search("[0-9]", cidade):
        return None, "com_contato"
    slug, numero = link[1].lower(), link[2]
    saida = {"fonte": "portal_solides", "identificador": slug, "empresa": v["empresa"], "numero": numero, "titulo": v["titulo"], "pais": "BR",
             "publicada_em": v["publicado_em"][:10], "link": f"https://{slug}.vagas.solides.com.br/vaga/{numero}", "grupo": grupo,
             "nivel": nivel(v["titulo"])}
    if not remoto:
        saida |= {"cidade": cidade.strip(), "uf": uf.strip().upper()}
    return {k: x for k, x in saida.items() if x != ""}, "no_lote"


def monta(leitura: Leitura, *, hoje: date, dias: int) -> tuple[dict, Counter]:
    pares = [(v, *vaga_do_lote(v, hoje=hoje, dias=dias)) for v in leitura.vagas.values()]
    # A empresa com vaga que não deu para ler vai como "falhou", e a carga não encerra os sinais dela. Sem link, a empresa é
    # achada pelo nome, nas outras vagas lidas; se nem assim der para saber de quem é a vaga, quem falhou foi a fonte.
    enderecos: dict[str, set[str]] = defaultdict(set)
    for v in leitura.vagas.values():
        if (nome := nome_chave(v["empresa"])) and (m := _ENDERECO.match(v["link_candidatura"])):
            enderecos[nome].add(m[1].lower())
    tortas: set[str] = set()
    for v, _, motivo in pares:
        if leitura.situacao != "lida" or motivo not in _NAO_LIDA | {"link_vazio"}:
            continue
        if m := _ENDERECO.match(v["link_candidatura"]):
            tortas.add(m[1].lower())
        elif not v["link_candidatura"]:
            tortas |= enderecos.get(nome_chave(v["empresa"]), set())
            if nome_chave(v["empresa"]) not in enderecos:
                leitura.situacao, leitura.detalhe = "falhou", "vaga sem link, e não dá para saber a empresa"
    if leitura.situacao != "lida":
        tortas.clear()
    lote = {"formato": "s16-1", "regra": VERSAO, "lido_em": hoje.isoformat(),
            "leituras": [{"fonte": "portal_solides", "situacao": leitura.situacao},
                         *({"fonte": "portal_solides", "identificador": e, "situacao": "falhou"} for e in sorted(tortas))],
            "vagas": sorted((v for _, v, _ in pares if v), key=lambda v: (v["identificador"], v["numero"]))}
    passos = Counter(motivo for _, _, motivo in pares)
    return lote | {"contagens": dict(passos), "termos": [asdict(t) for t in leitura.termos]}, passos


def relatorio(leitura: Leitura, lote: dict, passos: Counter, pedidos: int) -> str:
    """Só contagens: vai para o log público do Actions."""
    def conta(campo: str) -> str:
        return ", ".join(f"{k}: {n}" for k, n in sorted(Counter(v[campo] for v in lote["vagas"]).items())) or "nenhuma"
    linhas = [f"# S16, simulação de {lote['lido_em']}", "", f"- Leitura da Sólides: {leitura.situacao}{' (' + leitura.detalhe + ')' if leitura.detalhe else ''}, {pedidos} pedidos",
              f"- Vagas diferentes lidas: {len(leitura.vagas)}", *(f"- {k}: {n}" for k, n in passos.most_common()),
              f"- Empresas no lote: {len({v['identificador'] for v in lote['vagas']})}", f"- Empresas com vaga que não deu para ler: {len(lote['leituras']) - 1}",
              f"- Por grupo: {conta('grupo')}", f"- Por nível: {conta('nivel')}",
              "", "Recebidas são as vagas diferentes que vieram; esperadas, as que cabem nas páginas lidas; repetidas, as que vieram de novo em outra página; "
              "anunciadas, o total que a Sólides diz ter.", "",
              "| Termo | Páginas lidas | Recebidas | Esperadas | Repetidas | Anunciadas | Parou no prazo |", "|---|---|---|---|---|---|---|",
              *(f"| {t.termo} | {t.paginas} | {t.recebidas} | {t.esperadas} | {t.repetidas} | {t.anunciadas} | {'sim' if t.no_prazo else 'não'} |" for t in leitura.termos)]
    return "\n".join(linhas)


def _simular(args, dados: dict, hoje: date, trocas: dict) -> int:
    contato = _contato(_secao(dados, "user_agent", {"contato"})["contato"])
    c, s = _secao(dados, "coleta", {"intervalo_host_segundos", "timeout_segundos", "teto_pedidos", "teto_bytes"}), _solides(dados)
    if not contato:
        print("erro: falta o contato do robô em [user_agent]: nenhum pedido sai", file=sys.stderr)
        return 7
    servico = Solides(_https(s["url"], "[solides] url"), contato=contato, por_pagina=s["por_pagina"], teto_paginas=s["teto_paginas_por_termo"],
                      falta_maxima=s["falta_maxima"], intervalo_host=c["intervalo_host_segundos"], timeout=c["timeout_segundos"],
                      teto_pedidos=c["teto_pedidos"], teto_bytes=c["teto_bytes"], **trocas)
    leitura = servico.ler(s["termos"], hoje=hoje, dias=s["dias"])
    lote, passos = monta(leitura, hoje=hoje, dias=s["dias"])
    print(relatorio(leitura, lote, passos, servico.cliente.pedidos))
    if args.saida:
        _escreve(args.saida, "lote.json", json.dumps(lote, ensure_ascii=False, indent=1))
    return 0 if leitura.situacao == "lida" else 1


def _comparar(args, dados: dict) -> int:
    antes, depois = gravacao.ler_lote(args.antes), gravacao.ler_lote(args.depois)
    if antes["lido_em"] > depois["lido_em"]:
        print("erro: a primeira leitura é mais nova que a segunda", file=sys.stderr)
        return 2
    texto, links = compara(antes, depois, dias=_solides(dados)["dias"])
    print(texto)
    if args.saida:
        _escreve(args.saida, "conferir.txt", "".join(f"# {nome}\n" + "".join(f"{x}\n" for x in lista) for nome, lista in links.items()))
    return 0


def _gravar(args, dados: dict, conecta) -> int:
    if _secao(dados, "gravacao", {"ligada"})["ligada"] is not True:
        print("a gravação do S16 está desligada em [gravacao]: nada foi gravado", file=sys.stderr)
        return 7
    if not (url := os.environ.get(gravacao.VARIAVEL_URL, "").strip()):
        print(f"erro: falta {gravacao.VARIAVEL_URL}: nada foi gravado", file=sys.stderr)
        return 7
    contagens = gravacao.carrega(gravacao.ler_lote(args.lote), url, conecta=conecta)
    print("\n".join(["# S16, carga no banco central", "", *(f"- {k}: {n}" for k, n in sorted(contagens.items()))]))
    return 0


def _solides(dados: dict) -> dict:
    s = _secao(dados, "solides", {"url", "dias", "por_pagina", "teto_paginas_por_termo", "falta_maxima", "termos"})
    if not 0 <= s["falta_maxima"] < 1:
        raise ErroConfigS10("[solides] falta_maxima é uma fração, de 0 a 1")
    return s


def _escreve(pasta: str, nome: str, texto: str) -> None:
    Path(pasta).mkdir(parents=True, exist_ok=True)
    (Path(pasta) / nome).write_text(texto, encoding="utf-8")


def main(argv: list[str] | None = None, *, hoje: date | None = None, conecta=gravacao.conectar, **trocas) -> int:
    parser = argparse.ArgumentParser(prog="python -m motim_crawler.s16", description="S16: vagas abertas nas contas")
    comandos = parser.add_subparsers(dest="comando", required=True)
    sim = comandos.add_parser("simular", help="lê e conta; não grava em banco")
    sim.add_argument("--saida", help="pasta do lote.json, que tem nome de empresa: nunca publicar")
    comp = comandos.add_parser("comparar", help="compara os lotes de duas simulações")
    comp.add_argument("antes", help="lote.json da primeira leitura")
    comp.add_argument("depois", help="lote.json da segunda")
    comp.add_argument("--saida", help="pasta do conferir.txt, com os links a abrir: nunca publicar")
    grv = comandos.add_parser("gravar", help="manda o lote ao banco central, se a gravação estiver ligada na configuração")
    grv.add_argument("--lote", required=True, help="lote.json escrito pelo simular")
    for comando in (sim, comp, grv):
        comando.add_argument("--config", default=str(CONFIG))
    try:
        args = parser.parse_args(argv)
    except SystemExit as exc:
        return 0 if exc.code == 0 else 2
    hoje = hoje or datetime.now(timezone.utc).astimezone(BRASILIA).date()
    try:
        try:
            dados = tomllib.loads(Path(args.config).read_text(encoding="utf-8"))
        except (OSError, ValueError) as exc:  # sem arquivo, fora de UTF-8 ou fora de TOML; a mensagem do TOML é da nossa configuração
            raise ErroConfigS10(str(exc) if isinstance(exc, tomllib.TOMLDecodeError) else type(exc).__name__) from None
        if args.comando == "simular":
            return _simular(args, dados, hoje, trocas)
        return _comparar(args, dados) if args.comando == "comparar" else _gravar(args, dados, conecta)
    except ErroConfigS10 as exc:
        print(f"erro: configuração do S16: {exc}", file=sys.stderr)
        return 2
    except (gravacao.ErroLote, gravacao.ErroGravacao) as exc:
        print(f"erro: {exc}", file=sys.stderr)
        return 2 if isinstance(exc, gravacao.ErroLote) else 1
    except Exception as exc:  # o log é público, e a mensagem de um erro não previsto pode levar texto da resposta: só o tipo e o lugar
        onde = traceback.extract_tb(exc.__traceback__)[-1]
        print(f"erro: {type(exc).__name__} em {Path(onde.filename).name}, linha {onde.lineno}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
