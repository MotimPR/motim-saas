"""O log público do geo-monitor nunca mostra o nome de uma marca.

O repositório é público, e qualquer um lê o log das execuções. A lista de marcas monitoradas é a lista de clientes, então
o log diz a posição da marca na pasta dos pools ("marca 2"), e não o nome (``log_publico``).

Aqui os passos do ``geo-monitor.yml`` rodam de verdade: o bash de cada ``run`` tirado do YAML, com as CLIs reais e só as
IAs, o banco, o ``gpg``, o ``git`` do cadastro privado, o relógio e a pasta dos pools trocados
(``geo_python_falso.py``). A execução roda como no Actions (``GITHUB_ACTIONS=true``), então todo passo que lê o cadastro
precisa declarar a origem dele (MOT-538): um que esquecesse falharia aqui. ``Execucao`` junta tudo o que
o Actions publica: o nome dos jobs e dos passos, o bloco ``env`` e o ``with`` que o runner imprime sozinho, o texto e a
saída do ``run``, o resumo e, como no modo debug, as saídas de passo e os arquivos que o ``hashFiles`` acha. Um nome, ou o
texto de uma pergunta, em qualquer um deles reprova. As marcas e as perguntas são inventadas, com palavras que não
aparecem em mais nada.

O limite: só protege a linha que algum cenário executa, e com um dado que traga o nome. Mensagem nova num ramo raro
precisa de um cenário que passe por ela, com o trecho dela em ``_conferir_log`` e com a marca no valor que ela poderia
imprimir: um erro falso sem o nome deixa a linha verde mesmo quando ela vaza.

Nenhum cenário passa por estes ramos (medido em 24/12/2026; ``validar`` e ``resumo``, que o workflow não chama, à parte):

- no começo das CLIs: argumento inválido, chave ou variável de ambiente ausente, ``config/geo.toml`` com erro;
- na coleta e na classificação: a API do classificador que falha e, da saída inválida dele, tudo o que não é o nome fora
  da lista; as outras mensagens de ``classificacao.ErroSaida`` também citam o nome, e hoje só vão ao banco;
- no ``artefato``: chave trocada, pacote inválido e gpg que falha;
- ao gravar: resposta malformada do banco, parte das conferências depois de gravar, linha de classificação inválida,
  rodada sem linha gravável e linha que fica fora do banco;
- parte das validações de pool, links, texto da marca e tipos de fonte;
- no workflow: o topo da ``main`` em outro commit.
"""

from __future__ import annotations

import base64
import hashlib
import io
import json
import os
import pickle
import re
import shutil
import subprocess
import sys
import unicodedata
from datetime import date, timedelta
from pathlib import Path

import geo_falso as falso
import pytest
import test_geo_banco as tb
import test_geo_classificar_rodada as tc
import yaml

from motim_crawler.geo import banco, classificar_rodada, historico_banco, log_publico
from motim_crawler.geo.__main__ import main as geo
from motim_crawler.geo.config import PASTA_POOLS_PADRAO
from motim_crawler.geo.pool import LISTA_DE_MARCAS
from motim_crawler.http import RespostaHttp

TESTES = Path(__file__).resolve().parent
WORKFLOW = TESTES.parent / ".github" / "workflows" / "geo-monitor.yml"
_BASH = shutil.which("bash")
AGORA = "2026-12-23T15:20:00+00:00"
DIA = "2026-12-23"
SHA = "0123456789abcdef0123456789abcdef01234567"

# A 1 e a 2 da pasta dos pools, e uma que está no banco e não tem mais pool.
PRIMEIRA, SEGUNDA, SEM_POOL = "aroeira-lilas", "quindim-zarolho", "mandacaru-azul"
# A 3, que só existe nos cenários com cadastro privado (MOT-538): lá a 2 é a marca pública, e a 1 e a 3 vêm de fora.
TERCEIRA = "xiquexique-roxo"
_NOMES = {PRIMEIRA: "Aroeira Lilás", SEGUNDA: "Quindim Zarolho", TERCEIRA: "Xiquexique Roxo"}
# O alfinete, o repositório e a chave de leitura dos cenários com cadastro privado: tudo inventado.
COMMIT_DO_CADASTRO = "89abcdef0123456789abcdef0123456789abcdef"
REPOSITORIO_DO_CADASTRO = "dono-inventado/cadastro-de-teste"
ALFINETE_VAZIO = 'repositorio = ""\ncommit = ""\n'
ALFINETE = f'repositorio = "{REPOSITORIO_DO_CADASTRO}"\ncommit = "{COMMIT_DO_CADASTRO}"\n'
CHAVE_DE_LEITURA = "chave-de-leitura-falsa-so-para-teste-0005"
ORIGEM = "${{ runner.temp }}/geo-cadastro"
AMBIENTE_DO_RODAR = "${{ github.ref == 'refs/heads/main' && 'geo-cadastro' || 'geo-ensaio' }}"
# Onde a chave de leitura do cadastro mora: só nestes environments, os dois presos à main.
COM_A_CHAVE_DE_LEITURA = {"geo-banco", "geo-cadastro"}
# Pedaços de tudo o que diz quem é a marca: slug, nome, apelido, domínio e id de pergunta. E o concorrente do pool, e uma
# palavra que está em toda pergunta dele.
PEDACOS = ("aroeira", "lilas", "quindim", "zarolho", "mandacaru", "doceria", "tamarineira", "jabuticabeira",
           "xiquexique", "roxo")
# O passo do job gravar sem id. Sem rodada coletada, os cenários do histórico e dos painéis pulam os três primeiros,
# como no disparo "só gravar".
DECIFRAR = "Decifrar as respostas"
SEM_COLETA = (DECIFRAR, "gravar", "rotulos")


def _codificados() -> set[str]:
    """O slug e o nome em hash ou base64: um hash simples se reverte testando nomes conhecidos."""
    saida = set()
    for texto in (PRIMEIRA, SEGUNDA, TERCEIRA, SEM_POOL, *_NOMES.values()):
        bruto = texto.encode("utf-8")
        saida |= {getattr(hashlib, h)(bruto).hexdigest()[:8] for h in ("md5", "sha1", "sha256")}
        saida.add(base64.b64encode(bruto).decode()[:12].casefold())
    return saida


