#!/usr/bin/env python3
"""Checagem visual de um deck de cases da MOTIM no Google Slides.

Entrada: o JSON que o conector do Google Slides devolve em read_presentation
com a máscara de campos abaixo (o resultado costuma passar do limite e ir para
um arquivo; passe o caminho desse arquivo).

    fields = [
      "pageSize",
      "slides(objectId,slideProperties(notesPage(pageElements(objectId,shape(text)))),"
      "pageElements(objectId,size,transform,elementGroup,"
      "shape(shapeType,shapeProperties(shapeBackgroundFill,outline),text)))"
    ]

Uso:
    python3 -I checar_visual.py deck.json [--proibidos "CarBigData,Outra Empresa"]

O que confere (regras do Playbook MOTIM de deck de cases, seção 7):
  1. fonte que não é Lato;
  2. texto abaixo de 9 pt;
  3. cor de texto, fundo ou contorno fora dos tokens do design system
     (cor de tema, como DARK1 ou HYPERLINK, também é acusada);
  4. nota do apresentador com texto;
  5. nome proibido (outra empresa) em qualquer texto, notas incluídas;
  6. texto que não cabe na caixa (medido com a fonte Lato instalada);
  7. rótulo em caixa alta que quebra em duas linhas.

Precisa das fontes Lato (Light, Regular, Bold, Black) em ~/.fonts. Sem elas, os
itens 6 e 7 são pulados e o relatório diz isso.
"""
import json
import os
import sys

TOKENS = {
    "#ffffff": "branco",
    "#e7e7e7": "fundo-cinza",
    "#0f0f0f": "tinta",
    "#8a0bfc": "roxo-motim",
    "#ff00fb": "rosa-canto",
    "#00ffa7": "detalhe-verde",
    "#999999": "cinza-texto",
    "#b7b7b7": "cinza-claro",
    "#6b6b6b": "cinza-legenda",
    "#2a2a2a": "grafite",
    "#f3e8ff": "lilas-faixa",
}
# Cores conhecidas fora dos tokens, com a troca indicada.
CONHECIDAS = {"#ececec": "cinza fora dos tokens; usar fundo-cinza #e7e7e7"}

EMU_POR_POL = 914400
FONTES = {
    300: "Lato-Light.ttf",
    400: "Lato-Regular.ttf",
    700: "Lato-Bold.ttf",
    900: "Lato-Black.ttf",
}


def hexcor(cor):
    if not cor:
        return None
    oc = cor.get("opaqueColor", cor)
    if "rgbColor" in oc:
        r = oc["rgbColor"]
        return "#%02x%02x%02x" % tuple(
            int(round(r.get(k, 0) * 255)) for k in ("red", "green", "blue")
        )
    if "themeColor" in oc:
        return "tema:" + oc["themeColor"]
    return None


def percorre(elementos):
    for pe in elementos or []:
        yield pe
        for filho in (pe.get("elementGroup") or {}).get("children", []) or []:
            yield from percorre([filho])


def carrega_fontes():
    pasta = os.path.expanduser("~/.fonts")
    try:
        from PIL import ImageFont
    except ImportError:
        return None
    fontes = {}
    for peso, nome in FONTES.items():
        caminho = os.path.join(pasta, nome)
        if not os.path.exists(caminho):
            return None
        fontes[peso] = (ImageFont, caminho)
    return fontes


def largura_pt(fontes, peso, tamanho, texto):
    ImageFont, caminho = fontes.get(peso) or fontes[400]
    f = ImageFont.truetype(caminho, int(tamanho * 20))
    return f.getlength(texto) / 20.0


def quebra(fontes, peso, tamanho, texto, largura_disp_pt):
    linhas, atual = 1, ""
    for palavra in texto.split():
        teste = (atual + " " + palavra).strip()
        if largura_pt(fontes, peso, tamanho, teste) <= largura_disp_pt:
            atual = teste
        else:
            if atual:
                linhas += 1
            atual = palavra
    return linhas


