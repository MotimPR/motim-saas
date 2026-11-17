"""Importador das empresas dos warm leads (decisão 35). CSVs sintéticos, sem rede."""

import io
import json

import pytest

from conftest import MOMENTO, SEGREDO_TESTE
from dados_warm_leads import base_com_rotulos, config_com_piso, escrever, linha
from motim_crawler import banco
from motim_crawler.cli import main
from motim_crawler.empresas import Fila, Rotulo, RotuloDesconhecido, chave_da_empresa, rotulo_de
from motim_crawler.importadores.warm_leads import COLUNAS
from motim_crawler.relogio import relogio_fixo


def _importar(caminho_banco, config, *arquivos, apply=True, relogio=None):
    saida = io.StringIO()
    args = ["--db", str(caminho_banco), "--config-importadores", str(config), "importar", "warm-leads"]
    for arquivo in arquivos:
        args += ["--arquivo", str(arquivo)]
    codigo = main(args + (["--apply"] if apply else []), relogio=relogio or relogio_fixo(MOMENTO), saida=saida)
    return codigo, saida.getvalue()


@pytest.fixture
def config(tmp_path):
    return config_com_piso(tmp_path)


def _empresas(conn):
    return {r["nome"]: (r["rotulo"], r["prioridade"], r["ausente_desde"]) for r in conn.execute(
        "SELECT e.nome, el.rotulo, el.prioridade, el.ausente_desde FROM empresas e "
        "JOIN empresa_lista el ON el.empresa_id = e.id JOIN listas l ON l.id = el.lista_id AND l.codigo = 'warm_leads'")}


# Rótulos

@pytest.mark.parametrize("texto, esperado", [
    ("FORA DA LISTA: clube", Rotulo.FORA_DA_LISTA),
    ("CLIENTE ATIVO: quem decide", Rotulo.CLIENTE_ATIVO),
    ("GRUPO CLIENTE: outra marca", Rotulo.GRUPO_CLIENTE),
    ("EX-CLIENTE: reativação", Rotulo.EX_CLIENTE),
    ("POSSÍVEL PARCEIRA: agência", Rotulo.POSSIVEL_PARCEIRA),
    ('"A CONFIRMAR: operação"', Rotulo.A_CONFIRMAR),
    ("CFO e COO (1º grau) como ponte", Rotulo.SEM_ROTULO),
    ("Sem decisor visível: entrar pelo CEO", Rotulo.SEM_ROTULO),
    ("", Rotulo.SEM_ROTULO),
])
def test_rotulo_pelo_prefixo_do_guia(texto, esperado):
    assert rotulo_de(texto) == esperado


def test_rotulo_em_caixa_alta_desconhecido_e_recusado():
    with pytest.raises(RotuloDesconhecido):
        rotulo_de("OPORTUNIDADE ABERTA: negócio em curso")


def test_chave_da_empresa_pagina_depois_dominio_depois_nome_fraco():
    assert chave_da_empresa("Alfa", pagina="https://www.linkedin.com/company/alfa-sa/").tipo == "linkedin_empresa"
    assert chave_da_empresa("Alfa", site="https://www.alfa.com.br/sobre").valor == "alfa.com.br"
    nome = chave_da_empresa("Alfa S.A.")
    assert (nome.tipo, nome.valor, nome.fraca) == ("nome", "alfa", True)
    assert chave_da_empresa("Confidencial") is None


# Importação

def test_simulacao_conta_por_rotulo_e_prioridade_e_nao_grava(tmp_path, caminho_banco, config):
    arquivo = escrever(tmp_path, "warm.csv", base_com_rotulos())
    codigo, texto = _importar(caminho_banco, config, arquivo, apply=False)
    assert codigo == 0, texto
    assert "[simulação]" in texto and "novas=7" in texto
    for chave in ("rotulo_cliente_ativo=1", "rotulo_fora_da_lista=1", "rotulo_possivel_parceira=1",
                  "rotulo_a_confirmar=1", "rotulo_ex_cliente=1", "rotulo_grupo_cliente=1", "rotulo_sem_rotulo=1",
                  "prioridade_P1=1", "prioridade_P3=1", "fila_venda=2", "fila_parceria=1", "fila_espera=1",
                  "fila_nenhuma=3", "nos_totais_P2=4", "prioridade_P2=5"):
        assert chave in texto, chave
    conn = banco.abrir(caminho_banco, segredo=SEGREDO_TESTE)
    try:
        assert conn.execute("SELECT count(*) FROM empresas").fetchone()[0] == 0
    finally:
        conn.close()


