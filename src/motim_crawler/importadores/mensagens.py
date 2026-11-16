"""Telefone das mensagens do arquivo completo do LinkedIn do Gaba (decisão 34).

O ``messages.csv`` vem no arquivo completo do LinkedIn (não no de "Conexões").
Formato conhecido: ``CONVERSATION ID``, ``CONVERSATION TITLE``, ``FROM``,
``SENDER PROFILE URL``, ``TO``, ``RECIPIENT PROFILE URLS``, ``DATE``,
``SUBJECT``, ``CONTENT`` e ``FOLDER``; data como ``2026-11-10 14:32:11 UTC``;
UTF-8, às vezes com BOM; o conteúdo pode ter quebra de linha entre aspas. Se
faltar uma dessas colunas, o formato é desconhecido e a carga inteira para.

O que se guarda: só o telefone que a própria conexão escreveu numa mensagem
que ela mandou ao Gaba, ligado a ela pela chave forte da ``SENDER PROFILE
URL``, com a origem e a data da mensagem. Nada mais da mensagem é guardado,
nem vai a log, relatório ou exceção: nem ``CONTENT``, nem ``SUBJECT``, nem o
título, nem trecho. O texto é lido aqui, passa por ``telefones.extrair`` na
mesma linha, e o registro (``MensagemLida``) só leva os números e contagens.

Salvaguardas (as que dependem do banco ficam na importação, em
``connections.py``):
- mensagem do dono do export (o Gaba, pela URL do perfil dele) nem é lida:
  número que o Gaba mandou não entra;
- conversa com mais de 2 participantes é pulada inteira: o número pode ser de
  outra pessoa;
- remetente sem URL de perfil, com lápide, ou fora das conexões e do banco é
  descartado;
- número de terceiro citado na conversa (``telefones``) é descartado.
"""

from __future__ import annotations

import re
from collections import Counter
from dataclasses import dataclass, field
from pathlib import Path

from motim_crawler.adaptadores import ArquivoLido, CargaLayout
from motim_crawler.chave import chave_forte
from motim_crawler.importadores import leitura
from motim_crawler.telefones import extrair

ENCODING = "utf-8-sig"

# Nome lógico -> coluna do messages.csv. Todas obrigatórias: coluna ausente é
# formato desconhecido. Só as quatro primeiras e o conteúdo são usados.
COLUNAS: dict[str, str] = {
    "conversa": "CONVERSATION ID",
    "remetente_url": "SENDER PROFILE URL",
    "destinatarios_urls": "RECIPIENT PROFILE URLS",
    "data": "DATE",
    "conteudo": "CONTENT",
    "titulo": "CONVERSATION TITLE",
    "de": "FROM",
    "para": "TO",
    "assunto": "SUBJECT",
    "pasta": "FOLDER",
}
_DATA = re.compile(r"^(\d{4}-\d{2}-\d{2})")
_SEPARADOR_URLS = re.compile(r"[\s,;]+")

# Profile.csv: colunas onde a URL do perfil do dono pode estar, nesta ordem.
COLUNAS_PERFIL = ("Profile URL", "Public Profile Url", "Public Profile URL", "URL", "Websites")
_URL_LINKEDIN = re.compile(r"(?:https?://)?(?:[a-z]{2,3}\.)?linkedin\.com/in/[^\s,;\]\[\"']+", re.IGNORECASE)


@dataclass(frozen=True)
class MensagemLida:
    """O que a importação precisa de uma linha do messages.csv. Nada do texto."""

    linha: int
    conversa: str
    remetente: str | None
    participantes: frozenset[str]
    data: str | None
    do_dono: bool
    telefones: tuple[str, ...] = field(repr=False, default=())
    descartes: Counter[str] = field(default_factory=Counter)


@dataclass(frozen=True)
class CargaMensagens:
    mensagens: tuple[MensagemLida, ...]
    arquivo: ArquivoLido


