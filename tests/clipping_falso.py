"""Servidores falsos do clipping (MOT-430): o PostgREST do esquema clipping e os sites dos links. Sem rede, sem nome real.

``PostgrestFalso`` guarda as tabelas em memória e responde ao que ``clipping.api.ClienteApi`` pede: POST com
``on_conflict`` e ``resolution`` (ignore ou merge), GET com ``select``, filtros ``eq.`` e ``is.null``, ``order=id``,
``limit`` e ``offset``, e PATCH de ``veiculos`` com os filtros ``id=in.(...)`` e ``tier_padrao=is.null``. Confere a
chave e o esquema em todo pedido.

``SitesFalsos`` responde como o transporte de páginas (``paginas.transporte``): uma resposta por URL, ou uma exceção, e
registra cada pedido com os cabeçalhos.
"""

from __future__ import annotations

import json
import re
from urllib.parse import parse_qsl, urlsplit

from motim_crawler.http import RespostaHttp
from motim_crawler.paginas.transporte import FalhaRede, Requisicao as RequisicaoPagina, RespostaPagina

URL = "https://abcdefghijklmnopqrst.supabase.co"
CHAVE = "sb_secret_sintetica0teste1so2para3teste"
AMBIENTE = {"SUPABASE_URL": URL, "SUPABASE_SECRET_KEY": CHAVE}
UNICAS = {"clientes": ("marca",), "veiculos": ("nome",), "materias": ("marca", "url_canonica"),
          "checagens": ("materia_id", "checada_em")}
# Além da chave do on_conflict, o banco tem o índice único veiculos_nome_unico_sem_caixa, em lower(nome) (MOT-490): o
# mesmo nome em outra caixa não cai no on_conflict=nome, dá 23505 (409 no PostgREST) e nada do pedido é gravado.
SEM_CAIXA = {"veiculos": "nome"}
# Checks do banco que o falso confere, para o teste morder onde a produção recusa: o materias_url_original
# (saas_clipping_1), que diferencia a caixa do esquema, dá 23514 (400); o clientes_nome_unico (saas_clipping_2) dá
# 23505 (409). Em qualquer um, nada do pedido é gravado.
# O veiculos_subtipo_tier2 (saas_clipping_4) dá 23514: tier 2 pede subtipo, os outros não o aceitam.
SUBTIPOS = ("especializado", "regional_premium")
URL_ORIGINAL = re.compile(r"^https?://[^\s/?#]+")


