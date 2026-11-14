"""Importador da CVM: administradores e conselheiros do formulário de referência.

O adaptador lê o CSV que a pessoa baixa dos dados abertos da CVM e extrai na
pasta indicada. O layout (nome do arquivo, separador, encoding, colunas) mora
no ``config/importadores.toml``, marcado "a conferir no layout atual da CVM".

- Leitura estrita no encoding declarado, com a sujeira medida; acima do
  limite, erro, sem consertar mojibake no chute.
- Minimização na origem: só as colunas mapeadas são lidas. CPF, nascimento e
  endereço nunca entram, nem em memória; da formação, só a frase que prova a
  âncora é gravada.
- Âncora: só vira candidato quem tem, no texto de formação, "Direito" ligado
  à USP numa mesma frase (``evidencia.avaliar_ancora_conjunto``). Quem não tem
  âncora e não está no banco é ignorado com motivo, sem gravar nada; quem já
  está (pela chave da CVM ou pela canônica) só ganha evidência.
- Evidência com o documento e a linha exatos (localizador), a data de
  referência do formulário (``fato_em``) separada da data da coleta.
- Cargo estruturado, com força alta. O papel sai da tabela de correspondência
  do config; cargo fora dela é contado, e o parser de cargo decide.
- Vale a última versão do formulário de cada companhia: linha de versão
  anterior é ignorada com motivo.
"""

from __future__ import annotations

import json
import re
import sqlite3
from collections import defaultdict
from collections.abc import Mapping
from dataclasses import dataclass
from pathlib import Path

from motim_crawler.adaptadores import CargaConjunto, CargaLayout
from motim_crawler.banco import tem_lapide
from motim_crawler.evidencia import AncoraConjunto, Forca, avaliar_ancora_conjunto
from motim_crawler.importadores import comum, leitura
from motim_crawler.importadores.config import ConfigCvm
from motim_crawler.motivos import Motivo
from motim_crawler.nota import VERSAO_NOTA, calcular_nota
from motim_crawler.normalizacao import normalizar_chave, normalizar_nome
from motim_crawler.papel import Papel, classificar_papel
from motim_crawler.prefiltro import marcar
from motim_crawler.relogio import agora_iso
from motim_crawler.rodada import Contadores, Contexto, Plano, StatusRodada
from motim_crawler.titulo import TituloLinkedIn

FONTE = "cvm"
TIPO_CHAVE_CVM = "cvm"
# Formato da chave da CVM: "<CNPJ só com dígitos>:<nome normalizado>". A CVM
# não traz identificador de pessoa que se possa guardar (o CPF não entra), e a
# mesma pessoa na mesma companhia volta com a mesma chave ano após ano.
VERSAO_CHAVE_CVM = 1
CARGO_FONTE = "cvm"

TETO_FORCA = {"escola_curso": Forca.FORTE, "cargo": Forca.FORTE, "empresa": Forca.FORTE}

_CODIGO_DO_CARGO = re.compile(r"^\s*\d+\s*-\s*")
_DATA_ISO = re.compile(r"^\d{4}-\d{2}-\d{2}$")


@dataclass(frozen=True)
class AdministradorCvm:
    linha: int
    cnpj: str | None
    empresa: str | None
    nome: str | None
    # Cargo sem o código numérico do começo (o valor da tabela de correspondência).
    cargo_base: str | None
    # O mesmo, com o complemento, se houver: o cargo gravado.
    cargo: str | None
    orgao: str | None
    data_eleicao: str | None
    data_referencia: str | None
    versao: int | None
    id_documento: str | None
    codigo_cvm: str | None
    # Texto de formação, só em memória: o que se grava é a frase da âncora.
    formacao: str
    sujo: bool


def chave_cvm(cnpj: str, nome: str) -> str:
    return f"{cnpj}:{normalizar_nome(nome)}"


def _data(valor: str | None) -> str | None:
    if valor and _DATA_ISO.match(valor.strip()):
        return valor.strip()
    return None


def _inteiro(valor: str | None) -> int | None:
    try:
        return int(valor) if valor else None
    except ValueError:
        return None


