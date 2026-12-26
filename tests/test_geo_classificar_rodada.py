"""A rodada grava os rótulos do classificador (MOT-437): classificar no job rodar e gravar no job gravar.

Só transporte falso: nenhum teste chama API paga nem banco de verdade. Marcas, textos e chaves são sintéticos.
"""

from __future__ import annotations

import io
import json
import threading
from datetime import datetime, timezone
from pathlib import Path

import geo_falso as falso
import pytest
import test_geo_banco as tb

from motim_crawler.geo import artefato, banco, classificacao, classificadores, rodadas
from motim_crawler.geo.classificar_rodada import (SAIDA_DESCARTOU, SAIDA_FALHA, SAIDA_OK, SAIDA_SEM_CONFIGURAR,
                                                  ler_chamada, main)
from motim_crawler.http import Requisicao, RespostaHttp
from motim_crawler.relogio import relogio_fixo

RODADA = "2026-12-16"
CHAVE_A = "sk-ant-falsa-so-para-teste-0001"
CHAVE_O = "sk-falsa-so-para-teste-0002"
AMBIENTE_IAS = {"MOTIM_ANTHROPIC_TOKEN": CHAVE_A, "MOTIM_OPENAI_TOKEN": CHAVE_O}
# A resposta cita a marca e o concorrente do pool sintético (geo_falso.POOL_ACME). Ela não pode ir ao log.
TEXTO = "SEGREDO-DA-RESPOSTA. A Acme é uma boa agência para startups. A Rival também atende o setor."
TRECHO = "A Acme é uma boa agência para startups"
DETALHE_SECRETO = "DETALHE-DA-API-QUE-SO-VAI-AO-BANCO"
MOMENTO = datetime(2026, 12, 16, 18, 0, tzinfo=timezone.utc)
MODELO_LUNA_DEVOLVIDO = "gpt-6-luna-2026-11-17"


class IasFalsas:
    """O Haiku e o Luna falsos: leem o pedido e devolvem uma saída válida, inválida ou uma falha, por host.

    A saída inválida tem dois modos: ``invalida`` não é JSON; ``fora`` é JSON com nomes fora da lista, e aí o erro cita
    o nome.

    Seguro entre threads: o ``classificar`` chama em paralelo, e a resposta depende só do pedido, não da ordem.
    """

    def __init__(self, claude: str = "valida", openai: str = "valida") -> None:
        self.modo = {"api.anthropic.com": claude, "api.openai.com": openai}
        self.requisicoes: list[Requisicao] = []
        self._trava = threading.Lock()

    def __call__(self, req: Requisicao) -> RespostaHttp:
        with self._trava:
            self.requisicoes.append(req)
        host = req.url.split("/")[2]
        corpo = json.loads(req.corpo.decode("utf-8"))
        pedido = json.loads(corpo["messages"][0]["content"] if host == "api.anthropic.com" else corpo["input"])
        modo = self.modo[host]
        if modo == "falha":
            return RespostaHttp(400, {}, json.dumps({"error": {"message": DETALHE_SECRETO}}).encode())
        sufixo = " Filial" if modo == "fora" else ""
        marcas = [{"nome": n + sufixo, "recomendacao": "recomendada" if n == "Acme" else "mencionada",
                   "tom": "positivo" if n == "Acme" else "neutro", "trecho": TRECHO} for n in pedido["marcas"]]
        texto = json.dumps({"marcas": marcas}, ensure_ascii=False) if modo != "invalida" else "isto não é JSON"
        if host == "api.anthropic.com":
            dados = {"model": classificadores.MODELO_HAIKU, "stop_reason": "end_turn",
                     "content": [{"type": "text", "text": texto}], "usage": {"input_tokens": 900, "output_tokens": 300}}
        else:
            dados = {"model": MODELO_LUNA_DEVOLVIDO, "status": "completed",
                     "output": [{"type": "message", "content": [{"type": "output_text", "text": texto}]}],
                     "usage": {"input_tokens": 800, "output_tokens": 400}}
        return RespostaHttp(200, {}, json.dumps(dados, ensure_ascii=False).encode("utf-8"))

    def hosts(self) -> list[str]:
        return sorted(r.url.split("/")[2] for r in self.requisicoes)


def resposta(prompt: str = "acme-01", motor: str = "claude", **extra) -> dict:
    extra.setdefault("texto", TEXTO)
    return tb.linha(prompt=prompt, motor=motor, rodada=RODADA, **extra)


@pytest.fixture
def dados(tmp_path: Path) -> Path:
    return tmp_path / "saida_geo"


@pytest.fixture
def pools(tmp_path: Path) -> Path:
    pasta = tmp_path / "pools"
    falso.escrever_pool(pasta)
    return pasta


def _sem_segredo(*textos: str) -> None:
    for texto in textos:
        for segredo in (CHAVE_A, CHAVE_O, tb.CHAVE, "SEGREDO-DA-RESPOSTA", TRECHO, DETALHE_SECRETO, "não é JSON"):
            assert segredo not in texto


@pytest.fixture
def classificar(dados: Path, pools: Path):
    def _classificar(ias, *argumentos: str, ambiente=None):
        saida, erro = io.StringIO(), io.StringIO()
        codigo = main(["classificar", "--dados", str(dados), "--pools", str(pools), *argumentos], transporte=ias,
                      ambiente=AMBIENTE_IAS if ambiente is None else ambiente, saida=saida, erro=erro,
                      relogio=relogio_fixo(MOMENTO))
        _sem_segredo(saida.getvalue(), erro.getvalue())
        return codigo, saida.getvalue(), erro.getvalue()
    return _classificar


