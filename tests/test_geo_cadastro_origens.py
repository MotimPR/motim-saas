"""O cadastro das marcas em mais de uma pasta (MOT-538).

O repositório é público, e o cadastro de uma marca diz quem é cliente, quais são os concorrentes e as perguntas. A pasta
de sempre (``config/geo``) continua valendo; ``MOTIM_GEO_CADASTRO`` aponta uma pasta a mais, de fora do repositório, com
as marcas que não podem estar aqui. Estes testes fixam as regras dessa pasta a mais:

- ela precisa da lista das marcas (``cadastro.toml``), e a lista tem de bater com os arquivos: arquivo que some e
  ``.toml`` solto são erro, e pasta sem marca nenhuma (lista vazia) é válida e não muda nada;
- a mesma marca em duas pastas é erro;
- a posição da marca é a ordem do nome do arquivo na soma das pastas, a mesma regra de uma pasta só;
- cadastro que não fecha é erro para todas as marcas, antes de qualquer chamada paga, e também para a lista de dias já
  coletados, que vai por posição ao job que paga;
- as mensagens dizem a pasta pelo número e as marcas pela quantidade, porque o log é público;
- toda chamada que lê o cadastro passa por ``pastas_do_cadastro``: uma que esquecesse leria só a pasta pública, com
  outra posição para cada marca.

As marcas aqui são inventadas.
"""

from __future__ import annotations

import ast
import io
import json
import re
import shutil
from datetime import datetime, timedelta, timezone
from pathlib import Path

import geo_falso as falso
import pytest
from test_geo_banco import AMBIENTE
from test_geo_rodada_do_dia_ja_coletada import _servidor

from motim_crawler.geo import amostra, banco, classificar_rodada, historico_banco
from motim_crawler.geo import __main__ as cli
from motim_crawler.geo.__main__ import SAIDA_OK, main
from motim_crawler.geo.config import PASTA_POOLS_PADRAO, VARIAVEL_CADASTRO, pastas_do_cadastro
from motim_crawler.geo.pool import (ARQUIVOS_DE_APOIO, LISTA_DE_MARCAS, ErroPool, carregar_pools, conferir_cadastro,
                                    pasta_da_marca, posicoes)
from motim_crawler.http import Requisicao
from motim_crawler.relogio import relogio_fixo

AGORA = datetime(2026, 12, 17, 15, 17, tzinfo=timezone.utc)
# Slugs que não aparecem em nenhuma palavra das mensagens: achar um deles numa mensagem é achar o nome da marca.
PUBLICAS = ("graviola", "umbuzeiro")
PRIVADAS = ("cajarana", "pitombeira")
TODAS = (*PUBLICAS, *PRIVADAS)


def _pool(slug: str) -> str:
    return falso.POOL_ACME.replace('slug = "acme"', f'slug = "{slug}"').replace('id = "acme-', f'id = "{slug}-')


def _lista(pasta: Path, marcas) -> None:
    pasta.mkdir(parents=True, exist_ok=True)
    (pasta / LISTA_DE_MARCAS).write_text(f"marcas = {json.dumps(list(marcas))}\n", encoding="utf-8")


@pytest.fixture
def publica(tmp_path: Path) -> Path:
    pasta = tmp_path / "publica"
    for slug in PUBLICAS:
        falso.escrever_pool(pasta, slug, _pool(slug))
    shutil.copy(PASTA_POOLS_PADRAO / "tipos_de_fonte.toml", pasta / "tipos_de_fonte.toml")
    return pasta


@pytest.fixture
def privada(tmp_path: Path) -> Path:
    pasta = tmp_path / "pasta-de-fora"
    for slug in PRIVADAS:
        falso.escrever_pool(pasta, slug, _pool(slug))
    _lista(pasta, PRIVADAS)
    return pasta


