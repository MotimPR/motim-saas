"""S16: a comparação entre duas simulações. Empresas e vagas inventadas."""

import json

import pytest

from motim_crawler.s16.__main__ import main


def vaga(numero, empresa="empresa-inventada", publicada="2026-12-20", titulo="Analista de Marketing", cidade="Curitiba"):
    return {"fonte": "portal_solides", "identificador": empresa, "empresa": "Empresa Inventada", "numero": str(numero), "titulo": titulo, "cidade": cidade, "uf": "PR",
            "pais": "BR", "publicada_em": publicada, "link": f"https://{empresa}.vagas.solides.com.br/vaga/{numero}", "grupo": "marketing", "nivel": 4}


def lote(dia, *vagas, tortas=(), situacao="lida", **outros):
    return {"formato": "s16-1", "regra": "s16-v1", "lido_em": dia, "vagas": list(vagas),
            "leituras": [{"fonte": "portal_solides", "situacao": situacao}, *({"fonte": "portal_solides", "identificador": e, "situacao": "falhou"} for e in tortas)]} | outros


def leitura(recebidas, esperadas, repetidas, outro_dominio):
    termo = {"termo": "marketing", "paginas": 1, "recebidas": recebidas, "esperadas": esperadas, "anunciadas": esperadas, "repetidas": repetidas, "no_prazo": False}
    return {"termos": [termo, termo], "contagens": {"no_lote": 1, "link_de_outro_dominio": outro_dominio}}


@pytest.fixture
def roda(tmp_path, capsys):
    def _roda(antes, depois, *args):
        for nome, x in (("a", antes), ("b", depois)):
            (tmp_path / f"{nome}.json").write_text(json.dumps(x), encoding="utf-8")
        codigo = main(["comparar", str(tmp_path / "a.json"), str(tmp_path / "b.json"), *args])
        saida = capsys.readouterr()
        return codigo, dict(x[2:].split(": ", 1) for x in saida.out.splitlines() if x.startswith("- ")), saida.out + saida.err
    return _roda


def test_separa_a_vaga_que_acabou_da_que_a_leitura_perdeu(roda, tmp_path):
    antes = lote("2026-12-24", vaga(1), vaga(2), vaga(3, publicada="2026-09-26"), vaga(4, "outra"), vaga(5, "torta"), vaga(6, titulo="Contador"), vaga(7, titulo="Redator"))
    depois = lote("2026-12-31", vaga(1), vaga(40, "outra", publicada="2026-12-28"), vaga(50, titulo="Jornalista", publicada="2026-12-28"), vaga(51, titulo="Copywriter", publicada="2026-12-10"),
                  vaga(52, titulo="Copywriter", publicada="2026-12-24", cidade="Londrina"), tortas=["torta"])
    codigo, linhas, tela = roda(antes, depois, "--saida", str(tmp_path / "s"))
    assert codigo == 0 and linhas["Vagas no lote"] == "7 na primeira, 5 na segunda" and linhas["Nas duas"] == "1"
    assert linhas["Sumiram sem motivo conhecido"].startswith("2.")
    assert [linhas[f"Sumiram, {m}"] for m in ("passou do prazo", "republicada com outro número", "a empresa tem vaga que não deu para ler", "a regra mudou")] == ["1"] * 4
    # Publicada no próprio dia da primeira leitura não prova nada: pode ter saído depois dela
    assert linhas["Só na segunda, mas publicadas antes da primeira"].startswith("1.") and linhas["Novas"] == "2"
    assert not any(x in tela for x in ("inventada", "Inventada", "outra-", "https:", "Analista"))
    conferir = (tmp_path / "s/conferir.txt").read_text(encoding="utf-8").splitlines()
    assert conferir[:3] == ["# sumiram", vaga(2)["link"], vaga(7)["link"]] and conferir[3:] == ["# publicadas antes e só na segunda", vaga(51)["link"]]


def contas(linhas):
    """Cada vaga da primeira ou está nas duas ou saiu por um motivo; cada uma da segunda ou está nas duas ou veio por um."""
    def n(campo):
        return int(linhas[campo].split(".")[0])
    a, d = (int(x.split()[0]) for x in linhas["Vagas no lote"].split(", "))
    motivos = [n(c) for c in linhas if c.startswith("Sumiram")]
    voltas, novas, antigas = n("Sumiram, republicada com outro número"), n("Novas"), n("Só na segunda, mas publicadas antes da primeira")
    assert (a, d) == (n("Nas duas") + sum(motivos), n("Nas duas") + voltas + novas + antigas)
    return n("Sumiram sem motivo conhecido"), voltas, novas, antigas


def sem_data(numero):
    return {k: v for k, v in vaga(numero).items() if k != "publicada_em"}


