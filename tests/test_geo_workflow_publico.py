"""Guardas do geo-monitor.yml num repositório PÚBLICO (MOT-418, PR B).

Lidas na ESTRUTURA do workflow (PyYAML, só nos testes), e não por trecho de texto: a revisão da #91 mostrou que a
guarda por substring deixava passar 6 de 8 regressões perigosas (``pull_request_target``, ``permissions`` num job,
``${{ }}`` dentro de ``run:``, o ``if`` do gravar afrouxado, ``cat`` do JSONL antes de cifrar e ``toJSON(secrets)``).
O que elas provam:
- os gatilhos são só o disparo manual e o agendado, e a única permissão é ``contents: read``, no topo;
- o cron é entendido pelo cálculo da rodada agendada, e só a execução agendada passa a agenda, pelo env (MOT-445);
- nenhum ``run:`` expande ``${{ }}`` (injeção) e nenhum passo pega os segredos em bloco;
- as chaves das IAs e a do banco nunca ficam no mesmo job, lidas pelo nome sem diferença de caixa (MOT-454, achado 60
  da revisão da #106); as 4 chaves das IAs só no passo ``rodar``, o único que chama ``geo rodada`` (MOT-454, achado
  40); e a privada do artefato só no gravar, preso à main;
- o YAML é lido sem chave repetida (o PyYAML ficaria com a última: um ``if:`` a mais trocaria o que a guarda lê) e só
  com texto, número e booleano (um ``!!binary`` escaparia de toda guarda que lê texto) (MOT-454);
- todo artefato que sobe é o .gpg, por 7 dias, e nenhum ``run:`` lê as pastas de texto claro;
- nenhum passo lista artefatos do repositório nem baixa de outra execução;
- por lista fechada (MOT-442, achado 55 da revisão da #91, que achou 11 de 13 regressões novas passando): as actions
  são só as 4 conhecidas, cada uma com SHA; ``${{ }}`` só em ``if``, ``env``, ``outputs``, ``with.name`` e
  ``environment``; as chaves de cada nível são só as conhecidas (nada de ``continue-on-error``, ``shell``,
  ``container``); as linhas de ``run:`` que citam o texto claro são comparadas inteiras; os segredos são lidos só por
  nome, sem diferença de caixa, e os do banco só no ``gravar``, preso ao environment;
- o ``github.token`` só pelo nome, no passo que lê o topo da main, e nenhum contexto inteiro (``toJSON``) (MOT-454);
- o painel sai do banco, e só depois de a gravação da rodada dar certo;
- o resumo da execução e o log não levam leitura de cliente (presença, concorrentes);
- o classificador (MOT-437) roda no mesmo passo pago, só com o interruptor ``GEO_CLASSIFICAR`` em "true", e a falha
  dele deixa a execução vermelha sem impedir as respostas de subirem; os rótulos vão ao banco depois das respostas, só
  com a gravação delas verde (o bash do passo roda de verdade, com um ``python`` falso).
"""

from __future__ import annotations

import os
import re
import shutil
import subprocess
from datetime import datetime, timezone
from pathlib import Path

import pytest
import yaml

from motim_crawler.geo import rodadas

WORKFLOW = Path(__file__).resolve().parents[1] / ".github" / "workflows" / "geo-monitor.yml"
CHAVES_IA = ("CLAUDE_API_KEY", "CHATGPT_API_KEY", "PERPLEXITY_API_KEY", "GEMINI_API_KEY")
PASTAS_EM_CLARO = ("saida_geo", "historico_geo", "paineis_geo")
# O que faz uma linha de run: ser conferida contra a lista fechada abaixo: uma pasta de texto claro, o nome das rodadas
# ou dos arquivos delas, o sufixo das pastas, o caminho cifrado e qualquer glob (``*`` que não seja o ``print(*`` do
# Python). Um "cat */rodadas/*.jsonl" ou um "; cat saida_geo/..." no fim de uma linha permitida não passa.
_CITA_TEXTO_CLARO = re.compile(r"saida_geo|historico_geo|paineis_geo|rodadas|\.jsonl|_geo\b|cifrado|(?<!\()\*",
                               re.IGNORECASE)
