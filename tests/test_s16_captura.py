"""S16: regra de palavras, leitura da Sólides e lote. Sem rede; empresas e vagas inventadas."""

import json
from datetime import date, timedelta

import pytest

from motim_crawler.paginas.transporte import FalhaRede, RespostaPagina
from motim_crawler.s16.__main__ import CONFIG, main, vaga_do_lote
from motim_crawler.s16.regra import classifica, nivel

HOJE = date(2026, 12, 24)


@pytest.mark.parametrize(("titulo", "esperado"), [
    # 4.1, o que conta
    ("Analista de Marketing", "marketing"), ("Assistente MKT Jr", "marketing"), ("Branding Pleno", "marketing"), ("Brand Manager", "marketing"),
    ("Gerente de Marca", "marketing"), ("Analista de Publicidade", "marketing"), ("COORDENADOR DE COMUNICAÇÃO", "comunicacao"),
    ("Communications Lead", "comunicacao"), ("Estágio em Relações Públicas", "comunicacao"), ("Analista de RP", "comunicacao"),
    ("Public Relations Analyst", "comunicacao"), ("Assessoria de Imprensa", "comunicacao"), ("Analista de PR", "comunicacao"),
    ("PR Manager", "comunicacao"), ("Produtor de Conteúdo", "conteudo"), ("Content Designer", "conteudo"), ("Social Media", "conteudo"),
    ("Analista de Mídias Sociais", "conteudo"), ("Redes sociais", "conteudo"), ("Redatora Sênior", "conteudo"), ("Copywriter", "conteudo"),
    ("Jornalista", "conteudo"), ("Assistente Editorial", "conteudo"), ("Marketing e Trade Marketing", "marketing"),
    # 4.2, o que não conta
    ("Analista de Trade Marketing", "parece_mas_nao_e"), ("Promotor de Marca", "ponto_de_venda"), ("Conteudista médico", "aula"),
    ("Conteudista de farmácia", "aula"), ("Professor de Marketing", "aula"), ("Instrutora de Marketing", "aula"),
    ("Designer de Comunicação Visual", "parece_mas_nao_e"), ("Instalador de comunicação de dados", "parece_mas_nao_e"), ("Operador de Telemarketing", "sem_termo"), ("Técnico em Telecomunicações", "sem_termo"),
    ("Vendedor PR", "sem_termo"), ("Analista de Vendas - Curitiba/PR", "sem_termo"), ("Analista PR/SC", "sem_termo"), ("Enfermeira - RP 454", "sem_termo"),
    ("Banco de Talentos - Marketing", "banco_de_talentos"), ("Marketing (cadastro reserva)", "banco_de_talentos"), ("TESTE marketing", "vaga_de_teste"),
])
def test_regra_de_palavras(titulo, esperado):
    grupo, motivo = classifica(titulo)
    assert (grupo or motivo) == esperado and bool(grupo) != bool(motivo)


def test_nivel_pelo_primeiro_cargo():
    titulos = ["Head de Marketing", "Gerente de Marca", "Coordenadora", "Especialista", "Analista Sênior", "Redator", "Analista Jr", "Assistente da Diretoria", "Auxiliar", "Estágio"]
    assert [nivel(t) for t in titulos] == [9, 8, 7, 6, 5, 4, 3, 2, 1, 0]


def vaga(n=1, dias=1, **outros):
    return {"id": str(n), "titulo": "Analista de Marketing", "empresa": "Empresa Inventada", "local": "Curitiba/PR",
            "publicado_em": (HOJE - timedelta(days=dias)).isoformat(), "descricao": "fale com SENTINELA",
            "link_candidatura": f"https://Empresa-Inventada.vagas.solides.com.br/vaga/{n}?origem=x"} | outros


