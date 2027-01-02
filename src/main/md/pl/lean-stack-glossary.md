# The Lean Stack: A Glossary of Terms, Names and Training Methods

*Jan 1, 2027 · Vishwas*

> This page says what the words mean. Its companion, [The Lean Stack: A History of Experiments](lean-stack-experiments), lists what was tried, when, and what came out. Each package named here has a README in [`src/main/lean`](https://github.com/vwulf/ettuge/tree/master/src/main/lean).

## Summary {#summary}

[The Lean Stack](../Essays/lean-stack) runs from an effect system to GPU kernels to small language models, so its pages borrow words from four fields: proof assistants, concurrent programming, machine learning and search. This page collects those words in one place, with the names of the packages and of the outside tools and models.

To find a word, use the browser's search. The sections are:

- [Names of the stack's own packages](#packages)
- [How the models were trained](#training-methods), one recipe for each, with the settings
- [Words about training](#training), [proving](#proving) and [measuring](#measuring)
- [Words about models](#models), [serving](#serving), [retrieval](#retrieval), [effects and concurrency](#effects), and [tensors and GPUs](#tensors)
- [Outside tools, models and data](#outside)

Where a meaning is special to this project, the entry says "here".

## 1. The stack's own packages {#packages}

**The effect system and the programs on it**

- **Ele** (Extensible Lean Effects): the effect system at the bottom of the stack. It has effect rows, fibers, channels, files, HTTP, containers and exact search. See [Effects, Provably](ele-effects) and the [paper](ele-paper.pdf).
- **EleAi**: calls to language models as an effect on Ele, with tools, typed answers and [MCP](#outside). Its `Lookup` answers a question with a source or says that nothing fits. See the [paper](eleai-paper.pdf).
- **ele-λ** (`EleRlm`): λ-RLM rewritten in Lean. It splits a long document into a tree, asks a model about each piece, and joins the answers. See the [paper](rlm-paper.pdf).
- **EleTts**: turns a podcast script into one audio file. It was the first program built on Ele. See the [paper](eletts-paper.pdf).
- **EleMedia**: clients for YouTube's and Spotify's web interfaces, built on Ele.
- **ele-props**: the random tests and long runs of Ele, kept apart so that Ele itself depends on nothing but Lean.

**Tensors and backends**

- **ProofFormer**: the Lean port of Laakkonen's *Funcformer*, a transformer block built from applicative functors. It is the reference that the backends are compared with. It was called Funcformer until Dec 16, 2026. See the [paper](proofformer-paper.pdf).
- **torchproof**: a binding to PyTorch's C++ library, with 2,666 operations written by a generator. See [torchproof, step by step](torchproof-step-by-step).
- **proofformer-torch**, **torchproof-course**: two uses of torchproof, for [ProofFormer](torchproof-use-proofformer) and for [university coursework](torchproof-use-coursework).
- **aten-model**: a model in Lean of PyTorch's core operations, compared with the real ones on random inputs. See [A Lean Model of libtorch](aten-model-step-by-step).
- **jaxproof**: writes the same block as a program for XLA, the compiler behind JAX. See the [paper](jaxproof-paper.pdf).
- **mlxproof**: a binding to Apple's [MLX](#outside), in which an array's type says its shape, so that arrays that don't fit don't compile. `proofformer-mlx` runs ProofFormer's block on it. See the [README](https://github.com/vwulf/ettuge/tree/master/src/main/lean/mlxproof) and the section on it in the [torchproof paper](torchproof-paper.pdf).
- **tileproof**: a small language for GPU kernels, in which every memory access is proved to be in bounds. It prints Triton and Metal. See [GPU Kernels with tileproof](tileproof-use-examples).

**Language models**

- **lmproof**: a language-model pipeline in Lean: tokenizer, model, training, fine-tuning and scoring. See the [paper](lmproof-paper.pdf). `lmproof-torch`, `lmproof-jax` and `lmproof-tile` run its models on three backends, `lmproof-mlx` runs mixtures of experts and SmolLM2 on MLX, and `lmproof-proofs` holds the proofs that need Mathlib.
- **lmproof-kv**: serving, built around a [KV cache](#serving) on disk. See [Serving a Small Model from Lean](serving-from-lean).
- **lmproof-search**: passage search for small models. See [Look It Up, or Say Nothing Fits](lookup-with-a-source).
- **retrieval-test**: the experiment that asks whether the right passage helps a small model, all in Lean.
- **lmproof-experts**: runs a [mixture of experts](#models) that is larger than memory, on a CPU or a Mac's GPU.
- **servesim**: a simulator of a cluster that serves a language model, on Ele's virtual clock.
- **lmproof-cluster**: a server for a small model and programs that share it, on a local Kubernetes.
- **paxos-models**: twelve small models that are told [Paxos](#effects) in words and have to agree, with the protocol, its proofs and the judge in Lean.

**Problems and records**

- **holes**: [`sorry` problems](#proving) cut from Lean code, a judge for answers, and the training runs on them. See [Holes](sorry-problems).
- **tactic-choice**: an experiment on whether a small model can pick the right [tactic](#proving).
- **figures**: the charts of the other packages, drawn in Lean.
- **The Ledger**: the list of every claim of the stack, each marked proved, tested, trusted or open. See [The Ledger](lean-ledger).
- **lean-checkpoint**: a plugin for reading Lean files one checkpoint at a time and signing each off.

MiniLean, a small proof checker written in Lean, belongs to another thread, [No Magic](../Essays/no-magic).

## 2. How the models were trained {#training-methods}

Six kinds of training were used. The results are in the [history](lean-stack-experiments).

### Practice on accepted proofs (the `sorry` problems) {#practice-on-accepted-proofs}

This is the method behind the Lean proof exercise. A model tries problems, Lean says which answers are proofs, and the model learns from those only. In the literature this is called *expert iteration* or *self-training*. No person marks anything, and no second model is the judge.

One round has five steps:

1. **Ask.** The model answers practice problems several times, with some randomness, so that the tries differ.
2. **Judge.** Lean checks every answer, in containers, by the rules of the [judge](sorry-problems).
3. **Pick.** Up to two different accepted proofs of each problem become examples. Each example is the text that the model saw, followed by its proof.
4. **Learn.** The model is fine-tuned on the examples with [LoRA](#training). Only the proof counts in the loss, not the text before it.
5. **Ask again.** The model answers problems from files kept out of practice, and the score is compared with the one before.

The next round starts from the last round's model.

| Setting | Value |
| --- | --- |
| Model | Qwen3.5 4B |
| What it sees | the last 24,000 characters of the file before the theorem, the goal, and the proof up to the hole; in a second view also theorems found by keyword search |
| Practice problems | round 1: 1,229; round 2: 2,483; round 3: 3,000 from Mathlib |
| Examples learnt from | 259, then 752, then 1,883 (1,131 new and the earlier 752) |
| Kept apart | one file in five is never practised on, and no practice goal is word for word a kept-out one |
| LoRA | rank 64, alpha 64, no dropout |
| Optimizer | AdamW, learning rate 5e-5, no weight decay, gradients clipped at 1 |
| Schedule | 2 passes over the examples, batches of 8, a warm-up over the first 3% of steps, then a cosine fall to a tenth of the rate |
| Randomness of the tries | temperature 0.8 in practice; when scored, the first try is greedy and the rest are at 0.7 |
| Machine | one A100 with 80 GB, rented; the judge runs on GitHub's machines |

A variant, called `removed` in the tables, also learns from the original proofs of the problems that the model missed. It did no better. The code is in [`holes/train`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/holes/train). The layers and the learning rate follow [LLM-Search-Lean-Proofs](https://github.com/BertilBraun/LLM-Search-Lean-Proofs).

### The others {#other-training}

| Method | What was trained | Settings | Where |
| --- | --- | --- | --- |
| **From scratch, next-token prediction** | lmproof's own decoder, 158,016 weights | 600 steps of AdamW on a 33,748-byte essay, batches of 8 windows of 32 tokens, rate 3e-3 falling to 3e-4, 20 warm-up steps, one CPU core | [`lmproof`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/lmproof) |
| **LoRA fine-tuning** | the same decoder on a new page; SmolLM2-135M on one sentence | rank 8; 300 steps and 20 steps | [`lmproof`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/lmproof) |
| **Teacher and student** | a ProofFormer block | a second block with fixed random weights gives the answers, and the first learns to match them, with AdamW at rate 0.01; 400 steps in the run on XLA | [`proofformer`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/proofformer), [`jaxproof`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/jaxproof) |
| **Flow matching** | a tiny diffusion transformer | the model learns the direction from noise to data; 100 steps of plain gradient descent, on torch's gradients | [`lmproof-torch`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/lmproof-torch) |
| **A small head on a frozen encoder** | a tactic chooser | the encoder of TAMEV-Micro is left as it is, and a logistic regression on top of it learns from 1,588 goals | [`tactic-choice`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/tactic-choice) |

A small [re-reader](#retrieval) was also fine-tuned for 15 minutes on 8,000 questions. It did not help and is not used.

## 3. Words about training {#training}

- **Adapter**: the small extra matrices that LoRA trains. They can be kept in a file of their own, apart from the model.
- **AdamW**: the usual optimizer for language models. It scales each weight's step by the recent size of its gradients, and shrinks the weights a little by a separate rule (*weight decay*).
- **Batch**: the examples that one training step looks at together. With *gradient accumulation* they are read one by one and their gradients added up, which needs less memory.
- **Cosine schedule**: a learning rate that falls along half a cosine wave, slowly at first and at the end.
- **Epoch**: one pass over all the examples.
- **Fine-tuning**: training that starts from a model that is already trained. A *full* fine-tune changes every weight, and LoRA does not.
- **Gradient**: for every weight, how the loss changes when that weight changes.
- **Gradient clipping**: scaling a gradient down when it is longer than a set length, so that one odd batch can't spoil the model.
- **Held-out**: kept away from training, so that it can be used as a fair test.
- **Learning rate**: how large a step training takes along the gradient.
- **LoRA** (low-rank adaptation): fine-tuning that leaves the model's weights as they are and learns a small correction to some matrices, as a product of two thin ones. The *rank* is how thin they are.
- **Loss**: the number that training makes smaller. For a language model it is how surprised the model is by the next token, on average.
- **Memorising** (overfitting): the loss falls on the training text and not on other text.
- **Merge**: adding a LoRA correction into the weights, which gives an ordinary model again.
- **Round**: here, one cycle of practice, judging and learning.
- **Warm-up**: the first steps, in which the learning rate rises from almost nothing.
- **Zero-shot**: used on a task without any training for it.

## 4. Words about proving {#proving}

- **Axiom**: a statement taken without proof. Lean has three standard ones, and the stack's proofs use no others.
- **Bit for bit**: equal in every bit, and not only close. Claims of this kind are proved about the very code that runs, rounding included.
- **Elaborator**: the part of Lean that turns what a person writes into full terms for the kernel.
- **Goal**: what is left to prove at some point of a proof.
- **Heartbeat**: Lean's unit of work for its time limits. It does not depend on the machine's speed.
- **Hole**: here, the place where a proof, or a part of one, was cut out.
- **Judge**: here, the program that decides whether an answer fills its hole. It refuses answers that change the statement, run programs, use later lemmas, or add an axiom.
- **Kernel**: the small part of Lean that checks every finished proof. It is the part that has to be trusted.
- **Leak**: here, a "proof" that uses the very theorem it is meant to prove, or one that came later.
- **Level**: here, the kind of a hole. 1 is closed by one fixed tactic, 2 is a last step, 3 a nested block, 4 a whole proof, and 5 a whole proof without being told which lemmas it used.
- **Literate page**: a page made from a Lean file, so that the code shown has been checked.
- **Mathlib**: Lean's large library of mathematics, written by its community.
- **Proved, tested, trusted, open**: the four marks of the [Ledger](lean-ledger). *Proved* means checked by Lean's kernel. *Tested* means compared on examples. *Trusted* means neither, and said so. *Open* means still to do. The pages also say *measured*, for speeds and scores.
- **`sorry`**: Lean's word for a missing proof. A file with one compiles, with a warning.
- **Tactic**: an instruction that carries out a step of a proof. `simp` simplifies, `omega` does whole-number arithmetic, and `grind` combines facts.

## 5. Words about measuring {#measuring}

- **Any try, average try**: two scores when a model answers each problem several times. The first counts problems solved at least once, and shows its reach. The second is the number that one try solves on average, and shows how sure it is.
- **Baseline**: the simple method that a new one has to beat.
- **Bits per byte**: how many bits a model needs for each byte of a text. Less is better, and models with different tokenizers can be compared.
- **Confidence interval**: a range for a measured number that allows for chance.
- **Finite differences**: checking a gradient by moving each weight a little and looking at the change in the loss.
- **Float64, Float32** (f64, f32): numbers with about 16 and about 7 correct digits. So "agrees to 2.6e-13" in f64 means equal up to rounding.
- **Log-likelihood**: the logarithm of the probability that a model gives to a text. In multiple-choice tests the model's answer is the choice with the highest one. *acc_norm* divides by each choice's length first.
- **McNemar's test**: compares two models on the same problems by looking only at those that one solved and the other did not.
- **p-value** (p): how often chance alone would give a difference at least this large. Below 0.05 is the usual bar, and it means less when many things were compared.
- **Property test**: checks a rule on many random inputs. The stack uses the library [Plausible](https://github.com/leanprover-community/plausible).
- **Reference**: the implementation that others are compared with, chosen for being simple or well known, and not for speed.
- **Seed**: the number that a random generator starts from. The same seed gives the same draws.
- **Sign-flip test**: a test of an average difference. It flips the sign of each theorem's difference at random many times, and counts how often the result is as large as the real one.

## 6. Words about models {#models}

- **Attention**: the step in which each token looks at others and takes a weighted mix of them. Each token has a *query*, compared with the others' *keys*, and the result is a mix of their *values*.
- **Block, layer**: one round of attention followed by a small network for each token. A model is a stack of them.
- **BPE** (byte-pair encoding): builds a tokenizer by joining the most common pair of pieces, again and again.
- **Decoder**: a model that reads from left to right and predicts the next token.
- **DiT** (diffusion transformer): a transformer that turns noise into an image step by step. Stable Diffusion 3 is one.
- **Encoder**: a model that reads a whole text at once and turns it into numbers. BERT is one.
- **Equivariant**: when the input is moved or reordered, the output moves with it. This is proved for several models here, such as VN-EGNN, a network for molecules that respects turning and shifting.
- **Evoformer**: the block behind protein-structure models such as AlphaFold 2.
- **FNO** (Fourier neural operator): a network that learns on the frequencies of a signal, so that it can be run at another resolution.
- **Gated DeltaNet**: a layer that keeps a fixed-size memory in place of all past keys. Qwen3.5 uses it in most of its layers.
- **GQA** (grouped-query attention): several heads share one set of keys and values, which makes the cache smaller.
- **Head**: one of several attentions that run side by side in a layer. The word is also used for a small output layer on top of a model.
- **LastKV**: an idea by Cai et al.: for older text, keep the keys and values of the last layer only.
- **Logits**: the raw scores that a model gives to each possible next token, before they become probabilities.
- **Mamba**: a model that reads with a running state in place of attention.
- **MLA** (multi-head latent attention): DeepSeek's attention, which stores one short row for each token and makes the keys and values from it.
- **MoE** (mixture of experts): a layer with many small networks, the *experts*. A *router* picks a few for each token, so most weights rest at any time.
- **RMSNorm, RoPE, SwiGLU**: three standard parts of a Llama-style decoder. They keep numbers in range, tell the model where each token stands, and form the small network after attention.
- **Softmax**: turns scores into positive weights that add up to 1.
- **Token, tokenizer**: a token is a piece of text, often a word or part of one. The tokenizer cuts text into tokens and joins them again.

## 7. Words about serving {#serving}

- **4-bit keys**: here, a rough copy of the stored keys that is small enough to stay in memory. It shows which blocks are worth loading.
- **Block**: here, 16 or so tokens' worth of stored keys and values, moved as one piece.
- **Box index**: for each block, the smallest and largest value of every key column. It gives a sure upper bound on any score in the block.
- **Chunked prefill**: reading a long prompt in pieces, so that other texts can go on in between.
- **Drafter**: what makes the guesses in speculative decoding. It may be a smaller model, or a copy from earlier in the text (*lookup*).
- **Greedy**: always taking the most likely token.
- **KV cache**: the stored keys and values of past tokens, kept so that they are not computed again. It grows with the text.
- **KV cache steering**: changing what a model has kept of its prompt, once, before it answers, to push the answer some way without more words or training.
- **Paged engine**: serves many requests from one bounded memory, in blocks that requests can share.
- **Picker**: here, the rule that chooses which blocks to load for a token.
- **Pool**: here, what is kept in memory of something larger on the disk. When it is full, the piece unused for the longest time usually goes first (*least recently used*).
- **Prefill, decode**: reading the prompt, and then writing the answer one token at a time.
- **Prefix sharing**: requests that begin alike use the same stored blocks for that beginning.
- **Quantization**: storing weights with fewer bits. In the 4-bit format used here, each group of 64 weights shares a *scale* and a *bias*, and each weight is a code from 0 to 15.
- **Speculative decoding**: something cheap guesses the next few tokens, and the model checks them in one pass. It changes the speed and not the text.
- **Split serving**: some machines only read prompts and others only write. It is also called *disaggregated* serving.
- **Temperature**: how much randomness is allowed when a token is drawn. At 0 it is greedy.

## 8. Words about retrieval {#retrieval}

- **BM25**: the usual keyword score. Rare words count more, and long texts are not favoured.
- **Citation**: in `EleAi.Lookup`, an answer that carries a proof that its quotation stands in a passage that was found.
- **Embedding**: a list of numbers for a text, made so that texts with close meanings get close lists.
- **Exact search**: search that is sure to return the best rows by its score. An *approximate* index is faster and may miss some.
- **Least score**: the score below which the program says that nothing fits.
- **Passage**: a piece of text of about a paragraph, the unit that is searched for and handed to a model.
- **Re-reader** (cross-encoder, re-ranker): a model that reads the question and a passage together and scores how well they fit. It is slower than search and better, so it reads only the best few. The *second reader* is another one whose score is added.
- **Retrieval** (RAG, retrieval-augmented generation): finding a passage and handing it to a model along with the question.
- **Reworded**: here, questions asked in other words than their passage uses.

## 9. Words about effects and concurrency {#effects}

- **Cassette**: a recording of a program's calls to a model, which can be played back in tests without the network.
- **Channel**: a queue through which fibers pass values to each other.
- **Consensus**: several computers settle on one value, and keep it, though messages are lost and some computers stop.
- **Effect**: something that a function does besides giving a result, such as reading a file or asking a model.
- **Fiber**: a light thread. A program can have thousands.
- **Finalizer**: the clean-up that must run when work ends, also when it is interrupted.
- **Guard**: here, the part of an agent's program that holds back an answer that would break a promise. Behind it, two values are never chosen, whatever the model says.
- **Handler**: what gives an effect its meaning. The same program can run against the real disk or against a pretend one.
- **Interrupt**: to ask a fiber to stop. Its finalizers still run.
- **Jail**: a folder that a program's file access can't leave.
- **Journal**: a file to which entries are only added. If the program stops while it writes, whoever opens the file finds the earlier entries whole, and the last one whole or not at all. Ele's is proved.
- **Linearizable**: operations that overlapped in time have answers that fit some order of doing them one by one.
- **Paxos**: Leslie Lamport's protocol for consensus. A *proposer* asks the *acceptors* for a promise under a number, and then asks them to accept a value. What a majority accepts is *chosen*.
- **Reconciler**: a loop that compares what should be running with what is, and corrects the difference. Kubernetes is built from such loops, and Ele's is proved.
- **Row**: the list of effects that a function may use, as part of its type.
- **Sandbox**: a closed container for code that nobody has checked.
- **Scheduler**: what decides which fiber runs next.
- **Soak**: a test that runs for a long time, to find slow leaks and rare failures.
- **Trace, replay**: a trace is the record of what each fiber did in a real run. Replaying it on the model shows whether the model allows that run.
- **Virtual clock**: time that jumps to the next event, so that an hour of waiting is tested in no time.

## 10. Words about tensors and GPUs {#tensors}

- **Autodiff, tape**: computing gradients by program. A tape records each operation on the way forward and then walks back through them. The step backwards for one operation is its *VJP* (vector-Jacobian product).
- **Backend**: what carries out tensor operations, such as plain Lean loops, libtorch or XLA. The same Lean code runs on each.
- **Cubin**: a compiled program for an NVIDIA GPU.
- **Decomposition**: a rule that rewrites one PyTorch operation as several simpler ones, as compilers do.
- **Fused kernel**: one GPU program that does several steps without writing the results in between to memory.
- **Grid**: the many copies of a kernel that one launch starts, each with its own block of the work.
- **IR** (intermediate representation): the form of a program inside a compiler. *TTIR* is Triton's.
- **Kernel** (on a GPU): a small program that runs on many blocks of data at once. It has nothing to do with Lean's kernel.
- **Lowering**: rewriting a program in terms nearer to the machine.
- **Mask**: marks which entries of a block are really inside the matrix, so that the others are neither read nor written.
- **Online softmax**: computing attention in one pass over blocks, correcting the running result whenever a larger score turns up.
- **Tensor**: an array of numbers with any number of dimensions.
- **TF32**: a fast, less exact way for NVIDIA GPUs to multiply f32 matrices. Triton and XLA use it unless told otherwise.
- **Tile**: a block of a matrix that fits in a GPU's fast memory.

## 11. Outside tools, models and data {#outside}

**Languages, libraries and tools**

- **ATen, Core ATen**: PyTorch's library of tensor operations, and the smaller set that compilers build on.
- **Docker, gVisor, Kubernetes**: containers, a stricter wall around them, and a system that keeps containers running on many machines.
- **JAX, XLA, StableHLO, PJRT**: Google's Python library for arrays, the compiler behind it, the language that programs are handed over in, and the interface for running them.
- **Kyo**: an effect library for Scala. It was the model for Ele.
- **llama.cpp, vLLM**: two programs that run language models, the first mostly on personal machines and the second on servers.
- **LeanPlot**: draws charts in Lean.
- **libtorch, tch-rs**: PyTorch's C++ library, and the Rust binding whose C layer torchproof uses.
- **MCP** (Model Context Protocol): a common way to offer tools and data to language models.
- **Metal, MLX**: Apple's interface for its GPUs, and its library for machine learning on them.
- **PEFT**: Hugging Face's library for LoRA, used as the reference.
- **Runpod**: rents GPUs by the hour.
- **safetensors**: Hugging Face's file format for weights.
- **Triton**: a language for GPU kernels, by OpenAI, written inside Python.

**Models**

- **DeepSeek-V3**: a large mixture of experts with [MLA](#models). Only a tiny copy with random weights was run here.
- **Kimina-Prover, DeepSeek-Prover-V2**: open models trained to write Lean proofs.
- **MiniLM**: a family of small encoders, used here to search and to re-read.
- **OLMoE-1B-7B**: an open mixture of experts by the Allen Institute for AI, with 1,024 experts.
- **Qwen3.5, Qwen2.5-Coder**: open models by Alibaba. Qwen3.5 4B is the one trained on Lean proofs.
- **Qwen3.6-35B-A3B**: an open mixture of experts by Alibaba, with 10,240 experts and [Gated DeltaNet](#models) in three of four layers. It is the one run here that is larger than the memory of the machine.
- **SmolLM2**: Hugging Face's small open models with 135M, 360M and 1.7B weights. Most of the serving and retrieval work uses them.
- **TAMEV-Micro**: a tiny open model that picks one of a list of options.

**Data**

- **ARC-Easy**: multiple-choice science questions from school tests.
- **SQuAD**: questions about Wikipedia paragraphs, whose answers stand in the paragraph.
- **TriviaQA**: general-knowledge questions.

## Tool and computational resource disclosure {#tool-and-computational-resource-disclosure}

This page was written in a session with Claude Opus 5.6 (Anthropic) in Claude Code, at the author's direction. The definitions are short explanations and not formal statements, and nothing here is machine-checked. The training settings were read from the code in `holes/train` and from the packages' READMEs.

## References {#references}

- Cai et al., [LastKV](https://zefancai.com/en/blog/lastkv/) (2026).
- Hu et al., [LoRA: Low-Rank Adaptation of Large Language Models](https://arxiv.org/abs/2106.09685).
- Anthony, Tian and Barber, [Thinking Fast and Slow with Deep Learning and Tree Search](https://arxiv.org/abs/1705.08439), which named expert iteration.
- BertilBraun, [LLM-Search-Lean-Proofs](https://github.com/BertilBraun/LLM-Search-Lean-Proofs) ([paper](https://arxiv.org/abs/2612.08936)).
- The packages' [READMEs](https://github.com/vwulf/ettuge/tree/master/src/main/lean) and the papers linked above, which define each term where it is used.
