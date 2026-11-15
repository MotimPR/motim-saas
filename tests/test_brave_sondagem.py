"""F0: seleção, simulação sem chamada, medição pela régua da produção, cota, retomada e relatório sem nomes."""

import ast
import json
import sqlite3
from datetime import datetime, timezone
from pathlib import Path

import pytest

from brave_falso import TOKEN_FALSO, BraveFalsa, erro_brave, parametros, resposta, resultado
from conftest import AGORA, AdaptadorFalso, inserir_consulta, inserir_pessoa, item
from motim_crawler import etapas, regua
from motim_crawler.brave import sondagem as mod_sondagem
from motim_crawler.brave.sondagem import ErroSelecao, selecionar
from motim_crawler.cli import main
from motim_crawler.localidade import Lugar, localidade_do_trecho
from motim_crawler.registro import ler_registro
from motim_crawler.relogio import relogio_fixo

TEXTOS = {
    "q1": 'site:linkedin.com/in "Direito" "USP" diretor',
    "q2": 'site:linkedin.com/in "Direito" "USP" diretora',
    "q3": 'site:linkedin.com/in "Largo São Francisco" diretor',
    "q4": 'site:linkedin.com/in "Largo de São Francisco" diretor',
}

CONSULTA = '''
[[consulta]]
id = "{id}"
texto = '{texto}'
lista = "direito_usp"
tier = {tier}
enabled = {enabled}
critica = false
fixa_por_estrategia = false
caso_esperado = "perfil com cargo de diretor no título e a escola no trecho"
hipotese = true
'''

CONFIG = """
[api]
count_max = 3
offset_max = 2
intervalo_minimo_segundos = 0.0
timeout_segundos = 5.0

[plano]
cota_mensal = {cota}

[sondagem]
amostra = {amostra}
teto_chamadas = {teto}
"""

Q1 = [
    resultado("ana-a", "Ana A - Diretora Financeira - Alfa | LinkedIn", "Direito pela USP · Localidade: São Paulo"),
    resultado("bia-b", "Bia B - General Counsel - Beta | LinkedIn",
              "Faculdade de Direito da USP · Location: London, England, United Kingdom"),
    resultado("caio-c", "Caio C - CEO - Gama | LinkedIn", "Administração na FGV"),
    resultado("x", "Empresa Zeta | LinkedIn", url="https://www.linkedin.com/company/zeta"),
    resultado("y", "Pessoa Falsa - CEO | LinkedIn", "Direito pela USP",
              url="https://linkedin.com.exemplo.net/in/pessoa-falsa"),
]
Q2 = [
    resultado("ana-a", "Ana A - Diretora Financeira - Alfa | LinkedIn", "Direito pela USP · Localidade: São Paulo"),
    resultado("dani-d", "Dani D - Diretor - Delta | LinkedIn", "USP · Direito · Localidade: Lisboa, Portugal"),
    resultado("eva-banco", "Eva E - Diretora - Épsilon | LinkedIn", "Direito pela USP"),
]
Q3 = [resultado(f"perfil-{i}", f"Pessoa {i} - Diretor - Empresa {i} | LinkedIn", "Largo São Francisco")
      for i in range(12)]


@pytest.fixture
def arquivos(tmp_path):
    def escrever(cota=100, amostra=8, teto=40):
        registro = tmp_path / "consultas.toml"
        registro.write_text("versao = 1\n" + "".join(
            CONSULTA.format(id=i, texto=t, tier=1, enabled="false" if i == "q4" else "true")
            + ('motivo_desligada = "variante de grafia: só com --forcar"\n' if i == "q4" else "")
            for i, t in TEXTOS.items()), encoding="utf-8")
        config = tmp_path / "brave.toml"
        config.write_text(CONFIG.format(cota=cota, amostra=amostra, teto=teto), encoding="utf-8")
        return ["--config-brave", str(config), "--registro", str(registro)]
    return escrever