# As únicas linhas de run: que podem citar as pastas de texto claro, comparadas INTEIRAS (MOT-442, achado 55): os
# módulos do próprio projeto, que leem e escrevem nelas sem imprimir o conteúdo, a montagem dos argumentos e a criação
# da pasta dos painéis. Linha nova que cite essas pastas entra aqui, numa PR revisada.
LINHAS_PERMITIDAS = frozenset({
    "argumentos=(--dados saida_geo --apply)",
    "python -m motim_crawler.geo.artefato cifrar --dados saida_geo --saida cifrado/geo-rodada.gpg",
    "python -m motim_crawler.geo.artefato decifrar --arquivo cifrado/geo-rodada.gpg --destino saida_geo",
    "python -m motim_crawler.geo.banco --dados saida_geo",
    # O classificador (MOT-437): chama os juízes no passo pago e grava os rótulos no gravar.
    "python -m motim_crawler.geo.classificar_rodada classificar --dados saida_geo --apply",
    "python -m motim_crawler.geo.classificar_rodada gravar --dados saida_geo",
    'python -m motim_crawler.geo.historico_banco --destino historico_geo "${argumentos[@]}"',
    "mkdir -p paineis_geo",
    'python -m motim_crawler.geo painel --dados historico_geo --marca "$slug" --json "paineis_geo/$slug.json" \\',
    "python -m motim_crawler.geo.banco --paineis paineis_geo",
    # O formato da lista do conferir (MOT-452): o "*" é de regex, não glob; nenhuma pasta de texto claro.
    "formato='^([a-z0-9-]+:[0-9]{4}-[0-9]{2}-[0-9]{2}( |$))*$'",
})
# A lista fechada das actions (MOT-442, achado 55): cada uma pinada pelo SHA do commit da tag do comentário. Uma action
# nova (cache, pages, github-script) ou uma tag no lugar do SHA não passa.
USES_PERMITIDOS = frozenset({
    "actions/checkout@11d5960a326750d5838078e36cf38b85af677262",  # v4.4.0
    "actions/setup-python@a26af69be951a213d495a4c3e4e4022e16d87065",  # v5.6.0
    "actions/upload-artifact@ea165f8d65b6e75b540449e92b4886f43607fa02",  # v4.6.2
    "actions/download-artifact@d3f86a106a0bac45b974a628896c90dbdf5c8093",  # v4.3.0
})
# As chaves que o workflow pode ter, em cada nível. Fora delas: continue-on-error, shell, working-directory, container,
# services, uses de job (workflow reutilizável), strategy, defaults e o que vier.
CHAVES_DO_TOPO = frozenset({"name", "on", True, "permissions", "concurrency", "jobs"})
CHAVES_DE_JOB = frozenset({"if", "needs", "environment", "runs-on", "timeout-minutes", "outputs", "env", "steps"})
CHAVES_DE_PASSO = frozenset({"name", "id", "if", "uses", "with", "env", "run"})
# Segredos que só os jobs presos à main pelo environment podem ler: o gravar, os dois; o conferir (MOT-452), que só lê
# o banco, só a chave do banco, nunca a privada do artefato.
SEGREDOS_DO_BANCO = ("SUPABASE_SECRET_KEY", "GEO_ARTEFATO_CHAVE_PRIVADA")
SEGREDOS_DO_BANCO_POR_JOB = {"gravar": set(SEGREDOS_DO_BANCO), "conferir": {"SUPABASE_SECRET_KEY"}}
IF_DO_CONFERIR = "${{ github.ref == 'refs/heads/main' && github.event.inputs.so_gravar != 'true' }}"
IF_DO_RODAR = "${{ !cancelled() && github.event.inputs.so_gravar != 'true' }}"
IF_DO_GRAVAR = ("${{ !cancelled() && github.ref == 'refs/heads/main' && (github.event.inputs.so_gravar == 'true' "
                "|| needs.rodar.outputs.respostas == 'success') }}")


def _texto() -> str:
    return WORKFLOW.read_text(encoding="utf-8")


def _sem_comentarios(texto: str) -> str:
    return "\n".join(l for l in texto.splitlines() if not l.lstrip().startswith("#"))


