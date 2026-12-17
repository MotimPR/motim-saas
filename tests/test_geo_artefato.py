"""O artefato do dia cifrado (MOT-418, PR B): ida e volta com gpg de verdade, e tudo o que tem que ser recusado.

Precisa do gpg. No Linux (o CI e a máquina do Actions) ele é obrigatório: sem ele, o teste falha, e não pula. Em
outro sistema sem gpg, pula. As chaves são geradas aqui, sem senha, numa pasta temporária.
"""

from __future__ import annotations

import io
import json
import shutil
import subprocess
import sys
import tarfile
from pathlib import Path

import pytest

from motim_crawler.geo import artefato
from motim_crawler.geo.artefato import (SAIDA_ARGUMENTO, SAIDA_FALHA, SAIDA_OK, SAIDA_SEM_CONFIGURAR, ErroArtefato,
                                        desempacotar, empacotar, main)

RUN_ID, SHA = "4242", "a" * 40
EXECUCAO = {"GITHUB_RUN_ID": RUN_ID, "GITHUB_RUN_ATTEMPT": "1", "GITHUB_SHA": SHA}
TEXTO = "RESPOSTA-DE-CLIENTE-SINTETICA"


def _gpg() -> str:
    caminho = shutil.which("gpg")
    if caminho is None:
        if sys.platform.startswith("linux"):
            pytest.fail("gpg ausente no Linux: a cifra do artefato não pode ficar sem teste")
        pytest.skip("gpg ausente neste sistema")
    return caminho


def _par(pasta: Path, nome: str) -> tuple[str, str]:
    gpg, casa = _gpg(), artefato._pasta_para_gpg(str(pasta))
    pasta.mkdir(parents=True)
    base = [gpg, "--homedir", casa, "--batch", "--pinentry-mode", "loopback", "--passphrase", ""]
    subprocess.run([*base, "--quick-gen-key", nome, "future-default", "default", "never"], check=True,
                   capture_output=True)
    publica = subprocess.run([*base, "--armor", "--export"], check=True, capture_output=True).stdout.decode()
    privada = subprocess.run([*base, "--armor", "--export-secret-keys"], check=True, capture_output=True).stdout.decode()
    subprocess.run([shutil.which("gpgconf") or "gpgconf", "--homedir", casa, "--kill", "all"], capture_output=True)
    return publica, privada


@pytest.fixture(scope="module")
def chaves(tmp_path_factory):
    pasta = tmp_path_factory.mktemp("chaves")
    return {"certa": _par(pasta / "certa", "geo-teste"), "outra": _par(pasta / "outra", "geo-outra")}


@pytest.fixture
def dados(tmp_path) -> Path:
    rodadas = tmp_path / "saida_geo" / "rodadas"
    rodadas.mkdir(parents=True)
    (rodadas / "2026-12-17.jsonl").write_text(json.dumps({"texto": TEXTO}) + "\n", encoding="utf-8")
    (rodadas / "2026-12-17.falhas.jsonl").write_text('{"desfecho":"erro"}\n', encoding="utf-8")
    return tmp_path / "saida_geo"


def _rodar(*argumentos: str, ambiente: dict) -> tuple[int, str]:
    saida, erro = io.StringIO(), io.StringIO()
    codigo = main(list(argumentos), ambiente=ambiente, saida=saida, erro=erro)
    texto = saida.getvalue() + erro.getvalue()
    assert TEXTO not in texto and "PRIVATE KEY" not in texto
    return codigo, texto


def _cifrar(dados: Path, destino: Path, publica: str, **extra) -> int:
    return _rodar("cifrar", "--dados", str(dados), "--saida", str(destino),
                  ambiente={**EXECUCAO, "GEO_ARTEFATO_CHAVE_PUBLICA": publica, **extra})[0]


def _decifrar(arquivo: Path, destino: Path, privada: str, **extra) -> tuple[int, str]:
    return _rodar("decifrar", "--arquivo", str(arquivo), "--destino", str(destino),
                  ambiente={**EXECUCAO, "GEO_ARTEFATO_CHAVE_PRIVADA": privada, **extra})


def test_ida_e_volta(chaves, dados, tmp_path):
    publica, privada = chaves["certa"]
    cifrado = tmp_path / "cifrado" / "geo-rodada.gpg"
    assert _cifrar(dados, cifrado, publica) == SAIDA_OK
    assert TEXTO.encode() not in cifrado.read_bytes()
    # O Re-run failed jobs do gravar roda numa tentativa nova: a tentativa pode ser outra, a execução não.
    codigo, _ = _decifrar(cifrado, tmp_path / "volta", privada, GITHUB_RUN_ATTEMPT="2")
    assert codigo == SAIDA_OK
    for nome in ("2026-12-17.jsonl", "2026-12-17.falhas.jsonl"):
        assert (tmp_path / "volta" / "rodadas" / nome).read_bytes() == (dados / "rodadas" / nome).read_bytes()
    assert sorted(p.name for p in (tmp_path / "volta" / "rodadas").iterdir()) == [
        "2026-12-17.falhas.jsonl", "2026-12-17.jsonl"]


