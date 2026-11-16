"""Importador do Connections.csv, o export oficial do LinkedIn do Gaba.

Formato real do export: algumas linhas de aviso antes do cabeçalho, a
primeira começando por "Notes:"; colunas ``First Name``, ``Last Name``,
``URL``, ``Email Address``, ``Company``, ``Position`` e ``Connected On``; data
no formato ``14 Nov 2026``; UTF-8, às vezes com BOM.

E-mail (decisão 34, 16/11/2026, que trocou a minimização do PR #6): a coluna
``Email Address`` vem preenchida só para quem liberou o e-mail às conexões. O
e-mail é normalizado em minúsculas, conferido por forma simples e guardado em
``contatos_pessoa`` pela chave forte, como a relação: não abre pessoa nova.
O export é o conjunto inteiro: o e-mail que some num export mais novo sai do
banco. Export mais velho que o último lido não mexe nos e-mails. O e-mail
nunca vai a relatório, log ou status: a rodada guarda só as contagens.

Telefone (decisão 34): o ``messages.csv`` do arquivo completo é opcional e
entra na mesma carga, tudo ou nada (ver ``mensagens.py``).

O que cada linha prova: a relação de 1º grau com o Gaba (com a data da
conexão), a chave forte pela URL e o nome, a empresa e o cargo declarados, com
a data de referência igual à data do export. O export não prova escola nem
curso, então ninguém vira pessoa por ele (ver ``relacoes.py``).
"""

from __future__ import annotations

import re
from collections import Counter, defaultdict
from dataclasses import dataclass, field
from datetime import date
from pathlib import Path

from motim_crawler import contatos
from motim_crawler.adaptadores import CargaConjunto, CargaLayout
from motim_crawler.banco import Conexao as ConexaoBanco, tem_lapide, transacao
from motim_crawler.chave import TIPO_CHAVE_FORTE, VERSAO_CHAVE, chave_forte
from motim_crawler.evidencia import Forca
from motim_crawler.importadores import comum, leitura
from motim_crawler.importadores.config import ConfigCarga
from motim_crawler.importadores.mensagens import AdaptadorMensagens, CargaMensagens
from motim_crawler.motivos import Motivo
from motim_crawler.relacoes import gravar_evidencia_relacao, marcar_ausencias, registrar_presenca
from motim_crawler.relogio import agora_iso
from motim_crawler.rodada import Contadores, Contexto, Plano, StatusRodada

FONTE = "linkedin_export"
ENCODING = "utf-8-sig"
CARGO_FONTE = "export_gaba"

