"""O dia do Cowork com as duas listas e o levantamento das empresas sem pessoa (decisão 35).

Dados sintéticos, sem rede. Nenhum código daqui abre o LinkedIn: os testes só
escrevem e leem os CSVs que o Cowork preencheria.
"""

import csv
import io

import pytest

from conftest import AGORA, MOMENTO, SEGREDO_TESTE, registrar_sincronizacao
from motim_crawler import dia_cowork
from motim_crawler.cli import main
from motim_crawler.empresas import Sinais, fila_de_parceria
from motim_crawler.lapide import VARIAVEL_SEGREDO, VERSAO_HASH_LAPIDE, hash_chave
from motim_crawler.relogio import relogio_fixo
from test_cowork import _confirmado, _pessoa
from test_warm_leads_gate import empresa_na_lista, pessoa_warm

DATA = "2026-11-13"
CARGO_VELHO = "2026-01-02T00:00:00Z"


def _rodar(caminho, *args, saida=None):
    saida = saida if saida is not None else io.StringIO()
    codigo = main(["--db", str(caminho), *args], relogio=relogio_fixo(MOMENTO), saida=saida)
    return codigo, saida.getvalue()


def _gerar(caminho, apply=True):
    return _rodar(caminho, "cowork", "gerar", "--data", DATA, *(["--apply"] if apply else []))


def _arquivo_levantamento(caminho):
    return caminho.parent / "cowork" / f"cowork-levantamento-{DATA}.csv"


def _ler(caminho_csv):
    return list(csv.DictReader(io.StringIO(caminho_csv.read_text(encoding="utf-8-sig"))))


def _preencher(caminho_csv, destino, resultados):
    """Preenche o levantamento como o Cowork faria; ``resultados`` vai por (tarefa, vaga)."""
    linhas = _ler(caminho_csv)
    for linha in linhas:
        linha.update(resultados.get((int(linha["tarefa"]), int(linha["vaga"])), {"resultado": "não achado"}))
    buffer = io.StringIO()
    escritor = csv.DictWriter(buffer, fieldnames=dia_cowork.COLUNAS_LEVANTAMENTO, lineterminator="\n")
    escritor.writeheader()
    escritor.writerows(linhas)
    destino.write_text(buffer.getvalue(), encoding="utf-8")
    return destino


def _achado(slug, cargo="Head de Marketing", empresa="Alfa Sintética", desde="2024-03"):
    return {"url_perfil": f"https://www.linkedin.com/in/{slug}/", "nome": f"Pessoa {slug}", "cargo_atual": cargo,
            "empresa_atual": empresa, "no_cargo_desde": desde, "resultado": "achado"}


def _importar(caminho, arquivo, apply=True):
    return _rodar(caminho, "cowork", "importar", "--arquivo", str(arquivo), *(["--apply"] if apply else []))


def _id_warm(conn):
    return conn.execute("SELECT id FROM listas WHERE codigo = 'warm_leads'").fetchone()[0]


# Divisão do dia

def test_direito_usp_primeiro_e_warm_leads_so_nas_vagas_que_sobram(caminho_banco, conn):
    for i in range(12):
        _pessoa(conn, f"novo-{i}", nota=10 + i)
    empresa_na_lista(conn, "Alfa Sintética")
    dia = dia_cowork.planejar_dia(conn, MOMENTO.date(), relogio=relogio_fixo(MOMENTO))
    assert len(dia.perfis.linhas) == 10 and dia.levantamentos == ()
    assert {l.lista for l in dia.perfis.linhas} == {"direito_usp"}


def test_sobra_da_direito_usp_vai_para_o_levantamento_com_teto_de_dois_por_empresa(caminho_banco, conn):
    novos = [_pessoa(conn, f"novo-{i}", nota=10 + i) for i in range(5)]
    for i in range(4):
        empresa_na_lista(conn, f"Empresa Sintética {i}")
    dia = dia_cowork.planejar_dia(conn, MOMENTO.date(), relogio=relogio_fixo(MOMENTO))
    assert [l.pessoa_id for l in dia.perfis.linhas] == list(reversed(novos))
    assert [t.vagas for t in dia.levantamentos] == [2, 2, 1]
    assert len(dia.perfis.linhas) + dia.vagas_de_levantamento == 10


