"""A rodada do monitor de GEO de ponta a ponta, pela CLI, com transporte falso."""

from __future__ import annotations

import io
import json
from dataclasses import replace
from pathlib import Path

import geo_falso as falso
import pytest

from motim_crawler.geo import coleta, leitura, rodadas
from motim_crawler.geo.__main__ import (SAIDA_ARGUMENTO, SAIDA_FALHA, SAIDA_OK, SAIDA_PARCIAL, SAIDA_SEM_CONFIGURAR,
                                        main)
from motim_crawler.geo.config import CAMINHO_PADRAO, carregar_config
from motim_crawler.geo.pool import carregar_pool
from motim_crawler.http import RespostaMalformada

RODADA = "2026-11-13"  # o dia do relógio fixo dos testes, em Brasília


@pytest.fixture
def ambiente(tmp_path: Path, monkeypatch: pytest.MonkeyPatch, relogio):
    """Pool sintético, pasta de dados vazia e as chaves falsas dos motores no ambiente."""
    falso.escrever_pool(tmp_path / "pools")
    for variavel in ("MOTIM_ANTHROPIC_TOKEN", "MOTIM_OPENAI_TOKEN", "MOTIM_PERPLEXITY_TOKEN", "MOTIM_GEMINI_TOKEN"):
        monkeypatch.setenv(variavel, falso.CHAVE_FALSA)
    esperas: list[float] = []

    def rodar(*argumentos: str, transporte=None):
        # Sem --motor a rodada usa os motores ligados no repositório, que mudam com o tempo: o teste fixa o Claude.
        if argumentos[0] == "rodada" and "--motor" not in argumentos:
            argumentos = (*argumentos, "--motor", "claude")
        saida, erro = io.StringIO(), io.StringIO()
        codigo = main([argumentos[0], "--pools", str(tmp_path / "pools"), "--dados", str(tmp_path / "dados"),
                       *argumentos[1:]], transporte=transporte or falso.TransporteGeoFalso(), relogio=relogio,
                      saida=saida, erro=erro, dormir=esperas.append)
        return codigo, saida.getvalue(), erro.getvalue()

    rodar.dados = tmp_path / "dados"
    rodar.pools = tmp_path / "pools"
    rodar.esperas = esperas
    return rodar


def test_sem_apply_nada_e_chamado_nem_gravado(ambiente):
    codigo, saida, _ = ambiente("rodada")
    assert codigo == SAIDA_OK and "2 chamadas a fazer" in saida and "simulação" in saida
    assert f"rodada {RODADA}" in saida and not ambiente.dados.exists()


def test_rodada_grava_uma_linha_por_resposta_e_a_retomada_so_faz_o_que_falta(ambiente):
    transporte = falso.TransporteGeoFalso(claude=[falso.claude(), falso.erro(418)])
    codigo, saida, erro = ambiente("rodada", "--apply", transporte=transporte)
    assert codigo == SAIDA_PARCIAL and "gravadas 1 de 2" in saida and "1 perguntas ficaram sem resposta" in erro

    linhas, ilegiveis = rodadas.ler_rodada(ambiente.dados, RODADA)
    assert ilegiveis == 0 and len(linhas) == 1
    linha = linhas[0]
    assert (linha["marca"], linha["motor"], linha["origem"], linha["v"]) == ("acme", "claude", "api", 1)
    assert linha["prompt"]["texto"] and linha["modelo_pedido"] == linha["modelo"] == "claude-sonnet-5-5"
    assert linha["coletado_em"] == "2026-11-13T12:00:00Z" and len(linha["config_versao"]) == 12
    assert (linha["custo_usd"], linha["custo_origem"], linha["tentativas"]) == (pytest.approx(0.034), "estimado", 1)
    assert linha["cru"]["content"] and "mencoes" not in linha

    # Repetir a rodada chama só a pergunta que falhou.
    transporte = falso.TransporteGeoFalso(claude=[falso.claude("Sem marca nenhuma.", citadas=())])
    codigo, saida, _ = ambiente("rodada", "--apply", transporte=transporte)
    assert codigo == SAIDA_OK and "1 chamadas a fazer, 1 já gravadas" in saida and transporte.chamadas("claude") == 1
    codigo, saida, _ = ambiente("rodada", "--apply")
    assert codigo == SAIDA_OK and "0 chamadas a fazer, 2 já gravadas" in saida


