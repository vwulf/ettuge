import Ledger
import LMProofKv.Bound
import LMProofKv.Exact

/-! The claims of this package in the stack's ledger, checked as it builds:
[`../ledger`](../ledger). -/

area "lmproof-kv, a KV cache on an SSD"

claim "With every block loaded, decoding from a lawful store is the ordinary KV cache, bit for bit" proved
    LMProofKv.prefill_perLayer LMProofKv.prefill_perLayer_logits
claim "With every block loaded, it is LastKV, bit for bit" proved
    LMProofKv.prefill_lastKV LMProofKv.prefill_lastKV_logits
claim "The index has the box of every stored block, for any policy and any picker that only reads" proved
    LMProofKv.prefill_index LMProofKv.choice_reads LMProofKv.exactTop_reads
claim "A box's bound is at least the score of every row in it, in any arithmetic that rounds monotonically" proved
    LMProofKv.score_le_bound LMProofKv.Rounded.orderedArith
claim "The exact search never leaves out one of a head's k best rows" proved
    LMProofKv.exactTop_sound LMProofKv.exactTop_top
claim "The bound holds and the search is right on `Float`" tested exe "lmproof-kv/lmproof-kv-check"
claim "The file behaves as a lawful store, and a cut or damaged file resumes at its last good chunk" tested
    exe "lmproof-kv/lmproof-kv-check"
claim "Speed on a real SSD, and recall over long contexts" open "only correctness has been checked, on a CPU"
