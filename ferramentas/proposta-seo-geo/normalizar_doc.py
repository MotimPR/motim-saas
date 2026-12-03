import json,re,sys
t=json.load(open(sys.argv[1]))['fileContent']
out=[]
for line in t.split('\n'):
    s=line.strip()
    if re.fullmatch(r'\|(\s*:?-+:?\s*\|)+',s): continue
    if re.fullmatch(r'\|(\s*\|)+',s): continue
    line=re.sub(r'\\([\[\]\*_#>~`|\-\.!+&])',r'\1',line)
    line=re.sub(r'\\+([\[\]\*])',r'\1',line)
    if line.strip(): out.append(line.rstrip())
open(sys.argv[2],'w').write('\n'.join(out))