class NenhumaChamada:
    """Transporte que reprova qualquer chamada: cadastro que não fecha não pode chegar a motor nenhum."""

    def __init__(self) -> None:
        self.chamadas: list[Requisicao] = []

    def __call__(self, requisicao: Requisicao):
        self.chamadas.append(requisicao)
        raise AssertionError(f"chamada paga com o cadastro quebrado: {requisicao.url}")


def _sem_nome(mensagem: str, *pastas: Path) -> None:
    """A mensagem não diz o slug de marca nenhuma nem o caminho da pasta a mais."""
    for slug in TODAS:
        assert slug not in mensagem, mensagem
    for pasta in pastas:
        assert str(pasta) not in mensagem and pasta.name not in mensagem, mensagem


# --- uma pasta só: nada muda ---------------------------------------------------------------------------------------


def test_uma_pasta_so_segue_igual_por_caminho_texto_ou_sequencia(publica: Path):
    esperado = {"graviola": 1, "umbuzeiro": 2}
    for cadastro in (publica, str(publica), (publica,), [str(publica)]):
        assert posicoes(cadastro) == esperado
        assert [p.slug for p in carregar_pools(cadastro)] == list(esperado)
    # A primeira pasta não precisa de lista: é a de sempre.
    assert not (publica / LISTA_DE_MARCAS).exists()
    with pytest.raises(ErroPool, match="nenhuma pasta de pools"):
        carregar_pools(())


def test_a_lista_na_primeira_pasta_e_opcional_mas_quando_existe_tem_de_bater(publica: Path):
    _lista(publica, PUBLICAS)
    assert [p.slug for p in carregar_pools(publica)] == list(PUBLICAS)
    # A lista é arquivo de apoio: nunca vira pool nem ganha posição.
    assert LISTA_DE_MARCAS in ARQUIVOS_DE_APOIO and posicoes(publica) == {"graviola": 1, "umbuzeiro": 2}
    _lista(publica, PUBLICAS[:1])
    with pytest.raises(ErroPool, match="pasta 1 do cadastro: a lista de marcas não bate") as erro:
        carregar_pools(publica)
    _sem_nome(str(erro.value))


# --- duas pastas ---------------------------------------------------------------------------------------------------


def test_a_posicao_e_a_ordem_do_nome_do_arquivo_na_soma_das_pastas(publica: Path, privada: Path):
    cadastro = (publica, privada)
    assert posicoes(cadastro) == {"cajarana": 1, "graviola": 2, "pitombeira": 3, "umbuzeiro": 4}
    pools = carregar_pools(cadastro)
    assert [p.slug for p in pools] == ["cajarana", "graviola", "pitombeira", "umbuzeiro"]
    # A ordem das pastas não muda a posição: só o nome do arquivo conta.
    _lista(publica, PUBLICAS)
    assert posicoes((privada, publica)) == posicoes(cadastro)
    # Com --marca, a posição continua a da soma (contar só as pedidas chamaria a marca 3 de marca 1).
    assert [p.slug for p in carregar_pools(cadastro, ("pitombeira",))] == ["pitombeira"]
    assert pasta_da_marca(cadastro, "pitombeira") == privada and pasta_da_marca(cadastro, "graviola") == publica


def test_a_ordem_e_a_do_nome_com_a_extensao_tambem_entre_pastas(tmp_path: Path):
    # "beta-x.toml" vem antes de "beta.toml" ("-" antes de "."), como numa pasta só: ordenar pelo slug inverteria.
    publica, privada = tmp_path / "a", tmp_path / "b"
    falso.escrever_pool(publica, "beta", _pool("beta"))
    falso.escrever_pool(privada, "beta-x", _pool("beta-x"))
    _lista(privada, ["beta-x"])
    assert posicoes((publica, privada)) == {"beta-x": 1, "beta": 2}
    juntas = tmp_path / "juntas"
    for slug in ("beta", "beta-x"):
        falso.escrever_pool(juntas, slug, _pool(slug))
    assert posicoes(juntas) == posicoes((publica, privada))


