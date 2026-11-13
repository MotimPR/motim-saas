import os

import pytest

from motim_crawler.arquivos import escrever_atomico


def test_escreve_e_substitui(tmp_path):
    destino = tmp_path / "relatorios" / "resumo.md"
    escrever_atomico(destino, "primeiro\n")
    escrever_atomico(destino, "segundo\n")
    assert destino.read_text(encoding="utf-8") == "segundo\n"
    assert [p.name for p in destino.parent.iterdir()] == ["resumo.md"]


def test_temporario_no_mesmo_diretorio(tmp_path):
    destino = tmp_path / "resumo.md"
    vistos = []

    def substituir(origem, alvo):
        vistos.append(os.path.dirname(origem))
        os.replace(origem, alvo)

    escrever_atomico(destino, "x", substituir=substituir)
    assert vistos == [str(tmp_path)]


def test_falha_no_meio_nao_deixa_destino_pela_metade(tmp_path):
    destino = tmp_path / "resumo.md"
    escrever_atomico(destino, "inteiro\n")

    def quebra(origem, alvo):
        raise OSError("disco cheio")

    with pytest.raises(OSError):
        escrever_atomico(destino, "novo e pela metade", substituir=quebra)
    assert destino.read_text(encoding="utf-8") == "inteiro\n"
    assert [p.name for p in tmp_path.iterdir()] == ["resumo.md"]  # temporário apagado


def test_nova_tentativa_curta_no_windows(tmp_path):
    destino = tmp_path / "resumo.md"
    tentativas, esperas = [], []

    def ocupado_duas_vezes(origem, alvo):
        tentativas.append(1)
        if len(tentativas) < 3:
            raise PermissionError("arquivo aberto em outro programa")
        os.replace(origem, alvo)

    escrever_atomico(destino, "ok", substituir=ocupado_duas_vezes, windows=True, dormir=esperas.append)
    assert len(tentativas) == 3 and len(esperas) == 2
    assert all(e < 1 for e in esperas)
    assert destino.read_text(encoding="utf-8") == "ok"


def test_desiste_depois_das_tentativas_e_fora_do_windows_nao_insiste(tmp_path):
    def sempre_ocupado(origem, alvo):
        raise PermissionError("ocupado")

    with pytest.raises(PermissionError):
        escrever_atomico(tmp_path / "a.md", "x", substituir=sempre_ocupado, windows=True, dormir=lambda s: None)
    chamadas = []

    def conta(origem, alvo):
        chamadas.append(1)
        raise PermissionError("ocupado")

    with pytest.raises(PermissionError):
        escrever_atomico(tmp_path / "b.md", "x", substituir=conta, windows=False)
    assert chamadas == [1]
    assert list(tmp_path.iterdir()) == []
