"""Abordagem no HubSpot: criação mínima, idempotência e retomada depois de queda."""

import json
from dataclasses import replace

import pytest

from conftest import AGORA
from hubspot_falso import TOKEN_FALSO, HubSpotFalso, erro_hubspot
from motim_crawler.abordagem import AbordagemRecusada
from motim_crawler.fila import LISTA_DIREITO_USP
from motim_crawler.hubspot import abordagem as mod
from motim_crawler.hubspot.abordagem import abordar_no_hubspot, planejar_abordagem
from motim_crawler.hubspot.cliente import ClienteHubSpot, ErroTransitorio, FalhaRede
from motim_crawler.hubspot.config import ErroConfigHubSpot, carregar_config
from motim_crawler.motivos import Motivo
from test_fila import _no_banco

CONFIG = carregar_config()
CONTATOS = "/crm/v3/objects/contacts"
NEGOCIOS = "/crm/v3/objects/deals"


class Queda(Exception):
    """Simula o processo morrendo no meio (kill, falta de luz)."""


def _pessoa(conn, slug="fulana-sintetica", **campos):
    base = {"nome": "Fulana Sintética Exemplo", "empresa": "Empresa Zeta", "cargo": "Diretora Financeira"}
    base.update(campos)
    pid = _no_banco(conn, **base)
    if slug:
        conn.execute("INSERT INTO identificadores (pessoa_id, tipo, valor, versao_chave, fonte, desde) "
                     "VALUES (?, 'linkedin_slug', ?, 1, 'manual', ?)", (pid, slug, AGORA))
    return pid


def _abordar(conn, hs, pid, relogio, config=CONFIG):
    cliente = ClienteHubSpot(TOKEN_FALSO, transporte=hs, dormir=lambda s: None)
    return abordar_no_hubspot(pid, LISTA_DIREITO_USP, conn=conn, cliente=cliente, config=config, relogio=relogio)


def _corpo(req):
    return json.loads(req.corpo.decode("utf-8"))


def _intencoes(conn):
    return [tuple(r) for r in conn.execute(
        "SELECT estado, contato_id, contato_criado, negocio_id, negocio_criado FROM hubspot_abordagens ORDER BY id")]


def test_cria_contato_e_negocio_e_grava_o_id(conn, relogio):
    pid = _pessoa(conn)
    hs = HubSpotFalso()
    r = _abordar(conn, hs, pid, relogio)
    assert (r.contato_criado, r.negocio_criado, r.retomada, r.abordado_em) == (True, True, False, AGORA)

    criar_contato = hs.chamadas("POST", CONTATOS)
    assert len(criar_contato) == 1
    assert _corpo(criar_contato[0]) == {"properties": {
        "firstname": "Fulana", "lastname": "Sintética Exemplo", "company": "Empresa Zeta",
        "jobtitle": "Diretora Financeira", "hs_linkedin_url": "https://www.linkedin.com/in/fulana-sintetica"}}
    criar_negocio = hs.chamadas("POST", NEGOCIOS)
    assert len(criar_negocio) == 1
    assert _corpo(criar_negocio[0]) == {
        "properties": {"dealname": "Direito USP - Empresa Zeta", "pipeline": "930425192", "dealstage": "1427905126"},
        "associations": [{"to": {"id": r.contato_id},
                          "types": [{"associationCategory": "HUBSPOT_DEFINED", "associationTypeId": 3}]}]}

    linha = conn.execute("SELECT abordado_em, hubspot_id FROM pessoa_lista WHERE pessoa_id = ?", (pid,)).fetchone()
    assert tuple(linha) == (AGORA, r.contato_id)
    assert conn.execute("SELECT pessoa_id FROM identificadores WHERE tipo = 'hubspot' AND valor = ?",
                        (r.contato_id,)).fetchone()[0] == pid
    assert _intencoes(conn) == [("concluida", r.contato_id, 1, r.negocio_id, 1)]
    # Escreve só contato e negócio: nenhum outro POST, PATCH, PUT ou DELETE.
    escritas = {(q.metodo, q.url.split("?")[0]) for q in hs.requisicoes if q.metodo != "GET"}
    assert escritas == {("POST", "https://api.hubapi.com" + p) for p in
                        (CONTATOS, NEGOCIOS, CONTATOS + "/search")}


