"""S16: regra de palavras, leitura da Sólides e lote. Rede só com um servidor em 127.0.0.1; empresas e vagas inventadas."""

import json
import socket
import sys
import threading
import urllib.request
from datetime import date, datetime, timedelta, timezone

import pytest

from motim_crawler.paginas.transporte import FalhaRede, Requisicao, RespostaPagina, transporte_urllib
from motim_crawler.s16.__main__ import CONFIG, main, vaga_do_lote
from motim_crawler.s16.regra import classifica, nivel
from motim_crawler.s16.solides import Solides, cabem, post_urllib

HOJE = date(2026, 12, 24)
# O urllib de verdade, guardado antes de a conftest trocá-lo
REDE = [(a, n, getattr(a, n)) for a, n in ((urllib.request.OpenerDirector, "open"), (socket.socket, "connect"), (socket, "create_connection"))]


@pytest.mark.parametrize(("titulo", "esperado"), [
    # 4.1, o que conta
    ("Analista de Marketing", "marketing"), ("Assistente MKT Jr", "marketing"), ("Branding Pleno", "marketing"), ("Brand Manager", "marketing"),
    ("Gerente de Marca", "marketing"), ("Analista de Publicidade", "marketing"), ("COORDENADOR DE COMUNICAÇÃO", "comunicacao"),
    ("Communications Lead", "comunicacao"), ("Estágio em Relações Públicas", "comunicacao"), ("Analista de RP", "comunicacao"),
    ("Public Relations Analyst", "comunicacao"), ("Assessoria de Imprensa", "comunicacao"), ("Analista de PR", "comunicacao"),
    ("PR Manager", "comunicacao"), ("Produtor de Conteúdo", "conteudo"), ("Content Designer", "conteudo"), ("Social Media", "conteudo"),
    ("Analista de Mídias Sociais", "conteudo"), ("Redes sociais", "conteudo"), ("Redatora Sênior", "conteudo"), ("Copywriter", "conteudo"),
    ("Jornalista", "conteudo"), ("Assistente Editorial", "conteudo"), ("Marketing e Trade Marketing", "marketing"),
    ("Relações-Públicas", "comunicacao"), ("Social-Media", "conteudo"), ("Analista Sênior de PR", "comunicacao"), ("Analista Jr. de RP", "comunicacao"),
    ("Coordenador(a) de RP", "comunicacao"), ("Coordenadora (o) de RP", "comunicacao"), ("Analista de PR e Eventos", "comunicacao"), ("E-mail-Marketing", "marketing"),
    ("Comunicação, Marca e Eventos", "comunicacao"), ("Conteúdo e Marca", "conteudo"),
    # As grafias decididas em 24/12
    ("Publicitário", "marketing"), ("Publicitária Pleno", "marketing"), ("Gerente de Marcas", "marketing"), ("Endomarketing", "comunicacao"),
    ("Analista de Endomarketing", "comunicacao"), ("Social Mídia", "conteudo"), ("Social Mídias Jr", "conteudo"), ("Analista de Marketing - Marca Própria", "marketing"),
    ("Analista de RH e Marketing", "marketing"), ("Analista de RH, Marketing e Endomarketing", "marketing"), ("Advogado Redator de Conteúdo", "conteudo"),
    # Com "de", a sigla no fim é o lugar da vaga
    ("Analista de PR, SP", "comunicacao"), ("Assessor de RP, SP", "comunicacao"), ("Analista de PR - São Paulo", "comunicacao"), ("Auxiliar de RP", "comunicacao"),
    ("Consultora de PR", "comunicacao"), ("Analista PR", "comunicacao"), ("Gerente RP", "comunicacao"),
    # 4.2, o que não conta
    ("Analista de Trade Marketing", "parece_mas_nao_e"), ("Promotor de Marca", "ponto_de_venda"), ("Conteudista médico", "aula"),
    ("Conteudista de farmácia", "aula"), ("Professor de Marketing", "aula"), ("Instrutora de Marketing", "aula"),
    ("Designer de Comunicação Visual", "parece_mas_nao_e"), ("Instalador de comunicação de dados", "parece_mas_nao_e"), ("Operador de Telemarketing", "sem_termo"), ("Técnico em Telecomunicações", "sem_termo"),
    ("Vendedor PR", "sem_termo"), ("Analista de Vendas - Curitiba/PR", "sem_termo"), ("Enfermeira - RP 454", "sem_termo"),
    ("Banco de Talentos - Marketing", "banco_de_talentos"), ("Marketing (cadastro reserva)", "banco_de_talentos"), ("TESTE marketing", "vaga_de_teste"),
    ("Analista de Trade-Marketing", "parece_mas_nao_e"), ("Tele-Marketing", "parece_mas_nao_e"), ("Operador de Tele Marketing", "parece_mas_nao_e"),
    ("Técnico em Tele-Comunicações", "parece_mas_nao_e"), ("Banco de Reserva - Marketing", "banco_de_talentos"), ("Marketing (banco reserva)", "banco_de_talentos"),
    ("Gerente PR e SC", "sem_termo"), ("Gerente PR, SC e RS", "sem_termo"), ("Gerente de PR e SC", "sem_termo"), ("Gerente de PR, SC e RS", "sem_termo"),
    ("Analista de RP/SP", "sem_termo"), ("Analista PR/SC", "sem_termo"), ("Gerente PR, SC", "sem_termo"), ("Gerente-PR", "sem_termo"), ("Analista Jr PR", "sem_termo"),
    ("Analista Sr. PR", "sem_termo"), ("Coordenador(a) PR", "sem_termo"), ("Coordenador (a) PR", "sem_termo"),
    ("Analista de RH com foco em endomarketing", "parece_mas_nao_e"), ("Assistente de Recursos Humanos - Endomarketing", "parece_mas_nao_e"),
    ("Representante Comercial - Marca Própria", "parece_mas_nao_e"), ("Comprador de Marcas Próprias", "parece_mas_nao_e"), ("Analista de Marcas e Patentes", "parece_mas_nao_e"),
    ("Assistente de Registro de Marcas", "parece_mas_nao_e"), ("Advogado Redator", "parece_mas_nao_e"), ("Redator Jurídico", "parece_mas_nao_e"), ("Promotor de Marcas", "ponto_de_venda"),
    ("Moderação de Conteúdo", "parece_mas_nao_e"), ("Content Moderator", "parece_mas_nao_e"),
])
def test_regra_de_palavras(titulo, esperado):
    grupo, motivo = classifica(titulo)
    assert (grupo or motivo) == esperado and bool(grupo) != bool(motivo)


