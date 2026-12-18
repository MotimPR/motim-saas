"""Carga das planilhas de resultados de um cliente no esquema ``clipping`` (MOT-480; PRD do SaaS, funcionalidade 9).

``python -m motim_crawler.clipping carregar-planilha --marca SLUG --planilha ANO=ARQ.csv [--planilha ...]
[--nome "Nome na tela"] [--fora ARQ.csv] [--rotulos ARQ.csv] [--gravar]``

A entrada é a aba de mensuração da planilha de resultados de um ano, exportada em CSV, com uma coluna ``link`` que
traz o hiperlink da célula de título (a planilha guarda o link da matéria no hiperlink, não no texto). A planilha e o
CSV são dado do cliente: ficam fora do repositório, que é público. O nome do cliente vai só para o banco, por
``--nome``.

Colunas lidas (o cabeçalho muda de um ano para outro; os nomes alternativos estão em ``COLUNAS``): dia, mês, veículo,
mídia, tier, título, alcance, mensagem de valor (opcional), conteúdo, backlink e link. ``linha`` (opcional) é o número
da linha na planilha, para a lista do que ficou de fora.

Regras (decisões do Felipe, 17 e 18/12/2026, no card MOT-480):
- uma linha vira uma matéria do cliente (``clipping.materias``), com a URL canônica de ``carga.url_canonica``, a mesma
  de ``clipping.url_canonica`` no banco;
- link de rede social (``clipping.tipos_de_link``, MOT-483) vira ``post_do_veiculo``; o resto vira ``materia``
  (matéria, entrevista, artigo, nota e orgânico). Conteúdo fora dessa lista fica de fora, com o motivo;
- link de Drive ou de encurtador fica de fora e vai para a lista, sem derrubar a carga: o time troca pelo link
  público da matéria;
- linha sem veículo, sem link, com link que não é http(s), sem data completa ou acima do teto do banco fica de fora;
  o esquema do link vai em minúscula (``HTTPS://`` vira ``https://``), porque o check ``materias_url_original`` do banco
  diferencia a caixa;
- o mesmo link (URL canônica) duas vezes entra uma vez, a primeira, na ordem das planilhas passadas;
- só insere o que é novo: matéria do cliente que já está no banco (lançada ou corrigida pelo app, excluída, ou de
  uma carga anterior) não é tocada. Uma segunda carga das mesmas planilhas não grava nada;
- o veículo é achado por ``lower(nome)`` (MOT-490); nome novo entra como está na planilha, sem os espaços das pontas
  (os espaços de dentro ficam, para casar com o nome que já está no banco);
- a carga só grava com a ``saas_clipping_3`` (MOT-490) aplicada: antes dela, dois veículos que só diferem na caixa
  ainda existem, e a carga recusa sem gravar nada. Rodar antes faria a conferência da migração abortar (ela conta os
  veículos e casa os ids que saem);
- o cliente é criado em ``clipping.clientes`` antes da primeira matéria (a chave estrangeira recusa matéria de cliente
  inexistente); se ele já existe, o nome não muda;
- o rótulo de conteúdo da planilha (entrevista, artigo, nota...) não tem campo no banco ainda: ``--rotulos`` grava a
  lista local (ano, linha, URL canônica, conteúdo) para ele entrar quando o campo existir (entrevista é dado próprio,
  decisão do Felipe, 18/12/2026, MOT-417);
- tier só entra quando a planilha traz (1, 2 ou 3): a carga não deduz tier; vazio fica nulo;
- a mídia entra como está na planilha, sem os espaços das pontas, como o app grava;
- mídia, tier, alcance (com a fonte ``planilha de resultados <ano>``), backlink e a mensagem de valor (em
  ``territorio``) entram quando a planilha traz; valor que não se lê fica nulo e conta como aviso;
- no fim, lê de volta as matérias do cliente e confere, campo a campo, cada uma que a carga inseriu;
- alcance com ponto só se lê como milhar (``6.500``, ``25.000.000``); ``1.5`` ou ``12345.0`` é ilegível;
- o CSV precisa estar em UTF-8; caractere nulo (que o banco recusa) sai do texto;
- sem ``--gravar`` é simulação: lê os arquivos, diz o que seria gravado e o que fica de fora e não abre conexão.

O relatório imprime os links do Drive e de encurtador, que são do cliente: a carga roda no terminal local, nunca num
log público (Actions).

A carga grava direto nas tabelas, com a chave secreta (``service_role``), como prevê a saas_clipping_2: as funções
``incluir_materia`` e ``corrigir_materia`` são do app e recusam quem não é membro (decisão do Felipe, 18/12/2026).
"""