@pytest.fixture
def brave():
    return BraveFalsa({TEXTOS["q1"]: Q1, TEXTOS["q2"]: Q2, TEXTOS["q3"]: Q3, TEXTOS["q4"]: Q1[:1]})


@pytest.fixture
def token(monkeypatch):
    monkeypatch.setenv("MOTIM_BRAVE_TOKEN", TOKEN_FALSO)


def _sondar(caminho, relogio, saida, transporte, *args, dormir=None):
    """Com --apply, salvo quando o transporte é o proibido (simulação)."""
    esperas = [] if dormir is None else dormir
    if transporte is not _proibido and "--apply" not in args:
        args = (*args, "--apply")
    return main(["--db", str(caminho), "sondar", *args], relogio=relogio, saida=saida,
                transporte_brave=transporte, dormir=esperas.append, monotonico=lambda: 0.0)


def _medidas(caminho):
    conn = sqlite3.connect(caminho)
    conn.row_factory = sqlite3.Row
    try:
        return {r["registro_id"]: dict(r) for r in conn.execute(
            "SELECT c.registro_id, s.* FROM sondagem_consulta s JOIN consultas c ON c.id = s.consulta_id")}
    finally:
        conn.close()


def _serie(caminho):
    conn = sqlite3.connect(caminho)
    try:
        return [tuple(r) for r in conn.execute(
            "SELECT rc.rodada_id, c.registro_id, rc.status, rc.motivo, rc.chamadas FROM rodada_consulta rc "
            "JOIN consultas c ON c.id = rc.consulta_id ORDER BY rc.rowid")]
    finally:
        conn.close()


def _um(caminho, sql, *parametros):
    conn = sqlite3.connect(caminho)
    try:
        return conn.execute(sql, parametros).fetchone()
    finally:
        conn.close()


def _proibido(req):
    raise AssertionError("a simulação não pode chamar a Brave")


# Simulação

def test_simulacao_mostra_consultas_chamadas_e_cota_sem_chamar_nem_gravar(caminho_banco, relogio, saida, arquivos):
    antes = caminho_banco.stat().st_mtime_ns
    assert _sondar(caminho_banco, relogio, saida, _proibido, *arquivos()) == 0
    texto = saida.getvalue()
    assert "[q1] tier 1" in texto and "[q3] tier 1" in texto and "[q4]" not in texto
    assert "chamadas: de 3 a 9" in texto
    assert "cota do mês 2026-11: 0 de 100 usada(s), 100 restante(s)" in texto
    assert "nenhuma chamada feita" in texto
    assert caminho_banco.stat().st_mtime_ns == antes
    assert _um(caminho_banco, "SELECT count(*) FROM rodadas")[0] == 0
    assert _um(caminho_banco, "SELECT count(*) FROM consultas")[0] == 0


def test_simulacao_nao_precisa_de_chave(caminho_banco, relogio, saida, arquivos):
    # Sem MOTIM_BRAVE_TOKEN (a fixture apaga): a simulação roda igual.
    assert _sondar(caminho_banco, relogio, saida, _proibido, *arquivos(), "--consulta", "q1") == 0


def test_simulacao_com_cota_esgotada_avisa(caminho_banco, relogio, saida, arquivos):
    conn = sqlite3.connect(caminho_banco)
    conn.execute("INSERT INTO cota_uso VALUES ('brave_search', '2026-11', 100, ?)", (AGORA,))
    conn.commit()
    conn.close()
    assert _sondar(caminho_banco, relogio, saida, _proibido, *arquivos()) == 0
    assert "cota do mês esgotada" in saida.getvalue()


# Execução

