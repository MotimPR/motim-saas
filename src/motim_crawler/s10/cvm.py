"""Documentos periódicos e eventuais da CVM (IPE), dos dados abertos.

Lê o CSV anual de documentos entregues pelas companhias abertas e separa os
fatos relevantes e comunicados cujo assunto fala de aquisição, fusão, oferta
ou emissão. O registro oficial dá a empresa e o CNPJ sem depender de título de
matéria, e a data de entrega é a data da evidência.

A CONFERIR: o nome do arquivo, o separador, a codificação e as colunas vêm da
configuração e ainda não foram conferidos num arquivo real. Coluna que falta
é erro de layout, com o nome da coluna, nunca arquivo vazio.
"""

from __future__ import annotations

import csv
import io
import zipfile
from dataclasses import dataclass
from datetime import date

from motim_crawler.s10.feeds import Materia
from motim_crawler.s10.texto import plano


class CvmLayout(ValueError):
    """O arquivo da CVM não tem o formato esperado."""


@dataclass(frozen=True)
class LayoutIpe:
    arquivo: str
    codificacao: str
    separador: str
    coluna_empresa: str
    coluna_cnpj: str
    coluna_categoria: str
    coluna_assunto: str
    coluna_data: str
    coluna_link: str
    categorias: tuple[str, ...]
    termos_assunto: tuple[str, ...]

    @property
    def colunas(self) -> tuple[str, ...]:
        return (self.coluna_empresa, self.coluna_cnpj, self.coluna_categoria, self.coluna_assunto,
                self.coluna_data, self.coluna_link)


def _csv_do_zip(corpo: bytes, arquivo: str) -> bytes:
    try:
        with zipfile.ZipFile(io.BytesIO(corpo)) as pacote:
            if arquivo not in pacote.namelist():
                raise CvmLayout(f"o zip não tem o arquivo {arquivo}")
            return pacote.read(arquivo)
    except zipfile.BadZipFile:
        raise CvmLayout("o corpo não é um zip") from None


def ler_ipe(corpo: bytes, layout: LayoutIpe, *, ano: int, desde: date | None = None) -> list[Materia]:
    """Fatos relevantes e comunicados de operação, do zip anual do IPE."""
    bruto = _csv_do_zip(corpo, layout.arquivo.format(ano=ano))
    try:
        texto = bruto.decode(layout.codificacao)
    except UnicodeDecodeError:
        raise CvmLayout(f"o arquivo não está em {layout.codificacao}") from None
    leitor = csv.DictReader(io.StringIO(texto), delimiter=layout.separador)
    faltam = [c for c in layout.colunas if c not in (leitor.fieldnames or [])]
    if faltam:
        raise CvmLayout(f"faltam as colunas: {', '.join(faltam)}")
    categorias = {plano(c) for c in layout.categorias}
    termos = tuple(plano(t) for t in layout.termos_assunto)
    materias: list[Materia] = []
    for linha in leitor:
        if plano(linha[layout.coluna_categoria]) not in categorias:
            continue
        assunto = (linha[layout.coluna_assunto] or "").strip()
        if not any(termo in plano(assunto) for termo in termos):
            continue
        try:
            entregue = date.fromisoformat((linha[layout.coluna_data] or "")[:10])
        except ValueError:
            continue
        if desde and entregue < desde:
            continue
        link = (linha[layout.coluna_link] or "").strip()
        empresa = (linha[layout.coluna_empresa] or "").strip()
        if not link or not empresa:
            continue
        materias.append(Materia("cvm", "cvm", link, f"{empresa}: {assunto}"[:300], "CVM", assunto[:400], entregue,
                                "registro_oficial", None, empresa, (linha[layout.coluna_cnpj] or "").strip() or None))
    return materias
