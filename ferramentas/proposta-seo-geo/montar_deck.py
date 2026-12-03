"""Monta o deck da proposta de SEO e GEO a partir do texto do Doc (slides.json), no visual do modelo da pasta TOPS.

Versão usada na proposta da Greystar (Uliving e Ayra by Greystar, 03/12/2026). As partes específicas dessa proposta
(slides especiais, rótulos de fonte, marca por slide, logos) estão marcadas com ADAPTAR. Playbook no vault:
SEO e GEO/Playbook MOTIM de proposta de SEO e GEO.md
"""
import json, re, math, copy, sys, os
from pptx import Presentation
from pptx.util import Inches, Pt, Emu
from pptx.dml.color import RGBColor
from pptx.enum.text import PP_ALIGN, MSO_ANCHOR
from pptx.enum.shapes import MSO_SHAPE

W = os.environ.get('PROPOSTA_PASTA', 'trabalho').rstrip('/') + '/'   # pasta de trabalho: modelo.pptx, slides.json, logos/, prints/
SRC = W + 'modelo.pptx'   # deck modelo da pasta TOPS (não vai para o repositório)
OUT = W + os.environ.get('PROPOSTA_SAIDA', 'deck.pptx')
PRINTS = [W + 'prints/plataforma-geo-1-anonimo.png', W + 'prints/plataforma-geo-2-anonimo.png']   # ADAPTAR

PURPLE = RGBColor(0x9C, 0x01, 0xFF); LILAC = RGBColor(0xE0, 0xC6, 0xFF); LILAC2 = RGBColor(0xF3, 0xE8, 0xFF)
DARK = RGBColor(0x1F, 0x1F, 0x2B); GREY = RGBColor(0x4A, 0x46, 0x58); CARD = RGBColor(0xF4, 0xF2, 0xF7)
WHITE = RGBColor(0xFF, 0xFF, 0xFF); BLACK = RGBColor(0, 0, 0)
FONT = 'Lato'; FONT_L = 'Lato Light'
X0, X1 = 0.45, 9.55          # área útil
Y0, Y1 = 1.22, 4.98
CALL_H = 0.8

slides = json.load(open(W + 'slides.json'))
prs = Presentation(SRC)
import io
from PIL import Image as PILImage
from pptx.enum.shapes import PP_PLACEHOLDER
LOGO = {k: W + 'logos/' + v for k, v in {'Uliving': 'uliving-trim.png', 'Ayra': 'ayra-trim.png'}.items()}   # ADAPTAR: logos das marcas do cliente
def logo_ratio(path):
    w, h = PILImage.open(path).size; return w / h
_cover = prs.slides[0]
MOTIM_LOGO = [sh for sh in _cover.shapes if sh.name == 'Google Shape;73;p21'][0]
MOTIM_BLOB = MOTIM_LOGO.image.blob
COVER_TEXT_XML = copy.deepcopy([sh for sh in _cover.shapes if sh.name == 'Google Shape;72;p21'][0]._element)
COVER_LINE_XML = copy.deepcopy([sh for sh in _cover.shapes if sh.name == 'Google Shape;74;p21'][0]._element)
n_orig = len(prs.slides)
LAY = {l.name: l for l in prs.slide_layouts}
L_CONTENT, L_STATE, L_TITLE = LAY['CUSTOM_4_1_1_1_1'], LAY['CUSTOM_4_1_1_1_1_1'], LAY['TITLE']

# ---------- texto ----------
def clean(s):
    s = s.replace('\\', '').strip()
    s = re.sub(r'^\s*-\s+', '', s)
    return s

def runs_of(s):
    """divide em trechos (texto, negrito) pelos marcadores ** """
    parts = re.split(r'(\*\*.+?\*\*)', s)
    out = []
    for p in parts:
        if not p: continue
        if p.startswith('**') and p.endswith('**'): out.append((p[2:-2], True))
        else: out.append((p.replace('**', ''), False))
    return out

def plain(s): return s.replace('**', '')

def auto_label(it):
    if '**' in it: return it
    m = re.match(r'^([^.:]{2,48}[.:])\s+(.+)$', it)
    return f'**{m.group(1)}** {m.group(2)}' if m else it

from PIL import ImageFont
_FF = {}
def _font(size, bold=False, light=False):
    key = (round(size * 4), bold, light)
    if key not in _FF:
        f = 'Lato-Light.ttf' if light else ('Lato-Bold.ttf' if bold else 'Lato-Regular.ttf')
        _FF[key] = ImageFont.truetype('/usr/share/fonts/truetype/lato/' + f, max(1, int(round(size * 20))))
    return _FF[key]
def text_w(s, size, bold=False, light=False):
    return _font(size, bold, light).getlength(s) / 20 / 72

def wrap_count(text, w, size, bold=None, light=False):
    """linhas que o texto ocupa numa caixa de largura w (polegadas), medindo com a Lato"""
    total = 0
    for par in text.split('\n'):
        words = []
        for txt, b in runs_of(par):
            bb = b if bold is None else bold
            for wd in txt.split():
                words.append((wd, bb))
        if not words: total += 1; continue
        lines = 1; cur = 0.0
        for wd, bb in words:
            ww = text_w(wd, size, bb, light); sp = text_w(' ', size, bb, light)
            if ww > w:  # palavra maior que a caixa: quebra no meio
                lines += math.ceil(ww / w) - (1 if cur == 0 else 0); cur = ww % w; continue
            if cur == 0: cur = ww
            elif cur + sp + ww <= w: cur += sp + ww
            else: lines += 1; cur = ww
        total += lines
    return total