class AdaptadorCvm:
    """Lê o CSV dos administradores de um ano. Erro de leitura invalida a carga."""

    codigo = FONTE

    def __init__(self, pasta: Path, ano: int, config: ConfigCvm) -> None:
        self.pasta = Path(pasta)
        self.ano = ano
        self.config = config

    @property
    def caminho(self) -> Path:
        return self.pasta / self.config.nome_arquivo(self.ano)

    def carregar(self) -> CargaConjunto[AdministradorCvm]:
        cfg = self.config
        bruto = leitura.ler_arquivo(self.caminho)
        texto = leitura.decodificar(bruto, cfg.encoding)
        nome = self.caminho.name
        linhas = leitura.linhas_csv(texto, cfg.separador, nome)
        try:
            _, cabecalho = next(linhas)
        except StopIteration:
            raise CargaLayout(f"{nome}: sem cabeçalho") from None
        cabecalho = [c.strip() for c in cabecalho]
        faltam = [c for c in cfg.colunas.todas() if c not in cabecalho]
        if faltam:
            raise CargaLayout(
                f"{nome}: faltam as colunas {', '.join(faltam)}. Confira o layout atual da CVM e o "
                "[cvm.colunas] do config/importadores.toml."
            )
        col = cfg.colunas
        # Só os índices das colunas mapeadas: as outras nem são lidas.
        indice = {c: cabecalho.index(c) for c in col.todas()}
        registros: list[AdministradorCvm] = []
        for numero, celulas in linhas:
            if leitura.vazia(celulas):
                continue
            leitura.conferir_colunas(celulas, len(cabecalho), nome, numero)
            valor = {c: celulas[i] for c, i in indice.items()}

            def campo(coluna: str) -> str | None:
                return leitura.texto_ou_none(valor[coluna]) if coluna else None

            bruto_cargo = campo(col.cargo)
            cargo_base = (_CODIGO_DO_CARGO.sub("", bruto_cargo).strip() or None) if bruto_cargo else None
            complemento = campo(col.complemento_cargo)
            cargo = f"{cargo_base} ({complemento})" if cargo_base and complemento else cargo_base
            registros.append(AdministradorCvm(
                linha=numero,
                cnpj=re.sub(r"\D", "", campo(col.cnpj) or "") or None,
                empresa=campo(col.empresa),
                nome=campo(col.nome),
                cargo_base=cargo_base,
                cargo=cargo,
                orgao=campo(col.orgao),
                data_eleicao=_data(campo(col.data_eleicao)),
                data_referencia=_data(campo(col.data_referencia)),
                versao=_inteiro(campo(col.versao)),
                id_documento=campo(col.id_documento),
                codigo_cvm=campo(col.codigo_cvm),
                formacao="\n".join(v for c in col.formacao if (v := campo(c))),
                sujo=any(leitura.sujo(v) for v in valor.values()),
            ))
        leitura.conferir_piso(len(registros), cfg.carga.piso_linhas, nome)
        sujas = sum(1 for r in registros if r.sujo)
        leitura.conferir_sujeira(sujas, len(registros), cfg.carga.limite_linhas_sujas, nome)
        return CargaConjunto(tuple(registros), (bruto.lido(len(registros)),), len(registros), sujas)


def papel_do_cargo(cargo_base: str | None, tabela: Mapping[str, Papel]) -> tuple[Papel, bool]:
    """(papel, veio da tabela). Fora da tabela de correspondência, o parser de cargo decide."""
    if not cargo_base:
        return Papel.INDEFINIDO, False
    papel = tabela.get(normalizar_chave(cargo_base))
    if papel is not None:
        return papel, True
    return classificar_papel(cargo_base).papel, False