from __future__ import annotations

import csv
import io
import re
import unicodedata
from collections import Counter
from collections.abc import Iterable, Sequence
from dataclasses import dataclass, field
from datetime import date
from pathlib import Path
from typing import TextIO

from motim_crawler.clipping.api import ClienteApi, ErroApi
from motim_crawler.clipping.carga import MARCA, ErroCarga, _chave_do_veiculo, _id, _pedacos, url_canonica
from motim_crawler.clipping.tipos_de_link import tipo_de_link

# Nome lógico -> nomes aceitos no cabeçalho, comparados sem acento, sem caixa e sem espaço nas pontas.
COLUNAS = {
    "dia": ("dia", "data"),
    "mes": ("mes",),
    "veiculo": ("veiculo",),
    "midia": ("midia",),
    "tier": ("tier",),
    "titulo": ("titulo", "titulo/link"),
    "alcance": ("alcance",),
    "mensagem": ("mensagem de valor",),
    "conteudo": ("conteudo",),
    "backlink": ("backlink",),
    "link": ("link",),
    "linha": ("linha",),
}
OBRIGATORIAS = ("dia", "mes", "veiculo", "titulo", "conteudo", "link")
CONTEUDOS_MATERIA = ("materia", "entrevista", "artigo", "nota", "organico")
MESES = ("janeiro", "fevereiro", "marco", "abril", "maio", "junho", "julho", "agosto", "setembro", "outubro",
         "novembro", "dezembro")
NAO = ("", "nao", "-", "n/a")

# Motivos de ficar de fora, na ordem do relatório.
MOTIVOS = {
    "sem_veiculo": "linha sem veículo",
    "sem_link": "sem link",
    "link_nao_http": "link que não é http(s)",
    "drive": "link do Drive ou de pasta compartilhada",
    "encurtador": "link de encurtador",
    "url_ilegivel": "URL que não vira chave",
    "sem_data": "sem data completa",
    "conteudo_desconhecido": "conteúdo fora da lista",
    "teto": "acima do teto do banco",
    "repetida": "o mesmo link repetido",
}
LISTADOS = ("drive", "encurtador")  # vão para a lista do card, com a linha e o link

# As colunas que a carga escreve em clipping.materias; as outras ficam com o padrão do banco.
COLUNAS_DA_CARGA = ("marca", "veiculo_id", "url_original", "url_canonica", "titulo", "publicado_em", "tipo_conteudo",
                    "midia", "tier", "alcance", "alcance_fonte", "backlink", "territorio", "origem")


def _chave(texto: str) -> str:
    sem_acento = unicodedata.normalize("NFKD", texto or "").encode("ascii", "ignore").decode("ascii")
    return " ".join(sem_acento.lower().split())


def _texto(valor: str | None) -> str:
    return " ".join((valor or "").replace("\x00", "").split())


def _pontas(valor: str | None) -> str:
    """Só tira os espaços das pontas (e o caractere nulo, que o banco recusa): os de dentro ficam."""
    return (valor or "").replace("\x00", "").strip()


# O check materias_url_original do banco (saas_clipping_1), com o esquema já em minúscula.
URL_ORIGINAL = re.compile(r"^https?://[^\s/?#]+")
ALCANCE = re.compile(r"^(?:[0-9]+|[0-9]{1,3}(?:\.[0-9]{3})+)$")
ALCANCE_MAXIMO = 2**63 - 1  # bigint


