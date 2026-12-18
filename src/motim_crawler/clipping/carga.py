"""Carga do cadastro de links de PR (``config/geo/links/<marca>.toml``) nas tabelas do esquema ``clipping``.

``python -m motim_crawler.clipping carregar --marca SLUG [--links ARQ] [--gravar]``

O toml continua sendo a fonte das matérias (decisão do Felipe, 17/12/2026, MOT-430); a carga copia o que ele tem para
o banco:
- o arquivo é lido pelo mesmo leitor do painel (``geo.painel.carregar_links``), com as mesmas regras: arquivo fora do
  formato, link repetido ou campo vazio param a carga antes de qualquer pedido;
- um veículo por nome (``clipping.veiculos``) e uma matéria por marca e URL canônica (``clipping.materias``), com a
  URL original, o título, a data, o tipo e a origem. Os outros campos da matéria (tier, alcance, porta-voz e os
  demais) a carga não manda, e o que alguém gravar neles fica;
- a URL canônica é a chave que o painel usa para cruzar o link com as fontes das IAs (``geo.painel.chave_de_url``:
  host sem ``www.``, caminho sem barra no fim, consulta sem ``utm_``), escrita como endereço ``https://``;
- idempotente: lê o que já está no banco, manda só o que falta ou mudou, e uma segunda carga do mesmo arquivo não
  manda nada. Uma carga que caiu no meio se completa na seguinte;
- no fim, lê de volta as matérias da marca e confere, campo a campo, que cada link do arquivo está no banco. Faltou
  ou diverge, é falha;
- matéria que está no banco e saiu do arquivo não é apagada nem excluída: a saída diz quantas são, pelo id (a já
  excluída no banco não entra nesse aviso). Matéria
  excluída no banco que segue no arquivo não volta: a carga não mexe em ``excluida_em``, e a saída avisa, pelo id;
- link de Drive ou de encurtador (``clipping.tipos_de_link``, MOT-483) para a carga: ele não serve para cruzar com
  as IAs, e o arquivo precisa do link da matéria no veículo. Post de rede social entra (a tela marca);
- o arquivo precisa se chamar ``<marca>.toml``: o cadastro de uma marca não grava com a marca de outra. A origem
  gravada é o caminho do arquivo, relativo à pasta de onde a carga roda ou à raiz do repositório (fora dos dois, só o
  nome do arquivo);
- sem ``--gravar`` é simulação: lê o arquivo, diz o que seria carregado e não abre conexão nenhuma.

Códigos de saída: 0 certo; 1 falha (API ou conferência); 2 argumento ou arquivo fora do formato; 7 variável de
ambiente ausente ou fora do formato (``SUPABASE_URL`` e ``SUPABASE_SECRET_KEY``).
"""

from __future__ import annotations

import re
from collections.abc import Sequence
from dataclasses import dataclass
from pathlib import Path
from typing import TextIO
from urllib.parse import parse_qsl, urlencode, urlsplit

from motim_crawler.clipping.api import ClienteApi, ErroApi
from motim_crawler.clipping.tipos_de_link import RECUSADOS, tipo_de_link
from motim_crawler.geo.mencao import dominio_de
from motim_crawler.geo.painel import ErroPainel, LinkDePr, carregar_links

SAIDA_OK, SAIDA_FALHA, SAIDA_ARGUMENTO, SAIDA_SEM_CONFIGURAR = 0, 1, 2, 7
POR_PEDIDO = 200
NOME_DO_TIPO = {"drive": "Drive ou pasta compartilhada", "encurtador": "encurtador"}
MARCA = re.compile(r"^[a-z0-9-]+$")
# O mesmo check de clipping.materias.url_canonica: https, host começando por minúscula ou dígito, sem espaço.
_URL_CANONICA = re.compile(r"^https://[a-z0-9][^\s]*$")
# As colunas que a carga escreve em clipping.materias; as outras ficam como estão no banco.
COLUNAS_DA_CARGA = ("marca", "veiculo_id", "url_original", "url_canonica", "titulo", "publicado_em", "tipo_conteudo",
                    "origem")


class ErroCarga(Exception):
    """Link que não vira linha do banco. A carga para antes de gravar."""


def url_canonica(url: str) -> str:
    """O endereço ``https://`` da chave do painel: host sem ``www.``, caminho sem barra no fim, consulta sem ``utm_``.

    ``geo.painel.chave_de_url`` dá a mesma chave para a URL original e para a canônica.
    """
    try:
        partes = urlsplit(url.strip())
    except ValueError:
        raise ErroCarga("URL ilegível") from None
    host = dominio_de(url)
    consulta = urlencode([(k, v) for k, v in parse_qsl(partes.query, keep_blank_values=True)
                          if not k.lower().startswith("utm_")])
    canonica = f"https://{host}{partes.path.rstrip('/')}" + (f"?{consulta}" if consulta else "")
    if not host or not _URL_CANONICA.match(canonica) or len(canonica) > 2000:
        raise ErroCarga("URL sem host em minúsculas ASCII, com espaço ou longa demais")
    return canonica


