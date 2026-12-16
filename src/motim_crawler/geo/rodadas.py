"""As respostas gravadas: um arquivo por rodada, uma linha JSON por resposta.

``<dados>/rodadas/<rodada>.jsonl``. A rodada é o dia da coleta no horário de
Brasília (``2026-12-15``), com sufixo opcional para uma segunda rodada no
mesmo dia (``2026-12-15-b``). A chave de uma linha é rodada, marca, pergunta e
motor: rodar de novo a mesma rodada só faz o que falta.

A linha guarda o que a IA devolveu (texto, fontes, consultas, corpo cru) e o
que foi pedido (texto da pergunta, modelo, versão da configuração e do pool).
Menção de marca não é gravada: é calculada na leitura, com o pool de hoje,
para que um apelido novo valha também para as respostas antigas.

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
_RODADA = re.compile(r"^\d{4}-\d{2}-\d{2}(?:-[a-z0-9]{1,12})?$")
Chave = tuple[str, str, str]  # marca, id da pergunta, motor


class ErroRodada(ValueError):
    """Nome de rodada inválido."""


def rodada_do_dia(momento: datetime) -> str:
    if momento.tzinfo is None:
        raise ValueError("o momento da rodada precisa de fuso horário")
    return momento.astimezone(BRASILIA).strftime("%Y-%m-%d")


def conferir_rodada(rodada: str) -> str:
    if not _RODADA.match(rodada):
        raise ErroRodada(f"rodada inválida: {rodada!r} (AAAA-MM-DD, com sufixo opcional como -b)")
    return rodada


def arquivo_da_rodada(dados: Path, rodada: str) -> Path:
    return Path(dados) / "rodadas" / f"{conferir_rodada(rodada)}.jsonl"


def listar_rodadas(dados: Path) -> list[str]:
    """As rodadas gravadas, da mais antiga para a mais nova."""
    pasta = Path(dados) / "rodadas"
    if not pasta.is_dir():
        return []
    return sorted(p.stem for p in pasta.glob("*.jsonl") if _RODADA.match(p.stem))


def ler_rodada(dados: Path, rodada: str) -> tuple[list[dict], int]:
    """As linhas da rodada e quantas estavam ilegíveis (processo morto no meio de uma gravação)."""
    caminho = arquivo_da_rodada(dados, rodada)
    if not caminho.is_file():
        return [], 0
    linhas, ilegiveis = [], 0
    with caminho.open(encoding="utf-8") as arquivo:
        for bruta in arquivo:
            if not bruta.strip():
                continue
            try:
                linha = json.loads(bruta)
            except ValueError:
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

    def __init__(self, dados: Path, rodada: str) -> None:
        self.caminho = arquivo_da_rodada(dados, rodada)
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