def linhas_classificadas(dados: Path) -> list[dict]:
    return rodadas.ler_classificacoes(dados, RODADA)[0]


# ---------------------------------------------------------------------------------------------------------------------
# classificar


def test_sem_apply_so_conta_e_nao_chama_nada(dados, classificar):
    tb.gravar_arquivo(dados, RODADA, resposta(), resposta(motor="chatgpt"))
    ias = IasFalsas()
    codigo, saida, _ = classificar(ias)
    assert codigo == SAIDA_OK
    assert ias.requisicoes == []
    assert "2 a classificar, 4 chamadas" in saida and "simulação" in saida
    assert not rodadas.arquivo_de_classificacoes(dados, RODADA).exists()


def test_classifica_cada_resposta_com_os_dois_e_grava_uma_linha_por_chamada(dados, classificar):
    tb.gravar_arquivo(dados, RODADA,
                      resposta(), resposta(motor="chatgpt"),
                      # Sem nome do pool no texto, sem texto ou sem resposta: não vão ao modelo.
                      resposta(prompt="acme-02", texto="Nenhuma agência conhecida aparece aqui."),
                      resposta(prompt="acme-02", motor="chatgpt", texto="  "),
                      resposta(prompt="acme-02", motor="gemini", desfecho="erro", texto=None))
    ias = IasFalsas()
    codigo, saida, _ = classificar(ias, "--apply")
    assert codigo == SAIDA_OK
    assert ias.hosts() == ["api.anthropic.com"] * 2 + ["api.openai.com"] * 2
    assert "1 sem texto, 1 sem nome do pool no texto" in saida
    linhas = linhas_classificadas(dados)
    assert sorted((l["motor"], l["classificador"]) for l in linhas) == [
        ("chatgpt", "gpt-6-luna"), ("chatgpt", "haiku-5-5"), ("claude", "gpt-6-luna"), ("claude", "haiku-5-5")]
    luna = next(l for l in linhas if l["motor"] == "claude" and l["classificador"] == "gpt-6-luna")
    assert luna["modelo"] == MODELO_LUNA_DEVOLVIDO and luna["versao_regra"] == classificacao.VERSAO_REGRA
    assert luna["erro"] is None and luna["falha"] is None
    assert (luna["tokens_entrada"], luna["tokens_saida"]) == (800, 400) and luna["custo_usd"] > 0
    assert luna["coletado_em"] == "2026-12-16T03:12:00+00:00" and luna["classificado_em"] == MOMENTO.isoformat()
    assert luna["classificacoes"] == [
        {"nome": "Acme", "papel": "marca", "recomendacao": "recomendada", "tom": "positivo", "trecho": TRECHO},
        {"nome": "Rival", "papel": "concorrente", "recomendacao": "mencionada", "tom": "neutro", "trecho": TRECHO}]


def test_rodar_de_novo_so_faz_o_que_falta(dados, classificar):
    tb.gravar_arquivo(dados, RODADA, resposta(), resposta(motor="chatgpt"))
    assert classificar(IasFalsas(), "--apply")[0] == SAIDA_OK
    # Some a linha do Luna de uma resposta: a retomada refaz só ela.
    caminho = rodadas.arquivo_de_classificacoes(dados, RODADA)
    linhas = [l for l in linhas_classificadas(dados) if not (l["motor"] == "claude" and l["classificador"] == "gpt-6-luna")]
    caminho.write_text("".join(json.dumps(l, ensure_ascii=False) + "\n" for l in linhas), encoding="utf-8")
    ias = IasFalsas()
    codigo, saida, _ = classificar(ias, "--apply")
    assert codigo == SAIDA_OK and ias.hosts() == ["api.openai.com"]
    assert len(linhas_classificadas(dados)) == 4
    ias = IasFalsas()
    assert classificar(ias, "--apply")[0] == SAIDA_OK and ias.requisicoes == []


@pytest.mark.parametrize("primeira", ["api", "teto"])
def test_retomada_refaz_a_chamada_que_falhou(dados, classificar, monkeypatch, primeira):
    # Achado 80 da #115; Felipe: "Não: refazer na próxima". A falha não conta como feita.
    tb.gravar_arquivo(dados, RODADA, resposta())
    if primeira == "teto":
        verdadeiro = classificadores.Orcamento
        monkeypatch.setattr(classificadores, "Orcamento", lambda: verdadeiro(0.000001))
        assert classificar(IasFalsas(), "--apply")[0] == SAIDA_FALHA
        monkeypatch.setattr(classificadores, "Orcamento", verdadeiro)
    else:
        assert classificar(IasFalsas(openai="falha"), "--apply")[0] == SAIDA_FALHA
    ias = IasFalsas()
    codigo, _, _ = classificar(ias, "--apply")
    assert codigo == SAIDA_OK
    assert ias.hosts() == (["api.anthropic.com", "api.openai.com"] if primeira == "teto" else ["api.openai.com"])
    ias = IasFalsas()
    assert classificar(ias, "--apply")[0] == SAIDA_OK and ias.requisicoes == []


