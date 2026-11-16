"""Etapa 2 do pipeline (passo 3 das fases): enriquecimento, de candidato para em_analise.

Regras primeiro, o caro só depois, e só para quem precisa:

1. O barato antes do caro: exclusão (pessoa ou empresa) e lápide são
   conferidas na entrada. Quem tem uma delas não abre página, não vai à IA
   nem ao Apollo; as regras sobre o que já está guardado rodam igual.
2. Página fora do LinkedIn, por GET simples (``paginas``), só para as URLs
   que já estão nas evidências da pessoa. O que a página prova vira evidência
   com o trecho literal, a URL e a data, da fonte ``pagina_web`` (força fraca).
   Desligada na configuração até a F0 (decisão 27 de 15/11/2026): a CLI não
   cria o cliente e marca ``"paginas": PAGINAS_DESLIGADAS`` nos parâmetros.
3. Regras sobre todos os trechos (``formacao``, ``pais``, ``papel``): escola,
   curso, unidade e ano só com o termo literal; papel e época derivados; país
   como rótulo ISO; nível por regra, com a pós gravada como formação que não
   qualifica (motivo ``so_pos``).
4. IA só no ambíguo (``ia``): a cláusula com escola e curso soltos, de fonte
   que permite IA, sem cara de injeção, e só se a regra não achou a graduação.
   A resposta crua é gravada antes de qualquer campo derivado dela.
5. Setor e porte pelo Apollo sem crédito (``apollo``), quando ligado.

O critério de saída é ``CRITERIO_EM_ANALISE``. Abaixo dele a pessoa continua
candidato e soma uma tentativa; no teto (``TETO_TENTATIVAS_ENRIQUECIMENTO``)
vai para a_confirmar com ``MOTIVO_NO_TETO``. Erro de fonte ou de IA não soma
tentativa: falha de infraestrutura não vira veto.

Só pós (decisão 26 de 15/11/2026): quem tem pós, mestrado, doutorado ou LL.M.
na Faculdade de Direito da USP provada (cláusula ligada pela regra, ou
conferida da IA), sem a graduação, é descartado com ``so_pos`` e fica a
lápide das chaves dele, para não ser redescoberto. É o único descarte daqui,
e só sem dúvida pendente (``so_pos_provada``): cláusula ambígua sem resposta
válida da IA, escola e curso em cláusulas diferentes, erro de fonte ou de IA
e teto de chamadas deixam a pessoa como candidato, porque a graduação ainda
pode aparecer. Sem o segredo da lápide, o descarte não acontece (erro).

Os serviços (cliente de páginas, de IA e do Apollo) chegam pelo mapa de
adaptadores do contexto, nas chaves ``pagina_web``, ``ia`` e ``apollo``. A
CLI monta o cliente da IA (``ia.ClienteAnthropic``, com o modelo de
``config/ia.toml``) quando ``MOTIM_ANTHROPIC_TOKEN`` está definido; sem a
chave, a etapa roda sem IA, o ambíguo fica pendente e a rodada grava
``"ia": IA_SEM_CHAVE``.
Página e Apollo são fontes: desligadas, só rodam quando nomeadas em
``--fonte``. A simulação (``planejar``) nunca chama nenhum deles.
"""

from __future__ import annotations

import hashlib
import json
from collections import Counter
from collections.abc import Mapping
from dataclasses import dataclass, field
from types import MappingProxyType
from urllib.parse import urlsplit

from motim_crawler import VERSAO_REGRAS
from motim_crawler.apollo import (
    FONTE_APOLLO,
    BuscaEmpresasApollo,
    ErroApolloConta,
    ErroApolloCota,
    ErroApolloTransitorio,
    setor_e_porte,
)
from motim_crawler.banco import Conexao, gravar_lapides_da_pessoa, mesclar_na_rodada, tem_lapide, transacao
from motim_crawler.formacao import Formacao, Nivel, avaliar_formacao, epoca
from motim_crawler.ia import ClienteIA, Desfecho as DesfechoIA, avaliar_com_ia, parece_injecao
from motim_crawler.motivos import Motivo
from motim_crawler.normalizacao import normalizar_empresa, normalizar_regra
from motim_crawler.paginas.cliente import FONTE_PAGINA, ClientePaginas, Desfecho as DesfechoPagina, host_e_linkedin
from motim_crawler.paginas.extrator import bloco_do_nome, pessoa_do_nome
from motim_crawler.pais import pais_do_trecho
from motim_crawler.papel import Papel, classificar_papel
from motim_crawler.relogio import agora_iso
from motim_crawler.rodada import Contadores, Contexto, Plano, StatusRodada
from motim_crawler.termos import casa

# Critério de saída para em_analise (hipótese, a revisar depois da F0, como os
# campos mínimos da fila): a graduação em Direito na USP provada por uma
# cláusula literal, pela regra ou pela IA conferida. Unidade, ano, papel e país
# não entram: o gate (passo 4) cobra o que faltar.
CRITERIO_EM_ANALISE: Mapping[str, str] = MappingProxyType(
    {"escola": "usp", "curso": "direito", "nivel": Nivel.GRADUACAO.value})

# Avaliações abaixo do critério até a pessoa ir para a_confirmar (hipótese).
TETO_TENTATIVAS_ENRIQUECIMENTO = 3