class ImportarCvm:
    """Etapa de importação da CVM. Grava tudo ou nada, numa transação."""

    nome = comum.ETAPA_IMPORTACAO

    def __init__(self, adaptador: AdaptadorCvm, lista: str = comum.LISTA_PADRAO) -> None:
        self.adaptador = adaptador
        self.lista = lista
        self.resultado: dict[str, int] = {}

    @property
    def ano(self) -> int:
        return self.adaptador.ano

    def escopo(self, ctx: Contexto) -> str:
        return f"fonte={FONTE};lista={self.lista};ano={self.ano}"

    def planejar(self, ctx: Contexto) -> Plano:
        return Plano([f"importaria {self.adaptador.caminho.name} (formulário de {self.ano})"])

    def executar(self, ctx: Contexto, rodada_id: int, c: Contadores) -> StatusRodada:
        conn = ctx.conn
        cfg = self.adaptador.config
        carga = self.adaptador.carregar()
        comum.registrar_na_rodada(conn, rodada_id, "arquivos", comum.arquivos_da_carga(carga))
        comum.conferir_contra_anterior(conn, FONTE, carga.linhas_lidas, cfg.carga.fracao_minima_anterior)
        fonte = comum.carregar_fonte(conn, FONTE)
        id_lista = comum.lista_id(conn, self.lista)
        agora = agora_iso(ctx.relogio)

        # Última versão do formulário de cada companhia.
        versao_max: dict[str, int] = {}
        for r in carga.registros:
            if r.cnpj and r.versao is not None:
                versao_max[r.cnpj] = max(versao_max.get(r.cnpj, r.versao), r.versao)
        # Mesmo nome em companhias diferentes: pode ser a mesma pessoa em dois
        # conselhos ou dois homônimos. Nunca se funde em silêncio; só conta.
        companhias_por_nome: dict[str, set[str]] = defaultdict(set)
        for r in carga.registros:
            if r.nome and r.cnpj:
                companhias_por_nome[normalizar_nome(r.nome)].add(r.cnpj)
        self.resultado = {
            "com_ancora": 0, "cargos_fora_da_tabela": 0, "cargos_divergentes": 0,
            "nomes_em_mais_de_uma_companhia": sum(1 for v in companhias_por_nome.values() if len(v) > 1),
            "chaves_ligadas_pela_canonica": 0,
        }

        c.buscados = carga.linhas_lidas
        conn.execute("BEGIN")
        for r in carga.registros:
            motivo = self._linha(conn, ctx, rodada_id, fonte, id_lista, carga.arquivos[0].nome, versao_max, r, c,
                                 agora)
            if motivo is not None:
                c.descartar(motivo)
        comum.conferir_soma(c)
        comum.registrar_na_rodada(conn, rodada_id, "resultado", self.resultado)
        conn.execute("COMMIT")
        return StatusRodada.OK

    def _linha(self, conn: sqlite3.Connection, ctx: Contexto, rodada_id: int, fonte: comum.Fonte, id_lista: int,
               nome_arquivo: str, versao_max: dict[str, int], r: AdministradorCvm, c: Contadores,
               agora: str) -> Motivo | None:
        """Leva a linha a um destino: nova, atualizada, sem mudança ou ignorada (o motivo devolvido)."""
        if r.sujo:
            return Motivo.ENCODING_SUSPEITO
        if not (r.nome and r.cnpj and r.empresa):
            return Motivo.LINHA_INCOMPLETA
        if r.versao is not None and r.versao < versao_max.get(r.cnpj, r.versao):
            return Motivo.VERSAO_SUPERADA
        chave = chave_cvm(r.cnpj, r.nome)
        if tem_lapide(conn, TIPO_CHAVE_CVM, chave, ctx.segredo):
            return Motivo.LAPIDE
        ancora = avaliar_ancora_conjunto(r.formacao)
        self.resultado["com_ancora"] += ancora is not None

        pessoa_id = comum.pessoa_pela_chave(conn, TIPO_CHAVE_CVM, chave)
        ligar_chave = False
        if pessoa_id is None:
            candidatas = comum.pessoas_pela_canonica(conn, r.nome, r.empresa)
            if len(candidatas) > 1:
                return Motivo.CANONICA_AMBIGUA
            if candidatas:
                pessoa_id, ligar_chave = candidatas[0], True
        if pessoa_id is None and ancora is None:
            # Minimização: sem âncora e sem pessoa, nada é gravado.
            return Motivo.SEM_ANCORA

        papel, da_tabela = papel_do_cargo(r.cargo_base, self.adaptador.config.papel_por_cargo)
        self.resultado["cargos_fora_da_tabela"] += bool(r.cargo_base) and not da_tabela
        criada = pessoa_id is None
        mudou = False
        if pessoa_id is None:
            pessoa_id = _criar_pessoa(conn, r, papel, ancora, chave, id_lista, agora)
        else:
            if ligar_chave:
                comum.adicionar_identificador(conn, pessoa_id, TIPO_CHAVE_CVM, chave, VERSAO_CHAVE_CVM, FONTE, agora)
                self.resultado["chaves_ligadas_pela_canonica"] += 1
                mudou = True
            if ancora is not None:
                mudou |= comum.garantir_na_lista(conn, pessoa_id, id_lista, agora)
            preenchido = comum.preencher_vazios(conn, pessoa_id, nome=r.nome, cargo=r.cargo, empresa=r.empresa,
                                                cargo_fonte=CARGO_FONTE, agora=agora, papel=papel)
            mudou |= preenchido.mudou
            self.resultado["cargos_divergentes"] += preenchido.cargo_divergente
        mudou |= self._evidencias(conn, fonte, pessoa_id, r, ancora, rodada_id, nome_arquivo, agora)
        if criada:
            c.novos += 1
        elif mudou:
            c.alterados += 1
        else:
            c.duplicados += 1
        return None

    def _evidencias(self, conn: sqlite3.Connection, fonte: comum.Fonte, pessoa_id: int, r: AdministradorCvm,
                    ancora: AncoraConjunto | None, rodada_id: int, nome_arquivo: str, agora: str) -> bool:
        """Evidências da linha, com o localizador exato e a data de referência do formulário."""
        cfg = self.adaptador.config
        partes = [nome_arquivo, f"linha {r.linha}", f"CNPJ {r.cnpj}"]
        if r.id_documento:
            partes.append(f"documento {r.id_documento}")
        if r.versao is not None:
            partes.append(f"versão {r.versao}")
        if r.codigo_cvm:
            partes.append(f"código CVM {r.codigo_cvm}")
        localizador = ", ".join(partes)
        # Data de referência do formulário. Sem a coluna, o primeiro dia do ano
        # do formulário (a CVM usa essa data de referência no FRE; a conferir).
        fato_em = r.data_referencia or f"{self.ano}-01-01"
        base = f"fre:{self.ano}:{r.cnpj}"
        novas = []
        if ancora is not None:
            novas.append(("escola_curso", ancora.frase, ancora.termo, base))
        if r.cargo:
            detalhe = r.cargo + (f", eleito em {r.data_eleicao}" if r.data_eleicao else "")
            trecho = f"{r.orgao}: {detalhe}" if r.orgao else detalhe
            ref = f"{base}:{normalizar_chave(r.orgao or '')}:{normalizar_chave(r.cargo)}"
            novas.append(("cargo", trecho, r.orgao, ref))
        novas.append(("empresa", r.empresa, None, base))
        mudou = False
        for prova, trecho, termo, ref in novas:
            mudou |= comum.gravar_evidencia(
                conn, pessoa_id, fonte, rodada_id=rodada_id, prova=prova, teto=TETO_FORCA[prova], trecho=trecho,
                termo=termo, fato_em=fato_em, localizador=localizador, ref_origem=ref, url=cfg.url(self.ano),
                agora=agora)
        return mudou


