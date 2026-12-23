"""A gravação das rodadas no Supabase, contra um PostgREST falso em memória. Marcas, textos e chaves são sintéticos."""

from __future__ import annotations

import io
import json
from datetime import datetime, timezone
from pathlib import Path
from urllib.parse import parse_qsl, urlsplit

import pytest

from motim_crawler.geo import banco
from motim_crawler.geo.banco import SAIDA_ARGUMENTO, SAIDA_DESCARTOU, SAIDA_FALHA, SAIDA_OK, SAIDA_SEM_CONFIGURAR, main
from motim_crawler.http import FalhaRede, Requisicao, RespostaHttp

CHAVE = "sb_secret_ChaveSinteticaDeTeste0123456789"
URL = "https://abcdefghij0123456789.supabase.co"
AMBIENTE = {"SUPABASE_URL": URL, "SUPABASE_SECRET_KEY": CHAVE, "GITHUB_RUN_ID": "4242"}
TEXTO_SECRETO = "TEXTO-DA-RESPOSTA-QUE-NAO-PODE-IR-PARA-O-LOG"

_UNICAS = {"rodadas": ("marca", "rodada"), "respostas": ("rodada_id", "motor", "prompt_id", "coletado_em"),
           "fontes": ("resposta_id", "posicao"), "paineis": ("rodada_id", "versao_calculo")}
_CONFLITO = {t: ",".join(c) for t, c in _UNICAS.items()}


class PostgrestFalso:
    """O pedaço do PostgREST que o gravador usa: POST com on_conflict e GET com eq, in, gt, gte, order e limit.

    Em ``paineis``, o POST é upsert (merge-duplicates: a linha que existe é atualizada). O select aceita apelido
    (``instante:coletado_em``) e caminho JSON (``versao:leitura->versao``, ``texto:registro->texto``). Com
    ``prefer: count=exact``, devolve o ``content-range`` com o total do filtro (``contagem_a_mais`` o falseia e
    ``sem_contagem`` o omite).

    Como o Postgres, sem ``order`` não há ordem garantida: o GET sem ``order=id`` é recusado (revisão da #91, achado
    25), e as linhas são devolvidas na ordem inversa da inserção antes de ordenar. ``registros_lidos`` conta, como o
    plano Seq Scan + Sort, cada linha do filtro cujo ``registro`` o select pede, antes de cortar no ``limit`` (achado 75).
    """

    def __init__(self) -> None:
        self.tabelas: dict[str, list[dict]] = {t: [] for t in _UNICAS}
        self.proximo_id = 1
        self.requisicoes: list[Requisicao] = []
        self.falhas: list[RespostaHttp | Exception] = []  # devolvidas antes de atender, uma por chamada
        self.engolir: set[str] = set()  # tabelas cujo POST responde 201 sem gravar
        self.teto = 1000  # max_rows do PostgREST: linhas por GET, mesmo com limit maior
        self.contagem_a_mais = 0  # negativo: o servidor conta menos linhas do que devolve
        self.contagem_so_em: str | None = None  # a contagem errada só nesta tabela (None: em todas)
        self.sem_contagem = False
        self.registros_lidos = 0

    def __call__(self, req: Requisicao) -> RespostaHttp:
        self.requisicoes.append(req)
        partes = urlsplit(req.url)
        assert f"{partes.scheme}://{partes.netloc}" == URL
        assert partes.path.startswith("/rest/v1/")
        if self.falhas:
            falha = self.falhas.pop(0)
            if isinstance(falha, Exception):
                raise falha
            return falha
        tabela = partes.path[len("/rest/v1/"):]
        consulta = parse_qsl(partes.query)
        if req.metodo == "POST":
            return self._post(tabela, dict(consulta), req)
        if req.metodo == "GET":
            return self._get(tabela, consulta, req)
        raise AssertionError(req.metodo)

    def _post(self, tabela: str, consulta: dict, req: Requisicao) -> RespostaHttp:
        assert req.cabecalhos["content-profile"] == "geo"
        atualizar = tabela == "paineis"
        resolucao = "merge-duplicates" if atualizar else "ignore-duplicates"
        assert req.cabecalhos["prefer"] == f"resolution={resolucao},return=minimal"
        assert consulta == {"on_conflict": _CONFLITO[tabela]}
        linhas = json.loads(req.corpo.decode("utf-8"))
        if tabela not in self.engolir:
            for linha in linhas:
                for coluna in ("coletado_em", "gerado_em"):
                    if coluna in linha:
                        # Como o Postgres: timestamptz guardado como instante e devolvido em UTC, +00:00.
                        linha[coluna] = datetime.fromisoformat(linha[coluna]).astimezone(timezone.utc).isoformat()
                chave = tuple(linha[c] for c in _UNICAS[tabela])
                existente = next((e for e in self.tabelas[tabela] if tuple(e[c] for c in _UNICAS[tabela]) == chave),
                                 None)
                if existente is not None:
                    if atualizar:
                        existente.update(linha)
                    continue
                self.tabelas[tabela].append({"id": self.proximo_id, **linha})
                self.proximo_id += 1
        return RespostaHttp(201, {}, b"")

    def _get(self, tabela: str, consulta: list[tuple[str, str]], req: Requisicao) -> RespostaHttp:
        assert req.cabecalhos["accept-profile"] == "geo"
        assert req.corpo is None
        linhas = list(reversed(self.tabelas[tabela]))
        colunas, limite, deslocamento, ordem = None, None, 0, None
        for nome, valor in consulta:
            if nome == "select":
                colunas = valor.split(",")
            elif nome == "order":
                assert valor == "id"
                ordem = valor
            elif nome == "limit":
                limite = int(valor)
            elif nome == "offset":
                raise AssertionError("a leitura pagina por id=gt., nunca por offset (custo quadrático)")
            elif valor.startswith("gt."):
                linhas = [l for l in linhas if l[nome] > int(valor[3:])]
            elif valor.startswith("gte."):
                # Como o Postgres em coluna text: comparação de texto (a rodada AAAA-MM-DD ordena como data).
                linhas = [l for l in linhas if str(l[nome]) >= valor[4:]]
            elif valor.startswith("eq."):
                linhas = [l for l in linhas if str(l[nome]) == valor[3:]]
            elif valor.startswith("in.(") and valor.endswith(")"):
                lista = set(valor[4:-1].split(","))
                linhas = [l for l in linhas if str(l[nome]) in lista]
            else:
                raise AssertionError(f"filtro não suportado: {nome}={valor}")
        assert ordem == "id", "GET sem order=id: o Postgres não garante ordem nenhuma"
        linhas.sort(key=lambda l: l["id"])
        total = len(linhas)
        if any("registro->" in c for c in colunas):
            self.registros_lidos += total
        linhas = linhas[deslocamento:deslocamento + min(limite or self.teto, self.teto)]
        corpo = [{c.split(":")[0]: self._coluna(l, c) for c in colunas} for l in linhas]
        cabecalhos = {"content-type": "application/json"}
        if req.cabecalhos.get("prefer") == "count=exact" and not self.sem_contagem:
            faixa = f"{deslocamento}-{deslocamento + len(linhas) - 1}" if linhas else "*"
            erro = self.contagem_a_mais if self.contagem_so_em in (None, tabela) else 0
            cabecalhos["content-range"] = f"{faixa}/{total + erro}"
        return RespostaHttp(200, cabecalhos, json.dumps(corpo).encode())

    @staticmethod
    def _coluna(linha: dict, coluna: str) -> object:
        apelido, _, origem = coluna.partition(":")
        origem = origem or apelido
        if "->" in origem:
            coluna_json, campo = origem.split("->")
            assert ">" not in campo and coluna_json in ("leitura", "registro"), coluna
            return linha[coluna_json].get(campo)
        return linha[origem]

    def posts(self, tabela: str) -> list[Requisicao]:
        return [r for r in self.requisicoes if r.metodo == "POST" and urlsplit(r.url).path.endswith("/" + tabela)]


def linha(prompt: str = "acme-01", motor: str = "claude", marca: str = "acme", rodada: str = "2026-12-16",
          fontes: list | None = None, **extra) -> dict:
    base = {"v": 1, "rodada": rodada, "marca": marca, "prompt_id": prompt, "motor": motor,
            "coletado_em": "2026-12-16T03:12:00+00:00", "origem": "api", "desfecho": "recebida", "texto": TEXTO_SECRETO,
            "fontes": [{"url": "https://rival.example/a", "titulo": "A", "dominio": "rival.example", "citada": True},
                       {"url": "https://outro.example/b", "titulo": None, "dominio": "outro.example", "citada": False}]
            if fontes is None else fontes,
            "custo_usd": 0.0123, "cru": {"corpo": "CRU-SINTETICO"}}
    base.update(extra)
    return base


