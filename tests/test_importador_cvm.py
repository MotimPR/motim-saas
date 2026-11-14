"""Importador da CVM: leitura estrita do layout configurado e a carga no banco."""

import json

import pytest

from conftest import AGORA, inserir_pessoa
from dados_importadores import (
    COLUNAS_CVM,
    CPF_SENTINELA,
    NASCIMENTO_SENTINELA,
    administradores_sinteticos,
    config_teste,
    csv_cvm,
    linha_cvm,
)
from motim_crawler.adaptadores import CargaEncoding, CargaIndisponivel, CargaLayout, CargaTruncada
from motim_crawler.cli import main
from motim_crawler.importadores import comum
from motim_crawler.importadores.config import carregar_config
from motim_crawler.importadores.cvm import AdaptadorCvm, chave_cvm, papel_do_cargo
from motim_crawler.papel import Papel

ANO = 2026
NOME_ARQUIVO = f"fre_cia_aberta_administrador_membro_conselho_fiscal_{ANO}.csv"
COM_ANCORA = "Bacharel em Direito pela Faculdade de Direito da Universidade de São Paulo. MBA pelo Insper."
SO_MBA_NA_USP = "Direito pela PUC-SP · MBA pela USP"


def _pasta(tmp_path, dados: bytes):
    pasta = tmp_path / "cvm"
    pasta.mkdir(exist_ok=True)
    (pasta / NOME_ARQUIVO).write_bytes(dados)
    return pasta


def _config(tmp_path, **kwargs):
    return carregar_config(str(config_teste(tmp_path / "importadores.toml", **kwargs)))


def _carregar(tmp_path, dados: bytes, **kwargs):
    return AdaptadorCvm(_pasta(tmp_path, dados), ANO, _config(tmp_path, **kwargs).cvm).carregar()


# Leitura

def test_le_so_as_colunas_mapeadas(tmp_path):
    carga = _carregar(tmp_path, csv_cvm([linha_cvm("Fulana Exemplo de Tal", COM_ANCORA), *administradores_sinteticos(3)]))
    registro = carga.registros[0]
    assert registro.nome == "Fulana Exemplo de Tal" and registro.cnpj == "11111111000111"
    assert registro.cargo_base == "Conselho de Administração (Efetivo)" and registro.versao == 1
    assert registro.data_referencia == "2026-01-01" and registro.data_eleicao == "2026-04-30"
    assert registro.linha == 2
    # CPF e nascimento nunca são lidos, nem em memória.
    assert CPF_SENTINELA not in repr(carga) and NASCIMENTO_SENTINELA not in repr(carga)
    assert not any("cpf" in campo or "nascimento" in campo for campo in vars(registro))


def test_coluna_esperada_ausente_e_erro_de_layout(tmp_path):
    colunas = [c for c in COLUNAS_CVM if c != "Experiencia_Profissional"]
    linhas = [linha[:-1] for linha in administradores_sinteticos(4)]
    with pytest.raises(CargaLayout, match="Experiencia_Profissional"):
        _carregar(tmp_path, csv_cvm(linhas, colunas=colunas))


def test_arquivo_ausente_ou_vazio_e_indisponivel(tmp_path):
    config = _config(tmp_path).cvm
    with pytest.raises(CargaIndisponivel, match="não encontrado"):
        AdaptadorCvm(tmp_path, ANO, config).carregar()
    with pytest.raises(CargaIndisponivel, match="nenhuma linha"):
        _carregar(tmp_path, csv_cvm([]))
    with pytest.raises(CargaIndisponivel, match="abaixo do piso"):
        _carregar(tmp_path, csv_cvm(administradores_sinteticos(2)))


def test_arquivo_truncado_e_erro(tmp_path):
    dados = csv_cvm(administradores_sinteticos(4))
    with pytest.raises(CargaTruncada, match="coluna"):
        _carregar(tmp_path, dados + "22.222.222/0001-99;2026-01-01;1\n".encode("latin-1"))


def test_utf8_lido_como_latin1_e_erro_de_encoding(tmp_path):
    # Arquivo em UTF-8 com acentos: lido no latin-1 declarado, vira mojibake.
    with pytest.raises(CargaEncoding, match="dupla codificação"):
        _carregar(tmp_path, csv_cvm(administradores_sinteticos(4), encoding="utf-8"))