def est_h(text, w, size, lh=1.2, bold=None, light=False, space_after=3):
    npar = len(text.split('\n'))
    return wrap_count(text, w, size, bold, light) * size * lh / 72 + (npar - 1) * space_after / 72

def widest_word(texts, size, bold=False):
    return max([text_w(wd, size, bold) for t in texts for wd in plain(t).split()] or [0])

def add_text(slide, x, y, w, h, paras, size=11, color=DARK, bold=None, font=FONT, align=PP_ALIGN.LEFT,
             anchor=MSO_ANCHOR.TOP, space_after=3, name=None):
    tb = slide.shapes.add_textbox(Inches(x), Inches(y), Inches(w), Inches(h))
    if name: tb.name = name
    tf = tb.text_frame; tf.word_wrap = True
    tf.margin_left = tf.margin_right = Inches(0.02); tf.margin_top = tf.margin_bottom = Inches(0.01)
    tf.vertical_anchor = anchor
    if isinstance(paras, str): paras = [paras]
    for i, para in enumerate(paras):
        p = tf.paragraphs[0] if i == 0 else tf.add_paragraph()
        p.alignment = align
        p.space_after = Pt(space_after)
        for txt, b in runs_of(para):
            r = p.add_run(); r.text = txt
            r.font.size = Pt(size); r.font.name = font; r.font.color.rgb = color
            r.font.bold = (b if bold is None else bold)
    return tb

def rect(slide, x, y, w, h, fill, line=None, shape=MSO_SHAPE.RECTANGLE, name=None):
    s = slide.shapes.add_shape(shape, Inches(x), Inches(y), Inches(w), Inches(h))
    s.fill.solid(); s.fill.fore_color.rgb = fill
    if line is None: s.line.fill.background()
    else: s.line.color.rgb = line; s.line.width = Pt(0.75)
    s.shadow.inherit = False
    if name: s.name = name
    return s

CUR_TAG = ['Greystar']

def put_logo(slide, key, x_right, y, h):
    w = h * logo_ratio(LOGO[key])
    slide.shapes.add_picture(LOGO[key], Inches(x_right - w), Inches(y), Inches(w), Inches(h)).name = 'Logo ' + key
    return x_right - w

LOGO_R, LOGO_T, LOGO_H = 9.81, 0.26, 0.24     # caixa do logo do cliente no modelo
def brand_tag(slide):
    """logo da marca do slide, no mesmo lugar e na mesma altura do logo do cliente no modelo; devolve a borda esquerda"""
    tag = CUR_TAG[0]
    if tag == 'Uliving':
        return put_logo(slide, 'Uliving', LOGO_R, LOGO_T, LOGO_H)
    if tag == 'Ayra by Greystar':
        return put_logo(slide, 'Ayra', LOGO_R, LOGO_T, LOGO_H)
    xa = put_logo(slide, 'Ayra', LOGO_R, LOGO_T, LOGO_H)
    return put_logo(slide, 'Uliving', xa - 0.18, LOGO_T + 0.03, LOGO_H - 0.06)

def clean_title(text):
    def _br(m):
        parts = [p.strip() for p in m.group(1).split(',')]
        parts = [p for p in parts if p and not re.search(r'\(\d+\)|\d{2}/\d{2}/\d{4}', p)]
        return f' ({", ".join(parts)})' if parts else ''
    text = re.sub(r'\s*\[([^\]]*)\]', _br, text)
    if re.match(r'^A\d+\. ', text) and text_w(text, 18, light=True) > 7.3 and ': ' in text:
        head, _, sub = text.partition(': ')
        text = head + ': ' + sub.split(',')[0]
    return text

def title(slide, text):
    xl = brand_tag(slide)
    text = clean_title(text)
    wbox = max(7.2, min(xl - 0.15 - 0.34, 8.9))
    size = 24
    while size > 17 and text_w(text, size, light=True) > wbox - 0.25: size -= 0.5
    tb = add_text(slide, 0.34, 0.5, wbox, 0.61, text, size=size, color=BLACK, bold=False, font=FONT_L, name='Titulo', space_after=0)
    tf = tb.text_frame; tf.margin_left = tf.margin_right = tf.margin_top = tf.margin_bottom = Emu(91425)
    rect(slide, 0.48, 0.99, 1.74, 0.008, PURPLE, name='Traço do título')

def notes(slide, fala, fonte, extra=None):
    txt = []
    if fala: txt.append('FALA\n' + plain(fala))
    if extra: txt.append('DETALHE QUE SAIU DA TELA\n' + '\n'.join(plain(e) for e in extra))
    if fonte: txt.append('FONTE\n' + plain(fonte))
    slide.notes_slide.notes_text_frame.text = '\n\n'.join(txt)

def lab_w(label):
    lab = label.upper(); return text_w(lab, 8, True) + len(lab) * 0.6 / 72 + 0.06

