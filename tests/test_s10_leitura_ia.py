"""Leitura por IA do S10: interpretação da resposta, aplicação na leitura da regra e desfechos. Nunca chama a API."""

from __future__ import annotations

import json
from datetime import date

from motim_crawler.ia import DesfechoTransporte, RespostaCliente
from motim_crawler.s10 import leitura_ia as li
from motim_crawler.s10.dedup import Lida
from motim_crawler.s10.feeds import Materia
from motim_crawler.s10.regra import ler_materia


def lida(titulo, descoberta="brave", trecho="", url=None):
    m = Materia("portal_gazeta", descoberta, url or f"https://gazeta.example/{abs(hash(titulo))}", titulo, "Gazeta", trecho,
                date(2026, 11, 20), "metadado_pagina", "termo")
    return Lida(m, ler_materia(titulo, trecho), False)


class ClienteFalso:
    modelo = "modelo-teste"

    def __init__(self, respostas):
        self.respostas = list(respostas)
        self.pedidos = []

    def classificar(self, pedido):
        self.pedidos.append(pedido)
        r = self.respostas.pop(0)
        if callable(r):
            return r(pedido)
        return r


def jsonl(*linhas):
    return "\n".join(json.dumps(x, ensure_ascii=False) for x in linhas)


def ok(texto, e=100, s=20):
    return RespostaCliente(DesfechoTransporte.RECEBIDA, texto, e, s)


def ecoa(fn):
    """Responde a cada registro do pedido com fn(registro)."""
    def responder(pedido):
        regs = [json.loads(x) for x in pedido.trecho.splitlines()]
        return ok(jsonl(*[{"id": r["id"], **fn(r)} for r in regs]))
    return responder


def test_futebol_lido_como_operacao_pela_regra_vira_fora_do_tema():
    l = lida("Grêmio na 36ª rodada da Série A")
    assert l.leitura.leitura == "operacao"
    novas, s = li.revisar([l], ClienteFalso([ecoa(lambda r: {"operacao": "nao", "empresa": "", "tipo": "", "tipo_origem": ""})]),
                          tamanho_lote=25, teto_chamadas=5)
    assert novas[0].leitura.leitura == "fora_do_tema" and novas[0].leitura.empresa is None
    assert novas[0].leitura.motivo == li.MOTIVO and s.mudou_leitura == 1 and s.lidas == 1


def test_ia_corrige_a_empresa_e_o_tipo_dito_e_mantem_o_valor_da_regra():
    l = lida("Fintech Alfa capta R$ 40 milhões em série A liderada pela Beta Capital")
    novas, _ = li.revisar([l], ClienteFalso([ecoa(lambda r: {"operacao": "sim", "empresa": "Fintech Alfa", "tipo": "serie_a",
                                                              "tipo_origem": "dito"})]), tamanho_lote=25, teto_chamadas=5)
    n = novas[0].leitura
    assert (n.leitura, n.empresa, n.subtipo, n.origem, n.familia) == ("operacao", "Fintech Alfa", "serie_a", "dito", "investimento")
    assert n.valor_brl == l.leitura.valor_brl


def test_tipo_inferido_pela_ia_nao_vira_subtipo():
    l = lida("Alfa recebe aporte de fundo")
    novas, _ = li.revisar([l], ClienteFalso([ecoa(lambda r: {"operacao": "sim", "empresa": "Alfa", "tipo": "semente",
                                                              "tipo_origem": "inferido"})]), tamanho_lote=25, teto_chamadas=5)
    assert novas[0].leitura.subtipo == l.leitura.subtipo


def test_nome_de_pessoa_nao_vira_empresa():
    l = lida("Maria Silva recebe aporte")
    novas, _ = li.revisar([l], ClienteFalso([ecoa(lambda r: {"operacao": "sim", "empresa": "Maria Silva", "tipo": "",
                                                              "tipo_origem": ""})]), tamanho_lote=25, teto_chamadas=5)
    assert novas[0].leitura.empresa is None