def _chaves(celula: str) -> frozenset[str]:
    return frozenset(c for c in (chave_forte(p) for p in _SEPARADOR_URLS.split(celula) if p) if c)


def dono_do_perfil(caminho: Path) -> str:
    """A chave forte do dono, tirada do Profile.csv do mesmo arquivo. Só a URL é lida."""
    bruto = leitura.ler_arquivo(Path(caminho))
    texto = leitura.decodificar(bruto, ENCODING)
    nome = Path(caminho).name
    cabecalho: list[str] | None = None
    for _, celulas in leitura.linhas_csv(texto, ",", nome):
        if cabecalho is None:
            cabecalho = [c.strip() for c in celulas]
            continue
        if leitura.vazia(celulas):
            continue
        for coluna in COLUNAS_PERFIL:
            if coluna in cabecalho and cabecalho.index(coluna) < len(celulas):
                for achado in _URL_LINKEDIN.findall(celulas[cabecalho.index(coluna)]):
                    chave = chave_forte(achado)
                    if chave:
                        return chave
        break
    raise CargaLayout(f"{nome}: nenhuma URL de perfil do LinkedIn achada nas colunas "
                      f"{', '.join(COLUNAS_PERFIL)}; passe a URL do dono do export por --dono-url")


class AdaptadorMensagens:
    """Lê o messages.csv inteiro. Erro de leitura ou de formato invalida a carga (e a importação)."""

    def __init__(self, caminho: Path, dono: str) -> None:
        if not dono:
            raise ValueError("a chave do dono do export é obrigatória")
        self.caminho = Path(caminho)
        self.dono = dono

    def carregar(self) -> CargaMensagens:
        bruto = leitura.ler_arquivo(self.caminho)
        texto = leitura.decodificar(bruto, ENCODING)
        nome = self.caminho.name
        indices: dict[str, int] | None = None
        largura = 0
        mensagens: list[MensagemLida] = []
        for numero, celulas in leitura.linhas_csv(texto, ",", nome):
            if indices is None:
                cabecalho = [c.strip().upper() for c in celulas]
                faltam = [coluna for coluna in COLUNAS.values() if coluna not in cabecalho]
                if faltam:
                    # Só os nomes das colunas esperadas: nada do arquivo vai na mensagem.
                    raise CargaLayout(f"{nome}: formato desconhecido, faltam as colunas {', '.join(faltam)} "
                                      f"(esperadas: {', '.join(COLUNAS.values())})")
                indices = {logico: cabecalho.index(coluna) for logico, coluna in COLUNAS.items()}
                largura = len(celulas)
                continue
            if leitura.vazia(celulas):
                continue
            leitura.conferir_colunas(celulas, largura, nome, numero)
            remetente = chave_forte(celulas[indices["remetente_url"]])
            participantes = _chaves(celulas[indices["destinatarios_urls"]])
            if remetente:
                participantes |= {remetente}
            do_dono = remetente == self.dono
            data = _DATA.match(celulas[indices["data"]].strip())
            # O texto só é lido aqui, e só da mensagem que não é do dono.
            extracao = extrair(celulas[indices["conteudo"]]) if not do_dono else None
            mensagens.append(MensagemLida(
                linha=numero,
                conversa=celulas[indices["conversa"]].strip(),
                remetente=remetente,
                participantes=participantes,
                data=data.group(1) if data else None,
                do_dono=do_dono,
                telefones=extracao.telefones if extracao else (),
                descartes=extracao.descartes if extracao else Counter(),
            ))
        if indices is None:
            raise CargaLayout(f"{nome}: cabeçalho do messages.csv não achado "
                              f"(esperadas: {', '.join(COLUNAS.values())})")
        if mensagens and not any(self.dono in m.participantes for m in mensagens):
            raise CargaLayout(f"{nome}: o dono do export não aparece em nenhuma conversa; confira --dono-url "
                              "ou o Profile.csv")
        return CargaMensagens(tuple(mensagens), bruto.lido(len(mensagens)))
