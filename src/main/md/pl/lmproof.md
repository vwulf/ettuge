# lmproof: a Language-Model Pipeline in Lean

*Jan 1, 2027 · Vishwas*

> A component of [The Lean Stack](../Essays/lean-stack). The paper is [The Models of lmproof](lmproof-paper.pdf) (PDF, draft; [LaTeX source](https://github.com/vwulf/ettuge/tree/master/src/main/tex/lmproof-paper)), with a section for each model. Its companion, [The Shared Core of lmproof](lmproof-core.pdf) (PDF, draft), writes out the tokenizer proofs, the shared kernels, the tape and the checkpoint format. The code is in [`lmproof`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/lmproof).

lmproof is everything a language model needs around the network, in core Lean on CPU:

- **Tokenizers.** Two byte-level BPE tokenizers, one trained here and one that reads Hugging Face's `tokenizer.json`.
- **Checkpoints.** safetensors read and write.
- **A Llama-style decoder** (RMSNorm, RoPE, grouped-query attention, SwiGLU) with hand-written gradients, trained with AdamW and resumed bit for bit.
- **Decoding** with a KV cache and sampling.
- **Fine-tuning** with LoRA, and merging.
- **Evals** scored as lm-evaluation-harness scores them (ARC-Easy, bits per byte).
- **Eleven more architectures**, from a mixture of experts to an Evoformer block, and TAMEV-Micro, a tiny open decision model. The eleven run on libtorch, XLA and [tileproof](tileproof-use-examples) kernels.

## What is proved {#proved}

- Both tokenizers' round trip, `decode (encode x) = x`.
- Decoding with the KV cache equals recomputing the sequence, bit for bit.
- The gradient of the decoder, and of its LoRA adapters, is the derivative of its loss, over ℝ.
- One property of each of the eleven architectures, and that TAMEV-Micro's choice does not depend on the order of its options.

## What is tested {#tested}

- SmolLM2-135M loaded from Hugging Face gives PyTorch's float64 logits to 2.6e-13.
- LoRA fine-tuning and merging match PEFT to 4e-13, and the evals give the same scores as PyTorch.
- Each architecture is checked against a small public checkpoint and its reference library.

## Related pages {#related}

- [lmproof-kv](lmproof-kv): serving these models.
- [mlxproof](mlxproof): running them on a Mac's GPU.
- [Glossary](lean-stack-glossary): the terms, and how each model was trained.
- [The Ledger](lean-ledger): every claim of the package, marked proved, tested, trusted or open.
