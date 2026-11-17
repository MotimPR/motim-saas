"""Empresa como entidade de primeira classe (decisão 35, migração 0010).

O crawler é um banco central de contatos, consultável pela empresa e pela
pessoa. A empresa tem chave estável, nesta ordem de preferência:

1. a página da empresa no LinkedIn (o slug de ``/company/``);
2. o domínio do site;
3. o nome normalizado (``normalizar_empresa``), marcado como chave fraca.

Toda empresa importada fica no banco, mesmo fora da fila. O rótulo do
levantamento (``Rotulo``) decide só a fila (``FILA_POR_ROTULO``):

- sem rótulo e ex-cliente vão para a fila de venda (o ex-cliente marcado como
  reativação);
- possível parceira vai para a fila de parceria, separada, que não ocupa vaga
  de venda nem vaga do Cowork;
- "a confirmar" espera a conferência antes de qualquer fila;
- cliente ativo e grupo cliente ficam fora da fila (entram marcados);
- "fora da lista" fica guardada e marcada, fora de qualquer fila.

As exclusões do HubSpot valem por cima, como para a pessoa.

A pessoa se liga à empresa por vínculo (``vinculos``): cargo, empresa como a
fonte escreveu, desde quando e fonte. A pessoa está numa empresa-alvo enquanto
o vínculo estiver aberto e a empresa atual dela (``pessoas.empresa``) for a
mesma da empresa do vínculo, pela chave canônica.
"""

from __future__ import annotations

import json
import re
from collections import Counter
from dataclasses import asdict, dataclass
from enum import StrEnum
from urllib.parse import unquote, urlsplit

from motim_crawler.banco import Conexao
from motim_crawler.normalizacao import empresa_para_chave, normalizar_empresa


class Rotulo(StrEnum):
    """O rótulo da coluna ``por_onde_entrar`` do levantamento (guia dos warm leads, regra 5)."""

    SEM_ROTULO = "sem_rotulo"
    CLIENTE_ATIVO = "cliente_ativo"
    GRUPO_CLIENTE = "grupo_cliente"
    EX_CLIENTE = "ex_cliente"
    POSSIVEL_PARCEIRA = "possivel_parceira"
    A_CONFIRMAR = "a_confirmar"
    FORA_DA_LISTA = "fora_da_lista"


# O prefixo exato, em caixa alta e seguido de dois-pontos, como o guia escreve.
PREFIXOS_ROTULO: dict[str, Rotulo] = {
    "FORA DA LISTA": Rotulo.FORA_DA_LISTA,
    "CLIENTE ATIVO": Rotulo.CLIENTE_ATIVO,
    "GRUPO CLIENTE": Rotulo.GRUPO_CLIENTE,
    "EX-CLIENTE": Rotulo.EX_CLIENTE,
    "POSSÍVEL PARCEIRA": Rotulo.POSSIVEL_PARCEIRA,
    "A CONFIRMAR": Rotulo.A_CONFIRMAR,
}

# Prefixo em caixa alta seguido de dois-pontos que não está na tabela: rótulo
# novo que ninguém tratou. A carga é recusada, para não virar "sem rótulo" calado.
_PREFIXO_EM_CAIXA_ALTA = re.compile(r"^([A-ZÀ-Ý][A-ZÀ-Ý\- ]{2,}):")


class Fila(StrEnum):
    VENDA = "venda"
    PARCERIA = "parceria"
    # Espera a conferência do rótulo ("A CONFIRMAR:").
    ESPERA = "espera"
    NENHUMA = "nenhuma"


FILA_POR_ROTULO: dict[Rotulo, Fila] = {
    Rotulo.SEM_ROTULO: Fila.VENDA,
    Rotulo.EX_CLIENTE: Fila.VENDA,
    Rotulo.POSSIVEL_PARCEIRA: Fila.PARCERIA,
    Rotulo.A_CONFIRMAR: Fila.ESPERA,
    Rotulo.CLIENTE_ATIVO: Fila.NENHUMA,
    Rotulo.GRUPO_CLIENTE: Fila.NENHUMA,
    Rotulo.FORA_DA_LISTA: Fila.NENHUMA,
}

ROTULOS_CLIENTE: frozenset[Rotulo] = frozenset({Rotulo.CLIENTE_ATIVO, Rotulo.GRUPO_CLIENTE})

ORIGEM_WARM_LEADS = "warm_leads"
TIPO_LINKEDIN = "linkedin_empresa"
TIPO_DOMINIO = "dominio"
TIPO_NOME = "nome"

