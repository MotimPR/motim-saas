"""Peças comuns às importações de conjunto inteiro.

- A fonte é lida da tabela ``fontes``: o importador só grava evidência de uma
  prova que a fonte declara, e a força da evidência nunca passa da força da
  fonte.
- Dedup pelas duas chaves antes de criar pessoa: a chave forte da fonte
  (identificador) e a chave canônica (nome com uma das empresas já vistas da
  pessoa). Reencontrar quem já existe é atualização e evidência nova, nunca
  pessoa nova.
- Atualizar quem existe não troca o que já está preenchido: nome, cargo e
  empresa só se preenchem quando vazios. O valor diferente fica como
  evidência datada, e a reconfirmação de cargo decide (conflito não se resolve
  em silêncio). Evidência velha nunca rebaixa ninguém: nenhuma importação muda
  status.
- Evidência é idempotente pela chave de dedup (referência estável na origem),
  e o upsert não engole CHECK: só o conflito de dedup é ignorado.
"""

from __future__ import annotations

import json
import sqlite3
from dataclasses import dataclass
from urllib.parse import urlsplit

from motim_crawler import VERSAO_REGRAS
from motim_crawler.adaptadores import CargaConjunto, CargaIndisponivel
from motim_crawler.etapas import nota_a_partir_do_banco
from motim_crawler.evidencia import Forca
from motim_crawler.normalizacao import chave_canonica, empresa_para_chave, normalizar_chave, normalizar_nome
from motim_crawler.papel import Papel, classificar_papel
from motim_crawler.rodada import Contadores

ETAPA_IMPORTACAO = "importacao"
LISTA_PADRAO = "direito_usp"

_ORDEM_FORCA = {Forca.FRACA: 1, Forca.MEDIA: 2, Forca.FORTE: 3}


@dataclass(frozen=True)
class Fonte:
    codigo: str
    prova: frozenset[str]
    forca: Forca

    def forca_da_evidencia(self, prova: str, teto: Forca) -> Forca:
        """Força de uma evidência desta fonte: o menor entre o teto da prova e a fonte."""
        if prova not in self.prova:
            raise ValueError(f"a fonte {self.codigo} não declara a prova {prova!r} na tabela fontes")
        return teto if _ORDEM_FORCA[teto] <= _ORDEM_FORCA[self.forca] else self.forca


def carregar_fonte(conn: sqlite3.Connection, codigo: str) -> Fonte:
    linha = conn.execute("SELECT codigo, tipo, prova, forca FROM fontes WHERE codigo = ?", (codigo,)).fetchone()
    if linha is None:
        raise LookupError(f"fonte desconhecida: {codigo}")
    if linha["tipo"] != "conjunto":
        raise ValueError(f"a fonte {codigo} não é de conjunto inteiro")
    return Fonte(linha["codigo"], frozenset(json.loads(linha["prova"])), Forca(linha["forca"]))


def lista_id(conn: sqlite3.Connection, codigo: str) -> int:
    linha = conn.execute("SELECT id FROM listas WHERE codigo = ?", (codigo,)).fetchone()
    if linha is None:
        raise ValueError(f"lista desconhecida: {codigo}")
    return int(linha[0])


def pessoa_pela_chave(conn: sqlite3.Connection, tipo: str, valor: str) -> int | None:
    linha = conn.execute("SELECT pessoa_id FROM identificadores WHERE tipo = ? AND valor = ?", (tipo, valor)).fetchone()
    return int(linha[0]) if linha else None


def pessoas_pela_canonica(conn: sqlite3.Connection, nome: str | None, empresa: str | None) -> list[int]:
    """Pessoas cuja canônica casa: mesmo nome normalizado e uma das empresas já vistas.

    As empresas vistas são a atual e as das evidências de empresa. A ordem é
    a do id (determinística); quem chama decide o que fazer com mais de uma.
    """
    chave = chave_canonica(nome, empresa)
    if chave is None:
        return []
    nome_canonico, empresa_chave = chave.split("|", 1)
    achadas = []
    for linha in conn.execute(
            "SELECT id, empresa FROM pessoas WHERE nome_canonico = ? AND mesclada_em IS NULL ORDER BY id",
            (nome_canonico,)).fetchall():
        empresas = {empresa_para_chave(linha["empresa"])}
        empresas |= {empresa_para_chave(r[0]) for r in conn.execute(
            "SELECT trecho FROM evidencias WHERE pessoa_id = ? AND prova = 'empresa'", (linha["id"],))}
        if empresa_chave in empresas:
            achadas.append(int(linha["id"]))
    return achadas


def chaves_da_pessoa(conn: sqlite3.Connection, pessoa_id: int, tipo: str) -> set[str]:
    return {r[0] for r in conn.execute(
        "SELECT valor FROM identificadores WHERE pessoa_id = ? AND tipo = ?", (pessoa_id, tipo))}


def adicionar_identificador(conn: sqlite3.Connection, pessoa_id: int, tipo: str, valor: str, versao: int,
                            fonte: str, agora: str) -> None:
    # O gatilho da lápide é a segunda barreira: quem chama já conferiu a lápide.
    conn.execute(
        "INSERT INTO identificadores (pessoa_id, tipo, valor, versao_chave, fonte, desde) VALUES (?, ?, ?, ?, ?, ?)",
        (pessoa_id, tipo, valor, versao, fonte, agora),
    )