def test_gravar_leva_o_ultimo_desfecho_da_chamada_refeita(dados, classificar, gravar):
    tb.gravar_arquivo(dados, RODADA, resposta())
    classificar(IasFalsas(openai="falha"), "--apply")
    classificar(IasFalsas(), "--apply")
    assert len(linhas_classificadas(dados)) == 3  # Haiku, Luna com falha e Luna refeito
    servidor = PostgrestComClassificacoes()
    assert banco.main(["--dados", str(dados)], transporte=servidor, ambiente=tb.AMBIENTE, saida=io.StringIO(),
                      erro=io.StringIO(), dormir=lambda _: None) == banco.SAIDA_OK
    assert gravar(servidor)[0] == SAIDA_OK
    chamadas = servidor.tabelas["chamadas_classificacao"]
    assert len(chamadas) == 2 and all(c["erro"] is None for c in chamadas)
    assert len(servidor.tabelas["classificacoes"]) == 4


def test_resposta_repetida_no_arquivo_e_paga_uma_vez(dados, classificar, gravar):
    # Achado 35 da #115: o mesmo artefato juntado duas vezes. Como no banco.py, vale a primeira.
    tb.gravar_arquivo(dados, RODADA, resposta(), resposta(),
                      resposta(coletado_em="2026-12-16T03:12:00Z"))  # a mesma hora, escrita de outro jeito
    ias = IasFalsas()
    codigo, saida, _ = classificar(ias, "--apply")
    assert codigo == SAIDA_OK
    assert ias.hosts() == ["api.anthropic.com", "api.openai.com"]
    assert "1 a classificar, 2 chamadas" in saida and "2 repetidas (vale a primeira)" in saida
    servidor = PostgrestComClassificacoes()
    assert banco.main(["--dados", str(dados)], transporte=servidor, ambiente=tb.AMBIENTE, saida=io.StringIO(),
                      erro=io.StringIO(), dormir=lambda _: None) == banco.SAIDA_OK
    assert gravar(servidor)[0] == SAIDA_OK
    assert len(servidor.tabelas["chamadas_classificacao"]) == 2 and len(servidor.tabelas["classificacoes"]) == 4


def test_coleta_vista_antes_do_filtro_de_desfecho(dados, classificar):
    # Revisão da #135, achado 25 (MOT-498). A 1ª linha da coleta é a que o banco grava, e ela não é gravável. Se a
    # coleta só fosse vista depois do filtro de desfecho, a repetida gravável seria paga, e o rótulo ficaria preso a uma
    # resposta com erro no banco.
    tb.gravar_arquivo(dados, RODADA, resposta(desfecho="erro_conta"), resposta())
    ias = IasFalsas()
    codigo, saida, _ = classificar(ias, "--apply")
    assert codigo == SAIDA_OK and ias.requisicoes == []
    assert "0 respostas, 0 a classificar" in saida and "1 repetidas (vale a primeira)" in saida


def _no_banco(dados: Path, esperado: int) -> PostgrestComClassificacoes:
    servidor = PostgrestComClassificacoes()
    assert banco.main(["--dados", str(dados)], transporte=servidor, ambiente=tb.AMBIENTE, saida=io.StringIO(),
                      erro=io.StringIO(), dormir=lambda _: None) == esperado
    return servidor


@pytest.mark.parametrize("estragada", [{"desfecho": None}, {"desfecho": ""}, {"desfecho": 3}])
def test_linha_que_o_banco_descarta_nao_toma_o_lugar_da_coleta(dados, classificar, gravar, estragada):
    # Revisão da #135, achado 20 (MOT-498). O banco.ler_lotes descarta a 1ª linha (sem desfecho) e grava a 2ª. O
    # classificador marcava a coleta como vista já na 1ª, e a 2ª ia ao banco sem rótulo, em silêncio.
    tb.gravar_arquivo(dados, RODADA, resposta(**estragada), resposta())
    ias = IasFalsas()
    codigo, saida, _ = classificar(ias, "--apply")
    assert codigo == SAIDA_OK and ias.hosts() == ["api.anthropic.com", "api.openai.com"]
    assert "1 a classificar, 2 chamadas" in saida and "0 repetidas" in saida
    assert "1 descartadas (o banco não as grava)" in saida
    servidor = _no_banco(dados, banco.SAIDA_DESCARTOU)
    assert len(servidor.tabelas["respostas"]) == 1
    assert gravar(servidor)[0] == SAIDA_OK
    assert len(servidor.tabelas["chamadas_classificacao"]) == 2 and len(servidor.tabelas["classificacoes"]) == 4


@pytest.mark.parametrize("estragada", [{"coletado_em": "ontem"}, {"coletado_em": "2026-12-16T03:12:00"},
                                       {"coletado_em": None}, {"marca": ""}, {"prompt_id": ""}, {"motor": ""}])
def test_linha_que_o_banco_descarta_nao_e_paga(dados, classificar, estragada):
    # O banco não grava a linha sem hora com fuso (ou sem marca, pergunta ou motor): o rótulo não teria a que se prender.
    tb.gravar_arquivo(dados, RODADA, resposta(**estragada))
    ias = IasFalsas()
    codigo, saida, _ = classificar(ias, "--apply")
    assert codigo == SAIDA_OK and ias.requisicoes == []
    assert "0 respostas, 0 a classificar" in saida and "1 descartadas (o banco não as grava)" in saida
    _no_banco(dados, banco.SAIDA_FALHA)  # nenhuma linha gravável: o banco também não grava nada


