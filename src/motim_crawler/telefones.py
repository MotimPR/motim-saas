"""Telefone com forma de telefone, tirado do texto de uma mensagem (decisão 34).

Só serve à importação das mensagens que a própria conexão mandou ao Gaba. A
função recebe o texto, devolve os números normalizados e as contagens de
descarte, e não guarda nada do texto: nem trecho, nem contexto, nem posição.

O que vale como telefone:
- brasileiro com DDD válido: celular com 11 dígitos (DDD + 9 + 8) ou fixo com
  10 (DDD + 2 a 5 + 7), com ou sem +55, com ou sem o 0 de longa distância;
- internacional só com o DDI explícito (``+`` ou ``00``), de 8 a 15 dígitos;
- normalizado para E.164 (``+5511987654321``).

O que é recusado, com motivo contado (falso positivo custa mais que número
perdido, porque o número iria ao CRM como se fosse da pessoa):
- CPF (formatado, ou 11 dígitos colados com dígito verificador de CPF), CNPJ,
  CEP, datas e valores em dinheiro, mascarados antes de procurar telefone;
- número depois de palavra que diz o que ele é (CPF, CNPJ, CEP, pedido,
  protocolo, processo, nota, boleto, conta, agência, matrícula, PIX...);
- dígitos colados sem formatação, salvo o celular de 11 dígitos (pedido e
  protocolo costumam vir assim; o fixo de 10 dígitos colados não entra);
- número depois de palavra que diz que é de outra pessoa (dele, dela, sócio,
  secretária, assistente, esposa...): o número de terceiro citado na conversa
  não entra (decisão 34);
- forma que não fecha (DDD inexistente, tamanho errado, dígito repetido).
"""

from __future__ import annotations

import re
from collections import Counter
from dataclasses import dataclass, field
from enum import StrEnum

from motim_crawler.normalizacao import dobrar

# DDDs em uso no Brasil (plano de numeração da Anatel).
DDDS = frozenset({
    11, 12, 13, 14, 15, 16, 17, 18, 19, 21, 22, 24, 27, 28, 31, 32, 33, 34, 35, 37, 38,
    41, 42, 43, 44, 45, 46, 47, 48, 49, 51, 53, 54, 55, 61, 62, 63, 64, 65, 66, 67, 68, 69,
    71, 73, 74, 75, 77, 79, 81, 82, 83, 84, 85, 86, 87, 88, 89, 91, 92, 93, 94, 95, 96, 97, 98, 99,
})


class Descarte(StrEnum):
    PARECE_CPF = "parece_cpf"
    PARECE_CNPJ = "parece_cnpj"
    PARECE_CEP = "parece_cep"
    PARECE_DATA = "parece_data"
    PARECE_VALOR = "parece_valor"
    CONTEXTO = "contexto_nao_telefone"
    DE_TERCEIRO = "telefone_de_terceiro"
    FORMA = "forma_invalida"


@dataclass(frozen=True)
class Extracao:
    # E.164, sem repetição, na ordem em que aparecem.
    telefones: tuple[str, ...] = ()
    descartes: Counter[str] = field(default_factory=Counter)


# Máscaras aplicadas antes de procurar telefone, na ordem. Cada casamento vira
# um separador neutro (sem dígito) e conta o motivo.
_MASCARAS: tuple[tuple[Descarte, re.Pattern[str]], ...] = (
    # Dinheiro: símbolo antes, ou "reais"/"mil" depois.
    (Descarte.PARECE_VALOR, re.compile(r"(?:r\$|us\$|u\$s|€|£|\$)\s?\d[\d.,]*", re.IGNORECASE)),
    (Descarte.PARECE_VALOR, re.compile(r"(?<![\d.,])\d[\d.,]*\s?(?:reais|mil\b|milh[oõ]es|bi\b|%)", re.IGNORECASE)),
    (Descarte.PARECE_CNPJ, re.compile(r"(?<![\d+])\d{2}\.?\d{3}\.?\d{3}/\d{4}-?\d{2}(?!\d)")),
    (Descarte.PARECE_CPF, re.compile(r"(?<![\d+])\d{3}\.\d{3}\.\d{3}-?\d{2}(?!\d)")),
    (Descarte.PARECE_DATA, re.compile(r"(?<![\d+])\d{4}-\d{1,2}-\d{1,2}(?!\d)")),
    (Descarte.PARECE_DATA, re.compile(r"(?<![\d+])\d{1,2}[/.\-]\d{1,2}[/.\-]\d{2,4}(?!\d)")),
    (Descarte.PARECE_CEP, re.compile(r"(?<![\d+])\d{5}-\d{3}(?!\d)")),
)

# Candidato: dígitos com separadores de telefone (espaço simples, ponto, hífen,
# parênteses), começando opcionalmente por +. Nunca atravessa linha.
_CANDIDATO = re.compile(r"(?<![\w@/])\+?[ ]?\(?\d(?:[\d.\-()]|[ \t](?=[\d(]))*\d\)?(?![\w@/])")

