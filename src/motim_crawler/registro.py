"""Registro versionado de consultas (``config/consultas.toml``).

A definição, sem nomes, fica no repositório; o estado e as estatísticas
ficam no banco (tabelas ``consultas`` e ``rodada_consulta``). Regras:
- carga validada: chave desconhecida é erro, chave obrigatória ausente é
  erro, id repetido no arquivo é erro, texto repetido na mesma fonte é erro;
- toda consulta declara a lista de afinidade e o caso conhecido esperado,
  descrito por padrão, nunca por nome real;
- consulta desligada diz o motivo e só roda com a flag de forçar, que fica
  gravada na rodada;
- consulta alterada é consulta nova: texto mudado com o mesmo id é recusado
  na sincronização com o banco;
- consulta que sai do arquivo fica desligada no banco, com motivo.
"""

from __future__ import annotations

import os
import re
import sqlite3
import tomllib
from dataclasses import dataclass
from pathlib import Path
from typing import Any

VARIAVEL_REGISTRO = "MOTIM_REGISTRO_CONSULTAS"
# src/motim_crawler/registro.py -> raiz do repositório.
CAMINHO_PADRAO = Path(__file__).resolve().parents[2] / "config" / "consultas.toml"
FONTE_PADRAO = "brave_search"
MOTIVO_FORA_DO_REGISTRO = "saiu do registro versionado (config/consultas.toml)"

_ID = re.compile(r"^[a-z0-9][a-z0-9-]*$")
_LISTA = re.compile(r"^[a-z][a-z0-9_]*$")

_OBRIGATORIAS = {"id", "texto", "lista", "tier", "enabled", "critica", "fixa_por_estrategia", "caso_esperado",
                 "hipotese"}
_OPCIONAIS = {"motivo_desligada", "fonte"}


class ErroRegistro(ValueError):
    """Registro ausente, ilegível, fora do formato ou em conflito com o banco."""


@dataclass(frozen=True)
class ConsultaRegistro:
    id: str
    texto: str
    lista: str
    tier: int
    enabled: bool
    motivo_desligada: str | None
    critica: bool
    fixa_por_estrategia: bool
    caso_esperado: str
    # Hipótese até a F0: entrada sem sondagem datada é especulativa.
    hipotese: bool
    fonte: str = FONTE_PADRAO


@dataclass(frozen=True)
class Registro:
    versao: int
    consultas: tuple[ConsultaRegistro, ...]

    def por_id(self) -> dict[str, ConsultaRegistro]:
        return {c.id: c for c in self.consultas}


def caminho_registro(argumento: str | None = None) -> Path:
    if argumento:
        return Path(argumento)
    do_ambiente = os.environ.get(VARIAVEL_REGISTRO, "").strip()
    if do_ambiente:
        return Path(do_ambiente)
    return CAMINHO_PADRAO


def _bool(dados: dict[str, Any], nome: str, onde: str) -> bool:
    valor = dados[nome]
    if not isinstance(valor, bool):
        raise ErroRegistro(f"{onde}: {nome} precisa ser true ou false")
    return valor


def _texto(dados: dict[str, Any], nome: str, onde: str) -> str:
    valor = dados[nome]
    if not isinstance(valor, str) or not valor.strip():
        raise ErroRegistro(f"{onde}: {nome} precisa ser um texto não vazio")
    return valor.strip()


