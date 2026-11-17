"""Gate de ENTRADA NA FILA de abordagem.

Há dois gates separados:
- entrar no BANCO (descoberta.py): só a âncora de ex-aluno descarta (escola e
  curso no trecho, perfil de verdade, sem lápide). Cargo, setor e escritório
  viram rótulo (marcas e funções) e a pessoa entra.
- entrar na FILA de abordagem: ``elegivel_para_abordar(pessoa, lista)``, a
  única função que decide, usada por tudo (fila, status, relatórios). Alargar
  o banco não alarga a fila, porque a fila só aceita quem passa aqui.

Ordem fixa de avaliação, gravando o motivo decisivo e todos os que dispararam:
exclusões e pedido de saída, vetos permanentes, cargo e setor, transitórios,
a janela de reabordagem e, por último, a sincronia das exclusões do CRM.

Exclusão ausente bloqueia a abordagem (decisão de 13/11/2026, falha fechado):
sem sincronização das exclusões do HubSpot, ou com a última mais velha que
``HORAS_VALIDADE_EXCLUSOES``, ninguém entra na fila nem na leva. O bloqueio
não muda status: só recusa, como a janela de reabordagem.

Confirmado é o fim da linha no banco local (decisão de 13/11/2026): daí em
diante o relacionamento mora no HubSpot. ``status_a_gravar`` é a regra que
toda etapa do crawler usa para decidir o que gravar a partir da elegibilidade;
de confirmado, só a reconfirmação de cargo tira (para pausado ou a_confirmar).

Só a âncora descarta (migração 0008): veto, cargo fora do recorte e estado
do CRM estacionam a pessoa na lista, que é reversível. A terceira camada, a
abordagem naquela lista (``situacao_na_fila``), é separada do status da lista
e é o que o gate grava em ``elegibilidade_lista``.

Uma ordem só (``chave_de_ordem``) vale para a leva e para a lista diária do
Cowork: Brasil antes do exterior (quem não tem país conhecido fica entre os
dois), depois a nota (maior primeiro; sem nota no fim) e o id. A leva é
montada depois da elegibilidade (``montar_leva``): por empresa, no máximo um
decisor e uma ponte, contando quem já foi abordado na mesma empresa dentro da
janela de reabordagem. Quem sobra fica para a leva seguinte, sem mudar de
status. A lista diária de conferência (``montar_lista_do_dia``) leva no
máximo ``CAPACIDADE_DIARIA.total`` perfis, as reconfirmações primeiro, e no
máximo ``TETO_POR_EMPRESA_NO_DIA`` pessoas da mesma empresa.

Pausado volta para a reconfirmação do Cowork (``pausado_volta_a_reconfirmar``)
pela regra da proposta: o motivo é a posição nova fora do perfil, quem pausou
foi a automação (o gate ou a regra aplicada à reconfirmação do Cowork) e o
prazo, ``DIAS_PARA_REVER_PAUSADO`` (365 dias, decisão 31), conta da pausa ou
da última reconfirmação concluída. A pausa marcada por uma pessoa fica: a
automação só desfaz o que ela mesma fez.
"""

from __future__ import annotations

import json
from collections import Counter
from collections.abc import Iterable, Mapping, Sequence
from dataclasses import dataclass, field
from datetime import datetime, timedelta
from enum import StrEnum
from types import MappingProxyType

from motim_crawler.banco import Conexao
from motim_crawler.contexto import Contexto, classificar_contexto
from motim_crawler.empresas import (
    ROTULOS_CLIENTE,
    EmpresaAlvo,
    Rotulo,
    empresa_alvo_da_pessoa,
    empresa_alvo_de_venda,
)
from motim_crawler.evidencia import Forca
from motim_crawler.motivos import (
    CATEGORIA,
    CATEGORIAS_FORA_DO_BANCO,
    SITUACAO_POR_CATEGORIA,
    STATUS_POR_CATEGORIA,
    Categoria,
    Motivo,
    SituacaoFila,
    Status,
)
from motim_crawler.normalizacao import empresa_para_chave, normalizar_empresa
from motim_crawler.papel import Papel, classificar_papel_por_area
from motim_crawler.relogio import Relogio, ler_iso

# Provisório até a F0, como todo número do GTM.
DIAS_VALIDADE_CARGO = 60

# Janela de reabordagem, decisão 13/11/2026. Quem foi abordado, em qualquer
# lista, há 180 dias ou menos não volta à fila. Como na validade do cargo, o
# último dia ainda conta: no dia 180 a pessoa está dentro; no 181, fora.
JANELA_REABORDAGEM_DIAS = 180

# Teto por empresa em cada leva, decisão 13/11/2026: no máximo 2 pessoas da
# mesma empresa por leva, sendo um decisor e uma ponte. Papel fora daqui tem
# teto zero.
TETO_POR_EMPRESA_NA_LEVA: Mapping[Papel, int] = MappingProxyType({Papel.DECISOR: 1, Papel.PONTE: 1})

# O mesmo teto na lista diária de conferência: no máximo 2 pessoas da mesma
# empresa por dia, somando reconfirmações e confirmações. Antes de confirmar,
# o papel ainda pode mudar, então ali o teto conta pessoas, não papéis.
TETO_POR_EMPRESA_NO_DIA = sum(TETO_POR_EMPRESA_NA_LEVA.values())

# Brasil primeiro (decisão 5 da segunda rodada, 13/11/2026): quem mora no
# exterior forma um microcluster próprio, com o país como rótulo. Sem país
# conhecido, a pessoa fica entre os dois.
PAIS_BRASIL = "BR"

# Validade das exclusões sincronizadas do HubSpot, decisão 13/11/2026. Depois
# disso a fila fica bloqueada até a próxima sincronização. Como nas outras
# validades, o limite ainda vale: com exatamente 24 horas, a sincronização
# serve; com um segundo a mais, não. O config/hubspot.toml pode trocar o valor.
HORAS_VALIDADE_EXCLUSOES = 24

FONTE_EXCLUSOES = "hubspot"

