"""Registro versionado de consultas: carga validada, espelho com as regras e sincronização com o banco."""

import re
from pathlib import Path

import pytest

from conftest import AGORA
from motim_crawler.evidencia import avaliar_escola_curso
from motim_crawler.papel import Papel, classificar_papel
from motim_crawler.registro import (
    MOTIVO_FORA_DO_REGISTRO,
    ErroRegistro,
    carregar_registro,
    ids_no_banco,
    ler_registro,
    pendentes_no_banco,
    sincronizar_registro,
)

RAIZ = Path(__file__).resolve().parents[1]
VERSIONADO = RAIZ / "config" / "consultas.toml"

UMA = '''
[[consulta]]
id = "{id}"
texto = '{texto}'
lista = "direito_usp"
tier = 1
enabled = true
critica = false
fixa_por_estrategia = false
caso_esperado = "perfil com cargo de diretor no título e Direito com USP no trecho"
hipotese = true
'''


def _registro(*consultas: str, topo: str = "versao = 1\n") -> str:
    return topo + "".join(consultas)


def _uma(ident="c-1", texto='site:linkedin.com/in "Direito" "USP" diretor', extra=""):
    return UMA.format(id=ident, texto=texto) + extra


# Carga

def test_registro_versionado_carrega_e_tudo_e_hipotese():
    registro = carregar_registro(VERSIONADO)
    assert registro.versao == 1 and len(registro.consultas) >= 10
    assert all(c.hipotese for c in registro.consultas)
    assert all(c.lista == "direito_usp" and c.fonte == "brave_search" for c in registro.consultas)
    assert any(c.critica for c in registro.consultas)
    assert any(not c.enabled and c.motivo_desligada for c in registro.consultas)
    assert all("site:linkedin.com/in" in c.texto for c in registro.consultas)


def test_chave_desconhecida_e_erro():
    with pytest.raises(ErroRegistro, match="chaves desconhecidas: tier_extra"):
        ler_registro(_registro(_uma(extra="tier_extra = 2\n")))
    with pytest.raises(ErroRegistro, match="desconhecidas no topo"):
        ler_registro(_registro(_uma(), topo="versao = 1\nautor = 'x'\n"))


def test_chave_obrigatoria_ausente_e_erro():
    texto = _registro(_uma()).replace("hipotese = true\n", "")
    with pytest.raises(ErroRegistro, match="faltam as chaves: hipotese"):
        ler_registro(texto)


def test_id_duplicado_no_arquivo_e_erro():
    texto = _registro(_uma("c-1"), _uma("c-1", 'site:linkedin.com/in "Direito" "USP" CEO'))
    with pytest.raises(ErroRegistro, match="id repetido"):
        ler_registro(texto)


def test_texto_repetido_na_mesma_fonte_e_erro():
    with pytest.raises(ErroRegistro, match="texto repetido"):
        ler_registro(_registro(_uma("c-1"), _uma("c-2")))


@pytest.mark.parametrize("troca, erro", [
    (('id = "c-1"', 'id = "C 1"'), "id fora do formato"),
    (("tier = 1", "tier = 0"), "tier"),
    (("enabled = true", "enabled = 1"), "enabled"),
    (('lista = "direito_usp"', 'lista = "direito-usp"'), "lista fora do formato"),
    (("enabled = true", "enabled = false"), "precisa de motivo_desligada"),
    (("enabled = true", 'enabled = true\nmotivo_desligada = "x"'), "só existe em consulta desligada"),
    (('caso_esperado = "perfil com cargo de diretor no título e Direito com USP no trecho"', 'caso_esperado = " "'),
     "caso_esperado"),
])
def test_valores_fora_do_formato(troca, erro):
    with pytest.raises(ErroRegistro, match=erro):
        ler_registro(_registro(_uma()).replace(*troca))


def test_registro_vazio_ou_ilegivel():
    with pytest.raises(ErroRegistro, match="pelo menos uma"):
        ler_registro("versao = 1\n")
    with pytest.raises(ErroRegistro, match="ilegível"):
        ler_registro("versao = = 1")
    with pytest.raises(ErroRegistro, match="não encontrado"):
        carregar_registro(RAIZ / "nao-existe.toml")