def test_transitorio_tem_nova_tentativa_e_erro_de_conta_para_o_motor(ambiente):
    transporte = falso.TransporteGeoFalso(
        claude=[falso.erro(429, "rate_limit_error", **{"retry-after": "3"}), falso.FalhaRede("TimeoutError"),
                falso.claude(), falso.claude()],
        chatgpt=[falso.erro(401, "invalid_api_key")])
    codigo, saida, erro = ambiente("rodada", "--apply", "--motor", "claude", "--motor", "chatgpt",
                                   "--config", str(_config_em_serie(ambiente.pools.parent)), transporte=transporte)
    # O Claude gravou tudo, mas o ChatGPT não rodou: a rodada é falha, e não parcial.
    assert codigo == SAIDA_FALHA and "gravadas 2 de 4" in saida
    assert "motor sem nenhuma resposta na rodada: chatgpt" in erro
    # A espera pedida pela API e depois a espera crescente; o ChatGPT parou na primeira recusa da chave.
    assert ambiente.esperas == [3.0, 8.0]
    assert transporte.chamadas("chatgpt") == 1 and "motor parado: chatgpt: HTTP 401 invalid_api_key" in erro
    linhas, _ = rodadas.ler_rodada(ambiente.dados, RODADA)
    assert sorted((l["motor"], l["tentativas"]) for l in linhas) == [("claude", 1), ("claude", 3)]


def _config_em_serie(pasta: Path) -> Path:
    """A configuração do repositório com uma pergunta por vez, para a ordem das respostas falsas valer."""
    from motim_crawler.geo.config import CAMINHO_PADRAO
    caminho = pasta / "geo.toml"
    caminho.write_text(CAMINHO_PADRAO.read_text(encoding="utf-8").replace("paralelo = 4", "paralelo = 1"),
                       encoding="utf-8")
    return caminho


def test_transitorio_que_nao_passa_deixa_a_pergunta_sem_linha(ambiente):
    transporte = falso.TransporteGeoFalso(claude=[falso.erro(503)] * 3)
    codigo, _, erro = ambiente("rodada", "--apply", "--limite", "1", transporte=transporte)
    assert codigo == SAIDA_FALHA and "ficaram sem resposta" in erro
    assert rodadas.ler_rodada(ambiente.dados, RODADA) == ([], 0)


def test_chave_ausente_argumento_ruim_e_rodada_invalida(ambiente, monkeypatch):
    assert ambiente("rodada", "--limite", "0")[0] == SAIDA_ARGUMENTO
    assert ambiente("rodada", "--motor", "copilot")[0] == SAIDA_ARGUMENTO
    codigo, _, erro = ambiente("rodada", "--rodada", "../fora")
    assert codigo == SAIDA_ARGUMENTO and "rodada inválida" in erro
    monkeypatch.delenv("MOTIM_ANTHROPIC_TOKEN")
    codigo, _, erro = ambiente("rodada", "--apply")
    assert codigo == SAIDA_SEM_CONFIGURAR and "MOTIM_ANTHROPIC_TOKEN" in erro and falso.CHAVE_FALSA not in erro


