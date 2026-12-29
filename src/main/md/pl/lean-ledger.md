# The Ledger: What the Lean Stack Proves, Tests and Trusts

*Dec 23, 2026 · Vishwas*

> The ledger is written in Lean, one file in each package ([how](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ledger)), and a Lean program makes this page from those. A claim marked proved names its theorem in code: if the name is wrong, or the proof uses `sorry` or an axiom beyond Lean's three standard ones, the package does not build. The page says where a proof also trusts compiled code. CI checks that each test named here is run by a workflow.

The [Lean stack](../Essays/lean-stack) has proofs about models and tests of the code around them. It is easy to read a proof as saying more than it does. This page says for each claim which it is.

| Mark | It means | Claims |
|---|---|---|
| **proved** | a theorem that Lean checks, about the definitions in the code | 86 |
| **tested** | a program in CI checks it, on examples or random inputs; it can still be false | 45 |
| **trusted** | assumed: Lean cannot see it, and no test is about it alone | 5 |
| **open** | not known to hold, or not stated yet | 13 |

Where numbers appear, most proofs are about exact arithmetic, and that `Float` comes close is tested, never proved. A few hold on `Float` bit for bit, because the two programs they compare do the same operations in the same order. Their claims say so.

## Ele, fibers

| Claim | Mark | By |
|---|---|---|
| Every run of the pure scheduler is one of the schedules of the trace model | proved | [`traced_replays`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/TraceSched.lean) |
| Every program on the pure scheduler comes to a stop, and no fiber starves | proved | [`traced_ends`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Progress.lean), [`turn`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Progress.lean), [`pass_none`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Progress.lean) |
| In a finished run, every finalizer was started exactly once | proved | [`finalizers_once`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/TraceLaws.lean), [`traced_finalizers_once`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/TraceSched.lean) |
| A timeout ends by its deadline, on the virtual clock and one fiber | proved | [`timeout_by_deadline`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Clock.lean) |
| A timeout as a race of fibers ends by its deadline, if the finalizers in it neither sleep nor fail | proved | [`timeout_by_deadline`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Deadline.lean), [`timeout_by_deadline_chan`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Deadline.lean) |
| `collectAll` answers in order, or with its first failure, on every schedule | proved | [`collectAll`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Gather.lean), [`replayed`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Gather.lean), [`EndsIn.run`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Gather.lean), [`run_chan`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Gather.lean) |
| `collectAll` takes as long as its slowest child | tested | [`ele-props`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele-props) |
| A semaphore of *k* permits admits at most *k*, and loses none to an interruption, on every schedule | proved | [`permits_kept`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Permits.lean), [`permits_bound`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Permits.lean), [`permits_back`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Permits.lean) |
| Every run of the scheduler with channels (`Chan.run`) is one of the model's schedules, and comes to a stop | proved | [`chan_replays`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/ChanSched.lean), [`chan_ends`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/ChanSched.lean) |
| When a run with channels is stuck, no two of the fibers left could serve each other | proved | [`chan_stuck`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/ChanSched.lean) |

## Ele, runtime