# Nome lógico -> coluna do export. O e-mail é opcional (COLUNA_EMAIL): o
# cabeçalho sem ele continua aceito, sem e-mail nenhum.
COLUNA_EMAIL = "Email Address"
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
    # Normalizado, ou None (vazio ou fora da forma). Fora do repr.
    email: str | None = field(default=None, repr=False)
    email_invalido: bool = False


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
        indice_email: int | None = None
        largura = 0
        registros: list[Conexao] = []
        for numero, celulas in leitura.linhas_csv(texto, ",", nome):
            if indices is None:
                # Avisos antes do cabeçalho ("Notes:" e o texto do aviso) são pulados.
                cabecalho = [c.strip() for c in celulas]
                if all(coluna in cabecalho for coluna in COLUNAS.values()):
                    indices = {logico: cabecalho.index(coluna) for logico, coluna in COLUNAS.items()}
                    indice_email = cabecalho.index(COLUNA_EMAIL) if COLUNA_EMAIL in cabecalho else None
                    largura = len(celulas)
                continue
            if leitura.vazia(celulas):
                continue
            leitura.conferir_colunas(celulas, largura, nome, numero)
            campo = {logico: celulas[i] for logico, i in indices.items()}
            primeiro, sobrenome = campo["primeiro_nome"].strip(), campo["sobrenome"].strip()
            email_bruto = celulas[indice_email].strip() if indice_email is not None else ""
            email = contatos.normalizar_email(email_bruto)
            registros.append(Conexao(
                linha=numero,
                nome=leitura.texto_ou_none(f"{primeiro} {sobrenome}"),
                url=leitura.texto_ou_none(campo["url"]),
                empresa=leitura.texto_ou_none(campo["empresa"]),
                cargo=leitura.texto_ou_none(campo["cargo"]),
                conectado_em=ler_data_conexao(campo["conectado_em"]),
                sujo=any(leitura.sujo(v) for v in campo.values()),
                email=email,
                email_invalido=bool(email_bruto) and email is None,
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

    def __init__(self, adaptador: AdaptadorConnections, data_export: date,
                 mensagens: AdaptadorMensagens | None = None) -> None:
        self.adaptador = adaptador
        self.data_export = data_export
        self.mensagens = mensagens
        self.resultado: dict[str, int] = {}

    def escopo(self, ctx: Contexto) -> str:
        return f"fonte={FONTE};data_export={self.data_export.isoformat()}"

    def planejar(self, ctx: Contexto) -> Plano:
        linhas = [f"importaria {self.adaptador.caminho.name} (export de {self.data_export.isoformat()})"]
        if self.mensagens is not None:
            linhas.append(f"e os telefones de {self.mensagens.caminho.name}")
        return Plano(linhas)

    def executar(self, ctx: Contexto, rodada_id: int, c: Contadores) -> StatusRodada:
        conn = ctx.conn
        carga = self.adaptador.carregar()
        # As mensagens são lidas antes de gravar qualquer coisa: formato
        # desconhecido para a carga inteira, conexões inclusive.
        carga_mensagens = self.mensagens.carregar() if self.mensagens is not None else None
        arquivos = comum.arquivos_da_carga(carga)
        if carga_mensagens is not None:
            a = carga_mensagens.arquivo
            arquivos.append({"nome": a.nome, "sha256": a.sha256, "bytes": a.bytes, "linhas": a.linhas})
        comum.registrar_na_rodada(conn, rodada_id, "arquivos", arquivos)
        comum.conferir_contra_anterior(conn, FONTE, carga.linhas_lidas, self.adaptador.config.fracao_minima_anterior)
        fonte = comum.carregar_fonte(conn, FONTE)
        agora = agora_iso(ctx.relogio)
        dia = self.data_export.isoformat()
        nome_arquivo = carga.arquivos[0].nome
        resultado = {"relacoes_registradas": 0, "relacoes_encerradas": 0, "cargos_divergentes": 0,
                     "sem_data_de_conexao": 0, "chaves_ligadas_pela_canonica": 0,
                     "emails_achados": 0, "emails_novos": 0, "emails_invalidos": 0, "emails_removidos": 0,
                     "emails_descartados_lapide": 0, "emails_ignorados_export_antigo": 0}
        # Export mais velho que o último lido não mexe nos e-mails (não volta
        # e-mail retirado nem apaga o que o export novo mostrou).
        ultimo_email = contatos.ultimo_visto(conn, contatos.ORIGEM_CONEXOES)
        export_antigo = ultimo_email is not None and dia < ultimo_email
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
                    # Opt-out: nem a relação nem o contato ficam guardados.
                    c.descartar(Motivo.LAPIDE)
                    if r.email:
                        resultado["emails_descartados_lapide"] += 1
                    continue
                conectado = r.conectado_em.isoformat() if r.conectado_em else None
                if conectado is None:
                    resultado["sem_data_de_conexao"] += 1
                registrar_presenca(conn, slug, conectado, dia)
                resultado["relacoes_registradas"] += 1
                # O e-mail liga à mesma chave da relação, com ou sem pessoa no
                # banco: não abre pessoa nova.
                if r.email_invalido:
                    resultado["emails_invalidos"] += 1
                if r.email:
                    resultado["emails_achados"] += 1
                    if export_antigo:
                        resultado["emails_ignorados_export_antigo"] += 1
                    elif contatos.gravar(conn, slug, contatos.TIPO_EMAIL, r.email, contatos.ORIGEM_CONEXOES, dia,
                                         rodada_id):
                        resultado["emails_novos"] += 1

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
            if not export_antigo:
                resultado["emails_removidos"] = contatos.apagar_ausentes_do_export(conn, dia)
            comum.conferir_soma(c)
            if carga_mensagens is not None:
                resultado.update(importar_telefones(conn, carga_mensagens, rodada_id=rodada_id,
                                                    segredo=ctx.segredo, data_export=dia))
            comum.registrar_na_rodada(conn, rodada_id, "resultado", resultado)
        self.resultado = resultado
        return StatusRodada.OK



# Telefones das mensagens (decisão 34)

CHAVES_MENSAGENS = (
    "mensagens_lidas", "mensagens_do_dono_ignoradas", "conversas_lidas", "conversas_em_grupo_puladas",
    "telefones_achados", "telefones_novos", "telefones_ja_guardados",
    "telefones_descartados_remetente_sem_url", "telefones_descartados_lapide",
    "telefones_descartados_remetente_fora_da_base",
)


def importar_telefones(conn: ConexaoBanco, carga: CargaMensagens, *, rodada_id: int, segredo: bytes | None,
                       data_export: str) -> dict[str, int]:
    """Grava o telefone que a conexão mandou ao Gaba. Devolve só contagens.

    Chamar dentro da transação da importação, depois das relações do export:
    o remetente vale se estiver nas conexões valendo ou no banco.
    """
    r: Counter[str] = Counter({chave: 0 for chave in CHAVES_MENSAGENS})
    por_conversa: dict[str, list] = defaultdict(list)
    for m in carga.mensagens:
        por_conversa[m.conversa].append(m)
    r["mensagens_lidas"] = len(carga.mensagens)
    r["conversas_lidas"] = len(por_conversa)
    for mensagens in por_conversa.values():
        participantes: set[str] = set()
        for m in mensagens:
            participantes |= m.participantes
        if len(participantes) > 2:
            # O número numa conversa em grupo pode ser de outra pessoa.
            r["conversas_em_grupo_puladas"] += 1
            continue
        for m in mensagens:
            if m.do_dono:
                r["mensagens_do_dono_ignoradas"] += 1
                continue
            for motivo, n in m.descartes.items():
                r[f"numeros_descartados_{motivo}"] += n
            if not m.telefones:
                continue
            n = len(m.telefones)
            r["telefones_achados"] += n
            if m.remetente is None:
                r["telefones_descartados_remetente_sem_url"] += n
                continue
            if tem_lapide(conn, TIPO_CHAVE_FORTE, m.remetente, segredo):
                r["telefones_descartados_lapide"] += n
                continue
            if not contatos.chave_na_base(conn, m.remetente):
                r["telefones_descartados_remetente_fora_da_base"] += n
                continue
            for telefone in m.telefones:
                novo = contatos.gravar(conn, m.remetente, contatos.TIPO_TELEFONE, telefone, contatos.ORIGEM_MENSAGENS,
                                       m.data or data_export, rodada_id)
                r["telefones_novos" if novo else "telefones_ja_guardados"] += 1
    return dict(r)