def test_nivel_pelo_primeiro_cargo():
    titulos = ["Head de Marketing", "Gerente de Marca", "Coordenadora", "Especialista", "Analista Sênior", "Redator", "Analista Jr", "Assistente da Diretoria", "Auxiliar", "Estágio"]
    assert [nivel(t) for t in titulos] == [9, 8, 7, 6, 5, 4, 3, 2, 1, 0]
    titulos = ["Vice-Presidente de Marketing", "Diretora de Marca", "Diretoria de Marketing", "Gerência de Marketing", "Chefe de Comunicação", "Coord. de Marketing",
               "Marketing - Coordenação", "Assessor de Comunicação da Diretoria", "Apoio à Gerência de Marketing", "Assessor de Imprensa para Coordenação", "Apoio à Vice-Presidência de Marketing"]
    assert [nivel(t) for t in titulos] == [9, 9, 9, 8, 8, 7, 7, 4, 4, 4, 4]


@pytest.mark.parametrize(("titulo", "esperado"), [
    # O setor depois do cargo não sobe o nível; sozinha, a área diz o cargo
    ("Redator - Gerência de Comunicação", 4), ("Jornalista - Gerência de Imprensa", 4), ("Designer (Gerência de Marketing)", 4), ("Produtora de Conteúdo - Diretoria", 4),
    ("Vaga para Coordenação de Marketing", 7), ("Oportunidade: Gerência de Marca", 8), ("Marketing (Coordenação)", 7), ("Marketing para a Diretoria", 4),
    ("Redator Sênior - Gerência de Comunicação", 5),
    # Estágio e aprendiz valem em qualquer lugar do título, menos quando são o assunto do cargo
    ("Analista de Marketing (Estágio)", 0), ("Jovem Aprendiz - Marketing", 0), ("Marketing - Estagiária", 0), ("Coordenador de Estágio em Marketing", 7),
])
def test_nivel_pelo_cargo(titulo, esperado):
    assert nivel(titulo) == esperado


def test_estagio_aprendiz_e_auxiliar_contam_no_fim_da_fila():
    """Decisão do Felipe, 25/12/2026. O banco dá os pontos da conta à vaga de nível mais alto."""
    fim = ["Estágio em Marketing", "Aprendiz de Marketing", "Auxiliar de Marketing"]
    frente = ["Analista de Marketing", "Analista Jr de Marketing", "Coordenação de Marketing", "Gerência de Marketing", "Marketing"]
    assert all(classifica(t)[0] == "marketing" for t in fim + frente) and [nivel(t) for t in fim] == [0, 0, 1]
    assert max(map(nivel, fim)) < min(map(nivel, frente))
    assert vaga_do_lote(vaga(titulo="Estágio em Marketing"), hoje=HOJE, dias=90)[0]["nivel"] == 0


def vaga(n=1, dias=1, **outros):
    return {"id": str(n), "titulo": "Analista de Marketing", "empresa": "Empresa Inventada", "local": "Curitiba/PR",
            "publicado_em": (HOJE - timedelta(days=dias)).isoformat(), "descricao": "fale com SENTINELA",
            "link_candidatura": f"https://Empresa-Inventada.vagas.solides.com.br/vaga/{n}?origem=x"} | outros


@pytest.mark.parametrize(("outros", "motivo"), [
    ({}, "no_lote"), ({"local": ""}, "no_lote"), ({"local": "Remoto/Remoto"}, "no_lote"), ({"publicado_em": ""}, "no_lote"), ({"dias": 90}, "no_lote"),
    ({"dias": 91}, "fora_do_prazo"), ({"dias": -1}, "data_ilegivel"), ({"publicado_em": "ontem"}, "data_ilegivel"), ({"local": "Lisboa/PT"}, "fora_do_brasil"),
    ({"local": "Curitiba"}, "local_ilegivel"), ({"local": "Curitiba - PR"}, "local_ilegivel"), ({"local": "/XX"}, "local_ilegivel"),
    ({"local": "Curitiba/BR"}, "local_ilegivel"), ({"local": "Curitiba/br"}, "local_ilegivel"), ({"local": "Curitiba/Paraná"}, "local_ilegivel"),
    ({"link_candidatura": "https://solides.jobs/vacancies/1"}, "link_de_outro_dominio"), ({"link_candidatura": "https://www.linkedin.com/in/x"}, "link_de_outro_dominio"),
    ({"link_candidatura": "https://x.vagas.solides.com.br.exemplo.test/vaga/1"}, "link_de_outro_dominio"), ({"link_candidatura": ""}, "link_vazio"),
    ({"link_candidatura": "https://x.vagas.solides.com.br/vaga/1/"}, "link_ilegivel"), ({"link_candidatura": "x.vagas.solides.com.br/vaga/1"}, "link_ilegivel"),
    ({"titulo": ""}, "titulo_sem_letra"), ({"titulo": "123 - ?"}, "titulo_sem_letra"), ({"titulo": "", "dias": 91}, "fora_do_prazo"),
    ({"titulo": "Marketing: rh@empresa.invalid"}, "com_contato"), ({"titulo": "Marketing 41 99999-0000"}, "com_contato"), ({"titulo": "Contador"}, "sem_termo"),
    ({"local": "rh@empresa.invalid/PR"}, "com_contato"), ({"local": "www.empresa.invalid/PR"}, "com_contato"), ({"local": "Curitiba 2/PR"}, "com_contato"),
    ({"titulo": "Marketing linkedin.com/in/fulana-inventada"}, "com_contato"), ({"titulo": "Estágio em Marketing 2026-2027"}, "no_lote"),
    ({"titulo": "Marketing (41) 2026-2027"}, "com_contato"), ({"titulo": "Marketing 41 2026-2027"}, "com_contato"), ({"titulo": "Marketing 2026-2027-9999"}, "com_contato"),
])
def test_o_que_entra_no_lote(outros, motivo):
    assert vaga_do_lote(vaga(**outros), hoje=HOJE, dias=90)[1] == motivo