def test_sem_uma_das_chaves_nenhuma_chamada_sai(dados, classificar):
    tb.gravar_arquivo(dados, RODADA, resposta())
    ias = IasFalsas()
    codigo, _, erro = classificar(ias, "--apply", ambiente={"MOTIM_ANTHROPIC_TOKEN": CHAVE_A})
    assert codigo == SAIDA_SEM_CONFIGURAR and "MOTIM_OPENAI_TOKEN" in erro
    assert ias.requisicoes == [] and linhas_classificadas(dados) == []


def test_falha_da_api_vira_linha_com_erro_e_deixa_a_execucao_vermelha(dados, classificar):
    tb.gravar_arquivo(dados, RODADA, resposta())
    codigo, _, erro = classificar(IasFalsas(openai="falha"), "--apply")
    assert codigo == SAIDA_FALHA
    assert "1 erro_conta" in erro  # só o tipo da falha (400: erro de conta); o detalhe vai ao banco, não ao log
    por_nome = {l["classificador"]: l for l in linhas_classificadas(dados)}
    assert por_nome["haiku-5-5"]["erro"] is None and por_nome["haiku-5-5"]["classificacoes"]
    luna = por_nome["gpt-6-luna"]
    assert luna["falha"] == "erro_conta" and DETALHE_SECRETO in luna["erro"] and luna["classificacoes"] == []
    assert luna["modelo"] == classificadores.MODELO_LUNA and luna["custo_usd"] is None


def test_saida_invalida_vai_com_erro_mas_nao_e_falha(dados, classificar):
    tb.gravar_arquivo(dados, RODADA, resposta())
    codigo, saida, _ = classificar(IasFalsas(claude="invalida"), "--apply")
    assert codigo == SAIDA_OK
    assert "haiku-5-5: 0 saídas válidas, 1 inválidas" in saida
    haiku = next(l for l in linhas_classificadas(dados) if l["classificador"] == "haiku-5-5")
    assert haiku["erro"].startswith("saída inválida: ") and haiku["falha"] is None
    assert haiku["classificacoes"] == [] and haiku["tokens_saida"] == 300


def test_teto_da_rodada_nao_deixa_a_chamada_sair(dados, classificar, monkeypatch):
    verdadeiro = classificadores.Orcamento
    monkeypatch.setattr(classificadores, "Orcamento", lambda: verdadeiro(0.000001))
    tb.gravar_arquivo(dados, RODADA, resposta())
    ias = IasFalsas()
    codigo, _, erro = classificar(ias, "--apply")
    assert codigo == SAIDA_FALHA and "2 teto" in erro
    assert ias.requisicoes == []
    assert {l["falha"] for l in linhas_classificadas(dados)} == {"teto"}


def test_teto_que_cabe_um_so_nao_deixa_a_resposta_com_um_modelo_so(dados, classificar, monkeypatch):
    tb.gravar_arquivo(dados, RODADA, resposta())
    linha = rodadas.ler_rodada(dados, RODADA)[0][0]
    pedido = classificacao.montar_pedido(linha["prompt"]["texto"] if "prompt" in linha else "", TEXTO,
                                         ("Acme", "Rival"))
    um = classificadores._pior_caso(pedido, classificadores.PRECO_HAIKU_LONGO)
    luna = classificadores._pior_caso(pedido, classificadores.PRECO_LUNA_LONGO)
    verdadeiro = classificadores.Orcamento
    monkeypatch.setattr(classificadores, "Orcamento", lambda: verdadeiro(um + luna / 2))  # cabe o Haiku, não os dois
    ias = IasFalsas()
    codigo, _, _ = classificar(ias, "--apply")
    assert codigo == SAIDA_FALHA and ias.requisicoes == []
    assert {l["falha"] for l in linhas_classificadas(dados)} == {"teto"}


def test_o_arquivo_de_classificacoes_vai_no_artefato_e_nao_vira_rodada(dados, classificar, tmp_path):
    tb.gravar_arquivo(dados, RODADA, resposta())
    assert classificar(IasFalsas(), "--apply")[0] == SAIDA_OK
    assert rodadas.listar_rodadas(dados) == [RODADA] and rodadas.listar_classificacoes(dados) == [RODADA]
    assert rodadas.listar_falhas(dados) == []
    execucao = {"run_id": "1", "run_attempt": "1", "sha": "a" * 40}
    nomes = artefato.desempacotar(artefato.empacotar(dados, execucao), execucao, tmp_path / "volta")
    assert nomes == [f"{RODADA}.classificacoes.jsonl", f"{RODADA}.jsonl"]


# ---------------------------------------------------------------------------------------------------------------------
# gravar


class PostgrestComClassificacoes(tb.PostgrestFalso):
    """O PostgREST falso com as duas tabelas da saas_geo_5 e a chave estrangeira de classificacoes por (id, valida)."""

    def __init__(self) -> None:
        super().__init__()
        self.tabelas["chamadas_classificacao"] = []
        self.tabelas["classificacoes"] = []

    def _post(self, tabela: str, consulta: dict, req: Requisicao) -> RespostaHttp:
        if tabela == "classificacoes":
            validas = {c["id"] for c in self.tabelas["chamadas_classificacao"] if c["erro"] is None}
            if any(l["chamada_id"] not in validas for l in json.loads(req.corpo.decode("utf-8"))):
                return RespostaHttp(409, {}, json.dumps({"code": "23503"}).encode())
        return super()._post(tabela, consulta, req)


