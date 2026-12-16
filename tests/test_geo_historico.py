"""A junção do histórico das rodadas a partir dos artefatos do Actions, com transporte falso e zips em memória."""

from __future__ import annotations

import io
import json
import zipfile
from pathlib import Path

import geo_falso as falso
import pytest

from motim_crawler.geo import historico, leitura, rodadas
from motim_crawler.geo.pool import carregar_pool
from motim_crawler.geo.historico import SAIDA_ARGUMENTO, SAIDA_FALHA, SAIDA_OK, SAIDA_SEM_CONFIGURAR, main
from motim_crawler.http import FalhaRede, Requisicao, RespostaHttp

TOKEN = "ghs_tokenSintetico0123456789abcdef"
REPO = "dono-sintetico/repo-sintetico"
ASSINATURA = "sig=ASSINATURA-SINTETICA-0123456789"
LISTA = f"https://api.github.com/repos/{REPO}/actions/artifacts?per_page=100&page="
AMBIENTE = {"GITHUB_REPOSITORY": REPO, "GITHUB_TOKEN": TOKEN}


def linha(prompt: str = "acme-01", motor: str = "claude", texto: str = "RESPOSTA-SINTETICA") -> str:
    return json.dumps({"marca": "acme", "prompt_id": prompt, "motor": motor, "texto": texto}) + "\n"


def zip_com(*entradas: tuple[str, str | bytes]) -> bytes:
    memoria = io.BytesIO()
    with zipfile.ZipFile(memoria, "w", zipfile.ZIP_DEFLATED) as arquivo:
        for nome, conteudo in entradas:
            arquivo.writestr(nome, conteudo)
    return memoria.getvalue()


def _json(dados: object, codigo: int = 200, **cabecalhos: str) -> RespostaHttp:
    return RespostaHttp(codigo, {"content-type": "application/json", **cabecalhos}, json.dumps(dados).encode())


def endereco_zip(ident: int) -> str:
    return f"https://api.github.com/repos/{REPO}/actions/artifacts/{ident}/zip"


def endereco_blob(ident: int) -> str:
    return f"https://blob-sintetico.example.net/artefatos/{ident}.zip?{ASSINATURA}&se=2026-12-15"


def artefato(ident: int, criado: str, execucao: int, nome: str | None = None, expirado: bool = False) -> dict:
    return {"id": ident, "name": nome or f"geo-rodada-{execucao}-1", "size_in_bytes": 100, "expired": expirado,
            "created_at": criado, "archive_download_url": endereco_zip(ident),
            "workflow_run": {"id": execucao, "head_branch": "main"}}


class TransporteGitHubFalso:
    """Respostas por endereço exato, em fila. Guarda as requisições."""

    def __init__(self) -> None:
        self.rotas: dict[str, list[RespostaHttp | Exception]] = {}
        self.requisicoes: list[Requisicao] = []

    def rota(self, url: str, *respostas: RespostaHttp | Exception) -> None:
        self.rotas.setdefault(url, []).extend(respostas)

    def paginas(self, *paginas: list[dict]) -> None:
        for numero, itens in enumerate(paginas, 1):
            self.rota(LISTA + str(numero), _json({"total_count": 0, "artifacts": itens}))

    def artefato_com(self, ident: int, conteudo: bytes) -> None:
        """O download como na API real: 302 para o armazenamento, com URL assinada, e o zip lá."""
        self.rota(endereco_zip(ident), RespostaHttp(302, {"Location": endereco_blob(ident)}, b""))
        self.rota(endereco_blob(ident), RespostaHttp(200, {"content-type": "application/zip"}, conteudo))

    def __call__(self, requisicao: Requisicao) -> RespostaHttp:
        self.requisicoes.append(requisicao)
        fila = self.rotas.get(requisicao.url)
        if not fila:
            raise AssertionError(f"chamada sem resposta preparada: {historico.sem_consulta(requisicao.url)}")
        resposta = fila.pop(0)
        if isinstance(resposta, Exception):
            raise resposta
        return resposta

    def urls(self) -> list[str]:
        return [r.url for r in self.requisicoes]