@pytest.mark.parametrize("fim", ["com", "br", "net", "org", "io", "ly", "me", "in", "ee", "app", "link", "site"])
def test_endereco_sem_www_e_contato(fim):
    assert vaga_do_lote(vaga(titulo=f"Marketing exemplo.{fim}/x"), hoje=HOJE, dias=90)[1] == "com_contato"


class Servico:
    """A Sólides falsa. paginas: por termo, a lista de páginas; falha: o que responder a partir do pedido dado; muda: o que trocar
    no bloco de uma página, dado o termo e o número dela."""

    def __init__(self, paginas, robots=(404, b""), falha=None, muda=lambda termo, pagina: {}):
        self.paginas, self.robots, self.falha, self.muda, self.pedidos, self.lidos = paginas, robots, falha, muda, 0, []

    def get(self, r):
        return RespostaPagina(self.robots[0], r.url, {}, self.robots[1])

    def post(self, r, corpo):
        self.pedidos += 1
        assert r.cabecalhos["User-Agent"].startswith("MotimNews/") and "+ola@motim.cc" in r.cabecalhos["User-Agent"]
        if self.falha and self.pedidos >= self.falha[0]:
            if isinstance(self.falha[1], Exception):
                raise self.falha[1]
            return RespostaPagina(self.falha[1], r.url, {"Location": "https://SENTINELA.test/"}, self.falha[2] if len(self.falha) > 2 else b"SENTINELA")
        pedido = json.loads(corpo)
        if pedido["method"] == "initialize":
            return RespostaPagina(200, r.url, {"mcp-session-id": "sessao-1"}, b'data: {"result": {}}\n')
        assert r.cabecalhos["Mcp-Session-Id"] == "sessao-1"
        a = pedido["params"]["arguments"]
        paginas = self.paginas.get(a["title"], [])
        self.lidos.append((a["title"], a["page"]))
        texto = json.dumps({"total_paginas": len(paginas), "total_vagas": sum(map(len, paginas)), "vagas": paginas[a["page"] - 1] if paginas else []}
                           | self.muda(a["title"], a["page"]))
        return RespostaPagina(200, r.url, {}, b"event: message\ndata: " + json.dumps({"result": {"content": [{"text": texto}]}}).encode() + b"\n")


def roda(servico, *args, dormir=lambda s: None, **trocas):
    return main(["simular", *args], hoje=HOJE, get=servico.get, post=servico.post, dormir=dormir, **trocas)


def test_simulacao_le_ate_o_prazo_e_mostra_so_contagens(tmp_path, capsys):
    s = Servico({"marketing": [[vaga(1), vaga(2, 80)], [vaga(3, 89), vaga(4, 91)], [vaga(5, 200)]], "mkt": [[vaga(1), vaga(6, titulo="Contador")]]})
    assert roda(s, "--saida", str(tmp_path)) == 0
    assert s.lidos[:3] == [("marketing", 1), ("marketing", 2), ("mkt", 1)] and len(s.lidos) == 26
    tela, texto = "".join(capsys.readouterr()), (tmp_path / "lote.json").read_text(encoding="utf-8")
    assert "Vagas diferentes lidas: 5" in tela and "no_lote: 3" in tela and "fora_do_prazo: 1" in tela
    assert not any(x in tela for x in ("Inventada", "inventada", "Analista", "Curitiba", "SENTINELA")) and "SENTINELA" not in texto
    lote = json.loads(texto)
    assert lote["leituras"] == [{"fonte": "portal_solides", "situacao": "lida"}] and [v["numero"] for v in lote["vagas"]] == ["1", "2", "3"]
    assert lote["vagas"][0] == {"fonte": "portal_solides", "identificador": "empresa-inventada", "empresa": "Empresa Inventada", "numero": "1",
                                "titulo": "Analista de Marketing", "cidade": "Curitiba", "uf": "PR", "pais": "BR", "publicada_em": "2026-12-23",
                                "link": "https://empresa-inventada.vagas.solides.com.br/vaga/1", "grupo": "marketing", "nivel": 4}


@pytest.mark.parametrize("primeira", [[vaga(1, 100), vaga(2), vaga(3, 200)], [vaga(1), vaga(2, 90)]])
def test_pagina_fora_de_ordem_ou_no_ultimo_dia_do_prazo_nao_para_antes_do_fim(primeira):
    s = Servico({"marketing": [primeira, [vaga(4, 90)]]})
    assert roda(s) == 0 and ("marketing", 2) in s.lidos


@pytest.mark.parametrize("ultima", ["", "23/09/2026", "2026/09/23", "0001-01-01", "20260923", "ontem"])
def test_so_para_no_prazo_com_a_pagina_inteira_datada(ultima):
    """Para antes do fim só a página em que toda vaga tem data, em ano-mês-dia."""
    s = Servico({"marketing": [[vaga(1), vaga(2, publicado_em=ultima)], [vaga(3, 90)]]})
    assert roda(s) == 0 and ("marketing", 2) in s.lidos
    s = Servico({"marketing": [[vaga(1, publicado_em=ultima), vaga(2, publicado_em=ultima)], [vaga(3), vaga(4, 91)], [vaga(5, 92)]]})
    assert roda(s) == 0 and [p for t, p in s.lidos if t == "marketing"] == [1, 2]  # a página 2, toda datada, já pode parar
    s = Servico({"marketing": [[vaga(1, publicado_em=ultima), vaga(2, 91)], [vaga(3, 92)]]})  # só a última tem data
    assert roda(s) == 0 and ("marketing", 2) in s.lidos