def test_minimizacao_sem_contato_guardado_nao_manda_email_nem_telefone(conn, relogio):
    pid = _pessoa(conn, slug=None, cargo=None)
    hs = HubSpotFalso()
    _abordar(conn, hs, pid, relogio)
    propriedades = _corpo(hs.chamadas("POST", CONTATOS)[0])["properties"]
    assert set(propriedades) == {"firstname", "lastname", "company"}
    # Sem contato guardado, nada de e-mail: nem na criação, nem como filtro de busca (só se lê a propriedade).
    texto = json.dumps([_corpo(q) for q in hs.requisicoes if q.corpo])
    assert "@" not in texto and "phone" not in texto and '"propertyName": "email"' not in texto


def test_origem_vai_no_contato_quando_configurada(conn, relogio):
    config = replace(CONFIG, abordagem=replace(CONFIG.abordagem, propriedade_origem="origem_motim"))
    pid = _pessoa(conn)
    hs = HubSpotFalso()
    hs.esquema["contacts"].add("origem_motim")
    _abordar(conn, hs, pid, relogio, config)
    assert _corpo(hs.chamadas("POST", CONTATOS)[0])["properties"]["origem_motim"] == "Direito USP"


def test_rodar_de_novo_nao_cria_nada(conn, relogio):
    pid = _pessoa(conn)
    hs = HubSpotFalso()
    _abordar(conn, hs, pid, relogio)
    antes = len(hs.requisicoes)
    with pytest.raises(AbordagemRecusada) as exc:
        _abordar(conn, hs, pid, relogio)
    assert exc.value.motivo == Motivo.JA_ABORDADO
    assert len(hs.requisicoes) == antes
    assert (len(hs.contatos), len(hs.negocios)) == (1, 1)


def test_queda_entre_criar_o_contato_e_criar_o_negocio(conn, relogio):
    pid = _pessoa(conn)
    hs = HubSpotFalso()

    def cai_no_negocio(req):
        if req.metodo == "POST" and req.url.endswith(NEGOCIOS):
            raise Queda()
        return None

    hs.antes = cai_no_negocio
    with pytest.raises(Queda):
        _abordar(conn, hs, pid, relogio)
    assert len(hs.contatos) == 1 and hs.negocios == []
    contato_id = hs.contatos[0]["id"]
    assert _intencoes(conn) == [("contato_ok", contato_id, 1, None, None)]
    assert conn.execute("SELECT abordado_em FROM pessoa_lista WHERE pessoa_id = ?", (pid,)).fetchone()[0] is None

    hs.antes = None
    r = _abordar(conn, hs, pid, relogio)
    assert r.retomada and r.contato_id == contato_id and r.contato_criado
    assert len(hs.chamadas("POST", CONTATOS)) == 1
    assert len(hs.chamadas("POST", CONTATOS + "/search")) == 2  # só na primeira tentativa
    assert len(hs.contatos) == 1 and len(hs.negocios) == 1
    assert _intencoes(conn) == [("concluida", contato_id, 1, r.negocio_id, 1)]


def test_queda_depois_do_negocio_e_antes_de_gravar(conn, relogio, monkeypatch):
    pid = _pessoa(conn)
    hs = HubSpotFalso()
    original = mod.gravar_abordagem

    def cai(*args, **kwargs):
        raise Queda()

    monkeypatch.setattr(mod, "gravar_abordagem", cai)
    with pytest.raises(Queda):
        _abordar(conn, hs, pid, relogio)
    assert _intencoes(conn)[0][0] == "negocio_ok"

    monkeypatch.setattr(mod, "gravar_abordagem", original)
    antes = len(hs.requisicoes)
    r = _abordar(conn, hs, pid, relogio)
    assert len(hs.requisicoes) == antes  # retomada só grava no banco
    assert (len(hs.contatos), len(hs.negocios)) == (1, 1)
    assert conn.execute("SELECT hubspot_id FROM pessoa_lista WHERE pessoa_id = ?", (pid,)).fetchone()[0] == r.contato_id


def test_timeout_na_criacao_nao_repete_e_a_retomada_procura_antes(conn, relogio):
    pid = _pessoa(conn)
    hs = HubSpotFalso()
    criou = []

    def timeout_depois_de_criar(req):
        if req.metodo == "POST" and req.url.endswith(CONTATOS) and not criou:
            criou.append(hs._criar(hs.contatos, _corpo(req)))
            raise FalhaRede("TimeoutError")
        return None

    hs.antes = timeout_depois_de_criar
    with pytest.raises(ErroTransitorio):
        _abordar(conn, hs, pid, relogio)
    assert len(hs.chamadas("POST", CONTATOS)) == 1
    assert _intencoes(conn) == [("iniciada", None, None, None, None)]

    r = _abordar(conn, hs, pid, relogio)
    assert not r.contato_criado and r.contato_id == hs.contatos[0]["id"]
    assert len(hs.contatos) == 1