def gravar_arquivo(dados: Path, rodada: str, *linhas: dict | str) -> None:
    pasta = dados / "rodadas"
    pasta.mkdir(parents=True, exist_ok=True)
    with (pasta / f"{rodada}.jsonl").open("a", encoding="utf-8", newline="\n") as arquivo:
        for l in linhas:
            arquivo.write((l if isinstance(l, str) else json.dumps(l, ensure_ascii=False)) + "\n")


@pytest.fixture(autouse=True)
def pasta_dos_pools(tmp_path: Path, monkeypatch) -> Path:
    """A pasta de pools destes testes, que dá a posição de cada marca no log. Só os nomes dos arquivos contam."""
    pasta = tmp_path / "pools-do-banco"
    pasta.mkdir()
    for slug in ("acme", "beta", "delta", "eta", "gama", "omega", "zeta"):
        (pasta / f"{slug}.toml").write_text("", encoding="utf-8")
    monkeypatch.setattr(banco, "PASTA_POOLS_PADRAO", pasta)
    return pasta


@pytest.fixture
def dados(tmp_path: Path) -> Path:
    return tmp_path / "saida_geo"


@pytest.fixture
def rodar(dados: Path):
    esperas: list[float] = []

    def _rodar(servidor, *argumentos: str, ambiente=None):
        saida, erro = io.StringIO(), io.StringIO()
        codigo = main(["--dados", str(dados), *argumentos], transporte=servidor,
                      ambiente=AMBIENTE if ambiente is None else ambiente, saida=saida, erro=erro,
                      dormir=esperas.append)
        texto_saida, texto_erro = saida.getvalue(), erro.getvalue()
        # Nada de segredo nem de conteúdo de resposta na saída, em caso nenhum.
        for texto in (texto_saida, texto_erro):
            assert CHAVE not in texto and "ChaveSintetica" not in texto
            assert TEXTO_SECRETO not in texto and "CRU-SINTETICO" not in texto
        return codigo, texto_saida, texto_erro

    _rodar.esperas = esperas
    return _rodar


def test_grava_rodada_respostas_e_fontes(dados, rodar):
    gravar_arquivo(dados, "2026-12-16", linha("acme-01", "claude"), linha("acme-01", "chatgpt"),
                   linha("acme-02", "claude", fontes=[]))
    servidor = PostgrestFalso()
    codigo, saida, erro = rodar(servidor)
    assert codigo == SAIDA_OK, erro
    assert servidor.tabelas["rodadas"] == [{"id": 1, "marca": "acme", "rodada": "2026-12-16", "execucao": 4242}]
    respostas = servidor.tabelas["respostas"]
    assert [(r["motor"], r["prompt_id"], r["rodada_id"]) for r in respostas] == [
        ("claude", "acme-01", 1), ("chatgpt", "acme-01", 1), ("claude", "acme-02", 1)]
    primeira = respostas[0]
    assert primeira["registro"] == linha("acme-01", "claude")  # a linha inteira, com o cru
    assert primeira["texto"] == TEXTO_SECRETO and primeira["desfecho"] == "recebida"
    assert primeira["coletado_em"] == "2026-12-16T03:12:00+00:00" and primeira["custo_usd"] == 0.0123
    fontes = servidor.tabelas["fontes"]
    assert [(f["resposta_id"], f["posicao"], f["url"], f["citada"]) for f in fontes] == [
        (primeira["id"], 1, "https://rival.example/a", True), (primeira["id"], 2, "https://outro.example/b", False),
        (respostas[1]["id"], 1, "https://rival.example/a", True), (respostas[1]["id"], 2, "https://outro.example/b", False)]
    assert "marca 1 2026-12-16: 3 coletas no banco (3 novas), 4 fontes conferidas" in saida


def test_so_a_chave_no_apikey_sem_authorization(dados, rodar):
    gravar_arquivo(dados, "2026-12-16", linha())
    servidor = PostgrestFalso()
    assert rodar(servidor)[0] == SAIDA_OK
    assert servidor.requisicoes
    for req in servidor.requisicoes:
        nomes = {n.lower() for n in req.cabecalhos}
        assert "authorization" not in nomes
        assert req.cabecalhos["apikey"] == CHAVE
        assert req.cabecalhos["user-agent"] == "motim-geo-banco"
        assert req.timeout == banco.TIMEOUT
        assert CHAVE not in req.url and (req.corpo is None or CHAVE.encode() not in req.corpo)


def test_gravar_de_novo_nao_duplica_nem_reenvia_resposta(dados, rodar):
    gravar_arquivo(dados, "2026-12-16", linha("acme-01"), linha("acme-02"))
    servidor = PostgrestFalso()
    assert rodar(servidor)[0] == SAIDA_OK
    retrato = json.dumps(servidor.tabelas, sort_keys=True)
    servidor.requisicoes.clear()
    codigo, saida, _ = rodar(servidor, ambiente={**AMBIENTE, "GITHUB_RUN_ID": "9999"})
    assert codigo == SAIDA_OK
    assert json.dumps(servidor.tabelas, sort_keys=True) == retrato  # a execução da primeira gravação fica
    assert servidor.posts("respostas") == []  # o corpo cru não sobe de novo
    assert "2 coletas no banco (0 novas)" in saida


def test_completa_gravacao_que_caiu_antes_das_fontes(dados, rodar):
    gravar_arquivo(dados, "2026-12-16", linha("acme-01"), linha("acme-02"))
    servidor = PostgrestFalso()
    servidor.engolir = {"fontes"}
    codigo, _, erro = rodar(servidor)
    assert codigo == SAIDA_FALHA and "4 de 4 fontes não estão no banco" in erro
    assert len(servidor.tabelas["respostas"]) == 2 and servidor.tabelas["fontes"] == []
    servidor.engolir = set()
    codigo, saida, _ = rodar(servidor)
    assert codigo == SAIDA_OK
    assert len(servidor.tabelas["fontes"]) == 4 and "(0 novas), 4 fontes conferidas" in saida


def test_resposta_que_nao_fica_no_banco_e_falha(dados, rodar):
    gravar_arquivo(dados, "2026-12-16", linha("acme-01"), linha("acme-02"))
    servidor = PostgrestFalso()
    servidor.engolir = {"respostas"}
    codigo, _, erro = rodar(servidor)
    assert codigo == SAIDA_FALHA
    assert "2 de 2 respostas não estão no banco depois de gravar" in erro
    assert "gravar de novo completa sem duplicar" in erro


def test_mesma_linha_repetida_entra_uma_vez_e_marcas_viram_rodadas_separadas(dados, rodar):
    gravar_arquivo(dados, "2026-12-16", linha("acme-01", texto="PRIMEIRA"), linha("acme-01", texto="SEGUNDA"),
                   linha("beta-01", marca="beta"))
    servidor = PostgrestFalso()
    codigo, _, erro = rodar(servidor)
    assert codigo == SAIDA_OK
    assert "1 repetidas (vale a primeira)" in erro
    assert [(r["marca"], r["rodada"]) for r in servidor.tabelas["rodadas"]] == [("acme", "2026-12-16"),
                                                                              ("beta", "2026-12-16")]
    assert [r["texto"] for r in servidor.tabelas["respostas"]] == ["PRIMEIRA", TEXTO_SECRETO]


def test_reexecucao_paga_entra_como_outra_coleta_com_as_fontes_dela(dados, rodar):
    """Tudo sempre é gravado: a reexecução da rodada no mesmo dia vira outra linha, e as fontes não se misturam."""
    fontes_a = [{"url": f"https://a.example/{i}"} for i in range(5)]
    fontes_b = [{"url": f"https://b.example/{i}"} for i in range(8)]
    gravar_arquivo(dados, "2026-12-16", linha("acme-01", texto="COLETA-A", fontes=fontes_a, custo_usd=0.01))
    servidor = PostgrestFalso()
    assert rodar(servidor)[0] == SAIDA_OK
    # A reexecução começa sem o arquivo da primeira: só a coleta B, mais tarde, com o custo dela.
    (dados / "rodadas" / "2026-12-16.jsonl").unlink()
    gravar_arquivo(dados, "2026-12-16", linha("acme-01", texto="COLETA-B", fontes=fontes_b, custo_usd=0.02,
                                             coletado_em="2026-12-16T15:40:00-03:00"))
    codigo, saida, _ = rodar(servidor)
    assert codigo == SAIDA_OK and "1 coletas no banco (1 novas), 8 fontes conferidas" in saida
    a, b = servidor.tabelas["respostas"]
    assert (a["texto"], a["custo_usd"], b["texto"], b["custo_usd"]) == ("COLETA-A", 0.01, "COLETA-B", 0.02)
    assert b["coletado_em"] == "2026-12-16T18:40:00+00:00"
    por_resposta = {a["id"]: [], b["id"]: []}
    for f in servidor.tabelas["fontes"]:
        por_resposta[f["resposta_id"]].append(f["url"])
    assert por_resposta == {a["id"]: [f["url"] for f in fontes_a], b["id"]: [f["url"] for f in fontes_b]}