def test_reconfirmacoes_primeiro_e_o_teto_de_reconfirmacao_e_das_duas_listas(caminho_banco, conn):
    registrar_sincronizacao(conn)
    direito = [_confirmado(conn, f"conf-{i}", nota=40 + i) for i in range(2)]
    alfa = empresa_na_lista(conn, "Alfa Sintética")
    beta = empresa_na_lista(conn, "Beta Sintética")
    w1 = pessoa_warm(conn, "w1", alfa, "Alfa Sintética", conferido=CARGO_VELHO)
    w2 = pessoa_warm(conn, "w2", beta, "Beta Sintética", conferido=CARGO_VELHO)
    novos = [_pessoa(conn, f"novo-{i}", nota=10 + i) for i in range(3)]
    dia = dia_cowork.planejar_dia(conn, MOMENTO.date(), relogio=relogio_fixo(MOMENTO))
    tipos = [(l.lista, l.tipo.value) for l in dia.perfis.linhas]
    # 2 reconfirmações da Direito USP + 1 da warm_leads (teto 3), depois as confirmações.
    assert tipos[:3] == [("direito_usp", "reconfirmar")] * 2 + [("warm_leads", "reconfirmar")]
    assert [l.pessoa_id for l in dia.perfis.linhas[:2]] == list(reversed(direito))
    assert dia.perfis.linhas[2].pessoa_id in (w1, w2)
    assert [l.pessoa_id for l in dia.perfis.linhas[3:]] == list(reversed(novos))


def test_ordem_do_levantamento_prioridade_sinais_e_grau(caminho_banco, conn):
    p3 = empresa_na_lista(conn, "P3 Sintética", prioridade="P3", sinais=Sinais(viu_perfil_ceo=True, grau_decisor=1))
    p1_grau2 = empresa_na_lista(conn, "P1 Grau Dois", prioridade="P1", sinais=Sinais(grau_decisor=2))
    p1_grau1 = empresa_na_lista(conn, "P1 Grau Um", prioridade="P1", sinais=Sinais(grau_decisor=1))
    p1_caixa = empresa_na_lista(conn, "P1 Caixa", prioridade="P1", sinais=Sinais(historico_caixa=True, grau_decisor=3))
    p1_viu = empresa_na_lista(conn, "P1 Viu", prioridade="P1", sinais=Sinais(viu_perfil_ceo=True))
    dia = dia_cowork.planejar_dia(conn, MOMENTO.date(), relogio=relogio_fixo(MOMENTO))
    assert [t.empresa_id for t in dia.levantamentos] == [p1_viu, p1_caixa, p1_grau1, p1_grau2, p3]


def test_so_a_fila_de_venda_sem_pessoa_e_levantada(caminho_banco, conn):
    venda = empresa_na_lista(conn, "Venda Sintética")
    ex = empresa_na_lista(conn, "Ex Sintética", rotulo="ex_cliente")
    for rotulo in ("cliente_ativo", "grupo_cliente", "possivel_parceira", "a_confirmar", "fora_da_lista"):
        empresa_na_lista(conn, f"{rotulo} Sintética", rotulo=rotulo)
    com_pessoa = empresa_na_lista(conn, "Com Pessoa Sintética")
    pessoa_warm(conn, "ja", com_pessoa, "Com Pessoa Sintética")
    excluida = empresa_na_lista(conn, "Excluída Sintética")
    conn.execute("INSERT INTO exclusoes (tipo, empresa, empresa_chave, motivo, fonte, sincronizada_em, criada_em) "
                 "VALUES ('empresa', 'Excluída Sintética', 'excluida sintetica', 'negociacao_aberta', 'hubspot', ?, ?)",
                 (AGORA, AGORA))
    dia = dia_cowork.planejar_dia(conn, MOMENTO.date(), relogio=relogio_fixo(MOMENTO))
    assert sorted(t.empresa_id for t in dia.levantamentos) == sorted([venda, ex])
    assert excluida not in [t.empresa_id for t in dia.levantamentos]


def test_fila_de_parceria_e_separada_e_nao_ocupa_vaga(caminho_banco, conn):
    parceiras = [empresa_na_lista(conn, f"Parceira {i}", rotulo="possivel_parceira") for i in range(12)]
    dia = dia_cowork.planejar_dia(conn, MOMENTO.date(), relogio=relogio_fixo(MOMENTO))
    assert dia.levantamentos == () and dia.perfis.linhas == ()
    assert [e.empresa_id for e in fila_de_parceria(conn, "warm_leads")] == parceiras


