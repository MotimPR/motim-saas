"""Amostra rotulada por gente do classificador (MOT-440). Só dados falsos: nenhuma resposta coletada entra aqui."""

from __future__ import annotations

import contextlib
import csv
import io
import json
import shutil
from collections import Counter
from pathlib import Path

import pytest

import geo_falso as falso
from motim_crawler.config import RAIZ_REPOSITORIO
from motim_crawler.geo import amostra as am
from motim_crawler.geo.pool import carregar_pool

MOTORES = ("chatgpt", "claude", "gemini", "perplexity")


def _linha(rodada: str, motor: str, prompt: str, texto: str, desfecho: str = "recebida") -> dict:
    return {"v": 1, "rodada": rodada, "marca": "acme", "prompt_id": prompt, "motor": motor,
            "coletado_em": f"{rodada}T12:00:00+00:00", "prompt": f"Pergunta falsa {prompt}?", "desfecho": desfecho,
            "texto": texto, "fontes": []}


def _dados(pasta: Path, por_motor: dict[str, int], *, sem_marca: int = 0, recusadas: int = 0) -> Path:
    """Rodadas falsas: ``por_motor[m]`` respostas com a Acme por motor, mais respostas sem ela e recusas."""
    linhas: dict[str, list[dict]] = {}
    for motor, total in por_motor.items():
        for i in range(total):
            rodada = f"2026-11-{1 + i // 2:02d}"
            linhas.setdefault(rodada, []).append(
                _linha(rodada, motor, f"acme-{i % 2 + 1:02d}", f"Para isso, a Acme é uma opção ({motor} {i})."))
    for i in range(sem_marca):
        linhas.setdefault("2026-11-01", []).append(_linha("2026-11-01", "claude", f"outra-{i}", "Nenhuma agência."))
    for i in range(recusadas):
        linhas.setdefault("2026-11-02", []).append(
            _linha("2026-11-02", "gemini", f"recusa-{i}", "Acme? Não posso responder.", desfecho="recusada"))
    (pasta / "rodadas").mkdir(parents=True)
    for rodada, lista in linhas.items():
        (pasta / "rodadas" / f"{rodada}.jsonl").write_text(
            "".join(json.dumps(l, ensure_ascii=False) + "\n" for l in lista), encoding="utf-8")
    return pasta


@pytest.fixture
def pool(tmp_path: Path):
    falso.escrever_pool(tmp_path / "pools")
    return carregar_pool(tmp_path / "pools" / "acme.toml")


def _candidatas(n_por_motor: dict[str, int]) -> list[am.Candidata]:
    return [am.Candidata(m, f"2026-11-{i // 2 + 1:02d}", f"p{i % 2}", f"t{i}", "P?", "Acme", f"texto {m} {i}")
            for m, n in n_por_motor.items() for i in range(n)]


# ---------------------------------------------------------------------------------------------------------------
# Candidatas e sorteio


def test_candidatas_sao_so_as_respostas_com_a_marca_e_sem_recusa(tmp_path: Path, pool):
    dados = _dados(tmp_path / "dados", {"claude": 3, "gemini": 2}, sem_marca=4, recusadas=5)
    lista, longas = am.candidatas(dados, pool)
    assert longas == 0
    assert Counter(c.motor for c in lista) == {"claude": 3, "gemini": 2}
    assert all("Acme" in c.texto and c.nome == "Acme" and c.pergunta.startswith("Pergunta falsa") for c in lista)


def test_candidata_que_passa_do_limite_do_excel_fica_fora_e_e_contada(tmp_path: Path, pool):
    dados = _dados(tmp_path / "dados", {"claude": 2})
    arquivo = dados / "rodadas" / "2026-11-01.jsonl"
    linhas = [json.loads(l) for l in arquivo.read_text(encoding="utf-8").splitlines()]
    linhas[0]["texto"] = "Acme " + "x" * am.CELULA_MAX
    arquivo.write_text("".join(json.dumps(l) + "\n" for l in linhas), encoding="utf-8")
    lista, longas = am.candidatas(dados, pool)
    assert (len(lista), longas) == (1, 1)