def test_encoding_declarado_utf8_com_arquivo_latin1_e_erro(tmp_path):
    config = config_teste(tmp_path / "importadores.toml")
    config.write_text(config.read_text(encoding="utf-8").replace('encoding = "latin-1"', 'encoding = "utf-8"'),
                      encoding="utf-8")
    adaptador = AdaptadorCvm(_pasta(tmp_path, csv_cvm(administradores_sinteticos(4))), ANO,
                             carregar_config(str(config)).cvm)
    with pytest.raises(CargaEncoding, match="não é utf-8"):
        adaptador.carregar()


def test_papel_pela_tabela_e_fora_dela_pelo_parser(tmp_path):
    tabela = _config(tmp_path).cvm.papel_por_cargo
    assert papel_do_cargo("Conselho de Administração (Efetivo)", tabela) == (Papel.DECISOR, True)
    assert papel_do_cargo("CONSELHO DE ADMINISTRACAO - EFETIVO", tabela) == (Papel.DECISOR, True)
    assert papel_do_cargo("Diretor Financeiro", tabela) == (Papel.DECISOR, False)
    assert papel_do_cargo(None, tabela) == (Papel.INDEFINIDO, False)


# Carga no banco, pela CLI

def _importar(caminho_banco, relogio, saida, tmp_path, dados: bytes, *extra, apply=True, ano=ANO):
    pasta = _pasta(tmp_path, dados)
    config = config_teste(tmp_path / "importadores.toml")
    args = ["--db", str(caminho_banco), "--config-importadores", str(config), "importar", "cvm",
            "--pasta", str(pasta), "--ano", str(ano), *extra]
    if apply:
        args.append("--apply")
    return main(args, relogio=relogio, saida=saida)


def _contagens(conn):
    return {t: conn.execute(f"SELECT count(*) FROM {t}").fetchone()[0]
            for t in ("pessoas", "evidencias", "identificadores", "pessoa_lista", "rodadas")}


def test_simulacao_nao_grava(caminho_banco, conn, relogio, saida, tmp_path):
    antes = _contagens(conn)
    dados = csv_cvm([linha_cvm("Fulana Exemplo de Tal", COM_ANCORA), *administradores_sinteticos(3)])
    assert _importar(caminho_banco, relogio, saida, tmp_path, dados, apply=False) == 0
    assert _contagens(conn) == antes
    assert "[simulação] importação cvm: linhas lidas=4 novas=1 atualizadas=0 sem_mudanca=0 ignoradas=3" in saida.getvalue()


def test_com_ancora_vira_candidato_com_evidencia_localizada(caminho_banco, conn, relogio, saida, tmp_path):
    dados = csv_cvm([*administradores_sinteticos(3), linha_cvm("Fulana Exemplo de Tal", COM_ANCORA)])
    assert _importar(caminho_banco, relogio, saida, tmp_path, dados) == 0
    pessoa = conn.execute("SELECT * FROM pessoas").fetchone()
    assert (pessoa["nome"], pessoa["status"], pessoa["cargo_fonte"], pessoa["papel"]) == (
        "Fulana Exemplo de Tal", "candidato", "cvm", "decisor")
    assert pessoa["empresa"] == "Companhia Fictícia S.A." and pessoa["cargo"] == "Conselho de Administração (Efetivo)"
    assert conn.execute("SELECT status FROM pessoa_lista WHERE pessoa_id = ?", (pessoa["id"],)).fetchone()[0] == "candidato"
    assert comum.pessoa_pela_chave(conn, "cvm", chave_cvm("11111111000111", "Fulana Exemplo de Tal")) == pessoa["id"]
    evidencias = {r["prova"]: r for r in conn.execute("SELECT * FROM evidencias WHERE pessoa_id = ?", (pessoa["id"],))}
    assert set(evidencias) == {"escola_curso", "cargo", "empresa"}
    escola = evidencias["escola_curso"]
    assert escola["forca"] == "forte" and escola["fonte"] == "cvm"
    # Só a frase que prova é gravada, não o texto de formação inteiro.
    assert escola["trecho"] == "Bacharel em Direito pela Faculdade de Direito da Universidade de São Paulo."
    assert escola["localizador"] == f"{NOME_ARQUIVO}, linha 5, CNPJ 11111111000111, documento 90001, versão 1"
    assert escola["fato_em"] == "2026-01-01" and escola["coletada_em"] == AGORA
    assert escola["url"].endswith("fre_cia_aberta_2026.zip") and escola["dominio"] == "dados.cvm.gov.br"
    assert evidencias["cargo"]["forca"] == "forte"
    assert evidencias["cargo"]["trecho"] == "Conselho de Administração: Conselho de Administração (Efetivo), eleito em 2026-04-30"
    despejo = "\n".join(conn.iterdump())
    assert CPF_SENTINELA not in despejo and NASCIMENTO_SENTINELA not in despejo and "Insper" not in despejo