RAIZ_DO_REPOSITORIO = Path(__file__).resolve().parents[3]


def origem_de(caminho: Path) -> str:
    """``toml:<caminho>``: relativo à pasta de onde a carga roda, ou à raiz do repositório; fora dos dois, só o nome do
    arquivo (o caminho absoluto levaria a pasta pessoal de quem rodou para o banco)."""
    absoluto = caminho.resolve()
    for base in (Path.cwd().resolve(), RAIZ_DO_REPOSITORIO):
        try:
            return f"toml:{absoluto.relative_to(base).as_posix()}"
        except ValueError:
            continue
    return f"toml:{caminho.name}"


@dataclass(frozen=True)
class Materia:
    marca: str
    veiculo: str
    url_original: str
    url_canonica: str
    titulo: str
    publicado_em: str
    tipo_conteudo: str
    origem: str

    def linha(self, veiculo_id: int) -> dict:
        return {"marca": self.marca, "veiculo_id": veiculo_id, "url_original": self.url_original,
                "url_canonica": self.url_canonica, "titulo": self.titulo, "publicado_em": self.publicado_em,
                "tipo_conteudo": self.tipo_conteudo, "origem": self.origem}


def materias_do_cadastro(links: Sequence[LinkDePr], marca: str, origem: str) -> list[Materia]:
    """Os links do arquivo como linhas de clipping.materias. Link que não vira linha para a carga inteira."""
    if not MARCA.match(marca):
        raise ErroCarga("marca precisa ser um slug (minúsculas, dígitos e hífen)")
    saida, vistas = [], set()
    for i, link in enumerate(links, 1):
        try:
            canonica = url_canonica(link.url)
        except ErroCarga as exc:
            raise ErroCarga(f"link {i}: {exc}") from None
        tipo = tipo_de_link(link.url)
        if tipo in RECUSADOS:
            raise ErroCarga(f"link {i}: é link de {NOME_DO_TIPO[tipo]}, não a matéria no veículo; troque pelo link da "
                            "matéria publicada (MOT-483)")
        if canonica in vistas:
            raise ErroCarga(f"link {i}: URL canônica repetida no arquivo")
        vistas.add(canonica)
        if len(link.url) > 2000 or len(link.titulo) > 1000 or len(link.veiculo) > 200:
            raise ErroCarga(f"link {i}: URL, título ou veículo maior que o teto do banco")
        if link.publicado.year < 1990:
            raise ErroCarga(f"link {i}: data de publicação antes de 1990")
        saida.append(Materia(marca, link.veiculo, link.url, canonica, link.titulo, link.publicado.isoformat(),
                             link.tipo, origem))
    return saida


def _pedacos(linhas: list[dict]) -> list[list[dict]]:
    return [linhas[i:i + POR_PEDIDO] for i in range(0, len(linhas), POR_PEDIDO)]


def _id(linha: dict, onde: str) -> int:
    valor = linha.get("id")
    if not isinstance(valor, int) or isinstance(valor, bool):
        raise ErroApi(f"{onde}: id fora do formato")
    return valor


def _chave_do_veiculo(nome: str) -> str:
    """O nome como o índice único de clipping.veiculos o compara, lower(nome) (MOT-490): a mesma grafia em outra caixa
    é o mesmo veículo. str.lower() no Python 3.14 (Unicode 16) dobra alguns code points novos que o ICU de produção não conhece
    (U+A7DA/U+A7DB, Garay U+10D50 a U+10D65; medido na revisão da #137): dois veículos distintos para o banco virariam
    uma chave só aqui, e as matérias iriam para o id do outro. Risco aceito: não aparece em nome de veículo de
    imprensa."""
    return nome.lower()


def _veiculos_no_banco(cliente: ClienteApi) -> dict[str, int]:
    """Os veículos do banco pela chave sem caixa."""
    return {_chave_do_veiculo(linha["nome"]): _id(linha, "ler veículos")
            for linha in cliente.ler("veiculos", "id,nome", [], "ler veículos") if isinstance(linha.get("nome"), str)}


def _materias_no_banco(cliente: ClienteApi, marca: str) -> dict[str, dict]:
    colunas = "id," + ",".join(COLUNAS_DA_CARGA) + ",excluida_em"
    linhas = cliente.ler("materias", colunas, [("marca", f"eq.{marca}")], "ler matérias")
    return {linha["url_canonica"]: linha for linha in linhas if isinstance(linha.get("url_canonica"), str)}


def _diferencas(materia: Materia, linha: dict, veiculo_id: int) -> list[str]:
    esperado = materia.linha(veiculo_id)
    return [coluna for coluna in COLUNAS_DA_CARGA if linha.get(coluna) != esperado[coluna]]


@dataclass
class Resultado:
    veiculos_novos: int = 0
    novas: int = 0
    atualizadas: int = 0
    iguais: int = 0
    fora_do_arquivo: tuple[int, ...] = ()
    excluidas_no_arquivo: tuple[int, ...] = ()