PRIORIDADES = ("P1", "P2", "P3")


class RotuloDesconhecido(ValueError):
    """O ``por_onde_entrar`` começa com um rótulo em caixa alta que o código não conhece."""


def rotulo_de(por_onde_entrar: str | None) -> Rotulo:
    """O rótulo do levantamento, pelo prefixo exato; sem prefixo, ``SEM_ROTULO``."""
    texto = (por_onde_entrar or "").strip().strip('"').strip()
    for prefixo, rotulo in PREFIXOS_ROTULO.items():
        if texto.startswith(prefixo + ":"):
            return rotulo
    casou = _PREFIXO_EM_CAIXA_ALTA.match(texto)
    if casou:
        raise RotuloDesconhecido(f"rótulo desconhecido em por_onde_entrar: {casou.group(1)!r}")
    return Rotulo.SEM_ROTULO


# Chave da empresa

@dataclass(frozen=True)
class ChaveEmpresa:
    tipo: str
    valor: str

    @property
    def fraca(self) -> bool:
        return self.tipo == TIPO_NOME


def slug_da_pagina(url: str | None) -> str | None:
    """O slug da página da empresa no LinkedIn (``/company/<slug>``), ou None."""
    texto = (url or "").strip()
    if not texto:
        return None
    if "://" not in texto:
        texto = "https://" + texto
    try:
        partes = urlsplit(texto)
        host = (partes.hostname or "").lower()
    except ValueError:
        return None
    if host != "linkedin.com" and not host.endswith(".linkedin.com"):
        return None
    segmentos = [s for s in unquote(partes.path).split("/") if s]
    if len(segmentos) < 2 or segmentos[0].lower() != "company":
        return None
    return segmentos[1].strip().lower() or None


def dominio_do_site(texto: str | None) -> str | None:
    """O domínio do site, sem ``www.`` e em minúsculas; None se não parece domínio."""
    bruto = (texto or "").strip()
    if not bruto:
        return None
    if "://" not in bruto:
        bruto = "https://" + bruto
    try:
        host = (urlsplit(bruto).hostname or "").lower()
    except ValueError:
        return None
    host = host.removeprefix("www.")
    if "." not in host or host.endswith("linkedin.com"):
        return None
    return host


def chave_da_empresa(nome: str | None, *, pagina: str | None = None, site: str | None = None) -> ChaveEmpresa | None:
    """A chave estável: a página do LinkedIn, senão o domínio, senão o nome normalizado (fraca)."""
    slug = slug_da_pagina(pagina)
    if slug:
        return ChaveEmpresa(TIPO_LINKEDIN, slug)
    dominio = dominio_do_site(site)
    if dominio:
        return ChaveEmpresa(TIPO_DOMINIO, dominio)
    canonica = empresa_para_chave(nome)
    return ChaveEmpresa(TIPO_NOME, canonica) if canonica else None


def garantir_empresa(conn: Conexao, nome: str, origem: str, agora: str, *, pagina: str | None = None,
                     site: str | None = None) -> tuple[int, bool]:
    """Id da empresa pela chave, criando se faltar. Devolve (id, criada)."""
    chave = chave_da_empresa(nome, pagina=pagina, site=site)
    if chave is None:
        raise ValueError("empresa sem nome utilizável")
    linha = conn.execute("SELECT id FROM empresas WHERE tipo_chave = ? AND chave = ?",
                         (chave.tipo, chave.valor)).fetchone()
    if linha is not None:
        return int(linha[0]), False
    canonica = normalizar_empresa(nome) or chave.valor
    cursor = conn.execute(
        "INSERT INTO empresas (tipo_chave, chave, chave_fraca, nome, nome_canonico, origem, criada_em, atualizada_em) "
        "VALUES (?, ?, ?, ?, ?, ?, ?, ?) RETURNING id",
        (chave.tipo, chave.valor, int(chave.fraca), nome.strip(), canonica, origem, agora, agora))
    return int(cursor.fetchone()[0]), True


# Sinais e ordem