def mes_de(texto: str) -> int | None:
    """``01.janeiro``, ``janeiro``, ``1`` ou ``01`` viram 1."""
    t = _chave(texto)
    m = re.match(r"^(\d{1,2})\b", t)
    if m and 1 <= int(m.group(1)) <= 12:
        return int(m.group(1))
    for i, nome in enumerate(MESES, 1):
        if nome in t:
            return i
    return None


def tier_de(texto: str) -> int | None | str:
    t = _chave(texto).removeprefix("tier").strip()
    if not t:
        return None
    return int(t) if t in ("1", "2", "3") else "ilegivel"


def alcance_de(texto: str) -> int | None | str:
    """``6.500`` vira 6500. Ponto só como milhar; ``1.5``, ``12345.0``, ``²`` ou acima do bigint é ilegível."""
    t = _texto(texto).replace(" ", "")
    if not t or t == "-":
        return None
    if not ALCANCE.match(t):
        return "ilegivel"
    valor = int(t.replace(".", ""))
    return valor if valor <= ALCANCE_MAXIMO else "ilegivel"


def backlink_de(texto: str) -> bool | None | str:
    t = _chave(texto)
    if not t:
        return None
    if t == "sim":
        return True
    if t == "nao":
        return False
    return "ilegivel"


@dataclass(frozen=True)
class Linha:
    ano: int
    numero: str
    dados: dict[str, str]


@dataclass(frozen=True)
class MateriaDaPlanilha:
    ano: int
    numero: str
    veiculo: str
    url_original: str
    url_canonica: str
    titulo: str
    publicado_em: str
    tipo_conteudo: str
    midia: str | None
    tier: int | None
    alcance: int | None
    backlink: bool | None
    territorio: str | None
    conteudo_original: str = ""  # o rótulo da planilha (entrevista, artigo...): o banco ainda não tem o campo

    def linha(self, marca: str, veiculo_id: int) -> dict:
        return {"marca": marca, "veiculo_id": veiculo_id, "url_original": self.url_original,
                "url_canonica": self.url_canonica, "titulo": self.titulo, "publicado_em": self.publicado_em,
                "tipo_conteudo": self.tipo_conteudo, "midia": self.midia, "tier": self.tier, "alcance": self.alcance,
                "alcance_fonte": f"planilha de resultados {self.ano}" if self.alcance is not None else None,
                "backlink": self.backlink, "territorio": self.territorio, "origem": origem(self.ano)}


def origem(ano: int) -> str:
    return f"planilha de resultados {ano}"


@dataclass(frozen=True)
class Fora:
    ano: int
    numero: str
    motivo: str
    url: str


@dataclass
class Leitura:
    lidas: Counter = field(default_factory=Counter)  # por ano
    materias: list[MateriaDaPlanilha] = field(default_factory=list)
    fora: list[Fora] = field(default_factory=list)
    avisos: Counter = field(default_factory=Counter)  # campo opcional ilegível, por campo


def ler_csv(caminho: Path, ano: int) -> list[Linha]:
    """As linhas do CSV, com as colunas pelos nomes lógicos. ``ErroCarga`` quando falta coluna obrigatória."""
    if not caminho.is_file():
        raise ErroCarga(f"planilha não encontrada: {caminho.name}")
    try:
        texto = caminho.read_text(encoding="utf-8-sig")
    except UnicodeDecodeError:
        raise ErroCarga(f"{caminho.name}: o CSV não está em UTF-8 (exporte de novo em UTF-8)") from None
    with io.StringIO(texto, newline="") as arquivo:
        leitor = csv.DictReader(arquivo)
        cabecalho = {_chave(c): c for c in (leitor.fieldnames or [])}
        mapa = {}
        for logico, aceitos in COLUNAS.items():
            achado = next((cabecalho[a] for a in aceitos if a in cabecalho), None)
            if achado is not None:
                mapa[logico] = achado
        faltam = [c for c in OBRIGATORIAS if c not in mapa]
        if faltam:
            raise ErroCarga(f"{caminho.name}: faltam as colunas {', '.join(faltam)}")
        linhas = []
        for i, bruta in enumerate(leitor, 2):
            dados = {logico: bruta.get(original) or "" for logico, original in mapa.items()}
            numero = _texto(dados.get("linha")) or str(i)
            linhas.append(Linha(ano, numero, dados))
    return linhas