def gravar_evidencia(conn: sqlite3.Connection, pessoa_id: int, fonte: Fonte, *, rodada_id: int, prova: str,
                     teto: Forca, trecho: str, termo: str | None, fato_em: str | None, localizador: str,
                     ref_origem: str | None, url: str | None, agora: str) -> bool:
    """Grava uma evidência; True se é nova. Repetida (mesma chave de dedup) é ignorada."""
    dominio = ((urlsplit(url).hostname or "").lower() or None) if url else None
    cursor = conn.execute(
        """
        INSERT INTO evidencias (pessoa_id, fonte, rodada_id, url, dominio, trecho, prova, forca, termo,
                                coletada_em, fato_em, versao_regras, localizador, ref_origem)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT (chave_dedup) DO NOTHING
        """,
        (pessoa_id, fonte.codigo, rodada_id, url, dominio, trecho, prova,
         fonte.forca_da_evidencia(prova, teto).value, termo, agora, fato_em, VERSAO_REGRAS, localizador, ref_origem),
    )
    return cursor.rowcount == 1


@dataclass(frozen=True)
class Preenchimento:
    mudou: bool
    # O valor vindo da fonte diverge do cargo já gravado (fica só como evidência).
    cargo_divergente: bool


def preencher_vazios(conn: sqlite3.Connection, pessoa_id: int, *, nome: str | None, cargo: str | None,
                     empresa: str | None, cargo_fonte: str, agora: str, papel: Papel | None = None) -> Preenchimento:
    """Preenche só os campos vazios. Cargo novo recalcula papel, funções e nota.

    ``papel`` vem de um campo estruturado já validado (a tabela da CVM); sem
    ele, o parser de cargo decide.
    """
    atual = conn.execute("SELECT nome, cargo, empresa FROM pessoas WHERE id = ?", (pessoa_id,)).fetchone()
    divergente = bool(cargo and atual["cargo"] and normalizar_chave(cargo) != normalizar_chave(atual["cargo"]))
    mudancas: dict[str, object] = {}
    if nome and not atual["nome"]:
        mudancas["nome"] = nome
        mudancas["nome_canonico"] = normalizar_nome(nome)
    if empresa and not atual["empresa"]:
        mudancas["empresa"] = empresa
    if cargo and not atual["cargo"]:
        classificacao = classificar_papel(cargo)
        mudancas.update(cargo=cargo, cargo_fonte=cargo_fonte, papel=(papel or classificacao.papel).value,
                        funcoes=json.dumps(sorted(classificacao.funcoes)))
    if not mudancas:
        return Preenchimento(False, divergente)
    # Lista fechada de colunas, montada aqui; nenhum nome de coluna vem de fora.
    colunas = ", ".join(f"{c} = ?" for c in mudancas)
    conn.execute(f"UPDATE pessoas SET {colunas}, atualizado_em = ? WHERE id = ?",
                 (*mudancas.values(), agora, pessoa_id))
    if "cargo" in mudancas:
        nota = nota_a_partir_do_banco(conn, pessoa_id)
        conn.execute("UPDATE pessoas SET nota = ?, nota_detalhe = ?, nota_versao = ? WHERE id = ?",
                     (nota.total, nota.detalhe_json(), nota.versao, pessoa_id))
    return Preenchimento(True, divergente)


def garantir_na_lista(conn: sqlite3.Connection, pessoa_id: int, id_lista: int, agora: str) -> bool:
    """Põe na lista como candidato quem tem a âncora e ainda não está nela. True se pôs."""
    cursor = conn.execute(
        "INSERT INTO pessoa_lista (pessoa_id, lista_id, status, atualizado_em) VALUES (?, ?, 'candidato', ?) "
        "ON CONFLICT (pessoa_id, lista_id) DO NOTHING", (pessoa_id, id_lista, agora))
    return cursor.rowcount == 1


def carga_anterior(conn: sqlite3.Connection, fonte: str) -> sqlite3.Row | None:
    """A última importação ok da mesma fonte: linhas lidas e parâmetros."""
    return conn.execute(
        "SELECT buscados, parametros FROM rodadas WHERE etapa = ? AND status = 'ok' "
        "AND json_extract(parametros, '$.fonte') = ? ORDER BY id DESC LIMIT 1",
        (ETAPA_IMPORTACAO, fonte),
    ).fetchone()


def conferir_contra_anterior(conn: sqlite3.Connection, fonte: str, linhas: int, fracao: float) -> None:
    """Carga muito menor que a anterior da mesma fonte é indisponível, não "menos gente"."""
    anterior = carga_anterior(conn, fonte)
    if anterior is None or not anterior["buscados"]:
        return
    if linhas < fracao * anterior["buscados"]:
        raise CargaIndisponivel(
            f"{linhas} linha(s) contra {anterior['buscados']} na última carga ok da fonte {fonte} "
            f"(mínimo {fracao:.0%}): indisponível, nada foi alterado"
        )


def conferir_soma(c: Contadores) -> None:
    """Toda linha lida chega a um destino só: nova, atualizada, sem mudança ou ignorada."""
    destinos = c.novos + c.alterados + c.duplicados + c.descartados
    if destinos != c.buscados:
        raise RuntimeError(f"contadores não fecham: {destinos} destinos para {c.buscados} linhas")


def registrar_na_rodada(conn: sqlite3.Connection, rodada_id: int, chave: str, valor: object) -> None:
    """Guarda nos parâmetros da rodada o que a carga leu e o resultado (só números e hashes)."""
    conn.execute("UPDATE rodadas SET parametros = json_set(parametros, ?, json(?)) WHERE id = ?",
                 (f"$.{chave}", json.dumps(valor, ensure_ascii=False, sort_keys=True), rodada_id))


def arquivos_da_carga(carga: CargaConjunto) -> list[dict[str, object]]:
    return [{"nome": a.nome, "sha256": a.sha256, "bytes": a.bytes, "linhas": a.linhas} for a in carga.arquivos]