def test_sondagem_mede_pela_regua_e_grava_so_numeros(caminho_banco, conn, relogio, saida, arquivos, brave, token):
    pid = inserir_pessoa(conn, nome="Pessoa Sintética")
    conn.execute("INSERT INTO identificadores (pessoa_id, tipo, valor, versao_chave, fonte, desde) "
                 "VALUES (?, 'linkedin_slug', 'eva-banco', 1, 'manual', ?)", (pid, AGORA))
    pessoas_antes = conn.execute("SELECT count(*) FROM pessoas").fetchone()[0]

    assert _sondar(caminho_banco, relogio, saida, brave, *arquivos()) == 0, saida.getvalue()
    m = _medidas(caminho_banco)
    q1, q2, q3 = m["q1"], m["q2"], m["q3"]
    assert (q1["resultados"], q1["perfis"], q1["escola_curso_ligados"], q1["escola_curso_soltos"]) == (5, 3, 2, 0)
    assert (q1["admissiveis"], q1["decisor_ou_ponte"], q1["ja_no_banco"], q1["novos_unicos"]) == (2, 3, 0, 2)
    assert (q1["exterior"], q1["brasil"], q1["sem_localidade"], q1["exclusivos"]) == (1, 1, 1, 1)
    assert json.loads(q1["descartes"]) == {"host_fora_do_linkedin": 1, "url_nao_perfil": 1}
    assert (q2["resultados"], q2["perfis"], q2["escola_curso_ligados"], q2["escola_curso_soltos"]) == (3, 3, 2, 1)
    assert (q2["admissiveis"], q2["ja_no_banco"], q2["novos_unicos"], q2["exclusivos"]) == (3, 1, 1, 1)
    assert (q2["exterior"], q2["brasil"], q2["sem_localidade"]) == (1, 1, 1)
    assert (q3["paginas"], q3["resultados"], q3["saturada"], q3["parada"]) == (3, 9, 1, "teto")
    assert q1["saturada"] == 0 and q1["parada"] == "fim"
    assert q1["consulta_enviada"].startswith("q=site%3Alinkedin.com%2Fin")

    # A sondagem não cria pessoa nem evidência.
    assert conn.execute("SELECT count(*) FROM pessoas").fetchone()[0] == pessoas_antes
    assert conn.execute("SELECT count(*) FROM evidencias").fetchone()[0] == 0
    rodada = conn.execute("SELECT etapa, status, chamadas, parametros FROM rodadas").fetchone()
    assert (rodada["etapa"], rodada["status"]) == ("sondagem", "ok")
    # Cada página é uma chamada, e a cota do mês soma todas.
    assert rodada["chamadas"] == len(brave.requisicoes) == 2 + 1 + 3
    assert conn.execute("SELECT chamadas FROM cota_uso WHERE mes = '2026-11'").fetchone()[0] == 6
    assert json.loads(rodada["parametros"])["consultas"] == ["q1", "q2", "q3"]


def test_relatorio_agregado_sem_nomes_em_data_com_escrita_atomica(caminho_banco, relogio, saida, arquivos, brave, token):
    assert _sondar(caminho_banco, relogio, saida, brave, *arquivos()) == 0
    destino = caminho_banco.parent / "sondagens" / "sondagem-00001.md"
    texto = destino.read_text(encoding="utf-8")
    assert "## Sondagem da F0" in texto and "| q3 | ok |" in texto and "| sim |" in texto
    assert "Limite informado pela Brave (X-RateLimit-Remaining): 0, 990" in texto
    for nome in ("Ana", "Bia", "Caio", "Dani", "ana-a", "bia-b", "linkedin.com/in/"):
        assert nome not in texto
    assert [p.name for p in destino.parent.iterdir()] == ["sondagem-00001.md"]  # sem temporário largado
    assert str(destino) in saida.getvalue()


