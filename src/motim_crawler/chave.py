"""Chave forte: o identificador do perfil do LinkedIn tirado da URL.

Regras:
- só o caminho ``/in/<slug>`` conta (fora /company/, /school/, /pub/dir/...);
- sem parâmetros nem fragmento;
- minúsculas, sem barra final, ignorando o subdomínio (www., br., pt.);
- SEM tirar acento: "josé-silva" e "jose-silva" podem ser perfis diferentes.
  O percent-encoding é decodificado, porque é só outra grafia do mesmo slug.

A versão do formato fica gravada com o identificador. Mudar a regra é
migração com simulação das colisões.
"""

from __future__ import annotations

from urllib.parse import unquote, urlsplit

VERSAO_CHAVE = 1
TIPO_CHAVE_FORTE = "linkedin_slug"


def chave_forte(url: str) -> str | None:
    texto = url.strip()
    if not texto:
        return None
    if "://" not in texto:
        texto = "https://" + texto
    try:
        partes = urlsplit(texto)
        host = (partes.hostname or "").lower()
    except ValueError:
        return None
    if partes.scheme.lower() not in ("http", "https"):
        return None
    if host != "linkedin.com" and not host.endswith(".linkedin.com"):
        return None
    segmentos = [s for s in unquote(partes.path).split("/") if s]
    if len(segmentos) < 2 or segmentos[0].lower() != "in":
        return None
    slug = segmentos[1].strip().lower()
    return slug or None
