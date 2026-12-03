import json, re, sys
src, out = sys.argv[1], sys.argv[2]
txt = open(src).read()
parts = re.split(r'^### \*\*(Slide \d+[A-Z]?|A\d+)\. (.*?)\*\*\s*$', txt, flags=re.M)
slides = []
for i in range(1, len(parts), 3):
    sid, title, body = parts[i], parts[i+1], parts[i+2]
    # corta no próximo cabeçalho de nível ## (fim do corpo)
    body = re.split(r'^## ', body, flags=re.M)[0]
    sec = {'tela': [], 'fala': [], 'fonte': []}; cur = None
    for line in body.split('\n'):
        s = line.strip()
        if s == '**Na tela**': cur = 'tela'; continue
        if s == '**Fala**': cur = 'fala'; continue
        if s == '**Fonte**': cur = 'fonte'; continue
        if cur: sec[cur].append(line)
    if not any(sec.values()):
        sec['tela'] = [l for l in body.split('\n')]
    slides.append({'id': sid, 'title': title.strip(), 'tela': '\n'.join(sec['tela']).strip(),
                   'fala': '\n'.join(sec['fala']).strip(), 'fonte': '\n'.join(sec['fonte']).strip()})
json.dump(slides, open(out, 'w'), ensure_ascii=False, indent=1)
print(len(slides))