def test_pasta_a_mais_sem_marca_nenhuma_e_igual_a_nao_ter_a_pasta(publica: Path, tmp_path: Path):
    vazia = tmp_path / "vazia"
    _lista(vazia, [])
    assert posicoes((publica, vazia)) == posicoes(publica)
    assert carregar_pools((publica, vazia)) == carregar_pools(publica)


def test_a_mesma_marca_em_duas_pastas_e_erro(publica: Path, privada: Path):
    falso.escrever_pool(privada, "graviola", _pool("graviola"))
    _lista(privada, (*PRIVADAS, "graviola"))
    with pytest.raises(ErroPool, match="pasta 2 do cadastro: 1 marcas que já estão em outra pasta") as erro:
        carregar_pools((publica, privada))
    _sem_nome(str(erro.value), privada)
    # Para rotular o log, a marca repetida conta uma vez só, e a pasta dela é a primeira.
    assert posicoes((publica, privada)) == {"cajarana": 1, "graviola": 2, "pitombeira": 3, "umbuzeiro": 4}
    assert pasta_da_marca((publica, privada), "graviola") == publica


def _sem_lista(pasta: Path) -> None:
    (pasta / LISTA_DE_MARCAS).unlink()


def _arquivo_some(pasta: Path) -> None:
    (pasta / "cajarana.toml").unlink()


def _toml_solto(pasta: Path) -> None:
    falso.escrever_pool(pasta, "seriguela", _pool("seriguela"))


def _maiuscula_no_arquivo(pasta: Path) -> None:
    (pasta / "cajarana.toml").rename(pasta / "Cajarana.toml")


def _escrever(texto: str):
    def _muda(pasta: Path) -> None:
        (pasta / LISTA_DE_MARCAS).write_text(texto, encoding="utf-8")
    return _muda


@pytest.mark.parametrize("quebra, trecho", [
    (_sem_lista, "pasta 2 do cadastro sem a lista de marcas"),
    (lambda pasta: shutil.rmtree(pasta), "pasta 2 do cadastro não encontrada"),
    (_arquivo_some, "não bate com os arquivos (1 na lista sem arquivo, 0 arquivos fora da lista)"),
    (_toml_solto, "não bate com os arquivos (0 na lista sem arquivo, 1 arquivos fora da lista)"),
    (_maiuscula_no_arquivo, "não bate com os arquivos (1 na lista sem arquivo, 1 arquivos fora da lista)"),
    (_escrever('marcas = ["cajarana", "pitombeira", "cajarana"]\n'), "a lista de marcas tem marca repetida"),
    (_escrever('marcas = "cajarana"\n'), "precisa ser uma lista de slugs"),
    (_escrever('marcas = ["Cajarana", "pitombeira"]\n'), "precisa ser uma lista de slugs"),
    (_escrever('marcas = ["cajarana", 7]\n'), "precisa ser uma lista de slugs"),
    (_escrever('marcas = ["cajarana\\n", "pitombeira"]\n'), "precisa ser uma lista de slugs"),
    (_escrever('marcas = ["cajarana", "pitombeira"]\nseriguela = 1\n'), "com 1 chaves desconhecidas"),
    (_escrever("outra = 1\n"), "sem as chaves: marcas"),
    (_escrever('marcas = ["cajarana"\n'), "lista de marcas ilegível: TOML inválido"),
    (_escrever("marcas = [\"cajarana\"]\n".encode("utf-16").decode("latin-1")), "lista de marcas ilegível"),
])
def test_pasta_a_mais_que_nao_fecha_e_erro_para_todas_as_marcas(publica: Path, privada: Path, quebra, trecho: str):
    quebra(privada)
    with pytest.raises(ErroPool) as erro:
        carregar_pools((publica, privada))
    assert trecho in str(erro.value)
    _sem_nome(str(erro.value), privada)
    # Pedir só uma marca da pasta pública não contorna: rodar parte das marcas trocaria as posições.
    with pytest.raises(ErroPool):
        carregar_pools((publica, privada), ("graviola",))
    with pytest.raises(ErroPool):
        conferir_cadastro((publica, privada))