def nomes_em(texto: str) -> set[str]:
    simples = "".join(c for c in unicodedata.normalize("NFKD", texto) if not unicodedata.combining(c)).casefold()
    return {p for p in (*PEDACOS, *_codificados()) if p in simples}


def _pool(slug: str) -> str:
    nome = _NOMES[slug]
    return (falso.POOL_ACME.replace("Acme Comunicação", f"Doceria {nome}").replace("acme.example",
                                                                                 f"{slug.replace('-', '')}.example")
            .replace('"Acme"', f'"{nome}"').replace("acme", slug).replace("Rival", "Tamarineira")
            .replace("rival.example", "tamarineira.example").replace("agência sintética", "jabuticabeira sintética"))


def _cadastrar(pasta: Path, *slugs: str) -> Path:
    """O cadastro inteiro de cada marca (pool, links e texto do painel) em ``pasta``."""
    for slug in slugs:
        falso.escrever_pool(pasta, slug, _pool(slug))
        for sub in ("links", "painel"):
            (pasta / sub).mkdir(exist_ok=True)
        (pasta / "links" / f"{slug}.toml").write_text(
            f'[[links]]\nurl = "https://veiculo.example/{slug}"\nveiculo = "Veículo"\ntipo = "materia"\n'
            f'publicado = 2026-12-01\ntitulo = "{_NOMES[slug]}"\n', encoding="utf-8")
        (pasta / "painel" / f"{slug}.toml").write_text(
            'artigo = "a"\ncategoria = "agência"\ncategoria_plural = "agências"\nartigo_categoria = "a"\n',
            encoding="utf-8")
    return pasta


@pytest.fixture
def pools(tmp_path: Path) -> Path:
    pasta = _cadastrar(tmp_path / "pools", SEGUNDA, PRIMEIRA)
    shutil.copy(PASTA_POOLS_PADRAO / "tipos_de_fonte.toml", pasta / "tipos_de_fonte.toml")
    return pasta


@pytest.fixture
def so_a_publica(tmp_path: Path) -> Path:
    """``config/geo`` como no repositório público: só a marca da casa, que é a 2 na soma das pastas."""
    pasta = _cadastrar(tmp_path / "pools-publicos", SEGUNDA)
    shutil.copy(PASTA_POOLS_PADRAO / "tipos_de_fonte.toml", pasta / "tipos_de_fonte.toml")
    return pasta


@pytest.fixture
def privada(tmp_path: Path) -> Path:
    """O que o commit do alfinete entrega: a 1 e a 3, com a lista de marcas. Fica fora de toda área de trabalho."""
    pasta = _cadastrar(tmp_path / "repositorio-privado", TERCEIRA, PRIMEIRA)
    (pasta / LISTA_DE_MARCAS).write_text(f"marcas = {json.dumps([PRIMEIRA, TERCEIRA])}\n", encoding="utf-8")
    return pasta


