"""Importador do Connections.csv, o export oficial do LinkedIn do Gaba.

Formato real do export: algumas linhas de aviso antes do cabeçalho, a
primeira começando por "Notes:"; colunas ``First Name``, ``Last Name``,
``URL``, ``Email Address``, ``Company``, ``Position`` e ``Connected On``; data
no formato ``14 Nov 2026``; UTF-8, às vezes com BOM.

Minimização: a coluna ``Email Address`` é descartada na borda. O parser nem
guarda o índice dela: só os índices das colunas usadas são lidos de cada
linha, e o registro (``Conexao``) não tem campo de e-mail.

O que cada linha prova: a relação de 1º grau com o Gaba (com a data da
conexão), a chave forte pela URL e o nome, a empresa e o cargo declarados, com
a data de referência igual à data do export. O export não prova escola nem
curso, então ninguém vira pessoa por ele (ver ``relacoes.py``).
"""

from __future__ import annotations

import re
from dataclasses import dataclass
from datetime import date
from pathlib import Path

from motim_crawler.adaptadores import CargaConjunto, CargaLayout
from motim_crawler.banco import tem_lapide, transacao
from motim_crawler.chave import TIPO_CHAVE_FORTE, VERSAO_CHAVE, chave_forte
from motim_crawler.evidencia import Forca
from motim_crawler.importadores import comum, leitura
from motim_crawler.importadores.config import ConfigCarga
from motim_crawler.motivos import Motivo
from motim_crawler.relacoes import gravar_evidencia_relacao, marcar_ausencias, registrar_presenca
from motim_crawler.relogio import agora_iso
from motim_crawler.rodada import Contadores, Contexto, Plano, StatusRodada

FONTE = "linkedin_export"
ENCODING = "utf-8-sig"
CARGO_FONTE = "export_gaba"

# Nome lógico -> coluna do export. "Email Address" não está aqui de propósito.
COLUNAS: dict[str, str] = {
    "primeiro_nome": "First Name",
    "sobrenome": "Last Name",
    "url": "URL",
    "empresa": "Company",
    "cargo": "Position",
    "conectado_em": "Connected On",
}

# Teto da força por prova; a força da fonte (tabela fontes) é o limite de cima.
# O cargo e a empresa são declarados pela própria pessoa, sem conferência.
TETO_FORCA = {"relacao": Forca.FORTE, "cargo": Forca.MEDIA, "empresa": Forca.MEDIA}

_MESES = {"jan": 1, "feb": 2, "mar": 3, "apr": 4, "may": 5, "jun": 6, "jul": 7, "aug": 8, "sep": 9, "oct": 10,
          "nov": 11, "dec": 12}
_DATA = re.compile(r"^(\d{1,2}) ([A-Za-z]{3}) (\d{4})$")


def ler_data_conexao(texto: str) -> date | None:
    """"14 Nov 2026" -> date(2026, 11, 14). Fora do formato, None."""
    casou = _DATA.match(texto.strip())
    if not casou:
        return None
    mes = _MESES.get(casou.group(2).lower())
    if mes is None:
        return None
    try:
        return date(int(casou.group(3)), mes, int(casou.group(1)))
    except ValueError:
        return None


@dataclass(frozen=True)
class Conexao:
    linha: int
    nome: str | None
    url: str | None
    empresa: str | None
    cargo: str | None
    conectado_em: date | None
    sujo: bool


class AdaptadorConnections:
    """Lê o Connections.csv inteiro. Erro de leitura invalida a carga."""

    codigo = FONTE

    def __init__(self, caminho: Path, config: ConfigCarga) -> None:
        self.caminho = Path(caminho)
        self.config = config

    def carregar(self) -> CargaConjunto[Conexao]:
        bruto = leitura.ler_arquivo(self.caminho)
        texto = leitura.decodificar(bruto, ENCODING)
        nome = self.caminho.name
        indices: dict[str, int] | None = None
        largura = 0
        registros: list[Conexao] = []
        for numero, celulas in leitura.linhas_csv(texto, ",", nome):
            if indices is None:
                # Avisos antes do cabeçalho ("Notes:" e o texto do aviso) são pulados.
                cabecalho = [c.strip() for c in celulas]
                if all(coluna in cabecalho for coluna in COLUNAS.values()):
                    indices = {logico: cabecalho.index(coluna) for logico, coluna in COLUNAS.items()}
                    largura = len(celulas)
                continue
            if leitura.vazia(celulas):
                continue
            leitura.conferir_colunas(celulas, largura, nome, numero)
            campo = {logico: celulas[i] for logico, i in indices.items()}
            primeiro, sobrenome = campo["primeiro_nome"].strip(), campo["sobrenome"].strip()
            registros.append(Conexao(
                linha=numero,
                nome=leitura.texto_ou_none(f"{primeiro} {sobrenome}"),
                url=leitura.texto_ou_none(campo["url"]),
                empresa=leitura.texto_ou_none(campo["empresa"]),
                cargo=leitura.texto_ou_none(campo["cargo"]),
                conectado_em=ler_data_conexao(campo["conectado_em"]),
                sujo=any(leitura.sujo(v) for v in campo.values()),
            ))
        if indices is None:
            raise CargaLayout(f"{nome}: cabeçalho do export não achado (esperadas: {', '.join(COLUNAS.values())})")
        leitura.conferir_piso(len(registros), self.config.piso_linhas, nome)
        sujas = sum(1 for r in registros if r.sujo)
        leitura.conferir_sujeira(sujas, len(registros), self.config.limite_linhas_sujas, nome)
        return CargaConjunto(tuple(registros), (bruto.lido(len(registros)),), len(registros), sujas)


