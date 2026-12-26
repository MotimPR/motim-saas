"""Guardas do geo-monitor.yml num repositório PÚBLICO (MOT-418, PR B).

Lidas na ESTRUTURA do workflow (PyYAML, só nos testes), e não por trecho de texto: a revisão da #91 mostrou que a
guarda por substring deixava passar 6 de 8 regressões perigosas (``pull_request_target``, ``permissions`` num job,
``${{ }}`` dentro de ``run:``, o ``if`` do gravar afrouxado, ``cat`` do JSONL antes de cifrar e ``toJSON(secrets)``).
O que elas provam:
- os gatilhos são só o disparo manual e o agendado, e a única permissão é ``contents: read``, no topo;
- o cron é entendido pelo cálculo da rodada agendada, e só a execução agendada passa a agenda, pelo env (MOT-445);
  o disparo do agendador externo (MOT-456) passa o cron do próprio arquivo, igual ao do schedule, e só sem outra entrada;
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
  com a gravação delas verde (o bash do passo roda de verdade, com um ``python`` falso);
- (MOT-492, achados da revisão da #115) os rótulos vão ao banco também quando a gravação das respostas sai com 5
  (achado 50); a falha da classificação deixa vermelho o job ``classificacao``, sem segredo, checkout nem IA, e nunca
  o ``rodar`` pago, que sai só com o código da coleta (achado 45); valor do interruptor que não é "true" nem "false"
  avisa (achado 20). O aviso e o resumo não repetem o valor, mas o log do passo mostra, porque o runner imprime o
  bloco ``env`` (achado 35 da revisão da #142). Os bash dos passos rodam de verdade, com um ``python`` falso;
- (MOT-473) limite sem sufixo na rodada sai com 2, sem chamar as IAs, e motor sem sufixo continua aceito (decisão do
  Felipe de 18/12/2026); o passo "rodar" é rodado em cada código da coleta (0, 3, 5, 1, 2 e 7), com a saída, o
  GITHUB_OUTPUT e o resumo de cada um comparados inteiros; o job "classificacao" recusa o código fora de ``^[0-9]+$``
  também quando ele começa ou termina com dígito.
- (MOT-474, achados 35 e 30 da revisão da #111) o dia já coletado é decidido no passo ``dia``, sem segredo, que roda a
  CLI sem ``--apply`` e monta os argumentos; o passo que confere a chave e o passo pago só rodam com o ``if`` exato do
  "coletar == sim" (tirar o ``if`` de um deles quebra a guarda), e o passo pago não lê nenhuma entrada do disparo, só
  o arquivo de argumentos do ``dia``. Os bash do ``dia`` e do pago rodam em cadeia, com um ``python`` falso; o
  ``conferir`` escreve no resumo só a contagem, com a janela do ``banco.py``.
- (MOT-538) o cadastro privado das marcas: o passo ``cadastro`` é o mesmo nos três jobs que leem o cadastro, sem ``if``,
  antes de qualquer passo que rode o projeto; nenhum job instala nada (o ``rodar`` também roda direto de ``src``): o
  que o ``pip`` instala rodaria de novo a cada ``python``, ao lado da chave; a chave de leitura só aparece nele, e
  só em job com environment (o do ``rodar`` muda com o ramo, comparado inteiro); todo passo que lê o cadastro declara a
  origem dele, e mais nenhum; o ``conferir`` que não leu o cadastro para o ``dia`` em qualquer disparo, antes de
  qualquer python; e o alfinete entra na comparação do cálculo com o topo da ``main``.
"""

from __future__ import annotations

import json
import os
import re
import shutil
import subprocess
import sys
from datetime import datetime, timedelta, timezone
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
    # O passo "dia" monta os argumentos sem --apply; o pago confere que eles começam pelo --dados saida_geo (MOT-474).
    "argumentos=(--dados saida_geo)",
    '[ "${#argumentos[@]}" -ge 2 ] && [ "${argumentos[0]}" = "--dados" ] && [ "${argumentos[1]}" = "saida_geo" ] '
    '|| { echo "::error::Argumentos do passo \\"dia\\" fora do formato: nada foi coletado."; exit 1; }',
    "python -m motim_crawler.geo.artefato cifrar --dados saida_geo --saida cifrado/geo-rodada.gpg",
    "python -m motim_crawler.geo.artefato decifrar --arquivo cifrado/geo-rodada.gpg --destino saida_geo",
    "python -m motim_crawler.geo.banco --dados saida_geo",
    # O classificador (MOT-437): chama os juízes no passo pago e grava os rótulos no gravar.
    "python -m motim_crawler.geo.classificar_rodada classificar --dados saida_geo --apply",
    "python -m motim_crawler.geo.classificar_rodada gravar --dados saida_geo",
    # Sem marca na linha de comando: os nomes não passam pelo bash (o log é público).
    "python -m motim_crawler.geo.historico_banco --destino historico_geo",
    "mkdir -p paineis_geo",
    'python -m motim_crawler.geo painel --dados historico_geo --posicao "$posicao" '
    '--json "paineis_geo/$posicao.json" \\',
    "python -m motim_crawler.geo.banco --paineis paineis_geo",
    # O formato da lista do conferir (MOT-452): o "*" é de regex, não glob; nenhuma pasta de texto claro.
    "formato='^([0-9]+:[0-9]{4}-[0-9]{2}-[0-9]{2}( |$))*$'",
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
# O cadastro privado das marcas (MOT-538). A chave de leitura do repositório privado só no passo "cadastro", que é o
# mesmo nos três jobs; a pasta que ele deixa, fora da área de trabalho, é a origem que os outros passos declaram.
SEGREDO_DO_CADASTRO = "GEO_CADASTRO_CHAVE_LEITURA"
JOBS_COM_CADASTRO = ("conferir", "rodar", "gravar")
# O que instalaria um pacote num passo: nenhum job do monitor instala nada.
INSTALADOR = r"\b(pip|pip3|uv|poetry|npm|apt-get)\b"
PASSO_DO_CADASTRO = {"name": "Buscar o cadastro das marcas", "id": "cadastro",
                     "env": {"GEO_CADASTRO_CHAVE": "${{ secrets.GEO_CADASTRO_CHAVE_LEITURA }}"},
                     "run": 'python -m motim_crawler.geo.alfinete --destino "$RUNNER_TEMP/geo-cadastro"'}
ORIGEM_DO_CADASTRO = "${{ runner.temp }}/geo-cadastro"
# O environment do rodar, comparado inteiro: o que tem a chave de leitura só na main; fora dela, um sem segredo nenhum.
ENVIRONMENT_DO_RODAR = "${{ github.ref == 'refs/heads/main' && 'geo-cadastro' || 'geo-ensaio' }}"
ENVIRONMENTS = {"conferir": "geo-banco", "rodar": ENVIRONMENT_DO_RODAR, "gravar": "geo-banco"}
# Os passos que leem o cadastro: cada um declara a origem, e nenhum outro a declara.
LEEM_O_CADASTRO = {("conferir", "conferir"), ("rodar", "dia"), ("rodar", "rodar"), ("gravar", "gravar"),
                   ("gravar", "rotulos"), ("gravar", "historico"), ("gravar", "paineis"), ("gravar", "Gravar os painéis")}
IF_DO_CONFERIR = "${{ github.ref == 'refs/heads/main' && github.event.inputs.so_gravar != 'true' }}"
IF_DO_RODAR = "${{ !cancelled() && github.event.inputs.so_gravar != 'true' }}"
# O "if" do passo que confere a chave e do passo pago (MOT-474): só com o passo "dia" dizendo que o dia não foi coletado.
IF_DO_PASSO_PAGO = "steps.dia.outputs.coletar == 'sim'"
# O que cada passo recebe, comparado inteiro (MOT-474): as entradas do disparo só no "dia", que não tem segredo; o pago
# só as 4 chaves e o interruptor.
# A entrada "marca" fica fora: o runner imprime o env no log público, e o bash a lê do arquivo do evento.
ENV_DO_DIA = {"MOTORES": "${{ github.event.inputs.motores }}",
              "LIMITE": "${{ github.event.inputs.limite }}", "RODADA": "${{ github.event.inputs.rodada }}",
              "EVENTO": "${{ github.event_name }}", "AGENDA": "${{ github.event.schedule }}",
              "AGENDADA": "${{ github.event.inputs.agendada }}", "AGENDA_DO_ARQUIVO": "17 15 * * *",
              "LEU": "${{ needs.conferir.outputs.leu }}", "JA_COLETADAS": "${{ needs.conferir.outputs.ja_coletadas }}",
              "CADASTRO_DO_CONFERIR": "${{ needs.conferir.outputs.cadastro }}",
              "MOTIM_GEO_CADASTRO": ORIGEM_DO_CADASTRO}
