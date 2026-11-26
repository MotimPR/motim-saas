"""Feeds e arquivos sintéticos do S10, com empresas fictícias. Sem rede e sem nome de pessoa."""

from __future__ import annotations

import io
import zipfile

from motim_crawler.paginas.transporte import RespostaPagina
from motim_crawler.s10.feeds import url_google_news

XML = {"Content-Type": "application/rss+xml; charset=utf-8"}


def rss(itens: list[tuple[str, str, str, str]]) -> bytes:
    """RSS 2.0 com (título, link, resumo, pubDate)."""
    corpo = "".join(f"<item><title>{t}</title><link>{l}</link><description><![CDATA[{d}]]></description>"
                    f"<pubDate>{p}</pubDate></item>" for t, l, d, p in itens)
    return f'<?xml version="1.0" encoding="UTF-8"?><rss version="2.0"><channel><title>x</title>{corpo}</channel></rss>'.encode()


def google_news(itens: list[tuple[str, str, str, str]]) -> bytes:
    """Busca do Google News com (título, veículo, link, pubDate)."""
    corpo = "".join(f'<item><title>{t} - {v}</title><link>{l}</link><pubDate>{p}</pubDate>'
                    f'<description>&lt;a href="{l}"&gt;{t}&lt;/a&gt;</description><source url="https://x.test">{v}</source></item>'
                    for t, v, l, p in itens)
    return f'<?xml version="1.0" encoding="UTF-8"?><rss version="2.0"><channel><title>x</title>{corpo}</channel></rss>'.encode()


def ipe_zip(ano: int, linhas: list[tuple[str, str, str, str, str, str]], cabecalho: str | None = None) -> bytes:
    """Zip do IPE com (cnpj, empresa, categoria, assunto, data de entrega, link)."""
    cabecalho = cabecalho or "CNPJ_Companhia;Nome_Companhia;Codigo_CVM;Data_Referencia;Categoria;Tipo;Especie;Assunto;Data_Entrega;Tipo_Apresentacao;Protocolo_Entrega;Versao;Link_Download"
    texto = cabecalho + "\n" + "".join(f"{c};{e};1;{d};{cat};;;{a};{d};AP;1;1;{l}\n" for c, e, cat, a, d, l in linhas)
    memoria = io.BytesIO()
    with zipfile.ZipFile(memoria, "w") as pacote:
        pacote.writestr(f"ipe_cia_aberta_{ano}.csv", texto.encode("latin-1"))
    return memoria.getvalue()


def resposta(url: str, corpo: bytes, status: int = 200, cabecalhos: dict | None = None, truncada: bool = False) -> RespostaPagina:
    return RespostaPagina(status, url, cabecalhos or XML, corpo, truncada)


CONFIG_TOML = '''
[user_agent]
contato = "contato@motim.example"
[coleta]
intervalo_host_segundos = 2.0
timeout_segundos = 20.0
teto_pedidos = 400
teto_bytes = 300000000
[regra]
cambio_usd = 5.5
cambio_eur = 6.0
teto_pre_semente = 5000000
teto_semente = 25000000
teto_serie_a = 100000000
teto_serie_b = 300000000
[[portal]]
codigo = "portal_gazeta_ficticia"
veiculo = "Gazeta Fictícia"
url = "https://gazeta.example/feed/"
conferida = false
[google_news]
ligada = true
termos = ["startup capta rodada"]
[brave_news]
ligada = false
quantos = 20
teto_consultas_rodada = 13
[leitura_ia]
ligada = false
tamanho_lote = 25
teto_chamadas_rodada = 15
[cvm]
ligada = true
url = "https://dados.example/ipe_cia_aberta_{ano}.zip"
arquivo = "ipe_cia_aberta_{ano}.csv"
teto_bytes = 80000000
codificacao = "latin-1"
separador = ";"
coluna_empresa = "Nome_Companhia"
coluna_cnpj = "CNPJ_Companhia"
coluna_categoria = "Categoria"
coluna_assunto = "Assunto"
coluna_data = "Data_Entrega"
coluna_link = "Link_Download"
categorias = ["Fato Relevante", "Comunicado ao Mercado"]
termos_assunto = ["aquisicao", "fusao", "oferta publica", "aumento de capital", "emissao de debentures"]
[cade]
ligada = false
url = "a definir"
'''

__all__ = ["rss", "google_news", "ipe_zip", "resposta", "url_google_news", "CONFIG_TOML", "XML"]
