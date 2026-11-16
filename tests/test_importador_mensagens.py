"""Telefone das mensagens do Gaba (decisão 34): extração, salvaguardas e o que nunca sai.

Tudo sintético: slugs, nomes, números e textos fictícios. O texto das mensagens
leva sentinelas, que os testes procuram em tudo o que a importação grava ou
imprime.
"""

import json
import logging

import pytest

from conftest import AGORA, SEGREDO_TESTE, despejar, inserir_pessoa
from dados_importadores import (
    COLUNAS_MENSAGENS,
    DONO,
    config_teste,
    conexoes_sinteticas,
    csv_connections,
    csv_mensagens,
    mensagem,
    url_perfil,
)
from motim_crawler import banco
from motim_crawler.adaptadores import CargaLayout
from motim_crawler.cli import main
from motim_crawler.importadores.mensagens import AdaptadorMensagens, dono_do_perfil

# Sentinelas: nada disso pode aparecer em lugar nenhum depois da importação.
CONTEUDO = "SENTINELA-CONTEUDO-7f3a"
ASSUNTO = "SENTINELA-ASSUNTO-91bc"
TITULO = "SENTINELA-TITULO-c0de"
SENTINELAS = (CONTEUDO, ASSUNTO, TITULO, "98765-4321", "98765 4321", "Liga no meu")


def _arquivo(tmp_path, dados: bytes, nome: str):
    caminho = tmp_path / nome
    caminho.write_bytes(dados)
    return caminho


def _importar(caminho_banco, relogio, saida, tmp_path, mensagens: bytes | None, *extra, conexoes=None,
              dono: str | None = DONO, apply=True):
    conexoes_csv = _arquivo(tmp_path, csv_connections(conexoes or conexoes_sinteticas(4)), "Connections.csv")
    config = config_teste(tmp_path / "importadores.toml", piso=3)
    args = ["--db", str(caminho_banco), "--config-importadores", str(config), "importar", "connections",
            "--arquivo", str(conexoes_csv), "--data-export", "2026-11-12", *extra]
    if mensagens is not None:
        args += ["--mensagens", str(_arquivo(tmp_path, mensagens, "messages.csv"))]
    if dono is not None:
        args += ["--dono-url", url_perfil(dono)]
    if apply:
        args.append("--apply")
    return main(args, relogio=relogio, saida=saida)


def _telefones(conn):
    return {(r["chave"], r["valor"], r["origem"], r["visto_em"]) for r in conn.execute(
        "SELECT chave, valor, origem, visto_em FROM contatos_pessoa WHERE tipo = 'telefone'")}


def _resultado(conn):
    return json.loads(conn.execute("SELECT parametros FROM rodadas ORDER BY id DESC LIMIT 1").fetchone()[0])["resultado"]


def _conversa_da_conexao(slug="pessoa-sintetica-1", conversa="conv-1", conteudo=None):
    return [
        mensagem(conversa, DONO, slug, f"Oi! Me passa seu celular? Meu é (11) 91234-5678. {CONTEUDO}",
                 titulo=TITULO, assunto=ASSUNTO),
        mensagem(conversa, slug, DONO, conteudo or f"Liga no meu: (21) 98765-4321. {CONTEUDO}",
                 titulo=TITULO, assunto=ASSUNTO, data="2026-11-10 09:00:00 UTC"),
    ]


# O caminho feliz e o que nunca sai