@pytest.mark.parametrize("disponiveis, total, esperado", [
    ({"a": 20, "b": 20, "c": 20, "d": 20}, 40, {"a": 10, "b": 10, "c": 10, "d": 10}),
    ({"a": 3, "b": 20, "c": 20, "d": 20}, 40, {"a": 3, "b": 13, "c": 12, "d": 12}),
    ({"a": 0, "b": 5, "c": 50, "d": 50}, 40, {"a": 0, "b": 5, "c": 18, "d": 17}),
    ({"a": 10, "b": 10, "c": 10, "d": 10}, 20, {"a": 5, "b": 5, "c": 5, "d": 5}),
    ({"a": 10, "b": 10, "c": 10}, 40 - 10, {"a": 10, "b": 10, "c": 10}),
])
def test_repartir_da_partes_iguais_e_passa_a_sobra(disponiveis, total, esperado):
    assert am.repartir(disponiveis, total) == esperado


def test_repartir_recusa_quando_faltam_candidatas():
    with pytest.raises(am.ErroAmostra, match="só 39 candidatas"):
        am.repartir({"a": 9, "b": 10, "c": 10, "d": 10}, 40)


def test_sorteio_tem_40_com_10_por_motor_e_20_do_time_com_5_por_motor():
    amostra = am.sortear(_candidatas({m: 30 for m in MOTORES}), "acme")
    assert len(amostra.itens) == 40
    assert Counter(i.candidata.motor for i in amostra.itens) == {m: 10 for m in MOTORES}
    do_time = [i for i in amostra.itens if i.time]
    assert len(do_time) == 20 and Counter(i.candidata.motor for i in do_time) == {m: 5 for m in MOTORES}
    assert sorted(amostra.ordem_time) == sorted(i.item for i in do_time)
    assert len({i.candidata.ordem for i in amostra.itens}) == 40
    assert [i.item for i in amostra.itens] == [f"R{n:02d}" for n in range(1, 41)]
    assert amostra.candidatas_por_motor == {m: 30 for m in MOTORES}


def test_motor_com_poucas_candidatas_entra_com_todas():
    amostra = am.sortear(_candidatas({"chatgpt": 4, "claude": 30, "gemini": 30, "perplexity": 30}), "acme")
    assert Counter(i.candidata.motor for i in amostra.itens) == {"chatgpt": 4, "claude": 12, "gemini": 12,
                                                                 "perplexity": 12}


def test_mesma_semente_da_mesma_amostra_em_qualquer_ordem_e_outra_semente_muda():
    lista = _candidatas({m: 30 for m in MOTORES})

    def assinatura(a: am.Amostra) -> list:
        return [(i.item, i.candidata.ordem, i.time) for i in a.itens] + list(a.ordem_time)

    base = am.sortear(lista, "acme", semente=7)
    assert assinatura(am.sortear(list(reversed(lista)), "acme", semente=7)) == assinatura(base)
    assert assinatura(am.sortear(lista, "acme", semente=8)) != assinatura(base)
    assert base.semente == 7


def test_semente_padrao_e_a_registrada():
    assert am.sortear(_candidatas({m: 30 for m in MOTORES}), "acme").semente == am.SEMENTE == 20261217


def test_sorteio_recusa_resposta_repetida_e_time_maior_que_a_amostra():
    lista = _candidatas({m: 30 for m in MOTORES})
    with pytest.raises(am.ErroAmostra, match="duas vezes"):
        am.sortear(lista + lista[:1], "acme")
    with pytest.raises(am.ErroAmostra, match="time"):
        am.sortear(lista, "acme", tamanho_time=41)


# ---------------------------------------------------------------------------------------------------------------
# Pasta de saída: fora do repositório


@contextlib.contextmanager
def _nada_novo_em(alvo: Path):
    """Confere que o bloco não cria nada em ``alvo`` e, no fim, apaga só o que ele criou.

    Se a pasta já existia antes (alguém guardou algo ali), o que já estava fica intacto.
    """
    existia = alvo.exists()
    antes = {p for p in alvo.rglob("*")} if existia else set()
    try:
        yield
        assert ({p for p in alvo.rglob("*")} == antes) if existia else not alvo.exists()
    finally:
        # Se uma regressão gravar ali, a sobra não pode ficar no clone e envenenar as próximas rodadas.
        if not existia:
            shutil.rmtree(alvo, ignore_errors=True)
        else:
            for p in sorted(({p for p in alvo.rglob("*")} - antes), key=lambda p: len(p.parts), reverse=True):
                shutil.rmtree(p, ignore_errors=True) if p.is_dir() else p.unlink(missing_ok=True)


