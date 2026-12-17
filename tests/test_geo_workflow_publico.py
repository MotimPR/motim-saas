"""Guardas do geo-monitor.yml num repositório PÚBLICO (MOT-418, PR B).

Lidas no texto do workflow (o projeto não instala parser de YAML): cada job é o trecho entre o nome dele e o
próximo job, e cada passo é o trecho entre dois ``- `` do mesmo nível. O que elas provam:
- as chaves das IAs e a do banco nunca ficam no mesmo job, e a privada do artefato só no gravar;
- todo artefato que sobe é o .gpg, por 1 dia;
- nenhum passo lista artefatos do repositório nem baixa de outra execução;
- o resumo da execução e o log não levam leitura de cliente (presença, concorrentes).
"""

from __future__ import annotations

import re
from pathlib import Path

import pytest

WORKFLOW = Path(__file__).resolve().parents[1] / ".github" / "workflows" / "geo-monitor.yml"
CHAVES_IA = ("CLAUDE_API_KEY", "CHATGPT_API_KEY", "PERPLEXITY_API_KEY", "GEMINI_API_KEY")


def _texto() -> str:
    return WORKFLOW.read_text(encoding="utf-8")


def _sem_comentarios(texto: str) -> str:
    return "\n".join(l for l in texto.splitlines() if not l.lstrip().startswith("#"))


def _jobs(texto: str) -> dict[str, str]:
    corpo = texto.split("\njobs:\n", 1)[1]
    partes = re.split(r"^  ([a-z_]+):\n", corpo, flags=re.M)
    return {partes[i]: partes[i + 1] for i in range(1, len(partes), 2)}


def _passos(job: str) -> list[str]:
    return ["- " + p for p in re.split(r"^      - ", job, flags=re.M)[1:]]


@pytest.fixture(scope="module")
def jobs() -> dict[str, str]:
    encontrados = _jobs(_sem_comentarios(_texto()))
    assert {"rodar", "gravar"} <= set(encontrados)
    return encontrados


def test_chaves_das_ias_e_do_banco_em_jobs_separados(jobs):
    for nome, job in jobs.items():
        tem_ia = any(c in job for c in CHAVES_IA)
        tem_banco = "SUPABASE_SECRET_KEY" in job or "GEO_ARTEFATO_CHAVE_PRIVADA" in job
        assert not (tem_ia and tem_banco), nome
    assert all(c in jobs["rodar"] for c in CHAVES_IA)
    assert "SUPABASE_" not in jobs["rodar"] and "GEO_ARTEFATO_CHAVE_PRIVADA" not in jobs["rodar"]
    assert "SUPABASE_SECRET_KEY" in jobs["gravar"] and "GEO_ARTEFATO_CHAVE_PRIVADA" in jobs["gravar"]
    # A chave pública é variável, não segredo, e só o rodar a usa.
    assert "${{ vars.GEO_ARTEFATO_CHAVE_PUBLICA }}" in jobs["rodar"]


def test_o_gravar_fica_preso_ao_environment_da_main(jobs):
    assert re.search(r"^    environment: geo-banco$", jobs["gravar"], flags=re.M)
    assert "github.ref == 'refs/heads/main'" in jobs["gravar"].split("steps:")[0]


def test_todo_artefato_que_sobe_e_o_gpg_por_um_dia(jobs):
    uploads = [p for job in jobs.values() for p in _passos(job) if "actions/upload-artifact@" in p]
    assert len(uploads) == 1
    passo = uploads[0]
    caminhos = re.findall(r"^\s+path:\s*(.+)$", passo, flags=re.M)
    assert caminhos == ["cifrado/*.gpg"]
    assert re.search(r"^\s+retention-days: 1$", passo, flags=re.M)
    assert "steps.cifrar.outcome == 'success'" in passo
    # O que cifra escreve no mesmo caminho que sobe, e o texto claro fica fora dele (saida_geo/).
    cifrar = next(p for p in _passos(jobs["rodar"]) if "id: cifrar" in p)
    assert "--saida cifrado/geo-rodada.gpg" in cifrar and "--dados saida_geo" in cifrar


def test_nada_lista_artefatos_nem_baixa_de_outra_execucao():
    texto = _sem_comentarios(_texto())
    for proibido in ("actions: read", "/actions/artifacts", "run-id:", "github-token:", "motim_crawler.geo.historico ",
                     "--so-da-main", "geo-painel-"):
        assert proibido not in texto, proibido
    downloads = re.findall(r"actions/download-artifact@[^\n]*\n((?:\s{8,}.*\n)+)", texto)
    assert len(downloads) == 1
    # O nome vem do job rodar (needs), com a tentativa em que ele guardou: não do run_attempt do próprio gravar.
    assert "name: ${{ needs.rodar.outputs.artefato }}" in downloads[0]
    assert re.search(r"^permissions:\n(?:  #.*\n)*  contents: read\n\n", _texto(), flags=re.M)


def test_o_painel_sai_do_historico_do_banco(jobs):
    gravar = jobs["gravar"]
    assert "python -m motim_crawler.geo.historico_banco --destino historico_geo" in gravar
    assert '--dados historico_geo --marca "$slug" --json' in gravar
    # A ordem: decifrar, gravar a rodada, ler o histórico (já com ela), montar o painel.
    ordem = [gravar.index(t) for t in ("motim_crawler.geo.artefato decifrar", "motim_crawler.geo.banco --dados",
                                       "motim_crawler.geo.historico_banco", "motim_crawler.geo painel")]
    assert ordem == sorted(ordem)
    assert "painel" not in jobs["rodar"]


def test_o_resumo_publico_nao_leva_leitura_de_cliente():
    texto = _sem_comentarios(_texto())
    assert "motim_crawler.geo resumo" not in texto and "geo resumo" not in texto
    for linha in texto.splitlines():
        if "GITHUB_STEP_SUMMARY" in linha:
            assert "python" not in linha and "tee" not in linha, linha
