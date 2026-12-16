# The Lean Stack: Effects to Tensors

*Started Dec 15, 2026 · Vishwas · work in progress*

This thread asks whether Lean can be the language for whole applications as well as for proofs: an effect system, the programs written on it, and eventually neural networks and the kernels they run on. The thesis is the same as in [No Magic](no-magic), but the target changes. The laws of the stack are checked by the compiler that builds it, and C, C++, Rust or CUDA are used only where performance needs them.

Some of the pieces below are written and some are only planned. Entries marked *(work in progress)* or *(planned)* are not written yet.

## Read in this order

1. [**Effects, Provably: Ele, an Application Stack in Lean**](../FP/ele-effects) *(work in progress)*: the hub for Ele, which has row-typed effect handlers, fibers, channels and resource safety, with the laws proved. The paper is [Ele: Extensible Lean Effects](../FP/ele-paper.pdf) (PDF, draft).
2. **EleTts, a podcast voiced from Lean**: the first application built on Ele. `lake exe ele-tts script.txt out.wav` turns a script with any number of speakers into one WAV file through Gemini TTS, and it proves that every request holds at most two speakers. It voiced the [In Lean we trust](https://open.spotify.com/episode/2RK6ealjXxwpuaVa4Mf4gd) episode. The code is in [`src/main/lean/ele/EleTts`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/ele/EleTts).
3. [**ProofFormer: Funcformer in Lean**](../FP/funcformer-paper.pdf) *(paper, PDF, draft)*: ProofFormer is a port to Lean of Laakkonen's *Generalized Transformers from Applicative Functors*, written up for self-study. One transformer block runs on vectors, trees, probability distributions and Chebyshev functions, and it is proved equivariant under permutation. The same block also runs as a tensor program on dense backends, with trees and Chebyshev functions lowered onto them, and trains on CPU with a Lean autodiff tape. The code is in [`src/main/lean/proofformer`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/proofformer).
4. **torchproof, a practical Lean torch** *(work in progress)*: a binding to libtorch over the tch-rs C shim, aimed at training and pretrained weights rather than at proofs, so that ProofFormer models can be trained. The code is in [`src/main/lean/torchproof`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/torchproof). TorchLean is the verified alternative.
5. **kyo-lambda in Lean** *(work in progress)*: a Lean counterpart of the kyo-lambda-rlm semantics stack, built on Ele. Its base, EleAi, is written: an `LLM` effect with OpenAI-compatible (llama-server for local Liquid models, Ollama), Anthropic and Gemini handlers, streaming included; typed answers from derived JSON schemas; tools that run in the program's own effects; and MCP in both directions, as a server and as a client, for both the 2026-07-28 stateless protocol and the older `initialize`-based one. The code is in [`src/main/lean/ele/EleAi`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/ele/EleAi). On it, λ-RLM itself is ported from kyo-lambda-rlm ([`EleRlm`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/ele/EleRlm)): the combinators and planner are pure, the recursion is well-founded so Lean checks that it terminates, the paper's bound of `kᵈ` leaves is proved, and the behaviour learned from live runs (found flags on Search leaves, telling the root it reads evidence, Liquid's settings) is checked against fake models. The paper is [λ-RLM in Lean](../FP/rlm-paper.pdf) (PDF, draft), with every proof extracted from the Lean.
6. **A Lean kernel DSL** *(planned, long term)*: a Triton-like language for writing GPU kernels, in which Lean schedules and generates the kernels.

## Related work

- [TorchLean](https://github.com/lean-dojo/TorchLean): shape-indexed tensors and autograd with proved gradients in Lean, with a LibTorch backend for GPUs.
- [Theoric Labs](https://github.com/theoriclabs): `t-grad` is a renderer written in Lean that generates Metal kernels for bf16 matmul on Apple Silicon, and is a template for item 6. `leanhttp` binds libcurl and could replace the curl subprocess that Ele's HTTP uses, including for streaming, which Ele's `Http` effect now has. `LeanDB` keeps Lean values in SQLite or Postgres and could back a persistence effect.
- [tch-rs](https://github.com/LaurentMazare/tch-rs): Rust bindings generated over libtorch's C++ API, the model for item 4.

## Where this thread meets the others

- [No Magic](no-magic) explains why a proof checked by Lean can be trusted. This thread relies on that trust for programs.
- [Effects and LLM Systems](../FP/bucket-effects-llm) collects the wider context: Kyo, kyo-ai and effect systems in Scala.
- [Algebra and Categories](../FP/bucket-algebra-categories) has the applicative-functor background for Funcformer.