def test_toda_chave_do_registro_tem_leitor():
    # Cada chave declarada chega ao objeto lido (parâmetro sem leitor é erro).
    consulta = carregar_registro(VERSIONADO).consultas[0]
    texto = VERSIONADO.read_text(encoding="utf-8")
    chaves = set(re.findall(r"^([a-z_]+) =", texto, flags=re.MULTILINE)) - {"versao"}
    assert chaves <= set(vars(consulta))


# Espelho com as regras da lista

ESCOLAS = ('"Direito"', '"USP"', '"Universidade de São Paulo"', '"Largo São Francisco"', '"Largo de São Francisco"')


def _positivo(texto: str) -> str:
    """O texto sem as exclusões com "-" (decisão 37): elas não são cargo nem escola."""
    return re.sub(r"(?<!\S)-\S+", "", texto).strip()


def _cargo(texto: str) -> str:
    resto = _positivo(texto).replace("site:linkedin.com/in", "")
    for escola in ESCOLAS:
        resto = resto.replace(escola, "")
    return resto.replace('"', "").strip()


def test_espelho_cargo_da_consulta_e_reconhecido_pelo_classificador():
    for c in carregar_registro(VERSIONADO).consultas:
        papel = classificar_papel(_cargo(c.texto)).papel
        assert papel in (Papel.DECISOR, Papel.PONTE), (c.id, _cargo(c.texto), papel)


def test_consulta_que_o_filtro_da_propria_lista_reprova_e_erro_de_configuracao():
    # Toda consulta da lista direito_usp traz termos que a régua de escola e curso reconhece.
    for c in carregar_registro(VERSIONADO).consultas:
        assert avaliar_escola_curso(_positivo(c.texto)).forca is not None, c.id


def test_caso_esperado_descrito_por_padrao_sem_nome():
    # O caso conhecido se descreve por padrão ("perfil com..."), nunca por nome real.
    for c in carregar_registro(VERSIONADO).consultas:
        assert c.caso_esperado.startswith("perfil"), c.id


# Banco

def test_sincroniza_insere_e_e_idempotente(conn):
    registro = carregar_registro(VERSIONADO)
    ids = sincronizar_registro(conn, registro, AGORA)
    assert set(ids) == {c.id for c in registro.consultas}
    assert sincronizar_registro(conn, registro, AGORA) == ids
    linha = conn.execute("SELECT enabled, motivo_desligada, lista, critica, caso_esperado FROM consultas "
                         "WHERE registro_id = 'largo-de-diretor'").fetchone()
    assert linha["enabled"] == 0 and "F0" in linha["motivo_desligada"] and linha["lista"] == "direito_usp"
    assert conn.execute("SELECT critica FROM consultas WHERE registro_id = 'dusp-diretor-v2'").fetchone()[0] == 1
    # A versão sem exclusões ficou desligada, com o motivo (decisão 37).
    antiga = conn.execute("SELECT enabled, motivo_desligada FROM consultas WHERE registro_id = 'dusp-diretor'").fetchone()
    assert antiga["enabled"] == 0 and "dusp-diretor-v2" in antiga["motivo_desligada"]


def test_texto_mudado_com_o_mesmo_id_e_recusado(conn):
    sincronizar_registro(conn, ler_registro(_registro(_uma())), AGORA)
    mudado = ler_registro(_registro(_uma(texto='site:linkedin.com/in "Direito" "USP" diretora')))
    with pytest.raises(ErroRegistro, match="consulta alterada é consulta nova"):
        sincronizar_registro(conn, mudado, AGORA)
    assert not conn.em_transacao
    assert conn.execute("SELECT texto FROM consultas WHERE registro_id = 'c-1'").fetchone()[0].endswith("diretor")


def test_mesmo_texto_com_outro_id_e_recusado(conn):
    sincronizar_registro(conn, ler_registro(_registro(_uma("c-1"))), AGORA)
    with pytest.raises(ErroRegistro, match="já está no banco com o id 'c-1'"):
        sincronizar_registro(conn, ler_registro(_registro(_uma("c-2"))), AGORA)


def test_consulta_que_sai_do_arquivo_fica_desligada_com_motivo(conn):
    sincronizar_registro(conn, ler_registro(_registro(_uma("c-1"), _uma("c-2", 'site:linkedin.com/in "Direito" "USP" CEO'))),
                         AGORA)
    sincronizar_registro(conn, ler_registro(_registro(_uma("c-1"))), AGORA)
    linha = conn.execute("SELECT enabled, motivo_desligada FROM consultas WHERE registro_id = 'c-2'").fetchone()
    assert tuple(linha) == (0, MOTIVO_FORA_DO_REGISTRO)