def test_limpeza_apaga_so_o_que_o_bloco_criou(tmp_path: Path):
    # Pasta que já existia: o arquivo plantado sobrevive, o que a regressão gravou sai, e o teste falha.
    guardada = tmp_path / "guardada"
    (guardada / "sub").mkdir(parents=True)
    (guardada / "plantado.txt").write_text("de alguém", encoding="utf-8")
    with pytest.raises(AssertionError), _nada_novo_em(guardada):
        (guardada / "nova").mkdir()
        (guardada / "nova" / "planilha.csv").write_text("x", encoding="utf-8")
        (guardada / "sub" / "outra.csv").write_text("x", encoding="utf-8")
    assert sorted(p.relative_to(guardada).as_posix() for p in guardada.rglob("*")) == ["plantado.txt", "sub"]
    assert (guardada / "plantado.txt").read_text(encoding="utf-8") == "de alguém"
    # Pasta que não existia: sai inteira, e o teste falha.
    nova = tmp_path / "nova"
    with pytest.raises(AssertionError), _nada_novo_em(nova):
        nova.mkdir()
        (nova / "planilha.csv").write_text("x", encoding="utf-8")
    assert not nova.exists()


def test_pasta_padrao_fica_fora_do_repositorio():
    padrao = am.pasta_padrao("acme").resolve()
    assert RAIZ_REPOSITORIO.resolve() not in (padrao, *padrao.parents)


def test_exportar_recusa_pasta_dentro_do_repositorio_e_nao_cria_nada():
    alvo = RAIZ_REPOSITORIO / "data" / "geo-rotulagem-teste-mot440"
    amostra = am.sortear(_candidatas({m: 30 for m in MOTORES}), "acme")
    with _nada_novo_em(alvo), pytest.raises(am.ErroAmostra, match="dentro do repositório git"):
        am.exportar(amostra, alvo)


def test_exportar_recusa_pasta_dentro_de_qualquer_repositorio_git(tmp_path: Path):
    (tmp_path / "outro" / ".git").mkdir(parents=True)
    amostra = am.sortear(_candidatas({m: 30 for m in MOTORES}), "acme")
    with pytest.raises(am.ErroAmostra, match="dentro do repositório git"):
        am.exportar(amostra, tmp_path / "outro" / "sub" / "pasta")
    assert not (tmp_path / "outro" / "sub").exists()


def test_exportar_nunca_sobrescreve(tmp_path: Path):
    amostra = am.sortear(_candidatas({m: 30 for m in MOTORES}), "acme")
    am.exportar(amostra, tmp_path / "s")
    preenchida = (tmp_path / "s" / am.ARQUIVO_FELIPE).read_bytes()
    with pytest.raises(am.ErroAmostra, match="não sobrescrevo"):
        am.exportar(amostra, tmp_path / "s")
    assert (tmp_path / "s" / am.ARQUIVO_FELIPE).read_bytes() == preenchida


# ---------------------------------------------------------------------------------------------------------------
# Planilhas


def _ler_csv(caminho: Path) -> list[dict]:
    bruto = caminho.read_bytes()
    assert bruto.startswith(b"\xef\xbb\xbf")  # BOM: o Excel em português abre como UTF-8
    return list(csv.DictReader(io.StringIO(bruto.decode("utf-8-sig"), newline=""), delimiter=";"))


def test_planilhas_sao_cegas_e_a_chave_liga_cada_item(tmp_path: Path):
    lista = _candidatas({m: 30 for m in MOTORES})
    amostra = am.sortear(lista, "acme")
    pasta = am.exportar(amostra, tmp_path / "s")
    felipe, time = _ler_csv(pasta / am.ARQUIVO_FELIPE), _ler_csv(pasta / am.ARQUIVO_TIME)
    assert list(felipe[0]) == list(am.COLUNAS)
    assert [l["item"] for l in felipe] == [i.item for i in amostra.itens]
    assert [l["item"] for l in time] == list(amostra.ordem_time)
    assert all(l["recomendacao"] == l["tom"] == l["observacao"] == "" for l in felipe + time)
    # Nem o motor nem a rodada aparecem em coluna nenhuma da planilha.
    texto_planilhas = (pasta / am.ARQUIVO_FELIPE).read_text("utf-8-sig") + (pasta / am.ARQUIVO_TIME).read_text("utf-8-sig")
    assert "motor" not in texto_planilhas.split("\n", 1)[0]
    chave = json.loads((pasta / am.ARQUIVO_CHAVE).read_text(encoding="utf-8"))
    por_item = {i["item"]: i for i in chave["itens"]}
    for linha, item in zip(felipe, amostra.itens):
        assert linha["resposta"] == item.candidata.texto
        assert por_item[linha["item"]]["motor"] == item.candidata.motor
        assert por_item[linha["item"]]["time"] is item.time
    assert "texto" not in json.dumps(chave)  # a chave não repete as respostas
    assert chave["semente"] == am.SEMENTE and chave["marca"] == "acme"


