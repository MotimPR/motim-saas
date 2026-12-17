"""As respostas gravadas: um arquivo por rodada, uma linha JSON por resposta.

``<dados>/rodadas/<rodada>.jsonl``. A rodada é o dia da coleta no horário de
Brasília (``2026-12-15``), com sufixo opcional para uma segunda rodada no
mesmo dia (``2026-12-15-b``). Na execução agendada, o dia é o da hora marcada,
e não o da hora em que ela roda (``rodada_agendada``, MOT-445). A chave de uma
linha é rodada, marca, pergunta e motor: rodar de novo a mesma rodada só faz
o que falta.

A linha guarda o que a IA devolveu (texto, fontes, consultas, corpo cru) e o
que foi pedido (texto da pergunta, modelo, versão da configuração e do pool).
Menção de marca não é gravada: é calculada na leitura, com o pool de hoje,
para que um apelido novo valha também para as respostas antigas.

A pergunta que terminou sem resposta (erro, falta de crédito, erro passageiro
esgotado, motor parado) ganha uma linha em ``<dados>/rodadas/<rodada>.falhas.jsonl``,
com o desfecho, o motivo e o custo perdido, para que tudo vá ao banco (regra do
Felipe de 16/12/2026). Esse arquivo não entra na leitura nem na retomada: a
pergunta que falhou é refeita na próxima execução da rodada.

Os rótulos do classificador de recomendação e tom (MOT-437) ficam em
``<dados>/rodadas/<rodada>.classificacoes.jsonl``, uma linha por chamada de um
classificador a uma resposta (o formato está em ``classificar_rodada.py``). Esse
arquivo também não entra na leitura nem na retomada da coleta.

A pasta de dados fica fora do git (``data/``). É dado coletado de cliente.
"""

from __future__ import annotations

import json
import re
import threading
from datetime import datetime, timedelta, timezone
from pathlib import Path

VERSAO_LINHA = 1
BRASILIA = timezone(timedelta(hours=-3))
# fullmatch e só ASCII: o "$" do match aceitaria um "\n" no fim, e o "\d" sem re.ASCII, dígito de outra escrita.
_RODADA = re.compile(r"[0-9]{4}-[0-9]{2}-[0-9]{2}(?:-[a-z0-9]{1,12})?", re.ASCII)
Chave = tuple[str, str, str]  # marca, id da pergunta, motor
SUFIXO_FALHAS = ".falhas"
SUFIXO_CLASSIFICACOES = ".classificacoes"
SUFIXOS = (SUFIXO_FALHAS, SUFIXO_CLASSIFICACOES)


class ErroRodada(ValueError):
    """Nome de rodada inválido."""


class ErroAgenda(ErroRodada):
    """Expressão de cron que o cálculo da rodada agendada não entende."""


def rodada_do_dia(momento: datetime) -> str:
    if momento.tzinfo is None:
        raise ValueError("o momento da rodada precisa de fuso horário")
    return momento.astimezone(BRASILIA).strftime("%Y-%m-%d")


def rodada_agendada(agora: datetime, agenda: str) -> str:
    """A rodada de uma execução agendada: o dia, em Brasília, da hora MARCADA, e não da hora em que ela roda.

    O agendador do GitHub atrasa neste repositório (de 13,2 a 21,6 h em 8 das 15 execuções agendadas do S10, de
    25/11 a 16/12/2026), e ele entrega só a expressão do cron (``github.event.schedule``), não a hora marcada. A
    hora marcada é a última ocorrência do cron que não passa de ``agora``. O cron do GitHub é em UTC.

    Entende só a forma ``M H * * D``: minuto e hora fixos, dia do mês e mês livres, e dias da semana como ``*``,
    lista e intervalo (``1-5``, ``1,3,5``; 0 e 7 são domingo). Outra forma levanta ErroAgenda, e a execução fica
    vermelha: data no chute não vai ao banco. Um atraso acima de 24 h não se distingue de uma ocorrência mais nova.
    """
    if agora.tzinfo is None:
        raise ValueError("o momento da rodada precisa de fuso horário")
    campos = agenda.split()
    if len(campos) != 5 or campos[2] != "*" or campos[3] != "*":
        raise ErroAgenda(f"agenda fora da forma 'M H * * D': {agenda!r}")
    minuto, hora = _numero(campos[0], 59, agenda), _numero(campos[1], 23, agenda)
    dias = _dias_da_semana(campos[4], agenda)
    utc = agora.astimezone(timezone.utc)
    for atras in range(8):
        dia = utc.date() - timedelta(days=atras)
        marcada = datetime(dia.year, dia.month, dia.day, hora, minuto, tzinfo=timezone.utc)
        # No cron, 0 é domingo; no Python, 0 é segunda.
        if marcada <= utc and (dia.weekday() + 1) % 7 in dias:
            return rodada_do_dia(marcada)
    raise ErroAgenda(f"agenda sem ocorrência na última semana: {agenda!r}")  # não acontece: dias nunca é vazio


def _numero(campo: str, maximo: int, agenda: str) -> int:
    if not re.fullmatch(r"[0-9]{1,2}", campo, re.ASCII) or int(campo) > maximo:
        raise ErroAgenda(f"agenda com minuto ou hora que não é um número fixo: {agenda!r}")
    return int(campo)


