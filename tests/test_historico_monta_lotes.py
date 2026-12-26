"""O endereço do perfil nos lotes do histórico de abordagens (banco_central/cargas/historico/monta_lotes.py).

Dados inventados. Alguns cadastros de origem trazem o endereço repetido
(/in/https://www.linkedin.com/in/<nome>): o lote tem de sair com o nome, em todas as fontes."""
import csv
import importlib.util
import json
from pathlib import Path

import pytest

CAMINHO = Path(__file__).resolve().parents[1] / "banco_central/cargas/historico/monta_lotes.py"
spec = importlib.util.spec_from_file_location("monta_lotes", CAMINHO)
monta_lotes = importlib.util.module_from_spec(spec)
spec.loader.exec_module(monta_lotes)

BASE = "https://www.linkedin.com/in/"
CASOS = [
    ("https://www.linkedin.com/in/ana-lima", BASE + "ana-lima"),
    ("http://br.linkedin.com/in/ana-lima/", BASE + "ana-lima"),
    ("linkedin.com/in/ana-lima/pt?trk=x#y", BASE + "ana-lima"),
    ("http://www.linkedin.com/in/http://www.linkedin.com/in/ana-lima", BASE + "ana-lima"),
    ("http://www.linkedin.com/in/https://www.linkedin.com/in/ana-lima/en?u=/in/outra", BASE + "ana-lima"),
    ("http://www.linkedin.com/in/www.linkedin.com/in/ana-lima", BASE + "ana-lima"),
    # repetido e cortado no meio, endereço antigo, outra página e vazio: sem perfil
    ("http://www.linkedin.com/in/https://www.linkedin.com/", None),
    ("http://www.linkedin.com/in/www.linkedin.com/in/", None),
    ("https://www.linkedin.com/pub/ana-lima/1/2/3", None),
    ("https://www.linkedin.com/company/empresa-a", None),
    ("", None),
    (None, None),
]
REPETIDO = "http://www.linkedin.com/in/https://www.linkedin.com/in/ana-lima/"


@pytest.mark.parametrize("texto,esperado", CASOS)
def test_perfil_linkedin(texto, esperado):
    assert monta_lotes.perfil_linkedin(texto) == esperado


def grava_csv(caminho, linhas, delimitador=",", codificacao="utf-8"):
    with open(caminho, "w", encoding=codificacao, newline="") as f:
        w = csv.DictWriter(f, fieldnames=list(linhas[0]), delimiter=delimitador)
        w.writeheader()
        w.writerows(linhas)


def perfil_do_lote(saida, fonte):
    contatos = json.loads((saida / f"{fonte}_001.json").read_text(encoding="utf-8"))["contatos"]
    assert len(contatos) == 1
    return contatos[0]["linkedin"]


def test_lote_da_rd_station(tmp_path):
    grava_csv(tmp_path / "leads.csv", [{
        "Email": "ana@empresa-a.com.br", "Linkedin": REPETIDO, "Base legal para comunicação": "Recusado",
        "Status para comunicação por email": "false", "Tags": "", "Data de criação": "", "Data da primeira conversão": "",
        "Empresa": "Empresa A", "Website": "", "site da empresa": ""}], "\t", "utf-16")
    grava_csv(tmp_path / "envios.csv", [{"data_envio": "2026-01-10", "enviados": "10"}], ";")
    monta_lotes.rd(str(tmp_path / "leads.csv"), str(tmp_path / "envios.csv"), str(tmp_path / "saida"))
    assert perfil_do_lote(tmp_path / "saida", "rd_station") == BASE + "ana-lima"


def test_lote_do_hubspot(tmp_path):
    (tmp_path / "optout.jsonl").write_text(
        json.dumps({"id": 1, "email": "ana@empresa-a.com.br", "linkedin": REPETIDO}) + "\n", encoding="utf-8")
    monta_lotes.hubspot(str(tmp_path), str(tmp_path / "saida"))
    assert perfil_do_lote(tmp_path / "saida", "hubspot") == BASE + "ana-lima"


def test_lote_do_apollo(tmp_path):
    (tmp_path / "sequencias.json").write_text("[]", encoding="utf-8")
    (tmp_path / "contatos.jsonl").write_text(
        json.dumps({"id": "c1", "email": "ana@empresa-a.com.br", "linkedin_url": REPETIDO, "email_unsubscribed": True}) + "\n",
        encoding="utf-8")
    monta_lotes.apollo(str(tmp_path), str(tmp_path / "saida"))
    assert perfil_do_lote(tmp_path / "saida", "apollo") == BASE + "ana-lima"


def test_lote_do_pipedrive(tmp_path):
    grava_csv(tmp_path / "activities-1.csv", [{
        "ID da pessoa de contato": "7", "Concluído": "Concluído", "Tipo": "Chamada", "Data e hora de conclusão": "2025-03-01 10:00:00"}])
    grava_csv(tmp_path / "people-1.csv", [{
        "ID": "7", "ID da organização": "", "Organização": "Empresa A", "👤 Linkedin": REPETIDO, "Último e-mail enviado": "",
        "E-mail - Trabalho": "ana@empresa-a.com.br", "E-mail - Residencial": "", "E-mail - Outros": ""}])
    grava_csv(tmp_path / "organizations-1.csv", [{"ID": "1", "Nome": "Empresa A"}])
    grava_csv(tmp_path / "deals-1.csv", [{"ID": "1", "Negócio criado em": "2025-01-01", "ID da pessoa de contato": ""}])
    grava_csv(tmp_path / "deal_participants-1.csv", [{"Participante ID": "", "Negócio ID": ""}])
    monta_lotes.pipedrive(str(tmp_path), str(tmp_path / "saida"))
    assert perfil_do_lote(tmp_path / "saida", "pipedrive") == BASE + "ana-lima"
