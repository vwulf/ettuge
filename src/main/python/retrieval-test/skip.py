"""How many rows of a vector table could a search skip, and still be sure of its answer?

    python3 skip.py encode MODEL_DIR squad.parquet wikipedia.parquet OUT_DIR [ROWS]
    python3 skip.py measure OUT_DIR

`encode` makes MiniLM vectors, as lmproof-search does (256 tokens, mean, length one), of
SQuAD's passages and then paragraphs of the Simple English Wikipedia, and of 1,000 of
SQuAD's questions. MODEL_DIR has all-MiniLM-L6-v2's `model.onnx` and `tokenizer.json`.
Needs numpy, pyarrow, onnxruntime and tokenizers < 1.

`measure` keeps a small copy of each row and asks: with what the copy says, how large could
the row's dot product with the question be at most? A row whose largest possible score is
below the k-th best score need not be read. Every row at or above it must be, in any order,
so the share printed is the least that a search with that copy can read. All bounds but the
last always hold (Cauchy-Schwarz). The last is RaBitQ's, which holds with high probability.
"""
import sys
import numpy as np


def encode(model, squad, wiki, out, rows):
    import random
    import onnxruntime as ort
    import pyarrow.parquet as pq
    from tokenizers import Tokenizer
    table = pq.read_table(squad, columns=["question", "context"]).to_pydict()
    random.seed(1)
    questions = random.sample(sorted({q.strip() for q in table["question"]}), 1000)
    seen = dict.fromkeys(table["context"])
    pages = pq.read_table(wiki, columns=["text"]).column("text").to_pylist()
    random.shuffle(pages)
    for page in pages:
        if len(seen) >= rows:
            break
        seen.update(dict.fromkeys(p for p in page.split("\n") if 40 <= len(p.split()) <= 170))
    texts = list(seen)[:rows]
    tok = Tokenizer.from_file(model + "/tokenizer.json")
    tok.no_truncation()
    tok.no_padding()
    net = ort.InferenceSession(model + "/model.onnx")

    def run(ts):
        order = sorted(range(len(ts)), key=lambda i: len(ts[i]))
        vectors = np.zeros((len(ts), 384), np.float32)
        for a in range(0, len(ts), 32):
            at = order[a:a + 32]
            ids = [tok.encode(ts[i]).ids for i in at]
            ids = [x if len(x) <= 256 else x[:255] + [102] for x in ids]
            w = max(map(len, ids))
            mask = np.array([[1] * len(x) + [0] * (w - len(x)) for x in ids])
            ids = np.array([x + [0] * (w - len(x)) for x in ids])
            h = net.run(None, {"input_ids": ids, "attention_mask": mask, "token_type_ids": 0 * ids})[0]
            v = (h * mask[..., None]).sum(1)
            vectors[at] = v / np.linalg.norm(v, axis=1, keepdims=True)
        return vectors
    np.save(out + "/q.npy", run(questions))
    np.save(out + "/x.npy", run(texts))


def rounded(x, bits):
    """Each row in `bits` bits a number, times one number of its own that suits it best."""
    if bits == 1:
        return np.where(x >= 0, 1, -1).astype(np.float32)
    top = 2 ** (bits - 1) - 0.5
    best, err = None, None
    for share in (0.5, 0.6, 0.7, 0.8, 0.9, 1.0) if bits < 8 else (1.0,):
        step = share * np.abs(x).max(1, keepdims=True) / top
        c = np.clip(np.floor(x / step), -top - 0.5, top - 0.5) + 0.5
        # what is left of the row beside the direction of `c`
        e = 1 - ((x * c).sum(1) / np.linalg.norm(c, axis=1)) ** 2
        if best is None:
            best, err = c, e
        else:
            better = e < err
            best[better], err[better] = c[better], e[better]
    return best.astype(np.float32)


def beside(u, x, q):
    """`u` rows of length one, x = a u + rest. The rest can at best point where q's rest does."""
    a = (x * u).sum(1)
    qu = q @ u.T
    side = np.sqrt(np.maximum(0, 1 - a * a)) * np.sqrt(np.maximum(0, 1 - qu * qu))
    return a * qu, side, a, qu


