#!/usr/bin/env python3
"""What the training runs found on the held-out holes, from the same view of the file, in the form score.py reads.

  earlier.py VERDICTS.jsonl.gz ... > FILE

Plain Qwen had 4 tries there and the trained models 8, the first of them always the likeliest answer, without chance.
"""
import json, sys
from forms import HERE  # noqa: F401, it makes `plan` known
from plan import read

for f in sys.argv[1:]:
    for v in read(f):
        name, part, view = v["by_"].split("#")[0].split("/")
        if part == "scored" and view == "file":
            print(json.dumps({"by_": f"{name}|continue|{v['id']}|{v['by_'].split('#')[1]}", "ok": v["ok"] in (True, "True", "true")}))