def callout(slide, label, text, y=None, x=None, w=None, lw=None):
    text = text[:1].upper() + text[1:]
    y = Y1 - CALL_H if y is None else y
    x = X0 if x is None else x; w = (X1 - X0) if w is None else w
    rect(slide, x, y, w, CALL_H, PURPLE, name='Faixa de resultado')
    lab = label.upper()
    lw = max(lab_w(label), lw or 0)
    tl = add_text(slide, x + 0.25, y, lw, CALL_H, lab, size=8, color=LILAC, bold=True, anchor=MSO_ANCHOR.MIDDLE, space_after=0)
    for r in tl.text_frame.paragraphs[0].runs: r._r.get_or_add_rPr().set('spc', '60')
    xt = x + 0.25 + lw + 0.12; wt = x + w - 0.25 - xt
    sz = 15
    while sz > 10 and est_h(text, wt - 0.05, sz, bold=True, space_after=0) > CALL_H - 0.12: sz -= 0.5
    add_text(slide, xt, y, wt, CALL_H, text, size=sz, color=WHITE, bold=True, anchor=MSO_ANCHOR.MIDDLE, space_after=0)

# ---------- leitura do 'Na tela' ----------
CALL_RE = re.compile(r'^(RESULTADO|REGRA NÚMERO 1|A PERGUNTA|SINAL RUIM|COMO FOI MEDIDO|TRÊS MEDIÇÕES|UM FEE ÚNICO PARA AS DUAS MARCAS, EM DUAS OPÇÕES):\s*(.*)$')

def parse_tela(tela):
    els = []; table = []
    for raw in tela.split('\n'):
        line = raw.rstrip()
        if not line.strip(): continue
        if line.lstrip().startswith('|'):
            cells = [clean(c) for c in line.strip().strip('|').split('|')]
            table.append(cells); continue
        if table: els.append(('table', table)); table = []
        m = CALL_RE.match(clean(line))
        if m: els.append(('call', m.group(1), m.group(2))); continue
        mnum = re.match(r'^\s*(\d+)\.\s+(.*)$', line.replace('\\', ''))
        if line.lstrip().startswith('- '): els.append(('item', clean(line)))
        elif mnum: els.append(('num', mnum.group(1), mnum.group(2).strip()))
        else: els.append(('text', clean(line)))
    if table: els.append(('table', table))
    return els

# ---------- blocos ----------
def draw_list(slide, items, x, y, w, h, numbered=False, maxs=12, mins=9, card=True, start=1, dry=False, strict=False):
    """lista de itens (texto com **negrito**); devolve itens que não couberam"""
    gap = 0.07 if card else 0.04
    pad0 = 0.16 if card else 0.07
    items = [auto_label(it) for it in items]; left = []
    for sz in [s / 2 for s in range(int(maxs * 2), int(mins * 2) - 1, -1)]:
        hs = [est_h(it, w - (0.58 if numbered else 0.36), sz) + pad0 for it in items]
        if sum(hs) + gap * (len(items) - 1) <= h: break
    else:
        if dry and strict: return items[-1:]
        # modo compacto: menos respiro entre cartões antes de cortar
        gap = 0.045 if card else 0.03; pad = 0.09 if card else 0.05; sz = mins
        hs = [est_h(it, w - (0.58 if numbered else 0.36), mins) + pad for it in items]
        while items and sum(hs) + gap * (len(items) - 1) > h:
            left.insert(0, items[-1]); items = items[:-1]; hs = hs[:-1]
    if dry: return left
    tot = sum(hs) + gap * (len(items) - 1)
    if items and tot < h:
        f = min(1.7, (h - gap * (len(items) - 1)) / sum(hs)); hs = [hh * f for hh in hs]
    yy = y
    for i, (it, hh) in enumerate(zip(items, hs)):
        if card: rect(slide, x, yy, w, hh, WHITE, line=RGBColor(0xEA, 0xE4, 0xF2), name=f'Cartão {i+1}')
        if numbered:
            ny = yy + (hh - 0.24) / 2
            rect(slide, x + 0.09, ny, 0.3, 0.24, PURPLE, name=f'Número {i+1}')
            add_text(slide, x + 0.09, ny, 0.3, 0.24, f'{i+start:02d}', size=9, color=WHITE, bold=True,
                     align=PP_ALIGN.CENTER, anchor=MSO_ANCHOR.MIDDLE)
            add_text(slide, x + 0.45, yy + 0.02, w - 0.52, hh - 0.04, it, size=sz, color=DARK, anchor=MSO_ANCHOR.MIDDLE)
        else:
            rect(slide, x + 0.1, yy + hh / 2 - 0.035, 0.07, 0.07, PURPLE, shape=MSO_SHAPE.OVAL)
            add_text(slide, x + 0.24, yy + 0.02, w - 0.3, hh - 0.04, it, size=sz, color=DARK, anchor=MSO_ANCHOR.MIDDLE)
        yy += hh + gap
    return left

