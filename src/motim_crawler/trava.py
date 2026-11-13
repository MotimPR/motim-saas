"""Trava do sistema operacional contra duas rodadas no mesmo banco.

Trava um arquivo ``<banco>.lock`` sem esperar: ``msvcrt.locking`` no Windows e
``fcntl.flock`` no Linux e no macOS. O sistema solta a trava quando o
processo morre, então queda e kill não deixam trava órfã.
"""

from __future__ import annotations

import os
import sys
from pathlib import Path
from types import TracebackType


class TravaOcupada(RuntimeError):
    """Outra rodada segura a trava deste banco. A CLI sai com código 4."""


def caminho_trava(banco: Path) -> Path:
    return banco.with_name(banco.name + ".lock")


class TravaBanco:
    def __init__(self, banco: Path) -> None:
        self.caminho = caminho_trava(banco)
        self._arquivo = None

    def adquirir(self) -> None:
        arquivo = open(self.caminho, "a+b")
        try:
            if sys.platform == "win32":
                import msvcrt

                arquivo.seek(0)
                msvcrt.locking(arquivo.fileno(), msvcrt.LK_NBLCK, 1)
            else:
                import fcntl

                fcntl.flock(arquivo.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError as exc:
            arquivo.close()
            raise TravaOcupada(
                f"outra rodada já está usando este banco (trava em {self.caminho}). "
                "Espere ela terminar; não apague o arquivo de trava."
            ) from exc
        arquivo.seek(0)
        arquivo.truncate()
        arquivo.write(str(os.getpid()).encode("ascii"))
        arquivo.flush()
        self._arquivo = arquivo

    def soltar(self) -> None:
        if self._arquivo is None:
            return
        try:
            if sys.platform == "win32":
                import msvcrt

                self._arquivo.seek(0)
                msvcrt.locking(self._arquivo.fileno(), msvcrt.LK_UNLCK, 1)
            else:
                import fcntl

                fcntl.flock(self._arquivo.fileno(), fcntl.LOCK_UN)
        finally:
            self._arquivo.close()
            self._arquivo = None

    def __enter__(self) -> "TravaBanco":
        self.adquirir()
        return self

    def __exit__(self, tipo: type[BaseException] | None, valor: BaseException | None, tb: TracebackType | None) -> None:
        self.soltar()