| Claim | Mark | By |
|---|---|---|
| Every run on real threads replays on the trace model | tested | [`ele-props`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele-props), [ele-soak.yml](https://github.com/vwulf/ettuge/blob/master/.github/workflows/ele-soak.yml) |
| The recorder writes down what happened, in time | trusted | it runs in `IO`, outside Lean's logic |
| Lean's tasks, `IO.Ref` and stop tokens do what their documentation says | trusted | they are not Lean code that can be reasoned about |

## Ele, handlers

| Claim | Mark | By |
|---|---|---|
| The pure `Files` and `Http` handlers obey the rules of the model | proved | [`memory_follows`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/TracePure.lean), [`served_follows`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/TracePure.lean) |
| The real `Chan`, `Files`, `Clock`, `Random`, `Var` and `Http` handlers obey them | tested | [`ele-props`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele-props) |
| A normalized path, and the temporary file beside it, stays inside the jail | proved | [`normalize_safe`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Files.lean), [`beside_dir`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Files.lean) |
| No link on the disk leads out of the jail | tested | [examples](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/FilesExamples.lean), [Jailed filesystem MCP server survives a traversal suite](https://github.com/vwulf/ettuge/blob/master/.github/workflows/ele-check.yml) |
| What is written to a file at a position is read back, and the rest of the file stays as it was, in the model | proved | [`slice_splice`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/RandomAccess.lean), [`slice_splice_apart`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/RandomAccess.lean), [`runMemory_write_read`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/RandomAccess.lean) |
| A real file, read through the system's cache or past it, answers as that model | tested | [`ele-props`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele-props) |
| A cache of any size, with any rule for what to keep, changes no answer and keeps its size | proved | [`find?_holds`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Cache.lean), [`insert_holds`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Cache.lean), [`insert_size`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Cache.lean), [`find?_size`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Cache.lean) |
| A value just put in a cache is there, and the one dropped for it was the least worth keeping | proved | [`insert_finds`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Cache.lean), [`evict_least`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Cache.lean), [`insert_synced`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Cache.lean), [`find?_synced`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Cache.lean), [`erase_synced`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Cache.lean) |
| A hint to fetch ahead changes no result, and no more results are kept than allowed | proved | [`run_hint`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Ahead.lean), [`push_size`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Ahead.lean), [`take_size`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Ahead.lean) |
| Every block that a text's beginning is found in is right for that text, whichever way it is looked up, and no hash is trusted | proved | [`find_spec`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Prefix.lean), [`add_spec`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Prefix.lean) |
| Many texts written at once in one bounded memory: each gets what it would get alone, whatever the lookup and the order, also after a pause | proved | [`alone`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/BatchingLaws.lean) |
| All of them are finished, once each, within a number of steps known beforehand | proved | [`all_done`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/BatchingLaws.lean) |
| No block in use is free, and a block that a pass writes to is in one text's table only | proved | [`good`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/BatchingLaws.lean), [`fill_spec`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/BatchingLaws.lean) |
| Threads that work ahead at once get the right values and do no piece of work twice | tested | [`ele-props`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele-props) |
| The search for the nearest returns the k best of all, best first, and there is no other right answer | proved | [`search_best`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Nearest.lean), [`search_complete`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Nearest.lean), [`best_unique`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Nearest.lean), [`search_best`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Keywords.lean) |
| Vectors are compared by their exact dot product, which cannot overflow, and none that is closer is left out | proved | [`dot_exact`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Vectors.lean), [`nearest_best`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Vectors.lean) |
| A row added to a table of vectors is read back, the others stay as they were, and the table survives its file | proved | [`at_pushRow`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Vectors.lean), [`decode_encode`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Vectors.lean) |
| Rounding a vector to 16 bits a number leaves the order of the passages as it was | open | the order is exact for the rounded vectors; what rounding does to close scores is not bounded by a proof |
| The line decoder in use is the one whose laws are proved | tested | [`ele-props`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele-props) |
| `Http` over TLS and real networks | open | the checks use plain HTTP to a server on the same machine |
| libcurl, and the C bindings to it and to the system's file calls, are correct | trusted | C code; the tests exercise it |

## Ele, containers

| Claim | Mark | By |
|---|---|---|
| A program performs no operation that its effect row does not allow | proved | [`uses_le`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Perms.lean), [`uses_offline`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Perms.lean), [`uses_no_files`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Perms.lean) |
| Without the network in the row, a container is told to have none; without files, to show none | proved | [`offline`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Sandbox.lean), [`no_files`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Sandbox.lean), [`read_only`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Sandbox.lean), [`offline`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Sealed.lean), [`no_files`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Sealed.lean) |
| Nothing that a job says becomes an option of the container engine | proved | [`options_known`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Sandbox.lean), [`argv_split`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Sandbox.lean), [`fields_render`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Sandbox.lean) |
| Code in a container does not get out of it, under Docker's own runtime and gVisor's | tested | [Code that tries to leave its container](https://github.com/vwulf/ettuge/blob/master/.github/workflows/ele-check.yml), [The same under gVisor](https://github.com/vwulf/ettuge/blob/master/.github/workflows/ele-check.yml) |
| Docker and gVisor do what their options say | trusted | the tests try it, on the attempts we thought of |

## EleAi

| Claim | Mark | By |
|---|---|---|
| Model loops are bounded, answers are typed, streams are cut or retried as documented | tested | [Streams that are cut (ele-ai ask --stream)](https://github.com/vwulf/ettuge/blob/master/.github/workflows/ele-check.yml), [Retries under injected 429s, through two providers](https://github.com/vwulf/ettuge/blob/master/.github/workflows/ele-check.yml) |
| Every citation of `Lookup.answer` is a passage that the search found, with a quote that stands in it | proved | [`isFound`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/EleAi/Lookup.lean), [`enough`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/EleAi/Lookup.lean), [`inText`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/EleAi/Lookup.lean) |
| `Lookup.answer` asks the model at most once, and once more if it may answer from memory | proved | [`answer_calls`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/EleAi/Lookup.lean), [`answer_nothing`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/EleAi/Lookup.lean) |
| The cited sentence supports the answer | open | measured in lmproof-search on questions with known answers |
| `AI.chat` makes at most its number of model calls | open | bounded by its fuel; no theorem states it yet |

## EleTts

| Claim | Mark | By |
|---|---|---|
| The plan keeps every turn once, in order, within the provider's limit on speakers | proved | [`plan_flatten`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/EleTts/Script.lean), [`plan_atMostTwo`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/EleTts/Script.lean), [`plan_one`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/EleTts/Script.lean) |
| Audio passes through the native transport unchanged | tested | [Speech through the native transport (fake OpenAI and Gemini speech servers)](https://github.com/vwulf/ettuge/blob/master/.github/workflows/ele-check.yml) |

## λ-RLM

| Claim | Mark | By |
|---|---|---|
| At most *k*ᵈ leaves, which read the text once, in order | proved | [`leaves_le`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/EleRlm/Plan.lean), [`flatten_leaves`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/EleRlm/Plan.lean) |
| The walk makes the calls that the tree predicts | proved | [`phi_walk_calls`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/EleRlm/Calls.lean) |
| The same from call sites down to model calls, with retries of typed answers and in parallel | open | a typed call may take several completions |
| Recorded runs give the same answer and count of calls | tested | [Cassettes (record, replay with no server, replay committed sessions)](https://github.com/vwulf/ettuge/blob/master/.github/workflows/ele-check.yml) |

## ProofFormer

| Claim | Mark | By |
|---|---|---|
| The block does not depend on the order of its tokens | proved | [`run_perm`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Proofs/Vec.lean) |
| The tensor block is the block of the proofs | proved | [`run_dense`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Tensor.lean) |
| The fast CPU backend (`Flat`) agrees with the proved one (`Dense`) | tested | [`proofformer-tensor-suite`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer) |
| The tape's forward pass is the tensor block, bit for bit on floats | proved | [`lossAndGrad_forward`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Autodiff.lean) |
| The backward pass sums the chain rule over any graph of operations | proved | [`backwardOf_sound`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Tape.lean) |
| The tape's gradients are the derivatives, over the reals | proved | [`lossAndGrad_hasFDerivAt`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Proofs/Autodiff.lean), [`lossAndGrad_directional`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Proofs/Autodiff.lean) |
| On floats, the tape's gradients agree with finite differences | tested | [`proofformer-train`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer) |
| The continuous block in tensor form is the one on functions | tested | [`proofformer-tensor-suite`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer) |
| How well truncated series approximate ReLU and softmax | open | no theorem bounds the error |
| How far results in `Float` are from those over the reals | open | Lean's `Float` is opaque; every numeric check has a tolerance |

## libtorch model

| Claim | Mark | By |
|---|---|---|
| The model's index operations read the entries that their rules say | proved | [`get_tabulate`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model/AtenModel/Tensor.lean), [`get_permuteCore`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model/AtenModel/Shape.lean), [`get_reduceWith`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model/AtenModel/Reduce.lean) |
| libtorch computes what the model says, for 306 operations, and for the backward ones | tested | [`aten-model-check`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model) |
| LU, determinant, solve, inverse, Cholesky, QR and Jacobi in the model satisfy their laws | proved | [`luPLU_mul`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model-proofs/AtenModelProofs/LU.lean), [`detMat_eq_det`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model-proofs/AtenModelProofs/Det.lean), [`luSolve_mul`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model-proofs/AtenModelProofs/Solve.lean), [`invMat_spec`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model-proofs/AtenModelProofs/Solve.lean) |

## torchproof

| Claim | Mark | By |
|---|---|---|
| The generated bindings call the libtorch functions they name | tested | [`torchproof-ops`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/torchproof), [`torchproof-smoke`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/torchproof) |
| ProofFormer's block on libtorch agrees with the proved one | tested | [`proofformer-torch-check`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer-torch) |

## jaxproof

| Claim | Mark | By |
|---|---|---|
| The program traced for XLA means ProofFormer's block | proved | [`eval_run_block`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/jaxproof/JaxProof/Faithful.lean) |
| XLA computes that meaning, and its gradients agree with the tape's | tested | [`jaxproof-check`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/jaxproof) |
| The printer writes each operation as its StableHLO operation | trusted | a wrong name is caught only if the numbers change |

## tileproof

| Claim | Mark | By |
|---|---|---|
| The six kernels compute ProofFormer's block, for every shape and tile size, in exact arithmetic | proved | [`blockProgram_eq_spec`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/BlockExact.lean) |
| The interpreter agrees with the references in `Float` | tested | [`tileproof-check`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof) |
| Triton's compiler accepts every printed kernel and computes the same | tested | [tileproof-check.yml](https://github.com/vwulf/ettuge/blob/master/.github/workflows/tileproof-check.yml), [`tileproof-compile`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof) |
| The kernels on an NVIDIA GPU | open | never run on one; the checks run Triton's IR on a CPU |
| Online softmax is softmax, and no factor exceeds one | proved | [`result_eq_softmax`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof-proofs/TileProofProofs/OnlineSoftmax.lean), [`factors_le_one`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof-proofs/TileProofProofs/OnlineSoftmax.lean) |

## lmproof, shared core

| Claim | Mark | By |
|---|---|---|
| The tokenizers' `decode` undoes `encode` | proved | [`decode_encode`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Bpe.lean), [`decode_encodeChars`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/HfTokenizer.lean) |
| Token ids are Hugging Face's | tested | [`lmproof-hf-tok`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof) |
| safetensors files are read and written without loss | tested | [`lmproof-st`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof) |
| A resumed training run is the uninterrupted one, bit for bit | tested | [`lmproof-train`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof) |
| Decoding with the KV cache is the full recomputation, bit for bit | proved | [`prefill_logits`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/CacheExact.lean) |
| Greedy speculative decoding writes the tokens of plain greedy decoding, for any model whose cache can be cut back and any way of guessing | proved | [`write_eq`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Speculative.lean), [`generate_eq`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/SpeculativeExact.lean) |
| After every round, both models' caches are those of the text so far without its last token | proved | [`rounds_hold`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Speculative.lean), [`drafted_lawful`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Speculative.lean) |
| The rule for keeping or replacing a guess gives exactly the large model's probabilities, in whole-number weights | proved | [`replace_mean`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Draws.lean) |
| Speculative decoding with sampling gives every output exactly the probability it has when the model draws one token at a time | proved | [`write_mean`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/SpeculativeSampling.lean), [`generate_mean`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/SpeculativeSampling.lean) |
| The compiled decoder does what its definitions say | tested | [`lmproof-decode`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof), [`lmproof-smol`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof) |
| On floats, the training gradients agree with finite differences | tested | [`lmproof-model`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof), [`lmproof-lora`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof) |

## lmproof, evals

| Claim | Mark | By |
|---|---|---|
| The pick is the first best choice, and accuracy counts the right picks | proved | [`judge_right`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Eval.lean), [`runWith_counts`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Eval.lean) |
| Sharing the context's cache gives the scores of running each choice in full, bit for bit | proved | [`scoreItem_eq`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/EvalExact.lean) |
| The order of the choices does not matter, unless two tie for the first place | proved | [`scoreItem_shuffle`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/EvalExact.lean) |
| The scores behind the picks are the model's log-likelihoods | tested | [`lmproof-eval`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof) |

## lmproof, models

| Claim | Mark | By |
|---|---|---|
| Decoder (SmolLM2-135M): logits are PyTorch's | tested | [`lmproof-smol`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof) |
| LoRA: loss, gradients and merge are PEFT's | tested | [`lmproof-lora`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof) |
| Mixture of experts: dispatch is the dense mixture | proved | [`dispatch_eq_dense`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Moe.lean), [`net_dispatch_eq_dense`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Moe.lean) |
| Latent attention: the absorbed form is the decompressed one | proved | [`headAbsorbed_eq`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Mla.lean), [`net_absorbed_eq`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Mla.lean) |
| Latent attention: decoding from latents and shared RoPE keys alone gives the absorbed forward pass bit for bit, MoE layers included | proved | [`prefill_logits`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/MlaExact.lean), [`step_exact`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/MlaExact.lean), [`dispatch_eq_routed`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Moe.lean) |
| Latent attention: the cache has the rank plus the RoPE width in numbers per token and layer | proved | [`prefill_size`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/MlaExact.lean) |
| BERT without positions: permuting the tokens permutes the output | proved | [`equivariant_encoder`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Bert.lean) |
| ViT: cutting into patches is a bijection | proved | [`unpatchify_patchify`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Vit.lean), [`patchify_unpatchify`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Vit.lean) |
| CLIP: the loss is symmetric in its two towers | proved | [`clipLoss_swap`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Clip.lean) |
| Mamba: the parallel scan is the recurrence | proved | [`scanDC_states`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Mamba.lean), [`net_parallel`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Mamba.lean) |
| Gated DeltaNet: the chunked form is the recurrent one | proved | [`chunked_eq`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/DeltaNet.lean), [`net_chunked`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/DeltaNet.lean) |
| Flow matching: along the exact field, Euler's method on any schedule returns the data | proved | [`sample_exact_to_data`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Dit.lean) |
| Fourier neural operator: on band-limited functions, the spectral layer does not depend on the grid | proved | [`spectral_sample`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Fno.lean) |
| EGNN: turning and moving the input turns and moves the output | proved | [`run_equivariant`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Egnn.lean) |
| Evoformer: the order of the residues does not matter | proved | [`run_perm`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Evoformer.lean) |
| TAMEV-Micro: the order of the options does not matter | proved | [`decide_reorder`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Tamev.lean) |
| MiniLM for search: token ids in any script are `tokenizers`', vectors, scores and margins are PyTorch's | tested | [`lmproof-minilm`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof) |
| LastKV: with one chunk it is the A1 decoder, bit for bit | proved | [`one_chunk`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/LastKVExact.lean) |
| LastKV: decoding from the last layer's cache is the chunked forward pass, bit for bit | proved | [`logits_eq`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/LastKVExact.lean), [`prefill_logits`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/LastKVExact.lean) |
| LastKV: after T tokens the cache holds C·⌊T/C⌋ + L·(T mod C) rows | proved | [`rows_prefill`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/LastKVExact.lean) |
| LastKV: gradients through the shared history agree with finite differences, and it trains | tested | [`lmproof-lastkv`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof) |
| Those models on real or random weights agree with their Python references | tested | [`lmproof-moe`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof), [`lmproof-mla`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof), [`lmproof-bert`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof), [`lmproof-vit`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof), [`lmproof-clip`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof), [`lmproof-mamba`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof), [`lmproof-deltanet`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof), [`lmproof-dit`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof), [`lmproof-fno`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof), [`lmproof-egnn`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof), [`lmproof-evoformer`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof), [`lmproof-tamev`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof) |
| On libtorch, XLA and tileproof the models (all but TAMEV-Micro) compute the same | tested | [`lmproof-torch-check`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-torch), [`lmproof-jax-check`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-jax), [`lmproof-tile-check`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-tile) |

## lmproof, gradients

| Claim | Mark | By |
|---|---|---|
| The decoder's training gradient is the derivative of its loss, over the reals | proved | [`lossAndGrad_hasFDerivAt`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-proofs/LMProofProofs/Decoder.lean), [`lossAndGrad_directional`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-proofs/LMProofProofs/Decoder.lean) |
| So is LoRA's, for the adapters on a frozen model | proved | [`lora_hasFDerivAt`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-proofs/LMProofProofs/Lora.lean), [`targets_fits`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-proofs/LMProofProofs/Lora.lean) |
| Every layer's backward map is the transpose of its derivative, over the reals | proved | [`matNT_adjoint`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-proofs/LMProofProofs/Vjp.lean), [`embed_adjoint`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-proofs/LMProofProofs/Vjp.lean), [`rmsnorm_adjoint`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-proofs/LMProofProofs/Vjp.lean), [`rotate_adjoint`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-proofs/LMProofProofs/Vjp.lean), [`attention_adjoint`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-proofs/LMProofProofs/Vjp.lean), [`swiglu_adjoint`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-proofs/LMProofProofs/Vjp.lean), [`crossEntropy_adjoint`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-proofs/LMProofProofs/Vjp.lean) |

## lmproof-kv, a KV cache on an SSD

| Claim | Mark | By |
|---|---|---|
| With every block loaded, decoding from a lawful store is the ordinary KV cache, bit for bit | proved | [`prefill_perLayer`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-kv/LMProofKv/Exact.lean), [`prefill_perLayer_logits`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-kv/LMProofKv/Exact.lean) |
| With every block loaded, it is LastKV, bit for bit | proved | [`prefill_lastKV`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-kv/LMProofKv/Exact.lean), [`prefill_lastKV_logits`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-kv/LMProofKv/Exact.lean) |
| The same for any decoder whose rows are as wide as it says | proved | [`prefill_all`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-kv/LMProofKv/Exact.lean) |
| DeepSeek's latent attention on the store keeps only compressed rows, and with every block loaded gives the whole absorbed forward pass, bit for bit | proved | [`prefill_all`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-kv/LMProofKv/Latent.lean), [`prefill_all_logits`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-kv/LMProofKv/Latent.lean) |
| The index has the box of every stored block, and its rounded keys if the policy keeps them, for any policy and any picker that only reads | proved | [`prefill_index`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-kv/LMProofKv/Exact.lean), [`choice_reads`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-kv/LMProofKv/Exact.lean), [`exactTop_reads`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-kv/LMProofKv/Exact.lean) |
| A box's bound is at least the score of every row in it, in any arithmetic that rounds monotonically | proved | [`score_le_bound`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-kv/LMProofKv/Bound.lean), [`orderedArith`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-kv/LMProofKv/Bound.lean) |
| The exact search never leaves out one of a head's k best rows | proved | [`exactTop_sound`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-kv/LMProofKv/Bound.lean), [`exactTop_top`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-kv/LMProofKv/Bound.lean) |
| Any two lawful stores, and any distance for fetching ahead, give the same logits and state | proved | [`prefill_same`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-kv/LMProofKv/Same.lean), [`choice_same`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-kv/LMProofKv/Same.lean), [`exactTop_same`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-kv/LMProofKv/Same.lean) |
| A pool of any size, with any rule for what to keep, changes no answer and keeps its size | proved | [`pooled_lawful`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-kv/LMProofKv/Pool.lean), [`prefill_pooled`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-kv/LMProofKv/Same.lean), [`pooled_size`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-kv/LMProofKv/Pool.lean) |
| One pass over many tokens, of one text or several, gives the logits and the caches of one token at a time, bit for bit | proved | [`forward_exact`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-kv/LMProofKv/BatchExact.lean) |
| Speculative decoding, checking all of a round's guesses in one pass, writes the tokens of greedy decoding, whatever makes the guesses | proved | [`generate_eq`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-kv/LMProofKv/Speculative.lean) |
| After every round of speculative decoding, the large model's cache and the drafting model's are those of one token at a time | proved | [`caches_right`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-kv/LMProofKv/Speculative.lean) |
| A model that drafts for itself has every guess accepted | proved | [`same_model_accepts`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-kv/LMProofKv/Speculative.lean) |
| With sampling, every output of speculative decoding is exactly as likely as when the model draws one token at a time, given equally likely draws | proved | [`sample_mean`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-kv/LMProofKv/SpeculativeSampling.lean) |
| Whatever is drawn, both caches are right after every round, and a model that drafts for itself has every guess kept | proved | [`sample_caches`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-kv/LMProofKv/SpeculativeSampling.lean), [`sample_accepts`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-kv/LMProofKv/SpeculativeSampling.lean) |
| Attention over blocks that texts share gives the logits of one token at a time, bit for bit | proved | [`pass_exact`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-kv/LMProofKv/PagedExact.lean), [`model_lawful`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-kv/LMProofKv/PagedExact.lean) |
| Many requests served from one bounded memory: each gets, token for token, what greedy decoding writes for it alone, whatever it shares and however often it was paused, and all are finished | proved | [`engine_exact`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-kv/LMProofKv/PagedExact.lean), [`engine_done`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-kv/LMProofKv/PagedExact.lean) |
| The bound holds and the search is right on `Float` | tested | [`lmproof-kv-check`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-kv) |
| The file behaves as a lawful store, also when blocks are read ahead by other threads, and a cut or damaged file resumes at its last good chunk | tested | [`lmproof-kv-check`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-kv) |
| Latent attention on disk: every block, pickers, a pool, reading ahead, and a cut or damaged file, on random models and yujiepan/deepseek-v3.1-tiny-random | tested | [`lmproof-kv-check`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-kv) |
| The checksum, the conversion of numbers, the decoder's inner loops and the index of rounded keys in C equal their Lean definitions | tested | [`lmproof-kv-check`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-kv) |
| The compiled code, its C included, does the same for texts cut anywhere, and so does speculative decoding with good, bad and absurd guesses | tested | [`lmproof-kv-check`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-kv) |
| The compiled engine, its C included, does the same for every lookup and order, blocks and memories of several sizes, and requests that come meanwhile | tested | [`lmproof-kv-check`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-kv) |
| The compiled code of speculative sampling gives the exact probabilities, counted out for tiny models, and its generator's numbers pass a chi-square test | tested | [`lmproof-kv-check`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-kv) |
| A text whose cache is handed to another process as bytes goes on as if it had never moved, bit for bit | tested | [`lmproof-kv-check`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-kv) |
| Which stored rows a trained latent-attention model needs, and which pickers find them | open | the checkpoint in the tests has random weights |
| Speed with a GPU, and recall in other models and beyond 4,000 tokens | open | reads were timed with a wait in place of the model, and recall was measured on SmolLM2 of up to 1.7B parameters, with made-up facts |

## lmproof-search, passages for a small model

| Claim | Mark | By |
|---|---|---|
| The compiled search, dot products and file format do what their definitions say, and the encoder's loops in C give Lean's bits | tested | [`lmproof-search`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-search) |
| The search finds the right passage more often than keyword search | open | measured on 60 questions about this site in two wordings, which Claude wrote and nobody has checked |
| A reply names the passage that it is from, or says that nothing fits | open | the citation is proved in Ele (`Lookup.Cite`); whether the answer is right is measured, at 135M, 360M and 1.7B |

## servesim, language model servers under traffic in virtual time

| Claim | Mark | By |
|---|---|---|
| Every request gets exactly its tokens, and no server sets aside more memory than it has | tested | [`servesim`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/servesim) |
| One machine with prompts of one length waits as an M/D/1 queue does, and every start is the one worked out by hand | tested | [`servesim`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/servesim) |
| With three speeds taken from SmolLM2 on a CPU, the simulator predicts when a long prompt's first token comes and how long streams wait | tested | [`servesim`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/servesim) |
| For a 70B model on 32 A100s, splitting keeps a tight promise for each token and chunks a tight one for the first, as a published study found | tested | [`servesim`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/servesim) |
| The rates at which splitting beats chunking on real GPUs | open | the pass times are a roofline model with an assumed overhead for each pass, one length in the published comparison is chosen to fit, and the lengths of prompts and answers are partly assumed |

## The papers

Every theorem, proposition, lemma and corollary of the stack's papers: 210, of which 208 are proved in Lean. The others are argued on paper only:

- [ProofFormer](proofformer-paper.pdf), Corollary 7.7: The kernel application is exact on polynomials. It follows from Theorem 7.5 by linearity.
- [The Models of lmproof](lmproof-paper.pdf), Proposition 2.20: Resume is exact. `lmproof-train --check` tests it bit for bit.

### Ele

[PDF](ele-paper.pdf) · 33 of 33 proved in Lean

| | Claim | Proved by |
|---|---|---|
| Proposition 2.5 | Monad laws | [`pure_bind`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Core.lean), [`bind_pure`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Core.lean), [`bind_assoc`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Core.lean) |
| Lemma 3.2 | Removal is derivable | [`Remove.head`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Row.lean), [`Remove.tail`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Row.lean) |
| Theorem 4.2 | β-law | [`handle_send_bind`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Row.lean), [`handleS_send_bind`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Row.lean) |
| Theorem 4.3 | Fusion | [`handle_bind`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Row.lean) |
| Theorem 4.4 | Commutation | [`handle_bind_ret`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Row.lean) |
| Lemma 5.2 | Handling a failure | [`handle_fail`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Abort.lean) |
| Theorem 5.3 | Laws of Abort | [`fail_bind`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Abort.lean), [`run_fail_bind`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Abort.lean), [`run_pure`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Abort.lean), [`recover_fail`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Abort.lean), [`tryCatch_fail_bind`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Abort.lean), [`tryCatch_pure`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Abort.lean), [`mapError_fail`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Abort.lean), [`orElse_fail`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Abort.lean), [`fold_fail`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Abort.lean) |
| Theorem 5.4 | Laws of Env | [`run_get_bind`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Env.lean), [`run_bind`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Env.lean) |
| Theorem 5.5 | Laws of Var | [`run_set_get`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Var.lean), [`run_set_set`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Var.lean), [`run_update`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Var.lean) |
| Theorem 5.6 | Laws of Emit | [`runFrom_emit_bind`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Emit.lean), [`runForeach_emit_bind`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Emit.lean) |
| Theorem 6.2 | Release on success and on failure | [`ensuring_pure`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Resource.lean), [`ensuring_fail_bind`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Resource.lean), [`acquireRelease_fail`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Resource.lean), [`acquireRelease_acquire_fail`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Resource.lean) |
| Theorem 6.4 | Laws of scopes | [`run_ensure_pure`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Scope.lean), [`run_ensure_fail`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Scope.lean), [`run_ensure_ensure`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Scope.lean) |
| Theorem 6.5 | Exactly once, newest first | [`run_ensureAll_pure`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Scope.lean), [`run_ensureAll_fail`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Scope.lean) |
| Theorem 7.2 | A timeout ends by its deadline | [`timeout_by_deadline`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Clock.lean) |
| Theorem 7.3 | Retries are bounded | [`retry_attempts`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Retry.lean), [`retry_stop`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Retry.lean) |
| Proposition 8.4 | Laws of the scheduler | [`run_zero`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Async.lean), [`run_pure`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Async.lean), [`run_yield_bind`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Async.lean), [`run_awaitAll_bind`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Async.lean), [`run_sleep_bind`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Async.lean) |
| Theorem 8.5 | Handler order is the memory model | [`counter_shared`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Examples.lean), [`counter_copied`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Examples.lean) |
| Theorem 8.6 | Interruption | [`interrupt_stops`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Async.lean), [`stopped_over`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Async.lean), [`stopped_ensuring`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Async.lean) |
| Proposition 8.9 | Laws of channels | [`run_make_recv`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Chan.lean), [`run_send_recv`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Chan.lean), [`run_bounded_full`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Chan.lean) |
| Theorem 9.1 | The rate law | [`admits_spaced`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Meter.lean) |
| Theorem 11.3 | Laws of every trace | [`finalizers_once`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/TraceLaws.lean), [`finalizers_inside_out`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/TraceLaws.lean), [`final_completes`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/TraceLaws.lean), [`interrupt_quiet`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/TraceLaws.lean), [`joined_ended`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/TraceLaws.lean), [`ended_children`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/TraceLaws.lean), [`ended_silent`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/TraceLaws.lean), [`sleep_long`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/TraceLaws.lean) |
| Theorem 11.4 | The scheduler is a schedule | [`traced_replays`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/TraceSched.lean), [`traced_finalizers_once`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/TraceSched.lean) |
| Theorem 11.5 | Progress | [`traced_ends`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Progress.lean), [`traced_result`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Progress.lean), [`pass_none`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Progress.lean), [`turn`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Progress.lean) |
| Theorem 11.6 | The scheduler with channels | [`chan_replays`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/ChanSched.lean), [`chan_finalizers_once`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/ChanSched.lean), [`chan_ends`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/ChanSched.lean), [`chan_stuck`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/ChanSched.lean) |
| Theorem 11.7 | Semaphores | [`permits_kept`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Permits.lean), [`permits_bound`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Permits.lean), [`permits_back`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Permits.lean) |
| Theorem 11.8 | Timeouts on the scheduler | [`timeout_by_deadline`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Deadline.lean), [`timeout_by_deadline_chan`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Deadline.lean) |
| Theorem 11.9 | Collecting over whole runs | [`collectAll`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Gather.lean), [`replayed`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Gather.lean), [`EndsIn.run`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Gather.lean), [`run_chan`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Gather.lean) |
| Proposition 11.10 | What the search finds replays | [`linearize_replays`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Linearize.lean) |
| Proposition 11.11 | Pure handlers obey the rules | [`memory_follows`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/TracePure.lean), [`served_follows`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/TracePure.lean) |
| Theorem 12.1 | Chunking does not matter | [`feed_append`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Lines.lean), [`feed_chunks`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Lines.lean), [`feed_lossless`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Lines.lean), [`feed_no_lf`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Lines.lean) |
| Proposition 12.2 | Comments | [`feed_comment`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Sse.lean) |
| Theorem 14.2 | Normalizing never leaves the jail | [`normalize_safe`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Files.lean) |
| Proposition 14.3 | Temporary files | [`beside_dir`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Files.lean), [`path_beside`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Files.lean), [`tmpLabel_inj`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Files.lean) |

### EleTts

[PDF](eletts-paper.pdf) · 4 of 4 proved in Lean

| | Claim | Proved by |
|---|---|---|
| Theorem 3.2 | Chunking | [`chunk_flatten`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/EleTts/Script.lean), [`chunk_ne_nil`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/EleTts/Script.lean), [`chunk_atMostTwo`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/EleTts/Script.lean) |
| Theorem 3.5 | Plan | [`plan_flatten`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/EleTts/Script.lean), [`runs_flatten`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/EleTts/Script.lean), [`runs_one`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/EleTts/Script.lean), [`plan_ne_nil`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/EleTts/Script.lean), [`plan_atMostTwo`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/EleTts/Script.lean), [`plan_one`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/EleTts/Script.lean) |
| Proposition 6.1 | Requests per chunk | [`schedule_limit`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/EleTts/Metered.lean), [`retry_attempts`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Retry.lean) |
| Theorem 7.1 | Audio | [`header_length`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/EleAi/Audio.lean), [`wav_size`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/EleAi/Audio.lean), [`join_size`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/EleAi/Audio.lean) |

### λ-RLM

[PDF](rlm-paper.pdf) · 15 of 15 proved in Lean

| | Claim | Proved by |
|---|---|---|
| Lemma 3.2 | Cutting into chunks | [`flatten_chunksOf`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/EleRlm/Plan.lean), [`length_le_of_mem_chunksOf`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/EleRlm/Plan.lean), [`ne_nil_of_mem_chunksOf`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/EleRlm/Plan.lean) |
| Lemma 3.3 | Count | [`length_chunksOf_le`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/EleRlm/Plan.lean) |
| Lemma 3.5 | Ceiling | [`le_mul_pieceSize`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/EleRlm/Plan.lean), [`pieceSize_le`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/EleRlm/Plan.lean) |
| Theorem 3.6 | SPLIT | [`flatten_split`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/EleRlm/Plan.lean), [`length_split_le`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/EleRlm/Plan.lean), [`length_lt_of_mem_split`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/EleRlm/Plan.lean) |
| Proposition 4.2 | Termination | [`build`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/EleRlm/Plan.lean) |
| Theorem 4.3 | Leaves | [`flatten_leaves`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/EleRlm/Plan.lean), [`length_le_of_mem_leaves`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/EleRlm/Plan.lean) |
| Lemma 5.2 | The planned depth is enough | [`le_pow_self`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/EleRlm/Plan.lean), [`le_depth`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/EleRlm/Plan.lean) |
| Theorem 5.3 | Leaf bound | [`leaves_le_pow`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/EleRlm/Plan.lean) |
| Corollary 5.4 | Theorem 1 of λ-RLM | [`leaves_le`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/EleRlm/Plan.lean) |
| Proposition 7.1 | Termination of φ | [`phi`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/EleRlm/Rlm.lean) |
| Lemma 10.2 | Within the subtree | [`synthScopes_within`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/EleRlm/Coverage.lean), [`synthScopesList_within`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/EleRlm/Coverage.lean) |
| Lemma 10.3 | No sibling covers all | [`synthScopesList_proper`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/EleRlm/Coverage.lean) |
| Theorem 10.4 | Only the root speaks for the whole | [`phi_scopes`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/EleRlm/Coverage.lean), [`phi_node_scopes_proper`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/EleRlm/Coverage.lean) |
| Theorem 11.1 | The walk is `execT` | [`run_mapTreeWith`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/EleRlm/Calls.lean), [`run_mapChildren`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/EleRlm/Calls.lean) |
| Theorem 11.2 | φ's calls match the tree | [`leafCalls_execT`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/EleRlm/Calls.lean), [`synthScopes_execT_sublist`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/EleRlm/Calls.lean), [`length_execT`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/EleRlm/Calls.lean), [`phi_walk_calls`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/EleRlm/Calls.lean) |

### The Shared Core of lmproof

[PDF](lmproof-core.pdf) · 19 of 19 proved in Lean

| | Claim | Proved by |
|---|---|---|
| Theorem 2.3 | A merge that spells its parts keeps the bytes | [`flat_mergePair`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/BpeCore.lean) |
| Theorem 2.5 | BPE keeps the bytes | [`flat_bpe`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/BpeCore.lean) |
| Lemma 2.7 | Cutting loses nothing | [`flatten_splitLens`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/BpeCore.lean) |
| Lemma 2.8 | Pieces that spell themselves | [`flat_catMap`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/BpeCore.lean) |
| Lemma 2.9 | The same, for an encoder that cannot fail | [`flat_flatMap`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/BpeCore.lean) |
| Lemma 3.2 | Cutting into words loses nothing | [`flatten_chunks`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Bpe.lean) |
| Lemma 3.4 | Folding pushes keeps the entries already there | [`getD_foldl_push`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Bpe.lean) |
| Lemma 3.5 | Bytes spell themselves | [`tableFn_byte`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Bpe.lean), [`flat_bytes`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Bpe.lean) |
| Theorem 3.6 | Round trip | [`decode_encode`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Bpe.lean) |
| Lemma 4.3 | Byte ids | [`flat_byteIds`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/HfTokenizer.lean) |
| Lemma 4.4 | A piece | [`flat_encodePiece`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/HfTokenizer.lean) |
| Lemma 4.5 | Pre-tokenizing loses nothing | [`flatten_pretok`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/HfTokenizer.lean) |
| Lemma 4.6 | UTF-8 of pieces | [`bytesOf_append`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/HfTokenizer.lean), [`flatMap_bytesOf`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/HfTokenizer.lean) |
| Lemma 4.7 | A segment | [`flat_encodeSegment`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/HfTokenizer.lean) |
| Theorem 4.8 | Round trip | [`decode_encodeChars`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/HfTokenizer.lean), [`decode_encode`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/HfTokenizer.lean) |
| Proposition 5.1 | Row locality | [`matNT_row`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/CacheExact.lean), [`rmsnorm_row`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/CacheExact.lean), [`embed_row`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/CacheExact.lean), [`rotate_row`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/CacheExact.lean), [`tables_row`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/CacheExact.lean), [`attention_row`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/CacheExact.lean) |
| Theorem 6.3 | The backward pass does the chain rule | [`backwardOf_sound`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Tape.lean) |
| Theorem 9.1 | What every block preserves, the stack preserves | [`stack_rel`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Compose.lean), [`stack_commutes`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Compose.lean), [`stack_swap`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Compose.lean) |
| Theorem 9.2 | A recurrence in pieces | [`scanDC_states`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Compose.lean), [`chunked_eq`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Compose.lean), [`scanNet_eq`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Compose.lean) |

### The Models of lmproof

[PDF](lmproof-paper.pdf) · 21 of 22 proved in Lean

| | Claim | Proved by |
|---|---|---|
| Lemma 2.14 | Each VJP is a transpose | [`matNT_adjoint`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-proofs/LMProofProofs/Vjp.lean), [`embed_adjoint`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-proofs/LMProofProofs/Vjp.lean), [`rmsnorm_adjoint`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-proofs/LMProofProofs/Vjp.lean), [`rotate_adjoint`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-proofs/LMProofProofs/Vjp.lean), [`attention_adjoint`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-proofs/LMProofProofs/Vjp.lean), [`swiglu_adjoint`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-proofs/LMProofProofs/Vjp.lean), [`crossEntropy_adjoint`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-proofs/LMProofProofs/Vjp.lean) |
| Theorem 2.15 | The training gradient is the derivative of the loss | [`lossAndGrad_hasFDerivAt`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-proofs/LMProofProofs/Decoder.lean) |
| Corollary 2.16 | Along a line | [`lossAndGrad_directional`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-proofs/LMProofProofs/Decoder.lean) |
| Proposition 2.20 | Resume is exact | on paper only |
| Theorem 4.2 | The cache is the recomputation | [`step_exact`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/CacheExact.lean), [`logits_eq`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/CacheExact.lean), [`prefill_logits`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/CacheExact.lean) |
| Theorem 5.4 | The adapters' gradient is the derivative | [`lora_hasFDerivAt`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof-proofs/LMProofProofs/Lora.lean) |
| Theorem 6.2 | The pick | [`argmax_picks`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Eval.lean), [`judge_right`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Eval.lean) |
| Theorem 6.3 | The count | [`runWith_counts`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Eval.lean) |
| Theorem 6.4 | The shortcut is exact | [`scoreItem_eq`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/EvalExact.lean) |
| Theorem 6.5 | The order of the choices | [`scoreItem_shuffle`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/EvalExact.lean) |
| Theorem 9.1 | Dispatch then combine equals the dense mixture | [`dispatch_eq_dense`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Moe.lean), [`net_dispatch_eq_dense`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Moe.lean) |
| Theorem 10.1 | Absorption | [`headAbsorbed_eq`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Mla.lean), [`net_absorbed_eq`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Mla.lean) |
| Theorem 11.1 | Permutation equivariance | [`attnLayer_reorder`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Bert.lean), [`equivariant_encoder`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Bert.lean) |
| Theorem 12.1 | Patchify is a bijection | [`unpatchify_patchify`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Vit.lean), [`patchify_unpatchify`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Vit.lean) |
| Theorem 13.1 | The loss is symmetric in the towers | [`clipLoss_swap`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Clip.lean) |
| Theorem 14.1 | The parallel scan equals the recurrence | [`scanDC_states`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Mamba.lean), [`net_parallel`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Mamba.lean) |
| Theorem 15.1 | The chunked form equals the recurrent form | [`chunked_eq`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/DeltaNet.lean), [`net_chunked`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/DeltaNet.lean) |
| Theorem 16.1 | Euler is exact on the path | [`euler_on_path`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Dit.lean), [`sample_exact_to_data`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Dit.lean) |
| Theorem 17.1 | Discretisation invariance | [`coef_sample`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Fno.lean), [`spectral_sample`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Fno.lean) |
| Theorem 18.1 | E(n) equivariance | [`conv_equivariant`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Egnn.lean), [`run_equivariant`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Egnn.lean) |
| Theorem 19.1 | Residue-order independence | [`run_perm`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Evoformer.lean) |
| Theorem 20.2 | Option order does not matter | [`decide_reorder`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/lmproof/LMProof/Tamev.lean) |

### ProofFormer

[PDF](proofformer-paper.pdf) · 26 of 27 proved in Lean

| | Claim | Proved by |
|---|---|---|
| Theorem 3.3 | Vec n is a lawful applicative | [`Vec.instLawfulApplicative`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Instances.lean) |
| Lemma 3.4 | The counit is the sum | [`foldl_add_eq`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Proofs/Vec.lean), [`get_sum`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Proofs/Vec.lean) |
| Theorem 3.5 | Agreement with linear algebra | [`dot_eq`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Proofs/Vec.lean), [`get_mulMV`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Proofs/Vec.lean) |
| Lemma 5.2 | Refinement is associative | [`zip_assoc`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Proofs/Tree.lean) |
| Theorem 5.3 | Tree is a lawful applicative | [`Tree.instLawfulApplicative`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Proofs/Tree.lean) |
| Theorem 5.5 | Dist P is lawful when P is a monoid | [`Dist.instLawfulApplicative`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Proofs/Dist.lean) |
| Lemma 6.2 | Softmax commutes with permutations | [`softmax_perm`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Proofs/Vec.lean) |
| Theorem 6.3 | Attention ignores the order of keys and values | [`attention_perm_keys`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Proofs/Vec.lean) |
| Theorem 6.4 | Self-attention is equivariant | [`attention_perm`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Proofs/Vec.lean) |
| Theorem 6.5 | A block is equivariant | [`run_perm`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Proofs/Vec.lean), [`softmax_attention_perm`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Proofs/Cheb.lean) |
| Lemma 7.3 | Integrals of U | [`integral_U`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Proofs/Cheb.lean), [`integral_U'`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Proofs/Cheb.lean) |
| Theorem 7.4 | Integrals of T | [`integral_T`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Proofs/Cheb.lean) |
| Theorem 7.5 | The weight matrix is exact | [`integral_T_mul_T`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Proofs/Cheb.lean) |
| Theorem 7.6 | The executable dot product is the integral | [`integral_eval_mul_eval`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Proofs/Cheb.lean), [`dot_toCVec`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Proofs/Cheb.lean) |
| Corollary 7.7 | The kernel application is exact on polynomials | on paper only |
| Lemma 8.2 | Softmax | [`softmax_eq`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Lower.lean) |
| Theorem 8.3 | Lowering a block | [`block_run`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Lower.lean) |
| Lemma 8.5 | The counits agree | [`counit_scalar`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Proofs/Lower.lean), [`counit_vec`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Proofs/Lower.lean) |
| Theorem 8.6 | Trees on vectors | [`block_run_leaves`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Proofs/Lower.lean) |
| Theorem 8.7 | The tensor block on Dense | [`run_dense`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Tensor.lean), [`run_dense_perm`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Proofs/Tensor.lean) |
| Theorem 9.1 | The tape computes the block | [`lossAndGrad_forward`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Autodiff.lean), [`lossAndGrad_loss`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Autodiff.lean) |
| Theorem 9.2 | The backward pass does the chain rule | [`backwardOf_sound`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Tape.lean) |
| Proposition 9.3 | Transposes compose | [`comp`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Lens.lean), [`par`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Lens.lean), [`residual`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Lens.lean) |
| Theorem 9.4 | The tape runs the composite | [`backward_stack`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Lens.lean) |
| Lemma 9.5 | Each VJP is a transpose | [`linear_adjoint`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Proofs/Vjp.lean), [`scores_adjoint`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Proofs/Vjp.lean), [`mix_adjoint`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Proofs/Vjp.lean), [`softmaxRows_adjoint`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Proofs/Vjp.lean), [`add_adjoint`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Proofs/Vjp.lean), [`addBias_adjoint`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Proofs/Vjp.lean), [`relu_adjoint`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Proofs/Vjp.lean), [`mse_adjoint`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Proofs/Vjp.lean) |
| Theorem 9.6 | The gradient is the derivative of the loss | [`lossAndGrad_hasFDerivAt`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Proofs/Autodiff.lean) |
| Corollary 9.7 | Along a line | [`lossAndGrad_directional`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Proofs/Autodiff.lean) |

### torchproof

[PDF](torchproof-paper.pdf) · 1 of 1 proved in Lean

| | Claim | Proved by |
|---|---|---|
| Theorem 5.1 | The tensor block is the applicative block | [`run_dense`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Tensor.lean) |

### torchproof, the proofs

[PDF](torchproof-proofs.pdf) · 39 of 39 proved in Lean

| | Claim | Proved by |
|---|---|---|
| Theorem 3.1 | Vectors are a lawful applicative | [`Vec.instLawfulApplicative`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Instances.lean) |
| Lemma 3.2 | The counit is the sum | [`foldl_add_eq`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Proofs/Vec.lean), [`counit_eq`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Proofs/Vec.lean) |
| Lemma 3.3 | Sums of vectors, entry by entry | [`get_sum`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Proofs/Vec.lean) |
| Theorem 3.4 | The generic operations are linear algebra | [`dot_eq`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Proofs/Vec.lean), [`get_mulMV`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Proofs/Vec.lean) |
| Lemma 4.1 | Permutations commute with the vector operations | [`map_perm`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Proofs/Vec.lean), [`pair_perm`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Proofs/Vec.lean), [`sum_perm`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Proofs/Vec.lean), [`sum_perm_vec`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Proofs/Vec.lean) |
| Lemma 4.2 | Softmax commutes with permutations | [`softmax_perm`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Proofs/Vec.lean) |
| Lemma 4.3 | Attention ignores the order of keys | [`attention_perm_keys`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Proofs/Vec.lean) |
| Theorem 4.4 | Self-attention is equivariant | [`attention_perm`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Proofs/Vec.lean) |
| Theorem 4.5 | A block is equivariant | [`run_perm`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Proofs/Vec.lean) |
| Lemma 5.1 | The dense backend, operation by operation | [`add_pair`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Tensor.lean), [`linear_run`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Tensor.lean) |
| Theorem 5.2 | The tensor block is the applicative block | [`run_dense`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Tensor.lean) |
| Corollary 5.3 | The tensor block is equivariant | [`run_dense_perm`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/proofformer/ProofFormer/Proofs/Tensor.lean) |
| Theorem 6.2 | Row-major order is a bijection | [`ravel_lt`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model/AtenModel/Tensor.lean), [`unravel_ravel`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model/AtenModel/Tensor.lean), [`valid_unravel`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model/AtenModel/Tensor.lean), [`ravel_unravel`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model/AtenModel/Tensor.lean) |
| Theorem 7.2 | Every operation's specification is its index rule | [`wf_tabulate`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model/AtenModel/Tensor.lean), [`get_tabulate`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model/AtenModel/Tensor.lean) |
| Theorem 7.3 | Extensionality | [`ext_get`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model/AtenModel/Tensor.lean), [`tabulate_get`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model/AtenModel/Tensor.lean) |
| Theorem 8.2 | Pointwise operations | [`get_map`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model/AtenModel/Pointwise.lean), [`get_zipWithCore`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model/AtenModel/Pointwise.lean), [`map_map`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model/AtenModel/Pointwise.lean), [`broadcastShapes_self`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model/AtenModel/Pointwise.lean) |
| Theorem 9.1 | Reshaping moves no data | [`data_reshape`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model/AtenModel/Shape.lean) |
| Theorem 9.2 | The index rule of `permute` | [`get_permuteCore`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model/AtenModel/Shape.lean) |
| Theorem 10.2 | A reduction folds exactly its group | [`get_reduceWith`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model/AtenModel/Reduce.lean) |
| Lemma 11.1 | Offsets from strides | [`offsetOf_strides`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model/AtenModel/Decomp.lean), [`strides_getD`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model/AtenModel/Decomp.lean), [`ravel_shift`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model/AtenModel/Decomp.lean) |
| Theorem 11.2 | The `as_strided` decomposition of `narrow` | [`narrow_reads_same`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model/AtenModel/Decomp.lean) |
| Theorem 11.3 | The decomposition of `t` | [`t_eq`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model/AtenModel/Decomp.lean) |
| Lemma 12.1 | Basis tensors | [`basis_shape`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model/AtenModel/Kernel.lean), [`basis_wf`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model/AtenModel/Kernel.lean) |
| Lemma 15.1 | The loop is a fold | [`luFactor_eq`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model-proofs/AtenModelProofs/Loops.lean), [`triSolveVec_eq`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model-proofs/AtenModelProofs/Solve.lean) |
| Lemma 15.2 | One step, entry by entry | [`get_elim`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model-proofs/AtenModelProofs/Loops.lean), [`get_scaleCol`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model-proofs/AtenModelProofs/Loops.lean), [`get_swapR`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model-proofs/AtenModelProofs/Loops.lean), [`pivot_bounds`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model-proofs/AtenModelProofs/Loops.lean), [`pivot_zero`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model-proofs/AtenModelProofs/Loops.lean) |
| Theorem 16.2 | The invariant | [`inv_steps`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model-proofs/AtenModelProofs/LU.lean) |
| Theorem 16.3 | PLU = A | [`luPLU_mul`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model-proofs/AtenModelProofs/LU.lean) |
| Theorem 17.1 | `linalg_det` is the determinant | [`detMat_eq_det`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model-proofs/AtenModelProofs/Det.lean), [`detMat_mul`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model-proofs/AtenModelProofs/Det.lean), [`detMat_transpose`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model-proofs/AtenModelProofs/Det.lean) |
| Theorem 18.1 | Forward and back substitution | [`triSolveVec_lower`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model-proofs/AtenModelProofs/Solve.lean), [`triSolveVec_upper`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model-proofs/AtenModelProofs/Solve.lean) |
| Lemma 19.1 | Info records a zero on U's diagonal | [`diag_step`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model-proofs/AtenModelProofs/Solve.lean), [`det_ne_zero_iff`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model-proofs/AtenModelProofs/Solve.lean), [`info_steps`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model-proofs/AtenModelProofs/Solve.lean) |
| Theorem 19.2 | `getrs` solves AX = B | [`luSolve_mul`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model-proofs/AtenModelProofs/Solve.lean) |
| Theorem 19.3 | `inv` is the inverse | [`invMat_spec`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model-proofs/AtenModelProofs/Solve.lean), [`invMat_mul`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model-proofs/AtenModelProofs/Solve.lean), [`invMat_eq_none_iff`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model-proofs/AtenModelProofs/Solve.lean) |
| Theorem 20.1 | The laws hold for the model's own rational code | [`fieldish_rat`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model-proofs/AtenModelProofs/Rat.lean), [`rat_luPLU_mul`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model-proofs/AtenModelProofs/Rat.lean), [`rat_pivotOK`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model-proofs/AtenModelProofs/Rat.lean), [`rat_invMat_eq_none_iff`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model-proofs/AtenModelProofs/Rat.lean) |
| Theorem 21.1 | Transposed `getrs` | [`luSolveT_mul`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model-proofs/AtenModelProofs/SolveT.lean) |
| Theorem 22.1 | Cholesky | [`cholMat_lower`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model-proofs/AtenModelProofs/Chol.lean), [`cholMat_upper`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model-proofs/AtenModelProofs/Chol.lean), [`cholMat_posDef`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model-proofs/AtenModelProofs/Chol.lean), [`cholMat_isSome_iff`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model-proofs/AtenModelProofs/Chol.lean) |
| Lemma 23.1 | One reflector | [`larfg_spec`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model-proofs/AtenModelProofs/QR.lean), [`Hm_mul_self`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model-proofs/AtenModelProofs/QR.lean) |
| Theorem 23.2 | QR | [`qr_complete`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model-proofs/AtenModelProofs/QR.lean), [`qr_reduced`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model-proofs/AtenModelProofs/QR.lean) |
| Lemma 24.1 | The `eigh` angle | [`eigh_t`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model-proofs/AtenModelProofs/Jacobi.lean), [`eigh_rot_facts`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model-proofs/AtenModelProofs/Jacobi.lean), [`eigh_rot_toM`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model-proofs/AtenModelProofs/Jacobi.lean) |
| Theorem 24.2 | Jacobi invariants | [`eighSweeps_inv`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model-proofs/AtenModelProofs/Jacobi.lean), [`eighSweeps_diag`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model-proofs/AtenModelProofs/Jacobi.lean), [`hestenesSweeps_inv`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model-proofs/AtenModelProofs/Jacobi.lean), [`hestenesSweeps_factor`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model-proofs/AtenModelProofs/Jacobi.lean), [`hestenesSweeps_orth`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model-proofs/AtenModelProofs/Jacobi.lean), [`eighSweeps_spectral`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/aten-model-proofs/AtenModelProofs/Jacobi.lean) |

### tileproof

[PDF](tileproof-paper.pdf) · 15 of 15 proved in Lean

| | Claim | Proved by |
|---|---|---|
| Theorem 3.1 | In bounds | [`offset_lt`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/Bounds.lean) |
| Theorem 3.2 | Injective | [`offset_inj`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/Bounds.lean) |
| Theorem 3.3 | Covered once | [`covered_once`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/Bounds.lean) |
| Lemma 4.1 | What a masked load reads | [`loadFrom_get`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/Semantics.lean) |
| Lemma 4.2 | A write changes its own entry only | [`write_read_self`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/Semantics.lean), [`write_read_other`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/Semantics.lean) |
| Lemma 4.3 | Sequences of writes | [`foldl_writes_read`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/Semantics.lean) |
| Theorem 4.4 | Stores | [`storeInto_read_mem`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/Semantics.lean), [`storeInto_read_not_mem`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/Semantics.lean) |
| Lemma 12.1 | Shift | [`wsum_shift`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof-proofs/TileProofProofs/OnlineSoftmax.lean) |
| Theorem 12.2 | The invariant | [`step_inv`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof-proofs/TileProofProofs/OnlineSoftmax.lean), [`run_inv`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof-proofs/TileProofProofs/OnlineSoftmax.lean) |
| Theorem 12.3 | Online softmax is softmax | [`result_eq_softmax`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof-proofs/TileProofProofs/OnlineSoftmax.lean) |
| Theorem 12.4 | No overflow | [`factors_le_one`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof-proofs/TileProofProofs/OnlineSoftmax.lean) |
| Theorem 13.1 | The linear kernels | [`linear_run`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/KernelsExact.lean), [`linearBiasRelu_run`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/KernelsExact.lean), [`linearBiasRes_run`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/KernelsExact.lean) |
| Theorem 13.2 | The fused attention kernel | [`attentionRes_run`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/AttentionExact.lean), [`row_inv`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/SoftmaxExact.lean), [`attOut_eq`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/SoftmaxExact.lean) |
| Theorem 13.3 | Fused attention is jaxproof's program | [`attentionRes_eq_hlo`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/AttentionHlo.lean) |
| Theorem 13.4 | The six launches are ProofFormer's block | [`blockProgram_eq_spec`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/BlockExact.lean) |

### tileproof, the proofs

[PDF](tileproof-proofs.pdf) · 31 of 31 proved in Lean

| | Claim | Proved by |
|---|---|---|
| Lemma 3.1 | In bounds | [`offset_lt`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/Bounds.lean) |
| Lemma 3.2 | Distinct lanes, distinct entries | [`offset_inj`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/Bounds.lean) |
| Theorem 3.3 | The grid covers each row once | [`covered_once`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/Bounds.lean) |
| Lemma 4.1 | Tiles | [`get_ofFn`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/Semantics.lean), [`loadFrom_get`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/Semantics.lean) |
| Lemma 4.2 | A write changes its own entry only | [`write_read_self`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/Semantics.lean), [`write_read_other`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/Semantics.lean) |
| Lemma 4.3 | A list of writes | [`foldl_writes_read`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/Semantics.lean) |
| Theorem 4.4 | Stores | [`storeInto_read_mem`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/Semantics.lean), [`storeInto_read_not_mem`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/Semantics.lean) |
| Theorem 4.5 | Loops cover each index once | [`range_covers`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/Semantics.lean) |
| Lemma 6.1 | Sums | [`sumTo_succ`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/Exact.lean), [`sumTo_congr`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/Exact.lean), [`sumTo_add`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/Exact.lean), [`sumTo_blocks`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/Exact.lean), [`sumTo_trunc`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/Exact.lean) |
| Lemma 7.2 | Tile operations | [`rep_ofFn`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/Exact.lean), [`rep_zipWith`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/Exact.lean), [`rep_zipWith_row`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/Exact.lean), [`rep_dotT`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/Exact.lean), [`rep_dot`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/AttentionExact.lean), [`rep_rowFold`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/AttentionExact.lean), [`rep_maskCols`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/AttentionExact.lean) |
| Lemma 8.1 | The loop leaves the blocked sum | [`step_exec`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/KernelsExact.lean), [`loop_fold`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/KernelsExact.lean), [`accLoop_exec`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/KernelsExact.lean) |
| Lemma 8.2 | The blocked sum is the plain sum | [`blocked_eq_flat`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/KernelsExact.lean) |
| Theorem 9.1 | A tiled grid | [`runGrid_eq`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/KernelsExact.lean), [`grid_read`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/KernelsExact.lean), [`runGrid_tiled`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/KernelsExact.lean) |
| Theorem 10.1 | The linear kernels | [`linear_run`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/KernelsExact.lean), [`linearBiasRelu_run`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/KernelsExact.lean), [`linearBiasRes_run`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/KernelsExact.lean) |
| Theorem 11.1 | The linear kernels are jaxproof's programs | [`linear_eq_hlo`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/AgainstHlo.lean), [`linearBiasRelu_eq_hlo`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/AgainstHlo.lean), [`linearBiasRes_eq_hlo`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/AgainstHlo.lean) |
| Theorem 12.2 | A model | [`model`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/SoftmaxModel.lean) (also trusts compiled code, for two facts about `Float` that Lean's logic cannot compute) |
| Lemma 13.1 | Loop invariants | [`loop_inv`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/AttentionExact.lean) |
| Lemma 13.2 | One iteration | [`loop_step`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/AttentionExact.lean) |
| Theorem 13.3 | The kernel computes the recurrence | [`program`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/AttentionExact.lean), [`attentionRes_run`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/AttentionExact.lean) |
| Lemma 14.1 | Maxima | [`max_fn`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/SoftmaxExact.lean), [`max_fin_left`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/SoftmaxExact.lean), [`foldl_max_fin`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/SoftmaxExact.lean) |
| Lemma 14.2 | Rescaling | [`term_rescale`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/SoftmaxExact.lean) |
| Theorem 14.3 | The invariant | [`row_inv`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/SoftmaxExact.lean) |
| Theorem 14.4 | Online softmax is softmax | [`attOut_eq`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/SoftmaxExact.lean) |
| Theorem 15.1 | Fused attention is jaxproof's program | [`attentionRes_eq_hlo`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/AttentionHlo.lean) |
| Lemma 16.1 | One launch | [`step_linear`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/BlockExact.lean), [`step_attention`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/BlockExact.lean), [`step_relu`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/BlockExact.lean), [`step_res`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/BlockExact.lean) |
| Theorem 16.2 | The six launches are jaxproof's block | [`block_eq_hlo`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/BlockExact.lean) |
| Theorem 16.3 | The six launches are ProofFormer's block | [`block_eq_spec`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/BlockExact.lean), [`blockProgram_eq_spec`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof/TileProof/BlockExact.lean) |
| Lemma 17.1 | Shift | [`wsum_shift`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof-proofs/TileProofProofs/OnlineSoftmax.lean), [`vsum_shift`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof-proofs/TileProofProofs/OnlineSoftmax.lean) |
| Theorem 17.2 | Invariant | [`init_inv`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof-proofs/TileProofProofs/OnlineSoftmax.lean), [`step_inv`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof-proofs/TileProofProofs/OnlineSoftmax.lean), [`run_inv`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof-proofs/TileProofProofs/OnlineSoftmax.lean) |
| Theorem 17.3 | Online softmax is softmax | [`result_shift_free`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof-proofs/TileProofProofs/OnlineSoftmax.lean), [`result_eq_softmax`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof-proofs/TileProofProofs/OnlineSoftmax.lean) |
| Theorem 17.4 | No factor exceeds one | [`factors_le_one`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/tileproof-proofs/TileProofProofs/OnlineSoftmax.lean) |

### jaxproof

[PDF](jaxproof-paper.pdf) · 4 of 4 proved in Lean

| | Claim | Proved by |
|---|---|---|
| Lemma 4.1 | One per operation | [`eval_linear`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/jaxproof/JaxProof/Faithful.lean), [`eval_relu`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/jaxproof/JaxProof/Faithful.lean) |
| Theorem 4.2 | The traced program computes the block of the dense backend | [`eval_run`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/jaxproof/JaxProof/Faithful.lean) |
| Theorem 4.3 | The traced program computes ProofFormer's block | [`eval_run_block`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/jaxproof/JaxProof/Faithful.lean) |
| Theorem 8.1 | The training program's first result is the block | [`eval_lossAndGrad_y`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/jaxproof/JaxProof/Grad.lean) |