class Execucao:
    """Uma execução do workflow, passo a passo, e tudo o que ela publica (``log``)."""

    def __init__(self, tmp_path: Path, pools: Path, servidor, *, evento: str = "schedule", inputs: dict | None = None,
                 ramo: str = "refs/heads/main", alfinete: str = ALFINETE_VAZIO, privada: Path | None = None,
                 chave_de_leitura: str = "", **ambiente: str) -> None:
        self.fluxo = yaml.safe_load(WORKFLOW.read_text(encoding="utf-8"))
        self.raiz, self.pools, self.jobs_feitos = tmp_path, pools, 0
        self.alfinete, self.chave_de_leitura, self.git = alfinete, chave_de_leitura, tmp_path / "git-chamadas.jsonl"
        self.temp, self.artefatos = tmp_path / "runner-temp", tmp_path / "artefatos"
        for pasta in (self.temp, self.artefatos, tmp_path / "bin"):
            pasta.mkdir()
        self.arquivo_do_banco = tmp_path / "banco.pickle"
        self.arquivo_do_banco.write_bytes(pickle.dumps(servidor))
        self.log, self.codigos = "", {}
        dados = {"inputs": inputs} if evento == "workflow_dispatch" else {"schedule": "17 15 * * *"}
        self.evento = tmp_path / "evento.json"
        self.evento.write_text(json.dumps(dados, ensure_ascii=False), encoding="utf-8")
        self.contexto: dict = {
            "github": {"event": dados, "event_name": evento, "ref": ramo, "sha": SHA, "run_id": "4242",
                       "run_attempt": "1", "token": "token"},
            "inputs": inputs or {}, "needs": {}, "steps": {}, "runner": {"temp": self.temp.as_posix()},
            "vars": {"geo_classificar": "true", "geo_artefato_chave_publica": "publica"},
            "secrets": {"supabase_secret_key": tb.CHAVE, "claude_api_key": "sk-ant-falsa-so-para-teste-0001",
                        "chatgpt_api_key": "sk-falsa-so-para-teste-0002", "perplexity_api_key": "pplx-falsa-teste-03",
                        "gemini_api_key": "falsa-so-para-teste-0004", "geo_artefato_chave_privada": "privada"}}
        for nome, corpo in (("python", f'exec "{Path(sys.executable).as_posix()}" '
                                       f'"{(TESTES / "geo_python_falso.py").as_posix()}" "$@"'),
                            ("pip", "exit 0"), ("gh", 'echo "$GITHUB_SHA"')):
            (tmp_path / "bin" / nome).write_text(f"#!/bin/sh\n{corpo}\n", encoding="utf-8", newline="\n")
            (tmp_path / "bin" / nome).chmod(0o755)
        self.ambiente = {**os.environ, "PATH": str(tmp_path / "bin") + os.pathsep + os.environ.get("PATH", ""),
                         "BANCO_FALSO": str(self.arquivo_do_banco), "AGORA": AGORA, "NOME_NA_EXCECAO": SEGUNDA,
                         "GITHUB_SHA": SHA, "GITHUB_RUN_ID": "4242", "GITHUB_RUN_ATTEMPT": "1",
                         "GITHUB_REPOSITORY": "dono/repositorio", "GITHUB_EVENT_PATH": self.evento.as_posix(),
                         "RUNNER_TEMP": self.temp.as_posix(), "GITHUB_ACTIONS": "true", "GITHUB_REF": ramo,
                         "GIT_CHAMADAS": str(self.git), "CADASTRO_PRIVADO": str(privada or ""), **ambiente}
        self._publicar(self.fluxo["name"], self._resolver(self.fluxo.get("run-name", "")))

    @property
    def chamadas_do_git(self) -> list[dict]:
        if not self.git.is_file():
            return []
        return [json.loads(l) for l in self.git.read_text(encoding="utf-8").splitlines()]

    def _environment(self, job: dict) -> str | None:
        """O environment do job. A única expressão aceita é a do ``rodar``, resolvida pelo ramo da execução."""
        declarado = job.get("environment")
        if declarado == AMBIENTE_DO_RODAR:
            return "geo-cadastro" if self.contexto["github"]["ref"] == "refs/heads/main" else "geo-ensaio"
        assert declarado is None or "${{" not in declarado, f"environment que o simulador não conhece: {declarado}"
        return declarado

    @property
    def servidor(self):
        return pickle.loads(self.arquivo_do_banco.read_bytes())

    @servidor.setter
    def servidor(self, valor) -> None:
        self.arquivo_do_banco.write_bytes(pickle.dumps(valor))

    def _publicar(self, *textos: object) -> None:
        self.log += "".join(f"{t}\n" for t in textos)

    def _resolver(self, valor: object, no_log: bool = True) -> str:
        """O valor com as expressões trocadas, como o runner o imprime (``no_log``: o segredo vira ``***``)."""
        def troca(achado: re.Match) -> str:
            expressao = achado[1]
            em_json = re.fullmatch(r"toJSON\((.+)\)", expressao, re.IGNORECASE)
            caminho = (em_json[1] if em_json else expressao).strip().lower()
            assert re.fullmatch(r"[a-z_][\w-]*(\.[\w-]+)*", caminho), f"expressão que o simulador não conhece: {expressao}"
            if caminho.startswith("secrets.") and no_log:
                return "***"
            atual: object = self.contexto
            for parte in caminho.split("."):
                atual = atual.get(parte) if isinstance(atual, dict) else None
            return json.dumps(atual, ensure_ascii=False) if em_json else "" if atual is None else str(atual)
        return re.sub(r"\$\{\{\s*(.*?)\s*\}\}", troca, str(valor))

    def job(self, nome: str, *, pular: tuple[str, ...] = (), ja_no_arquivo: tuple[dict, ...] = ()) -> None:
        """Os passos do job, em ordem, menos os de ``pular``. Um passo vermelho não para os seguintes: vê mais log.

        Cada job começa numa pasta nova, com ``config/geo`` e o alfinete do cadastro, como depois do checkout, e num
        runner novo, sem a pasta do cadastro que o job anterior buscou: de um para o outro, só o artefato passa. A chave
        de leitura do cadastro só existe para o job cujo environment a guarda. ``ja_no_arquivo``: as linhas que o
        arquivo da rodada do dia já tem quando o job começa.
        """
        job = self.fluxo["jobs"][nome]
        self.jobs_feitos += 1
        self.pasta = self.raiz / f"trabalho-{self.jobs_feitos}"
        shutil.copytree(self.pools, self.pasta / "config" / "geo")
        (self.pasta / "config" / "geo-cadastro.toml").write_text(self.alfinete, encoding="utf-8")
        shutil.rmtree(self.temp / "geo-cadastro", ignore_errors=True)
        self.ambiente["POOLS"] = str(self.pasta / "config" / "geo")
        self.ambiente["GITHUB_WORKSPACE"] = self.pasta.as_posix()
        self.environment = self._environment(job)
        self.contexto["secrets"]["geo_cadastro_chave_leitura"] = (
            self.chave_de_leitura if self.environment in COM_A_CHAVE_DE_LEITURA else "")
        if ja_no_arquivo:
            tb.gravar_arquivo(self.pasta / "saida_geo", DIA, *ja_no_arquivo)
        self.contexto["steps"] = {}
        self._publicar(self._resolver(job.get("name", nome)))
        for passo in job["steps"]:
            identificador = passo.get("id") or passo.get("name") or passo["uses"].split("@")[0]
            if identificador in pular:
                continue
            self._publicar(self._resolver(passo.get("name", identificador)))
            # No modo debug, o hashFiles escreve cada arquivo que acha.
            for padrao in re.findall(r"hashFiles\('([^']+)'\)", str(passo.get("if", ""))):
                self._publicar(*(p.relative_to(self.pasta).as_posix() for p in self.pasta.glob(padrao)))
            saidas, codigo = {}, 0
            if "run" in passo:
                codigo, saidas = self._run(passo, job.get("env") or {})
                self.codigos[identificador] = codigo
            else:
                entradas = {k: self._resolver(v) for k, v in (passo.get("with") or {}).items()}
                self._publicar(*(f"{k}: {v}" for k, v in entradas.items()))
                self._artefato(passo["uses"].split("@")[0], entradas)
            self.contexto["steps"][identificador.lower()] = {
                "outputs": saidas, "outcome": "failure" if codigo else "success"}
        saidas_do_job = {k.lower(): self._resolver(v) for k, v in (job.get("outputs") or {}).items()}
        self._publicar(*(f"{k}={v}" for k, v in saidas_do_job.items()))
        self.contexto["needs"][nome.lower()] = {"outputs": saidas_do_job}

    def _artefato(self, acao: str, entradas: dict[str, str]) -> None:
        """O upload e o download do artefato; no modo debug, a ação escreve o nome de cada arquivo."""
        if acao == "actions/upload-artifact":
            origem, destino = self.pasta, self.artefatos / entradas["name"]
            arquivos = sorted(self.pasta.glob(entradas["path"]))
        elif acao == "actions/download-artifact":
            origem, destino = self.artefatos / entradas["name"], self.pasta / entradas["path"]
            arquivos = sorted(origem.glob("*"))
        else:
            return
        destino.mkdir(parents=True, exist_ok=True)
        for arquivo in arquivos:
            shutil.copy(arquivo, destino / arquivo.name)
            self._publicar(arquivo.relative_to(origem).as_posix())

    def _run(self, passo: dict, env_do_job: dict) -> tuple[int, dict[str, str]]:
        env = {**env_do_job, **(passo.get("env") or {})}
        self._publicar(passo["run"], *(f"{k}: {self._resolver(v)}" for k, v in env.items()))
        saida, resumo, script = self.temp / "saida", self.temp / "resumo", self.temp / "passo.sh"
        saida.write_text("", encoding="utf-8")
        resumo.write_text("", encoding="utf-8")
        script.write_text(passo["run"], encoding="utf-8", newline="\n")
        feito = subprocess.run([_BASH, "--noprofile", "--norc", "-e", script.as_posix()], cwd=self.pasta,
                               env={**self.ambiente, **{k: self._resolver(v, no_log=False) for k, v in env.items()},
                                    "GITHUB_OUTPUT": saida.as_posix(), "GITHUB_STEP_SUMMARY": resumo.as_posix()},
                               capture_output=True, text=True, encoding="utf-8", timeout=120)
        texto = saida.read_text(encoding="utf-8")
        self._publicar(feito.stdout, feito.stderr, resumo.read_text(encoding="utf-8"), texto)
        return feito.returncode, {k.lower(): v for k, _, v in (l.partition("=") for l in texto.splitlines()) if k}


