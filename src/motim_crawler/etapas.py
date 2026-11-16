"""Etapas registradas: descoberta, enriquecimento (em enriquecimento.py), gate (em gate.py) e repontuar.

A confirmação não é etapa de rodada: é a conferência supervisionada do
Cowork (``cowork gerar`` e ``cowork importar``, em cowork.py).
"""

from __future__ import annotations

import json
from urllib.parse import urlsplit

from motim_crawler import VERSAO_REGRAS, regua
from motim_crawler.adaptadores import (
    AdaptadorFonte,
    Consulta,
    ErroConta,
    ErroCota,
    ErroFonte,
    FonteComPreparo,
    ItemBusca,
    conferir_estrutura,
)
from motim_crawler.banco import Conexao, ErroIntegridade, tem_lapide, transacao
from motim_crawler.brave.cliente import ErroDisjuntor, ErroTetoRodada, motivo_da_parada
from motim_crawler.chave import TIPO_CHAVE_FORTE, VERSAO_CHAVE
from motim_crawler.evidencia import Forca
from motim_crawler.motivos import Motivo
from motim_crawler.nota import VERSAO_NOTA, calcular_nota
from motim_crawler.normalizacao import normalizar_nome
from motim_crawler.papel import Papel
from motim_crawler.relacoes import gravar_evidencia_relacao, relacao_presente
from motim_crawler.relogio import agora_iso
from motim_crawler.rodada import Contadores, Contexto, Plano, StatusRodada

TETO_CHAMADAS_PADRAO = 100


class Descoberta:
    """Etapa 1. Gate de entrada no BANCO: só a âncora de ex-aluno descarta.

    As fontes chegam em ``ctx.adaptadores``: um adaptador pronto (o protocolo
    ``AdaptadorFonte``) ou uma fonte que monta o adaptador na execução, com o
    banco da rodada (``FonteComPreparo``, como a Brave, que sincroniza o
    registro e confere a cota no banco). A fonte desligada não é preparada,
    salvo quando nomeada em ``--fonte``. A fonte ativa sem adaptador (a CLI
    diz o porquê em ``parametros["sem_adaptador"]``, como a Brave sem chave)
    deixa as consultas puladas e a rodada parcial, sem erro fatal.
    """

    nome = "descoberta"

    def escopo(self, ctx: Contexto) -> str:
        fonte = ctx.parametros.get("fonte")
        return f"lista={ctx.parametros.get('lista', 'direito_usp')};fonte={fonte or 'ativas'}"

    def _consultas(self, conn: Conexao, fonte: str | None) -> list[Consulta]:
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

    def _sem_adaptador(self, ctx: Contexto, fonte: str) -> str:
        motivos = ctx.parametros.get("sem_adaptador") or {}
        motivo = motivos.get(fonte) if isinstance(motivos, dict) else None
        return f"sem adaptador: {motivo}" if motivo else "sem adaptador"

    def _ativas_sem_adaptador(self, ctx: Contexto) -> list[str]:
        motivos = ctx.parametros.get("sem_adaptador") or {}
        nomeada = ctx.parametros.get("fonte")
        return [f for f in (motivos if isinstance(motivos, dict) else {})
                if fonte_ativa(ctx.conn, f, nomeada)]  # type: ignore[arg-type]

    def _adaptadores(self, ctx: Contexto) -> dict[str, AdaptadorFonte]:
        """Prepara, com o banco da rodada, as fontes ativas que montam o adaptador na execução."""
        nomeada = ctx.parametros.get("fonte")
        prontos: dict[str, AdaptadorFonte] = {}
        for codigo, servico in ctx.adaptadores.items():
            if isinstance(servico, FonteComPreparo):
                if fonte_ativa(ctx.conn, codigo, nomeada):  # type: ignore[arg-type]
                    prontos[codigo] = servico.preparar(ctx.conn, ctx.relogio)
            else:
                prontos[codigo] = servico
        return prontos

    def planejar(self, ctx: Contexto) -> Plano:
        consultas = self._consultas(ctx.conn, ctx.parametros.get("fonte"))  # type: ignore[arg-type]
        teto = self._teto(ctx)
        linhas = [f"{len(consultas)} consulta(s) ativas; teto de {teto} chamada(s) por rodada."]
        nomeada = ctx.parametros.get("fonte")
        for codigo, servico in ctx.adaptadores.items():
            # Só lê: a simulação nunca prepara a fonte nem chama o adaptador.
            if isinstance(servico, FonteComPreparo) and fonte_ativa(ctx.conn, codigo, nomeada):  # type: ignore[arg-type]
                linhas.extend(servico.plano(ctx.conn, ctx.relogio))
        for fonte in self._ativas_sem_adaptador(ctx):
            linhas.append(f"[{fonte}] fonte ligada, mas pulada ({self._sem_adaptador(ctx, fonte)}).")
        estimadas = 0
        for consulta in consultas:
            tem = consulta.fonte in ctx.adaptadores
            if tem and estimadas < teto:
                estimadas += 1
                situacao = "rodaria"
            elif tem:
                situacao = "ficaria pendente (teto)"
            else:
                situacao = f"pulada ({self._sem_adaptador(ctx, consulta.fonte)})"
            linhas.append(f"  [{consulta.fonte}] consulta {consulta.id}, tier {consulta.tier}: {situacao}")
        linhas.append(f"Chamadas estimadas: {estimadas} (simulado, nenhuma chamada feita).")
        return Plano(linhas, estimadas)

    def executar(self, ctx: Contexto, rodada_id: int, c: Contadores) -> StatusRodada:
        conn = ctx.conn
        # Antes de ler as consultas: a Brave sincroniza o registro aqui.
        adaptadores = self._adaptadores(ctx)
        consultas = self._consultas(conn, ctx.parametros.get("fonte"))  # type: ignore[arg-type]
        teto = self._teto(ctx)
        lista = str(ctx.parametros.get("lista", "direito_usp"))
        lista_id = conn.execute("SELECT id FROM listas WHERE codigo = ?", (lista,)).fetchone()
        if lista_id is None:
            raise ValueError(f"lista desconhecida: {lista}")
        # A fonte ativa sem adaptador (a Brave sem chave) pula com motivo: parcial, nunca ok.
        parcial = bool(self._ativas_sem_adaptador(ctx))
        for indice, consulta in enumerate(consultas):
            adaptador = adaptadores.get(consulta.fonte)
            if adaptador is None:
                _serie(conn, rodada_id, consulta.id, "pulada", None, self._sem_adaptador(ctx, consulta.fonte))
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
            except (ErroCota, ErroTetoRodada, ErroDisjuntor) as exc:
                # Cota do mês, teto da rodada ou disjuntor: a consulta e as
                # restantes ficam pendentes, pela mesma regra da sondagem.
                motivo, porque = motivo_da_parada(exc)
                c.chamadas += exc.chamadas
                _serie(conn, rodada_id, consulta.id, "pendente", motivo, str(exc), exc.http_status, exc.chamadas)
                c.pendentes += 1
                for resto in consultas[indice + 1:]:
                    _serie(conn, rodada_id, resto.id, "pendente", motivo, porque)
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


