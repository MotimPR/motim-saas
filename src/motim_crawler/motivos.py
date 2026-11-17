"""Vocabulário fechado de status e motivos.

O banco repete estes valores em CHECK. Um teste de contrato confere que os dois
lados batem: todo valor do código entra no banco e nada fora dele entra.
"""

from __future__ import annotations

from enum import StrEnum


class Status(StrEnum):
    CANDIDATO = "candidato"
    EM_ANALISE = "em_analise"
    QUALIFICADO = "qualificado"
    A_CONFIRMAR = "a_confirmar"
    CONFIRMADO = "confirmado"
    DESCARTADO = "descartado"
    ESTACIONADO = "estacionado"
    PAUSADO = "pausado"


class Categoria(StrEnum):
    # Veto de abordagem que não volta sozinho (exclusões e vetos do CRM e da
    # Motim); só um comando explícito reabre. Tira da fila, não do banco: na
    # lista, a pessoa fica estacionada (migração 0008).
    PERMANENTE = "permanente"
    # A âncora contrariada: não é ex-aluno da graduação em Direito do Largo
    # (proposta, gate 2, item 2: Ribeirão Preto confirmada, só a pós no Largo,
    # evidência contrária, obituário). É o único descarte (migração 0008).
    ANCORA = "ancora"
    # Revalidado quando a pessoa reaparece com outro cargo.
    CARGO_ATUAL = "cargo_atual"
    # Revalidado a cada sincronização do CRM.
    CRM = "crm"
    # Resultado de busca que nem vira pessoa. Só conta na rodada.
    ADMISSAO = "admissao"
    # Falta evidência; a pessoa espera em a_confirmar.
    TRANSITORIO = "transitorio"
    # Não deu para olhar. Inconclusivo nunca descarta.
    INCONCLUSIVO = "inconclusivo"
    # Mudou de emprego e a posição nova não serve.
    PAUSA = "pausa"
    # O rótulo da empresa na lista guiada pela empresa (warm leads, decisão 35)
    # tira a pessoa da fila de venda: a empresa saiu da lista ou é parceira.
    # Revalidado a cada carga das empresas; reversível, como o cargo.
    EMPRESA = "empresa"
    # Abordado há pouco: espera a janela de reabordagem sem mudar de status.
    # Só recusa a fila; nunca vira motivo gravado na pessoa.
    REABORDAGEM = "reabordagem"
    # As exclusões do CRM não estão frescas: a fila fica bloqueada para todos,
    # sem mudar status (falha fechado). Só recusa a fila; nunca vira motivo
    # gravado na pessoa.
    SINCRONIA_CRM = "sincronia_crm"