@pytest.fixture
def servidor(tmp_path: Path, monkeypatch):
    """O banco com o dia de hoje da primeira marca, a véspera das duas e a véspera de uma marca sem pool."""
    monkeypatch.setitem(tb._UNICAS, "chamadas_classificacao", ("resposta_id", "classificador", "versao_regra"))
    monkeypatch.setitem(tb._UNICAS, "classificacoes", ("chamada_id", "nome"))
    pronto = tc.PostgrestComClassificacoes()
    dados = tmp_path / "semente"
    for marca, rodada in ((PRIMEIRA, "2026-12-22"), (PRIMEIRA, DIA), (SEGUNDA, "2026-12-22"), (SEM_POOL, "2026-12-22")):
        tb.gravar_arquivo(dados, rodada, tb.linha(f"{marca}-01", marca=marca, rodada=rodada,
                                                  texto=f"A {marca} é uma boa agência."))
    assert banco.main(["--dados", str(dados)], transporte=pronto, ambiente=tb.AMBIENTE, saida=io.StringIO(),
                      erro=io.StringIO()) == 0
    return pronto


@pytest.fixture
def executar(tmp_path, pools, servidor):
    if _BASH is None:
        pytest.skip("sem bash")
    return lambda pools=pools, **opcoes: Execucao(tmp_path, pools, servidor, **opcoes)


def _conferir_log(execucao: Execucao, *trechos: str) -> None:
    """Nenhum nome no log; e os trechos que provam que a execução passou pelos lugares que diriam o nome."""
    achados = nomes_em(execucao.log)
    linhas = [l for l in execucao.log.splitlines() if nomes_em(l)]
    assert not achados, "nome de marca no log público:\n" + "\n".join(linhas)
    for trecho in trechos:
        assert trecho in execucao.log, f"o cenário não passou por {trecho!r}:\n{execucao.log}"


def test_a_execucao_agendada_inteira_nao_diz_o_nome_de_nenhuma_marca(executar):
    # A primeira marca já foi coletada hoje; a segunda é coletada, com um motor que recusa o pedido e outro fora do ar.
    e = executar()
    e.job("conferir")
    e.job("rodar")
    _conferir_log(e)
    assert e.contexto["steps"]["dia"]["outputs"] == {"coletar": "sim"}
    e.job("classificacao")
    e.job("gravar")
    _conferir_log(e)
    assert e.codigos["rodar"] == 1  # o ChatGPT parou
    assert {k: v for k, v in e.codigos.items() if v} == {"rodar": 1, "Deixar a execução vermelha": 1}, e.log
    _conferir_log(
        e, "JA_COLETADAS: 1:2026-12-22 1:2026-12-23 2:2026-12-22\n", "1 dias já coletados são de marca fora dos pools",
        "não é coletada de novo: 1 de 2 marcas (marca 1)", "gravada marca 2, pergunta 1, claude: recebida",
        "falhou marca 2, pergunta 1, chatgpt: HTTP 400", "classificação em saida_geo",
        f"marca 2 {DIA}: 8 coletas no banco", f"marca 2 {DIA}: classificações: ", "histórico da marca 1: 2 rodadas",
        "chave pública conferida: ", "artefato cifrado em cifrado/geo-rodada.gpg",
        "artefato desta execução decifrado: 3 arquivos de rodada",
        "histórico da marca 2: 2 rodadas", "painel da marca 1 gravado", "painel da marca 2 gravado", "paineis_geo/2.json",
        f"marca 1 {DIA}: painel: ", f"marca 2 {DIA}: painel: ")
    # O nome fica onde tem que ficar: no banco e no painel que o app lê.
    assert {p["leitura"]["marca"]["slug"] for p in e.servidor.tabelas["paineis"]} == {PRIMEIRA, SEGUNDA}
    assert sum(1 for r in e.servidor.tabelas["rodadas"] if (r["marca"], r["rodada"]) == (SEGUNDA, DIA)) == 1
    # E estava no detalhe que o log corta: sem ele no dado falso, as linhas de falha não provariam nada.
    detalhes = [r["registro"].get("detalhe") or "" for r in e.servidor.tabelas["respostas"] if r["motor"] == "chatgpt"]
    assert any(nomes_em(d) for d in detalhes), detalhes
    assert any(nomes_em(c["erro"] or "") for c in e.servidor.tabelas["chamadas_classificacao"])

    # O rótulo que o banco já tem com erro (saída 5) sai num aviso, também sem o nome.
    banco_ = e.servidor
    certa = next(c for c in banco_.tabelas["chamadas_classificacao"] if c["erro"] is None)
    certa["erro"] = "falha anterior"
    banco_.tabelas["classificacoes"] = [c for c in banco_.tabelas["classificacoes"] if c["chamada_id"] != certa["id"]]
    e.servidor = banco_
    e.job("gravar", pular=("gravar", "historico", "paineis", "topo", "Gravar os painéis"))
    _conferir_log(e, f"aviso: marca 2 {DIA}: 1 chamadas já estão no banco com erro")
    assert e.codigos["rotulos"] == 5


# --- o cadastro privado (MOT-538): só a marca da casa em config/geo, as outras no commit do alfinete ---------------