def test_texto_que_o_excel_leria_como_formula_ganha_apostrofo(tmp_path: Path):
    lista = [am.Candidata("claude", "2026-11-01", f"p{i}", "t", "=SOMA(A1)", "Acme", f"-lista {i}")
             for i in range(2)]
    amostra = am.sortear(lista, "acme", tamanho=2, tamanho_time=1)
    pasta = am.exportar(amostra, tmp_path / "s")
    linhas = _ler_csv(pasta / am.ARQUIVO_FELIPE)
    assert all(l["pergunta"] == "'=SOMA(A1)" and l["resposta"].startswith("'-lista") for l in linhas)


@pytest.mark.parametrize("inicio", ["\t", "\r"])
def test_resposta_que_comeca_com_tab_ou_cr_ganha_apostrofo(tmp_path: Path, inicio: str):
    # O Excel também lê como fórmula a célula que começa com tab ou CR antes do "=".
    texto = f"{inicio}=1+1 Acme"
    lista = [am.Candidata("claude", "2026-11-01", f"p{i}", "t", "P?", "Acme", texto) for i in range(2)]
    pasta = am.exportar(am.sortear(lista, "acme", tamanho=2, tamanho_time=1), tmp_path / "s")
    assert [l["resposta"] for l in _ler_csv(pasta / am.ARQUIVO_FELIPE)] == ["'" + texto] * 2


def _preencher(caminho: Path, rotulos: dict[str, tuple[str, str]], *, separador: str = ";") -> None:
    linhas = _ler_csv(caminho)
    saida = io.StringIO(newline="")
    escritor = csv.DictWriter(saida, fieldnames=list(am.COLUNAS), delimiter=separador)
    escritor.writeheader()
    for l in linhas:
        l["recomendacao"], l["tom"] = rotulos.get(l["item"], ("", ""))
        escritor.writerow(l)
    caminho.write_text(saida.getvalue(), encoding="utf-8-sig", newline="")


def test_ler_planilha_normaliza_acento_caixa_e_espaco(tmp_path: Path):
    pasta = am.exportar(am.sortear(_candidatas({m: 30 for m in MOTORES}), "acme"), tmp_path / "s")
    _preencher(pasta / am.ARQUIVO_FELIPE, {"R01": ("Não é a Marca", ""), "R02": (" Recomendada ", "Positivo"),
                                           "R03": ("desaconselhada", "NEGATIVO"), "R04": ("mencionada", "nulo")})
    rotulos = am.ler_planilha(pasta / am.ARQUIVO_FELIPE)
    assert rotulos["R01"] == am.Rotulo("nao_e_a_marca", None)
    assert rotulos["R02"] == am.Rotulo("recomendada", "positivo")
    assert rotulos["R03"] == am.Rotulo("desaconselhada", "negativo")
    assert rotulos["R04"] == am.Rotulo("mencionada", None)
    assert rotulos["R05"] == am.Rotulo(None, None) and len(rotulos) == 40


def test_ler_planilha_aceita_virgula_do_google_sheets(tmp_path: Path):
    pasta = am.exportar(am.sortear(_candidatas({m: 30 for m in MOTORES}), "acme"), tmp_path / "s")
    _preencher(pasta / am.ARQUIVO_FELIPE, {"R01": ("recomendada", "neutro")}, separador=",")
    assert am.ler_planilha(pasta / am.ARQUIVO_FELIPE)["R01"] == am.Rotulo("recomendada", "neutro")