def test_toda_empresa_fica_no_banco_marcada_e_nenhuma_pessoa_e_criada(tmp_path, caminho_banco, config, conn):
    arquivo = escrever(tmp_path, "warm.csv", base_com_rotulos())
    codigo, texto = _importar(caminho_banco, config, arquivo)
    assert codigo == 0, texto
    empresas = _empresas(conn)
    assert len(empresas) == 7
    assert empresas["Clube Sintético"][0] == "fora_da_lista"
    assert empresas["Empresa Sintética Parceira"][0] == "possivel_parceira"
    assert empresas["Empresa Sintética Ex"][:2] == ("ex_cliente", "P3")
    assert conn.execute("SELECT count(*) FROM pessoas").fetchone()[0] == 0
    linha_banco = conn.execute("SELECT e.tipo_chave, e.chave_fraca, e.origem, d.sinais, d.fonte, d.levantado_em "
                               "FROM empresas e JOIN dados_empresa d ON d.empresa_id = e.id "
                               "WHERE e.nome = 'Empresa Sintética Venda'").fetchone()
    assert linha_banco["tipo_chave"] == "nome" and linha_banco["chave_fraca"] == 1
    assert linha_banco["origem"] == "warm_leads" and linha_banco["fonte"] == "sales_navigator"
    assert linha_banco["levantado_em"] == "2026-11-15"
    assert json.loads(linha_banco["sinais"])["grau_decisor"] == 2


def test_recarregar_e_idempotente(tmp_path, caminho_banco, config, conn):
    arquivo = escrever(tmp_path, "warm.csv", base_com_rotulos())
    _importar(caminho_banco, config, arquivo)
    codigo, texto = _importar(caminho_banco, config, arquivo)
    assert codigo == 0 and "sem_mudanca=7" in texto and "novas=0" in texto
    assert conn.execute("SELECT count(*) FROM dados_empresa").fetchone()[0] == 7


def test_levantamento_novo_nao_apaga_o_anterior(tmp_path, caminho_banco, config, conn):
    _importar(caminho_banco, config, escrever(tmp_path, "a.csv", base_com_rotulos()))
    linhas = base_com_rotulos()
    linhas[0] = linha("Empresa Sintética Venda", prioridade="P1", viu="sim (Head de Marketing)",
                      por_onde_entrar="POSSÍVEL PARCEIRA: virou agência")
    codigo, texto = _importar(caminho_banco, config, escrever(tmp_path, "b.csv", linhas))
    assert codigo == 0 and "rotulos_mudados=1" in texto and "levantamentos_novos=1" in texto
    dados = conn.execute("SELECT d.rotulo, d.sinais FROM dados_empresa d JOIN empresas e ON e.id = d.empresa_id "
                         "WHERE e.nome = 'Empresa Sintética Venda' ORDER BY d.id").fetchall()
    assert [d["rotulo"] for d in dados] == ["sem_rotulo", "possivel_parceira"]
    assert json.loads(dados[1]["sinais"])["viu_perfil_ceo"] is True
    assert _empresas(conn)["Empresa Sintética Venda"][0] == "possivel_parceira"


def test_empresa_que_some_da_carga_e_marcada_e_volta(tmp_path, caminho_banco, config, conn):
    base = base_com_rotulos()
    _importar(caminho_banco, config, escrever(tmp_path, "a.csv", base))
    codigo, texto = _importar(caminho_banco, config, escrever(tmp_path, "b.csv", base[1:]))
    assert codigo == 0 and "marcadas_ausentes=1" in texto
    assert _empresas(conn)["Empresa Sintética Venda"][2] is not None
    assert conn.execute("SELECT count(*) FROM empresas").fetchone()[0] == 7
    codigo, texto = _importar(caminho_banco, config, escrever(tmp_path, "c.csv", base))
    assert "voltaram_a_lista=1" in texto and _empresas(conn)["Empresa Sintética Venda"][2] is None