def test_hora_em_outro_formato_e_a_mesma_coleta(dados, rodar):
    gravar_arquivo(dados, "2026-12-16", linha("acme-01", coletado_em="2026-12-16T03:12:00Z"))
    servidor = PostgrestFalso()
    assert rodar(servidor)[0] == SAIDA_OK
    (dados / "rodadas" / "2026-12-16.jsonl").unlink()
    gravar_arquivo(dados, "2026-12-16", linha("acme-01", coletado_em="2026-12-16T00:12:00.000000-03:00"))
    codigo, saida, _ = rodar(servidor)
    assert codigo == SAIDA_OK and "(0 novas)" in saida
    assert len(servidor.tabelas["respostas"]) == 1


def test_hora_vai_normalizada_para_o_postgres(dados, rodar):
    gravar_arquivo(dados, "2026-12-16", linha("acme-01", coletado_em="2026-W51-3T03:12:00+00:00"))
    servidor = PostgrestFalso()
    assert rodar(servidor)[0] == SAIDA_OK
    enviado = json.loads(servidor.posts("respostas")[0].corpo)[0]["coletado_em"]
    assert enviado == "2026-12-16T03:12:00+00:00"


@pytest.mark.parametrize("estragar", [
    {"coletado_em": None}, {"coletado_em": "2026-12-16T03:12:00"}, {"coletado_em": "ontem"},
    {"desfecho": ""}, {"desfecho": None}, {"motor": ""}])
def test_linha_sem_o_minimo_e_descartada_com_saida_5(dados, rodar, estragar):
    gravar_arquivo(dados, "2026-12-16", linha("acme-01"), linha("acme-02", **estragar), "{linha cortada")
    servidor = PostgrestFalso()
    codigo, _, erro = rodar(servidor)
    assert codigo == SAIDA_DESCARTOU
    assert "1 descartadas sem o mínimo" in erro and "1 ilegíveis" in erro
    assert "2 linhas ficaram fora do banco" in erro
    assert [r["prompt_id"] for r in servidor.tabelas["respostas"]] == ["acme-01"]


def test_so_linha_ilegivel_ao_lado_das_boas_tambem_e_saida_5(dados, rodar):
    gravar_arquivo(dados, "2026-12-16", linha("acme-01"), "{linha cortada", json.dumps({"marca": "acme"}))
    servidor = PostgrestFalso()
    codigo, _, erro = rodar(servidor)
    assert codigo == SAIDA_DESCARTOU and "2 ilegíveis" in erro
    assert len(servidor.tabelas["respostas"]) == 1


def test_rodada_sem_nenhuma_linha_gravavel_e_falha(dados, rodar):
    gravar_arquivo(dados, "2026-12-16", "{linha cortada", linha("acme-01", desfecho=""))
    servidor = PostgrestFalso()
    codigo, _, erro = rodar(servidor)
    assert codigo == SAIDA_FALHA and "nenhuma linha gravável" in erro
    assert servidor.requisicoes == []


def test_marca_pergunta_e_motor_tambem_sao_limpos(dados, rodar):
    bruta = json.dumps(linha("acme\u0000-01", motor="clau\ud800de", marca="ac\u0000me"), ensure_ascii=True)
    gravar_arquivo(dados, "2026-12-16", bruta)
    servidor = PostgrestFalso()
    assert rodar(servidor)[0] == SAIDA_OK
    assert servidor.tabelas["rodadas"][0]["marca"] == "ac\ufffdme"
    r = servidor.tabelas["respostas"][0]
    assert (r["prompt_id"], r["motor"]) == ("acme\ufffd-01", "clau\ufffdde")


def test_nulo_substituto_e_nan_viram_valor_aceito_pelo_postgres(dados, rodar):
    bruta = json.dumps(linha("acme-01", texto="a\u0000b", cru={"x": "\ud800", "y": float("nan")}), ensure_ascii=True)
    gravar_arquivo(dados, "2026-12-16", bruta, linha("acme-02", custo_usd=float("inf")))
    servidor = PostgrestFalso()
    codigo, _, erro = rodar(servidor)
    assert codigo == SAIDA_OK
    assert "2 com valor trocado (U+FFFD ou nulo)" in erro
    primeira, segunda = servidor.tabelas["respostas"]
    assert primeira["texto"] == "a�b"
    assert primeira["registro"]["cru"] == {"x": "�", "y": None}
    assert segunda["custo_usd"] is None and segunda["registro"]["custo_usd"] is None
    for req in servidor.posts("respostas"):
        corpo = req.corpo.decode("utf-8")  # utf-8 válido, sem NaN
        assert "\\u0000" not in corpo and "NaN" not in corpo and "Infinity" not in corpo


def test_custo_fora_do_numeric_fica_nulo_e_fonte_invalida_deixa_buraco(dados, rodar):
    fontes = [{"url": ""}, "lixo", {"url": "https://ok.example/c", "dominio": 7, "citada": "sim"},
              {"url": "https://ok.example/d", "dominio": "d" * 254}, {"url": "https://ok.example/e", "dominio": "e" * 253}]
    gravar_arquivo(dados, "2026-12-16", linha("acme-01", custo_usd=10_000_000, fontes=fontes))
    servidor = PostgrestFalso()
    assert rodar(servidor)[0] == SAIDA_OK
    assert servidor.tabelas["respostas"][0]["custo_usd"] is None
    assert [(f["posicao"], f["url"], f["dominio"], f["citada"]) for f in servidor.tabelas["fontes"]] == [
        (3, "https://ok.example/c", None, None), (4, "https://ok.example/d", None, None),
        (5, "https://ok.example/e", "e" * 253, None)]


def test_fonte_a_mais_no_banco_na_mesma_coleta_e_falha(dados, rodar):
    gravar_arquivo(dados, "2026-12-16", linha("acme-01"))
    servidor = PostgrestFalso()
    assert rodar(servidor)[0] == SAIDA_OK
    resposta_id = servidor.tabelas["respostas"][0]["id"]
    servidor.tabelas["fontes"].append({"id": 999, "resposta_id": resposta_id, "posicao": 9, "url": "https://x.example",
                                       "dominio": None, "titulo": None, "citada": None})
    codigo, _, erro = rodar(servidor)
    assert codigo == SAIDA_FALHA and "1 fontes no banco que este arquivo não traz" in erro


def test_teto_de_linhas_do_servidor_nao_corta_a_leitura(dados, rodar):
    gravar_arquivo(dados, "2026-12-16", *[linha(f"acme-{i:02d}") for i in range(7)])
    servidor = PostgrestFalso()
    servidor.teto = 3
    codigo, saida, _ = rodar(servidor)
    assert codigo == SAIDA_OK and "7 coletas no banco (7 novas), 14 fontes conferidas" in saida


def test_le_paginado_e_divide_as_respostas_em_pedidos(dados, rodar, monkeypatch):
    monkeypatch.setattr(banco, "POR_PAGINA", 2)
    monkeypatch.setattr(banco, "RESPOSTAS_POR_PEDIDO", 2)
    monkeypatch.setattr(banco, "IDS_POR_LEITURA", 2)
    gravar_arquivo(dados, "2026-12-16", *[linha(f"acme-{i:02d}") for i in range(5)])
    servidor = PostgrestFalso()
    codigo, saida, _ = rodar(servidor)
    assert codigo == SAIDA_OK
    assert len(servidor.posts("respostas")) == 3
    assert len(servidor.tabelas["fontes"]) == 10 and "5 coletas no banco (5 novas), 10 fontes conferidas" in saida


def test_pedido_grande_vai_sozinho(dados, rodar, monkeypatch):
    monkeypatch.setattr(banco, "BYTES_POR_PEDIDO", 2500)
    gravar_arquivo(dados, "2026-12-16", linha("acme-01", cru={"c": "x" * 4000}), linha("acme-02"), linha("acme-03"))
    servidor = PostgrestFalso()
    assert rodar(servidor)[0] == SAIDA_OK
    assert [len(json.loads(r.corpo)) for r in servidor.posts("respostas")] == [1, 2]