def test_os_quatro_motores_gravam_na_mesma_forma_e_o_resumo_conta_a_presenca(ambiente):
    transporte = falso.TransporteGeoFalso(
        claude=[falso.claude("A Rival lidera o mercado.", resultados=(("https://rival.example/", "Rival"),),
                             citadas=("https://rival.example/",))],
        chatgpt=[falso.chatgpt()], perplexity=[falso.perplexity()], gemini=[falso.gemini(com_busca=False)])
    codigo, saida, _ = ambiente("rodada", "--apply", "--limite", "1", "--motor", "claude", "--motor", "chatgpt",
                                "--motor", "perplexity", "--motor", "gemini", transporte=transporte)
    assert codigo == SAIDA_OK and "gravadas 4 de 4" in saida and "1 sem busca" in saida

    linhas, _ = rodadas.ler_rodada(ambiente.dados, RODADA)
    assert {l["motor"] for l in linhas} == {"claude", "chatgpt", "perplexity", "gemini"}
    assert len({tuple(sorted(l)) for l in linhas}) == 1  # as mesmas chaves em todos os motores
    por_motor = {l["motor"]: l for l in linhas}
    assert por_motor["perplexity"]["custo_origem"] == "api" and por_motor["perplexity"]["custo_usd"] == 0.0042

    pool = carregar_pool(ambiente.pools / "acme.toml")
    celulas, sem_pool, ilegiveis = leitura.celulas_da_rodada(ambiente.dados, RODADA, {"acme": pool})
    placar = leitura.placar(celulas)
    assert (sem_pool, ilegiveis, placar.respostas, placar.mencionada, placar.citada) == (0, 0, 4, 3, 2)
    assert placar.sem_busca == 1 and placar.concorrentes == (("Rival", 1),)

    codigo, saida, _ = ambiente("resumo")
    assert codigo == SAIDA_OK and f"rodada {RODADA}: 4 linhas" in saida
    assert "claude: respostas 1; marca no texto 0/1 (0%)" in saida
    assert "chatgpt: respostas 1; marca no texto 1/1 (100%)" in saida and "concorrentes no texto: Rival 1" in saida
    assert ambiente("validar")[0] == SAIDA_OK
    assert ambiente("resumo", "--dados", str(ambiente.dados / "vazia"))[0] == SAIDA_FALHA


def test_linha_cortada_no_arquivo_e_contada_e_nao_cola_na_proxima(tmp_path: Path):
    gravador = rodadas.Gravador(tmp_path, RODADA)
    gravador.gravar({"marca": "acme", "prompt_id": "acme-01", "motor": "claude", "texto": "ação"})
    with gravador.caminho.open("ab") as arquivo:
        arquivo.write(b'{"marca": "acme", "prompt_id": "acme-02", "mot')  # processo morto no meio da linha
    gravador.gravar({"marca": "acme", "prompt_id": "acme-02", "motor": "claude"})
    gravador.caminho.open("a", encoding="utf-8").write(json.dumps({"marca": "acme"}) + "\n")

    linhas, ilegiveis = rodadas.ler_rodada(tmp_path, RODADA)
    assert [rodadas.chave(l) for l in linhas] == [("acme", "acme-01", "claude"), ("acme", "acme-02", "claude")]
    assert ilegiveis == 2 and linhas[0]["texto"] == "ação"
    assert rodadas.listar_rodadas(tmp_path) == [RODADA] and leitura.ultima_rodada(tmp_path) == RODADA
    with pytest.raises(rodadas.ErroRodada):
        rodadas.arquivo_da_rodada(tmp_path, "2026-11-13/../x")


@pytest.mark.parametrize("nome", ["2026-12-16\n", "\u0662\u0660\u0662\u0666-12-16", "2026-12-16-b\n", " 2026-12-16"])
def test_nome_de_rodada_e_inteiro_e_so_ascii(nome):
    with pytest.raises(rodadas.ErroRodada):
        rodadas.conferir_rodada(nome)


# --- Achados da revisão da PR (15/12/2026) -----------------------------------


def test_motor_ou_marca_repetido_no_pedido_nao_dobra_as_chamadas(ambiente):
    _, saida, _ = ambiente("rodada", "--motor", "claude", "--motor", "claude")
    assert "2 chamadas a fazer" in saida
    _, saida, _ = ambiente("rodada", "--marca", "acme", "--marca", "acme")
    assert "2 chamadas a fazer" in saida


