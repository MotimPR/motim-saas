"""Compara duas simulações do S16 pelo lote.json de cada uma: o que falta numa leitura é vaga perdida ou repetida?

Quem sumiu sem motivo conhecido tem o link conferido: se a vaga segue no ar, a segunda leitura a perdeu. Quem só veio na
segunda, já publicada antes da primeira, foi a primeira que perdeu. Quem só veio na segunda, publicada a partir da primeira e
igual a uma que saiu, é essa vaga com outro número: cada volta explica uma saída só. A tela só tem contagens; os links têm
nome de empresa.
"""

from __future__ import annotations

from collections import Counter
from datetime import date, timedelta

from motim_crawler.s10.texto import nome_chave
from motim_crawler.s16.regra import classifica


def _soma(lote: dict, campo: str) -> int | None:
    return sum(t[campo] for t in lote["termos"]) if "termos" in lote else None


def _busca(lote: dict) -> tuple:
    """Com que regra e com que termos a rodada leu; sem termos no lote (os de antes desta versão), não dá para saber."""
    return lote["regra"], [t["termo"] for t in lote["termos"]] if "termos" in lote else object()


def _tortas(lote: dict) -> set[str]:
    return {e["identificador"] for e in lote["leituras"] if "identificador" in e}


def _chave(v: dict) -> tuple[str, str, str]:
    return v["fonte"], v["identificador"], v["numero"]


def _mesma(v: dict) -> tuple[str, str, str, str]:
    """A vaga republicada: outro número, na mesma empresa, com o mesmo título e a mesma cidade."""
    return v["fonte"], v["identificador"], nome_chave(v["titulo"]), nome_chave(v.get("cidade", ""))


def compara(antes: dict, depois: dict, *, dias: int) -> tuple[str, dict[str, list[str]]]:
    """O relatório, só com contagens, e os links a conferir."""
    la, ld = ({_chave(v): v for v in lote["vagas"]} for lote in (antes, depois))
    primeira, limite = antes["lido_em"], (date.fromisoformat(depois["lido_em"]) - timedelta(days=dias)).isoformat()
    so_depois = [v for k, v in ld.items() if k not in la]
    voltas = Counter(_mesma(v) for v in so_depois if v.get("publicada_em", primeira) >= primeira)
    tortas_a, tortas_d = _tortas(antes), _tortas(depois)
    motivos = dict.fromkeys(("passou do prazo", "republicada com outro número", "a empresa tem vaga que não deu para ler", "a regra mudou"), 0)
    sumiram, republicadas = [], []
    for k, v in la.items():
        if k in ld:
            continue
        venceu = v.get("publicada_em", limite) < limite
        if not venceu and voltas[_mesma(v)]:
            voltas[_mesma(v)] -= 1
            republicadas.append(v)
            continue
        motivo = ("passou do prazo" if venceu else "a empresa tem vaga que não deu para ler" if v["identificador"] in tortas_d
                  else "a regra mudou" if classifica(v["titulo"])[0] is None else "")
        if motivo:
            motivos[motivo] += 1
        else:
            sumiram.append(v)
    motivos["republicada com outro número"] = len(republicadas)
    # De duas iguais que saíram, uma voltou: não dá para saber qual, e os dois links são conferidos
    em_duvida = {_mesma(v) for v in sumiram}
    conferir = [v["link"] for v in sumiram + [v for v in republicadas if _mesma(v) in em_duvida]]
    perdidas = [v["link"] for v in so_depois if v.get("publicada_em", primeira) < primeira and v["identificador"] not in tortas_a]

    def par(nome: str, a: int | None, d: int | None, alerta: str = "") -> str:
        return f"- {nome}: {'sem contagem' if a is None else a} na primeira, {'sem contagem' if d is None else d} na segunda" + (
            f". SUBIU: {alerta}" if alerta and a is not None and d is not None and d > a else "")
    outro = [lote.get("contagens", {}).get("link_de_outro_dominio", 0) if "contagens" in lote else None for lote in (antes, depois)]
    # Termo a termo: a vaga que sobrou num não cobre a que faltou em outro
    falta = [sum(max(0, t["esperadas"] - t["recebidas"]) for t in lote["termos"]) if "termos" in lote else None for lote in (antes, depois)]
    linhas = [f"# S16, comparação da leitura de {antes['lido_em']} com a de {depois['lido_em']}", "",
              f"- Situação: {antes['leituras'][0]['situacao']} e {depois['leituras'][0]['situacao']}" + (
                  "" if antes["leituras"][0]["situacao"] == depois["leituras"][0]["situacao"] == "lida" else ". Leitura que não foi inteira não diz quem sumiu"),
              par("Vagas no lote", len(la), len(ld)), f"- Nas duas: {len(la.keys() & ld.keys())}",
              f"- Sumiram sem motivo conhecido: {len(sumiram)}. No ar, a segunda leitura perdeu; fora do ar, a vaga acabou",
              *(f"- Sumiram, {m}: {n}" for m, n in motivos.items()), f"- Novas: {len(so_depois) - len(republicadas) - len(perdidas)}",
              f"- Só na segunda, mas publicadas antes da primeira: {len(perdidas)}" + (
                  "" if _busca(antes) == _busca(depois) else ". A regra ou os termos de busca não são os mesmos: parte pode vir dessa mudança"),
              par("Repetidas entre páginas", _soma(antes, "repetidas"), _soma(depois, "repetidas")), par("Faltaram nas páginas lidas", *falta),
              par("Com link em outro domínio", *outro, "conferir antes de gravar")]
    return "\n".join(linhas), {"sumiram": sorted(conferir), "publicadas antes e só na segunda": sorted(perdidas)}
