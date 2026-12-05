import unicodedata, re
M = {}
for d,cs in enumerate([['ñ','n'],['k','ṭ','p','y'],['kh','ṭh','ph','r'],['g','ḍ','b','l'],['gh','ḍh','bh','v'],['ṅ','ṇ','m','ś'],['c','t','ṣ'],['ch','th','s'],['j','d','h'],['jh','dh','ḷ']]):
    for c in cs: M[c]=d
CONS = sorted(M, key=len, reverse=True) + ['kṣ']  # kṣ handled as k+ṣ
VOW = sorted(['a','ā','i','ī','u','ū','ṛ','ṝ','e','ai','o','au'], key=len, reverse=True)
def norm(s):
    s = unicodedata.normalize('NFC', s.lower())
    s = s.replace('ṁ','ṃ').replace('r̥','ṛ').replace('ō','o').replace('ē','e').replace('ḻ','ḷ').replace('l̥','ḷ')
    s = re.sub(r"[\s\-’'ʼ·/|.,;:]", '', s)
    return s
def syllables(s):
    s = norm(s); i=0; out=[]; cl=[]
    while i < len(s):
        # 'ai','au' vowels must be checked before consonants? vowels start with a vowel letter, consonants don't overlap
        for v in VOW:
            if s.startswith(v,i):
                out.append((cl, v)); cl=[]; i+=len(v); break
        else:
            for c in CONS:
                if s.startswith(c,i) and c!='kṣ':
                    cl.append(c); i+=len(c); break
            else:
                if s[i] in 'ṃḥ': i+=1; continue
                raise ValueError(f'unknown char {s[i]!r} in {s!r}')
    return out  # trailing consonants without vowel dropped
def digits(s):
    return [M[cl[-1]] if cl else 0 for cl,v in syllables(s)]
def decode(s, ltr=False, first=None):
    d = digits(s)
    if first: d = d[:first]
    return ''.join(map(str, d if ltr else d[::-1]))
if __name__=='__main__':
    import sys
    for a in sys.argv[1:]: print(a, decode(a))