def test_motor_pedido_sem_secao_na_configuracao_e_erro_de_argumento(ambiente):
    from motim_crawler.geo.config import CAMINHO_PADRAO
    caminho = ambiente.pools.parent / "sem_gemini.toml"
    caminho.write_text(CAMINHO_PADRAO.read_text(encoding="utf-8").split("[motores.gemini]")[0], encoding="utf-8")
    codigo, saida, erro = ambiente("rodada", "--motor", "gemini", "--config", str(caminho))
    # Antes o motor pedido sumia e a rodada caía, calada, nos motores ligados.
    assert codigo == SAIDA_ARGUMENTO and "motor sem seção na configuração: gemini" in erro and "chamadas" not in saida


def test_cota_vencida_para_o_motor_e_motor_mudo_deixa_a_rodada_em_falha(ambiente, monkeypatch):
    monkeypatch.setattr(coleta, "FALHAS_SEGUIDAS_MAX", 1)
    cota = falso.erro(429, "RESOURCE_EXHAUSTED", "You exceeded your current quota")
    transporte = falso.TransporteGeoFalso(claude=[falso.claude(), falso.claude()], gemini=[cota] * 3)
    codigo, saida, erro = ambiente("rodada", "--apply", "--motor", "claude", "--motor", "gemini",
                                   "--config", str(_config_em_serie(ambiente.pools.parent)), transporte=transporte)
    # A primeira pergunta esgota as três tentativas; a segunda nem sai, porque o motor parou.
    assert transporte.chamadas("gemini") == 3 and "motor parado: gemini: 1 perguntas seguidas sem resposta" in erro
    assert "motor sem nenhuma resposta na rodada: gemini" in erro
    assert codigo == SAIDA_FALHA and "gravadas 2 de 4" in saida


def test_chamada_cobrada_sem_resposta_aparece_no_balanco(ambiente):
    transporte = falso.TransporteGeoFalso(claude=[falso.claude("  ", citadas=())])
    codigo, saida, _ = ambiente("rodada", "--apply", "--limite", "1", transporte=transporte)
    assert codigo == SAIDA_FALHA and "chamadas cobradas que não viraram resposta: US$ 0.0340" in saida


def test_recusa_fica_fora_do_denominador_linha_repetida_conta_uma_vez_e_a_rodada_do_dia_vence(ambiente):
    recusa = falso.claude("", stop="refusal", resultados=(), citadas=(), buscas=0)
    transporte = falso.TransporteGeoFalso(claude=[falso.claude(), recusa])
    codigo, _, _ = ambiente("rodada", "--apply", "--config", str(_config_em_serie(ambiente.pools.parent)),
                            transporte=transporte)
    assert codigo == SAIDA_OK
    arquivo = rodadas.arquivo_da_rodada(ambiente.dados, RODADA)
    primeira = arquivo.read_text(encoding="utf-8").splitlines()[0]
    # A mesma chave de novo, agora sem a marca no texto: vale a primeira linha, que tem a marca.
    repetida = json.loads(primeira) | {"texto": "Sem marca nenhuma."}
    with arquivo.open("a", encoding="utf-8") as destino:
        destino.write(json.dumps(repetida, ensure_ascii=False) + "\n")
    # A rodada de conferência, com sufixo, não toma o lugar da rodada do mesmo dia no resumo.
    rodadas.arquivo_da_rodada(ambiente.dados, f"{RODADA}-teste").write_text(primeira + "\n", encoding="utf-8")
    assert leitura.ultima_rodada(ambiente.dados) == RODADA
    # A ordem do arquivo fica: a primeira pergunta continua na frente.
    celulas, _, _ = leitura.celulas_da_rodada(ambiente.dados, RODADA, {"acme": carregar_pool(ambiente.pools / "acme.toml")})
    assert [c.linha["prompt_id"] for c in celulas] == ["acme-01", "acme-02"]

    _, saida, _ = ambiente("resumo")
    # Três linhas no arquivo, duas chaves; a recusa não é "a marca não aparece".
    assert f"rodada {RODADA}: 2 linhas" in saida
    assert "claude: respostas 1; marca no texto 1/1 (100%)" in saida and "recusadas 1" in saida