# No teto, falta a graduação em Direito provada: é o "falta curso" do gate.
MOTIVO_NO_TETO = Motivo.FALTA_CURSO

# Só pós provada, sem graduação (decisão 26): descarte com lápide.
MOTIVO_SO_POS = Motivo.SO_POS
DESFECHO_SO_POS = "descartado_" + MOTIVO_SO_POS.value

# Cláusulas ambíguas de uma pessoa que podem ir à IA numa rodada.
MAX_TRECHOS_IA_POR_PESSOA = 2

TETO_CHAMADAS_PADRAO = 100

FORCA_PAGINA = "fraca"

# Marca nos parâmetros da rodada quando a busca de páginas está desligada na
# configuração (config/paginas.toml, decisão 27).
PAGINAS_DESLIGADAS = "desligada_na_configuracao"

# Marca nos parâmetros e no resultado da rodada quando a CLI não montou o
# cliente da IA porque MOTIM_ANTHROPIC_TOKEN não está definido: a etapa roda
# sem IA e o caso ambíguo fica pendente, sem erro.
IA_SEM_CHAVE = "sem_chave"
_PROVAS_LIDAS = ("escola_curso", "escola", "curso", "unidade", "ano", "cargo", "empresa")


# Desfechos da página que deixam a avaliação da pessoa incompleta.
INCOMPLETAS = frozenset({DesfechoPagina.ERRO, DesfechoPagina.BLOQUEADA, DesfechoPagina.FONTE_DESLIGADA,
                         DesfechoPagina.TETO})


class ErroDeConta(Exception):
    """Erro de conta da IA ou do Apollo: a rodada para (como nas outras fontes)."""


@dataclass(frozen=True)
class Trecho:
    texto: str
    fonte: str
    url: str | None
    ia_permitida: bool
    evidencia_id: int | None = None


@dataclass(frozen=True)
class CampoAvaliado:
    estado: str
    valor: str | None = None
    termo: str | None = None
    origem: str = "regra"
    motivo: str | None = None


def _coberto(valor: str, termo: str | None, origem: str = "regra") -> CampoAvaliado:
    return CampoAvaliado("coberto", valor, termo, origem)


def _nao_coberto(motivo: str, origem: str = "regra") -> CampoAvaliado:
    return CampoAvaliado("nao_coberto", None, None, origem, motivo)


def _erro(motivo: str, origem: str) -> CampoAvaliado:
    return CampoAvaliado("erro", None, None, origem, motivo)


@dataclass
class FormacaoAchada:
    formacao: Formacao
    trecho: Trecho
    origem: str = "regra"
    # Termos da IA conferidos no trecho, quando a origem é a IA.
    termos_ia: Mapping[str, str] = field(default_factory=dict)


@dataclass
class AvaliacaoPessoa:
    formacoes: list[FormacaoAchada] = field(default_factory=list)
    ambiguas: list[FormacaoAchada] = field(default_factory=list)
    empregadora: bool = False
    separadas: bool = False
    injecoes: int = 0
    paises: dict[str, str] = field(default_factory=dict)


def criterio_atingido(campos: Mapping[str, CampoAvaliado]) -> bool:
    return all(campos.get(c) is not None and campos[c].valor == v for c, v in CRITERIO_EM_ANALISE.items())


def avaliar_trechos(trechos: list[Trecho], *, ano_atual: int) -> AvaliacaoPessoa:
    """As regras sobre todos os trechos da pessoa. Pura: sem banco nem rede."""
    a = AvaliacaoPessoa()
    for trecho in trechos:
        resultado = avaliar_formacao(trecho.texto, ano_atual=ano_atual)
        a.empregadora = a.empregadora or resultado.empregadora
        a.separadas = a.separadas or resultado.separadas
        for f in resultado.formacoes:
            if parece_injecao(f.clausula):
                a.injecoes += 1
                continue
            a.formacoes.append(FormacaoAchada(f, trecho))
        for f in resultado.ambiguas:
            if parece_injecao(f.clausula):
                a.injecoes += 1
                continue
            a.ambiguas.append(FormacaoAchada(f, trecho))
        pais = pais_do_trecho(trecho.texto)
        if pais is not None:
            a.paises.setdefault(pais.iso, pais.termo)
    return a


def _termo_no_trecho(termo: str | None, texto: str) -> bool:
    return bool(termo) and casa(termo, normalizar_regra(texto))


