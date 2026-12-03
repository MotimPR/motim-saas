"""Exemplo de como aplicar correções num deck já editado à mão (exportado do Google Slides) sem perder as edições:
troca o conteúdo de slides inteiros pelo slide gerado, faz trocas de texto por trecho, reordena o apêndice e
atualiza referências. Usado na proposta da Greystar em 03/12/2026. Hoje, com o conector do Google Slides ligado,
o caminho preferido é editar a apresentação direto (ver o playbook).
"""
import copy, io, re, sys, os
from pptx import Presentation
from pptx.util import Inches, Pt, Emu
from pptx.dml.color import RGBColor

BASE = os.environ.get('PROPOSTA_PASTA', 'trabalho').rstrip('/') + '/'
dst = Presentation(BASE + 'editado.pptx')   # o deck exportado do Google Slides
src = Presentation(BASE + 'deck.pptx')   # o deck gerado pelo montar_deck.py
OUT = BASE + 'editado-corrigido.pptx'
log = []

def frames(sh):
    if sh.has_text_frame: return [sh.text_frame]
    if sh.has_table: return [c.text_frame for r in sh.table.rows for c in r.cells]
    return []

def replace_in(slide, old, new, merge=False):
    n = 0
    for sh in slide.shapes:
        for tf in frames(sh):
            for p in tf.paragraphs:
                runs = p.runs
                hit = False
                for r in runs:
                    if old in r.text:
                        r.text = r.text.replace(old, new); n += 1; hit = True
                if not hit and merge and old in ''.join(r.text for r in runs):
                    full = ''.join(r.text for r in runs).replace(old, new)
                    runs[0].text = full
                    for r in runs[1:]: r._r.getparent().remove(r._r)
                    n += 1
    return n

def fix_ids(slide):
    i = 2
    for el in slide.shapes._spTree.iter():
        if el.tag.endswith('}cNvPr'):
            el.set('id', str(i)); i += 1

def set_notes(dslide, sslide):
    t = sslide.notes_slide.notes_text_frame.text if sslide.has_notes_slide else ''
    dslide.notes_slide.notes_text_frame.text = t

def replace_content(dslide, sslide):
    """troca o conteúdo do slide pelo do slide gerado, mantendo logos e número de página do destino"""
    tree = dslide.shapes._spTree
    for sh in list(dslide.shapes):
        if sh.shape_type == 13 or sh.is_placeholder: continue
        tree.remove(sh._element)
    for sh in sslide.shapes:
        if sh.shape_type == 13 or sh.is_placeholder: continue
        tree.append(copy.deepcopy(sh._element))
    fix_ids(dslide); set_notes(dslide, sslide)

def clone(sslide, layout):
    s = dst.slides.add_slide(layout)
    for ph in list(s.placeholders): ph._element.getparent().remove(ph._element)
    for sh in sslide.shapes:
        if sh.shape_type == 13:
            pic = s.shapes.add_picture(io.BytesIO(sh.image.blob), sh.left, sh.top, sh.width, sh.height)
            pic.name = sh.name
        else:
            s.shapes._spTree.append(copy.deepcopy(sh._element))
    fix_ids(s); set_notes(s, sslide)
    return s

D = lambda n: dst.slides[n - 1]
S = lambda n: src.slides[n - 1]

# 1. slides refeitos a partir do texto aprovado: 11 (conclusão), 26 e 29 (comando 14)
for n in (11, 26, 29):
    replace_content(D(n), S(n)); log.append(f'slide {n}: conteúdo novo')

# 2. slide 10: linha da Share
log.append(('slide 10', replace_in(D(10), 'Share', 'Share (vira Uliving)')))
# 3. slide 14: legenda escondida atrás da faixa (outubro) sai
for sh in list(D(14).shapes):
    if sh.has_text_frame and sh.text_frame.text.startswith('O que estava planejado para outubro'):
        sh._element.getparent().remove(sh._element); log.append('slide 14: legenda de outubro removida')
# 4. slide 17: primeiro passo
log.append(('slide 17', replace_in(D(17), 'Primeiro passo: refazer a auditoria (via SEM rush encontramos 10.856 cliques sem marca de janeiro a setembro de 2026)',
                                    'Primeiro passo: refazer a auditoria por dentro, com os acessos, e conferir no Search Console os 10.856 cliques sem marca de janeiro a setembro de 2026', merge=True)))
