"""Does it help to have a small model reword a question before the search?

    python3 reword.py ask MODEL_DIR QUESTIONS.json WORDS.jsonl         # [{"id", "question"}, …]
    python3 reword.py read ENCODER_DIR JUDGE_DIR READER_DIR STORE WORDS.jsonl READ.json
    python3 reword.py compare STORE READ.json

`ask` has the model write each question in other words (`para`), guess a sentence that answers it
(`guess`) and list words that an answering text may have (`words`). `read` searches STORE (made by
`lmproof-search index`) with the question alone and with each of these beside it, joined by rank,
and scores what is found with both readers. Its two searches are lmproof-search's, written again
here: on the 79 reworded tuning questions the 20 passages found are the same. `compare` shows, for
the best 20 (and 40 of the question alone), what `reply` would cite from a score of 5.
"""
import json
import math
import random
import struct
import sys
import unicodedata
from collections import Counter

WAYS = {
    "para": "Write this question again in different words. Use other words for as many of its words as you can, "
            "and reply with the question only.\n\nQuestion: {}",
    "guess": "Write one sentence, as in an encyclopedia, that answers this question. If you are not sure, guess."
             "\n\nQuestion: {}",
    "words": "List ten words or names that a text answering this question probably contains, separated by commas. "
             "Do not repeat words of the question.\n\nQuestion: {}"}


def passages(store):
    # Ele.Records: magic, count, where the places are; the records; the places. A record is a
    # passage: how long its page's name is, the name, the text.
    b = open(f"{store}/passages.ele", "rb").read()
    count, table = struct.unpack_from("<QQ", b, 8)
    at = struct.unpack_from(f"<{count + 1}Q", b, table)
    return [b[a + 8 + struct.unpack_from("<Q", b, a)[0]:e].decode() for a, e in zip(at, at[1:])]


def ask(model, questions, out):
    import torch
    from transformers import AutoModelForCausalLM, AutoTokenizer
    tok = AutoTokenizer.from_pretrained(model)
    tok.padding_side = "left"
    net = AutoModelForCausalLM.from_pretrained(model, dtype=torch.bfloat16).eval()
    qs = json.load(open(questions))
    with torch.inference_mode(), open(out, "w") as f:
        for way, prompt in WAYS.items():
            for a in range(0, len(qs), 32):
                b = qs[a:a + 32]
                texts = [tok.apply_chat_template([dict(role="user", content=prompt.format(q["question"]))],
                                                 tokenize=False, add_generation_prompt=True) for q in b]
                x = tok(texts, return_tensors="pt", padding=True, add_special_tokens=False)
                y = net.generate(**x, max_new_tokens=48, do_sample=False, pad_token_id=tok.eos_token_id)
                for q, o in zip(b, y):
                    said = tok.decode(o[x.input_ids.shape[1]:], skip_special_tokens=True).strip()
                    f.write(json.dumps(dict(id=q["id"], way=way, q=q["question"], out=said), ensure_ascii=False) + "\n")


def words(t):
    t = "".join(c for c in unicodedata.normalize("NFD", t.lower()) if unicodedata.category(c) != "Mn")
    t = "".join(c if c.isalnum() or c == "_" else " " for c in t)
    return [w for w in t.split() if w not in ("a", "an", "the")]


def by_words(texts):
    """BM25 as in Ele.Keywords."""
    lengths, holds = [], {}
    for i, t in enumerate(texts):
        tf = Counter(words(t))
        lengths.append(sum(tf.values()))
        for w, c in tf.items():
            holds.setdefault(w, []).append((i, c))
    n, mean = len(texts), sum(lengths) / len(texts)

    def search(q, k=100):
        s = [0.0] * n
        for w in set(words(q)):
            df = len(holds.get(w, []))
            worth = math.log(1 + (n - df + .5) / (df + .5))
            for i, c in holds.get(w, []):
                s[i] += worth * c * 2.2 / (c + 1.2 * (.25 + .75 * lengths[i] / mean))
        return sorted(range(n), key=lambda i: (-round(s[i] * 1e6), i))[:k]
    return search


def fuse(lists, k):
    s = Counter()
    for one in lists:
        for place, i in enumerate(one):
            s[i] += 1 / (61 + place)
    return sorted(s, key=lambda i: (-s[i], i))[:k]


