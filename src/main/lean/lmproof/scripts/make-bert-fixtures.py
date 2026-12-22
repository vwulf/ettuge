"""Record what Hugging Face's BertForMaskedLM computes for BERT-Tiny
(google/bert_uncased_L-2_H-128_A-2, Apache 2.0), for Lean to match. Run by
hand after scripts/fetch-berttiny.sh:

    python3 -I scripts/make-bert-fixtures.py   # test/berttiny.safetensors

Records, in float64: for the masked-LM prompt, its ids, the last hidden
states, the logits at a fixed set of vocabulary entries (the first 256 and
every position's top 20) and each position's log-sum-exp, and the top 5 at
the mask; the ids of a few more sentences (for the WordPiece tokenizer); and
`erf` and the erf GELU on a grid (Lean has no `erf` in its core).

BERT in Hugging Face has no float32 casts, so loading in float64 is a float64
run throughout (eager attention).

Made with transformers 5.27.1, torch 2.16.0.
"""
import numpy as np
import torch
from safetensors.numpy import save_file
from transformers import BertForMaskedLM, BertTokenizer

DIR = ".lake/berttiny"
PROMPT = "The capital of France is [MASK]."
SENTENCES = [
    "The Lean theorem prover is a programming language and a proof assistant.",
    "Hello, world! Isn't tokenization fun? (It's 2026.)",
    "unaffable wordpiece splits: transformers, embeddings & attention-heads",
    "A   lot\tof\nwhitespace...   and #hashtags @mentions $100 50% {braces} [brackets] ~tilde",
]


def main():
    tok = BertTokenizer(f"{DIR}/vocab.txt", do_lower_case=True)
    model = BertForMaskedLM.from_pretrained(DIR, dtype=torch.float64, attn_implementation="eager").eval()
    ids = torch.tensor([tok.encode(PROMPT)])
    with torch.no_grad():
        out = model(ids, output_hidden_states=True)
    l = out.logits[0]
    mpos = ids[0].tolist().index(tok.mask_token_id)
    cols = sorted(set(range(256)) | set(torch.topk(l, 20, dim=-1).indices.flatten().tolist()))
    top5 = torch.topk(l[mpos], 5).indices
    sent = [tok.encode(s) for s in SENTENCES]
    flat = [t for s in sent for t in s]
    lens = [len(s) for s in sent]
    grid = torch.linspace(-8, 8, 4001, dtype=torch.float64)
    res = {
        "ids": ids[0].numpy().astype(np.float64),
        "hidden": out.hidden_states[-1][0].numpy(),
        "cols": np.array(cols, dtype=np.float64),
        "logits": l[:, cols].numpy(),
        "lse": torch.logsumexp(l, -1).numpy(),
        "top5": top5.numpy().astype(np.float64),
        "sentence_ids": np.array(flat, dtype=np.float64),
        "sentence_lens": np.array(lens, dtype=np.float64),
        "grid": grid.numpy(),
        "erf": torch.special.erf(grid).numpy(),
        "gelu": torch.nn.functional.gelu(grid).numpy(),
    }
    print("ids", ids[0].tolist(), "| mask top 5", tok.convert_ids_to_tokens(top5.tolist()))
    save_file({k: np.ascontiguousarray(v) for k, v in res.items()}, "test/berttiny.safetensors",
              metadata={"made_by": "transformers 5.27.1, torch 2.16.0",
                        "revision": "30b0a37ccaaa32f332884b96992754e246e48c5f"})


if __name__ == "__main__":
    main()
