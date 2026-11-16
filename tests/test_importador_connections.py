"""Importador do Connections.csv: leitura do formato real e a carga no banco."""

import json
from datetime import date

import pytest

from conftest import AGORA, SEGREDO_TESTE, despejar, inserir_pessoa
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


def test_email_lido_normalizado_e_fora_do_repr(tmp_path):
    # Decisão 34: o e-mail é lido (antes era descartado na borda), em minúsculas.
    linhas = [linha_conexao("Fulana", "Exemplo", "fulana-exemplo", email="  Fulana.Secreta@Exemplo.INVALID "),
              linha_conexao("Beltrano", "Exemplo", "beltrano-exemplo", email="sem-arroba.exemplo.invalid"),
              linha_conexao("Ciclana", "Exemplo", "ciclana-exemplo", email=""),
              *conexoes_sinteticas(2)]
    carga = _carregar(tmp_path, csv_connections(linhas))
    fulana, beltrano, ciclana = carga.registros[:3]
    assert fulana.email == "fulana.secreta@exemplo.invalid" and not fulana.email_invalido
    assert beltrano.email is None and beltrano.email_invalido
    assert ciclana.email is None and not ciclana.email_invalido
    for registro in carga.registros:
        assert "@exemplo.invalid" not in repr(registro)


def test_cabecalho_sem_a_coluna_de_email_continua_aceito(tmp_path):
    cabecalho = "First Name,Last Name,URL,Company,Position,Connected On"
    linhas = [f"Pessoa{i},Sintética,https://www.linkedin.com/in/p-{i},Empresa,Cargo,10 Nov 2026" for i in range(3)]
    carga = _carregar(tmp_path, csv_connections(linhas, cabecalho=cabecalho))
    assert carga.linhas_lidas == 3 and all(r.email is None for r in carga.registros)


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


def _contatos(conn):
    return {(r["chave"], r["tipo"], r["valor"], r["origem"], r["visto_em"]) for r in conn.execute(
        "SELECT chave, tipo, valor, origem, visto_em FROM contatos_pessoa")}


def test_email_vai_so_para_contatos_pela_chave_sem_abrir_pessoa(caminho_banco, conn, relogio, saida, tmp_path):
    # Decisão 34: o e-mail fica em contatos_pessoa, ligado à chave forte (como a
    # relação), com ou sem pessoa no banco. Ninguém vira pessoa por ter e-mail.
    _pessoa_com_slug(conn, "fulana-exemplo")
    linhas = [linha_conexao("Fulana", "Exemplo", "fulana-exemplo", email="Fulana.Secreta@exemplo.invalid"),
              linha_conexao("Sem", "Email", "sem-email", email=""),
              linha_conexao("Email", "Ruim", "email-ruim", email="email ruim@exemplo"),
              *conexoes_sinteticas(2)]
    assert _importar(caminho_banco, relogio, saida, tmp_path, csv_connections(linhas)) == 0
    assert conn.execute("SELECT count(*) FROM pessoas").fetchone()[0] == 1
    assert _contatos(conn) == {
        ("fulana-exemplo", "email", "fulana.secreta@exemplo.invalid", "export_gaba_conexoes", "2026-11-12"),
        ("pessoa-sintetica-0", "email", "pessoa-sintetica-0@exemplo.invalid", "export_gaba_conexoes", "2026-11-12"),
        ("pessoa-sintetica-1", "email", "pessoa-sintetica-1@exemplo.invalid", "export_gaba_conexoes", "2026-11-12"),
    }
    rodada = conn.execute("SELECT id, parametros FROM rodadas ORDER BY id DESC LIMIT 1").fetchone()
    assert conn.execute("SELECT DISTINCT rodada_id FROM contatos_pessoa").fetchone()[0] == rodada["id"]
    # Fora de contatos_pessoa, nenhum e-mail em tabela nenhuma.
    despejo = "\n".join(l for l in despejar(conn).splitlines() if not l.startswith("contatos_pessoa:"))
    assert "@exemplo.invalid" not in despejo and "secreta" not in despejo
    # O relatório e a saída levam só contagens.
    resultado = json.loads(rodada["parametros"])["resultado"]
    assert (resultado["emails_achados"], resultado["emails_novos"], resultado["emails_invalidos"]) == (3, 3, 1)
    relatorio = (caminho_banco.parent / "relatorios" / f"rodada-{rodada['id']:05d}-importacao.md").read_text()
    assert "emails_achados: 3" in relatorio
    for texto in (relatorio, saida.getvalue()):
        assert "@" not in texto and "secreta" not in texto
    assert "emails_achados=3" in saida.getvalue()