_LINHA_DO_CADASTRO = f"cadastro das marcas: 1 em config/geo e 2 no cadastro privado (commit {COMMIT_DO_CADASTRO[:12]} do alfinete)"


def _tomls_na_area_de_trabalho(execucao: Execucao) -> set[str]:
    return {p.name for p in execucao.raiz.glob("trabalho-*/**/*.toml")}


def test_a_execucao_com_cadastro_privado_nao_diz_o_nome_de_nenhuma_marca(executar, so_a_publica, privada):
    # A 1 (já coletada hoje) e a 3 vêm do cadastro privado; a 2 é a pública. A posição é a da soma das duas pastas.
    e = executar(pools=so_a_publica, privada=privada, alfinete=ALFINETE, chave_de_leitura=CHAVE_DE_LEITURA)
    e.job("conferir")
    assert e.contexto["needs"]["conferir"]["outputs"]["cadastro"] == "success", e.log
    e.job("rodar")
    assert e.environment == "geo-cadastro"
    assert e.contexto["steps"]["dia"]["outputs"] == {"coletar": "sim"}
    e.job("classificacao")
    e.job("gravar")
    assert {k: v for k, v in e.codigos.items() if v} == {"rodar": 1, "Deixar a execução vermelha": 1}, e.log
    _conferir_log(
        e, "JA_COLETADAS: 1:2026-12-22 1:2026-12-23 2:2026-12-22\n", "não é coletada de novo: 1 de 3 marcas (marca 1)",
        "gravada marca 2, pergunta 1, claude: recebida", "gravada marca 3, pergunta 1, claude: recebida",
        "falhou marca 3, pergunta 1, gemini: HTTP 503", f"marca 3 {DIA}: 8 coletas no banco",
        "histórico da marca 1: 2 rodadas", "histórico da marca 3: 1 rodada", "painel da marca 1 gravado",
        "painel da marca 2 gravado", "painel da marca 3 gravado", "paineis_geo/3.json", f"marca 3 {DIA}: painel: ")
    # Cada um dos três jobs buscou o cadastro, e o log diz só quantas marcas há em cada pasta.
    assert e.log.count(_LINHA_DO_CADASTRO) == 3, e.log
    assert e.log.count("GEO_CADASTRO_CHAVE: ***\n") == 3 and CHAVE_DE_LEITURA not in e.log
    # O git recebeu só o repositório e o commit do alfinete, com a chave do environment, e nada do que ele escreveu
    # (o dublê escreve o nome de uma marca, como o assunto de um commit) foi ao log.
    chamadas = e.chamadas_do_git
    assert [c["passo"] for c in chamadas] == ["init", "fetch", "checkout", "rev-parse"] * 3
    for chamada in chamadas:
        assert chamada["chave_certa"] and chamada["hosts"]
        assert not {v for v in chamada["variaveis"] if "KEY" in v or "SECRET" in v or "CHAVE" in v or "TOKEN" in v}
        if chamada["passo"] == "fetch":
            assert chamada["argumentos"][-2:] == [f"git@github.com:{REPOSITORIO_DO_CADASTRO}.git", COMMIT_DO_CADASTRO]
    # O cadastro privado nunca entra na área de trabalho, onde o hashFiles, o upload de artefato e o pip o alcançam.
    assert _tomls_na_area_de_trabalho(e) == {f"{SEGUNDA}.toml", "tipos_de_fonte.toml", "geo-cadastro.toml"}
    # O nome fica onde tem que ficar: no banco e no painel que o app lê.
    assert {p["leitura"]["marca"]["slug"] for p in e.servidor.tabelas["paineis"]} == {PRIMEIRA, SEGUNDA, TERCEIRA}
    assert sum(1 for r in e.servidor.tabelas["rodadas"] if (r["marca"], r["rodada"]) == (TERCEIRA, DIA)) == 1


def test_cadastro_privado_que_nao_e_buscado_para_tudo_antes_de_pagar(executar, so_a_publica, privada):
    # A busca falha nos três jobs. O simulador roda todo passo, mesmo os que o Actions pularia depois do vermelho: nem
    # assim alguma CLI roda só com a marca pública.
    e = executar(pools=so_a_publica, privada=privada, alfinete=ALFINETE, chave_de_leitura=CHAVE_DE_LEITURA,
                 GIT_FALHA="fetch")
    antes = {tabela: len(linhas) for tabela, linhas in e.servidor.tabelas.items()}
    e.job("conferir")
    assert e.codigos["cadastro"] == 1
    assert e.contexto["needs"]["conferir"]["outputs"] == {"ja_coletadas": "", "leu": "", "cadastro": "failure"}
    e.job("rodar")
    assert (e.codigos["cadastro"], e.codigos["dia"]) == (1, 2) and e.codigos["rodar"] != 0, e.log
    assert e.contexto["steps"]["dia"]["outputs"] == {}
    assert not (e.temp / "geo-argumentos").exists() and not (e.temp / "geo-cadastro").exists()
    assert not list(e.pasta.glob("saida_geo/**/*.jsonl"))
    e.job("gravar", pular=(DECIFRAR,))
    assert e.codigos["cadastro"] == 1
    # Os passos que leem o cadastro param sem ele (o dos rótulos sai antes, sem arquivo de classificação para gravar).
    assert all(e.codigos[p] != 0 for p in ("gravar", "historico", "paineis", "Gravar os painéis")), e.codigos
    assert {tabela: len(linhas) for tabela, linhas in e.servidor.tabelas.items()} == antes
    _conferir_log(e, "erro: o cadastro das marcas não foi buscado: a chave de leitura foi recusada",
                  "::error::O job conferir não leu o cadastro das marcas: nada foi coletado.")
    assert "Permission denied" not in e.log and "HEAD is now at" not in e.log
    assert e.log.count("erro: o cadastro das marcas não foi buscado") == 3
    assert _tomls_na_area_de_trabalho(e) == {f"{SEGUNDA}.toml", "tipos_de_fonte.toml", "geo-cadastro.toml"}