class ImportarConnections:
    """Etapa de importação do export. Grava tudo ou nada, numa transação."""

    nome = comum.ETAPA_IMPORTACAO

    def __init__(self, adaptador: AdaptadorConnections, data_export: date) -> None:
        self.adaptador = adaptador
        self.data_export = data_export
        self.resultado: dict[str, int] = {}

    def escopo(self, ctx: Contexto) -> str:
        return f"fonte={FONTE};data_export={self.data_export.isoformat()}"

    def planejar(self, ctx: Contexto) -> Plano:
        return Plano([f"importaria {self.adaptador.caminho.name} (export de {self.data_export.isoformat()})"])

    def executar(self, ctx: Contexto, rodada_id: int, c: Contadores) -> StatusRodada:
        conn = ctx.conn
        carga = self.adaptador.carregar()
        comum.registrar_na_rodada(conn, rodada_id, "arquivos", comum.arquivos_da_carga(carga))
        comum.conferir_contra_anterior(conn, FONTE, carga.linhas_lidas, self.adaptador.config.fracao_minima_anterior)
        fonte = comum.carregar_fonte(conn, FONTE)
        agora = agora_iso(ctx.relogio)
        dia = self.data_export.isoformat()
        nome_arquivo = carga.arquivos[0].nome
        resultado = {"relacoes_registradas": 0, "relacoes_encerradas": 0, "cargos_divergentes": 0,
                     "sem_data_de_conexao": 0, "chaves_ligadas_pela_canonica": 0}
        vistos: set[str] = set()
        c.buscados = carga.linhas_lidas
        with transacao(conn):
            for r in carga.registros:
                slug = chave_forte(r.url) if r.url else None
                if r.sujo:
                    c.descartar(Motivo.ENCODING_SUSPEITO)
                    continue
                if slug is None:
                    c.descartar(Motivo.URL_NAO_PERFIL)
                    continue
                if slug in vistos:
                    c.descartar(Motivo.REPETIDA_NO_ARQUIVO)
                    continue
                vistos.add(slug)
                if tem_lapide(conn, TIPO_CHAVE_FORTE, slug, ctx.segredo):
                    # Opt-out: nem a relação fica guardada.
                    c.descartar(Motivo.LAPIDE)
                    continue
                conectado = r.conectado_em.isoformat() if r.conectado_em else None
                if conectado is None:
                    resultado["sem_data_de_conexao"] += 1
                registrar_presenca(conn, slug, conectado, dia)
                resultado["relacoes_registradas"] += 1

                pessoa_id = comum.pessoa_pela_chave(conn, TIPO_CHAVE_FORTE, slug)
                ligar_chave = False
                if pessoa_id is None:
                    candidatas = comum.pessoas_pela_canonica(conn, r.nome, r.empresa)
                    if len(candidatas) > 1:
                        c.descartar(Motivo.CANONICA_AMBIGUA)
                        continue
                    if candidatas:
                        if comum.chaves_da_pessoa(conn, candidatas[0], TIPO_CHAVE_FORTE):
                            # Canônica igual com chave forte diferente: revisão humana.
                            c.descartar(Motivo.CONFLITO_DE_CHAVE)
                            continue
                        pessoa_id, ligar_chave = candidatas[0], True
                if pessoa_id is None:
                    c.descartar(Motivo.RELACAO_CONHECIDA)
                    continue

                localizador = f"{nome_arquivo} (export de {dia}), linha {r.linha}"
                mudou = False
                if ligar_chave:
                    comum.adicionar_identificador(conn, pessoa_id, TIPO_CHAVE_FORTE, slug, VERSAO_CHAVE, FONTE, agora)
                    resultado["chaves_ligadas_pela_canonica"] += 1
                    mudou = True
                mudou |= gravar_evidencia_relacao(conn, pessoa_id, conectado_em=conectado, localizador=localizador,
                                                  rodada_id=rodada_id, agora=agora)
                for prova, valor in (("cargo", r.cargo), ("empresa", r.empresa)):
                    if valor:
                        mudou |= comum.gravar_evidencia(
                            conn, pessoa_id, fonte, rodada_id=rodada_id, prova=prova, teto=TETO_FORCA[prova],
                            trecho=valor, termo=None, fato_em=dia, localizador=localizador, ref_origem=f"export:{dia}",
                            url=None, agora=agora)
                preenchido = comum.preencher_vazios(conn, pessoa_id, nome=r.nome, cargo=r.cargo, empresa=r.empresa,
                                                    cargo_fonte=CARGO_FONTE, agora=agora)
                mudou |= preenchido.mudou
                resultado["cargos_divergentes"] += preenchido.cargo_divergente
                if mudou:
                    c.alterados += 1
                else:
                    c.duplicados += 1
            # A carga é o conjunto inteiro: quem estava no export anterior e não
            # está neste perde a relação, com a data deste export.
            resultado["relacoes_encerradas"] = marcar_ausencias(conn, dia)
            comum.conferir_soma(c)
            comum.registrar_na_rodada(conn, rodada_id, "resultado", resultado)
        self.resultado = resultado
        return StatusRodada.OK

