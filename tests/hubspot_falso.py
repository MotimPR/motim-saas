"""HubSpot falso para os testes: transporte em memória com o formato da API de CRM v3.

As respostas seguem o formato real (results, paging.next.after, id como texto,
properties, associations), mas todos os dados são sintéticos.
"""

from __future__ import annotations

import json
import re
from collections.abc import Callable
from dataclasses import dataclass, field
from urllib.parse import parse_qsl, urlsplit

from motim_crawler.hubspot.cliente import Requisicao, RespostaHttp

TOKEN_FALSO = "pat-na1-token-sintetico-de-teste-0000"


def resposta(status: int, dados=None, cabecalhos=None) -> RespostaHttp:
    corpo = b"" if dados is None else json.dumps(dados).encode("utf-8")
    return RespostaHttp(status, cabecalhos or {"Content-Type": "application/json"}, corpo)


def erro_hubspot(status: int, categoria: str = "VALIDATION_ERROR", mensagem: str = "erro sintético",
                 cabecalhos=None) -> RespostaHttp:
    return resposta(status, {"status": "error", "message": mensagem, "category": categoria,
                             "correlationId": "00000000-0000-0000-0000-000000000000"}, cabecalhos)


class FilaDeRespostas:
    """Transporte que devolve respostas na ordem e grava as requisições."""

    def __init__(self, *respostas) -> None:
        self.respostas = list(respostas)
        self.requisicoes: list[Requisicao] = []

    def __call__(self, req: Requisicao) -> RespostaHttp:
        self.requisicoes.append(req)
        if not self.respostas:
            raise AssertionError(f"chamada não programada: {req.metodo} {req.url}")
        proxima = self.respostas.pop(0)
        if isinstance(proxima, BaseException):
            raise proxima
        return proxima