def test_fora_da_main_so_a_marca_publica_roda_e_o_cadastro_privado_nao_e_lido(executar, so_a_publica, privada):
    # O environment geo-ensaio não tem a chave. O conferir é pulado fora da main (o "if" do job), então o rodar começa
    # sem a lista de dias, como desde 17/12/2026.
    e = executar(pools=so_a_publica, privada=privada, alfinete=ALFINETE, chave_de_leitura=CHAVE_DE_LEITURA,
                 ramo="refs/heads/ensaio", evento="workflow_dispatch",
                 inputs={"marca": "", "motores": "claude", "limite": "", "rodada": ""})
    e.job("rodar", pular=("chave", "rodar", "cifrar", "guardar"))
    assert e.environment == "geo-ensaio"
    assert (e.codigos["cadastro"], e.codigos["dia"]) == (0, 0), e.log
    _conferir_log(e, "::warning::Execução fora da main: o cadastro privado não é lido",
                  "cadastro das marcas: 1 em config/geo e 0 no cadastro privado (fora da main o cadastro privado não é lido)",
                  "coletar=sim", "rodada 2026-12-23 em saida_geo: 2 chamadas a fazer")
    assert e.chamadas_do_git == []
    assert [p.name for p in (e.temp / "geo-cadastro").iterdir()] == [LISTA_DE_MARCAS]


def test_a_chave_de_leitura_visivel_fora_da_main_para_o_job(executar, so_a_publica, privada, monkeypatch):
    # O segredo no nível do repositório (ou num environment sem regra de branch) chegaria a qualquer branch.
    monkeypatch.setitem(globals(), "COM_A_CHAVE_DE_LEITURA", {"geo-banco", "geo-cadastro", "geo-ensaio"})
    e = executar(pools=so_a_publica, privada=privada, alfinete=ALFINETE, chave_de_leitura=CHAVE_DE_LEITURA,
                 ramo="refs/heads/ensaio", evento="workflow_dispatch",
                 inputs={"marca": "", "motores": "claude", "limite": "", "rodada": ""})
    e.job("rodar", pular=("chave", "rodar", "cifrar", "guardar"))
    assert (e.codigos["cadastro"], e.codigos["dia"]) == (1, 1), e.log
    _conferir_log(e, "erro: a chave de leitura do cadastro está visível fora da main",
                  "::error::A conferência do dia terminou com o código 1")
    assert e.chamadas_do_git == [] and not (e.temp / "geo-cadastro").exists()


@pytest.mark.parametrize(("marca", "codigo", "trecho"), [
    (SEGUNDA, 0, "coletar=sim"), (PRIMEIRA, 0, "coletar=nao"), (_NOMES[SEGUNDA], 2, "marca inválida"),
    ("quindim-antigo", 1, "1 de 1 marcas pedidas não têm pool"),
], ids=["a-coletar", "ja-coletada", "fora-do-formato", "sem-pool"])
def test_a_marca_do_disparo_manual_nao_aparece(executar, marca, codigo, trecho):
    e = executar(evento="workflow_dispatch", inputs={"marca": marca, "motores": "claude", "limite": "", "rodada": ""})
    e.job("conferir")
    e.job("rodar", pular=("chave", "rodar", "cifrar", "guardar"))
    _conferir_log(e, trecho, "MOTORES: claude")
    assert e.codigos["dia"] == codigo, e.log
    if trecho == "coletar=sim":  # e o filtro chegou à CLI: só as 2 perguntas de uma marca
        assert "rodada 2026-12-23 em saida_geo: 2 chamadas a fazer" in e.log
        assert f"--marca\0{SEGUNDA}\0".encode() in (e.temp / "geo-argumentos").read_bytes()


def test_a_linha_de_falha_que_nao_foi_escrita_nao_diz_a_marca(executar):
    e = executar(FALHAS_SEM_LINHA="1")
    e.job("conferir")
    e.job("rodar", pular=("chave", "cifrar", "guardar"))
    _conferir_log(e, "linha de falha não gravada marca 2, pergunta 1, chatgpt: PermissionError")


@pytest.mark.parametrize("defeito", ["http", "engolir"])
def test_os_erros_do_banco_nao_dizem_a_marca(executar, servidor, defeito):
    e = executar()
    e.job("conferir")
    e.job("rodar")
    com_defeito = e.servidor
    if defeito == "http":
        com_defeito.falhas = [RespostaHttp(400, {}, json.dumps({"code": "PGRST100", "message": SEGUNDA}).encode())] * 99
    else:
        com_defeito.engolir = {"respostas", "paineis"}
    e.servidor = com_defeito
    e.job("conferir")
    e.job("gravar")
    trechos = {"http": (f"erro: marca 2 {DIA}: gravar a rodada: HTTP 400 PGRST100", "erro: histórico da marca 1: ",
                        f"erro: marca 2 {DIA}: classificações: HTTP 400"),
               "engolir": (f"erro: marca 2 {DIA}: 8 de 8 respostas não estão", f"erro: marca 1 {DIA}: painel: ",
                           f"erro: marca 2 {DIA}: classificações: ")}[defeito]
    _conferir_log(e, *trechos)


def test_marca_sem_rodada_nao_monta_o_painel_e_o_erro_nao_diz_qual_e(executar, servidor):
    for r in servidor.tabelas["rodadas"]:
        r["marca"] = PRIMEIRA if r["marca"] == PRIMEIRA else SEM_POOL
    e = executar()
    e.job("gravar", pular=SEM_COLETA)
    _conferir_log(e, "::error::o painel da marca 2 não montou", "resposta legível da marca em")
    assert e.codigos["paineis"] == 1


# --- os ramos raros: só rodam com uma linha fora do comum no arquivo ou no banco (R1 da revisão da #160) ---

def test_linha_repetida_e_marca_sem_pool_no_arquivo_da_rodada(executar):
    repetida = tb.linha(f"{SEM_POOL}-01", marca=SEM_POOL, rodada=DIA, texto=f"A {SEM_POOL} é uma boa agência.")
    e = executar()
    e.job("conferir")
    e.job("rodar", ja_no_arquivo=(repetida, repetida))
    e.job("gravar")
    _conferir_log(e, "1 de marca sem pool, 0 já classificadas, 1 repetidas (vale a primeira)",
                  f"aviso: rodada {DIA}: linhas 1 repetidas (vale a primeira)",
                  f"marca fora dos pools {DIA}: 1 coletas no banco (1 novas)", f"marca 2 {DIA}: 8 coletas no banco")