@pytest.mark.parametrize(("antes", "depois", "esperado", "sumiram"), [
    # De duas iguais que saíram, uma voltou: falta uma, e não dá para saber qual das duas
    ([vaga(1), vaga(2)], [vaga(3, publicada="2026-12-28")], (1, 1, 0, 0), [1, 2]),
    ([vaga(1), vaga(2)], [vaga(3, publicada="2026-12-28"), vaga(4, publicada="2026-12-29")], (0, 2, 0, 0), []),
    # Saiu uma e vieram duas iguais: a segunda é vaga nova
    ([vaga(1)], [vaga(3, publicada="2026-12-28"), vaga(4, publicada="2026-12-29")], (0, 1, 1, 0), []),
    # Publicada no dia da primeira leitura, ou sem data, pode ter voltado; antes dela, já estava no ar
    ([vaga(1)], [vaga(3, publicada="2026-12-24")], (0, 1, 0, 0), []), ([vaga(1)], [sem_data(3)], (0, 1, 0, 0), []),
    ([vaga(1)], [vaga(3, publicada="2026-12-23")], (1, 0, 0, 1), [1]),
    ([sem_data(1)], [vaga(3, publicada="2026-12-28")], (0, 1, 0, 0), []), ([sem_data(1)], [], (1, 0, 0, 0), [1]),
    # No último dia do prazo ainda vale; a que saiu pelo prazo não gasta a volta da outra
    ([vaga(1, publicada="2026-10-02")], [vaga(3, publicada="2026-12-28")], (0, 1, 0, 0), []),
    ([vaga(1, publicada="2026-09-26"), vaga(2)], [vaga(3, publicada="2026-12-28")], (0, 1, 0, 0), []),
    # Outra cidade, outro título ou outra empresa é outra vaga
    ([vaga(1)], [vaga(3, publicada="2026-12-28", cidade="Londrina"), vaga(4, publicada="2026-12-28", titulo="Redator"), vaga(5, "outra", publicada="2026-12-28")], (1, 0, 3, 0), [1]),
    # A dúvida de um par não leva o link de outro
    ([vaga(1), vaga(2), vaga(6, "outra")], [vaga(3, publicada="2026-12-28"), vaga(7, "outra", publicada="2026-12-28")], (1, 2, 0, 0), [1, 2]),
])
def test_cada_volta_explica_uma_saida_so(antes, depois, esperado, sumiram, roda, tmp_path):
    _, linhas, _ = roda(lote("2026-12-24", *antes), lote("2026-12-31", *depois), "--saida", str(tmp_path / "s"))
    assert contas(linhas) == esperado
    conferir = (tmp_path / "s/conferir.txt").read_text(encoding="utf-8").splitlines()
    assert conferir[1:conferir.index("# publicadas antes e só na segunda")] == [vaga(n)["link"] for n in sumiram]


def test_vaga_que_sobra_num_termo_nao_cobre_a_que_falta_em_outro(roda):
    def termos(*pares):
        return {"termos": [leitura(r, e, 0, 0)["termos"][0] | {"termo": str(n)} for n, (r, e) in enumerate(pares)]}
    _, linhas, _ = roda(lote("2026-12-24", vaga(1), **termos((1400, 1372), (72, 100))), lote("2026-12-31", vaga(1), **termos((95, 100), (98, 100))))
    assert linhas["Faltaram nas páginas lidas"] == "28 na primeira, 7 na segunda"


def test_mostra_repetidas_faltas_e_o_outro_dominio(roda):
    _, linhas, _ = roda(lote("2026-12-24", vaga(1), **leitura(95, 100, 3, 30)), lote("2026-12-31", vaga(1), **leitura(98, 100, 1, 36)))
    assert linhas["Só na segunda, mas publicadas antes da primeira"] == "0"
    assert linhas["Repetidas entre páginas"] == "6 na primeira, 2 na segunda" and linhas["Faltaram nas páginas lidas"] == "10 na primeira, 4 na segunda"
    assert linhas["Com link em outro domínio"] == "30 na primeira, 36 na segunda. SUBIU: conferir antes de gravar"
    _, linhas, _ = roda(lote("2026-12-24", vaga(1), **leitura(95, 100, 3, 36)), lote("2026-12-31", vaga(1), **leitura(98, 100, 1, 36)))
    assert "SUBIU" not in linhas["Com link em outro domínio"]


def test_lote_antigo_sem_contagens_e_leitura_que_nao_foi_inteira(roda):
    codigo, linhas, _ = roda(lote("2026-12-24", vaga(1)), lote("2026-12-31", vaga(1), situacao="falhou", **leitura(98, 100, 1, 36)))
    assert codigo == 0 and linhas["Com link em outro domínio"] == "sem contagem na primeira, 36 na segunda"
    assert linhas["Faltaram nas páginas lidas"] == "sem contagem na primeira, 4 na segunda"
    assert linhas["Situação"] == "lida e falhou. Leitura que não foi inteira não diz quem sumiu"


@pytest.mark.parametrize("muda", [lambda x: x | {"regra": "s16-v2"}, lambda x: x | {"termos": x["termos"][:1]}, lambda x: {k: v for k, v in x.items() if k != "termos"}])
def test_avisa_quando_a_regra_ou_os_termos_mudaram(muda, roda):
    """Uma grafia nova traz vaga antiga: sem o aviso, ela pareceria perdida pela primeira leitura."""
    antes, depois = lote("2026-12-24", vaga(1), **leitura(98, 100, 1, 36)), lote("2026-12-31", vaga(1), vaga(2, titulo="Redator"), **leitura(98, 100, 1, 36))
    campo = "Só na segunda, mas publicadas antes da primeira"
    assert roda(antes, depois)[1][campo] == "1" and "não são os mesmos" in roda(muda(antes), depois)[1][campo]


def test_ordem_trocada_e_arquivo_ruim(roda, tmp_path):
    assert roda(lote("2026-12-31"), lote("2026-12-24"))[0] == 2
    (tmp_path / "c.json").write_text("SENTINELA", encoding="utf-8")
    assert main(["comparar", str(tmp_path / "a.json"), str(tmp_path / "c.json")]) == 2
