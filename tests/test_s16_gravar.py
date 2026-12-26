"""S16: a gravação do lote. Desligada por padrão; ligada só aqui, contra uma conexão falsa ou o Postgres descartável."""

import json
import tomllib

import pytest

from motim_crawler.s16 import gravar as g
from motim_crawler.s16.__main__ import CONFIG, main

LOTE = {"formato": "s16-1", "regra": "s16-v1", "lido_em": "2026-12-24", "leituras": [{"fonte": "portal_solides", "situacao": "lida"}],
        "vagas": [{"identificador": "empresa-inventada", "titulo": "SENTINELA"}], "contagens": {"no_lote": 1}, "termos": []}
URL = "postgresql://s16:SENTINELA@127.0.0.1:1/banco"


class Banco:
    """Um banco falso que só aceita uma carga por sessão."""

    def __init__(self, resposta=None, erro=None):
        self.resposta, self.erro, self.abertas, self.fechadas, self.lotes = resposta or {"vagas_novas": 1, "sinais_novos": 0}, erro, 0, 0, []

    def conecta(self, url):
        assert url == URL
        self.abertas += 1
        return Conexao(self)


class Conexao:
    def __init__(self, banco):
        self.banco, self.usada = banco, False

    def execute(self, sql, parametros):
        assert sql == "select s16_coletor.carga(%s::jsonb)"
        if self.banco.erro:
            raise self.banco.erro
        if self.usada:
            raise RuntimeError("s16_coletor: a sessão do coletor precisa ser nova")
        self.usada = True
        self.banco.lotes.append(json.loads(parametros[0]))
        return self

    def fetchone(self):
        return (self.banco.resposta,)

    def close(self):
        self.banco.fechadas += 1


@pytest.fixture
def lote(tmp_path):
    caminho = tmp_path / "lote.json"
    caminho.write_text(json.dumps(LOTE), encoding="utf-8")
    return str(caminho)


@pytest.fixture
def ligada(tmp_path):
    caminho = tmp_path / "s16.toml"
    caminho.write_text(CONFIG.read_text(encoding="utf-8").replace("ligada = false", "ligada = true"), encoding="utf-8")
    return str(caminho)


def proibido(url):
    raise AssertionError("abriu conexão com a gravação desligada")


def test_a_gravacao_nasce_desligada_e_nada_conecta(lote, monkeypatch, capsys):
    """A configuração versionada, com o endereço do banco no ambiente: nem assim abre conexão."""
    assert tomllib.loads(CONFIG.read_text(encoding="utf-8"))["gravacao"] == {"ligada": False}
    monkeypatch.setenv(g.VARIAVEL_URL, URL)
    monkeypatch.setattr(g, "conectar", proibido)
    assert main(["gravar", "--lote", lote]) == 7 and main(["gravar", "--lote", lote], conecta=proibido) == 7
    assert "desligada" in capsys.readouterr().err


@pytest.mark.parametrize("valor", ['"true"', "1", '"false"', "[]"])
def test_so_o_verdadeiro_liga(valor, lote, tmp_path, monkeypatch):
    config = tmp_path / "torta.toml"
    config.write_text(CONFIG.read_text(encoding="utf-8").replace("ligada = false", f"ligada = {valor}"), encoding="utf-8")
    monkeypatch.setenv(g.VARIAVEL_URL, URL)
    assert main(["gravar", "--lote", lote, "--config", str(config)], conecta=proibido) == 7


@pytest.mark.parametrize("url", [None, "", "  "])
def test_ligada_sem_o_endereco_nao_grava(url, lote, ligada, monkeypatch, capsys):
    monkeypatch.delenv(g.VARIAVEL_URL, raising=False)
    if url is not None:
        monkeypatch.setenv(g.VARIAVEL_URL, url)
    assert main(["gravar", "--lote", lote, "--config", ligada], conecta=proibido) == 7 and "nada foi gravado" in capsys.readouterr().err


def test_cada_carga_abre_e_fecha_a_propria_conexao(lote, ligada, monkeypatch, capsys):
    monkeypatch.setenv(g.VARIAVEL_URL, URL)
    banco = Banco()
    for vez in (1, 2):
        assert main(["gravar", "--lote", lote, "--config", ligada], conecta=banco.conecta) == 0 and (banco.abertas, banco.fechadas) == (vez, vez)
    assert banco.lotes[0] == {k: LOTE[k] for k in ("formato", "regra", "lido_em", "leituras", "vagas")}  # as contagens da leitura ficam de fora
    saida = capsys.readouterr()
    assert "- vagas_novas: 1" in saida.out and "SENTINELA" not in saida.out + saida.err


@pytest.mark.parametrize(("erro", "dito"), [
    (RuntimeError("s16_coletor: a sessão do coletor precisa ser nova\nCONTEXT: SENTINELA"), "s16_coletor: a sessão do coletor precisa ser nova"),
    (RuntimeError("s16_carga: lote maior que o limite\nDETAIL: SENTINELA"), "s16_carga: lote maior que o limite"),
    (RuntimeError("valor SENTINELA fora do formato"), "RuntimeError"), (ValueError(f"não conectou em {URL}"), "ValueError"), (OSError("x\ns16_carga: SENTINELA"), "OSError")])