def test_erro_passageiro_tenta_de_novo(dados, rodar):
    gravar_arquivo(dados, "2026-12-16", linha())
    servidor = PostgrestFalso()
    servidor.falhas = [RespostaHttp(503, {}, b""), FalhaRede("TimeoutError"),
                       RespostaHttp(429, {"Retry-After": "7"}, b"")]
    codigo, _, erro = rodar(servidor)
    assert codigo == SAIDA_FALHA and "3 tentativas" in erro
    assert rodar.esperas == [2.0, 4.0]
    servidor.falhas = [RespostaHttp(429, {"Retry-After": "7"}, b""), RespostaHttp(503, {}, b"")]
    assert rodar(servidor)[0] == SAIDA_OK
    assert rodar.esperas[2:] == [7.0, 4.0]
    assert len(servidor.tabelas["respostas"]) == 1


def test_erro_da_api_mostra_so_o_status_e_o_codigo(dados, rodar):
    gravar_arquivo(dados, "2026-12-16", linha())
    servidor = PostgrestFalso()
    corpo = {"code": "42501", "message": "permission denied for table rodadas sb_secret_Abc123Def456Ghi789Jkl",
             "details": "Failing row contains (DETALHE-COM-VALOR)", "hint": "DICA-COM-VALOR"}
    servidor.falhas = [RespostaHttp(403, {}, json.dumps(corpo).encode())]
    codigo, _, erro = rodar(servidor)
    assert codigo == SAIDA_FALHA
    assert "erro: marca 1 2026-12-16: gravar a rodada: HTTP 403 42501\n" in erro
    for trecho in ("permission denied", "DETALHE-COM-VALOR", "DICA-COM-VALOR", "Abc123"):
        assert trecho not in erro
    assert len(servidor.requisicoes) == 1  # 4xx não tenta de novo


@pytest.mark.parametrize("codigo, esperado", [
    ("22P02", "HTTP 400 22P02"), ("PGRST100", "HTTP 400 PGRST100"),
    # O code vem do servidor: só o formato de código (maiúsculas e dígitos, até 10) vai ao log (revisão da #106, 35).
    ("TRECHO-DE-DADO", "HTTP 400"), ("valor do cliente", "HTTP 400"), ("ABCDEFGHIJK", "HTTP 400"),
    ("22p02", "HTTP 400"), ("22P02\n", "HTTP 400"), ("", "HTTP 400"), (42501, "HTTP 400"), (None, "HTTP 400"),
    # Hífen e espaço ficam fora da classe (MOT-454): "AB-CD" e "AB CD" cabem em 10 e são maiúsculas, e não passam.
    ("AB-CD", "HTTP 400"), ("AB CD", "HTTP 400"),
])
def test_so_um_codigo_no_formato_vai_ao_log(codigo, esperado):
    corpo = json.dumps({"code": codigo, "message": "m"}).encode()
    assert banco._mensagem_da_api(RespostaHttp(400, {}, corpo)) == esperado


@pytest.mark.parametrize("status", [400, 500])
def test_valor_ecoado_pelo_postgres_nao_vai_ao_log_publico(dados, status, capsys):
    # MOT-434: o 22P02 cita o valor recusado, que pode ser trecho de resposta de cliente. O log do Actions é público.
    valor = "TRECHO-DE-RESPOSTA-DE-CLIENTE"
    corpo = {"code": "22P02", "message": f'invalid input syntax for type integer: "{valor}"',
             "details": f"Token \"{valor}\" is invalid.", "hint": f"valor: {valor}"}
    gravar_arquivo(dados, "2026-12-16", linha())
    servidor = PostgrestFalso()
    servidor.falhas = [RespostaHttp(status, {}, json.dumps(corpo).encode())] * banco.TENTATIVAS
    # A saída padrão do comando (sys.stdout e sys.stderr), como no passo do workflow.
    codigo = main(["--dados", str(dados)], transporte=servidor, ambiente=AMBIENTE, dormir=lambda _: None)
    capturado = capsys.readouterr()
    assert codigo == SAIDA_FALHA
    assert f"HTTP {status} 22P02" in capturado.err
    for texto in (capturado.out, capturado.err):
        assert valor not in texto and "invalid input syntax" not in texto


def test_redirecionamento_e_falha_sem_seguir(dados, rodar):
    gravar_arquivo(dados, "2026-12-16", linha())
    servidor = PostgrestFalso()
    servidor.falhas = [RespostaHttp(302, {"Location": "https://outro.example/"}, b"")]
    codigo, _, erro = rodar(servidor)
    assert codigo == SAIDA_FALHA and "HTTP 302" in erro
    assert len(servidor.requisicoes) == 1


def test_rodada_escolhida_e_rodada_que_falta(dados, rodar):
    gravar_arquivo(dados, "2026-12-16", linha())
    gravar_arquivo(dados, "2026-12-17", linha(rodada="2026-12-17"))
    servidor = PostgrestFalso()
    assert rodar(servidor, "--rodada", "2026-12-17")[0] == SAIDA_OK
    assert [r["rodada"] for r in servidor.tabelas["rodadas"]] == ["2026-12-17"]
    codigo, _, erro = rodar(PostgrestFalso(), "--rodada", "2026-12-18")
    assert codigo == SAIDA_FALHA and "rodada sem arquivo" in erro
    assert rodar(PostgrestFalso(), "--rodada", "../x")[0] == SAIDA_ARGUMENTO


def test_sem_rodada_nenhuma_e_falha(dados, rodar):
    servidor = PostgrestFalso()
    codigo, _, erro = rodar(servidor)
    assert codigo == SAIDA_FALHA and "nenhuma rodada" in erro
    assert servidor.requisicoes == []


@pytest.mark.parametrize("ambiente, trecho", [
    ({"SUPABASE_URL": URL}, "SUPABASE_SECRET_KEY"),
    ({"SUPABASE_SECRET_KEY": CHAVE}, "SUPABASE_URL"),
    ({"SUPABASE_URL": "https://abcdefghij0123456789.supabase.co.outro.example", "SUPABASE_SECRET_KEY": CHAVE},
     "fora do formato"),
    ({"SUPABASE_URL": "http://abcdefghij0123456789.supabase.co", "SUPABASE_SECRET_KEY": CHAVE}, "fora do formato"),
    ({"SUPABASE_URL": URL + "/rest/v1", "SUPABASE_SECRET_KEY": CHAVE}, "fora do formato"),
    ({"SUPABASE_URL": URL, "SUPABASE_SECRET_KEY": "eyJhbGciOiJIUzI1NiJ9.legado.assinatura"}, "sb_secret_"),
    ({"SUPABASE_URL": URL, "SUPABASE_SECRET_KEY": "sb_publishable_Publica0123456789"}, "sb_secret_"),
    ({"SUPABASE_URL": URL, "SUPABASE_SECRET_KEY": "sb_secret_com\nquebra"}, "sb_secret_"),
])
def test_ambiente_ausente_ou_fora_do_formato_nao_chama_nada(dados, rodar, ambiente, trecho):
    gravar_arquivo(dados, "2026-12-16", linha())
    servidor = PostgrestFalso()
    codigo, _, erro = rodar(servidor, ambiente=ambiente)
    assert codigo == SAIDA_SEM_CONFIGURAR and trecho in erro
    assert servidor.requisicoes == []


@pytest.mark.parametrize("execucao, esperado", [("", None), ("12a", None), ("٣", None), ("123", 123)])
def test_execucao_do_actions(dados, rodar, execucao, esperado):
    gravar_arquivo(dados, "2026-12-16", linha())
    servidor = PostgrestFalso()
    assert rodar(servidor, ambiente={**AMBIENTE, "GITHUB_RUN_ID": execucao})[0] == SAIDA_OK
    assert servidor.tabelas["rodadas"][0]["execucao"] == esperado


def test_limpo_nao_mexe_no_que_ja_vale():
    valor = {"a": [1, 2.5, True, None, "texto com acento é ç"], "b": {"c": "ok"}}
    trocas = [0]
    assert banco._limpo(valor, trocas) == valor and trocas == [0]


def gravar_falhas(dados: Path, rodada: str, *linhas: dict) -> None:
    pasta = dados / "rodadas"
    pasta.mkdir(parents=True, exist_ok=True)
    with (pasta / f"{rodada}.falhas.jsonl").open("a", encoding="utf-8", newline="\n") as arquivo:
        for l in linhas:
            arquivo.write(json.dumps(l, ensure_ascii=False) + "\n")