def test_rodada_de_sufixo_de_um_dia_mais_novo_vence_a_rodada_pura_de_um_dia_anterior(ambiente):
    for nome in ("2026-11-13", "2026-11-14-conf"):
        arquivo = rodadas.arquivo_da_rodada(ambiente.dados, nome)
        arquivo.parent.mkdir(parents=True, exist_ok=True)
        arquivo.write_text("", encoding="utf-8")
    assert leitura.ultima_rodada(ambiente.dados) == "2026-11-14-conf"


def test_resposta_cobrada_sem_texto_tambem_para_o_motor(ambiente, monkeypatch):
    monkeypatch.setattr(coleta, "FALHAS_SEGUIDAS_MAX", 1)
    transporte = falso.TransporteGeoFalso(claude=[falso.claude("  ", citadas=())])
    codigo, _, erro = ambiente("rodada", "--apply", "--config", str(_config_em_serie(ambiente.pools.parent)),
                               transporte=transporte)
    # A segunda pergunta nem sai: a primeira foi cobrada e veio vazia.
    assert codigo == SAIDA_FALHA and transporte.chamadas("claude") == 1
    # O log é público: só o tipo, sem o detalhe da última falha (que vai inteiro na linha de falha, ao banco).
    assert "motor parado: claude: 1 perguntas seguidas sem resposta\n" in erro and "a última" not in erro


def test_o_log_da_falha_nao_leva_a_mensagem_da_api(ambiente):
    # Um 400 cuja mensagem ecoa a pergunta: o log (público no Actions) leva só "HTTP 400 <tipo>", e o detalhe inteiro
    # fica na linha de falha, que vai cifrada ao banco.
    eco = "ECO-DA-PERGUNTA-NA-MENSAGEM-DA-API"
    transporte = falso.TransporteGeoFalso(claude=[falso.claude(), falso.erro(400, "invalid_request_error", eco)])
    codigo, saida, erro = ambiente("rodada", "--apply", transporte=transporte)
    # O 400 para o motor (erro que não é passageiro): a rodada fica vermelha, e as duas linhas do log levam só o tipo.
    assert codigo == SAIDA_FALHA and ": HTTP 400 invalid_request_error\n" in saida
    assert "motor parado: claude: HTTP 400 invalid_request_error\n" in erro
    assert eco not in saida and eco not in erro
    falhas, _ = rodadas.ler_falhas(ambiente.dados, RODADA)
    assert len(falhas) == 1 and eco in falhas[0]["detalhe"]


@pytest.mark.parametrize("motivo, tipo", [
    ("HTTP 400 invalid_request_error: a pergunta ecoada pela API", "HTTP 400 invalid_request_error"),
    ("HTTP 429 RESOURCE_EXHAUSTED [cota: GenerateRequestsPerDay (limite 50)] (3 tentativas)",
     "HTTP 429 RESOURCE_EXHAUSTED"),
    ("motor parado nesta rodada: 3 perguntas seguidas sem resposta; a última: HTTP 400: eco", "motor parado nesta rodada"),
    ("3 perguntas seguidas sem resposta; a última: resposta sem texto", "3 perguntas seguidas sem resposta"),
    ("erro interno: KeyError", "erro interno"),
    (": só detalhe", "sem tipo"),
    # Pré-revisão (MOT-418): sem ":", "[" nem ";", o campo do corpo de erro da API passava inteiro.
    ("HTTP 400 " + "x" * 80 + " pergunta do cliente ecoada", "HTTP 400 " + "x" * 51),
    ("parada TEXTO QUALQUER da API, com vírgula e ação", "parada TEXTO QUALQUER da API com v rgula e a o"),
    ("situação\nlinha nova", "situa o linha nova"),
])
def test_o_log_leva_so_o_tipo_da_falha(motivo, tipo):
    assert coleta.so_o_tipo(motivo) == tipo


def test_na_retomada_o_motor_que_ja_tinha_resposta_na_rodada_nao_e_mudo(ambiente):
    transporte = falso.TransporteGeoFalso(claude=[falso.claude(), falso.erro(503), falso.erro(503), falso.erro(503)])
    em_serie = str(_config_em_serie(ambiente.pools.parent))
    assert ambiente("rodada", "--apply", "--config", em_serie, transporte=transporte)[0] == SAIDA_PARCIAL
    # Só a pergunta que falta roda, e falha de novo: o estado da rodada é o mesmo, e o código também.
    codigo, _, erro = ambiente("rodada", "--apply", "--config", em_serie,
                               transporte=falso.TransporteGeoFalso(claude=[falso.erro(503)] * 3))
    assert codigo == SAIDA_PARCIAL and "motor sem nenhuma resposta" not in erro


