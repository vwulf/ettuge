# lmproof-kv: Serving a Small Model

*Jan 1, 2027 · Vishwas*

> A component of [The Lean Stack](../Essays/lean-stack). The paper is [Serving a Small Language Model from Lean](lmproof-kv-paper.pdf) (PDF, draft; [LaTeX source](https://github.com/vwulf/ettuge/tree/master/src/main/tex/lmproof-kv-paper)). The code is in [`lmproof-kv`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/lmproof-kv), [`servesim`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/servesim).

lmproof-kv is the server around [lmproof](lmproof)'s decoder. Its parts can be swapped: a KV cache on disk, long prompts read in pieces, speculative decoding, and a paged engine that runs many requests in one bounded memory. Its files, cache, threads and batching loop are [Ele](ele-effects)'s.

## What is proved {#proved}

Each of these changes no token, for any weights and any prompt:

- decoding from a store of blocks with every block loaded;
- reading a prompt in pieces;
- greedy speculative decoding. With sampling, every output keeps exactly its probability;
- the paged engine, which gives each request what it would get alone, and finishes all of them.

## What is tested {#tested}

What saves time is measured, on SmolLM2 with 135 million to 1.7 billion parameters: how long decoding waits for a disk, how pieces shorten the wait that a long prompt causes, when a drafting model pays, and how much sharing beginnings saves.

## Related pages {#related}

- [Serving a Small Model from Lean](serving-from-lean): the article, with the measurements.
- [Small Models in Lean](../Essays/small-models): the thread it belongs to.
- [The Ledger](lean-ledger): every claim of the package, marked proved, tested, trusted or open.
