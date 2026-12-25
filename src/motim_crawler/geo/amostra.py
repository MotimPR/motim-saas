"""Amostra rotulada por gente para medir o acerto do classificador (MOT-440).

``python -m motim_crawler.geo.amostra sortear --dados DIR --marca SLUG [--saida PASTA] [--semente N] [--pools DIR]``
``python -m motim_crawler.geo.amostra concordancia --pasta PASTA [--json]``

O classificador (``classificacao.py``) só se mede contra rótulos feitos por gente que não viu a saída dos modelos.
Esta ferramenta prepara e lê esses rótulos; ela não rotula nada e não chama IA nenhuma.

Desenho decidido pelo Felipe em 17/12/2026 (MOT-440):

- 40 respostas rotuladas pelo Felipe e 20 delas também por alguém do time de PR, cada uma nas 2 dimensões
  (recomendação e tom): "40 respostas × 2 dimensões + 20 do time";
- o nome rotulado é só a marca do cliente, e o sorteio é só entre as respostas em que ela aparece no texto, porque o
  classificador só roda nos nomes que o ``mencao.py`` acha;
- 10 respostas por motor. Motor com menos candidatas entra com todas, e a sobra vai aos outros. As 20 do time saem
  da amostra pela mesma regra (5 por motor);
- quem rotula vê a pergunta, a resposta e o nome. Não vê o motor, nem a saída dos modelos, nem (na planilha do time)
  os rótulos do Felipe. A ligação item → resposta fica no ``chave.json``, na mesma pasta;
- a planilha é CSV para o Excel em português: UTF-8 com BOM e separador ``;``.

Repositório público: as respostas coletadas, as planilhas e os rótulos nunca entram no git. A pasta de saída padrão
fica fora do repositório (``~/motim-geo-rotulagem/<marca>``), e a ferramenta recusa qualquer pasta dentro de um
repositório git. Ela também nunca sobrescreve uma planilha que já existe, porque pode já estar preenchida.

De onde vêm as respostas: de uma pasta com ``rodadas/<rodada>.jsonl``, o formato que a rodada grava. Do banco, essa
pasta sai do ``python -m motim_crawler.geo.historico_banco --destino <pasta fora do repo> --marca <slug>``, que só lê.
Em cada rodada vale a primeira resposta de cada pergunta e motor (como no painel), e só entram as recebidas e as
truncadas: a recusa não tem o que rotular.

A concordância entre as pessoas é o kappa de Cohen por dimensão, com o Felipe como referência e o time como leitor
(``classificacao.medir_acerto``). No tom, saem antes os itens em que alguém marcou ``nao_e_a_marca``, porque ali o tom
não existe por definição. Item que o Felipe deixou em branco não entra no par; item que só o time deixou em branco
conta como ``sem_valor``.

Códigos de saída: 0 certo; 1 erro nos dados ou na planilha; 2 argumento.
"""

from __future__ import annotations

import argparse
import csv
import io
import json
import random
import sys
import unicodedata
from collections.abc import Iterable, Mapping, Sequence
from dataclasses import dataclass
from pathlib import Path
from typing import TextIO

from motim_crawler.geo.classificacao import (NAO_E_A_MARCA, RECOMENDACOES, REGRA, TONS, VERSAO_REGRA, Acerto,
                                             medir_acerto)
from motim_crawler.geo.config import PASTA_POOLS_PADRAO, pastas_do_cadastro
from motim_crawler.geo.leitura import celulas_da_rodada
from motim_crawler.geo.motores import RECEBIDA, TRUNCADA
from motim_crawler.geo.pool import ErroPool, Pool, carregar_pools
from motim_crawler.geo.rodadas import ErroRodada, listar_rodadas

SAIDA_OK, SAIDA_FALHA, SAIDA_ARGUMENTO = 0, 1, 2

TAMANHO = 40
TAMANHO_TIME = 20
SEMENTE = 20261217
VERSAO = 1
PASTA_PADRAO = Path.home() / "motim-geo-rotulagem"