def test_pergunta_sem_resposta_ganha_linha_no_arquivo_de_falhas_que_vai_ao_banco(ambiente):
    """Regra do Felipe (16/12/2026): tudo sempre é gravado no banco, inclusive erro e falta de crédito."""
    transporte = falso.TransporteGeoFalso(claude=[falso.erro(503)] * 3 + [falso.claude("  ", citadas=())],
                                          chatgpt=[falso.erro(401, "invalid_api_key")])
    codigo, saida, erro = ambiente("rodada", "--apply", "--motor", "claude", "--motor", "chatgpt",
                                   "--config", str(_config_em_serie(ambiente.pools.parent)), transporte=transporte)
    assert codigo == SAIDA_FALHA and "4 perguntas sem resposta registradas em 2026-11-13.falhas.jsonl" in saida
    assert rodadas.ler_rodada(ambiente.dados, RODADA) == ([], 0)  # nenhuma resposta, e a leitura não vê as falhas
    assert rodadas.listar_rodadas(ambiente.dados) == [] and rodadas.listar_falhas(ambiente.dados) == [RODADA]
    falhas, ilegiveis = rodadas.ler_falhas(ambiente.dados, RODADA)
    assert ilegiveis == 0
    por_chave = {(l["prompt_id"][-2:], l["motor"]): l for l in falhas}
    assert {k: v["desfecho"] for k, v in por_chave.items()} == {
        ("01", "claude"): "transitorio", ("01", "chatgpt"): "erro_conta", ("02", "claude"): "erro",
        ("02", "chatgpt"): coleta.PARADO}
    esgotada, conta = por_chave[("01", "claude")], por_chave[("01", "chatgpt")]
    assert esgotada["tentativas"] == 3 and esgotada["detalhe"].endswith("(3 tentativas)")
    assert conta["detalhe"] == "HTTP 401 invalid_api_key" and falso.CHAVE_FALSA not in json.dumps(falhas)
    vazia = por_chave[("02", "claude")]
    assert (vazia["custo_usd"], vazia["custo_origem"]) == (pytest.approx(0.034), "estimado")
    parada = por_chave[("02", "chatgpt")]
    assert parada["tentativas"] == 0 and parada["custo_usd"] is None and parada["modelo"] is None
    for l in falhas:
        assert (l["v"], l["rodada"], l["marca"], l["origem"]) == (1, RODADA, "acme", "api")
        assert l["texto"] is None and l["fontes"] == [] and "cru" not in l and l["coletado_em"].endswith("Z")
        assert l["prompt"]["texto"] and l["modelo_pedido"] and len(l["config_versao"]) == 12

    # A retomada não lê o arquivo de falhas: as quatro perguntas são refeitas.
    codigo, saida, _ = ambiente("rodada", "--motor", "claude", "--motor", "chatgpt")
    assert codigo == SAIDA_OK and "4 chamadas a fazer, 0 já gravadas" in saida


def test_erro_do_proprio_codigo_tambem_ganha_linha_de_falha(ambiente, monkeypatch):
    def quebra(*_args, **_kwargs):
        raise KeyError("formato inesperado")

    monkeypatch.setattr(coleta, "_linha", quebra)
    transporte = falso.TransporteGeoFalso(claude=[falso.claude()])
    codigo, saida, _ = ambiente("rodada", "--apply", "--limite", "1", transporte=transporte)
    assert codigo == SAIDA_FALHA and "1 perguntas sem resposta registradas" in saida
    falhas, _ = rodadas.ler_falhas(ambiente.dados, RODADA)
    assert [(l["desfecho"], l["detalhe"]) for l in falhas] == [(coleta.ERRO_INTERNO, "erro interno: KeyError")]