class Motivo(StrEnum):
    """Só entra aqui motivo que algum código produz (teste nos dois sentidos).

    Motivo novo entra junto com o código que o produz e com a migração que o
    acrescenta ao CHECK do banco.
    """

    # Permanentes: exclusões e vetos que não voltam sozinhos.
    PEDIU_NAO_ABORDAR = "pediu_nao_abordar"
    ELIMINACAO_LGPD = "eliminacao_lgpd"
    PROXIMO_DEMAIS = "proximo_demais"
    CONTATO_PILOTO = "contato_piloto"
    CLIENTE = "cliente"
    EX_CLIENTE = "ex_cliente"
    RIBEIRAO_PRETO_CONFIRMADA = "ribeirao_preto_confirmada"
    EVIDENCIA_CONTRARIA = "evidencia_contraria"
    OBITUARIO = "obituario"
    # Âncora contrariada pela conferência do Cowork (migração 0005).
    # A graduação não foi na USP.
    NAO_USP = "nao_usp"
    # O Largo aparece só na pós (pós, mestrado, doutorado, LL.M.).
    SO_POS = "so_pos"
    # O curso não é Direito (ou a unidade é outra da USP, que não tem Direito).
    OUTRO_CURSO = "outro_curso"
    # Cargo atual
    ESCRITORIO_ADVOCACIA = "escritorio_advocacia"
    SETOR_PUBLICO = "setor_publico"
    ACADEMIA = "academia"
    ABAIXO_NIVEL_DECISAO = "abaixo_nivel_decisao"
    # Lista guiada pela empresa (warm leads, decisão 35, migração 0010): a
    # pessoa não está mais numa empresa-alvo da lista.
    FORA_DA_EMPRESA_ALVO = "fora_da_empresa_alvo"
    # Rótulo da empresa na lista guiada pela empresa (migração 0010).
    # A empresa saiu da lista ("FORA DA LISTA:" ou sumiu da carga).
    EMPRESA_FORA_DA_LISTA = "empresa_fora_da_lista"
    # Possível parceira: vai para a fila de parceria, nunca para a de venda.
    EMPRESA_PARCEIRA = "empresa_parceira"
    # Estado do CRM
    NEGOCIACAO_ABERTA = "negociacao_aberta"
    # Admissão no banco (resultado que nem vira pessoa)
    URL_NAO_PERFIL = "url_nao_perfil"
    TITULO_ILEGIVEL = "titulo_ilegivel"
    MEMBRO_LINKEDIN = "membro_linkedin"
    SEM_ESCOLA_CURSO = "sem_escola_curso"
    ESTUDANTE = "estudante"
    LAPIDE = "lapide"
    # Admissão pelas importações de conjunto inteiro (linha que não cria pessoa
    # nem atualiza ninguém; só conta na rodada).
    # Linha do export de quem não está no banco: a relação fica guardada em
    # relacoes_conhecidas, mas sem âncora de ex-aluno não vira pessoa.
    RELACAO_CONHECIDA = "relacao_conhecida"
    # Linha da CVM sem a âncora de ex-aluno e sem pessoa no banco: nada é gravado.
    SEM_ANCORA = "sem_ancora"
    # A chave canônica casou com mais de uma pessoa: não se escolhe no chute.
    CANONICA_AMBIGUA = "canonica_ambigua"
    # Canônica igual com chave forte diferente: vai para revisão humana.
    CONFLITO_DE_CHAVE = "conflito_de_chave"
    # Caractere de substituição ou sinal de dupla codificação na linha.
    ENCODING_SUSPEITO = "encoding_suspeito"
    # A mesma chave forte apareceu de novo no mesmo arquivo.
    REPETIDA_NO_ARQUIVO = "repetida_no_arquivo"
    # Falta campo obrigatório na linha (nome, companhia).
    LINHA_INCOMPLETA = "linha_incompleta"
    # Linha de uma versão do formulário que a companhia já reapresentou.
    VERSAO_SUPERADA = "versao_superada"
    # Transitórios
    FALTA_CURSO = "falta_curso"
    FALTA_UNIDADE = "falta_unidade"
    CARGO_DESATUALIZADO = "cargo_desatualizado"
    PAPEL_A_CLASSIFICAR = "papel_a_classificar"
    # Campo mínimo da fila (decisão 15 de 13/11/2026): sem empresa atual
    # conhecida (migração 0008).
    FALTA_EMPRESA = "falta_empresa"
    # A relação da empresa com a Motim está "A CONFIRMAR:" no levantamento
    # dos warm leads: espera a conferência antes da fila (migração 0010).
    EMPRESA_A_CONFIRMAR = "empresa_a_confirmar"
    # Inconclusivos
    ERRO_API = "erro_api"
    COTA = "cota"
    ADIADO_POR_TETO = "adiado_por_teto"
    # A conferência do Cowork não concluiu (inconclusivo ou perfil que não
    # abriu): inconclusivo nunca descarta (migração 0008).
    CONFERENCIA_INCONCLUSIVA = "conferencia_inconclusiva"
    # Pausa
    POSICAO_NOVA_FORA_DO_PERFIL = "posicao_nova_fora_do_perfil"
    # Reabordagem
    JA_ABORDADO = "ja_abordado"
    # Sincronia das exclusões do CRM
    EXCLUSOES_AUSENTES = "exclusoes_ausentes"
    EXCLUSOES_DESATUALIZADAS = "exclusoes_desatualizadas"


