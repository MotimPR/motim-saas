"""Importador do Connections.csv: leitura do formato real e a carga no banco."""

import json
from datetime import date

import pytest

from conftest import AGORA, SEGREDO_TESTE, inserir_pessoa
from dados_importadores import (
    CABECALHO_CONNECTIONS,
    config_teste,
    conexoes_sinteticas,
    csv_connections,
    linha_conexao,
)
from motim_crawler import banco
from motim_crawler.adaptadores import CargaEncoding, CargaIndisponivel, CargaLayout, CargaTruncada
from motim_crawler.cli import main
from motim_crawler.importadores import comum
from motim_crawler.importadores.config import ConfigCarga
from motim_crawler.importadores.connections import AdaptadorConnections, ler_data_conexao

CONFIG = ConfigCarga(piso_linhas=3, fracao_minima_anterior=0.5, limite_linhas_sujas=0.25)


def _arquivo(tmp_path, dados: bytes, nome="Connections.csv"):
    caminho = tmp_path / nome
    caminho.write_bytes(dados)
    return caminho


def _carregar(tmp_path, dados: bytes, config=CONFIG):
    return AdaptadorConnections(_arquivo(tmp_path, dados), config).carregar()


# Leitura do formato real

def test_pula_os_avisos_antes_do_cabecalho(tmp_path):
    carga = _carregar(tmp_path, csv_connections(conexoes_sinteticas(4)))
    assert carga.linhas_lidas == 4
    primeira = carga.registros[0]
    assert primeira.nome == "Pessoa0 Sintética" and primeira.url == "https://www.linkedin.com/in/pessoa-sintetica-0"
    assert primeira.empresa == "Empresa Fictícia 0" and primeira.cargo == "Analista de Teste"
    assert primeira.conectado_em == date(2026, 11, 10)
    # Localizador: a linha física do arquivo (3 de aviso, 1 de cabeçalho).
    assert primeira.linha == 5


def test_aceita_bom_e_arquivo_sem_aviso(tmp_path):
    com_bom = _carregar(tmp_path, csv_connections(conexoes_sinteticas(3), bom=True))
    sem_aviso = _carregar(tmp_path, csv_connections(conexoes_sinteticas(3), aviso=False, bom=True))
    assert [r.nome for r in com_bom.registros] == [r.nome for r in sem_aviso.registros]
    assert com_bom.registros[0].nome == "Pessoa0 Sintética"


def test_coluna_de_email_descartada_na_borda(tmp_path):
    linhas = [linha_conexao("Fulana", "Exemplo", "fulana-exemplo", email="fulana.secreta@exemplo.invalid"),
              *conexoes_sinteticas(3)]
    carga = _carregar(tmp_path, csv_connections(linhas))
    for registro in carga.registros:
        assert not any("email" in campo for campo in vars(registro))
        assert "@exemplo.invalid" not in repr(registro)


def test_virgula_dentro_do_cargo_nao_parte_a_linha(tmp_path):
    linhas = [linha_conexao("Fulana", "Exemplo", "fulana-exemplo", cargo="Diretora, Jurídico"), *conexoes_sinteticas(3)]
    assert _carregar(tmp_path, csv_connections(linhas)).registros[0].cargo == "Diretora, Jurídico"


def test_arquivo_vazio_e_indisponivel(tmp_path):
    with pytest.raises(CargaIndisponivel, match="vazio"):
        _carregar(tmp_path, b"")
    with pytest.raises(CargaIndisponivel, match="nenhuma linha"):
        _carregar(tmp_path, csv_connections([]))
    with pytest.raises(CargaIndisponivel, match="abaixo do piso"):
        _carregar(tmp_path, csv_connections(conexoes_sinteticas(2)))


def test_arquivo_ausente_e_indisponivel(tmp_path):
    with pytest.raises(CargaIndisponivel, match="não encontrado"):
        AdaptadorConnections(tmp_path / "nao-existe.csv", CONFIG).carregar()


def test_linha_truncada_invalida_a_carga(tmp_path):
    linhas = conexoes_sinteticas(5)
    linhas[3] = "Pessoa3,Sintética,https://www.linkedin.com/in/pessoa-sintetica-3"
    with pytest.raises(CargaTruncada, match="linha 8"):
        _carregar(tmp_path, csv_connections(linhas))


def test_aspas_sem_fim_invalida_a_carga(tmp_path):
    dados = csv_connections(conexoes_sinteticas(4)) + b'Corte,No Meio,https://www.linkedin.com/in/corte,"sem fim'
    with pytest.raises(CargaTruncada):
        _carregar(tmp_path, dados)


