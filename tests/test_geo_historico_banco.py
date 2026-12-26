"""O histórico do painel lido do banco (MOT-418, PR B), contra o PostgREST falso dos testes do gravador.

A prova principal: gravar no banco falso as rodadas de uma pasta (com o gravador de verdade), ler de volta com o
historico_banco e montar o painel das duas pastas; o JSON do painel tem que sair igual, byte a byte.
"""

from __future__ import annotations

import io
import json
import shutil
from datetime import datetime
from pathlib import Path
from urllib.parse import parse_qsl, urlsplit

import geo_demo
import geo_falso as falso
import pytest
from test_geo_banco import AMBIENTE, CHAVE, TEXTO_SECRETO, PostgrestFalso, gravar_arquivo, linha

from motim_crawler.geo import banco, historico_banco
from motim_crawler.geo.__main__ import main as main_geo
from motim_crawler.geo.historico_banco import SAIDA_ARGUMENTO, SAIDA_FALHA, SAIDA_OK, SAIDA_SEM_CONFIGURAR, main
from motim_crawler.http import RespostaHttp
from motim_crawler.relogio import relogio_fixo

RODADAS_DA_PROVA = 4


def _gravar_no_banco(servidor: PostgrestFalso, dados: Path) -> None:
    saida, erro = io.StringIO(), io.StringIO()
    codigo = banco.main(["--dados", str(dados)], transporte=servidor, ambiente=AMBIENTE, saida=saida, erro=erro,
                        dormir=lambda _: None)
    assert codigo == banco.SAIDA_OK, erro.getvalue()


def _ler(servidor: PostgrestFalso, destino: Path, *marcas: str, ambiente=None, pools: Path | None = None):
    saida, erro = io.StringIO(), io.StringIO()
    argumentos = ["--destino", str(destino)]
    if pools is not None:
        argumentos += ["--pools", str(pools)]
    for marca in marcas:
        argumentos += ["--marca", marca]
    codigo = main(argumentos, transporte=servidor, ambiente=AMBIENTE if ambiente is None else ambiente, saida=saida,
                  erro=erro, dormir=lambda _: None)
    for texto in (saida.getvalue(), erro.getvalue()):
        assert CHAVE not in texto and TEXTO_SECRETO not in texto and "CRU-SINTETICO" not in texto
    return codigo, saida.getvalue(), erro.getvalue()


def _linhas(destino: Path, rodada: str) -> list[dict]:
    texto = (destino / "rodadas" / f"{rodada}.jsonl").read_text(encoding="utf-8")
    return [json.loads(l) for l in texto.splitlines()]


def _painel_json(dados: Path, pools: Path, saida: Path) -> bytes:
    erro = io.StringIO()
    codigo = main_geo(["painel", "--dados", str(dados), "--pools", str(pools), "--marca", "motim", "--json", str(saida)],
                      relogio=relogio_fixo(geo_demo_momento()), saida=io.StringIO(), erro=erro)
    assert codigo == 0, erro.getvalue()
    return saida.read_bytes()


def geo_demo_momento():
    from conftest import MOMENTO
    return MOMENTO


@pytest.fixture(scope="module")
def demo(tmp_path_factory) -> Path:
    pasta = tmp_path_factory.mktemp("demo")
    geo_demo.gerar(pasta)
    arquivos = sorted((pasta / "dados" / "rodadas").glob("*.jsonl"))
    # Só as últimas rodadas: o banco falso é uma lista em memória, e 4 dias já cobrem a série e a saúde.
    for arquivo in arquivos[:-RODADAS_DA_PROVA]:
        arquivo.unlink()
    # A rodada de verdade grava cada linha quando a resposta chega, então o arquivo já está em ordem de coleta; o
    # sorteio da demonstração grava motor por motor. Em ordem de coleta (estável no empate, como o id no banco), o
    # painel tem que sair igual byte a byte; fora dela, só a ordem das chaves de alguns dicionários muda.
    for arquivo in arquivos[-RODADAS_DA_PROVA:]:
        linhas = arquivo.read_text(encoding="utf-8").splitlines()
        linhas.sort(key=lambda l: datetime.fromisoformat(json.loads(l)["coletado_em"]))
        arquivo.write_text("".join(l + "\n" for l in linhas), encoding="utf-8", newline="\n")
    return pasta