@pytest.mark.parametrize("rec, tom, motivo", [
    ("recomendadissima", "", "fora de"),
    ("recomendada", "feliz", "fora de"),
    ("nao_e_a_marca", "neutro", "fica em branco"),
    ("", "neutro", "sem a recomendação"),
])
def test_ler_planilha_recusa_valor_invalido_com_a_linha(tmp_path: Path, rec, tom, motivo):
    pasta = am.exportar(am.sortear(_candidatas({m: 30 for m in MOTORES}), "acme"), tmp_path / "s")
    _preencher(pasta / am.ARQUIVO_FELIPE, {"R07": (rec, tom)})
    with pytest.raises(am.ErroAmostra, match=rf"linha 8 \(R07\).*{motivo}"):
        am.ler_planilha(pasta / am.ARQUIVO_FELIPE)


def test_ler_planilha_recusa_item_repetido_e_coluna_faltando(tmp_path: Path):
    caminho = tmp_path / "x.csv"
    caminho.write_text("item;recomendacao;tom\nR01;recomendada;neutro\nR01;mencionada;neutro\n", encoding="utf-8")
    with pytest.raises(am.ErroAmostra, match="repetido"):
        am.ler_planilha(caminho)
    caminho.write_text("item;recomendacao\nR01;recomendada\n", encoding="utf-8")
    with pytest.raises(am.ErroAmostra, match="faltam as colunas tom"):
        am.ler_planilha(caminho)


# ---------------------------------------------------------------------------------------------------------------
# Concordância


def _chave(n: int = 4, time: int = 4) -> dict:
    return {"versao": 1, "itens": [{"item": f"R{i}", "time": i <= time} for i in range(1, n + 1)]}


def _r(rec: str | None, tom: str | None = None) -> am.Rotulo:
    return am.Rotulo(rec, tom)


def test_kappa_de_cohen_bate_com_a_conta_a_mao():
    # Recomendação: 6 itens, concordam em 4. po = 4/6; Felipe {rec 3, men 3}, time {rec 3, men 3}: pe = 0,5.
    # kappa = (4/6 - 0,5) / 0,5 = 1/3.
    felipe = {f"R{i}": _r(v, "neutro") for i, v in enumerate(
        ["recomendada", "recomendada", "recomendada", "mencionada", "mencionada", "mencionada"], 1)}
    time = {f"R{i}": _r(v, "neutro") for i, v in enumerate(
        ["recomendada", "recomendada", "mencionada", "recomendada", "mencionada", "mencionada"], 1)}
    c = am.medir_concordancia(_chave(6, 6), felipe, time)
    assert c.recomendacao.n == 6 and c.recomendacao.concordancia == pytest.approx(4 / 6)
    assert c.recomendacao.kappa == pytest.approx(1 / 3)
    assert c.tom.n == 6 and c.tom.kappa is None  # todos "neutro" dos dois lados: kappa não se define
    assert c.em_comum == 6 and c.pares_felipe == 12 and c.pares_time == 12


def test_concordancia_so_nos_itens_do_time_e_tom_sem_nao_e_a_marca():
    felipe = {"R1": _r("recomendada", "positivo"), "R2": _r("nao_e_a_marca"), "R3": _r("mencionada", "neutro"),
              "R4": _r("recomendada", "negativo"), "R5": _r("mencionada", "neutro")}
    time = {"R1": _r("recomendada", "positivo"), "R2": _r("nao_e_a_marca"), "R3": _r("nao_e_a_marca"),
            "R4": _r("recomendada", "positivo")}
    c = am.medir_concordancia(_chave(5, 4), felipe, time)
    assert c.recomendacao.n == 4  # o R5 não é do time
    assert c.recomendacao.matriz == {("recomendada", "recomendada"): 2, ("nao_e_a_marca", "nao_e_a_marca"): 1,
                                     ("mencionada", "nao_e_a_marca"): 1}
    # Tom: R2 e R3 saem (alguém marcou nao_e_a_marca); ficam R1 (igual) e R4 (diferente).
    assert (c.tom.n, c.tom.sem_valor) == (2, 0) and c.tom.concordancia == pytest.approx(0.5)
    assert c.rotulados_felipe == 5 and c.rotulados_time == 4
    assert c.pares_felipe == 4 + 5 and c.pares_time == 1 + 2 + 1 + 2