def test_cabecalho_ausente_e_erro_de_layout(tmp_path):
    cabecalho = CABECALHO_CONNECTIONS.replace("Connected On", "Conectado em")
    with pytest.raises(CargaLayout, match="cabeçalho"):
        _carregar(tmp_path, csv_connections(conexoes_sinteticas(4), cabecalho=cabecalho))


def test_encoding_errado_e_erro(tmp_path):
    texto = csv_connections(conexoes_sinteticas(4)).decode("utf-8")
    with pytest.raises(CargaEncoding, match="utf-8-sig"):
        _carregar(tmp_path, texto.encode("latin-1"))


def test_dupla_codificacao_acima_do_limite_e_erro_e_abaixo_ignora_a_linha(tmp_path):
    # UTF-8 lido como latin-1 e regravado em UTF-8: "Sintética" vira "SintÃ©tica".
    estragado = csv_connections(conexoes_sinteticas(4)).decode("utf-8").encode("utf-8").decode("latin-1")
    with pytest.raises(CargaEncoding, match="dupla codificação"):
        _carregar(tmp_path, estragado.encode("utf-8"))
    linhas = [linha_conexao("Fulana", "SintÃ©tica", "fulana-x"), *conexoes_sinteticas(4)]
    carga = _carregar(tmp_path, csv_connections(linhas))
    assert carga.linhas_sujas == 1 and carga.registros[0].sujo


def test_data_da_conexao():
    assert ler_data_conexao("14 Nov 2026") == date(2026, 11, 14)
    assert ler_data_conexao("3 Feb 2019") == date(2019, 2, 3)
    assert ler_data_conexao("31 Feb 2019") is None
    assert ler_data_conexao("2026-11-14") is None


# Carga no banco, pela CLI

def _importar(caminho_banco, relogio, saida, tmp_path, dados: bytes, *extra, data="2026-11-12", apply=True,
              piso=3):
    arquivo = _arquivo(tmp_path, dados, f"Connections-{data.replace('/', '-')}.csv")
    config = config_teste(tmp_path / "importadores.toml", piso=piso)
    args = ["--db", str(caminho_banco), "--config-importadores", str(config), "importar", "connections",
            "--arquivo", str(arquivo), "--data-export", data, *extra]
    if apply:
        args.append("--apply")
    return main(args, relogio=relogio, saida=saida)


def _pessoa_com_slug(conn, slug, **campos):
    pid = inserir_pessoa(conn, **campos)
    conn.execute("INSERT INTO identificadores (pessoa_id, tipo, valor, versao_chave, fonte, desde) "
                 "VALUES (?, 'linkedin_slug', ?, 1, 'brave_search', ?)", (pid, slug, AGORA))
    conn.execute("INSERT INTO pessoa_lista (pessoa_id, lista_id, status, atualizado_em) VALUES (?, 1, ?, ?)",
                 (pid, campos.get("status", "candidato"), AGORA))
    return pid


def _contagens(conn):
    return {t: conn.execute(f"SELECT count(*) FROM {t}").fetchone()[0]
            for t in ("pessoas", "evidencias", "identificadores", "relacoes_conhecidas", "rodadas", "pessoa_lista")}


def test_simulacao_nao_grava(caminho_banco, conn, relogio, saida, tmp_path):
    _pessoa_com_slug(conn, "pessoa-sintetica-1", cargo="Diretora", empresa="Alfa")
    antes = _contagens(conn)
    assert _importar(caminho_banco, relogio, saida, tmp_path, csv_connections(conexoes_sinteticas(4)), apply=False) == 0
    assert _contagens(conn) == antes
    texto = saida.getvalue()
    assert "[simulação] importação connections: linhas lidas=4 novas=0 atualizadas=1 sem_mudanca=0 ignoradas=3" in texto
    assert "relacao_conhecida=3" in texto and "nada gravado" in texto
    assert not (caminho_banco.parent / "relatorios").exists()