class _SemRepeticao(yaml.SafeLoader):
    """O ``SafeLoader`` que recusa chave repetida num mapa (MOT-454): o PyYAML fica com a última, e um ``if:`` a mais
    no gravar, antes do de verdade, passaria pela guarda que lê só o último."""


def _mapa_sem_repeticao(carregador: yaml.SafeLoader, no: yaml.MappingNode, deep: bool = False) -> dict:
    chaves = [carregador.construct_object(chave, deep=True) for chave, _ in no.value]
    repetidas = sorted({str(c) for c in chaves if chaves.count(c) > 1})
    if repetidas:
        raise yaml.constructor.ConstructorError(None, None, f"chave repetida: {repetidas}", no.start_mark)
    return carregador.construct_mapping(no, deep=deep)


_SemRepeticao.add_constructor(yaml.resolver.BaseResolver.DEFAULT_MAPPING_TAG, _mapa_sem_repeticao)


def _ler(texto: str) -> object:
    return yaml.load(texto, Loader=_SemRepeticao)  # noqa: S506 (é um SafeLoader)


@pytest.fixture(scope="module")
def fluxo() -> dict:
    return _ler(_texto())


@pytest.mark.parametrize("texto", ["a: 1\na: 2\n", "j:\n  if: x\n  run: y\n  if: z\n", "on: 1\ntrue: 2\n"])
def test_chave_repetida_no_yaml_e_recusada(texto):
    with pytest.raises(yaml.constructor.ConstructorError, match="chave repetida"):
        _ler(texto)


def test_o_yaml_so_tem_texto_numero_e_booleano(fluxo):
    # Um "X: !!binary <base64 de ${{ toJSON(secrets) }}>" vira bytes, e toda guarda que lê texto passa por ele.
    for caminho, valor in _folhas(fluxo):
        assert type(valor) in (str, int, bool), (caminho, type(valor))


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


def test_nenhum_run_expande_expressao_e_ninguem_pega_os_segredos_em_bloco(fluxo, jobs):
    for nome, job in jobs.items():
        for passo in _passos(job):
            assert "${{" not in passo.get("run", ""), (nome, passo.get("name"))
    texto = _sem_comentarios(_texto()) + "\n" + _texto_lido(fluxo)
    for proibido in ("toJSON(secrets)", "secrets[", "toJson(secrets)", "tojson(secrets)"):
        assert proibido not in texto, proibido


def test_chaves_das_ias_e_do_banco_em_jobs_separados(jobs):
    def texto_do_job(job: dict) -> str:
        return yaml.safe_dump(job, allow_unicode=True)

    for nome, job in jobs.items():
        # Pelo nome lido, sem diferença de caixa (MOT-454, achado 60): o GitHub lê ${{ secrets.claude_api_key }} como a
        # CLAUDE_API_KEY, e a comparação por trecho de texto deixava ela passar no job do banco.
        lidos = _segredos_citados(texto_do_job(job))
        assert not (lidos & set(CHAVES_IA) and lidos & set(SEGREDOS_DO_BANCO)), (nome, sorted(lidos))
    rodar, gravar = texto_do_job(jobs["rodar"]), texto_do_job(jobs["gravar"])
    assert all(c in rodar for c in CHAVES_IA)
    assert "SUPABASE_" not in rodar and "GEO_ARTEFATO_CHAVE_PRIVADA" not in rodar
    assert "SUPABASE_SECRET_KEY" in gravar and "GEO_ARTEFATO_CHAVE_PRIVADA" in gravar
    # A chave pública é variável, não segredo: só o passo que confere a chave e o que cifra a usam.
    publica = {"GEO_ARTEFATO_CHAVE_PUBLICA": "${{ vars.GEO_ARTEFATO_CHAVE_PUBLICA }}"}
    assert _passo(jobs["rodar"], "cifrar")["env"] == publica
    assert _passo(jobs["rodar"], "chave")["env"] == publica