def test_o_gpg_nao_herda_as_chaves_do_ambiente(chaves, dados, tmp_path, monkeypatch):
    publica, privada = chaves["certa"]
    cifrado = tmp_path / "cifrado" / "geo-rodada.gpg"
    assert _cifrar(dados, cifrado, publica) == SAIDA_OK
    monkeypatch.setenv("GEO_ARTEFATO_CHAVE_PRIVADA", privada)
    vistos = []
    original = subprocess.run

    def espia(comando, *args, **kwargs):
        vistos.append(kwargs.get("env"))
        return original(comando, *args, **kwargs)

    monkeypatch.setattr(artefato.subprocess, "run", espia)
    artefato.abrir(cifrado, privada)
    ambientes = [a for a in vistos if a is not None]
    assert ambientes and all(not any(k.startswith("GEO_ARTEFATO_CHAVE") for k in a) for a in ambientes)


def test_sem_a_chave_nada_sai(dados, tmp_path):
    cifrado = tmp_path / "cifrado" / "geo-rodada.gpg"
    assert _cifrar(dados, cifrado, "") == SAIDA_SEM_CONFIGURAR
    assert not cifrado.parent.exists()
    codigo, _ = _decifrar(cifrado, tmp_path / "volta", "")
    assert codigo == SAIDA_SEM_CONFIGURAR and not (tmp_path / "volta").exists()


def test_sem_o_ambiente_do_actions_nada_sai(chaves, dados, tmp_path):
    cifrado = tmp_path / "cifrado" / "geo-rodada.gpg"
    assert _cifrar(dados, cifrado, chaves["certa"][0], GITHUB_RUN_ID="") == SAIDA_SEM_CONFIGURAR
    assert _cifrar(dados, cifrado, chaves["certa"][0], GITHUB_SHA="abc") == SAIDA_SEM_CONFIGURAR
    assert not cifrado.parent.exists()


def test_saida_tem_que_ser_gpg(chaves, dados, tmp_path):
    assert _cifrar(dados, tmp_path / "geo-rodada.tar", chaves["certa"][0]) == SAIDA_ARGUMENTO


def test_variavel_com_duas_chaves_e_recusada(chaves, dados, tmp_path):
    duas = chaves["certa"][0] + "\n" + chaves["outra"][0]
    assert _cifrar(dados, tmp_path / "x.gpg", duas) == SAIDA_FALHA
    assert not (tmp_path / "x.gpg").exists()


def test_artefato_adulterado_e_recusado(chaves, dados, tmp_path):
    publica, privada = chaves["certa"]
    cifrado = tmp_path / "geo-rodada.gpg"
    assert _cifrar(dados, cifrado, publica) == SAIDA_OK
    bytes_ = bytearray(cifrado.read_bytes())
    bytes_[-30] ^= 0x01
    cifrado.write_bytes(bytes(bytes_))
    codigo, _ = _decifrar(cifrado, tmp_path / "volta", privada)
    assert codigo == SAIDA_FALHA and not (tmp_path / "volta").exists()


def test_cifrado_para_outra_chave_e_recusado(chaves, dados, tmp_path):
    cifrado = tmp_path / "geo-rodada.gpg"
    assert _cifrar(dados, cifrado, chaves["outra"][0]) == SAIDA_OK
    codigo, _ = _decifrar(cifrado, tmp_path / "volta", chaves["certa"][1])
    assert codigo == SAIDA_FALHA and not (tmp_path / "volta").exists()


@pytest.mark.parametrize("campo, valor", [("GITHUB_RUN_ID", "4343"), ("GITHUB_SHA", "b" * 40)])
def test_pacote_de_outra_execucao_e_recusado(chaves, dados, tmp_path, campo, valor):
    publica, privada = chaves["certa"]
    cifrado = tmp_path / "geo-rodada.gpg"
    assert _cifrar(dados, cifrado, publica, **{campo: valor}) == SAIDA_OK
    codigo, texto = _decifrar(cifrado, tmp_path / "volta", privada)
    assert codigo == SAIDA_FALHA and "não é desta execução" in texto
    assert not (tmp_path / "volta" / "rodadas").exists()