def test_o_erro_do_banco_nao_leva_dado_nem_endereco_ao_log(erro, dito, lote, ligada, monkeypatch, capsys):
    monkeypatch.setenv(g.VARIAVEL_URL, URL)
    banco = Banco(erro=erro)
    assert main(["gravar", "--lote", lote, "--config", ligada], conecta=banco.conecta) == 1 and (banco.abertas, banco.fechadas) == (1, 1)
    saida = capsys.readouterr()
    assert saida.err == f"erro: a carga falhou no banco: {dito}\n" and saida.out == ""


@pytest.mark.parametrize("resposta", [[], "SENTINELA", 3])
def test_resposta_sem_contagens_e_falha(resposta, lote, ligada, monkeypatch, capsys):
    monkeypatch.setenv(g.VARIAVEL_URL, URL)
    banco = Banco()
    banco.resposta = resposta
    assert main(["gravar", "--lote", lote, "--config", ligada], conecta=banco.conecta) == 1 and banco.fechadas == 1
    assert "SENTINELA" not in "".join(capsys.readouterr())


@pytest.mark.parametrize("texto", ["nao e json SENTINELA", "[1]", '{"formato": "s10"}', json.dumps(LOTE | {"vagas": None}), json.dumps(LOTE | {"leituras": []}),
                                   json.dumps({k: v for k, v in LOTE.items() if k != "lido_em"}), None])
def test_lote_que_nao_serve_nao_abre_conexao(texto, tmp_path, ligada, monkeypatch, capsys):
    monkeypatch.setenv(g.VARIAVEL_URL, URL)
    caminho = tmp_path / "lote.json"
    if texto is not None:
        caminho.write_text(texto, encoding="utf-8")
    assert main(["gravar", "--lote", str(caminho), "--config", ligada], conecta=proibido) == 2 and "SENTINELA" not in "".join(capsys.readouterr())


def test_conexao_recusada_nao_mostra_o_endereco():
    pytest.importorskip("psycopg")
    with pytest.raises(g.ErroGravacao) as erro:
        g.conectar(URL)
    assert str(erro.value).startswith("não conectou ao banco: ") and "SENTINELA" not in str(erro.value) and "127.0.0.1" not in str(erro.value)
    with pytest.raises(g.ErroGravacao) as erro:
        g.conectar("isto não é um endereço SENTINELA")
    assert "SENTINELA" not in str(erro.value)


def test_tls_so_sai_se_o_endereco_disser(monkeypatch):
    psycopg = pytest.importorskip("psycopg")
    pedidos = []
    monkeypatch.setattr(psycopg, "connect", lambda url, **k: pedidos.append(k))
    g.conectar(URL)
    g.conectar(URL + "?sslmode=verify-full")
    assert pedidos[0]["sslmode"] == "require" and "sslmode" not in pedidos[1]
    assert all(p["autocommit"] and p["prepare_threshold"] is None for p in pedidos)


def test_no_postgres_cada_carga_e_uma_sessao(pg_servidor):
    """Um substituto da função do banco, que anota a sessão de cada carga e recusa a segunda na mesma."""
    nome = pg_servidor.banco_novo()
    with pg_servidor.conectar(nome) as conexao:
        conexao.execute("""
            create schema s16_coletor;
            create table s16_coletor.cargas (sessao int primary key, lote jsonb);
            create function s16_coletor.carga(p jsonb) returns jsonb language plpgsql as $$
            begin
              if exists (select from s16_coletor.cargas where sessao = pg_backend_pid()) then
                raise exception 's16_coletor: a sessão do coletor precisa ser nova';
              end if;
              insert into s16_coletor.cargas values (pg_backend_pid(), p);
              return jsonb_build_object('vagas', jsonb_array_length(p->'vagas'));
            end $$""")
        url = pg_servidor.conninfo(nome)
        assert [g.carrega(LOTE, url) for _ in range(3)] == [{"vagas": 1}] * 3
        assert conexao.execute("select count(*), bool_and(lote ? 'vagas' and not lote ? 'contagens') from s16_coletor.cargas").fetchone() == (3, True)
        outras = conexao.execute("select count(*) from pg_stat_activity where datname = %s and pid <> pg_backend_pid() and backend_type = 'client backend'", (nome,))
        assert outras.fetchone()[0] == 0  # nenhuma ficou aberta
        reusada = g.conectar(url)
        try:
            assert g.carrega(LOTE, url, conecta=lambda _: _SemFechar(reusada)) == {"vagas": 1}
            with pytest.raises(g.ErroGravacao, match="a sessão do coletor precisa ser nova"):
                g.carrega(LOTE, url, conecta=lambda _: _SemFechar(reusada))
        finally:
            reusada.close()


class _SemFechar:
    def __init__(self, conexao):
        self.execute = conexao.execute

    def close(self):
        pass
