"""Extração de telefone do texto de mensagem (decisão 34): forma de telefone, sem falso positivo."""

import pytest

from motim_crawler.contatos import normalizar_email
from motim_crawler.telefones import cpf_valido, extrair, normalizar


@pytest.mark.parametrize("texto, esperado", [
    ("Meu celular é (11) 98765-4321, me liga", "+5511987654321"),
    ("me liga no 11 98765-4321", "+5511987654321"),
    ("cel: 11987654321", "+5511987654321"),
    ("fixo do escritório (11) 3456-7890", "+551134567890"),
    ("+55 (21) 98765-4321", "+5521987654321"),
    ("+55 21 3456-7890", "+552134567890"),
    ("0055 21 98765 4321", "+5521987654321"),
    ("011 98765-4321", "+5511987654321"),
    ("55 11 98765-4321", "+5511987654321"),
    ("11.98765.4321", "+5511987654321"),
    ("Em 2026 11 98765-4321, combinado", "+5511987654321"),
    ("call me at +1 415 555 0123", "+14155550123"),
    ("UK: +44 20 7946 0958", "+442079460958"),
])
def test_acha_e_normaliza_para_e164(texto, esperado):
    assert extrair(texto).telefones == (esperado,)


@pytest.mark.parametrize("texto, motivo", [
    ("CPF 529.982.247-25", "parece_cpf"),
    ("meu cpf: 52998224725", "contexto_nao_telefone"),
    ("52998224725", "parece_cpf"),                       # 11 dígitos colados com dígito de CPF
    ("CNPJ 12.345.678/0001-95", "parece_cnpj"),
    ("CEP 01310-100", "parece_cep"),
    ("01310-100", "parece_cep"),
    ("em 10/11/2026 às 14h", "parece_data"),
    ("dia 2026-11-12", "parece_data"),
    ("10.11.2026", "parece_data"),
    ("R$ 1.234.567,00", "parece_valor"),
    ("US$ 1500000", "parece_valor"),
    ("11987654321 reais", "parece_valor"),
    ("pedido 11987654321", "contexto_nao_telefone"),
    ("pedido nº 11 98765-4321", "contexto_nao_telefone"),
    ("protocolo: 2198765-4321", "contexto_nao_telefone"),
    ("nota fiscal 1198765 4321", "contexto_nao_telefone"),
    ("1134567890", "forma_invalida"),                    # fixo colado: parece código
    ("(10) 98765-4321", "forma_invalida"),               # DDD que não existe
    ("(11) 88765-4321", "forma_invalida"),               # celular sem o 9
    ("11 99999-9999", "forma_invalida"),                 # dígito repetido
    ("+0 12345678", "forma_invalida"),
    ("o número da minha secretária é 11 98765-4321", "telefone_de_terceiro"),
    ("fala com ele, o telefone dele é (11) 98765-4321", "telefone_de_terceiro"),
    ("call her at +1 415 555 0123", "telefone_de_terceiro"),
])
def test_recusa_o_que_nao_e_telefone_da_pessoa(texto, motivo):
    extracao = extrair(texto)
    assert extracao.telefones == ()
    assert extracao.descartes == {motivo: 1}


def test_numero_curto_nem_conta():
    # Ano, quantidade e ramal não são candidatos: nem viram descarte.
    extracao = extrair("Somos 25 pessoas, ramal 1234, desde 1998, sala 302")
    assert extracao.telefones == () and not extracao.descartes


def test_terceiro_so_vale_na_mesma_frase():
    extracao = extrair("Falei com a esposa ontem. Meu celular é (11) 98765-4321")
    assert extracao.telefones == ("+5511987654321",)


def test_varios_telefones_sem_repetir_e_na_ordem():
    texto = "Cel (21) 98765-4321, fixo (21) 3456-7890, de novo: 21987654321"
    assert extrair(texto).telefones == ("+5521987654321", "+552134567890")


def test_mistura_de_falso_positivo_e_telefone():
    texto = "CPF 529.982.247-25, pedido 123456789012, R$ 50,00 em 01/02/2026. WhatsApp: +55 11 98765-4321"
    extracao = extrair(texto)
    assert extracao.telefones == ("+5511987654321",)
    assert extracao.descartes["parece_cpf"] == 1 and extracao.descartes["parece_valor"] == 1


def test_texto_vazio():
    assert extrair("").telefones == ()


def test_normalizar_isolado():
    assert normalizar("(11) 98765-4321") == ("+5511987654321", None)
    assert normalizar("98765-4321")[0] is None  # sem DDD não dá E.164


def test_cpf_valido():
    assert cpf_valido("52998224725") and not cpf_valido("52998224724") and not cpf_valido("11111111111")


@pytest.mark.parametrize("bruto, esperado", [
    ("Fulana.Exemplo@Exemplo.INVALID", "fulana.exemplo@exemplo.invalid"),
    ("  fulana+crm@sub.exemplo.invalid ", "fulana+crm@sub.exemplo.invalid"),
    ("", None),
    ("sem-arroba.exemplo.invalid", None),
    ("dois@@exemplo.invalid", None),
    ("espaco no@exemplo.invalid", None),
    ("ponto..duplo@exemplo.invalid", None),
    (".comeca@exemplo.invalid", None),
    ("sem-dominio@exemplo", None),
    ("acento@exempló.invalid", None),
])
def test_normalizar_email(bruto, esperado):
    assert normalizar_email(bruto) == esperado