def paragrafos(text):
    """Junta os runs em parágrafos com o estilo dominante (o de mais caracteres)."""
    pars, atual = [], {"texto": "", "estilos": {}}
    for te in text.get("textElements", []):
        run = te.get("textRun")
        if not run:
            continue
        partes = run["content"].split("\n")
        st = run.get("style", {})
        peso = (st.get("weightedFontFamily") or {}).get("weight", 400)
        tam = (st.get("fontSize") or {}).get("magnitude", 14)
        for i, parte in enumerate(partes):
            if parte:
                atual["texto"] += parte
                chave = (peso, tam)
                atual["estilos"][chave] = atual["estilos"].get(chave, 0) + len(parte)
            if i < len(partes) - 1:
                pars.append(atual)
                atual = {"texto": "", "estilos": {}}
    if atual["texto"]:
        pars.append(atual)
    return [p for p in pars if p["texto"].strip()]


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        sys.exit(1)
    dados = json.load(open(sys.argv[1], encoding="utf-8"))
    dados = dados.get("content", dados)
    proibidos = []
    if "--proibidos" in sys.argv:
        proibidos = [
            p.strip().lower()
            for p in sys.argv[sys.argv.index("--proibidos") + 1].split(",")
            if p.strip()
        ]
    fontes = carrega_fontes()
    achados = []

    def acusa(slide, obj, regra, detalhe):
        achados.append((slide, obj, regra, detalhe))

    for n, slide in enumerate(dados.get("slides", []), 1):
        # 4 e 5: notas
        notas = (slide.get("slideProperties") or {}).get("notesPage") or {}
        for pe in notas.get("pageElements", []):
            texto = "".join(
                te.get("textRun", {}).get("content", "")
                for te in (pe.get("shape") or {}).get("text", {}).get("textElements", [])
            ).strip()
            if texto:
                acusa(n, pe.get("objectId"), "nota com texto", texto[:80])
                for p in proibidos:
                    if p in texto.lower():
                        acusa(n, pe.get("objectId"), "nome proibido na nota", p)

        for pe in percorre(slide.get("pageElements")):
            shape = pe.get("shape")
            if not shape:
                continue
            obj = pe["objectId"]
            sp = shape.get("shapeProperties", {})
            fundo = hexcor((sp.get("shapeBackgroundFill") or {}).get("solidFill", {}).get("color"))
            estado_fundo = (sp.get("shapeBackgroundFill") or {}).get("propertyState", "RENDERED")
            if fundo and estado_fundo == "RENDERED" and fundo not in TOKENS:
                acusa(n, obj, "fundo fora dos tokens", CONHECIDAS.get(fundo, fundo))
            contorno = sp.get("outline") or {}
            cor_cont = hexcor((contorno.get("outlineFill") or {}).get("solidFill", {}).get("color"))
            if cor_cont and contorno.get("propertyState", "RENDERED") == "RENDERED" and cor_cont not in TOKENS:
                acusa(n, obj, "contorno fora dos tokens", CONHECIDAS.get(cor_cont, cor_cont))

            text = shape.get("text") or {}
            texto_todo = ""
            for te in text.get("textElements", []):
                run = te.get("textRun")
                if not run or not run["content"].strip():
                    continue
                texto_todo += run["content"]
                st = run.get("style", {})
                fam = (st.get("weightedFontFamily") or {}).get("fontFamily") or st.get("fontFamily")
                tam = (st.get("fontSize") or {}).get("magnitude")
                cor = hexcor(st.get("foregroundColor"))
                trecho = run["content"].strip()[:40]
                if fam and fam != "Lato":
                    acusa(n, obj, "fonte que não é Lato", f"{fam}: {trecho}")
                if tam and tam < 9:
                    acusa(n, obj, "texto abaixo de 9 pt", f"{tam} pt: {trecho}")
                if cor and cor not in TOKENS:
                    acusa(n, obj, "cor de texto fora dos tokens", f"{cor}: {trecho}")
            for p in proibidos:
                if p in texto_todo.lower():
                    acusa(n, obj, "nome proibido", p)

            # 6 e 7: medida
            if fontes and texto_todo.strip():
                tf = pe.get("transform", {})
                tam_caixa = pe.get("size", {})
                larg = tam_caixa.get("width", {}).get("magnitude", 0) * tf.get("scaleX", 1)
                alt = tam_caixa.get("height", {}).get("magnitude", 0) * tf.get("scaleY", 1)
                larg_pt = larg / EMU_POR_POL * 72 - 14.4  # margens internas de 0,1 pol
                alt_pt = alt / EMU_POR_POL * 72  # altura bruta da caixa
                if larg_pt <= 0:
                    continue
                total = 0.0
                pars = paragrafos(text)
                for par in pars:
                    (peso, tam), _ = max(par["estilos"].items(), key=lambda kv: kv[1])
                    linhas = quebra(fontes, peso, tam, par["texto"], larg_pt)
                    total += linhas * tam * 1.15
                    t = par["texto"].strip()
                    if linhas > 1 and t.isupper() and len(t) <= 60:
                        acusa(n, obj, "rótulo quebrado em duas linhas", t)
                    elif linhas > 1 and len(pars) == 1 and alt_pt < 2 * tam * 1.15:
                        # caixa de uma linha só (título, número, nome, logo-texto)
                        acusa(n, obj, "caixa de uma linha que quebrou", t[:60])
                # O Slides não corta o texto que passa da altura: ele invade o que
                # estiver embaixo. Só acusa o excesso grosseiro; o render decide.
                if total > alt_pt * 1.6 and total - alt_pt > 12:
                    acusa(
                        n,
                        obj,
                        "texto passa muito da caixa",
                        f"cerca de {total:.0f} pt de texto numa caixa de {alt_pt:.0f} pt; confira no render",
                    )

    if not fontes:
        print("Aviso: fontes Lato não encontradas em ~/.fonts; medida de encaixe pulada.")
    if not achados:
        print("Nenhum problema encontrado.")
        return
    print(f"{len(achados)} achado(s):")
    for slide, obj, regra, detalhe in achados:
        print(f"  slide {slide:>2}  {obj:<14} {regra}: {detalhe}")


if __name__ == "__main__":
    main()
