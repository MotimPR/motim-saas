"""Etapas registradas: descoberta, enriquecimento (em enriquecimento.py) e repontuar.

Gate e confirmação entram nos próximos PRs. O gate de fila já
existe como regra pura (fila.py), mas a etapa que grava o status depende de
pré-condições de dado (export do Gaba, exclusões do HubSpot) que ainda não
têm importador.
"""

from __future__ import annotations

import json
import sqlite3
from urllib.parse import urlsplit

from motim_crawler import VERSAO_REGRAS
from motim_crawler.adaptadores import (
    Consulta,
    ErroConta,
    ErroCota,
    ErroFonte,
    ItemBusca,
    conferir_estrutura,
)
from motim_crawler.banco import tem_lapide
from motim_crawler.chave import TIPO_CHAVE_FORTE, VERSAO_CHAVE, chave_forte
from motim_crawler.evidencia import Forca, avaliar_escola_curso
from motim_crawler.motivos import Motivo
from motim_crawler.nota import VERSAO_NOTA, calcular_nota
from motim_crawler.normalizacao import normalizar_nome
from motim_crawler.papel import Papel, classificar_papel
from motim_crawler.prefiltro import marcar
from motim_crawler.relacoes import gravar_evidencia_relacao, relacao_presente
from motim_crawler.relogio import agora_iso
from motim_crawler.rodada import Contadores, Contexto, Plano, StatusRodada
from motim_crawler.titulo import parse_titulo

TETO_CHAMADAS_PADRAO = 100


