"""E-mail e telefone de contato das conexões do Gaba (decisão 34, 16/11/2026).

O contato fica em ``contatos_pessoa``, pela chave forte do perfil, como as
relações conhecidas: a conexão não vira pessoa por ter e-mail, e a pessoa que
a descoberta criar depois acha o contato pela chave dela em
``identificadores``.

Regras:
- e-mail normalizado em minúsculas e conferido por forma simples; telefone em
  E.164 (``telefones.extrair``);
- chave com lápide não recebe contato (a importação confere e o gatilho da
  0009 é a segunda barreira), e a lápide nova apaga os contatos da chave (o
  outro gatilho da 0009); ``banco.apagar_contatos_da_pessoa`` é o caminho do
  expurgo de quem não tem lápide;
- o contato só sai daqui para o HubSpot, na abordagem
  (``hubspot.abordagem``). Relatório, planilha, status e log levam só
  contagens, e a saída passa por ``higiene.higienizar``.
"""

from __future__ import annotations

import re
from dataclasses import dataclass

from motim_crawler.banco import Conexao
from motim_crawler.chave import TIPO_CHAVE_FORTE

TIPO_EMAIL = "email"
TIPO_TELEFONE = "telefone"

ORIGEM_CONEXOES = "export_gaba_conexoes"
ORIGEM_MENSAGENS = "export_gaba_mensagens"
ORIGEM_FONTE_PUBLICA = "fonte_publica"

# Forma simples: parte local e domínio sem espaço, um @, domínio com ponto e
# terminação de letras. Não confere se a caixa existe.
_EMAIL = re.compile(
    r"[a-z0-9_%+\-]+(?:\.[a-z0-9_%+\-]+)*@[a-z0-9](?:[a-z0-9\-]*[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9\-]*[a-z0-9])?)*"
    r"\.[a-z]{2,}"
)
TAMANHO_MAXIMO_EMAIL = 254


def normalizar_email(valor: str | None) -> str | None:
    """E-mail em minúsculas, sem espaço nas pontas, ou None se a forma não fecha."""
    if not valor:
        return None
    limpo = valor.strip().lower()
    if not limpo or len(limpo) > TAMANHO_MAXIMO_EMAIL or not _EMAIL.fullmatch(limpo):
        return None
    return limpo


@dataclass(frozen=True)
class ContatoDaPessoa:
    """O e-mail e o telefone mais recentes da pessoa, para o HubSpot. Fora do repr de propósito."""

    email: str | None
    telefone: str | None

    def __repr__(self) -> str:
        return (f"ContatoDaPessoa(email={'sim' if self.email else 'não'}, "
                f"telefone={'sim' if self.telefone else 'não'})")


def gravar(conn: Conexao, chave: str, tipo: str, valor: str, origem: str, visto_em: str,
           rodada_id: int | None) -> bool:
    """Grava o contato da chave forte. True se é novo; repetido só avança a data (nunca recua)."""
    existente = conn.execute(
        "SELECT id FROM contatos_pessoa WHERE tipo_chave = ? AND chave = ? AND tipo = ? AND valor = ?",
        (TIPO_CHAVE_FORTE, chave, tipo, valor)).fetchone()
    if existente is not None:
        conn.execute(
            "UPDATE contatos_pessoa SET rodada_id = CASE WHEN ? > visto_em THEN ? ELSE rodada_id END, "
            "visto_em = CASE WHEN ? > visto_em THEN ? ELSE visto_em END WHERE id = ?",
            (visto_em, rodada_id, visto_em, visto_em, existente[0]))
        return False
    conn.execute(
        "INSERT INTO contatos_pessoa (tipo_chave, chave, tipo, valor, origem, visto_em, rodada_id) "
        "VALUES (?, ?, ?, ?, ?, ?, ?)",
        (TIPO_CHAVE_FORTE, chave, tipo, valor, origem, visto_em, rodada_id))
    return True


def ultimo_visto(conn: Conexao, origem: str) -> str | None:
    """A data mais nova em que a origem mostrou algum contato (o último export lido)."""
    linha = conn.execute("SELECT max(visto_em) FROM contatos_pessoa WHERE origem = ?", (origem,)).fetchone()
    return linha[0] if linha else None


def apagar_ausentes_do_export(conn: Conexao, data_export: str) -> int:
    """Apaga o e-mail do export de conexões que não veio no export completo de ``data_export``.

    O export é o conjunto inteiro: quem tirou a permissão do e-mail, trocou de
    e-mail ou deixou de ser conexão some com o export novo. Chamar depois de
    gravar todos os e-mails do export.
    """
    return conn.execute("DELETE FROM contatos_pessoa WHERE origem = ? AND visto_em < ?",
                        (ORIGEM_CONEXOES, data_export)).rowcount


def chave_na_base(conn: Conexao, chave: str) -> bool:
    """A chave é de uma conexão valendo (relações conhecidas) ou de alguém do banco (identificadores)."""
    return conn.execute(
        "SELECT 1 FROM relacoes_conhecidas WHERE tipo_chave = ? AND chave = ? AND ausente_desde IS NULL "
        "UNION ALL SELECT 1 FROM identificadores WHERE tipo = ? AND valor = ? LIMIT 1",
        (TIPO_CHAVE_FORTE, chave, TIPO_CHAVE_FORTE, chave)).fetchone() is not None


def da_pessoa(conn: Conexao, pessoa_id: int) -> ContatoDaPessoa:
    """O contato mais recente de cada tipo, por todas as chaves fortes da pessoa (atuais e antigas)."""
    def mais_recente(tipo: str) -> str | None:
        linha = conn.execute(
            "SELECT c.valor FROM contatos_pessoa c JOIN identificadores i "
            "ON i.tipo = c.tipo_chave AND i.valor = c.chave "
            "WHERE i.pessoa_id = ? AND c.tipo = ? ORDER BY c.visto_em DESC, c.id DESC LIMIT 1",
            (pessoa_id, tipo)).fetchone()
        return linha[0] if linha else None

    return ContatoDaPessoa(mais_recente(TIPO_EMAIL), mais_recente(TIPO_TELEFONE))


def contar(conn: Conexao) -> dict[str, int]:
    """Quantos contatos guardados por tipo. Só números."""
    contagem = {TIPO_EMAIL: 0, TIPO_TELEFONE: 0}
    for tipo, n in conn.execute("SELECT tipo, count(*) FROM contatos_pessoa GROUP BY tipo"):
        contagem[tipo] = int(n)
    return contagem