# 5. slide 19: título sem a opção
log.append(('slide 19', replace_in(D(19), ' (opção 2)', '')))
# 6. slide 24 e 39: apêndice novo
log.append(('slide 24', replace_in(D(24), 'apêndice A10', 'apêndice A1')))
log.append(('slide 39', replace_in(D(39), 'estão no apêndice (A1 a A4)', 'estão no fim do apêndice (A11 a A14)')))
# 7. slide 43: travessão
log.append(('slide 43', replace_in(D(43), '   —   ', ': ')))
# 8. slide 44: um valor só, R$ 26 mil
s44 = D(44)
byname = {sh.text_frame.text.strip(): sh for sh in s44.shapes if sh.has_text_frame and sh.text_frame.text.strip()}
rects = [sh for sh in s44.shapes if sh.shape_type == 1]
card1 = [r for r in rects if abs(Emu(r.top).inches - 1.30) < 0.02 and Emu(r.width).inches > 3][0]
card2 = [r for r in rects if abs(Emu(r.top).inches - 2.68) < 0.02][0]
card1._element.getparent().remove(card1._element)
byname['Opção 1 · PR + SEO']._element.getparent().remove(byname['Opção 1 · PR + SEO']._element)
byname['R$ 25 mil']._element.getparent().remove(byname['R$ 25 mil']._element)
card2.top = Inches(1.30); card2.height = Inches(3.43)
t1 = byname['Opção 2 · PR + SEO + GEO']; t1.top = Inches(1.50)
t1.text_frame.paragraphs[0].runs[0].text = 'PR + SEO + GEO'
for r in t1.text_frame.paragraphs[0].runs[1:]: r._r.getparent().remove(r._r)
t2 = byname['R$ 30 mil']; t2.top = Inches(1.85); t2.height = Inches(0.62)
t2.text_frame.paragraphs[0].runs[0].text = 'R$ 26 mil'
for r in t2.text_frame.paragraphs[0].runs: r.font.size = Pt(32)
pm = byname['por mês, as duas marcas']; pm.top = Inches(2.50)
for r in pm.text_frame.paragraphs[0].runs: r.font.color.rgb = RGBColor(0xE0, 0xC6, 0xFF)
det = [sh for k, sh in byname.items() if k.startswith('Os R$ 5 mil a mais')][0]
det.top = Inches(2.95); det.height = Inches(1.65)
replace_in(s44, 'Os R$ 5 mil a mais pagam um GEO completo:', 'Inclui o GEO completo:')
for r in det.text_frame.paragraphs[0].runs: r.font.size = Pt(10.5)
replace_in(s44, 'SEO (opções 1 e 2)', 'SEO')
replace_in(s44, 'Opção 2: 100 prompts em quatro IAs', '100 prompts em quatro IAs')
replace_in(s44, 'Opção 2: monitor desde o começo', 'Monitor desde o começo')
s44.notes_slide.notes_text_frame.text = s44.notes_slide.notes_text_frame.text.replace(
    'Um fee só para as duas marcas, em duas opções. A diferença entre elas é o GEO, que é onde',
    'Um fee só para as duas marcas, R$ 26 mil por mês, já com o GEO, que é onde')
fix_ids(s44); log.append('slide 44: R$ 26 mil')

# 9. apêndice: tira o atual (47 a 64) e monta na ordem nova, com os cases no fim
ORDER = [('A1', [61, 62, 63, 64]), ('A2', [59]), ('A3', [67, 68]), ('A4', [69, 70]), ('A5', [58]), ('A6', [60]),
         ('A7', [66]), ('A8', [56, 57]), ('A9', [55]), ('A10', [65]), ('A11', [53, 54]), ('A12', [48, 49]),
         ('A13', [50, 51]), ('A14', [52])]
layout = D(47).slide_layout
lst = dst.slides._sldIdLst
for sid in list(lst)[46:]:
    dst.part.drop_rel(sid.rId); lst.remove(sid)
for code, pages in ORDER:
    for pg in pages:
        s = clone(S(pg), layout)
        for sh in s.shapes:
            if sh.name == 'Titulo':
                r0 = sh.text_frame.paragraphs[0].runs[0]
                r0.text = re.sub(r'^A\d+\. ', code + '. ', r0.text)
        if code == 'A4':
            replace_in(s, '(A1 a A8)', '(perguntas 1 a 8)'); replace_in(s, 'perguntas A4 a A8', 'perguntas 4 a 8'); replace_in(s, '(A5)', '(pergunta 5)')
# divisória
replace_in(D(46), 'Cases e detalhes técnicos', 'Detalhes técnicos e cases')

# 10. referências com a numeração do Doc viram número de página, e as fontes 8 e 9 com o nome das IAs
REFS = [('slide 32A', 'slide 41'), ('slide 22A', 'slide 30'), ('slide 27', 'slide 35'), ('(slide 9)', '(slide 11)'),
        ('(slide 13)', '(slide 17)'), ('(slide 15)', '(slide 19)'),
        ('Teste da MOTIM nas IAs, Uliving', 'Teste da MOTIM no ChatGPT, Claude, Perplexity e Google, Uliving'),
        ('Teste da MOTIM nas IAs, Ayra', 'Teste da MOTIM no ChatGPT, Claude, Perplexity e Google, Ayra')]
for i, s in enumerate(dst.slides, 1):
    for a, b in REFS:
        k = replace_in(s, a, b)
        if k and not a.startswith('Teste'): log.append((i, a, '->', b, k))
dst.save(OUT)
for l in log: print(l)
print('slides', len(dst.slides))