def measure(folder):
    x_all, q = np.load(folder + "/x.npy"), np.load(folder + "/q.npy")[:200]
    rng = np.random.default_rng(1)
    x_all = x_all[rng.permutation(len(x_all))]
    turn = np.linalg.qr(rng.normal(size=(384, 384)))[0].astype(np.float32)
    slack = 1e-6  # these are 32-bit floats: never skip for a rounding error
    for n in [s for s in (10000, 100000) if s <= len(x_all)]:
        x = x_all[:n]
        s = q @ x.T
        order = -np.sort(-s, axis=1)
        ks = (1, 10, 100)
        tops = {k: order[:, k - 1:k] for k in ks}
        print(f"\n{n} rows, {len(q)} questions. Mean score of the best {tops[1].mean():.2f}, "
              f"10th {tops[10].mean():.2f}, 100th {tops[100].mean():.2f}, of all {s.mean():.2f}")
        print(f"{'copy':46}{'bytes':>6}" + "".join(f"{'best ' + str(k):>10}" for k in ks))

        def show(name, size, upper):
            assert (upper >= s - 1e-5).all() or "probability" in name, name
            shares = [(upper >= tops[k] - slack).mean() for k in ks]
            lost = ""
            if "probability" in name:
                lost = "   lost " + ", ".join(f"{((upper < tops[k] - slack) & (s >= tops[k])).sum() / (k * len(q)):.2%}" for k in ks)
            print(f"{name:46}{size:6}" + "".join(f"{v:10.2%}" for v in shares) + lost, flush=True)

        for bits in (1, 2, 3, 4, 5, 6, 8):
            c = rounded(x, bits)
            near, side, _, _ = beside(c / np.linalg.norm(c, axis=1, keepdims=True), x, q)
            show(f"{bits} bits a number", 48 * bits + 8, near + side)
        # The axes along which these rows differ most, from the rows themselves.
        axes = np.linalg.eigh(x.T @ x)[1][:, ::-1].astype(np.float32)
        px, pq = x @ axes, q @ axes
        for m in (64, 128, 192, 256):
            tail = np.linalg.norm(pq[:, m:], axis=1)[:, None] * np.linalg.norm(px[:, m:], axis=1)
            show(f"first {m} main axes in full, length of the rest", 2 * m + 2, pq[:, :m] @ px[:, :m].T + tail)
        for bits in (2, 4):
            # the rounding error's length in each of 8 groups of main axes
            c = rounded(px, bits)
            c = c * ((px * c).sum(1) / (c * c).sum(1))[:, None]
            rest, upper = px - c, pq @ c.T
            for g in np.split(np.arange(384), 8):
                upper = upper + np.linalg.norm(pq[:, g], axis=1)[:, None] * np.linalg.norm(rest[:, g], axis=1)
            show(f"{bits} bits on main axes, 8 error lengths", 48 * bits + 18, upper)
        # Groups of rows around a centre: only the angle to the centre is known.
        centres = x[rng.choice(n, int(n ** 0.5), replace=False)]
        for _ in range(10):
            home = np.concatenate([(b @ centres.T).argmax(1) for b in np.array_split(x, 20)])
            sums = np.zeros_like(centres)
            np.add.at(sums, home, x)
            size = np.linalg.norm(sums, axis=1, keepdims=True)
            centres = np.where(size > 0, sums / np.maximum(size, 1e-9), centres)
        home = np.concatenate([(b @ centres.T).argmax(1) for b in np.array_split(x, 20)])
        near, side, _, _ = beside(centres[home], x, q)
        show(f"{len(centres)} groups, angle to the centre", 4, near + side)
        # RaBitQ: signs after a random turn; the error is spread evenly, with high probability.
        c = np.sign(x @ turn) / np.float32(384 ** 0.5)
        near, side, a, qu = beside(c, x @ turn, q @ turn)
        width = np.sqrt((1 - a * a) / (a * a)) * 1.9 / 383 ** 0.5
        show("1 bit, RaBitQ, with high probability", 56, qu / a + width)


if __name__ == "__main__":
    if sys.argv[1] == "encode":
        encode(*sys.argv[2:6], int(sys.argv[6]) if len(sys.argv) > 6 else 100000)
    else:
        measure(sys.argv[2])