@pytest.fixture
def rodar(tmp_path: Path):
    esperas: list[float] = []

    def _rodar(transporte, *argumentos: str, destino: Path | None = None, ambiente=None):
        saida, erro = io.StringIO(), io.StringIO()
        codigo = main(["--destino", str(destino or tmp_path / "historico"), *argumentos], transporte=transporte,
                      ambiente=AMBIENTE if ambiente is None else ambiente, saida=saida, erro=erro,
                      dormir=esperas.append)
        return codigo, saida.getvalue(), erro.getvalue()

    _rodar.destino = tmp_path / "historico"
    _rodar.esperas = esperas
    return _rodar


def _linhas_do_destino(destino: Path, rodada: str) -> list[dict]:
    return rodadas.ler_rodada(destino, rodada)[0]


def _sem_sobra(tmp_path: Path) -> None:
    """Nada de histórico parcial: nem destino, nem a pasta de trabalho ao lado."""
    assert not (tmp_path / "historico").exists()
    assert not [p for p in tmp_path.iterdir() if p.name.startswith(".historico-")]


def test_pagina_ate_o_fim_e_filtra_prefixo_e_expirado(rodar):
    transporte = TransporteGitHubFalso()
    outros = [{"id": 900 + i, "name": f"outro-{i}", "expired": False, "created_at": "2026-12-01T10:00:00Z",
               "archive_download_url": endereco_zip(900 + i)} for i in range(99)]
    pagina1 = [*outros, artefato(1, "2026-12-01T10:00:00Z", 101)]
    pagina2 = [artefato(2, "2026-12-02T10:00:00Z", 102),
               artefato(3, "2026-11-01T10:00:00Z", 103, expirado=True),
               {**artefato(4, "2026-12-02T11:00:00Z", 104), "name": "geo-painel-104-1"}]
    transporte.paginas(pagina1, pagina2)
    transporte.artefato_com(1, zip_com(("2026-12-01.jsonl", linha())))
    transporte.artefato_com(2, zip_com(("2026-12-02.jsonl", linha() + linha("acme-02"))))
    codigo, saida, erro = rodar(transporte)
    assert codigo == SAIDA_OK, erro
    # Duas páginas: a segunda veio com menos de 100 e encerrou a listagem.
    assert [u for u in transporte.urls() if u.startswith(LISTA)] == [LISTA + "1", LISTA + "2"]
    baixados = [u for u in transporte.urls() if u.endswith("/zip")]
    assert baixados == [endereco_zip(1), endereco_zip(2)]  # nem o expirado, nem o de outro nome
    assert rodadas.listar_rodadas(rodar.destino) == ["2026-12-01", "2026-12-02"]
    assert "2 artefatos baixados" in saida and "2 rodadas, 3 linhas" in saida
    assert "primeiro dia 2026-12-01, último dia 2026-12-02" in saida


def test_ignora_so_o_artefato_da_tentativa_do_dia_e_junta_a_rodada_local_por_ultimo(rodar, tmp_path: Path):
    transporte = TransporteGitHubFalso()
    # Tentativa 2 da execução 555: o artefato da tentativa 1 entra; o da tentativa 2 é a pasta local.
    transporte.paginas([artefato(1, "2026-12-15T10:00:00Z", 555, nome="geo-rodada-555-1"),
                        artefato(2, "2026-12-15T11:00:00Z", 555, nome="geo-rodada-555-2")])
    transporte.artefato_com(1, zip_com(("2026-12-15.jsonl", linha("acme-01", texto="TENTATIVA-1"))))
    local = tmp_path / "saida_geo"
    rodadas.Gravador(local, "2026-12-15").gravar(json.loads(linha("acme-01", texto="LOCAL")))
    rodadas.Gravador(local, "2026-12-15").gravar(json.loads(linha("acme-02", texto="LOCAL")))
    codigo, saida, erro = rodar(transporte, "--juntar", str(local), "--ignorar-artefato", "geo-rodada-555-2")
    assert codigo == SAIDA_OK, erro
    assert endereco_zip(1) in transporte.urls() and endereco_zip(2) not in transporte.urls()
    lidas = _linhas_do_destino(rodar.destino, "2026-12-15")
    assert [l["texto"] for l in lidas] == ["TENTATIVA-1", "LOCAL", "LOCAL"]
    assert "1 artefatos baixados, 1 rodadas locais juntadas" in saida and "3 linhas (2 únicas" in saida