def test_quem_existe_ganha_relacao_e_evidencia_sem_virar_outro(caminho_banco, conn, relogio, saida, tmp_path):
    pid = _pessoa_com_slug(conn, "pessoa-sintetica-1", cargo="Diretora Financeira", empresa="Alfa",
                           status="confirmado", confirmado_em=AGORA)
    assert _importar(caminho_banco, relogio, saida, tmp_path, csv_connections(conexoes_sinteticas(4))) == 0
    # Ninguém vira pessoa pelo export: só quem já existia foi tocado.
    assert conn.execute("SELECT count(*) FROM pessoas").fetchone()[0] == 1
    evidencias = {r["prova"]: r for r in conn.execute("SELECT * FROM evidencias WHERE pessoa_id = ?", (pid,))}
    assert set(evidencias) == {"relacao", "cargo", "empresa"}
    assert evidencias["relacao"]["fato_em"] == "2026-11-10" and evidencias["relacao"]["forca"] == "forte"
    assert evidencias["cargo"]["trecho"] == "Analista de Teste" and evidencias["cargo"]["fato_em"] == "2026-11-12"
    assert evidencias["cargo"]["forca"] == "media" and evidencias["cargo"]["fonte"] == "linkedin_export"
    assert evidencias["cargo"]["coletada_em"] == AGORA
    assert "linha 6" in evidencias["cargo"]["localizador"]
    # Cargo, empresa e status já preenchidos não mudam: a divergência é evidência.
    pessoa = conn.execute("SELECT cargo, empresa, status FROM pessoas WHERE id = ?", (pid,)).fetchone()
    assert tuple(pessoa) == ("Diretora Financeira", "Alfa", "confirmado")
    # Os outros três ficam só como relação conhecida, sem nome nem cargo.
    assert conn.execute("SELECT count(*) FROM relacoes_conhecidas WHERE ausente_desde IS NULL").fetchone()[0] == 4
    rodada = conn.execute("SELECT * FROM rodadas WHERE etapa = 'importacao'").fetchone()
    assert (rodada["status"], rodada["buscados"], rodada["alterados"], rodada["descartados"]) == ("ok", 4, 1, 3)
    assert '"relacao_conhecida": 3' in rodada["descartes_por_motivo"]
    assert json.loads(rodada["parametros"])["resultado"]["cargos_divergentes"] == 1
    relatorio = (caminho_banco.parent / "relatorios" / f"rodada-{rodada['id']:05d}-importacao.md").read_text()
    assert "Linhas lidas: 4" in relatorio and "Sintética" not in relatorio and "pessoa-sintetica" not in relatorio


def test_campo_vazio_e_preenchido_com_a_origem_do_export(caminho_banco, conn, relogio, saida, tmp_path):
    pid = _pessoa_com_slug(conn, "pessoa-sintetica-2")
    linhas = conexoes_sinteticas(4)
    linhas[2] = linha_conexao("Pessoa2", "Sintética", "pessoa-sintetica-2", empresa="Gama", cargo="CEO")
    assert _importar(caminho_banco, relogio, saida, tmp_path, csv_connections(linhas)) == 0
    pessoa = conn.execute("SELECT cargo, cargo_fonte, empresa, papel FROM pessoas WHERE id = ?", (pid,)).fetchone()
    assert tuple(pessoa) == ("CEO", "export_gaba", "Gama", "decisor")


def test_rodar_de_novo_nao_duplica_evidencia(caminho_banco, conn, relogio, saida, tmp_path):
    _pessoa_com_slug(conn, "pessoa-sintetica-1")
    dados = csv_connections(conexoes_sinteticas(4))
    assert _importar(caminho_banco, relogio, saida, tmp_path, dados) == 0
    depois_da_primeira = _contagens(conn)
    assert _importar(caminho_banco, relogio, saida, tmp_path, dados) == 0
    depois_da_segunda = _contagens(conn)
    assert depois_da_segunda == {**depois_da_primeira, "rodadas": depois_da_primeira["rodadas"] + 1}
    segunda = conn.execute("SELECT alterados, duplicados FROM rodadas ORDER BY id DESC LIMIT 1").fetchone()
    assert tuple(segunda) == (0, 1)


def test_canonica_liga_a_chave_a_quem_nao_tem_e_recusa_quem_tem_outra(caminho_banco, conn, relogio, saida, tmp_path):
    sem_chave = inserir_pessoa(conn, nome="Fulana Exemplo", nome_canonico="fulana exemplo", empresa="Alfa S.A.")
    com_outra = _pessoa_com_slug(conn, "beltrano-antigo", nome="Beltrano Teste", nome_canonico="beltrano teste",
                                 empresa="Beta")
    linhas = [linha_conexao("Fulana", "Exemplo", "fulana-exemplo", empresa="ALFA SA"),
              linha_conexao("Beltrano", "Teste", "beltrano-novo", empresa="Beta"),
              *conexoes_sinteticas(2)]
    assert _importar(caminho_banco, relogio, saida, tmp_path, csv_connections(linhas)) == 0
    assert comum.pessoa_pela_chave(conn, "linkedin_slug", "fulana-exemplo") == sem_chave
    assert comum.pessoa_pela_chave(conn, "linkedin_slug", "beltrano-novo") is None
    assert conn.execute("SELECT count(*) FROM evidencias WHERE pessoa_id = ?", (com_outra,)).fetchone()[0] == 0
    rodada = conn.execute("SELECT descartes_por_motivo FROM rodadas ORDER BY id DESC LIMIT 1").fetchone()[0]
    assert '"conflito_de_chave": 1' in rodada