@pytest.fixture(autouse=True)
def tabelas_novas(monkeypatch):
    monkeypatch.setitem(tb._UNICAS, "chamadas_classificacao", ("resposta_id", "classificador", "versao_regra"))
    monkeypatch.setitem(tb._UNICAS, "classificacoes", ("chamada_id", "nome"))
    for tabela in ("chamadas_classificacao", "classificacoes"):
        monkeypatch.setitem(tb._CONFLITO, tabela, ",".join(tb._UNICAS[tabela]))


@pytest.fixture
def gravar(dados: Path):
    def _gravar(servidor, ambiente=None):
        saida, erro = io.StringIO(), io.StringIO()
        codigo = main(["gravar", "--dados", str(dados)], transporte=servidor,
                      ambiente=tb.AMBIENTE if ambiente is None else ambiente, saida=saida, erro=erro,
                      dormir=lambda _: None)
        _sem_segredo(saida.getvalue(), erro.getvalue())
        return codigo, saida.getvalue(), erro.getvalue()
    return _gravar


@pytest.fixture
def rodada_no_banco(dados, classificar):
    """A rodada coletada, classificada e já gravada em geo.respostas, como no job gravar antes deste passo."""
    def _montar(ias=None) -> PostgrestComClassificacoes:
        tb.gravar_arquivo(dados, RODADA, resposta(), resposta(motor="chatgpt"))
        classificar(ias or IasFalsas(), "--apply")
        servidor = PostgrestComClassificacoes()
        assert banco.main(["--dados", str(dados)], transporte=servidor, ambiente=tb.AMBIENTE, saida=io.StringIO(),
                          erro=io.StringIO(), dormir=lambda _: None) == banco.SAIDA_OK
        return servidor
    return _montar


def test_grava_uma_chamada_por_resposta_e_modelo_e_um_nome_por_linha(rodada_no_banco, gravar):
    servidor = rodada_no_banco()
    codigo, saida, _ = gravar(servidor)
    assert codigo == SAIDA_OK
    chamadas, nomes = servidor.tabelas["chamadas_classificacao"], servidor.tabelas["classificacoes"]
    respostas = {r["id"]: r["motor"] for r in servidor.tabelas["respostas"]}
    assert sorted((respostas[c["resposta_id"]], c["classificador"]) for c in chamadas) == [
        ("chatgpt", "gpt-6-luna"), ("chatgpt", "haiku-5-5"), ("claude", "gpt-6-luna"), ("claude", "haiku-5-5")]
    assert all(c["versao_regra"] == classificacao.VERSAO_REGRA and c["erro"] is None for c in chamadas)
    assert len(nomes) == 8
    assert {(n["nome"], n["papel"], n["recomendacao"], n["tom"]) for n in nomes} == {
        ("Acme", "marca", "recomendada", "positivo"), ("Rival", "concorrente", "mencionada", "neutro")}
    # O que é só do arquivo (o tipo da falha, a parada) não vai às tabelas.
    assert all("falha" not in c and "parada" not in c for c in chamadas)
    assert "4 chamadas no banco (0 com erro), 8 nomes conferidos" in saida


def test_gravar_de_novo_nao_duplica(rodada_no_banco, gravar):
    servidor = rodada_no_banco()
    assert gravar(servidor)[0] == SAIDA_OK
    antes = {t: len(servidor.tabelas[t]) for t in ("chamadas_classificacao", "classificacoes")}
    assert gravar(servidor)[0] == SAIDA_OK
    assert {t: len(servidor.tabelas[t]) for t in antes} == antes


def test_chamada_com_erro_vai_ao_banco_sem_nome(rodada_no_banco, gravar):
    servidor = rodada_no_banco(IasFalsas(openai="falha"))
    codigo, saida, _ = gravar(servidor)
    assert codigo == SAIDA_OK  # a falha já deixou o job rodar vermelho; gravar dá certo
    luna = [c for c in servidor.tabelas["chamadas_classificacao"] if c["classificador"] == "gpt-6-luna"]
    assert len(luna) == 2 and all(DETALHE_SECRETO in c["erro"] for c in luna)
    assert {n["chamada_id"] for n in servidor.tabelas["classificacoes"]}.isdisjoint({c["id"] for c in luna})
    assert "(2 com erro)" in saida


def test_erro_ja_no_banco_fica_e_a_saida_e_5(rodada_no_banco, gravar):
    # Felipe, 17/12: "Fica o erro, aviso e saída 5". Sem update, o banco não muda e o rótulo novo não entra.
    servidor = rodada_no_banco()
    resposta_id = servidor.tabelas["respostas"][0]["id"]
    servidor.tabelas["chamadas_classificacao"].append(
        {"id": 999, "resposta_id": resposta_id, "classificador": "haiku-5-5",
         "versao_regra": classificacao.VERSAO_REGRA, "modelo": "claude-haiku-5-5", "erro": "falha anterior"})
    codigo, _, erro = gravar(servidor)
    assert codigo == SAIDA_DESCARTOU and "1 chamadas já estão no banco com erro" in erro
    assert next(c for c in servidor.tabelas["chamadas_classificacao"] if c["id"] == 999)["erro"] == "falha anterior"
    assert not any(n["chamada_id"] == 999 for n in servidor.tabelas["classificacoes"])
    # As outras três chamadas entram com os nomes.
    assert len(servidor.tabelas["chamadas_classificacao"]) == 4 and len(servidor.tabelas["classificacoes"]) == 6


