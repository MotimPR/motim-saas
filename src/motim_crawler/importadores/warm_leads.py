"""Importador das empresas-alvo dos warm leads (decisão 35, migração 0010).

Lê os CSVs do guia dos warm leads (os levantamentos do Sales Navigator na
conta do CEO), só no nível da empresa: prioridade, situação no funil, sinais,
gatilhos, cargos dos decisores (sem nome), caminho de apresentação, fundador
ou CEO e por onde entrar. Os CSVs não entram no repositório: o caminho vem
pela linha de comando.

- Formato do guia: 35 colunas, separador ponto e vírgula, UTF-8 com BOM. O
  cabeçalho tem de ser exatamente o do guia; linha de tamanho errado, aspas
  sem fim, prioridade fora de P1 a P3 ou rótulo desconhecido recusam a carga
  inteira.
- Nada se perde: toda empresa entra, inclusive cliente ativo, parceira, "a
  confirmar" e "fora da lista" (guardada e marcada). O rótulo decide só a
  fila (``empresas.FILA_POR_ROTULO``).
- Os arquivos passados juntos são a base inteira da lista. Recarregar é
  idempotente: o mesmo conteúdo não vira linha nova em ``dados_empresa``; o
  conteúdo novo vira um levantamento novo, e o anterior fica. A empresa que
  some da carga não é apagada: ganha ``ausente_desde`` e sai da fila. Carga
  muito menor que a anterior é indisponível, não "empresas a menos".
- Os campos de texto passam pelo higienizador: e-mail ou telefone que alguém
  tenha posto numa célula não chega ao banco.
- Nenhuma pessoa é criada aqui: quem acha a pessoa é o Cowork, pelo
  levantamento (``cowork``).
"""

from __future__ import annotations

import hashlib
import json
import re
from collections import Counter
from collections.abc import Sequence
from dataclasses import dataclass
from pathlib import Path

from motim_crawler.adaptadores import CargaConjunto, CargaLayout
from motim_crawler.banco import Conexao, transacao
from motim_crawler.empresas import (
    FILA_POR_ROTULO,
    ORIGEM_WARM_LEADS,
    PRIORIDADES,
    Rotulo,
    RotuloDesconhecido,
    Sinais,
    chave_da_empresa,
    garantir_empresa,
    rotulo_de,
)
from motim_crawler.higiene import higienizar
from motim_crawler.importadores import comum, leitura
from motim_crawler.importadores.config import ConfigCarga
from motim_crawler.motivos import Motivo
from motim_crawler.relogio import agora_iso
from motim_crawler.rodada import Contadores, Contexto, Plano, StatusRodada

FONTE = "sales_navigator"
LISTA = "warm_leads"
ENCODING = "utf-8-sig"
SEPARADOR = ";"

COLUNAS: tuple[str, ...] = (
    "ordem", "empresa", "prioridade", "situacao_no_funil", "data_levantamento", "encontrada", "setor_linkedin",
    "funcionarios", "crescimento_12m", "n_decisores", "n_1o_grau", "n_2o_grau", "n_3o_ou_fora", "cargos_decisores",
    "fundador_ou_ceo", "conexoes_em_comum_max", "caminho_apresentacao", "decisor_novo_12m", "decisor_postou_30d",
    "agencia_ou_time_pr", "pr_ou_comunicacao_dedicada", "marketing_acima_de_analista", "contratando",
    "executivo_novo_90d", "gatilhos", "seguidores_motim", "viu_perfil_ceo_90d", "conta_salva", "historico_inbox",
    "inbox_ultima_data", "inbox_quem_escreveu_por_ultimo", "inbox_houve_resposta", "inbox_canal", "inbox_resumo",
    "por_onde_entrar",
)

# Gatilho que não conta (guia, regra 4 e script de conferência).
_SEM_GATILHO = ("Fora das categorias", "Nada", "Nenhum", "Fora da janela")
_DATA_BR = re.compile(r"(\d{2})/(\d{2})/(\d{4})")
_INTEIRO = re.compile(r"^\d+")