def test_mesma_chave_em_duas_tentativas_vale_a_primeira_como_na_retomada(rodar, tmp_path: Path):
    """Só resposta vira linha (coleta.py: GRAVAVEIS); falha não grava. Recusa da tentativa 1 é resposta e fica.

    É o mesmo que a retomada na mesma pasta faria: a recusa gravada conta como feita e a pergunta não é refeita.
    """
    falso.escrever_pool(tmp_path / "pools")
    pool = carregar_pool(tmp_path / "pools" / "acme.toml")
    recusa = json.dumps({"marca": "acme", "prompt_id": "acme-01", "motor": "claude", "desfecho": "recusada",
                         "texto": "Não posso ajudar.", "fontes": []}) + "\n"
    recebida = json.dumps({"marca": "acme", "prompt_id": "acme-01", "motor": "claude", "desfecho": "recebida",
                           "texto": "A Acme é uma boa agência.", "fontes": []}) + "\n"
    transporte = TransporteGitHubFalso()
    transporte.paginas([artefato(1, "2026-12-15T10:00:00Z", 555, nome="geo-rodada-555-1")])
    transporte.artefato_com(1, zip_com(("2026-12-15.jsonl", recusa)))
    local = tmp_path / "saida_geo"
    rodadas.Gravador(local, "2026-12-15").gravar(json.loads(recebida))
    codigo, _, erro = rodar(transporte, "--juntar", str(local), "--ignorar-artefato", "geo-rodada-555-2")
    assert codigo == SAIDA_OK, erro
    celulas, _, _ = leitura.celulas_da_rodada(rodar.destino, "2026-12-15", {"acme": pool})
    assert [c.linha["desfecho"] for c in celulas] == ["recusada"]

    # Retomada na mesma pasta: com a recusa gravada, a pergunta não volta ao plano.
    retomada = tmp_path / "retomada"
    rodadas.Gravador(retomada, "2026-12-15").gravar(json.loads(recusa))
    feitas = {rodadas.chave(l) for l in rodadas.ler_rodada(retomada, "2026-12-15")[0]}
    assert ("acme", "acme-01", "claude") in feitas


def test_ordem_de_criacao_e_a_mesma_rodada_em_dois_artefatos_e_anexada(rodar):
    transporte = TransporteGitHubFalso()
    # A listagem vem fora de ordem; a junção segue a criação.
    transporte.paginas([artefato(2, "2026-12-15T12:00:00Z", 102), artefato(1, "2026-12-15T10:00:00Z", 101)])
    # O primeiro termina sem quebra de linha: o anexo não pode colar a próxima linha nele.
    transporte.artefato_com(1, zip_com(("2026-12-15.jsonl", linha(texto="PRIMEIRO").rstrip("\n"))))
    transporte.artefato_com(2, zip_com(("2026-12-15.jsonl", linha(texto="SEGUNDO") + linha("acme-02"))))
    codigo, _, erro = rodar(transporte)
    assert codigo == SAIDA_OK, erro
    assert [u for u in transporte.urls() if u.endswith("/zip")] == [endereco_zip(1), endereco_zip(2)]
    lidas, ilegiveis = rodadas.ler_rodada(rodar.destino, "2026-12-15")
    assert ilegiveis == 0 and [l["texto"] for l in lidas] == ["PRIMEIRO", "SEGUNDO", "RESPOSTA-SINTETICA"]


@pytest.mark.parametrize("faltando", ["GITHUB_TOKEN", "GITHUB_REPOSITORY"])
def test_variavel_ausente_sai_com_7_sem_chamar_nada(rodar, faltando):
    transporte = TransporteGitHubFalso()
    ambiente = {k: v for k, v in AMBIENTE.items() if k != faltando}
    codigo, saida, erro = rodar(transporte, ambiente=ambiente)
    assert codigo == SAIDA_SEM_CONFIGURAR and faltando in erro and not transporte.requisicoes
    assert TOKEN not in saida + erro and REPO not in saida + erro