def test_o_painel_do_banco_e_igual_ao_painel_dos_arquivos(demo, tmp_path, monkeypatch):
    dados = tmp_path / "dados"
    shutil.copytree(demo / "dados", dados)
    rodadas = sorted(p.stem for p in (dados / "rodadas").glob("*.jsonl"))
    assert len(rodadas) == RODADAS_DA_PROVA
    # Uma falha (vai ao banco, nunca ao painel) e uma reexecução mais nova da mesma pergunta, que não pode ganhar.
    primeira = json.loads((dados / "rodadas" / f"{rodadas[-1]}.jsonl").read_text(encoding="utf-8").splitlines()[0])
    falha = {**primeira, "desfecho": "transitorio", "texto": None, "fontes": [], "consultas": [],
             "coletado_em": "2020-01-01T00:00:00+00:00"}
    falha.pop("cru", None)
    (dados / "rodadas" / f"{rodadas[-1]}.falhas.jsonl").write_text(json.dumps(falha) + "\n", encoding="utf-8")
    nova = {**primeira, "texto": "REEXECUCAO-MAIS-NOVA", "coletado_em": "2099-01-01T00:00:00+00:00"}
    with (dados / "rodadas" / f"{rodadas[-1]}.jsonl").open("a", encoding="utf-8", newline="\n") as arquivo:
        arquivo.write(json.dumps(nova) + "\n")
    so_respostas = tmp_path / "so_respostas"
    shutil.copytree(dados, so_respostas)
    for arquivo in (so_respostas / "rodadas").glob("*.falhas.jsonl"):
        arquivo.unlink()

    servidor = PostgrestFalso()
    _gravar_no_banco(servidor, dados)
    # Páginas pequenas e um teto do servidor abaixo da página: a leitura tem que juntar tudo e conferir o total.
    monkeypatch.setattr(historico_banco, "CHAVES_POR_PAGINA", 7)
    monkeypatch.setattr(historico_banco, "RESPOSTAS_POR_PAGINA", 7)
    # Grupos de rodadas menores que a série: a leitura tem que passar por todos, e não só pelo primeiro.
    monkeypatch.setattr(historico_banco, "IDS_POR_LEITURA", 3)
    servidor.teto = 5
    servidor.requisicoes.clear()
    # A posição no log vem da pasta de pools do teste, e não da config/geo real, que muda quando entra uma marca. A
    # inventada vem antes da motim: com a pasta real de hoje, que só tem a motim, sairia marca 1.
    pools = tmp_path / "pools"
    shutil.copytree(demo / "pools", pools)
    falso.escrever_pool(pools, "aroeira-lilas", falso.POOL_ACME.replace("acme", "aroeira-lilas"))
    codigo, saida, _ = _ler(servidor, tmp_path / "historico", "motim", pools=pools)
    assert codigo == SAIDA_OK and f"histórico da marca 2: {RODADAS_DA_PROVA} rodadas" in saida
    # Paginação por chave (revisão da #91, achado 70): offset relê as linhas puladas e o custo cresce ao quadrado.
    pedidos = [parse_qsl(urlsplit(r.url).query) for r in servidor.requisicoes if "/respostas" in r.url]
    assert not any(n == "offset" for p in pedidos for n, _ in p)
    # Em 2 passos (MOT-442, achado 75): as chaves paginadas por id=gt., sem nenhum campo do registro...
    de_chaves = [p for p in pedidos if dict(p)["select"] == historico_banco.CHAVES]
    seguintes = [p for p in de_chaves if any(n == "id" for n, _ in p)]
    assert len(de_chaves) > 2 and seguintes and all(dict(p)["id"].startswith("gt.") for p in seguintes)
    # ...e o registro só pelos ids de cada página, cada linha lida uma vez só (o plano Seq Scan + Sort calcularia o
    # registro de todo o resto do grupo a cada página).
    de_registro = [p for p in pedidos if dict(p)["select"] == historico_banco.COLUNAS]
    assert len(de_registro) > 1 and all(dict(p)["id"].startswith("in.(") for p in de_registro)
    assert len(de_chaves) + len(de_registro) == len(pedidos)

    do_banco = _painel_json(tmp_path / "historico", demo / "pools", tmp_path / "banco.json")
    dos_arquivos = _painel_json(so_respostas, demo / "pools", tmp_path / "arquivos.json")
    assert do_banco == dos_arquivos
    assert b"REEXECUCAO-MAIS-NOVA" not in do_banco