class Descoberta:
    """Etapa 1. Gate de entrada no BANCO: só a âncora de ex-aluno descarta."""

    nome = "descoberta"

    def escopo(self, ctx: Contexto) -> str:
        fonte = ctx.parametros.get("fonte")
        return f"lista={ctx.parametros.get('lista', 'direito_usp')};fonte={fonte or 'ativas'}"

    def _consultas(self, conn: sqlite3.Connection, fonte: str | None) -> list[Consulta]:
        # Fonte desligada só roda quando nomeada (para teste). Consulta
        # pendente da última rodada vem primeiro.
        sql = """
            SELECT c.id, c.fonte, c.texto, c.tier,
                   EXISTS (
                       SELECT 1 FROM rodada_consulta rc
                        WHERE rc.consulta_id = c.id AND rc.status = 'pendente'
                          AND rc.rodada_id = (SELECT max(rodada_id) FROM rodada_consulta WHERE consulta_id = c.id)
                   ) AS pendente
              FROM consultas c JOIN fontes f ON f.codigo = c.fonte
             WHERE c.enabled = 1 AND (f.enabled = 1 OR c.fonte = ?)
               AND (? IS NULL OR c.fonte = ?)
             ORDER BY pendente DESC, c.tier, c.id
        """
        linhas = conn.execute(sql, (fonte, fonte, fonte)).fetchall()
        return [Consulta(r["id"], r["fonte"], r["texto"], r["tier"]) for r in linhas]

    def _teto(self, ctx: Contexto) -> int:
        return int(ctx.parametros.get("teto_chamadas") or TETO_CHAMADAS_PADRAO)

    def planejar(self, ctx: Contexto) -> Plano:
        consultas = self._consultas(ctx.conn, ctx.parametros.get("fonte"))  # type: ignore[arg-type]
        teto = self._teto(ctx)
        linhas = [f"{len(consultas)} consulta(s) ativas; teto de {teto} chamada(s) por rodada."]
        estimadas = 0
        for consulta in consultas:
            tem = consulta.fonte in ctx.adaptadores
            if tem and estimadas < teto:
                estimadas += 1
                situacao = "rodaria"
            elif tem:
                situacao = "ficaria pendente (teto)"
            else:
                situacao = "pulada (sem adaptador)"
            linhas.append(f"  [{consulta.fonte}] consulta {consulta.id}, tier {consulta.tier}: {situacao}")
        linhas.append(f"Chamadas estimadas: {estimadas} (simulado, nenhuma chamada feita).")
        return Plano(linhas, estimadas)

    def executar(self, ctx: Contexto, rodada_id: int, c: Contadores) -> StatusRodada:
        conn = ctx.conn
        consultas = self._consultas(conn, ctx.parametros.get("fonte"))  # type: ignore[arg-type]
        teto = self._teto(ctx)
        lista = str(ctx.parametros.get("lista", "direito_usp"))
        lista_id = conn.execute("SELECT id FROM listas WHERE codigo = ?", (lista,)).fetchone()
        if lista_id is None:
            raise ValueError(f"lista desconhecida: {lista}")
        parcial = False
        for indice, consulta in enumerate(consultas):
            adaptador = ctx.adaptadores.get(consulta.fonte)
            if adaptador is None:
                _serie(conn, rodada_id, consulta.id, "pulada", None, "sem adaptador")
                parcial = True
                continue
            if c.chamadas >= teto:
                _serie(conn, rodada_id, consulta.id, "pendente", Motivo.ADIADO_POR_TETO, f"teto={teto}")
                c.pendentes += 1
                parcial = True
                continue
            try:
                resultado = conferir_estrutura(adaptador.buscar(consulta))
            except ErroConta as exc:
                c.chamadas += exc.chamadas
                c.erros += 1
                _serie(conn, rodada_id, consulta.id, "erro", Motivo.ERRO_API, str(exc), exc.http_status, exc.chamadas)
                return StatusRodada.ABORTADA
            except ErroCota as exc:
                c.chamadas += exc.chamadas
                _serie(conn, rodada_id, consulta.id, "pendente", Motivo.COTA, str(exc), exc.http_status, exc.chamadas)
                c.pendentes += 1
                for resto in consultas[indice + 1:]:
                    _serie(conn, rodada_id, resto.id, "pendente", Motivo.COTA, "cota esgotada antes desta consulta")
                    c.pendentes += 1
                return StatusRodada.PARCIAL
            except ErroFonte as exc:
                c.chamadas += exc.chamadas
                c.erros += 1
                _serie(conn, rodada_id, consulta.id, "erro", Motivo.ERRO_API, str(exc), exc.http_status, exc.chamadas)
                parcial = True
                continue
            c.chamadas += resultado.chamadas
            antes = (c.novos, c.duplicados, c.descartados)
            for item in resultado.itens:
                _processar_item(ctx, rodada_id, lista_id[0], consulta, item, c)
            _serie(conn, rodada_id, consulta.id, "ok", None, None, resultado.http_status, resultado.chamadas,
                   len(resultado.itens), c.novos - antes[0], c.duplicados - antes[1], c.descartados - antes[2])
        return StatusRodada.PARCIAL if parcial else StatusRodada.OK


def _serie(conn: sqlite3.Connection, rodada_id: int, consulta_id: int, status: str, motivo: Motivo | None,
           detalhe: str | None, http_status: int | None = None, chamadas: int = 0, resultados: int = 0,
           novos: int = 0, duplicados: int = 0, descartados: int = 0) -> None:
    conn.execute(
        """
        INSERT INTO rodada_consulta (rodada_id, consulta_id, status, motivo, detalhe, http_status,
                                     chamadas, resultados, novos_unicos, duplicados, descartados)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        """,
        (rodada_id, consulta_id, status, motivo.value if motivo else None, (detalhe or None) and detalhe[:300],
         http_status, chamadas, resultados, novos, duplicados, descartados),
    )


def _gravar_evidencia(conn: sqlite3.Connection, pessoa_id: int, consulta: Consulta, rodada_id: int,
                      item: ItemBusca, texto: str, forca: Forca, termo: str | None, agora: str) -> None:
    dominio = (urlsplit(item.url).hostname or "").lower() or None
    conn.execute(
        """
        INSERT OR IGNORE INTO evidencias
            (pessoa_id, fonte, consulta_id, rodada_id, url, dominio, trecho, prova, forca, termo,
             coletada_em, versao_regras)
        VALUES (?, ?, ?, ?, ?, ?, ?, 'escola_curso', ?, ?, ?, ?)
        """,
        (pessoa_id, consulta.fonte, consulta.id, rodada_id, item.url, dominio, texto, forca.value, termo,
         agora, VERSAO_REGRAS),
    )