def classificar(linhas: Iterable[Linha], leitura: Leitura | None = None) -> Leitura:
    """Separa as linhas em matérias e fora, com o motivo. O mesmo link entra uma vez, o primeiro."""
    leitura = leitura or Leitura()
    vistas = {m.url_canonica for m in leitura.materias}
    for ln in linhas:
        leitura.lidas[ln.ano] += 1
        d = ln.dados
        url = _pontas(d.get("link"))
        if re.match(r"^https?://", url, re.IGNORECASE):
            url = url[:url.index(":")].lower() + url[url.index(":"):]  # o check do banco diferencia a caixa

        def fora(motivo: str) -> None:
            leitura.fora.append(Fora(ln.ano, ln.numero, motivo, url))

        veiculo = _pontas(d.get("veiculo"))
        if not veiculo:
            fora("sem_veiculo")
            continue
        if not url:
            fora("sem_link")
            continue
        if not URL_ORIGINAL.match(url):
            fora("link_nao_http")
            continue
        tipo = tipo_de_link(url)
        if tipo in LISTADOS:
            fora(tipo)
            continue
        try:
            canonica = url_canonica(url)
        except ErroCarga:
            fora("url_ilegivel")
            continue
        dia, mes = _texto(d.get("dia")), mes_de(d.get("mes", ""))
        try:
            publicado = date(ln.ano, mes or 0, int(dia)) if re.fullmatch(r"[0-9]{1,2}", dia) else None
        except ValueError:
            publicado = None
        if publicado is None:
            fora("sem_data")
            continue
        conteudo = _chave(d.get("conteudo", ""))
        if tipo == "rede_social":
            tipo_conteudo = "post_do_veiculo"
        elif conteudo in CONTEUDOS_MATERIA:
            tipo_conteudo = "materia"
        else:
            fora("conteudo_desconhecido")
            continue
        titulo = _texto(d.get("titulo")) or url
        midia = _pontas(d.get("midia")) or None
        mensagem = _texto(d.get("mensagem"))
        territorio = None if _chave(mensagem) in NAO else mensagem
        if (len(url) > 2000 or len(titulo) > 1000 or len(veiculo) > 200 or (midia and len(midia) > 100)
                or (territorio and len(territorio) > 500)):
            fora("teto")
            continue
        if canonica in vistas:
            fora("repetida")
            continue
        vistas.add(canonica)
        tier, alcance, backlink = tier_de(d.get("tier", "")), alcance_de(d.get("alcance", "")), \
            backlink_de(d.get("backlink", ""))
        for nome, valor in (("tier", tier), ("alcance", alcance), ("backlink", backlink)):
            if valor == "ilegivel":
                leitura.avisos[nome] += 1
        leitura.materias.append(MateriaDaPlanilha(
            ln.ano, ln.numero, veiculo, url, canonica, titulo, publicado.isoformat(), tipo_conteudo, midia,
            None if tier == "ilegivel" else tier, None if alcance == "ilegivel" else alcance,
            None if backlink == "ilegivel" else backlink, territorio, conteudo))
    return leitura


def ler_planilhas(planilhas: Sequence[tuple[int, Path]]) -> Leitura:
    leitura = Leitura()
    for ano, caminho in planilhas:
        classificar(ler_csv(caminho, ano), leitura)
    return leitura


# --- gravação --------------------------------------------------------------------------------------------------------

@dataclass
class Resultado:
    cliente_novo: bool = False
    veiculos_novos: int = 0
    inseridas: int = 0
    ja_no_banco: int = 0
    ja_no_banco_pelo_app: int = 0
    ja_no_banco_excluidas: int = 0


