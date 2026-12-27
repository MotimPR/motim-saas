"""A regra de palavras do S16 (versão s16-v1): o título da vaga é da área? De que grupo e de que nível?

As listas são as das seções 4.1 e 4.2 da nota "Motor de sinais - captação do S16", lidas no título sem acento e em
minúsculas. O nível só ordena as vagas da mesma conta: a mais alta leva os pontos.
"""

from __future__ import annotations

import re

from motim_crawler.s10.texto import plano

VERSAO = "s16-v1"
_CARGO = r"(?:analista|gerente|coordenador\w*|especialista|assistente|assessor\w*|diretor\w*|head|lider|estagi\w+)"
_SENIORIDADE = r"(?:senior|sr|pleno|pl|junior|jr)\.?"
# Com "de" ou "em" no meio, o cargo pode vir com a senioridade, e outros cargos valem
_CARGO_DE = rf"(?:{_CARGO}|auxiliar|aprendiz|trainee|consultor\w*)(?: {_SENIORIDADE})? (?:de|em)"
_UF = "(?:ac|al|ap|am|ba|ce|df|es|go|ma|mt|ms|mg|pa|pb|pe|pi|rj|rn|rs|ro|rr|sc|sp|se|to)"
GRUPOS = {
    "marketing": re.compile(r"\b(?:marketing|mkt|branding|brand|marcas?|publicidade|publicitari[oa]s?)\b"),
    # PR e RP só com um cargo antes, ou PR antes de um cargo em inglês: soltos, são o Paraná e Ribeirão Preto. Em "Analista
    # de PR, SP" a sigla é o lugar da vaga; em "Gerente PR, SC" e "Gerente de PR e SC", os estados que o cargo atende.
    # Sem "de", a senioridade antes da sigla só vale para RP: "Analista Pleno RP" conta, e "Analista Jr PR" é o Paraná.
    "comunicacao": re.compile(
        r"\b(?:comunicac(?:ao|oes)|communications?|relacoes publicas|public relations|imprensa|endomarketing)\b"
        rf"|\b{_CARGO_DE} (?:pr|rp)\b(?!(?: ?/ ?| e ){_UF}\b|, {_UF}(?:,| e|, e) {_UF}\b)"
        rf"|\b{_CARGO} (?:pr|(?:{_SENIORIDADE} )?rp)\b(?! ?/|(?:,| e|, e) {_UF}\b)|\bpr (?:manager|analyst|specialist|lead|director|assistant|intern)\b"),
    "conteudo": re.compile(r"\b(?:conteudos?|content|social media|social midias?|midias? socia(?:l|is)|redes? socia(?:l|is)|redator\w*|copywrit\w+"
                           r"|jornalis\w+|editorial|conteudista)\b"),
}
# Vaga que não conta, seja qual for o resto do título
_FORA = (
    ("banco_de_talentos", re.compile(r"\bbanco de (?:talentos?|curriculos?|vagas)\b|\b(?:banco|cadastro) (?:de )?reservas?\b"
                                     r"|\btalent (?:pool|bank|community)\b|\bcandidatura espontanea\b")),
    ("vaga_de_teste", re.compile(r"\bteste?\b")),
    ("aula", re.compile(r"\b(?:professor\w*|instrutor\w*|docente)\b|\bconteudista (?:medic|farmac|de (?:medic|farmac|enferm))")),
    ("ponto_de_venda", re.compile(r"\bpromotor\w*\b")),
)
# Expressão que parece da área e não é: sai do título, e vale o que sobrar ("Marketing e Trade Marketing" conta)
_PARECE = re.compile(r"\btrade (?:marketing|mkt)\b|\btele (?:marketing|comunicac(?:ao|oes))\b|\bcomunicacao (?:visual|de dados)\b"
                     r"|\binformacao e comunicacao\b|\bmoderacao de conteudos?\b|\bcontent moderat\w+"
                     r"|\bmarcas? proprias?\b|\bmarcas?(?: e|,) patentes?\b|\bpatentes?(?: e|,) marcas?\b|\bregistros? de marcas?\b")
# O cargo que tira um termo: endomarketing em cargo de RH e redator em cargo jurídico. Outro termo da área segue valendo.
_ANULA = ((re.compile(rf"\b(?:{_CARGO_DE} |{_CARGO} )(?:rh|recursos humanos|gente e gestao|departamento pessoal|dho)\b.*\bendomarketing\b"),
           re.compile(r"\bendomarketing\b")),
          (re.compile(r"\b(?:advogad\w*|juridic\w*|paralegal)\b"), re.compile(r"\bredator\w*")))