# Quem pausa, gravado em motivo_valor. As duas são a automação: o gate da
# lista e a regra de status_a_gravar aplicada ao cargo que o Cowork viu na
# reconfirmação (o Cowork informa o cargo; quem decide a pausa é a regra).
MOTIVO_VALOR_GATE = "gate da lista"
MOTIVO_VALOR_RECONFIRMACAO = "reconfirmação do Cowork: cargo mudou"
PAUSAS_DA_AUTOMACAO: frozenset[str] = frozenset({MOTIVO_VALOR_GATE, MOTIVO_VALOR_RECONFIRMACAO})

# Prazo para o pausado voltar à reconfirmação do Cowork: 365 dias depois da
# pausa ou da última reconfirmação, a mais nova das duas (decisão 31 da
# proposta, seguindo a revisão anual do confirmado não abordado). Como nas
# outras validades, o último dia ainda conta como dentro da pausa: no dia 365
# a pessoa segue pausada; no 366, volta.
DIAS_PARA_REVER_PAUSADO = 365

# Ordem das exclusões: pedido de saída antes de tudo.
ORDEM_EXCLUSOES: tuple[Motivo, ...] = (
    Motivo.PEDIU_NAO_ABORDAR,
    Motivo.ELIMINACAO_LGPD,
    Motivo.PROXIMO_DEMAIS,
    Motivo.CONTATO_PILOTO,
    Motivo.CLIENTE,
    Motivo.EX_CLIENTE,
    Motivo.NEGOCIACAO_ABERTA,
)


# Listas guiadas pela empresa: a âncora é a empresa-alvo e o cargo, não a
# formação (decisão 35).
LISTAS_POR_EMPRESA: frozenset[str] = frozenset({"warm_leads"})


@dataclass(frozen=True)
class Lista:
    codigo: str
    papeis_aceitos: frozenset[Papel] = frozenset({Papel.DECISOR, Papel.PONTE})

    @property
    def guiada_por_empresa(self) -> bool:
        return self.codigo in LISTAS_POR_EMPRESA


LISTA_DIREITO_USP = Lista("direito_usp")
LISTA_WARM_LEADS = Lista("warm_leads")
# Ordem de vazão: a Direito USP vem primeiro nos perfis do dia (decisão 35).
LISTAS_EM_ORDEM: tuple[Lista, ...] = (LISTA_DIREITO_USP, LISTA_WARM_LEADS)


def lista_pelo_codigo(codigo: str) -> Lista:
    """Lista pelo código; aceita o traço da linha de comando ("warm-leads")."""
    return Lista(codigo.strip().replace("-", "_"))


@dataclass(frozen=True)
class PessoaParaFila:
    status_lista: Status
    papel: Papel | None = None
    # Categorias do pré-filtro marcadas no cargo ATUAL (sem "ex-").
    marcas_atuais: frozenset[str] = frozenset()
    funcoes: frozenset[str] = frozenset()
    forca_escola: Forca | None = None
    unidade: str | None = None
    evidencia_contraria: bool = False
    exclusoes: frozenset[Motivo] = frozenset()
    obituario: bool = False
    ja_confirmada: bool = False
    cargo_conferido_em: datetime | None = None
    # Datas de abordagem em qualquer lista. None é abordado sem data conhecida
    # (está no HubSpot, mas a data não veio), que conta como dentro da janela.
    abordagens: tuple[datetime | None, ...] = ()
    # Data da última sincronização das exclusões do CRM que deu certo. None é
    # nunca sincronizado, que bloqueia a fila (falha fechado).
    exclusoes_sincronizadas_em: datetime | None = None
    # Empresa atual, campo mínimo (decisão 15 de 13/11/2026). Sem ela, a
    # pessoa espera em a_confirmar com falta_empresa.
    empresa: str | None = None
    # O cargo atual. Na lista guiada pela empresa, a régua é a do guia; na
    # Direito USP, ele e a empresa dão o contexto do vínculo (decisão 37).
    cargo: str | None = None
    # Só na lista guiada pela empresa: a empresa-alvo em que a pessoa está
    # (None: não está em nenhuma).
    empresa_alvo: EmpresaAlvo | None = None
    # Só na Direito USP: a empresa atual já é alvo de venda nos warm leads, o
    # que tira o escritório de advocacia do estacionamento (decisão 37).
    empresa_alvo_de_venda: bool = False


@dataclass(frozen=True)
class Elegibilidade:
    elegivel: bool
    motivo: Motivo | None
    disparados: tuple[Motivo, ...] = field(default_factory=tuple)
    # Status que o gate gravaria na lista, e com que motivo; quem chama decide
    # se grava. O motivo do status pode não ser o decisivo da fila: a âncora
    # contrariada descarta mesmo quando um veto veio antes na ordem fixa.
    status_sugerido: Status = Status.QUALIFICADO
    motivo_status: Motivo | None = None


# Motivo de cada contexto do vínculo que tira da fila de venda da Direito USP
# (decisão 37). Os três são de cargo atual: estacionam, reversível, e a
# pessoa fica no banco e na lista. Ninguém é descartado por isso.
MOTIVO_POR_CONTEXTO: Mapping[Contexto, Motivo] = MappingProxyType({
    Contexto.SETOR_PUBLICO: Motivo.SETOR_PUBLICO,
    Contexto.ESCRITORIO: Motivo.ESCRITORIO_ADVOCACIA,
    Contexto.ACADEMIA: Motivo.ACADEMIA,
})
MOTIVOS_DE_CONTEXTO: frozenset[Motivo] = frozenset(MOTIVO_POR_CONTEXTO.values())


def contexto_na_lista(pessoa: PessoaParaFila, lista: Lista) -> Contexto:
    """O contexto do vínculo atual que vale na lista (decisão 37).

    Só a Direito USP (lista guiada pela formação) usa o contexto; na lista
    guiada pela empresa, a âncora é a empresa-alvo e o contexto é sempre
    mercado. O escritório que já é alvo de venda nos warm leads segue a regra
    normal, e por isso conta como mercado.
    """
    if lista.guiada_por_empresa:
        return Contexto.MERCADO
    contexto = classificar_contexto(pessoa.cargo, pessoa.empresa).contexto
    if contexto == Contexto.ESCRITORIO and pessoa.empresa_alvo_de_venda:
        return Contexto.MERCADO
    return contexto