def test_so_os_campos_usados_saem_da_leitura():
    s = Servico({"marketing": [[vaga(1)]]})
    lida = Solides("https://exemplo.test/busca", contato="ola@motim.cc", por_pagina=50, teto_paginas=5, falta_maxima=0.1, get=s.get, post=s.post, dormir=lambda x: None).ler(["marketing"], hoje=HOJE, dias=90)
    assert "descricao" in vaga(1) and [set(v) for v in lida.vagas.values()] == [{"id", "titulo", "empresa", "local", "publicado_em", "link_candidatura"}]


def test_o_dia_da_leitura_e_o_de_brasilia(monkeypatch, capsys):
    class Relogio(datetime):
        @classmethod
        def now(cls, tz=None):
            return datetime(2026, 12, 25, 1, 0, tzinfo=timezone.utc)
    monkeypatch.setattr("motim_crawler.s16.__main__.datetime", Relogio)
    s = Servico({"marketing": [[vaga(1)]]})
    assert main(["simular"], get=s.get, post=s.post, dormir=lambda x: None) == 0 and "simulação de 2026-12-24" in capsys.readouterr().out


@pytest.mark.parametrize(("falha", "situacao"), [((3, 403), "recusou"), ((3, 429), "recusou"), ((1, 403), "recusou"), ((3, 500), "falhou"),
                                                 ((3, 302), "falhou"), ((3, 200, b"<html>SENTINELA"), "falhou"), ((3, FalhaRede("TimeoutError")), "falhou"),
                                                 ((3, 200, b'data: {"result": ' + b"[" * 200_000), "falhou")])
def test_para_no_primeiro_erro(falha, situacao, tmp_path, capsys):
    s = Servico({"marketing": [[vaga(1)], [vaga(2)]]}, falha=falha)
    assert roda(s, "--saida", str(tmp_path)) == 1 and s.pedidos == falha[0]
    lote = json.loads((tmp_path / "lote.json").read_text(encoding="utf-8"))
    assert lote["leituras"][0]["situacao"] == situacao and len(lote["vagas"]) == (falha[0] == 3)
    assert "SENTINELA" not in "".join(capsys.readouterr())  # nada da resposta vai para o log público


def test_robots_proibe_busca_vazia_e_teto_de_paginas(capsys):
    fechado = Servico({}, robots=(200, b"User-agent: *\nDisallow: /"))
    assert roda(fechado) == 1 and fechado.pedidos == 0
    assert roda(Servico({})) == 1 and "voltou vazia" in capsys.readouterr().out
    assert roda(Servico({"marketing": [[vaga(n)] for n in range(60)]})) == 1 and "teto de páginas" in capsys.readouterr().out


def test_sem_contato_nenhum_pedido_sai(tmp_path):
    config = tmp_path / "s16.toml"
    config.write_text(CONFIG.read_text(encoding="utf-8").replace("ola@motim.cc", "a definir"), encoding="utf-8")
    s = Servico({})
    assert roda(s, "--config", str(config)) == 7 and s.pedidos == 0
    (tmp_path / "torto.toml").write_text("[solides", encoding="utf-8")
    (tmp_path / "latin.toml").write_bytes("# configuração".encode("latin-1"))
    for ruim in ("nao_existe.toml", "torto.toml", "latin.toml"):
        assert roda(s, "--config", str(tmp_path / ruim)) == 2 and s.pedidos == 0


def linha(tela, termo="marketing"):
    return next(x for x in tela.splitlines() if x.startswith(f"| {termo} |"))


def test_relatorio_mostra_recebidas_ao_lado_das_anunciadas(capsys):
    paginas = {"marketing": [[vaga(1), vaga(2)], [vaga(3), vaga(4)], [vaga(5)]], "mkt": [[vaga(1), vaga(6, 91)], [vaga(7, 95)]]}
    assert roda(Servico(paginas)) == 0
    tela = capsys.readouterr().out
    assert linha(tela) == "| marketing | 3 | 5 | 5 | 0 | 5 | não |" and linha(tela, "mkt") == "| mkt | 1 | 2 | 2 | 0 | 3 | sim |"
    assert roda(Servico(paginas, muda=lambda t, p: {"vagas": paginas[t][0]} if t == "marketing" else {})) == 1
    tela = capsys.readouterr().out  # repete sempre a primeira página
    assert linha(tela) == "| marketing | 3 | 2 | 5 | 4 | 5 | não |" and "falhou (leitura incompleta em 'marketing')" in tela
    assert roda(Servico(paginas, muda=lambda t, p: {"vagas": []} if (t, p) == ("marketing", 3) else {})) == 1
    assert linha(capsys.readouterr().out) == "| marketing | 3 | 4 | 5 | 0 | 5 | não |"  # a última veio vazia
    s = Servico(paginas, muda=lambda t, p: {"total_paginas": 2, "total_vagas": 4} if (t, p) == ("marketing", 2) else {})
    assert roda(s) == 0 and linha(capsys.readouterr().out) == "| marketing | 3 | 5 | 5 | 0 | 5 | não |"  # quem diz menos no meio não encurta
    assert roda(Servico(paginas, muda=lambda t, p: {"total_vagas": 1} if (t, p) == ("marketing", 3) else {})) == 0
    assert linha(capsys.readouterr().out) == "| marketing | 3 | 5 | 5 | 0 | 5 | não |"
    assert roda(Servico({"marketing": [[vaga(1, link_candidatura=""), vaga(2, link_candidatura=""), vaga(3)]]})) == 0
    assert linha(capsys.readouterr().out) == "| marketing | 1 | 3 | 3 | 0 | 3 | não |"  # sem link, o número ainda separa as duas


@pytest.mark.parametrize(("vieram", "situacao"), [(18, "lida"), (17, "falhou")])
def test_leitura_incompleta_acima_de_dez_por_cento(vieram, situacao, tmp_path, capsys):
    """Faltar exatamente 10% passa. Acima, a fonte sai como falhou, os termos seguintes são lidos e as vagas lidas entram."""
    s = Servico({"marketing": [[vaga(n) for n in range(vieram)]], "mkt": [[vaga(90)]]}, muda=lambda t, p: {"total_vagas": 20} if t == "marketing" else {})
    assert roda(s, "--saida", str(tmp_path)) == (situacao != "lida") and ("social mídia", 1) in s.lidos
    lote = json.loads((tmp_path / "lote.json").read_text(encoding="utf-8"))
    assert lote["leituras"] == [{"fonte": "portal_solides", "situacao": situacao}] and len(lote["vagas"]) == vieram + 1
    assert ("leitura incompleta em 'marketing'" in capsys.readouterr().out) == (situacao == "falhou")
    assert lote["termos"][0] == {"termo": "marketing", "paginas": 1, "recebidas": vieram, "esperadas": 20, "anunciadas": 20, "repetidas": 0, "no_prazo": False}


