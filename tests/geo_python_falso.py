"""O ``python`` dos passos do geo-monitor em ``test_geo_log_sem_marca.py``: os módulos de verdade, sem rede.

Chamado por um ``python`` falso no PATH, com os mesmos argumentos do workflow (``-m modulo ...`` ou ``-c codigo``). Roda
o módulo como ``__main__``, então a saída, o código e a exceção que escapa são os que o Actions veria. Só troca o que sai
da máquina (as IAs e o banco, que são dublês), o ``gpg`` do artefato, o relógio e a pasta dos pools. O banco falso fica
num arquivo, para os passos de uma execução verem o que o anterior gravou.

Variáveis: ``POOLS`` (a pasta dos pools), ``BANCO_FALSO`` (o arquivo do banco), ``AGORA`` (a hora) e, para as falhas,
``EXPLODIR`` (``modulo:função`` que levanta uma exceção com o nome da marca), ``NOME_NA_EXCECAO`` e ``FALHAS_SEM_LINHA``
(o arquivo de falhas não pode ser escrito).

O passo "cadastro" (``geo.alfinete``) lê o alfinete ao lado da pasta dos pools, como no repositório, e o ``git`` dele é
um dublê: ``CADASTRO_PRIVADO`` (a pasta que o commit do alfinete entrega), ``GIT_CHAMADAS`` (o arquivo onde cada chamada
fica anotada) e ``GIT_FALHA`` (o passo do git que falha). O dublê escreve o nome da marca na saída, como o git de verdade
faria com o assunto de um commit: o módulo não pode repassar nada disso.
"""

from __future__ import annotations

import importlib
import json
import os
import pickle
import runpy
import sys
import warnings
from datetime import datetime
from pathlib import Path

TESTES = Path(__file__).resolve().parent
sys.path[:0] = [str(TESTES.parent / "src"), str(TESTES)]
URL_DO_WORKFLOW = "https://ouljcwujlcbjfbcguesa.supabase.co"


def _pedido_do_classificador(corpo: dict) -> bool:
    try:
        texto = corpo["messages"][0]["content"] if "messages" in corpo else corpo["input"]
        return isinstance(texto, str) and "marcas" in json.loads(texto)
    except (KeyError, TypeError, ValueError):
        return False


def _transporte(servidor):
    """O banco e as IAs falsos. O Claude e o Perplexity respondem; o ChatGPT recusa o pedido e o Gemini fica fora do ar,
    os dois com o nome da marca na mensagem de erro. No classificador, o GPT devolve um nome fora da lista.

    O 400 é de propósito: o motivo da falha guarda a mensagem da API em 400, 403, 404 e 429, e não em 401 nem em 503.
    """
    import geo_falso as falso
    from test_geo_classificar_rodada import TRECHO, IasFalsas

    nome = os.environ["NOME_NA_EXCECAO"]
    texto = f"{TRECHO}. A {nome.replace('-', ' ').title()} também atende o setor."
    juizes = IasFalsas(openai="fora")

    def transporte(req):
        host = req.url.split("/")[2]
        if host.endswith(".supabase.co"):
            return servidor(req)
        if _pedido_do_classificador(json.loads(req.corpo)):
            return juizes(req)
        motor = falso._HOSTS[host]
        if motor == "claude":
            return falso.claude(texto)
        if motor == "perplexity":
            return falso.perplexity(texto)
        return falso.erro(400 if motor == "chatgpt" else 503, "sintetico", f"recusado para {nome}")
    return transporte


_CIFRADO = b"cifra de mentira: "


def _trocar_o_gpg() -> None:
    """O ``gpg`` falso: aceita qualquer chave como a fixada em ``config/geo-artefato.toml`` e "cifra" com um prefixo.

    O resto do ``artefato`` é o de verdade: a conferência da chave, o tar, o ``execucao.json`` e tudo o que ele imprime.
    A cifra tem os testes dela, com o gpg real (``test_geo_artefato.py``).
    """
    import shutil
    import subprocess

    from motim_crawler.geo import artefato

    impressao = artefato.impressao_fixada(artefato.ARQUIVO_IMPRESSAO)
    achar, rodar = shutil.which, subprocess.run

    def gpg(comando, **opcoes):
        if comando[0] != "gpg":
            return rodar(comando, **opcoes)
        codigo, saida, status = 0, b"", ()
        if "--import" in comando:
            status = ("IMPORT_OK 1",)
        elif "--list-keys" in comando:
            saida = f"pub:u:4096:1:ID:0:0::u:::scESC:\nfpr:::::::::{impressao}:\n".encode()
        elif "--encrypt" in comando:
            Path(comando[comando.index("--output") + 1]).write_bytes(_CIFRADO + opcoes["input"])
        else:
            assert "--decrypt" in comando, comando
            arquivo = Path(comando[-1])
            lido = arquivo.read_bytes() if arquivo.is_file() else b""
            if lido.startswith(_CIFRADO):
                saida, status = lido[len(_CIFRADO):], ("BEGIN_DECRYPTION", "DECRYPTION_OKAY", "GOODMDC")
            else:
                codigo = 2
        return subprocess.CompletedProcess(comando, codigo, saida, "".join(f"[GNUPG:] {s}\n" for s in status).encode())

    falsos = {"gpg": "gpg", "gpgconf": None}  # sem gpgconf, não há agente para desligar
    shutil.which = lambda nome, *a, **k: falsos[nome] if nome in falsos else achar(nome, *a, **k)
    subprocess.run = gpg