def test_posicoes_so_le_nomes_e_nao_recusa(publica: Path, privada: Path):
    # A posição rotula o log mesmo com o cadastro quebrado; quem recusa é carregar_pools, antes de pagar.
    _sem_lista(privada)
    assert posicoes((publica, privada)) == {"cajarana": 1, "graviola": 2, "pitombeira": 3, "umbuzeiro": 4}
    assert posicoes((publica, privada.parent / "nao-existe")) == posicoes(publica)


# --- a pasta a mais vem do ambiente --------------------------------------------------------------------------------


def test_pastas_do_cadastro_le_a_pasta_a_mais_do_ambiente(publica: Path, privada: Path, monkeypatch):
    monkeypatch.delenv(VARIAVEL_CADASTRO, raising=False)
    assert pastas_do_cadastro(publica) == (publica,) and pastas_do_cadastro(str(publica)) == (publica,)
    monkeypatch.setenv(VARIAVEL_CADASTRO, "   ")
    assert pastas_do_cadastro(publica) == (publica,)
    monkeypatch.setenv(VARIAVEL_CADASTRO, f" {privada} ")
    assert pastas_do_cadastro(publica) == (publica, privada)


def _cli(*argumentos: str, transporte=None):
    saida, erro = io.StringIO(), io.StringIO()
    transporte = transporte if transporte is not None else NenhumaChamada()
    codigo = main(list(argumentos), transporte=transporte, relogio=relogio_fixo(AGORA), saida=saida, erro=erro,
                  dormir=lambda _: None)
    return codigo, saida.getvalue(), erro.getvalue(), transporte


def test_a_cli_soma_a_pasta_do_ambiente_em_contar_rodada_e_painel(publica: Path, privada: Path, tmp_path: Path,
                                                                  monkeypatch):
    monkeypatch.setenv("MOTIM_ANTHROPIC_TOKEN", falso.CHAVE_FALSA)
    monkeypatch.delenv(VARIAVEL_CADASTRO, raising=False)
    assert _cli("contar", "--pools", str(publica))[:2] == (SAIDA_OK, "2\n")
    monkeypatch.setenv(VARIAVEL_CADASTRO, str(privada))
    assert _cli("contar", "--pools", str(publica))[:2] == (SAIDA_OK, "4\n")
    # A rodada cobre as 4 marcas, e o log as chama pela posição na soma das pastas.
    dados = tmp_path / "dados"
    transporte = falso.TransporteGeoFalso(claude=[falso.claude()] * 8)
    codigo, saida, erro, _ = _cli("rodada", "--pools", str(publica), "--dados", str(dados), "--motor", "claude",
                                  "--apply", transporte=transporte)
    assert codigo == SAIDA_OK, erro
    assert transporte.chamadas("claude") == 8
    gravadas = (dados / "rodadas" / "2026-12-17.jsonl").read_text(encoding="utf-8")
    assert {json.loads(linha)["marca"] for linha in gravadas.splitlines()} == set(TODAS)
    _sem_nome(saida + erro)
    # A lista de dias já coletados usa a posição da soma: a 3 é a pitombeira, que só existe com a pasta a mais.
    codigo, saida, _, transporte = _cli("rodada", "--pools", str(publica), "--dados", str(tmp_path / "outra"),
                                        "--motor", "claude", "--marca", "pitombeira", "--apply",
                                        "--ja-coletadas", "3:2026-12-17")
    assert codigo == cli.SAIDA_JA_COLETADA and transporte.chamadas == [] and "marca 3" in saida
    # O painel da marca 3 lê os links e o texto dela na pasta dela, e os tipos de fonte na pasta dos pools.
    (privada / "links").mkdir()
    (privada / "links" / "pitombeira.toml").write_text(
        '[[links]]\nurl = "https://veiculo.example/materia"\nveiculo = "Veículo"\ntipo = "materia"\n'
        'publicado = 2026-12-01\ntitulo = "Matéria sintética"\n', encoding="utf-8")
    (privada / "painel").mkdir()
    (privada / "painel" / "pitombeira.toml").write_text(
        'artigo = "a"\ncategoria = "doceria"\ncategoria_plural = "docerias"\nartigo_categoria = "a"\n',
        encoding="utf-8")
    destino = tmp_path / "paineis" / "3.json"
    codigo, saida, erro, _ = _cli("painel", "--pools", str(publica), "--dados", str(dados), "--posicao", "3",
                                  "--json", str(destino))
    assert codigo == SAIDA_OK, erro
    painel = json.loads(destino.read_text(encoding="utf-8"))
    assert painel["marca"]["slug"] == "pitombeira"
    assert not painel["fontes"]["links"]["cadastro_vazio"]
    assert "docerias" in destino.read_text(encoding="utf-8")
    assert "painel da marca 3 gravado em JSON" in saida
    _sem_nome(saida + erro)
    # A marca da pasta pública não enxerga os links da outra pasta.
    destino_publica = tmp_path / "paineis" / "2.json"
    assert _cli("painel", "--pools", str(publica), "--dados", str(dados), "--posicao", "2",
                "--json", str(destino_publica))[0] == SAIDA_OK
    assert json.loads(destino_publica.read_text(encoding="utf-8"))["fontes"]["links"]["cadastro_vazio"]