def test_pagina_repetida_no_lugar_de_outra_e_leitura_incompleta(tmp_path):
    paginas = [[vaga(1), vaga(2)], [vaga(3), vaga(4)], [vaga(5), vaga(6)]]
    s = Servico({"marketing": paginas}, muda=lambda t, p: {"vagas": paginas[0]} if p == 2 else {})
    assert roda(s, "--saida", str(tmp_path)) == 1
    lote = json.loads((tmp_path / "lote.json").read_text(encoding="utf-8"))
    assert (lote["termos"][0]["recebidas"], lote["termos"][0]["repetidas"], lote["leituras"][0]["situacao"]) == (4, 2, "falhou")
    assert [v["numero"] for v in lote["vagas"]] == ["1", "2", "5", "6"]


def test_parar_no_prazo_so_cobra_as_paginas_lidas(capsys):
    s = Servico({"marketing": [[vaga(1), vaga(2)], [vaga(3), vaga(4, 95)], [vaga(5, 96), vaga(6, 97)]]}, muda=lambda t, p: {"vagas": [vaga(3, 95)]} if p == 2 else {})
    assert roda(s) == 1 and linha(capsys.readouterr().out) == "| marketing | 2 | 3 | 4 | 0 | 6 | sim |"


@pytest.mark.parametrize(("total", "paginas", "lidas", "esperado"), [
    (120, 3, 3, 120), (120, 3, 1, 50), (120, 3, 2, 100), (1450, 29, 28, 1400), (1430, 29, 28, 1400), (100, 5, 2, 40), (101, 5, 2, 42), (0, 0, 1, 0)])
def test_quantas_vagas_cabem_nas_paginas_lidas(total, paginas, lidas, esperado):
    assert cabem(total, paginas, lidas, 50) == esperado


def test_termo_vazio_que_aparece_em_outra_busca_e_falha(capsys):
    assert roda(Servico({"marketing": [[vaga(1, titulo="Jornalista e Marketing")]]})) == 1
    assert "falhou ('jornalista' voltou vazio, e outra busca trouxe vaga com ele no título)" in capsys.readouterr().out
    assert roda(Servico({"marketing": [[vaga(1, titulo="Marketing e midias sociais"), vaga(2, titulo="Jornalistas e Marketing")]]})) == 0


def jornalistas(numeros, dias=1, **outros):
    return [vaga(n, dias, titulo="Jornalista de Marketing", **outros) for n in numeros]


@pytest.mark.parametrize(("vieram", "situacao"), [(18, "lida"), (17, "falhou"), (1, "falhou")])
def test_termo_responde_pelas_vagas_com_ele_no_titulo(vieram, situacao, tmp_path, capsys):
    """O mesmo limite de 10%, contado nas vagas que outra busca trouxe com o termo no título. As vagas lidas entram."""
    s = Servico({"marketing": [jornalistas(range(20))], "jornalista": [jornalistas(x) for x in (range(vieram)[:10], range(vieram)[10:]) if x]})
    assert roda(s, "--saida", str(tmp_path)) == (situacao != "lida") and ("social mídia", 1) in s.lidos
    lote = json.loads((tmp_path / "lote.json").read_text(encoding="utf-8"))
    assert lote["leituras"] == [{"fonte": "portal_solides", "situacao": situacao}] and len(lote["vagas"]) == 20
    assert ("falhou ('jornalista' veio incompleto: outra busca trouxe vaga com ele no título)" in capsys.readouterr().out) == (situacao == "falhou")


@pytest.mark.parametrize("do_termo", [[[*jornalistas([1]), *jornalistas([2], 91)], jornalistas([7], 95)], [jornalistas([1])]], ids=["parou no prazo", "lido até o fim"])
def test_termo_so_responde_pelas_vagas_de_dentro_do_prazo(do_termo, capsys):
    de_fora = [*jornalistas([3], 91), *jornalistas([4], publicado_em=""), *jornalistas([5], publicado_em="24/12/2026")]
    assert roda(Servico({"marketing": [jornalistas([1]) + de_fora], "jornalista": do_termo})) == 0
    assert linha(capsys.readouterr().out, "jornalista").endswith("| sim |" if len(do_termo) > 1 else "| não |")
    assert roda(Servico({"marketing": [jornalistas([1]) + jornalistas([6], 90) + de_fora], "jornalista": do_termo})) == 1
    assert "'jornalista' veio incompleto" in capsys.readouterr().out  # a 6 é do último dia do prazo


def test_vaga_sem_o_termo_no_titulo_nao_cobra_o_termo():
    assert roda(Servico({"marketing": [[vaga(n) for n in range(30)]], "jornalista": [jornalistas([90])]})) == 0


@pytest.mark.parametrize("limite", ["10", "1", "-0.1"])
def test_limite_da_leitura_incompleta_e_fracao(limite, tmp_path, capsys):
    config = tmp_path / "s16.toml"
    config.write_text(CONFIG.read_text(encoding="utf-8").replace("falta_maxima = 0.10", f"falta_maxima = {limite}"), encoding="utf-8")
    s = Servico({"marketing": [[vaga(1)]]})
    assert roda(s, "--config", str(config)) == 2 and s.pedidos == 0 and "é uma fração" in capsys.readouterr().err


@pytest.mark.parametrize("troca", [{"vagas": []}, {"vagas": [], "total_paginas": 0, "total_vagas": 0}])
def test_pagina_vazia_no_meio_e_falha(troca, capsys):
    s = Servico({"marketing": [[vaga(1)], [vaga(2)], [vaga(3)]]}, muda=lambda t, p: troca if (t, p) == ("marketing", 2) else {})
    assert roda(s) == 1 and s.lidos[-1] == ("marketing", 2) and "página vazia no meio" in capsys.readouterr().out