def _veiculos_por_nome(cliente: ClienteApi) -> dict[str, int]:
    """``lower(nome)`` -> id. ``ErroCarga`` se dois veículos só diferem na caixa: sinal de que a ``saas_clipping_3``
    (MOT-490) não foi aplicada, e a carga não pode rodar antes dela (a conferência da migração conta os veículos)."""
    mapa: dict[str, int] = {}
    repetidos = 0
    for linha in cliente.ler("veiculos", "id,nome", [], "ler veículos"):
        nome = linha.get("nome")
        if isinstance(nome, str):
            chave = _chave_do_veiculo(nome)
            if chave in mapa:
                repetidos += 1
            mapa.setdefault(chave, _id(linha, "ler veículos"))
    if repetidos:
        raise ErroCarga(f"{repetidos} veículos repetidos pela caixa no banco: a saas_clipping_3 (MOT-490) não foi "
                        "aplicada, e a carga só roda depois dela. Nada foi gravado")
    return mapa


def _materias_do_cliente(cliente: ClienteApi, marca: str) -> dict[str, dict]:
    colunas = "id," + ",".join(COLUNAS_DA_CARGA) + ",excluida_em,criado_por,atualizado_por"
    linhas = cliente.ler("materias", colunas, [("marca", f"eq.{marca}")], "ler matérias")
    return {linha["url_canonica"]: linha for linha in linhas if isinstance(linha.get("url_canonica"), str)}


def carregar(cliente: ClienteApi, materias: list[MateriaDaPlanilha], marca: str, nome: str) -> Resultado:
    """Cria o cliente, os veículos que faltam e as matérias novas, e confere de volta. ``ErroApi`` na falha."""
    if not MARCA.match(marca) or len(marca) > 60:
        raise ErroCarga("marca precisa ser um slug (minúsculas, dígitos e hífen, até 60)")
    nome = _texto(nome)
    resultado = Resultado()
    veiculos = _veiculos_por_nome(cliente)  # a guarda da saas_clipping_3 vem antes de qualquer escrita

    clientes = cliente.ler("clientes", "marca", [("marca", f"eq.{marca}")], "ler clientes", ordem="marca")
    if not clientes:
        if not nome or len(nome) > 120:
            raise ErroCarga("cliente novo pede --nome (até 120 caracteres)")
        cliente.inserir("clientes", [{"marca": marca, "nome": nome}], "marca", "gravar cliente")
        if not cliente.ler("clientes", "marca", [("marca", f"eq.{marca}")], "ler clientes", ordem="marca"):
            raise ErroApi("conferência: cliente gravado e não lido de volta")
        resultado.cliente_novo = True

    antes = _materias_do_cliente(cliente, marca)
    novas = []
    for m in materias:
        linha = antes.get(m.url_canonica)
        if linha is None:
            novas.append(m)
            continue
        resultado.ja_no_banco += 1
        if linha.get("excluida_em") is not None:
            resultado.ja_no_banco_excluidas += 1
        if linha.get("criado_por") is not None or linha.get("atualizado_por") is not None:
            resultado.ja_no_banco_pelo_app += 1

    faltam: dict[str, str] = {}
    for m in novas:
        if _chave_do_veiculo(m.veiculo) not in veiculos:
            faltam.setdefault(_chave_do_veiculo(m.veiculo), m.veiculo)
    for pedaco in _pedacos([{"nome": n} for n in sorted(faltam.values())]):
        cliente.inserir("veiculos", pedaco, "nome", "gravar veículos")
    resultado.veiculos_novos = len(faltam)
    if faltam:
        veiculos = _veiculos_por_nome(cliente)
        sem_id = [n for n in faltam if n not in veiculos]
        if sem_id:
            raise ErroApi(f"conferência: {len(sem_id)} veículos gravados e não lidos de volta")

    linhas = [m.linha(marca, veiculos[_chave_do_veiculo(m.veiculo)]) for m in novas]
    for pedaco in _pedacos(linhas):
        # ignore-duplicates: se alguém lançou o mesmo link no meio da carga, a linha dele fica.
        cliente.inserir("materias", pedaco, "marca,url_canonica", "gravar matérias")

    depois = _materias_do_cliente(cliente, marca) if linhas else antes
    divergentes = 0
    for m, esperado in zip(novas, linhas):
        linha = depois.get(m.url_canonica)
        if linha is None:
            divergentes += 1
        elif linha.get("origem") != esperado["origem"]:
            resultado.ja_no_banco += 1  # lançada por outro entre a leitura e a gravação: fica a dele
        elif any(linha.get(c) != esperado[c] for c in COLUNAS_DA_CARGA):
            divergentes += 1
        else:
            resultado.inseridas += 1
    if divergentes:
        raise ErroApi(f"conferência: {divergentes} matérias faltando ou diferentes no banco depois de gravar")
    return resultado