CATEGORIA: dict[Motivo, Categoria] = {
    Motivo.PEDIU_NAO_ABORDAR: Categoria.PERMANENTE,
    Motivo.ELIMINACAO_LGPD: Categoria.PERMANENTE,
    Motivo.PROXIMO_DEMAIS: Categoria.PERMANENTE,
    Motivo.CONTATO_PILOTO: Categoria.PERMANENTE,
    Motivo.CLIENTE: Categoria.PERMANENTE,
    Motivo.EX_CLIENTE: Categoria.PERMANENTE,
    Motivo.RIBEIRAO_PRETO_CONFIRMADA: Categoria.ANCORA,
    Motivo.EVIDENCIA_CONTRARIA: Categoria.ANCORA,
    Motivo.OBITUARIO: Categoria.ANCORA,
    Motivo.NAO_USP: Categoria.ANCORA,
    Motivo.SO_POS: Categoria.ANCORA,
    Motivo.OUTRO_CURSO: Categoria.ANCORA,
    Motivo.ESCRITORIO_ADVOCACIA: Categoria.CARGO_ATUAL,
    Motivo.SETOR_PUBLICO: Categoria.CARGO_ATUAL,
    Motivo.ACADEMIA: Categoria.CARGO_ATUAL,
    Motivo.ABAIXO_NIVEL_DECISAO: Categoria.CARGO_ATUAL,
    Motivo.FORA_DA_EMPRESA_ALVO: Categoria.CARGO_ATUAL,
    Motivo.EMPRESA_FORA_DA_LISTA: Categoria.EMPRESA,
    Motivo.EMPRESA_PARCEIRA: Categoria.EMPRESA,
    Motivo.NEGOCIACAO_ABERTA: Categoria.CRM,
    Motivo.URL_NAO_PERFIL: Categoria.ADMISSAO,
    Motivo.TITULO_ILEGIVEL: Categoria.ADMISSAO,
    Motivo.MEMBRO_LINKEDIN: Categoria.ADMISSAO,
    Motivo.SEM_ESCOLA_CURSO: Categoria.ADMISSAO,
    Motivo.ESTUDANTE: Categoria.ADMISSAO,
    Motivo.LAPIDE: Categoria.ADMISSAO,
    Motivo.RELACAO_CONHECIDA: Categoria.ADMISSAO,
    Motivo.SEM_ANCORA: Categoria.ADMISSAO,
    Motivo.CANONICA_AMBIGUA: Categoria.ADMISSAO,
    Motivo.CONFLITO_DE_CHAVE: Categoria.ADMISSAO,
    Motivo.ENCODING_SUSPEITO: Categoria.ADMISSAO,
    Motivo.REPETIDA_NO_ARQUIVO: Categoria.ADMISSAO,
    Motivo.LINHA_INCOMPLETA: Categoria.ADMISSAO,
    Motivo.VERSAO_SUPERADA: Categoria.ADMISSAO,
    Motivo.FALTA_CURSO: Categoria.TRANSITORIO,
    Motivo.FALTA_UNIDADE: Categoria.TRANSITORIO,
    Motivo.CARGO_DESATUALIZADO: Categoria.TRANSITORIO,
    Motivo.PAPEL_A_CLASSIFICAR: Categoria.TRANSITORIO,
    Motivo.FALTA_EMPRESA: Categoria.TRANSITORIO,
    Motivo.EMPRESA_A_CONFIRMAR: Categoria.TRANSITORIO,
    Motivo.ERRO_API: Categoria.INCONCLUSIVO,
    Motivo.COTA: Categoria.INCONCLUSIVO,
    Motivo.ADIADO_POR_TETO: Categoria.INCONCLUSIVO,
    Motivo.CONFERENCIA_INCONCLUSIVA: Categoria.INCONCLUSIVO,
    Motivo.POSICAO_NOVA_FORA_DO_PERFIL: Categoria.PAUSA,
    Motivo.JA_ABORDADO: Categoria.REABORDAGEM,
    Motivo.EXCLUSOES_AUSENTES: Categoria.SINCRONIA_CRM,
    Motivo.EXCLUSOES_DESATUALIZADAS: Categoria.SINCRONIA_CRM,
}

# Categorias cujo motivo nunca é gravado como motivo de status, e por isso não
# entram no CHECK do banco: a admissão nem vira pessoa, e a reabordagem e a
# sincronia do CRM só recusam a fila, deixando o status como está.
CATEGORIAS_FORA_DO_BANCO: frozenset[Categoria] = frozenset({
    Categoria.ADMISSAO, Categoria.REABORDAGEM, Categoria.SINCRONIA_CRM,
})

# Status que o pré-filtro, o gate ou a confirmação dão a quem SAI da fila.
STATUS_FORA_DA_FILA: frozenset[Status] = frozenset({
    Status.DESCARTADO, Status.ESTACIONADO, Status.PAUSADO, Status.A_CONFIRMAR,
})

# Status sugerido para cada categoria de motivo decisivo. Desde a migração
# 0008, só a âncora descarta; veto, cargo fora do recorte e CRM estacionam
# (reversível: a pessoa continua no banco e na lista, fora da fila ativa).
STATUS_POR_CATEGORIA: dict[Categoria, Status] = {
    Categoria.ANCORA: Status.DESCARTADO,
    Categoria.PERMANENTE: Status.ESTACIONADO,
    Categoria.CARGO_ATUAL: Status.ESTACIONADO,
    Categoria.CRM: Status.ESTACIONADO,
    Categoria.EMPRESA: Status.ESTACIONADO,
    Categoria.TRANSITORIO: Status.A_CONFIRMAR,
    Categoria.INCONCLUSIVO: Status.A_CONFIRMAR,
    Categoria.PAUSA: Status.PAUSADO,
}