def test_cota_que_acaba_no_meio_deixa_as_consultas_pendentes(
        caminho_banco, relogio, saida, arquivos, brave, token):
    # Cota de 4: q1 lê 2 páginas, q2 1, q3 lê 1 e para no meio.
    assert _sondar(caminho_banco, relogio, saida, brave, *arquivos(cota=4)) == 5
    assert _serie(caminho_banco) == [(1, "q1", "ok", None, 2), (1, "q2", "ok", None, 1),
                                     (1, "q3", "pendente", "cota", 1)]
    assert _um(caminho_banco, "SELECT chamadas FROM cota_uso")[0] == 4
    assert "q3" not in _medidas(caminho_banco)  # pendente nunca vira zero
    # Os exclusivos também valem para a rodada parcial.
    assert (_medidas(caminho_banco)["q1"]["exclusivos"], _medidas(caminho_banco)["q2"]["exclusivos"]) == (1, 2)
    assert _um(caminho_banco, "SELECT status, pendentes FROM rodadas WHERE id = 1") == ("parcial", 1)

    # Com a cota esgotada, a seguinte não chama nada e deixa tudo pendente, sem ficar negativa.
    brave.requisicoes.clear()
    assert _sondar(caminho_banco, relogio, saida, brave, *arquivos(cota=4)) == 5
    assert brave.requisicoes == []
    assert [s for s in _serie(caminho_banco) if s[0] == 2] == [(2, "q3", "pendente", "cota", 0),
                                                               (2, "q1", "pendente", "cota", 0),
                                                               (2, "q2", "pendente", "cota", 0)]
    assert _um(caminho_banco, "SELECT chamadas FROM cota_uso")[0] == 4


def test_retomada_pela_pendente(caminho_banco, relogio, saida, arquivos, brave, token):
    assert _sondar(caminho_banco, relogio, saida, brave, *arquivos(cota=4)) == 5
    brave.requisicoes.clear()
    # No mês seguinte, com uma consulta só na amostra, a retomada começa pela pendente.
    dezembro = relogio_fixo(datetime(2026, 12, 1, 12, tzinfo=timezone.utc))
    assert _sondar(caminho_banco, dezembro, saida, brave, *arquivos(cota=4, amostra=1)) == 0
    assert {parametros(r)["q"] for r in brave.requisicoes} == {TEXTOS["q3"]}
    assert _um(caminho_banco, "SELECT chamadas FROM cota_uso WHERE mes = '2026-12'")[0] == 3
    assert _um(caminho_banco, "SELECT chamadas FROM cota_uso WHERE mes = '2026-11'")[0] == 4
    assert _medidas(caminho_banco)["q3"]["saturada"] == 1


def test_simulacao_mostra_a_pendente_primeiro(caminho_banco, relogio, saida, arquivos, brave, token):
    _sondar(caminho_banco, relogio, saida, brave, *arquivos(cota=4))
    saida.truncate(0)
    assert _sondar(caminho_banco, relogio, saida, _proibido, *arquivos(amostra=1)) == 0
    assert "[q3] tier 1 (pendente)" in saida.getvalue() and "[q1]" not in saida.getvalue()


def test_teto_da_sondagem_deixa_o_resto_pendente(caminho_banco, relogio, saida, arquivos, brave, token):
    assert _sondar(caminho_banco, relogio, saida, brave, *arquivos(), "--teto-chamadas", "3") == 5
    assert _serie(caminho_banco) == [(1, "q1", "ok", None, 2), (1, "q2", "ok", None, 1),
                                     (1, "q3", "pendente", "adiado_por_teto", 0)]


def test_429_com_retry_after_na_sondagem(caminho_banco, relogio, saida, arquivos, brave, token):
    vezes = []

    def antes(req):
        if not vezes:
            vezes.append(1)
            return erro_brave(429, cabecalhos={"Retry-After": "2"})
        return None

    brave.antes = antes
    esperas = []
    assert _sondar(caminho_banco, relogio, saida, brave, *arquivos(), "--consulta", "q2", dormir=esperas) == 0
    assert esperas == [2.0]
    # As duas tentativas contam na cota.
    assert _um(caminho_banco, "SELECT chamadas FROM cota_uso")[0] == 2