def test_email_que_some_no_export_novo_sai_e_export_velho_nao_mexe(caminho_banco, conn, relogio, saida, tmp_path):
    linhas = conexoes_sinteticas(4)
    assert _importar(caminho_banco, relogio, saida, tmp_path, csv_connections(linhas), data="2026-10-01") == 0
    # No export novo, a pessoa 1 tirou a permissão e a 2 trocou de e-mail.
    novas = conexoes_sinteticas(4)
    novas[1] = linha_conexao("Pessoa1", "Sintética", "pessoa-sintetica-1", email="")
    novas[2] = linha_conexao("Pessoa2", "Sintética", "pessoa-sintetica-2", email="novo-2@exemplo.invalid")
    assert _importar(caminho_banco, relogio, saida, tmp_path, csv_connections(novas), data="2026-11-01") == 0
    esperado = {
        ("pessoa-sintetica-0", "email", "pessoa-sintetica-0@exemplo.invalid", "export_gaba_conexoes", "2026-11-01"),
        ("pessoa-sintetica-2", "email", "novo-2@exemplo.invalid", "export_gaba_conexoes", "2026-11-01"),
        ("pessoa-sintetica-3", "email", "pessoa-sintetica-3@exemplo.invalid", "export_gaba_conexoes", "2026-11-01"),
    }
    assert _contatos(conn) == esperado
    resultado = json.loads(conn.execute("SELECT parametros FROM rodadas ORDER BY id DESC LIMIT 1").fetchone()[0])
    assert resultado["resultado"]["emails_removidos"] == 2
    # Export mais velho que o último: não volta o e-mail retirado nem apaga nada.
    assert _importar(caminho_banco, relogio, saida, tmp_path, csv_connections(linhas), data="2026-09-01") == 0
    assert _contatos(conn) == esperado
    resultado = json.loads(conn.execute("SELECT parametros FROM rodadas ORDER BY id DESC LIMIT 1").fetchone()[0])
    assert resultado["resultado"]["emails_ignorados_export_antigo"] == 4


def test_lapide_recusa_o_email_e_opt_out_depois_apaga(caminho_banco, conn, relogio, saida, tmp_path, monkeypatch):
    monkeypatch.setenv("MOTIM_LAPIDE_SEGREDO", SEGREDO_TESTE.decode())
    banco.gravar_lapide(conn, "linkedin_slug", "pessoa-sintetica-2", "pediu_nao_abordar", AGORA, SEGREDO_TESTE)
    pid = _pessoa_com_slug(conn, "pessoa-sintetica-1")
    assert _importar(caminho_banco, relogio, saida, tmp_path, csv_connections(conexoes_sinteticas(4))) == 0
    chaves = {c[0] for c in _contatos(conn)}
    assert chaves == {"pessoa-sintetica-0", "pessoa-sintetica-1", "pessoa-sintetica-3"}
    assert "emails_descartados_lapide=1" in saida.getvalue()
    # Opt-out de quem é conexão sem ser pessoa: a lápide apaga o contato da chave.
    banco.gravar_lapide(conn, "linkedin_slug", "pessoa-sintetica-0", "pediu_nao_abordar", AGORA, SEGREDO_TESTE)
    # Opt-out e expurgo de quem é pessoa: as lápides das chaves dela apagam o contato.
    banco.gravar_lapides_da_pessoa(conn, pid, "eliminacao_lgpd", AGORA, SEGREDO_TESTE)
    assert {c[0] for c in _contatos(conn)} == {"pessoa-sintetica-3"}
    # Expurgo sem lápide (retenção): o caminho explícito apaga pelas chaves da pessoa.
    outra = _pessoa_com_slug(conn, "pessoa-sintetica-3")
    assert banco.apagar_contatos_da_pessoa(conn, outra) == 1
    assert _contatos(conn) == set()
    # E o banco recusa contato de chave com lápide, mesmo por fora do importador.
    with pytest.raises(banco.ErroIntegridade, match="lápide"):
        conn.execute("INSERT INTO contatos_pessoa (tipo_chave, chave, tipo, valor, origem, visto_em) "
                     "VALUES ('linkedin_slug', 'pessoa-sintetica-2', 'email', 'x@exemplo.invalid', "
                     "'export_gaba_conexoes', '2026-11-12')")


def test_status_mostra_so_a_contagem_dos_contatos(caminho_banco, relogio, saida, tmp_path):
    assert _importar(caminho_banco, relogio, saida, tmp_path, csv_connections(conexoes_sinteticas(4))) == 0
    assert main(["--db", str(caminho_banco), "status"], relogio=relogio, saida=saida) == 0
    texto = saida.getvalue()
    assert "contatos guardados (decisão 34, só contagem): 4 e-mail(s), 0 telefone(s)" in texto
    assert "@" not in texto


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