def test_varios_arquivos_sao_a_base_inteira(tmp_path, caminho_banco, config, conn):
    base = base_com_rotulos()
    a = escrever(tmp_path, "p1.csv", base[:3])
    b = escrever(tmp_path, "p2.csv", base[3:])
    codigo, texto = _importar(caminho_banco, config, a, b)
    assert codigo == 0 and "novas=7" in texto
    arquivos = json.loads(conn.execute("SELECT parametros FROM rodadas ORDER BY id DESC").fetchone()[0])["arquivos"]
    assert [x["nome"] for x in arquivos] == ["p1.csv", "p2.csv"]


def test_carga_muito_menor_que_a_anterior_e_recusada(tmp_path, caminho_banco, config, conn):
    base = [linha(f"Empresa Sintética {i}") for i in range(10)]
    _importar(caminho_banco, config, escrever(tmp_path, "a.csv", base))
    codigo, texto = _importar(caminho_banco, config, escrever(tmp_path, "b.csv", base[:3]))
    assert codigo == 1 and "indisponível" in texto
    assert all(v[2] is None for v in _empresas(conn).values())


def test_empresa_repetida_entre_arquivos_e_ignorada_com_motivo(tmp_path, caminho_banco, config, conn):
    a = escrever(tmp_path, "a.csv", [linha("Alfa Sintética S.A.")])
    b = escrever(tmp_path, "b.csv", [linha("ALFA SINTÉTICA SA")])
    codigo, texto = _importar(caminho_banco, config, a, b)
    assert codigo == 0 and "repetida_no_arquivo=1" in texto
    assert conn.execute("SELECT count(*) FROM empresas").fetchone()[0] == 1


@pytest.mark.parametrize("mexer, erro", [
    (lambda l: l.update(prioridade="P4"), "prioridade"),
    (lambda l: l.update(por_onde_entrar="OPORTUNIDADE ABERTA: negócio"), "rótulo desconhecido"),
    (lambda l: l.update(n_1o_grau="dois"), "não é número"),
])
def test_linha_fora_do_formato_recusa_a_carga_inteira(tmp_path, caminho_banco, config, conn, mexer, erro):
    linhas = base_com_rotulos()
    mexer(linhas[2])
    codigo, texto = _importar(caminho_banco, config, escrever(tmp_path, "a.csv", linhas))
    assert codigo == 1 and erro in texto
    assert conn.execute("SELECT count(*) FROM empresas").fetchone()[0] == 0


def test_cabecalho_diferente_do_guia_e_recusado(tmp_path, caminho_banco, config):
    arquivo = escrever(tmp_path, "a.csv", base_com_rotulos(), colunas=COLUNAS[:-1])
    codigo, texto = _importar(caminho_banco, config, arquivo)
    assert codigo == 1 and "cabeçalho" in texto


def test_piso_do_config_real_recusa_carga_pequena(tmp_path, caminho_banco):
    from dados_importadores import CONFIG_REAL
    codigo, texto = _importar(caminho_banco, CONFIG_REAL, escrever(tmp_path, "a.csv", base_com_rotulos()))
    assert codigo == 1 and "piso" in texto


def test_email_ou_telefone_numa_celula_nao_chega_ao_banco(tmp_path, caminho_banco, config, conn):
    linhas = [linha("Empresa Sintética", cargos="Head de Marketing, contato fulana@exemplo.invalid, +55 11 98765-4321")]
    _importar(caminho_banco, config, escrever(tmp_path, "a.csv", linhas))
    gravado = conn.execute("SELECT cargos_decisores FROM dados_empresa").fetchone()[0]
    assert "@" not in gravado and "98765" not in gravado


def test_fila_por_rotulo_cobre_todos_os_rotulos():
    from motim_crawler.empresas import FILA_POR_ROTULO
    assert set(FILA_POR_ROTULO) == set(Rotulo)
    assert FILA_POR_ROTULO[Rotulo.POSSIVEL_PARCEIRA] == Fila.PARCERIA
    assert FILA_POR_ROTULO[Rotulo.EX_CLIENTE] == Fila.VENDA
    assert FILA_POR_ROTULO[Rotulo.A_CONFIRMAR] == Fila.ESPERA
    assert {r for r, f in FILA_POR_ROTULO.items() if f == Fila.NENHUMA} == {
        Rotulo.CLIENTE_ATIVO, Rotulo.GRUPO_CLIENTE, Rotulo.FORA_DA_LISTA}