def test_401_aborta_a_sondagem(caminho_banco, relogio, saida, arquivos, brave, token):
    brave.antes = lambda req: erro_brave(401, codigo="SUBSCRIPTION_TOKEN_INVALID")
    assert _sondar(caminho_banco, relogio, saida, brave, *arquivos()) == 1
    assert len(brave.requisicoes) == 1
    assert _um(caminho_banco, "SELECT status, erros FROM rodadas") == ("abortada", 1)
    assert _serie(caminho_banco) == [(1, "q1", "erro", "erro_api", 1)]


def test_resposta_200_sem_estrutura_vira_erro_e_nao_zero(caminho_banco, relogio, saida, arquivos, brave, token):
    brave.antes = lambda req: (resposta(200, {"type": "search", "query": {"more_results_available": False}})
                               if parametros(req)["q"] == TEXTOS["q1"] else None)
    assert _sondar(caminho_banco, relogio, saida, brave, *arquivos()) == 5
    assert _serie(caminho_banco)[0] == (1, "q1", "erro", "erro_api", 1)
    assert "q1" not in _medidas(caminho_banco) and "q2" in _medidas(caminho_banco)


def test_chave_ausente_nao_grava_nada(caminho_banco, relogio, saida, arquivos, brave):
    assert _sondar(caminho_banco, relogio, saida, brave, *arquivos(), "--apply") == 1
    assert "MOTIM_BRAVE_TOKEN" in saida.getvalue()
    assert brave.requisicoes == []
    assert _um(caminho_banco, "SELECT count(*) FROM rodadas")[0] == 0


def test_chave_nunca_aparece_na_saida_no_relatorio_nem_no_banco(caminho_banco, relogio, saida, arquivos, brave,
                                                                token):
    respostas = iter([erro_brave(500), erro_brave(500), erro_brave(500), erro_brave(429, codigo="QUOTA_LIMITED")])
    brave.antes = lambda req: next(respostas)
    assert _sondar(caminho_banco, relogio, saida, brave, *arquivos()) == 5
    conn = sqlite3.connect(caminho_banco)
    despejo = "\n".join(conn.iterdump())
    conn.close()
    relatorio = (caminho_banco.parent / "sondagens" / "sondagem-00001.md").read_text(encoding="utf-8")
    for texto in (saida.getvalue(), despejo, relatorio):
        assert TOKEN_FALSO not in texto
    assert "detalhe sintético" not in despejo


# Seleção e flag de forçar

def test_desligada_sem_flag_nao_roda(caminho_banco, relogio, saida, arquivos, brave, token):
    assert _sondar(caminho_banco, relogio, saida, brave, *arquivos(), "--consulta", "q4", "--apply") == 2
    assert "desligada" in saida.getvalue() and "--forcar" in saida.getvalue()
    assert brave.requisicoes == []
    assert _um(caminho_banco, "SELECT count(*) FROM rodadas")[0] == 0


def test_desligada_com_flag_roda_e_fica_gravada_na_rodada(caminho_banco, relogio, saida, arquivos, brave, token):
    assert _sondar(caminho_banco, relogio, saida, brave, *arquivos(), "--consulta", "q4", "--forcar", "--apply") == 0
    parametros_rodada = json.loads(_um(caminho_banco, "SELECT parametros FROM rodadas")[0])
    assert parametros_rodada["forcar"] is True and parametros_rodada["forcadas"] == ["q4"]
    assert "forcadas=1" in _um(caminho_banco, "SELECT escopo FROM rodadas")[0]


@pytest.mark.parametrize("args, erro", [
    (["--forcar"], "--forcar só vale"),
    (["--consulta", "q9"], "consulta desconhecida"),
    (["--lista", "outra"], "lista sem consultas"),
    (["--amostra", "0"], "amostra"),
    (["--teto-chamadas", "0"], "teto"),
])
def test_selecao_invalida_sai_com_2_antes_de_gastar(caminho_banco, relogio, saida, arquivos, brave, token, args, erro):
    assert _sondar(caminho_banco, relogio, saida, brave, *arquivos(), *args, "--apply") == 2
    assert erro in saida.getvalue() and brave.requisicoes == []