def read(encoder, judge, reader, store, said, out):
    import torch
    from transformers import (AutoModel, AutoModelForQuestionAnswering, AutoModelForSequenceClassification,
                              AutoTokenizer)
    texts = passages(store)
    tok, net = AutoTokenizer.from_pretrained(encoder), AutoModel.from_pretrained(encoder).eval()

    def embed(ts):
        e, order = torch.empty(len(ts), 384), sorted(range(len(ts)), key=lambda i: len(ts[i]))
        for a in range(0, len(ts), 64):
            b = order[a:a + 64]
            x = tok([ts[i] for i in b], padding=True, truncation=True, max_length=256, return_tensors="pt")
            m = x["attention_mask"][..., None]
            e[b] = torch.nn.functional.normalize((net(**x).last_hidden_state * m).sum(1) / m.sum(1), dim=1)
        return e

    qs, ways = {}, {}
    for r in map(json.loads, open(said)):
        qs[r["id"]] = r["q"]
        ways.setdefault(r["way"], {})[r["id"]] = r["out"]
    keyword = by_words(texts)
    with torch.inference_mode():
        table = embed(texts)

        def both(ts):
            e = embed(list(ts.values()))
            return {i: [keyword(t), (table @ v).topk(100).indices.tolist()] for (i, t), v in zip(ts.items(), e)}
        plain, more = both(qs), {w: both(ts) for w, ts in ways.items()}
        rows, jobs = [], []
        for i in qs:
            pools = {"q": fuse(plain[i], 20), "q40": fuse(plain[i], 40)}
            pools |= {w: fuse(plain[i] + more[w][i], 20) for w in ways}
            pools["all"] = fuse(plain[i] + [one for w in ways for one in more[w][i]], 20)
            rows.append(dict(id=i, pools=pools, scores={}))
            jobs += [(len(rows) - 1, p) for p in {p for ps in pools.values() for p in ps}]
        jobs.sort(key=lambda j: len(texts[j[1]]))
        tok = AutoTokenizer.from_pretrained(judge)
        first = AutoModelForSequenceClassification.from_pretrained(judge).eval()
        second = AutoModelForQuestionAnswering.from_pretrained(reader).eval()  # the same vocabulary
        with torch.autocast("cpu", dtype=torch.bfloat16):
            for a in range(0, len(jobs), 64):
                b = jobs[a:a + 64]
                x = tok([qs[rows[r]["id"]] for r, _ in b], [texts[p] for _, p in b], padding=True,
                        truncation="only_second", max_length=512, return_tensors="pt")
                score, o = first(**x).logits.float()[:, 0], second(**x)
                s, e = o.start_logits.float(), o.end_logits.float()
                none, n = s[:, 0] + e[:, 0], s.shape[1]
                outside = torch.tensor([[t != 1 for t in x.encodings[k].sequence_ids] for k in range(len(b))])
                s, e = s.masked_fill(outside, -1e9), e.masked_fill(outside, -1e9)
                spans = (s[:, :, None] + e[:, None]).masked_fill(~torch.ones(n, n, dtype=bool).triu().tril(20), -1e9)
                margin = spans.flatten(1).max(1).values - none
                for (r, p), u, v in zip(b, score.tolist(), margin.tolist()):
                    rows[r]["scores"][p] = (round(u, 3), round(v, 3))
    json.dump(rows, open(out, "w"))


def compare(store, path):
    from score import contains
    items = {i["id"]: i for f in ("items.json", "extra.json") for i in json.load(open(f))}
    texts, sets, rnd = passages(store), {}, random.Random(1)
    for r in json.load(open(path)):
        i = items[r["id"].removesuffix("-r")]
        sets.setdefault((i.get("set") or "tune") + ("-reworded" if r["id"].endswith("-r") else ""), []).append((r, i))
    for name, rows in sets.items():
        print(name, len(rows))
        got = {}
        for pool in rows[0][0]["pools"]:
            res = []
            for r, i in rows:
                s = {int(p): v for p, v in r["scores"].items()}

                def best(ps):
                    ps = sorted(ps, key=lambda p: -s[p][0])[:5]
                    return max((s[p][0] + .25 * s[p][1], p) for p in ps)
                ps = r["pools"][pool]
                (a, p), (b, q) = best(ps), best([p for p in ps if texts[p] != i["right"]])
                res.append((any(texts[p] == i["right"] for p in ps), texts[p] == i["right"],
                            a >= 5 and contains(texts[p], i["answers"]), b >= 5 and not contains(texts[q], i["answers"])))
            got[pool] = res
            line = "  ".join(f"{n} {sum(x[k] for x in res) / len(res):4.0%}" for k, n in
                             enumerate(("found", "first", "right one cited", "cites when taken out")))
            d = [x[0] - y[0] for x, y in zip(res, got["q"])]
            m = sorted(sum(rnd.choices(d, k=len(d))) / len(d) for _ in range(2000))
            print(f"  {pool:6} {line}  found, against q: {m[50]:+.0%} to {m[1949]:+.0%}")


dict(ask=ask, read=read, compare=compare)[sys.argv[1]](*sys.argv[2:])