# --- relatório -------------------------------------------------------------------------------------------------------

def relatar_leitura(leitura: Leitura, saida: TextIO) -> None:
    for ano in sorted(leitura.lidas):
        dentro = [m for m in leitura.materias if m.ano == ano]
        posts = sum(1 for m in dentro if m.tipo_conteudo == "post_do_veiculo")
        motivos = Counter(f.motivo for f in leitura.fora if f.ano == ano)
        partes = ", ".join(f"{MOTIVOS[k]} {motivos[k]}" for k in MOTIVOS if motivos[k])
        rotulos = Counter(m.conteudo_original or "(vazio)" for m in dentro)
        print(f"{ano}: {leitura.lidas[ano]} linhas lidas; {len(dentro)} viram matéria ({posts} post do veículo); "
              f"fora: {sum(motivos.values())}" + (f" ({partes})" if partes else ""), file=saida)
        print(f"{ano}: conteúdo na planilha, das que entram: "
              + ", ".join(f"{k} {v}" for k, v in sorted(rotulos.items())), file=saida)
    veiculos = {_chave_do_veiculo(m.veiculo) for m in leitura.materias}
    print(f"total: {sum(leitura.lidas.values())} linhas; {len(leitura.materias)} matérias distintas em "
          f"{len(veiculos)} veículos; {len(leitura.fora)} fora", file=saida)
    if leitura.avisos:
        print("aviso: valor ilegível, gravado nulo: " + ", ".join(f"{k} {v}" for k, v in sorted(leitura.avisos.items())),
              file=saida)
    for f in leitura.fora:
        if f.motivo in LISTADOS:
            print(f"para trocar pelo link público: {f.ano} linha {f.numero} ({MOTIVOS[f.motivo]}): {f.url}", file=saida)


def gravar_fora(leitura: Leitura, caminho: Path) -> None:
    """A lista do que ficou de fora, em CSV (ano, linha, motivo, link). Dado do cliente: fora do repositório."""
    with caminho.open("w", encoding="utf-8", newline="") as arquivo:
        escritor = csv.writer(arquivo)
        escritor.writerow(["ano", "linha", "motivo", "link"])
        for f in leitura.fora:
            escritor.writerow([f.ano, f.numero, MOTIVOS[f.motivo], f.url])


def gravar_rotulos(leitura: Leitura, caminho: Path) -> None:
    """O rótulo de conteúdo original de cada matéria que entra (ano, linha, URL canônica, conteúdo), em CSV.

    Entrevista é um dado próprio (decisão do Felipe, 18/12/2026, MOT-417), e o banco ainda não tem o campo: a carga
    grava ``materia`` e esta lista guarda o rótulo para entrar quando o campo existir. Dado do cliente: fora do
    repositório.
    """
    with caminho.open("w", encoding="utf-8", newline="") as arquivo:
        escritor = csv.writer(arquivo)
        escritor.writerow(["ano", "linha", "url_canonica", "conteudo"])
        for m in leitura.materias:
            escritor.writerow([m.ano, m.numero, m.url_canonica, m.conteudo_original])


def relatar(resultado: Resultado, total: int, saida: TextIO) -> None:
    print(f"carga: {total} matérias nas planilhas; {resultado.inseridas} inseridas, {resultado.ja_no_banco} já no "
          f"banco e não tocadas ({resultado.ja_no_banco_pelo_app} lançadas ou corrigidas pelo app, "
          f"{resultado.ja_no_banco_excluidas} excluídas); {resultado.veiculos_novos} veículos novos; "
          f"cliente {'criado' if resultado.cliente_novo else 'já existia'}; conferido no banco", file=saida)