def carregar(cliente: ClienteApi, materias: list[Materia], marca: str) -> Resultado:
    """Grava no banco o que falta ou mudou e confere tudo de volta. Levanta ``ErroApi`` na falha."""
    resultado = Resultado()
    veiculos = _veiculos_no_banco(cliente)
    # Um nome por chave sem caixa: o que já está no banco em outra caixa é usado; duas grafias novas do mesmo veículo
    # no arquivo viram um veículo só (a primeira em ordem). Gravar a segunda daria 23505 no índice em lower(nome).
    novos: dict[str, str] = {}
    for nome in sorted({m.veiculo for m in materias}):
        novos.setdefault(_chave_do_veiculo(nome), nome)
    faltam = sorted(nome for chave, nome in novos.items() if chave not in veiculos)
    for pedaco in _pedacos([{"nome": nome} for nome in faltam]):
        cliente.inserir("veiculos", pedaco, "nome", "gravar veículos")
    resultado.veiculos_novos = len(faltam)
    if faltam:
        veiculos = _veiculos_no_banco(cliente)
        sem_id = [nome for nome in faltam if _chave_do_veiculo(nome) not in veiculos]
        if sem_id:
            raise ErroApi(f"conferência: {len(sem_id)} veículos gravados e não lidos de volta")

    antes = _materias_no_banco(cliente, marca)
    mandar = []
    for materia in materias:
        linha = antes.get(materia.url_canonica)
        if linha is None:
            resultado.novas += 1
        elif _diferencas(materia, linha, veiculos[_chave_do_veiculo(materia.veiculo)]):
            resultado.atualizadas += 1
        else:
            resultado.iguais += 1
            continue
        mandar.append(materia.linha(veiculos[_chave_do_veiculo(materia.veiculo)]))
    for pedaco in _pedacos(mandar):
        cliente.inserir("materias", pedaco, "marca,url_canonica", "gravar matérias", atualizar=True)

    depois = _materias_no_banco(cliente, marca) if mandar else antes
    divergentes = 0
    for materia in materias:
        linha = depois.get(materia.url_canonica)
        if linha is None or _diferencas(materia, linha, veiculos[_chave_do_veiculo(materia.veiculo)]):
            divergentes += 1
    if divergentes:
        raise ErroApi(f"conferência: {divergentes} matérias do arquivo faltando ou diferentes no banco depois de gravar")
    no_arquivo = {m.url_canonica for m in materias}
    # Matéria já excluída que saiu do arquivo está onde devia: não entra no aviso.
    resultado.fora_do_arquivo = tuple(sorted(_id(linha, "ler matérias") for canonica, linha in depois.items()
                                             if canonica not in no_arquivo and linha.get("excluida_em") is None))
    resultado.excluidas_no_arquivo = tuple(sorted(_id(linha, "ler matérias") for canonica, linha in depois.items()
                                                  if canonica in no_arquivo and linha.get("excluida_em") is not None))
    return resultado


def ler_cadastro(caminho: Path, marca: str) -> list[Materia]:
    """O arquivo como linhas. ``ErroCarga`` quando o arquivo falta, não é ``<marca>.toml``, está fora do formato ou
    um link não vira linha."""
    if caminho.name != f"{marca}.toml":
        raise ErroCarga(f"o arquivo de links da marca {marca} precisa se chamar {marca}.toml")
    if not caminho.is_file():
        raise ErroCarga(f"arquivo de links não encontrado: {caminho}")
    try:
        links = carregar_links(caminho)
    except ErroPainel as exc:
        raise ErroCarga(str(exc)) from None
    if not links:
        raise ErroCarga(f"{caminho.name}: nenhum link no arquivo")
    return materias_do_cadastro(links, marca, origem_de(caminho))


def relatar_simulacao(materias: list[Materia], saida: TextIO) -> None:
    veiculos = {m.veiculo for m in materias}
    print(f"simulação: {len(materias)} matérias e {len(veiculos)} veículos seriam carregados; nada foi gravado "
          "(passe --gravar para gravar)", file=saida)


def relatar(resultado: Resultado, total: int, saida: TextIO) -> None:
    print(f"carga: {total} matérias no arquivo; {resultado.novas} novas, {resultado.atualizadas} atualizadas, "
          f"{resultado.iguais} iguais; {resultado.veiculos_novos} veículos novos; conferido no banco", file=saida)
    if resultado.fora_do_arquivo:
        ids = ", ".join(str(i) for i in resultado.fora_do_arquivo[:20])
        mais = "…" if len(resultado.fora_do_arquivo) > 20 else ""
        print(f"aviso: {len(resultado.fora_do_arquivo)} matérias da marca estão no banco e não no arquivo "
              f"(ids {ids}{mais}); nada foi apagado", file=saida)
    if resultado.excluidas_no_arquivo:
        ids = ", ".join(str(i) for i in resultado.excluidas_no_arquivo[:20])
        mais = "…" if len(resultado.excluidas_no_arquivo) > 20 else ""
        print(f"aviso: {len(resultado.excluidas_no_arquivo)} matérias do arquivo estão excluídas no banco "
              f"(ids {ids}{mais}); a carga não as traz de volta: tire do arquivo ou desfaça a exclusão no banco",
              file=saida)