def test_telefone_da_conexao_gravado_e_nada_da_mensagem_sai(caminho_banco, conn, relogio, saida, tmp_path, caplog):
    with caplog.at_level(logging.DEBUG):
        assert _importar(caminho_banco, relogio, saida, tmp_path, csv_mensagens(_conversa_da_conexao())) == 0
    # Só o número que a conexão mandou, em E.164, pela chave do remetente, com a data da mensagem.
    assert _telefones(conn) == {("pessoa-sintetica-1", "+5521987654321", "export_gaba_mensagens", "2026-11-10")}
    resultado = _resultado(conn)
    assert (resultado["telefones_achados"], resultado["telefones_novos"]) == (1, 1)
    assert resultado["mensagens_do_dono_ignoradas"] == 1 and resultado["conversas_em_grupo_puladas"] == 0
    rodada = conn.execute("SELECT * FROM rodadas ORDER BY id DESC LIMIT 1").fetchone()
    relatorio = (caminho_banco.parent / "relatorios" / f"rodada-{rodada['id']:05d}-importacao.md").read_text()
    # Nada do texto em lugar nenhum: banco inteiro, saída, relatório, log.
    despejo = despejar(conn)
    for lugar in (despejo, saida.getvalue(), relatorio, caplog.text):
        for sentinela in SENTINELAS:
            assert sentinela not in lugar, sentinela
    # O número também não sai pela saída nem pelo relatório (só fica no banco).
    for lugar in (saida.getvalue(), relatorio, caplog.text):
        assert "+5521987654321" not in lugar and "5521987654321" not in lugar
    assert "telefones_achados=1" in saida.getvalue()
    assert "messages.csv" in relatorio


def test_simulacao_nao_grava_e_so_conta(caminho_banco, conn, relogio, saida, tmp_path):
    assert _importar(caminho_banco, relogio, saida, tmp_path, csv_mensagens(_conversa_da_conexao()), apply=False) == 0
    assert conn.execute("SELECT count(*) FROM contatos_pessoa").fetchone()[0] == 0
    texto = saida.getvalue()
    assert "[simulação]" in texto and "telefones_achados=1" in texto and "telefones_novos=1" in texto
    for sentinela in SENTINELAS:
        assert sentinela not in texto


def test_mensagem_do_dono_nao_entra(caminho_banco, conn, relogio, saida, tmp_path):
    linhas = [mensagem("conv-1", DONO, "pessoa-sintetica-1", "Meu celular: (11) 91234-5678"),
              mensagem("conv-1", "pessoa-sintetica-1", DONO, "Valeu, obrigado!")]
    assert _importar(caminho_banco, relogio, saida, tmp_path, csv_mensagens(linhas)) == 0
    assert _telefones(conn) == set()
    assert _resultado(conn)["telefones_achados"] == 0


def test_conversa_em_grupo_e_pulada(caminho_banco, conn, relogio, saida, tmp_path):
    linhas = [mensagem("grupo-1", "pessoa-sintetica-1", [DONO, "pessoa-sintetica-2"], "Meu cel (21) 98765-4321"),
              # O terceiro participante aparece só numa mensagem; a conversa inteira sai.
              mensagem("grupo-2", "pessoa-sintetica-1", DONO, "Meu cel (21) 98765-4321"),
              mensagem("grupo-2", "pessoa-sintetica-3", [DONO, "pessoa-sintetica-1"], "oi")]
    assert _importar(caminho_banco, relogio, saida, tmp_path, csv_mensagens(linhas)) == 0
    assert _telefones(conn) == set()
    assert _resultado(conn)["conversas_em_grupo_puladas"] == 2
    assert "conversas_em_grupo_puladas=2" in saida.getvalue()


def test_remetente_fora_das_conexoes_e_do_banco_e_descartado(caminho_banco, conn, relogio, saida, tmp_path):
    linhas = [mensagem("c-1", "desconhecido-sintetico", DONO, "Meu cel (21) 98765-4321"),
              mensagem("c-2", "pessoa-do-banco", DONO, "Meu cel (31) 98765-4321"),
              mensagem("c-3", "", DONO, "Meu cel (41) 98765-4321")]
    pid = inserir_pessoa(conn)
    conn.execute("INSERT INTO identificadores (pessoa_id, tipo, valor, versao_chave, fonte, desde) "
                 "VALUES (?, 'linkedin_slug', 'pessoa-do-banco', 1, 'brave_search', ?)", (pid, AGORA))
    assert _importar(caminho_banco, relogio, saida, tmp_path, csv_mensagens(linhas)) == 0
    # Quem está no banco (mesmo fora das conexões) vale; o desconhecido e o sem URL não.
    assert _telefones(conn) == {("pessoa-do-banco", "+5531987654321", "export_gaba_mensagens", "2026-11-09")}
    resultado = _resultado(conn)
    assert resultado["telefones_descartados_remetente_fora_da_base"] == 1
    assert resultado["telefones_descartados_remetente_sem_url"] == 1


