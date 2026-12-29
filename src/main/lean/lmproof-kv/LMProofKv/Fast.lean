import LMProof.LastKV

/-!
# The decoder's inner loops, run as C

Each definition here *is* lmproof's function, so the proofs are about that. Compiled
code calls the C function of `c/kv_math.c` instead, which does the same operations and
adds up each sum in the same order. That the two agree to the bit is what
`lmproof-kv-check` tests: it is trusted, not proved. Core Lean only.
-/

namespace LMProofKv.Fast

@[extern "lmproof_kv_matnt"]
def matNT (n o i : @& Nat) (x w : @& FloatArray) : FloatArray := LMProof.Model.matNT n o i x w

@[extern "lmproof_kv_attend_row"]
def attendRow (nh nkv hd len : @& Nat) (q K V : @& FloatArray) : FloatArray :=
  LMProof.Decode.attendRow nh nkv hd len q K V

@[extern "lmproof_kv_append_row"]
def appendRow (a : FloatArray) (b : @& FloatArray) : FloatArray := LMProof.Decode.appendRow a b

end LMProofKv.Fast