def _consulta(dados: Any, posicao: int) -> ConsultaRegistro:
    onde = f"consulta {posicao}"
    if not isinstance(dados, dict):
        raise ErroRegistro(f"{onde}: precisa ser uma tabela [[consulta]]")
    if isinstance(dados.get("id"), str):
        onde = f"consulta {dados['id']!r}"
    desconhecidas = set(dados) - _OBRIGATORIAS - _OPCIONAIS
    if desconhecidas:
        raise ErroRegistro(f"{onde}: chaves desconhecidas: {', '.join(sorted(desconhecidas))}")
    faltam = _OBRIGATORIAS - set(dados)
    if faltam:
        raise ErroRegistro(f"{onde}: faltam as chaves: {', '.join(sorted(faltam))}")
    ident = _texto(dados, "id", onde)
    if not _ID.match(ident):
        raise ErroRegistro(f"{onde}: id fora do formato (minúsculas, dígitos e hífen)")
    lista = _texto(dados, "lista", onde)
    if not _LISTA.match(lista):
        raise ErroRegistro(f"{onde}: lista fora do formato do código de lista ({lista!r})")
    tier = dados["tier"]
    if not isinstance(tier, int) or isinstance(tier, bool) or not 1 <= tier <= 9:
        raise ErroRegistro(f"{onde}: tier precisa ser um inteiro de 1 a 9")
    enabled = _bool(dados, "enabled", onde)
    motivo = dados.get("motivo_desligada")
    if enabled and motivo is not None:
        raise ErroRegistro(f"{onde}: motivo_desligada só existe em consulta desligada")
    if not enabled:
        if motivo is None:
            raise ErroRegistro(f"{onde}: consulta desligada precisa de motivo_desligada")
        motivo = _texto(dados, "motivo_desligada", onde)
    fonte = _texto(dados, "fonte", onde) if "fonte" in dados else FONTE_PADRAO
    return ConsultaRegistro(
        id=ident, texto=_texto(dados, "texto", onde), lista=lista, tier=tier, enabled=enabled,
        motivo_desligada=motivo, critica=_bool(dados, "critica", onde),
        fixa_por_estrategia=_bool(dados, "fixa_por_estrategia", onde),
        caso_esperado=_texto(dados, "caso_esperado", onde), hipotese=_bool(dados, "hipotese", onde), fonte=fonte,
    )


def ler_registro(texto: str) -> Registro:
    """Valida o texto do registro. Qualquer problema levanta ``ErroRegistro``."""
    try:
        dados = tomllib.loads(texto)
    except tomllib.TOMLDecodeError as exc:
        raise ErroRegistro(f"registro ilegível: {exc}") from None
    desconhecidas = set(dados) - {"versao", "consulta"}
    if desconhecidas:
        raise ErroRegistro(f"chaves desconhecidas no topo: {', '.join(sorted(desconhecidas))}")
    versao = dados.get("versao")
    if not isinstance(versao, int) or isinstance(versao, bool) or versao < 1:
        raise ErroRegistro("versao precisa ser um inteiro positivo")
    brutas = dados.get("consulta")
    if not isinstance(brutas, list) or not brutas:
        raise ErroRegistro("o registro precisa de pelo menos uma tabela [[consulta]]")
    consultas = tuple(_consulta(c, i) for i, c in enumerate(brutas, start=1))
    vistos: set[str] = set()
    textos: set[tuple[str, str]] = set()
    for consulta in consultas:
        if consulta.id in vistos:
            raise ErroRegistro(f"id repetido no registro: {consulta.id!r}")
        vistos.add(consulta.id)
        chave = (consulta.fonte, consulta.texto)
        if chave in textos:
            raise ErroRegistro(f"consulta {consulta.id!r}: texto repetido na fonte {consulta.fonte}")
        textos.add(chave)
    return Registro(versao, consultas)


def carregar_registro(caminho: Path | str | None = None) -> Registro:
    destino = caminho_registro(str(caminho) if caminho else None)
    try:
        texto = destino.read_text(encoding="utf-8")
    except FileNotFoundError:
        raise ErroRegistro(f"registro de consultas não encontrado em {destino}") from None
    return ler_registro(texto)


# Banco

def ids_no_banco(conn: sqlite3.Connection) -> dict[str, int]:
    """registro_id -> id da linha em consultas. Só lê."""
    return {r[0]: int(r[1]) for r in conn.execute(
        "SELECT registro_id, id FROM consultas WHERE registro_id IS NOT NULL")}