ARQUIVO_FELIPE = "rotulos_felipe.csv"
ARQUIVO_TIME = "rotulos_time.csv"
ARQUIVO_CHAVE = "chave.json"
ARQUIVO_LEIA = "LEIA-ME.txt"
SEPARADOR = ";"
COLUNAS = ("item", "pergunta", "nome", "resposta", "recomendacao", "tom", "observacao")
# O Excel guarda no máximo 32.767 caracteres numa célula e corta o resto sem avisar.
CELULA_MAX = 32767
# Célula que começa com um destes o Excel lê como fórmula: o texto vindo das IAs não pode virar fórmula.
_INICIO_DE_FORMULA = ("=", "+", "-", "@", "\t", "\r")
DESFECHOS = (RECEBIDA, TRUNCADA)
NULO = ("", "nulo", "null", "none", "-")


class ErroAmostra(ValueError):
    """Dado que não permite sortear, exportar ou ler a amostra."""


# ---------------------------------------------------------------------------------------------------------------
# Sorteio


@dataclass(frozen=True)
class Candidata:
    """Uma resposta em que a marca aparece: a unidade que pode entrar na amostra."""

    motor: str
    rodada: str
    prompt_id: str
    coletado_em: str
    pergunta: str
    nome: str
    texto: str

    @property
    def ordem(self) -> tuple[str, str, str, str]:
        return (self.motor, self.rodada, self.prompt_id, self.coletado_em)


@dataclass(frozen=True)
class Item:
    item: str
    candidata: Candidata
    time: bool


@dataclass(frozen=True)
class Amostra:
    marca: str
    semente: int
    itens: tuple[Item, ...]  # na ordem da planilha do Felipe
    ordem_time: tuple[str, ...]  # os itens do time, na ordem da planilha do time
    candidatas_por_motor: Mapping[str, int]
    longas_demais: int


def candidatas(dados: Path, pool: Pool) -> tuple[list[Candidata], int]:
    """As respostas da marca em que ela aparece no texto, e quantas ficaram fora por passar do limite da célula."""
    saida: list[Candidata] = []
    longas = 0
    for rodada in listar_rodadas(dados):
        celulas, _, _ = celulas_da_rodada(dados, rodada, {pool.slug: pool})
        for c in celulas:
            linha = c.linha
            if linha.get("marca") != pool.slug or linha.get("desfecho") not in DESFECHOS or not c.mencionada:
                continue
            texto = str(linha.get("texto") or "")
            pergunta = str(linha.get("prompt") or "")
            if len(_celula(texto)) > CELULA_MAX or len(_celula(pergunta)) > CELULA_MAX:
                longas += 1
                continue
            saida.append(Candidata(motor=str(linha["motor"]), rodada=rodada, prompt_id=str(linha["prompt_id"]),
                                   coletado_em=str(linha.get("coletado_em") or ""), pergunta=pergunta,
                                   nome=pool.marca.nome, texto=texto))
    return saida, longas


def repartir(disponiveis: Mapping[str, int], total: int) -> dict[str, int]:
    """Quantas sortear de cada estrato: partes iguais; o estrato que não tem o bastante entra com tudo e a sobra vai
    aos outros. O resto da divisão vai aos primeiros estratos em ordem alfabética, para o mesmo dado dar a mesma conta.
    """
    if total < 0 or any(v < 0 for v in disponiveis.values()):
        raise ErroAmostra("contagem negativa")
    if sum(disponiveis.values()) < total:
        raise ErroAmostra(f"só {sum(disponiveis.values())} candidatas para uma amostra de {total}")
    cota = {e: 0 for e in disponiveis}
    falta = total
    while falta:
        abertos = [e for e in sorted(disponiveis) if cota[e] < disponiveis[e]]
        for estrato in abertos:
            if not falta:
                break
            cota[estrato] += 1
            falta -= 1
    return cota


