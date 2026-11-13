"""Hash das chaves para a lápide (opt-out e expurgo).

A lápide guarda só o hash da chave, nunca o nome. Hash simples do slug se
reverte por dicionário (basta gerar os slugs prováveis), então o hash é
HMAC-SHA256 com um segredo local (MOTIM_LAPIDE_SEGREDO, no .env). A versão do
hash fica gravada na linha, para que trocar o segredo ou o algoritmo não
apague as lápides antigas.
"""

from __future__ import annotations

import hashlib
import hmac
import os

VERSAO_HASH_LAPIDE = 1
VARIAVEL_SEGREDO = "MOTIM_LAPIDE_SEGREDO"


class SegredoAusente(RuntimeError):
    pass


def segredo_do_ambiente() -> bytes | None:
    valor = os.environ.get(VARIAVEL_SEGREDO, "")
    return valor.encode("utf-8") if valor else None


def hash_chave(tipo: str, valor: str, segredo: bytes | None, versao: int = VERSAO_HASH_LAPIDE) -> str:
    """HMAC-SHA256 de ``tipo:valor``. Sem segredo, falha: lápide não se calcula às cegas."""
    if not segredo:
        raise SegredoAusente(f"defina {VARIAVEL_SEGREDO} no .env para ler ou gravar lápides")
    if versao != 1:
        raise ValueError(f"versão de hash de lápide desconhecida: {versao}")
    mensagem = f"v{versao}|{tipo}:{valor}".encode("utf-8")
    return hmac.new(segredo, mensagem, hashlib.sha256).hexdigest()