# Que categorias de motivo cada status aceita. Status fora daqui exige motivo
# nulo. O banco aplica a mesma tabela em CHECK.
CATEGORIAS_POR_STATUS: dict[Status, frozenset[Categoria]] = {
    Status.DESCARTADO: frozenset({Categoria.ANCORA}),
    Status.A_CONFIRMAR: frozenset({Categoria.TRANSITORIO, Categoria.INCONCLUSIVO}),
    Status.ESTACIONADO: frozenset({Categoria.PERMANENTE, Categoria.CARGO_ATUAL, Categoria.CRM,
                                   Categoria.INCONCLUSIVO, Categoria.EMPRESA}),
    Status.PAUSADO: frozenset({Categoria.PAUSA}),
}


class SituacaoFila(StrEnum):
    """Terceira camada: a abordagem da pessoa naquela lista (migração 0008).

    Recalculada pelo gate a cada rodada, sempre por ``elegivel_para_abordar``.
    É separada do status da lista: veto e cargo fora do recorte tiram da fila,
    não do banco nem da lista.
    """

    ELEGIVEL = "elegivel"
    # Passou em tudo, mas ainda não foi confirmada pela conferência humana.
    AGUARDA_CONFIRMACAO = "aguarda_confirmacao"
    # Falta campo mínimo ou a evidência é inconclusiva.
    PENDENTE = "pendente"
    # Exclusão, veto permanente, estado do CRM ou âncora contrariada.
    VETADA = "vetada"
    # Cargo atual fora do recorte da lista (ou, na lista guiada pela empresa,
    # a empresa fora da fila de venda).
    FORA_DO_RECORTE = "fora_do_recorte"
    # Posição nova fora do perfil, depois da confirmação.
    PAUSADA = "pausada"
    # Abordada dentro da janela de reabordagem.
    JA_ABORDADA = "ja_abordada"


# Situação de quem sai da fila, pela categoria do motivo decisivo. Admissão e
# sincronia do CRM não entram: a admissão nem vira pessoa, e sem exclusões
# frescas o gate nem roda.
SITUACAO_POR_CATEGORIA: dict[Categoria, SituacaoFila] = {
    Categoria.PERMANENTE: SituacaoFila.VETADA,
    Categoria.ANCORA: SituacaoFila.VETADA,
    Categoria.CRM: SituacaoFila.VETADA,
    Categoria.CARGO_ATUAL: SituacaoFila.FORA_DO_RECORTE,
    Categoria.EMPRESA: SituacaoFila.FORA_DO_RECORTE,
    Categoria.PAUSA: SituacaoFila.PAUSADA,
    Categoria.REABORDAGEM: SituacaoFila.JA_ABORDADA,
    Categoria.TRANSITORIO: SituacaoFila.PENDENTE,
    Categoria.INCONCLUSIVO: SituacaoFila.PENDENTE,
}

# Situações sem motivo: quem está na fila e quem ainda não entrou nela.
SITUACOES_SEM_MOTIVO: frozenset[SituacaoFila] = frozenset({SituacaoFila.ELEGIVEL, SituacaoFila.AGUARDA_CONFIRMACAO})


def situacao_aceita(situacao: SituacaoFila, motivo: Motivo | None) -> bool:
    """Regra que o CHECK de elegibilidade_lista repete: toda saída da fila leva motivo da categoria certa."""
    if situacao in SITUACOES_SEM_MOTIVO:
        return motivo is None
    return motivo is not None and SITUACAO_POR_CATEGORIA.get(CATEGORIA[motivo]) == situacao


def motivo_aceito(status: Status, motivo: Motivo | None) -> bool:
    """Regra que o CHECK do banco repete: status com saída exige motivo da categoria certa."""
    permitidas = CATEGORIAS_POR_STATUS.get(status)
    if permitidas is None:
        return motivo is None
    return motivo is not None and CATEGORIA[motivo] in permitidas


def motivos_da_categoria(*categorias: Categoria) -> tuple[Motivo, ...]:
    return tuple(m for m in Motivo if CATEGORIA[m] in categorias)