def test_destino_que_nao_esta_vazio_sai_com_2(rodar, tmp_path: Path):
    destino = tmp_path / "historico"
    destino.mkdir()
    (destino / "resto.txt").write_text("de outra execução", encoding="utf-8")
    transporte = TransporteGitHubFalso()
    codigo, _, erro = rodar(transporte)
    assert codigo == SAIDA_ARGUMENTO and "vazio" in erro and not transporte.requisicoes
    assert sorted(p.name for p in destino.iterdir()) == ["resto.txt"]


def test_destino_vazio_que_ja_existe_serve(rodar, tmp_path: Path):
    (tmp_path / "historico").mkdir()
    transporte = TransporteGitHubFalso()
    transporte.paginas([artefato(1, "2026-12-15T10:00:00Z", 101)])
    transporte.artefato_com(1, zip_com(("2026-12-15.jsonl", linha())))
    assert rodar(transporte)[0] == SAIDA_OK
    assert rodadas.listar_rodadas(rodar.destino) == ["2026-12-15"]


def test_caminho_do_zip_nao_decide_onde_gravar_e_o_que_nao_e_rodada_fica_de_fora(rodar, tmp_path: Path):
    transporte = TransporteGitHubFalso()
    transporte.paginas([artefato(1, "2026-12-15T10:00:00Z", 101)])
    transporte.artefato_com(1, zip_com(
        ("../../x.jsonl", linha(texto="FUGA")),
        ("../../2026-12-03.jsonl", linha(texto="SUBIU")),
        ("/tmp/absoluto/2026-12-04.jsonl", linha(texto="ABSOLUTO")),
        ("C:\\Windows\\2026-12-05.jsonl", linha(texto="WINDOWS")),
        ("sub/", ""),
        ("notas.txt", "não é rodada"),
        ("2026-12-15.jsonl.bak", linha()),
        ("2026-13-xx.jsonl", linha()),
        ("2026-12-15.jsonl", linha(texto="CERTA"))))
    codigo, saida, erro = rodar(transporte)
    assert codigo == SAIDA_OK, erro
    assert rodadas.listar_rodadas(rodar.destino) == ["2026-12-03", "2026-12-04", "2026-12-05", "2026-12-15"]
    assert sorted(p.name for p in rodar.destino.iterdir()) == ["rodadas"]
    # Nada fora do destino: nem x.jsonl, nem rodada subida de pasta.
    fora = [p for p in tmp_path.rglob("*") if p.is_file() and rodar.destino not in p.parents]
    assert fora == []
    assert not list(tmp_path.parent.glob("x.jsonl")) and not list(tmp_path.parent.glob("2026-12-0*.jsonl"))
    assert "4 arquivos que não são rodada ignorados" in saida


def test_zip_corrompido_falha_sem_historico_parcial(rodar, tmp_path: Path):
    transporte = TransporteGitHubFalso()
    transporte.paginas([artefato(1, "2026-12-14T10:00:00Z", 101), artefato(2, "2026-12-15T10:00:00Z", 102)])
    transporte.artefato_com(1, zip_com(("2026-12-14.jsonl", linha())))
    transporte.artefato_com(2, b"PK\x03\x04 isto nao e um zip inteiro")
    local = tmp_path / "saida_geo"
    rodadas.Gravador(local, "2026-12-15").gravar(json.loads(linha()))
    codigo, _, erro = rodar(transporte, "--juntar", str(local))
    assert codigo == SAIDA_FALHA and "geo-rodada-102-1 (id 2)" in erro and "zip inválido" in erro
    assert "Nenhum histórico gravado" in erro
    _sem_sobra(tmp_path)


