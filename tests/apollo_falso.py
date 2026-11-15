"""Busca de empresas do Apollo falsa: só a busca, sem crédito e sem rede."""

from __future__ import annotations

from motim_crawler.apollo import EmpresaApollo


class ApolloFalso:
    def __init__(self, empresas: list[EmpresaApollo] | None = None, erro: Exception | None = None) -> None:
        self.empresas = list(empresas or [])
        self.erro = erro
        self.buscas: list[str] = []

    def buscar_empresas(self, nome: str) -> list[EmpresaApollo]:
        self.buscas.append(nome)
        if self.erro is not None:
            raise self.erro
        return list(self.empresas)
