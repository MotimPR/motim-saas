"""Guardas do geo-monitor.yml num repositório PÚBLICO (MOT-418, PR B).

Lidas na ESTRUTURA do workflow (PyYAML, só nos testes), e não por trecho de texto: a revisão da #91 mostrou que a
guarda por substring deixava passar 6 de 8 regressões perigosas (``pull_request_target``, ``permissions`` num job,
``${{ }}`` dentro de ``run:``, o ``if`` do gravar afrouxado, ``cat`` do JSONL antes de cifrar e ``toJSON(secrets)``).
O que elas provam:
- os gatilhos são só o disparo manual e o agendado, e a única permissão é ``contents: read``, no topo;
- o cron é entendido pelo cálculo da rodada agendada, e só a execução agendada passa a agenda, pelo env (MOT-445);
- nenhum ``run:`` expande ``${{ }}`` (injeção) e nenhum passo pega os segredos em bloco;
- as chaves das IAs e a do banco nunca ficam no mesmo job, e a privada do artefato só no gravar, preso à main;
- todo artefato que sobe é o .gpg, por 7 dias, e nenhum ``run:`` lê as pastas de texto claro;
- nenhum passo lista artefatos do repositório nem baixa de outra execução;
- o painel sai do banco, e só depois de a gravação da rodada dar certo;
- o resumo da execução e o log não levam leitura de cliente (presença, concorrentes).
"""

from __future__ import annotations

import re
from datetime import datetime, timezone
from pathlib import Path

import pytest
import yaml

from motim_crawler.geo import rodadas

WORKFLOW = Path(__file__).resolve().parents[1] / ".github" / "workflows" / "geo-monitor.yml"
CHAVES_IA = ("CLAUDE_API_KEY", "CHATGPT_API_KEY", "PERPLEXITY_API_KEY", "GEMINI_API_KEY")
PASTAS_EM_CLARO = ("saida_geo", "historico_geo", "paineis_geo")
# As únicas linhas de run: que podem citar as pastas de texto claro: os módulos do próprio projeto, que leem e
# escrevem nelas sem imprimir o conteúdo, e a criação da pasta dos painéis.
LINHAS_PERMITIDAS = ("python -m motim_crawler.", "argumentos=(--dados saida_geo ", "mkdir -p paineis_geo")
IF_DO_GRAVAR = ("${{ !cancelled() && github.ref == 'refs/heads/main' && (github.event.inputs.so_gravar == 'true' "
                "|| needs.rodar.outputs.respostas == 'success') }}")


def _texto() -> str:
    return WORKFLOW.read_text(encoding="utf-8")


def _sem_comentarios(texto: str) -> str:
    return "\n".join(l for l in texto.splitlines() if not l.lstrip().startswith("#"))


@pytest.fixture(scope="module")
def fluxo() -> dict:
    return yaml.safe_load(_texto())


@pytest.fixture(scope="module")
def jobs(fluxo) -> dict[str, dict]:
    assert {"rodar", "gravar"} <= set(fluxo["jobs"])
    return fluxo["jobs"]


def _passos(job: dict) -> list[dict]:
    return job.get("steps", [])


def _passo(job: dict, identificador: str) -> dict:
    return next(p for p in _passos(job) if p.get("id") == identificador)


def _linhas_de_run(run: str) -> list[str]:
    return [l.strip() for l in run.splitlines() if l.strip() and not l.strip().startswith("#")]


def _uma_linha(valor: str) -> str:
    return " ".join(valor.split())


def test_gatilhos_so_manual_e_agendado(fluxo):
    # O YAML 1.1 lê a chave "on" como True.
    gatilhos = fluxo.get("on", fluxo.get(True))
    assert set(gatilhos) == {"workflow_dispatch", "schedule"}


def test_o_cron_e_entendido_pelo_calculo_da_rodada_agendada(fluxo):
    # Um cron fora da forma "M H * * D" deixaria toda execução agendada vermelha (MOT-445): barrado aqui, na PR.
    gatilhos = fluxo.get("on", fluxo.get(True))
    agendas = [item["cron"] for item in gatilhos["schedule"]]
    assert agendas == ["17 15 * * 1-5"]
    for agenda in agendas:
        assert rodadas.rodada_agendada(datetime(2026, 12, 16, 15, 17, tzinfo=timezone.utc), agenda) == "2026-12-16"


def test_so_a_execucao_agendada_passa_a_agenda_e_ela_entra_pelo_env(jobs):
    passo = _passo(jobs["rodar"], "rodar")
    assert passo["env"]["EVENTO"] == "${{ github.event_name }}"
    assert passo["env"]["AGENDA"] == "${{ github.event.schedule }}"
    linhas = [l for l in _linhas_de_run(passo["run"]) if "AGENDA" in l or "--agenda" in l]
    assert linhas == ['if [ "$EVENTO" = "schedule" ]; then argumentos+=(--agenda "$AGENDA"); fi']


def test_so_contents_read_e_so_no_topo(fluxo, jobs):
    assert fluxo["permissions"] == {"contents": "read"}
    for nome, job in jobs.items():
        assert "permissions" not in job, nome


def test_nenhum_run_expande_expressao_e_ninguem_pega_os_segredos_em_bloco(jobs):
    for nome, job in jobs.items():
        for passo in _passos(job):
            assert "${{" not in passo.get("run", ""), (nome, passo.get("name"))
    texto = _sem_comentarios(_texto())
    for proibido in ("toJSON(secrets)", "secrets[", "toJson(secrets)", "tojson(secrets)"):
        assert proibido not in texto, proibido