def falha(prompt: str = "acme-02", motor: str = "chatgpt", desfecho: str = "erro_conta", **extra) -> dict:
    """A linha do arquivo de falhas, como a ``coleta`` escreve: sem texto, sem fontes e sem o corpo cru."""
    campos = {"desfecho": desfecho, "texto": None, "fontes": [], "detalhe": "HTTP 401 invalid_api_key",
              "custo_usd": None, "coletado_em": "2026-12-16T03:13:00+00:00", **extra}
    base = linha(prompt, motor, **campos)
    del base["cru"]
    return base


def test_pergunta_sem_resposta_do_arquivo_de_falhas_entra_com_o_desfecho(dados, rodar):
    gravar_arquivo(dados, "2026-12-16", linha("acme-01", "claude"))
    gravar_falhas(dados, "2026-12-16", falha("acme-01", "chatgpt"),
                  falha("acme-02", "claude", "erro", custo_usd=0.034, detalhe="resposta sem texto"))
    servidor = PostgrestFalso()
    codigo, saida, erro = rodar(servidor)
    assert codigo == SAIDA_OK, erro
    respostas = servidor.tabelas["respostas"]
    assert [(r["prompt_id"], r["motor"], r["desfecho"], r["texto"], r["custo_usd"]) for r in respostas] == [
        ("acme-01", "claude", "recebida", TEXTO_SECRETO, 0.0123), ("acme-01", "chatgpt", "erro_conta", None, None),
        ("acme-02", "claude", "erro", None, 0.034)]
    assert respostas[1]["registro"]["detalhe"] == "HTTP 401 invalid_api_key"
    assert {f["resposta_id"] for f in servidor.tabelas["fontes"]} == {respostas[0]["id"]}
    assert "2 perguntas sem resposta no arquivo de falhas" in saida
    assert "3 coletas no banco (3 novas), 2 fontes conferidas" in saida


def test_rodada_so_com_falhas_tambem_vai_ao_banco(dados, rodar):
    gravar_falhas(dados, "2026-12-16", falha("acme-01", "claude", "transitorio"))
    servidor = PostgrestFalso()
    assert rodar(servidor)[0] == SAIDA_OK
    assert rodar(PostgrestFalso(), "--rodada", "2026-12-16")[0] == SAIDA_OK
    assert [r["desfecho"] for r in servidor.tabelas["respostas"]] == ["transitorio"]


def test_falha_ilegivel_tambem_e_saida_5(dados, rodar):
    gravar_arquivo(dados, "2026-12-16", linha())
    gravar_falhas(dados, "2026-12-16", falha())
    with (dados / "rodadas" / "2026-12-16.falhas.jsonl").open("ab") as arquivo:
        arquivo.write(b'{"marca": "acme", "prompt_id": "acme-03", "motor": "cla')
    codigo, _, erro = rodar(PostgrestFalso())
    assert codigo == SAIDA_DESCARTOU and "1 ilegíveis" in erro


def test_linha_cortada_no_meio_de_um_caractere_e_ilegivel_e_as_outras_sao_gravadas(dados, rodar):
    gravar_arquivo(dados, "2026-12-16", linha("acme-01"))
    with (dados / "rodadas" / "2026-12-16.jsonl").open("ab") as arquivo:
        arquivo.write('{"marca": "acme", "texto": "atençã'.encode("utf-8")[:-1] + b"\n")
    gravar_arquivo(dados, "2026-12-16", linha("acme-02"))
    servidor = PostgrestFalso()
    codigo, _, erro = rodar(servidor)
    assert codigo == SAIDA_DESCARTOU and "1 ilegíveis" in erro
    assert [r["prompt_id"] for r in servidor.tabelas["respostas"]] == ["acme-01", "acme-02"]


def test_erro_da_api_numa_marca_nao_para_as_outras(dados, rodar):
    gravar_arquivo(dados, "2026-12-16", linha("acme-01"), linha("beta-01", marca="beta"))
    gravar_arquivo(dados, "2026-12-17", linha("acme-01", rodada="2026-12-17"))
    servidor = PostgrestFalso()
    servidor.falhas = [RespostaHttp(400, {}, b'{"code": "PGRST100", "message": "pedido recusado"}')]
    codigo, saida, erro = rodar(servidor)
    assert codigo == SAIDA_FALHA
    assert "erro: marca 1 2026-12-16: " in erro and "1 marcas e rodadas não foram gravadas por inteiro" in erro
    assert [(r["marca"], r["rodada"]) for r in servidor.tabelas["rodadas"]] == [
        ("beta", "2026-12-16"), ("acme", "2026-12-17")]
    # Gravar de novo completa a que faltou, sem duplicar as outras.
    assert rodar(servidor)[0] == SAIDA_OK
    assert len(servidor.tabelas["rodadas"]) == 3 and len(servidor.tabelas["respostas"]) == 3


def test_da_coleta_ao_banco_erro_falta_de_credito_e_motor_parado_entram(tmp_path, dados, rodar, relogio,
                                                                       monkeypatch):
    """O achado da revisão da #65: a rodada com erro saía parcial e o gravador saía 0 com uma resposta só."""
    import geo_falso as falso
    from motim_crawler.geo.__main__ import SAIDA_FALHA as RODADA_FALHA
    from motim_crawler.geo.__main__ import main as geo
    from motim_crawler.geo.config import CAMINHO_PADRAO

    falso.escrever_pool(tmp_path / "pools")
    for variavel in ("MOTIM_ANTHROPIC_TOKEN", "MOTIM_OPENAI_TOKEN"):
        monkeypatch.setenv(variavel, falso.CHAVE_FALSA)
    config = tmp_path / "geo.toml"
    config.write_text(CAMINHO_PADRAO.read_text(encoding="utf-8").replace("paralelo = 4", "paralelo = 1"),
                      encoding="utf-8")
    transporte = falso.TransporteGeoFalso(claude=[falso.claude(), falso.claude("  ", citadas=())],
                                          chatgpt=[falso.erro(401, "invalid_api_key")])
    codigo = geo(["rodada", "--pools", str(tmp_path / "pools"), "--dados", str(dados), "--apply", "--motor",
                  "claude", "--motor", "chatgpt", "--config", str(config)], transporte=transporte, relogio=relogio,
                 saida=io.StringIO(), erro=io.StringIO(), dormir=lambda _: None)
    assert codigo == RODADA_FALHA  # o ChatGPT parou: a rodada é falha, e não parcial
    servidor = PostgrestFalso()
    codigo, _, erro = rodar(servidor)
    assert codigo == SAIDA_OK, erro
    respostas = sorted((r["prompt_id"][-2:], r["motor"], r["desfecho"]) for r in servidor.tabelas["respostas"])
    assert respostas == [("01", "chatgpt", "erro_conta"), ("01", "claude", "recebida"),
                         ("02", "chatgpt", "parado"), ("02", "claude", "erro")]
    vazia = next(r for r in servidor.tabelas["respostas"] if r["desfecho"] == "erro")
    assert vazia["custo_usd"] == pytest.approx(0.034) and vazia["registro"]["custo_origem"] == "estimado"
    assert vazia["texto"] is None and "cru" not in vazia["registro"]


# ---------------------------------------------------------------------------------------------------------------------
# MOT-418, PR 3b: o painel em geo.paineis

SHA = "0123456789abcdef0123456789abcdef01234567"
AMBIENTE_PAINEL = {**AMBIENTE, "GITHUB_SHA": SHA, "MAIN_SHA": SHA}
VERSAO_CALCULO = "v2-0123456789ab"
T1 = datetime(2026, 12, 17, 3, 40, 1, 123456, tzinfo=timezone.utc)
T2 = datetime(2026, 12, 17, 6, 0, 0, tzinfo=timezone.utc)


def painel_json(marca: str = "acme", ultima: str = "2026-12-16", versao: int = 2, **extra) -> dict:
    return {"versao": versao, "gerado_em": "2026-12-17T03:39:00Z", "marca": {"slug": marca, "nome": marca.title()},
            "cobertura": {"rodadas": 1, "primeira": ultima, "ultima": ultima},
            "perguntas": [{"id": f"{marca}-01", "aspas": TEXTO_SECRETO}],
            "visao_geral": {"ultima": {"todas": {"soma": {"respostas": 3}}}}, **extra}


@pytest.fixture
def paineis(tmp_path: Path) -> Path:
    pasta = tmp_path / "paineis_geo"
    pasta.mkdir()
    return pasta


def escrever_painel(pasta: Path, conteudo: dict | str, nome: str = "1") -> Path:
    arquivo = pasta / f"{nome}.json"
    arquivo.write_text(conteudo if isinstance(conteudo, str) else json.dumps(conteudo, ensure_ascii=False),
                       encoding="utf-8")
    return arquivo