def _processar_item(ctx: Contexto, rodada_id: int, lista_id: int, consulta: Consulta, item: ItemBusca,
                    c: Contadores) -> None:
    conn = ctx.conn
    c.buscados += 1
    slug = chave_forte(item.url)
    if slug is None:
        c.descartar(Motivo.URL_NAO_PERFIL)
        return
    titulo = parse_titulo(item.titulo)
    if titulo is None:
        c.descartar(Motivo.TITULO_ILEGIVEL)
        return
    if titulo.membro_linkedin:
        c.descartar(Motivo.MEMBRO_LINKEDIN)
        return
    if tem_lapide(conn, TIPO_CHAVE_FORTE, slug, ctx.segredo):
        c.descartar(Motivo.LAPIDE)
        return

    # Só o trecho (e o título) provam; a consulta nunca vira evidência.
    melhor_texto, melhor = item.titulo, avaliar_escola_curso(item.titulo)
    pelo_trecho = avaliar_escola_curso(item.trecho)
    ordem = {Forca.FORTE: 3, Forca.MEDIA: 2, Forca.FRACA: 1, None: 0}
    if ordem[pelo_trecho.forca] > ordem[melhor.forca]:
        melhor_texto, melhor = item.trecho, pelo_trecho
    agora = agora_iso(ctx.relogio)

    # A dedup vem antes do pré-filtro: evidência velha não veta quem já está no banco.
    existente = conn.execute(
        "SELECT pessoa_id FROM identificadores WHERE tipo = ? AND valor = ?", (TIPO_CHAVE_FORTE, slug)
    ).fetchone()
    if existente is not None:
        c.duplicados += 1
        if melhor.forca is not None:
            conn.execute("BEGIN")
            _gravar_evidencia(conn, existente[0], consulta, rodada_id, item, melhor_texto, melhor.forca, melhor.termo, agora)
            conn.execute("COMMIT")
        return

    marcas = marcar(titulo, item.trecho)
    if "obituario" in {m.categoria for m in marcas.marcas}:
        c.descartar(Motivo.OBITUARIO)
        return
    if melhor.forca is None:
        c.descartar(Motivo.SEM_ESCOLA_CURSO)
        return
    if any(m.categoria == "estudante" and m.atual and m.campo == "cargo" for m in marcas.marcas):
        c.descartar(Motivo.ESTUDANTE)
        return

    papel = classificar_papel(titulo.cargo)
    nota = calcular_nota(forca_escola=melhor.forca, papel=papel.papel if papel.papel != Papel.INDEFINIDO else None)
    marcas_json = json.dumps(
        [{"categoria": m.categoria, "termo": m.termo, "campo": m.campo, "atual": m.atual} for m in marcas.marcas],
        ensure_ascii=False,
    )
    try:
        conn.execute("BEGIN")
        cursor = conn.execute(
            """
            INSERT INTO pessoas (nome, nome_canonico, cargo, cargo_fonte, empresa, papel, funcoes, marcas,
                                 status, nota, nota_detalhe, nota_versao, criado_em, atualizado_em)
            VALUES (?, ?, ?, 'titulo_busca', ?, ?, ?, ?, 'candidato', ?, ?, ?, ?, ?)
            """,
            (titulo.nome, normalizar_nome(titulo.nome), titulo.cargo, titulo.empresa, papel.papel.value,
             json.dumps(sorted(papel.funcoes)), marcas_json, nota.total, nota.detalhe_json(), VERSAO_NOTA,
             agora, agora),
        )
        pessoa_id = int(cursor.lastrowid)
        conn.execute(
            "INSERT INTO identificadores (pessoa_id, tipo, valor, versao_chave, fonte, desde) VALUES (?, ?, ?, ?, ?, ?)",
            (pessoa_id, TIPO_CHAVE_FORTE, slug, VERSAO_CHAVE, consulta.fonte, agora),
        )
        _gravar_evidencia(conn, pessoa_id, consulta, rodada_id, item, melhor_texto, melhor.forca, melhor.termo, agora)
        # O 1º grau do Gaba guardado pelo export vira evidência da pessoa nova.
        relacao = relacao_presente(conn, slug)
        if relacao is not None:
            gravar_evidencia_relacao(conn, pessoa_id, conectado_em=relacao["conectado_em"],
                                     localizador=f"relação conhecida do export de {relacao['visto_em']}",
                                     rodada_id=rodada_id, agora=agora)
        conn.execute(
            "INSERT INTO pessoa_lista (pessoa_id, lista_id, status, atualizado_em) VALUES (?, ?, 'candidato', ?)",
            (pessoa_id, lista_id, agora),
        )
        conn.execute("COMMIT")
    except sqlite3.IntegrityError as exc:
        conn.execute("ROLLBACK")
        if "lápide" in str(exc):
            c.descartar(Motivo.LAPIDE)
            return
        raise
    c.novos += 1