def test_falha_http_no_meio_falha_sem_historico_parcial(rodar, tmp_path: Path):
    transporte = TransporteGitHubFalso()
    transporte.paginas([artefato(1, "2026-12-13T10:00:00Z", 101), artefato(2, "2026-12-14T10:00:00Z", 102),
                        artefato(3, "2026-12-15T10:00:00Z", 103)])
    transporte.artefato_com(1, zip_com(("2026-12-13.jsonl", linha())))
    transporte.rota(endereco_zip(2), _json({"message": "Not Found"}, 404))
    codigo, _, erro = rodar(transporte)
    assert codigo == SAIDA_FALHA and "id 2" in erro and "HTTP 404: Not Found" in erro
    assert endereco_zip(3) not in transporte.urls() and rodar.esperas == []  # 404 não tem nova tentativa
    _sem_sobra(tmp_path)


def test_erro_passageiro_tem_nova_tentativa_e_esgotado_falha(rodar, tmp_path: Path):
    transporte = TransporteGitHubFalso()
    transporte.rota(LISTA + "1", _json({"message": "x"}, 502), _json({"message": "lento"}, 429, **{"Retry-After": "7"}),
                    _json({"artifacts": [artefato(1, "2026-12-15T10:00:00Z", 101)]}))
    transporte.rota(endereco_zip(1), RespostaHttp(302, {"location": endereco_blob(1)}, b""))
    transporte.rota(endereco_blob(1), FalhaRede("TimeoutError"),
                    RespostaHttp(200, {}, zip_com(("2026-12-15.jsonl", linha()))))
    codigo, _, erro = rodar(transporte)
    assert codigo == SAIDA_OK, erro
    assert rodar.esperas == [2.0, 7.0, 2.0]

    transporte = TransporteGitHubFalso()
    transporte.paginas([artefato(1, "2026-12-15T10:00:00Z", 101)])
    transporte.rota(endereco_zip(1), *[_json({"message": "indisponível"}, 503)] * 3)
    codigo, _, erro = rodar(transporte, destino=tmp_path / "outro")
    assert codigo == SAIDA_FALHA and "HTTP 503: indisponível (3 tentativas)" in erro
    assert not (tmp_path / "outro").exists()


def test_token_nao_vai_para_o_host_do_redirecionamento(rodar):
    transporte = TransporteGitHubFalso()
    transporte.paginas([artefato(1, "2026-12-15T10:00:00Z", 101)])
    transporte.artefato_com(1, zip_com(("2026-12-15.jsonl", linha())))
    assert rodar(transporte)[0] == SAIDA_OK
    for requisicao in transporte.requisicoes:
        com_token = any(TOKEN in v for v in requisicao.cabecalhos.values())
        autorizacao = any(k.lower() == "authorization" for k in requisicao.cabecalhos)
        if requisicao.url.startswith("https://api.github.com/"):
            assert com_token and autorizacao
        else:
            assert requisicao.url == endereco_blob(1)
            assert not com_token and not autorizacao
    assert sum(1 for r in transporte.requisicoes if r.url == endereco_blob(1)) == 1


def test_endereco_de_download_fora_da_api_nao_recebe_o_token(rodar, tmp_path: Path):
    transporte = TransporteGitHubFalso()
    estranho = {**artefato(1, "2026-12-15T10:00:00Z", 101),
                "archive_download_url": "https://outro-host.example/zip?token=1"}
    transporte.paginas([estranho])
    codigo, saida, erro = rodar(transporte)
    assert codigo == SAIDA_FALHA and "fora de api.github.com" in erro and "token=1" not in saida + erro
    assert all(r.url.startswith("https://api.github.com/") for r in transporte.requisicoes)
    _sem_sobra(tmp_path)


