"""Histórico de DEMONSTRAÇÃO do monitor de GEO, gerado por sorteio com semente fixa.

Usa o pool real da MOTIM (``config/geo/motim.toml``) e grava linhas no
formato real das rodadas, com textos e fontes inventados e marcados como
fictícios. Serve para ver o painel com dados e para os testes. Nada aqui é
resultado de IA.

    python tests/geo_demo.py <pasta fora do repositório>

Grava ``<pasta>/dados/rodadas/*.jsonl`` e ``<pasta>/pools/`` (cópia do pool,
do dicionário de tipos e um cadastro de links fictício), para gerar o painel com
``--dados <pasta>/dados --pools <pasta>/pools``.

O que a simulação tem: 40 dias úteis, quatro motores com taxas diferentes por
motor e por pergunta, uma troca de modelo do ChatGPT no meio da série (com a
configuração mudando junto), perguntas sem resposta (erro na coleta) e
recusas, um dia com rodada parcial, um dia útil sem rodada, uma rodada de teste
com sufixo e uma linha cortada (ilegível).
"""

from __future__ import annotations

import json
import math
import random
import shutil
import sys
from datetime import date, datetime, timedelta, timezone
from pathlib import Path

RAIZ = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(RAIZ / "src"))

from motim_crawler.geo.pool import carregar_pool  # noqa: E402

SEMENTE = 1512
ULTIMO_DIA = date(2026, 12, 11)
DIAS_UTEIS = 41  # um deles fica sem rodada: sobram 40
DIA_SEM_RODADA = 17
DIA_PARCIAL = 25
DIA_TROCA_MODELO = 20
MOTORES = {
    # motor: (modelo antes, modelo depois, base de presença em logito, chance de site nas fontes)
    "claude": ("claude-sonnet-5-5", None, -1.6, 0.10),
    "chatgpt": ("gpt-5.4-mini", "gpt-5.5-mini", -1.0, 0.18),
    "perplexity": ("perplexity/sonar", None, -0.3, 0.30),
    "gemini": ("gemini-3.5-flash-lite", None, -2.0, 0.08),
}
DOMINIOS_TERCEIROS = [
    ("pt.wikipedia.org", "Wikipédia"), ("reddit.com", "Reddit"), ("youtube.com", "YouTube"),
    ("linkedin.com", "LinkedIn"), ("g1.globo.com", "g1"), ("exame.com", "Exame"), ("reclameaqui.com.br", "Reclame Aqui"),
    ("gov.br", "gov.br"), ("meioemensagem.com.br", "Meio & Mensagem"), ("clutch.co", "Clutch"),
    ("portal-ficticio-a.example", "Portal fictício A"), ("blog-ficticio-b.example", "Blog fictício B"),
    ("lista-ficticia-c.example", "Lista fictícia C"), ("diretorio-ficticio-d.example", "Diretório fictício D"),
]
LINK_ANTIGO = "https://exame.com/demo-ficticio/agencias-de-pr-para-startups"
LINK_NOVO = "https://g1.globo.com/demo-ficticio/motim-lanca-estudo-ficticio"


def _dias() -> list[date]:
    dias, atual = [], ULTIMO_DIA
    while len(dias) < DIAS_UTEIS:
        if atual.weekday() < 5:
            dias.append(atual)
        atual -= timedelta(days=1)
    return sorted(dias)


def _logistica(valor: float) -> float:
    return 1 / (1 + math.exp(-valor))


def _texto(pergunta: str, marcas: list[str]) -> str:
    if not marcas:
        return (f"[DEMONSTRAÇÃO] Resposta fictícia para: {pergunta} Nenhuma agência é citada neste texto "
                "inventado.")
    return (f"[DEMONSTRAÇÃO] Resposta fictícia para: {pergunta} Neste texto inventado aparecem, nesta ordem: "
            + ", ".join(marcas) + ". Nada aqui foi escrito por uma IA.")


