"""A regra de palavras do S16 (versão s16-v1): o título da vaga é da área? De que grupo e de que nível?

As listas são as das seções 4.1 e 4.2 da nota "Motor de sinais - captação do S16", lidas no título sem acento e em
minúsculas. O nível só ordena as vagas da mesma conta: a mais alta leva os pontos.
"""

from __future__ import annotations

import re

from motim_crawler.s10.texto import plano

VERSAO = "s16-v1"
_CARGO = r"(?:analista|gerente|coordenador\w*|especialista|assistente|assessor\w*|diretor\w*|head|lider|estagi\w+)"
GRUPOS = {
    "marketing": re.compile(r"\b(?:marketing|mkt|branding|brand|marca|publicidade)\b"),
    # PR e RP só com um cargo antes, ou PR antes de um cargo em inglês: soltos, são o Paraná e Ribeirão Preto
    "comunicacao": re.compile(
        r"\b(?:comunicac(?:ao|oes)|communications?|relacoes publicas|public relations|imprensa)\b"
        rf"|\b{_CARGO} (?:de |em )?(?:pr|rp)\b(?! ?/)|\bpr (?:manager|analyst|specialist|lead|director|assistant|intern)\b"),
    "conteudo": re.compile(r"\b(?:conteudos?|content|social media|midias? socia(?:l|is)|redes? socia(?:l|is)|redator\w*|copywrit\w+"
                           r"|jornalis\w+|editorial|conteudista)\b"),
}
# Vaga que não conta, seja qual for o resto do título
_FORA = (
    ("banco_de_talentos", re.compile(r"\bbanco de (?:talentos?|curriculos?|vagas)\b|\bcadastro (?:de )?reserva\b|\btalent (?:pool|bank|community)\b"
                                     r"|\bcandidatura espontanea\b")),
    ("vaga_de_teste", re.compile(r"\bteste?\b")),
    ("aula", re.compile(r"\b(?:professor\w*|instrutor\w*|docente)\b|\bconteudista (?:medic|farmac|de (?:medic|farmac|enferm))")),
    ("ponto_de_venda", re.compile(r"\bpromotor\w*\b")),
)
# Expressão que parece da área e não é: sai do título, e vale o que sobrar ("Marketing e Trade Marketing" conta)
_PARECE = re.compile(r"\btrade (?:marketing|mkt)\b|\bcomunicacao (?:visual|de dados)\b|\binformacao e comunicacao\b|\bmoderacao de conteudos?\b|\bcontent moderat\w+")
_NIVEIS = re.compile(r"\b(?:(?P<n9>diretor\w*|director|head|vp|cmo|chief)|(?P<n8>gerente|gestor\w*|manager)"
                     r"|(?P<n7>coordenador\w*|coordenacao|coordinator|supervisor\w*|lider\w*|lead)|(?P<n6>especialista|specialist)"
                     r"|(?P<n2>assistente|assistant)|(?P<n1>auxiliar)|(?P<n0>estagi\w+|intern|trainee|aprendiz)|(?P<n4>analista|analyst))\b")


def classifica(titulo: str) -> tuple[str | None, str]:
    """O grupo do termo que aparece primeiro no título e, sem grupo, o motivo de a vaga não contar."""
    texto = plano(titulo)
    limpo = _PARECE.sub(" ", texto)
    achados = sorted((m.start(), grupo) for grupo, padrao in GRUPOS.items() if (m := padrao.search(limpo)))
    if not achados:
        return None, "parece_mas_nao_e" if limpo != texto else "sem_termo"
    for motivo, padrao in _FORA:
        if padrao.search(texto):
            return None, motivo
    return achados[0][1], ""


def nivel(titulo: str) -> int:
    """De 0 (estágio) a 9 (direção), pelo primeiro cargo do título. Sem cargo dito, conta como analista (4)."""
    texto = plano(titulo)
    achado = _NIVEIS.search(texto)
    valor = int(achado.lastgroup[1:]) if achado else 4
    if valor == 4:
        valor += bool(re.search(r"\b(?:senior|sr)\b", texto)) - bool(re.search(r"\b(?:junior|jr)\b", texto))
    return valor