ENV_DO_PAGO = {"MOTIM_ANTHROPIC_TOKEN": "${{ secrets.CLAUDE_API_KEY }}",
               "MOTIM_OPENAI_TOKEN": "${{ secrets.CHATGPT_API_KEY }}",
               "MOTIM_PERPLEXITY_TOKEN": "${{ secrets.PERPLEXITY_API_KEY }}",
               "MOTIM_GEMINI_TOKEN": "${{ secrets.GEMINI_API_KEY }}", "GEO_CLASSIFICAR": "${{ vars.GEO_CLASSIFICAR }}",
               "MOTIM_GEO_CADASTRO": ORIGEM_DO_CADASTRO}
# O passo que grava as respostas: o código do banco.py vai no output, para os rótulos rodarem também com o 5 (MOT-492).
GRAVAR_RUN = ["set +e", "python -m motim_crawler.geo.banco --dados saida_geo", "codigo=$?",
              'echo "codigo=$codigo" >> "$GITHUB_OUTPUT"', 'exit "$codigo"']
IF_DOS_ROTULOS = "${{ !cancelled() && (steps.gravar.outcome == 'success' || steps.gravar.outputs.codigo == '5') }}"
IF_DA_CLASSIFICACAO = ("${{ !cancelled() && needs.rodar.outputs.classificou != '' "
                       "&& needs.rodar.outputs.classificou != '0' }}")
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
    assert agendas == ["17 15 * * *"]
    for agenda in agendas:
        assert rodadas.rodada_agendada(datetime(2026, 12, 16, 15, 17, tzinfo=timezone.utc), agenda) == "2026-12-16"


def test_o_cron_roda_todos_os_dias_as_12h17_de_brasilia(fluxo):
    # Decisão do Felipe, 21/12/2026 (MOT-417): "Sim, 7 dias, 12h17". Sábado e domingo têm a própria hora marcada,
    # 15h17 UTC: um minuto antes ainda é o dia anterior, e na hora marcada já é o próprio dia.
    gatilhos = fluxo.get("on", fluxo.get(True))
    (agenda,) = [item["cron"] for item in gatilhos["schedule"]]
    for dia in range(14, 21):  # de segunda, 14/12/2026, a domingo, 20/12/2026
        marcada = datetime(2026, 12, dia, 15, 17, tzinfo=timezone.utc)
        assert rodadas.rodada_agendada(marcada, agenda) == f"2026-12-{dia}"
        assert rodadas.rodada_agendada(marcada - timedelta(minutes=1), agenda) == f"2026-12-{dia - 1}"


def test_so_a_execucao_agendada_passa_a_agenda_e_ela_entra_pelo_env(jobs):
    passo = _passo(jobs["rodar"], "dia")
    assert passo["env"]["EVENTO"] == "${{ github.event_name }}"
    assert passo["env"]["AGENDA"] == "${{ github.event.schedule }}"
    linhas = [l for l in _linhas_de_run(passo["run"]) if "AGENDA" in l or "--agenda" in l]
    # O disparo do agendador externo (MOT-456) passa o cron do arquivo, nunca um que venha de quem dispara.
    assert linhas == ['if [ -n "$AGENDADA" ] && [ "$AGENDADA" != "false" ]; then',
                      'if [ "$AGENDADA" != "true" ] || [ "$EVENTO" != "workflow_dispatch" ] '
                      '|| [ -n "$MARCA$MOTORES$LIMITE$RODADA" ]; then',
                      'if [ "$EVENTO" = "schedule" ]; then argumentos+=(--agenda "$AGENDA"); fi',
                      'if [ "$AGENDADA" = "true" ]; then argumentos+=(--agenda "$AGENDA_DO_ARQUIVO"); fi']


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
            # E só ele roda o pool com --apply; o "dia" (MOT-474) roda a mesma CLI em simulação, sem chave nenhuma.
            if re.search(r"motim_crawler\.geo\s+rodada", passo.get("run", "")):
                assert (nome, passo.get("id")) in (("rodar", "rodar"), ("rodar", "dia")), (nome, passo.get("name"))
    assert "apply" not in _passo(jobs["rodar"], "dia")["run"]


def test_a_chave_que_cifra_e_conferida_antes_das_ias(jobs):
    # Revisão da #106, achado 40: com a chave trocada, a execução para antes da rodada paga, e não só no Cifrar.
    passos = _passos(jobs["rodar"])
    ids = [p.get("id") for p in passos]
    assert ids.index("dia") < ids.index("chave") < ids.index("rodar")
    chave = _passo(jobs["rodar"], "chave")
    assert chave["run"].strip() == "python -m motim_crawler.geo.artefato conferir-chave"
    # O "if" dos dois é só o do dia (MOT-474), comparado inteiro: sem função de status, o GitHub soma o success(), e a
    # chave vermelha continua pulando a rodada. Um "always()" ou um "|| true" a mais não passa.
    assert chave["if"] == IF_DO_PASSO_PAGO
    assert _passo(jobs["rodar"], "rodar")["if"] == IF_DO_PASSO_PAGO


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
    assert conferir["outputs"] == {"ja_coletadas": "${{ steps.conferir.outputs.ja_coletadas }}",
                                   "leu": "${{ steps.conferir.outputs.leu }}",
                                   "cadastro": "${{ steps.cadastro.outcome }}"}
    usados = {str(p["uses"]).split("@")[0] for p in _passos(conferir) if "uses" in p}
    assert usados == {"actions/checkout", "actions/setup-python"}
    passo = _passo(conferir, "conferir")
    assert passo["env"] == {"SUPABASE_URL": "https://ouljcwujlcbjfbcguesa.supabase.co",
                            "SUPABASE_SECRET_KEY": "${{ secrets.SUPABASE_SECRET_KEY }}",
                            "MOTIM_GEO_CADASTRO": ORIGEM_DO_CADASTRO}
    pythons = [l.strip() for l in passo["run"].splitlines() if "python" in l]
    assert pythons == ['lista="$(python -m motim_crawler.geo.banco --ja-coletadas)"']
    # Sem a lista no formato, nada vai ao output: o rodar coleta (decisão do Felipe), e linha nova não entra no output.
    linhas = [l.strip() for l in passo["run"].splitlines()]
    assert linhas.index('{ echo "ja_coletadas=$lista"; echo "leu=sim"; } >> "$GITHUB_OUTPUT"') > linhas.index(
        'if [ "$codigo" -ne 0 ] || ! [[ "$lista" =~ $formato ]]; then')
    assert sum("GITHUB_OUTPUT" in l for l in linhas) == 1