def _forca_da_pessoa(conn: sqlite3.Connection, pessoa_id: int) -> Forca | None:
    forcas = {r[0] for r in conn.execute(
        "SELECT forca FROM evidencias WHERE pessoa_id = ? AND prova = 'escola_curso'", (pessoa_id,))}
    for forca in (Forca.FORTE, Forca.MEDIA, Forca.FRACA):
        if forca.value in forcas:
            return forca
    return None


def nota_a_partir_do_banco(conn: sqlite3.Connection, pessoa_id: int):
    """Recalcula a nota do zero, só com o que está no banco."""
    linha = conn.execute("SELECT papel FROM pessoas WHERE id = ?", (pessoa_id,)).fetchone()
    papel = Papel(linha["papel"]) if linha["papel"] and linha["papel"] != Papel.INDEFINIDO else None
    return calcular_nota(forca_escola=_forca_da_pessoa(conn, pessoa_id), papel=papel)


class Repontuar:
    """Re-pontuação explícita: recalcula do zero, nunca soma por cima."""

    nome = "repontuar"

    def escopo(self, ctx: Contexto) -> str:
        return f"todas;versao_nota={VERSAO_NOTA}"

    def _mudancas(self, conn: sqlite3.Connection):
        for linha in conn.execute("SELECT id, nota, nota_detalhe, nota_versao FROM pessoas ORDER BY id").fetchall():
            nova = nota_a_partir_do_banco(conn, linha["id"])
            if (linha["nota"], linha["nota_detalhe"], linha["nota_versao"]) != (nova.total, nova.detalhe_json(), nova.versao):
                yield linha["id"], nova

    def planejar(self, ctx: Contexto) -> Plano:
        total = ctx.conn.execute("SELECT count(*) FROM pessoas").fetchone()[0]
        mudariam = sum(1 for _ in self._mudancas(ctx.conn))
        return Plano([f"{total} pessoa(s); {mudariam} mudariam de nota (versão {VERSAO_NOTA}). Simulado."], 0)

    def executar(self, ctx: Contexto, rodada_id: int, c: Contadores) -> StatusRodada:
        agora = agora_iso(ctx.relogio)
        for pessoa_id, nova in list(self._mudancas(ctx.conn)):
            ctx.conn.execute("BEGIN")
            ctx.conn.execute(
                "UPDATE pessoas SET nota = ?, nota_detalhe = ?, nota_versao = ?, atualizado_em = ? WHERE id = ?",
                (nova.total, nova.detalhe_json(), nova.versao, agora, pessoa_id),
            )
            ctx.conn.execute("COMMIT")
            c.alterados += 1
        return StatusRodada.OK


# O enriquecimento mora no próprio módulo (enriquecimento.py).
from motim_crawler.enriquecimento import Enriquecimento  # noqa: E402

ETAPAS = {"descoberta": Descoberta(), "enriquecimento": Enriquecimento(), "repontuar": Repontuar()}