def test_gerar_grava_os_dois_arquivos_e_e_idempotente(caminho_banco, conn):
    _pessoa(conn, "novo-0")
    empresa_na_lista(conn, "Alfa Sintética")
    codigo, texto = _gerar(caminho_banco)
    assert codigo == 0, texto
    perfis = caminho_banco.parent / "cowork" / f"cowork-{DATA}.csv"
    levantamento = _ler(_arquivo_levantamento(caminho_banco))
    assert len(_ler(perfis)) == 1
    assert [(l["tarefa"], l["vaga"], l["buscar"]) for l in levantamento] == [("1", "1", "decisor"), ("1", "2", "ponte")]
    assert levantamento[0]["empresa"] == "Alfa Sintética" and levantamento[0]["url_perfil"] == ""
    assert conn.execute("SELECT count(*) FROM levantamentos WHERE estado = 'pendente'").fetchone()[0] == 1
    codigo, texto = _gerar(caminho_banco)
    assert codigo == 0 and "já existia" in texto
    assert conn.execute("SELECT count(*) FROM levantamentos").fetchone()[0] == 1


def test_gerar_com_lista_mantem_o_arquivo_de_uma_lista_so(caminho_banco, conn):
    _pessoa(conn, "novo-0")
    empresa_na_lista(conn, "Alfa Sintética")
    codigo, texto = _rodar(caminho_banco, "cowork", "gerar", "--data", DATA, "--lista", "direito-usp", "--apply")
    assert codigo == 0, texto
    assert (caminho_banco.parent / "cowork" / f"cowork-direito_usp-{DATA}.csv").exists()
    assert conn.execute("SELECT count(*) FROM levantamentos").fetchone()[0] == 0


# Importação do levantamento

@pytest.fixture
def dia_gerado(caminho_banco, conn):
    registrar_sincronizacao(conn)
    alfa = empresa_na_lista(conn, "Alfa Sintética")
    beta = empresa_na_lista(conn, "Beta Sintética", prioridade="P2")
    codigo, texto = _gerar(caminho_banco)
    assert codigo == 0, texto
    return alfa, beta


def test_levantamento_cria_a_pessoa_pela_chave_forte_com_vinculo_e_confirma(caminho_banco, conn, dia_gerado, tmp_path):
    alfa, beta = dia_gerado
    arquivo = _preencher(_arquivo_levantamento(caminho_banco), tmp_path / "lev.csv",
                         {(1, 1): _achado("decisora-alfa"), (1, 2): _achado("cfo-alfa", cargo="CFO")})
    codigo, texto = _importar(caminho_banco, arquivo)
    assert codigo == 0, texto
    assert "pessoas_novas=2" in texto and "empresas_com_pessoa=1" in texto and "empresas_sem_resultado=1" in texto
    linhas = conn.execute(
        "SELECT p.id, p.status, p.confirmado_em, p.cargo_conferido_em, pl.status AS na_lista, i.valor, v.empresa_id, "
        "v.inicio, v.fonte FROM pessoas p JOIN pessoa_lista pl ON pl.pessoa_id = p.id AND pl.lista_id = ? "
        "JOIN identificadores i ON i.pessoa_id = p.id AND i.tipo = 'linkedin_slug' "
        "JOIN vinculos v ON v.pessoa_id = p.id ORDER BY p.id", (_id_warm(conn),)).fetchall()
    assert [(l["valor"], l["na_lista"], l["empresa_id"], l["inicio"], l["fonte"]) for l in linhas] == [
        ("decisora-alfa", "confirmado", alfa, "2024-03", "cowork"), ("cfo-alfa", "confirmado", alfa, "2024-03", "cowork")]
    assert all(l["confirmado_em"] and l["cargo_conferido_em"] for l in linhas)
    estados = dict(conn.execute("SELECT empresa_id, estado FROM levantamentos").fetchall())
    assert estados == {alfa: "concluido", beta: "sem_resultado"}
    # A empresa com pessoa sai do levantamento; a sem resultado espera o prazo.
    dia = dia_cowork.planejar_dia(conn, MOMENTO.date().replace(day=14), relogio=relogio_fixo(MOMENTO))
    assert dia.levantamentos == ()
    # Os dois entram na fila de venda pela empresa-alvo (decisor e ponte).
    from motim_crawler.fila import LISTA_WARM_LEADS, fila_de_abordagem
    assert len(fila_de_abordagem(conn, LISTA_WARM_LEADS, relogio=relogio_fixo(MOMENTO))) == 2


