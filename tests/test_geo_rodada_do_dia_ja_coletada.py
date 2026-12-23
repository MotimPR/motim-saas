"""O dia que já tem rodada no banco não é coletado de novo (MOT-452).

O agendador do GitHub atrasa (8 de 15 execuções agendadas do S10 começaram mais de 12 h depois da hora marcada). Em
17/12/2026 a agendada das 12h17 não saiu, o Felipe disparou uma manual, e uma agendada que saísse depois pagaria as IAs
de novo pelo mesmo dia. O job ``conferir`` lê no banco as ``posição da marca:rodada`` sem sufixo que já têm resposta
(``banco --ja-coletadas``) e o ``rodar`` não coleta essas marcas. Decisões do Felipe de 17/12: a chave do banco fica no
``conferir``; a manual sem sufixo também pula; sem a leitura do banco, a rodada coleta, com aviso.
"""

from __future__ import annotations

import io
from datetime import datetime, timedelta, timezone
from pathlib import Path

import geo_falso as falso
import pytest
from test_geo_banco import AMBIENTE, PostgrestFalso

from motim_crawler.geo import banco
from motim_crawler.geo.__main__ import SAIDA_ARGUMENTO, SAIDA_JA_COLETADA, SAIDA_OK, main
from motim_crawler.http import FalhaRede, Requisicao
from motim_crawler.relogio import relogio_fixo

AGENDA = "17 15 * * 1-5"
UTC = timezone.utc
QUINTA = datetime(2026, 12, 17, 15, 17, tzinfo=UTC)  # a hora marcada de 17/12/2026
_POOL_BETA = falso.POOL_ACME.replace('slug = "acme"', 'slug = "beta"').replace('id = "acme-', 'id = "beta-')


class NenhumaChamada:
    """Transporte que reprova qualquer chamada: a rodada pulada não pode chamar motor nenhum."""

    def __init__(self) -> None:
        self.chamadas: list[Requisicao] = []

    def __call__(self, requisicao: Requisicao):
        self.chamadas.append(requisicao)
        raise AssertionError(f"chamada paga numa rodada que devia ser pulada: {requisicao.url}")


@pytest.fixture
def rodar(tmp_path: Path, monkeypatch):
    """A CLI de verdade, com --apply e chave de API no ambiente: só não chama nada se a guarda pular a rodada."""
    falso.escrever_pool(tmp_path / "pools")
    falso.escrever_pool(tmp_path / "pools", "beta", _POOL_BETA)
    monkeypatch.setenv("MOTIM_ANTHROPIC_TOKEN", "sk-ant-sintetica")

    def _rodar(agora: datetime, *argumentos: str, transporte=None, apply: bool = True):
        saida, erro = io.StringIO(), io.StringIO()
        transporte = transporte if transporte is not None else NenhumaChamada()
        codigo = main(["rodada", "--pools", str(tmp_path / "pools"), "--dados", str(tmp_path / "dados"),
                       "--motor", "claude", *(["--apply"] if apply else []), *argumentos], transporte=transporte,
                      relogio=relogio_fixo(agora), saida=saida, erro=erro, dormir=lambda _: None)
        return codigo, saida.getvalue(), erro.getvalue(), transporte

    return _rodar


def test_a_agendada_atrasada_nao_chama_motor_quando_o_dia_ja_tem_rodada(rodar, tmp_path):
    # A agendada de 17/12 sai 15 h atrasada, já em 18/12; a rodada dela é 2026-12-17, que a manual já gravou.
    codigo, saida, _, transporte = rodar(QUINTA + timedelta(hours=15), "--agenda", AGENDA,
                                         "--ja-coletadas", "1:2026-12-17 2:2026-12-17")
    assert codigo == SAIDA_JA_COLETADA
    assert transporte.chamadas == []
    assert "2026-12-17 já tem resposta no banco" in saida and "2026-12-17-b" in saida
    assert "chamadas a fazer" not in saida
    assert not (tmp_path / "dados").exists()