@pytest.mark.parametrize("bloco", [
    {"total_paginas": float("inf")}, {"total_vagas": float("nan")}, {"total_paginas": "SENTINELA"}, {"vagas": None}, {"vagas": ["SENTINELA"]},
    *({"vagas": [{k: v for k, v in vaga(1).items() if k != campo}]} for campo in ("id", "titulo", "empresa", "local", "publicado_em", "link_candidatura"))])
def test_resposta_fora_do_formato(bloco, capsys):
    assert roda(Servico({"marketing": [[vaga(1)]]}, muda=lambda t, p: bloco)) == 1
    tela = "".join(capsys.readouterr())
    assert "falhou (resposta fora do formato)" in tela and "SENTINELA" not in tela


@pytest.mark.parametrize(("aviso", "codigo"), [({"isError": True}, 1), ({"isError": False}, 0), ({"isError": None}, 0), ({}, 0)])
def test_resposta_de_erro_do_servico_para_a_rodada(aviso, codigo, tmp_path, capsys):
    """Marcada como erro, a resposta não é lida, nem com um bloco no formato certo."""
    bloco = {"total_paginas": 0, "total_vagas": 0, "vagas": []}
    corpo = b"data: " + json.dumps({"result": {"content": [{"text": json.dumps(bloco)}]} | aviso}).encode()
    s = Servico({"marketing": [[vaga(1)]]}, falha=(3, 200, corpo))
    assert roda(s, "--saida", str(tmp_path)) == codigo and s.pedidos == (3 if codigo else 26)
    lote = json.loads((tmp_path / "lote.json").read_text(encoding="utf-8"))
    assert lote["leituras"][0]["situacao"] == ("falhou" if codigo else "lida") and len(lote["vagas"]) == 1
    assert ("falhou (o serviço respondeu com erro)" in capsys.readouterr().out) == bool(codigo)


@pytest.mark.parametrize("resultado", [None, [], "SENTINELA", 1])
def test_resultado_que_nao_e_objeto_e_resposta_fora_do_formato(resultado, capsys):
    s = Servico({"marketing": [[vaga(1)]]}, falha=(3, 200, b"data: " + json.dumps({"result": resultado}).encode()))
    assert roda(s) == 1
    tela = "".join(capsys.readouterr())
    assert "falhou (resposta fora do formato)" in tela and "SENTINELA" not in tela


def test_campo_vazio_e_caractere_ruim_nao_derrubam_a_rodada(tmp_path):
    ruins = [vaga(1, titulo="Analista de Marketing \ud83d"), vaga(2, titulo="Analista\x00de\nMarketing"), vaga(3, local=None), vaga(4, titulo="Marketing \U0001f600")]
    assert roda(Servico({"marketing": [ruins]}), "--saida", str(tmp_path)) == 0
    texto = (tmp_path / "lote.json").read_text(encoding="utf-8")
    assert [v["titulo"] for v in json.loads(texto)["vagas"]] == ["Analista de Marketing", "Analista de Marketing", "Analista de Marketing", "Marketing \U0001f600"]
    assert "\\u0000" not in texto and "\\ud83d" not in texto


def test_o_mesmo_id_em_duas_empresas_sao_duas_vagas(tmp_path):
    outra = vaga(1, link_candidatura="https://outra-inventada.vagas.solides.com.br/vaga/1")
    s = Servico({"marketing": [[vaga(1), outra]], "mkt": [[vaga(1, link_candidatura=vaga(1)["link_candidatura"].replace("=x", "=y"))]]})
    assert roda(s, "--saida", str(tmp_path)) == 0
    assert [v["identificador"] for v in json.loads((tmp_path / "lote.json").read_text(encoding="utf-8"))["vagas"]] == ["empresa-inventada", "outra-inventada"]


def test_dois_ids_com_o_mesmo_link_contam_como_duas_vagas(capsys):
    assert roda(Servico({"marketing": [[vaga(1), vaga(2, link_candidatura=vaga(1)["link_candidatura"])]]})) == 0
    assert linha(capsys.readouterr().out).startswith("| marketing | 1 | 2 | 2 |")


def test_vaga_que_nao_deu_para_ler_segura_a_empresa(tmp_path, capsys):
    def de(empresa, caminho="/vaga/1", **outros):
        return vaga(empresa, link_candidatura=f"https://{empresa}.vagas.solides.com.br{caminho}", **outros)
    s = Servico({"marketing": [[
        de("a-titulo", titulo="Marketing 41 99999-0000"), de("b-local", local="Curitiba"), de("c-data", publicado_em="24/12/2026"), de("d-futuro", dias=-1), de("E-Link", "/vaga/1/"),
        de("f-boa", titulo="Diretora de Marketing"), de("f-boa", "/vaga/x-y"), de("g-velha", dias=91), de("h-fora", local="Lisboa/PT"), de("i-outra", titulo="Contador 41 99999-0000"),
        vaga(9, link_candidatura="https://k-falsa.vagas.solides.com.br.exemplo.test/vaga/1"), vaga(10, link_candidatura="https://solides.jobs/vacancies/1"),
        de("j-sem-titulo", titulo=""), de("l-brasil", local="Curitiba/BR"), vaga(11, link_candidatura="m-sem-https.vagas.solides.com.br/vaga/1")]]})
    assert roda(s, "--saida", str(tmp_path)) == 0
    lote = json.loads((tmp_path / "lote.json").read_text(encoding="utf-8"))
    assert lote["leituras"][0] == {"fonte": "portal_solides", "situacao": "lida"} and [(v["identificador"], v["nivel"]) for v in lote["vagas"]] == [("f-boa", 9)]
    assert lote["leituras"][1:] == [{"fonte": "portal_solides", "identificador": e, "situacao": "falhou"} 
                                   for e in ("a-titulo", "b-local", "c-data", "d-futuro", "e-link", "f-boa", "j-sem-titulo", "l-brasil", "m-sem-https")]
    assert lote["contagens"]["link_de_outro_dominio"] == 2
    tela = capsys.readouterr().out
    assert "Empresas com vaga que não deu para ler: 9" in tela and "a-titulo" not in tela
    s = Servico({"marketing": [[de("a-titulo", titulo="Marketing 41 99999-0000")], []]}, falha=(3, 403))
    assert roda(s, "--saida", str(tmp_path)) == 1  # com a fonte inteira sem leitura, não há o que separar
    assert json.loads((tmp_path / "lote.json").read_text(encoding="utf-8"))["leituras"] == [{"fonte": "portal_solides", "situacao": "recusou"}]


