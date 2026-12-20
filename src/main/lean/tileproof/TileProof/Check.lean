import TileProof.Case
import TileProof.Triton
import TileProof.Metal
import TileProof.MetalFast

/-!
# Checking the ProofFormer block

For a seed: random widths, a random ProofFormer block and input, the block's
launches (`TileProof.Block`) run in the interpreter, and every stage compared
with ProofFormer's `Flat` backend.

Core Lean only.
-/

namespace TileProof.Check

open ProofFormer ProofFormer.Backend ProofFormer.TensorSuite TileProof

/-- The case for widths `d k h` and `n` tokens, from a generator. -/
def caseOf (g : Rng) (d k h n : Nat) (label : String) : Except String Case := do
  let (blk, g) := g.block d k h
  let (xs, _) := g.dense [n, d]
  let t : BlockT Flat d k h := BlockT.ofBlock blk
  let x : Flat [n, d] := ofDense (s := [n, d]) xs
  let scale := Float.sqrt k.toFloat
  let mem ← blockMem t x
  Case.build "ProofFormer block" s!"{label}: d={d} k={k} h={h} n={n}" mem
    (blockProgram d k scale) (blockReference t scale x)

/-- Seed `s`: random widths up to 40 (so blocks of 16 and loops of several
steps are both exercised), except seed 0, which is the block of ProofFormer's
own suite (`d = 4`, `k = 3`, `h = 5`, `n = 6`). -/
def caseForSeed (s : Nat) : Except String Case :=
  let g : Rng := ⟨s.toUInt64 * 2654435761 + 7⟩
  if s == 0 then caseOf g 4 3 5 6 s!"seed {s}" else
  let (d, g) := natIn g 1 40
  let (k, g) := natIn g 1 40
  let (h, g) := natIn g 1 48
  let (n, g) := natIn g 1 48
  caseOf g d k h n s!"seed {s}"

-- At build time: ProofFormer's own block through the kernels matches `Flat`.
#guard match caseForSeed 0 with
  | .ok c => c.worst ≤ 1e-14
  | .error _ => false

-- … and a case with several blocks and loop steps.
#guard match caseForSeed 3 with
  | .ok c => c.worst ≤ 1e-12
  | .error _ => false

-- The kernels print.
#guard match Triton.moduleOf [Kernels.linear 16 16 16, Kernels.attentionRes 16 16 16 16] with
  | .ok s => s.length > 0
  | .error _ => false

-- … and as Metal, inside the threadgroup memory every Apple GPU from the M1 on has.
#guard match Metal.moduleOf [Kernels.linear 16 16 16, Kernels.attentionRes 16 16 32 32] with
  | .ok s => s.length > 0
  | .error _ => false

-- … and as fast Metal, for one SIMD group and for sixteen; `linear`'s
-- accumulator is kept in registers through its loop.
#guard [1, 16].all fun g =>
  match MetalFast.moduleOf [Kernels.linear 16 16 16, Kernels.attentionRes 16 16 32 32] g with
  | .ok s => (s.splitOn "_ra_acc_").length > 1
  | .error _ => false

end TileProof.Check