def test_a_manual_sem_sufixo_tambem_pula(rodar):
    codigo, _, _, transporte = rodar(QUINTA, "--ja-coletadas", "1:2026-12-17 2:2026-12-17")
    assert codigo == SAIDA_JA_COLETADA and transporte.chamadas == []
    codigo, _, _, transporte = rodar(QUINTA, "--rodada", "2026-12-17",
                                     "--ja-coletadas", "1:2026-12-17 2:2026-12-17")
    assert codigo == SAIDA_JA_COLETADA and transporte.chamadas == []


# A CLI SEM --apply é o que o passo "dia" do geo-monitor roda (MOT-474): o 3 dela é o "coletar=nao" que pula o passo
# pago. Sem estes casos, um "if puladas and args.apply:" passava em toda a suíte de GEO e o pago voltava a rodar num dia
# já coletado (achado 72 da revisão da #153, mutante S01). Sem chave nenhuma no ambiente, como no passo "dia".
@pytest.mark.parametrize("extra", [("--agenda", AGENDA), ("--rodada", "2026-12-17"), ()])
def test_sem_apply_o_dia_ja_coletado_sai_3_sem_chave_e_sem_chamar_nada(rodar, tmp_path, monkeypatch, extra):
    monkeypatch.delenv("MOTIM_ANTHROPIC_TOKEN")
    codigo, saida, erro, transporte = rodar(QUINTA, *extra, "--ja-coletadas", "1:2026-12-17 2:2026-12-17",
                                            apply=False)
    assert codigo == SAIDA_JA_COLETADA
    assert transporte.chamadas == [] and erro == ""
    assert "2026-12-17 já tem resposta no banco" in saida and "simulação" not in saida
    assert not (tmp_path / "dados").exists()


@pytest.mark.parametrize("lista", ["", "1:2026-12-17", "1:2026-12-16 2:2026-12-16"])
def test_sem_apply_o_dia_por_coletar_sai_0_sem_chave_e_sem_chamar_nada(rodar, tmp_path, monkeypatch, lista):
    # Com alguma marca por coletar, a simulação sai 0 ("coletar=sim"): só ela não pagou nada nem gravou nada.
    monkeypatch.delenv("MOTIM_ANTHROPIC_TOKEN")
    codigo, saida, erro, transporte = rodar(QUINTA, "--agenda", AGENDA,
                                            *(["--ja-coletadas", lista] if lista else []), apply=False)
    assert codigo == SAIDA_OK
    assert transporte.chamadas == [] and erro == ""
    assert "simulação: nenhuma API foi chamada" in saida
    assert not (tmp_path / "dados" / "rodadas").exists()


def test_com_sufixo_coleta_de_novo(rodar):
    transporte = falso.TransporteGeoFalso(claude=[falso.claude()] * 10)
    codigo, saida, _, _ = rodar(QUINTA, "--rodada", "2026-12-17-b", "--limite", "1",
                                "--ja-coletadas", "1:2026-12-17 2:2026-12-17", transporte=transporte)
    assert codigo == SAIDA_OK and transporte.chamadas("claude") == 2
    assert "já tem resposta" not in saida


def test_so_a_marca_que_ja_tem_a_rodada_e_pulada(rodar, tmp_path):
    transporte = falso.TransporteGeoFalso(claude=[falso.claude()] * 10)
    codigo, saida, _, _ = rodar(QUINTA, "--agenda", AGENDA, "--limite", "1", "--ja-coletadas", "1:2026-12-17",
                                transporte=transporte)
    assert codigo == SAIDA_OK and transporte.chamadas("claude") == 1
    assert "não é coletada de novo: 1 de 2 marcas (marca 1)." in saida
    gravadas = (tmp_path / "dados" / "rodadas" / "2026-12-17.jsonl").read_text(encoding="utf-8")
    assert '"marca":"beta"' in gravadas and '"marca":"acme"' not in gravadas


def test_a_rodada_de_outro_dia_na_lista_nao_pula(rodar):
    transporte = falso.TransporteGeoFalso(claude=[falso.claude()] * 10)
    codigo, _, _, _ = rodar(QUINTA, "--limite", "1", "--ja-coletadas", "1:2026-12-16 2:2026-12-16",
                            transporte=transporte)
    assert codigo == SAIDA_OK and transporte.chamadas("claude") == 2