def _criar_pessoa(conn: sqlite3.Connection, r: AdministradorCvm, papel: Papel, ancora: AncoraConjunto | None,
                  chave: str, id_lista: int, agora: str) -> int:
    """Pessoa nova pela âncora da CVM: candidata na lista, com a chave da CVM."""
    if ancora is None:
        raise ValueError("pessoa nova pela CVM exige a âncora de ex-aluno")
    classificacao = classificar_papel(r.cargo_base or "")
    marcas = marcar(TituloLinkedIn(nome=r.nome or "", cargo=r.cargo, empresa=r.empresa, truncado=False), None)
    nota = calcular_nota(forca_escola=Forca.FORTE, papel=papel if papel != Papel.INDEFINIDO else None)
    marcas_json = json.dumps(
        [{"categoria": m.categoria, "termo": m.termo, "campo": m.campo, "atual": m.atual} for m in marcas.marcas],
        ensure_ascii=False,
    )
    cursor = conn.execute(
        """
        INSERT INTO pessoas (nome, nome_canonico, cargo, cargo_fonte, empresa, papel, funcoes, marcas,
                             status, nota, nota_detalhe, nota_versao, criado_em, atualizado_em)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, 'candidato', ?, ?, ?, ?, ?)
        """,
        (r.nome, normalizar_nome(r.nome or ""), r.cargo, CARGO_FONTE, r.empresa, papel.value,
         json.dumps(sorted(classificacao.funcoes)), marcas_json, nota.total, nota.detalhe_json(), VERSAO_NOTA,
         agora, agora),
    )
    pessoa_id = int(cursor.lastrowid)
    comum.adicionar_identificador(conn, pessoa_id, TIPO_CHAVE_CVM, chave, VERSAO_CHAVE_CVM, FONTE, agora)
    conn.execute("INSERT INTO pessoa_lista (pessoa_id, lista_id, status, atualizado_em) VALUES (?, ?, 'candidato', ?)",
                 (pessoa_id, id_lista, agora))
    return pessoa_id

