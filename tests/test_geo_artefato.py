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


def _par(pasta: Path, nome: str) -> tuple[str, str, str]:
    gpg, casa = _gpg(), artefato._pasta_para_gpg(str(pasta))
    pasta.mkdir(parents=True)
    base = [gpg, "--homedir", casa, "--batch", "--pinentry-mode", "loopback", "--passphrase", ""]
    subprocess.run([*base, "--quick-gen-key", nome, "future-default", "default", "never"], check=True,
                   capture_output=True)
    publica = subprocess.run([*base, "--armor", "--export"], check=True, capture_output=True).stdout.decode()
    privada = subprocess.run([*base, "--armor", "--export-secret-keys"], check=True, capture_output=True).stdout.decode()
    colunas = subprocess.run([*base, "--with-colons", "--list-keys"], check=True, capture_output=True).stdout.decode()
    impressao = next(l.split(":")[9] for l in colunas.splitlines() if l.startswith("fpr:"))
    subprocess.run([shutil.which("gpgconf") or "gpgconf", "--homedir", casa, "--kill", "all"], capture_output=True)
    return publica, privada, impressao


@pytest.fixture(scope="module")
def chaves(tmp_path_factory):
    pasta = tmp_path_factory.mktemp("chaves")
    return {"certa": _par(pasta / "certa", "geo-teste"), "outra": _par(pasta / "outra", "geo-outra")}


def _fixar(arquivo: Path, impressao: str) -> Path:
    arquivo.write_text(f'impressao_digital = "{impressao}"\n', encoding="utf-8")
    return arquivo


@pytest.fixture(autouse=True)
def impressao_da_certa(request, tmp_path, monkeypatch) -> Path:
    """O config/geo-artefato.toml dos testes fixa a chave "certa" (a do repositório fixa a chave de produção)."""
    arquivo = tmp_path / "geo-artefato.toml"
    if "chaves" in request.fixturenames:
        _fixar(arquivo, request.getfixturevalue("chaves")["certa"][2])
    else:
        _fixar(arquivo, "0" * 40)
    monkeypatch.setattr(artefato, "ARQUIVO_IMPRESSAO", arquivo)
    return arquivo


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
    publica, privada, _ = chaves["certa"]
    cifrado = tmp_path / "cifrado" / "geo-rodada.gpg"
    assert _cifrar(dados, cifrado, publica) == SAIDA_OK
    assert TEXTO.encode() not in cifrado.read_bytes()
    # O "Re-run job" do gravar roda numa tentativa nova: a tentativa pode ser outra, a execução não.
    codigo, _ = _decifrar(cifrado, tmp_path / "volta", privada, GITHUB_RUN_ATTEMPT="2")
    assert codigo == SAIDA_OK
    for nome in ("2026-12-17.jsonl", "2026-12-17.falhas.jsonl"):
        assert (tmp_path / "volta" / "rodadas" / nome).read_bytes() == (dados / "rodadas" / nome).read_bytes()
    assert sorted(p.name for p in (tmp_path / "volta" / "rodadas").iterdir()) == [
        "2026-12-17.falhas.jsonl", "2026-12-17.jsonl"]


def test_o_gpg_nao_herda_as_chaves_do_ambiente(chaves, dados, tmp_path, monkeypatch):
    publica, privada, _ = chaves["certa"]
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
    publica, privada, _ = chaves["certa"]
    cifrado = tmp_path / "geo-rodada.gpg"
    assert _cifrar(dados, cifrado, publica) == SAIDA_OK
    bytes_ = bytearray(cifrado.read_bytes())
    bytes_[-30] ^= 0x01
    cifrado.write_bytes(bytes(bytes_))
    codigo, _ = _decifrar(cifrado, tmp_path / "volta", privada)
    assert codigo == SAIDA_FALHA and not (tmp_path / "volta").exists()


def test_cifrado_para_outra_chave_e_recusado(chaves, dados, tmp_path, impressao_da_certa):
    cifrado = tmp_path / "geo-rodada.gpg"
    # Só para produzir o artefato cifrado para a outra: a impressão fixada passa a ser a dela.
    _fixar(impressao_da_certa, chaves["outra"][2])
    assert _cifrar(dados, cifrado, chaves["outra"][0]) == SAIDA_OK
    codigo, _ = _decifrar(cifrado, tmp_path / "volta", chaves["certa"][1])
    assert codigo == SAIDA_FALHA and not (tmp_path / "volta").exists()


@pytest.mark.parametrize("campo, valor", [("GITHUB_RUN_ID", "4343"), ("GITHUB_SHA", "b" * 40)])
def test_pacote_de_outra_execucao_e_recusado(chaves, dados, tmp_path, campo, valor):
    publica, privada, _ = chaves["certa"]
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


# ---------------------------------------------------------------------------------------------------------------------
# A impressão digital fixada no repositório (MOT-433)


