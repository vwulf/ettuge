import LMProof.EvoformerLower
import LMProof.Check
import LMProof.Safetensors
import LMProof.BackendCheck

/-!
`lmproof-evoformer`: one Evoformer-style block (A13), the first block of
ESMFold's folding trunk (`.lake/esmfold/block0.safetensors`, from
`scripts/fetch-esmfold.sh`). Exits non-zero on a failure; skips when the
block is missing.

1. **Against transformers** in float64 (`scripts/make-evoformer-fixtures.py`,
   `test/evoformer.safetensors`): random states for 10 residues; the new
   residue and pair states.
2. **Relabelling the residues in Float**: the residues listed in another
   order give the same states, reordered (to rounding: the proof is over a
   ring).
3. **The lowering**: `Lower.blockEvo` on the reference instances is
   `Evoformer.block`, bit for bit.
-/

open LMProof LMProof.Check LMProof.Evoformer
open LMProof.BackendCheck (relDiff)
open LMProof.Model (sci)

/-- Rows reordered: row `r` of the result is row `perm[r]` of `x` (width `d`). -/
def reorder (perm : Array Nat) (d : Nat) (x : FloatArray) : FloatArray :=
  ⟨(Array.range (perm.size * d)).map fun t => x[perm[t / d]! * d + t % d]!⟩

/-- Pairs reordered: pair `(a, b)` of the result is pair `(perm[a], perm[b])`. -/
def reorderPairs (perm : Array Nat) (C : Nat) (z : FloatArray) : FloatArray :=
  let n := perm.size
  ⟨(Array.range (n * n * C)).map fun t =>
    let r := t / C
    z[(perm[r / n]! * n + perm[r % n]!) * C + t % C]!⟩

def main : IO UInt32 := do
  let path := ".lake/esmfold/block0.safetensors"
  unless ← System.FilePath.pathExists path do
    IO.println "ESMFold's trunk block: skipped (run scripts/fetch-esmfold.sh to fetch it)"
    return 0
  let c := esmfold
  let file ← Safetensors.load path
  for (nm, shape) in c.specs do
    match file.get? nm with
    | some t => if t.shape != shape then throw (IO.userError s!"{nm}: shape {t.shape}, expected {shape}")
    | none => throw (IO.userError s!"missing {nm}")
  let w := fun nm => ((file.get? nm).map (·.data)).getD .empty
  let fx ← Safetensors.load "test/evoformer.safetensors"
  let get := fun k => ((fx.get? k).map (·.data)).getD .empty
  let n := 10
  let mut failures := 0
  let t0 ← IO.monoMsNow
  let (s2, z2) := block c w n (get "s") (get "z")
  let ms := (← IO.monoMsNow) - t0
  let eS := relDiff s2 (get "s_out")
  let eZ := relDiff z2 (get "z_out")
  IO.println s!"biohub/esmfold_v1's first trunk block (1024-wide residues, 128-wide pairs), 10 residues, vs transformers float64: residue state {sci eS}, pair state {sci eZ} (relative); {ms} ms"
  if !(eS < 1e-12 && eZ < 1e-12) then IO.println "FAIL: ESMFold's block"; failures := failures + 1
  -- 2: relabel the residues.
  let perm := #[3, 7, 0, 9, 1, 5, 8, 2, 6, 4]
  let (s3, z3) := block c w n (reorder perm c.seqDim (get "s")) (reorderPairs perm c.pairDim (get "z"))
  let pS := relDiff s3 (reorder perm c.seqDim s2)
  let pZ := relDiff z3 (reorderPairs perm c.pairDim z2)
  IO.println s!"relabelling the residues: the block on reordered states vs the reordered block: residue state {sci pS}, pair state {sci pZ} (relative)"
  if !(pS < 1e-12 && pZ < 1e-12) then IO.println "FAIL: relabelling"; failures := failures + 1
  -- 3: the lowering on the reference instances.
  let (s4, z4) := Lower.referenceEvoBlock c w n (get "s") (get "z")
  let same := fun (a b : FloatArray) => a.size == b.size && (Array.range a.size).all fun i => a[i]!.toBits == b[i]!.toBits
  let exact := same s4 s2 && same z4 z2
  IO.println s!"the lowering (Lower.blockEvo) on the reference instances vs Evoformer.block, bit for bit: {exact}"
  if !exact then IO.println "FAIL: the lowering"; failures := failures + 1
  if failures == 0 then IO.println "all Evoformer checks pass" else IO.println s!"{failures} failures"
  return if failures == 0 then 0 else 1