def test_ausencia_no_export_novo_encerra_a_relacao_e_export_velho_nao(caminho_banco, conn, relogio, saida, tmp_path):
    assert _importar(caminho_banco, relogio, saida, tmp_path, csv_connections(conexoes_sinteticas(5)),
                     data="2026-10-01") == 0
    # Export mais novo sem a pessoa 4.
    assert _importar(caminho_banco, relogio, saida, tmp_path, csv_connections(conexoes_sinteticas(4)),
                     data="2026-11-01") == 0
    assert conn.execute("SELECT ausente_desde FROM relacoes_conhecidas WHERE chave = 'pessoa-sintetica-4'"
                        ).fetchone()[0] == "2026-11-01"
    # Export mais velho que o último: não encerra ninguém nem recua datas.
    assert _importar(caminho_banco, relogio, saida, tmp_path, csv_connections(conexoes_sinteticas(3)),
                     data="2026-09-01") == 0
    linhas = {r["chave"]: tuple(r)[1:] for r in conn.execute(
        "SELECT chave, visto_em, ausente_desde FROM relacoes_conhecidas ORDER BY chave")}
    assert linhas["pessoa-sintetica-3"] == ("2026-11-01", None)
    assert linhas["pessoa-sintetica-4"] == ("2026-10-01", "2026-11-01")
    # Visto de novo num export mais novo que o fim: a relação volta.
    assert _importar(caminho_banco, relogio, saida, tmp_path, csv_connections(conexoes_sinteticas(5)),
                     data="2026-11-10") == 0
    assert conn.execute("SELECT ausente_desde FROM relacoes_conhecidas WHERE chave = 'pessoa-sintetica-4'"
                        ).fetchone()[0] is None


def test_export_abaixo_do_piso_nao_muda_ninguem(caminho_banco, conn, relogio, saida, tmp_path):
    assert _importar(caminho_banco, relogio, saida, tmp_path, csv_connections(conexoes_sinteticas(5)),
                     data="2026-10-01") == 0
    antes = [tuple(r) for r in conn.execute("SELECT * FROM relacoes_conhecidas ORDER BY id")]
    assert _importar(caminho_banco, relogio, saida, tmp_path, csv_connections([]), data="2026-11-01") == 1
    assert _importar(caminho_banco, relogio, saida, tmp_path, csv_connections(conexoes_sinteticas(2)),
                     data="2026-11-01") == 1
    assert [tuple(r) for r in conn.execute("SELECT * FROM relacoes_conhecidas ORDER BY id")] == antes
    status = [r[0] for r in conn.execute("SELECT status FROM rodadas ORDER BY id")]
    assert status == ["ok", "abortada", "abortada"]
    assert "indisponível" in saida.getvalue()


def test_export_muito_menor_que_o_anterior_e_indisponivel(caminho_banco, conn, relogio, saida, tmp_path):
    assert _importar(caminho_banco, relogio, saida, tmp_path, csv_connections(conexoes_sinteticas(10)),
                     data="2026-10-01") == 0
    assert _importar(caminho_banco, relogio, saida, tmp_path, csv_connections(conexoes_sinteticas(4)),
                     data="2026-11-01") == 1
    assert conn.execute("SELECT count(*) FROM relacoes_conhecidas WHERE ausente_desde IS NOT NULL").fetchone()[0] == 0
    assert "última carga ok" in saida.getvalue()


def test_arquivo_truncado_nao_grava_nada(caminho_banco, conn, relogio, saida, tmp_path):
    linhas = conexoes_sinteticas(5)
    linhas[4] = "Pessoa4,Sintética"
    assert _importar(caminho_banco, relogio, saida, tmp_path, csv_connections(linhas)) == 1
    assert conn.execute("SELECT count(*) FROM relacoes_conhecidas").fetchone()[0] == 0
    rodada = conn.execute("SELECT status, erro FROM rodadas").fetchone()
    assert rodada["status"] == "abortada" and "CargaTruncada" in rodada["erro"]


