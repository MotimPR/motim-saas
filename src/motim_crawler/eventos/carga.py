"""Leitura dos dois arquivos da base de eventos do Porta-vozes, no formato que a ``eventos.carregar_eventos`` recebe (P-MOT-28).

- **A base** é o CSV do coletor, separado por ponto e vírgula, uma linha por evento.
- **A lista sem data** tem uma linha por evento conhecido que ainda não publicou a próxima data: nome, última edição, o que
  se sabe e link, separados por ``|``. Ele entra sem dia nem previsão, o "em vigia" do banco. Se a base já traz uma edição mais nova
  que a última conhecida, e uma só, o que a lista sabe vira observação dela.

Os arquivos ficam fora do repositório, que é público. Nada aqui imprime ou levanta erro com o texto de um evento: só o nome do
arquivo, o número da linha e o motivo.

O que não veio não vai: campo vazio fica fora do evento, e no banco quer dizer "não encontrado". Linha que não dá para ler para a
carga inteira, antes de qualquer pedido. As outras regras (UF, formato, modalidade, tamanho) são do banco, que recusa a carga
inteira e diz a linha.
"""

from __future__ import annotations

import csv
import re
from collections import Counter
from collections.abc import Sequence
from dataclasses import dataclass, field
from pathlib import Path

# Os mesmos nomes da regra eventos_segmento da saas_eventos_1; o teste compara as duas listas.
SEGMENTOS = (
    "Agro e alimentos", "Cibersegurança", "Construção, imóveis e arquitetura", "ESG e sustentabilidade", "Educação",
    "Empreendedorismo e negócios", "Finanças e fintech", "IA e dados", "Indústria, energia e logística",
    "Jurídico e setor público", "Marketing, vendas e comunicação", "RH e liderança", "Saúde", "Tecnologia e software",
    "Turismo, eventos e hospitalidade", "Varejo e e-commerce",
)
SEM_SEGMENTO = "Sem segmento definido"
PERFIS = {"Mercado": "mercado", "Acadêmico ou científico": "academico"}
FONTE_SEM_DATA = "Lista sem data de 2027"
# Coluna do CSV que vai como está para o campo do banco
DIRETAS = {"Evento": "nome", "Início": "inicio", "Fim": "fim", "Cidade": "cidade", "UF": "uf", "Local": "local",
           "Modalidade": "modalidade", "Formato": "formato", "Organizador": "organizador", "De onde vem a data": "data_origem",
           "Observação": "observacao"}
COLUNAS = frozenset({*DIRETAS, "Mês", "Segmento", "Outros segmentos", "Perfil", "Chamada de palestrantes", "Chamada até",
                     "Nº de fontes", "Fontes", "Link"})
_DIA = re.compile(r"[0-9]{4}-[0-9]{2}-[0-9]{2}")
_LINK = re.compile(r"https?://\S+")
# Há vírgula dentro dos nomes, então a lista não se separa por ", "
_SEGMENTO_NA_LISTA = re.compile("(" + "|".join(re.escape(s) for s in SEGMENTOS) + ")(?:, |$)")


class ErroCarga(Exception):
    """Arquivo ou linha que não dá para ler. A mensagem não traz texto de evento."""


@dataclass
class Leitura:
    """Os eventos a mandar, com o arquivo e a linha de cada um, e quantas linhas havia em cada arquivo."""
    eventos: list[dict] = field(default_factory=list)
    origens: list[tuple[str, int]] = field(default_factory=list)
    na_base: int = 0
    sem_data: int = 0
    ja_na_base: int = 0  # da lista sem data, os que a base já traz com data
    links_limpos: int = 0


def separar_segmentos(texto: str) -> list[str]:
    achados, resto = [], texto.strip()
    while resto:
        m = _SEGMENTO_NA_LISTA.match(resto)
        if not m:
            raise ErroCarga("segmento fora da lista em Outros segmentos")
        achados.append(m[1])
        resto = resto[m.end():]
    return achados


def _link(texto: str, campo: str) -> str:
    link = texto.lstrip("#")  # a coleta de uma das agendas trouxe o link com # na frente
    if not _LINK.fullmatch(link):
        raise ErroCarga(f"{campo} vazio ou fora do formato http(s)://")
    return link