def test_lista_desconhecida_no_banco_e_recusada(conn):
    texto = _registro(_uma()).replace('lista = "direito_usp"', 'lista = "outra_lista"')
    with pytest.raises(ErroRegistro, match="lista desconhecida"):
        sincronizar_registro(conn, ler_registro(texto), AGORA)
    assert ids_no_banco(conn) == {}


def test_adota_consulta_antiga_com_o_mesmo_texto(conn):
    conn.execute("INSERT INTO consultas (fonte, texto, criada_em) VALUES ('brave_search', ?, ?)",
                 ('site:linkedin.com/in "Direito" "USP" diretor', AGORA))
    ids = sincronizar_registro(conn, ler_registro(_registro(_uma())), AGORA)
    assert ids == {"c-1": 1}


def test_pendentes_pela_ultima_linha_da_serie(conn):
    ids = sincronizar_registro(conn, ler_registro(_registro(_uma("c-1"), _uma("c-2", 'site:linkedin.com/in "Direito" "USP" CEO'))),
                               AGORA)
    for rodada in (1, 2):
        conn.execute("INSERT INTO rodadas (etapa, status, escopo, parametros, versao, versao_regras, iniciada_em, "
                     "terminada_em) VALUES ('sondagem', 'parcial', 'x', '{}', 'v', 1, ?, ?)", (AGORA, AGORA))
    conn.execute("INSERT INTO rodada_consulta (rodada_id, consulta_id, status, motivo) VALUES (1, ?, 'pendente', 'cota')",
                 (ids["c-1"],))
    conn.execute("INSERT INTO rodada_consulta (rodada_id, consulta_id, status, motivo) VALUES (1, ?, 'pendente', 'cota')",
                 (ids["c-2"],))
    conn.execute("INSERT INTO rodada_consulta (rodada_id, consulta_id, status) VALUES (2, ?, 'ok')", (ids["c-2"],))
    assert pendentes_no_banco(conn) == {"c-1"}


# Decisão 37: as consultas miram o decisor de mercado.

EXCLUSOES_DECISAO_37 = ("-escritório", "-advogados", "-tribunal", "-professor", "-professora", "-juiz", "-juíza",
                        "-promotor", "-promotora")


def test_consultas_ligadas_excluem_escritorio_tribunal_e_academia():
    ligadas = [c for c in carregar_registro(VERSIONADO).consultas if c.enabled]
    assert ligadas
    for c in ligadas:
        assert c.id.endswith("-v2") or c.id in {"dusp-head", "dusp-c-level", "dusp-vp", "dusp-gerente",
                                                "dusp-fundador", "dusp-fundadora"}, c.id
        for exclusao in EXCLUSOES_DECISAO_37:
            assert f" {exclusao}" in c.texto, (c.id, exclusao)
        # "universidade" não entra: o nome da escola da lista o contém.
        assert "-universidade" not in c.texto
        # Só o que o cliente já aceita: site:, aspas, termo solto e o "-" de exclusão.
        assert " OR " not in c.texto and c.texto.startswith("site:linkedin.com/in ")


def test_consultas_ligadas_tem_termos_de_mercado_e_formas_femininas():
    textos = " ".join(c.texto for c in carregar_registro(VERSIONADO).consultas if c.enabled)
    for termo in ("diretor", "diretora", "head", '"C-level"', "VP", "gerente", "conselheiro", "conselheira",
                  "fundador", "fundadora", "presidenta", '"sócia-fundadora"', "sócia"):
        assert f" {termo} " in textos, termo


def test_cada_consulta_trocada_fica_desligada_com_o_motivo():
    registro = carregar_registro(VERSIONADO)
    por_id = {c.id: c for c in registro.consultas}
    trocadas = [c for c in registro.consultas if c.id.endswith("-v2")]
    assert len(trocadas) == 16
    for nova in trocadas:
        antiga = por_id[nova.id.removesuffix("-v2")]
        assert not antiga.enabled and nova.id in antiga.motivo_desligada
        assert nova.texto.startswith(antiga.texto + " -")
        assert nova.critica == (antiga.id in {"dusp-diretor", "dusp-diretora"}) and not antiga.critica