def gerar(pasta: Path) -> dict:
    pasta = Path(pasta).resolve()
    if pasta == RAIZ or RAIZ in pasta.parents:
        raise SystemExit("a pasta da demonstração não pode ficar dentro do repositório")
    pool = carregar_pool(RAIZ / "config" / "geo" / "motim.toml")
    sorteio = random.Random(SEMENTE)
    rodadas = pasta / "dados" / "rodadas"
    if rodadas.exists():
        shutil.rmtree(rodadas)
    rodadas.mkdir(parents=True)
    pools = pasta / "pools"
    (pools / "links").mkdir(parents=True, exist_ok=True)
    shutil.copyfile(RAIZ / "config" / "geo" / "motim.toml", pools / "motim.toml")
    shutil.copyfile(RAIZ / "config" / "geo" / "tipos_de_fonte.toml", pools / "tipos_de_fonte.toml")
    (pools / "painel").mkdir(exist_ok=True)
    shutil.copyfile(RAIZ / "config" / "geo" / "painel" / "motim.toml", pools / "painel" / "motim.toml")
    dias = _dias()
    serie = [d for i, d in enumerate(dias) if i != DIA_SEM_RODADA]
    (pools / "links" / "motim.toml").write_text(
        "# Cadastro FICTÍCIO da demonstração.\n\n"
        f'[[links]]\nurl = "{LINK_ANTIGO}"\nveiculo = "Exame (fictício)"\ntipo = "materia"\n'
        f'publicado = {(serie[0] - timedelta(days=30)).isoformat()}\ntitulo = "[DEMO] Matéria fictícia antiga"\n\n'
        f'[[links]]\nurl = "{LINK_NOVO}"\nveiculo = "g1 (fictício)"\ntipo = "release"\n'
        f'publicado = {serie[15].isoformat()}\ntitulo = "[DEMO] Release fictício novo"\n', encoding="utf-8")

    prompts = pool.ativos()
    efeito = {p.id: sorteio.gauss(0, 1.2) for p in prompts}
    for pid in ("motim-13", "motim-14", "motim-15"):  # perguntas com o nome da marca
        efeito[pid] = 4.0
    peso_concorrente = {c.nome: sorteio.uniform(0.08, 0.45) for c in pool.concorrentes}
    nomes_texto = {c.nome: (c.apelidos or c.apelidos_exatos)[0] for c in pool.concorrentes}
    resumo = {"linhas": 0, "dias": [d.isoformat() for d in serie]}

    for i, dia in enumerate(serie):
        rodada = dia.isoformat()
        linhas = []
        for motor, (modelo_a, modelo_b, base, chance_site) in MOTORES.items():
            trocou = modelo_b is not None and i >= DIA_TROCA_MODELO
            modelo = modelo_b if trocou else modelo_a
            for j, prompt in enumerate(prompts):
                if i == DIA_PARCIAL and motor == "chatgpt" and j >= 10:
                    continue  # rodada parcial: o motor parou no meio
                if sorteio.random() < 0.02:
                    continue  # erro na coleta: a pergunta fica sem linha
                tendencia = 0.03 * i if motor == "perplexity" else 0.0
                salto = 0.8 if trocou else 0.0
                p_marca = _logistica(base + efeito[prompt.id] + tendencia + salto)
                recusada = sorteio.random() < 0.012
                mencionada = not recusada and sorteio.random() < p_marca
                marcas = [nomes_texto[c] for c, peso in peso_concorrente.items()
                          if not recusada and sorteio.random() < peso]
                if mencionada:
                    marcas.insert(sorteio.randrange(len(marcas) + 1), "MOTIM")
                fontes = []
                if not recusada:
                    for dominio, titulo in sorteio.sample(DOMINIOS_TERCEIROS, sorteio.randint(2, 6)):
                        numero = sorteio.randrange(40)
                        fontes.append((f"https://{dominio}/demo-ficticio/pagina-{numero:02d}",
                                       f"[DEMO] {titulo}, página fictícia {numero:02d}", dominio,
                                       sorteio.random() < 0.5))
                    if sorteio.random() < chance_site + (0.25 if mencionada else 0):
                        fontes.append((f"https://motim.cc/demo-ficticio/{prompt.id}", "[DEMO] Página fictícia da MOTIM",
                                       "motim.cc", sorteio.random() < 0.6))
                    for concorrente, dominio in (("Dialetto", "dialetto.com.br"), ("FSB", "fsb.com.br")):
                        if sorteio.random() < 0.12:
                            fontes.append((f"https://{dominio}/demo-ficticio/", f"[DEMO] {concorrente} fictício",
                                           dominio, sorteio.random() < 0.5))
                    if sorteio.random() < 0.05:
                        fontes.append((LINK_ANTIGO, "[DEMO] Matéria fictícia antiga", "exame.com", sorteio.random() < 0.7))
                    if i >= 22 and sorteio.random() < 0.12 + (0.2 if mencionada else 0):
                        fontes.append((LINK_NOVO, "[DEMO] Release fictício novo", "g1.globo.com", True))
                    if motor == "claude" and sorteio.random() < 0.3:
                        fontes = []  # o Claude às vezes responde sem nenhuma fonte
                gravadas = []
                for url, titulo, dominio, citada in fontes:
                    if motor == "gemini":
                        codigo = "".join(sorteio.choice("ABCDEFGHJKLMNPQRSTUVWXYZ0123456789") for _ in range(24))
                        gravadas.append({"url": f"https://vertexaisearch.cloud.google.com/grounding-api-redirect/{codigo}",
                                         "titulo": dominio, "dominio": dominio, "citada": citada})
                    else:
                        gravadas.append({"url": url, "titulo": titulo, "dominio": dominio, "citada": citada})
                tokens_entrada, tokens_saida = sorteio.randint(3000, 9000), sorteio.randint(200, 900)
                consultas = [] if recusada else [f"consulta fictícia {prompt.id} {k}" for k in range(1, sorteio.randint(1, 3) + 1)]
                coletado = datetime(dia.year, dia.month, dia.day, 12, j % 60, tzinfo=timezone.utc)
                linhas.append({
                    "v": 1, "rodada": rodada, "marca": "motim", "prompt_id": prompt.id, "motor": motor,
                    "coletado_em": coletado.strftime("%Y-%m-%dT%H:%M:%SZ"), "origem": "api",
                    "modelo_pedido": modelo, "modelo": modelo,
                    "prompt": {"texto": prompt.texto, "funcao": prompt.funcao, "tipo": prompt.tipo,
                               "territorio": prompt.territorio, "grupo": prompt.grupo},
                    "desfecho": "recusada" if recusada else "recebida",
                    "detalhe": "recusa fictícia" if recusada else "",
                    "texto": "" if recusada else _texto(prompt.texto, marcas),
                    "fontes": gravadas, "consultas": consultas, "buscas": len(consultas),
                    "tokens_entrada": tokens_entrada, "tokens_saida": tokens_saida,
                    "custo_usd": round(tokens_entrada * 1e-6 + tokens_saida * 4e-6 + 0.01, 6),
                    "custo_origem": "estimado",
                    "config_versao": "demo-cfg-b" if i >= DIA_TROCA_MODELO else "demo-cfg-a",
                    "pool_versao": pool.versao, "tentativas": 1, "duracao_ms": sorteio.randint(2000, 20000),
                    "cru": {"demo": True}})
        with (rodadas / f"{rodada}.jsonl").open("w", encoding="utf-8", newline="\n") as arquivo:
            for linha in linhas:
                arquivo.write(json.dumps(linha, ensure_ascii=False, separators=(",", ":")) + "\n")
            if i == 30:
                arquivo.write('{"v":1,"rodada":"cortada')  # processo morto no meio da gravação
        resumo["linhas"] += len(linhas)
    # Rodada de teste com sufixo, uma pergunta só, fora da série.
    teste = dict(json.loads((rodadas / f"{serie[-1].isoformat()}.jsonl").read_text(encoding="utf-8").splitlines()[0]))
    teste["rodada"] = f"{serie[-1].isoformat()}-b"
    (rodadas / f"{teste['rodada']}.jsonl").write_text(json.dumps(teste, ensure_ascii=False) + "\n", encoding="utf-8")
    return resumo


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("uso: python tests/geo_demo.py <pasta fora do repositório>")
    saida = gerar(Path(sys.argv[1]))
    print(f"demonstração gravada: {len(saida['dias'])} rodadas da série, {saida['linhas']} linhas")