def test_as_chaves_das_ias_so_no_passo_que_roda_o_pool(jobs):
    # MOT-454, achado 40: um passo pago novo, com outro id, antes da chave ou depois dela com "if: always()", escapava
    # da guarda de ordem. Com as 4 chaves só no passo "rodar", que vem depois da chave e sem "if", nenhum outro paga.
    for nome, job in jobs.items():
        for passo in _passos(job):
            lidos = _segredos_citados(yaml.safe_dump(passo, allow_unicode=True)) & set(CHAVES_IA)
            if (nome, passo.get("id")) == ("rodar", "rodar"):
                assert lidos == set(CHAVES_IA)
            else:
                assert not lidos, (nome, passo.get("name"), sorted(lidos))
            # E só ele roda o pool.
            if re.search(r"motim_crawler\.geo\s+rodada", passo.get("run", "")):
                assert (nome, passo.get("id")) == ("rodar", "rodar"), (nome, passo.get("name"))


def test_a_chave_que_cifra_e_conferida_antes_das_ias(jobs):
    # Revisão da #106, achado 40: com a chave trocada, a execução para antes da rodada paga, e não só no Cifrar.
    passos = _passos(jobs["rodar"])
    ids = [p.get("id") for p in passos]
    assert ids.index("chave") < ids.index("rodar")
    chave = _passo(jobs["rodar"], "chave")
    assert chave["run"].strip() == "python -m motim_crawler.geo.artefato conferir-chave" and "if" not in chave
    # Sem "if" no passo das IAs: o padrão é success(), e a chave vermelha pula a rodada.
    assert "if" not in _passo(jobs["rodar"], "rodar")


def test_o_gravar_fica_preso_ao_environment_da_main(jobs):
    gravar = jobs["gravar"]
    assert gravar["environment"] == "geo-banco"
    # Comparado inteiro: um "|| github.event_name == 'workflow_dispatch'" a mais soltaria a chave do banco da main.
    assert _uma_linha(gravar["if"]) == IF_DO_GRAVAR
    assert gravar["needs"] == "rodar"


def test_o_conferir_so_le_o_banco_e_fica_preso_ao_environment_da_main(jobs):
    # MOT-452: a chave do banco fica fora do rodar, que chama as IAs; o conferir só lê e devolve a lista.
    conferir = jobs["conferir"]
    assert conferir["environment"] == "geo-banco"
    # Comparado inteiro: um "|| github.event_name == 'workflow_dispatch'" a mais soltaria a chave do banco da main.
    assert _uma_linha(conferir["if"]) == IF_DO_CONFERIR
    assert "needs" not in conferir
    assert conferir["outputs"] == {"ja_coletadas": "${{ steps.conferir.outputs.ja_coletadas }}"}
    usados = {str(p["uses"]).split("@")[0] for p in _passos(conferir) if "uses" in p}
    assert usados == {"actions/checkout", "actions/setup-python"}
    passo = _passo(conferir, "conferir")
    assert passo["env"] == {"SUPABASE_URL": "https://ouljcwujlcbjfbcguesa.supabase.co",
                            "SUPABASE_SECRET_KEY": "${{ secrets.SUPABASE_SECRET_KEY }}"}
    pythons = [l.strip() for l in passo["run"].splitlines() if "python" in l]
    assert pythons == ['lista="$(python -m motim_crawler.geo.banco --ja-coletadas)"']
    # Sem a lista no formato, nada vai ao output: o rodar coleta (decisão do Felipe), e linha nova não entra no output.
    linhas = [l.strip() for l in passo["run"].splitlines()]
    assert linhas.index('echo "ja_coletadas=$lista" >> "$GITHUB_OUTPUT"') > linhas.index(
        'if [ "$codigo" -ne 0 ] || ! [[ "$lista" =~ $formato ]]; then')
    assert sum("GITHUB_OUTPUT" in l for l in linhas) == 1


def test_o_rodar_espera_o_conferir_mas_roda_sem_ele_e_confere_a_lista(jobs):
    rodar = jobs["rodar"]
    assert rodar["needs"] == "conferir"
    # Sem "!cancelled()" o rodar seria pulado quando o conferir falha; a decisão do Felipe é coletar sem a lista.
    assert _uma_linha(rodar["if"]) == IF_DO_RODAR
    passo = _passo(rodar, "rodar")
    assert passo["env"]["JA_COLETADAS"] == "${{ needs.conferir.outputs.ja_coletadas }}"
    linhas = [l.strip() for l in passo["run"].splitlines()]
    conferencia = linhas.index('[[ "$JA_COLETADAS" =~ $formato ]] || { echo "lista de dias já coletados inválida"; '
                               'exit 2; }')
    assert linhas.index('if [ -n "$JA_COLETADAS" ]; then argumentos+=(--ja-coletadas "$JA_COLETADAS"); fi') > conferencia
    # 3 é o dia que já tem rodada: verde, sem artefato (o cifrar só roda com arquivo de rodada).
    assert 'if [ "$codigo" -eq 3 ]; then' in linhas