def _trocar_o_git() -> None:
    """O ``git`` falso do passo "cadastro": entrega a pasta de ``CADASTRO_PRIVADO`` no lugar do commit do alfinete."""
    import shutil
    import subprocess
    import tomllib

    from motim_crawler.geo import config

    rodar, nome = subprocess.run, os.environ["NOME_NA_EXCECAO"]

    def git(comando, **opcoes):
        if comando[0] != "git":
            return rodar(comando, **opcoes)
        ambiente = opcoes["env"]
        ssh = ambiente["GIT_SSH_COMMAND"]
        chave = Path(ssh.split('-i "')[1].split('"')[0]).read_text(encoding="utf-8")
        passo = next(p for p in ("init", "fetch", "checkout", "rev-parse") if p in comando)
        with open(os.environ["GIT_CHAMADAS"], "a", encoding="utf-8") as anotado:
            anotado.write(json.dumps({"passo": passo, "argumentos": comando[1:], "variaveis": sorted(ambiente),
                                      "chave_certa": chave.strip() == os.environ.get("GEO_CADASTRO_CHAVE", "").strip(),
                                      "hosts": "UserKnownHostsFile=" in ssh and "StrictHostKeyChecking=yes" in ssh})
                          + "\n")
        codigo, saida = 0, ""
        erro = f"HEAD is now at 0123abc entra a {nome}\nerror: {nome}.toml\n"
        if os.environ.get("GIT_FALHA") == passo:
            codigo, erro = 128, erro + "git@github.com: Permission denied (publickey).\n"
        elif passo == "init":
            (Path(comando[-1]) / ".git").mkdir(parents=True)
        elif passo == "checkout":
            shutil.copytree(os.environ["CADASTRO_PRIVADO"], comando[2], dirs_exist_ok=True)
        elif passo == "rev-parse":
            saida = tomllib.loads(config.CAMINHO_ALFINETE.read_text(encoding="utf-8"))["commit"] + "\n"
        return subprocess.CompletedProcess(comando, codigo, saida.encode(), erro.encode())

    subprocess.run = git


def _trocar(alvo: str, funcao) -> None:
    modulo, atributo = alvo.split(":")
    setattr(importlib.import_module(modulo), atributo, funcao)


def main() -> None:
    sys.stdout.reconfigure(encoding="utf-8", newline="\n")  # no Windows, o "\r" ficaria dentro do $(...)
    sys.stderr.reconfigure(encoding="utf-8", newline="\n")
    tipo, alvo, *argumentos = sys.argv[1:]
    if tipo == "-c":
        sys.argv = ["-c", *argumentos]
        exec(compile(alvo, "<string>", "exec"), {"__name__": "__main__"})
        return
    assert tipo == "-m", sys.argv
    warnings.simplefilter("ignore", RuntimeWarning)  # o runpy avisa que o módulo já foi importado pelos dublês
    if alvo == "motim_crawler.geo.artefato":
        _trocar_o_gpg()
        sys.argv = [alvo, *argumentos]
        runpy.run_module(alvo, run_name="__main__", alter_sys=True)
        return
    from motim_crawler import http, relogio
    from motim_crawler.geo import config

    config.PASTA_POOLS_PADRAO = Path(os.environ["POOLS"])
    config.CAMINHO_ALFINETE = config.PASTA_POOLS_PADRAO.parent / "geo-cadastro.toml"
    if alvo == "motim_crawler.geo.alfinete":
        _trocar_o_git()
        sys.argv = [alvo, *argumentos]
        runpy.run_module(alvo, run_name="__main__", alter_sys=True)
        return
    agora = datetime.fromisoformat(os.environ["AGORA"])
    arquivo = Path(os.environ["BANCO_FALSO"])
    http.transporte_urllib = lambda req: atender(req)
    relogio.relogio_sistema = lambda: agora
    import time

    time.sleep = lambda _: None
    import test_geo_banco as tb

    tb.URL = URL_DO_WORKFLOW
    tb._UNICAS |= {"chamadas_classificacao": ("resposta_id", "classificador", "versao_regra"),
                   "classificacoes": ("chamada_id", "nome")}
    tb._CONFLITO |= {t: ",".join(c) for t, c in tb._UNICAS.items()}
    servidor = pickle.loads(arquivo.read_bytes())
    atender = _transporte(servidor)
    nome = os.environ["NOME_NA_EXCECAO"]
    if os.environ.get("EXPLODIR"):
        def explode(*_, **__):
            try:
                raise KeyError(nome)
            except KeyError as exc:
                raise PermissionError(13, "negado", f"config/geo/{nome}.toml") from exc
        _trocar(os.environ["EXPLODIR"], explode)
    if os.environ.get("FALHAS_SEM_LINHA"):
        from motim_crawler.geo.rodadas import Gravador
        gravar = Gravador.gravar

        def gravar_so_resposta(self, linha):
            if linha.get("texto") is None:
                raise PermissionError(13, "negado", f"{nome}.jsonl")
            return gravar(self, linha)
        Gravador.gravar = gravar_so_resposta
    sys.argv = [alvo, *argumentos]
    try:
        runpy.run_module(alvo, run_name="__main__", alter_sys=True)
    finally:
        servidor.requisicoes.clear()
        arquivo.write_bytes(pickle.dumps(servidor))


if __name__ == "__main__":
    main()
