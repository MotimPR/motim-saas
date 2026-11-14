"""Fixtures sintéticas no formato real dos dois conjuntos. Nenhum nome real.

Os e-mails usam o domínio reservado ``.invalid`` e os CNPJs e CPFs são
sequências fictícias, só para provar que nunca entram no banco.
"""

from __future__ import annotations

from pathlib import Path

RAIZ = Path(__file__).resolve().parents[1]
CONFIG_REAL = RAIZ / "config" / "importadores.toml"

# Avisos que o LinkedIn põe antes do cabeçalho do Connections.csv.
AVISO_CONNECTIONS = (
    "Notes:\n"
    '"When exporting your connection data, you may notice that some of the email addresses are missing. '
    "You will only see email addresses for connections who have allowed their connections to see or download "
    'their email address using this setting https://www.linkedin.com/psettings/privacy/email."\n'
    "\n"
)
CABECALHO_CONNECTIONS = "First Name,Last Name,URL,Email Address,Company,Position,Connected On"


def linha_conexao(primeiro: str, sobrenome: str, slug: str | None, empresa: str = "Empresa Fictícia",
                  cargo: str = "Analista de Teste", data: str = "10 Nov 2026", email: str | None = None) -> str:
    url = f"https://www.linkedin.com/in/{slug}" if slug else ""
    email = email if email is not None else f"{(slug or 'sem-url')}@exemplo.invalid"
    campos = [primeiro, sobrenome, url, email, empresa, cargo, data]
    return ",".join(f'"{c}"' if "," in c else c for c in campos)


def conexoes_sinteticas(n: int, inicio: int = 0) -> list[str]:
    return [linha_conexao(f"Pessoa{i}", "Sintética", f"pessoa-sintetica-{i}", empresa=f"Empresa Fictícia {i % 7}")
            for i in range(inicio, inicio + n)]


def csv_connections(linhas: list[str], *, bom: bool = False, aviso: bool = True,
                    cabecalho: str = CABECALHO_CONNECTIONS) -> bytes:
    texto = (AVISO_CONNECTIONS if aviso else "") + cabecalho + "\n" + "\n".join(linhas) + "\n"
    dados = texto.encode("utf-8")
    return (b"\xef\xbb\xbf" + dados) if bom else dados


COLUNAS_CVM = [
    "CNPJ_Companhia", "Data_Referencia", "Versao", "ID_Documento", "Nome_Companhia", "Nome", "CPF",
    "Data_Nascimento", "Orgao_Administracao", "Cargo_Eletivo_Ocupado", "Complemento_Cargo_Eletivo_Ocupado",
    "Data_Eleicao", "Experiencia_Profissional",
]
CPF_SENTINELA = "999.888.777-66"
NASCIMENTO_SENTINELA = "1901-02-03"


def linha_cvm(nome: str, formacao: str, *, cnpj: str = "11.111.111/0001-11", empresa: str = "Companhia Fictícia S.A.",
              cargo: str = "22 - Conselho de Administração (Efetivo)", orgao: str = "Conselho de Administração",
              versao: str = "1", documento: str = "90001", referencia: str = "2026-01-01",
              complemento: str = "", eleicao: str = "2026-04-30") -> list[str]:
    return [cnpj, referencia, versao, documento, empresa, nome, CPF_SENTINELA, NASCIMENTO_SENTINELA, orgao, cargo,
            complemento, eleicao, formacao]


def administradores_sinteticos(n: int, inicio: int = 0) -> list[list[str]]:
    """Administradores sem âncora (formação em outra escola)."""
    return [linha_cvm(f"Administrador{i} Fictício da Silva", "Graduado em Engenharia pela Escola Fictícia.",
                      cnpj=f"22.222.222/0001-{i % 90 + 10}", empresa=f"Companhia Fictícia {i % 90}")
            for i in range(inicio, inicio + n)]


def csv_cvm(linhas: list[list[str]], *, encoding: str = "latin-1", colunas: list[str] | None = None) -> bytes:
    colunas = colunas or COLUNAS_CVM

    def celula(valor: str) -> str:
        return f'"{valor}"' if any(c in valor for c in ';"\n') else valor

    texto = ";".join(colunas) + "\n" + "\n".join(";".join(celula(v) for v in linha) for linha in linhas) + "\n"
    return texto.encode(encoding)


def config_teste(destino: Path, *, piso: int = 3, limite_sujas: float | None = None) -> Path:
    """Cópia do config real com o piso baixo, para fixture pequena."""
    texto = CONFIG_REAL.read_text(encoding="utf-8").replace("piso_linhas = 100", f"piso_linhas = {piso}")
    if limite_sujas is not None:
        texto = texto.replace("limite_linhas_sujas = 0.005", f"limite_linhas_sujas = {limite_sujas}")
    destino.write_text(texto, encoding="utf-8")
    return destino