def campos_da_formacao(a: AvaliacaoPessoa, *, erro_ia: str | None, ambiguo_sem_ia: bool) -> dict[str, CampoAvaliado]:
    """Escola, curso, nível, unidade, ano e época a partir das formações achadas."""
    graduacao = next((f for f in a.formacoes if f.formacao.qualifica), None)
    pos = next((f for f in a.formacoes if not f.formacao.qualifica), None)
    campos: dict[str, CampoAvaliado] = {}
    escolhida = graduacao or pos
    if escolhida is not None:
        f, origem = escolhida.formacao, escolhida.origem
        termos = escolhida.termos_ia or {"escola": f.escola_termo, "curso": f.curso_termo}
        # Literal de verdade: o termo tem de estar na cláusula (segunda barreira).
        for campo, valor in (("escola", "usp"), ("curso", "direito")):
            termo = termos.get(campo)
            campos[campo] = (_coberto(valor, termo, origem) if _termo_no_trecho(termo, f.clausula)
                             else _nao_coberto("termo literal ausente da cláusula", origem))
        campos["nivel"] = _coberto(f.nivel.value, escolhida.termos_ia.get("nivel") or f.nivel_termo, origem)
        if f.unidade and _termo_no_trecho(f.unidade_termo, f.clausula):
            campos["unidade"] = _coberto(f.unidade, f.unidade_termo, origem)
        else:
            campos["unidade"] = _nao_coberto("sem unidade no trecho", origem)
        if f.ano is not None and _termo_no_trecho(str(f.ano), f.clausula):
            campos["ano"] = _coberto(str(f.ano), str(f.ano), origem)
        else:
            campos["ano"] = _nao_coberto(f.motivo_ano or "sem ano no trecho", origem)
    else:
        if erro_ia:
            motivo, estado = erro_ia, "erro"
        elif a.empregadora:
            motivo, estado = "a USP aparece como empregadora", "nao_coberto"
        elif a.separadas:
            motivo, estado = "escola e curso em cláusulas diferentes", "nao_coberto"
        elif a.ambiguas and ambiguo_sem_ia:
            motivo, estado = "ambíguo, sem IA disponível", "nao_coberto"
        elif a.ambiguas:
            motivo, estado = "ambíguo, a IA não cobriu", "nao_coberto"
        else:
            motivo, estado = "sem escola e curso no trecho", "nao_coberto"
        origem = "ia" if erro_ia else "regra"
        for campo in ("escola", "curso", "nivel", "unidade", "ano"):
            campos[campo] = _erro(motivo, origem) if estado == "erro" else _nao_coberto(motivo, origem)
    ano = campos["ano"]
    campos["epoca"] = (_coberto(epoca(int(ano.valor)), ano.valor, "derivado") if ano.valor
                       else _nao_coberto("sem ano", "derivado"))
    return campos


def pos_provada(achada: FormacaoAchada) -> bool:
    """Pós (ou mestrado, doutorado, LL.M.) na USP em Direito, com o par ligado ou conferida da IA."""
    return not achada.formacao.qualifica and (achada.formacao.ligada or achada.origem == "ia")


def so_pos_provada(a: AvaliacaoPessoa, *, ambiguas_respondidas: int) -> bool:
    """Só pós provada e nenhuma dúvida sobre a graduação (decisão 26). Pura.

    Dúvida: cláusula ambígua sem resposta válida da IA (inclusive sem IA, ou
    além do limite por pessoa) e escola e curso em cláusulas diferentes. Erro
    de fonte, de IA e o teto de chamadas são conferidos por quem chama.
    """
    if any(f.formacao.qualifica for f in a.formacoes):
        return False
    if a.separadas or len(a.ambiguas) > ambiguas_respondidas:
        return False
    return any(pos_provada(f) for f in a.formacoes)


def campo_papel(cargo: str | None) -> CampoAvaliado:
    classificacao = classificar_papel(cargo)
    if classificacao.papel == Papel.INDEFINIDO:
        return _nao_coberto("sem cargo classificável", "derivado")
    return _coberto(classificacao.papel.value, classificacao.termo, "derivado")


def campo_pais(a: AvaliacaoPessoa) -> CampoAvaliado:
    if not a.paises:
        return _nao_coberto("sem localidade no trecho")
    if len(a.paises) > 1:
        return _nao_coberto("países em conflito nos trechos")
    iso, termo = next(iter(a.paises.items()))
    return _coberto(iso, termo)


# Banco

@dataclass(frozen=True)
class Pessoa:
    id: int
    nome: str | None
    cargo: str | None
    empresa: str | None


def _candidatos(conn: Conexao, lista: str) -> list[Pessoa]:
    linhas = conn.execute(
        """
        SELECT p.id, p.nome, p.cargo, p.empresa
          FROM pessoas p
          JOIN pessoa_lista pl ON pl.pessoa_id = p.id
          JOIN listas l ON l.id = pl.lista_id AND l.codigo = ?
         WHERE p.status = 'candidato' AND p.mesclada_em IS NULL
         ORDER BY p.id
        """, (lista,)).fetchall()
    return [Pessoa(r["id"], r["nome"], r["cargo"], r["empresa"]) for r in linhas]


def _trechos_guardados(conn: Conexao, pessoa_id: int) -> list[Trecho]:
    marcadores = ", ".join("?" for _ in _PROVAS_LIDAS)
    linhas = conn.execute(
        f"""
        SELECT e.id, e.fonte, e.url, e.trecho, f.ia_permitida
          FROM evidencias e JOIN fontes f ON f.codigo = e.fonte
         WHERE e.pessoa_id = ? AND e.prova IN ({marcadores})
         ORDER BY e.id
        """, (pessoa_id, *_PROVAS_LIDAS)).fetchall()
    return [Trecho(r["trecho"], r["fonte"], r["url"], bool(r["ia_permitida"]), r["id"]) for r in linhas]