class PostgrestFalso:
    def __init__(self) -> None:
        self.tabelas: dict[str, list[dict]] = {nome: [] for nome in UNICAS}
        self.pedidos: list[tuple[str, str, int]] = []  # (método, tabela, linhas no corpo)
        self.falhas: list[RespostaHttp] = []  # respostas de erro, servidas antes das normais
        self.ignorar_gravacao: set[str] = set()  # tabelas em que o POST responde 201 e não grava nada
        self._id = 0

    def posts(self, tabela: str) -> int:
        return sum(1 for metodo, t, _ in self.pedidos if metodo == "POST" and t == tabela)

    def __call__(self, req) -> RespostaHttp:
        partes = urlsplit(req.url)
        assert f"{partes.scheme}://{partes.netloc}" == URL, "pedido fora do projeto"
        assert req.cabecalhos.get("apikey") == CHAVE
        assert "authorization" not in {k.lower() for k in req.cabecalhos}
        tabela = partes.path.removeprefix("/rest/v1/")
        assert tabela in UNICAS, tabela
        consulta = parse_qsl(partes.query, keep_blank_values=True)
        corpo = json.loads(req.corpo.decode("utf-8")) if req.corpo else None
        self.pedidos.append((req.metodo, tabela, len(corpo) if isinstance(corpo, list) else 0))
        if self.falhas:
            return self.falhas.pop(0)
        if req.metodo == "POST":
            assert req.cabecalhos.get("content-profile") == "clipping"
            return self._post(tabela, dict(consulta), corpo, req.cabecalhos.get("prefer", ""))
        if req.metodo == "PATCH":
            assert req.cabecalhos.get("content-profile") == "clipping"
            return self._patch(tabela, dict(consulta), corpo)
        assert req.metodo == "GET" and req.cabecalhos.get("accept-profile") == "clipping"
        return self._get(tabela, consulta)

    def _post(self, tabela: str, consulta: dict, corpo: list[dict], prefer: str) -> RespostaHttp:
        unica = tuple(consulta["on_conflict"].split(","))
        assert unica == UNICAS[tabela], (tabela, unica)
        assert len({tuple(sorted(linha)) for linha in corpo}) == 1, "linhas com chaves diferentes num POST"
        if tabela in self.ignorar_gravacao:
            return RespostaHttp(201, {}, b"")
        if tabela == "materias":
            ruim = next((l for l in corpo if "url_original" in l and not (
                isinstance(l["url_original"], str) and URL_ORIGINAL.match(l["url_original"])
                and len(l["url_original"]) <= 2000)), None)
            if ruim is not None:
                erro = {"code": "23514", "message": "new row for relation \"materias\" violates check constraint "
                                                    "\"materias_url_original\""}
                return RespostaHttp(400, {}, json.dumps(erro).encode("utf-8"))
        if tabela == "clientes":
            nomes = {e.get("nome") for e in self.tabelas[tabela] if e.get("marca") not in {l["marca"] for l in corpo}}
            if any(l.get("nome") in nomes for l in corpo):
                erro = {"code": "23505", "message": "duplicate key value violates unique constraint "
                                                    "\"clientes_nome_unico\""}
                return RespostaHttp(409, {}, json.dumps(erro).encode("utf-8"))
        if tabela in SEM_CAIXA:
            coluna = SEM_CAIXA[tabela]
            vistos = {e[coluna]: e[coluna].lower() for e in self.tabelas[tabela]}
            for linha in corpo:
                if any(chave == linha[coluna].lower() and nome != linha[coluna] for nome, chave in vistos.items()):
                    erro = {"code": "23505", "message": "duplicate key value violates unique constraint "
                                                        "\"veiculos_nome_unico_sem_caixa\""}
                    return RespostaHttp(409, {}, json.dumps(erro).encode("utf-8"))
                vistos[linha[coluna]] = linha[coluna].lower()
        if tabela == "veiculos" and any((l.get("tier_padrao") == 2) != (l.get("subtipo_tier2") in SUBTIPOS)
                                        or (l.get("tier_padrao") != 2 and l.get("subtipo_tier2") is not None)
                                        for l in corpo):
            erro = {"code": "23514", "message": "new row for relation \"veiculos\" violates check constraint "
                                                "\"veiculos_subtipo_tier2\""}
            return RespostaHttp(400, {}, json.dumps(erro).encode("utf-8"))
        for linha in corpo:
            chave = tuple(linha[c] for c in unica)
            existente = next((e for e in self.tabelas[tabela] if tuple(e.get(c) for c in unica) == chave), None)
            if existente is None:
                self._id += 1
                self.tabelas[tabela].append({"id": self._id, **linha})
            elif "merge-duplicates" in prefer:
                existente.update(linha)
        return RespostaHttp(201, {}, b"")

    def _patch(self, tabela: str, consulta: dict, corpo: dict) -> RespostaHttp:
        # Só o PATCH da carga da matriz. Sem o is.null, trocaria tier definido por uma pessoa.
        assert tabela == "veiculos" and set(consulta) == {"id", "tier_padrao"} and consulta["tier_padrao"] == "is.null"
        ids = {int(i) for i in consulta["id"].removeprefix("in.(").removesuffix(")").split(",")}
        if tabela not in self.ignorar_gravacao:
            for linha in self.tabelas[tabela]:
                if linha["id"] in ids and linha.get("tier_padrao") is None:
                    linha.update(corpo)
        return RespostaHttp(204, {}, b"")

    def _get(self, tabela: str, consulta: list[tuple[str, str]]) -> RespostaHttp:
        colunas, limite, deslocamento, filtros = None, 10_000, 0, []
        for chave, valor in consulta:
            if chave == "select":
                colunas = valor.split(",")
            elif chave == "order":
                assert valor == ("marca" if tabela == "clientes" else "id"), (tabela, valor)
            elif chave == "limit":
                limite = int(valor)
            elif chave == "offset":
                deslocamento = int(valor)
            else:
                filtros.append((chave, valor))
        linhas = sorted(self.tabelas[tabela], key=lambda l: l["marca"] if tabela == "clientes" else l["id"])
        for coluna, filtro in filtros:
            if filtro == "is.null":
                linhas = [l for l in linhas if l.get(coluna) is None]
            else:
                assert filtro.startswith("eq."), filtro
                linhas = [l for l in linhas if str(l.get(coluna)) == filtro[3:]]
        pagina = [{c: l.get(c) for c in colunas} for l in linhas[deslocamento:deslocamento + limite]]
        return RespostaHttp(200, {}, json.dumps(pagina).encode("utf-8"))


HTML = {"Content-Type": "text/html; charset=utf-8"}
LIBERA_TUDO = b"User-agent: *\nAllow: /\n"


def pagina(url: str, titulo: str = "Uma matéria de teste", status: int = 200, cabecalhos: dict | None = None,
           corpo: bytes | None = None, truncada: bool = False) -> RespostaPagina:
    if corpo is None:
        corpo = f"<html><head><title>{titulo}</title></head><body>texto sintético</body></html>".encode("utf-8")
    return RespostaPagina(status, url, cabecalhos if cabecalhos is not None else HTML, corpo, truncada)


def redireciona(url: str, destino: str | None, status: int = 301) -> RespostaPagina:
    return RespostaPagina(status, url, {"Location": destino} if destino is not None else {}, b"")


def robots(url: str, corpo: bytes = LIBERA_TUDO, status: int = 200) -> RespostaPagina:
    return RespostaPagina(status, url, {"Content-Type": "text/plain"}, corpo)


class SitesFalsos:
    """Uma resposta (ou exceção) por URL. robots.txt ausente da tabela responde liberando tudo."""

    def __init__(self, respostas: dict[str, RespostaPagina | Exception] | None = None) -> None:
        self.respostas = dict(respostas or {})
        self.pedidos: list[RequisicaoPagina] = []

    def urls(self) -> list[str]:
        return [p.url for p in self.pedidos]

    def __call__(self, req: RequisicaoPagina) -> RespostaPagina:
        self.pedidos.append(req)
        resposta = self.respostas.get(req.url)
        if resposta is None and req.url.endswith("/robots.txt"):
            return robots(req.url)
        if resposta is None:
            raise AssertionError(f"pedido inesperado: {req.url}")
        if isinstance(resposta, Exception):
            raise resposta
        return resposta


__all__ = ["AMBIENTE", "CHAVE", "FalhaRede", "PostgrestFalso", "SitesFalsos", "URL", "pagina", "redireciona", "robots"]
