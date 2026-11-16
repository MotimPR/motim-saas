"""Higienizador da saída: e-mail e telefone nunca saem do banco por texto.

Regra da proposta (LGPD e retenção): todo caminho de saída passa pelo mesmo
higienizador. Os padrões de valor são os da máscara da IA (``ia.mascarar``
usa estes mesmos), e a saída do crawler os aplica em:
- tudo o que a CLI imprime (``cli.main``), inclusive o ``status``;
- o resumo e o relatório de cada rodada, gravados em ``data/``;
- os campos de texto livre do CSV do Cowork (a planilha de conferência);
- o log dos módulos que registram (``registrador``).

Decisão 34: o e-mail e o telefone das conexões do Gaba só saem do banco para
o HubSpot, na abordagem. Este módulo é a rede para o que escapar: nenhum
caminho de saída deveria ter o valor, e se tiver, sai mascarado.
"""

from __future__ import annotations

import logging
import re

MARCA_EMAIL = "[EMAIL]"
MARCA_TELEFONE = "[TELEFONE]"

PADRAO_EMAIL = re.compile(r"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}")
PADRAO_TELEFONE = re.compile(r"(?<![\w])(?:\+\d{1,3}[\s.\-]?)?\(?\d{2}\)?[\s.\-]?9?\s?\d{4}[\s.\-]?\d{4}(?!\d)")

# Na saída: o E.164 (a forma gravada no banco) e o telefone com formatação
# (separador, parênteses ou DDI). Nunca no meio de uma palavra ou de um hash
# (letra colada depois não é telefone). Dígitos colados sem formatação ficam:
# na saída do crawler eles são ids (o contato e o negócio do HubSpot têm até
# 12 dígitos), e o telefone guardado nunca está nessa forma.
_TELEFONE_SAIDA = re.compile(PADRAO_TELEFONE.pattern + r"(?![A-Za-z])")
_E164 = re.compile(r"(?<![\w])\+\d{8,15}(?![\w])")


def _telefone_formatado(m: re.Match[str]) -> str:
    return m.group(0) if m.group(0).isdigit() else MARCA_TELEFONE


def higienizar(texto: str) -> str:
    """O texto com todo e-mail e todo telefone (E.164 ou formatado) trocados pela marca."""
    if not texto:
        return texto
    texto = PADRAO_EMAIL.sub(MARCA_EMAIL, texto)
    texto = _E164.sub(MARCA_TELEFONE, texto)
    return _TELEFONE_SAIDA.sub(_telefone_formatado, texto)


class FiltroHigiene(logging.Filter):
    """Filtro de log: a mensagem já formatada passa pelo higienizador."""

    def filter(self, record: logging.LogRecord) -> bool:
        mensagem = record.getMessage()
        limpa = higienizar(mensagem)
        if limpa != mensagem or record.args:
            record.msg, record.args = limpa, None
        return True


_FILTRO = FiltroHigiene()


def registrador(nome: str) -> logging.Logger:
    """O logger do módulo, com o filtro do higienizador (o filtro vale no logger, não nos filhos)."""
    log = logging.getLogger(nome)
    if _FILTRO not in log.filters:
        log.addFilter(_FILTRO)
    return log