def test_chave_publica_trocada_na_variavel_e_recusada_sem_cifrar(chaves, dados, tmp_path):
    # Quem edita a variável troca a chave pela dele: a rodada do dia sairia num artefato público que ele abre.
    cifrado = tmp_path / "cifrado" / "geo-rodada.gpg"
    codigo, texto = _rodar("cifrar", "--dados", str(dados), "--saida", str(cifrado),
                           ambiente={**EXECUCAO, "GEO_ARTEFATO_CHAVE_PUBLICA": chaves["outra"][0]})
    assert codigo == SAIDA_SEM_CONFIGURAR
    assert "não é a fixada" in texto and chaves["outra"][2] in texto
    assert not cifrado.parent.exists()


def test_a_chave_fixada_cifra(chaves, dados, tmp_path, impressao_da_certa):
    _fixar(impressao_da_certa, chaves["certa"][2])
    assert _cifrar(dados, tmp_path / "x.gpg", chaves["certa"][0]) == SAIDA_OK
    assert artefato.impressao_fixada(impressao_da_certa) == chaves["certa"][2]


@pytest.mark.parametrize("conteudo", [None, "", "impressao_digital = 3\n", 'impressao_digital = "ABC"\n',
                                      'impressao_digital = "' + "g" * 40 + '"\n',
                                      'impressao_digital = "' + "a" * 40 + '"\n', "isto não é toml"])
def test_impressao_fixada_ausente_ou_fora_do_formato_nao_cifra(chaves, dados, tmp_path, impressao_da_certa, conteudo):
    if conteudo is None:
        impressao_da_certa.unlink()
    else:
        impressao_da_certa.write_text(conteudo, encoding="utf-8")
    cifrado = tmp_path / "cifrado" / "geo-rodada.gpg"
    codigo, texto = _rodar("cifrar", "--dados", str(dados), "--saida", str(cifrado),
                           ambiente={**EXECUCAO, "GEO_ARTEFATO_CHAVE_PUBLICA": chaves["certa"][0]})
    assert codigo == SAIDA_SEM_CONFIGURAR
    # O motivo certo: o arquivo, e não uma chave "diferente" de uma impressão inventada.
    esperado = "ausente ou ilegível" if conteudo in (None, "isto não é toml") else "fora do formato"
    assert esperado in texto and "não é a fixada" not in texto
    assert not cifrado.parent.exists()


def test_o_repositorio_fixa_a_chave_de_producao():
    # A do par gerado em 17/12/2026 pelo gerar_chave_artefato.ps1 (MOT-418, PR B), e o arquivo fica fora de config/geo/,
    # que é a pasta dos pools e entra na conferência do cálculo do painel.
    arquivo = Path(__file__).resolve().parents[1] / "config" / "geo-artefato.toml"
    assert artefato.impressao_fixada(arquivo) == "23880D54CF83FFA8A55CA569142296AFACA0E3AB"


# conferir-chave: a mesma conferência ANTES da rodada paga (revisão da #106, achado 40)


def test_conferir_chave_aceita_a_fixada_sem_o_ambiente_do_actions(chaves, tmp_path):
    codigo, texto = _rodar("conferir-chave", ambiente={"GEO_ARTEFATO_CHAVE_PUBLICA": chaves["certa"][0]})
    assert codigo == SAIDA_OK and chaves["certa"][2] in texto
    assert not list(tmp_path.glob("**/*.gpg"))


def test_conferir_chave_recusa_a_trocada_com_7(chaves):
    codigo, texto = _rodar("conferir-chave", ambiente={"GEO_ARTEFATO_CHAVE_PUBLICA": chaves["outra"][0]})
    assert codigo == SAIDA_SEM_CONFIGURAR
    assert "não é a fixada" in texto and chaves["outra"][2] in texto and "nenhuma IA é chamada" in texto


def test_conferir_chave_sem_a_variavel_ou_sem_o_arquivo_e_7(chaves, impressao_da_certa):
    codigo, texto = _rodar("conferir-chave", ambiente={})
    assert codigo == SAIDA_SEM_CONFIGURAR and "GEO_ARTEFATO_CHAVE_PUBLICA ausente" in texto
    impressao_da_certa.unlink()
    codigo, texto = _rodar("conferir-chave", ambiente={"GEO_ARTEFATO_CHAVE_PUBLICA": chaves["certa"][0]})
    assert codigo == SAIDA_SEM_CONFIGURAR and "ausente ou ilegível" in texto


@pytest.mark.parametrize("variavel", ["duas", "lixo"])
def test_conferir_chave_com_erro_do_gpg_e_1_e_nao_0(chaves, variavel):
    # Revisão da #106, achado 35: o erro do gpg (chave que não importa, variável com duas chaves) não pode virar saída 0
    # e deixar a rodada paga seguir. A "certa" está nas duas: a impressão fixada sozinha não basta para passar.
    chave = chaves["certa"][0] + "\n" + chaves["outra"][0] if variavel == "duas" else "lixo"
    codigo, texto = _rodar("conferir-chave", ambiente={"GEO_ARTEFATO_CHAVE_PUBLICA": chave})
    assert codigo == SAIDA_FALHA
    assert ("exatamente uma chave pública" if variavel == "duas" else "o gpg não importou a chave") in texto
    assert "conferida" not in texto


