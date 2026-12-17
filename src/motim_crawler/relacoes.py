"""Relações conhecidas: o 1º grau do CEO, pela presença no export do LinkedIn.

Decisão de 13/11/2026: a relação é da Motim, e a relação com o CEO é
atributo da pessoa. O export prova a relação, não a escola. Por isso:
- todo perfil do export completo fica em ``relacoes_conhecidas``, pela chave
  forte, sem nome, empresa nem cargo (minimização);
- quem já é pessoa no banco ganha a evidência de relação (prova ``relacao``,
  com a data da conexão);
- quem não é pessoa não vira pessoa por isso: o gate de entrada no banco
  continua exigindo a âncora de ex-aluno. Quando a descoberta cria a pessoa
  com a âncora, a relação guardada vira evidência dela;
- a ausência num export completo mais novo grava o fim da relação com data;
  export vazio ou abaixo do piso é indisponível e não muda ninguém.
"""

from __future__ import annotations


from motim_crawler import VERSAO_REGRAS
from motim_crawler.banco import Conexao, Linha
from motim_crawler.chave import TIPO_CHAVE_FORTE

FONTE_RELACAO = "linkedin_export"
RELACAO_PRIMEIRO_GRAU = "primeiro_grau"
# Valor gravado em relacoes_conhecidas.com e preso pelo CHECK da migração 0004:
# não muda sem migração nova. Só o nome da constante mudou.
COM_CEO = "gaba"
TRECHO_RELACAO = "1º grau com o CEO no export oficial do LinkedIn"


def registrar_presenca(conn: Conexao, slug: str, conectado_em: str | None, visto_em: str) -> None:
    """Grava que o perfil está no export de ``visto_em``. Export velho nunca recua datas.

    Visto de novo num export mais novo que o fim gravado, a relação volta a
    valer. Visto num export mais velho que o fim, nada muda.
    """
    conn.execute(
        """
        INSERT INTO relacoes_conhecidas (tipo_chave, chave, relacao, com, fonte, conectado_em, visto_em)
        VALUES (?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT (tipo_chave, chave, relacao, com) DO UPDATE SET
            conectado_em = coalesce(relacoes_conhecidas.conectado_em, excluded.conectado_em),
            ausente_desde = CASE
                WHEN relacoes_conhecidas.ausente_desde IS NOT NULL
                 AND excluded.visto_em >= relacoes_conhecidas.ausente_desde THEN NULL
                ELSE relacoes_conhecidas.ausente_desde END,
            visto_em = CASE WHEN excluded.visto_em > relacoes_conhecidas.visto_em
                            THEN excluded.visto_em ELSE relacoes_conhecidas.visto_em END
        """,
        (TIPO_CHAVE_FORTE, slug, RELACAO_PRIMEIRO_GRAU, COM_CEO, FONTE_RELACAO, conectado_em, visto_em),
    )


def marcar_ausencias(conn: Conexao, data_export: str) -> int:
    """Fim da relação de quem não estava no export completo de ``data_export``.

    Chamar depois de registrar a presença de todos do export: quem estava tem
    ``visto_em`` igual ou mais novo que a data e não é tocado. Export mais
    velho que a última visita de alguém não encerra a relação dele.
    """
    cursor = conn.execute(
        "UPDATE relacoes_conhecidas SET ausente_desde = ? "
        "WHERE ausente_desde IS NULL AND visto_em < ? AND relacao = ? AND com = ?",
        (data_export, data_export, RELACAO_PRIMEIRO_GRAU, COM_CEO),
    )
    return cursor.rowcount


def relacao_presente(conn: Conexao, slug: str) -> Linha | None:
    return conn.execute(
        "SELECT conectado_em, visto_em FROM relacoes_conhecidas "
        "WHERE tipo_chave = ? AND chave = ? AND relacao = ? AND com = ? AND ausente_desde IS NULL",
        (TIPO_CHAVE_FORTE, slug, RELACAO_PRIMEIRO_GRAU, COM_CEO),
    ).fetchone()


def forca_da_fonte(conn: Conexao, codigo: str) -> str:
    linha = conn.execute("SELECT forca FROM fontes WHERE codigo = ?", (codigo,)).fetchone()
    if linha is None:
        raise LookupError(f"fonte desconhecida: {codigo}")
    return linha[0]


def gravar_evidencia_relacao(conn: Conexao, pessoa_id: int, *, conectado_em: str | None,
                             localizador: str, rodada_id: int | None, agora: str) -> bool:
    """Evidência de relação da pessoa (uma por pessoa e fonte). True se gravou agora."""
    cursor = conn.execute(
        """
        INSERT INTO evidencias (pessoa_id, fonte, rodada_id, trecho, prova, forca, coletada_em, fato_em,
                                versao_regras, localizador)
        VALUES (?, ?, ?, ?, 'relacao', ?, ?, ?, ?, ?)
        ON CONFLICT (chave_dedup) DO NOTHING
        """,
        (pessoa_id, FONTE_RELACAO, rodada_id, TRECHO_RELACAO, forca_da_fonte(conn, FONTE_RELACAO), agora,
         conectado_em, VERSAO_REGRAS, localizador),
    )
    return cursor.rowcount == 1


def contar(conn: Conexao) -> tuple[int, int]:
    """(relações presentes, relações encerradas por ausência)."""
    linha = conn.execute(
        "SELECT count(*) FILTER (WHERE ausente_desde IS NULL), count(*) FILTER (WHERE ausente_desde IS NOT NULL) "
        "FROM relacoes_conhecidas WHERE relacao = ? AND com = ?", (RELACAO_PRIMEIRO_GRAU, COM_CEO)).fetchone()
    return int(linha[0]), int(linha[1])
