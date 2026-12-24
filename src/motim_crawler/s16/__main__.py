"""Linha de comando do S16: ``python -m motim_crawler.s16 simular [--saida pasta]``.

Só existe a simulação: lê as vagas públicas da Sólides, aplica a regra de palavras e mostra as contagens de cada passo.
Nada grava no banco. A tela só tem contagens, porque o log do Actions é público; com --saida, o lote.json (formato
s16-1, o que a banco_central.s16_carga recebe) vai para a pasta dita, fora do Actions. A comparação do nome da empresa
com as contas é da banco_central.s16_compara: aqui ninguém lê conta.

Saídas: 0 ok; 1 a leitura falhou ou foi recusada; 2 argumento ou configuração inválida; 7 falta o contato do robô.
"""

from __future__ import annotations

import argparse
import json
import re
import sys
import tomllib
from collections import Counter
from datetime import date, datetime, timezone
from pathlib import Path

from motim_crawler.s10.config import ErroConfigS10, _contato, _https, _secao
from motim_crawler.s10.feeds import BRASILIA
from motim_crawler.s16.regra import VERSAO, classifica, nivel
from motim_crawler.s16.solides import Leitura, Solides

CONFIG = Path(__file__).resolve().parents[3] / "config" / "s16.toml"
_UFS = frozenset("AC AL AP AM BA CE DF ES GO MA MT MS MG PA PB PR PE PI RJ RN RS RO RR SC SP SE TO".split())
_LINK = re.compile(r"https://([a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?)\.vagas\.solides\.com\.br/vaga/([a-z0-9]{1,40})", re.I)
# O mesmo filtro da s16_carga: título ou cidade com e-mail, telefone ou link não sai daqui
_CONTATO = re.compile(r"@|https?:|www\.|(?:[0-9][ ().+-]{0,3}){8,}", re.I)


def vaga_do_lote(v: dict, *, hoje: date, dias: int) -> tuple[dict | None, str]:
    """A vaga no formato do lote ou, sem ela, o motivo de não entrar."""
    grupo, motivo = classifica(v["titulo"])
    if grupo is None:
        return None, motivo
    try:
        idade = (hoje - date.fromisoformat(v["publicado_em"][:10])).days if v["publicado_em"] else 0
    except ValueError:
        return None, "data_ilegivel"
    if not 0 <= idade <= dias:
        return None, "fora_do_prazo"
    cidade, _, uf = v["local"].rpartition("/")
    remoto = not v["local"] or uf.strip().lower() == "remoto"
    if not remoto and uf.strip().upper() not in _UFS:
        return None, "fora_do_brasil"
    link = _LINK.fullmatch(v["link_candidatura"].split("?")[0])
    if not link:
        return None, "sem_pagina_publica"
    if _CONTATO.search(v["titulo"]) or re.search(r"[0-9@]", cidade):
        return None, "com_contato"
    slug, numero = link[1].lower(), link[2]
    saida = {"fonte": "portal_solides", "identificador": slug, "empresa": v["empresa"], "numero": numero, "titulo": v["titulo"], "pais": "BR",
             "publicada_em": v["publicado_em"][:10], "link": f"https://{slug}.vagas.solides.com.br/vaga/{numero}", "grupo": grupo,
             "nivel": nivel(v["titulo"])}
    if not remoto:
        saida |= {"cidade": cidade.strip(), "uf": uf.strip().upper()}
    return {k: x for k, x in saida.items() if x != ""}, "no_lote"


def monta(leitura: Leitura, *, hoje: date, dias: int) -> tuple[dict, Counter]:
    pares = [vaga_do_lote(v, hoje=hoje, dias=dias) for v in leitura.vagas.values()]
    lote = {"formato": "s16-1", "regra": VERSAO, "lido_em": hoje.isoformat(),
            "leituras": [{"fonte": "portal_solides", "situacao": leitura.situacao}],
            "vagas": sorted((v for v, _ in pares if v), key=lambda v: (v["identificador"], v["numero"]))}
    return lote, Counter(motivo for _, motivo in pares)


def relatorio(leitura: Leitura, lote: dict, passos: Counter, pedidos: int) -> str:
    """Só contagens: vai para o log público do Actions."""
    def conta(campo: str) -> str:
        return ", ".join(f"{k}: {n}" for k, n in sorted(Counter(v[campo] for v in lote["vagas"]).items())) or "nenhuma"
    linhas = [f"# S16, simulação de {lote['lido_em']}", "", f"- Leitura da Sólides: {leitura.situacao}{' (' + leitura.detalhe + ')' if leitura.detalhe else ''}, {pedidos} pedidos",
              f"- Vagas diferentes lidas: {len(leitura.vagas)}", *(f"- {k}: {n}" for k, n in passos.most_common()),
              f"- Empresas no lote: {len({v['identificador'] for v in lote['vagas']})}", f"- Por grupo: {conta('grupo')}", f"- Por nível: {conta('nivel')}",
              "", "| Termo | Páginas lidas | Vagas da busca inteira |", "|---|---|---|", *(f"| {t} | {p} | {n} |" for t, p, n in leitura.termos)]
    return "\n".join(linhas)


def main(argv: list[str] | None = None, *, hoje: date | None = None, **trocas) -> int:
    parser = argparse.ArgumentParser(prog="python -m motim_crawler.s16", description="S16: vagas abertas nas contas")
    sim = parser.add_subparsers(dest="comando", required=True).add_parser("simular", help="lê e conta; não grava em banco")
    sim.add_argument("--saida", help="pasta do lote.json, que tem nome de empresa: nunca no Actions")
    sim.add_argument("--config", default=str(CONFIG))
    try:
        args = parser.parse_args(argv)
    except SystemExit as exc:
        return 0 if exc.code == 0 else 2
    try:
        dados = tomllib.loads(Path(args.config).read_text(encoding="utf-8"))
        contato = _contato(_secao(dados, "user_agent", {"contato"})["contato"])
        c = _secao(dados, "coleta", {"intervalo_host_segundos", "timeout_segundos", "teto_pedidos", "teto_bytes"})
        s = _secao(dados, "solides", {"url", "dias", "por_pagina", "teto_paginas_por_termo", "termos"})
        servico = contato and Solides(_https(s["url"], "[solides] url"), contato=contato, por_pagina=s["por_pagina"], teto_paginas=s["teto_paginas_por_termo"],
                                      intervalo_host=c["intervalo_host_segundos"], timeout=c["timeout_segundos"],
                                      teto_pedidos=c["teto_pedidos"], teto_bytes=c["teto_bytes"], **trocas)
    except (OSError, ErroConfigS10, tomllib.TOMLDecodeError) as exc:
        print(f"erro: configuração do S16: {exc}", file=sys.stderr)
        return 2
    if not servico:
        print("erro: falta o contato do robô em [user_agent]: nenhum pedido sai", file=sys.stderr)
        return 7
    hoje = hoje or datetime.now(timezone.utc).astimezone(BRASILIA).date()
    leitura = servico.ler(s["termos"], hoje=hoje, dias=s["dias"])
    lote, passos = monta(leitura, hoje=hoje, dias=s["dias"])
    print(relatorio(leitura, lote, passos, servico.cliente.pedidos))
    if args.saida:
        pasta = Path(args.saida)
        pasta.mkdir(parents=True, exist_ok=True)
        (pasta / "lote.json").write_text(json.dumps(lote, ensure_ascii=False, indent=1), encoding="utf-8")
    return 0 if leitura.situacao == "lida" else 1


if __name__ == "__main__":
    raise SystemExit(main())
