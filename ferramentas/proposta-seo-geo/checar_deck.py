"""Checagem medida com a Lato: palavra quebrada, texto que estoura a caixa, tabela que passa do limite."""
import sys, math
from pptx import Presentation
from pptx.util import Emu
from PIL import ImageFont
F = {}
def font(sz, b, light):
    k = (round(sz * 4), b, light)
    if k not in F:
        f = 'Lato-Light.ttf' if light else ('Lato-Bold.ttf' if b else 'Lato-Regular.ttf')
        F[k] = ImageFont.truetype('/usr/share/fonts/truetype/lato/' + f, int(round(sz * 20)))
    return F[k]
def tw(s, sz, b, light): return font(sz, b, light).getlength(s) / 20 / 72
IN = lambda e: Emu(e).inches

def para_lines(p, w, default_sz=18):
    words = []
    for r in p.runs:
        sz = r.font.size.pt if r.font.size else default_sz
        light = (r.font.name or '').endswith('Light')
        for wd in r.text.split(): words.append((wd, sz, bool(r.font.bold), light))
    if not words: return 1, 0, [], default_sz
    lines, cur, broken = 1, 0.0, []
    for wd, sz, b, light in words:
        ww = tw(wd, sz, b, light); sp = tw(' ', sz, b, light)
        if ww > w: broken.append(wd)
        if cur == 0: cur = ww
        elif cur + sp + ww <= w: cur += sp + ww
        else: lines += 1; cur = ww
    msz = max(x[1] for x in words)
    return lines, msz, broken, msz

def frame_need(tf, w):
    h = 0; broken = []
    ps = tf.paragraphs
    for k, p in enumerate(ps):
        n, sz, br, _ = para_lines(p, w)
        sz = sz or 10
        sa = p.space_after.pt if (p.space_after is not None and k < len(ps) - 1) else 0
        h += n * sz * 1.2 / 72 + sa / 72; broken += br
    return h, broken

pr = Presentation(sys.argv[1])
issues = 0
for i, s in enumerate(pr.slides, 1):
    for sh in s.shapes:
        if sh.has_text_frame and sh.text_frame.text.strip():
            if sh.is_placeholder: continue
            tf = sh.text_frame
            ml = IN(tf.margin_left or 91440); mr = IN(tf.margin_right or 91440)
            mt = IN(tf.margin_top or 45720); mb = IN(tf.margin_bottom or 45720)
            w = IN(sh.width) - ml - mr; hbox = IN(sh.height) - mt - mb
            need, broken = frame_need(tf, w)
            txt = tf.text[:50].replace('\n', ' / ')
            if broken: print(f'{i:>2} QUEBRA  {broken} em "{txt}"'); issues += 1
            if need > hbox + 0.02 and IN(sh.height) > 0.05:
                print(f'{i:>2} ESTOURO {need:.2f} > {hbox:.2f} em "{txt}"'); issues += 1
        if sh.has_table:
            tbl = sh.table; tot = 0
            for r_i, row in enumerate(tbl.rows):
                rh = IN(row.height); need_r = 0
                for c_i, cell in enumerate(row.cells):
                    cw = IN(tbl.columns[c_i].width) - IN(cell.margin_left) - IN(cell.margin_right)
                    need, broken = frame_need(cell.text_frame, cw)
                    need += IN(cell.margin_top) + IN(cell.margin_bottom)
                    need_r = max(need_r, need)
                    if broken: print(f'{i:>2} QUEBRA  {broken} na tabela, linha {r_i+1}, coluna {c_i+1}'); issues += 1
                tot += max(rh, need_r)
            bottom = IN(sh.top) + tot
            planned = IN(sh.top) + sum(IN(r.height) for r in tbl.rows)
            if tot - sum(IN(r.height) for r in tbl.rows) > 0.03:
                print(f'{i:>2} TABELA cresce {tot - sum(IN(r.height) for r in tbl.rows):.2f} (fundo {bottom:.2f})'); issues += 1
    # sobreposição com a faixa de resultado e com o rodapé
print('problemas:', issues)