def test_so_a_brave_vai_para_a_ia_e_o_pedido_nao_leva_a_consulta():
    rss, brave = lida("Alfa capta R$ 10 milhões", descoberta="rss"), lida("Beta capta R$ 20 milhões")
    cliente = ClienteFalso([ecoa(lambda r: {"operacao": "sim", "empresa": "Beta", "tipo": "", "tipo_origem": ""})])
    novas, s = li.revisar([rss, brave], cliente, tamanho_lote=25, teto_chamadas=5)
    assert s.alvo == 1 and novas[0] is rss
    [registro] = [json.loads(x) for x in cliente.pedidos[0].trecho.splitlines()]
    assert set(registro) == {"id", "veiculo", "endereco", "titulo", "trecho"} and registro["id"] == 1


def test_resposta_invalida_ou_faltando_fica_com_a_regra():
    ls = [lida(f"Empresa {i} capta R$ {i} milhões") for i in range(4)]
    texto = "\n".join(["lixo", json.dumps({"id": 0, "operacao": "talvez"}), json.dumps({"id": 1, "operacao": "sim", "tipo": "xx"}),
                       json.dumps({"id": 99, "operacao": "sim"}), json.dumps({"id": 2, "operacao": "boato", "empresa": "", "tipo": ""})])
    novas, s = li.revisar(ls, ClienteFalso([ok(texto)]), tamanho_lote=25, teto_chamadas=5)
    assert s.lidas == 1 and s.invalidas == 3 and novas[2].leitura.leitura == "boato"
    assert [n.leitura for n in (novas[0], novas[1], novas[3])] == [l.leitura for l in (ls[0], ls[1], ls[3])]


def test_lotes_teto_e_tokens():
    ls = [lida(f"Empresa {i} capta R$ {i} milhões") for i in range(7)]
    eco = ecoa(lambda r: {"operacao": "sim", "empresa": "", "tipo": "", "tipo_origem": ""})
    _, s = li.revisar(ls, ClienteFalso([eco, eco]), tamanho_lote=3, teto_chamadas=2)
    assert s.chamadas == 2 and s.lidas == 6 and s.pendentes == 1 and "teto" in s.falhas[0]
    assert s.tokens_entrada == 200 and s.tokens_saida == 40


def test_erro_de_conta_para_a_ia_e_transitorio_so_o_lote():
    ls = [lida(f"Empresa {i} capta R$ {i} milhões") for i in range(6)]
    c = ClienteFalso([RespostaCliente(DesfechoTransporte.TRANSITORIO), RespostaCliente(DesfechoTransporte.ERRO_CONTA)])
    _, s = li.revisar(ls, c, tamanho_lote=2, teto_chamadas=10)
    assert s.chamadas == 2 and s.invalidas == 2 and s.pendentes == 4 and "conta" in s.falhas[-1]


def test_sem_cliente_nada_muda():
    ls = [lida("Alfa capta R$ 10 milhões")]
    novas, s = li.revisar(ls, None, tamanho_lote=25, teto_chamadas=5, sem_chave=True)
    assert novas == ls and s.sem_chave and s.pendentes == 1


def test_interpretar_aceita_cerca_de_codigo_e_virgulas():
    texto = "```jsonl\n" + json.dumps({"id": 1, "operacao": "sim", "empresa": "Alfa", "tipo": "ma_aquisicao",
                                       "tipo_origem": "dito"}) + ",\n```"
    assert li.interpretar(texto, {1})[1]["tipo"] == "ma_aquisicao"


def test_config_padrao_liga_a_ia_com_teto():
    from motim_crawler.s10.config import carregar_config
    c = carregar_config()
    assert c.ia_ligada and 1 <= c.ia_tamanho_lote <= 50 and c.ia_teto_chamadas > 0


def test_relatorio_mostra_a_ia_sem_chave():
    from motim_crawler.s10.simulacao import Resultado, relatorio
    r = Resultado(date(2026, 11, 26), 30, ia=li.SituacaoIA(alvo=3, sem_chave=True, pendentes=3))
    assert "Não rodou: sem a chave da API (3 matérias" in relatorio(r)