def test_todo_artefato_que_sobe_e_o_gpg_por_sete_dias(jobs):
    uploads = [(nome, p) for nome, job in jobs.items() for p in _passos(job)
               if str(p.get("uses", "")).startswith("actions/upload-artifact@")]
    assert len(uploads) == 1
    nome, passo = uploads[0]
    assert nome == "rodar" and passo["id"] == "guardar"
    # Inteiro, como o download (MOT-454): o nome do artefato é público, e um ${{ github.token }} nele vazaria o token.
    nome_do_artefato = "geo-rodada-${{ github.run_id }}-${{ github.run_attempt }}"
    assert passo["with"] == {"name": nome_do_artefato, "path": "cifrado/*.gpg", "retention-days": 7,
                             "if-no-files-found": "error"}
    assert jobs["rodar"]["outputs"]["artefato"] == nome_do_artefato
    assert _uma_linha(passo["if"]) == "always() && steps.cifrar.outcome == 'success'"
    # O que cifra escreve no mesmo caminho que sobe, e o texto claro fica fora dele (saida_geo/).
    cifrar = _passo(jobs["rodar"], "cifrar")["run"]
    assert "--saida cifrado/geo-rodada.gpg" in cifrar and "--dados saida_geo" in cifrar


def test_nenhum_run_le_as_pastas_de_texto_claro(jobs):
    citadas = set()
    for nome, job in jobs.items():
        for passo in _passos(job):
            for linha in _linhas_de_run(passo.get("run", "")):
                if _CITA_TEXTO_CLARO.search(linha):
                    # Inteira: um "; cat saida_geo/rodadas/*.jsonl" no fim de uma linha permitida não passa.
                    assert linha in LINHAS_PERMITIDAS, (nome, linha)
                    citadas.add(linha)
    # A lista não guarda linha que saiu do workflow: cada permissão tem que estar em uso.
    assert citadas == LINHAS_PERMITIDAS
    # Nenhum "with" (path de upload, cache, pages) aponta para as pastas de texto claro.
    for nome, job in jobs.items():
        for passo in _passos(job):
            for valor in (passo.get("with") or {}).values():
                assert not any(p in str(valor).lower() for p in PASTAS_EM_CLARO), (nome, passo.get("name"))


def _strings(objeto: object, caminho: tuple = ()):
    """Cada texto do YAML, com o caminho até ele (``("jobs", "gravar", "steps", 3, "env", "X")``)."""
    if isinstance(objeto, dict):
        for chave, valor in objeto.items():
            yield from _strings(valor, (*caminho, chave))
    elif isinstance(objeto, list):
        for indice, valor in enumerate(objeto):
            yield from _strings(valor, (*caminho, indice))
    elif isinstance(objeto, str):
        yield caminho, objeto


def _expressao_permitida(caminho: tuple) -> bool:
    """``${{ }}`` só em if, env, outputs do job, with.name e environment (MOT-442, achado 55)."""
    if caminho[:1] != ("jobs",) or len(caminho) < 3:
        return False
    resto = caminho[2:]
    return (resto in (("if",), ("environment",))
            or (len(resto) == 2 and resto[0] in ("outputs", "env"))
            or (len(resto) == 3 and resto[0] == "steps" and resto[2] == "if")
            or (len(resto) == 4 and resto[0] == "steps" and resto[2:] == ("with", "name"))
            or (len(resto) == 4 and resto[0] == "steps" and resto[2] == "env"))