def draw_table(slide, rows, x, y, w, h, maxs=12, mins=9, first_col_bold=True, header=True):
    ncol = max(len(r) for r in rows); rows = [r + [''] * (ncol - len(r)) for r in rows]
    # larguras proporcionais ao texto
    lens = [max(8, max(len(plain(r[c])) for r in rows)) for c in range(ncol)]
    tot = sum(min(l, 140) for l in lens); ws = [w * min(l, 140) / tot for l in lens]
    ws = [max(wc, 0.7) for wc in ws]; k = w / sum(ws); ws = [wc * k for wc in ws]
    # nenhuma palavra quebrada no meio: largura mínima pela palavra mais longa de cada coluna
    minw = [min(w * 0.4, max(widest_word([r[c] for r in rows[1:]], maxs, bold=(c == 0 and first_col_bold)),
                             widest_word([rows[0][c]], maxs, bold=True)) + 0.18) for c in range(ncol)]
    fix = [c for c in range(ncol) if ws[c] < minw[c]]
    if fix:
        for c in fix: ws[c] = minw[c]
        rest = [c for c in range(ncol) if c not in fix]
        k = (w - sum(ws[c] for c in fix)) / sum(ws[c] for c in rest)
        for c in rest: ws[c] *= k
    for sz in [s / 2 for s in range(int(maxs * 2), int(mins * 2) - 1, -1)]:
        hs = [max(est_h(r[c], ws[c] - 0.14, sz, bold=(True if (header and ri == 0) or (c == 0 and first_col_bold) else None))
                  for c in range(ncol)) + 0.1 for ri, r in enumerate(rows)]
        if sum(hs) <= h: break
    if sum(hs) < h:
        f = min(1.5, h / sum(hs)); hs = [hh * f for hh in hs]
    gt = slide.shapes.add_table(len(rows), ncol, Inches(x), Inches(y), Inches(w), Inches(sum(hs)))
    tbl = gt.table
    tblPr = tbl._tbl.tblPr
    for attr in ('bandRow', 'firstRow'): tblPr.set(attr, '0')
    for c in range(ncol): tbl.columns[c].width = Inches(ws[c])
    for r_i, r in enumerate(rows):
        tbl.rows[r_i].height = Inches(hs[r_i])
        for c in range(ncol):
            cell = tbl.cell(r_i, c)
            cell.margin_left = cell.margin_right = Inches(0.06); cell.margin_top = cell.margin_bottom = Inches(0.03)
            is_head = header and r_i == 0
            cell.fill.solid()
            cell.fill.fore_color.rgb = PURPLE if is_head else (LILAC2 if (c == 0 and first_col_bold) else WHITE)
            tf = cell.text_frame; tf.word_wrap = True
            cell.vertical_anchor = MSO_ANCHOR.MIDDLE
            p = tf.paragraphs[0]
            for txt, b in runs_of(r[c]):
                run = p.add_run(); run.text = txt
                run.font.size = Pt(sz); run.font.name = FONT
                run.font.bold = True if is_head or (c == 0 and first_col_bold) else b
                run.font.color.rgb = WHITE if is_head else (PURPLE if (c == 0 and first_col_bold) else DARK)
    return sum(hs)

# ---------- tipos de slide ----------
def s_divider(text):
    s = prs.slides.add_slide(L_TITLE)
    ph = s.shapes.title
    lines = text.split('\n')
    ph.text_frame.text = lines[0]
    for extra in lines[1:]:
        p = ph.text_frame.add_paragraph(); p.text = extra
        for r in p.runs: r.font.size = Pt(18); r.font.italic = True
    return s

def s_cover(sl):
    s = prs.slides.add_slide(LAY['CUSTOM_4_1_1'])
    tb = copy.deepcopy(COVER_TEXT_XML); s.shapes._spTree.append(tb)
    shp = s.shapes[-1]
    paras = shp.text_frame.paragraphs
    r = paras[2].runs
    r[0].text = 'SEO e GEO · Dezembro de 2026'
    for extra in r[1:]: extra._r.getparent().remove(extra._r)
    pm = s.shapes.add_picture(io.BytesIO(MOTIM_BLOB), MOTIM_LOGO.left, MOTIM_LOGO.top, MOTIM_LOGO.width, MOTIM_LOGO.height); pm.name = 'Logo MOTIM'
    pm.crop_left, pm.crop_right, pm.crop_top, pm.crop_bottom = MOTIM_LOGO.crop_left, MOTIM_LOGO.crop_right, MOTIM_LOGO.crop_top, MOTIM_LOGO.crop_bottom
    s.shapes._spTree.append(copy.deepcopy(COVER_LINE_XML))
    hu = 0.22; wu = hu * logo_ratio(LOGO['Uliving'])
    s.shapes.add_picture(LOGO['Uliving'], Inches(6.95), Inches(2.81 - hu / 2), Inches(wu), Inches(hu)).name = 'Logo Uliving'
    ha = 0.32; wa = ha * logo_ratio(LOGO['Ayra'])
    s.shapes.add_picture(LOGO['Ayra'], Inches(6.95 + wu + 0.2), Inches(2.65), Inches(wa), Inches(ha)).name = 'Logo Ayra'
    notes(s, sl['fala'], sl['fonte']); return s

def add_slide_number(slide):
    for ph in slide.slide_layout.placeholders:
        if ph.placeholder_format.type == PP_PLACEHOLDER.SLIDE_NUMBER:
            slide.shapes._spTree.append(copy.deepcopy(ph._element)); return

def s_statement(pairs, fala='', fonte=''):
    s = prs.slides.add_slide(L_STATE); brand_tag(s)
    y = 0.75
    for i, (light, strong) in enumerate(pairs):
        add_text(s, 0.4, y, 9.2, 0.55, light, size=26, color=BLACK, bold=False, font=FONT_L)
        add_text(s, 0.4, y + 0.55, 9.2, 0.75, strong, size=36, color=BLACK, bold=True)
        if i == 0: rect(s, 1.09, y + 1.45, 7.03, 0.012, PURPLE)
        y += 1.95
    notes(s, fala, fonte); return s

def s_phrase(label, phrase, fala='', fonte=''):
    s = prs.slides.add_slide(L_STATE); brand_tag(s)
    add_text(s, 0.4, 1.0, 8.6, 0.6, label, size=28.9, color=BLACK, bold=False, font=FONT_L)
    rect(s, 0.48, 1.68, 1.2, 0.012, PURPLE)
    sz = 32
    while sz > 20 and est_h(phrase, 8.7, sz) > 2.7: sz -= 1
    add_text(s, 0.4, 1.85, 8.7, 2.8, phrase, size=sz, color=BLACK, bold=True)
    notes(s, fala, fonte); return s

