"""F0: sondagem de uma amostra de consultas da Brave, sem gravar pessoa.

Roda as consultas escolhidas do registro, com teto de chamadas e dentro da
cota do mês, e mede por consulta: resultados, perfis, escola e curso no
título ou trecho (ligados ou soltos), quem passaria no gate de entrada,
decisores e pontes, quem já está no banco, novos únicos, exclusivos ("deixa
um de fora"), exterior e saturação.

A régua é a da produção: cada resultado passa por ``regua.avaliar_item``, a
mesma função da descoberta, e a lápide pela mesma ``tem_lapide``. Nada é
copiado (um teste confere).

O que fica no banco: a linha da rodada (etapa ``sondagem``), a série por
consulta em ``rodada_consulta``, os números em ``sondagem_consulta`` e o uso
da cota em ``cota_uso``. Nenhum nome, nenhum perfil. O relatório agregado vai
para ``data/``, fora do git, com escrita atômica.

Simulação por padrão: mostra as consultas, as chamadas e quanto da cota
consumiria, sem chamar a API. Só chama com ``--apply``.
"""

from __future__ import annotations

import json
import sqlite3
from collections import Counter
from collections.abc import Callable, Sequence
from dataclasses import dataclass, field

from motim_crawler import regua
from motim_crawler.adaptadores import (
    AdaptadorFonte,
    Consulta,
    ErroConta,
    ErroCota,
    ErroFonte,
    conferir_estrutura,
)
from motim_crawler.banco import tem_lapide
from motim_crawler.brave.cliente import FONTE, ErroDisjuntor, ErroTetoRodada, ResultadoBrave
from motim_crawler.brave.config import ConfigBrave
from motim_crawler.brave.cota import ControleCota, mes_de, usadas_no_mes
from motim_crawler.chave import TIPO_CHAVE_FORTE
# A mesma gravação da série que a descoberta usa.
from motim_crawler.etapas import _serie
from motim_crawler.evidencia import Forca
from motim_crawler.localidade import Lugar, localidade_do_trecho
from motim_crawler.motivos import Motivo
from motim_crawler.papel import Papel
from motim_crawler.registro import ConsultaRegistro, Registro, sincronizar_registro
from motim_crawler.relogio import agora_iso
from motim_crawler.rodada import Contadores, Contexto, Plano, StatusRodada


class ErroSelecao(ValueError):
    """Seleção inválida (consulta ou lista desconhecida, desligada sem --forcar). Nada é gasto."""


@dataclass(frozen=True)
class Selecao:
    consultas: tuple[ConsultaRegistro, ...]
    forcadas: tuple[str, ...]
    pendentes: tuple[str, ...]


def selecionar(registro: Registro, *, lista: str, nomeadas: Sequence[str], amostra: int, forcar: bool,
               pendentes: set[str]) -> Selecao:
    """Escolhe as consultas da sondagem.

    Sem nome: as ligadas da lista, as pendentes primeiro, depois por tier e
    pela ordem do arquivo, até a amostra. Com nome: só as nomeadas. Desligada
    só entra nomeada E com ``forcar``; nomear sozinho não basta.
    """
    if amostra < 1:
        raise ErroSelecao("a amostra precisa ser de pelo menos 1 consulta")
    da_lista = [c for c in registro.consultas if c.lista == lista]
    if not da_lista:
        raise ErroSelecao(f"lista sem consultas no registro: {lista!r}")
    if forcar and not nomeadas:
        raise ErroSelecao("--forcar só vale para consultas nomeadas com --consulta")
    por_id = registro.por_id()
    if nomeadas:
        escolhidas: list[ConsultaRegistro] = []
        for ident in dict.fromkeys(nomeadas):
            consulta = por_id.get(ident)
            if consulta is None:
                raise ErroSelecao(f"consulta desconhecida no registro: {ident!r}")
            if consulta.lista != lista:
                raise ErroSelecao(f"consulta {ident!r} é da lista {consulta.lista!r}, não de {lista!r}")
            if not consulta.enabled and not forcar:
                raise ErroSelecao(f"consulta {ident!r} está desligada ({consulta.motivo_desligada}); "
                                  "só roda com --forcar")
            escolhidas.append(consulta)
    else:
        ordem = {c.id: i for i, c in enumerate(registro.consultas)}
        ligadas = [c for c in da_lista if c.enabled]
        ligadas.sort(key=lambda c: (c.id not in pendentes, c.tier, ordem[c.id]))
        escolhidas = ligadas[:amostra]
    if not escolhidas:
        raise ErroSelecao(f"nenhuma consulta ligada na lista {lista!r}")
    forcadas = tuple(c.id for c in escolhidas if not c.enabled)
    return Selecao(tuple(escolhidas), forcadas, tuple(c.id for c in escolhidas if c.id in pendentes))