def _vetos_de_cargo(pessoa: PessoaParaFila, lista: Lista) -> list[Motivo]:
    vetos: list[Motivo] = []
    contexto = contexto_na_lista(pessoa, lista)
    if contexto in MOTIVO_POR_CONTEXTO:
        vetos.append(MOTIVO_POR_CONTEXTO[contexto])
    papel = papel_na_lista(pessoa, lista)
    # Abaixo do nível de decisão, ou um papel que a lista não aceita (a lista
    # só de decisores não leva a ponte).
    if papel == Papel.NAO_DECISOR or (papel in (Papel.DECISOR, Papel.PONTE) and papel not in lista.papeis_aceitos):
        vetos.append(Motivo.ABAIXO_NIVEL_DECISAO)
    return vetos


def abordado_na_janela(abordado_em: datetime | None, agora: datetime) -> bool:
    """Abordagem dentro da janela de reabordagem. Sem data conhecida, conta como dentro."""
    if abordado_em is None:
        return True
    return agora - abordado_em <= timedelta(days=JANELA_REABORDAGEM_DIAS)


def bloqueio_por_exclusoes(sincronizadas_em: datetime | None, agora: datetime,
                           horas_validade: int = HORAS_VALIDADE_EXCLUSOES) -> Motivo | None:
    """Motivo que bloqueia a fila por causa das exclusões do CRM, ou None se estão frescas."""
    if horas_validade <= 0:
        raise ValueError("a validade das exclusões precisa ser positiva")
    if sincronizadas_em is None:
        return Motivo.EXCLUSOES_AUSENTES
    if agora - sincronizadas_em > timedelta(hours=horas_validade):
        return Motivo.EXCLUSOES_DESATUALIZADAS
    return None


def elegivel_para_abordar(pessoa: PessoaParaFila, lista: Lista, *, relogio: Relogio,
                          horas_validade_exclusoes: int = HORAS_VALIDADE_EXCLUSOES) -> Elegibilidade:
    if lista.guiada_por_empresa:
        return _elegivel_por_empresa(pessoa, lista, relogio=relogio,
                                     horas_validade_exclusoes=horas_validade_exclusoes)
    return _elegivel_por_formacao(pessoa, lista, relogio=relogio, horas_validade_exclusoes=horas_validade_exclusoes)


def papel_na_lista(pessoa: PessoaParaFila, lista: Lista) -> Papel | None:
    """O papel que vale na lista: o gravado, ou, na lista guiada pela empresa, o da régua do guia.

    Na Direito USP, quem está num escritório de advocacia (que não é alvo de
    venda nos warm leads) fica com papel de ponte (decisão 37): o sócio
    apresenta, não compra. Quem está abaixo do nível de decisão continua abaixo.
    """
    if not lista.guiada_por_empresa:
        if pessoa.papel != Papel.NAO_DECISOR and contexto_na_lista(pessoa, lista) == Contexto.ESCRITORIO:
            return Papel.PONTE
        return pessoa.papel
    marketing = pessoa.empresa_alvo is not None and pessoa.empresa_alvo.sinais.marketing_acima_de_analista
    return classificar_papel_por_area(pessoa.cargo, marketing).papel if pessoa.cargo else None


def _elegivel_por_empresa(pessoa: PessoaParaFila, lista: Lista, *, relogio: Relogio,
                          horas_validade_exclusoes: int) -> Elegibilidade:
    """A mesma ordem fixa, com a âncora da lista guiada pela empresa (decisão 35)."""
    alvo = pessoa.empresa_alvo
    exclusoes = set(pessoa.exclusoes)
    if alvo is not None and alvo.rotulo in ROTULOS_CLIENTE:
        # Cliente ativo e grupo cliente ficam fora da fila, como o cliente do HubSpot.
        exclusoes.add(Motivo.CLIENTE)
    disparados: list[Motivo] = [m for m in ORDEM_EXCLUSOES if m in exclusoes]
    if pessoa.obituario:
        disparados.append(Motivo.OBITUARIO)

    # A âncora desta lista: empresa-alvo e cargo de decisor ou de ponte.
    papel = papel_na_lista(pessoa, lista)
    vetos_pessoa: list[Motivo] = []
    if alvo is None:
        vetos_pessoa.append(Motivo.FORA_DA_EMPRESA_ALVO)
    if papel == Papel.NAO_DECISOR:
        vetos_pessoa.append(Motivo.ABAIXO_NIVEL_DECISAO)
    if vetos_pessoa and pessoa.ja_confirmada:
        # Como na Direito USP: quem já foi confirmado e mudou para uma posição
        # que não serve vai para pausado.
        disparados.append(Motivo.POSICAO_NOVA_FORA_DO_PERFIL)
    disparados.extend(vetos_pessoa)
    # O rótulo da empresa tira da fila de venda sem mexer na pessoa (não pausa).
    if alvo is not None and (alvo.ausente or alvo.rotulo == Rotulo.FORA_DA_LISTA):
        disparados.append(Motivo.EMPRESA_FORA_DA_LISTA)
    elif alvo is not None and alvo.rotulo == Rotulo.POSSIVEL_PARCEIRA:
        disparados.append(Motivo.EMPRESA_PARCEIRA)

    # Campos mínimos desta lista: empresa e cargo atuais, e o rótulo conferido.
    if empresa_para_chave(pessoa.empresa) is None:
        disparados.append(Motivo.FALTA_EMPRESA)
    if papel in (None, Papel.A_CLASSIFICAR, Papel.INDEFINIDO):
        disparados.append(Motivo.PAPEL_A_CLASSIFICAR)
    if alvo is not None and alvo.rotulo == Rotulo.A_CONFIRMAR:
        disparados.append(Motivo.EMPRESA_A_CONFIRMAR)
    agora = relogio()
    _cargo_desatualizado(pessoa, agora, disparados)
    return _decidir(pessoa, disparados, agora, horas_validade_exclusoes)