def test_resposta_malformada_nao_repete_a_chamada_paga(ambiente):
    """O servidor respondeu, fora do padrão HTTP, e pode ter cobrado: uma chamada só, sem espera e sem nova tentativa.
    A fila traz três respostas porque a coleta tenta três vezes o que é passageiro: se esta falha virasse passageira,
    as três chamadas sairiam."""
    transporte = falso.TransporteGeoFalso(claude=[RespostaMalformada("BadStatusLine")] * 3)
    codigo, _, _ = ambiente("rodada", "--apply", "--limite", "1", transporte=transporte)
    assert transporte.chamadas("claude") == 1 and ambiente.esperas == [] and codigo == SAIDA_FALHA
    falhas, _ = rodadas.ler_falhas(ambiente.dados, RODADA)
    assert [(l["desfecho"], l["detalhe"]) for l in falhas] == [("erro", "resposta fora do padrão HTTP: BadStatusLine")]


def test_resposta_malformada_depois_da_pausa_do_claude_tambem_nao_repete(ambiente):
    """A retomada depois da pausa é a segunda chamada da mesma pergunta. As duas podem ter sido cobradas, e nenhuma
    se repete: sem isso, as três tentativas dariam seis chamadas."""
    pausa = falso.claude("Vou pesquisar. ", stop="pause_turn", citadas=())
    transporte = falso.TransporteGeoFalso(claude=[pausa, RespostaMalformada("IncompleteRead")] * 3)
    codigo, _, _ = ambiente("rodada", "--apply", "--limite", "1", transporte=transporte)
    assert transporte.chamadas("claude") == 2 and ambiente.esperas == [] and codigo == SAIDA_FALHA
    falhas, _ = rodadas.ler_falhas(ambiente.dados, RODADA)
    assert [(l["desfecho"], l["detalhe"]) for l in falhas] == [("erro", "resposta fora do padrão HTTP: IncompleteRead")]


def test_linha_de_falha_que_nao_foi_escrita_deixa_a_rodada_em_falha(ambiente, monkeypatch):
    def quebra(*_args, **_kwargs):
        raise OSError("disco cheio")

    monkeypatch.setattr(coleta, "_linha_de_falha", quebra)
    transporte = falso.TransporteGeoFalso(claude=[falso.claude(), falso.erro(418)])
    codigo, _, erro = ambiente("rodada", "--apply", transporte=transporte)
    # Sem a linha de falha, seria parcial (verde no workflow) e a pergunta não chegaria ao banco.
    assert codigo == SAIDA_FALHA and "1 delas não ganharam linha no arquivo de falhas" in erro


def test_linha_cortada_no_meio_de_um_caractere_e_so_ilegivel(tmp_path: Path):
    gravador = rodadas.Gravador(tmp_path, RODADA)
    gravador.gravar({"marca": "acme", "prompt_id": "acme-01", "motor": "claude"})
    with rodadas.arquivo_da_rodada(tmp_path, RODADA).open("ab") as arquivo:
        arquivo.write('{"marca": "acme", "texto": "atençã'.encode("utf-8")[:-1] + b"\n")
    gravador.gravar({"marca": "acme", "prompt_id": "acme-02", "motor": "claude"})
    linhas, ilegiveis = rodadas.ler_rodada(tmp_path, RODADA)
    assert ilegiveis == 1 and [l["prompt_id"] for l in linhas] == ["acme-01", "acme-02"]


# --- A resposta malformada conta para a parada do motor (MOT-538) ------------


def _rodar_muitas(tmp_path: Path, relogio, motor: str, respostas: list, perguntas: int = 8):
    """Uma pergunta por vez, com ``perguntas`` perguntas no pool. Devolve o transporte, o balanço e as falhas."""
    pool = carregar_pool(falso.escrever_pool(tmp_path / "pools"))
    molde = pool.ativos()[0]
    pool = replace(pool, prompts=tuple(replace(molde, id=f"acme-{i:02d}") for i in range(1, perguntas + 1)))
    config = replace(carregar_config(CAMINHO_PADRAO), paralelo=1)
    transporte = falso.TransporteGeoFalso(**{motor: respostas})
    balanco = coleta.rodar(coleta.planejar([pool], [config.motores[motor]], set()), rodada=RODADA, config=config,
                           chaves={motor: falso.CHAVE_FALSA}, gravador=rodadas.Gravador(tmp_path / "dados", RODADA),
                           transporte=transporte, relogio=relogio, dormir=lambda _s: None,
                           falhas=rodadas.Gravador(tmp_path / "dados", RODADA, falhas=True))
    falhas, _ = rodadas.ler_falhas(tmp_path / "dados", RODADA)
    return transporte, balanco, falhas


