"""O agendador externo do Monitor de GEO (MOT-456).

O agendador do GitHub atrasa (8 de 15 execuções agendadas do S10 passaram de 12 h) e às vezes não sai (18/12/2026). Um
Worker da Cloudflare (pasta ``agendador/``) dispara o ``geo-monitor.yml`` na hora marcada, com a entrada ``agendada``;
o ``schedule`` do GitHub fica como reserva (decisões do Felipe de 21/12/2026). O que estes testes provam:
- o cron do Worker é o mesmo do ``schedule`` e do ``AGENDA_DO_ARQUIVO`` do passo "dia";
- o Worker não tem endereço público (sem ``workers_dev`` nem ``fetch``), e o token só entra como segredo, pelo nome;
- os testes do Worker (node, sem rede) passam;
- nenhuma rodada em dobro: o disparo externo na hora marcada e o ``schedule`` de reserva que sai horas depois caem no
  mesmo dia, e com o dia já no banco a CLI de verdade sai com o 3 sem chamar nenhuma IA (MOT-452).
"""

from __future__ import annotations

import re
import shutil
import subprocess
import tomllib
from datetime import datetime, timedelta, timezone
from pathlib import Path

import pytest
import yaml
from test_geo_rodada_do_dia_ja_coletada import rodar  # noqa: F401  (fixture: a CLI de verdade, sem rede)

from motim_crawler.geo import rodadas
from motim_crawler.geo.__main__ import SAIDA_JA_COLETADA, SAIDA_OK

RAIZ = Path(__file__).resolve().parents[1]
AGENDADOR = RAIZ / "agendador"
WORKFLOW = RAIZ / ".github" / "workflows" / "geo-monitor.yml"
UTC = timezone.utc


@pytest.fixture(scope="module")
def wrangler() -> dict:
    return tomllib.loads((AGENDADOR / "wrangler.toml").read_text(encoding="utf-8"))


@pytest.fixture(scope="module")
def agenda_do_workflow() -> str:
    fluxo = yaml.safe_load(WORKFLOW.read_text(encoding="utf-8"))
    (agenda,) = [item["cron"] for item in fluxo[True]["schedule"]]
    (dia,) = [p for p in fluxo["jobs"]["rodar"]["steps"] if p.get("id") == "dia"]
    assert dia["env"]["AGENDA_DO_ARQUIVO"] == agenda
    return agenda


def test_o_cron_do_worker_e_o_do_workflow(wrangler, agenda_do_workflow):
    assert wrangler["triggers"]["crons"] == [agenda_do_workflow]


def test_o_worker_nao_tem_endereco_publico(wrangler):
    assert wrangler["workers_dev"] is False and wrangler["preview_urls"] is False
    assert "routes" not in wrangler and "route" not in wrangler
    codigo = (AGENDADOR / "src" / "index.js").read_text(encoding="utf-8")
    assert not re.search(r"\bfetch\s*\(\s*(request|req)\b|async\s+fetch\s*\(", codigo)


def test_o_token_so_pelo_nome(wrangler):
    # Nenhum valor de segredo no repositório público: o toml não tem [vars], e o código lê o token só pelo nome.
    assert "vars" not in wrangler
    codigo = (AGENDADOR / "src" / "index.js").read_text(encoding="utf-8")
    assert re.findall(r"env\.([A-Z_]+)", codigo) == ["GITHUB_TOKEN_DISPARO"]
    for arquivo in AGENDADOR.rglob("*"):
        if arquivo.is_file():
            assert not re.search(r"gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}",
                                 arquivo.read_text(encoding="utf-8")), arquivo