def test_reaproveita_contato_pelo_perfil_em_outra_propriedade(conn, relogio):
    pid = _pessoa(conn)
    hs = HubSpotFalso(contatos=[
        {"id": "501", "properties": {"firstname": "Outra", "lastname": "Grafia", "company": "Zeta",
                                     "heyreachliurl": "http://br.linkedin.com/in/Fulana-Sintetica/?trk=x"}}])
    r = _abordar(conn, hs, pid, relogio)
    assert (r.contato_id, r.contato_criado, r.negocio_criado) == ("501", False, True)
    assert hs.chamadas("POST", CONTATOS) == []
    busca = _corpo(hs.chamadas("POST", CONTATOS + "/search")[0])
    assert [g["filters"][0]["propertyName"] for g in busca["filterGroups"]] == list(CONFIG.abordagem.propriedades_linkedin)


def test_perfil_parecido_nao_conta(conn, relogio):
    pid = _pessoa(conn)
    hs = HubSpotFalso(contatos=[
        {"id": "502", "properties": {"hs_linkedin_url": "https://www.linkedin.com/in/fulana-sintetica-2"}}])
    r = _abordar(conn, hs, pid, relogio)
    assert r.contato_criado and r.contato_id != "502"


def test_reaproveita_contato_pelo_nome_com_empresa(conn, relogio):
    pid = _pessoa(conn)
    hs = HubSpotFalso(contatos=[
        {"id": "503", "properties": {"firstname": "Fulana", "lastname": "Sintética Exemplo", "company": "Empresa Zeta"}}])
    r = _abordar(conn, hs, pid, relogio)
    assert (r.contato_id, r.contato_criado) == ("503", False)


def test_homonimo_com_outro_perfil_e_outra_pessoa(conn, relogio):
    pid = _pessoa(conn)
    hs = HubSpotFalso(contatos=[
        {"id": "504", "properties": {"firstname": "Fulana", "lastname": "Sintética Exemplo", "company": "Empresa Zeta",
                                     "hs_linkedin_url": "https://www.linkedin.com/in/outra-fulana"}}])
    r = _abordar(conn, hs, pid, relogio)
    assert r.contato_criado and r.contato_id != "504"


def test_dois_contatos_com_o_mesmo_perfil_recusa_sem_criar(conn, relogio):
    pid = _pessoa(conn)
    url = "https://www.linkedin.com/in/fulana-sintetica"
    hs = HubSpotFalso(contatos=[{"id": "505", "properties": {"hs_linkedin_url": url}},
                                {"id": "506", "properties": {"lemlistlinkedinurl": url + "/"}}])
    with pytest.raises(AbordagemRecusada, match="mesmo perfil"):
        _abordar(conn, hs, pid, relogio)
    assert [q for q in hs.requisicoes if q.metodo == "POST" and not q.url.endswith("/search")] == []
    assert _intencoes(conn) == [("cancelada", None, None, None, None)]


def test_reaproveita_negocio_aberto_do_contato_no_pipeline(conn, relogio):
    pid = _pessoa(conn)
    hs = HubSpotFalso(contatos=[{"id": "507", "properties": {"hs_linkedin_url": "linkedin.com/in/fulana-sintetica"}}])
    contato = {"contacts": {"results": [{"id": "507", "type": "deal_to_contact"}]}}
    hs.negocios = [
        {"id": "601", "properties": {"pipeline": "930425192", "dealstage": "1427905134"}, "associations": contato},
        {"id": "602", "properties": {"pipeline": "930504363", "dealstage": "1427905127"}, "associations": contato},
        {"id": "603", "properties": {"pipeline": "930425192", "dealstage": "1427905127"}, "associations": contato},
    ]
    r = _abordar(conn, hs, pid, relogio)
    assert (r.negocio_id, r.negocio_criado) == ("603", False)
    assert hs.chamadas("POST", NEGOCIOS) == []


def test_sem_exclusoes_frescas_nao_chama_a_api(conn, relogio):
    pid = _pessoa(conn)
    conn.execute("DELETE FROM sincronizacoes_exclusoes")
    hs = HubSpotFalso()
    with pytest.raises(AbordagemRecusada) as exc:
        _abordar(conn, hs, pid, relogio)
    assert exc.value.motivo == Motivo.EXCLUSOES_AUSENTES
    assert hs.requisicoes == [] and _intencoes(conn) == []