@pytest.mark.parametrize("quebra", [_sem_lista, _arquivo_some, _toml_solto, lambda pasta: shutil.rmtree(pasta)])
def test_cadastro_que_nao_fecha_nao_chama_motor_nenhum(publica: Path, privada: Path, tmp_path: Path, monkeypatch,
                                                       quebra):
    monkeypatch.setenv("MOTIM_ANTHROPIC_TOKEN", falso.CHAVE_FALSA)
    monkeypatch.setenv(VARIAVEL_CADASTRO, str(privada))
    quebra(privada)
    # Sem --apply é a chamada do passo "dia" do workflow, que vem antes do passo pago. O código é 1, nunca 0 (coletar)
    # nem 3 (dia já coletado): com 1 o "dia" fica vermelho e o pago não roda (em test_geo_workflow_publico,
    # test_dia_com_outro_codigo_fica_vermelho_sem_argumentos).
    for extra in ((), ("--marca", "graviola"), ("--apply",), ("--apply", "--marca", "graviola")):
        codigo, saida, erro, transporte = _cli("rodada", "--pools", str(publica), "--dados", str(tmp_path / "dados"),
                                               "--motor", "claude", *extra)
        assert codigo == cli.SAIDA_FALHA == 1 and transporte.chamadas == []
        assert "pasta 2 do cadastro" in erro
        _sem_nome(saida + erro, privada)
    assert not (tmp_path / "dados").exists()
    assert _cli("contar", "--pools", str(publica))[0] != SAIDA_OK


def _dias_ja_coletados(servidor):
    # 15 h depois, já em 18/12 em Brasília: a janela de 8 dias começa em 10/12, como no teste de onde vem o servidor.
    saida, erro = io.StringIO(), io.StringIO()
    codigo = banco.main(["--ja-coletadas"], transporte=servidor, ambiente=AMBIENTE, saida=saida, erro=erro,
                        dormir=lambda _: None, relogio=relogio_fixo(AGORA + timedelta(hours=15)))
    return codigo, saida.getvalue(), erro.getvalue()