# A chave fixada que não cifra mais (MOT-454): expirada, revogada, sem subchave de cifra ou com a subchave de cifra
# expirada. Decisão do Felipe (17/12/2026): falhar antes de pagar. As chaves "vencidas" nascem com o relógio do gpg em
# 2020 (--faked-system-time) e duram 1 dia; a revogada usa o certificado que o próprio gpg gera junto com a chave.

_EM_2020 = "--faked-system-time"


def _par_que_nao_cifra(pasta: Path, caso: str) -> tuple[str, str]:
    gpg, casa = _gpg(), artefato._pasta_para_gpg(str(pasta))
    pasta.mkdir(parents=True)
    base = [gpg, "--homedir", casa, "--batch", "--pinentry-mode", "loopback", "--passphrase", ""]

    def rodar(*argumentos: str) -> str:
        return subprocess.run([*base, *argumentos], check=True, capture_output=True).stdout.decode()

    if caso == "expirada":
        rodar(_EM_2020, "20200101T000000!", "--quick-gen-key", caso, "future-default", "default", "1d")
    elif caso == "sem_cifra":
        rodar("--quick-gen-key", caso, "ed25519", "sign", "never")
    elif caso == "subchave_expirada":
        rodar(_EM_2020, "20200101T000000!", "--quick-gen-key", caso, "ed25519", "sign", "never")
    else:
        rodar("--quick-gen-key", caso, "future-default", "default", "never")
    impressao = next(l.split(":")[9] for l in rodar("--with-colons", "--list-keys").splitlines()
                     if l.startswith("fpr:"))
    if caso == "subchave_expirada":
        rodar(_EM_2020, "20200102T000000!", "--quick-add-key", impressao, "cv25519", "encr", "1d")
    if caso == "revogada":
        certificado = (pasta / "openpgp-revocs.d" / f"{impressao}.rev").read_text(encoding="utf-8")
        # O gpg põe ":" no começo da armadura para o certificado não ser importado sem querer.
        subprocess.run([*base, "--import"], input=certificado.replace(":-----BEGIN", "-----BEGIN").encode(),
                       check=True, capture_output=True)
    publica = rodar("--armor", "--export")
    subprocess.run([shutil.which("gpgconf") or "gpgconf", "--homedir", casa, "--kill", "all"], capture_output=True)
    return publica, impressao


CASOS_QUE_NAO_CIFRAM = ("expirada", "revogada", "sem_cifra", "subchave_expirada")


@pytest.fixture(scope="module")
def chaves_que_nao_cifram(tmp_path_factory):
    # Pastas de nome curto: no Windows, o caminho do socket do agente do gpg tem teto, e "subchave_expirada" passava.
    pasta = tmp_path_factory.mktemp("nc")
    return {caso: _par_que_nao_cifra(pasta / str(i), caso) for i, caso in enumerate(CASOS_QUE_NAO_CIFRAM)}


@pytest.mark.parametrize("caso", CASOS_QUE_NAO_CIFRAM)
def test_chave_fixada_que_nao_cifra_para_a_rodada_e_o_cifrar(chaves_que_nao_cifram, caso, dados, tmp_path,
                                                             impressao_da_certa):
    publica, impressao = chaves_que_nao_cifram[caso]
    _fixar(impressao_da_certa, impressao)
    codigo, texto = _rodar("conferir-chave", ambiente={"GEO_ARTEFATO_CHAVE_PUBLICA": publica})
    assert codigo == SAIDA_SEM_CONFIGURAR
    assert "não cifra mais" in texto and "nenhuma IA é chamada" in texto and "conferida" not in texto
    cifrado = tmp_path / "cifrado" / "geo-rodada.gpg"
    assert _cifrar(dados, cifrado, publica) == SAIDA_SEM_CONFIGURAR
    assert not cifrado.parent.exists()


def test_os_textos_citam_o_conferir_chave():
    # MOT-454: a ajuda e os códigos de saída falavam só do cifrar e do decifrar.
    assert "conferir-chave" in artefato._argumentos().description
    codigos = artefato.__doc__.split("Códigos de saída:", 1)[1]
    assert "conferir-chave" in codigos and "não cifra mais" in codigos


def test_lista_do_gpg_vermelha_na_conferencia_da_validade_nao_passa(chaves, monkeypatch):
    # MOT-454: se o gpg não lista a chave na hora de conferir se ela cifra, a conferência para, e não passa calada.
    original, listagens = artefato._rodar_gpg, []

    def rodar_gpg(pasta, argumentos, entrada):
        if "--list-keys" in argumentos:
            listagens.append(1)
            if len(listagens) == 2:  # a 1ª é a da impressão; a 2ª, a da validade
                return subprocess.CompletedProcess(argumentos, 2, b"", b"")
        return original(pasta, argumentos, entrada)

    monkeypatch.setattr(artefato, "_rodar_gpg", rodar_gpg)
    codigo, texto = _rodar("conferir-chave", ambiente={"GEO_ARTEFATO_CHAVE_PUBLICA": chaves["certa"][0]})
    assert len(listagens) == 2
    assert codigo == SAIDA_FALHA and "não listou a chave" in texto and "conferida" not in texto