def cont_title(t):
    t = clean_title(t)
    full = t + ' (continuação)'
    if text_w(full, 18, light=True) <= 7.4: return full
    head, _, sub = t.partition(': ')
    if sub: t2 = head + ': ' + sub.split(',')[0]
    else: t2 = t.split(',')[0]
    t2 = re.sub(r'\s*\[[^\]]*\]', '', t2) + ' (continuação)'
    return t2 if text_w(t2, 18, light=True) <= 7.4 else head + ' (continuação)'

def ttl(sl):
    t = sl['title'].replace(' (novo)', '').strip()
    return f"{sl['id']}. {t}" if sl['id'].startswith('A') else t

def s_generic(sl):
    s = prs.slides.add_slide(L_CONTENT)
    title(s, ttl(sl))
    els = parse_tela(sl['tela'])
    if sl['id'] == 'Slide 17A':
        els = [('call', 'Depois', e[1].split(':', 1)[1].strip()) if e[0] == 'text' and e[1].startswith('Para manter o site') else e for e in els]
    calls = [e for e in els if e[0] == 'call']
    body = [e for e in els if e[0] != 'call']
    side = False
    y1 = Y1 - (CALL_H + 0.12) * (1 if side else len(calls))
    extra = []
    tables = [e for e in body if e[0] == 'table']
    texts = [e for e in body if e[0] != 'table']
    def as_str(e): return e[1] if e[0] in ('item', 'text') else e[2]
    numbered = any(e[0] == 'num' for e in texts)
    if tables and texts:
        t = tables[0][1]; ncol = max(len(r) for r in t)
        if ncol <= 3 and sum(len(plain(as_str(e))) for e in texts) > 420:
            # duas colunas: texto à esquerda, tabela à direita
            extra += draw_list(s, [as_str(e) for e in texts], X0, Y0, 4.35, y1 - Y0, numbered=numbered, maxs=11)
            draw_table(s, t, X0 + 4.55, Y0, X1 - X0 - 4.55, y1 - Y0)
        else:
            # texto curto em cima (legenda), tabela embaixo
            top = [as_str(e) for e in texts if body.index(e) < body.index(tables[0])]
            bot = [as_str(e) for e in texts if body.index(e) > body.index(tables[0])]
            yy = Y0
            if top:
                hh = min(1.1, est_h('\n'.join(top), X1 - X0, 10) + 0.1)
                add_text(s, X0, yy, X1 - X0, hh, top, size=10, color=GREY); yy += hh + 0.05
            hb = min(0.9, est_h('\n'.join(bot), X1 - X0, 9.5) + 0.1) if bot else 0
            th = draw_table(s, t, X0, yy, X1 - X0, y1 - yy - hb - (0.08 if bot else 0))
            if bot: add_text(s, X0, yy + th + 0.08, X1 - X0, hb, bot, size=9.5, color=GREY)
    elif tables:
        draw_table(s, tables[0][1], X0, Y0, X1 - X0, y1 - Y0)
    else:
        items = [as_str(e) for e in texts]
        cont = sl['id'].startswith('A') or sl['id'] == 'Slide 17A'
        hfull, hlast = Y1 - Y0, y1 - Y0
        chunks = [items]
        if cont and draw_list(None, items, X0, Y0, X1 - X0, hlast, numbered=numbered, maxs=14, mins=9, dry=True, strict=True):
            n = len(items)
            for pages in range(2, n + 1):
                cap = math.ceil(n / pages)
                chunks = [items[k:k + cap] for k in range(0, n, cap)]
                if all(not draw_list(None, ch, X0, Y0, X1 - X0, hlast if j == len(chunks) - 1 else hfull,
                                     numbered=numbered, maxs=12, mins=9, dry=True, strict=True) for j, ch in enumerate(chunks)):
                    break
        mx = 14 if len(chunks) == 1 else 12
        start = 1; left = []
        for j, ch in enumerate(chunks):
            if j > 0:
                notes(s, sl['fala'], sl['fonte'])
                s = prs.slides.add_slide(L_CONTENT); title(s, cont_title(ttl(sl))); made.append(s)
            last = j == len(chunks) - 1
            l2 = draw_list(s, ch, X0, Y0, X1 - X0, hlast if last else hfull, numbered=numbered, maxs=mx, mins=9, start=start)
            start += len(ch); left += l2
        if side:
            hw = (X1 - X0 - 0.15) / 2
            callout(s, calls[0][1], calls[0][2], x=X0, w=hw, lw=0.6)
            callout(s, calls[1][1], calls[1][2], x=X0 + hw + 0.15, w=hw, lw=0.85)
        else:
            yc = Y1 - CALL_H
            for c in reversed(calls): callout(s, c[1], c[2], y=yc, lw=max(lab_w(k[1]) for k in calls)); yc -= CALL_H + 0.12
        calls = []
        extra += left
    yc = Y1 - CALL_H
    for c in reversed(calls):
        callout(s, c[1], c[2], y=yc, lw=max(lab_w(k[1]) for k in calls)); yc -= CALL_H + 0.12
    notes(s, sl['fala'], sl['fonte'], extra)
    return s

