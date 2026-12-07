import json
import os
import subprocess
import sys
import textwrap
from pathlib import Path

import pytest

from conftest import AGORA, SEGREDO_TESTE, AdaptadorFalso, inserir_consulta, item
from motim_crawler import banco
from motim_crawler.adaptadores import ErroConta, ErroCota, ErroTransitorio
from motim_crawler.cli import main
from motim_crawler.trava import TravaBanco

RAIZ = Path(__file__).resolve().parents[1]

ITENS = [
    item("fulana-exemplo", "Fulana Exemplo - Diretora Financeira - Alfa | LinkedIn", "Direito pela USP \u00b7 São Paulo"),
    item("beltrano-teste", "Beltrano Teste - Advogado - Beta Advogados | LinkedIn", "Faculdade de Direito da USP"),
    item("sem-escola", "Ciclano Sem Escola - CEO - Gama | LinkedIn", "Administração na FGV"),
    item("estudante-x", "Estudante X - Estudante de Direito - USP | LinkedIn", "Direito pela USP"),
    item("membro", "Membro do LinkedIn - Diretor - Delta | LinkedIn", "Direito pela USP"),
    item("falecido-y", "Pessoa Y - Conselheiro - Épsilon | LinkedIn", "In memoriam. Direito pela USP."),
]
ITENS.append(type(ITENS[0])(titulo="Empresa Zeta | LinkedIn", trecho="Direito pela USP",
                            url="https://www.linkedin.com/company/zeta"))


def _rodar(caminho, relogio, saida, *extra, adaptadores=None):
    return main(["--db", str(caminho), *extra], relogio=relogio, adaptadores=adaptadores or {}, saida=saida)


def _descoberta(caminho, relogio, saida, adaptador, *extra, apply=True):
    args = ["rodada", "--etapa", "descoberta", "--fonte", adaptador.codigo, *extra]
    if apply:
        args.append("--apply")
    return _rodar(caminho, relogio, saida, *args, adaptadores={adaptador.codigo: adaptador})


# caminho do banco

def test_banco_padrao_e_ancorado_na_raiz_do_clone(tmp_path, monkeypatch, relogio, saida, pythonw_existente):
    from motim_crawler.ciclo import argv_base_padrao
    from motim_crawler.config import CAMINHO_PADRAO_BANCO, caminho_banco

    vistos = []
    for pasta in ("uma", "outra/mais/funda"):
        (tmp_path / pasta).mkdir(parents=True)
        monkeypatch.chdir(tmp_path / pasta)
        vistos.append(caminho_banco(None))
    # De qualquer pasta, o mesmo banco: <clone>/data/motim.db, ao lado do .env que o lançador lê.
    assert vistos[0] == vistos[1] == CAMINHO_PADRAO_BANCO == RAIZ / "data" / "motim.db"
    assert vistos[0].is_absolute()
    # O ciclo passa aos filhos o mesmo caminho.
    assert argv_base_padrao(vistos[0].resolve())[3:5] == ["--db", str(RAIZ / "data" / "motim.db")]

    # O lançador do agendador grava o mesmo caminho, sem --db, rodado de outra pasta.
    pasta = tmp_path / "agenda"
    assert main(["agenda", "instalar", "--pythonw", pythonw_existente, "--saida", str(pasta),
                 "--apply"], relogio=relogio, saida=saida, ambiente={}) == 0
    lancador = (pasta / "motim_lancador.pyw").read_text(encoding="utf-8")
    assert f"BANCO = {str(RAIZ / 'data' / 'motim.db')!r}" in lancador
    assert f"REPO = {str(RAIZ)!r}" in lancador

    # MOTIM_DB continua vencendo o padrão, e --db vence os dois.
    monkeypatch.setenv("MOTIM_DB", str(tmp_path / "outro.db"))
    assert caminho_banco(None) == tmp_path / "outro.db"
    assert caminho_banco(str(tmp_path / "argumento.db")) == tmp_path / "argumento.db"


# init e status

def test_init_simulacao_nao_cria(tmp_path, relogio, saida):
    caminho = tmp_path / "novo" / "motim.db"
    assert _rodar(caminho, relogio, saida, "init") == 0
    assert not caminho.exists() and not caminho.parent.exists()
    assert "0001_inicial.sql" in saida.getvalue() and "simulação" in saida.getvalue()