def test_remetente_com_lapide_e_recusado(caminho_banco, conn, relogio, saida, tmp_path, monkeypatch):
    monkeypatch.setenv("MOTIM_LAPIDE_SEGREDO", SEGREDO_TESTE.decode())
    banco.gravar_lapide(conn, "linkedin_slug", "pessoa-sintetica-1", "pediu_nao_abordar", AGORA, SEGREDO_TESTE)
    assert _importar(caminho_banco, relogio, saida, tmp_path, csv_mensagens(_conversa_da_conexao())) == 0
    assert _telefones(conn) == set()
    assert _resultado(conn)["telefones_descartados_lapide"] == 1


def test_numero_de_terceiro_e_falsos_positivos_nao_entram(caminho_banco, conn, relogio, saida, tmp_path):
    conteudo = ("Segue o celular da minha secretária: (11) 98888-7777. Meu CPF 529.982.247-25, o CNPJ "
                "12.345.678/0001-95, CEP 01310-100, pedido 11987654321, valor R$ 1.234.567,00, dia 10/11/2026. "
                "O meu é +55 21 98765-4321.")
    linhas = _conversa_da_conexao(conteudo=conteudo)
    assert _importar(caminho_banco, relogio, saida, tmp_path, csv_mensagens(linhas)) == 0
    assert {t[1] for t in _telefones(conn)} == {"+5521987654321"}
    resultado = _resultado(conn)
    assert resultado["numeros_descartados_telefone_de_terceiro"] == 1
    for motivo in ("parece_cpf", "parece_cnpj", "parece_cep", "contexto_nao_telefone", "parece_valor", "parece_data"):
        assert resultado[f"numeros_descartados_{motivo}"] == 1, motivo


def test_rodar_de_novo_nao_duplica(caminho_banco, conn, relogio, saida, tmp_path):
    dados = csv_mensagens(_conversa_da_conexao())
    assert _importar(caminho_banco, relogio, saida, tmp_path, dados) == 0
    assert _importar(caminho_banco, relogio, saida, tmp_path, dados) == 0
    assert len(_telefones(conn)) == 1
    assert _resultado(conn)["telefones_ja_guardados"] == 1


# Formato e dono


def test_coluna_ausente_e_formato_desconhecido_e_nada_e_gravado(caminho_banco, conn, relogio, saida, tmp_path):
    colunas = [c for c in COLUNAS_MENSAGENS if c != "SENDER PROFILE URL"]
    dados = csv_mensagens(_conversa_da_conexao(), colunas=colunas)
    assert _importar(caminho_banco, relogio, saida, tmp_path, dados) == 1
    texto = saida.getvalue()
    assert "formato desconhecido" in texto and "SENDER PROFILE URL" in texto
    # Tudo ou nada: nem as conexões entraram.
    assert conn.execute("SELECT count(*) FROM relacoes_conhecidas").fetchone()[0] == 0
    assert conn.execute("SELECT count(*) FROM contatos_pessoa").fetchone()[0] == 0
    rodada = conn.execute("SELECT status, erro FROM rodadas").fetchone()
    assert rodada["status"] == "abortada" and "CargaLayout" in rodada["erro"]
    for lugar in (texto, despejar(conn)):
        for sentinela in SENTINELAS:
            assert sentinela not in lugar


def test_linha_truncada_nas_mensagens_aborta_sem_vazar_o_texto(caminho_banco, conn, relogio, saida, tmp_path):
    dados = csv_mensagens(_conversa_da_conexao()) + f'conv-9,,x,,y,,2026-11-09,,"{CONTEUDO} sem fim'.encode()
    assert _importar(caminho_banco, relogio, saida, tmp_path, dados) == 1
    for lugar in (saida.getvalue(), despejar(conn)):
        for sentinela in SENTINELAS:
            assert sentinela not in lugar