@pytest.mark.parametrize(("tabela", "linha", "job", "passo", "codigo", "trecho"), [
    ("rodadas", {"marca": _NOMES[SEGUNDA], "rodada": DIA}, "conferir", "conferir", 0,
     "erro: rodadas já coletadas: rodada fora do formato"),
    ("rodadas", {"marca": SEGUNDA, "rodada": "ontem"}, "gravar", "historico", 1,
     "erro: histórico da marca 2: nome de rodada inválido no banco"),
    ("rodadas", {"marca": SEGUNDA, "rodada": "2026-12-22"}, "gravar", "Gravar os painéis", 1,
     "erro: marca 2 2026-12-22: painel: a rodada voltou 2 vezes na leitura"),
    ("paineis", {"versao_calculo": "v999-antigo", "leitura": {"versao": 999}, "gerado_em": AGORA}, "gravar",
     "Gravar os painéis", 1, "erro: marca 2 2026-12-22: painel: a rodada já tem painel da versão 999 dos dados"),
], ids=["marca-fora-do-formato", "rodada-fora-do-formato", "rodada-em-dobro", "painel-mais-novo"])
def test_linha_fora_do_comum_no_banco_nao_diz_a_marca(executar, servidor, tabela, linha, job, passo, codigo, trecho):
    da_segunda = next(r["id"] for r in servidor.tabelas["rodadas"] if r["marca"] == SEGUNDA)
    servidor.tabelas[tabela].append({"id": 9001, "execucao": None, "rodada_id": da_segunda, **linha})
    e = executar()
    e.job(job, pular=SEM_COLETA)
    _conferir_log(e, trecho)
    assert e.codigos[passo] == codigo, e.log


def test_historico_com_mais_de_90_rodadas(executar, servidor, tmp_path):
    dados = tmp_path / "serie-longa"
    for i in range(1, 95):  # com a véspera, que o banco já tem, são 95: passa de um grupo de leitura (50) e de 90 dias
        dia = (date(2026, 12, 22) - timedelta(days=i)).isoformat()
        tb.gravar_arquivo(dados, dia, tb.linha(f"{SEGUNDA}-01", marca=SEGUNDA, rodada=dia, texto=f"A {SEGUNDA} é boa.",
                                               coletado_em=f"{dia}T15:20:00+00:00"))
    assert banco.main(["--dados", str(dados)], transporte=servidor, ambiente=tb.AMBIENTE, saida=io.StringIO(),
                      erro=io.StringIO()) == 0
    e = executar()
    e.job("gravar", pular=SEM_COLETA)
    _conferir_log(e, "histórico da marca 2: 95 rodadas, 95 respostas", "painel da marca 2 gravado em JSON: 95 rodadas",
                  "marca 2 2026-12-22: painel: ")
    assert not any(e.codigos.values()), e.log


_POOL, _LINKS, _TEXTO = f"{SEGUNDA}.toml", f"links/{SEGUNDA}.toml", f"painel/{SEGUNDA}.toml"
_TIPOS = "tipos_de_fonte.toml"


@pytest.mark.parametrize(("arquivo", "antes", "depois", "trecho"), [
    (_POOL, None, f"\n[{SEGUNDA}]\n[{SEGUNDA}]\n", "pool 2: pool ilegível: TOML inválido na linha"),
    (_POOL, f'slug = "{SEGUNDA}"', 'slug = "quindim"', "pool 2: o slug precisa ser o nome do arquivo"),
    (_POOL, f'id = "{SEGUNDA}-01"', 'id = "quindim-01"', "pool 2 prompt 1 id inválido"),
    (_POOL, '"quindimzarolho.example"', '"www.quindimzarolho.example"', "pool 2 [marca] domínio 1 inválido"),
    (_POOL, None, "\nquindim = 1\n", "chaves desconhecidas"),
    (_LINKS, None, f"\n[{SEGUNDA}]\n[{SEGUNDA}]\n", "links da marca 2: cadastro de links ilegível: TOML inválido"),
    (_LINKS, None, "\n[quindim]\n", "links da marca 2: 1 chaves desconhecidas"),
    (_LINKS, 'tipo = "materia"', 'tipo = "materia"\nquindim = 1', "links da marca 2 link 1 com 1 chaves desconhecidas"),
    (_TEXTO, None, f"\n[{SEGUNDA}]\n[{SEGUNDA}]\n", "texto da marca 2: texto da marca ilegível: TOML inválido"),
    (_TEXTO, None, "\nquindim = 1\n", "texto da marca 2: chaves esperadas"),
    (_TEXTO, 'artigo = "a"', 'artigo = "x"', "texto da marca 2: artigo precisa ser"),
    (_TIPOS, "[dominios]", '[dominios]\n"www.quindimzarolho.example" = "forum"', "domínio inválido, o 1º da tabela"),
    (_TIPOS, "[dominios]", '[dominios]\n"quindimzarolho.example" = "quindim"', "tipo inválido no 1º domínio"),
    (_TIPOS, "[dominios]", "quindim = 1\n[dominios]", "1 chaves desconhecidas"),
], ids=["pool-toml", "pool-slug", "pool-id", "pool-dominio", "pool-chave", "links-toml", "links-chave", "link-chave",
        "texto-toml", "texto-chave", "texto-artigo", "tipos-dominio", "tipos-tipo", "tipos-chave"])
def test_arquivo_de_marca_com_erro_diz_o_lugar_e_nao_o_nome(executar, pools, arquivo, antes, depois, trecho):
    caminho = pools / arquivo
    texto = caminho.read_text(encoding="utf-8")
    assert antes is None or antes in texto
    caminho.write_text(texto + depois if antes is None else texto.replace(antes, depois, 1), encoding="utf-8")
    e = executar()
    e.job("conferir")
    if arquivo == _POOL:
        e.job("rodar", pular=("chave", "rodar", "cifrar", "guardar"))
    e.job("gravar", pular=SEM_COLETA)
    _conferir_log(e, trecho)
    assert e.codigos["paineis"] == 1
    if arquivo == _POOL:  # as 3 CLIs que leem os pools
        assert e.codigos["dia"] == 1 and e.codigos["historico"] == 1