def sortear(lista: Sequence[Candidata], marca: str, *, tamanho: int = TAMANHO, tamanho_time: int = TAMANHO_TIME,
            semente: int = SEMENTE, longas_demais: int = 0) -> Amostra:
    """Sorteia a amostra estratificada por motor e, dentro dela, os itens do time. A mesma semente e as mesmas
    candidatas dão a mesma amostra, em qualquer ordem de leitura."""
    if not 0 < tamanho_time <= tamanho:
        raise ErroAmostra("o time rotula entre 1 e o tamanho da amostra")
    por_motor: dict[str, list[Candidata]] = {}
    for c in sorted(lista, key=lambda c: c.ordem):
        por_motor.setdefault(c.motor, []).append(c)
    if len({c.ordem for c in lista}) != len(lista):
        raise ErroAmostra("a mesma resposta entrou duas vezes nas candidatas")
    sorteio = random.Random(semente)
    cota = repartir({m: len(v) for m, v in por_motor.items()}, tamanho)
    escolhidas = {m: sorteio.sample(por_motor[m], cota[m]) for m in sorted(por_motor)}
    cota_time = repartir({m: len(v) for m, v in escolhidas.items()}, tamanho_time)
    do_time = {c.ordem for m in sorted(escolhidas) for c in sorteio.sample(escolhidas[m], cota_time[m])}
    todas = [c for m in sorted(escolhidas) for c in escolhidas[m]]
    sorteio.shuffle(todas)
    largura = len(str(tamanho))
    itens = tuple(Item(f"R{i:0{largura}d}", c, c.ordem in do_time) for i, c in enumerate(todas, 1))
    ordem_time = [i.item for i in itens if i.time]
    sorteio.shuffle(ordem_time)
    return Amostra(marca, semente, itens, tuple(ordem_time), {m: len(v) for m, v in sorted(por_motor.items())},
                   longas_demais)


# ---------------------------------------------------------------------------------------------------------------
# Exportação


def repositorio_que_contem(pasta: Path) -> Path | None:
    """O repositório git em que a pasta cairia (ela ou um pai com ``.git``), ou None."""
    alvo = Path(pasta).expanduser().resolve()
    for p in (alvo, *alvo.parents):
        if (p / ".git").exists():
            return p
    return None


def pasta_padrao(marca: str) -> Path:
    return PASTA_PADRAO / marca


def _celula(texto: str) -> str:
    """O texto como célula de planilha: o que o Excel leria como fórmula ganha um apóstrofo na frente."""
    return "'" + texto if texto.startswith(_INICIO_DE_FORMULA) else texto


def _escrever_csv(caminho: Path, itens: Iterable[Item]) -> None:
    with open(caminho, "x", encoding="utf-8-sig", newline="") as arquivo:
        escritor = csv.writer(arquivo, delimiter=SEPARADOR, quoting=csv.QUOTE_ALL, lineterminator="\r\n")
        escritor.writerow(COLUNAS)
        for i in itens:
            c = i.candidata
            escritor.writerow([i.item, _celula(c.pergunta), _celula(c.nome), _celula(c.texto), "", "", ""])


def _leia_me(amostra: Amostra) -> str:
    return (
        f"Amostra rotulada por gente do classificador do monitor de GEO (MOT-440), marca {amostra.marca}.\n\n"
        f"{ARQUIVO_FELIPE}: {len(amostra.itens)} respostas, para o Felipe.\n"
        f"{ARQUIVO_TIME}: {len(amostra.ordem_time)} delas, para alguém do time de PR. Quem rotula uma planilha não "
        "vê a outra.\n\n"
        "Em cada linha, leia a pergunta e a resposta e preencha, para o nome da coluna \"nome\":\n"
        f"- recomendacao: {', '.join(RECOMENDACOES)}\n"
        f"- tom: {', '.join(TONS)}. Deixe em branco quando a recomendação for {NAO_E_A_MARCA}.\n"
        "- observacao: livre, opcional.\n"
        "Acento, maiúscula e espaço não importam (\"não é a marca\" vale). Linha que você não souber, deixe em branco: "
        "ela fica fora da conta.\n"
        "Não mude a coluna item, não apague linhas e salve como CSV.\n\n"
        "A regra que o classificador segue, para consulta:\n\n" + REGRA + "\n"
        "Estes arquivos têm respostas coletadas das IAs: não vão para o git nem para canal público.\n")