@dataclass(frozen=True)
class Sinais:
    """Os indicadores do levantamento da empresa, só números e sim ou não."""

    viu_perfil_ceo: bool = False
    historico_caixa: bool = False
    gatilho: bool = False
    decisor_ativo: bool = False
    conta_salva: bool = False
    executivo_novo: bool = False
    pr_na_casa: bool = False
    marketing_acima_de_analista: bool = False
    n_decisores: int = 0
    # 1, 2 ou 3 pelo decisor mais próximo do CEO; None é sem decisor visível.
    grau_decisor: int | None = None
    conexoes_em_comum_max: int | None = None

    def como_json(self) -> str:
        return json.dumps(asdict(self), sort_keys=True)

    @classmethod
    def de_json(cls, texto: str | None) -> Sinais:
        if not texto:
            return cls()
        dados = json.loads(texto)
        return cls(**{k: v for k, v in dados.items() if k in cls.__dataclass_fields__})


def numero_da_prioridade(prioridade: str | None) -> int:
    return PRIORIDADES.index(prioridade) + 1 if prioridade in PRIORIDADES else len(PRIORIDADES) + 1


def chave_de_ordem_empresa(prioridade: str | None, sinais: Sinais) -> tuple[int, ...]:
    """Ordem dentro dos warm leads: prioridade, depois os sinais, depois o grau do decisor.

    Os sinais, nesta ordem: viu o perfil do CEO, histórico na caixa do CEO,
    gatilho, decisor ativo. Sem decisor visível vai para o fim do grau.
    """
    return (
        numero_da_prioridade(prioridade),
        -int(sinais.viu_perfil_ceo),
        -int(sinais.historico_caixa),
        -int(sinais.gatilho),
        -int(sinais.decisor_ativo),
        sinais.grau_decisor if sinais.grau_decisor is not None else 9,
    )


# A empresa da pessoa

@dataclass(frozen=True)
class EmpresaAlvo:
    """A empresa-alvo em que a pessoa está, naquela lista."""

    empresa_id: int
    rotulo: Rotulo
    prioridade: str
    sinais: Sinais
    # A empresa sumiu da última carga completa da lista.
    ausente: bool = False

    @property
    def ordem(self) -> tuple[int, ...]:
        return chave_de_ordem_empresa(self.prioridade, self.sinais)


def lista_id(conn: Conexao, codigo: str) -> int | None:
    linha = conn.execute("SELECT id FROM listas WHERE codigo = ?", (codigo,)).fetchone()
    return int(linha[0]) if linha else None


def empresa_alvo_da_pessoa(conn: Conexao, pessoa_id: int, codigo_lista: str,
                           empresa_atual: str | None) -> EmpresaAlvo | None:
    """A empresa-alvo da lista em que a pessoa está hoje, pelo vínculo aberto.

    Vale o vínculo aberto mais novo cuja empresa casa com a empresa atual da
    pessoa, pela chave canônica (o nome da empresa ou como a fonte a escreveu).
    A pessoa que mudou de empresa (cargo novo da reconfirmação) sai sozinha.
    """
    chave_atual = empresa_para_chave(empresa_atual)
    if chave_atual is None:
        return None
    linhas = conn.execute(
        """
        SELECT e.id, e.nome_canonico, v.empresa_texto, el.rotulo, el.prioridade, el.ausente_desde, d.sinais
          FROM vinculos v
          JOIN empresas e ON e.id = v.empresa_id
          JOIN empresa_lista el ON el.empresa_id = e.id
          JOIN listas l ON l.id = el.lista_id AND l.codigo = ?
          JOIN dados_empresa d ON d.id = el.dados_id
         WHERE v.pessoa_id = ? AND v.ate IS NULL
         ORDER BY v.visto_em DESC, v.id DESC
        """, (codigo_lista, pessoa_id)).fetchall()
    for linha in linhas:
        if chave_atual in {linha["nome_canonico"], empresa_para_chave(linha["empresa_texto"])}:
            return EmpresaAlvo(int(linha["id"]), Rotulo(linha["rotulo"]), linha["prioridade"],
                               Sinais.de_json(linha["sinais"]), linha["ausente_desde"] is not None)
    return None


def empresa_alvo_de_venda(conn: Conexao, empresa_atual: str | None, *, codigo_lista: str = ORIGEM_WARM_LEADS) -> bool:
    """A empresa atual da pessoa já é alvo de venda por outra via (decisão 37)?

    É a exceção do escritório de advocacia na fila da Direito USP: o escritório
    que está nos warm leads como empresa-alvo, na fila de venda (sem rótulo ou
    ex-cliente) e presente na última carga, segue a regra normal. Casa pela
    chave canônica, como o resto da lista guiada pela empresa.
    """
    chave = empresa_para_chave(empresa_atual)
    if chave is None:
        return False
    rotulos = sorted(r.value for r, fila in FILA_POR_ROTULO.items() if fila == Fila.VENDA)
    marcas = ", ".join("?" for _ in rotulos)
    return conn.execute(
        f"""
        SELECT 1 FROM empresas e
          JOIN empresa_lista el ON el.empresa_id = e.id
          JOIN listas l ON l.id = el.lista_id AND l.codigo = ?
         WHERE e.nome_canonico = ? AND el.ausente_desde IS NULL AND el.rotulo IN ({marcas})
         LIMIT 1
        """, (codigo_lista, chave, *rotulos)).fetchone() is not None