@pytest.mark.parametrize(("outros", "motivo"), [
    ({}, "no_lote"), ({"local": ""}, "no_lote"), ({"local": "Remoto/Remoto"}, "no_lote"), ({"publicado_em": ""}, "no_lote"), ({"dias": 90}, "no_lote"),
    ({"dias": 91}, "fora_do_prazo"), ({"dias": -1}, "fora_do_prazo"), ({"publicado_em": "ontem"}, "data_ilegivel"), ({"local": "Lisboa/PT"}, "fora_do_brasil"),
    ({"link_candidatura": "https://solides.jobs/vacancies/1"}, "sem_pagina_publica"), ({"link_candidatura": "https://www.linkedin.com/in/x"}, "sem_pagina_publica"),
    ({"titulo": "Marketing: rh@empresa.invalid"}, "com_contato"), ({"titulo": "Marketing 41 99999-0000"}, "com_contato"), ({"titulo": "Contador"}, "sem_termo"),
])
def test_o_que_entra_no_lote(outros, motivo):
    assert vaga_do_lote(vaga(**outros), hoje=HOJE, dias=90)[1] == motivo


class Servico:
    """A Sólides falsa. paginas: por termo, a lista de páginas; falha: o que responder a partir do pedido dado."""

    def __init__(self, paginas, robots=(404, b""), falha=None):
        self.paginas, self.robots, self.falha, self.pedidos, self.lidos = paginas, robots, falha, 0, []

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
        texto = json.dumps({"total_paginas": len(paginas), "total_vagas": 7, "vagas": paginas[a["page"] - 1] if paginas else []})
        return RespostaPagina(200, r.url, {}, b"event: message\ndata: " + json.dumps({"result": {"content": [{"text": texto}]}}).encode() + b"\n")


def roda(servico, *args):
    return main(["simular", *args], hoje=HOJE, get=servico.get, post=servico.post, dormir=lambda s: None)


def test_simulacao_le_ate_o_prazo_e_mostra_so_contagens(tmp_path, capsys):
    s = Servico({"marketing": [[vaga(1), vaga(2, 80)], [vaga(3, 89), vaga(4, 91)], [vaga(5, 200)]], "mkt": [[vaga(1), vaga(6, titulo="Contador")]]})
    assert roda(s, "--saida", str(tmp_path)) == 0
    assert s.lidos[:3] == [("marketing", 1), ("marketing", 2), ("mkt", 1)] and len(s.lidos) == 23
    tela, texto = "".join(capsys.readouterr()), (tmp_path / "lote.json").read_text(encoding="utf-8")
    assert "Vagas diferentes lidas: 5" in tela and "no_lote: 3" in tela and "fora_do_prazo: 1" in tela
    assert not any(x in tela for x in ("Inventada", "inventada", "Analista", "Curitiba", "SENTINELA")) and "SENTINELA" not in texto
    lote = json.loads(texto)
    assert lote["leituras"] == [{"fonte": "portal_solides", "situacao": "lida"}] and [v["numero"] for v in lote["vagas"]] == ["1", "2", "3"]
    assert lote["vagas"][0] == {"fonte": "portal_solides", "identificador": "empresa-inventada", "empresa": "Empresa Inventada", "numero": "1",
                                "titulo": "Analista de Marketing", "cidade": "Curitiba", "uf": "PR", "pais": "BR", "publicada_em": "2026-12-23",
                                "link": "https://empresa-inventada.vagas.solides.com.br/vaga/1", "grupo": "marketing", "nivel": 4}


def test_pagina_fora_de_ordem_nao_para_antes_do_fim():
    s = Servico({"marketing": [[vaga(1, 100), vaga(2), vaga(3, 200)], [vaga(4)]]})
    assert roda(s) == 0 and ("marketing", 2) in s.lidos


@pytest.mark.parametrize(("falha", "situacao"), [((3, 403), "recusou"), ((3, 429), "recusou"), ((1, 403), "recusou"), ((3, 500), "falhou"),
                                                 ((3, 302), "falhou"), ((3, 200, b"<html>SENTINELA"), "falhou"), ((3, FalhaRede("TimeoutError")), "falhou")])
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
    assert roda(s, "--config", str(tmp_path / "nao_existe.toml")) == 2