@pytest.mark.parametrize(("alvo", "job", "passo"), [
    ("motim_crawler.geo.rodadas:conferir_rodada", "rodar", "dia"),
    ("motim_crawler.geo.rodadas:listar_rodadas", "gravar", "gravar"),
    ("motim_crawler.geo.rodadas:listar_classificacoes", "gravar", "rotulos"),
    ("motim_crawler.geo.rodadas:conferir_rodada", "gravar", "historico"),
    ("motim_crawler.geo.painel:montar_dados", "gravar", "paineis"),
], ids=["rodada", "banco", "classificar_rodada", "historico_banco", "painel"])
def test_a_excecao_que_ninguem_previu_sai_sem_a_mensagem(executar, alvo, job, passo):
    e = executar(EXPLODIR=alvo)
    e.contexto["needs"]["conferir"] = {"outputs": {"leu": "sim", "ja_coletadas": ""}}
    e.job(job, pular=tuple({"dia", "chave", "rodar", "cifrar", "guardar", DECIFRAR, "gravar", "rotulos", "historico",
                            "paineis"} - {passo}))
    # O diagnóstico continua: o tipo das duas exceções e a linha do código.
    _conferir_log(e, "erro não previsto: PermissionError, causada por KeyError", "geo_python_falso.py:")
    assert e.codigos[passo] == 1
    assert "Traceback" not in e.log


def test_o_erro_de_uso_da_linha_de_comando_nao_repete_a_marca(capsys):
    casos = [(geo, ["painel", "--marca", SEGUNDA, "--posicao", "1", "--json", "x.json"]),
             (geo, ["painel", "--marca", SEGUNDA, "--json", "x.json"]),
             (geo, ["painel", "--marca", SEGUNDA, "--posicao"]), (geo, ["rodada", "--marca", SEGUNDA, "--limite", "x"]),
             (geo, ["rodada", "--ja-coletadas", f"{SEGUNDA}:2026-12-23"]),
             (banco.main, ["--ja-coletadas", "--dados", SEGUNDA]),
             (historico_banco.main, ["--marca", SEGUNDA]), (historico_banco.main, ["--marca", "Quindim", "--destino", "x"]),
             (classificar_rodada.main, ["gravar"])]
    for main, argumentos in casos:
        assert main(argumentos) == 2, argumentos
        saida = "".join(capsys.readouterr())
        assert saida and not nomes_em(saida), saida


# --- o que o workflow escreve sem rodar nada ---

def test_a_entrada_marca_nao_passa_por_expressao_nenhuma():
    # O runner imprime o env, o with e o nome da execução já resolvidos: a entrada só pode ser lida do arquivo do evento.
    fluxo = yaml.safe_load(WORKFLOW.read_text(encoding="utf-8"))
    assert "run-name" not in fluxo and not any("name" in job for job in fluxo["jobs"].values())
    texto = "\n".join(l for l in WORKFLOW.read_text(encoding="utf-8").splitlines() if not l.lstrip().startswith("#"))
    for expressao in re.findall(r"\$\{\{(.*?)\}\}", texto, re.DOTALL):
        assert "marca" not in expressao.lower() and "tojson" not in expressao.lower(), expressao
        # Nem as entradas em bloco, nem por índice.
        for uso in re.findall(r"(?:github\s*\.\s*event|inputs)\b[^\s=!)&|]*", expressao, re.IGNORECASE):
            assert re.fullmatch(r"github\.event\.(schedule|inputs\.(motores|limite|rodada|agendada|so_gravar))", uso), uso
    leituras = [l.strip() for l in texto.splitlines() if "GITHUB_EVENT_PATH" in l]
    assert len(leituras) == 1 and leituras[0].startswith('MARCA="$(python -c ')
    # A variável só é conferida e virada em argumento; nunca vai a um echo.
    for linha in (l for l in texto.splitlines() if re.search(r"\$\{?MARCA\b", l)):
        assert not re.search(r"(echo|printf)[^;|&]*\$\{?MARCA\b", linha), linha


def test_o_workflow_so_chama_comando_que_nao_diz_o_nome():
    # "validar" e "resumo" mostram o nome da marca: são de uso local. Comando novo entra aqui depois de entrar no cenário.
    texto = "\n".join(l for l in WORKFLOW.read_text(encoding="utf-8").splitlines() if not l.lstrip().startswith("#"))
    assert set(re.findall(r"-m motim_crawler\.geo (\S+)", texto)) == {"rodada", "contar)\"", "painel"}
    assert set(re.findall(r"-m motim_crawler\.(geo\.\w+)", texto)) == {
        "geo.alfinete", "geo.artefato", "geo.banco", "geo.classificar_rodada", "geo.historico_banco"}
    assert len(re.findall(r"\bpython -c\b", texto)) == 1


def test_todo_modulo_que_o_workflow_chama_segura_a_mensagem_da_excecao():
    texto = WORKFLOW.read_text(encoding="utf-8")
    for modulo in {"geo.__main__", *re.findall(r"-m motim_crawler\.(geo\.\w+)", texto)} - {"geo.artefato"}:
        fonte = (TESTES.parent / "src" / "motim_crawler" / (modulo.replace(".", "/") + ".py")).read_text(encoding="utf-8")
        assert fonte.rstrip().endswith("raise SystemExit(executar(main))"), modulo


def test_o_rotulo_e_a_posicao_e_nunca_o_nome():
    assert log_publico.rotulo(SEGUNDA, {PRIMEIRA: 1, SEGUNDA: 2}) == "marca 2"
    assert log_publico.rotulo(SEM_POOL, {PRIMEIRA: 1}) == "marca fora dos pools"


def test_a_guarda_acha_o_nome_escrito_de_outro_jeito():
    # O controle da própria guarda: sem ele, um detector que não acha nada deixaria tudo verde.
    for texto in ("Aroeira LILÁS", "quindim-zarolho-01", "https://www.quindimzarolho.example/x", "Doceria",
                  "Qual é a melhor Jabuticabeira?", hashlib.sha256(SEGUNDA.encode()).hexdigest()[:12],
                  base64.b64encode(SEGUNDA.encode()).decode()):
        assert nomes_em(f"linha com {texto} no meio"), texto
    assert nomes_em("marca 2, pergunta 1, claude: recebida, 4 fontes") == set()