def pendentes_no_banco(conn: sqlite3.Connection) -> set[str]:
    """Consultas do registro cuja última linha na série ficou pendente. Só lê."""
    return {r[0] for r in conn.execute(
        """
        SELECT c.registro_id FROM consultas c
         WHERE c.registro_id IS NOT NULL AND EXISTS (
               SELECT 1 FROM rodada_consulta rc
                WHERE rc.consulta_id = c.id AND rc.status = 'pendente'
                  AND rc.rodada_id = (SELECT max(rodada_id) FROM rodada_consulta WHERE consulta_id = c.id))
        """)}


def sincronizar_registro(conn: sqlite3.Connection, registro: Registro, agora: str) -> dict[str, int]:
    """Leva o registro para a tabela consultas, numa transação. Devolve registro_id -> id.

    Texto mudado com o mesmo id é recusado (consulta alterada é consulta
    nova). Consulta do banco que saiu do arquivo fica desligada com motivo.
    """
    listas = {r[0] for r in conn.execute("SELECT codigo FROM listas")}
    fontes = {r[0] for r in conn.execute("SELECT codigo FROM fontes")}
    conn.execute("BEGIN")
    try:
        for c in registro.consultas:
            if c.lista not in listas:
                raise ErroRegistro(f"consulta {c.id!r}: lista desconhecida no banco ({c.lista!r})")
            if c.fonte not in fontes:
                raise ErroRegistro(f"consulta {c.id!r}: fonte desconhecida no banco ({c.fonte!r})")
            campos = (c.tier, int(c.enabled), c.motivo_desligada, int(c.fixa_por_estrategia), c.lista,
                      int(c.critica), c.caso_esperado)
            linha = conn.execute("SELECT id, fonte, texto FROM consultas WHERE registro_id = ?", (c.id,)).fetchone()
            if linha is not None:
                if (linha["fonte"], linha["texto"]) != (c.fonte, c.texto):
                    raise ErroRegistro(f"consulta {c.id!r} mudou de texto ou de fonte: consulta alterada é consulta "
                                       "nova; dê outro id e desligue a antiga com motivo")
                alvo = linha["id"]
            else:
                mesma = conn.execute("SELECT id, registro_id FROM consultas WHERE fonte = ? AND texto = ?",
                                     (c.fonte, c.texto)).fetchone()
                if mesma is not None and mesma["registro_id"] is not None:
                    raise ErroRegistro(f"consulta {c.id!r}: o mesmo texto já está no banco com o id "
                                       f"{mesma['registro_id']!r}")
                if mesma is None:
                    cursor = conn.execute(
                        "INSERT INTO consultas (fonte, texto, registro_id, criada_em) VALUES (?, ?, ?, ?)",
                        (c.fonte, c.texto, c.id, agora))
                    alvo = int(cursor.lastrowid)
                else:
                    alvo = mesma["id"]
                    conn.execute("UPDATE consultas SET registro_id = ? WHERE id = ?", (c.id, alvo))
            conn.execute(
                """
                UPDATE consultas SET tier = ?, enabled = ?, motivo_desligada = ?, fixa_por_estrategia = ?,
                       lista = ?, critica = ?, caso_esperado = ?
                 WHERE id = ?
                """,
                (*campos, alvo),
            )
        ids = {c.id for c in registro.consultas}
        for registro_id, consulta_id in ids_no_banco(conn).items():
            if registro_id not in ids:
                conn.execute(
                    "UPDATE consultas SET enabled = 0, motivo_desligada = ? WHERE id = ? AND enabled = 1",
                    (MOTIVO_FORA_DO_REGISTRO, consulta_id))
        conn.execute("COMMIT")
    except BaseException:
        if conn.in_transaction:
            conn.execute("ROLLBACK")
        raise
    return ids_no_banco(conn)