def _urls_para_abrir(conn: Conexao, pessoa_id: int, trechos: list[Trecho]) -> list[str]:
    ja_lidas = {r[0] for r in conn.execute(
        "SELECT DISTINCT url FROM evidencias WHERE pessoa_id = ? AND fonte = ? AND url IS NOT NULL",
        (pessoa_id, FONTE_PAGINA))}
    urls: list[str] = []
    for t in trechos:
        if not t.url or t.fonte == FONTE_PAGINA or t.url in ja_lidas or t.url in urls:
            continue
        host = (urlsplit(t.url).hostname or "").lower()
        if host and not host_e_linkedin(host):
            urls.append(t.url)
    return urls


def _excluida_ou_lapide(conn: Conexao, pessoa: Pessoa, segredo: bytes | None) -> bool:
    chave_empresa = normalizar_empresa(pessoa.empresa)
    excluida = conn.execute(
        """
        SELECT 1 FROM exclusoes WHERE tipo = 'pessoa' AND pessoa_id = ?
        UNION ALL
        SELECT 1 FROM exclusoes
         WHERE tipo = 'empresa'
           AND ((? IS NOT NULL AND empresa = ?) OR (? IS NOT NULL AND empresa_chave = ?))
        LIMIT 1
        """, (pessoa.id, pessoa.empresa, pessoa.empresa, chave_empresa, chave_empresa)).fetchone()
    if excluida:
        return True
    for tipo, valor in conn.execute("SELECT tipo, valor FROM identificadores WHERE pessoa_id = ?", (pessoa.id,)):
        if tem_lapide(conn, tipo, valor, segredo):
            return True
    return False


def _fonte_ligada(conn: Conexao, codigo: str, nomeada: object) -> bool:
    linha = conn.execute("SELECT enabled FROM fontes WHERE codigo = ?", (codigo,)).fetchone()
    return bool(linha and linha[0]) or nomeada == codigo


def _ref(prefixo: str, texto: str) -> str:
    return f"{prefixo}:{hashlib.sha256(texto.encode('utf-8')).hexdigest()[:16]}"


def _gravar_evidencia(conn: Conexao, pessoa_id: int, rodada_id: int, url: str, trecho: str, prova: str,
                      termo: str | None, ref: str, agora: str) -> int | None:
    cursor = conn.execute(
        """
        INSERT INTO evidencias
            (pessoa_id, fonte, rodada_id, url, dominio, trecho, prova, forca, termo, coletada_em, versao_regras,
             ref_origem)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT (chave_dedup) DO NOTHING
        RETURNING id
        """,
        (pessoa_id, FONTE_PAGINA, rodada_id, url, (urlsplit(url).hostname or "").lower() or None, trecho, prova,
         FORCA_PAGINA, termo, agora, VERSAO_REGRAS, ref),
    )
    linha = cursor.fetchone()
    return int(linha[0]) if linha is not None else None


@dataclass
class Servicos:
    paginas: ClientePaginas | None = None
    ia: ClienteIA | None = None
    apollo: BuscaEmpresasApollo | None = None
    # A fonte parou na rodada (cota ou bloqueio): não se chama mais.
    apollo_parado: str | None = None


def _servicos(ctx: Contexto) -> Servicos:
    fonte = ctx.parametros.get("fonte")
    # Desligada na configuração (decisão 27): nem um cliente injetado é usado.
    paginas = None if ctx.parametros.get("paginas") == PAGINAS_DESLIGADAS else ctx.adaptadores.get(FONTE_PAGINA)
    apollo = ctx.adaptadores.get(FONTE_APOLLO)
    return Servicos(
        paginas=paginas if paginas is not None and _fonte_ligada(ctx.conn, FONTE_PAGINA, fonte) else None,  # type: ignore[arg-type]
        ia=ctx.adaptadores.get("ia"),  # type: ignore[arg-type]
        apollo=apollo if apollo is not None and _fonte_ligada(ctx.conn, FONTE_APOLLO, fonte) else None,  # type: ignore[arg-type]
    )


def _situacao_paginas(ctx: Contexto, servicos: Servicos) -> str:
    if ctx.parametros.get("paginas") == PAGINAS_DESLIGADAS:
        return "busca de páginas desligada na configuração (decisão 27, até a F0)."
    if servicos.paginas:
        return "seriam pedidas (GET simples, robots.txt antes)."
    return "fonte pagina_web desligada."


def _situacao_ia(ctx: Contexto, servicos: Servicos) -> str:
    if servicos.ia:
        return f"iriam à IA ({getattr(servicos.ia, 'modelo', None)})."
    if ctx.parametros.get("ia") == IA_SEM_CHAVE:
        return "sem a chave da IA (MOTIM_ANTHROPIC_TOKEN), ficariam pendentes, abaixo do critério."
    return "sem cliente de IA, ficariam abaixo."