@pytest.mark.parametrize("motor", ["claude", "chatgpt", "perplexity", "gemini"])
def test_malformada_em_sequencia_para_o_motor(motor, tmp_path, relogio):
    """Cada chamada malformada pode ter sido cobrada: na terceira seguida o motor para, e as outras perguntas nem saem."""
    transporte, balanco, falhas = _rodar_muitas(tmp_path, relogio, motor, [RespostaMalformada("BadStatusLine")] * 8)
    assert transporte.chamadas(motor) == coleta.FALHAS_SEGUIDAS_MAX == 3
    assert balanco.motores_parados[motor].startswith("3 perguntas seguidas sem resposta")
    assert [l["desfecho"] for l in falhas] == ["erro"] * 3 + [coleta.PARADO] * 5
    assert [l["tentativas"] for l in falhas[:3]] == [1, 1, 1]


def test_resposta_boa_no_meio_zera_a_conta_das_malformadas(tmp_path, relogio):
    torta = RespostaMalformada("IncompleteRead")
    respostas = [torta, torta, falso.claude(), torta, torta, falso.claude(), torta, torta]
    transporte, balanco, _ = _rodar_muitas(tmp_path, relogio, "claude", respostas)
    assert transporte.chamadas("claude") == 8 and balanco.motores_parados == {} and balanco.gravadas == 2


def test_malformada_na_retomada_guarda_o_que_a_primeira_chamada_custou(tmp_path, relogio):
    pausa = falso.claude("Vou pesquisar. ", stop="pause_turn", citadas=())
    transporte, balanco, falhas = _rodar_muitas(
        tmp_path, relogio, "claude", [pausa, RespostaMalformada("IncompleteRead")] * 8)
    # Três perguntas, duas chamadas cada: a parte paga de cada uma está na linha de falha e no balanço.
    assert transporte.chamadas("claude") == 6
    for linha in falhas[:3]:
        assert (linha["tokens_entrada"], linha["tokens_saida"], linha["buscas"]) == (9000, 600, 1)
        assert (linha["custo_usd"], linha["custo_origem"]) == (pytest.approx(0.034), "estimado")
    assert balanco.custo_sem_resposta == pytest.approx(3 * 0.034)


def _com_meio_caractere(resposta):
    """A mesma resposta com ``\\ud800`` no lugar de "Acme": JSON válido, que não se escreve em UTF-8."""
    return replace(resposta, corpo=resposta.corpo.replace(b"Acme", b"\\ud800"))


@pytest.mark.parametrize(("torta", "tipo"), [
    (falso.gemini(citados=([1],)), "TypeError"),  # índice de fonte que veio como lista: quebra na leitura
    (_com_meio_caractere(falso.gemini()), "UnicodeEncodeError"),  # quebra ao gravar a linha
])
def test_resposta_que_o_codigo_nao_le_ou_nao_grava_tambem_para_o_motor(torta, tipo, tmp_path, relogio):
    """O 200 é JSON válido e a chamada foi paga, mas a pergunta fica sem resposta: na terceira seguida o motor para."""
    transporte, balanco, falhas = _rodar_muitas(tmp_path, relogio, "gemini", [torta] * 8)
    assert transporte.chamadas("gemini") == 3 and balanco.gravadas == 0
    assert balanco.motores_parados["gemini"].endswith(f"a última: erro interno: {tipo}")
    assert [l["desfecho"] for l in falhas] == [coleta.ERRO_INTERNO] * 3 + [coleta.PARADO] * 5