def _cargo_desatualizado(pessoa: PessoaParaFila, agora: datetime, disparados: list[Motivo]) -> None:
    # Cargo conferido há mais de DIAS_VALIDADE_CARGO dias: vale para quem já foi
    # confirmado. Antes disso, quem confere o cargo é a própria confirmação.
    ja_passou_pela_confirmacao = pessoa.ja_confirmada or pessoa.status_lista == Status.CONFIRMADO
    if ja_passou_pela_confirmacao and (
            pessoa.cargo_conferido_em is None
            or agora - pessoa.cargo_conferido_em > timedelta(days=DIAS_VALIDADE_CARGO)):
        disparados.append(Motivo.CARGO_DESATUALIZADO)


def _decidir(pessoa: PessoaParaFila, disparados: list[Motivo], agora: datetime,
             horas_validade_exclusoes: int) -> Elegibilidade:
    # Por último: só decide quando nada mais disparou, e não muda o status.
    if any(abordado_na_janela(quando, agora) for quando in pessoa.abordagens):
        disparados.append(Motivo.JA_ABORDADO)

    # Também por último e também sem mudar o status: sem exclusões frescas,
    # ninguém entra na fila.
    bloqueio = bloqueio_por_exclusoes(pessoa.exclusoes_sincronizadas_em, agora, horas_validade_exclusoes)
    if bloqueio is not None:
        disparados.append(bloqueio)

    if disparados:
        decisivo = disparados[0]
        # A âncora contrariada é a única que descarta, e descarta mesmo atrás
        # de um veto: o veto é da abordagem, a âncora é da lista.
        do_status = next((m for m in disparados if CATEGORIA[m] == Categoria.ANCORA), decisivo)
        if CATEGORIA[do_status] in CATEGORIAS_FORA_DO_BANCO:
            # Categoria sem status próprio (reabordagem, sincronia) deixa o status como está.
            return Elegibilidade(False, decisivo, tuple(disparados), pessoa.status_lista, None)
        return Elegibilidade(False, decisivo, tuple(disparados), STATUS_POR_CATEGORIA[CATEGORIA[do_status]], do_status)
    # Passou em tudo: só entra na fila quem já foi confirmado nesta lista.
    return Elegibilidade(pessoa.status_lista == Status.CONFIRMADO, None, (), Status.QUALIFICADO)


def _elegivel_por_formacao(pessoa: PessoaParaFila, lista: Lista, *, relogio: Relogio,
                           horas_validade_exclusoes: int) -> Elegibilidade:
    disparados: list[Motivo] = [m for m in ORDEM_EXCLUSOES if m in pessoa.exclusoes]

    if pessoa.unidade == "ribeirao_preto":
        disparados.append(Motivo.RIBEIRAO_PRETO_CONFIRMADA)
    if pessoa.evidencia_contraria:
        disparados.append(Motivo.EVIDENCIA_CONTRARIA)
    if pessoa.obituario:
        disparados.append(Motivo.OBITUARIO)

    vetos_cargo = _vetos_de_cargo(pessoa, lista)
    if vetos_cargo and pessoa.ja_confirmada:
        # Quem já foi confirmado e mudou para uma posição que não serve vai
        # para pausado, não para descartado.
        disparados.append(Motivo.POSICAO_NOVA_FORA_DO_PERFIL)
    disparados.extend(vetos_cargo)

    # Campos mínimos (decisão 15): curso e unidade, cargo e empresa atuais.
    if pessoa.forca_escola is None:
        disparados.append(Motivo.FALTA_CURSO)
    elif pessoa.forca_escola == Forca.FRACA and pessoa.unidade is None:
        disparados.append(Motivo.FALTA_UNIDADE)
    # "Autônomo", "Confidencial" e o nome da plataforma contam como sem empresa.
    if empresa_para_chave(pessoa.empresa) is None:
        disparados.append(Motivo.FALTA_EMPRESA)
    if papel_na_lista(pessoa, lista) in (None, Papel.A_CLASSIFICAR, Papel.INDEFINIDO):
        disparados.append(Motivo.PAPEL_A_CLASSIFICAR)
    agora = relogio()
    _cargo_desatualizado(pessoa, agora, disparados)
    return _decidir(pessoa, disparados, agora, horas_validade_exclusoes)


def status_a_gravar(atual: Status, elegibilidade: Elegibilidade) -> tuple[Status, Motivo | None] | None:
    """Status e motivo que uma etapa do crawler pode gravar; None quando nada muda.

    Confirmado é o fim da linha: exclusão, veto ou janela de reabordagem
    recusam a fila (a elegibilidade já diz isso), mas não mudam o status. A
    única saída é a reconfirmação de cargo: posição nova fora do perfil vai a
    pausado, cargo desatualizado vai a a_confirmar.
    """
    if atual == Status.CONFIRMADO:
        if Motivo.POSICAO_NOVA_FORA_DO_PERFIL in elegibilidade.disparados:
            return Status.PAUSADO, Motivo.POSICAO_NOVA_FORA_DO_PERFIL
        if Motivo.CARGO_DESATUALIZADO in elegibilidade.disparados:
            return Status.A_CONFIRMAR, Motivo.CARGO_DESATUALIZADO
        return None
    if elegibilidade.motivo is not None and elegibilidade.motivo_status is None:
        # Só reabordagem ou sincronia do CRM: recusam a fila, não mudam o status.
        return None
    novo = (elegibilidade.status_sugerido, elegibilidade.motivo_status)
    return None if novo == (atual, None) else novo


