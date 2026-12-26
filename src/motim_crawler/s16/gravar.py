"""Gravação do lote do S16 no banco central (MOT-581). Nasce desligada: ver [gravacao] em config/s16.toml.

Com a gravação ligada, a conexão é a do papel s16_captura, no segredo MOTIM_S16_PG_URL, e ele só executa a
s16_coletor.carga. Cada carga abre a própria conexão e a fecha no fim, com erro ou sem: a sessão do coletor precisa ser
nova. Repetir o mesmo lote não muda nada, então uma carga que caiu no meio pode ser mandada de novo.

O log é público: o endereço do banco não sai em mensagem nenhuma, e do erro sai só o que a própria carga escreveu.
"""

from __future__ import annotations

import json
import re
from pathlib import Path

VARIAVEL_URL = "MOTIM_S16_PG_URL"
CONSULTA = "select s16_coletor.carga(%s::jsonb)"
# O lote guarda também as contagens da leitura, para comparar duas rodadas: elas não vão para o banco
CAMPOS = ("formato", "regra", "lido_em", "leituras", "vagas")
_DA_CARGA = re.compile(r"s16_(?:carga|coletor): [^\n]{1,200}")


class ErroGravacao(Exception):
    """Psycopg ausente ou falha no banco. A mensagem pode ir para o log."""


class ErroLote(Exception):
    """O arquivo do lote não serve. A mensagem pode ir para o log."""


def ler_lote(caminho: Path | str) -> dict:
    try:
        lote = json.loads(Path(caminho).read_text(encoding="utf-8"))
    except (OSError, ValueError, RecursionError) as exc:
        raise ErroLote(f"lote ilegível: {type(exc).__name__}") from None
    if (not isinstance(lote, dict) or lote.get("formato") != "s16-1" or not isinstance(lote.get("lido_em"), str)
            or not lote.get("leituras") or not all(isinstance(lote.get(c), list) for c in ("leituras", "vagas"))):
        raise ErroLote("lote fora do formato s16-1")
    return lote


def conectar(url: str):
    """Uma conexão nova do psycopg 3 (importado só aqui). Com TLS, a não ser que o endereço diga outra coisa."""
    try:
        import psycopg
    except ImportError:
        raise ErroGravacao("psycopg não instalado: pip install -e '.[postgres]'") from None
    try:
        tls = {} if "sslmode" in psycopg.conninfo.conninfo_to_dict(url) else {"sslmode": "require"}
        # prepare_threshold: o pooler em modo transação não guarda comando preparado entre transações
        return psycopg.connect(url, autocommit=True, connect_timeout=30, prepare_threshold=None, **tls)
    except psycopg.Error as exc:
        raise ErroGravacao(f"não conectou ao banco: {type(exc).__name__}") from None


def carrega(lote: dict, url: str, *, conecta=conectar) -> dict[str, int]:
    """Manda um lote pela porta do coletor, numa conexão só dele, e devolve as contagens da carga."""
    conexao = conecta(url)
    try:
        linha = conexao.execute(CONSULTA, (json.dumps({c: lote.get(c) for c in CAMPOS}, ensure_ascii=False),)).fetchone()
    except Exception as exc:  # noqa: BLE001 - a mensagem do banco pode repetir o lote ou o endereço
        dito = _DA_CARGA.match(str(exc))
        raise ErroGravacao(f"a carga falhou no banco: {dito[0] if dito else type(exc).__name__}") from None
    finally:
        conexao.close()
    if not linha or not isinstance(linha[0], dict):
        raise ErroGravacao("a carga não devolveu as contagens")
    return {str(k): n for k, n in linha[0].items() if isinstance(n, int)}