def test_carga_e_tudo_ou_nada(caminho_banco, conn, relogio, saida, tmp_path, monkeypatch):
    _pessoa_com_slug(conn, "pessoa-sintetica-0")
    _pessoa_com_slug(conn, "pessoa-sintetica-3")
    original = comum.gravar_evidencia
    chamadas = []

    def falha_no_meio(*args, **kwargs):
        chamadas.append(1)
        if len(chamadas) == 3:
            raise RuntimeError("queda simulada no meio da carga")
        return original(*args, **kwargs)

    monkeypatch.setattr(comum, "gravar_evidencia", falha_no_meio)
    assert _importar(caminho_banco, relogio, saida, tmp_path, csv_connections(conexoes_sinteticas(4))) == 1
    for tabela in ("evidencias", "relacoes_conhecidas"):
        assert conn.execute(f"SELECT count(*) FROM {tabela}").fetchone()[0] == 0
    assert conn.execute("SELECT status FROM rodadas").fetchone()[0] == "abortada"


def test_lapide_nao_guarda_nem_a_relacao(caminho_banco, conn, relogio, saida, tmp_path, monkeypatch):
    monkeypatch.setenv("MOTIM_LAPIDE_SEGREDO", SEGREDO_TESTE.decode())
    banco.gravar_lapide(conn, "linkedin_slug", "pessoa-sintetica-2", "pediu_nao_abordar", AGORA, SEGREDO_TESTE)
    assert _importar(caminho_banco, relogio, saida, tmp_path, csv_connections(conexoes_sinteticas(4))) == 0
    chaves = {r[0] for r in conn.execute("SELECT chave FROM relacoes_conhecidas")}
    assert "pessoa-sintetica-2" not in chaves and len(chaves) == 3
    assert "lapide=1" in saida.getvalue()


def test_email_nunca_chega_ao_banco(caminho_banco, conn, relogio, saida, tmp_path):
    _pessoa_com_slug(conn, "fulana-exemplo")
    linhas = [linha_conexao("Fulana", "Exemplo", "fulana-exemplo", email="fulana.secreta@exemplo.invalid"),
              *conexoes_sinteticas(3)]
    assert _importar(caminho_banco, relogio, saida, tmp_path, csv_connections(linhas)) == 0
    despejo = "\n".join(conn.iterdump())
    assert "fulana-exemplo" in despejo
    assert "@exemplo.invalid" not in despejo and "secreta" not in despejo


def test_descoberta_transforma_relacao_guardada_em_evidencia(caminho_banco, conn, relogio, saida, tmp_path):
    from conftest import AdaptadorFalso, inserir_consulta, item

    assert _importar(caminho_banco, relogio, saida, tmp_path, csv_connections(conexoes_sinteticas(4))) == 0
    inserir_consulta(conn)
    adaptador = AdaptadorFalso(itens=[item("pessoa-sintetica-1", "Pessoa1 Sintética - Diretora - Alfa | LinkedIn",
                                           "Direito pela USP")])
    assert main(["--db", str(caminho_banco), "rodada", "--etapa", "descoberta", "--fonte", "brave_search", "--apply"],
                relogio=relogio, adaptadores={"brave_search": adaptador}, saida=saida) == 0
    pid = comum.pessoa_pela_chave(conn, "linkedin_slug", "pessoa-sintetica-1")
    provas = {r[0]: r[1] for r in conn.execute("SELECT prova, fato_em FROM evidencias WHERE pessoa_id = ?", (pid,))}
    assert provas == {"escola_curso": None, "relacao": "2026-11-10"}


def test_data_do_export_no_futuro_e_recusada(caminho_banco, relogio, saida, tmp_path):
    assert _importar(caminho_banco, relogio, saida, tmp_path, csv_connections(conexoes_sinteticas(4)),
                     data="2026-12-01") == 2
    assert "no futuro" in saida.getvalue()


def test_data_do_export_fora_do_formato_sai_com_2(caminho_banco, relogio, saida, tmp_path):
    with pytest.raises(SystemExit) as exc:
        _importar(caminho_banco, relogio, saida, tmp_path, csv_connections(conexoes_sinteticas(4)), data="14/11/2026")
    assert exc.value.code == 2


def test_status_mostra_as_relacoes(caminho_banco, relogio, saida, tmp_path):
    assert _importar(caminho_banco, relogio, saida, tmp_path, csv_connections(conexoes_sinteticas(4))) == 0
    assert main(["--db", str(caminho_banco), "status"], relogio=relogio, saida=saida) == 0
    assert "relações conhecidas (1º grau do Gaba, pelo export): 4 valendo, 0 encerradas" in saida.getvalue()