def pausado_volta_a_reconfirmar(motivo: Motivo | None, motivo_valor: str | None, pausado_em: datetime | None,
                                reconferido_em: datetime | None, agora: datetime, *,
                                dias: int = DIAS_PARA_REVER_PAUSADO) -> bool:
    """O pausado volta para a lista de reconfirmação do Cowork? Regra pura, sem banco.

    Pela proposta: só a posição nova fora do perfil pausa; só volta sozinho o
    que a automação pausou (``PAUSAS_DA_AUTOMACAO``); e o prazo conta da
    pausa ou da última reconfirmação concluída, a mais nova das duas. Sem
    nenhuma das datas, não volta: nenhuma data nasce sintética.
    """
    if dias <= 0:
        raise ValueError("o prazo do pausado precisa ser positivo")
    if motivo != Motivo.POSICAO_NOVA_FORA_DO_PERFIL or motivo_valor not in PAUSAS_DA_AUTOMACAO:
        return False
    datas = [d for d in (pausado_em, reconferido_em) if d is not None]
    if not datas:
        return False
    return agora - max(datas) > timedelta(days=dias)


def mudar_status_na_lista(conn: Conexao, pessoa_id: int, lista_id: int, novo: Status, motivo: Motivo | None,
                  motivo_valor: str | None, agora: str) -> None:
    """Grava o status na lista (o gatilho registra a transição) e no status geral, se andavam juntos.

    Quem grava status de lista (o gate e a conferência do Cowork) passa por
    aqui. Chamar dentro de uma transação aberta.
    """
    antes = conn.execute("SELECT status, motivo FROM pessoa_lista WHERE pessoa_id = ? AND lista_id = ?",
                         (pessoa_id, lista_id)).fetchone()
    pessoa = conn.execute("SELECT status, motivo FROM pessoas WHERE id = ?", (pessoa_id,)).fetchone()
    valor_motivo = motivo.value if motivo else None
    conn.execute("UPDATE pessoa_lista SET status = ?, motivo = ?, motivo_valor = ?, atualizado_em = ? "
                 "WHERE pessoa_id = ? AND lista_id = ?",
                 (novo.value, valor_motivo, motivo_valor, agora, pessoa_id, lista_id))
    if novo == Status.CONFIRMADO:
        conn.execute("UPDATE pessoas SET confirmado_em = coalesce(confirmado_em, ?) WHERE id = ?", (agora, pessoa_id))
    if (pessoa["status"], pessoa["motivo"]) == (antes["status"], antes["motivo"]):
        conn.execute("UPDATE pessoas SET status = ?, motivo = ?, motivo_valor = ?, atualizado_em = ? WHERE id = ?",
                     (novo.value, valor_motivo, motivo_valor, agora, pessoa_id))


def situacao_na_fila(status_lista: Status, motivo_lista: Motivo | None,
                     elegibilidade: Elegibilidade) -> tuple[SituacaoFila, Motivo | None, tuple[Motivo, ...]]:
    """A terceira camada: a situação da abordagem naquela lista, com o motivo e todos os disparados.

    Sai sempre da mesma elegibilidade. O status da lista entra só onde a
    função de elegibilidade não enxerga o motivo: o descarte pela âncora
    gravado pela conferência ou pelo enriquecimento (vetada), a pausa
    (pausada) e o a_confirmar que espera evidência nova (pendente).
    """
    disparados = elegibilidade.disparados
    if elegibilidade.elegivel:
        return SituacaoFila.ELEGIVEL, None, ()
    if status_lista == Status.DESCARTADO and motivo_lista is not None:
        return SituacaoFila.VETADA, motivo_lista, _com_primeiro(motivo_lista, disparados)
    if status_lista == Status.PAUSADO and motivo_lista is not None:
        return SituacaoFila.PAUSADA, motivo_lista, _com_primeiro(motivo_lista, disparados)
    motivo = elegibilidade.motivo
    if motivo is None or CATEGORIA[motivo] == Categoria.SINCRONIA_CRM:
        if status_lista in (Status.A_CONFIRMAR, Status.ESTACIONADO) and motivo_lista is not None:
            situacao = SITUACAO_POR_CATEGORIA[CATEGORIA[motivo_lista]]
            return situacao, motivo_lista, _com_primeiro(motivo_lista, disparados)
        return SituacaoFila.AGUARDA_CONFIRMACAO, None, ()
    return SITUACAO_POR_CATEGORIA[CATEGORIA[motivo]], motivo, disparados


def _com_primeiro(motivo: Motivo, disparados: tuple[Motivo, ...]) -> tuple[Motivo, ...]:
    return (motivo, *(m for m in disparados if m != motivo))


def carregar_para_fila(conn: Conexao, pessoa_id: int, lista: Lista) -> PessoaParaFila:
    linha = conn.execute(
        """
        SELECT p.*, pl.status AS status_lista
          FROM pessoas p
          JOIN pessoa_lista pl ON pl.pessoa_id = p.id
          JOIN listas l ON l.id = pl.lista_id AND l.codigo = ?
         WHERE p.id = ?
        """,
        (lista.codigo, pessoa_id),
    ).fetchone()
    if linha is None:
        raise LookupError(f"pessoa {pessoa_id} fora da lista {lista.codigo}")
    marcas = json.loads(linha["marcas"])
    forca = _forca_da_graduacao(conn, pessoa_id)
    # Empresa casa pelo texto exato ou pela chave canônica (linhas do HubSpot).
    chave_empresa = normalizar_empresa(linha["empresa"])
    exclusoes = frozenset(Motivo(r[0]) for r in conn.execute(
        """
        SELECT motivo FROM exclusoes WHERE tipo = 'pessoa' AND pessoa_id = ?
        UNION
        SELECT motivo FROM exclusoes
         WHERE tipo = 'empresa'
           AND ((? IS NOT NULL AND empresa = ?) OR (? IS NOT NULL AND empresa_chave = ?))
        """,
        (pessoa_id, linha["empresa"], linha["empresa"], chave_empresa, chave_empresa),
    ))
    alvo: EmpresaAlvo | None = None
    if lista.guiada_por_empresa:
        alvo = empresa_alvo_da_pessoa(conn, pessoa_id, lista.codigo, linha["empresa"])
        if alvo is not None:
            # A exclusão do HubSpot vale também pelo nome da empresa-alvo.
            exclusoes = exclusoes | frozenset(Motivo(r[0]) for r in conn.execute(
                "SELECT x.motivo FROM exclusoes x JOIN empresas e ON e.id = ? "
                "WHERE x.tipo = 'empresa' AND (x.empresa = e.nome OR x.empresa_chave = e.nome_canonico)",
                (alvo.empresa_id,)))
    return PessoaParaFila(
        cargo=linha["cargo"],
        empresa_alvo=alvo,
        empresa_alvo_de_venda=(not lista.guiada_por_empresa
                               and empresa_alvo_de_venda(conn, linha["empresa"])),
        exclusoes_sincronizadas_em=ultima_sincronizacao_exclusoes(conn),
        abordagens=_abordagens(conn, pessoa_id),
        status_lista=Status(linha["status_lista"]),
        papel=Papel(linha["papel"]) if linha["papel"] else None,
        marcas_atuais=frozenset(m["categoria"] for m in marcas if m.get("atual")),
        funcoes=frozenset(json.loads(linha["funcoes"])),
        forca_escola=forca,
        unidade=linha["unidade"] or _unidade_do_enriquecimento(conn, pessoa_id),
        empresa=linha["empresa"],
        evidencia_contraria=bool(linha["evidencia_contraria"]),
        exclusoes=exclusoes,
        obituario=any(m["categoria"] == "obituario" and m.get("atual") for m in marcas),
        ja_confirmada=linha["confirmado_em"] is not None,
        cargo_conferido_em=ler_iso(linha["cargo_conferido_em"]) if linha["cargo_conferido_em"] else None,
    )