def test_expressao_so_nos_campos_permitidos(fluxo):
    # Um "script: ${{ github.event.inputs.marca }}" do github-script, um "${{ }}" no run: ou no path do upload é
    # injeção ou vazamento; nada disso passa.
    achadas = [(caminho, valor) for caminho, valor in _strings(fluxo) if "${{" in valor.replace(" ", "")]
    assert achadas
    for caminho, valor in achadas:
        assert _expressao_permitida(caminho), (caminho, valor)
    # As chaves dos dicionários também não carregam expressão.
    assert "${{" not in "".join(str(k) for k in _chaves(fluxo))


def _folhas(objeto: object, caminho: tuple = ()):
    """Cada valor do YAML que não é mapa nem lista, de qualquer tipo, com o caminho até ele."""
    if isinstance(objeto, dict):
        for chave, valor in objeto.items():
            yield from _folhas(valor, (*caminho, chave))
    elif isinstance(objeto, list):
        for indice, valor in enumerate(objeto):
            yield from _folhas(valor, (*caminho, indice))
    else:
        yield caminho, objeto


def _chaves(objeto: object):
    if isinstance(objeto, dict):
        for chave, valor in objeto.items():
            yield chave
            yield from _chaves(valor)
    elif isinstance(objeto, list):
        for valor in objeto:
            yield from _chaves(valor)


def test_o_token_so_no_passo_que_le_o_topo_e_nenhum_contexto_inteiro(fluxo):
    # MOT-454 (mutante C05 da revisão da #106): um "${{ toJSON(github) }}" no env de um passo leva o github.token junto,
    # e no job rodar ele ficaria ao lado do que o pip baixa. O token só entra pelo nome, e só no passo que lê o topo da
    # main, no gravar, que não instala nada; nenhum contexto vai inteiro (toJSON, toJson, em qualquer caixa).
    lido = _texto_lido(fluxo)
    assert not re.search(r"tojson\s*\(", lido, re.IGNORECASE)
    com_token = [caminho for caminho, valor in _strings(fluxo) if re.search(r"github\s*\.\s*token", valor, re.IGNORECASE)]
    assert len(com_token) == 1, com_token
    caminho = com_token[0]
    passo = fluxo["jobs"][caminho[1]]["steps"][caminho[3]]
    assert (caminho[1], passo.get("id"), caminho[4:]) == ("gravar", "topo", ("env", "GH_TOKEN"))
    assert passo["env"]["GH_TOKEN"] == "${{ github.token }}"


def test_so_as_chaves_conhecidas_em_cada_nivel(fluxo, jobs):
    # Fora da lista: continue-on-error (um "Decifrar" que falha e segue), shell, container, workflow reutilizável...
    assert set(fluxo) <= CHAVES_DO_TOPO, set(fluxo) - CHAVES_DO_TOPO
    for nome, job in jobs.items():
        assert set(job) <= CHAVES_DE_JOB, (nome, set(job) - CHAVES_DE_JOB)
        for passo in _passos(job):
            assert set(passo) <= CHAVES_DE_PASSO, (nome, set(passo) - CHAVES_DE_PASSO)
            # Um passo é uma action da lista ou um run:, nunca os dois.
            assert ("uses" in passo) != ("run" in passo), (nome, passo.get("name"))
    assert "continue-on-error" not in _texto().lower()


def test_actions_so_da_lista_fechada_e_pinadas_por_sha(jobs):
    usadas = set()
    for nome, job in jobs.items():
        for passo in _passos(job):
            if "uses" in passo:
                uses = passo["uses"]
                assert uses in USES_PERMITIDOS, (nome, uses)
                assert re.fullmatch(r"actions/[a-z-]+@[0-9a-f]{40}", uses), uses
                usadas.add(uses)
    assert usadas == USES_PERMITIDOS
    # Nenhuma referência a action fora dos passos (comentário à parte).
    for linha in _sem_comentarios(_texto()).splitlines():
        if "uses:" in linha:
            assert linha.split("uses:", 1)[1].split("#")[0].strip() in USES_PERMITIDOS, linha


def _segredos_citados(texto: str) -> set[str]:
    """Os nomes de segredo que o texto lê (``secrets.NOME``), sem diferença de caixa: o GitHub não diferencia."""
    return {n.upper() for n in re.findall(r"secrets\s*\.\s*([A-Za-z_][A-Za-z0-9_]*)", texto, re.IGNORECASE)}


