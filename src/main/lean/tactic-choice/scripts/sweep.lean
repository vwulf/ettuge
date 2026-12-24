import Mathlib
import AtenModelProofs
import TileProofProofs
import TacticChoice.Sweep

/-! Run by CI as `lake env lean scripts/sweep.lean`, one shard per job:
`SHARD`, `NSHARD`, `EVERY`, `LIMIT`, `PREFIX` (`Mathlib` or `ettuge`), `OUT`. -/

set_option maxHeartbeats 0

/-- The portfolio: general closers and the decision procedures Mathlib users reach for. -/
def portfolio : List String :=
  ["rfl", "trivial", "simp", "simp_all", "norm_num", "omega", "linarith", "nlinarith",
   "positivity", "ring", "tauto", "aesop", "grind"]

#eval show Lean.Meta.MetaM Unit from do
  let num (v : String) (d : Nat) : IO Nat := do
    return ((← IO.getEnv v).bind String.toNat?).getD d
  let shard ← num "SHARD" 0
  let nshard ← num "NSHARD" 1
  let every ← num "EVERY" 1
  let limit ← num "LIMIT" 1000000
  let out := ((← IO.getEnv "OUT").getD "sweep.jsonl")
  let prefixes := if (← IO.getEnv "PREFIX") == some "ettuge" then [`AtenModelProofs, `TileProofProofs] else [`Mathlib]
  TacticChoice.sweep prefixes portfolio shard nshard every limit 20000 5000 out