@dataclass
class Medida:
    """Os números de uma consulta. Só contagens, sem nome."""

    paginas: int = 0
    resultados: int = 0
    perfis: int = 0
    escola_curso_ligados: int = 0
    escola_curso_soltos: int = 0
    admissiveis: int = 0
    decisor_ou_ponte: int = 0
    ja_no_banco: int = 0
    novos_unicos: int = 0
    exterior: int = 0
    brasil: int = 0
    sem_localidade: int = 0
    lapide: int = 0
    descartados: int = 0
    descartes: Counter[str] = field(default_factory=Counter)


# Fábrica do adaptador: recebe o controle da cota (ligado ao banco da rodada).
FabricaAdaptador = Callable[[ControleCota], AdaptadorFonte]


class Sondagem:
    """Etapa ``sondagem`` (protocolo ``Etapa`` do motor de rodada)."""

    nome = "sondagem"

    def __init__(self, registro: Registro, selecao: Selecao, config: ConfigBrave, teto_chamadas: int,
                 fabrica: FabricaAdaptador | None = None) -> None:
        if teto_chamadas < 1:
            raise ErroSelecao("o teto de chamadas precisa ser de pelo menos 1")
        self.registro = registro
        self.selecao = selecao
        self.config = config
        self.teto = teto_chamadas
        self.fabrica = fabrica
        # Preenchido na execução, para o relatório.
        self.limite_restante: str | None = None

    def parametros(self, lista: str, forcar: bool) -> dict[str, object]:
        return {
            "lista": lista,
            "consultas": [c.id for c in self.selecao.consultas],
            "forcar": forcar,
            "forcadas": list(self.selecao.forcadas),
            "teto_chamadas": self.teto,
            "cota_mensal": self.config.cota_mensal,
            "count_max": self.config.api.count_max,
            "offset_max": self.config.api.offset_max,
            "registro_versao": self.registro.versao,
        }

    def escopo(self, ctx: Contexto) -> str:
        return (f"lista={ctx.parametros.get('lista')};consultas={len(self.selecao.consultas)};"
                f"forcadas={len(self.selecao.forcadas)}")

    # Simulação

    def planejar(self, ctx: Contexto) -> Plano:
        consultas = self.selecao.consultas
        paginas = self.config.api.offset_max + 1
        minimo = min(self.teto, len(consultas))
        maximo = min(self.teto, len(consultas) * paginas)
        mes = mes_de(ctx.relogio)
        usadas = usadas_no_mes(ctx.conn, FONTE, mes)
        restante = max(0, self.config.cota_mensal - usadas)
        linhas = [f"registro versão {self.registro.versao}; {len(consultas)} consulta(s) na amostra"
                  f" ({len(self.selecao.pendentes)} pendente(s) da rodada anterior, que vêm primeiro)."]
        if self.selecao.forcadas:
            linhas.append(f"forçadas (desligadas, rodam só com --forcar): {', '.join(self.selecao.forcadas)}")
        for c in consultas:
            marca = []
            if c.id in self.selecao.pendentes:
                marca.append("pendente")
            if not c.enabled:
                marca.append("desligada, forçada")
            if c.critica:
                marca.append("crítica")
            extra = f" ({', '.join(marca)})" if marca else ""
            linhas.append(f"  [{c.id}] tier {c.tier}{extra}: {c.texto}")
        linhas.append(f"chamadas: de {minimo} a {maximo} (1 a {paginas} página(s) por consulta, "
                      f"teto de {self.teto} nesta sondagem).")
        linhas.append(f"cota do mês {mes}: {usadas} de {self.config.cota_mensal} usada(s), {restante} restante(s).")
        if restante == 0:
            linhas.append("cota do mês esgotada: nenhuma consulta rodaria; todas ficariam pendentes.")
        else:
            consome = min(maximo, restante)
            linhas.append(f"esta sondagem consumiria de {min(minimo, restante)} a {consome} chamada(s), "
                          f"até {100 * consome / restante:.0f}% da cota restante.")
        linhas.append("nenhuma chamada feita (simulação).")
        return Plano(linhas, maximo)

    # Execução

    def executar(self, ctx: Contexto, rodada_id: int, c: Contadores) -> StatusRodada:
        if self.fabrica is None:
            raise RuntimeError("sondagem sem fábrica de adaptador: nada a chamar")
        conn = ctx.conn
        ids = sincronizar_registro(conn, self.registro, agora_iso(ctx.relogio))
        cota = ControleCota(conn, FONTE, self.config.cota_mensal, ctx.relogio)
        adaptador = self.fabrica(cota)
        achados: dict[str, set[int]] = {}
        status = self._consultas(ctx, rodada_id, c, ids, adaptador, achados)
        # Os exclusivos valem também para a rodada parcial: contam só as consultas que mediram.
        _gravar_exclusivos(conn, rodada_id, achados)
        self.limite_restante = getattr(adaptador, "limite_restante", None)
        return status

    def _consultas(self, ctx: Contexto, rodada_id: int, c: Contadores, ids: dict[str, int],
                   adaptador: AdaptadorFonte, achados: dict[str, set[int]]) -> StatusRodada:
        conn = ctx.conn
        novos_na_rodada: set[str] = set()
        parcial = False
        consultas = self.selecao.consultas
        for indice, cr in enumerate(consultas):
            consulta = Consulta(ids[cr.id], cr.fonte, cr.texto, cr.tier)
            try:
                resultado = conferir_estrutura(adaptador.buscar(consulta))
            except ErroConta as exc:
                c.chamadas += exc.chamadas
                c.erros += 1
                _serie(conn, rodada_id, consulta.id, "erro", Motivo.ERRO_API, str(exc), exc.http_status, exc.chamadas)
                return StatusRodada.ABORTADA
            except (ErroCota, ErroTetoRodada, ErroDisjuntor) as exc:
                motivo, porque = _motivo_da_parada(exc)
                c.chamadas += exc.chamadas
                _serie(conn, rodada_id, consulta.id, "pendente", motivo, str(exc), exc.http_status, exc.chamadas)
                c.pendentes += 1
                for resto in consultas[indice + 1:]:
                    _serie(conn, rodada_id, ids[resto.id], "pendente", motivo, porque)
                    c.pendentes += 1
                return StatusRodada.PARCIAL
            except ErroFonte as exc:
                c.chamadas += exc.chamadas
                c.erros += 1
                _serie(conn, rodada_id, consulta.id, "erro", Motivo.ERRO_API, str(exc), exc.http_status, exc.chamadas)
                parcial = True
                continue
            c.chamadas += resultado.chamadas
            medida = self._medir(ctx, consulta.id, resultado, c, achados, novos_na_rodada)
            _gravar_medida(conn, rodada_id, consulta.id, resultado, medida)
        return StatusRodada.PARCIAL if parcial else StatusRodada.OK

    def _medir(self, ctx: Contexto, consulta_id: int, resultado: ResultadoBrave | object, c: Contadores,
               achados: dict[str, set[int]], novos_na_rodada: set[str]) -> Medida:
        conn = ctx.conn
        m = Medida()
        m.paginas = getattr(resultado, "paginas", 1)
        m.resultados = getattr(resultado, "resultados_brutos", len(resultado.itens))  # type: ignore[attr-defined]
        m.descartes.update(getattr(resultado, "descartes", {}))
        m.descartados = sum(m.descartes.values())
        c.buscados += m.resultados
        vistos: set[str] = set()
        for item in resultado.itens:  # type: ignore[attr-defined]
            # A régua da produção, sem cópia.
            av = regua.avaliar_item(item)
            if av.slug is None:
                m.descartados += 1
                m.descartes[Motivo.URL_NAO_PERFIL.value] += 1
                continue
            if av.slug in vistos:
                continue
            vistos.add(av.slug)
            m.perfis += 1
            if av.descarte_identidade is not None:
                m.descartados += 1
                c.descartar(av.descarte_identidade)
                continue
            if av.escola.forca == Forca.FORTE:
                m.escola_curso_ligados += 1
            elif av.escola.forca is not None:
                m.escola_curso_soltos += 1
            if av.papel is not None and av.papel.papel in (Papel.DECISOR, Papel.PONTE):
                m.decisor_ou_ponte += 1
            lugar = localidade_do_trecho(item.trecho).lugar
            if lugar == Lugar.EXTERIOR:
                m.exterior += 1
            elif lugar == Lugar.BRASIL:
                m.brasil += 1
            else:
                m.sem_localidade += 1
            if av.admissivel:
                m.admissiveis += 1
            if tem_lapide(conn, TIPO_CHAVE_FORTE, av.slug, ctx.segredo):
                m.lapide += 1
                m.descartados += 1
                c.descartar(Motivo.LAPIDE)
                continue
            no_banco = conn.execute("SELECT 1 FROM identificadores WHERE tipo = ? AND valor = ?",
                                    (TIPO_CHAVE_FORTE, av.slug)).fetchone() is not None
            if no_banco:
                m.ja_no_banco += 1
                c.duplicados += 1
                continue
            if av.descarte_admissao is not None:
                m.descartados += 1
                c.descartar(av.descarte_admissao)
                continue
            achados.setdefault(av.slug, set()).add(consulta_id)
            if av.slug not in novos_na_rodada:
                novos_na_rodada.add(av.slug)
                m.novos_unicos += 1
                c.novos += 1
        return m