def test_selecionar_pendentes_primeiro_depois_tier_e_ordem():
    registro = ler_registro("versao = 1\n" + "".join(
        CONSULTA.format(id=i, texto=TEXTOS[i], tier=t, enabled="true") for i, t in (("q1", 2), ("q2", 1), ("q3", 2))))
    sel = selecionar(registro, lista="direito_usp", nomeadas=[], amostra=2, forcar=False, pendentes={"q3"})
    assert [c.id for c in sel.consultas] == ["q3", "q2"] and sel.pendentes == ("q3",)
    sel = selecionar(registro, lista="direito_usp", nomeadas=["q1", "q1"], amostra=1, forcar=False, pendentes=set())
    assert [c.id for c in sel.consultas] == ["q1"]
    with pytest.raises(ErroSelecao):
        selecionar(registro, lista="direito_usp", nomeadas=[], amostra=0, forcar=False, pendentes=set())


# A mesma régua da produção

def test_sondagem_usa_a_mesma_regua_da_descoberta(caminho_banco, conn, relogio, saida, arquivos, brave, token,
                                                   monkeypatch):
    chamadas = []
    original = regua.avaliar_item

    def espiao(item_busca):
        chamadas.append(item_busca.url)
        return original(item_busca)

    monkeypatch.setattr(regua, "avaliar_item", espiao)
    assert _sondar(caminho_banco, relogio, saida, brave, *arquivos(), "--consulta", "q2") == 0
    assert len(chamadas) == 3
    inserir_consulta(conn)
    adaptador = AdaptadorFalso(itens=[item("nova-pessoa", "Nova Pessoa - Diretora - Alfa | LinkedIn",
                                           "Direito pela USP")])
    main(["--db", str(caminho_banco), "rodada", "--etapa", "descoberta", "--fonte", "brave_search", "--apply"],
         relogio=relogio, adaptadores={"brave_search": adaptador}, saida=saida)
    # A descoberta roda as consultas brave_search do banco, e cada item passa pela mesma função.
    depois = chamadas[3:]
    assert depois and all(url.startswith("https://br.linkedin.com/in/nova-pessoa") for url in depois)


def test_sondagem_nao_copia_regra_pura():
    # Nenhuma regra de texto importada direto: tudo passa por regua.avaliar_item.
    fonte = Path(mod_sondagem.__file__).read_text(encoding="utf-8")
    importados = {alias.name for no in ast.walk(ast.parse(fonte)) if isinstance(no, ast.ImportFrom)
                  for alias in no.names}
    proibidos = {"chave_forte", "parse_titulo", "avaliar_escola_curso", "classificar_papel", "marcar",
                 "melhor_evidencia"}
    assert not importados & proibidos
    assert mod_sondagem.regua is etapas.regua is regua


# Localidade

@pytest.mark.parametrize("trecho, lugar", [
    ("Diretor na Alfa · Localidade: São Paulo, São Paulo, Brasil · 500+ conexões", Lugar.BRASIL),
    ("Experience: Beta · Location: London, England, United Kingdom", Lugar.EXTERIOR),
    ("Localidade: Lisboa, Portugal", Lugar.EXTERIOR),
    ("Localidade: Grande São Paulo", Lugar.BRASIL),
    ("LL.M. em New York University · Localidade: São Paulo", Lugar.BRASIL),
    ("LL.M. em New York University", Lugar.SEM_LOCALIDADE),
    ("Localidade: Atlântida", Lugar.SEM_LOCALIDADE),
    ("", Lugar.SEM_LOCALIDADE),
])
def test_localidade_le_so_o_campo_de_localidade(trecho, lugar):
    assert localidade_do_trecho(trecho).lugar == lugar