def _forca_da_graduacao(conn: Conexao, pessoa_id: int) -> Forca | None:
    """Força da evidência de escola e curso que vale para o gate.

    Depois que o enriquecimento avaliou a pessoa, o trecho de busca sozinho
    não basta: vale a graduação provada (formação que qualifica) ou a
    conferência do Cowork. Sem avaliação do enriquecimento (pessoa que veio
    por outro caminho), vale a evidência de escola e curso como antes.
    """
    forcas = [r[0] for r in conn.execute(
        "SELECT forca FROM evidencias WHERE pessoa_id = ? AND prova = 'escola_curso'", (pessoa_id,))]
    forca = Forca.FORTE if "forte" in forcas else Forca.MEDIA if "media" in forcas else Forca.FRACA if forcas else None
    if forca is None:
        return None
    avaliada = conn.execute("SELECT 1 FROM enriquecimentos WHERE pessoa_id = ?", (pessoa_id,)).fetchone()
    if avaliada is None:
        return forca
    provada = conn.execute(
        """
        SELECT 1 FROM formacoes WHERE pessoa_id = ? AND qualifica = 1
        UNION ALL
        SELECT 1 FROM evidencias WHERE pessoa_id = ? AND prova = 'escola_curso' AND fonte = 'cowork'
        LIMIT 1
        """, (pessoa_id, pessoa_id)).fetchone()
    return forca if provada is not None else None


def _unidade_do_enriquecimento(conn: Conexao, pessoa_id: int) -> str | None:
    """O Largo provado no trecho pelo enriquecimento conta como unidade.

    Ribeirão Preto não: o descarte pela âncora pede a conferência humana (na
    dúvida, o reversível), e a pessoa vai à lista do Cowork.
    """
    linha = conn.execute(
        "SELECT valor FROM campos_enriquecimento WHERE pessoa_id = ? AND campo = 'unidade' AND estado = 'coberto'",
        (pessoa_id,)).fetchone()
    return "largo" if linha is not None and linha[0] == "largo" else None


def pais_da_pessoa(conn: Conexao, pessoa_id: int) -> str | None:
    """País de residência como rótulo (ISO de duas letras), pelo enriquecimento; None se não se sabe."""
    linha = conn.execute(
        "SELECT valor FROM campos_enriquecimento WHERE pessoa_id = ? AND campo = 'pais' AND estado = 'coberto'",
        (pessoa_id,)).fetchone()
    return linha[0] if linha is not None else None


def ultima_sincronizacao_exclusoes(conn: Conexao) -> datetime | None:
    """Data da última sincronização das exclusões do HubSpot que deu certo, ou None."""
    texto = conn.execute("SELECT max(sincronizada_em) FROM sincronizacoes_exclusoes WHERE fonte = ?",
                         (FONTE_EXCLUSOES,)).fetchone()[0]
    return ler_iso(texto) if texto else None


def _abordagens(conn: Conexao, pessoa_id: int) -> tuple[datetime | None, ...]:
    """Datas de abordagem da pessoa em todas as listas.

    Id do HubSpot que não está em nenhuma linha de abordagem (veio por outra
    via) é abordagem sem data conhecida: a pessoa só entra no HubSpot quando é
    abordada.
    """
    datas: list[datetime | None] = [ler_iso(r[0]) for r in conn.execute(
        "SELECT abordado_em FROM pessoa_lista WHERE pessoa_id = ? AND abordado_em IS NOT NULL", (pessoa_id,))]
    sem_data = conn.execute(
        """
        SELECT count(*) FROM identificadores i
         WHERE i.pessoa_id = ? AND i.tipo = 'hubspot'
           AND NOT EXISTS (SELECT 1 FROM pessoa_lista pl WHERE pl.pessoa_id = i.pessoa_id AND pl.hubspot_id = i.valor)
        """,
        (pessoa_id,),
    ).fetchone()[0]
    datas.extend([None] * sem_data)
    return tuple(datas)


def fila_de_abordagem(conn: Conexao, lista: Lista, *, relogio: Relogio,
                      horas_validade_exclusoes: int = HORAS_VALIDADE_EXCLUSOES) -> list[int]:
    """Ids elegíveis, sempre pela mesma função de elegibilidade."""
    ids = [r[0] for r in conn.execute(
        "SELECT pl.pessoa_id FROM pessoa_lista pl JOIN listas l ON l.id = pl.lista_id "
        "WHERE l.codigo = ? ORDER BY pl.pessoa_id", (lista.codigo,))]
    return [i for i in ids if elegivel_para_abordar(
        carregar_para_fila(conn, i, lista), lista, relogio=relogio,
        horas_validade_exclusoes=horas_validade_exclusoes).elegivel]