def test_sem_lista_coleta(rodar):
    transporte = falso.TransporteGeoFalso(claude=[falso.claude()] * 10)
    codigo, _, _, _ = rodar(QUINTA, "--agenda", AGENDA, "--limite", "1", transporte=transporte)
    assert codigo == SAIDA_OK and transporte.chamadas("claude") == 2


@pytest.mark.parametrize("lista", ["1", "1:2026-12-17-b", "acme:2026-12-17", "1:2026-12-17;x",
                                   "1:17-12-2026", "0:2026-12-17", "3:2026-12-17", "-1:2026-12-17"])
def test_lista_fora_do_formato_e_recusada_sem_chamar_nada(rodar, lista):
    codigo, _, erro, transporte = rodar(QUINTA, f"--ja-coletadas={lista}")  # com "=": o Python 3.12 leria "-1:..." como opção
    assert codigo == SAIDA_ARGUMENTO and "--ja-coletadas" in erro and transporte.chamadas == []
    assert "acme" not in erro


# O lado do banco: banco --ja-coletadas


def _servidor() -> PostgrestFalso:
    servidor = PostgrestFalso()
    rodadas = [("acme", "2026-12-17"), ("beta", "2026-12-17"), ("acme", "2026-12-17-b"), ("acme", "2026-12-09"),
               ("acme", "2026-12-10"), ("gama", "2026-12-16")]
    for marca, rodada in rodadas:
        servidor.tabelas["rodadas"].append({"id": servidor.proximo_id, "marca": marca, "rodada": rodada})
        servidor.proximo_id += 1
    ids = {(r["marca"], r["rodada"]): r["id"] for r in servidor.tabelas["rodadas"]}

    def resposta(chave, desfecho):
        servidor.tabelas["respostas"].append({"id": servidor.proximo_id, "rodada_id": ids[chave], "motor": "claude",
                                              "prompt_id": f"p{servidor.proximo_id}", "desfecho": desfecho})
        servidor.proximo_id += 1

    resposta(("acme", "2026-12-17"), "recebida")
    resposta(("acme", "2026-12-17"), "recebida")  # duas: a conferência pede uma só (limit=1)
    resposta(("beta", "2026-12-17"), "erro_conta")  # só falha: o dia pode ser coletado de novo
    resposta(("beta", "2026-12-17"), "transitorio")
    resposta(("acme", "2026-12-17-b"), "recebida")  # com sufixo: fica de fora
    resposta(("acme", "2026-12-09"), "recebida")  # antes da janela de 8 dias (agora é 18/12, 3h17 em Brasília)
    resposta(("acme", "2026-12-10"), "truncada")
    resposta(("gama", "2026-12-16"), "recusada")
    return servidor


@pytest.fixture(autouse=True)
def pasta_dos_pools(tmp_path, monkeypatch) -> Path:
    """A pasta de pools do gravador nestes testes: acme é a marca 1, beta a 2 e gama a 3. Só os nomes contam."""
    pasta = tmp_path / "pools-do-banco"
    pasta.mkdir()
    for slug in ("gama", "acme", "beta"):
        (pasta / f"{slug}.toml").write_text("", encoding="utf-8")
    monkeypatch.setattr(banco, "PASTA_POOLS_PADRAO", pasta)
    return pasta


def _ler(servidor, agora: datetime = QUINTA + timedelta(hours=15), ambiente=None, argumentos=("--ja-coletadas",)):
    saida, erro = io.StringIO(), io.StringIO()
    codigo = banco.main(list(argumentos), transporte=servidor, ambiente=AMBIENTE if ambiente is None else ambiente,
                        saida=saida, erro=erro, dormir=lambda _: None, relogio=relogio_fixo(agora))
    return codigo, saida.getvalue(), erro.getvalue()


def test_banco_lista_as_rodadas_sem_sufixo_da_janela_com_resposta(monkeypatch):
    servidor = _servidor()
    codigo, saida, _ = _ler(servidor)
    assert codigo == banco.SAIDA_OK
    assert saida == "1:2026-12-10 1:2026-12-17 3:2026-12-16\n"
    # Só GET: o conferir não escreve nada.
    assert {r.metodo for r in servidor.requisicoes} == {"GET"}


