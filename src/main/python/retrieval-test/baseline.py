"""What needs no model: does the answer lie in a random stretch of 32 tokens of the right
passage, or in its sentence that shares the most words with the question?

    python3 baseline.py MODEL_DIR        # only the tokenizer is used
"""
import json
import re
import sys

from transformers import AutoTokenizer

from score import contains, norm

STOP = set("""what which who whom whose when where how many much on is are was were do does did of in to for
from by with and or that this it its as at be have has had""".split())
tok = AutoTokenizer.from_pretrained(sys.argv[1])
items = json.load(open("items.json"))
for s in ("squad", "ettuge", "ettuge-reworded"):
    mine = [i for i in items if i["set"] == s]
    stretch = sentence = short = 0
    for i in mine:
        ids = tok(i["right"]).input_ids
        starts = range(max(1, len(ids) - 31))
        stretch += sum(contains(tok.decode(ids[k:k + 32]), i["answers"]) for k in starts) / len(starts)
        words = set(norm(i["question"]).split()) - STOP
        best = max(re.split(r"(?<=[.!?;:]) +", i["right"]), key=lambda x: len(words & set(norm(x).split())))
        sentence += contains(best, i["answers"])
        short += contains(tok.decode(tok(best).input_ids[:32]), i["answers"])
    n = len(mine)
    print(f"{s:16} random stretch {stretch / n:.0%}  best sentence {sentence / n:.0%}  its first 32 tokens {short / n:.0%}")