def _texto_lido(fluxo) -> str:
    """O que o GitHub lê: chaves e textos DEPOIS do parse (um "\\x73ecrets" entre aspas duplas vira "secrets")."""
    return "\n".join([*(str(k) for k in _chaves(fluxo)), *(v for _, v in _strings(fluxo))])


def test_segredos_so_no_env_de_passo_e_environment_so_no_gravar_e_no_conferir(fluxo, jobs):
    for caminho, valor in _strings(fluxo):
        if re.search(r"secrets", valor, re.IGNORECASE):
            assert len(caminho) == 6 and caminho[0] == "jobs" and caminho[2] == "steps" and caminho[4] == "env", caminho
    # O environment (e com ele a chave do banco) só nos dois jobs presos à main: o gravar e o conferir (MOT-452).
    assert [n for n, j in jobs.items() if "environment" in j] == ["conferir", "gravar"]
    for nome in ("conferir", "gravar"):
        for passo in _passos(jobs[nome]):
            assert not re.search(r"\b(pip|pip3|uv|poetry|npm|apt-get)\b", passo.get("run", "")), (nome, passo.get("name"))
    for job in jobs.values():
        for passo in _passos(job):
            if str(passo.get("uses", "")).startswith("actions/checkout@"):
                assert passo.get("with") == {"persist-credentials": False}


def test_segredos_por_nome_e_os_do_banco_so_no_gravar_e_no_conferir(fluxo, jobs):
    texto = _sem_comentarios(_texto()) + "\n" + _texto_lido(fluxo)
    # Os segredos só por nome: "secrets" sem ".NOME" logo depois é o objeto inteiro (toJSON(secrets), secrets[...],
    # format(..., secrets)), em qualquer caixa.
    assert not re.search(r"secrets(?!\s*\.\s*[A-Za-z_])", texto, re.IGNORECASE)
    for nome, job in jobs.items():
        lidos = _segredos_citados(yaml.safe_dump(job, allow_unicode=True))
        do_banco = {s for s in lidos if s.startswith("SUPABASE_") or s in SEGREDOS_DO_BANCO}
        assert do_banco == SEGREDOS_DO_BANCO_POR_JOB.get(nome, set()), (nome, do_banco)
        # Todo job que lê segredo de banco está no environment preso à main.
        if do_banco:
            assert job.get("environment") == "geo-banco", nome
    # Os segredos que o workflow lê, em qualquer job: as 4 chaves das IAs e as 2 do banco. Segredo novo pede PR revisada.
    assert _segredos_citados(texto) == set(CHAVES_IA) | set(SEGREDOS_DO_BANCO)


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


# --- classificador (MOT-437) ---

def test_o_classificador_roda_no_passo_pago_e_so_com_o_interruptor(jobs):
    # As chaves das IAs continuam só no passo "rodar" (a guarda do MOT-454 acima); o interruptor é variável, não segredo.
    passo = _passo(jobs["rodar"], "rodar")
    assert passo["env"]["GEO_CLASSIFICAR"] == "${{ vars.GEO_CLASSIFICAR }}"
    linhas = _linhas_de_run(passo["run"])
    classificar = "python -m motim_crawler.geo.classificar_rodada classificar --dados saida_geo --apply"
    assert linhas.count(classificar) == 1
    assert linhas[linhas.index(classificar) - 1] == 'if [ "$GEO_CLASSIFICAR" = "true" ]; then'
    # Depois da coleta e da saída antecipada do dia já coletado (3), antes do desfecho da rodada.
    assert (linhas.index('python -m motim_crawler.geo rodada "${argumentos[@]}"') < linhas.index('if [ "$codigo" -eq 3 ]; then')
            < linhas.index(classificar) < linhas.index('if [ "$codigo" -eq 5 ]; then'))
    for nome, job in jobs.items():
        for outro in _passos(job):
            if "classificar_rodada classificar" in outro.get("run", ""):
                assert (nome, outro.get("id")) == ("rodar", "rodar")