def test_intencao_iniciada_que_deixou_de_ser_elegivel_e_cancelada(conn, relogio):
    pid = _pessoa(conn)
    conn.execute("INSERT INTO hubspot_abordagens (pessoa_id, lista_id, estado, iniciada_em, atualizada_em) "
                 "VALUES (?, 1, 'iniciada', ?, ?)", (pid, AGORA, AGORA))
    conn.execute("INSERT INTO exclusoes (tipo, pessoa_id, motivo, fonte, sincronizada_em, criada_em) "
                 "VALUES ('pessoa', ?, 'pediu_nao_abordar', 'manual', ?, ?)", (pid, AGORA, AGORA))
    hs = HubSpotFalso()
    with pytest.raises(AbordagemRecusada):
        _abordar(conn, hs, pid, relogio)
    assert hs.requisicoes == [] and _intencoes(conn)[0][0] == "cancelada"


def test_propriedade_inexistente_no_esquema_para_antes_de_buscar(conn, relogio):
    pid = _pessoa(conn)
    hs = HubSpotFalso()
    hs.esquema["contacts"].discard("heyreachliurl")
    with pytest.raises(ErroConfigHubSpot, match="heyreachliurl"):
        _abordar(conn, hs, pid, relogio)
    assert {q.metodo for q in hs.requisicoes} == {"GET"}
    assert _intencoes(conn) == []


def test_contato_achado_de_outra_pessoa_do_banco_recusa(conn, relogio):
    outra = _pessoa(conn, slug="outra-pessoa", nome="Outra Pessoa")
    conn.execute("INSERT INTO identificadores (pessoa_id, tipo, valor, versao_chave, fonte, desde) "
                 "VALUES (?, 'hubspot', '508', 1, 'hubspot', ?)", (outra, AGORA))
    pid = _pessoa(conn)
    hs = HubSpotFalso(contatos=[{"id": "508", "properties": {"hs_linkedin_url": "linkedin.com/in/fulana-sintetica"}}])
    with pytest.raises(AbordagemRecusada, match="ligado à pessoa"):
        _abordar(conn, hs, pid, relogio)
    assert hs.chamadas("POST", NEGOCIOS) == []
    assert _intencoes(conn)[-1][0] == "cancelada"


def test_erro_de_conta_na_criacao_deixa_a_intencao_para_retomar(conn, relogio):
    pid = _pessoa(conn)
    hs = HubSpotFalso()
    hs.antes = lambda req: erro_hubspot(403, "MISSING_SCOPES") if req.url.endswith(NEGOCIOS) else None
    with pytest.raises(Exception, match="403"):
        _abordar(conn, hs, pid, relogio)
    assert _intencoes(conn)[0][0] == "contato_ok"


def test_planejar_nao_chama_nada_e_so_mostra_nomes(conn, relogio):
    pid = _pessoa(conn)
    plano = planejar_abordagem(conn, pid, LISTA_DIREITO_USP, CONFIG, relogio=relogio)
    assert plano.retomada is None
    assert plano.propriedades_contato == ("firstname", "lastname", "company", "jobtitle", "hs_linkedin_url")
    assert plano.busca_linkedin == CONFIG.abordagem.propriedades_linkedin
    assert (plano.pipeline, plano.estagio, plano.nome_negocio) == ("930425192", "1427905126",
                                                                    "Direito USP - Empresa Zeta")


# Decisão 34: e-mail e telefone guardados vão ao HubSpot na abordagem

EMAIL = "fulana.sintetica@exemplo.invalid"
TELEFONE = "+5511987654321"


def _com_contato(conn, slug="fulana-sintetica", email=EMAIL, telefone=TELEFONE):
    from motim_crawler import contatos
    if email:
        contatos.gravar(conn, slug, "email", email, "export_gaba_conexoes", "2026-11-10", None)
    if telefone:
        contatos.gravar(conn, slug, "telefone", telefone, "export_gaba_mensagens", "2026-11-11", None)


def test_email_e_telefone_guardados_vao_nas_propriedades_padrao(conn, relogio, caplog):
    pid = _pessoa(conn)
    _com_contato(conn)
    hs = HubSpotFalso()
    with caplog.at_level("INFO", logger="motim_crawler.hubspot"):
        r = _abordar(conn, hs, pid, relogio)
    assert r.contato_criado and not r.email_divergente
    propriedades = _corpo(hs.chamadas("POST", CONTATOS)[0])["properties"]
    assert propriedades["email"] == EMAIL and propriedades["phone"] == TELEFONE
    # O e-mail e o telefone vão só no corpo da criação, nunca ao log.
    assert EMAIL not in caplog.text and TELEFONE not in caplog.text and "98765" not in caplog.text


