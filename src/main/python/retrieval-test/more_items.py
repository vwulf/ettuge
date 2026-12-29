"""200 more SQuAD questions (none of items.json's) and 200 TriviaQA ones -> extra.json"""
import collections,json,random,sys
import pyarrow.parquet as pq
from score import norm,contains
R=random.Random(7)
old={i["question"] for i in json.load(open("items.json"))}
by=collections.defaultdict(list)
for r in pq.read_table("squad.parquet").to_pylist():
    a=sorted(set(r["answers"]["text"]))
    if 40<=len(r["context"].split())<=200 and min(len(norm(x).split()) for x in a) in (1,2,3) and r["question"] not in old and not contains(r["question"],a):
        by[r["title"]].append((r["question"],a,r["context"]))
ts=sorted(by)
for t in ts:R.shuffle(by[t])
out=[]
for i in range(200):
    q,a,c=by[ts[i%len(ts)]][i//len(ts)]
    out.append(dict(id=f"tune-{i}",set="tune",question=q,answers=a,right=c))
rows=[r for r in pq.read_table("trivia.parquet").to_pylist() if len(r["question"].split())<=25]
R.shuffle(rows); seen=set(); k=0
for r in rows:
    if k==200:break
    a=sorted(set(r["answer"]["aliases"]+[r["answer"]["value"]]))
    if r["question"] in seen or contains(r["question"],a):continue
    seen.add(r["question"]); out.append(dict(id=f"trivia-{k}",set="trivia-tune" if k<100 else "trivia",question=r["question"].strip(),answers=a,right=None)); k+=1
json.dump(out,open("extra.json","w"),ensure_ascii=False,indent=1)
qs=lambda f:[dict(id=o["id"],question=o["question"]) for o in out if f(o)]
json.dump(qs(lambda o:o["set"] in("tune","trivia-tune")),open("../q-extra-squad.json","w"),ensure_ascii=False)
json.dump(qs(lambda o:o["set"]=="trivia"),open("../q-extra-ettuge.json","w"),ensure_ascii=False)
for o in out[:3]+out[200:210]:print(o["question"],o["answers"][:4])
