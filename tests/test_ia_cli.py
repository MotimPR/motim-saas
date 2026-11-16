"""A CLI monta o cliente da IA na etapa de enriquecimento (decisão 25). Sem rede.

O transporte da Anthropic é falso (TransporteAnthropicFalso), e a fixture do
conftest barra o urllib real. A chave é sintética.
"""

import json

import pytest

from anthropic_falso import CHAVE_FALSA, TransporteAnthropicFalso, ok
from conftest import AGORA, inserir_pessoa
from ia_falsa import resposta_json
from motim_crawler.cli import main
from motim_crawler.enriquecimento import IA_SEM_CHAVE
from motim_crawler.ia import MODELO_PADRAO, VARIAVEL_TOKEN
from motim_crawler.ia_config import CAMINHO_PADRAO, ErroConfigIA, carregar_config

AMBIGUO = "Formada pela USP em 1998, onde estudou Direito"


def candidato(conn, nome="Ana Exemplo", trecho=AMBIGUO):
    pid = inserir_pessoa(conn, nome=nome, cargo="Diretora Financeira", empresa="Alfa")
    conn.execute("INSERT INTO pessoa_lista (pessoa_id, lista_id, status, atualizado_em) VALUES (?, 1, 'candidato', ?)",
                 (pid, AGORA))
    conn.execute(
        "INSERT INTO evidencias (pessoa_id, fonte, url, trecho, prova, forca, coletada_em, versao_regras, ref_origem) "
        "VALUES (?, 'brave_search', 'https://br.linkedin.com/in/x', ?, 'escola_curso', 'fraca', ?, 1, ?)",
        (pid, trecho, AGORA, f"t{pid}"))
    return pid


def _cli(caminho, relogio, saida, *extra, transporte=None, chave=CHAVE_FALSA):
    ambiente = {VARIAVEL_TOKEN: chave} if chave is not None else {}
    return main(["--db", str(caminho), "rodada", "--etapa", "enriquecimento", *extra], relogio=relogio,
                saida=saida, ambiente=ambiente, transporte_ia=transporte)


def _rodada(conn):
    linha = conn.execute("SELECT id, status, chamadas, parametros FROM rodadas ORDER BY id DESC").fetchone()
    parametros = json.loads(linha["parametros"])
    return linha, parametros, parametros.get("resultado", {})


def _status(conn, pid):
    return tuple(conn.execute("SELECT status, motivo FROM pessoa_lista WHERE pessoa_id = ?", (pid,)).fetchone())


# configuração do modelo

def test_config_versionada_traz_o_modelo_marcado_como_hipotese():
    config = carregar_config(CAMINHO_PADRAO)
    assert (config.modelo, config.selo) == (MODELO_PADRAO, "hipótese")


@pytest.mark.parametrize("conteudo, trecho", [
    ('[modelo]\nnome = "claude-haiku-5-5"\n', "selo"),
    ('[modelo]\nnome = "claude haiku"\nselo = "hipótese"\n', "sem espaço"),
    ('[modelo]\nnome = "claude-haiku-5-5"\nselo = "chute"\n', "selo precisa"),
    ('[modelo]\nnome = "claude-haiku-5-5"\nselo = "hipótese"\nchave = "x"\n', "desconhecidas"),
    ('[outra]\nx = 1\n', "seções desconhecidas"),
])
def test_config_da_ia_fora_do_formato_e_erro(tmp_path, conteudo, trecho):
    caminho = tmp_path / "ia.toml"
    caminho.write_text(conteudo, encoding="utf-8")
    with pytest.raises(ErroConfigIA, match=trecho):
        carregar_config(caminho)


# com a chave

def test_simulacao_nao_chama_a_api(conn, caminho_banco, relogio, saida):
    pid = candidato(conn)
    t = TransporteAnthropicFalso()
    assert _cli(caminho_banco, relogio, saida, transporte=t) == 0
    assert t.requisicoes == []
    texto = saida.getvalue()
    assert f"1 com trecho ambíguo: iriam à IA ({MODELO_PADRAO})" in texto and "nenhuma chamada feita" in texto
    assert conn.execute("SELECT count(*) FROM rodadas").fetchone()[0] == 0
    assert conn.execute("SELECT count(*) FROM respostas_ia").fetchone()[0] == 0
    assert _status(conn, pid) == ("candidato", None)