def test_os_rotulos_vao_ao_banco_depois_das_respostas(jobs):
    gravar = jobs["gravar"]
    ids = [p.get("id") for p in _passos(gravar)]
    assert ids.index("gravar") + 1 == ids.index("rotulos") < ids.index("historico")
    rotulos = _passo(gravar, "rotulos")
    assert _uma_linha(rotulos["if"]) == "${{ !cancelled() && steps.gravar.outcome == 'success' }}"
    assert rotulos["env"] == {"SUPABASE_URL": "https://ouljcwujlcbjfbcguesa.supabase.co",
                              "SUPABASE_SECRET_KEY": "${{ secrets.SUPABASE_SECRET_KEY }}"}
    assert rotulos["run"].strip() == "python -m motim_crawler.geo.classificar_rodada gravar --dados saida_geo"
    # O painel não espera os rótulos: o "if" do histórico continua só com a gravação das respostas.
    assert "rotulos" not in _passo(gravar, "historico")["if"]


_BASH = shutil.which("bash")


@pytest.fixture
def rodar_o_passo(jobs, tmp_path):
    """Roda o bash do passo "rodar" de verdade, com um ``python`` falso que só anota e devolve o código pedido."""
    if _BASH is None:
        pytest.skip("sem bash")
    bin_ = tmp_path / "bin"
    bin_.mkdir()
    falso = bin_ / "python"
    falso.write_text('#!/bin/sh\n'
                     'echo "$*" >> "$CHAMADAS"\n'
                     'case "$*" in *classificar_rodada*) exit "$CODIGO_CLASSIFICA";; esac\n'
                     'exit "$CODIGO_RODADA"\n', encoding="utf-8", newline="\n")
    falso.chmod(0o755)
    script = tmp_path / "passo.sh"
    script.write_text(_passo(jobs["rodar"], "rodar")["run"], encoding="utf-8", newline="\n")

    def rodar(codigo_rodada: int, codigo_classifica: int = 0, interruptor: str = "true"):
        chamadas = tmp_path / f"chamadas-{codigo_rodada}-{codigo_classifica}-{interruptor}.txt"
        chamadas.write_text("", encoding="utf-8")
        ambiente = {**os.environ, "PATH": str(bin_) + os.pathsep + os.environ.get("PATH", ""),
                    "CHAMADAS": chamadas.as_posix(), "CODIGO_RODADA": str(codigo_rodada),
                    "CODIGO_CLASSIFICA": str(codigo_classifica), "GEO_CLASSIFICAR": interruptor,
                    "GITHUB_OUTPUT": (tmp_path / "saida.txt").as_posix(),
                    "GITHUB_STEP_SUMMARY": (tmp_path / "resumo.txt").as_posix(),
                    "MARCA": "", "MOTORES": "", "LIMITE": "", "RODADA": "", "EVENTO": "workflow_dispatch",
                    "AGENDA": "", "JA_COLETADAS": ""}
        feito = subprocess.run([_BASH, "--noprofile", "--norc", "-eo", "pipefail", script.as_posix()],
                               env=ambiente, capture_output=True, text=True, encoding="utf-8", timeout=60)
        lidas = [l for l in chamadas.read_text(encoding="utf-8").splitlines() if l]
        return feito.returncode, [("classificar" if "classificar_rodada" in l else "rodada") for l in lidas]

    return rodar


@pytest.mark.parametrize(("rodada", "classifica", "interruptor", "codigo", "chamadas"), [
    (0, 0, "true", 0, ["rodada", "classificar"]),
    (0, 1, "true", 1, ["rodada", "classificar"]),  # "Grava a coleta, fica vermelho"
    (5, 0, "true", 0, ["rodada", "classificar"]),  # parcial continua verde
    (5, 7, "true", 7, ["rodada", "classificar"]),
    (1, 0, "true", 1, ["rodada", "classificar"]),  # a coleta vermelha continua vermelha
    (3, 0, "true", 0, ["rodada"]),                 # dia já coletado: nada a classificar
    (0, 1, "", 0, ["rodada"]),                     # interruptor desligado (o padrão)
    (0, 1, "TRUE", 0, ["rodada"]),                 # só "true" liga
])
def test_o_bash_do_passo_com_o_classificador(rodar_o_passo, rodada, classifica, interruptor, codigo, chamadas):
    assert rodar_o_passo(rodada, classifica, interruptor) == (codigo, chamadas)