def s_10A(sl):
    s = prs.slides.add_slide(L_CONTENT); title(s, ttl(sl))
    els = parse_tela(sl['tela'])
    rows = [['Frente', 'Hoje', 'O que a MOTIM soma']]; mant = []; extra_txt = []
    for e in els:
        if e[0] != 'text': continue
        t = plain(e[1])
        m = re.match(r'^([^.]+)\.\s*Hoje:\s*(.*?)(?:\s*Mantém:\s*(.*?))?\s*Soma:\s*(.*)$', t)
        if m:
            rows.append([m.group(1), m.group(2).rstrip('.') + '.', m.group(4)])
            if m.group(3): mant.append(f'{m.group(1)}. Mantém: {m.group(3)}')
        else: extra_txt.append(t)
    calls = [e for e in els if e[0] == 'call']
    y1 = Y1 - (CALL_H + 0.12) * len(calls)
    hb = (est_h(' '.join(extra_txt), X1 - X0, 9.5) + 0.12) if extra_txt else 0
    th = draw_table(s, rows, X0, Y0 - 0.05, X1 - X0, y1 - Y0 - hb, maxs=10, mins=9)
    if extra_txt: add_text(s, X0, Y0 - 0.05 + th + 0.06, X1 - X0, hb, extra_txt, size=9.5, color=GREY)
    yc = Y1 - CALL_H
    for c in reversed(calls): callout(s, c[1], c[2], y=yc, lw=max(lab_w(k[1]) for k in calls)); yc -= CALL_H + 0.12
    notes(s, sl['fala'], sl['fonte'], ['O que se mantém em cada frente:'] + mant)
    return s

