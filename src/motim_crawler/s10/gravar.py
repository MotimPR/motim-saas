"""Gravação do lote do S10 no banco central (MOT-284).

O coletor só simula até o growth ligar a gravação. Ligar é: aplicar a migração
``s10_revisao_e_limites``, dar login ao papel ``s10_captura`` e criar o segredo
``MOTIM_S10_PG_URL`` no GitHub com a conexão desse papel. Sem o segredo, nada
é gravado e o comando sai com o código 7 (não configurado), que o workflow
trata como "não gravou".

O papel ``s10_captura`` só executa ``s10_coletor.carga(jsonb)``, que repassa o
lote para ``banco_central.s10_carga``. A função devolve contagens, nunca dado
de pessoa. O endereço de conexão nunca aparece em mensagem, log ou relatório.
"""

from __future__ import annotations

import json
import os
from pathlib import Path

from motim_crawler.s10.texto import para_o_log

VARIAVEL_URL = "MOTIM_S10_PG_URL"
CONSULTA = "select s10_coletor.carga(%s::jsonb)"


class ErroGravacao(Exception):
    """Lote ilegível, psycopg ausente ou falha no banco. A mensagem nunca leva o endereço."""


def url_do_ambiente() -> str | None:
    valor = os.environ.get(VARIAVEL_URL, "").strip()
    return valor or None


def ler_lote(caminho: Path | str) -> dict:
    try:
        lote = json.loads(Path(caminho).read_text(encoding="utf-8"))
    except FileNotFoundError:
        raise ErroGravacao(f"lote não encontrado em {caminho}") from None
    except ValueError as exc:
        raise ErroGravacao(f"lote ilegível: {type(exc).__name__}") from None
    if not isinstance(lote, dict) or not isinstance(lote.get("lote"), str) or not isinstance(lote.get("materias"), list):
        raise ErroGravacao("lote fora do formato: precisa de 'lote' e 'materias'")
    return lote


def conectar(url: str):
    """Abre a conexão do psycopg 3 (importado só aqui)."""
    try:
        import psycopg
    except ImportError as exc:
        raise ErroGravacao("psycopg não instalado: pip install -e '.[postgres]'") from exc
    try:
        return psycopg.connect(url, autocommit=True, connect_timeout=30)
    except psycopg.Error as exc:
        # A mensagem do psycopg pode citar o host; o endereço inteiro nunca sai.
        raise ErroGravacao(f"não conectou ao banco: {type(exc).__name__}") from None


def gravar(lote: dict, conexao) -> dict:
    """Manda o lote para a função de carga e devolve o resumo que ela retorna."""
    try:
        with conexao.cursor() as cur:
            cur.execute(CONSULTA, (json.dumps(lote, ensure_ascii=False),))
            linha = cur.fetchone()
    except Exception as exc:  # noqa: BLE001 - vão o tipo e a primeira linha do erro do banco; o detalhe, não
        # A primeira linha pode repetir um valor do lote, que veio de um feed: vai saneada, como no relatório.
        primeira = para_o_log((str(exc).splitlines() or [""])[0], 200)
        raise ErroGravacao(f"a carga falhou no banco: {type(exc).__name__}: {primeira}") from None
    resumo = linha[0] if linha else None
    if isinstance(resumo, str):
        resumo = json.loads(resumo)
    if not isinstance(resumo, dict):
        raise ErroGravacao("a carga não devolveu o resumo")
    return resumo