def chaves_da_empresa(conn: Conexao, empresa_id: int) -> tuple[str, str]:
    """(nome, nome canônico) da empresa, para casar com as exclusões do HubSpot."""
    linha = conn.execute("SELECT nome, nome_canonico FROM empresas WHERE id = ?", (empresa_id,)).fetchone()
    return linha["nome"], linha["nome_canonico"]


def excluida_no_hubspot(conn: Conexao, empresa_id: int) -> bool:
    """A empresa tem exclusão do HubSpot (cliente, ex-cliente, negociação aberta, pedido de saída)."""
    nome, canonica = chaves_da_empresa(conn, empresa_id)
    return conn.execute(
        "SELECT 1 FROM exclusoes WHERE tipo = 'empresa' AND (empresa = ? OR empresa_chave = ?) LIMIT 1",
        (nome, canonica)).fetchone() is not None


def gravar_vinculo(conn: Conexao, pessoa_id: int, empresa_id: int, *, cargo: str | None, empresa_texto: str | None,
                   inicio: str | None, fonte: str, rodada_id: int | None, agora: str) -> bool:
    """Abre o vínculo, ou atualiza o aberto (cargo, data em que foi visto). True se abriu um novo."""
    aberto = conn.execute("SELECT id FROM vinculos WHERE pessoa_id = ? AND empresa_id = ? AND ate IS NULL",
                          (pessoa_id, empresa_id)).fetchone()
    if aberto is not None:
        conn.execute("UPDATE vinculos SET cargo = ?, empresa_texto = ?, inicio = coalesce(?, inicio), fonte = ?, "
                     "rodada_id = ?, visto_em = ? WHERE id = ?",
                     (cargo, empresa_texto, inicio, fonte, rodada_id, agora, aberto[0]))
        return False
    conn.execute("INSERT INTO vinculos (pessoa_id, empresa_id, cargo, empresa_texto, inicio, fonte, rodada_id, "
                 "visto_em) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                 (pessoa_id, empresa_id, cargo, empresa_texto, inicio, fonte, rodada_id, agora))
    return True


# Filas e contagens

@dataclass(frozen=True)
class EmpresaNaFila:
    empresa_id: int
    nome: str
    prioridade: str
    rotulo: Rotulo
    sinais: Sinais

    @property
    def ordem(self) -> tuple[int, ...]:
        return (*chave_de_ordem_empresa(self.prioridade, self.sinais), self.empresa_id)


def empresas_da_fila(conn: Conexao, codigo_lista: str, fila: Fila) -> list[EmpresaNaFila]:
    """As empresas presentes na lista que caem numa fila, na ordem dos warm leads.

    A exclusão do HubSpot vale por cima: empresa excluída não entra em fila.
    """
    rotulos = [r.value for r, f in FILA_POR_ROTULO.items() if f == fila]
    linhas = conn.execute(
        f"""
        SELECT e.id, e.nome, el.prioridade, el.rotulo, d.sinais
          FROM empresa_lista el
          JOIN listas l ON l.id = el.lista_id AND l.codigo = ?
          JOIN empresas e ON e.id = el.empresa_id
          JOIN dados_empresa d ON d.id = el.dados_id
         WHERE el.ausente_desde IS NULL AND el.rotulo IN ({", ".join("?" for _ in rotulos)})
         ORDER BY e.id
        """, (codigo_lista, *rotulos)).fetchall()
    empresas = [EmpresaNaFila(int(r["id"]), r["nome"], r["prioridade"], Rotulo(r["rotulo"]), Sinais.de_json(r["sinais"]))
                for r in linhas if not excluida_no_hubspot(conn, int(r["id"]))]
    return sorted(empresas, key=lambda e: e.ordem)


def fila_de_parceria(conn: Conexao, codigo_lista: str) -> list[EmpresaNaFila]:
    """A fila de parceria: as possíveis parceiras, separadas da venda e fora das vagas do Cowork."""
    return empresas_da_fila(conn, codigo_lista, Fila.PARCERIA)


def tem_pessoa_na_lista(conn: Conexao, empresa_id: int, codigo_lista: str) -> bool:
    """Alguém da lista tem vínculo aberto com a empresa."""
    return conn.execute(
        """
        SELECT 1 FROM vinculos v
          JOIN pessoa_lista pl ON pl.pessoa_id = v.pessoa_id
          JOIN listas l ON l.id = pl.lista_id AND l.codigo = ?
         WHERE v.empresa_id = ? AND v.ate IS NULL
         LIMIT 1
        """, (codigo_lista, empresa_id)).fetchone() is not None


@dataclass(frozen=True)
class ContagemEmpresas:
    """Só números, sem nome."""

    total: int
    por_lista: dict[str, int]
    por_rotulo: dict[str, dict[str, int]]
    por_prioridade: dict[str, dict[str, int]]
    por_fila: dict[str, dict[str, int]]
    com_pessoa: dict[str, int]
    sem_pessoa: dict[str, int]
    ausentes: dict[str, int]


def contar(conn: Conexao) -> ContagemEmpresas:
    total = conn.execute("SELECT count(*) FROM empresas").fetchone()[0]
    linhas = conn.execute(
        "SELECT l.codigo, el.empresa_id, el.rotulo, el.prioridade, el.ausente_desde "
        "FROM empresa_lista el JOIN listas l ON l.id = el.lista_id ORDER BY l.id, el.empresa_id").fetchall()
    por_lista: Counter[str] = Counter()
    por_rotulo: dict[str, Counter[str]] = {}
    por_prioridade: dict[str, Counter[str]] = {}
    por_fila: dict[str, Counter[str]] = {}
    com_pessoa: Counter[str] = Counter()
    sem_pessoa: Counter[str] = Counter()
    ausentes: Counter[str] = Counter()
    for linha in linhas:
        lista = linha["codigo"]
        por_lista[lista] += 1
        por_rotulo.setdefault(lista, Counter())[linha["rotulo"]] += 1
        por_prioridade.setdefault(lista, Counter())[linha["prioridade"]] += 1
        if linha["ausente_desde"] is not None:
            ausentes[lista] += 1
            fila = Fila.NENHUMA
        else:
            fila = FILA_POR_ROTULO[Rotulo(linha["rotulo"])]
        por_fila.setdefault(lista, Counter())[fila.value] += 1
        if tem_pessoa_na_lista(conn, int(linha["empresa_id"]), lista):
            com_pessoa[lista] += 1
        else:
            sem_pessoa[lista] += 1
    return ContagemEmpresas(total, dict(por_lista), {k: dict(v) for k, v in por_rotulo.items()},
                            {k: dict(v) for k, v in por_prioridade.items()}, {k: dict(v) for k, v in por_fila.items()},
                            dict(com_pessoa), dict(sem_pessoa), dict(ausentes))


def reconciliar_vinculos(conn: Conexao, pessoa_id: int, *, cargo: str | None, empresa_texto: str | None,
                         agora: str) -> int:
    """Cargo novo visto (reconfirmação ou levantamento): acerta os vínculos abertos da pessoa.

    O vínculo aberto da mesma empresa (pela chave canônica) ganha o cargo; o
    de outra empresa fecha, com a data de hoje (histórico, nunca apagado).
    Devolve quantos fecharam.
    """
    chave = empresa_para_chave(empresa_texto)
    fechados = 0
    for linha in conn.execute(
            "SELECT v.id, v.empresa_texto, e.nome_canonico FROM vinculos v JOIN empresas e ON e.id = v.empresa_id "
            "WHERE v.pessoa_id = ? AND v.ate IS NULL ORDER BY v.id", (pessoa_id,)).fetchall():
        if chave is not None and chave in {linha["nome_canonico"], empresa_para_chave(linha["empresa_texto"])}:
            conn.execute("UPDATE vinculos SET cargo = ?, visto_em = CASE WHEN ? > visto_em THEN ? ELSE visto_em END "
                         "WHERE id = ?", (cargo, agora, agora, linha["id"]))
        else:
            conn.execute("UPDATE vinculos SET ate = CASE WHEN ? > visto_em THEN ? ELSE visto_em END WHERE id = ?",
                         (agora, agora, linha["id"]))
            fechados += 1
    return fechados