def _reescrever(dados: Path, linhas: list[dict]) -> None:
    # ensure_ascii: o substituto solto só se escreve em UTF-8 escapado, e o json.loads o devolve solto.
    rodadas.arquivo_de_classificacoes(dados, RODADA).write_text(
        "".join(json.dumps(l) + "\n" for l in linhas), encoding="utf-8")


@pytest.mark.parametrize("falha_por_ultimo", [True, False])
def test_falha_no_arquivo_nao_substitui_o_desfecho_sem_falha(rodada_no_banco, gravar, dados, falha_por_ultimo):
    # Achado 35 da #115: a mesma chamada com e sem falha (arquivo juntado à mão). Vale a sem falha, em qualquer ordem.
    servidor = rodada_no_banco()
    linhas = linhas_classificadas(dados)
    certa = next(l for l in linhas if l["motor"] == "claude" and l["classificador"] == "gpt-6-luna")
    falha = {**certa, "erro": "falhou: 400", "falha": "erro_conta", "classificacoes": [], "custo_usd": None,
             "tokens_entrada": None, "tokens_saida": None}
    outras = [l for l in linhas if l is not certa]
    _reescrever(dados, outras + ([certa, falha] if falha_por_ultimo else [falha, certa]))
    codigo, saida, _ = gravar(servidor)
    assert codigo == SAIDA_OK and "4 chamadas no banco (0 com erro), 8 nomes conferidos" in saida
    assert all(c["erro"] is None for c in servidor.tabelas["chamadas_classificacao"])


def _falha(certa: dict, erro: str) -> dict:
    return {**certa, "erro": erro, "falha": "erro_conta", "classificacoes": [], "custo_usd": None,
            "tokens_entrada": None, "tokens_saida": None}


def test_falha_sucesso_falha_vale_o_sucesso(rodada_no_banco, gravar, dados):
    # Revisão da #135, achado 15 (MOT-498): o sucesso que vem depois de uma falha também protege da falha seguinte.
    servidor = rodada_no_banco()
    linhas = linhas_classificadas(dados)
    certa = next(l for l in linhas if l["motor"] == "claude" and l["classificador"] == "gpt-6-luna")
    outras = [l for l in linhas if l is not certa]
    _reescrever(dados, outras + [_falha(certa, "falhou: 400"), certa, _falha(certa, "falhou: 529")])
    codigo, saida, _ = gravar(servidor)
    assert codigo == SAIDA_OK and "4 chamadas no banco (0 com erro), 8 nomes conferidos" in saida
    assert all(c["erro"] is None for c in servidor.tabelas["chamadas_classificacao"])


def test_duas_falhas_da_mesma_chamada_vale_a_ultima(rodada_no_banco, gravar, dados):
    # Revisão da #135, achado 10 (MOT-498): entre duas falhas, vale a última, como na retomada.
    servidor = rodada_no_banco()
    linhas = linhas_classificadas(dados)
    certa = next(l for l in linhas if l["motor"] == "claude" and l["classificador"] == "gpt-6-luna")
    outras = [l for l in linhas if l is not certa]
    _reescrever(dados, outras + [_falha(certa, "falhou: 400 primeira"), _falha(certa, "falhou: 529 segunda")])
    codigo, saida, _ = gravar(servidor)
    assert codigo == SAIDA_OK and "4 chamadas no banco (1 com erro), 6 nomes conferidos" in saida
    erros = [c["erro"] for c in servidor.tabelas["chamadas_classificacao"] if c["erro"] is not None]
    assert erros == ["falhou: 529 segunda"]


def test_entre_desfechos_sem_falha_vale_o_ultimo(rodada_no_banco, gravar, dados):
    # Saída inválida e saída válida da mesma chamada, nenhuma com falha: a regra da retomada segue, vale a última.
    servidor = rodada_no_banco()
    linhas = linhas_classificadas(dados)
    certa = next(l for l in linhas if l["motor"] == "claude" and l["classificador"] == "gpt-6-luna")
    invalida = {**certa, "erro": "saída inválida: x", "falha": None, "classificacoes": []}
    _reescrever(dados, [l for l in linhas if l is not certa] + [certa, invalida])
    codigo, saida, _ = gravar(servidor)
    assert codigo == SAIDA_OK and "(1 com erro)" in saida


def test_substituto_solto_no_trecho_vira_u_fffd_e_grava(rodada_no_banco, gravar, dados):
    # Achado 30 da #115: antes, o pedido levantava UnicodeEncodeError e derrubava o gravar inteiro.
    servidor = rodada_no_banco()
    linhas = linhas_classificadas(dados)
    linhas[0]["classificacoes"][0]["trecho"] = TRECHO + "\ud800"
    linhas[0]["classificacoes"][0]["nome"] += "\udfff"
    _reescrever(dados, linhas)
    codigo, _, _ = gravar(servidor)
    assert codigo == SAIDA_OK
    trocados = [n for n in servidor.tabelas["classificacoes"] if "\N{REPLACEMENT CHARACTER}" in n["trecho"]]
    assert len(trocados) == 1 and trocados[0]["trecho"] == TRECHO + "\N{REPLACEMENT CHARACTER}"
    assert trocados[0]["nome"].endswith("\N{REPLACEMENT CHARACTER}")
    assert len(servidor.tabelas["classificacoes"]) == 8


