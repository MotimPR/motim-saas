"""A Brave na descoberta: ligar a fonte, gate 1, lápide, cota, pendente, teto, simulação, chave e ciclo. Sem rede.

A Brave é o transporte falso em memória (``tests/brave_falso.py``), com as
respostas no formato da busca web; a fixture do conftest barra o urllib real.
"""

import io
import json
import sqlite3

import pytest

from brave_falso import TOKEN_FALSO, BraveFalsa, resultado
from conftest import AGORA, SEGREDO_TESTE
from motim_crawler import banco, regua
from motim_crawler.agenda_config import ConfigCiclo
from motim_crawler.ciclo import ETAPAS_CICLO, Ciclo, Situacao, argv_base_padrao
from motim_crawler.cli import main

TEXTOS = {
    "dusp": 'site:linkedin.com/in "Direito" "USP" diretora',
    "largo": 'site:linkedin.com/in "Largo São Francisco" diretor',
}

CONSULTA = '''
[[consulta]]
id = "{id}"
texto = '{texto}'
lista = "direito_usp"
tier = {tier}
enabled = true
critica = false
fixa_por_estrategia = false
caso_esperado = "perfil com cargo de decisão no título e a escola no trecho"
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
amostra = 8
teto_chamadas = 40
"""

DUSP = [
    resultado("ana-ancora", "Ana Âncora - Diretora Jurídica - Alfa | LinkedIn", "Direito pela USP · Localidade: São Paulo"),
    resultado("bruno-sem-ancora", "Bruno Sem Âncora - Diretor - Beta | LinkedIn", "Administração na FGV"),
    resultado("lia-lapide", "Lia Lápide - Diretora - Gama | LinkedIn", "Faculdade de Direito da USP"),
    resultado("x", "Empresa Zeta | LinkedIn", url="https://www.linkedin.com/company/zeta"),
]
LARGO = [resultado(f"perfil-{i}", f"Pessoa {i} - Diretor - Empresa {i} | LinkedIn", "Largo São Francisco")
         for i in range(5)]


@pytest.fixture
def arquivos(tmp_path):
    def escrever(cota=100):
        registro = tmp_path / "consultas.toml"
        registro.write_text("versao = 1\n" + "".join(
            CONSULTA.format(id=i, texto=t, tier=n) for n, (i, t) in enumerate(TEXTOS.items(), start=1)),
            encoding="utf-8")
        config = tmp_path / "brave.toml"
        config.write_text(CONFIG.format(cota=cota), encoding="utf-8")
        return {"registro": str(registro), "config": str(config)}
    return escrever


@pytest.fixture
def brave():
    return BraveFalsa({TEXTOS["dusp"]: DUSP, TEXTOS["largo"]: LARGO})


def _ligar(caminho, relogio, saida, arquivos):
    assert main(["--db", str(caminho), "fonte", "ligar", "brave_search", "--registro", arquivos["registro"],
                 "--apply"], relogio=relogio, saida=saida) == 0


def _descoberta(caminho, relogio, saida, arquivos, transporte, *extra, apply=True, ambiente=None):
    args = ["--db", str(caminho), "rodada", "--etapa", "descoberta", "--config-brave", arquivos["config"],
            "--registro", arquivos["registro"], *extra]
    if apply:
        args.append("--apply")
    amb = {"MOTIM_BRAVE_TOKEN": TOKEN_FALSO} if ambiente is None else ambiente
    return main(args, relogio=relogio, saida=saida, transporte_brave=transporte, dormir=lambda s: None,
                monotonico=lambda: 0.0, ambiente=amb)


def _proibido(req):
    raise AssertionError("nenhuma chamada à Brave podia sair")


def _serie(conn):
    return [tuple(r) for r in conn.execute(
        "SELECT rc.rodada_id, c.registro_id, rc.status, rc.motivo, rc.chamadas FROM rodada_consulta rc "
        "JOIN consultas c ON c.id = rc.consulta_id ORDER BY rc.rowid")]


# Ligar e desligar a fonte

def test_fonte_ligar_simula_depois_liga_e_sincroniza_o_registro(caminho_banco, conn, relogio, saida, arquivos):
    caminhos = arquivos()
    antes = caminho_banco.read_bytes()
    assert main(["--db", str(caminho_banco), "fonte", "ligar", "brave_search", "--registro", caminhos["registro"]],
                relogio=relogio, saida=saida) == 0
    assert caminho_banco.read_bytes() == antes
    assert "hoje desligada" in saida.getvalue() and "2 consulta(s)" in saida.getvalue()

    _ligar(caminho_banco, relogio, saida, caminhos)
    assert tuple(conn.execute("SELECT enabled, motivo_desligada FROM fontes WHERE codigo = 'brave_search'").fetchone()) \
        == (1, None)
    assert {r[0] for r in conn.execute("SELECT registro_id FROM consultas WHERE enabled = 1")} == {"dusp", "largo"}

    assert main(["--db", str(caminho_banco), "fonte", "desligar", "brave_search", "--motivo", "pausa sintética",
                 "--apply"], relogio=relogio, saida=saida) == 0
    assert tuple(conn.execute("SELECT enabled, motivo_desligada FROM fontes WHERE codigo = 'brave_search'").fetchone()) \
        == (0, "pausa sintética")


def test_fonte_desconhecida_ou_motivo_vazio_recusa(caminho_banco, relogio, saida):
    assert main(["--db", str(caminho_banco), "fonte", "desligar", "nao_existe", "--motivo", "x", "--apply"],
                relogio=relogio, saida=saida) == 2
    assert main(["--db", str(caminho_banco), "fonte", "desligar", "brave_search", "--motivo", "  ", "--apply"],
                relogio=relogio, saida=saida) == 2


# Ponta a ponta

def test_descoberta_pela_brave_admite_quem_tem_ancora_e_recusa_quem_nao_tem(
        caminho_banco, conn, relogio, saida, arquivos, brave, monkeypatch):
    monkeypatch.setenv("MOTIM_LAPIDE_SEGREDO", SEGREDO_TESTE.decode())
    banco.gravar_lapide(conn, "linkedin_slug", "lia-lapide", "pediu_nao_abordar", AGORA, SEGREDO_TESTE)
    caminhos = arquivos()
    _ligar(caminho_banco, relogio, saida, caminhos)
    vistos = []
    original = regua.avaliar_item
    monkeypatch.setattr(regua, "avaliar_item", lambda i: (vistos.append(i.url), original(i))[1])

    assert _descoberta(caminho_banco, relogio, saida, caminhos, brave) == 0

    # Gate 1: só quem tem a âncora no trecho entra no banco, como candidato na lista.
    slugs = {r[0] for r in conn.execute("SELECT valor FROM identificadores WHERE tipo = 'linkedin_slug'")}
    assert "ana-ancora" in slugs
    assert "bruno-sem-ancora" not in slugs and "lia-lapide" not in slugs
    assert {f"perfil-{i}" for i in range(5)} <= slugs
    ana = conn.execute("SELECT p.id, p.status, pl.status AS na_lista FROM pessoas p JOIN identificadores i "
                       "ON i.pessoa_id = p.id JOIN pessoa_lista pl ON pl.pessoa_id = p.id "
                       "WHERE i.valor = 'ana-ancora'").fetchone()
    assert (ana["status"], ana["na_lista"]) == ("candidato", "candidato")
    evidencia = conn.execute("SELECT fonte, trecho FROM evidencias WHERE pessoa_id = ?", (ana["id"],)).fetchone()
    assert tuple(evidencia) == ("brave_search", "Direito pela USP · Localidade: São Paulo")

    rodada = conn.execute("SELECT status, chamadas, novos, descartados, descartes_por_motivo, parametros "
                          "FROM rodadas WHERE etapa = 'descoberta'").fetchone()
    assert rodada["status"] == "ok" and rodada["novos"] == 6
    assert json.loads(rodada["descartes_por_motivo"]) == {"lapide": 1, "sem_escola_curso": 1}
    # A régua é a mesma da sondagem; a página de empresa cai no adaptador, antes dela.
    assert len(vistos) == 8 and not any("company" in url for url in vistos)
    # Duas páginas por consulta (4 e 5 resultados, 3 por página), cada uma contada na cota do banco.
    assert rodada["chamadas"] == len(brave.requisicoes) == 4
    assert conn.execute("SELECT chamadas FROM cota_uso WHERE fonte = 'brave_search'").fetchone()[0] == 4
    assert [s[1:4] for s in _serie(conn)] == [("dusp", "ok", None), ("largo", "ok", None)]
    assert json.loads(rodada["parametros"])["registro_versao"] == 1
    assert all(TOKEN_FALSO not in r.url for r in brave.requisicoes)
    assert TOKEN_FALSO not in saida.getvalue()


def test_simulacao_nao_chama_nem_grava(caminho_banco, relogio, saida, arquivos):
    caminhos = arquivos()
    _ligar(caminho_banco, relogio, saida, caminhos)
    antes = caminho_banco.read_bytes()
    assert _descoberta(caminho_banco, relogio, saida, caminhos, _proibido, apply=False) == 0
    assert caminho_banco.read_bytes() == antes
    texto = saida.getvalue()
    assert "[brave_search] cota do mês 2026-11: 0 de 100 usada(s)" in texto
    assert "rodaria" in texto and "nenhuma chamada feita" in texto


def test_fonte_desligada_nao_monta_a_brave(caminho_banco, conn, relogio, saida, arquivos):
    caminhos = arquivos()
    assert _descoberta(caminho_banco, relogio, saida, caminhos, _proibido) == 0
    assert conn.execute("SELECT count(*) FROM consultas").fetchone()[0] == 0


def test_ligada_sem_chave_pula_com_motivo_sem_erro_fatal(caminho_banco, conn, relogio, saida, arquivos):
    caminhos = arquivos()
    _ligar(caminho_banco, relogio, saida, caminhos)
    assert _descoberta(caminho_banco, relogio, saida, caminhos, _proibido, ambiente={}) == 5
    assert "MOTIM_BRAVE_TOKEN não está definido" in saida.getvalue()
    serie = conn.execute("SELECT status, detalhe FROM rodada_consulta").fetchall()
    assert [r["status"] for r in serie] == ["pulada", "pulada"]
    assert all("MOTIM_BRAVE_TOKEN não definido" in r["detalhe"] for r in serie)
    assert conn.execute("SELECT status FROM rodadas WHERE etapa = 'descoberta'").fetchone()[0] == "parcial"


def test_chave_malformada_e_erro(caminho_banco, relogio, saida, arquivos):
    caminhos = arquivos()
    _ligar(caminho_banco, relogio, saida, caminhos)
    assert _descoberta(caminho_banco, relogio, saida, caminhos, _proibido,
                       ambiente={"MOTIM_BRAVE_TOKEN": "chave com espaço"}) == 1


# Cota, pendente e teto

def test_cota_esgotada_deixa_pendente_e_a_rodada_seguinte_comeca_por_ela(
        caminho_banco, conn, relogio, saida, arquivos, brave):
    caminhos = arquivos(cota=2)
    _ligar(caminho_banco, relogio, saida, caminhos)
    assert _descoberta(caminho_banco, relogio, saida, caminhos, brave) == 5
    assert [s[1:4] for s in _serie(conn)] == [("dusp", "ok", None), ("largo", "pendente", "cota")]
    assert conn.execute("SELECT chamadas FROM cota_uso").fetchone()[0] == 2
    assert len(brave.requisicoes) == 2

    # Com cota de novo, a pendente vem primeiro.
    caminhos = arquivos(cota=100)
    assert _descoberta(caminho_banco, relogio, saida, caminhos, brave) == 0
    segunda = [s for s in _serie(conn) if s[0] == 2]
    assert [s[1] for s in segunda] == ["largo", "dusp"]
    assert brave.chamadas()[2]["q"] == TEXTOS["largo"]


def test_teto_de_chamadas_vale_dentro_da_consulta(caminho_banco, conn, relogio, saida, arquivos, brave):
    # A consulta da USP tem duas páginas; com teto 1, a segunda não sai e a consulta fica pendente.
    caminhos = arquivos()
    _ligar(caminho_banco, relogio, saida, caminhos)
    assert _descoberta(caminho_banco, relogio, saida, caminhos, brave, "--teto-chamadas", "1") == 5
    assert len(brave.requisicoes) == 1 and brave.chamadas()[0]["q"] == TEXTOS["dusp"]
    serie = _serie(conn)
    assert [s[1:4] for s in serie] == [("dusp", "pendente", "adiado_por_teto"), ("largo", "pendente", "adiado_por_teto")]
    assert tuple(conn.execute("SELECT chamadas, pendentes, novos FROM rodadas").fetchone()) == (1, 2, 0)


# O ciclo

class _ProcessoEmMemoria:
    """O filho da descoberta roda aqui mesmo, pela CLI, com a Brave falsa e o ambiente que o ciclo montou."""

    def __init__(self, argv, ambiente, brave, relogio):
        self.argv, self.ambiente, self.brave, self.relogio = argv, ambiente, brave, relogio
        self.returncode = None

    def wait(self, timeout=None):
        if self.returncode is None:
            inicio = self.argv.index("--db")
            self.returncode = main(self.argv[inicio:], relogio=self.relogio, saida=io.StringIO(),
                                   transporte_brave=self.brave, dormir=lambda s: None, monotonico=lambda: 0.0,
                                   ambiente=self.ambiente)
        return self.returncode

    def kill(self):
        pass

    def terminate(self):
        pass


def test_ciclo_com_a_fonte_ligada_e_a_chave_nao_pula_mais_a_descoberta(
        caminho_banco, conn, relogio, saida, arquivos, brave, monkeypatch):
    caminhos = arquivos()
    monkeypatch.setenv("MOTIM_REGISTRO_CONSULTAS", caminhos["registro"])
    monkeypatch.setenv("MOTIM_BRAVE_CONFIG", caminhos["config"])
    config = ConfigCiclo(teto_total_segundos=120, teto_etapa_segundos=60, tetos_por_etapa={}, espera_trava_segundos=1)

    def ciclo(ambiente):
        return Ciclo(caminho_banco, config, horas_validade_exclusoes=24, relogio=relogio, monotonico=lambda: 0.0,
                     dormir=lambda s: None, ambiente=ambiente, argv_base=argv_base_padrao(caminho_banco),
                     etapas=ETAPAS_CICLO[:1], dizer=lambda t: print(t, file=saida),
                     lancar=lambda argv, amb: _ProcessoEmMemoria(argv, amb, brave, relogio))

    # Desligada (o padrão), a guarda pula.
    antes = ciclo({"MOTIM_BRAVE_TOKEN": TOKEN_FALSO}).executar()
    assert [(e.nome, e.situacao) for e in antes.etapas] == [("descoberta", Situacao.PULADA_GUARDA)]
    assert "nenhuma consulta ativa" in antes.etapas[0].detalhe

    _ligar(caminho_banco, relogio, saida, caminhos)
    # Ligada e sem chave, a guarda pula com o motivo.
    sem_chave = ciclo({}).executar()
    assert sem_chave.etapas[0].situacao == Situacao.PULADA_GUARDA
    assert "MOTIM_BRAVE_TOKEN" in sem_chave.etapas[0].detalhe
    assert brave.requisicoes == []

    # Ligada e com chave, a descoberta roda e grava a própria rodada, com a marca do ciclo.
    resultado = ciclo({"MOTIM_BRAVE_TOKEN": TOKEN_FALSO}).executar()
    assert [(e.nome, e.situacao) for e in resultado.etapas] == [("descoberta", Situacao.OK)]
    assert resultado.codigo_saida() == 0
    rodada = conn.execute("SELECT status, escopo, novos, parametros FROM rodadas WHERE etapa = 'descoberta' "
                          "ORDER BY id DESC LIMIT 1").fetchone()
    assert rodada["status"] == "ok" and rodada["escopo"] != "ciclo" and rodada["novos"] == 7
    assert json.loads(rodada["parametros"])["ciclo"]
    assert len(brave.requisicoes) == 4


def test_simulacao_do_ciclo_mostra_que_a_descoberta_rodaria(caminho_banco, relogio, saida, arquivos, monkeypatch):
    caminhos = arquivos()
    _ligar(caminho_banco, relogio, saida, caminhos)

    def proibido(argv, ambiente):
        raise AssertionError("a simulação abriu processo")

    assert main(["--db", str(caminho_banco), "ciclo"], relogio=relogio, saida=saida,
                ambiente={"MOTIM_BRAVE_TOKEN": TOKEN_FALSO}, lancar_processo=proibido) == 0
    assert "[simulação] descoberta: rodaria rodada --etapa descoberta --apply" in saida.getvalue()


def test_a_brave_nasce_desligada(caminho_banco):
    # O Felipe liga depois da F0: nenhuma migração liga a fonte.
    conexao = sqlite3.connect(caminho_banco)
    try:
        assert conexao.execute("SELECT enabled FROM fontes WHERE codigo = 'brave_search'").fetchone()[0] == 0
    finally:
        conexao.close()