def test_sem_ancora_e_ignorado_sem_gravar_pessoa(caminho_banco, conn, relogio, saida, tmp_path):
    assert _importar(caminho_banco, relogio, saida, tmp_path, csv_cvm(administradores_sinteticos(4))) == 0
    assert conn.execute("SELECT count(*) FROM pessoas").fetchone()[0] == 0
    rodada = conn.execute("SELECT status, buscados, descartados, descartes_por_motivo FROM rodadas").fetchone()
    assert (rodada["status"], rodada["buscados"], rodada["descartados"]) == ("ok", 4, 4)
    assert json.loads(rodada["descartes_por_motivo"]) == {"sem_ancora": 4}


def test_direito_na_puc_e_mba_na_usp_nao_e_ancora(caminho_banco, conn, relogio, saida, tmp_path):
    dados = csv_cvm([linha_cvm("Beltrano Teste de Tal", SO_MBA_NA_USP), *administradores_sinteticos(3)])
    assert _importar(caminho_banco, relogio, saida, tmp_path, dados) == 0
    assert conn.execute("SELECT count(*) FROM pessoas").fetchone()[0] == 0


def test_sem_ancora_so_soma_evidencia_a_quem_ja_existe(caminho_banco, conn, relogio, saida, tmp_path):
    pid = inserir_pessoa(conn, nome="Beltrano Teste de Tal", nome_canonico="beltrano teste de tal",
                         empresa="Companhia Fictícia SA", cargo="Conselheiro", status="confirmado", confirmado_em=AGORA)
    dados = csv_cvm([linha_cvm("Beltrano Teste de Tal", SO_MBA_NA_USP, cargo="10 - Diretor Presidente / Superintendente",
                               orgao="Diretoria"), *administradores_sinteticos(3)])
    assert _importar(caminho_banco, relogio, saida, tmp_path, dados) == 0
    provas = {r[0] for r in conn.execute("SELECT prova FROM evidencias WHERE pessoa_id = ?", (pid,))}
    assert provas == {"cargo", "empresa"}
    # A chave da CVM fica ligada, e nada do que estava preenchido muda.
    assert comum.pessoa_pela_chave(conn, "cvm", chave_cvm("11111111000111", "Beltrano Teste de Tal")) == pid
    pessoa = conn.execute("SELECT cargo, status FROM pessoas WHERE id = ?", (pid,)).fetchone()
    assert tuple(pessoa) == ("Conselheiro", "confirmado")
    rodada = conn.execute("SELECT novos, alterados, parametros FROM rodadas").fetchone()
    assert (rodada["novos"], rodada["alterados"]) == (0, 1)
    assert json.loads(rodada["parametros"])["resultado"]["cargos_divergentes"] == 1


def test_rodar_de_novo_nao_duplica(caminho_banco, conn, relogio, saida, tmp_path):
    dados = csv_cvm([linha_cvm("Fulana Exemplo de Tal", COM_ANCORA), *administradores_sinteticos(3)])
    assert _importar(caminho_banco, relogio, saida, tmp_path, dados) == 0
    primeira = _contagens(conn)
    assert _importar(caminho_banco, relogio, saida, tmp_path, dados) == 0
    assert _contagens(conn) == {**primeira, "rodadas": primeira["rodadas"] + 1}
    segunda = conn.execute("SELECT novos, alterados, duplicados FROM rodadas ORDER BY id DESC LIMIT 1").fetchone()
    assert tuple(segunda) == (0, 0, 1)


