import re,unicodedata,collections
def norm(s):
    s=unicodedata.normalize('NFKD',s); s=''.join(c for c in s if not unicodedata.combining(c)).lower()
    s=re.sub(r"[^\w\s]",' ',s); s=re.sub(r'\b(a|an|the)\b',' ',s); return ' '.join(s.split())
def contains(text,answers):
    t=f" {norm(text)} "; return any(f" {norm(a)} " in t for a in answers if norm(a))
def f1(text,answers):
    p=norm(text).split(); best=0
    for a in answers:
        g=norm(a).split(); c=sum((collections.Counter(p)&collections.Counter(g)).values())
        if c: best=max(best,2*c/(len(p)+len(g)))
    return best