def test_chaves_das_ias_e_do_banco_em_jobs_separados(jobs):
    def texto_do_job(job: dict) -> str:
        return yaml.safe_dump(job, allow_unicode=True)

    for nome, job in jobs.items():
        texto = texto_do_job(job)
        tem_ia = any(c in texto for c in CHAVES_IA)
        tem_banco = "SUPABASE_SECRET_KEY" in texto or "GEO_ARTEFATO_CHAVE_PRIVADA" in texto
        assert not (tem_ia and tem_banco), nome
    rodar, gravar = texto_do_job(jobs["rodar"]), texto_do_job(jobs["gravar"])
    assert all(c in rodar for c in CHAVES_IA)
    assert "SUPABASE_" not in rodar and "GEO_ARTEFATO_CHAVE_PRIVADA" not in rodar
    assert "SUPABASE_SECRET_KEY" in gravar and "GEO_ARTEFATO_CHAVE_PRIVADA" in gravar
    # A chave pública é variável, não segredo, e só o passo que cifra a usa.
    assert _passo(jobs["rodar"], "cifrar")["env"] == {
        "GEO_ARTEFATO_CHAVE_PUBLICA": "${{ vars.GEO_ARTEFATO_CHAVE_PUBLICA }}"}


def test_o_gravar_fica_preso_ao_environment_da_main(jobs):
    gravar = jobs["gravar"]
    assert gravar["environment"] == "geo-banco"
    # Comparado inteiro: um "|| github.event_name == 'workflow_dispatch'" a mais soltaria a chave do banco da main.
    assert _uma_linha(gravar["if"]) == IF_DO_GRAVAR
    assert gravar["needs"] == "rodar"


def test_todo_artefato_que_sobe_e_o_gpg_por_sete_dias(jobs):
    uploads = [(nome, p) for nome, job in jobs.items() for p in _passos(job)
               if str(p.get("uses", "")).startswith("actions/upload-artifact@")]
    assert len(uploads) == 1
    nome, passo = uploads[0]
    assert nome == "rodar" and passo["id"] == "guardar"
    assert passo["with"]["path"] == "cifrado/*.gpg"
    assert passo["with"]["retention-days"] == 7
    assert _uma_linha(passo["if"]) == "always() && steps.cifrar.outcome == 'success'"
    # O que cifra escreve no mesmo caminho que sobe, e o texto claro fica fora dele (saida_geo/).
    cifrar = _passo(jobs["rodar"], "cifrar")["run"]
    assert "--saida cifrado/geo-rodada.gpg" in cifrar and "--dados saida_geo" in cifrar


def test_nenhum_run_le_as_pastas_de_texto_claro(jobs):
    for nome, job in jobs.items():
        for passo in _passos(job):
            for linha in _linhas_de_run(passo.get("run", "")):
                if any(p in linha for p in PASTAS_EM_CLARO):
                    assert linha.startswith(LINHAS_PERMITIDAS), (nome, linha)


def test_nada_lista_artefatos_nem_baixa_de_outra_execucao(jobs):
    texto = _sem_comentarios(_texto())
    for proibido in ("actions: read", "/actions/artifacts", "motim_crawler.geo.historico ", "--so-da-main",
                     "geo-painel-"):
        assert proibido not in texto, proibido
    downloads = [p for job in jobs.values() for p in _passos(job)
                 if str(p.get("uses", "")).startswith("actions/download-artifact@")]
    assert len(downloads) == 1
    # O nome vem do job rodar (needs), com a tentativa em que ele guardou: nada de run-id nem de outro token.
    assert downloads[0]["with"] == {"name": "${{ needs.rodar.outputs.artefato }}", "path": "cifrado"}


def test_o_painel_sai_do_banco_e_so_depois_da_gravacao_dar_certo(jobs):
    gravar = jobs["gravar"]
    runs = [p.get("run", "") for p in _passos(gravar)]
    ordem = [next(i for i, r in enumerate(runs) if t in r)
             for t in ("motim_crawler.geo.artefato decifrar", "motim_crawler.geo.banco --dados",
                       "motim_crawler.geo.historico_banco --destino historico_geo",
                       "motim_crawler.geo painel --dados historico_geo")]
    assert ordem == sorted(ordem)
    assert _passo(gravar, "gravar")["run"].strip() == "python -m motim_crawler.geo.banco --dados saida_geo"
    # Gravação pela metade não vira painel (revisão da #91, achado 60): o histórico só é lido com a gravação verde,
    # ou no "so_gravar", que não grava respostas.
    assert _uma_linha(_passo(gravar, "historico")["if"]) == (
        "${{ !cancelled() && (steps.gravar.outcome == 'success' || github.event.inputs.so_gravar == 'true') }}")
    assert not any("painel" in p.get("run", "") for p in _passos(jobs["rodar"]))


def test_o_resumo_publico_nao_leva_leitura_de_cliente(jobs):
    texto = _sem_comentarios(_texto())
    assert "motim_crawler.geo resumo" not in texto and "geo resumo" not in texto
    for job in jobs.values():
        for passo in _passos(job):
            for linha in _linhas_de_run(passo.get("run", "")):
                if "GITHUB_STEP_SUMMARY" in linha:
                    assert "python" not in linha and "tee" not in linha and "cat" not in linha, linha