def test_dois_nomes_que_so_diferem_no_substituto_ficam_de_fora_com_saida_5(rodada_no_banco, gravar, dados):
    # Revisão da #135, achado 10 (MOT-498): os dois viram o mesmo nome com U+FFFD, e a chamada cai em "nome repetido".
    # Fica de fora com saída 5, sem derrubar o resto da marca; o banco não recebe meio rótulo.
    servidor = rodada_no_banco()
    linhas = linhas_classificadas(dados)
    linhas[0]["classificacoes"] = [{**_ACME, "nome": "Acme\ud800"}, {**_ACME, "nome": "Acme\udfff"}]
    _reescrever(dados, linhas)
    codigo, _, erro = gravar(servidor)
    assert codigo == SAIDA_DESCARTOU and "1 linhas de classificação ficaram fora" in erro
    assert len(servidor.tabelas["chamadas_classificacao"]) == 3 and len(servidor.tabelas["classificacoes"]) == 6


def test_sem_erro_no_banco_e_com_erro_no_arquivo_e_falha(rodada_no_banco, gravar):
    servidor = rodada_no_banco(IasFalsas(openai="falha"))
    for resposta_banco in servidor.tabelas["respostas"]:
        servidor.tabelas["chamadas_classificacao"].append(
            {"id": 900 + resposta_banco["id"], "resposta_id": resposta_banco["id"], "classificador": "gpt-6-luna",
             "versao_regra": classificacao.VERSAO_REGRA, "modelo": "gpt-6-luna", "erro": None})
    codigo, _, erro = gravar(servidor)
    assert codigo == SAIDA_FALHA and "sem erro no banco e com erro no arquivo" in erro


def test_nome_que_nao_fica_no_banco_e_falha(rodada_no_banco, gravar):
    servidor = rodada_no_banco()
    servidor.engolir.add("classificacoes")
    codigo, _, erro = gravar(servidor)
    assert codigo == SAIDA_FALHA and "nomes não estão no banco" in erro


def test_nome_a_mais_no_banco_na_mesma_chamada_e_falha(rodada_no_banco, gravar):
    servidor = rodada_no_banco()
    assert gravar(servidor)[0] == SAIDA_OK
    chamada_id = servidor.tabelas["chamadas_classificacao"][0]["id"]
    servidor.tabelas["classificacoes"].append({"id": 998, "chamada_id": chamada_id, "nome": "Outra", "papel": "concorrente",
                                               "recomendacao": "mencionada", "tom": "neutro", "trecho": TRECHO})
    codigo, _, erro = gravar(servidor)
    assert codigo == SAIDA_FALHA and "nomes no banco que este arquivo não traz" in erro


def test_chamada_que_nao_fica_no_banco_e_falha(rodada_no_banco, gravar):
    servidor = rodada_no_banco()
    servidor.engolir.add("chamadas_classificacao")
    codigo, _, erro = gravar(servidor)
    assert codigo == SAIDA_FALHA and "chamadas não estão no banco" in erro
    assert servidor.tabelas["classificacoes"] == []


def test_rodada_que_nao_esta_no_banco_e_falha(dados, classificar, gravar):
    tb.gravar_arquivo(dados, RODADA, resposta())
    classificar(IasFalsas(), "--apply")
    servidor = PostgrestComClassificacoes()
    codigo, _, erro = gravar(servidor)
    assert codigo == SAIDA_FALHA and "a rodada não está no banco" in erro
    assert servidor.posts("chamadas_classificacao") == []


def test_linha_fora_do_formato_fica_de_fora_e_o_resto_entra(rodada_no_banco, gravar, dados):
    servidor = rodada_no_banco()
    caminho = rodadas.arquivo_de_classificacoes(dados, RODADA)
    linhas = linhas_classificadas(dados)
    linhas[0]["classificacoes"][0]["tom"] = "furioso"
    caminho.write_text("".join(json.dumps(l, ensure_ascii=False) + "\n" for l in linhas) + "{cortada", encoding="utf-8")
    codigo, _, erro = gravar(servidor)
    assert codigo == SAIDA_DESCARTOU and "2 linhas de classificação ficaram fora" in erro
    assert len(servidor.tabelas["chamadas_classificacao"]) == 3


def test_sem_arquivo_de_classificacoes_nao_chama_o_banco(dados, gravar):
    tb.gravar_arquivo(dados, RODADA, resposta())
    servidor = PostgrestComClassificacoes()
    assert gravar(servidor)[0] == SAIDA_OK and servidor.requisicoes == []


def test_sem_a_chave_do_banco_e_saida_7(dados, gravar):
    servidor = PostgrestComClassificacoes()
    assert gravar(servidor, ambiente={})[0] == SAIDA_SEM_CONFIGURAR and servidor.requisicoes == []