def test_vaga_sem_link_segura_as_empresas_do_mesmo_nome(tmp_path, capsys):
    def leituras(*vagas):
        saida = roda(Servico({"marketing": [list(vagas)]}), "--saida", str(tmp_path))
        return saida, [(x.get("identificador"), x["situacao"]) for x in json.loads((tmp_path / "lote.json").read_text(encoding="utf-8"))["leituras"]]
    sem_link = vaga(2, link_candidatura="", empresa="EMPRESA  Inventada")
    outra = vaga(3, empresa="Outra", link_candidatura="https://outra.vagas.solides.com.br/vaga/3")
    assert leituras(vaga(1), sem_link, outra) == (0, [(None, "lida"), ("empresa-inventada", "falhou")])
    # Sem outra vaga da empresa na leitura, não dá para saber de quem é: quem falhou foi a fonte
    assert leituras(outra, sem_link) == (1, [(None, "falhou")]) and "vaga sem link" in capsys.readouterr().out
    assert leituras(outra, vaga(2, link_candidatura="", empresa="")) == (1, [(None, "falhou")])
    assert leituras(outra, sem_link | {"titulo": "Contador"}) == (0, [(None, "lida")])  # a que não é da área não segura nada


@pytest.mark.parametrize("numero", ["", "7"])
def test_vagas_sem_link_de_empresas_diferentes_nao_se_misturam(numero, tmp_path, capsys):
    def de(nome, **outros):
        return vaga(numero, empresa=nome, link_candidatura="", **outros)
    com_link = [vaga(n, empresa=nome, link_candidatura=f"https://{nome.lower()}.vagas.solides.com.br/vaga/{n}") for n, nome in enumerate(("Alfa-Inventada", "Beta-Inventada", "Gama-Inventada"), 1)]
    s = Servico({"marketing": [[*com_link, de("Alfa-Inventada"), de("Beta-Inventada"), de("Beta-Inventada", local="Londrina/PR")]], "mkt": [[de("Alfa-Inventada")]]})
    assert roda(s, "--saida", str(tmp_path)) == 0
    lote, tela = json.loads((tmp_path / "lote.json").read_text(encoding="utf-8")), capsys.readouterr().out
    assert [x.get("identificador") for x in lote["leituras"]] == [None, "alfa-inventada", "beta-inventada"] and lote["contagens"] == {"no_lote": 3, "link_vazio": 3}
    assert linha(tela) == "| marketing | 1 | 6 | 6 | 0 | 6 | não |" and "Vagas diferentes lidas: 6" in tela  # a de outra busca é a mesma


@pytest.mark.parametrize("tipo", [LookupError, ValueError, KeyError, RuntimeError, OSError, UnicodeEncodeError])
def test_erro_nao_previsto_mostra_so_o_tipo_e_o_lugar(tipo, monkeypatch, capsys):
    def quebra(*a, **k):
        raise tipo("utf-8", "SENTINELA", 0, 1, "SENTINELA") if tipo is UnicodeEncodeError else tipo("SENTINELA")
    monkeypatch.setattr("motim_crawler.s16.__main__.monta", quebra)
    assert roda(Servico({"marketing": [[vaga(1)]]})) == 1
    saida = capsys.readouterr()
    assert saida.err.startswith(f"erro: {tipo.__name__} em test_s16_captura.py, linha ") and "SENTINELA" not in saida.out + saida.err


def test_pausa_e_tetos_vem_da_configuracao(tmp_path, capsys):
    pausas, s = [], Servico({"marketing": [[vaga(1)], [vaga(2)]]})
    assert roda(s, dormir=pausas.append, agora=lambda: 0.0) == 0
    assert pausas == [2.0] * s.pedidos  # o robots.txt sai na hora, e cada pedido da busca espera
    for campo, novo, pedidos in (("teto_pedidos = 200", "teto_pedidos = 4", 3), ("teto_bytes = 60_000_000", "teto_bytes = 10", 1)):
        config = tmp_path / "s16.toml"
        config.write_text(CONFIG.read_text(encoding="utf-8").replace(campo, novo), encoding="utf-8")
        s = Servico({"marketing": [[vaga(1)], [vaga(2)]]})
        assert roda(s, "--config", str(config)) == 1 and s.pedidos == pedidos and "teto de pedidos ou de bytes" in capsys.readouterr().out


@pytest.mark.skipif(sys.version_info < (3, 14), reason="o robots.txt com curinga só é entendido do Python 3.14 em diante, o do workflow")
@pytest.mark.parametrize("regra", [b"/ats/*", b"/*/candidate"])
def test_robots_com_curinga(regra):
    s = Servico({}, robots=(200, b"User-agent: *\nDisallow: " + regra))
    assert roda(s) == 1 and s.pedidos == 0


@pytest.mark.parametrize("robots", [b"\xef\xbb\xbfUser-agent: *\nDisallow: /", b"User agent: *\nDisallow: /", b"User-agent: *\n\x00Disallow: /"])
def test_robots_que_o_leitor_padrao_leria_como_permissao(robots):
    s = Servico({}, robots=(200, robots))
    assert roda(s) == 1 and s.pedidos == 0