def test_ano_seguinte_atualiza_quem_ja_existe(caminho_banco, conn, relogio, saida, tmp_path):
    dados = csv_cvm([linha_cvm("Fulana Exemplo de Tal", COM_ANCORA, referencia="2025-01-01"),
                     *administradores_sinteticos(3)])
    assert _importar(caminho_banco, relogio, saida, tmp_path, dados, ano=2025) == 1  # arquivo do ano errado
    pasta = tmp_path / "cvm"
    (pasta / NOME_ARQUIVO.replace("2026", "2025")).write_bytes(dados)
    assert _importar(caminho_banco, relogio, saida, tmp_path, dados, ano=2025) == 0
    novo = csv_cvm([linha_cvm("Fulana Exemplo de Tal", COM_ANCORA, cargo="10 - Diretor Presidente / Superintendente",
                              orgao="Diretoria", referencia="2026-01-01"), *administradores_sinteticos(3)])
    assert _importar(caminho_banco, relogio, saida, tmp_path, novo) == 0
    assert conn.execute("SELECT count(*) FROM pessoas").fetchone()[0] == 1
    datas = sorted(r[0] for r in conn.execute("SELECT fato_em FROM evidencias WHERE prova = 'cargo'"))
    assert datas == ["2025-01-01", "2026-01-01"]


def test_mesma_pessoa_em_dois_cargos_da_mesma_companhia(caminho_banco, conn, relogio, saida, tmp_path):
    dados = csv_cvm([linha_cvm("Fulana Exemplo de Tal", COM_ANCORA),
                     linha_cvm("Fulana Exemplo de Tal", COM_ANCORA, cargo="10 - Diretor Presidente / Superintendente",
                               orgao="Diretoria"),
                     *administradores_sinteticos(2)])
    assert _importar(caminho_banco, relogio, saida, tmp_path, dados) == 0
    assert conn.execute("SELECT count(*) FROM pessoas").fetchone()[0] == 1
    assert conn.execute("SELECT count(*) FROM evidencias WHERE prova = 'cargo'").fetchone()[0] == 2
    rodada = conn.execute("SELECT novos, alterados FROM rodadas").fetchone()
    assert tuple(rodada) == (1, 1)


def test_versao_superada_e_ignorada(caminho_banco, conn, relogio, saida, tmp_path):
    dados = csv_cvm([linha_cvm("Fulana Exemplo de Tal", COM_ANCORA, versao="1", documento="90001"),
                     linha_cvm("Outra Pessoa de Tal", COM_ANCORA, versao="2", documento="90002"),
                     *administradores_sinteticos(2)])
    assert _importar(caminho_banco, relogio, saida, tmp_path, dados) == 0
    assert [r[0] for r in conn.execute("SELECT nome FROM pessoas")] == ["Outra Pessoa de Tal"]
    assert '"versao_superada": 1' in conn.execute("SELECT descartes_por_motivo FROM rodadas").fetchone()[0]


def test_canonica_ambigua_nao_escolhe_no_chute(caminho_banco, conn, relogio, saida, tmp_path):
    for _ in range(2):
        inserir_pessoa(conn, nome="Fulana Exemplo de Tal", nome_canonico="fulana exemplo de tal",
                       empresa="Companhia Fictícia")
    dados = csv_cvm([linha_cvm("Fulana Exemplo de Tal", COM_ANCORA), *administradores_sinteticos(3)])
    assert _importar(caminho_banco, relogio, saida, tmp_path, dados) == 0
    assert conn.execute("SELECT count(*) FROM evidencias").fetchone()[0] == 0
    assert conn.execute("SELECT count(*) FROM pessoas").fetchone()[0] == 2
    assert "canonica_ambigua=1" in saida.getvalue()


def test_carga_com_erro_nao_grava_nada(caminho_banco, conn, relogio, saida, tmp_path):
    dados = csv_cvm([linha_cvm("Fulana Exemplo de Tal", COM_ANCORA), *administradores_sinteticos(3)])
    assert _importar(caminho_banco, relogio, saida, tmp_path, dados + b"linha;cortada\n") == 1
    assert conn.execute("SELECT count(*) FROM pessoas").fetchone()[0] == 0
    assert conn.execute("SELECT status FROM rodadas").fetchone()[0] == "abortada"


def test_ano_fora_do_intervalo_sai_com_2(caminho_banco, relogio, saida, tmp_path):
    assert _importar(caminho_banco, relogio, saida, tmp_path, csv_cvm(administradores_sinteticos(4)), ano=2031) == 2