def test_levantamento_com_cargo_fora_da_regua_nao_confirma(caminho_banco, conn, dia_gerado, tmp_path):
    arquivo = _preencher(_arquivo_levantamento(caminho_banco), tmp_path / "lev.csv",
                         {(1, 1): _achado("analista-alfa", cargo="Analista de Marketing")})
    codigo, texto = _importar(caminho_banco, arquivo)
    assert codigo == 0 and "nao_confirmados_pela_regra_da_lista=1" in texto
    assert conn.execute("SELECT status, motivo FROM pessoa_lista WHERE lista_id = ?",
                        (_id_warm(conn),)).fetchone()[:] == ("estacionado", "abaixo_nivel_decisao")


def test_levantamento_reencontra_quem_ja_esta_na_direito_usp_sem_pular_a_confirmacao_dela(caminho_banco, conn,
                                                                                          tmp_path):
    registrar_sincronizacao(conn)
    alfa = empresa_na_lista(conn, "Alfa Sintética")
    pid = _pessoa(conn, "ex-aluna", empresa="Alfa Sintética", nota=1)
    conn.execute("DELETE FROM pessoa_lista WHERE pessoa_id = ?", (pid,))
    conn.execute("INSERT INTO pessoa_lista (pessoa_id, lista_id, status, atualizado_em) VALUES (?, 1, 'qualificado', ?)",
                 (pid, AGORA))
    codigo, texto = _gerar(caminho_banco)
    assert codigo == 0, texto
    arquivo = _preencher(_arquivo_levantamento(caminho_banco), tmp_path / "lev.csv",
                         {(1, 1): _achado("ex-aluna")})
    codigo, texto = _importar(caminho_banco, arquivo)
    assert codigo == 0 and "pessoas_ja_no_banco=1" in texto and "aguardam_confirmacao_da_outra_lista=1" in texto
    linha = conn.execute("SELECT p.confirmado_em, pl.status FROM pessoas p JOIN pessoa_lista pl ON pl.pessoa_id = p.id "
                         "AND pl.lista_id = ? WHERE p.id = ?", (_id_warm(conn), pid)).fetchone()
    assert linha["confirmado_em"] is None and linha["status"] == "qualificado"
    assert conn.execute("SELECT count(*) FROM pessoas").fetchone()[0] == 1
    assert conn.execute("SELECT empresa_id FROM vinculos WHERE pessoa_id = ?", (pid,)).fetchone()[0] == alfa


def test_levantamento_respeita_a_lapide(caminho_banco, conn, dia_gerado, tmp_path, monkeypatch):
    conn.execute("INSERT INTO lapides (chave_hash, versao_hash, motivo, criada_em) VALUES (?, ?, 'pediu_nao_abordar', ?)",
                 (hash_chave("linkedin_slug", "saiu", SEGREDO_TESTE), VERSAO_HASH_LAPIDE, AGORA))
    arquivo = _preencher(_arquivo_levantamento(caminho_banco), tmp_path / "lev.csv", {(1, 1): _achado("saiu")})
    monkeypatch.setenv(VARIAVEL_SEGREDO, SEGREDO_TESTE.decode())
    codigo, texto = _importar(caminho_banco, arquivo)
    assert codigo == 0 and "ignoradas=1" in texto
    assert conn.execute("SELECT count(*) FROM pessoas").fetchone()[0] == 0


@pytest.mark.parametrize("resultados, erro", [
    ({(1, 1): {"resultado": "achado", "url_perfil": "https://www.linkedin.com/company/alfa"}}, "linkedin.com/in"),
    ({(1, 1): {**_achado("x"), "cargo_atual": ""}}, "exige cargo_atual"),
    ({(1, 1): {"resultado": "talvez"}}, "resultado fora da lista"),
    ({(1, 1): {**_achado("x"), "no_cargo_desde": "há dois anos"}}, "no_cargo_desde"),
    ({(1, 1): _achado("mesmo"), (1, 2): _achado("mesmo")}, "mais de uma vez"),
])
def test_arquivo_de_levantamento_com_erro_e_recusado_inteiro(caminho_banco, conn, dia_gerado, tmp_path, resultados,
                                                              erro):
    arquivo = _preencher(_arquivo_levantamento(caminho_banco), tmp_path / "lev.csv", resultados)
    codigo, texto = _importar(caminho_banco, arquivo)
    assert codigo == 1 and erro in texto and "nada gravado" in texto
    assert conn.execute("SELECT count(*) FROM pessoas").fetchone()[0] == 0
    assert conn.execute("SELECT count(*) FROM levantamentos WHERE estado = 'pendente'").fetchone()[0] == 2