def exportar(amostra: Amostra, pasta: Path) -> Path:
    """Grava as duas planilhas, a chave e o LEIA-ME na pasta. Recusa pasta dentro de repositório git e nunca
    sobrescreve: os arquivos são abertos em modo de criação exclusiva."""
    pasta = Path(pasta).expanduser().resolve()
    repositorio = repositorio_que_contem(pasta)
    if repositorio is not None:
        raise ErroAmostra(f"a pasta de saída fica dentro do repositório git {repositorio}: as respostas coletadas "
                          "não podem ir para o git. Use uma pasta fora de qualquer repositório.")
    existentes = [n for n in (ARQUIVO_FELIPE, ARQUIVO_TIME, ARQUIVO_CHAVE, ARQUIVO_LEIA) if (pasta / n).exists()]
    if existentes:
        raise ErroAmostra(f"já existe {', '.join(existentes)} em {pasta}: não sobrescrevo uma amostra que pode já "
                          "estar rotulada. Use outra pasta.")
    pasta.mkdir(parents=True, exist_ok=True)
    por_item = {i.item: i for i in amostra.itens}
    chave = {
        "versao": VERSAO, "marca": amostra.marca, "semente": amostra.semente, "versao_regra": VERSAO_REGRA,
        "candidatas_por_motor": dict(amostra.candidatas_por_motor), "longas_demais": amostra.longas_demais,
        "ordem_time": list(amostra.ordem_time),
        "itens": [{"item": i.item, "motor": i.candidata.motor, "rodada": i.candidata.rodada,
                   "prompt_id": i.candidata.prompt_id, "coletado_em": i.candidata.coletado_em, "time": i.time}
                  for i in amostra.itens],
    }
    with open(pasta / ARQUIVO_CHAVE, "x", encoding="utf-8", newline="\n") as arquivo:
        json.dump(chave, arquivo, ensure_ascii=False, indent=1)
        arquivo.write("\n")
    _escrever_csv(pasta / ARQUIVO_FELIPE, amostra.itens)
    _escrever_csv(pasta / ARQUIVO_TIME, (por_item[i] for i in amostra.ordem_time))
    with open(pasta / ARQUIVO_LEIA, "x", encoding="utf-8", newline="\n") as arquivo:
        arquivo.write(_leia_me(amostra))
    return pasta


# ---------------------------------------------------------------------------------------------------------------
# Leitura da planilha preenchida


@dataclass(frozen=True)
class Rotulo:
    recomendacao: str | None
    tom: str | None


def normalizar(valor: str | None) -> str:
    """``" Não é a Marca "`` → ``"nao_e_a_marca"``: sem acento, minúsculo, espaço e hífen viram ``_``."""
    sem_acento = "".join(ch for ch in unicodedata.normalize("NFKD", (valor or "").strip().lstrip("'"))
                         if not unicodedata.combining(ch))
    return "_".join(sem_acento.casefold().replace("-", " ").split())


def ler_planilha(caminho: Path) -> dict[str, Rotulo]:
    """Os rótulos da planilha, por item. Junta todos os erros (com a linha) numa ``ErroAmostra`` só."""
    try:
        bruto = Path(caminho).read_text(encoding="utf-8-sig")
    except UnicodeDecodeError:
        raise ErroAmostra(f"{caminho}: não é UTF-8. No Excel, salve como \"CSV UTF-8\".") from None
    primeira = bruto.split("\n", 1)[0]
    separador = SEPARADOR if SEPARADOR in primeira else ","
    leitor = csv.DictReader(io.StringIO(bruto, newline=""), delimiter=separador)
    cabecalho = [normalizar(c) for c in (leitor.fieldnames or [])]
    faltam = [c for c in ("item", "recomendacao", "tom") if c not in cabecalho]
    if faltam:
        raise ErroAmostra(f"{caminho}: faltam as colunas {', '.join(faltam)}")
    leitor.fieldnames = cabecalho
    rotulos: dict[str, Rotulo] = {}
    erros: list[str] = []
    for numero, linha in enumerate(leitor, 2):
        item = (linha.get("item") or "").strip()
        if not item:
            erros.append(f"linha {numero}: sem item")
            continue
        if item in rotulos:
            erros.append(f"linha {numero}: item {item} repetido")
            continue
        rec = normalizar(linha.get("recomendacao"))
        tom = normalizar(linha.get("tom"))
        rec_valor = None if rec in NULO else rec
        tom_valor = None if tom in NULO else tom
        if rec_valor is not None and rec_valor not in RECOMENDACOES:
            erros.append(f"linha {numero} ({item}): recomendação {linha.get('recomendacao')!r} fora de "
                         f"{', '.join(RECOMENDACOES)}")
            continue
        if tom_valor is not None and tom_valor not in TONS:
            erros.append(f"linha {numero} ({item}): tom {linha.get('tom')!r} fora de {', '.join(TONS)}")
            continue
        if rec_valor == NAO_E_A_MARCA and tom_valor is not None:
            erros.append(f"linha {numero} ({item}): com {NAO_E_A_MARCA} o tom fica em branco")
            continue
        if rec_valor is None and tom_valor is not None:
            erros.append(f"linha {numero} ({item}): tom preenchido sem a recomendação")
            continue
        rotulos[item] = Rotulo(rec_valor, tom_valor)
    if erros:
        raise ErroAmostra(f"{caminho}:\n" + "\n".join(erros))
    return rotulos