def gravar_paineis(servidor, pasta: Path, *argumentos: str, ambiente=None, agora: datetime = T1):
    saida, erro = io.StringIO(), io.StringIO()
    codigo = main(["--paineis", str(pasta), *argumentos], transporte=servidor,
                  ambiente=AMBIENTE_PAINEL if ambiente is None else ambiente, saida=saida, erro=erro,
                  dormir=lambda _: None, relogio=lambda: agora)
    for texto in (saida.getvalue(), erro.getvalue()):
        assert CHAVE not in texto and "ChaveSintetica" not in texto and TEXTO_SECRETO not in texto
    return codigo, saida.getvalue(), erro.getvalue()


def com_rodada(dados: Path, rodar, *marcas: str) -> PostgrestFalso:
    """Um servidor com a rodada 2026-12-16 de cada marca já gravada, como o job gravar deixa antes do painel."""
    gravar_arquivo(dados, "2026-12-16", *(linha(f"{m}-01", marca=m) for m in marcas or ("acme",)))
    servidor = PostgrestFalso()
    assert rodar(servidor)[0] == SAIDA_OK
    return servidor


def test_grava_o_painel_preso_a_ultima_rodada_com_gerado_em_explicito(dados, rodar, paineis):
    servidor = com_rodada(dados, rodar)
    escrever_painel(paineis, painel_json())
    codigo, saida, erro = gravar_paineis(servidor, paineis)
    assert codigo == SAIDA_OK, erro
    rodada = servidor.tabelas["rodadas"][0]
    [gravado] = servidor.tabelas["paineis"]
    assert gravado["rodada_id"] == rodada["id"] and gravado["versao_calculo"] == VERSAO_CALCULO
    assert gravado["leitura"] == painel_json()
    # A hora da gravação, e não a hora em que o painel foi montado (a do JSON).
    assert gravado["gerado_em"] == T1.isoformat()
    [post] = servidor.posts("paineis")
    assert json.loads(post.corpo)[0]["gerado_em"] == "2026-12-17T03:40:01.123456+00:00"
    assert "marca 1 2026-12-16: painel: v2-0123456789ab gravado" in saida and "é o que o app lê" in saida


def test_regravar_atualiza_a_mesma_linha_com_gerado_em_novo(dados, rodar, paineis):
    """Combinado com o MOT-419: o app lê o gerado_em mais novo, então toda regravação manda o seu."""
    servidor = com_rodada(dados, rodar)
    escrever_painel(paineis, painel_json())
    assert gravar_paineis(servidor, paineis, agora=T1)[0] == SAIDA_OK
    antes = dict(servidor.tabelas["paineis"][0])
    escrever_painel(paineis, painel_json(aviso="recalculado"))
    assert gravar_paineis(servidor, paineis, agora=T2)[0] == SAIDA_OK
    [depois] = servidor.tabelas["paineis"]
    assert depois["id"] == antes["id"] and depois["gerado_em"] == T2.isoformat() != antes["gerado_em"]
    assert depois["leitura"]["aviso"] == "recalculado"


def test_codigo_novo_e_outra_linha_e_vira_a_que_o_app_le(dados, rodar, paineis):
    servidor = com_rodada(dados, rodar)
    escrever_painel(paineis, painel_json())
    assert gravar_paineis(servidor, paineis, agora=T1)[0] == SAIDA_OK
    outro_sha = {**AMBIENTE_PAINEL, "GITHUB_SHA": "f" * 40, "MAIN_SHA": "f" * 40}
    assert gravar_paineis(servidor, paineis, ambiente=outro_sha, agora=T2)[0] == SAIDA_OK
    assert [(p["versao_calculo"], p["gerado_em"]) for p in servidor.tabelas["paineis"]] == [
        (VERSAO_CALCULO, T1.isoformat()), ("v2-ffffffffffff", T2.isoformat())]


def test_painel_de_rodada_que_nao_esta_no_banco_falha_sem_gravar(paineis):
    servidor = PostgrestFalso()
    escrever_painel(paineis, painel_json())
    codigo, _, erro = gravar_paineis(servidor, paineis)
    assert codigo == SAIDA_FALHA and "a rodada não está no banco" in erro
    assert servidor.posts("paineis") == [] and servidor.tabelas["paineis"] == []


def test_versao_dos_dados_mais_velha_nao_grava_por_cima(dados, rodar, paineis):
    servidor = com_rodada(dados, rodar)
    escrever_painel(paineis, painel_json(versao=3))
    assert gravar_paineis(servidor, paineis, agora=T1)[0] == SAIDA_OK
    escrever_painel(paineis, painel_json(versao=2))
    codigo, _, erro = gravar_paineis(servidor, paineis, agora=T2)
    assert codigo == SAIDA_FALHA and "já tem painel da versão 3 dos dados" in erro
    assert [(p["versao_calculo"], p["gerado_em"]) for p in servidor.tabelas["paineis"]] == [("v3-0123456789ab",
                                                                                            T1.isoformat())]
    # A mesma versão dos dados grava (código novo com a mesma versão, ou a mesma execução de novo).
    escrever_painel(paineis, painel_json(versao=3))
    assert gravar_paineis(servidor, paineis, agora=T2)[0] == SAIDA_OK


def test_outro_painel_mais_novo_na_rodada_faz_a_conferencia_falhar(dados, rodar, paineis):
    servidor = com_rodada(dados, rodar)
    rodada_id = servidor.tabelas["rodadas"][0]["id"]
    servidor.tabelas["paineis"].append({"id": 900, "rodada_id": rodada_id, "versao_calculo": "v2-outro",
                                        "leitura": painel_json(), "gerado_em": "2030-01-01T00:00:00+00:00"})
    escrever_painel(paineis, painel_json())
    codigo, _, erro = gravar_paineis(servidor, paineis)
    assert codigo == SAIDA_FALHA and "o app lê outro da mesma rodada" in erro


def test_empate_no_gerado_em_vale_o_id_maior_como_no_ler_painel(dados, rodar, paineis):
    servidor = com_rodada(dados, rodar)
    rodada_id = servidor.tabelas["rodadas"][0]["id"]
    # Um versao_calculo que vem antes do nosso na ordem do texto: só o id desempata a favor dele.
    servidor.tabelas["paineis"].append({"id": 10_000, "rodada_id": rodada_id, "versao_calculo": "v2-000000000000",
                                        "leitura": painel_json(), "gerado_em": T1.isoformat()})
    escrever_painel(paineis, painel_json())
    codigo, _, erro = gravar_paineis(servidor, paineis, agora=T1)
    assert codigo == SAIDA_FALHA and "o app lê outro da mesma rodada" in erro


def test_painel_que_nao_fica_no_banco_e_falha(dados, rodar, paineis):
    servidor = com_rodada(dados, rodar)
    servidor.engolir = {"paineis"}
    escrever_painel(paineis, painel_json())
    codigo, _, erro = gravar_paineis(servidor, paineis)
    assert codigo == SAIDA_FALHA and "não está no banco com a hora desta gravação" in erro


def test_regravacao_que_nao_atualiza_a_linha_e_falha(dados, rodar, paineis):
    """A linha da mesma versão já existe e o upsert não a atualiza: o app leria o gerado_em velho."""
    servidor = com_rodada(dados, rodar)
    escrever_painel(paineis, painel_json())
    assert gravar_paineis(servidor, paineis, agora=T1)[0] == SAIDA_OK
    servidor.engolir = {"paineis"}
    codigo, _, erro = gravar_paineis(servidor, paineis, agora=T2)
    assert codigo == SAIDA_FALHA and "não está no banco com a hora desta gravação" in erro
    assert servidor.tabelas["paineis"][0]["gerado_em"] == T1.isoformat()


@pytest.mark.parametrize("sha", ["", "abc", "0123456789ABCDEF0123456789ABCDEF01234567", "g" * 40, SHA + "0"])
def test_github_sha_ausente_ou_fora_do_formato_nao_chama_nada(paineis, sha):
    servidor = PostgrestFalso()
    escrever_painel(paineis, painel_json())
    codigo, _, erro = gravar_paineis(servidor, paineis, ambiente={**AMBIENTE, "GITHUB_SHA": sha})
    assert codigo == SAIDA_SEM_CONFIGURAR and "GITHUB_SHA" in erro and servidor.requisicoes == []


@pytest.mark.parametrize("topo", [None, "", "abc", SHA.upper(), SHA + "0"])
def test_main_sha_ausente_ou_fora_do_formato_nao_chama_nada(dados, paineis, topo):
    servidor = PostgrestFalso()
    gravar_arquivo(dados, "2026-12-16", linha())
    escrever_painel(paineis, painel_json())
    ambiente = {**AMBIENTE, "GITHUB_SHA": SHA, **({} if topo is None else {"MAIN_SHA": topo})}
    codigo, _, erro = gravar_paineis(servidor, paineis, "--dados", str(dados), ambiente=ambiente)
    assert codigo == SAIDA_SEM_CONFIGURAR and "MAIN_SHA" in erro and servidor.requisicoes == []