@dataclass(frozen=True)
class EmpresaWarm:
    """Uma linha do levantamento, só no nível da empresa."""

    arquivo: str
    linha: int
    empresa: str | None
    prioridade: str
    situacao_funil: str | None
    levantado_em: str | None
    rotulo: Rotulo
    sinais: Sinais
    gatilhos: str | None
    cargos_decisores: str | None
    caminho_apresentacao: str | None
    fundador_ou_ceo: str | None
    por_onde_entrar: str | None
    sujo: bool = False

    def conteudo_hash(self) -> str:
        """Hash do conteúdo gravado, sem arquivo nem linha: reordenar o CSV não cria levantamento novo."""
        conteudo = [self.prioridade, self.situacao_funil, self.levantado_em, self.rotulo.value,
                    self.sinais.como_json(), self.gatilhos, self.cargos_decisores, self.caminho_apresentacao,
                    self.fundador_ou_ceo, self.por_onde_entrar]
        return hashlib.sha256(json.dumps(conteudo, ensure_ascii=False).encode("utf-8")).hexdigest()


def _sim(valor: str) -> bool:
    return valor.strip().strip('"').lower().startswith("sim")


def _gatilho(valor: str) -> bool:
    texto = valor.strip()
    return bool(texto) and not texto.startswith(_SEM_GATILHO)


def _historico(valor: str) -> bool:
    texto = valor.strip()
    return bool(texto) and texto[0] in "123456789"


def _data(valor: str) -> str | None:
    casou = _DATA_BR.search(valor or "")
    return f"{casou.group(3)}-{casou.group(2)}-{casou.group(1)}" if casou else None


def _texto(valor: str) -> str | None:
    limpo = leitura.texto_ou_none(valor)
    return higienizar(limpo) if limpo else None


def sinais_da_linha(valor: dict[str, str], nome: str, numero: int) -> Sinais:
    def inteiro(coluna: str) -> int:
        texto = valor[coluna].strip()
        if not texto:
            return 0
        if not texto.isdigit():
            raise CargaLayout(f"{nome}, linha {numero}: {coluna} não é número ({texto[:20]!r})")
        return int(texto)

    n1, n2, n3 = inteiro("n_1o_grau"), inteiro("n_2o_grau"), inteiro("n_3o_ou_fora")
    grau = 1 if n1 else 2 if n2 else 3 if n3 else None
    conexoes = _INTEIRO.match(valor["conexoes_em_comum_max"].strip())
    return Sinais(
        viu_perfil_ceo=_sim(valor["viu_perfil_ceo_90d"]),
        historico_caixa=_historico(valor["historico_inbox"]),
        gatilho=_gatilho(valor["gatilhos"]),
        decisor_ativo=_sim(valor["decisor_postou_30d"]),
        conta_salva=_sim(valor["conta_salva"]),
        executivo_novo=_sim(valor["executivo_novo_90d"]),
        pr_na_casa=_sim(valor["pr_ou_comunicacao_dedicada"]),
        marketing_acima_de_analista=_sim(valor["marketing_acima_de_analista"]),
        n_decisores=inteiro("n_decisores"),
        grau_decisor=grau,
        conexoes_em_comum_max=int(conexoes.group(0)) if conexoes else None,
    )