def test_workflow_da_simulacao_nao_publica_o_lote_nem_grava():
    texto = (CONFIG.parents[1] / ".github/workflows/s16-simulacao.yml").read_text(encoding="utf-8")
    comandos = "\n".join(x for x in texto.splitlines() if not x.lstrip().startswith("#"))
    assert 'python-version: "3.14"' in comandos  # o que entende curinga no robots.txt
    assert "motim_crawler.s16 simular" in comandos and not any(x in comandos for x in ("--saida", "upload-artifact", "s16 gravar", "s16 comparar", "secrets.", "MOTIM_S16"))


@pytest.fixture
def servidor(monkeypatch):
    """Um servidor em 127.0.0.1 que responde os bytes dados e guarda os pedidos. O urllib de verdade volta, mas só chega a ele."""
    conecta = REDE[1][2]

    def so_local(sock, endereco):
        assert endereco[0] == "127.0.0.1", "teste tentou sair desta máquina"
        return conecta(sock, endereco)
    for alvo, nome, original in REDE:
        monkeypatch.setattr(alvo, nome, so_local if nome == "connect" else original)
    abertos = []

    def sobe(resposta):
        escuta, pedidos = socket.create_server(("127.0.0.1", 0)), []
        abertos.append(escuta)

        def atende():
            while True:
                try:
                    conexao, _ = escuta.accept()
                except OSError:
                    return
                with conexao, conexao.makefile("rb") as entrada:
                    cabeca = [*iter(entrada.readline, b"\r\n")]
                    corpo = next((int(x.split(b":")[1]) for x in cabeca if x.lower().startswith(b"content-length")), 0)
                    pedidos.append((cabeca[0].decode().strip(), entrada.read(corpo)))
                    try:
                        conexao.sendall(resposta)
                    except OSError:
                        pass  # o robô desligou antes de ler tudo
        threading.Thread(target=atende, daemon=True).start()
        return f"http://127.0.0.1:{escuta.getsockname()[1]}/busca", pedidos
    yield sobe
    for escuta in abertos:
        escuta.close()


def pedido(url, teto=1000):
    return Requisicao(url, {"User-Agent": "MotimNews/teste"}, 5.0, teto)


BOA = b"HTTP/1.1 200 OK\r\nMcp-Session-Id: sessao-1\r\n"
TORTAS = {
    "linha de status": b"SENTINELA Nome Inventado\r\n\r\n", "status sem numero": b"HTTP/1.1 abc SENTINELA\r\n\r\n", "status 999": b"HTTP/1.1 999 SENTINELA\r\nContent-Length: 0\r\n\r\n",
    "bloco com tamanho torto": BOA + b"Transfer-Encoding: chunked\r\n\r\nSENTINELA\r\n", "bloco cortado": BOA + b"Transfer-Encoding: chunked\r\n\r\n50\r\nSENTINELA",
    "corpo cortado": BOA + b"Content-Length: 5000\r\n\r\nSENTINELA", "cabecalho gigante": BOA + b"X: " + b"SENTINELA" * 8000 + b"\r\n\r\n",
    "cabecalhos demais": BOA + b"X-SENTINELA: 1\r\n" * 150 + b"\r\n", "nada": b"", "redirecionada": b"HTTP/1.1 302 SENTINELA\r\nLocation: https://SENTINELA.test/\r\nContent-Length: 0\r\n\r\n",
    "destino torto": b"HTTP/1.1 302 Found\r\nLocation: http://[SENTINELA]/\r\nContent-Length: 0\r\n\r\n", "bloco negativo": BOA + b"Transfer-Encoding: chunked\r\n\r\n-5\r\nSENTINELA\r\n",
    "sessao com quebra de linha": b"HTTP/1.1 200 OK\r\nMcp-Session-Id: a\r\n SENTINELA\r\nContent-Length: 20\r\n\r\ndata: {\"result\": {}}",
    "texto fora de utf-8": BOA + b"Content-Length: 11\r\n\r\n\xff\xfeSENTINELA"}


@pytest.mark.parametrize("torta", TORTAS)
def test_resposta_malformada_nao_chega_ao_log(torta, servidor, capsys):
    """Com o urllib de verdade, na busca e no robots.txt: vira falha com relatório, sem texto da resposta e sem outro pedido."""
    url, pedidos = servidor(TORTAS[torta])
    s = Servico({})
    s.post = lambda r, corpo: post_urllib(Requisicao(url, r.cabecalhos, 5.0, r.max_bytes), corpo)
    assert roda(s) == 1 and 1 <= len(pedidos) <= 2
    s.get = lambda r: transporte_urllib(Requisicao(url, r.cabecalhos, 5.0, r.max_bytes))
    antes = len(pedidos)
    assert roda(s) == 1
    if torta not in ("texto fora de utf-8", "sessao com quebra de linha", "corpo cortado"):  # estas passam por um robots.txt sem regra
        assert len(pedidos) == antes + 1 and pedidos[-1][0].startswith("GET ")
    saida = capsys.readouterr()
    assert saida.out.count("Leitura da Sólides: falhou") == 2 and saida.err == "" and "SENTINELA" not in saida.out


def test_post_de_verdade(servidor):
    url, pedidos = servidor(BOA + b"Content-Length: 9\r\n\r\nSENTINELA")
    r = post_urllib(pedido(url), b"corpo")
    assert (r.status, r.corpo, r.truncada, r.cabecalhos["Mcp-Session-Id"]) == (200, b"SENTINELA", False, "sessao-1") and pedidos == [("POST /busca HTTP/1.1", b"corpo")]
    r = post_urllib(pedido(url, teto=8), b"")
    assert (r.corpo, r.truncada) == (b"SENTINEL", True)
    outro, visitas = servidor(BOA + b"Content-Length: 0\r\n\r\n")
    desvia, _ = servidor(b"HTTP/1.1 302 Found\r\nLocation: " + outro.encode() + b"\r\nContent-Length: 0\r\n\r\n")
    assert post_urllib(pedido(desvia), b"").status == 302 and visitas == []  # não segue
    with socket.create_server(("127.0.0.1", 0)) as livre:
        fechada = f"http://127.0.0.1:{livre.getsockname()[1]}/SENTINELA"
    with pytest.raises(FalhaRede) as erro:
        post_urllib(pedido(fechada), b"")
    assert str(erro.value) == "URLError"