def test_init_apply_cria_e_e_idempotente(tmp_path, relogio, saida):
    caminho = tmp_path / "novo" / "motim.db"
    assert _rodar(caminho, relogio, saida, "init", "--apply") == 0
    assert caminho.exists()
    assert _rodar(caminho, relogio, saida, "init", "--apply") == 0
    assert _rodar(caminho, relogio, saida, "init") == 0
    assert "migrações a aplicar: nenhuma" in saida.getvalue()


def test_comando_sem_banco_falha_sem_criar(tmp_path, relogio, saida):
    caminho = tmp_path / "errado.db"
    for args in (["status"], ["rodada", "--etapa", "descoberta"], ["repontuar", "--apply"]):
        assert _rodar(caminho, relogio, saida, *args) == 3
    assert not caminho.exists()
    assert "init --apply" in saida.getvalue()


def test_status(caminho_banco, relogio, saida):
    assert _rodar(caminho_banco, relogio, saida, "status") == 0
    texto = saida.getvalue()
    assert "pessoas: 0" in texto and "total bate com a soma por status: sim" in texto
    assert "nenhuma descoberta ok ainda" in texto
    assert "próxima leva: 0 (ficam para depois: 0 pelo teto por empresa, 0 sem empresa)" in texto
    assert "terceira camada (direito_usp, último gate): o gate ainda não rodou" in texto


def test_argumento_invalido_sai_com_2(caminho_banco, relogio, saida):
    with pytest.raises(SystemExit) as exc:
        _rodar(caminho_banco, relogio, saida, "rodada", "--etapa", "raspar")
    assert exc.value.code == 2


# simulação

def test_dry_run_faz_zero_chamadas_e_nao_grava(caminho_banco, conn, relogio, saida):
    inserir_consulta(conn)
    adaptador = AdaptadorFalso(itens=ITENS)
    antes = caminho_banco.read_bytes()
    assert _descoberta(caminho_banco, relogio, saida, adaptador, apply=False) == 0
    assert adaptador.chamadas == []
    assert caminho_banco.read_bytes() == antes
    assert conn.execute("SELECT count(*) FROM rodadas").fetchone()[0] == 0
    assert "Chamadas estimadas: 1" in saida.getvalue()
    assert "nada gravado" in saida.getvalue()
    # E o mesmo adaptador É chamado com --apply: o teste alcança o alvo.
    assert _descoberta(caminho_banco, relogio, saida, adaptador) == 0
    assert len(adaptador.chamadas) == 1


def test_repontuar_simulacao_nao_grava(caminho_banco, conn, relogio, saida):
    assert _rodar(caminho_banco, relogio, saida, "repontuar") == 0
    assert conn.execute("SELECT count(*) FROM rodadas").fetchone()[0] == 0


# descoberta com --apply

def test_descoberta_grava_e_descarta_com_motivo(caminho_banco, conn, relogio, saida):
    inserir_consulta(conn)
    adaptador = AdaptadorFalso(itens=ITENS)
    assert _descoberta(caminho_banco, relogio, saida, adaptador) == 0
    rodada = conn.execute("SELECT * FROM rodadas").fetchone()
    assert rodada["status"] == "ok"
    assert (rodada["buscados"], rodada["novos"], rodada["descartados"]) == (7, 2, 5)
    assert json.loads(rodada["descartes_por_motivo"]) == {
        "estudante": 1, "membro_linkedin": 1, "obituario": 1, "sem_escola_curso": 1, "url_nao_perfil": 1}
    assert rodada["descartados"] == sum(json.loads(rodada["descartes_por_motivo"]).values())

    # Gate do banco é largo: o advogado entra, com rótulo.
    pessoas = {r["nome"]: r for r in conn.execute("SELECT * FROM pessoas")}
    assert set(pessoas) == {"Fulana Exemplo", "Beltrano Teste"}
    assert all(p["status"] == "candidato" for p in pessoas.values())
    assert "advocacia" in pessoas["Beltrano Teste"]["marcas"]
    assert pessoas["Fulana Exemplo"]["papel"] == "decisor"

    serie = conn.execute("SELECT * FROM rodada_consulta").fetchone()
    assert (serie["status"], serie["resultados"], serie["novos_unicos"], serie["descartados"]) == ("ok", 7, 2, 5)
    ident = conn.execute("SELECT valor FROM identificadores ORDER BY valor").fetchall()
    assert [r[0] for r in ident] == ["beltrano-teste", "fulana-exemplo"]
    assert conn.execute("SELECT count(*) FROM pessoa_lista").fetchone()[0] == 2