def fonte_ativa(conn: Conexao, codigo: str, nomeada: str | None) -> bool:
    """Ligada na tabela ``fontes`` ou nomeada em ``--fonte``; com ``--fonte``, só a nomeada."""
    if nomeada is not None and codigo != nomeada:
        return False
    linha = conn.execute("SELECT enabled FROM fontes WHERE codigo = ?", (codigo,)).fetchone()
    return linha is not None and (bool(linha[0]) or codigo == nomeada)


def _serie(conn: Conexao, rodada_id: int, consulta_id: int, status: str, motivo: Motivo | None,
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


def _gravar_evidencia(conn: Conexao, pessoa_id: int, consulta: Consulta, rodada_id: int,
                      item: ItemBusca, texto: str, forca: Forca, termo: str | None, agora: str) -> None:
    dominio = (urlsplit(item.url).hostname or "").lower() or None
    conn.execute(
        """
        INSERT INTO evidencias
            (pessoa_id, fonte, consulta_id, rodada_id, url, dominio, trecho, prova, forca, termo,
             coletada_em, versao_regras)
        VALUES (?, ?, ?, ?, ?, ?, ?, 'escola_curso', ?, ?, ?, ?)
        ON CONFLICT (chave_dedup) DO NOTHING
        """,
        (pessoa_id, consulta.fonte, consulta.id, rodada_id, item.url, dominio, texto, forca.value, termo,
         agora, VERSAO_REGRAS),
    )


def _processar_item(ctx: Contexto, rodada_id: int, lista_id: int, consulta: Consulta, item: ItemBusca,
                    c: Contadores) -> None:
    conn = ctx.conn
    c.buscados += 1
    # As regras puras moram em regua.avaliar_item, a mesma que a sondagem usa.
    av = regua.avaliar_item(item)
    if av.descarte_identidade is not None:
        c.descartar(av.descarte_identidade)
        return
    slug, titulo = av.slug, av.titulo
    assert slug is not None and titulo is not None
    if tem_lapide(conn, TIPO_CHAVE_FORTE, slug, ctx.segredo):
        c.descartar(Motivo.LAPIDE)
        return

    melhor_texto, melhor = av.texto_evidencia, av.escola
    agora = agora_iso(ctx.relogio)

    # A dedup vem antes do pré-filtro: evidência velha não veta quem já está no banco.
    existente = conn.execute(
        "SELECT pessoa_id FROM identificadores WHERE tipo = ? AND valor = ?", (TIPO_CHAVE_FORTE, slug)
    ).fetchone()
    if existente is not None:
        c.duplicados += 1
        if melhor.forca is not None:
            with transacao(conn):
                _gravar_evidencia(conn, existente[0], consulta, rodada_id, item, melhor_texto, melhor.forca,
                                  melhor.termo, agora)
        return

    if av.descarte_admissao is not None:
        c.descartar(av.descarte_admissao)
        return
    assert av.marcas is not None and av.papel is not None and melhor.forca is not None

    papel = av.papel
    marcas = av.marcas
    nota = calcular_nota(forca_escola=melhor.forca, papel=papel.papel if papel.papel != Papel.INDEFINIDO else None)
    marcas_json = json.dumps(
        [{"categoria": m.categoria, "termo": m.termo, "campo": m.campo, "atual": m.atual} for m in marcas.marcas],
        ensure_ascii=False,
    )
    try:
        with transacao(conn):
            cursor = conn.execute(
                """
                INSERT INTO pessoas (nome, nome_canonico, cargo, cargo_fonte, empresa, papel, funcoes, marcas,
                                     status, nota, nota_detalhe, nota_versao, criado_em, atualizado_em)
                VALUES (?, ?, ?, 'titulo_busca', ?, ?, ?, ?, 'candidato', ?, ?, ?, ?, ?)
                RETURNING id
                """,
                (titulo.nome, normalizar_nome(titulo.nome), titulo.cargo, titulo.empresa, papel.papel.value,
                 json.dumps(sorted(papel.funcoes)), marcas_json, nota.total, nota.detalhe_json(), VERSAO_NOTA,
                 agora, agora),
            )
            pessoa_id = int(cursor.fetchone()[0])
            conn.execute(
                "INSERT INTO identificadores (pessoa_id, tipo, valor, versao_chave, fonte, desde) "
                "VALUES (?, ?, ?, ?, ?, ?)",
                (pessoa_id, TIPO_CHAVE_FORTE, slug, VERSAO_CHAVE, consulta.fonte, agora),
            )
            _gravar_evidencia(conn, pessoa_id, consulta, rodada_id, item, melhor_texto, melhor.forca, melhor.termo,
                              agora)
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
    except ErroIntegridade as exc:
        if "lápide" in str(exc):
            c.descartar(Motivo.LAPIDE)
            return
        raise
    c.novos += 1


def _forca_da_pessoa(conn: Conexao, pessoa_id: int) -> Forca | None:
    forcas = {r[0] for r in conn.execute(
        "SELECT forca FROM evidencias WHERE pessoa_id = ? AND prova = 'escola_curso'", (pessoa_id,))}
    for forca in (Forca.FORTE, Forca.MEDIA, Forca.FRACA):
        if forca.value in forcas:
            return forca
    return None


def nota_a_partir_do_banco(conn: Conexao, pessoa_id: int):
    """Recalcula a nota do zero, só com o que está no banco."""
    linha = conn.execute("SELECT papel FROM pessoas WHERE id = ?", (pessoa_id,)).fetchone()
    papel = Papel(linha["papel"]) if linha["papel"] and linha["papel"] != Papel.INDEFINIDO else None
    return calcular_nota(forca_escola=_forca_da_pessoa(conn, pessoa_id), papel=papel)


class Repontuar:
    """Re-pontuação explícita: recalcula do zero, nunca soma por cima."""

    nome = "repontuar"

    def escopo(self, ctx: Contexto) -> str:
        return f"todas;versao_nota={VERSAO_NOTA}"

    def _mudancas(self, conn: Conexao):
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
            with transacao(ctx.conn):
                ctx.conn.execute(
                    "UPDATE pessoas SET nota = ?, nota_detalhe = ?, nota_versao = ?, atualizado_em = ? WHERE id = ?",
                    (nova.total, nova.detalhe_json(), nova.versao, agora, pessoa_id),
                )
            c.alterados += 1
        return StatusRodada.OK


# O enriquecimento e o gate moram nos próprios módulos.
from motim_crawler.enriquecimento import Enriquecimento  # noqa: E402
from motim_crawler.gate import Gate  # noqa: E402

ETAPAS = {"descoberta": Descoberta(), "enriquecimento": Enriquecimento(), "gate": Gate(), "repontuar": Repontuar()}