def test_banco_marca_sem_pool_fica_fora_da_lista_com_aviso(pasta_dos_pools):
    (pasta_dos_pools / "beta.toml").unlink()  # a gama passa a ser a 2: a posição é a da pasta deste commit
    (pasta_dos_pools / "acme.toml").unlink()
    codigo, saida, erro = _ler(_servidor())
    assert (codigo, saida) == (banco.SAIDA_OK, "1:2026-12-16\n")
    assert "2 dias já coletados são de marca fora dos pools" in erro and "acme" not in erro


def test_banco_sem_pool_nenhum_e_falha_e_nao_lista_vazia(pasta_dos_pools):
    # Lista vazia com saída 0 viraria "leu=sim" no conferir, e o dia já coletado seria pago de novo.
    for arquivo in pasta_dos_pools.iterdir():
        arquivo.unlink()
    codigo, saida, erro = _ler(_servidor())
    assert (codigo, saida) == (banco.SAIDA_FALHA, "") and "nenhum pool" in erro


def test_a_posicao_do_banco_e_a_que_a_rodada_pula(rodar, tmp_path, monkeypatch):
    # Os dois lados em cadeia, com a mesma pasta: o que o banco lista para a beta pula a beta, e não a acme.
    monkeypatch.setattr(banco, "PASTA_POOLS_PADRAO", tmp_path / "pools")
    servidor = _servidor()
    for r in servidor.tabelas["respostas"]:
        r["desfecho"] = "recebida" if r["rodada_id"] == 2 else "erro_conta"  # só a beta, em 17/12
    lista = _ler(servidor)[1].strip()
    assert lista == "2:2026-12-17"
    transporte = falso.TransporteGeoFalso(claude=[falso.claude()] * 10)
    codigo, _, _, _ = rodar(QUINTA, "--limite", "1", "--ja-coletadas", lista, transporte=transporte)
    gravadas = (tmp_path / "dados" / "rodadas" / "2026-12-17.jsonl").read_text(encoding="utf-8")
    assert codigo == SAIDA_OK and '"marca":"acme"' in gravadas and '"marca":"beta"' not in gravadas


def test_a_posicao_vale_pela_pasta_inteira_mesmo_com_uma_marca_so(rodar):
    # Com --marca beta, a beta continua a 2: contar só as escolhidas a chamaria de 1 e pagaria o dia de novo.
    codigo, _, _, transporte = rodar(QUINTA, "--marca", "beta", "--ja-coletadas", "2:2026-12-17")
    assert codigo == SAIDA_JA_COLETADA and transporte.chamadas == []


def test_banco_sem_nada_na_janela_imprime_linha_vazia():
    codigo, saida, _ = _ler(PostgrestFalso())
    assert codigo == banco.SAIDA_OK and saida == "\n"


def test_banco_fora_do_ar_e_falha_sem_lista():
    servidor = _servidor()
    servidor.falhas = [FalhaRede("sem rede")] * banco.TENTATIVAS
    codigo, saida, erro = _ler(servidor)
    assert codigo == banco.SAIDA_FALHA and saida == "" and "rodadas já coletadas" in erro


@pytest.mark.parametrize("marca", ["acme 2026-12-17\necho x", "acme\n", "Acme", ""])
def test_banco_marca_fora_do_formato_e_falha(marca):
    servidor = _servidor()
    servidor.tabelas["rodadas"][0]["marca"] = marca
    codigo, saida, _ = _ler(servidor)
    assert codigo == banco.SAIDA_FALHA and saida == ""


def test_banco_ja_coletadas_nao_anda_com_gravacao():
    for argumentos in (("--ja-coletadas", "--dados", "x"), ("--ja-coletadas", "--paineis", "x"),
                       ("--ja-coletadas", "--rodada", "2026-12-17")):
        codigo, _, erro = _ler(PostgrestFalso(), argumentos=argumentos)
        assert codigo == banco.SAIDA_ARGUMENTO and "--ja-coletadas" in erro


def test_banco_sem_chave_nao_chama_nada():
    servidor = PostgrestFalso()
    codigo, saida, _ = _ler(servidor, ambiente={"SUPABASE_URL": AMBIENTE["SUPABASE_URL"]})
    assert codigo == banco.SAIDA_SEM_CONFIGURAR and saida == "" and servidor.requisicoes == []