def test_banco_lista_os_dias_ja_coletados_pela_posicao_da_soma_e_recusa_cadastro_quebrado(tmp_path: Path, monkeypatch):
    # As marcas do servidor falso: acme e gama na pasta pública, beta na pasta a mais. Só os nomes contam.
    publica, privada = tmp_path / "publica", tmp_path / "pasta-de-fora"
    for pasta, slugs in ((publica, ("acme", "gama")), (privada, ("beta",))):
        pasta.mkdir()
        for slug in slugs:
            (pasta / f"{slug}.toml").write_text("", encoding="utf-8")
    _lista(privada, ["beta"])
    monkeypatch.setattr(banco, "PASTA_POOLS_PADRAO", publica)
    monkeypatch.delenv(VARIAVEL_CADASTRO, raising=False)
    assert _dias_ja_coletados(_servidor())[:2] == (banco.SAIDA_OK, "1:2026-12-10 1:2026-12-17 2:2026-12-16\n")
    # Com a pasta a mais, a gama é a 3: é a posição que o job que paga vai calcular.
    monkeypatch.setenv(VARIAVEL_CADASTRO, str(privada))
    assert _dias_ja_coletados(_servidor())[:2] == (banco.SAIDA_OK, "1:2026-12-10 1:2026-12-17 3:2026-12-16\n")
    # Cadastro que não fecha: sem lista nenhuma, e sem ir ao banco. Uma lista com as posições erradas pularia o dia de
    # outra marca.
    for quebra in (_sem_lista, lambda pasta: shutil.rmtree(pasta)):
        quebra(privada)
        servidor = _servidor()
        codigo, saida, erro = _dias_ja_coletados(servidor)
        assert (codigo, saida) == (banco.SAIDA_FALHA, "") and servidor.requisicoes == []
        assert "pasta 2 do cadastro" in erro and "não há lista" in erro
        assert "beta" not in erro and str(privada) not in erro and privada.name not in erro


def test_a_primeira_pasta_ausente_tambem_e_erro(tmp_path: Path, privada: Path, monkeypatch):
    # Com a pasta dos pools errada e a pasta a mais boa, a lista de dias sairia só com as posições da pasta a mais.
    ausente = tmp_path / "nao-existe"
    with pytest.raises(ErroPool, match="^pasta 1 do cadastro não encontrada$"):
        conferir_cadastro((ausente, privada))
    monkeypatch.setenv(VARIAVEL_CADASTRO, str(privada))
    servidor, saida, erro = _servidor(), io.StringIO(), io.StringIO()
    codigo = banco.main(["--ja-coletadas", "--pools", str(ausente)], transporte=servidor, ambiente=AMBIENTE, saida=saida,
                        erro=erro, dormir=lambda _: None, relogio=relogio_fixo(AGORA + timedelta(hours=15)))
    assert (codigo, saida.getvalue()) == (banco.SAIDA_FALHA, "") and servidor.requisicoes == []
    assert "pasta 1 do cadastro não encontrada" in erro.getvalue()
    _sem_nome(erro.getvalue(), privada, ausente)


def test_lista_que_o_sistema_nao_deixa_ler_e_erro_so_com_o_tipo(publica: Path, privada: Path):
    # A mensagem do sistema traz o caminho inteiro da pasta a mais: ao log vai só o tipo do erro.
    (privada / LISTA_DE_MARCAS).unlink()
    (privada / LISTA_DE_MARCAS).mkdir()
    with pytest.raises(ErroPool) as erro:
        conferir_cadastro((publica, privada))
    assert re.fullmatch(r"pasta 2 do cadastro: lista de marcas ilegível: [A-Za-z]+Error", str(erro.value))
    _sem_nome(str(erro.value), privada)


def test_a_amostra_acha_a_marca_da_pasta_a_mais(publica: Path, privada: Path, tmp_path: Path, monkeypatch):
    # Comportamento, e não a forma da chamada: a guarda por AST abaixo não vê o leitor chamado de outro jeito.
    def sortear() -> tuple[int, str]:
        erro = io.StringIO()
        codigo = amostra.main(["sortear", "--marca", "cajarana", "--pools", str(publica), "--dados",
                               str(tmp_path / "dados"), "--saida", str(tmp_path / "amostra")], saida=io.StringIO(),
                              erro=erro)
        return codigo, erro.getvalue()

    assert "1 de 1 marcas pedidas não têm pool" in sortear()[1]
    monkeypatch.setenv(VARIAVEL_CADASTRO, str(privada))
    codigo, erro = sortear()
    # Passou do cadastro e parou na falta de respostas.
    assert codigo == amostra.SAIDA_FALHA and "candidatas para uma amostra" in erro and "pool" not in erro