class Enriquecimento:
    nome = "enriquecimento"

    def escopo(self, ctx: Contexto) -> str:
        fonte = ctx.parametros.get("fonte")
        return f"lista={ctx.parametros.get('lista', 'direito_usp')};fonte={fonte or 'regras'}"

    def _teto(self, ctx: Contexto) -> int:
        return int(ctx.parametros.get("teto_chamadas") or TETO_CHAMADAS_PADRAO)

    def planejar(self, ctx: Contexto) -> Plano:
        """Simulação: lê o banco e roda só as regras puras. Nenhuma chamada."""
        lista = str(ctx.parametros.get("lista", "direito_usp"))
        servicos = _servicos(ctx)
        ano = ctx.relogio().year
        candidatos = _candidatos(ctx.conn, lista)
        pelas_regras = ambiguos = urls = so_pos = 0
        for pessoa in candidatos:
            trechos = _trechos_guardados(ctx.conn, pessoa.id)
            a = avaliar_trechos(trechos, ano_atual=ano)
            if any(f.formacao.qualifica for f in a.formacoes):
                pelas_regras += 1
            elif so_pos_provada(a, ambiguas_respondidas=0):
                so_pos += 1
            elif any(f.trecho.ia_permitida for f in a.ambiguas):
                ambiguos += 1
            urls += len(_urls_para_abrir(ctx.conn, pessoa.id, trechos))
        estimadas = (urls if servicos.paginas else 0) + (ambiguos if servicos.ia else 0)
        teto = self._teto(ctx)
        linhas = [
            f"{len(candidatos)} candidato(s) na lista {lista}; critério de saída: graduação em Direito na USP "
            f"provada no trecho; teto de {TETO_TENTATIVAS_ENRIQUECIMENTO} tentativa(s).",
            f"{pelas_regras} atingiriam o critério só pelas regras guardadas.",
            f"{so_pos} com só pós provada, sem dúvida: seriam descartados com so_pos e lápide (decisão 26).",
            f"{ambiguos} com trecho ambíguo: " + _situacao_ia(ctx, servicos),
            f"{urls} URL(s) fora do LinkedIn por abrir: " + _situacao_paginas(ctx, servicos),
            f"Apollo (setor e porte): {'ligado' if servicos.apollo else 'desligado'}.",
            f"Chamadas estimadas: {min(estimadas, teto)} de teto {teto} (simulado, nenhuma chamada feita).",
        ]
        return Plano(linhas, min(estimadas, teto))

    def executar(self, ctx: Contexto, rodada_id: int, c: Contadores) -> StatusRodada:
        conn = ctx.conn
        lista = str(ctx.parametros.get("lista", "direito_usp"))
        if conn.execute("SELECT 1 FROM listas WHERE codigo = ?", (lista,)).fetchone() is None:
            raise ValueError(f"lista desconhecida: {lista}")
        servicos = _servicos(ctx)
        teto = self._teto(ctx)
        m: Counter[str] = Counter()
        status = StatusRodada.OK
        erro_de_conta: str | None = None
        try:
            for pessoa in _candidatos(conn, lista):
                c.buscados += 1
                desfecho = self._enriquecer(ctx, rodada_id, pessoa, servicos, c, m, teto)
                m[f"desfecho_{desfecho}"] += 1
        except ErroDeConta as exc:
            erro_de_conta = str(exc)
            status = StatusRodada.ABORTADA
        finally:
            self._registrar(conn, rodada_id, c, m, servicos, erro_de_conta,
                            ctx.parametros.get("paginas") == PAGINAS_DESLIGADAS, ctx.parametros)
        if status == StatusRodada.ABORTADA:
            return status
        if c.erros or c.pendentes or (servicos.paginas and servicos.paginas.desligada) or servicos.apollo_parado:
            return StatusRodada.PARCIAL
        return StatusRodada.OK

    def _registrar(self, conn: Conexao, rodada_id: int, c: Contadores, m: Counter[str],
                   servicos: Servicos, erro_de_conta: str | None, paginas_desligadas: bool = False,
                   parametros: Mapping[str, object] | None = None) -> None:
        avaliadas = c.buscados
        foram = m["foram_a_ia"]
        resultado: dict[str, object] = {k: v for k, v in sorted(m.items())}
        resultado["pessoas_avaliadas"] = avaliadas
        resultado["foram_a_ia"] = foram
        parametros = parametros or {}
        if servicos.ia is not None:
            resultado["ia_modelo"] = getattr(servicos.ia, "modelo", None)
            if parametros.get("ia_modelo_selo"):
                resultado["ia_modelo_selo"] = parametros["ia_modelo_selo"]
            resultado["ia_tokens_entrada"] = m["ia_tokens_entrada"]
            resultado["ia_tokens_saida"] = m["ia_tokens_saida"]
        elif parametros.get("ia"):
            # Por que a rodada rodou sem IA (sem a chave): fica gravado.
            resultado["ia"] = parametros["ia"]
        resultado["fracao_ia"] = f"{foram}/{avaliadas}" + (f" ({100 * foram / avaliadas:.1f}%)" if avaliadas else "")
        if paginas_desligadas:
            resultado["paginas"] = PAGINAS_DESLIGADAS
        if servicos.paginas is not None:
            resultado["paginas_pedidas"] = servicos.paginas.paginas
            resultado["paginas_bytes"] = servicos.paginas.bytes_lidos
            if servicos.paginas.desligada:
                resultado["fonte_pagina_desligada"] = servicos.paginas.desligada
        if servicos.apollo_parado:
            resultado["fonte_apollo_parada"] = servicos.apollo_parado
        if erro_de_conta:
            resultado["erro_de_conta"] = erro_de_conta
        mesclar_na_rodada(conn, rodada_id, {"resultado": json.dumps(resultado, ensure_ascii=False, sort_keys=True)})

    def _ler_paginas(self, ctx: Contexto, rodada_id: int, pessoa: Pessoa, urls: list[str], servicos: Servicos,
                     c: Contadores, m: Counter[str], teto: int) -> tuple[list[Trecho], bool, bool]:
        """Abre as páginas, grava o que provam e devolve os blocos, se houve erro e se o teto cortou."""
        cliente = servicos.paginas
        assert cliente is not None
        conn = ctx.conn
        novos: list[Trecho] = []
        erro = adiada = False
        for url in urls:
            if c.chamadas >= teto:
                m["paginas_adiadas_por_teto"] += 1
                adiada = True
                break
            antes = cliente.pedidos
            resultado = cliente.ler(url)
            c.chamadas += cliente.pedidos - antes
            m[f"pagina_{resultado.desfecho.value}"] += 1
            # Erro, bloqueio e teto deixam a avaliação incompleta: a pessoa não
            # gasta tentativa. Robots, redirecionamento, 404 e recusa são resposta.
            if resultado.desfecho in INCOMPLETAS:
                erro = True
                continue
            if resultado.desfecho != DesfechoPagina.LIDA or resultado.conteudo is None:
                continue
            agora = agora_iso(ctx.relogio)
            with transacao(conn):
                if resultado.confia_jsonld and pessoa.nome:
                    pessoa_ld = pessoa_do_nome(resultado.conteudo, pessoa.nome)
                    if pessoa_ld is not None:
                        m["pagina_jsonld_person"] += 1
                        for alumni in pessoa_ld.alumni:
                            trecho = f"alumniOf: {alumni}"
                            novos.append(Trecho(trecho, FONTE_PAGINA, url, True))
                            if avaliar_formacao(alumni, ano_atual=ctx.relogio().year).graduacao is not None:
                                _gravar_evidencia(conn, pessoa.id, rodada_id, url, trecho, "escola_curso", alumni,
                                                  _ref("jsonld", trecho), agora)
                        for cargo in pessoa_ld.cargos:
                            _gravar_evidencia(conn, pessoa.id, rodada_id, url, f"jobTitle: {cargo}", "cargo", cargo,
                                              _ref("jsonld", cargo), agora)
                        for empresa in pessoa_ld.empregadores:
                            _gravar_evidencia(conn, pessoa.id, rodada_id, url, f"worksFor: {empresa}", "empresa",
                                              empresa, _ref("jsonld", empresa), agora)
                bloco = bloco_do_nome(resultado.conteudo, pessoa.nome) if pessoa.nome else None
                if bloco is None:
                    m["pagina_sem_o_nome"] += 1
                else:
                    novos.append(Trecho(bloco, FONTE_PAGINA, url, True))
                    for f in avaliar_formacao(bloco, ano_atual=ctx.relogio().year).formacoes:
                        if f.qualifica and not parece_injecao(f.clausula):
                            _gravar_evidencia(conn, pessoa.id, rodada_id, url, f.clausula, "escola_curso",
                                              f.escola_termo, _ref("texto", f.clausula), agora)
        return novos, erro, adiada

    def _perguntar_ia(self, ctx: Contexto, rodada_id: int, pessoa: Pessoa, a: AvaliacaoPessoa, cliente: ClienteIA,
                      c: Contadores, m: Counter[str], teto: int) -> tuple[str | None, bool, int]:
        """Manda as cláusulas ambíguas à IA.

        Devolve o motivo do erro, se houve, se o teto cortou e quantas
        cláusulas tiveram resposta válida.
        """
        conn = ctx.conn
        candidatas = [f for f in a.ambiguas if f.trecho.ia_permitida][:MAX_TRECHOS_IA_POR_PESSOA]
        if not candidatas:
            m["ambiguo_de_fonte_sem_ia"] += 1
            return None, False, 0
        erro: str | None = None
        adiada = False
        respondidas = 0
        for indice, achada in enumerate(candidatas):
            if c.chamadas >= teto:
                m["ia_adiada_por_teto"] += 1
                adiada = True
                break
            if indice == 0:
                m["foram_a_ia"] += 1
            clausula = achada.formacao.clausula
            c.chamadas += 1
            resposta, _pedido, resultado = avaliar_com_ia(cliente, clausula, pessoa.nome,
                                                          ano_atual=ctx.relogio().year)
            # A resposta crua é gravada ANTES de qualquer campo derivado.
            with transacao(conn):
                resposta_id = int(conn.execute(
                    "INSERT INTO respostas_ia (pessoa_id, rodada_id, evidencia_id, desfecho, resposta_bruta, modelo, "
                    "tokens_entrada, tokens_saida, criada_em) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?) RETURNING id",
                    (pessoa.id, rodada_id, achada.trecho.evidencia_id, resposta.desfecho.value, resposta.corpo,
                     getattr(cliente, "modelo", None), resposta.tokens_entrada, resposta.tokens_saida,
                     agora_iso(ctx.relogio))).fetchone()[0])
            # Custo por rodada (decisão 25): os tokens que o provedor informou.
            for chave, valor in (("ia_tokens_entrada", resposta.tokens_entrada),
                                 ("ia_tokens_saida", resposta.tokens_saida)):
                if valor:
                    m[chave] += valor
            m[f"ia_{resultado.desfecho.value}"] += 1
            if resultado.desfecho in (DesfechoIA.VALIDA, DesfechoIA.INVALIDA):
                conn.execute("UPDATE respostas_ia SET desfecho = ? WHERE id = ?", (resultado.desfecho.value, resposta_id))
            if resultado.desfecho == DesfechoIA.ERRO_CONTA:
                raise ErroDeConta("erro de conta da IA")
            if resultado.desfecho in (DesfechoIA.TRANSITORIO, DesfechoIA.TRUNCADA):
                erro = resultado.motivo
                continue
            if resultado.desfecho != DesfechoIA.VALIDA:
                continue
            respondidas += 1
            m["ia_invencoes"] += len(resultado.invencoes)
            campos = resultado.campos
            if campos["escola"].valor is None:
                # A regra viu a escola na cláusula; a IA não cobrir é falha.
                m["ia_nao_cobriu_o_que_a_regra_viu"] += 1
            if campos["escola"].valor == "usp" and campos["curso"].valor == "direito" and campos["nivel"].valor:
                f = achada.formacao
                ano = int(campos["ano"].valor) if campos["ano"].valor else None
                unidade = campos["unidade"].valor if campos["unidade"].valor in ("largo", "ribeirao_preto") else None
                nova = Formacao(f.clausula, campos["escola"].termo or f.escola_termo,
                                campos["curso"].termo or f.curso_termo, False, Nivel(campos["nivel"].valor),
                                campos["nivel"].termo, unidade, campos["unidade"].termo if unidade else None, ano,
                                None if ano else "a IA não cobriu o ano")
                termos = {k: v.termo for k, v in campos.items() if v.termo}
                a.formacoes.append(FormacaoAchada(nova, achada.trecho, "ia", termos))
                if nova.qualifica:
                    break
        return erro, adiada, respondidas

    def _enriquecer(self, ctx: Contexto, rodada_id: int, pessoa: Pessoa, servicos: Servicos, c: Contadores,
                    m: Counter[str], teto: int) -> str:
        conn = ctx.conn
        ano = ctx.relogio().year
        trechos = _trechos_guardados(conn, pessoa.id)
        caro_permitido = not _excluida_ou_lapide(conn, pessoa, ctx.segredo)
        if not caro_permitido:
            m["sem_caro_por_exclusao_ou_lapide"] += 1
        erro_fonte = adiada = False

        if caro_permitido and servicos.paginas is not None:
            urls = _urls_para_abrir(conn, pessoa.id, trechos)
            if urls:
                novos, erro_fonte, adiada = self._ler_paginas(ctx, rodada_id, pessoa, urls, servicos, c, m, teto)
                trechos += novos

        a = avaliar_trechos(trechos, ano_atual=ano)
        m["clausulas_com_cara_de_injecao"] += a.injecoes
        erro_ia: str | None = None
        respondidas = 0
        tem_graduacao = any(f.formacao.qualifica for f in a.formacoes)
        sem_ia = servicos.ia is None or not caro_permitido
        if not tem_graduacao and a.ambiguas and not sem_ia:
            assert servicos.ia is not None
            erro_ia, adiada_ia, respondidas = self._perguntar_ia(ctx, rodada_id, pessoa, a, servicos.ia, c, m, teto)
            adiada = adiada or adiada_ia
        tem_graduacao = any(f.formacao.qualifica for f in a.formacoes)
        # Só pós sem dúvida pendente (decisão 26): nem Apollo, vai ser descartado.
        so_pos = (not erro_ia and not erro_fonte and not adiada
                  and so_pos_provada(a, ambiguas_respondidas=respondidas))

        campos = campos_da_formacao(a, erro_ia=None if tem_graduacao else erro_ia, ambiguo_sem_ia=sem_ia)
        campos["papel"] = campo_papel(pessoa.cargo)
        campos["pais"] = campo_pais(a)

        if (caro_permitido and not so_pos and servicos.apollo is not None and not servicos.apollo_parado
                and c.chamadas < teto):
            c.chamadas += 1
            m["apollo_buscas"] += 1
            try:
                sp = setor_e_porte(servicos.apollo, pessoa.empresa)
            except ErroApolloConta as exc:
                raise ErroDeConta("erro de conta do Apollo") from exc
            except ErroApolloCota:
                servicos.apollo_parado = "cota do Apollo"
                campos["setor"] = campos["porte"] = _erro("cota do Apollo", "apollo")
                erro_fonte = True
            except ErroApolloTransitorio:
                campos["setor"] = campos["porte"] = _erro("erro transitório do Apollo", "apollo")
                erro_fonte = True
            else:
                campos["setor"] = _coberto(sp.setor, None, "apollo") if sp.setor else _nao_coberto(
                    sp.motivo or "sem setor no Apollo", "apollo")
                campos["porte"] = _coberto(sp.porte, None, "apollo") if sp.porte else _nao_coberto(
                    sp.motivo or "sem porte no Apollo", "apollo")

        atingido = criterio_atingido(campos)
        if not atingido and adiada:
            # O teto de chamadas cortou o caro: nada gravado, nenhuma tentativa;
            # a pessoa volta na próxima rodada.
            c.pendentes += 1
            return "adiada_por_teto"
        if atingido:
            desfecho = "em_analise"
        elif erro_ia or erro_fonte:
            desfecho = "erro"
        elif so_pos and ctx.segredo is None and self._tem_chave(conn, pessoa.id):
            # Sem o segredo, a lápide não se calcula: o descarte espera (erro).
            m["so_pos_sem_segredo_da_lapide"] += 1
            desfecho = "erro"
        elif so_pos:
            desfecho = DESFECHO_SO_POS
        else:
            desfecho = None
        return self._gravar(ctx, rodada_id, pessoa, a, campos, desfecho, c, m)

    @staticmethod
    def _tem_chave(conn: Conexao, pessoa_id: int) -> bool:
        return conn.execute("SELECT 1 FROM identificadores WHERE pessoa_id = ? LIMIT 1", (pessoa_id,)).fetchone() is not None

    def _gravar(self, ctx: Contexto, rodada_id: int, pessoa: Pessoa, a: AvaliacaoPessoa,
                campos: Mapping[str, CampoAvaliado], desfecho: str | None, c: Contadores,
                m: Counter[str]) -> str:
        conn = ctx.conn
        agora = agora_iso(ctx.relogio)
        lista = str(ctx.parametros.get("lista", "direito_usp"))
        with transacao(conn):
            for achada in a.formacoes:
                f = achada.formacao
                conn.execute(
                    """
                    INSERT INTO formacoes (pessoa_id, evidencia_id, rodada_id, trecho, url, nivel, nivel_termo,
                                           unidade, ano, origem, qualifica, motivo, coletada_em)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    ON CONFLICT (pessoa_id, trecho, nivel) DO NOTHING
                    """,
                    (pessoa.id, achada.trecho.evidencia_id, rodada_id, f.clausula, achada.trecho.url, f.nivel.value,
                     f.nivel_termo, f.unidade, f.ano, achada.origem, int(f.qualifica),
                     None if f.qualifica else Motivo.SO_POS.value, agora))
            for campo, valor in campos.items():
                conn.execute(
                    """
                    INSERT INTO campos_enriquecimento (pessoa_id, campo, estado, valor, termo, origem, motivo,
                                                       rodada_id, avaliado_em)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                    ON CONFLICT (pessoa_id, campo) DO UPDATE SET
                        estado = excluded.estado, valor = excluded.valor, termo = excluded.termo,
                        origem = excluded.origem, motivo = excluded.motivo, rodada_id = excluded.rodada_id,
                        avaliado_em = excluded.avaliado_em
                    """,
                    (pessoa.id, campo, valor.estado, valor.valor, valor.termo, valor.origem, valor.motivo, rodada_id,
                     agora))
            anterior = conn.execute("SELECT tentativas FROM enriquecimentos WHERE pessoa_id = ?",
                                    (pessoa.id,)).fetchone()
            tentativas = anterior[0] if anterior else 0
            novo_status: str | None = None
            motivo: Motivo | None = None
            if desfecho == "em_analise":
                novo_status = "em_analise"
                c.alterados += 1
            elif desfecho == "erro":
                c.erros += 1
            elif desfecho == DESFECHO_SO_POS:
                novo_status, motivo = "descartado", MOTIVO_SO_POS
                # A lápide primeiro, na mesma transação do descarte.
                if self._tem_chave(conn, pessoa.id):
                    lapides = gravar_lapides_da_pessoa(conn, pessoa.id, MOTIVO_SO_POS.value, agora, ctx.segredo)
                    if lapides:
                        m["lapides_so_pos"] += lapides
                else:
                    m["so_pos_sem_chave_para_lapide"] += 1
                c.descartar(MOTIVO_SO_POS)
            else:
                tentativas += 1
                if tentativas >= TETO_TENTATIVAS_ENRIQUECIMENTO:
                    desfecho, novo_status, motivo = "teto_de_tentativas", "a_confirmar", MOTIVO_NO_TETO
                    c.alterados += 1
                else:
                    desfecho = "abaixo_do_criterio"
                    c.duplicados += 1
            conn.execute(
                """
                INSERT INTO enriquecimentos (pessoa_id, tentativas, desfecho, rodada_id, avaliado_em)
                VALUES (?, ?, ?, ?, ?)
                ON CONFLICT (pessoa_id) DO UPDATE SET tentativas = excluded.tentativas, desfecho = excluded.desfecho,
                    rodada_id = excluded.rodada_id, avaliado_em = excluded.avaliado_em
                """, (pessoa.id, tentativas, desfecho, rodada_id, agora))
            if novo_status is not None:
                if motivo == MOTIVO_SO_POS:
                    motivo_valor = "só pós-graduação na USP provada no trecho, sem a graduação"
                elif motivo is not None:
                    motivo_valor = f"{tentativas} tentativa(s) de enriquecimento sem a graduação provada"
                else:
                    motivo_valor = None
                valor_motivo = motivo.value if motivo is not None else None
                conn.execute(
                    "UPDATE pessoas SET status = ?, motivo = ?, motivo_valor = ?, atualizado_em = ? "
                    "WHERE id = ? AND status = 'candidato'",
                    (novo_status, valor_motivo, motivo_valor, agora, pessoa.id))
                conn.execute(
                    """
                    UPDATE pessoa_lista SET status = ?, motivo = ?, motivo_valor = ?, atualizado_em = ?
                     WHERE pessoa_id = ? AND status = 'candidato'
                       AND lista_id = (SELECT id FROM listas WHERE codigo = ?)
                    """, (novo_status, valor_motivo, motivo_valor, agora, pessoa.id, lista))
        assert desfecho is not None
        return desfecho