def test_branco_do_time_e_sem_valor_e_branco_do_felipe_fica_fora():
    felipe = {"R1": _r(None), "R2": _r("recomendada", "positivo"), "R3": _r("mencionada", None)}
    time = {"R1": _r("recomendada", "positivo"), "R2": _r(None), "R3": _r("mencionada", "neutro")}
    c = am.medir_concordancia(_chave(3, 3), felipe, time)
    assert c.felipe_em_branco == 1 and c.em_comum == 1
    assert (c.recomendacao.n, c.recomendacao.sem_valor) == (1, 1)
    assert (c.tom.n, c.tom.sem_valor) == (0, 1)  # R3 sai: o Felipe não deu o tom


def test_concordancia_recusa_planilha_com_linha_apagada_ou_item_estranho():
    felipe = {f"R{i}": _r("recomendada", "neutro") for i in range(1, 5)}
    with pytest.raises(am.ErroAmostra, match="linhas apagadas: R4"):
        am.medir_concordancia(_chave(4, 4), felipe, {f"R{i}": _r(None) for i in range(1, 4)})
    with pytest.raises(am.ErroAmostra, match="não são desta amostra: R9"):
        am.medir_concordancia(_chave(4, 2), {**felipe, "R9": _r(None)}, {"R1": _r(None), "R2": _r(None)})


# ---------------------------------------------------------------------------------------------------------------
# Linha de comando, de ponta a ponta


def test_cli_sorteia_e_mede_de_ponta_a_ponta(tmp_path: Path):
    falso.escrever_pool(tmp_path / "pools")
    dados = _dados(tmp_path / "dados", {m: 15 for m in MOTORES}, sem_marca=3, recusadas=2)
    saida, erro = io.StringIO(), io.StringIO()
    codigo = am.main(["sortear", "--dados", str(dados), "--marca", "acme", "--pools", str(tmp_path / "pools"),
                      "--saida", str(tmp_path / "s")], saida=saida, erro=erro)
    assert codigo == am.SAIDA_OK, erro.getvalue()
    assert "amostra de 40 respostas (20 também para o time)" in saida.getvalue()
    assert "Acme é uma opção" not in saida.getvalue()  # a saída do terminal não traz resposta coletada
    pasta = tmp_path / "s"
    itens_time = json.loads((pasta / am.ARQUIVO_CHAVE).read_text(encoding="utf-8"))["ordem_time"]
    _preencher(pasta / am.ARQUIVO_FELIPE, {f"R{i:02d}": ("recomendada" if i % 2 else "mencionada", "neutro")
                                           for i in range(1, 41)})
    _preencher(pasta / am.ARQUIVO_TIME, {i: ("recomendada" if int(i[1:]) % 2 else "mencionada", "neutro")
                                         for i in itens_time})
    saida = io.StringIO()
    assert am.main(["concordancia", "--pasta", str(pasta), "--json"], saida=saida) == am.SAIDA_OK
    resultado = json.loads(saida.getvalue())
    assert resultado["recomendacao"]["n"] == 20 and resultado["recomendacao"]["concordancia"] == 1.0
    assert resultado["pares_felipe"] == 80 and resultado["pares_time"] == 40


def test_cli_recusa_saida_no_repositorio_e_falta_de_candidatas(tmp_path: Path):
    falso.escrever_pool(tmp_path / "pools")
    dados = _dados(tmp_path / "dados", {m: 15 for m in MOTORES})
    erro = io.StringIO()
    alvo = RAIZ_REPOSITORIO / "data" / "mot440"
    with _nada_novo_em(alvo):
        assert am.main(["sortear", "--dados", str(dados), "--marca", "acme", "--pools", str(tmp_path / "pools"),
                        "--saida", str(alvo)], erro=erro) == am.SAIDA_FALHA
    assert "dentro do repositório git" in erro.getvalue()
    pouco = _dados(tmp_path / "pouco", {"claude": 5})
    erro = io.StringIO()
    assert am.main(["sortear", "--dados", str(pouco), "--marca", "acme", "--pools", str(tmp_path / "pools"),
                    "--saida", str(tmp_path / "s2")], erro=erro) == am.SAIDA_FALHA
    assert "só 5 candidatas" in erro.getvalue()
    assert am.main(["sortear"], erro=io.StringIO()) == am.SAIDA_ARGUMENTO
