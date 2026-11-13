import pytest

from motim_crawler.trava import TravaBanco, TravaOcupada


def test_segunda_trava_recusa(tmp_path):
    banco = tmp_path / "motim.db"
    with TravaBanco(banco):
        with pytest.raises(TravaOcupada, match="outra rodada"):
            TravaBanco(banco).adquirir()
    # Solta ao sair: a próxima consegue.
    with TravaBanco(banco):
        pass


def test_bancos_diferentes_nao_se_travam(tmp_path):
    with TravaBanco(tmp_path / "a.db"), TravaBanco(tmp_path / "b.db"):
        pass