def _motivo_da_parada(exc: ErroFonte) -> tuple[Motivo, str]:
    if isinstance(exc, ErroTetoRodada):
        return Motivo.ADIADO_POR_TETO, "teto de chamadas da sondagem atingido antes desta consulta"
    if isinstance(exc, ErroDisjuntor):
        return Motivo.ERRO_API, "disjuntor aberto antes desta consulta"
    return Motivo.COTA, "cota esgotada antes desta consulta"


def _gravar_medida(conn: sqlite3.Connection, rodada_id: int, consulta_id: int, resultado: object,
                   m: Medida) -> None:
    parada = getattr(resultado, "parada", "fim")
    conn.execute("BEGIN")
    try:
        _serie(conn, rodada_id, consulta_id, "ok", None, None, getattr(resultado, "http_status", 200),
               getattr(resultado, "chamadas", 0), m.resultados, m.novos_unicos, m.ja_no_banco, m.descartados)
        conn.execute(
            """
            INSERT INTO sondagem_consulta (rodada_id, consulta_id, paginas, resultados, perfis, escola_curso_ligados,
                                           escola_curso_soltos, admissiveis, decisor_ou_ponte, ja_no_banco,
                                           novos_unicos, exterior, brasil, sem_localidade, lapide, saturada, parada,
                                           descartes, consulta_enviada)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            (rodada_id, consulta_id, m.paginas, m.resultados, m.perfis, m.escola_curso_ligados, m.escola_curso_soltos,
             m.admissiveis, m.decisor_ou_ponte, m.ja_no_banco, m.novos_unicos, m.exterior, m.brasil,
             m.sem_localidade, m.lapide, int(parada == "teto"), parada,
             json.dumps(dict(sorted(m.descartes.items()))), getattr(resultado, "consulta_enviada", "") or "-"),
        )
        conn.execute("COMMIT")
    except BaseException:
        if conn.in_transaction:
            conn.execute("ROLLBACK")
        raise


def _gravar_exclusivos(conn: sqlite3.Connection, rodada_id: int, achados: dict[str, set[int]]) -> None:
    """Deixa um de fora: quantos novos admissíveis só esta consulta trouxe na rodada."""
    por_consulta = Counter(next(iter(ids)) for ids in achados.values() if len(ids) == 1)
    conn.execute("BEGIN")
    for consulta_id, n in por_consulta.items():
        conn.execute("UPDATE sondagem_consulta SET exclusivos = ? WHERE rodada_id = ? AND consulta_id = ?",
                     (n, rodada_id, consulta_id))
    conn.execute("COMMIT")


# Relatório agregado (sem nomes)

def relatorio_markdown(conn: sqlite3.Connection, rodada_id: int, resumo: str, *, cota_mensal: int,
                       limite_restante: str | None) -> str:
    rodada = conn.execute("SELECT iniciada_em, parametros FROM rodadas WHERE id = ?", (rodada_id,)).fetchone()
    parametros = json.loads(rodada["parametros"])
    mes = rodada["iniciada_em"][:7]
    usadas = usadas_no_mes(conn, FONTE, mes)
    linhas = [resumo.rstrip(), "", "## Sondagem da F0", "",
              "Números agregados, sem nome. Contagem de consulta saturada é piso (truncada), nunca volume.", ""]
    linhas += [
        f"- Registro versão {parametros.get('registro_versao')}; lista {parametros.get('lista')}",
        f"- Teto da sondagem: {parametros.get('teto_chamadas')} chamada(s); count {parametros.get('count_max')}, "
        f"offset até {parametros.get('offset_max')} (provisórios, a conferir na documentação da Brave)",
        f"- Forçadas: {', '.join(parametros.get('forcadas') or []) or 'nenhuma'}",
        f"- Cota do mês {mes}: {usadas} de {cota_mensal} usada(s), {max(0, cota_mensal - usadas)} restante(s) "
        "(cota provisória, a conferir no plano)",
        f"- Limite informado pela Brave (X-RateLimit-Remaining): {limite_restante or 'não informado'}",
        "",
        "| consulta | status | chamadas | páginas | resultados | perfis | escola e curso ligados | soltos | "
        "admissíveis | decisor ou ponte | já no banco | novos únicos | exclusivos | exterior | Brasil | "
        "sem localidade | saturada |",
        "|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|",
    ]
    serie = conn.execute(
        """
        SELECT c.registro_id, rc.status, rc.motivo, rc.detalhe, rc.chamadas, s.*
          FROM rodada_consulta rc
          JOIN consultas c ON c.id = rc.consulta_id
          LEFT JOIN sondagem_consulta s ON s.rodada_id = rc.rodada_id AND s.consulta_id = rc.consulta_id
         WHERE rc.rodada_id = ?
         ORDER BY rc.rowid
        """, (rodada_id,)).fetchall()
    totais: Counter[str] = Counter()
    campos = ("paginas", "resultados", "perfis", "escola_curso_ligados", "escola_curso_soltos", "admissiveis",
              "decisor_ou_ponte", "ja_no_banco", "novos_unicos", "exclusivos", "exterior", "brasil", "sem_localidade")
    paradas: list[str] = []
    for linha in serie:
        status = linha["status"] + (f" ({linha['motivo']})" if linha["motivo"] else "")
        totais["chamadas"] += linha["chamadas"]
        if linha["paginas"] is None:
            celulas = ["-"] * len(campos) + ["-"]
            if linha["detalhe"]:
                paradas.append(f"- {linha['registro_id']}: {status}: {linha['detalhe']}")
        else:
            for campo in campos:
                totais[campo] += linha[campo]
            celulas = [str(linha[campo]) for campo in campos] + [
                "sim" if linha["saturada"] else ("não" if linha["parada"] == "fim" else linha["parada"])]
        linhas.append(f"| {linha['registro_id']} | {status} | {linha['chamadas']} | " + " | ".join(celulas) + " |")
    linhas.append(f"| total | | {totais['chamadas']} | " + " | ".join(str(totais[c]) for c in campos) + " | |")
    if paradas:
        linhas += ["", "Consultas que não mediram (ficam para a próxima sondagem, que começa por elas):", ""] + paradas
    linhas += ["", "Novos únicos: admissíveis fora do banco, na primeira consulta que os trouxe nesta rodada "
               "(depende da ordem). Exclusivos: admissíveis fora do banco que só esta consulta trouxe.",
               "Exterior e Brasil: pelo campo de localidade do trecho (listas em hipótese)."]
    return "\n".join(linhas) + "\n"