def test_cada_registro_e_calculado_uma_vez_so(tmp_path, monkeypatch):
    # MOT-442, achado 75: o falso conta, como o plano Seq Scan + Sort, cada linha do filtro cujo registro o select
    # pede. Lendo os campos do registro junto com a paginação, cada página pagaria o resto do grupo inteiro.
    dados = tmp_path / "dados"
    for dia in ("2026-12-14", "2026-12-15", "2026-12-16"):
        gravar_arquivo(dados, dia, *(linha(prompt=f"acme-{i:02d}", rodada=dia) for i in range(9)))
    gravar_arquivo(dados, "2026-12-16.falhas", linha(prompt="acme-99", desfecho="erro", texto=None))
    servidor = PostgrestFalso()
    _gravar_no_banco(servidor, dados)
    monkeypatch.setattr(historico_banco, "CHAVES_POR_PAGINA", 4)
    monkeypatch.setattr(historico_banco, "RESPOSTAS_POR_PAGINA", 4)
    servidor.registros_lidos = 0
    assert _ler(servidor, tmp_path / "h", "acme")[0] == SAIDA_OK
    assert servidor.registros_lidos == 27


def test_nunca_pede_o_cru_nem_o_registro_inteiro(tmp_path):
    servidor = PostgrestFalso()
    gravar_arquivo(tmp_path / "dados", "2026-12-16", linha())
    _gravar_no_banco(servidor, tmp_path / "dados")
    servidor.requisicoes.clear()
    assert _ler(servidor, tmp_path / "h", "acme")[0] == SAIDA_OK
    selects = [dict(parse_qsl(urlsplit(r.url).query))["select"] for r in servidor.requisicoes]
    assert selects and all("cru" not in s for s in selects)
    for select in selects:
        assert all(c == "registro" or "registro" not in c or "registro->" in c for c in select.split(","))
        assert "registro" not in select.split(",")
    assert "cru" not in _linhas(tmp_path / "h", "2026-12-16")[0]


def test_so_desfecho_de_resposta_e_em_ordem_de_coleta(tmp_path):
    dados = tmp_path / "dados"
    # No arquivo, a coleta mais tarde vem primeiro (id menor no banco): a leitura tem que reordenar pelo instante,
    # e ordenar só por id daria a ordem errada (revisão da #91, achado 35).
    gravar_arquivo(dados, "2026-12-16",
                   linha(texto="TARDE", coletado_em="2026-12-16T09:00:00+00:00"),
                   linha(texto="CEDO", coletado_em="2026-12-16T04:00:00-03:00"))  # 07:00 UTC: antes da TARDE
    gravar_arquivo(dados, "2026-12-16.falhas",
                   linha(desfecho="transitorio", texto=None, coletado_em="2026-12-16T01:00:00+00:00"))
    servidor = PostgrestFalso()
    _gravar_no_banco(servidor, dados)
    assert _ler(servidor, tmp_path / "h", "acme")[0] == SAIDA_OK
    lidas = _linhas(tmp_path / "h", "2026-12-16")
    assert [l["texto"] for l in lidas] == ["CEDO", "TARDE"]
    assert all(l["desfecho"] == "recebida" for l in lidas)
    # A linha volta com o coletado_em como foi coletado (o do registro), e não o da coluna, em UTC.
    assert lidas[0]["coletado_em"] == "2026-12-16T04:00:00-03:00"


def test_rodada_so_com_falhas_nao_ganha_arquivo(tmp_path):
    dados = tmp_path / "dados"
    gravar_arquivo(dados, "2026-12-15", linha(rodada="2026-12-15"))
    gravar_arquivo(dados, "2026-12-16.falhas", linha(desfecho="erro", texto=None))
    servidor = PostgrestFalso()
    _gravar_no_banco(servidor, dados)
    assert len(servidor.tabelas["rodadas"]) == 2
    assert _ler(servidor, tmp_path / "h", "acme")[0] == SAIDA_OK
    assert sorted(p.name for p in (tmp_path / "h" / "rodadas").iterdir()) == ["2026-12-15.jsonl"]


def test_so_a_marca_pedida(tmp_path):
    dados = tmp_path / "dados"
    gravar_arquivo(dados, "2026-12-16", linha(), linha(marca="outra", prompt="outra-01"))
    servidor = PostgrestFalso()
    _gravar_no_banco(servidor, dados)
    assert _ler(servidor, tmp_path / "h", "acme")[0] == SAIDA_OK
    assert [l["marca"] for l in _linhas(tmp_path / "h", "2026-12-16")] == ["acme"]
    assert _ler(servidor, tmp_path / "h2", "acme", "outra")[0] == SAIDA_OK
    assert sorted(l["marca"] for l in _linhas(tmp_path / "h2", "2026-12-16")) == ["acme", "outra"]