def _dias_da_semana(campo: str, agenda: str) -> frozenset[int]:
    if campo == "*":
        return frozenset(range(7))
    dias: set[int] = set()
    for parte in campo.split(","):
        trecho = re.fullmatch(r"([0-7])(?:-([0-7]))?", parte, re.ASCII)
        if not trecho or (trecho[2] is not None and int(trecho[2]) < int(trecho[1])):
            raise ErroAgenda(f"agenda com dia da semana que não é número, lista ou intervalo: {agenda!r}")
        fim = int(trecho[2]) if trecho[2] is not None else int(trecho[1])
        dias.update(d % 7 for d in range(int(trecho[1]), fim + 1))
    return frozenset(dias)


def conferir_rodada(rodada: str) -> str:
    if not _RODADA.fullmatch(rodada):
        raise ErroRodada(f"rodada inválida: {rodada!r} (AAAA-MM-DD, com sufixo opcional como -b)")
    return rodada


def arquivo_da_rodada(dados: Path, rodada: str) -> Path:
    return Path(dados) / "rodadas" / f"{conferir_rodada(rodada)}.jsonl"


def arquivo_de_falhas(dados: Path, rodada: str) -> Path:
    return Path(dados) / "rodadas" / f"{conferir_rodada(rodada)}{SUFIXO_FALHAS}.jsonl"


def arquivo_de_classificacoes(dados: Path, rodada: str) -> Path:
    return Path(dados) / "rodadas" / f"{conferir_rodada(rodada)}{SUFIXO_CLASSIFICACOES}.jsonl"


def listar_rodadas(dados: Path) -> list[str]:
    """As rodadas gravadas, da mais antiga para a mais nova."""
    pasta = Path(dados) / "rodadas"
    if not pasta.is_dir():
        return []
    return sorted(p.stem for p in pasta.glob("*.jsonl") if _RODADA.fullmatch(p.stem))


def listar_falhas(dados: Path) -> list[str]:
    """As rodadas que têm arquivo de falhas, da mais antiga para a mais nova."""
    return _listar_com_sufixo(dados, SUFIXO_FALHAS)


def listar_classificacoes(dados: Path) -> list[str]:
    """As rodadas que têm arquivo de classificações, da mais antiga para a mais nova."""
    return _listar_com_sufixo(dados, SUFIXO_CLASSIFICACOES)


def _listar_com_sufixo(dados: Path, sufixo: str) -> list[str]:
    pasta = Path(dados) / "rodadas"
    if not pasta.is_dir():
        return []
    fim = f"{sufixo}.jsonl"
    nomes = (p.name[: -len(fim)] for p in pasta.glob(f"*{fim}"))
    return sorted(n for n in nomes if _RODADA.fullmatch(n))


def ler_rodada(dados: Path, rodada: str) -> tuple[list[dict], int]:
    """As linhas da rodada e quantas estavam ilegíveis (processo morto no meio de uma gravação)."""
    return _ler(arquivo_da_rodada(dados, rodada))


def ler_falhas(dados: Path, rodada: str) -> tuple[list[dict], int]:
    """As linhas de falha da rodada e quantas estavam ilegíveis."""
    return _ler(arquivo_de_falhas(dados, rodada))


def ler_classificacoes(dados: Path, rodada: str) -> tuple[list[dict], int]:
    """As linhas de classificação da rodada e quantas estavam ilegíveis."""
    return _ler(arquivo_de_classificacoes(dados, rodada))


def _ler(caminho: Path) -> tuple[list[dict], int]:
    if not caminho.is_file():
        return [], 0
    linhas, ilegiveis = [], 0
    # Lido em bytes e decodificado linha a linha: a linha cortada no meio de um caractere conta só como ilegível.
    with caminho.open("rb") as arquivo:
        for bruta in arquivo:
            if not bruta.strip():
                continue
            try:
                linha = json.loads(bruta.decode("utf-8"))
            except ValueError:  # o UnicodeDecodeError também é ValueError
                ilegiveis += 1
                continue
            if isinstance(linha, dict) and all(isinstance(linha.get(c), str) for c in ("marca", "prompt_id", "motor")):
                linhas.append(linha)
            else:
                ilegiveis += 1
    return linhas, ilegiveis


def chave(linha: dict) -> Chave:
    return (linha["marca"], linha["prompt_id"], linha["motor"])


class Gravador:
    """Acrescenta linhas ao arquivo da rodada. Seguro para várias threads; grava no disco a cada linha."""

    def __init__(self, dados: Path, rodada: str, *, falhas: bool = False, classificacoes: bool = False) -> None:
        if falhas and classificacoes:
            raise ValueError("o arquivo é de falhas ou de classificações, não dos dois")
        arquivo = arquivo_de_falhas if falhas else arquivo_de_classificacoes if classificacoes else arquivo_da_rodada
        self.caminho = arquivo(dados, rodada)
        self._trava = threading.Lock()

    def gravar(self, linha: dict) -> None:
        texto = json.dumps(linha, ensure_ascii=False, separators=(",", ":"))
        with self._trava:
            self.caminho.parent.mkdir(parents=True, exist_ok=True)
            # Uma linha cortada no fim do arquivo não pode colar na próxima.
            falta_quebra = False
            if self.caminho.is_file() and self.caminho.stat().st_size:
                with self.caminho.open("rb") as existente:
                    existente.seek(-1, 2)
                    falta_quebra = existente.read(1) != b"\n"
            with self.caminho.open("a", encoding="utf-8", newline="\n") as arquivo:
                arquivo.write(("\n" if falta_quebra else "") + texto + "\n")