class ForaDaLeva(StrEnum):
    """Por que um elegível ficou fora desta leva. Não é motivo de status: a pessoa espera a próxima."""

    # Empresa atual é campo obrigatório para entrar na fila.
    SEM_EMPRESA = "sem_empresa"
    # A empresa já tem, nesta leva ou abordado na janela, alguém do mesmo papel.
    TETO_EMPRESA = "teto_empresa"
    # As exclusões do CRM não estão frescas: a leva inteira fica bloqueada.
    SEM_EXCLUSOES = "sem_exclusoes"


@dataclass(frozen=True)
class CandidatoLeva:
    pessoa_id: int
    empresa: str | None
    papel: Papel | None
    nota: int | None
    # País de residência (ISO), quando conhecido. Só ordena: Brasil primeiro.
    pais: str | None = None
    # Só na lista guiada pela empresa: a ordem da empresa-alvo (prioridade,
    # sinais, grau do decisor), que substitui país e nota.
    ordem_empresa: tuple[int, ...] | None = None


def _ordem_do_pais(pais: str | None) -> int:
    if pais == PAIS_BRASIL:
        return 0
    return 1 if pais is None else 2


def chave_de_ordem(c: CandidatoLeva) -> tuple[int, ...]:
    """A ordem única da fila: Brasil, sem país, exterior; depois a nota (sem nota no fim); depois o id.

    Na lista guiada pela empresa, vale a ordem da empresa-alvo
    (``empresas.chave_de_ordem_empresa``) e depois o id. Candidatos das duas
    listas nunca se ordenam juntos: a Direito USP vem antes, inteira.
    """
    if c.ordem_empresa is not None:
        return (*c.ordem_empresa, c.pessoa_id)
    return (_ordem_do_pais(c.pais), c.nota is None, -(c.nota or 0), c.pessoa_id)


@dataclass(frozen=True)
class AbordadoRecente:
    """Alguém abordado dentro da janela, que ocupa a vaga do seu papel na empresa."""

    empresa: str | None
    papel: Papel | None


@dataclass(frozen=True)
class Leva:
    entram: tuple[int, ...]
    ficam: tuple[tuple[int, ForaDaLeva], ...] = ()
    # Por que a leva inteira ficou bloqueada (exclusões do CRM), ou None.
    bloqueio: Motivo | None = None


def montar_leva(candidatos: Iterable[CandidatoLeva], abordados_recentes: Iterable[AbordadoRecente] = (), *,
                exclusoes_sincronizadas_em: datetime | None, agora: datetime,
                horas_validade_exclusoes: int = HORAS_VALIDADE_EXCLUSOES) -> Leva:
    """Aplica o teto por empresa aos elegíveis, na ordem única da fila (``chave_de_ordem``).

    A empresa conta pela chave canônica (``normalizar_empresa``). Brasil vem
    antes do exterior; nota desconhecida vai para o fim; empate desempata
    pelo id, para a leva ser sempre a mesma com os mesmos dados.

    Sem exclusões frescas do CRM, ninguém entra: todos ficam com
    ``SEM_EXCLUSOES`` e a leva leva o motivo do bloqueio.
    """
    candidatos = list(candidatos)
    bloqueio = bloqueio_por_exclusoes(exclusoes_sincronizadas_em, agora, horas_validade_exclusoes)
    if bloqueio is not None:
        ordem = sorted(candidatos, key=lambda c: c.pessoa_id)
        return Leva((), tuple((c.pessoa_id, ForaDaLeva.SEM_EXCLUSOES) for c in ordem), bloqueio)
    ocupadas: Counter[tuple[str, Papel]] = Counter()
    for abordado in abordados_recentes:
        chave = normalizar_empresa(abordado.empresa)
        if chave is not None and abordado.papel is not None:
            ocupadas[(chave, abordado.papel)] += 1
    entram: list[int] = []
    ficam: list[tuple[int, ForaDaLeva]] = []
    for c in sorted(candidatos, key=chave_de_ordem):
        chave = normalizar_empresa(c.empresa)
        if chave is None:
            ficam.append((c.pessoa_id, ForaDaLeva.SEM_EMPRESA))
            continue
        teto = TETO_POR_EMPRESA_NA_LEVA.get(c.papel, 0) if c.papel is not None else 0
        if ocupadas[(chave, c.papel)] >= teto:
            ficam.append((c.pessoa_id, ForaDaLeva.TETO_EMPRESA))
            continue
        ocupadas[(chave, c.papel)] += 1
        entram.append(c.pessoa_id)
    return Leva(tuple(entram), tuple(ficam))


def _abordados_recentes(conn: Conexao, agora: datetime) -> list[AbordadoRecente]:
    """Quem foi abordado, em qualquer lista, dentro da janela. Uma entrada por pessoa.

    Id do HubSpot sem linha de abordagem conta como abordado sem data, dentro
    da janela, como em ``_abordagens``.
    """
    linhas = conn.execute(
        """
        SELECT p.id, p.empresa, p.papel, pl.abordado_em
          FROM pessoa_lista pl JOIN pessoas p ON p.id = pl.pessoa_id
         WHERE pl.abordado_em IS NOT NULL
        UNION ALL
        SELECT p.id, p.empresa, p.papel, NULL
          FROM identificadores i JOIN pessoas p ON p.id = i.pessoa_id
         WHERE i.tipo = 'hubspot'
           AND NOT EXISTS (SELECT 1 FROM pessoa_lista pl WHERE pl.pessoa_id = i.pessoa_id AND pl.hubspot_id = i.valor)
        """
    ).fetchall()
    recentes: dict[int, AbordadoRecente] = {}
    for linha in linhas:
        quando = ler_iso(linha["abordado_em"]) if linha["abordado_em"] else None
        if abordado_na_janela(quando, agora):
            papel = Papel(linha["papel"]) if linha["papel"] else None
            recentes[linha["id"]] = AbordadoRecente(linha["empresa"], papel)
    return list(recentes.values())