class AdaptadorWarmLeads:
    """Lê os CSVs do guia. Erro de leitura ou de formato invalida a carga inteira."""

    codigo = FONTE

    def __init__(self, caminhos: Sequence[Path], config: ConfigCarga) -> None:
        if not caminhos:
            raise ValueError("passe ao menos um arquivo")
        self.caminhos = tuple(Path(c) for c in caminhos)
        self.config = config

    def carregar(self) -> CargaConjunto[EmpresaWarm]:
        registros: list[EmpresaWarm] = []
        arquivos = []
        for caminho in self.caminhos:
            bruto = leitura.ler_arquivo(caminho)
            texto = leitura.decodificar(bruto, ENCODING)
            nome = caminho.name
            linhas = leitura.linhas_csv(texto, SEPARADOR, nome)
            try:
                _, cabecalho = next(linhas)
            except StopIteration:
                raise CargaLayout(f"{nome}: sem cabeçalho") from None
            if tuple(c.strip() for c in cabecalho) != COLUNAS:
                raise CargaLayout(f"{nome}: cabeçalho diferente do guia dos warm leads (35 colunas, nesta ordem: "
                                  f"{', '.join(COLUNAS[:4])}, ...)")
            do_arquivo = 0
            for numero, celulas in linhas:
                if leitura.vazia(celulas):
                    continue
                leitura.conferir_colunas(celulas, len(COLUNAS), nome, numero)
                valor = dict(zip(COLUNAS, celulas))
                prioridade = valor["prioridade"].strip().upper()
                if prioridade not in PRIORIDADES:
                    raise CargaLayout(f"{nome}, linha {numero}: prioridade fora de P1, P2 e P3 "
                                      f"({valor['prioridade'][:10]!r})")
                try:
                    rotulo = rotulo_de(valor["por_onde_entrar"])
                except RotuloDesconhecido as exc:
                    raise CargaLayout(f"{nome}, linha {numero}: {exc}") from None
                registros.append(EmpresaWarm(
                    arquivo=nome, linha=numero, empresa=leitura.texto_ou_none(valor["empresa"]),
                    prioridade=prioridade, situacao_funil=_texto(valor["situacao_no_funil"]),
                    levantado_em=_data(valor["data_levantamento"]), rotulo=rotulo,
                    sinais=sinais_da_linha(valor, nome, numero), gatilhos=_texto(valor["gatilhos"]),
                    cargos_decisores=_texto(valor["cargos_decisores"]),
                    caminho_apresentacao=_texto(valor["caminho_apresentacao"]),
                    fundador_ou_ceo=_texto(valor["fundador_ou_ceo"]),
                    por_onde_entrar=_texto(valor["por_onde_entrar"]),
                    sujo=any(leitura.sujo(v) for v in valor.values()),
                ))
                do_arquivo += 1
            arquivos.append(bruto.lido(do_arquivo))
        rotulo_carga = " + ".join(c.name for c in self.caminhos)
        leitura.conferir_piso(len(registros), self.config.piso_linhas, rotulo_carga)
        sujas = sum(1 for r in registros if r.sujo)
        leitura.conferir_sujeira(sujas, len(registros), self.config.limite_linhas_sujas, rotulo_carga)
        return CargaConjunto(tuple(registros), tuple(arquivos), len(registros), sujas)


