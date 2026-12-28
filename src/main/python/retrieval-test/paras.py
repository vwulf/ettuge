"""Plain-text paragraphs (45 to 170 words) of a page of the site, with links, tags and code removed."""
import re,sys
def paras(path):
    t=open(path).read()
    t=re.sub(r'\A---.*?\n---\n','',t,flags=re.S); t=re.sub(r'```.*?```','',t,flags=re.S); t=re.sub(r'<[^>]+>','',t)
    out=[]
    for p in re.split(r'\n\s*\n',t):
        p=re.sub(r'\[([^\]]*)\]\([^)]*\)',r'\1',p); p=re.sub(r'[*`]','',p); p=' '.join(p.split())
        n=len(p.split())
        if 45<=n<=170 and not p.startswith(('|','#','-','{','>')) and '$$' not in p and '\\(' not in p: out.append(p)
    return out
if __name__=="__main__":
    for f in sys.argv[1:]:
        print("=====",f)
        for i,p in enumerate(paras(f)): print(f"[{i}] {p}")