def test_segunda_rodada_deduplica_sem_inflar_evidencia(caminho_banco, conn, relogio, saida):
    inserir_consulta(conn)
    adaptador = AdaptadorFalso(itens=ITENS[:2])
    _descoberta(caminho_banco, relogio, saida, adaptador)
    _descoberta(caminho_banco, relogio, saida, adaptador)
    assert conn.execute("SELECT count(*) FROM pessoas").fetchone()[0] == 2
    segunda = conn.execute("SELECT novos, duplicados FROM rodadas ORDER BY id DESC").fetchone()
    assert tuple(segunda) == (0, 2)
    # Mesma pessoa, url, fonte e consulta: a evidência não duplica.
    assert conn.execute("SELECT count(*) FROM evidencias").fetchone()[0] == 2


def test_relatorio_escrito_sem_nomes(caminho_banco, conn, relogio, saida):
    inserir_consulta(conn)
    _descoberta(caminho_banco, relogio, saida, AdaptadorFalso(itens=ITENS))
    relatorios = list((caminho_banco.parent / "relatorios").iterdir())
    assert [p.name for p in relatorios] == ["rodada-00001-descoberta.md"]
    texto = relatorios[0].read_text(encoding="utf-8")
    assert "Novos: 2" in texto and "sem_escola_curso: 1" in texto
    assert "Fulana" not in texto and "fulana-exemplo" not in texto


def test_fonte_desligada_so_roda_quando_nomeada(caminho_banco, conn, relogio, saida):
    inserir_consulta(conn)
    adaptador = AdaptadorFalso(itens=ITENS)
    assert _rodar(caminho_banco, relogio, saida, "rodada", "--etapa", "descoberta", "--apply",
                  adaptadores={"brave_search": adaptador}) == 0
    assert adaptador.chamadas == []


def test_lapide_barra_na_descoberta(caminho_banco, conn, relogio, saida, monkeypatch):
    monkeypatch.setenv("MOTIM_LAPIDE_SEGREDO", SEGREDO_TESTE.decode())
    banco.gravar_lapide(conn, "linkedin_slug", "fulana-exemplo", "pediu_nao_abordar", AGORA, SEGREDO_TESTE)
    inserir_consulta(conn)
    assert _descoberta(caminho_banco, relogio, saida, AdaptadorFalso(itens=ITENS[:1])) == 0
    assert conn.execute("SELECT count(*) FROM pessoas").fetchone()[0] == 0
    assert json.loads(conn.execute("SELECT descartes_por_motivo FROM rodadas").fetchone()[0]) == {"lapide": 1}


def test_lapide_sem_segredo_recusa_a_rodada(caminho_banco, conn, relogio, saida):
    banco.gravar_lapide(conn, "linkedin_slug", "outra", "pediu_nao_abordar", AGORA, SEGREDO_TESTE)
    inserir_consulta(conn)
    assert _descoberta(caminho_banco, relogio, saida, AdaptadorFalso(itens=ITENS[:1])) == 1
    assert conn.execute("SELECT count(*) FROM pessoas").fetchone()[0] == 0
    assert conn.execute("SELECT status FROM rodadas").fetchone()[0] == "abortada"


# erros e saídas

def test_erro_de_conta_aborta(caminho_banco, conn, relogio, saida):
    inserir_consulta(conn)
    assert _descoberta(caminho_banco, relogio, saida, AdaptadorFalso(erro=ErroConta("403", http_status=403))) == 1
    rodada = conn.execute("SELECT status, chamadas, erros FROM rodadas").fetchone()
    assert tuple(rodada) == ("abortada", 1, 1)
    serie = conn.execute("SELECT status, motivo, http_status FROM rodada_consulta").fetchone()
    assert tuple(serie) == ("erro", "erro_api", 403)


def test_cota_para_e_deixa_pendente_e_proxima_comeca_por_ela(caminho_banco, conn, relogio, saida):
    primeira = inserir_consulta(conn, texto="consulta 1")
    segunda = inserir_consulta(conn, texto="consulta 2", tier=2)
    assert _descoberta(caminho_banco, relogio, saida, AdaptadorFalso(erro=ErroCota("429", http_status=429))) == 5
    assert conn.execute("SELECT status, pendentes FROM rodadas").fetchone()[:] == ("parcial", 2)
    series = conn.execute("SELECT consulta_id, status, motivo FROM rodada_consulta ORDER BY consulta_id").fetchall()
    assert [tuple(s) for s in series] == [(primeira, "pendente", "cota"), (segunda, "pendente", "cota")]
    # A próxima rodada começa pela pendente de maior prioridade, não "do zero".
    adaptador = AdaptadorFalso(itens=[])
    assert _descoberta(caminho_banco, relogio, saida, adaptador, "--teto-chamadas", "1") == 5
    assert [c.id for c in adaptador.chamadas] == [primeira]


