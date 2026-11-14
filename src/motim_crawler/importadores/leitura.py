"""Leitura estrita de arquivo de conjunto inteiro, com a sujeira medida.

- O arquivo é decodificado no encoding declarado, sem ``errors="replace"``:
  erro de decodificação é erro da fonte, nunca troca silenciosa de encoding.
  Ler utf-8 como latin-1 não dá erro, só estraga; por isso a sujeira é medida
  depois, campo a campo: caractere de substituição (U+FFFD) e sinais de dupla
  codificação ("Ã£", "Ã§", "ï¿½"). Nada é consertado no chute.
- O CSV é lido com ``strict=True``: aspas sem fim (arquivo cortado no meio de
  um campo) é erro, e cada linha de dado tem de ter o número de colunas do
  cabeçalho. Linha de tamanho errado invalida a carga inteira.
"""

from __future__ import annotations

import csv
import hashlib
import io
import re
from collections.abc import Iterator
from dataclasses import dataclass
from pathlib import Path

from motim_crawler.adaptadores import ArquivoLido, CargaEncoding, CargaIndisponivel, CargaTruncada

# U+FFFD, ou um texto em utf-8 lido como latin-1: "Ã" ou "Â" seguidos de um
# caractere de U+0080 a U+00BF (o segundo byte de um caractere de dois bytes),
# ou o próprio U+FFFD codificado em utf-8 e lido como latin-1 ("ï¿½"). Em
# português escrito certo, "Ã" nunca vem antes desses caracteres ("SÃO" tem
# um "O" depois).
_SUJEIRA = re.compile("�|[ÂÃ][\u0080-¿]|ï¿½")


def sujo(texto: str | None) -> bool:
    """True se o texto tem caractere de substituição ou sinal de dupla codificação."""
    return bool(texto) and _SUJEIRA.search(texto) is not None


@dataclass(frozen=True)
class ArquivoBruto:
    caminho: Path
    dados: bytes

    def lido(self, linhas: int) -> ArquivoLido:
        return ArquivoLido(self.caminho.name, hashlib.sha256(self.dados).hexdigest(), len(self.dados), linhas)


def ler_arquivo(caminho: Path) -> ArquivoBruto:
    if not caminho.is_file():
        raise CargaIndisponivel(f"arquivo não encontrado: {caminho.name}")
    dados = caminho.read_bytes()
    if not dados.strip():
        raise CargaIndisponivel(f"arquivo vazio: {caminho.name}")
    return ArquivoBruto(caminho, dados)


def decodificar(arquivo: ArquivoBruto, encoding: str) -> str:
    """Decodifica no encoding declarado, estrito. Erro vira CargaEncoding."""
    try:
        return arquivo.dados.decode(encoding, errors="strict")
    except UnicodeDecodeError as exc:
        raise CargaEncoding(
            f"{arquivo.caminho.name} não é {encoding} válido (byte {exc.start}): confira o encoding do arquivo"
        ) from None


def linhas_csv(texto: str, separador: str, nome: str) -> Iterator[tuple[int, list[str]]]:
    """(linha física onde o registro começa, células). Aspas sem fim viram CargaTruncada."""
    leitor = csv.reader(io.StringIO(texto, newline=""), delimiter=separador, strict=True)
    inicio = 1
    try:
        for celulas in leitor:
            yield inicio, celulas
            inicio = leitor.line_num + 1
    except csv.Error as exc:
        raise CargaTruncada(f"{nome}, perto da linha {leitor.line_num}: CSV malformado ({exc})") from None


def vazia(celulas: list[str]) -> bool:
    return not any(c.strip() for c in celulas)


def conferir_colunas(celulas: list[str], esperadas: int, nome: str, linha: int) -> None:
    if len(celulas) != esperadas:
        raise CargaTruncada(
            f"{nome}, linha {linha}: {len(celulas)} coluna(s), o cabeçalho tem {esperadas}. "
            "Arquivo truncado ou malformado: a carga inteira foi recusada."
        )


def conferir_piso(linhas: int, piso: int, nome: str) -> None:
    if linhas == 0:
        raise CargaIndisponivel(f"{nome} sem nenhuma linha de dado: indisponível, nada foi alterado")
    if linhas < piso:
        raise CargaIndisponivel(
            f"{nome} com {linhas} linha(s), abaixo do piso de {piso}: indisponível, nada foi alterado"
        )


def conferir_sujeira(sujas: int, linhas: int, limite: float, nome: str) -> None:
    if linhas and sujas / linhas > limite:
        raise CargaEncoding(
            f"{nome}: {sujas} de {linhas} linha(s) com caractere de substituição ou dupla codificação "
            f"(limite {limite:.2%}). Confira o encoding do arquivo; nada foi consertado nem gravado."
        )


def texto_ou_none(valor: str) -> str | None:
    limpo = valor.strip()
    return limpo or None