def test_pacote_sem_cifra_e_recusado(chaves, dados, tmp_path):
    # Um pacote OpenPGP literal (sem cifra), que o --decrypt do gpg "abriria" com código 0.
    gpg = _gpg()
    pacote = empacotar(dados, {"run_id": RUN_ID, "run_attempt": "1", "sha": SHA})
    casa = tmp_path / "casa"
    casa.mkdir()
    literal = subprocess.run([gpg, "--homedir", artefato._pasta_para_gpg(str(casa)), "--batch", "--store"],
                             input=pacote, check=True, capture_output=True).stdout
    subprocess.run([shutil.which("gpgconf") or "gpgconf", "--homedir", artefato._pasta_para_gpg(str(casa)), "--kill",
                    "all"], capture_output=True)
    arquivo = tmp_path / "literal.gpg"
    arquivo.write_bytes(literal)
    codigo, _ = _decifrar(arquivo, tmp_path / "volta", chaves["certa"][1])
    assert codigo == SAIDA_FALHA and not (tmp_path / "volta").exists()


def _tar(*membros: tuple[tarfile.TarInfo, bytes]) -> bytes:
    memoria = io.BytesIO()
    with tarfile.open(fileobj=memoria, mode="w:gz") as tar:
        for info, conteudo in membros:
            info.size = len(conteudo)
            tar.addfile(info, io.BytesIO(conteudo))
    return memoria.getvalue()


def _arquivo(nome: str, conteudo: bytes = b"{}\n") -> tuple[tarfile.TarInfo, bytes]:
    return tarfile.TarInfo(nome), conteudo


EXEC_OK = _arquivo("execucao.json", json.dumps({"run_id": RUN_ID, "run_attempt": "1", "sha": SHA}).encode())
ESPERADO = {"run_id": RUN_ID, "run_attempt": "1", "sha": SHA}


@pytest.mark.parametrize("membro", [
    _arquivo("../fora.jsonl"),
    _arquivo("rodadas/../../fora.jsonl"),
    _arquivo("/abs/2026-12-17.jsonl"),
    _arquivo("rodadas/nome-invalido.jsonl"),
    _arquivo("rodadas/2026-12-17.txt"),
    _arquivo("rodadas/sub/2026-12-17.jsonl"),
    _arquivo("outra.json"),
    _arquivo("rodadas/2026-12-16\n.jsonl"),
])
def test_tar_com_nome_fora_do_formato_e_recusado(tmp_path, membro):
    with pytest.raises(ErroArtefato):
        desempacotar(_tar(EXEC_OK, _arquivo("rodadas/2026-12-17.jsonl"), membro), ESPERADO, tmp_path)
    assert not (tmp_path / "rodadas").exists() and not (tmp_path.parent / "fora.jsonl").exists()


def test_tar_com_link_ou_repeticao_e_recusado(tmp_path):
    link = tarfile.TarInfo("rodadas/2026-12-18.jsonl")
    link.type, link.linkname = tarfile.SYMTYPE, "/etc/passwd"
    for extra in [(link, b""), _arquivo("rodadas/2026-12-17.jsonl")]:
        with pytest.raises(ErroArtefato):
            desempacotar(_tar(EXEC_OK, _arquivo("rodadas/2026-12-17.jsonl"), extra), ESPERADO, tmp_path)
    assert not (tmp_path / "rodadas").exists()


def test_tar_sem_execucao_ou_sem_rodada_e_recusado(tmp_path):
    with pytest.raises(ErroArtefato):
        desempacotar(_tar(_arquivo("rodadas/2026-12-17.jsonl")), ESPERADO, tmp_path)
    with pytest.raises(ErroArtefato):
        desempacotar(_tar(EXEC_OK), ESPERADO, tmp_path)
    with pytest.raises(ErroArtefato):
        desempacotar(b"isto nao e um tar", ESPERADO, tmp_path)


def test_tar_acima_do_teto_e_recusado(tmp_path, monkeypatch):
    monkeypatch.setattr(artefato, "TETO_BYTES", 10)
    with pytest.raises(ErroArtefato):
        desempacotar(_tar(EXEC_OK, _arquivo("rodadas/2026-12-17.jsonl", b"x" * 50)), ESPERADO, tmp_path)


def test_empacotar_sem_rodada_ou_com_nome_invalido(tmp_path):
    with pytest.raises(ErroArtefato):
        empacotar(tmp_path, ESPERADO)
    (tmp_path / "rodadas").mkdir()
    (tmp_path / "rodadas" / "x.jsonl").write_text("{}\n", encoding="utf-8")
    with pytest.raises(ErroArtefato):
        empacotar(tmp_path, ESPERADO)