def test_erro_transitorio_nao_vira_zero(caminho_banco, conn, relogio, saida):
    inserir_consulta(conn)
    assert _descoberta(caminho_banco, relogio, saida, AdaptadorFalso(erro=ErroTransitorio("500", http_status=500))) == 5
    assert conn.execute("SELECT status, erros FROM rodadas").fetchone()[:] == ("parcial", 1)
    assert conn.execute("SELECT status, resultados FROM rodada_consulta").fetchone()[:] == ("erro", 0)


def test_resposta_com_estrutura_errada_e_erro(caminho_banco, conn, relogio, saida):
    inserir_consulta(conn)

    class Torto(AdaptadorFalso):
        def buscar(self, consulta):
            self.chamadas.append(consulta)
            return {"results": []}

    assert _descoberta(caminho_banco, relogio, saida, Torto()) == 5
    assert conn.execute("SELECT status, detalhe FROM rodada_consulta").fetchone()[0] == "erro"


def test_teto_de_chamadas_deixa_pendente(caminho_banco, conn, relogio, saida):
    inserir_consulta(conn, texto="a")
    inserir_consulta(conn, texto="b")
    adaptador = AdaptadorFalso(itens=[])
    assert _descoberta(caminho_banco, relogio, saida, adaptador, "--teto-chamadas", "1") == 5
    assert len(adaptador.chamadas) == 1
    assert conn.execute("SELECT motivo FROM rodada_consulta WHERE status = 'pendente'").fetchone()[0] == "adiado_por_teto"


def test_excecao_inesperada_fecha_a_rodada_como_abortada(caminho_banco, conn, relogio, saida):
    inserir_consulta(conn)
    assert _descoberta(caminho_banco, relogio, saida, AdaptadorFalso(erro=ValueError("bug"))) == 1
    rodada = conn.execute("SELECT status, terminada_em, erro FROM rodadas").fetchone()
    assert rodada["status"] == "abortada" and rodada["terminada_em"] and "ValueError" in rodada["erro"]


def test_ctrl_c_grava_interrompida_e_guarda_o_que_ja_entrou(caminho_banco, conn, relogio, saida):
    inserir_consulta(conn, texto="a")
    inserir_consulta(conn, texto="b")

    class InterrompeNaSegunda(AdaptadorFalso):
        def buscar(self, consulta):
            if len(self.chamadas) == 1:
                self.chamadas.append(consulta)
                raise KeyboardInterrupt
            return super().buscar(consulta)

    assert _descoberta(caminho_banco, relogio, saida, InterrompeNaSegunda(itens=ITENS[:1])) == 130
    rodada = conn.execute("SELECT * FROM rodadas").fetchone()
    assert rodada["status"] == "interrompida" and rodada["terminada_em"] == AGORA
    assert (rodada["chamadas"], rodada["novos"]) == (1, 1)
    assert conn.execute("SELECT count(*) FROM pessoas").fetchone()[0] == 1
    assert "interrompida" in saida.getvalue()


# rodadas órfãs

def _orfa(conn) -> int:
    cursor = conn.execute("INSERT INTO rodadas (etapa, status, escopo, parametros, versao, versao_regras, iniciada_em) "
                          "VALUES ('descoberta', 'em_andamento', 'x', '{}', 'v', 1, '2026-11-12T10:00:00Z') "
                          "RETURNING id")
    return cursor.fetchone()[0]


@pytest.mark.parametrize("comando", [
    ["rodada", "--etapa", "descoberta", "--apply"],
    ["repontuar", "--apply"],
    ["init", "--apply"],
])
def test_largada_fecha_rodada_orfa(caminho_banco, conn, relogio, saida, comando):
    orfa = _orfa(conn)
    assert _rodar(caminho_banco, relogio, saida, *comando) == 0
    linha = conn.execute("SELECT status, terminada_em, erro FROM rodadas WHERE id = ?", (orfa,)).fetchone()
    assert linha["status"] == "interrompida" and linha["terminada_em"] == AGORA and "órfã" in linha["erro"]
    assert "órfã" in saida.getvalue()