def evento_da_base(linha: dict[str, str]) -> dict:
    """Uma linha do CSV no formato do banco, só com os campos que ela traz."""
    evento: dict = {campo: linha[coluna] for coluna, campo in DIRETAS.items()}
    evento["link"] = _link(linha["Link"], "Link")
    if not evento["inicio"]:
        evento["previsto"] = linha["Mês"]
    if linha["Segmento"] != SEM_SEGMENTO:
        evento["segmento"] = linha["Segmento"]
    evento["outros_segmentos"] = separar_segmentos(linha["Outros segmentos"])
    if linha["Perfil"] not in PERFIS:
        raise ErroCarga("Perfil fora da lista")
    evento["perfil"] = PERFIS[linha["Perfil"]]
    evento["fontes"] = [f for f in linha["Fontes"].split(", ") if f]
    if str(len(evento["fontes"])) != linha["Nº de fontes"]:
        raise ErroCarga("Fontes não bate com Nº de fontes")
    if linha["Chamada de palestrantes"]:
        evento["porta"] = "candidatura"
        evento["porta_link"] = _link(linha["Chamada de palestrantes"], "Chamada de palestrantes")
    evento["prazo"] = linha["Chamada até"]
    if not evento["nome"]:
        raise ErroCarga("Evento vazio")
    for campo in ("inicio", "fim", "prazo"):
        if evento[campo] and not _DIA.fullmatch(evento[campo]):  # o Excel regrava a data como 10/04/2027
            raise ErroCarga(f"data de {campo} fora do formato AAAA-MM-DD")
    return {campo: valor for campo, valor in evento.items() if valor}


_ANO = re.compile(r"\b20([0-9]{2})\b|/([0-9]{2})\b")  # 3/05/2026, maio de 2026 e 05/26. O mês de 3/05/2026 sai como 2005, e o maior vence


def _edicao_seguinte(evento: dict, edicao: str) -> bool:
    """Se o evento da base é de um ano depois da última edição conhecida, ou sem data: a edição passada não responde pela que falta."""
    ano = (evento.get("inicio") or evento.get("previsto") or "")[:4]
    return not ano or ano > max((f"20{longo or curto}" for longo, curto in _ANO.findall(edicao)), default="")


def _linhas_da_base(caminho: Path) -> list[tuple[int, dict[str, str]]]:
    with caminho.open(encoding="utf-8-sig", newline="") as arquivo:
        leitor = csv.DictReader(arquivo, delimiter=";", strict=True)
        faltam = COLUNAS - set(leitor.fieldnames or ())
        if faltam:
            raise ErroCarga(f"{caminho.name}: faltam as colunas {', '.join(sorted(faltam))}")
        linhas = []
        for linha in leitor:
            if None in linha or None in linha.values():
                raise ErroCarga(f"{caminho.name}, linha {leitor.line_num}: número de colunas errado")
            linhas.append((leitor.line_num, {coluna: valor.strip() for coluna, valor in linha.items()}))
    return linhas


def _chave_do_nome(nome: str) -> str:
    return " ".join(nome.split()).lower()


def ler(base: Path, sem_data: Path) -> Leitura:
    """Os dois arquivos como uma lista só. ``ErroCarga`` no primeiro problema."""
    leitura = Leitura()
    por_nome: dict[str, list[dict]] = {}
    arquivo = base
    try:
        for numero, linha in _linhas_da_base(base):
            origem = f"{base.name}, linha {numero}"
            try:
                evento = evento_da_base(linha)
            except ErroCarga as exc:
                raise ErroCarga(f"{origem}: {exc}") from None
            leitura.links_limpos += linha["Link"].startswith("#")
            leitura.eventos.append(evento)
            leitura.origens.append((base.name, numero))
            por_nome.setdefault(_chave_do_nome(evento["nome"]), []).append(evento)
        leitura.na_base = len(leitura.eventos)
        if not leitura.eventos:
            raise ErroCarga(f"{base.name}: nenhum evento no arquivo")

        arquivo = sem_data
        for numero, texto in enumerate(sem_data.read_text(encoding="utf-8-sig").splitlines(), 1):
            if not texto.strip():
                continue
            origem = f"{sem_data.name}, linha {numero}"
            partes = [p.strip() for p in texto.split("|")]
            if len(partes) != 4 or not all(partes):
                raise ErroCarga(f"{origem}: esperava nome, última edição, o que se sabe e link, separados por |")
            nome, edicao, sabido, link = partes
            observacao = f"Última edição conhecida: {edicao}. {sabido}"
            leitura.sem_data += 1
            iguais = [e for e in por_nome.get(_chave_do_nome(nome), []) if _edicao_seguinte(e, edicao)]
            if len(iguais) == 1:
                # O mesmo evento, que a base já traz com data: o que a lista sabe vira observação dele, e ele não entra duas vezes
                iguais[0]["observacao"] = ". ".join(filter(None, (iguais[0].get("observacao"), observacao, f"Site: {link}")))
                leitura.ja_na_base += 1
                continue
            try:
                leitura.eventos.append({"nome": nome, "link": _link(link, "link"), "observacao": observacao, "fontes": [FONTE_SEM_DATA]})
            except ErroCarga as exc:
                raise ErroCarga(f"{origem}: {exc}") from None
            leitura.origens.append((sem_data.name, numero))
    except (OSError, UnicodeDecodeError, csv.Error) as exc:
        raise ErroCarga(f"{arquivo.name}: não deu para ler o arquivo ({type(exc).__name__})") from None
    return leitura


def contar(eventos: Sequence[dict]) -> Counter:
    """Quantos eventos trazem cada campo."""
    return Counter(campo for evento in eventos for campo in evento)