def ler_chave(pasta: Path) -> dict:
    try:
        chave = json.loads((Path(pasta) / ARQUIVO_CHAVE).read_text(encoding="utf-8"))
    except FileNotFoundError:
        raise ErroAmostra(f"sem {ARQUIVO_CHAVE} em {pasta}") from None
    except ValueError:
        raise ErroAmostra(f"{ARQUIVO_CHAVE} ilegível em {pasta}") from None
    if not isinstance(chave, dict) or chave.get("versao") != VERSAO or not isinstance(chave.get("itens"), list):
        raise ErroAmostra(f"{ARQUIVO_CHAVE} fora do formato em {pasta}")
    return chave


# ---------------------------------------------------------------------------------------------------------------
# Concordância entre as pessoas


@dataclass(frozen=True)
class Concordancia:
    recomendacao: Acerto
    tom: Acerto
    em_comum: int  # itens rotulados pelos dois lados
    felipe_em_branco: int  # itens do time que o Felipe deixou sem recomendação (fora dos pares)
    rotulados_felipe: int  # itens com recomendação na planilha do Felipe
    rotulados_time: int
    pares_felipe: int  # rótulos com valor (recomendação + tom), o que entra na porta do MOT-441
    pares_time: int

    def como_dict(self) -> dict[str, object]:
        def acerto(a: Acerto) -> dict[str, object]:
            r = (lambda v: None if v is None else round(v, 4))
            return {"n": a.n, "sem_valor": a.sem_valor, "concordancia": r(a.concordancia), "kappa": r(a.kappa)}

        return {"recomendacao": acerto(self.recomendacao), "tom": acerto(self.tom), "em_comum": self.em_comum,
                "felipe_em_branco": self.felipe_em_branco, "rotulados_felipe": self.rotulados_felipe,
                "rotulados_time": self.rotulados_time, "pares_felipe": self.pares_felipe,
                "pares_time": self.pares_time}


def _conferir_itens(nome: str, rotulos: Mapping[str, Rotulo], esperados: set[str]) -> None:
    sobram, faltam = sorted(set(rotulos) - esperados), sorted(esperados - set(rotulos))
    if sobram or faltam:
        partes = ([f"itens que não são desta amostra: {', '.join(sobram)}"] if sobram else []) + (
            [f"linhas apagadas: {', '.join(faltam)}"] if faltam else [])
        raise ErroAmostra(f"{nome}: " + "; ".join(partes))


def _pares(rotulos: Mapping[str, Rotulo]) -> int:
    return sum((r.recomendacao is not None) + (r.tom is not None) for r in rotulos.values())


def medir_concordancia(chave: Mapping, felipe: Mapping[str, Rotulo], time: Mapping[str, Rotulo]) -> Concordancia:
    """Kappa de Cohen por dimensão entre o time (leitor) e o Felipe (referência), nos itens do time."""
    todos = {str(i.get("item")) for i in chave["itens"]}
    do_time = {str(i.get("item")) for i in chave["itens"] if i.get("time") is True}
    _conferir_itens(ARQUIVO_FELIPE, felipe, todos)
    _conferir_itens(ARQUIVO_TIME, time, do_time)
    pares_rec: list[tuple[str | None, str]] = []
    pares_tom: list[tuple[str | None, str]] = []
    em_branco = em_comum = 0
    for item in sorted(do_time):
        ref, leitor = felipe[item], time[item]
        if ref.recomendacao is None:
            em_branco += 1
            continue
        em_comum += leitor.recomendacao is not None
        pares_rec.append((leitor.recomendacao, ref.recomendacao))
        if NAO_E_A_MARCA in (ref.recomendacao, leitor.recomendacao) or ref.tom is None:
            continue
        pares_tom.append((leitor.tom, ref.tom))
    return Concordancia(
        recomendacao=medir_acerto(pares_rec, RECOMENDACOES), tom=medir_acerto(pares_tom, TONS), em_comum=em_comum,
        felipe_em_branco=em_branco,
        rotulados_felipe=sum(r.recomendacao is not None for r in felipe.values()),
        rotulados_time=sum(r.recomendacao is not None for r in time.values()),
        pares_felipe=_pares(felipe), pares_time=_pares(time))


# ---------------------------------------------------------------------------------------------------------------
# Linha de comando