def test_dono_que_nao_aparece_em_conversa_nenhuma_aborta(caminho_banco, conn, relogio, saida, tmp_path):
    assert _importar(caminho_banco, relogio, saida, tmp_path, csv_mensagens(_conversa_da_conexao()),
                     dono="outro-dono") == 1
    assert "dono do export não aparece" in saida.getvalue()
    assert conn.execute("SELECT count(*) FROM contatos_pessoa").fetchone()[0] == 0


def test_mensagens_sem_dono_e_erro_de_argumento(caminho_banco, relogio, saida, tmp_path):
    assert _importar(caminho_banco, relogio, saida, tmp_path, csv_mensagens(_conversa_da_conexao()), dono=None) == 2
    assert "--dono-url ou --perfil" in saida.getvalue()
    assert _importar(caminho_banco, relogio, saida, tmp_path, None, dono="dono-sintetico") == 2
    assert "só valem com --mensagens" in saida.getvalue()


def test_dono_url_que_nao_e_perfil_e_erro_de_argumento(caminho_banco, relogio, saida, tmp_path):
    conexoes = _arquivo(tmp_path, csv_connections(conexoes_sinteticas(4)), "Connections.csv")
    msgs = _arquivo(tmp_path, csv_mensagens(_conversa_da_conexao()), "messages.csv")
    config = config_teste(tmp_path / "importadores.toml", piso=3)
    codigo = main(["--db", str(caminho_banco), "--config-importadores", str(config), "importar", "connections",
                   "--arquivo", str(conexoes), "--data-export", "2026-11-12", "--mensagens", str(msgs),
                   "--dono-url", "https://www.linkedin.com/company/exemplo"], relogio=relogio, saida=saida)
    assert codigo == 2 and "linkedin.com/in/" in saida.getvalue()


def test_dono_pelo_profile_csv(caminho_banco, conn, relogio, saida, tmp_path):
    perfil = _arquivo(tmp_path, ("First Name,Last Name,Address,Birth Date,Headline,Websites\n"
                                 "Dono,Sintético,Rua Fictícia 1,1 Jan 1900,Sócio,"
                                 f"\"[PERSONAL:https://exemplo.invalid,OTHER:{url_perfil(DONO)}]\"\n").encode(),
                      "Profile.csv")
    assert dono_do_perfil(perfil) == DONO
    assert _importar(caminho_banco, relogio, saida, tmp_path, csv_mensagens(_conversa_da_conexao()),
                     "--perfil", str(perfil), dono=None) == 0
    assert len(_telefones(conn)) == 1
    # Nada do Profile.csv além da URL é usado ou impresso.
    assert "Rua Fictícia" not in saida.getvalue() and "Rua Fictícia" not in despejar(conn)


def test_profile_csv_sem_url_de_perfil_e_erro_claro(tmp_path):
    perfil = _arquivo(tmp_path, b"First Name,Last Name,Headline\nDono,Sint\xc3\xa9tico,S\xc3\xb3cio\n", "Profile.csv")
    with pytest.raises(CargaLayout, match="--dono-url"):
        dono_do_perfil(perfil)


def test_adaptador_nao_guarda_o_texto(tmp_path):
    caminho = _arquivo(tmp_path, csv_mensagens(_conversa_da_conexao(), bom=True), "messages.csv")
    carga = AdaptadorMensagens(caminho, DONO).carregar()
    assert [m.do_dono for m in carga.mensagens] == [True, False]
    assert carga.mensagens[1].telefones == ("+5521987654321",)
    # O dono nem tem o texto lido.
    assert carga.mensagens[0].telefones == () and not carga.mensagens[0].descartes
    for m in carga.mensagens:
        texto = repr(m) + repr(vars(m) if hasattr(m, "__dict__") else "")
        for sentinela in SENTINELAS:
            assert sentinela not in texto
        assert "5521987654321" not in repr(m)