def montar_leva_do_banco(conn: Conexao, lista: Lista, *, relogio: Relogio,
                         horas_validade_exclusoes: int = HORAS_VALIDADE_EXCLUSOES) -> Leva:
    """A leva de abordagem: elegíveis, pela nota, com o teto por empresa."""
    ids = fila_de_abordagem(conn, lista, relogio=relogio, horas_validade_exclusoes=horas_validade_exclusoes)
    candidatos = [candidato_do_banco(conn, pessoa_id, lista) for pessoa_id in ids]
    agora = relogio()
    return montar_leva(candidatos, _abordados_recentes(conn, agora),
                       exclusoes_sincronizadas_em=ultima_sincronizacao_exclusoes(conn), agora=agora,
                       horas_validade_exclusoes=horas_validade_exclusoes)


def candidato_do_banco(conn: Conexao, pessoa_id: int, lista: Lista | None = None) -> CandidatoLeva:
    """O que a ordem e o teto por empresa precisam saber de uma pessoa.

    Na lista guiada pela empresa, o papel é o da régua do guia (o teto da leva
    é um decisor e uma ponte de comunicação) e a ordem é a da empresa-alvo.
    """
    linha = conn.execute("SELECT empresa, papel, nota FROM pessoas WHERE id = ?", (pessoa_id,)).fetchone()
    if lista is not None and lista.guiada_por_empresa:
        pessoa = carregar_para_fila(conn, pessoa_id, lista)
        alvo = pessoa.empresa_alvo
        return CandidatoLeva(pessoa_id, linha["empresa"], papel_na_lista(pessoa, lista), None,
                             pais_da_pessoa(conn, pessoa_id), alvo.ordem if alvo is not None else (99,))
    papel = Papel(linha["papel"]) if linha["papel"] else None
    return CandidatoLeva(pessoa_id, linha["empresa"], papel, linha["nota"], pais_da_pessoa(conn, pessoa_id))


# Lista diária de conferência

@dataclass(frozen=True)
class CapacidadeDiaria:
    """Quantos perfis o Cowork confere por dia na conta do Gaba."""

    total: int
    reconfirmacoes: int

    def __post_init__(self) -> None:
        if self.total <= 0 or not 0 <= self.reconfirmacoes <= self.total:
            raise ValueError("capacidade diária inválida")


# Capacidade diária da conferência pelo Cowork, decisão 13/11/2026: 10
# perfis por dia, 3 para reconfirmar o cargo de quem vai receber mensagem
# (rodam primeiro) e 7 para confirmar novos pela nota. É teto, não meta. Não há
# subida automática: subir é decisão manual do Felipe, depois de algumas
# semanas sem aviso do LinkedIn na conta do Gaba, e entra trocando este valor.
CAPACIDADE_DIARIA = CapacidadeDiaria(total=10, reconfirmacoes=3)


@dataclass(frozen=True)
class Selecao:
    reconfirmar: tuple[int, ...]
    confirmar: tuple[int, ...]

    @property
    def ids(self) -> tuple[int, ...]:
        return self.reconfirmar + self.confirmar


def montar_lista_do_dia(reconfirmar: Sequence[CandidatoLeva | int], confirmar: Sequence[CandidatoLeva | int],
                        capacidade: CapacidadeDiaria = CAPACIDADE_DIARIA, *,
                        ja_no_dia: Iterable[CandidatoLeva] = ()) -> Selecao:
    """A lista diária: reconfirmações primeiro, a sobra delas vai para os novos, teto por empresa no dia.

    As duas entradas já chegam na ordem única da fila (as reconfirmações já
    passaram pelo teto da leva). Aqui só se divide: até
    ``capacidade.reconfirmacoes`` reconfirmações, depois confirmações até o
    total, sem repetir pessoa e com no máximo ``TETO_POR_EMPRESA_NO_DIA``
    pessoas da mesma empresa (pela chave canônica; empresa "balde", como
    "Confidencial", não conta). A sobra dos novos não vai
    para as reconfirmações: a leva leva no máximo uma pessoa por reconfirmação
    do dia. Id solto (sem empresa conhecida) não conta no teto.

    ``ja_no_dia`` são as pessoas que outra lista já pôs no mesmo dia (a
    Direito USP, que vem antes dos warm leads): contam no teto por empresa e
    não se repetem; a capacidade passada já é só a que sobrou.
    """
    def candidato(item: CandidatoLeva | int) -> CandidatoLeva:
        return item if isinstance(item, CandidatoLeva) else CandidatoLeva(item, None, None, None)

    por_empresa: Counter[str] = Counter()
    escolhidos: set[int] = set()
    for c in ja_no_dia:
        escolhidos.add(c.pessoa_id)
        chave_dia = empresa_para_chave(c.empresa)
        if chave_dia is not None:
            por_empresa[chave_dia] += 1

    def cabe(c: CandidatoLeva) -> bool:
        if c.pessoa_id in escolhidos:
            return False
        chave = empresa_para_chave(c.empresa)
        if chave is not None and por_empresa[chave] >= TETO_POR_EMPRESA_NO_DIA:
            return False
        escolhidos.add(c.pessoa_id)
        if chave is not None:
            por_empresa[chave] += 1
        return True

    vez_reconfirmar: list[int] = []
    for c in map(candidato, reconfirmar):
        if len(vez_reconfirmar) >= capacidade.reconfirmacoes:
            break
        if cabe(c):
            vez_reconfirmar.append(c.pessoa_id)
    novos: list[int] = []
    vagas = capacidade.total - len(vez_reconfirmar)
    for c in map(candidato, confirmar):
        if len(novos) >= vagas:
            break
        if cabe(c):
            novos.append(c.pessoa_id)
    return Selecao(tuple(vez_reconfirmar), tuple(novos))