def test_o_rodar_espera_o_conferir_mas_roda_sem_ele_e_confere_a_lista(jobs):
    rodar = jobs["rodar"]
    assert rodar["needs"] == "conferir"
    # Sem "!cancelled()" o rodar seria pulado quando o conferir falha; a decisão do Felipe é coletar sem a lista.
    assert _uma_linha(rodar["if"]) == IF_DO_RODAR
    passo = _passo(rodar, "dia")
    assert passo["env"]["JA_COLETADAS"] == "${{ needs.conferir.outputs.ja_coletadas }}"
    linhas = [l.strip() for l in passo["run"].splitlines()]
    conferencia = linhas.index('[[ "$JA_COLETADAS" =~ $formato ]] || { echo "lista de dias já coletados inválida"; '
                               'exit 2; }')
    assert linhas.index('if [ -n "$JA_COLETADAS" ]; then argumentos+=(--ja-coletadas "$JA_COLETADAS"); fi') > conferencia
    # 3 é o dia que já tem rodada: verde, sem artefato (o cifrar só roda com arquivo de rodada).
    assert 'if [ "$codigo" -eq 3 ]; then' in linhas
    assert 'if [ "$codigo" -eq 3 ]; then' in [l.strip() for l in _passo(rodar, "rodar")["run"].splitlines()]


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
    # O environment (e com ele a chave do banco) só nos dois jobs presos à main: o gravar e o conferir (MOT-452). O
    # do rodar (MOT-538) não tem a chave do banco: guarda a chave de leitura do cadastro, e só na main.
    assert {n: j["environment"] for n, j in jobs.items() if "environment" in j} == ENVIRONMENTS
    # Nenhum job instala nada (MOT-538, veredito da #222): um pacote instalado deixa código que roda de novo a cada
    # ``python`` (um ``.pth``), e alcançaria o passo que tem a chave de leitura do cadastro e os que têm as das IAs.
    for nome, job in jobs.items():
        for passo in _passos(job):
            assert not re.search(INSTALADOR, passo.get("run", "")), (nome, passo.get("name"))
            # Nem pelo setup-python: o cache dele restaura pacotes, e o requirements instalaria.
            if "actions/setup-python" in str(passo.get("uses", "")):
                assert passo.get("with") == {"python-version": "3.12"}, (nome, passo.get("with"))
    # O projeto roda direto de ``src``, nos três jobs que o chamam e só neles.
    assert {n for n, j in jobs.items() if (j.get("env") or {}).get("PYTHONPATH") == "src"} == set(JOBS_COM_CADASTRO)
    for nome, job in jobs.items():
        roda_o_projeto = any("motim_crawler" in p.get("run", "") for p in _passos(job))
        assert roda_o_projeto == (nome in JOBS_COM_CADASTRO), nome
        for passo in _passos(job):
            assert "PYTHONPATH" not in (passo.get("env") or {}), (nome, passo.get("name"))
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
    # Os segredos que o workflow lê, em qualquer job: as 4 chaves das IAs, as 2 do banco e a de leitura do cadastro
    # (MOT-538). Segredo novo pede PR revisada.
    assert _segredos_citados(texto) == set(CHAVES_IA) | set(SEGREDOS_DO_BANCO) | {SEGREDO_DO_CADASTRO}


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
    assert _linhas_de_run(_passo(gravar, "gravar")["run"]) == GRAVAR_RUN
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
    assert (linhas.index('python -m motim_crawler.geo rodada "${argumentos[@]}" --apply')
            < linhas.index('if [ "$codigo" -eq 3 ]; then')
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
    # Com a gravação verde ou com o 5 dela (MOT-492, achado 50): comparado inteiro.
    assert _uma_linha(rotulos["if"]) == IF_DOS_ROTULOS
    assert rotulos["env"] == {"SUPABASE_URL": "https://ouljcwujlcbjfbcguesa.supabase.co",
                              "SUPABASE_SECRET_KEY": "${{ secrets.SUPABASE_SECRET_KEY }}",
                              "MOTIM_GEO_CADASTRO": ORIGEM_DO_CADASTRO}
    assert rotulos["run"].strip() == "python -m motim_crawler.geo.classificar_rodada gravar --dados saida_geo"
    # O painel não espera os rótulos: o "if" do histórico continua só com a gravação das respostas.
    assert "rotulos" not in _passo(gravar, "historico")["if"]


_BASH = shutil.which("bash")


class _Execucao:
    """O que um passo rodado de verdade deixou: o código de saída, as chamadas ao ``python`` falso, o GITHUB_OUTPUT, o
    resumo e o log (saída padrão e de erro juntas). ``argumentos``: cada chamada com os argumentos um a um, entre
    colchetes (um argumento com espaço fica inteiro). ``dia``: a execução do passo "dia" que veio antes, se houve."""

    def __init__(self, codigo: int, chamadas: list[str], saida: str, resumo: str, log: str, argumentos: list[str]):
        self.codigo, self.chamadas, self.saida, self.resumo, self.log = codigo, chamadas, saida, resumo, log
        self.argumentos = argumentos
        self.dia: _Execucao | None = None


@pytest.fixture
def rodar_bash(tmp_path):
    """Roda o bash de um passo de verdade, como o GitHub (``bash --noprofile --norc -e``: nenhum passo declara
    ``shell:``, e sem ele o GitHub não liga o ``pipefail``; MOT-473, achado 20 da revisão da #142), com um ``python``
    falso que só anota e devolve o código pedido: ``CODIGO_CLASSIFICA`` para o classificador, ``CODIGO_PYTHON`` para o
    resto."""
    if _BASH is None:
        pytest.skip("sem bash")
    bin_ = tmp_path / "bin"
    bin_.mkdir()
    falso = bin_ / "python"
    # O "python -c" que lê o arquivo do evento roda de verdade; o falso é só para os módulos do projeto.
    falso.write_text('#!/bin/sh\n'
                     'if [ "$1" = "-c" ]; then exec "$PYTHON_DE_VERDADE" "$@"; fi\n'
                     'echo "$*" >> "$CHAMADAS"\n'
                     'printf "[%s]" "$@" >> "$ARGUMENTOS"; echo >> "$ARGUMENTOS"\n'
                     'if [ -n "$SAIDA_PYTHON" ]; then printf "%s\\n" "$SAIDA_PYTHON"; fi\n'
                     'case "$*" in *classificar_rodada*) exit "$CODIGO_CLASSIFICA";; esac\n'
                     'exit "$CODIGO_PYTHON"\n', encoding="utf-8", newline="\n")
    falso.chmod(0o755)
    contador = iter(range(1000))

    def rodar(run: str, env: dict[str, str]) -> _Execucao:
        pasta = tmp_path / f"execucao-{next(contador)}"
        pasta.mkdir()
        script, chamadas = pasta / "passo.sh", pasta / "chamadas.txt"
        saida, resumo, argumentos = pasta / "saida.txt", pasta / "resumo.txt", pasta / "argumentos.txt"
        script.write_text(run, encoding="utf-8", newline="\n")
        for arquivo in (chamadas, saida, resumo, argumentos):
            arquivo.write_text("", encoding="utf-8")
        ambiente = {**os.environ, "PATH": str(bin_) + os.pathsep + os.environ.get("PATH", ""),
                    "CHAMADAS": chamadas.as_posix(), "ARGUMENTOS": argumentos.as_posix(), "CODIGO_PYTHON": "0",
                    "CODIGO_CLASSIFICA": "0", "SAIDA_PYTHON": "", "PYTHON_DE_VERDADE": Path(sys.executable).as_posix(),
                    "GITHUB_OUTPUT": saida.as_posix(),
                    "GITHUB_STEP_SUMMARY": resumo.as_posix(), **env}
        feito = subprocess.run([_BASH, "--noprofile", "--norc", "-e", script.as_posix()],
                               env=ambiente, capture_output=True, text=True, encoding="utf-8", timeout=60)
        lidas = [l for l in chamadas.read_text(encoding="utf-8").splitlines() if l]
        return _Execucao(feito.returncode, lidas, saida.read_text(encoding="utf-8"),
                         resumo.read_text(encoding="utf-8"), feito.stdout + feito.stderr,
                         argumentos.read_text(encoding="utf-8").splitlines())

    return rodar


@pytest.fixture
def temporaria(tmp_path) -> Path:
    """A pasta temporária do runner (RUNNER_TEMP), a mesma para os passos de um job."""
    pasta = tmp_path / "runner-temp"
    pasta.mkdir()
    return pasta


@pytest.fixture
def rodar_o_dia(jobs, rodar_bash, temporaria, tmp_path):
    """Roda o bash do passo "dia" de verdade (MOT-474), com o código pedido na simulação."""

    def rodar(codigo_simulacao: int = 0, **entradas: str) -> _Execucao:
        # A marca chega pelo arquivo do evento, como no GitHub. O schedule não tem "inputs".
        marca = entradas.pop("MARCA", "")
        evento = tmp_path / "evento.json"
        evento.write_text(json.dumps({"schedule": "17 15 * * *"} if entradas.get("EVENTO") == "schedule"
                                     else {"inputs": {"marca": marca}}), encoding="utf-8")
        return rodar_bash(_passo(jobs["rodar"], "dia")["run"],
                          {"CODIGO_PYTHON": str(codigo_simulacao), "GITHUB_EVENT_PATH": evento.as_posix(), "MOTORES": "", "LIMITE": "",
                           "RODADA": "", "EVENTO": "workflow_dispatch", "AGENDA": "", "AGENDADA": "", "LEU": "sim",
                           "AGENDA_DO_ARQUIVO": _passo(jobs["rodar"], "dia")["env"]["AGENDA_DO_ARQUIVO"],
                           "JA_COLETADAS": "", "CADASTRO_DO_CONFERIR": "success",
                           "RUNNER_TEMP": temporaria.as_posix(), **entradas})

    return rodar


@pytest.fixture
def rodar_o_passo(jobs, rodar_bash, rodar_o_dia, temporaria):
    """Roda em cadeia os bash dos passos "dia" (saindo 0, que deixa o arquivo de argumentos) e "rodar", como o job."""

    def rodar(codigo_rodada: int, codigo_classifica: int = 0, interruptor: str = "true", **entradas: str) -> _Execucao:
        dia = rodar_o_dia(0, **entradas)
        assert (dia.codigo, dia.saida) == (0, "coletar=sim\n"), dia.log
        feito = rodar_bash(_passo(jobs["rodar"], "rodar")["run"],
                           {"CODIGO_PYTHON": str(codigo_rodada), "CODIGO_CLASSIFICA": str(codigo_classifica),
                            "GEO_CLASSIFICAR": interruptor, "RUNNER_TEMP": temporaria.as_posix()})
        feito.dia = dia
        return feito

    return rodar


# O passo pago sai só com o código da coleta; o do classificador vai no output "classificou", que o job
# "classificacao" lê (MOT-492, achado 45). Vazio = o passo saiu antes do classificador.
@pytest.mark.parametrize(("rodada", "classifica", "interruptor", "codigo", "chamadas", "classificou"), [
    (0, 0, "true", 0, ["rodada", "classificar"], "0"),
    (0, 1, "true", 0, ["rodada", "classificar"], "1"),  # "Grava a coleta, fica vermelho", no job classificacao
    (5, 0, "true", 0, ["rodada", "classificar"], "0"),  # parcial continua verde
    (5, 7, "true", 0, ["rodada", "classificar"], "7"),
    (1, 0, "true", 1, ["rodada", "classificar"], "0"),  # a coleta vermelha continua vermelha
    (1, 1, "true", 1, ["rodada", "classificar"], "1"),
    (7, 0, "true", 7, ["rodada", "classificar"], "0"),
    (3, 0, "true", 0, ["rodada"], ""),                  # dia já coletado: nada a classificar
    (0, 1, "", 0, ["rodada"], "0"),                     # interruptor desligado (o padrão)
    (0, 1, "TRUE", 0, ["rodada"], "0"),                 # só "true" liga
])
def test_o_bash_do_passo_com_o_classificador(rodar_o_passo, rodada, classifica, interruptor, codigo, chamadas,
                                             classificou):
    feito = rodar_o_passo(rodada, classifica, interruptor)
    assert (feito.codigo, [("classificar" if "classificar_rodada" in l else "rodada") for l in feito.chamadas]) == (
        codigo, chamadas)
    linhas = [l for l in feito.saida.splitlines() if l.startswith("classificou=")]
    assert linhas == ([f"classificou={classificou}"] if classificou else [])


# --- MOT-492: os achados 50, 45 e 20 da revisão da #115 ---

def test_o_codigo_da_gravacao_vai_no_output_e_o_passo_sai_com_ele(jobs, rodar_bash):
    passo = _passo(jobs["gravar"], "gravar")
    assert _linhas_de_run(passo["run"]) == GRAVAR_RUN
    for codigo in (0, 1, 5, 7):
        feito = rodar_bash(passo["run"], {"CODIGO_PYTHON": str(codigo)})
        assert feito.codigo == codigo
        assert feito.chamadas == ["-m motim_crawler.geo.banco --dados saida_geo"]
        assert feito.saida.splitlines() == [f"codigo={codigo}"]


def test_os_rotulos_rodam_com_a_gravacao_verde_ou_com_o_5(jobs):
    # Achado 50: sem o 5, os rótulos pagos da rodada inteira se perdem. Com 1, 2 ou 7 (nada certo no banco), não rodam.
    gravar = jobs["gravar"]
    assert _uma_linha(_passo(gravar, "rotulos")["if"]) == IF_DOS_ROTULOS
    # O código lido pelo "if" dos rótulos é o que o passo "gravar" escreve, e só ele escreve "codigo=" no gravar.
    escrevem = [p.get("id") for p in _passos(gravar) if "GITHUB_OUTPUT" in p.get("run", "")]
    assert escrevem == ["gravar", "topo"]
    assert "codigo=" not in _passo(gravar, "topo")["run"]
    # O histórico (e com ele o painel) continua só com a gravação verde: o 5 não monta painel.
    assert "codigo" not in _passo(gravar, "historico")["if"]


def test_o_rodar_entrega_o_codigo_do_classificador(jobs):
    assert jobs["rodar"]["outputs"]["classificou"] == "${{ steps.rodar.outputs.classificou }}"
    linhas = _linhas_de_run(_passo(jobs["rodar"], "rodar")["run"])
    assert linhas.count('echo "classificou=$classificou" >> "$GITHUB_OUTPUT"') == 1
    # Escrito depois do classificador e antes de qualquer saída do desfecho da rodada.
    escrita = linhas.index('echo "classificou=$classificou" >> "$GITHUB_OUTPUT"')
    assert linhas.index("classificou=$?") < escrita < linhas.index('if [ "$codigo" -eq 5 ]; then')
    # O passo pago nunca sai com o código do classificador.
    assert not any(re.search(r"exit\s+\"?\$classificou", l) for l in linhas), linhas


def test_o_job_que_fica_vermelho_pela_classificacao_nao_tem_segredo_nem_paga(jobs):
    # Achado 45: repetir este job ("Re-run failed jobs") é grátis. Comparado inteiro: nada de checkout, pip, segredo,
    # variável, environment ou action; um passo só, que lê o código pelo env.
    job = jobs["classificacao"]
    assert set(job) == {"needs", "if", "runs-on", "timeout-minutes", "steps"}
    assert job["needs"] == "rodar"
    assert _uma_linha(job["if"]) == IF_DA_CLASSIFICACAO
    assert job["runs-on"] == "ubuntu-latest" and job["timeout-minutes"] == 5
    assert len(job["steps"]) == 1
    passo = job["steps"][0]
    assert set(passo) == {"name", "env", "run"}
    assert passo["env"] == {"CLASSIFICOU": "${{ needs.rodar.outputs.classificou }}"}
    texto = yaml.safe_dump(job, allow_unicode=True)
    assert not re.search(r"secrets|vars\s*\.|github\s*\.\s*token|python|pip|curl|gh ", texto, re.IGNORECASE), texto
    # Só o rodar chama as IAs; os jobs são os conhecidos.
    assert set(jobs) == {"conferir", "rodar", "classificacao", "so_gravar_fora_da_main", "gravar"}


# "1; x", "7 fora" e "fora 7" separam o ^[0-9]+$ das regex frouxas (^[0-9]+, [0-9]+$, [0-9]): MOT-473, achado 35 da
# revisão da #142.
@pytest.mark.parametrize("classificou", ["1", "7", "5", "fora; rm -rf /", "1; x", "7 fora", "fora 7"])
def test_o_job_da_classificacao_sai_vermelho(jobs, rodar_bash, classificou):
    feito = rodar_bash(jobs["classificacao"]["steps"][0]["run"], {"CLASSIFICOU": classificou})
    assert feito.codigo == 1
    assert feito.chamadas == []
    assert "::error::A classificação falhou" in feito.log
    if not classificou.isdigit():
        assert classificou not in feito.log and "fora do formato" in feito.log


_AVISO_DO_INTERRUPTOR = ('A variável GEO_CLASSIFICAR não é "true" nem "false": a classificação fica desligada nesta '
                         'execução.')


@pytest.mark.parametrize("interruptor", ["True", " true", "true ", "TRUE", "1", "sim-ligar"])
def test_valor_quase_certo_no_interruptor_avisa_sem_repetir_o_valor(rodar_o_passo, interruptor):
    # Achado 20 da revisão da #115: desligado, com aviso no log e no resumo. O aviso e o resumo não repetem o valor,
    # comparados linha a linha (MOT-473: a checagem por trecho pulava " true" e "true ", e um aviso que mostrasse o
    # valor só com espaço nas pontas passava). O log do passo no GitHub mostra o valor, sim, no eco do bloco env, que
    # o runner imprime antes do bash; é vars, não segredo (achado 35 da revisão da #142).
    feito = rodar_o_passo(0, 0, interruptor)
    assert feito.codigo == 0
    assert [("classificar" if "classificar_rodada" in l else "rodada") for l in feito.chamadas] == ["rodada"]
    assert feito.log.splitlines() == [f"::warning::{_AVISO_DO_INTERRUPTOR}"]
    assert feito.resumo.splitlines() == [_AVISO_DO_INTERRUPTOR,
                                         "Rodada terminou com o código 0. A leitura está no app."]
    assert feito.saida.splitlines() == ["codigo=0", "classificou=0"]


@pytest.mark.parametrize("interruptor", ["", "false", "true"])
def test_desligado_de_proposito_ou_ligado_nao_avisa(rodar_o_passo, interruptor):
    feito = rodar_o_passo(0, 0, interruptor)
    assert "GEO_CLASSIFICAR" not in feito.log + feito.resumo


# --- MOT-473: os achados 45 e 40 da revisão da #111 ---

_RESUMO_DA_RODADA = "Rodada terminou com o código {}. A leitura está no app."
_JA_NO_BANCO_LOG = ("::notice::A rodada do dia já está no banco: nada foi coletado. Para coletar de novo, dispare à mão "
                    "com sufixo na rodada.")
_JA_NO_BANCO_RESUMO = ("A rodada do dia já está no banco: nada foi coletado. Para coletar de novo, dispare à mão com "
                       "sufixo na rodada (por exemplo, AAAA-MM-DD-b).")
_PARCIAL = "Rodada parcial: parte das perguntas ficou sem resposta (ver o log do passo)."


@pytest.mark.parametrize("interruptor", ["", "true"])
@pytest.mark.parametrize(("rodada", "codigo", "log", "resumo"), [
    (0, 0, [], []),
    # 3: o dia já está no banco. Verde, sem classificar e sem "classificou" (achado 40: os mutantes N12, "exit 1" no
    # bloco, e N12b, sem o "exit 0", passavam nos testes da #111).
    (3, 0, [_JA_NO_BANCO_LOG], [_JA_NO_BANCO_RESUMO]),
    (5, 0, [f"::warning::{_PARCIAL}"], [_PARCIAL]),
    (1, 1, [], []),
    (2, 2, [], []),
    (7, 7, [], []),
])
def test_o_bash_do_passo_rodar_em_cada_codigo_da_coleta(rodar_o_passo, interruptor, rodada, codigo, log, resumo):
    # O bash real do passo, tirado do YAML, com o python falso devolvendo o código da coleta. A saída, o log, o
    # GITHUB_OUTPUT e o resumo são comparados inteiros: uma linha a mais (o valor do interruptor no output, uma leitura
    # de cliente no resumo) também não passa.
    feito = rodar_o_passo(rodada, 0, interruptor)
    classifica = interruptor == "true" and rodada != 3
    assert feito.codigo == codigo
    assert [("classificar" if "classificar_rodada" in l else "rodada") for l in feito.chamadas] == (
        ["rodada", "classificar"] if classifica else ["rodada"])
    assert feito.log.splitlines() == log
    assert feito.saida.splitlines() == [f"codigo={rodada}"] + ([] if rodada == 3 else ["classificou=0"])
    assert feito.resumo.splitlines() == ([_RESUMO_DA_RODADA.format(rodada)]
                                         + (["Classificação terminou com o código 0."] if classifica else [])
                                         + resumo)


_SEM_SUFIXO = ("Limite sem sufixo na rodada: teste parcial precisa de sufixo (por exemplo, AAAA-MM-DD-teste). "
               "Nada foi coletado.")


@pytest.mark.parametrize(("limite", "rodada", "motores"), [
    ("1", "", ""),
    ("1", "2026-12-18", ""),
    ("0", "2026-12-18", ""),
    ("1", "2026-12-18", "claude"),
    ("1", "2026-12-18-", ""),
    ("1", "2026-12-18-abcdefghijklm", ""),  # sufixo de 13: fora do formato de rodadas.conferir_rodada
    ("1", "teste", ""),
])
def test_limite_sem_sufixo_na_rodada_sai_com_2_sem_chamar_as_ias(rodar_o_dia, temporaria, limite, rodada, motores):
    # Achado 45: com limite e sem sufixo, uma resposta basta para o dia contar como coletado, e a agendada desse dia
    # não coleta o resto. Recusado no passo "dia" (MOT-474) antes de qualquer python, com a mensagem no log e no resumo;
    # sem "coletar" no output, o passo pago não roda, e sem o arquivo de argumentos ele não teria o que rodar.
    feito = rodar_o_dia(0, LIMITE=limite, RODADA=rodada, MOTORES=motores)
    assert feito.codigo == 2
    assert feito.chamadas == []
    assert feito.log.splitlines() == [f"::error::{_SEM_SUFIXO}"]
    assert feito.resumo.splitlines() == [_SEM_SUFIXO]
    assert feito.saida == ""
    assert list(temporaria.iterdir()) == []


@pytest.mark.parametrize(("entradas", "argumentos"), [
    ({"LIMITE": "1", "RODADA": "2026-12-18-teste"}, "--limite 1 --rodada 2026-12-18-teste"),
    ({"LIMITE": "1", "RODADA": "2026-12-18-b", "MOTORES": "claude"}, "--limite 1 --rodada 2026-12-18-b --motor claude"),
    # Motor sem sufixo continua aceito (decisão do Felipe de 18/12/2026: "Só LIMITE").
    ({"MOTORES": "claude"}, "--motor claude"),
    ({"MOTORES": "claude gemini", "RODADA": "2026-12-18"}, "--rodada 2026-12-18 --motor claude --motor gemini"),
    ({"RODADA": "2026-12-18"}, "--rodada 2026-12-18"),
])
def test_limite_com_sufixo_e_motor_sem_sufixo_coletam(rodar_o_passo, entradas, argumentos):
    feito = rodar_o_passo(0, 0, "", **entradas)
    assert feito.codigo == 0
    # O "dia" simula com os argumentos, sem --apply; o pago roda os mesmos, com --apply no fim (MOT-474).
    assert feito.dia.chamadas == [f"-m motim_crawler.geo rodada --dados saida_geo {argumentos}"]
    assert feito.chamadas == [f"-m motim_crawler.geo rodada --dados saida_geo {argumentos} --apply"]
    assert _SEM_SUFIXO not in feito.log + feito.resumo + feito.dia.log + feito.dia.resumo


# --- MOT-474: os achados 35 e 30 da revisão da #111 ---

_JA_NO_BANCO_DIA = [_JA_NO_BANCO_LOG]


def test_o_dia_nao_tem_segredo_nem_variavel_e_o_pago_nao_le_entrada_do_disparo(jobs):
    # Achado 35: o pulo sai do passo pago. O "dia" recebe só as entradas do disparo, o que o conferir devolve e a origem
    # do cadastro, comparado inteiro; o pago, só as 4 chaves, o interruptor e a origem do cadastro. Nenhum "if" no dia:
    # ele roda sempre que o job roda.
    dia, pago = _passo(jobs["rodar"], "dia"), _passo(jobs["rodar"], "rodar")
    assert dia["env"] == ENV_DO_DIA
    assert pago["env"] == ENV_DO_PAGO
    assert set(dia) == {"name", "id", "env", "run"}
    texto = yaml.safe_dump(dia, allow_unicode=True)
    assert not re.search(r"secrets|vars\s*\.|github\s*\.\s*token", texto, re.IGNORECASE), texto
    # O "dia" é o único passo que escreve "coletar=" no job, e o pago lê os argumentos só do arquivo dele.
    escrevem = [p.get("id") for p in _passos(jobs["rodar"]) if "coletar=" in p.get("run", "")]
    assert escrevem == ["dia"]
    assert "$RUNNER_TEMP/geo-argumentos" in dia["run"] and "$RUNNER_TEMP/geo-argumentos" in pago["run"]
    assert not re.search(r"MARCA|MOTORES|LIMITE|RODADA|EVENTO|AGENDA|JA_COLETADAS", pago["run"])


def test_todo_passo_que_le_chave_de_ia_ou_confere_a_chave_tem_o_if_do_dia(jobs):
    # O mutante que tira o "if" do passo pago (ou do da chave) morre aqui e no teste da ordem acima; um passo pago novo
    # sem o "if" também. Os outros passos do job não leem chave e não chamam as IAs.
    for passo in _passos(jobs["rodar"]):
        lidos = _segredos_citados(yaml.safe_dump(passo, allow_unicode=True)) & set(CHAVES_IA)
        if lidos or "conferir-chave" in passo.get("run", "") or "--apply" in passo.get("run", ""):
            assert passo.get("if") == IF_DO_PASSO_PAGO, passo.get("name")


def test_dia_ja_coletado_nao_deixa_o_pago_rodar(rodar_o_dia, temporaria):
    # Achado 35: o 3 da simulação vira "coletar=nao", verde, sem arquivo de argumentos; e com o "if" exato do passo
    # pago e do da chave (teste acima), nenhum dos dois roda. A simulação não leva --apply.
    feito = rodar_o_dia(3, JA_COLETADAS="1:2026-12-17", EVENTO="schedule", AGENDA="17 15 * * *")
    assert feito.codigo == 0
    assert feito.chamadas == ["-m motim_crawler.geo rodada --dados saida_geo --agenda 17 15 * * * --ja-coletadas "
                              "1:2026-12-17"]
    assert feito.saida.splitlines() == ["coletar=nao"]
    assert feito.log.splitlines() == _JA_NO_BANCO_DIA
    assert feito.resumo.splitlines() == [_JA_NO_BANCO_RESUMO]
    assert list(temporaria.iterdir()) == []


def test_dia_por_coletar_deixa_os_argumentos_para_o_pago(rodar_o_passo):
    # A lista do conferir tem espaço e chega ao pago como um argumento só, e o cron da agenda também.
    feito = rodar_o_passo(0, 0, "", JA_COLETADAS="1:2026-12-16 1:2026-12-17", EVENTO="schedule",
                          AGENDA="17 15 * * *")
    esperado = ("[-m][motim_crawler.geo][rodada][--dados][saida_geo][--agenda][17 15 * * *]"
                "[--ja-coletadas][1:2026-12-16 1:2026-12-17]")
    assert feito.dia.argumentos == [esperado]
    assert feito.argumentos == [esperado + "[--apply]"]
    # A reserva com o dia por coletar avisa que o agendador externo não coletou (MOT-456).
    assert (feito.dia.codigo, feito.dia.log.splitlines(), feito.dia.resumo.splitlines()) == (
        0, [f"::warning::{_RESERVA_COLETA}"], [_RESERVA_COLETA])
    assert feito.codigo == 0


@pytest.mark.parametrize("codigo", [1, 2, 4, 5, 7, 127])
def test_dia_com_outro_codigo_fica_vermelho_sem_argumentos(rodar_o_dia, temporaria, codigo):
    feito = rodar_o_dia(codigo)
    assert feito.codigo == codigo
    assert feito.saida == "" and list(temporaria.iterdir()) == []
    assert feito.log.splitlines() == [f"::error::A conferência do dia terminou com o código {codigo}: nada foi "
                                      "coletado (ver o log deste passo)."]


@pytest.mark.parametrize("conteudo", [None, b"", b"--apply\0", b"--dados\0outra\0", b"--dados\0"])
def test_o_pago_sem_os_argumentos_do_dia_para_antes_das_ias(jobs, rodar_bash, temporaria, conteudo):
    # Sem o arquivo, ou com ele fora do formato, o pago não chama o python: coletar sem a lista de dias já coletados
    # pagaria o dia de novo.
    if conteudo is not None:
        (temporaria / "geo-argumentos").write_bytes(conteudo)
    feito = rodar_bash(_passo(jobs["rodar"], "rodar")["run"],
                       {"GEO_CLASSIFICAR": "true", "RUNNER_TEMP": temporaria.as_posix()})
    assert feito.codigo == 1
    assert feito.chamadas == []
    assert feito.saida == ""
    # A mensagem diz qual das duas guardas parou: sem o arquivo, a de cima; com ele fora do formato, a de baixo.
    erros = [l for l in feito.log.splitlines() if l.startswith("::error::")]
    assert erros == (['::error::Faltam os argumentos do passo "dia": nada foi coletado.'] if conteudo is None
                     else ['::error::Argumentos do passo "dia" fora do formato: nada foi coletado.'])


def _conferir(jobs, rodar_bash, codigo: int, lista: str) -> _Execucao:
    return rodar_bash(_passo(jobs["conferir"], "conferir")["run"],
                      {"CODIGO_PYTHON": str(codigo), "SAIDA_PYTHON": lista})


_CONTAGEM = "Conferência do banco: marca e dia já coletados (rodada sem sufixo) nos últimos 8 dias: {}."


@pytest.mark.parametrize(("lista", "quantas"), [("", 0), ("1:2026-12-17", 1),
                                                ("1:2026-12-16 1:2026-12-17 2:2026-12-17", 3)])
def test_o_conferir_escreve_so_a_contagem_no_resumo(jobs, rodar_bash, lista, quantas):
    # Achado 30: a lista vazia e a lista lida ficam distinguíveis no resumo, que é público: só o número, nunca a marca.
    feito = _conferir(jobs, rodar_bash, 0, lista)
    assert feito.codigo == 0
    assert feito.saida.splitlines() == [f"ja_coletadas={lista}", "leu=sim"]
    assert feito.resumo.splitlines() == [_CONTAGEM.format(quantas)]
    assert "motim" not in feito.resumo and "beta" not in feito.resumo


@pytest.mark.parametrize(("codigo", "lista"), [(1, ""), (7, ""), (0, "lixo fora do formato")])
def test_o_conferir_sem_leitura_avisa_e_nao_conta(jobs, rodar_bash, codigo, lista):
    feito = _conferir(jobs, rodar_bash, codigo, lista)
    assert feito.codigo == 0 and feito.saida == ""
    assert feito.resumo.splitlines() == ["Não deu para ler no banco os dias já coletados: a coleta segue sem essa "
                                         "conferência."]


def test_a_janela_do_resumo_e_a_do_banco():
    # O "8" do resumo é a JANELA_JA_COLETADAS de banco.py: mudar uma sem a outra quebra aqui.
    from motim_crawler.geo import banco

    assert _CONTAGEM.format(0) == ("Conferência do banco: marca e dia já coletados (rodada sem sufixo) nos últimos "
                                   f"{banco.JANELA_JA_COLETADAS} dias: 0.")


# --- reentrega da #153: os achados 55, 50, 30 e 25 da revisão ---

# As variáveis que o run do passo pago pode ler: as 4 chaves e o interruptor chegam pelo env (comparado inteiro acima),
# os arquivos do runner e as variáveis locais do próprio bash. Ler o evento do disparo ($GITHUB_EVENT_PATH), um env do
# job ou qualquer outra variável não passa (achado 55, mutantes B01 e B23).
_VARIAVEIS_DO_PAGO = frozenset({"GEO_CLASSIFICAR", "RUNNER_TEMP", "GITHUB_OUTPUT", "GITHUB_STEP_SUMMARY",
                                "argumentos", "codigo", "classificou"})


def test_o_pago_le_so_a_lista_fechada_de_variaveis(jobs):
    pago = _passo(jobs["rodar"], "rodar")
    run = "\n".join(_linhas_de_run(pago["run"]))
    citadas = set(re.findall(r"\$\{?#?([A-Za-z_][A-Za-z0-9_]*)", run))
    assert citadas == _VARIAVEIS_DO_PAGO, citadas ^ _VARIAVEIS_DO_PAGO
    # Nada do evento nem das entradas, por nenhum caminho: arquivo do evento, expressão ou ferramenta que o leia.
    texto = yaml.safe_dump(pago, allow_unicode=True)
    assert not re.search(r"github_event|github\s*\.\s*event|inputs|\bjq\b|\bcat\b|\bsource\b|\beval\b", texto,
                         re.IGNORECASE), texto
    # Os comandos que o pago roda são só estes: o python do pool, o do classificador e os echo/mapfile do bash.
    pythons = [l for l in _linhas_de_run(pago["run"]) if re.search(r"\bpython", l)]
    assert pythons == ['python -m motim_crawler.geo rodada "${argumentos[@]}" --apply',
                       "python -m motim_crawler.geo.classificar_rodada classificar --dados saida_geo --apply"]
    # Acima do passo, um env só, inteiro e sem expressão: de onde o python lê o projeto, no lugar do pip (MOT-538).
    # Mais nada no job rodar nem no topo do workflow (o topo já é lista fechada, sem "env").
    assert jobs["rodar"]["env"] == {"PYTHONPATH": "src"}


def test_o_arquivo_de_argumentos_so_e_escrito_pelo_dia_e_lido_pelo_pago(fluxo, jobs):
    # Achado 50 (mutante B08): um passo novo entre o "dia" e o pago que anexe ao arquivo uma --marca não conferida
    # passaria, porque o pago confere só os 2 primeiros itens. A pasta temporária do runner (por qualquer nome:
    # RUNNER_TEMP, runner.temp ou o caminho _temp) só aparece nos dois passos, e cada um tem uma linha só com o arquivo,
    # comparada inteira: o "dia" o cria do zero (">", nunca ">>"), e o pago só o lê.
    # (MOT-538) A pasta temporária guarda também o cadastro privado. Os dois únicos outros usos dela, comparados
    # inteiros: a linha do passo "cadastro" e a origem declarada no env de quem lê o cadastro. O arquivo de argumentos
    # continua só no "dia" e no pago.
    padrao = re.compile(r"runner_temp|runner\s*\.\s*temp|_temp\b|geo-argumentos", re.IGNORECASE)
    for nome, job in jobs.items():
        for passo in _passos(job):
            aqui = (nome, passo.get("id"))
            if "geo-argumentos" in yaml.safe_dump(passo, allow_unicode=True):
                assert aqui in (("rodar", "dia"), ("rodar", "rodar")), (nome, passo.get("name"))
            for chave, valor in passo.items():
                if chave == "env":
                    for variavel, texto in valor.items():
                        if padrao.search(str(texto)) or padrao.search(variavel):
                            assert (variavel, texto) == ("MOTIM_GEO_CADASTRO", ORIGEM_DO_CADASTRO), (nome, variavel)
                elif chave == "run":
                    for linha in _linhas_de_run(valor):
                        if padrao.search(linha) and aqui not in (("rodar", "dia"), ("rodar", "rodar")):
                            assert (passo.get("id"), linha) == ("cadastro", PASSO_DO_CADASTRO["run"]), (nome, linha)
                else:
                    assert not padrao.search(yaml.safe_dump(valor, allow_unicode=True)), (nome, passo.get("name"), chave)
    for chave in ("env", "outputs"):
        for nome, job in jobs.items():
            assert not padrao.search(yaml.safe_dump(job.get(chave) or {}, allow_unicode=True)), (nome, chave)
    dia = [l for l in _linhas_de_run(_passo(jobs["rodar"], "dia")["run"]) if padrao.search(l)]
    assert dia == ["printf '%s\\0' \"${argumentos[@]}\" > \"$RUNNER_TEMP/geo-argumentos\""]
    assert not padrao.search(str(jobs["rodar"]["environment"]))
    pago = [l for l in _linhas_de_run(_passo(jobs["rodar"], "rodar")["run"]) if padrao.search(l)]
    assert len(pago) == 1 and pago[0].startswith("mapfile -d '' -t argumentos < \"$RUNNER_TEMP/geo-argumentos\" || {")


def test_o_dia_fica_vermelho_se_nao_conseguir_gravar_os_argumentos(rodar_o_dia, tmp_path):
    # Achado 30 (mutante B02): sem o "set -e" depois do python, o printf que falha (pasta temporária ausente) deixava o
    # "coletar=sim" sair, e o pago parava sem o arquivo; com ele, o "dia" para vermelho e não escreve "coletar".
    feito = rodar_o_dia(0, RUNNER_TEMP=(tmp_path / "nao-existe").as_posix())
    assert feito.codigo != 0
    assert feito.saida == ""


# --- MOT-456: o disparo do agendador externo (Worker da Cloudflare, pasta agendador/) ---

_AGENDADA_RECUSADA = "Disparo do agendador externo com outra entrada: nada foi coletado."


def test_o_cron_do_disparo_externo_e_o_do_schedule(fluxo, jobs):
    # O AGENDA_DO_ARQUIVO do passo "dia" é o cron do schedule: se um mudar sem o outro, o disparo externo daria a
    # rodada de outra hora marcada. O do Worker é conferido contra os dois em test_geo_agendador_externo.
    gatilhos = fluxo.get("on", fluxo.get(True))
    (agenda,) = [item["cron"] for item in gatilhos["schedule"]]
    assert _passo(jobs["rodar"], "dia")["env"]["AGENDA_DO_ARQUIVO"] == agenda


def test_a_entrada_agendada_e_booleana_e_desligada_por_padrao(fluxo):
    entradas = fluxo.get("on", fluxo.get(True))["workflow_dispatch"]["inputs"]
    assert {chave: valor for chave, valor in entradas["agendada"].items() if chave != "description"} == {
        "type": "boolean", "required": False, "default": False}


def test_o_disparo_externo_passa_a_agenda_do_arquivo(rodar_o_passo):
    # O Worker dispara com agendada=true e nada mais: a rodada leva a data da hora marcada (MOT-445), como a agendada.
    feito = rodar_o_passo(0, 0, "", AGENDADA="true", JA_COLETADAS="1:2026-12-20")
    esperado = ("[-m][motim_crawler.geo][rodada][--dados][saida_geo][--agenda][17 15 * * *]"
                "[--ja-coletadas][1:2026-12-20]")
    assert feito.dia.argumentos == [esperado]
    assert feito.argumentos == [esperado + "[--apply]"]
    assert feito.codigo == 0


def test_o_disparo_externo_num_dia_ja_coletado_nao_deixa_o_pago_rodar(rodar_o_dia, temporaria):
    feito = rodar_o_dia(3, AGENDADA="true", JA_COLETADAS="1:2026-12-21")
    assert feito.codigo == 0
    assert feito.chamadas == ["-m motim_crawler.geo rodada --dados saida_geo --agenda 17 15 * * * --ja-coletadas "
                              "1:2026-12-21"]
    assert feito.saida.splitlines() == ["coletar=nao"]
    assert list(temporaria.iterdir()) == []


@pytest.mark.parametrize("entradas", [
    {"MARCA": "motim"},
    {"MOTORES": "claude"},
    {"LIMITE": "1", "RODADA": "2026-12-21-teste"},
    {"RODADA": "2026-12-20"},  # uma data escolhida por quem dispara não vale como hora marcada
    {"EVENTO": "schedule", "AGENDA": "17 15 * * *"},  # o schedule nunca traz a entrada; se trouxer, para
    {"AGENDADA": "True"},
    {"AGENDADA": "1"},
    {"AGENDADA": " true"},
])
def test_o_disparo_externo_com_outra_entrada_sai_com_2_sem_chamar_nada(rodar_o_dia, temporaria, entradas):
    feito = rodar_o_dia(0, **{"AGENDADA": "true", **entradas})
    assert feito.codigo == 2
    assert feito.chamadas == []
    assert feito.log.splitlines() == [f"::error::{_AGENDADA_RECUSADA}"]
    assert feito.resumo.splitlines() == [_AGENDADA_RECUSADA]
    assert feito.saida == "" and list(temporaria.iterdir()) == []


@pytest.mark.parametrize("agendada", ["", "false"])
def test_sem_a_entrada_agendada_o_disparo_manual_nao_leva_agenda(rodar_o_passo, agendada):
    # O disparo manual de sempre (e o schedule, em que a entrada vem vazia) não muda: sem --agenda, é o dia de hoje.
    feito = rodar_o_passo(0, 0, "", AGENDADA=agendada, RODADA="2026-12-18")
    assert feito.dia.chamadas == ["-m motim_crawler.geo rodada --dados saida_geo --rodada 2026-12-18"]
    assert _AGENDADA_RECUSADA not in feito.dia.log


# --- reentrega da #158 (MOT-456): o achado 4 e o aviso, decisões do Felipe de 21/12/2026 ---

_RESERVA_COLETA = "O agendador externo não coletou o dia: a execução agendada de reserva coleta agora."
_RESERVA_SEM_LEITURA = ("A execução agendada de reserva não leu o banco: nada foi coletado, para não pagar o dia duas "
                        "vezes.")


@pytest.mark.parametrize("leu", ["", "nao", "SIM", " sim"])
@pytest.mark.parametrize("lista", ["", "1:2026-12-20"])
def test_a_reserva_sem_leitura_do_banco_sai_vermelha_sem_chamar_nada(rodar_o_dia, temporaria, leu, lista):
    # Achado 4: com dois gatilhos por dia, a leitura que falhou faria a reserva pagar o pool de novo. "(a) Reserva
    # não paga": sem o "leu=sim" do conferir, a reserva para antes de qualquer python, vermelha.
    feito = rodar_o_dia(0, EVENTO="schedule", AGENDA="17 15 * * *", LEU=leu, JA_COLETADAS=lista)
    assert feito.codigo == 2
    assert feito.chamadas == []
    assert feito.log.splitlines() == [f"::error::{_RESERVA_SEM_LEITURA}"]
    assert feito.resumo.splitlines() == [_RESERVA_SEM_LEITURA]
    assert feito.saida == "" and list(temporaria.iterdir()) == []


@pytest.mark.parametrize("entradas", [{"AGENDADA": "true"}, {}, {"RODADA": "2026-12-21"}])
def test_sem_leitura_o_disparo_externo_e_o_manual_coletam_como_em_17_12(rodar_o_passo, entradas):
    # A regra de 17/12 continua fora da reserva: sem a lista, coleta. E só a reserva avisa.
    feito = rodar_o_passo(0, 0, "", LEU="", **entradas)
    assert feito.codigo == 0 and len(feito.chamadas) == 1
    assert _RESERVA_SEM_LEITURA not in feito.dia.log and _RESERVA_COLETA not in feito.dia.log + feito.dia.resumo


def test_a_reserva_com_o_dia_ja_coletado_nao_avisa(rodar_o_dia):
    feito = rodar_o_dia(3, EVENTO="schedule", AGENDA="17 15 * * *", JA_COLETADAS="1:2026-12-21")
    assert feito.saida.splitlines() == ["coletar=nao"]
    assert _RESERVA_COLETA not in feito.log + feito.resumo


@pytest.mark.parametrize(("codigo", "lista"), [(1, ""), (0, "lixo fora do formato")])
def test_o_conferir_sem_leitura_nao_diz_que_leu(jobs, rodar_bash, codigo, lista):
    feito = _conferir(jobs, rodar_bash, codigo, lista)
    assert "leu=" not in feito.saida


def test_o_rodar_recebe_o_leu_do_conferir(jobs):
    assert _passo(jobs["rodar"], "dia")["env"]["LEU"] == "${{ needs.conferir.outputs.leu }}"
    linhas = _linhas_de_run(_passo(jobs["rodar"], "dia")["run"])
    assert [l for l in linhas if "LEU" in l] == ['if [ "$EVENTO" = "schedule" ] && [ "$LEU" != "sim" ]; then']


# --- o cadastro privado das marcas (MOT-538) ---

def _nome_do_passo(passo: dict) -> str:
    return passo.get("id") or passo.get("name") or str(passo["uses"]).split("@")[0]


def test_o_passo_do_cadastro_e_o_mesmo_nos_tres_jobs_e_vem_antes_de_quem_le(jobs):
    for nome, job in jobs.items():
        passos = _passos(job)
        do_cadastro = [p for p in passos if p.get("id") == "cadastro" or "geo.alfinete" in yaml.safe_dump(p, allow_unicode=True)]
        if nome not in JOBS_COM_CADASTRO:
            assert do_cadastro == [], nome
            continue
        # Inteiro, e sem "if": o passo roda sempre, e a falha dele deixa o job vermelho ali.
        assert do_cadastro == [PASSO_DO_CADASTRO], nome
        onde = passos.index(PASSO_DO_CADASTRO)
        # Antes dele só o checkout, o setup-python e, no rodar, o aviso: nada que rode o projeto nem instale.
        antes = [_nome_do_passo(p) for p in passos[:onde]]
        esperado = ["actions/checkout", "actions/setup-python"]
        if nome == "rodar":
            esperado += ["Avisar que esta execução não grava no banco"]
        assert antes == esperado, (nome, antes)
        for passo in passos[:onde]:
            assert "motim_crawler" not in passo.get("run", ""), (nome, passo.get("name"))
            assert "python" not in passo.get("run", ""), (nome, passo.get("name"))
        # Nem antes nem depois dele nada instala: o que o pip baixa nunca roda ao lado do cadastro nem da chave.
        for passo in passos:
            assert not re.search(INSTALADOR, passo.get("run", "")), (nome, passo.get("name"))


def test_a_chave_de_leitura_do_cadastro_so_no_passo_do_cadastro_e_so_em_job_com_environment(fluxo, jobs):
    com_a_chave = [(caminho[1], fluxo["jobs"][caminho[1]]["steps"][caminho[3]].get("id"), caminho[4:])
                   for caminho, valor in _strings(fluxo) if SEGREDO_DO_CADASTRO in _segredos_citados(valor)]
    assert com_a_chave == [(nome, "cadastro", ("env", "GEO_CADASTRO_CHAVE")) for nome in JOBS_COM_CADASTRO]
    # A variável do passo não aparece em mais nenhum lugar, com a chave ou sem ela.
    assert sum("GEO_CADASTRO_CHAVE" in str(c[-1]) + v for c, v in _strings(fluxo)) == len(JOBS_COM_CADASTRO)
    # Nenhum job lê a chave sem environment: no nível do repositório, qualquer branch a leria.
    for nome in JOBS_COM_CADASTRO:
        assert jobs[nome]["environment"] == ENVIRONMENTS[nome], nome
    # O rodar tem as chaves das IAs e não a do banco: o environment dele não é o geo-banco, em ramo nenhum.
    assert "geo-banco" not in jobs["rodar"]["environment"]
    # E os jobs sem segredo seguem sem environment.
    assert "environment" not in jobs["classificacao"] and "environment" not in jobs["so_gravar_fora_da_main"]


def test_todo_passo_que_le_o_cadastro_declara_a_origem_e_so_eles(jobs):
    declaram, leem = set(), set()
    for nome, job in jobs.items():
        assert "MOTIM_GEO_CADASTRO" not in (job.get("env") or {}), nome
        for passo in _passos(job):
            aqui = (nome, _nome_do_passo(passo))
            if "MOTIM_GEO_CADASTRO" in (passo.get("env") or {}):
                assert passo["env"]["MOTIM_GEO_CADASTRO"] == ORIGEM_DO_CADASTRO, aqui
                declaram.add(aqui)
            # Lê o cadastro todo comando do GEO, menos o que cifra e decifra o artefato e o próprio passo do cadastro.
            comandos = re.findall(r"-m motim_crawler\.geo(\.\w+)?", passo.get("run", ""))
            if any(c not in (".artefato", ".alfinete") for c in comandos):
                leem.add(aqui)
            # Ninguém escreve a origem por outro caminho.
            assert "GITHUB_ENV" not in yaml.safe_dump(passo, allow_unicode=True), aqui
    assert leem == LEEM_O_CADASTRO
    assert declaram == LEEM_O_CADASTRO
    assert "GITHUB_ENV" not in _sem_comentarios(_texto())


_SEM_CADASTRO = "O job conferir não leu o cadastro das marcas: nada foi coletado."


@pytest.mark.parametrize("entradas", [
    {"EVENTO": "schedule", "AGENDA": "17 15 * * *"}, {"EVENTO": "schedule", "AGENDA": "17 15 * * *", "LEU": ""},
    {"AGENDADA": "true"}, {}, {"RODADA": "2026-12-21"}, {"MARCA": "acme"}, {"LEU": "", "JA_COLETADAS": ""},
], ids=["reserva", "reserva-sem-leitura", "externo", "manual", "manual-com-rodada", "manual-com-marca", "sem-lista"])
def test_o_conferir_que_nao_leu_o_cadastro_para_o_dia_em_todo_disparo(rodar_o_dia, temporaria, entradas):
    # A lista de dias já coletados vai por posição: sem o cadastro no conferir ela não existe, e a regra de 17/12
    # (sem a lista, o disparo manual coleta) pagaria de novo um dia que o banco já tem.
    feito = rodar_o_dia(0, CADASTRO_DO_CONFERIR="failure", **entradas)
    assert feito.codigo == 2
    assert feito.chamadas == []
    assert feito.log.splitlines() == [f"::error::{_SEM_CADASTRO}"]
    assert feito.resumo.splitlines() == [_SEM_CADASTRO]
    assert feito.saida == "" and list(temporaria.iterdir()) == []


@pytest.mark.parametrize("cadastro", ["success", "", "skipped", "cancelled", "FAILURE", "failure "])
def test_so_a_falha_do_cadastro_no_conferir_para_o_dia(jobs, rodar_o_dia, cadastro):
    # Fora da main o conferir é pulado e não devolve nada: a coleta segue, só com as marcas de config/geo.
    feito = rodar_o_dia(0, CADASTRO_DO_CONFERIR=cadastro)
    assert (feito.codigo, feito.saida) == (0, "coletar=sim\n"), feito.log
    assert _SEM_CADASTRO not in feito.log + feito.resumo
    # A conferência é a primeira coisa do passo: antes de ler o evento e de qualquer python.
    assert _linhas_de_run(_passo(jobs["rodar"], "dia")["run"])[0] == 'if [ "$CADASTRO_DO_CONFERIR" = "failure" ]; then'


def test_o_alfinete_entra_na_comparacao_do_calculo_com_o_topo(jobs):
    # O cadastro privado é função do alfinete: painel gravado com um alfinete e topo da main com outro são cálculos
    # diferentes, como com outro config/geo.
    linhas = _linhas_de_run(_passo(jobs["gravar"], "topo")["run"])
    assert ('alfinete() { gh api "repos/$GITHUB_REPOSITORY/contents/config/geo-cadastro.toml?ref=$1" --jq .sha; }'
            in linhas)
    assert 'e4="$(alfinete "$GITHUB_SHA")"' in linhas and 't4="$(alfinete "$topo")"' in linhas
    assert 'este="$e1 $e2 $e3 $e4"; do_topo="$t1 $t2 $t3 $t4"' in linhas
    formato = next(l for l in linhas if l.startswith('[[ "$este" =~ '))
    assert formato.count("[0-9a-f]{40}") == 4