def test_os_testes_do_worker_passam():
    node = shutil.which("node")
    if node is None:
        pytest.skip("sem node")
    # O reporter fica fixo: sem ele, com a saída capturada, o node 22 (runner Windows) imprime em tap e o 24, em spec.
    feito = subprocess.run([node, "--test", "--test-reporter=tap", "test/disparo.test.mjs"], cwd=AGENDADOR,
                           capture_output=True, text=True, encoding="utf-8", timeout=120)
    saida = feito.stdout + feito.stderr
    assert feito.returncode == 0, saida
    totais = dict(re.findall(r"^# (tests|pass|fail) (\d+)$", feito.stdout, re.MULTILINE))
    assert totais.keys() == {"tests", "pass", "fail"}, saida
    # Todos passam, nenhum pulado. Num arquivo sem teste, o node conta o próprio arquivo como um teste que passou.
    assert totais["pass"] == totais["tests"] != "0" and totais["fail"] == "0", saida
    assert not re.search(r"^ok \d+ - .*disparo\.test\.mjs$", feito.stdout, re.MULTILINE), saida


@pytest.mark.parametrize("atraso_da_reserva", [timedelta(minutes=5), timedelta(hours=4, minutes=30),
                                               timedelta(hours=21, minutes=36)])
def test_a_reserva_do_github_cai_no_mesmo_dia_e_nao_coleta_de_novo(rodar, agenda_do_workflow, tmp_path,  # noqa: F811
                                                                    atraso_da_reserva):
    # 21/12/2026: o Worker dispara na hora marcada e a execução começa um minuto depois; o schedule do GitHub sai
    # atrasado (o maior atraso medido no S10 foi de 21,6 h). Os dois dão a mesma rodada.
    marcada = datetime(2026, 12, 21, 15, 17, tzinfo=UTC)
    externo = rodadas.rodada_agendada(marcada + timedelta(minutes=1), agenda_do_workflow)
    reserva = rodadas.rodada_agendada(marcada + atraso_da_reserva, agenda_do_workflow)
    assert externo == reserva == "2026-12-21"
    # O passo "dia" da reserva roda a CLI sem --apply, com o dia que o disparo externo já gravou: sai 3, sem IA.
    codigo, saida, erro, transporte = rodar(marcada + atraso_da_reserva, "--agenda", agenda_do_workflow,
                                            "--ja-coletadas", "1:2026-12-21 2:2026-12-21", apply=False)
    assert (codigo, erro, transporte.chamadas) == (SAIDA_JA_COLETADA, "", [])
    assert "2026-12-21 já tem resposta no banco" in saida
    assert not (tmp_path / "dados").exists()


def test_o_disparo_externo_coleta_quando_o_dia_ainda_nao_tem_rodada(rodar, agenda_do_workflow):  # noqa: F811
    # O contrário do teste acima: sem o dia no banco (só o de ontem), a simulação do passo "dia" diz que coleta.
    agora = datetime(2026, 12, 21, 15, 18, tzinfo=UTC)
    codigo, _, erro, transporte = rodar(agora, "--agenda", agenda_do_workflow,
                                        "--ja-coletadas", "1:2026-12-20 2:2026-12-20", apply=False)
    assert (codigo, erro, transporte.chamadas) == (SAIDA_OK, "", [])


@pytest.mark.parametrize("caminho", ["agendador/.dev.vars", "agendador/.dev.vars.production", ".dev.vars",
                                     "agendador/.wrangler/tmp/x.js", ".wrangler/state/x"])
def test_os_segredos_locais_do_wrangler_ficam_fora_do_git(caminho):
    # Achado 2 da revisão da #158: o .dev.vars do wrangler dev guarda segredos em texto claro, e o repositório é público.
    git = shutil.which("git")
    if git is None or not (RAIZ / ".git").exists():
        pytest.skip("sem git")
    feito = subprocess.run([git, "check-ignore", "-q", "--no-index", caminho], cwd=RAIZ, capture_output=True,
                           timeout=60)
    assert feito.returncode == 0, caminho


def test_o_cabecalho_diz_o_alcance_do_token():
    # Achado 3: o risco aceito fica escrito ao lado do Worker.
    texto = (AGENDADOR / "wrangler.toml").read_text(encoding="utf-8")
    for trecho in ("qualquer workflow", "Re-run all jobs", "apagar execuções", "validade curta", "teto de gasto"):
        assert trecho in " ".join(l.lstrip("# ").strip() for l in texto.splitlines()), trecho
