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
    # Não volta sozinho; só um comando explícito reabre.
    PERMANENTE = "permanente"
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
    # Inconclusivos
    ERRO_API = "erro_api"
    COTA = "cota"
    ADIADO_POR_TETO = "adiado_por_teto"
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
    Motivo.RIBEIRAO_PRETO_CONFIRMADA: Categoria.PERMANENTE,
    Motivo.EVIDENCIA_CONTRARIA: Categoria.PERMANENTE,
    Motivo.OBITUARIO: Categoria.PERMANENTE,
    Motivo.NAO_USP: Categoria.PERMANENTE,
    Motivo.SO_POS: Categoria.PERMANENTE,
    Motivo.OUTRO_CURSO: Categoria.PERMANENTE,
    Motivo.ESCRITORIO_ADVOCACIA: Categoria.CARGO_ATUAL,
    Motivo.SETOR_PUBLICO: Categoria.CARGO_ATUAL,
    Motivo.ACADEMIA: Categoria.CARGO_ATUAL,
    Motivo.ABAIXO_NIVEL_DECISAO: Categoria.CARGO_ATUAL,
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
    Motivo.ERRO_API: Categoria.INCONCLUSIVO,
    Motivo.COTA: Categoria.INCONCLUSIVO,
    Motivo.ADIADO_POR_TETO: Categoria.INCONCLUSIVO,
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

# Status sugerido para cada categoria de motivo decisivo.
STATUS_POR_CATEGORIA: dict[Categoria, Status] = {
    Categoria.PERMANENTE: Status.DESCARTADO,
    Categoria.CARGO_ATUAL: Status.DESCARTADO,
    Categoria.CRM: Status.ESTACIONADO,
    Categoria.TRANSITORIO: Status.A_CONFIRMAR,
    Categoria.INCONCLUSIVO: Status.A_CONFIRMAR,
    Categoria.PAUSA: Status.PAUSADO,
}

# Que categorias de motivo cada status aceita. Status fora daqui exige motivo
# nulo. O banco aplica a mesma tabela em CHECK.
CATEGORIAS_POR_STATUS: dict[Status, frozenset[Categoria]] = {
    Status.DESCARTADO: frozenset({Categoria.PERMANENTE, Categoria.CARGO_ATUAL}),
    Status.A_CONFIRMAR: frozenset({Categoria.TRANSITORIO, Categoria.INCONCLUSIVO}),
    Status.ESTACIONADO: frozenset({Categoria.CRM, Categoria.INCONCLUSIVO}),
    Status.PAUSADO: frozenset({Categoria.PAUSA}),
}


def motivo_aceito(status: Status, motivo: Motivo | None) -> bool:
    """Regra que o CHECK do banco repete: status com saída exige motivo da categoria certa."""
    permitidas = CATEGORIAS_POR_STATUS.get(status)
    if permitidas is None:
        return motivo is None
    return motivo is not None and CATEGORIA[motivo] in permitidas


def motivos_da_categoria(*categorias: Categoria) -> tuple[Motivo, ...]:
    return tuple(m for m in Motivo if CATEGORIA[m] in categorias)