def test_saida_nao_tem_token_consulta_assinada_nem_resposta(rodar, tmp_path: Path):
    transporte = TransporteGitHubFalso()
    transporte.paginas([artefato(1, "2026-12-15T10:00:00Z", 101)])
    transporte.artefato_com(1, zip_com(("2026-12-15.jsonl", linha(texto="CONTEUDO-DE-CLIENTE"))))
    codigo, saida, erro = rodar(transporte)
    assert codigo == SAIDA_OK
    # Falha no armazenamento: a mensagem diz o host, e não a URL assinada.
    transporte = TransporteGitHubFalso()
    transporte.paginas([artefato(1, "2026-12-15T10:00:00Z", 101)])
    transporte.rota(endereco_zip(1), RespostaHttp(302, {"Location": endereco_blob(1)}, b""))
    transporte.rota(endereco_blob(1), RespostaHttp(403, {}, b"<Error>AuthenticationFailed</Error>"))
    codigo2, saida2, erro2 = rodar(transporte, destino=tmp_path / "outro")
    assert codigo2 == SAIDA_FALHA and "blob-sintetico.example.net" in erro2 and "HTTP 403" in erro2
    # Mensagem da API que repete o token: passa pelo ocultador.
    transporte = TransporteGitHubFalso()
    transporte.rota(LISTA + "1", _json({"message": f"Bad credentials for {TOKEN}"}, 401))
    codigo3, saida3, erro3 = rodar(transporte, destino=tmp_path / "terceiro")
    assert codigo3 == SAIDA_FALHA and "Bad credentials" in erro3 and "[oculto]" in erro3
    tudo = saida + erro + saida2 + erro2 + saida3 + erro3
    assert TOKEN not in tudo and ASSINATURA not in tudo and "sig=" not in tudo
    assert "CONTEUDO-DE-CLIENTE" not in tudo


def test_teto_por_entrada_e_por_zip(rodar, tmp_path: Path, monkeypatch: pytest.MonkeyPatch):
    monkeypatch.setattr(historico, "TETO_ENTRADA", 50)
    transporte = TransporteGitHubFalso()
    transporte.paginas([artefato(1, "2026-12-15T10:00:00Z", 101)])
    transporte.artefato_com(1, zip_com(("2026-12-15.jsonl", linha() * 5)))
    codigo, _, erro = rodar(transporte)
    assert codigo == SAIDA_FALHA and "acima do teto" in erro and "2026-12-15.jsonl" in erro
    _sem_sobra(tmp_path)

    monkeypatch.setattr(historico, "TETO_ENTRADA", 10_000)
    monkeypatch.setattr(historico, "TETO_ZIP", 50)
    # O tamanho declarado na listagem passa por baixo do teto; o zip baixado, não.
    transporte = TransporteGitHubFalso()
    transporte.paginas([{**artefato(1, "2026-12-15T10:00:00Z", 101), "size_in_bytes": 10}])
    transporte.artefato_com(1, zip_com(("2026-12-15.jsonl", linha() * 5)))
    codigo, _, erro = rodar(transporte)
    assert codigo == SAIDA_FALHA and "acima do teto de 50" in erro and endereco_blob(1) in transporte.urls()
    _sem_sobra(tmp_path)
    # E o declarado acima do teto nem é baixado.
    transporte = TransporteGitHubFalso()
    transporte.paginas([{**artefato(1, "2026-12-15T10:00:00Z", 101), "size_in_bytes": 51}])
    codigo, _, erro = rodar(transporte)
    assert codigo == SAIDA_FALHA and "51 bytes" in erro and endereco_zip(1) not in transporte.urls()
    _sem_sobra(tmp_path)


def test_zero_artefatos_sem_juntar_falha_e_com_juntar_segue(rodar, tmp_path: Path):
    transporte = TransporteGitHubFalso()
    transporte.paginas([])
    codigo, _, erro = rodar(transporte, "--juntar", str(tmp_path / "nao_existe"))
    assert codigo == SAIDA_FALHA and "nenhuma rodada" in erro
    _sem_sobra(tmp_path)

    local = tmp_path / "saida_geo"
    rodadas.Gravador(local, "2026-12-15-teste").gravar(json.loads(linha()))
    transporte = TransporteGitHubFalso()
    transporte.paginas([])
    codigo, saida, erro = rodar(transporte, "--juntar", str(local))
    assert codigo == SAIDA_OK, erro
    assert "0 artefatos baixados, 1 rodadas locais juntadas" in saida
    assert rodadas.listar_rodadas(rodar.destino) == ["2026-12-15-teste"]


