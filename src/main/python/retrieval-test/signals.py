"""signals.py MODEL OUT SETS [--limit N]: what a model says and how sure it is.
kinds: none (closed book), know (yes/no: do you know), and for each passage list ('fit', and 'gone' =
the same without the right passage) the first one: ans, may (may decline), yn (does it answer?)"""
import json,sys,time,math,torch
from transformers import AutoModelForCausalLM,AutoTokenizer
path,out,sets=sys.argv[1:4]; sets=sets.split(",")
items=[i for i in json.load(open("items.json"))+json.load(open("extra.json")) if i["set"] in sets]
if "--half" in sys.argv: items=items[::2]
found={}
for f in("again-ettuge","again-squad","found-x-squad","found-x-ettuge"):
    try:
        for l in open(f+".jsonl"):
            r=json.loads(l); found[r["id"]]=r
    except FileNotFoundError:pass
tok=AutoTokenizer.from_pretrained(path); tok.padding_side="left"
model=AutoModelForCausalLM.from_pretrained(path,dtype=torch.bfloat16).eval()
Y=[tok.encode(w,add_special_tokens=False)[0] for w in("yes","Yes")]; N=[tok.encode(w,add_special_tokens=False)[0] for w in("no","No")]
def T(kind,q,p):
    Q=f"Question: {q}"
    return {"none":f"Answer the question in a few words.\n\n{Q}",
     "know":f"{Q}\n\nDo you know the answer to this question for certain? Reply yes or no.",
     "ans":f"Answer the question in a few words, using the text below.\n\n{p}\n\n{Q}",
     "may":f"Answer the question in a few words, using the text below. If the text does not answer it, reply \"not in the text\".\n\n{p}\n\n{Q}",
     "yn":f"{p}\n\n{Q}\n\nDoes the text above answer the question? Reply yes or no."}[kind]
jobs=[]
for i in items:
    q=i["question"]
    for k in("none","know"):jobs.append((i["id"],k,"",T(k,q,None)))
    L=found[i["id"]]["reread"]; tops={"fit":L[0],"gone":[p for p in L if p!=i["right"]][0]}
    if i["right"] is None or tops["fit"]==tops["gone"]:tops.pop("gone")
    for w,p in tops.items():
        for k in("ans","may","yn"):jobs.append((i["id"],k,w,T(k,q,p)))
import os
done={(r["id"],r["kind"],r["where"]) for r in map(json.loads,open(out))} if os.path.exists(out) else set()
jobs=[j for j in jobs if j[:3] not in done]
render=lambda t:tok.apply_chat_template([dict(role="user",content=t)],tokenize=False,add_generation_prompt=True)
t0=time.time()
with torch.inference_mode(),open(out,"a") as f:
    for gen in(False,True):
        js=sorted([j for j in jobs if (j[1] in("know","yn"))!=gen],key=lambda j:len(j[3]))
        a=0
        while a<len(js):
            k=max(1,min(16,12000//len(js[min(a+15,len(js)-1)][3]))); b=js[a:a+k]; a+=k; x=tok([render(j[3]) for j in b],return_tensors="pt",padding=True,add_special_tokens=False)
            if not gen:
                lp=model(**x,logits_to_keep=1).logits[:,-1].float().softmax(-1)
                for j,p in zip(b,lp):
                    y,n=p[Y].sum().item(),p[N].sum().item(); f.write(json.dumps(dict(id=j[0],kind=j[1],where=j[2],yes=y/(y+n+1e-9),mass=y+n))+"\n")
            else:
                g=model.generate(**x,max_new_tokens=32,do_sample=False,repetition_penalty=1.0,pad_token_id=tok.pad_token_id,output_logits=True,return_dict_in_generate=True)
                L=x.input_ids.shape[1]; lp=torch.stack(g.logits,1).float().log_softmax(-1); o=g.sequences[:,L:]
                s=lp.gather(-1,o[...,None])[...,0]
                for r,j in enumerate(b):
                    ids=o[r].tolist(); e=ids.index(tok.eos_token_id)+1 if tok.eos_token_id in ids else len(ids)
                    f.write(json.dumps(dict(id=j[0],kind=j[1],where=j[2],out=tok.decode(ids[:e],skip_special_tokens=True),lp=[round(v,3) for v in s[r,:e].tolist()]),ensure_ascii=False)+"\n")
            f.flush()
print(out,len(jobs),round(time.time()-t0),"s")