def _linha_base() -> dict:
    return {"marca": "acme", "prompt_id": "acme-01", "motor": "claude", "coletado_em": "2026-12-16T03:12:00+00:00",
            "classificador": "haiku-5-5", "versao_regra": classificacao.VERSAO_REGRA, "modelo": "claude-haiku-5-5",
            "erro": None, "falha": None, "tokens_entrada": 1, "tokens_saida": 1, "custo_usd": 0.001,
            "classificado_em": MOMENTO.isoformat(),
            "classificacoes": [{"nome": "Acme", "papel": "marca", "recomendacao": "recomendada", "tom": "positivo",
                                "trecho": TRECHO}]}


_ACME = {"nome": "Acme", "papel": "marca", "recomendacao": "recomendada", "tom": "positivo", "trecho": TRECHO}


@pytest.mark.parametrize(("mudanca", "motivo"), [
    # Os 4 mutantes vivos da revisão da #115 (achado 25, B6). No banco, o 1º daria FK 23503 e o 3º o check do btrim,
    # e os dois derrubariam a marca inteira em vez de deixar a linha de fora com saída 5.
    ({"erro": "falhou: 400"}, "classificações fora do formato"),  # chamada com erro e com nomes
    ({"falha": "erro_conta"}, "falha sem erro"),
    ({"classificacoes": [_ACME, dict(_ACME)]}, "nome repetido"),
    # Iguais só depois da troca do substituto por U+FFFD (revisão da #135, achado 10, MOT-498).
    ({"classificacoes": [{**_ACME, "nome": "Acme\ud800"}, {**_ACME, "nome": "Acme\udfff"}]}, "nome repetido"),
    ({"classificacoes": [{**_ACME, "trecho": " " + TRECHO}]}, "trecho fora do formato"),
    ({"classificacoes": [{**_ACME, "trecho": TRECHO + " "}]}, "trecho fora do formato"),
    ({"classificacoes": [{**_ACME, "nome": " Acme"}]}, "nome fora do formato")])
def test_ler_chamada_recusa_pelo_motivo_certo(mudanca, motivo):
    ler_chamada(_linha_base())  # a linha base passa
    with pytest.raises(ValueError, match=f"^{motivo}$"):
        ler_chamada({**_linha_base(), **mudanca})


def test_ler_chamada_diz_se_a_chamada_falhou():
    assert ler_chamada(_linha_base())[3] is False
    com_falha = {**_linha_base(), "erro": "falhou: 400", "falha": "erro_conta", "classificacoes": []}
    assert ler_chamada(com_falha)[3] is True
    invalida = {**_linha_base(), "erro": "saída inválida: x", "classificacoes": []}
    assert ler_chamada(invalida)[3] is False


@pytest.mark.parametrize(("campo", "valor"), [
    ("classificador", "Haiku 5.5"), ("versao_regra", "curta"), ("modelo", "modelo com espaço"), ("erro", " "),
    ("tokens_entrada", -1), ("custo_usd", float("nan")), ("classificado_em", "2026-12-16T18:00:00"),
    ("coletado_em", None)])
def test_ler_chamada_recusa_o_que_o_banco_recusaria(campo, valor):
    linha = _linha_base()
    ler_chamada(linha)  # a linha base passa
    linha[campo] = valor
    with pytest.raises(ValueError):
        ler_chamada(linha)


# ---------------------------------------------------------------------------------------------------------------------
# o cadastro em duas pastas (MOT-538)


def _pasta_a_mais(tmp_path: Path, slug: str) -> Path:
    pasta = tmp_path / "pasta-de-fora"
    falso.escrever_pool(pasta, slug, falso.POOL_ACME.replace('slug = "acme"', f'slug = "{slug}"')
                        .replace('id = "acme-', f'id = "{slug}-'))
    (pasta / "cadastro.toml").write_text(f'marcas = ["{slug}"]\n', encoding="utf-8")
    return pasta


def test_classifica_a_resposta_da_marca_da_pasta_a_mais(dados, classificar, tmp_path, monkeypatch):
    # Sem a pasta a mais, a resposta da marca de fora ficaria "de marca sem pool", sem classificação e sem erro.
    tb.gravar_arquivo(dados, RODADA, resposta(), resposta(prompt="outra-01", marca="outra"))
    codigo, saida, _ = classificar(IasFalsas())
    assert codigo == SAIDA_OK and "1 a classificar, 2 chamadas" in saida and "1 de marca sem pool" in saida
    monkeypatch.setenv("MOTIM_GEO_CADASTRO", str(_pasta_a_mais(tmp_path, "outra")))
    codigo, saida, _ = classificar(IasFalsas())
    assert codigo == SAIDA_OK and "2 a classificar, 4 chamadas" in saida and "0 de marca sem pool" in saida


def test_o_gravar_rotula_a_marca_pela_posicao_na_soma_das_pastas(rodada_no_banco, gravar, tmp_path, monkeypatch):
    # O gravar lê a pasta dos pools do repositório, onde a marca do teste não está: só a pasta a mais dá posição a ela.
    servidor = rodada_no_banco()
    codigo, saida, _ = gravar(servidor)
    assert codigo == SAIDA_OK and f"marca fora dos pools {RODADA}: classificações" in saida
    monkeypatch.setenv("MOTIM_GEO_CADASTRO", str(_pasta_a_mais(tmp_path, "acme")))
    codigo, saida, _ = gravar(servidor)
    assert codigo == SAIDA_OK and f"marca 1 {RODADA}: classificações" in saida and "fora dos pools" not in saida
