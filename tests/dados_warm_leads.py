"""CSVs sintéticos no formato do guia dos warm leads (35 colunas, ``;``, UTF-8 com BOM).

Nenhum nome real: as empresas são "Empresa Sintética N" e os cargos aparecem
sem nome, como no guia.
"""

from __future__ import annotations

import csv
import io
from pathlib import Path

from dados_importadores import CONFIG_REAL
from motim_crawler.importadores.warm_leads import COLUNAS


def linha(empresa: str, *, prioridade: str = "P2", por_onde_entrar: str = "Head de Marketing (2º grau) como entrada",
          viu: str = "não", inbox: str = "0", gatilhos: str = "Nada encontrado nos últimos 90 dias",
          postou: str = "não", marketing: str = "sim", n1: int = 0, n2: int = 1, n3: int = 0,
          cargos: str = "Head de Marketing (2º grau, 1 ano no cargo, 10 em comum)", ordem: int = 1,
          situacao: str = "nunca trabalhada", data: str = "15/11/2026") -> dict[str, str]:
    valores = {c: "" for c in COLUNAS}
    valores.update({
        "ordem": str(ordem), "empresa": empresa, "prioridade": prioridade, "situacao_no_funil": situacao,
        "data_levantamento": data, "encontrada": "Sim", "setor_linkedin": "Serviços", "funcionarios": "120",
        "n_decisores": str(n1 + n2 + n3), "n_1o_grau": str(n1), "n_2o_grau": str(n2), "n_3o_ou_fora": str(n3),
        "cargos_decisores": cargos, "fundador_ou_ceo": "CEO (2º grau, 30 em comum)", "conexoes_em_comum_max": "30",
        "caminho_apresentacao": "CFO em 1º grau pode apresentar", "decisor_novo_12m": "não",
        "decisor_postou_30d": postou, "pr_ou_comunicacao_dedicada": "não", "marketing_acima_de_analista": marketing,
        "executivo_novo_90d": "não", "gatilhos": gatilhos, "viu_perfil_ceo_90d": viu, "conta_salva": "não",
        "historico_inbox": inbox, "por_onde_entrar": por_onde_entrar,
    })
    return valores


def csv_warm(linhas: list[dict[str, str]], *, colunas: tuple[str, ...] = COLUNAS, bom: bool = True) -> bytes:
    buffer = io.StringIO()
    escritor = csv.DictWriter(buffer, fieldnames=list(colunas), delimiter=";", lineterminator="\n",
                              extrasaction="ignore")
    escritor.writeheader()
    escritor.writerows(linhas)
    dados = buffer.getvalue().encode("utf-8")
    return (b"\xef\xbb\xbf" + dados) if bom else dados


def escrever(pasta: Path, nome: str, linhas: list[dict[str, str]], **kw) -> Path:
    caminho = pasta / nome
    caminho.write_bytes(csv_warm(linhas, **kw))
    return caminho


def config_com_piso(pasta: Path, piso: int = 1, fracao: str = "0.8") -> Path:
    """O config real com o piso e a fração dos warm leads trocados (os testes têm poucas linhas)."""
    texto = CONFIG_REAL.read_text(encoding="utf-8")
    inicio = texto.index("[warm_leads]")
    fim = texto.index("[cvm]")
    secao = ("[warm_leads]\npiso_linhas = %d\nfracao_minima_anterior = %s\nlimite_linhas_sujas = 0.005\n\n"
             % (piso, fracao))
    destino = pasta / "importadores.toml"
    destino.write_text(texto[:inicio] + secao + texto[fim:], encoding="utf-8")
    return destino


# Uma base pequena com cada rótulo do guia.
def base_com_rotulos() -> list[dict[str, str]]:
    return [
        linha("Empresa Sintética Venda", prioridade="P1"),
        linha("Empresa Sintética Cliente", por_onde_entrar="CLIENTE ATIVO: quem decide é a Head de Marketing"),
        linha("Empresa Sintética Grupo", por_onde_entrar="GRUPO CLIENTE: outra marca do grupo é cliente"),
        linha("Empresa Sintética Ex", prioridade="P3", por_onde_entrar="EX-CLIENTE: reativação pela Head de Marketing"),
        linha("Empresa Sintética Parceira", por_onde_entrar="POSSÍVEL PARCEIRA: agência de comunicação"),
        linha("Empresa Sintética Dúvida", por_onde_entrar="A CONFIRMAR: confirmar com a operação"),
        linha("Clube Sintético", por_onde_entrar="FORA DA LISTA: clube, não é empresa privada"),
    ]