def s_stats(sl):
    s = prs.slides.add_slide(L_CONTENT); title(s, ttl(sl))
    els = parse_tela(sl['tela'])
    items = [e[1] for e in els if e[0] == 'item']
    calls = [e for e in els if e[0] == 'call']
    cols = 3; rows_n = math.ceil(len(items) / cols)
    cw = (X1 - X0 - 0.2 * (cols - 1)) / cols; ch = (Y1 - CALL_H - 0.15 - Y0 - 0.15 * (rows_n - 1)) / rows_n
    for i, it in enumerate(items):
        x = X0 + (i % cols) * (cw + 0.2); y = Y0 + (i // cols) * (ch + 0.15)
        purple = (i == 0)
        rect(s, x, y, cw, ch, PURPLE if purple else WHITE, line=None if purple else RGBColor(0xEA, 0xE4, 0xF2))
        m = re.match(r'^\*\*(.+?)\*\*:?\s*(.*)$', it)
        big, rest = (m.group(1), m.group(2)) if m else ('', it)
        bsz = 20 if len(big) <= 9 else (16 if len(big) <= 13 else 13)
        add_text(s, x + 0.15, y + 0.1, cw - 0.3, 0.45, big, size=bsz, color=WHITE if purple else PURPLE, bold=True)
        sz = 10
        while sz > 9 and est_h(rest, cw - 0.34, sz) > ch - 0.62: sz -= 0.5
        add_text(s, x + 0.15, y + 0.56, cw - 0.3, ch - 0.6, rest, size=sz, color=WHITE if purple else DARK)
    for c in calls: callout(s, c[1], c[2])
    notes(s, sl['fala'], sl['fonte']); return s

def s_paradox(sl):
    s = prs.slides.add_slide(L_CONTENT); title(s, ttl(sl))
    els = parse_tela(sl['tela'])
    t = [e for e in els if e[0] == 'table'][0][1]
    calls = [e for e in els if e[0] == 'call']
    y1 = Y1 - (CALL_H + 0.12) * len(calls)
    rect(s, X0, Y0, 4.4, y1 - Y0, PURPLE); rect(s, X0 + 4.7, Y0, 4.4, y1 - Y0, WHITE, line=RGBColor(0xEA, 0xE4, 0xF2))
    add_text(s, X0 + 0.22, Y0 + 0.12, 4.0, 0.22, plain(t[0][0]).upper(), size=7.5, color=LILAC, bold=True)
    add_text(s, X0 + 4.92, Y0 + 0.12, 4.0, 0.22, plain(t[0][1]).upper(), size=7.5, color=PURPLE, bold=True)
    rows = t[1:]; avail = y1 - Y0 - 0.45; rh = avail / len(rows)
    for sz in (11, 10.5, 10, 9.5, 9):
        if all(est_h(r[1], 3.96, sz) <= rh - 0.04 and est_h(r[0], 3.96, sz, bold=True) <= rh - 0.04 for r in rows): break
    for i, r in enumerate(rows):
        y = Y0 + 0.42 + i * rh
        add_text(s, X0 + 0.22, y, 4.0, rh, r[0], size=sz, color=WHITE, bold=True)
        add_text(s, X0 + 4.92, y, 4.0, rh, r[1], size=sz, color=DARK)
        if i < len(rows) - 1:
            ln = s.shapes.add_connector(1, Inches(X0 + 0.22), Inches(y + rh - 0.02), Inches(X0 + 4.22), Inches(y + rh - 0.02))
            ln.line.color.rgb = LILAC; ln.line.width = Pt(0.5)
            ln2 = s.shapes.add_connector(1, Inches(X0 + 4.92), Inches(y + rh - 0.02), Inches(X0 + 8.92), Inches(y + rh - 0.02))
            ln2.line.color.rgb = RGBColor(0xE6, 0xE0, 0xEE); ln2.line.width = Pt(0.5)
    yc = Y1 - CALL_H
    for c in reversed(calls): callout(s, c[1], c[2], y=yc, lw=max(lab_w(k[1]) for k in calls)); yc -= CALL_H + 0.12
    notes(s, sl['fala'], sl['fonte']); return s

def s_15A(sl):
    s = prs.slides.add_slide(L_CONTENT); title(s, ttl(sl))
    els = parse_tela(sl['tela'])
    items = [e[1] for e in els if e[0] == 'text']
    calls = [e for e in els if e[0] == 'call']
    y1 = Y1 - CALL_H - 0.12
    from PIL import Image
    hh = (y1 - Y0 - 0.1) / 2
    ims = [Image.open(pth) for pth in PRINTS]
    wmax = max(hh * im.width / im.height for im in ims)
    left15 = draw_list(s, items, X0, Y0, X1 - X0 - wmax - 0.25, y1 - Y0, maxs=10, mins=9, card=False)
    yy = Y0
    for pth, im in zip(PRINTS, ims):
        ww = hh * im.width / im.height
        pic = s.shapes.add_picture(pth, Inches(X1 - ww), Inches(yy), Inches(ww), Inches(hh))
        pic.line.color.rgb = RGBColor(0xEA, 0xE4, 0xF2); pic.line.width = Pt(0.75)
        yy += hh + 0.1
    for c in calls: callout(s, c[1], c[2])
    notes(s, sl['fala'], sl['fonte'] + '\nPrints: dados de outro cliente, com a marca trocada e as matérias borradas; não citar os números.', left15); return s

def s_34(sl):
    s = prs.slides.add_slide(L_CONTENT); title(s, ttl(sl))
    lines = [l for l in sl['tela'].split('\n') if l.strip()]
    groups = []; cur = None
    for l in lines:
        if l.startswith('**') and not l.lstrip().startswith('-'):
            cur = [plain(l), []]; groups.append(cur)
        elif cur: cur[1].append(clean(l))
    cw = (X1 - X0 - 0.3) / 2
    for i, (g, its) in enumerate(groups):
        x = X0 + i * (cw + 0.3)
        rect(s, x, Y0, cw, 0.42, PURPLE)
        add_text(s, x + 0.15, Y0, cw - 0.3, 0.42, g, size=12, color=WHITE, bold=True, anchor=MSO_ANCHOR.MIDDLE)
        draw_list(s, its, x, Y0 + 0.55, cw, Y1 - Y0 - 0.6, maxs=11)
    notes(s, sl['fala'], sl['fonte']); return s

def s_35(sl):
    s = prs.slides.add_slide(L_CONTENT); title(s, 'Investimento: escopo sugerido')
    els = parse_tela(sl['tela'])
    texts = [e[1] for e in els if e[0] == 'text']
    tables = [e[1] for e in els if e[0] == 'table']
    validity = texts[0]
    op1 = [t for t in texts if t.startswith('Opção 1')][0]; op2 = [t for t in texts if t.startswith('Opção 2')][0]
    add_text(s, X0, 1.08, 3, 0.2, 'RECORRENTE', size=7, color=PURPLE, bold=True)
    th0 = draw_table(s, tables[0], X0, 1.3, 5.6, 1.6, maxs=9.5, mins=9)
    yp = 1.3 + th0 + 0.12
    add_text(s, X0, yp, 3, 0.2, 'PONTUAL', size=7, color=PURPLE, bold=True)
    draw_table(s, tables[1], X0, yp + 0.22, 5.6, 4.95 - (yp + 0.22), maxs=9.5, mins=9)
    x = X0 + 5.85; w = X1 - x
    add_text(s, x, 1.08, w, 0.2, 'UM FEE ÚNICO PARA AS DUAS MARCAS', size=7, color=PURPLE, bold=True)
    rect(s, x, 1.3, w, 1.25, CARD)
    add_text(s, x + 0.18, 1.38, w - 0.3, 0.28, 'Opção 1 · PR + SEO', size=11, color=DARK, bold=True)
    add_text(s, x + 0.18, 1.68, w - 0.3, 0.5, 'R$ 25 mil', size=24, color=DARK, bold=True)
    add_text(s, x + 0.18, 2.16, w - 0.3, 0.25, 'por mês, as duas marcas', size=9.5, color=GREY)
    rect(s, x, 2.68, w, 2.05, PURPLE)
    add_text(s, x + 0.18, 2.76, w - 0.3, 0.28, 'Opção 2 · PR + SEO + GEO', size=11, color=WHITE, bold=True)
    add_text(s, x + 0.18, 3.06, w - 0.3, 0.5, 'R$ 30 mil', size=24, color=WHITE, bold=True)
    det = op2.split('mês.', 1)[1].strip() if 'mês.' in op2 else op2
    add_text(s, x + 0.18, 3.52, w - 0.3, 1.2, det, size=9, color=LILAC)
    add_text(s, X0, 5.14, 7.5, 0.22, plain(validity), size=9, color=GREY)
    notes(s, sl['fala'], sl['fonte']); return s

def s_36(sl):
    s = prs.slides.add_slide(L_STATE); brand_tag(s)
    add_text(s, 0.4, 1.22, 9.2, 0.72, 'Obrigado', size=36, color=BLACK, bold=True)
    rect(s, 0.48, 2.0, 1.2, 0.012, PURPLE)
    people = [p.strip() for p in plain(sl['tela'].split('\n')[0]).split('·')]
    y = 2.25
    for p in people:
        add_text(s, 0.4, y, 9, 0.35, p, size=16, color=DARK); y += 0.42
    add_text(s, 0.4, y + 0.1, 9, 0.3, '[e-mails e telefones conferidos antes do envio]', size=11, color=GREY)
    notes(s, '', ''); return s

# ---------- montagem ----------
# ADAPTAR (específico da proposta da Greystar)
special = {'Slide 0': s_cover,
           'Slide 1': lambda sl: s_statement([('A Uliving já conquistou a busca.', 'Agora precisa protegê-la.'),
                                              ('A Ayra já conquistou os moradores.', 'Agora precisa ser encontrada.')], sl['fala'], sl['fonte']),
           'Slide 4': lambda sl: s_divider('Uliving | Continuidade\nProteger a liderança e crescer'),
           'Slide 5': s_stats,
           'Slide 7': s_paradox, 'Slide 20': s_paradox,
           'Slide 10': lambda sl: s_phrase('O desafio da Uliving', plain(sl['tela']), sl['fala'], sl['fonte']),
           'Slide 15A': s_15A, 'Slide 10A': s_10A,
           'Slide 17': lambda sl: s_divider('Ayra | Início\nSer encontrada por quem procura'),
           'Slide 24': lambda sl: s_phrase('O desafio da Ayra', plain(sl['tela']), sl['fala'], sl['fonte']),
           'Slide 30': lambda sl: s_divider('Por que a MOTIM?\nPR, SEO e GEO na mesma casa'),
           'Slide 34': s_34, 'Slide 35': s_35, 'Slide 36': s_36}

# ADAPTAR (específico da proposta da Greystar)
def tag_for(sid):
    if sid.startswith('Slide '):
        n = int(re.match(r'\d+', sid[6:]).group())
        if n <= 3: return 'Uliving e Ayra by Greystar'
        if n <= 16: return 'Uliving'
        if n <= 29: return 'Ayra by Greystar'
        return 'Uliving e Ayra by Greystar'
    n = int(sid[1:])
    if n == 14: return 'Ayra by Greystar'
    if n <= 4: return 'Uliving e Ayra by Greystar'
    if n <= 8 or n >= 12: return 'Uliving'
    if n <= 10: return 'Ayra by Greystar'
    return 'Uliving e Ayra by Greystar'

# ADAPTAR (específico da proposta da Greystar)
SRC_LABEL = {
    '1': 'Relatório de SEO e GEO da agência anterior, set/2026',
    '2': 'Diagnóstico público MOTIM, 02/12/2026',
    '3': 'Notícias da venda, out/2026',
    '4': 'Pesquisa pública MOTIM sobre a Ayra, 02/12/2026',
    '5': 'Auditoria técnica MOTIM, 02/12/2026',
    '6': 'Semrush Pro, Ayra, 01 a 03/12/2026',
    '7': 'Semrush Pro, Uliving, dados de 02/12/2026',
    '8': 'Teste da MOTIM nas IAs, Uliving, 03/12/2026',
    '9': 'Teste da MOTIM nas IAs, Ayra, 03/12/2026',
    '10': 'PageSpeed, pesquisa aprimorada e Schema.org, Ayra, 03/12/2026',
    '11': 'Reclame Aqui, Google Maps e Google Trends, Ayra, 03/12/2026'}
def fontes_rodape(sl):
    txt = sl['tela'] + ' ' + sl['fonte']
    refs = sorted(set(re.findall(r'\((\d{1,2})\)', txt)), key=int)
    labels = [f'({r}) {SRC_LABEL[r]}' for r in refs if r in SRC_LABEL]
    low = txt.lower()
    if 'planilhas de resultados de pr' in low or 'publicações por ano' in low: labels.append('Planilhas de resultados de PR da MOTIM, 2024 a 2026')
    if 'knewin' in low and 'auditad' in low: labels.append('Base da Knewin auditada pela MOTIM, 03/12/2026')
    if 'cases motim' in low: labels.append('Relatórios de PR dos clientes da MOTIM, 2019 a 2026')
    if 'kickoff de 04/01/2024' in low or 'pedido do kickoff' in low: labels.append('Kickoff da Uliving com a MOTIM, 04/01/2024')
    if sl['id'] in ('A1', 'A2', 'A3') and not any('clientes' in l for l in labels): labels.append('Relatórios e cases de clientes da MOTIM, 2020 a 2026')
    return ('Fontes: ' + '; '.join(labels) + '.') if labels else ''
def rodape(slide, texto):
    sz = 7
    fw = 8.7 - X0
    while sz > 6 and est_h(texto, fw - 0.04, sz, space_after=0) > 0.3: sz -= 0.5
    add_text(slide, X0, 5.12, fw, 0.32, texto, size=sz, color=GREY)

made = []
for sl in slides:
    CUR_TAG[0] = tag_for(sl['id'])
    if sl['id'] == 'A1':
        made.append(s_divider('Apêndice\nCases e detalhes técnicos'))
    fn = special.get(sl['id'], s_generic)
    n0 = len(prs.slides)
    made.append(fn(sl))
    ft = fontes_rodape(sl)
    if ft:
        for k in range(n0, len(prs.slides)): rodape(prs.slides[k], ft)

for k in range(n_orig, len(prs.slides)): add_slide_number(prs.slides[k])

# remove os slides originais do modelo
sldIdLst = prs.slides._sldIdLst
for sldId in list(sldIdLst)[:n_orig]:
    prs.part.drop_rel(sldId.rId); sldIdLst.remove(sldId)
prs.save(OUT)
print('slides', len(prs.slides), '->', OUT)