# --- nenhuma chamada esquece a pasta a mais ------------------------------------------------------------------------

LEITORES = {"carregar_pools", "posicoes_dos_pools", "pasta_da_marca", "conferir_cadastro"}
MODULOS = (cli, amostra, banco, classificar_rodada, historico_banco)


def _chamadas_fora_da_regra(fonte: str) -> list[int]:
    """As linhas em que um leitor do cadastro recebe outra coisa que não o resultado de ``pastas_do_cadastro``.

    Vale ``pastas_do_cadastro(...)`` direto no argumento, ou o nome ``cadastro``, desde que toda atribuição a esse nome
    no módulo seja ``cadastro = pastas_do_cadastro(...)``.
    """
    arvore = ast.parse(fonte)

    def _e_a_funcao(no: ast.AST) -> bool:
        return isinstance(no, ast.Call) and isinstance(no.func, ast.Name) and no.func.id == "pastas_do_cadastro"

    fora = []
    for no in ast.walk(arvore):
        if isinstance(no, ast.Assign) and any(isinstance(a, ast.Name) and a.id == "cadastro" for a in no.targets):
            if not _e_a_funcao(no.value):
                fora.append(no.lineno)
        if isinstance(no, ast.Call) and isinstance(no.func, ast.Name) and no.func.id in LEITORES:
            primeiro = no.args[0] if no.args else None
            if not (_e_a_funcao(primeiro) or (isinstance(primeiro, ast.Name) and primeiro.id == "cadastro")):
                fora.append(no.lineno)
    return sorted(fora)


@pytest.mark.parametrize("modulo", MODULOS, ids=lambda m: m.__name__.rsplit(".", 1)[-1])
def test_toda_chamada_que_le_o_cadastro_passa_pelas_pastas_do_cadastro(modulo):
    fonte = Path(modulo.__file__).read_text(encoding="utf-8")
    assert any(nome in fonte for nome in LEITORES), "o módulo deixou de ler o cadastro: tire-o de MODULOS"
    assert _chamadas_fora_da_regra(fonte) == []


def test_a_guarda_das_chamadas_pega_a_chamada_que_esquece():
    certo = "cadastro = pastas_do_cadastro(x)\ncarregar_pools(cadastro)\nposicoes_dos_pools(pastas_do_cadastro(y))\n"
    assert _chamadas_fora_da_regra(certo) == []
    assert _chamadas_fora_da_regra("carregar_pools(args.pools or PASTA_POOLS_PADRAO, ())\n") == [1]
    assert _chamadas_fora_da_regra("posicoes_dos_pools(pasta_pools)\n") == [1]
    assert _chamadas_fora_da_regra("cadastro = pasta_pools\ncarregar_pools(cadastro)\n") == [1]
    assert _chamadas_fora_da_regra("pasta_da_marca(pasta_pools, slug)\n") == [1]


def test_todo_modulo_que_le_o_cadastro_esta_na_guarda():
    # Um módulo novo do GEO que leia o cadastro entra em MODULOS: sem isto a guarda acima não o veria.
    pasta = Path(cli.__file__).parent
    com_leitor = set()
    for arquivo in pasta.glob("*.py"):
        arvore = ast.parse(arquivo.read_text(encoding="utf-8"))
        if any(isinstance(no, ast.Call) and isinstance(no.func, ast.Name) and no.func.id in LEITORES
               for no in ast.walk(arvore)):
            com_leitor.add(arquivo.name)
    # pool.py define os leitores e os chama entre si, com as pastas já resolvidas. alfinete.py é o passo que cria a
    # pasta a mais e confere o cadastro antes de qualquer outro declarar a origem: ele monta as duas pastas à mão, e
    # nenhuma marca é lida por ele.
    assert com_leitor - {"pool.py", "alfinete.py"} == {Path(m.__file__).name for m in MODULOS}