def test_apply_chama_a_api_com_o_modelo_da_configuracao(conn, caminho_banco, relogio, saida, tmp_path):
    pid = candidato(conn)
    config = tmp_path / "ia.toml"
    config.write_text('[modelo]\nnome = "modelo-da-config"\nselo = "hipótese"\n', encoding="utf-8")
    t = TransporteAnthropicFalso(ok(resposta_json()))
    assert _cli(caminho_banco, relogio, saida, "--config-ia", str(config), "--apply", transporte=t) == 0
    assert len(t.requisicoes) == 1
    assert t.corpo()["model"] == "modelo-da-config"
    assert t.requisicoes[0].cabecalhos["x-api-key"] == CHAVE_FALSA
    assert "Ana" not in t.corpo()["messages"][0]["content"]  # o nome sai mascarado
    assert _status(conn, pid) == ("em_analise", None)
    linha, parametros, resultado = _rodada(conn)
    assert (linha["status"], linha["chamadas"]) == ("ok", 1)
    assert (resultado["ia_modelo"], resultado["ia_modelo_selo"]) == ("modelo-da-config", "hipótese")
    assert (resultado["ia_tokens_entrada"], resultado["ia_tokens_saida"]) == (120, 40)
    assert "ia" not in parametros
    assert CHAVE_FALSA not in linha["parametros"] and CHAVE_FALSA not in saida.getvalue()


def test_apply_respeita_o_teto_de_chamadas_da_rodada(conn, caminho_banco, relogio, saida):
    ids = [candidato(conn, nome=n) for n in ("Ana Exemplo", "Bia Exemplo", "Caio Exemplo")]
    t = TransporteAnthropicFalso(ok(resposta_json()), ok(resposta_json()), ok(resposta_json()))
    assert _cli(caminho_banco, relogio, saida, "--teto-chamadas", "1", "--apply", transporte=t) == 5  # parcial
    assert len(t.requisicoes) == 1
    linha, _, resultado = _rodada(conn)
    assert linha["chamadas"] == 1 and resultado["ia_adiada_por_teto"] == 2
    assert [_status(conn, i)[0] for i in ids] == ["em_analise", "candidato", "candidato"]


def test_chave_mal_formada_e_erro_sem_rodada(conn, caminho_banco, relogio, saida):
    candidato(conn)
    t = TransporteAnthropicFalso()
    assert _cli(caminho_banco, relogio, saida, "--apply", transporte=t, chave="chave com espaço") == 1
    assert "mal formado" in saida.getvalue() and "chave com espaço" not in saida.getvalue()
    assert t.requisicoes == [] and conn.execute("SELECT count(*) FROM rodadas").fetchone()[0] == 0


def test_sem_transporte_injetado_usaria_o_urllib_que_os_testes_barram(conn, caminho_banco, relogio, saida):
    # Prova que o caminho de produção é o urllib (e que a fixture o barra).
    candidato(conn)
    assert _cli(caminho_banco, relogio, saida, "--apply") == 1
    assert "urllib real" in saida.getvalue()


# sem a chave

def test_sem_a_chave_a_etapa_segue_sem_ia_e_grava_o_motivo(conn, caminho_banco, relogio, saida):
    pid = candidato(conn)
    bia = candidato(conn, nome="Bia Exemplo", trecho="Bacharel em Direito pela USP")
    t = TransporteAnthropicFalso()
    assert _cli(caminho_banco, relogio, saida, transporte=t, chave=None) == 0
    assert "sem a chave da IA" in saida.getvalue()
    assert _cli(caminho_banco, relogio, saida, "--apply", transporte=t, chave=None) == 0
    assert t.requisicoes == []
    assert f"aviso: {VARIAVEL_TOKEN} não definido" in saida.getvalue()
    linha, parametros, resultado = _rodada(conn)
    assert linha["status"] == "ok" and linha["chamadas"] == 0
    assert parametros["ia"] == resultado["ia"] == IA_SEM_CHAVE
    assert "ia_modelo" not in resultado
    # O ambíguo fica como hoje, sem IA; quem a regra resolve segue.
    assert _status(conn, pid) == ("candidato", None)
    motivo = conn.execute("SELECT motivo FROM campos_enriquecimento WHERE pessoa_id = ? AND campo = 'escola'",
                          (pid,)).fetchone()[0]
    assert motivo == "ambíguo, sem IA disponível"
    assert _status(conn, bia) == ("em_analise", None)