def test_so_o_que_existe_vai(conn, relogio):
    pid = _pessoa(conn)
    _com_contato(conn, email=None)
    hs = HubSpotFalso()
    _abordar(conn, hs, pid, relogio)
    propriedades = _corpo(hs.chamadas("POST", CONTATOS)[0])["properties"]
    assert "email" not in propriedades and propriedades["phone"] == TELEFONE


def test_contato_pela_chave_antiga_da_pessoa_e_o_mais_recente(conn, relogio):
    from motim_crawler import contatos
    pid = _pessoa(conn)
    conn.execute("INSERT INTO identificadores (pessoa_id, tipo, valor, versao_chave, fonte, desde, ate) "
                 "VALUES (?, 'linkedin_slug', 'fulana-antiga', 1, 'manual', ?, ?)", (pid, AGORA, AGORA))
    contatos.gravar(conn, "fulana-antiga", "telefone", "+5521987654321", "export_gaba_mensagens", "2026-01-01", None)
    contatos.gravar(conn, "fulana-sintetica", "telefone", TELEFONE, "export_gaba_mensagens", "2026-11-01", None)
    assert contatos.da_pessoa(conn, pid).telefone == TELEFONE
    assert "98765" not in repr(contatos.da_pessoa(conn, pid))


def test_contato_existente_com_outro_email_nao_e_sobrescrito(conn, relogio, caplog, saida):
    pid = _pessoa(conn)
    _com_contato(conn)
    hs = HubSpotFalso(contatos=[
        {"id": "601", "properties": {"hs_linkedin_url": "https://www.linkedin.com/in/fulana-sintetica",
                                     "email": "outro.endereco@exemplo.invalid"}}])
    with caplog.at_level("INFO", logger="motim_crawler.hubspot"):
        r = _abordar(conn, hs, pid, relogio)
    assert (r.contato_id, r.contato_criado, r.email_divergente) == ("601", False, True)
    # Nenhuma escrita no contato existente: só a busca e o negócio.
    escritas = {(q.metodo, q.url.split("?")[0]) for q in hs.requisicoes if q.metodo != "GET"}
    assert escritas == {("POST", "https://api.hubapi.com" + p) for p in (NEGOCIOS, CONTATOS + "/search")}
    assert hs.contatos[0]["properties"]["email"] == "outro.endereco@exemplo.invalid"
    assert "já tem outro e-mail" in caplog.text
    assert EMAIL not in caplog.text and "outro.endereco" not in caplog.text


def test_mesmo_email_no_contato_existente_nao_diverge(conn, relogio):
    pid = _pessoa(conn)
    _com_contato(conn)
    hs = HubSpotFalso(contatos=[
        {"id": "602", "properties": {"firstname": "Fulana", "lastname": "Sintética Exemplo", "company": "Empresa Zeta",
                                     "email": EMAIL.upper()}}])
    r = _abordar(conn, hs, pid, relogio)
    assert (r.contato_id, r.contato_criado, r.email_divergente) == ("602", False, False)


def test_reaproveita_contato_pelo_email_em_vez_de_tomar_409(conn, relogio):
    pid = _pessoa(conn)
    _com_contato(conn)
    hs = HubSpotFalso(contatos=[{"id": "603", "properties": {"firstname": "Outro", "company": "Outra",
                                                             "email": EMAIL}}])
    r = _abordar(conn, hs, pid, relogio)
    assert (r.contato_id, r.contato_criado) == ("603", False)
    assert hs.chamadas("POST", CONTATOS) == []


def test_email_em_contato_de_outro_perfil_recusa_sem_criar(conn, relogio):
    pid = _pessoa(conn)
    _com_contato(conn)
    hs = HubSpotFalso(contatos=[{"id": "604", "properties": {
        "email": EMAIL, "hs_linkedin_url": "https://www.linkedin.com/in/outra-pessoa"}}])
    with pytest.raises(AbordagemRecusada, match="outro perfil"):
        _abordar(conn, hs, pid, relogio)
    assert hs.chamadas("POST", CONTATOS) == []
    assert _intencoes(conn) == [("cancelada", None, None, None, None)]


def test_planejar_mostra_so_os_nomes_de_email_e_phone(conn, relogio):
    pid = _pessoa(conn)
    _com_contato(conn)
    plano = planejar_abordagem(conn, pid, LISTA_DIREITO_USP, CONFIG, relogio=relogio)
    assert plano.propriedades_contato[-2:] == ("email", "phone")
    assert EMAIL not in repr(plano) and TELEFONE not in repr(plano)