@pytest.mark.parametrize("defeito", ["contagem_a_mais", "contagem_a_menos", "contagem_errada_nas_rodadas",
                                     "sem_contagem", "erro_no_meio"])
def test_leitura_incompleta_fica_vermelha_e_nao_escreve_nada(tmp_path, defeito):
    dados = tmp_path / "dados"
    gravar_arquivo(dados, "2026-12-16", *(linha(prompt=f"acme-{i:02d}") for i in range(12)))
    servidor = PostgrestFalso()
    _gravar_no_banco(servidor, dados)
    if defeito == "contagem_a_mais":
        servidor.contagem_a_mais, servidor.contagem_so_em = 1, "respostas"
    elif defeito == "contagem_a_menos":
        servidor.contagem_a_mais, servidor.contagem_so_em = -1, "respostas"
    elif defeito == "contagem_errada_nas_rodadas":
        servidor.contagem_a_mais, servidor.contagem_so_em = 1, "rodadas"
    elif defeito == "sem_contagem":
        servidor.sem_contagem = True
    else:
        # A leitura das rodadas passa; a das respostas recebe um 400 (não passageiro).
        original = servidor.__call__

        def com_erro(req, _original=original):
            if "/respostas" in req.url and req.metodo == "GET":
                return RespostaHttp(400, {}, b'{"code":"PGRST100","message":"falha sintetica"}')
            return _original(req)

        servidor = com_erro  # type: ignore[assignment]
    codigo, _, erro = _ler(servidor, tmp_path / "h", "acme")
    assert codigo == SAIDA_FALHA and "Nada foi escrito" in erro
    assert not (tmp_path / "h").exists()


def test_argumentos_e_ambiente(tmp_path):
    servidor = PostgrestFalso()
    assert _ler(servidor, tmp_path / "h", "Acme")[0] == SAIDA_ARGUMENTO
    assert _ler(servidor, tmp_path / "h", "acme\n")[0] == SAIDA_ARGUMENTO
    ocupada = tmp_path / "ocupada"
    ocupada.mkdir()
    (ocupada / "x").write_text("x", encoding="utf-8")
    assert _ler(servidor, ocupada, "acme")[0] == SAIDA_ARGUMENTO
    assert _ler(servidor, tmp_path / "h", "acme", ambiente={})[0] == SAIDA_SEM_CONFIGURAR
    assert servidor.requisicoes == []


def test_le_tambem_as_marcas_da_pasta_a_mais(tmp_path, monkeypatch):
    # MOT-538: sem --marca o histórico é o de todas as marcas do cadastro, e o cadastro é a soma das duas pastas. Sem a
    # pasta a mais, o painel da marca de fora sumiria sem erro nenhum.
    dados, publica, de_fora = tmp_path / "dados", tmp_path / "pools", tmp_path / "pasta-de-fora"
    gravar_arquivo(dados, "2026-12-16", linha(), linha(marca="outra", prompt="outra-01"))
    servidor = PostgrestFalso()
    _gravar_no_banco(servidor, dados)
    falso.escrever_pool(publica)
    falso.escrever_pool(de_fora, "outra", falso.POOL_ACME.replace('slug = "acme"', 'slug = "outra"')
                        .replace('id = "acme-', 'id = "outra-'))
    (de_fora / "cadastro.toml").write_text('marcas = ["outra"]\n', encoding="utf-8")
    codigo, saida, _ = _ler(servidor, tmp_path / "h", pools=publica)
    assert codigo == SAIDA_OK and saida.splitlines() == ["histórico da marca 1: 1 rodadas, 1 respostas"]
    assert [l["marca"] for l in _linhas(tmp_path / "h", "2026-12-16")] == ["acme"]
    monkeypatch.setenv("MOTIM_GEO_CADASTRO", str(de_fora))
    codigo, saida, _ = _ler(servidor, tmp_path / "h2", pools=publica)
    assert codigo == SAIDA_OK and saida.splitlines() == ["histórico da marca 1: 1 rodadas, 1 respostas",
                                                         "histórico da marca 2: 1 rodadas, 1 respostas"]
    assert sorted(l["marca"] for l in _linhas(tmp_path / "h2", "2026-12-16")) == ["acme", "outra"]
