"""Escrita atômica de arquivo que outra ferramenta lê (relatório, resumo).

Escreve num temporário no MESMO diretório e troca com ``os.replace``, que é
atômico no mesmo sistema de arquivos. Quem lê vê o arquivo velho inteiro ou o
novo inteiro, nunca a metade. No Windows o replace falha com PermissionError
enquanto outro programa segura o destino aberto (antivírus, planilha, editor),
então há uma nova tentativa curta. O encoding padrão é UTF-8; o XML do
Agendador de Tarefas do Windows sai em UTF-16, que o ``schtasks`` lê sem erro.
"""

from __future__ import annotations

import os
import sys
import tempfile
import time
from collections.abc import Callable
from pathlib import Path

TENTATIVAS_WINDOWS = 5
ESPERA_SEGUNDOS = 0.1


def escrever_atomico(
    destino: Path,
    conteudo: str,
    *,
    substituir: Callable[[str, str], None] = os.replace,
    windows: bool | None = None,
    dormir: Callable[[float], None] = time.sleep,
    encoding: str = "utf-8",
) -> None:
    destino = Path(destino)
    destino.parent.mkdir(parents=True, exist_ok=True)
    if windows is None:
        windows = sys.platform == "win32"
    descritor, temporario = tempfile.mkstemp(prefix=f".{destino.name}.", suffix=".tmp", dir=destino.parent)
    try:
        with os.fdopen(descritor, "w", encoding=encoding, newline="\n") as arquivo:
            arquivo.write(conteudo)
            arquivo.flush()
            os.fsync(arquivo.fileno())
        tentativas = TENTATIVAS_WINDOWS if windows else 1
        for tentativa in range(1, tentativas + 1):
            try:
                substituir(temporario, str(destino))
                return
            except PermissionError:
                if tentativa == tentativas:
                    raise
                dormir(ESPERA_SEGUNDOS * tentativa)
    except BaseException:
        try:
            os.unlink(temporario)
        except FileNotFoundError:
            pass
        raise
