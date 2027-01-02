# The Lean Stack: A History of Experiments

*Jan 1, 2027 · Vishwas*

> The words used here are explained in [the glossary](lean-stack-glossary), which also has the [training methods](lean-stack-glossary#training-methods) with their settings. What is *proved*, and not only tried, is in [the Ledger](lean-ledger). Each row links to the pull request that brought the result, and the details are in the package's README.

## Summary {#summary}

[The Lean Stack](../Essays/lean-stack) was built in about three weeks of December 2026, and most steps came with a question that only a run could answer. This page lists those runs by topic: what was asked, and what came out, also when the answer was no.

- [Lean proof problems](#holes): can a small open model learn to fill in missing proofs?
- [Choosing tactics](#tactics): does a tiny model beat a fixed order?
- [Language models in Lean](#lmproof): do they compute what PyTorch computes, and do they train?
- [Serving](#serving): which tricks make a small model faster without changing its text?
- [Retrieval](#retrieval): can a small model look things up, and say when nothing fits?
- [Models larger than memory](#experts), on a laptop's SSD and GPU
- [libtorch, XLA and MLX](#frameworks): where do the frameworks and the proofs disagree?
- [GPU kernels](#kernels): are kernels written in Lean right, and fast enough?
- [Effects and concurrency](#effects): what do random tests find in an effect system?
- [Long documents](#rlm): splitting a text that a model can't read whole
- [Small models and a protocol](#paxos): can a dozen of them agree on one value?
- [What did not work](#negative), in one list

Dates are the days on which the pull requests were merged, in California time. Most speeds are from single runs on shared cloud machines, so small differences mean little.

### The order in which it happened {#timeline}

| 2026 | What was tried |
| --- | --- |
| Dec 14 to 15 | ProofFormer's first proofs; Ele's fibers, retries and limits; λ-RLM on recorded model calls |
| Dec 16 to 18 | Tensors, gradients and training; PyTorch's library called from Lean and compared with a model of it; first GPU kernels |
| Dec 19 to 20 | The same block on XLA and on Apple's GPU; kernels proved equal to it |
| Dec 21 to 23 | Language models: tokenizer, training, SmolLM2, LoRA, scoring, then eleven other architectures; choosing tactics; Ele's real runs replayed on a model |
| Dec 24 to 27 | Gradients proved; LastKV; a KV cache on disk |
| Dec 28 to 29 | Serving, speculative decoding and the paged engine; retrieval; the `sorry` problems and eleven open models on them |
| Dec 30 to Jan 1 | A million passages; three rounds of training on proofs; a rented NVIDIA GPU; experts on the SSD and the Mac's GPU; Apple's MLX from Lean |

## 1. Lean proof problems {#holes}

The [problems](sorry-problems) are proofs, or parts of proofs, cut out of Lean code. Lean itself judges every answer. The training method is [practice on accepted proofs](lean-stack-glossary#practice-on-accepted-proofs): the model learns from its own answers that Lean accepted. The package is [`holes`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/holes).

| When | Question | What came out |
| --- | --- | --- |
| Dec 28, [#459](https://github.com/vwulf/ettuge/pull/459) | How many holes does a fixed list of eight tactics close? | 6,571 problems from 1,040 theorems. The list closes 67% of last steps, 24% of nested blocks and 9% of whole proofs. |
| Dec 29, [#469](https://github.com/vwulf/ettuge/pull/469) | How do eleven open models do, untrained? | Of 180 harder problems, in four tries: 7 for SmolLM2 135M, 10 for Qwen3.5 2B, 19 for Qwen3.5 4B, 23 for Qwen2.5-Coder 7B. No model solved 136 of them. The two models trained for Lean did no better than the others of their size. |
| Dec 30, [#494](https://github.com/vwulf/ettuge/pull/494) | Does it help to show the model more code? | Yes, if it is more of the same file: 28 solved instead of 18 (p = 0.03). Theorems found elsewhere did not help, not even the very ones that the original proof used. |
| Dec 31, [#498](https://github.com/vwulf/ettuge/pull/498) | **Round 1**: does a model learn from its own accepted proofs? | Yes. Of 521 kept-out problems, 84 solved instead of 60 (p = 0.0001), after learning from 259 proofs. Adding 962 original proofs of problems it had missed made no clear difference (88). |
| Dec 31, [#501](https://github.com/vwulf/ettuge/pull/501) | **Round 2**: does a second round help? | Yes, mostly by making it surer. An average try solves 66.6 instead of 53.1 (p under 0.001; untrained 33.0). Problems solved by any of eight tries went from 96 to 106, which could be chance. |
| Dec 31, [#502](https://github.com/vwulf/ettuge/pull/502) | Can Mathlib give more practice problems? | 8,297 problems that the fixed list does not close. |
| Dec 31, [#506](https://github.com/vwulf/ettuge/pull/506) | **Round 3**: does practice on Mathlib help on our own code? | No. An average try went from 67.1 to 70.1 (p = 0.20), and with found theorems the model solved fewer problems in eight tries (106 instead of 119, p = 0.015). It repeats itself more. |
| Jan 1, [#508](https://github.com/vwulf/ettuge/pull/508) | Did it at least get better at Mathlib? | Yes. On 1,000 unseen Mathlib problems an average try solves 146 untrained, 235 after round 2 and 258 after round 3 (each step p under 0.001). Round 2 had seen no Mathlib, so practice on our own code had already carried over. |

Each training run took about two and a half hours on one rented A100 and cost between $5.10 and $5.55. The last test cost about $1.80. All of these are single runs with one seed.

## 2. Choosing tactics {#tactics}

| When | Question | What came out |
| --- | --- | --- |
| Dec 23, [#394](https://github.com/vwulf/ettuge/pull/394) | Can a small model pick which of 13 tactics to try first, on Mathlib theorems? | It picks better and is not worth its time. The first pick works for 54.5% with a fixed order, 68.6% with a small decision tree, 40.5% with TAMEV-Micro untrained, and 67.8% with its encoder and a trained head. But trying all 13 takes a median of 124 ms, and asking the model takes 24 ms, so the fixed order gets to a proof soonest. |

The same run showed how easily such a test fools itself: for about a fifth of the theorems, some tactic "proved" it by using the theorem itself. Those do not count, and the judge of section 1 was built to rule them out. The package is [`tactic-choice`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/tactic-choice).

## 3. Language models in Lean {#lmproof}

Everything here runs in [`lmproof`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/lmproof), on a CPU, in f64. "Agrees" means equal up to rounding.

**Does it compute the right thing?**

| When | Question | What came out |
| --- | --- | --- |
| Dec 21, [#351](https://github.com/vwulf/ettuge/pull/351) | Does a real model give PyTorch's numbers? | SmolLM2-135M's logits agree to 2.6e-13. |
| Dec 21, [#353](https://github.com/vwulf/ettuge/pull/353) | Does LoRA do what Hugging Face's PEFT does? | Yes, to 4e-13, and so does the merged model. |
| Dec 22, [#361](https://github.com/vwulf/ettuge/pull/361) | Does scoring give the standard results? | 100 questions of ARC-Easy: 0.58 right, or 0.52 with scores divided by length, the same as in PyTorch. |
| Dec 22, [#366](https://github.com/vwulf/ettuge/pull/366) to [#387](https://github.com/vwulf/ettuge/pull/387) | Do other architectures fit the same parts? | Eleven more, each with a property proved and the numbers compared with a reference: mixture of experts, latent attention (MLA), BERT, ViT, CLIP, Mamba, Gated DeltaNet (Qwen3.5-0.8B), a diffusion transformer, a Fourier neural operator, a graph network for molecules (VN-EGNN), and an Evoformer block. All run on libtorch, XLA and tileproof as well. |
| Dec 23, [#392](https://github.com/vwulf/ettuge/pull/392) | Does the order of the options matter to TAMEV-Micro? | No, and that is proved. |

**Does it train?**

| When | Question | What came out |
| --- | --- | --- |
| Dec 21, [#344](https://github.com/vwulf/ettuge/pull/344) | Can a small decoder be trained from scratch? | 158,016 weights, 600 steps, about five minutes on one core. Loss on the kept-out tenth falls from 6.27 to 4.26, while the training text is being memorised. A run that is stopped and resumed gives the same weights bit for bit. |
| Dec 21, [#353](https://github.com/vwulf/ettuge/pull/353) | LoRA or full fine-tuning on a new page? | The full fine-tune learns the new page better (loss 5.25 to 2.80, LoRA 3.84) and forgets the old one more (4.26 to 4.78, LoRA 4.51). |
| Dec 21, [#353](https://github.com/vwulf/ettuge/pull/353) | LoRA on a real model? | SmolLM2-135M on one sentence, 20 steps: loss 5.61 to 0.77, in 19 minutes on one core. |
| Dec 22, [#381](https://github.com/vwulf/ettuge/pull/381) | Does flow matching train on torch's gradients? | Yes: 100 steps, loss 1.03 to 0.30. |
| Dec 24, [#429](https://github.com/vwulf/ettuge/pull/429) | Is the gradient right? | Proved to be the derivative of the loss over the real numbers, for the decoder and for LoRA. ProofFormer's is proved too ([#410](https://github.com/vwulf/ettuge/pull/410)). |
| Dec 27, [#441](https://github.com/vwulf/ettuge/pull/441) | Does LastKV, which keeps only one layer's cache for older text, train as well? | At this tiny size there is no difference beyond noise (4.10 against 4.23). A model trained the usual way gets worse when it is run as LastKV (4.39), so the idea has to be trained in. |

## 4. Serving {#serving}

Most of these tricks are proved not to change the text, so only their speed was in question. The exception is a picker that loads just part of the cache: there the question is also how much the model loses. See [Serving a Small Model from Lean](serving-from-lean). The package is [`lmproof-kv`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/lmproof-kv).

| When | Question | What came out |
| --- | --- | --- |
| Dec 27, [#443](https://github.com/vwulf/ettuge/pull/443) | Can most of the cache stay on the disk, unread? | On SmolLM2-135M, loss is 3.58 with every block, 4.73 with none, and 3.63 with about a third of them. |
| Dec 28, [#444](https://github.com/vwulf/ettuge/pull/444) | How long does it wait for the disk? | On a MacBook Air, 50 ms a token when blocks are read one by one, and 23 ms with reads side by side, started early, and 25 MB kept in memory. |
| Dec 28, [#445](https://github.com/vwulf/ettuge/pull/445) | Which blocks hold a hidden fact? | Of 32 facts in 4,000-token texts, the first and last blocks alone find 1. An index of each block's smallest and largest values finds 16. |
| Dec 28, [#446](https://github.com/vwulf/ettuge/pull/446) | Is a rough copy of the keys enough to choose by? | Yes. Keys at 4 bits find all 32, from a few percent of the blocks. The 1.7B model does too, and the 360M one needs more blocks for the last five ([#449](https://github.com/vwulf/ettuge/pull/449)). |
| Dec 28, [#450](https://github.com/vwulf/ettuge/pull/450) | Does reading a long prompt in pieces spare the others? | The longest wait falls from about 90 seconds to 5, and the new text starts about a tenth later. |
| Dec 28, [#451](https://github.com/vwulf/ettuge/pull/451) | Is a second process for prompts better still? | No other text waits longer than 0.27 s, but the new text's cache has to travel first. |
| Dec 28, [#452](https://github.com/vwulf/ettuge/pull/452) | On a large cluster, is it better to split or to read in pieces? | Simulated only, for a 70B model on 32 GPUs: pieces mostly win, by 10 to 40%. Splitting wins for long prompts with nothing stored. |
| Dec 28, [#454](https://github.com/vwulf/ettuge/pull/454) [#455](https://github.com/vwulf/ettuge/pull/455) | How much smaller is DeepSeek's compressed cache? | 71 times, worked out from the published sizes. That model was not run. |
| Dec 28, [#457](https://github.com/vwulf/ettuge/pull/457) | Does guessing ahead pay? | Guesses copied from the text: 1.0 to 1.1 times the speed on a story, 1.6 to 1.8 on code, about 3 on a text to repeat. Guesses from a 135M model for a 360M one: from 0.75 to 1.4. |
| Dec 28, [#458](https://github.com/vwulf/ettuge/pull/458) | And with random sampling? | Less: copying gives up to 1.69 times, a second model 0.80 to 1.24. Every output keeps exactly its probability, which is proved. |
| Dec 28, [#460](https://github.com/vwulf/ettuge/pull/460) | What does sharing common beginnings save? | Eight questions about two texts take 13 s instead of 35. With too little memory, the order in which requests are taken matters more than how blocks are found. |

## 5. Retrieval {#retrieval}

See [Look It Up, or Say Nothing Fits](lookup-with-a-source). The packages are [`lmproof-search`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/lmproof-search) and `retrieval-test`, first [in Python](https://github.com/vwulf/ettuge/tree/master/src/main/python/retrieval-test) and then [in Lean](https://github.com/vwulf/ettuge/tree/master/src/main/lean/retrieval-test).

| When | Question | What came out |
| --- | --- | --- |
| Dec 28, [#462](https://github.com/vwulf/ettuge/pull/462) | Does the right passage help a small model at all? | Yes, at every size. Questions about this site: 3% to 58% for SmolLM2 135M, 7% to 87% for 1.7B. |
| Dec 29, [#463](https://github.com/vwulf/ettuge/pull/463) | Can the right passage be found? | In the page's own words, keywords put it first for 90%. In other words, 35%, search by meaning 28%, and a re-reader on top of both 57%. |
| Dec 29, [#467](https://github.com/vwulf/ettuge/pull/467) | Who should decide that nothing fits? | The re-reader, which tells right from wrong passages 88% of the time. The 360M model, asked whether it knows an answer, says yes to all 150 questions. |
| Dec 29, [#470](https://github.com/vwulf/ettuge/pull/470) | Does a second reader help with reworded questions? | A little. The 1.7B model answers 15% of them rightly instead of 8%, and most are still declined. |
| Dec 29, [#484](https://github.com/vwulf/ettuge/pull/484) to [#487](https://github.com/vwulf/ettuge/pull/487) | Can exact search work from the disk? | Yes, with the same answers, proved. On 324,482 passages the best 100 are found by reading 1,403 rows. At a million passages, keyword search went from 1,200 to 27 ms and memory from 4,860 to 334 MB. |
| Dec 30, [#491](https://github.com/vwulf/ettuge/pull/491) | Does it hold up among a million passages? | Right answers hardly change (1.7B on Wikipedia questions: 56% to 52%). Saying that nothing fits gets harder: with its own passage taken out, a question still gets an answer 43% of the time instead of 13%, and about half of those are right. |
| Dec 30, [#491](https://github.com/vwulf/ettuge/pull/491) | Does looking first beat memory alone? | On 100 trivia questions, 12, 19 and 34% from memory for the three sizes, and 25, 32 and 48% when they look first. |
| Jan 1, [#516](https://github.com/vwulf/ettuge/pull/516) | Does the first experiment come out the same with no Python? | Yes. Asked again from Lean, with SmolLM2 on Apple's MLX, 2% of 6,180 answers are judged differently. One hint did not hold: that the 135M model answers more reworded questions when the best passage comes last. |

## 6. Models larger than memory {#experts}

A mixture of experts uses few of its weights for each token, so the rest can wait on the SSD. The model is OLMoE-1B-7B, except in the last row, and the package is [`lmproof-experts`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/lmproof-experts). The text is proved to be the same however little memory there is.

| When | Question | What came out |
| --- | --- | --- |
| Dec 31, [#497](https://github.com/vwulf/ettuge/pull/497) | How often is an expert already in memory? | With half of the 1,024 in memory (6.4 GB), 84% of the time. With a sixteenth, never, because a token uses 128. |
| Dec 31, [#500](https://github.com/vwulf/ettuge/pull/500) | What do 4-bit weights cost? | The same half fits in 1.8 GB. The model gets a little worse: 2.64 bits a token instead of 2.55. |
| Dec 31, [#504](https://github.com/vwulf/ettuge/pull/504) | How fast is it on a Mac's GPU? | On an M1 with 16 GB, 10.8 tokens a second with half of the experts in memory and 14.6 with all of them. Apple's own MLX reaches 60. |
| Jan 1, [#510](https://github.com/vwulf/ettuge/pull/510) | Why is MLX four times as fast, and can the gap be closed? | Mostly. When the GPU chooses the experts itself and runs many layers without waiting for the CPU, it writes 48 to 51 tokens a second with all experts in memory, and MLX 59 to 62. With half of them in memory the drive is the limit, and the gain is 2 to 3%. |
| Jan 1, [#509](https://github.com/vwulf/ettuge/pull/509) | How fast is MLX itself, called from Lean? | 71 tokens a second with the whole model in memory, against 62 for MLX's own Python script. The Lean program prepares the next token early. When it waits for each token as the script does, it writes 64. |
| Jan 1, [#526](https://github.com/vwulf/ettuge/pull/526) | Does a model that is really larger than memory run? | Yes. Qwen3.6 35B, 20.4 GB at 4 bits, writes 4.7 tokens a second on the same Mac with a fifth of its 10,240 experts in memory (5.8 GB in all), and 2.9 with a twentieth (4.0 GB). At 4.7, about 40% of the time goes to waiting for the drive. Other applications were open. |

## 7. libtorch, XLA and MLX {#frameworks}

One block, [ProofFormer's](proofformer-paper.pdf), is proved in Lean and then run through each framework. See [One Block, Three Ways](transformer-torch-jax-triton).

| When | Question | What came out |
| --- | --- | --- |
| Dec 16, [#262](https://github.com/vwulf/ettuge/pull/262) | Can the block be trained in plain Lean? | Yes: a student block learns to match a teacher block, with the tape's gradients checked against finite differences. |
| Dec 16, [#267](https://github.com/vwulf/ettuge/pull/267) | Does PyTorch's library give what the proved block gives? | To 4.4e-16, and its gradients to 7.7e-16. On Apple's GPU, in f32, to 2.4e-7 ([#312](https://github.com/vwulf/ettuge/pull/312)). |
| Dec 16, [#270](https://github.com/vwulf/ettuge/pull/270) to [#273](https://github.com/vwulf/ettuge/pull/273) | Do PyTorch's core operations follow a model written in Lean? | 304 operations agree on every random case. |
| Dec 17, [#274](https://github.com/vwulf/ettuge/pull/274) | Do PyTorch's own rewrite rules, used by compilers, give the same answers as the operations they replace? | Not always. Ten differences in 58 rules. |
| Dec 17, [#280](https://github.com/vwulf/ettuge/pull/280) | And the rules for gradients? | `hardsigmoid_backward` multiplies f64 numbers by a 1/6 that was rounded to f32. |
| Dec 17, [#287](https://github.com/vwulf/ettuge/pull/287) | The rest of the gradient rules? | One can write outside its memory: the gradient of max-pooling, when a window lies wholly in the padding. Reported as [pytorch#211042](https://github.com/pytorch/pytorch/issues/211042). |
| Dec 18, [#301](https://github.com/vwulf/ettuge/pull/301) | Two exercises from the Funcformer paper | The simple softmax for continuous functions stays 0.41 off at every size, and the faithful one gets to 3e-15. |
| Dec 18, [#302](https://github.com/vwulf/ettuge/pull/302) | Can seven Coursera assignments be redone from Lean? | Yes, checked against their graders. Two bugs turned up in the course's own helper code for word vectors. |
| Dec 19, [#320](https://github.com/vwulf/ettuge/pull/320) | Does XLA give what the proved block gives? | To 6.5e-16 over 500 random cases. A printer with one wrong operation fails every time. |
| Dec 20, [#324](https://github.com/vwulf/ettuge/pull/324) | Can a whole training step run on XLA? | Yes: 400 steps, loss 2.22 to 0.0205, the same curve as in Lean. |
| Dec 20, [#334](https://github.com/vwulf/ettuge/pull/334) | And on Apple's GPU through JAX's plugin? | To 3.1e-7 in f32. |
| Jan 1, [#509](https://github.com/vwulf/ettuge/pull/509) | Does Apple's MLX give what the proved block gives? | To 2.4e-7 on a Mac's GPU in f32, and its gradients to 4.7e-7. Two findings about MLX: its f64 `exp` on the CPU is right to about 7 digits only, and it runs OLMoE's published 4-bit file in 16-bit floats, which moves the logits by up to 8%. |

## 8. GPU kernels {#kernels}

See [GPU Kernels with tileproof](tileproof-use-examples). The package is [`tileproof`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/tileproof).

| When | Question | What came out |
| --- | --- | --- |
| Dec 18, [#304](https://github.com/vwulf/ettuge/pull/304) [#306](https://github.com/vwulf/ettuge/pull/306) | Do kernels written in Lean and printed as Triton compute the right thing? | Fifteen examples agree with simple references over 500 random shapes. |
| Dec 19, [#311](https://github.com/vwulf/ettuge/pull/311) | Can they be compiled without Python? | Yes. For 24 kernels the result is byte for byte what Triton's own driver gives. |
| Dec 20, [#325](https://github.com/vwulf/ettuge/pull/325) | How fast can they be on Apple's GPU? | Fusing steps and using the matrix hardware made multiplication 7.7 times faster, level with Apple's own library on an M1. |
| Dec 20, [#336](https://github.com/vwulf/ettuge/pull/336) [#338](https://github.com/vwulf/ettuge/pull/338) | Is a fused kernel the same function as the plain block? | Proved, over exact arithmetic. |
| Dec 31, [#503](https://github.com/vwulf/ettuge/pull/503) | Are they right and fast on a real NVIDIA GPU? | On an A100, all 2,160 cases are right. Seven kernels take 0.84 to 1.07 times as long as the same ones written by hand in Triton. For a whole block XLA is faster in exact f32 (680 against 1,173 µs), and ours is faster in f64 (711 against 822). The two were timed in different ways. |

## 9. Effects and concurrency {#effects}

These are tests of [Ele](ele-effects). Most of them looked for bugs, and the ones listed were fixed.

| When | Question | What came out |
| --- | --- | --- |
| Dec 23, [#395](https://github.com/vwulf/ettuge/pull/395) | What do random programs find in timeouts? | Work made of several sleeps that ended exactly at its deadline was cut off. |
| Dec 23, [#399](https://github.com/vwulf/ettuge/pull/399) | Do real runs follow the model of every allowed schedule? | After three bugs in clean-up and waiting were fixed. One never showed in 1,500 runs, only with a delay put there on purpose. |
| Dec 23, [#401](https://github.com/vwulf/ettuge/pull/401) | Do channels, files and clocks answer as the model says? | A failed write could leave a temporary file outside the folder it was meant to stay in. |
| Dec 23, [#403](https://github.com/vwulf/ettuge/pull/403) | Can each kind of bug be ruled out for good? | Partly: each has a proof for the part that is Lean code and a test for the rest. Writing the first proof found one more way out of the folder, through two links. |
| Dec 28, [#461](https://github.com/vwulf/ettuge/pull/461) | Can unchecked code get out of a container? | 36 checks, most of them attempts to escape, all held, with Docker and with gVisor. Judging 1,112 proofs inside took as long as outside. |
| Dec 29, [#481](https://github.com/vwulf/ettuge/pull/481) | Can a proved loop keep programs running on Kubernetes? | Yes, on a small local cluster. |
| Dec 30, [#492](https://github.com/vwulf/ettuge/pull/492) to [#495](https://github.com/vwulf/ettuge/pull/495) | What does Kubernetes do without saying so? | A folder mounted read-only can hold an inner drive that is still writable, and a misspelt folder name gives a new, empty one. Ele now checks for both before a program starts. |
| Jan 1, [#513](https://github.com/vwulf/ettuge/pull/513) | Do the Kubernetes checks pass on a Mac too? | After one fix. All four (copies kept running, datasets, services, secrets) pass on an M1 MacBook Air with Docker Desktop. The step that cuts a program off from the network had stopped at a file that Docker's Linux on a Mac has among the network interfaces. |
| Jan 1, [#521](https://github.com/vwulf/ettuge/pull/521) | Can programs with different rights share a small model? | Yes. SmolLM2, served from Lean on a local cluster, answers two programs that each see their own documents only. Neither reaches anything but the model, and the model reaches nobody. When its only copy was deleted in the middle, no answer was lost, after one fix: a call to a copy that was gone had waited a minute. |
| Jan 1, [#525](https://github.com/vwulf/ettuge/pull/525) | What does a larger model on that cluster bring, and can it answer several callers at once? | SmolLM2-1.7B answers 64% of the questions in plain words that are about a program's own documents, against 38% for the 135M, and is wrong half as often when it answers. It takes 7.6 GB and about 10 seconds an answer on four processors. Four callers in one pass are done in 60 seconds instead of 111. |

One small experiment shows why shared values need atomic updates: 1,000 fibers that each read a counter and then wrote it back left it at 236.

## 10. Long documents {#rlm}

See [λ-RLM in Lean](rlm-paper.pdf).

| When | Question | What came out |
| --- | --- | --- |
| Dec 15, [#244](https://github.com/vwulf/ettuge/pull/244) | Does λ-RLM work with a real model? | Gemini 3.5 Flash-Lite found one hidden line among 1,200 in 6 calls, which is the number the theory gives. |
| Dec 20, [#322](https://github.com/vwulf/ettuge/pull/322) | Does it summarise well? | Not at first: it described a quarter of a log as the whole log, because nothing told a part that it was one. Each part now knows its place, and it is proved that only the last step speaks for the whole document ([#326](https://github.com/vwulf/ettuge/pull/326)). |
| Dec 29, [#467](https://github.com/vwulf/ettuge/pull/467) | Is it better than looking up one passage? | Not for single facts. On reworded questions the 1.7B model, when it has to answer, gets 52% from one passage, 50% from the whole page and 27% from λ-RLM's tree, whose own instructions are written for larger models. |

## 11. Small models and a protocol {#paxos}

Twelve agents, each a small model that was told the Paxos protocol in words, have to agree on one value: three propose, nine accept, and five acceptors are a majority. A judge in Lean checks every answer, and what it counts as a grave mistake is what the theorems about Paxos need not to happen. The package is [`paxos-models`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/paxos-models).

| When | Question | What came out |
| --- | --- | --- |
| Jan 1 | Do twelve copies of one small model agree if they are told the rules? | Almost never. Of six models (SmolLM2 135M to 1.7B, Qwen3 0.6B to 4B) only Qwen3 4B did, in 3 of 20 runs. Qwen3 1.7B chose two values in 8 of 20. They forget what they promised and count wrongly. |
| Jan 1 | Does an example of a whole conversation help? | Only Qwen3 4B, and only with one proposer: 10 of 10. With competing proposers it was 0 of 10, with two values in 8. |
| Jan 1 | Do different models agree with each other? | No. Five models side by side on a MacBook Air: 0 of 72 runs. |
| Jan 1 | Is a model that was trained on Lean proofs better, if it is also shown Paxos in Lean with its proofs? | No. The 22,000 tokens fit in the prompt. Qwen3.5 4B agreed in 0 to 2 of 12 runs, trained or not. But with the Lean code in the prompt it broke its promises far less often: 3 times instead of 618. |
| Jan 2 | Can it be made impossible to choose two values, whatever a model says? | Yes, and it is proved. The agent's own program keeps its notes and holds back an answer that breaks a promise. That says nothing about getting to a decision. |
| Jan 2 | What does a very small model need to get there? | Little to decide, and few words. If the program counts and compares, and a note of a few words after each message says what it comes to, SmolLM2 360M and 1.7B and Qwen3 1.7B and 4B agree in 20 of 20 runs each. SmolLM2 135M and Qwen3 0.6B never do. But if 135M may only write one of the two messages that answer the event, it agrees in 20 of 20 too, without a guard, with all of its 1,147 turns right. Most of the protocol is then done by the program. |
| Jan 2 | Does thinking before the answer help, if the model only gets its notes and has to compare by itself? | Qwen3 4B, yes: 9 of 12 runs, against 0 of 20 at once. It takes about 20 seconds an answer. |
| Jan 2 | Does it work with every agent in a pod of its own on Kubernetes? | Yes. Twelve pods that share one SmolLM2 360M agree in all four scenes, one run each. That a stopped acceptor does no harm was checked with a stand-in for the model. |
| Jan 2 | Which of the two helps, the notes or the guard? | The notes, for getting there: with them and no guard four models agree in 20 of 20 runs each, and with the guard and only the rules in 0, 0, 0 and 2. The guard is what makes it certain that two values are never chosen. Qwen3 1.7B chose two in 8 of 20 runs with the rules alone, and behind the guard one value in all 20. |
| Jan 2 | Does a model act on a changed rule, if only the description changes? | Up to 1.7B parameters, almost never: the answers stay the same. From 4B on often for how many acceptors are needed, partly for which number wins, and almost never for which value is taken. |
| Jan 2 | Can the rule be given in Lean alone? | Yes, from 4B on, and a bare definition worked better than words: Qwen3 4B was right under both counts in 37 of 48 questions, against 17. Theorem statements without the definition did not help. Our training on Lean proofs changed nothing: 138 of 480, and 131 before it. Goedel-Prover-V2 8B scores 0, because it writes Lean code or a discussion where one line is asked for. |
| Jan 2 | Can an edit of the KV cache after the prompt stand in for the changed rule? | No, for SmolLM2 360M and Qwen3 1.7B. A mean difference learned from other questions was added to the values of the last token, at strengths from 1 to 40. SmolLM2 was pushed to one answer for every question, and Qwen3 hardly changed. Examples of the rule in the prompt did not teach it either. |
| Jan 2 | Does agreement behind the guard show that a model understood anything? | Not by itself. A program that always goes ahead, with no model in it, also agrees in 20 of 20 runs. The guard holds back its mistakes. The share of right answers tells more: as a proposer that program is right in 49% of its turns, SmolLM2 360M in 93%. |
| Jan 2 | Can something smaller than a language model decide? | Yes, if it reads typed fields. A network of 41 whole numbers agreed in all 400 runs without a guard, and is proved to answer as the protocol does. Its predecessor had passed 16,844 tests, and the proof found the case where it was wrong. TAMEV-Micro, which picks from a list, was no better than always picking the first option (54 of 90 turns). With a last layer trained on 60 turns it was right in the 30 others, which are worded alike. |
| Jan 2 | What must an agent still know if it crashes and begins again? | What it promised and accepted, its number, and the value it was told of, written down before it answers. With that the proof of agreement still holds, and 1,000 of 1,000 runs agreed. Without it 2 values were chosen in 5 runs. Real processes that were killed at random broke no rule, unless they answered first and wrote afterwards. With models inside, and with a network that is split at first, 29 of 30 runs agreed. |

## 12. What did not work {#negative}

- **Telling a small model a rule by an edit of its KV cache** (section 11).
- **Found theorems for a 4B model.** They did not help untrained, and practice did not teach it to use them (section 1).
- **Original proofs as extra examples.** The model's own proofs were enough (section 1).
- **Mathlib practice for our own code.** It helped on Mathlib only (section 1).
- **A model for choosing tactics.** Trying them all is cheaper (section 2).
- **The sure index for the cache.** The bounds of each block come with a proof, and could rule nothing out (section 4).
- **A second model as a guesser at this size.** It hardly pays, because the large model is small too (section 4).
- **Training the small re-reader for 15 minutes, rewording the question with a model, and reading 40 passages instead of 20** (section 5).
- **Keeping the most used experts instead of the last used.** 86% against 84% (section 6).

## Tool and computational resource disclosure {#tool-and-computational-resource-disclosure}

The Lean code, the experiments and this page were written in sessions with Claude (Anthropic) in Claude Code, at the author's direction, this page with Claude Opus 5.6. The numbers were copied from the packages' READMEs and the pull requests linked in each row. They are measurements and are not machine-checked. Most runs used GitHub's machines, a shared cloud machine or a MacBook Air with an M1. The training runs and the NVIDIA tests used a rented A100.

## References {#references}

- The packages and their READMEs: [`src/main/lean`](https://github.com/vwulf/ettuge/tree/master/src/main/lean).
- The papers: [Ele](ele-paper.pdf), [EleAi](eleai-paper.pdf), [λ-RLM in Lean](rlm-paper.pdf), [ProofFormer](proofformer-paper.pdf), [torchproof](torchproof-paper.pdf), [jaxproof](jaxproof-paper.pdf), [tileproof](tileproof-paper.pdf), [lmproof](lmproof-paper.pdf), [Serving](lmproof-kv-paper.pdf), [Look It Up](lookup-paper.pdf) and [Paxos Told to Small Language Models](paxos-paper.pdf) (PDFs, drafts). Each names the outside work it builds on.