def test_levantamento_incompleto_e_recusado(caminho_banco, conn, dia_gerado, tmp_path):
    arquivo = _preencher(_arquivo_levantamento(caminho_banco), tmp_path / "lev.csv", {})
    linhas = arquivo.read_text(encoding="utf-8").splitlines()
    arquivo.write_text("\n".join(linhas[:-1]) + "\n", encoding="utf-8")
    codigo, texto = _importar(caminho_banco, arquivo)
    assert codigo == 1 and "faltam 1 vaga" in texto


def test_importar_levantamento_em_simulacao_nao_grava(caminho_banco, conn, dia_gerado, tmp_path):
    arquivo = _preencher(_arquivo_levantamento(caminho_banco), tmp_path / "lev.csv", {(1, 1): _achado("d")})
    codigo, texto = _importar(caminho_banco, arquivo, apply=False)
    assert codigo == 0 and "[simulação] levantamento de" in texto and "pessoas_novas=1" in texto
    assert conn.execute("SELECT count(*) FROM pessoas").fetchone()[0] == 0


def test_status_mostra_a_visao_por_empresa_so_com_contagens(caminho_banco, conn, dia_gerado, tmp_path):
    arquivo = _preencher(_arquivo_levantamento(caminho_banco), tmp_path / "lev.csv", {(1, 1): _achado("decisora")})
    _importar(caminho_banco, arquivo)
    codigo, texto = _rodar(caminho_banco, "status")
    assert codigo == 0, texto
    assert "empresas na lista warm_leads: 2 (com pessoa achada: 1, sem pessoa: 1" in texto
    assert "por rótulo: sem_rotulo=2" in texto and "por prioridade: P1=1, P2=1" in texto
    assert "pessoas na lista warm_leads: 1 (confirmado=1)" in texto
    assert "fila de abordagem (warm_leads): 1" in texto
    assert "Pessoa decisora" not in texto and "Alfa Sintética" not in texto


def test_empresas_fila_lista_so_empresas(caminho_banco, conn):
    empresa_na_lista(conn, "Parceira Sintética", rotulo="possivel_parceira")
    codigo, texto = _rodar(caminho_banco, "empresas", "fila", "--lista", "warm-leads", "--fila", "parceria")
    assert codigo == 0 and "fila de parceria (warm_leads): 1 empresa(s)" in texto and "Parceira Sintética" in texto


def test_abordagem_no_hubspot_leva_a_origem_da_lista(conn):
    from motim_crawler.fila import LISTA_DIREITO_USP, LISTA_WARM_LEADS
    from motim_crawler.hubspot.abordagem import config_da_lista
    from motim_crawler.hubspot.config import carregar_config
    config = carregar_config()
    assert config_da_lista(conn, LISTA_DIREITO_USP, config) is config
    assert config_da_lista(conn, LISTA_WARM_LEADS, config).abordagem.valor_origem == "Warm leads"


def test_reconfirmacao_da_warm_leads_com_empresa_nova_fecha_o_vinculo_e_pausa(caminho_banco, conn, tmp_path):
    from test_cowork import _preencher as preencher_perfis
    registrar_sincronizacao(conn)
    alfa = empresa_na_lista(conn, "Alfa Sintética")
    pid = pessoa_warm(conn, "w1", alfa, "Alfa Sintética", conferido=CARGO_VELHO)
    codigo, texto = _gerar(caminho_banco)
    assert codigo == 0, texto
    perfis = caminho_banco.parent / "cowork" / f"cowork-{DATA}.csv"
    assert [(l["pessoa_id"], l["tipo"], l["conferir"]) for l in _ler(perfis)] == [(str(pid), "reconfirmar",
                                                                                   "cargo; empresa")]
    arquivo = preencher_perfis(perfis, tmp_path / "perfis.csv", {pid: {
        "cargo_atual": "Head de Marketing", "empresa_atual": "Outra Empresa Sintética", "resultado": "não confere"}})
    codigo, texto = _rodar(caminho_banco, "cowork", "importar", "--arquivo", str(arquivo), "--apply")
    assert codigo == 0, texto
    assert conn.execute("SELECT status, motivo FROM pessoa_lista WHERE pessoa_id = ? AND lista_id = ?",
                        (pid, _id_warm(conn))).fetchone()[:] == ("pausado", "posicao_nova_fora_do_perfil")
    assert conn.execute("SELECT ate FROM vinculos WHERE pessoa_id = ?", (pid,)).fetchone()[0] is not None