# Palavra que diz o que o número é, logo antes dele (texto dobrado).
_CONTEXTO = re.compile(
    r"\b(?:cpf|cnpj|cep|rg|oab|pedido|protocolo|processo|nota fiscal|nota|nfe|nf|boleto|codigo|cod|conta|"
    r"agencia|ag|cc|matricula|inscricao|ticket|chamado|order|invoice|referencia|ref|cartao|pix|senha|id)\b"
    r"(?:\W{0,3}(?:n|no|nr|num|numero)\b\.?)?\W{0,6}$"
)
# Palavra que diz que o número é de outra pessoa, perto antes dele.
_TERCEIRO = re.compile(
    r"\b(?:dele|dela|deles|delas|his|her|their|socio|socia|secretaria|secretario|assistente|colega|"
    r"esposa|marido|filho|filha)\b"
)
_JANELA_CONTEXTO = 24
_JANELA_TERCEIRO = 40


def cpf_valido(digitos: str) -> bool:
    """Dígitos verificadores de CPF (11 dígitos, não todos iguais)."""
    if len(digitos) != 11 or not digitos.isdigit() or len(set(digitos)) == 1:
        return False
    for tamanho in (9, 10):
        soma = sum(int(d) * peso for d, peso in zip(digitos[:tamanho], range(tamanho + 1, 1, -1)))
        resto = (soma * 10) % 11 % 10
        if resto != int(digitos[tamanho]):
            return False
    return True


def _brasileiro(nacional: str) -> str | None:
    """DDD + número (10 ou 11 dígitos) em E.164, ou None se a forma não fecha."""
    if len(nacional) not in (10, 11) or int(nacional[:2]) not in DDDS:
        return None
    assinante = nacional[2:]
    if len(nacional) == 11 and assinante[0] != "9":
        return None
    if len(nacional) == 10 and assinante[0] not in "2345":
        return None
    if len(set(assinante)) <= 2:
        return None
    return "+55" + nacional


def normalizar(bruto: str) -> tuple[str | None, Descarte | None]:
    """Um candidato isolado: (E.164, None) ou (None, motivo)."""
    digitos = re.sub(r"\D", "", bruto)
    colado = bruto.strip().isdigit()
    internacional = bruto.lstrip().startswith("+")
    if not internacional and digitos.startswith("00") and not colado:
        internacional, digitos = True, digitos[2:]
    if internacional:
        if digitos.startswith("55"):
            e164 = _brasileiro(digitos[2:])
            return (e164, None) if e164 else (None, Descarte.FORMA)
        if 8 <= len(digitos) <= 15 and digitos[0] != "0" and len(set(digitos)) > 2:
            return "+" + digitos, None
        return None, Descarte.FORMA
    if colado:
        # Dígitos colados: só o celular de 11, e nunca um CPF válido.
        if len(digitos) == 11 and cpf_valido(digitos):
            return None, Descarte.PARECE_CPF
        if len(digitos) != 11:
            return None, Descarte.FORMA
        e164 = _brasileiro(digitos)
        return (e164, None) if e164 else (None, Descarte.FORMA)
    if digitos.startswith("0") and len(digitos) in (11, 12):
        digitos = digitos[1:]
    if len(digitos) in (12, 13) and digitos.startswith("55"):
        digitos = digitos[2:]
    e164 = _brasileiro(digitos)
    return (e164, None) if e164 else (None, Descarte.FORMA)


def _grupos(bruto: str) -> list[str]:
    return [g for g in re.split(r"[ \t]+", bruto.strip()) if g]


def _melhor(bruto: str) -> tuple[str | None, Descarte | None]:
    """O candidato inteiro ou, se não fecha, ele sem grupos soltos na ponta ("em 2026 11 9...")."""
    e164, motivo = normalizar(bruto)
    if e164 or motivo != Descarte.FORMA:
        return e164, motivo
    grupos = _grupos(bruto)
    for inicio in range(1, len(grupos)):
        e164, _ = normalizar(" ".join(grupos[inicio:]))
        if e164:
            return e164, None
    for fim in range(len(grupos) - 1, 0, -1):
        e164, _ = normalizar(" ".join(grupos[:fim]))
        if e164:
            return e164, None
    return None, Descarte.FORMA


def extrair(texto: str) -> Extracao:
    """Telefones com forma de telefone no texto, normalizados, e os descartes por motivo."""
    if not texto:
        return Extracao()
    descartes: Counter[str] = Counter()
    trabalho = dobrar(texto)
    for motivo, padrao in _MASCARAS:
        def _neutro(m: re.Match[str], motivo: Descarte = motivo) -> str:
            descartes[motivo.value] += 1
            return " ; " + "#" * max(0, len(m.group(0)) - 3)
        trabalho = padrao.sub(_neutro, trabalho)
    achados: list[str] = []
    for m in _CANDIDATO.finditer(trabalho):
        bruto = m.group(0)
        if sum(c.isdigit() for c in bruto) < 8:
            # Curto demais para ser telefone (ano, quantidade, ramal): nem conta.
            continue
        antes = trabalho[max(0, m.start() - _JANELA_CONTEXTO):m.start()]
        if _CONTEXTO.search(antes):
            descartes[Descarte.CONTEXTO.value] += 1
            continue
        e164, motivo = _melhor(bruto)
        if e164 is None:
            descartes[(motivo or Descarte.FORMA).value] += 1
            continue
        perto = re.split(r"[.!?\n]", trabalho[max(0, m.start() - _JANELA_TERCEIRO):m.start()])[-1]
        if _TERCEIRO.search(perto):
            descartes[Descarte.DE_TERCEIRO.value] += 1
            continue
        if e164 not in achados:
            achados.append(e164)
    return Extracao(tuple(achados), descartes)
