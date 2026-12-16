"""Padrão do slide de case (pedido do Gaba no slide da Conta Simples, 13/12/2026).

Gera as requisições do Google Slides que levam um deck de cases antigo ao padrão:
- legenda ao lado do número grande: Lato 11 tinta (#0f0f0f), caixa em x 6,96 pol e largura 2,47 pol;
- lista da ESTRATÉGIA MOTIM: recuo pendurado de 4,5 pt e 10 pt de espaço depois de cada item.

Uso:
  python -I padrao_slide_de_case.py <leitura.json> <requisicoes.json>

A leitura vem do read_presentation com a máscara
  revisionId,slides(objectId,pageElements(objectId,transform,shape(text(textElements(textRun(content,style(fontSize)))))))
e as requisições vão para o update_presentation com writeControl.requiredRevisionId igual ao revisionId lido.
Deck novo, copiado da v2 de fintech depois de 13/12/2026, já nasce no padrão e não precisa deste script.
Processo: playbook "1. Revenue/Cases MOTIM/Playbook MOTIM de deck de cases.md", seções 6.8 e 12.
"""
import json,sys
sys.stdout.reconfigure(encoding='utf-8')
src,out=sys.argv[1],sys.argv[2]
d=json.load(open(src,encoding='utf-8'))
d=d.get('content',d)
TINTA={'opaqueColor':{'rgbColor':{'red':15/255,'green':15/255,'blue':15/255}}}
def txt(pe): return ''.join(e.get('textRun',{}).get('content','') for e in pe.get('shape',{}).get('text',{}).get('textElements',[]))
def fs(pe):
    for e in pe['shape']['text']['textElements']:
        if 'textRun' in e: return e['textRun'].get('style',{}).get('fontSize',{}).get('magnitude')
reqs=[];log=[]
for n,s in enumerate(d['slides'],1):
    pes=[p for p in s.get('pageElements',[]) if p.get('shape',{}).get('text')]
    alltxt=' '.join(txt(p) for p in pes)
    if 'O X DA QUESTÃO' not in alltxt or 'ESTRATÉGIA MOTIM' not in alltxt: continue
    nums=[p for p in pes if fs(p)==22]
    for nb in nums:
        ny=nb['transform']['translateY']; nx=nb['transform']['translateX']
        caps=[p for p in pes if p is not nb and abs(p['transform']['translateY']-ny)<20000 and p['transform']['translateX']>nx]
        for c in caps:
            t=c['transform']
            reqs.append({'updatePageElementTransform':{'objectId':c['objectId'],'applyMode':'ABSOLUTE','transform':{'scaleX':0.7528,'scaleY':t['scaleY'],'shearX':0,'shearY':0,'translateX':6364502,'translateY':t['translateY'],'unit':'EMU'}}})
            reqs.append({'updateTextStyle':{'objectId':c['objectId'],'textRange':{'type':'ALL'},'style':{'fontSize':{'magnitude':11,'unit':'PT'},'foregroundColor':TINTA},'fields':'fontSize,foregroundColor'}})
            log.append((n,s['objectId'],c['objectId'],txt(c)[:40].replace('\n','/')))
    for p in pes:
        if txt(p).startswith('›'):
            reqs.append({'updateParagraphStyle':{'objectId':p['objectId'],'textRange':{'type':'ALL'},'style':{'indentStart':{'magnitude':4.5,'unit':'PT'},'indentFirstLine':{'magnitude':-4.5,'unit':'PT'},'spaceBelow':{'magnitude':10,'unit':'PT'}},'fields':'indentStart,indentFirstLine,spaceBelow'}})
            log.append((n,s['objectId'],p['objectId'],'bullets'))
json.dump(reqs,open(out,'w',encoding='utf-8'),ensure_ascii=False)
for l in log: print(*l)
print(len(reqs),'requisições')
