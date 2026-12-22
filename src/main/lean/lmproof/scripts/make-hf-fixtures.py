"""Record what Hugging Face's own code computes for SmolLM2-135M, for Lean to
match. Run by hand after scripts/fetch-smollm2.sh:

    python3 -I scripts/make-hf-fixtures.py tokens   # test/smollm2-tokens.json  (needs tokenizers)
    python3 -I scripts/make-hf-fixtures.py files OUT.json FILE...  # ids of whole files, for
                                                    # lmproof-hf-tok's by-hand check

Made with tokenizers 0.23.3, transformers 5.27.1, torch 2.16.0.
"""
import json, sys

TEXTS = [
    "Hello world",
    "The Lean stack: effects to tensors, proved and tested.",
    "it's 2026, I'll   go!\n\n  x",
    "  leading and trailing spaces  ",
    "tabs\tand\r\nwindows newlines\n\n\n",
    "Numbers: 3.14159, 1,000,000 and 42nd; ½ and ೬೭.",
    "ಕನ್ನಡ ನುಡಿ: ಎಲ್ಲರ ಕನ್ನಡ. Eke romanisation: kannaDa nuDi.",
    "日本語のテキスト、そして emoji 🙂🚀 and accents: café, naïve, Ærøskøbing.",
    "def f(x):\n    return x ** 2  # square\n",
    "theorem decode_encode (t : Tokenizer) : t.decode (t.encode s) = s := by simp",
    "<|endoftext|>Special tokens <|im_start|>user\nhi<|im_end|> inside text.",
    "CAPS and MiXeD case, don't won't they're we've I'm he'd she'll 'quoted'",
    "'s 't 're 've 'm 'll 'd ''s",
    "a" * 50 + " " + "ab" * 20,
    "",
    " ",
    "\n",
    "Ünïcödé ŵŏŕđš — dashes – and “quotes” … ellipsis",
    "x\u00a0y\u2003z\u3000w",
    "मराठी और हिन्दी, தமிழ், తెలుగు, മലയാളം",
]

def tokens():
    from tokenizers import Tokenizer
    t = Tokenizer.from_file(".lake/smollm2/tokenizer.json")
    out = [{"text": s, "ids": t.encode(s).ids} for s in TEXTS]
    with open("test/smollm2-tokens.json", "w") as f:
        json.dump(out, f, ensure_ascii=False, indent=0)
        f.write("\n")

def files(out_path, *paths):
    from tokenizers import Tokenizer
    t = Tokenizer.from_file(".lake/smollm2/tokenizer.json")
    out = []
    for p in paths:
        s = open(p, encoding="utf-8").read()
        out.append({"text": s, "ids": t.encode(s).ids, "name": p})
    with open(out_path, "w") as f:
        json.dump(out, f, ensure_ascii=False)

if __name__ == "__main__":
    {"tokens": tokens, "files": files}[sys.argv[1]](*sys.argv[2:])