def _numero(v: float | None) -> str:
    return "sem valor" if v is None else f"{v:.2f}".replace(".", ",")


def _relatorio(c: Concordancia) -> str:
    linhas = [f"itens rotulados: Felipe {c.rotulados_felipe}, time {c.rotulados_time}, em comum {c.em_comum}"
              + (f" (o Felipe deixou {c.felipe_em_branco} item do time em branco)" if c.felipe_em_branco else "")]
    for nome, a in (("recomendação", c.recomendacao), ("tom", c.tom)):
        linhas.append(f"{nome}: n {a.n}, sem valor do time {a.sem_valor}, concordância {_numero(a.concordancia)}, "
                      f"kappa {_numero(a.kappa)}")
    linhas.append(f"pares com valor: Felipe {c.pares_felipe}, time {c.pares_time}, total {c.pares_felipe + c.pares_time}")
    return "\n".join(linhas)


def _argumentos() -> argparse.ArgumentParser:
    analisador = argparse.ArgumentParser(prog="python -m motim_crawler.geo.amostra",
                                         description="Amostra rotulada por gente do classificador (MOT-440).")
    comandos = analisador.add_subparsers(dest="comando", required=True)
    s = comandos.add_parser("sortear", help="sorteia a amostra e grava as planilhas fora do repositório")
    s.add_argument("--dados", required=True, help="pasta com rodadas/<rodada>.jsonl (fora do repositório)")
    s.add_argument("--marca", required=True, help="slug da marca")
    s.add_argument("--pools", help="pasta dos pools (padrão: config/geo)")
    s.add_argument("--saida", help=f"pasta de saída (padrão: {PASTA_PADRAO}/<marca>)")
    s.add_argument("--semente", type=int, default=SEMENTE)
    c = comandos.add_parser("concordancia", help="lê as planilhas preenchidas e mede a concordância")
    c.add_argument("--pasta", required=True, help="a pasta que o sortear gravou")
    c.add_argument("--json", action="store_true", help="a saída em JSON")
    return analisador


def main(argv: Sequence[str] | None = None, *, saida: TextIO | None = None, erro: TextIO | None = None) -> int:
    saida, erro = saida or sys.stdout, erro or sys.stderr
    try:
        args = _argumentos().parse_args(argv)
    except SystemExit as exc:
        return SAIDA_OK if exc.code == 0 else SAIDA_ARGUMENTO
    try:
        if args.comando == "sortear":
            pools = carregar_pools(pastas_do_cadastro(args.pools or PASTA_POOLS_PADRAO), (args.marca,))
            pool = next((p for p in pools if p.slug == args.marca), None)
            if pool is None:
                print(f"marca sem pool: {args.marca}", file=erro)
                return SAIDA_ARGUMENTO
            lista, longas = candidatas(Path(args.dados), pool)
            amostra = sortear(lista, pool.slug, semente=args.semente, longas_demais=longas)
            pasta = exportar(amostra, Path(args.saida) if args.saida else pasta_padrao(pool.slug))
            por_motor = ", ".join(f"{m} {n}" for m, n in amostra.candidatas_por_motor.items())
            na_amostra: dict[str, int] = {}
            for i in amostra.itens:
                na_amostra[i.candidata.motor] = na_amostra.get(i.candidata.motor, 0) + 1
            print(f"amostra de {len(amostra.itens)} respostas ({len(amostra.ordem_time)} também para o time) gravada "
                  f"em {pasta}", file=saida)
            print(f"candidatas por motor: {por_motor}; na amostra: "
                  f"{', '.join(f'{m} {n}' for m, n in sorted(na_amostra.items()))}"
                  + (f"; {longas} fora por passar do limite da célula do Excel" if longas else ""), file=saida)
            return SAIDA_OK
        pasta = Path(args.pasta)
        chave = ler_chave(pasta)
        resultado = medir_concordancia(chave, ler_planilha(pasta / ARQUIVO_FELIPE), ler_planilha(pasta / ARQUIVO_TIME))
        if args.json:
            print(json.dumps(resultado.como_dict(), ensure_ascii=False), file=saida)
        else:
            print(_relatorio(resultado), file=saida)
        return SAIDA_OK
    except (ErroAmostra, ErroPool, ErroRodada, OSError) as exc:
        print(str(exc), file=erro)
        return SAIDA_FALHA


if __name__ == "__main__":
    sys.exit(main())
