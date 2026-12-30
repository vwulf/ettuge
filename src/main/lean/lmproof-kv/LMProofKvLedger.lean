import Ledger
import LMProofKv.Bound
import LMProofKv.Exact
import LMProofKv.Latent
import LMProofKv.PagedExact
import LMProofKv.Rounded
import LMProofKv.Same
import LMProofKv.SpeculativeSampling

/-! The claims of this package in the stack's ledger, checked as it builds:
[`../ledger`](../ledger). -/

area "lmproof-kv, a KV cache on an SSD"

claim "With every block loaded, decoding from a lawful store is the ordinary KV cache, bit for bit" proved
    LMProofKv.prefill_perLayer LMProofKv.prefill_perLayer_logits
claim "With every block loaded, it is LastKV, bit for bit" proved
    LMProofKv.prefill_lastKV LMProofKv.prefill_lastKV_logits
claim "The same for any decoder whose rows are as wide as it says" proved LMProofKv.Net.prefill_all
claim "DeepSeek's latent attention on the store keeps only compressed rows, and with every block loaded gives the whole absorbed forward pass, bit for bit" proved
    LMProofKv.Latent.prefill_all LMProofKv.Latent.prefill_all_logits
claim "The index has the box of every stored block, and its rounded keys if the policy keeps them, for any policy and any picker that only reads" proved
    LMProofKv.Net.prefill_index LMProofKv.choice_reads LMProofKv.exactTop_reads
claim "A box's bound is at least the score of every row in it, in any arithmetic that rounds monotonically" proved
    LMProofKv.score_le_bound LMProofKv.Rounded.orderedArith
claim "The exact search never leaves out one of a head's k best rows" proved
    LMProofKv.exactTop_sound LMProofKv.exactTop_top
claim "Any two lawful stores, and any distance for fetching ahead, give the same logits and state" proved
    LMProofKv.Net.prefill_same LMProofKv.choice_same LMProofKv.exactTop_same
claim "A pool of any size, with any rule for what to keep, changes no answer and keeps its size" proved
    LMProofKv.pooled_lawful LMProofKv.Net.prefill_pooled LMProofKv.pooled_size
claim "One pass over many tokens, of one text or several, gives the logits and the caches of one token at a time, bit for bit" proved
    LMProofKv.Batch.forward_exact
claim "Speculative decoding, checking all of a round's guesses in one pass, writes the tokens of greedy decoding, whatever makes the guesses" proved
    LMProofKv.Batch.generate_eq
claim "After every round of speculative decoding, the large model's cache and the drafting model's are those of one token at a time" proved
    LMProofKv.Batch.caches_right
claim "A model that drafts for itself has every guess accepted" proved LMProofKv.Batch.same_model_accepts
claim "With sampling, every output of speculative decoding is exactly as likely as when the model draws one token at a time, given equally likely draws" proved
    LMProofKv.Batch.sample_mean
claim "Whatever is drawn, both caches are right after every round, and a model that drafts for itself has every guess kept" proved
    LMProofKv.Batch.sample_caches LMProofKv.Batch.sample_accepts
claim "Attention over blocks that texts share gives the logits of one token at a time, bit for bit" proved
    LMProofKv.Paged.pass_exact LMProofKv.Paged.model_lawful
claim "Many requests served from one bounded memory: each gets, token for token, what greedy decoding writes for it alone, whatever it shares and however often it was paused, and all are finished" proved
    LMProofKv.Paged.engine_exact LMProofKv.Paged.engine_done
claim "The bound holds and the search is right on `Float`" tested exe "lmproof-kv/lmproof-kv-check"
claim "The file behaves as a lawful store, also when blocks are read ahead by other threads, and a cut or damaged file resumes at its last good chunk" tested
    exe "lmproof-kv/lmproof-kv-check"
claim "Latent attention on disk: every block, pickers, a pool, reading ahead, and a cut or damaged file, on random models and yujiepan/deepseek-v3.1-tiny-random" tested
    exe "lmproof-kv/lmproof-kv-check"
claim "The checksum, the conversion of numbers, the decoder's inner loops and the index of rounded keys in C equal their Lean definitions" tested
    exe "lmproof-kv/lmproof-kv-check"
claim "The compiled code, its C included, does the same for texts cut anywhere, and so does speculative decoding with good, bad and absurd guesses" tested
    exe "lmproof-kv/lmproof-kv-check"
claim "The compiled engine, its C included, does the same for every lookup and order, blocks and memories of several sizes, and requests that come meanwhile" tested
    exe "lmproof-kv/lmproof-kv-check"
claim "The compiled code of speculative sampling gives the exact probabilities, counted out for tiny models, and its generator's numbers pass a chi-square test" tested
    exe "lmproof-kv/lmproof-kv-check"
claim "A text whose cache is handed to another process as bytes goes on as if it had never moved, bit for bit" tested
    exe "lmproof-kv/lmproof-kv-check"
claim "Which stored rows a trained latent-attention model needs, and which pickers find them" open
    "the checkpoint in the tests has random weights"
claim "Speed with a GPU, and recall in other models and beyond 4,000 tokens" open
    "reads were timed with a wait in place of the model, and recall was measured on SmolLM2 of up to 1.7B parameters, with made-up facts"

paper "lmproof-kv-paper"

result "Theorem 2.2" "All blocks" proved LMProofKv.Net.prefill_all
result "Theorem 2.3" "Pools and hints" proved
    LMProofKv.pooled_lawful LMProofKv.pooled_size LMProofKv.Net.prefill_same
result "Theorem 3.2" "The bound holds, rounded or not" proved LMProofKv.score_le_bound
result "Theorem 3.3" "An exact search" proved LMProofKv.exactTop_sound LMProofKv.exactTop_top
result "Theorem 4.1" "One pass is one token at a time" proved LMProofKv.Batch.forward_exact
result "Theorem 5.2" "Speculative decoding is greedy decoding" proved
    LMProofKv.Batch.generate_eq LMProofKv.Batch.caches_right LMProofKv.Batch.same_model_accepts
result "Lemma 5.4" "Replacing a guess" proved LMProof.Draws.replace_mean
result "Theorem 5.5" "Sampling keeps its probabilities" proved
    LMProofKv.Batch.sample_mean LMProofKv.Batch.sample_greedy LMProofKv.Batch.sample_caches
    LMProofKv.Batch.sample_accepts
result "Theorem 6.1" "The engine" proved LMProofKv.Paged.engine_exact LMProofKv.Paged.engine_done