@pytest.mark.parametrize("calculo", ["diferente", "", None, "IGUAL", "desigual", "igual igual"])
def test_reexecucao_com_calculo_velho_nao_grava_o_painel_e_fica_vermelha(dados, rodar, paineis, calculo):
    """O "Re-run" de uma execução antiga: as respostas vão ao banco, e o painel do código velho não passa à frente."""
    servidor = com_rodada(dados, rodar)
    escrever_painel(paineis, painel_json(aviso="cálculo novo"))
    assert gravar_paineis(servidor, paineis, agora=T1)[0] == SAIDA_OK
    escrever_painel(paineis, painel_json(aviso="cálculo velho"))
    velho = {**AMBIENTE_PAINEL, "GITHUB_SHA": "a" * 40, **({} if calculo is None else {"CALCULO_DO_TOPO": calculo})}
    codigo, saida, erro = gravar_paineis(servidor, paineis, "--dados", str(dados), ambiente=velho, agora=T2)
    assert codigo == SAIDA_FALHA and "o cálculo do painel mudou na main" in erro and "aaaaaaaaaaaa" in erro
    assert '"só gravar"' in erro
    assert [(p["versao_calculo"], p["leitura"]["aviso"]) for p in servidor.tabelas["paineis"]] == [
        (VERSAO_CALCULO, "cálculo novo")]
    assert "marca 1 2026-12-16: 1 coletas no banco" in saida, "as respostas da reexecução vão ao banco do mesmo jeito"


@pytest.mark.parametrize("calculo", ["igual", "igual\n", " igual "])
def test_outro_commit_com_o_mesmo_calculo_grava_o_painel(dados, rodar, paineis, calculo):
    """Um merge que não mexe no cálculo entrou durante a execução: o painel dela grava e vira o que o app lê."""
    servidor = com_rodada(dados, rodar)
    escrever_painel(paineis, painel_json(aviso="topo"))
    assert gravar_paineis(servidor, paineis, agora=T1)[0] == SAIDA_OK
    escrever_painel(paineis, painel_json(aviso="mesmo cálculo"))
    mesmo = {**AMBIENTE_PAINEL, "GITHUB_SHA": "a" * 40, "CALCULO_DO_TOPO": calculo}
    codigo, saida, _ = gravar_paineis(servidor, paineis, ambiente=mesmo, agora=T2)
    assert codigo == SAIDA_OK and "mas o cálculo do painel é o mesmo: grava" in saida
    assert [(p["versao_calculo"], p["leitura"]["aviso"]) for p in servidor.tabelas["paineis"]] == [
        (VERSAO_CALCULO, "topo"), ("v2-aaaaaaaaaaaa", "mesmo cálculo")]


def test_sha_com_o_mesmo_prefixo_do_topo_nao_e_o_topo(dados, rodar, paineis):
    """O versao_calculo leva só 12 caracteres do sha; a trava compara os 40."""
    servidor = com_rodada(dados, rodar)
    escrever_painel(paineis, painel_json())
    vizinho = {**AMBIENTE_PAINEL, "GITHUB_SHA": SHA[:12] + "f" * 28, "CALCULO_DO_TOPO": "diferente"}
    codigo, _, erro = gravar_paineis(servidor, paineis, ambiente=vizinho)
    assert codigo == SAIDA_FALHA and "o cálculo do painel mudou na main" in erro
    assert servidor.posts("paineis") == []


def test_painel_fora_do_formato_nao_para_o_das_outras_marcas(dados, rodar, paineis):
    servidor = com_rodada(dados, rodar, "acme", "beta")
    escrever_painel(paineis, painel_json("beta"), "2")
    escrever_painel(paineis, '{"versao": 2, "marca": {"slug": "acme"', "1")  # cortado
    escrever_painel(paineis, painel_json("beta"), "3")  # arquivo de uma marca com o painel de outra
    escrever_painel(paineis, painel_json("gama", versao=True), "5")
    escrever_painel(paineis, painel_json("omega", ultima="16/12/2026"), "6")
    escrever_painel(paineis, "[1, 2]", "7")
    (paineis / "4.json").write_bytes(b"\xff\xfe{}")
    codigo, saida, erro = gravar_paineis(servidor, paineis)
    assert codigo == SAIDA_FALHA and "6 painéis não foram gravados" in erro
    for trecho in ("1.json: painel ilegível", "3.json: o arquivo é de outra marca (marca 2)",
                   "5.json: painel sem versão dos dados", "6.json: painel com rodada fora do formato",
                   "7.json: o painel não é um objeto JSON", "4.json: painel ilegível"):
        assert trecho in erro
    assert [p["leitura"]["marca"]["slug"] for p in servidor.tabelas["paineis"]] == ["beta"]


@pytest.mark.parametrize("nome", ["acme", "01", "0", "1-b"])
def test_arquivo_de_painel_sem_a_posicao_no_nome_nao_grava_nem_repete_o_nome(dados, rodar, paineis, nome):
    servidor = com_rodada(dados, rodar)
    escrever_painel(paineis, painel_json(), nome)
    codigo, saida, erro = gravar_paineis(servidor, paineis)
    assert codigo == SAIDA_FALHA and "fora do padrão <posição da marca>.json" in erro and "acme" not in saida + erro
    assert servidor.posts("paineis") == []


def test_painel_de_marca_sem_pool_nao_grava(dados, rodar, paineis):
    servidor = com_rodada(dados, rodar, "sumida")
    escrever_painel(paineis, painel_json("sumida"))
    codigo, _, erro = gravar_paineis(servidor, paineis)
    assert codigo == SAIDA_FALHA and "1.json: o arquivo é de outra marca (marca fora dos pools)" in erro
    assert servidor.posts("paineis") == []


def test_resposta_de_marca_sem_pool_e_gravada_do_mesmo_jeito(dados, rodar):
    # Tudo sempre é gravado (Felipe, 16/12/2026): a falta da posição muda só o log.
    gravar_arquivo(dados, "2026-12-16", linha("sumida-01", marca="sumida"))
    servidor = PostgrestFalso()
    codigo, saida, erro = rodar(servidor)
    assert codigo == SAIDA_OK and [r["marca"] for r in servidor.tabelas["rodadas"]] == ["sumida"]
    assert "marca fora dos pools 2026-12-16: 1 coletas no banco" in saida and "sumida" not in saida + erro


def test_valor_que_o_jsonb_nao_aceita_vira_nulo_ou_u_fffd(dados, rodar, paineis):
    servidor = com_rodada(dados, rodar)
    texto = json.dumps(painel_json(aviso="a\u0000b")).replace('"respostas": 3', '"respostas": NaN')
    escrever_painel(paineis, texto)
    codigo, _, erro = gravar_paineis(servidor, paineis)
    assert codigo == SAIDA_OK and "1.json: 2 valores trocados" in erro
    leitura = servidor.tabelas["paineis"][0]["leitura"]
    assert leitura["aviso"] == "a\ufffdb" and leitura["visao_geral"]["ultima"]["todas"]["soma"]["respostas"] is None


def test_erro_da_api_no_painel_e_falha(dados, rodar, paineis):
    servidor = com_rodada(dados, rodar)
    escrever_painel(paineis, painel_json())
    servidor.falhas = [RespostaHttp(400, {}, b'{"code": "PGRST100", "message": "pedido recusado"}')]
    codigo, _, erro = gravar_paineis(servidor, paineis)
    assert codigo == SAIDA_FALHA and "HTTP 400 PGRST100" in erro and "pedido recusado" not in erro
    assert servidor.tabelas["paineis"] == []


def test_argumentos_do_painel(tmp_path, paineis):
    servidor = PostgrestFalso()
    saida, erro = io.StringIO(), io.StringIO()
    assert main([], transporte=servidor, ambiente=AMBIENTE_PAINEL, saida=saida, erro=erro) == SAIDA_ARGUMENTO
    assert main(["--paineis", str(paineis), "--rodada", "2026-12-16"], transporte=servidor, ambiente=AMBIENTE_PAINEL,
                saida=saida, erro=erro) == SAIDA_ARGUMENTO
    assert "--rodada vale só com --dados" in erro.getvalue()
    codigo, _, texto = gravar_paineis(servidor, paineis)  # pasta sem nenhum .json
    assert codigo == SAIDA_FALHA and "nenhum painel" in texto
    assert gravar_paineis(servidor, tmp_path / "nao_existe")[0] == SAIDA_FALHA
    assert servidor.requisicoes == []


