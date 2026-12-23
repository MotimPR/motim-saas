"""O ``python`` dos passos do geo-monitor em ``test_geo_log_sem_marca.py``: os módulos de verdade, sem rede.

Chamado por um ``python`` falso no PATH, com os mesmos argumentos do workflow (``-m modulo ...`` ou ``-c codigo``). Roda
o módulo como ``__main__``, então a saída, o código e a exceção que escapa são os que o Actions veria. Só troca o que sai
da máquina (as IAs e o banco, que são dublês), o relógio e a pasta dos pools. O banco falso fica num arquivo, para os
passos de uma execução verem o que o anterior gravou.

Variáveis: ``POOLS`` (a pasta dos pools), ``BANCO_FALSO`` (o arquivo do banco), ``AGORA`` (a hora) e, para as falhas,
``EXPLODIR`` (``modulo:função`` que levanta uma exceção com o nome da marca), ``NOME_NA_EXCECAO`` e ``FALHAS_SEM_LINHA``
(o arquivo de falhas não pode ser escrito).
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
    """O banco e as IAs falsos. O Claude e o Perplexity respondem; o ChatGPT recusa a chave e o Gemini fica fora do ar,
    os dois com o nome da marca na mensagem de erro. No classificador, o GPT devolve saída inválida."""
    import geo_falso as falso
    from test_geo_classificar_rodada import TRECHO, IasFalsas

    nome = os.environ["NOME_NA_EXCECAO"]
    texto = f"{TRECHO}. A {nome.replace('-', ' ').title()} também atende o setor."
    juizes = IasFalsas(openai="invalida")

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
        return falso.erro(401 if motor == "chatgpt" else 503, "sintetico", f"recusado para {nome}")
    return transporte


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
    if alvo == "motim_crawler.geo.artefato":
        return  # a cifra (gpg) tem os testes dela, e o que ela imprime é nome de rodada, nunca de marca
    from motim_crawler import http, relogio
    from motim_crawler.geo import config

    agora = datetime.fromisoformat(os.environ["AGORA"])
    arquivo = Path(os.environ["BANCO_FALSO"])
    http.transporte_urllib = lambda req: atender(req)
    relogio.relogio_sistema = lambda: agora
    config.PASTA_POOLS_PADRAO = Path(os.environ["POOLS"])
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
    warnings.simplefilter("ignore", RuntimeWarning)  # o runpy avisa que o módulo já foi importado pelos dublês
    sys.argv = [alvo, *argumentos]
    try:
        runpy.run_module(alvo, run_name="__main__", alter_sys=True)
    finally:
        servidor.requisicoes.clear()
        arquivo.write_bytes(pickle.dumps(servidor))


if __name__ == "__main__":
    main()