@dataclass
class HubSpotFalso:
    """Uma conta de HubSpot em memória."""

    empresas: list[dict] = field(default_factory=list)
    negocios: list[dict] = field(default_factory=list)
    contatos: list[dict] = field(default_factory=list)
    # Propriedades existentes no esquema, por objeto.
    esquema: dict[str, set[str]] = field(default_factory=lambda: {
        "contacts": {"firstname", "lastname", "company", "jobtitle", "hs_linkedin_url", "linkedin_profile_link",
                     "heyreachliurl", "lemlistlinkedinurl"},
        "companies": {"name", "lifecyclestage", "hs_current_customer", "hs_v2_date_exited_customer"},
    })
    tamanho_pagina: int = 2
    requisicoes: list[Requisicao] = field(default_factory=list)
    # Gancho que roda antes de cada requisição: pode levantar ou devolver uma resposta.
    antes: Callable[[Requisicao], RespostaHttp | None] | None = None
    _proximo_id: int = 9000

    def __call__(self, req: Requisicao) -> RespostaHttp:
        self.requisicoes.append(req)
        assert req.timeout > 0, "toda chamada leva timeout"
        assert req.cabecalhos.get("Authorization") == f"Bearer {TOKEN_FALSO}"
        if self.antes is not None:
            desvio = self.antes(req)
            if desvio is not None:
                return desvio
        partes = urlsplit(req.url)
        assert partes.scheme == "https" and partes.hostname == "api.hubapi.com"
        caminho = partes.path
        consulta = parse_qsl(partes.query)
        corpo = json.loads(req.corpo.decode("utf-8")) if req.corpo else None

        if req.metodo == "GET" and caminho == "/crm/v3/objects/companies":
            return self._listar(self.empresas, consulta)
        if req.metodo == "GET" and caminho == "/crm/v3/objects/deals":
            return self._listar(self.negocios, consulta)
        m = re.fullmatch(r"/crm/v3/properties/(\w+)/(\w+)", caminho)
        if req.metodo == "GET" and m:
            if m.group(2) in self.esquema.get(m.group(1), set()):
                return resposta(200, {"name": m.group(2), "label": m.group(2), "type": "string"})
            return erro_hubspot(404, "OBJECT_NOT_FOUND")
        m = re.fullmatch(r"/crm/v3/objects/(contacts|deals)/search", caminho)
        if req.metodo == "POST" and m:
            return self._buscar(self.contatos if m.group(1) == "contacts" else self.negocios, corpo)
        if req.metodo == "POST" and caminho == "/crm/v3/objects/contacts":
            return self._criar(self.contatos, corpo)
        if req.metodo == "POST" and caminho == "/crm/v3/objects/deals":
            return self._criar(self.negocios, corpo)
        m = re.fullmatch(r"/crm/v3/objects/contacts/(\d+)/associations/deals", caminho)
        if req.metodo == "GET" and m:
            ids = [n["id"] for n in self.negocios
                   if any(a["id"] == m.group(1) for a in n.get("associations", {}).get("contacts", {}).get("results", []))]
            return resposta(200, {"results": [{"id": i, "type": "contact_to_deal"} for i in ids]})
        m = re.fullmatch(r"/crm/v3/objects/deals/(\d+)", caminho)
        if req.metodo == "GET" and m:
            for n in self.negocios:
                if n["id"] == m.group(1):
                    return resposta(200, {"id": n["id"], "properties": n["properties"], "archived": False})
            return erro_hubspot(404, "OBJECT_NOT_FOUND")
        raise AssertionError(f"rota não simulada: {req.metodo} {caminho}")

    # Rotas

    def _listar(self, objetos: list[dict], consulta: list[tuple[str, str]]) -> RespostaHttp:
        inicio = int(dict(consulta).get("after", "0"))
        pedidas = {v for k, v in consulta if k == "properties"}
        associacoes = {v for k, v in consulta if k == "associations"}
        fatia = objetos[inicio:inicio + self.tamanho_pagina]
        resultados = []
        for objeto in fatia:
            item = {"id": objeto["id"], "archived": False,
                    "properties": {k: v for k, v in objeto["properties"].items() if k in pedidas},
                    "createdAt": "2026-01-01T00:00:00.000Z", "updatedAt": "2026-01-02T00:00:00.000Z"}
            assoc = {k: v for k, v in objeto.get("associations", {}).items() if k in associacoes}
            if assoc:
                item["associations"] = assoc
            resultados.append(item)
        dados: dict = {"results": resultados}
        if inicio + self.tamanho_pagina < len(objetos):
            proximo = str(inicio + self.tamanho_pagina)
            dados["paging"] = {"next": {"after": proximo, "link": f"https://api.hubapi.com/...?after={proximo}"}}
        return resposta(200, dados)

    def _buscar(self, objetos: list[dict], corpo: dict) -> RespostaHttp:
        def casa(objeto: dict, filtro: dict) -> bool:
            valor = (objeto["properties"].get(filtro["propertyName"]) or "").lower()
            alvo = filtro["value"].lower()
            if filtro["operator"] == "EQ":
                return valor == alvo
            if filtro["operator"] == "CONTAINS_TOKEN":
                return alvo.strip("*") in valor
            raise AssertionError(f"operador não simulado: {filtro['operator']}")

        achados = [o for o in objetos
                   if any(all(casa(o, f) for f in g["filters"]) for g in corpo["filterGroups"])]
        limite = corpo.get("limit", 10)
        resultados = [{"id": o["id"], "properties": {k: o["properties"].get(k) for k in corpo["properties"]},
                       "archived": False} for o in achados[:limite]]
        return resposta(200, {"total": len(achados), "results": resultados})

    def _criar(self, objetos: list[dict], corpo: dict) -> RespostaHttp:
        # Como o HubSpot: o e-mail do contato é único na conta.
        email = (corpo["properties"].get("email") or "").lower()
        if email and objetos is self.contatos and any(
                (c["properties"].get("email") or "").lower() == email for c in self.contatos):
            return erro_hubspot(409, "CONFLICT", "Contact already exists")
        self._proximo_id += 1
        novo = {"id": str(self._proximo_id), "properties": dict(corpo["properties"])}
        for assoc in corpo.get("associations", []):
            tipo = assoc["types"][0]["associationTypeId"]
            destino = {3: "contacts"}[tipo]
            novo.setdefault("associations", {}).setdefault(destino, {"results": []})["results"].append(
                {"id": assoc["to"]["id"], "type": "deal_to_contact"})
        objetos.append(novo)
        return resposta(201, {"id": novo["id"], "properties": novo["properties"], "archived": False})

    # Ajuda para os testes

    def chamadas(self, metodo: str, caminho: str) -> list[Requisicao]:
        return [r for r in self.requisicoes if r.metodo == metodo and urlsplit(r.url).path == caminho]


def empresa(i: int, nome: str, **propriedades) -> dict:
    return {"id": str(i), "properties": {"name": nome, **propriedades}}


def negocio(i: int, estagio: str, *, empresas=(), contatos=(), pipeline: str = "930504363") -> dict:
    associacoes = {}
    if empresas:
        associacoes["companies"] = {"results": [{"id": str(e), "type": "deal_to_company"} for e in empresas]}
    if contatos:
        associacoes["contacts"] = {"results": [{"id": str(c), "type": "deal_to_contact"} for c in contatos]}
    return {"id": str(i), "properties": {"dealstage": estagio, "pipeline": pipeline}, "associations": associacoes}


__all__ = ["FilaDeRespostas", "HubSpotFalso", "TOKEN_FALSO", "empresa", "erro_hubspot", "negocio",
           "resposta"]