def test_dados_e_paineis_na_mesma_chamada(dados, paineis):
    gravar_arquivo(dados, "2026-12-16", linha(), "{cortada")
    escrever_painel(paineis, painel_json())
    servidor = PostgrestFalso()
    codigo, _, erro = gravar_paineis(servidor, paineis, "--dados", str(dados))
    # As respostas vão antes (o painel precisa da rodada); a linha ilegível deixa a saída 5, e o painel é gravado.
    assert codigo == SAIDA_DESCARTOU and "1 linhas ficaram fora do banco" in erro
    assert len(servidor.tabelas["respostas"]) == 1 and len(servidor.tabelas["paineis"]) == 1
    # Falha no painel pesa mais que a linha de fora.
    servidor.tabelas["paineis"][0]["gerado_em"] = "2030-01-01T00:00:00+00:00"
    servidor.tabelas["paineis"][0]["versao_calculo"] = "v2-outro"
    assert gravar_paineis(servidor, paineis, "--dados", str(dados))[0] == SAIDA_FALHA


# ---------------------------------------------------------------------------------------------------------------------
# A leitura paginada (_Cliente.ler) e a leitura por id (_Cliente.ler_por_ids), com páginas forjadas


def _cliente(paginas: list[list[dict]], requisicoes: list[Requisicao] | None = None) -> banco._Cliente:
    """Um cliente cujo servidor devolve as páginas dadas, uma por GET, e depois página vazia.

    Com teto de pedidos: um laço que nunca termina falha aqui, em vez de travar o CI até o timeout (revisão da #106,
    achado 15).
    """
    fila = list(paginas)
    pedidos = []

    def transporte(req: Requisicao) -> RespostaHttp:
        pedidos.append(req)
        if len(pedidos) > 50:
            raise AssertionError("mais de 50 pedidos: a leitura entrou em laço")
        if requisicoes is not None:
            requisicoes.append(req)
        corpo = fila.pop(0) if fila else []
        return RespostaHttp(200, {"content-type": "application/json"}, json.dumps(corpo).encode())

    return banco._Cliente(URL, CHAVE, transporte, lambda _: None)


@pytest.mark.parametrize("paginas", [
    # N4: a 2ª página não anda para a frente (id repetido ou menor): leria em laço ou perderia linhas.
    [[{"id": 1}, {"id": 5}], [{"id": 5}]],
    [[{"id": 1}, {"id": 5}], [{"id": 3}]],
    # N5: id que não é inteiro (texto, número quebrado, booleano, ausente) não serve de chave para id=gt.
    [[{"id": "7"}]],
    [[{"id": 7.0}]],
    [[{"id": True}]],
    [[{"x": 1}]],
], ids=["repetido", "menor", "texto", "quebrado", "booleano", "ausente"])
def test_pagina_sem_id_inteiro_e_crescente_e_erro(paginas):
    with pytest.raises(banco.ErroBanco, match="página sem id crescente"):
        _cliente(paginas).ler("respostas", "id", [], "teste")


def test_ler_pede_a_pagina_seguinte_depois_do_ultimo_id():
    requisicoes: list[Requisicao] = []
    lidas = _cliente([[{"id": 2}, {"id": 9}], [{"id": 11}]], requisicoes).ler("respostas", "id", [], "teste")
    assert [l["id"] for l in lidas] == [2, 9, 11]
    consultas = [dict(parse_qsl(urlsplit(r.url).query)) for r in requisicoes]
    assert [c.get("id") for c in consultas] == [None, "gt.9", "gt.11"]
    assert all(c["order"] == "id" for c in consultas)


def test_ler_por_ids_pede_pela_chave_e_completa_o_que_o_teto_cortou():
    requisicoes: list[Requisicao] = []
    cliente = _cliente([[{"id": 3, "t": "c"}, {"id": 8, "t": "h"}], [{"id": 12, "t": "l"}]], requisicoes)
    lidas = cliente.ler_por_ids("respostas", "id,t", [12, 3, 8], "teste")
    assert [l["id"] for l in lidas] == [3, 8, 12]
    consultas = [dict(parse_qsl(urlsplit(r.url).query)) for r in requisicoes]
    assert [c["id"] for c in consultas] == ["in.(3,8,12)", "in.(12)"]
    assert all(c["order"] == "id" and "offset" not in c for c in consultas)


@pytest.mark.parametrize("paginas, trecho", [
    ([[{"id": 3}, {"id": 4}]], "voltou uma linha que não foi pedida"),
    ([[{"id": 3}], [{"id": 3}]], "voltou uma linha que não foi pedida"),
    ([[{"id": 3}]], "1 de 2 linhas pedidas por id não voltaram"),
    ([[{"id": "3"}]], "linha sem id"),
], ids=["outro_id", "repetida", "faltou", "id_texto"])
def test_ler_por_ids_exige_exatamente_os_ids_pedidos(paginas, trecho):
    with pytest.raises(banco.ErroBanco, match=trecho):
        _cliente(paginas).ler_por_ids("respostas", "id", [3, 8], "teste")


def test_ler_por_ids_recusa_pedido_fora_do_formato():
    for ids in ([3, 3], [3, True], [3, "8"]):
        with pytest.raises(banco.ErroBanco, match="ids pedidos fora do formato"):
            _cliente([]).ler_por_ids("respostas", "id", ids, "teste")


# --- banco --ja-coletadas contra lixo do servidor (MOT-475, achado 25 da revisão N3 da #111) ---
# A lista diz ao job agendado quais dias NÃO coletar. Lixo que vira "dia coletado" perde a coleta do dia; por isso
# toda resposta fora do formato tem que dar falha e lista vazia (o job, sem lista, coleta: decisão do Felipe, 17/12).

_AGORA_LISTA = datetime(2026, 12, 17, 18, 0, tzinfo=timezone.utc)


def _servidor_com_um_dia() -> PostgrestFalso:
    servidor = PostgrestFalso()
    servidor.tabelas["rodadas"].append({"id": 1, "marca": "acme", "rodada": "2026-12-17"})
    servidor.tabelas["respostas"].append({"id": 2, "rodada_id": 1, "motor": "claude", "prompt_id": "p2",
                                          "desfecho": "recebida"})
    servidor.proximo_id = 3
    return servidor


def _lista(transporte) -> tuple[int, str]:
    saida, erro = io.StringIO(), io.StringIO()
    codigo = main(["--ja-coletadas"], transporte=transporte, ambiente=AMBIENTE, saida=saida, erro=erro,
                  dormir=lambda _: None, relogio=lambda: _AGORA_LISTA)
    return codigo, saida.getvalue()


def _respostas_devolvem(servidor: PostgrestFalso, corpo: list):
    """O servidor de verdade para tudo, menos o GET em ``respostas``, que devolve ``corpo``."""
    def transporte(req: Requisicao) -> RespostaHttp:
        if req.metodo == "GET" and urlsplit(req.url).path.endswith("/respostas"):
            servidor.requisicoes.append(req)
            return RespostaHttp(200, {"content-type": "application/json"}, json.dumps(corpo).encode())
        return servidor(req)
    return transporte


def test_ja_coletadas_servidor_normal_lista_o_dia():
    # O controle: sem lixo, o mesmo dia entra na lista. Os casos abaixo só mudam a resposta do servidor.
    assert _lista(_servidor_com_um_dia()) == (SAIDA_OK, "1:2026-12-17\n")


@pytest.mark.parametrize("corpo", [
    pytest.param([{}], id="K07-linha-vazia"),
    pytest.param([{"x": 1}], id="K07-linha-sem-id"),
    pytest.param([{"id": 2}, {"id": 3}], id="K06-mais-de-uma-linha-com-limit-1"),
])
def test_ja_coletadas_resposta_fora_do_formato_e_falha_sem_lista(corpo):
    codigo, saida = _lista(_respostas_devolvem(_servidor_com_um_dia(), corpo))
    assert (codigo, saida) == (SAIDA_FALHA, "")


@pytest.mark.parametrize("ajuste", [
    pytest.param({"sem_contagem": True}, id="K08-sem-content-range"),
    pytest.param({"contagem_a_mais": 1, "contagem_so_em": "rodadas"}, id="K08-servidor-contou-mais-do-que-devolveu"),
])
def test_ja_coletadas_leitura_das_rodadas_sem_contagem_certa_e_falha_sem_lista(ajuste):
    servidor = _servidor_com_um_dia()
    for nome, valor in ajuste.items():
        setattr(servidor, nome, valor)
    assert _lista(servidor) == (SAIDA_FALHA, "")