def _de_branch(ident: int, criado: str, execucao: int, branch: str) -> dict:
    return {**artefato(ident, criado, execucao), "workflow_run": {"id": execucao, "head_branch": branch}}


def test_so_da_main_deixa_de_fora_artefato_de_branch(rodar, tmp_path: Path):
    """O modo do gravador do banco: coleta de teste numa branch não entra como coleta real."""
    listagem = [artefato(1, "2026-12-15T10:00:00Z", 101),
                _de_branch(2, "2026-12-15T11:00:00Z", 102, "feat/geo-teste"),
                {**artefato(3, "2026-12-15T12:00:00Z", 103), "workflow_run": None}]
    transporte = TransporteGitHubFalso()
    transporte.paginas(listagem)
    transporte.artefato_com(1, zip_com(("2026-12-15.jsonl", linha(texto="MAIN"))))
    codigo, saida, erro = rodar(transporte, "--so-da-main")
    assert codigo == SAIDA_OK, erro
    assert [u for u in transporte.urls() if u.endswith("/zip")] == [endereco_zip(1)]
    assert [l["texto"] for l in _linhas_do_destino(rodar.destino, "2026-12-15")] == ["MAIN"]
    assert "1 artefatos geo-rodada-* não expirados a baixar; 2 de outra branch ficaram de fora" in saida
    # Sem a opção (o painel), os três entram, como antes.
    transporte = TransporteGitHubFalso()
    transporte.paginas(listagem)
    for ident in (1, 2, 3):
        transporte.artefato_com(ident, zip_com(("2026-12-15.jsonl", linha(texto=f"A{ident}"))))
    assert rodar(transporte, destino=tmp_path / "painel")[0] == SAIDA_OK


def test_com_falhas_traz_o_arquivo_de_falhas_do_zip_e_da_pasta_local(rodar, tmp_path: Path):
    transporte = TransporteGitHubFalso()
    transporte.paginas([artefato(1, "2026-12-15T10:00:00Z", 101), artefato(2, "2026-12-16T10:00:00Z", 102)])
    transporte.artefato_com(1, zip_com(("2026-12-15.jsonl", linha(texto="RESPOSTA")),
                                       ("2026-12-15.falhas.jsonl", linha("acme-02", texto="FALHA")),
                                       ("2026-12-15.falhas.jsonl.bak", linha()),
                                       ("2026-13-xx.falhas.jsonl", linha())))
    # Uma rodada em que nada teve resposta: só o arquivo de falhas.
    transporte.artefato_com(2, zip_com(("2026-12-16.falhas.jsonl", linha(texto="SO-FALHA"))))
    local = tmp_path / "saida_geo"
    rodadas.Gravador(local, "2026-12-17", falhas=True).gravar(json.loads(linha(texto="LOCAL")))
    codigo, saida, erro = rodar(transporte, "--com-falhas", "--juntar", str(local))
    assert codigo == SAIDA_OK, erro
    assert rodadas.listar_rodadas(rodar.destino) == ["2026-12-15"]
    assert rodadas.listar_falhas(rodar.destino) == ["2026-12-15", "2026-12-16", "2026-12-17"]
    assert [l["texto"] for l in rodadas.ler_falhas(rodar.destino, "2026-12-15")[0]] == ["FALHA"]
    assert [l["texto"] for l in rodadas.ler_falhas(rodar.destino, "2026-12-17")[0]] == ["LOCAL"]
    assert "2 arquivos que não são rodada ignorados" in saida


def test_sem_com_falhas_o_arquivo_de_falhas_fica_de_fora(rodar):
    """O painel não lê falhas: sem a opção, o arquivo conta como o que não é rodada, como antes."""
    transporte = TransporteGitHubFalso()
    transporte.paginas([artefato(1, "2026-12-15T10:00:00Z", 101)])
    transporte.artefato_com(1, zip_com(("2026-12-15.jsonl", linha()), ("2026-12-15.falhas.jsonl", linha())))
    codigo, saida, erro = rodar(transporte)
    assert codigo == SAIDA_OK, erro
    assert rodadas.listar_falhas(rodar.destino) == [] and "1 arquivos que não são rodada ignorados" in saida