# O posto logo depois do ofício é o que vale: "Redator Auxiliar" é auxiliar, e "Redator-chefe" é chefe
_SEM_POSTO = (r"(?! \(?(?:diretor(?:a|es|as)?|director|head|chefe|gerente|manager|coordenador\w*|coordinator|supervisor\w*|lider|lead"
              r"|especialista|specialist|assistente|assistant|auxiliar|trainee|intern)\b)")
_NIVEIS = re.compile(r"\b(?:(?P<n9>diretor(?:a|es|as)?|vice president[ea]|director|head|vp|cmo|chief)|(?P<n8>gerente|chefe|gestor\w*|manager)"
                     r"|(?P<n7>coordenador\w*|coord|coordinator|supervisor\w*|lider\w*|lead)|(?P<n6>especialista|specialist)|(?P<n2>assistente|assistant)"
                     r"|(?P<n1>auxiliar)|(?P<n0>estagi\w+|intern|trainee|aprendiz(?:es)?)|(?P<n4>(?:analista|analyst|assessor(?:a|es|as)?|redator\w*|jornalista"
                     r"|copywriter|publicitari[oa]|designer|produtor\w*)" + _SEM_POSTO + r"))\b")
# Estágio e aprendiz valem em qualquer lugar do título ("Analista de Marketing (Estágio)"), menos em "Coordenador de Estágio"
_ESTAGIO = re.compile(r"(?<!\bde )(?<!\bdo )(?<!\bdos )\b(?:estagi\w+|aprendiz(?:es)?)\b")
# A área só diz o cargo quando não há cargo de gente e ela abre ou fecha o título: em "Redator - Gerência de Comunicação" é o setor
_AREA = r"(?:(?P<n9>(?:vice )?presidencia|diretoria)|(?P<n8>gerencia)|(?P<n7>coordenacao))\b"
_AREAS = (re.compile(rf"(?:(?:vagas?|oportunidades?)\b(?: (?:para|de|a)\b| ?[:-])* )?{_AREA}"),
          re.compile(rf"(?<! a )(?<! da )(?<! de )(?<! na )(?<! em )(?<! para )\b{_AREA}\)?$"))


def _texto(titulo: str) -> str:
    """O título que as regras leem: sem o "(a)" do cargo e com espaço no lugar do hífen entre letras ("Trade-Marketing").
    PR colado no cargo pelo hífen ou pelo "(a)" fica separado: em "Gerente-PR" e "Coordenador(a) PR", é o estado."""
    texto = re.sub(r"(?<=[a-z])(?: ?\((?:a|o|as|os)\)|[-‐‑]) ?(?=pr\b)", " - ", plano(titulo))
    return re.sub(r"(?<=[a-z])[-‐‑](?=[a-z])", " ", re.sub(r"(?<=[a-z]) ?\((?:a|o|as|os)\)", "", texto))


def classifica(titulo: str) -> tuple[str | None, str]:
    """O grupo do termo que aparece primeiro no título e, sem grupo, o motivo de a vaga não contar."""
    texto = _texto(titulo)
    limpo = _PARECE.sub(" ", texto)
    for cargo, termo in _ANULA:
        if cargo.search(limpo):
            limpo = termo.sub(" ", limpo)
    achados = sorted((m.start(), grupo) for grupo, padrao in GRUPOS.items() if (m := padrao.search(limpo)))
    if not achados:
        return None, "parece_mas_nao_e" if limpo != texto else "sem_termo"
    for motivo, padrao in _FORA:
        if padrao.search(texto):
            return None, motivo
    return achados[0][1], ""


def nivel(titulo: str) -> int:
    """De 0 (estágio) a 9 (direção), pelo primeiro cargo do título; sem cargo de gente, pela área. Sem nada dito, analista (4)."""
    texto = _texto(titulo)
    if _ESTAGIO.search(texto):
        return 0
    achado = _NIVEIS.search(texto) or _AREAS[0].match(texto) or _AREAS[1].search(texto)
    valor = int(achado.lastgroup[1:]) if achado else 4
    if valor == 4:
        valor += bool(re.search(r"\b(?:senior|sr)\b", texto)) - bool(re.search(r"\b(?:junior|jr)\b", texto))
    return valor