def test_simulacao_nao_mexe_em_orfa(caminho_banco, conn, relogio, saida):
    orfa = _orfa(conn)
    _rodar(caminho_banco, relogio, saida, "rodada", "--etapa", "descoberta")
    assert conn.execute("SELECT status FROM rodadas WHERE id = ?", (orfa,)).fetchone()[0] == "em_andamento"


def test_orfa_so_e_fechada_depois_da_trava(caminho_banco, conn, relogio, saida):
    # Com outra rodada viva segurando a trava, a linha dela não pode ser fechada.
    orfa = _orfa(conn)
    with TravaBanco(caminho_banco):
        assert _rodar(caminho_banco, relogio, saida, "rodada", "--etapa", "descoberta", "--apply") == 4
    assert conn.execute("SELECT status FROM rodadas WHERE id = ?", (orfa,)).fetchone()[0] == "em_andamento"


# trava entre processos

def test_segunda_rodada_em_outro_processo_recusa(caminho_banco):
    ambiente = {**os.environ, "PYTHONPATH": str(RAIZ / "src"), "PYTHONUTF8": "1"}
    segurar = textwrap.dedent(f"""
        import sys, time
        from pathlib import Path
        from motim_crawler.trava import TravaBanco
        with TravaBanco(Path({str(caminho_banco)!r})):
            print("travado", flush=True)
            sys.stdin.readline()
    """)
    dono = subprocess.Popen([sys.executable, "-c", segurar], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                            text=True, env=ambiente)
    try:
        assert dono.stdout.readline().strip() == "travado"
        segunda = subprocess.run(
            [sys.executable, "-m", "motim_crawler", "--db", str(caminho_banco), "rodada", "--etapa", "descoberta", "--apply"],
            capture_output=True, text=True, env=ambiente, timeout=60)
        assert segunda.returncode == 4
        assert "RECUSADO" in segunda.stdout and "outra rodada" in segunda.stdout
    finally:
        dono.stdin.write("\n")
        dono.stdin.flush()
        dono.wait(timeout=30)
    # Trava solta: agora passa.
    terceira = subprocess.run(
        [sys.executable, "-m", "motim_crawler", "--db", str(caminho_banco), "rodada", "--etapa", "descoberta", "--apply"],
        capture_output=True, text=True, env=ambiente, timeout=60)
    assert terceira.returncode == 0, terceira.stdout + terceira.stderr


def test_modulo_executavel():
    ambiente = {**os.environ, "PYTHONPATH": str(RAIZ / "src")}
    r = subprocess.run([sys.executable, "-m", "motim_crawler", "--help"], capture_output=True, text=True, env=ambiente)
    assert r.returncode == 0 and "init" in r.stdout and "repontuar" in r.stdout


# Confirmado é o fim da linha: nenhuma etapa muda o status por conta própria.

def test_etapas_nao_mudam_status_de_confirmado(caminho_banco, conn, relogio, saida):
    inserir_consulta(conn)
    adaptador = AdaptadorFalso(itens=ITENS[:1])
    _descoberta(caminho_banco, relogio, saida, adaptador)
    pid = conn.execute("SELECT id FROM pessoas").fetchone()[0]
    conn.execute("UPDATE pessoas SET status = 'confirmado', confirmado_em = ?, nota = 1 WHERE id = ?", (AGORA, pid))
    conn.execute("UPDATE pessoa_lista SET status = 'confirmado', abordado_em = ?, hubspot_id = 'hs-1' "
                 "WHERE pessoa_id = ?", (AGORA, pid))
    transicoes = conn.execute("SELECT count(*) FROM transicoes").fetchone()[0]
    por_lista = conn.execute("SELECT count(*) FROM transicoes_lista").fetchone()[0]
    # A descoberta reencontra a pessoa e a re-pontuação muda a nota; o status fica.
    assert _descoberta(caminho_banco, relogio, saida, adaptador) == 0
    assert _rodar(caminho_banco, relogio, saida, "repontuar", "--apply") == 0
    assert conn.execute("SELECT status FROM pessoas WHERE id = ?", (pid,)).fetchone()[0] == "confirmado"
    assert conn.execute("SELECT status FROM pessoa_lista WHERE pessoa_id = ?", (pid,)).fetchone()[0] == "confirmado"
    assert conn.execute("SELECT nota FROM pessoas WHERE id = ?", (pid,)).fetchone()[0] != 1
    assert conn.execute("SELECT count(*) FROM transicoes").fetchone()[0] == transicoes
    assert conn.execute("SELECT count(*) FROM transicoes_lista").fetchone()[0] == por_lista