class ImportarWarmLeads:
    """Etapa de importação das empresas dos warm leads. Grava tudo ou nada, numa transação."""

    nome = comum.ETAPA_IMPORTACAO

    def __init__(self, adaptador: AdaptadorWarmLeads, lista: str = LISTA) -> None:
        self.adaptador = adaptador
        self.lista = lista
        self.resultado: dict[str, int] = {}

    def escopo(self, ctx: Contexto) -> str:
        return f"fonte={FONTE};lista={self.lista};arquivos={len(self.adaptador.caminhos)}"

    def planejar(self, ctx: Contexto) -> Plano:  # pragma: no cover - a CLI simula numa cópia
        return Plano([f"importaria {len(self.adaptador.caminhos)} arquivo(s) de warm leads"])

    def executar(self, ctx: Contexto, rodada_id: int, c: Contadores) -> StatusRodada:
        conn = ctx.conn
        carga = self.adaptador.carregar()
        comum.registrar_na_rodada(conn, rodada_id, "arquivos", comum.arquivos_da_carga(carga))
        comum.conferir_contra_anterior(conn, FONTE, carga.linhas_lidas, self.adaptador.config.fracao_minima_anterior)
        comum.carregar_fonte(conn, FONTE)
        id_lista = comum.lista_id(conn, self.lista)
        agora = agora_iso(ctx.relogio)
        resultado: Counter[str] = Counter()
        vistas: set[int] = set()
        chaves: set[tuple[str, str]] = set()
        c.buscados = carga.linhas_lidas
        with transacao(conn):
            for r in carga.registros:
                motivo = self._linha(conn, rodada_id, id_lista, r, chaves, vistas, c, resultado, agora)
                if motivo is not None:
                    c.descartar(motivo)
            # A base inteira veio: quem estava na lista e não veio fica marcado, nunca apagado.
            presentes = conn.execute("SELECT empresa_id FROM empresa_lista WHERE lista_id = ? AND ausente_desde IS NULL",
                                     (id_lista,)).fetchall()
            for (empresa_id,) in presentes:
                if empresa_id not in vistas:
                    conn.execute("UPDATE empresa_lista SET ausente_desde = ?, atualizada_em = ? "
                                 "WHERE empresa_id = ? AND lista_id = ?", (agora, agora, empresa_id, id_lista))
                    resultado["marcadas_ausentes"] += 1
            comum.conferir_soma(c)
            self.resultado = dict(sorted(resultado.items()))
            comum.registrar_na_rodada(conn, rodada_id, "resultado", self.resultado)
        return StatusRodada.OK

    def _linha(self, conn: Conexao, rodada_id: int, id_lista: int, r: EmpresaWarm, chaves: set[tuple[str, str]],
               vistas: set[int], c: Contadores, resultado: Counter[str], agora: str) -> Motivo | None:
        """Leva a linha a um destino: nova, atualizada, sem mudança ou ignorada (o motivo devolvido)."""
        if r.sujo:
            return Motivo.ENCODING_SUSPEITO
        chave = chave_da_empresa(r.empresa)
        if r.empresa is None or chave is None:
            return Motivo.LINHA_INCOMPLETA
        if (chave.tipo, chave.valor) in chaves:
            return Motivo.REPETIDA_NO_ARQUIVO
        chaves.add((chave.tipo, chave.valor))
        empresa_id, criada = garantir_empresa(conn, r.empresa, ORIGEM_WARM_LEADS, agora)
        vistas.add(empresa_id)
        resultado[f"rotulo_{r.rotulo.value}"] += 1
        resultado[f"prioridade_{r.prioridade}"] += 1
        resultado[f"fila_{FILA_POR_ROTULO[r.rotulo].value}"] += 1
        if r.rotulo != Rotulo.FORA_DA_LISTA:
            # Os totais do guia não contam o "fora da lista".
            resultado[f"nos_totais_{r.prioridade}"] += 1
        hash_ = r.conteudo_hash()
        conn.execute(
            """
            INSERT INTO dados_empresa (empresa_id, lista_id, fonte, rodada_id, arquivo, linha, levantado_em,
                                       prioridade, situacao_funil, rotulo, sinais, gatilhos, cargos_decisores,
                                       caminho_apresentacao, fundador_ou_ceo, por_onde_entrar, conteudo_hash,
                                       importado_em)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT (empresa_id, lista_id, fonte, conteudo_hash) DO NOTHING
            """,
            (empresa_id, id_lista, FONTE, rodada_id, r.arquivo, r.linha, r.levantado_em, r.prioridade,
             r.situacao_funil, r.rotulo.value, r.sinais.como_json(), r.gatilhos, r.cargos_decisores,
             r.caminho_apresentacao, r.fundador_ou_ceo, r.por_onde_entrar, hash_, agora))
        dados_id = int(conn.execute(
            "SELECT id FROM dados_empresa WHERE empresa_id = ? AND lista_id = ? AND fonte = ? AND conteudo_hash = ?",
            (empresa_id, id_lista, FONTE, hash_)).fetchone()[0])
        atual = conn.execute("SELECT dados_id, rotulo, prioridade, ausente_desde FROM empresa_lista "
                             "WHERE empresa_id = ? AND lista_id = ?", (empresa_id, id_lista)).fetchone()
        if atual is None:
            conn.execute("INSERT INTO empresa_lista (empresa_id, lista_id, rotulo, prioridade, dados_id, entrou_em, "
                         "atualizada_em) VALUES (?, ?, ?, ?, ?, ?, ?)",
                         (empresa_id, id_lista, r.rotulo.value, r.prioridade, dados_id, agora, agora))
            if criada:
                c.novos += 1
                resultado["empresas_novas"] += 1
            else:
                c.alterados += 1
                resultado["empresas_que_entraram_na_lista"] += 1
            return None
        mesmo = (atual["dados_id"], atual["rotulo"], atual["prioridade"], atual["ausente_desde"]) == (
            dados_id, r.rotulo.value, r.prioridade, None)
        if mesmo:
            c.duplicados += 1
            return None
        if atual["ausente_desde"] is not None:
            resultado["voltaram_a_lista"] += 1
        if atual["rotulo"] != r.rotulo.value:
            resultado["rotulos_mudados"] += 1
        if atual["dados_id"] != dados_id:
            resultado["levantamentos_novos"] += 1
        conn.execute("UPDATE empresa_lista SET rotulo = ?, prioridade = ?, dados_id = ?, ausente_desde = NULL, "
                     "atualizada_em = ? WHERE empresa_id = ? AND lista_id = ?",
                     (r.rotulo.value, r.prioridade, dados_id, agora, empresa_id, id_lista))
        c.alterados += 1
        return None
