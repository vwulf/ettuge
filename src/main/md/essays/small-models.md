# Small Models in Lean

*Started Dec 29, 2026 · Vishwas*

A language model with a hundred million to a few billion parameters runs on a laptop, but it knows few facts, reasons badly, and is slow without the tricks that large servers use. This thread asks how far one can be taken when everything around it is written in Lean: the server that runs it, the search that hands it the right page, and the problems it could be trained and judged on.

[The Lean Stack](lean-stack) built the parts: an effect system, a model pipeline and the backends. This thread puts them to use on real models, mostly SmolLM2 at 135M, 360M and 1.7B parameters, all of them on a CPU.

One habit runs through all three pieces. Each claim is sorted into *proved* or *measured*. That a trick changes no token, or that a quotation stands in its source, is a theorem about the code that runs. That a trick saves time, or that a search finds the right page, is a measurement, with its limits stated.

## Read in this order

1. [**Serving a Small Model from Lean**](../FP/serving-from-lean): a cache on disk, long prompts read in pieces, guessing ahead, and one memory shared by many requests. Each is proved to change no token, then timed. The paper is [Serving a Small Language Model from Lean](../FP/lmproof-kv-paper.pdf) (PDF, draft).
2. [**Look It Up, or Say Nothing Fits**](../FP/lookup-with-a-source): handed the right passage, a 1.7B model goes from answering 5 to 12% of questions to 77 to 87%. How to find that passage, also among a million others, and how to answer with a source or not at all. The paper is [Look It Up, or Say That Nothing Fits](../FP/lookup-paper.pdf) (PDF, draft).
3. [**Holes: `sorry` Problems from Our Own Proofs**](../FP/sorry-problems): 6,571 problems cut from the stack's own theorems, a judge that a wrong proof cannot pass, and how eleven open models score before any training.

## Papers

- [Serving a Small Language Model from Lean](../FP/lmproof-kv-paper.pdf) (PDF, draft): the serving work in full, each theorem linked to its line of Lean.
- [Look It Up, or Say That Nothing Fits](../FP/lookup-paper.pdf) (PDF, draft): the lookup in full, with what is proved about it, every table, and what did not help.
- [The Models of lmproof](../FP/lmproof-paper.pdf) (PDF, draft): the decoder underneath, and the eleven other architectures. Sections on LastKV, which keeps one layer's cache for the past, and on decoding from the compressed cache of latent attention are new.
- [Ele](../FP/ele-paper.pdf) and [EleAi](../FP/eleai-paper.pdf) (PDFs, draft): what this work needed from the effect system, such as files read at a position, the batching loop, exact search and containers, and the lookup that cannot cite without a proof.
- [Paxos Told to Small Language Models](../FP/paxos-paper.pdf) (PDF, draft): twelve small models that have to agree, a guard with a proof, and a test of whether they use what they are told.

## What is next

- A better reader. When a question is put in other words than its passage, the lookup still declines most of the time, even with two readers.
- Training a small model on the `sorry` problems, and seeing whether it beats a fixed list of tactics with a larger model behind it.
- A GPU. All the times in this thread are from CPUs.

## Where this thread meets the others

- [The Lean Stack](lean-stack) has the pieces this is built from, and [the Ledger](../FP/lean-ledger) lists what they prove, test and trust. Its [glossary](../FP/lean-stack-glossary) explains the words used here, and its [history of experiments](../FP/lean-stack-experiments) has every run of this thread in order.
- [No Magic](no-magic) explains why a proof checked by Lean can be trusted, which is what makes the judge of the `sorry` problems possible.
- [Effects and LLM Systems](../FP/bucket-effects-llm) collects the wider reading on language models as programs.
