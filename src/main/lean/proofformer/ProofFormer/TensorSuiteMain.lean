import ProofFormer.TensorSuite
import ProofFormer.ChebT

/-! `lake exe proofformer-tensor-suite`: the backend suite over 200 seeds, the
lowering checks (trees and the Chebyshev block on tensors), and a rough timing. Kept apart from `ProofFormer.TensorSuite` so other modules can import
the checks without a second `main`. -/

namespace ProofFormer.TensorSuite

/-- A random tree with the given leaves: split at a seeded point, recursively. -/
def treeOf {α : Type} (dflt : α) (g : Rng) (xs : List α) (fuel : Nat := xs.length) : Tree α :=
  match fuel, xs with
  | _, [] => .leaf dflt
  | _, [x] => .leaf x
  | 0, x :: _ => .leaf x
  | fuel + 1, xs =>
    let (u, g) := g.next
    let k := 1 + ((u + 1) / 2 * (xs.length - 1).toFloat).toUInt64.toNat % (xs.length - 1)
    .node (treeOf dflt g (xs.take k) fuel) (treeOf dflt ⟨g.state + 1⟩ (xs.drop k) fuel)

/-- A block on a random tree of 7 tokens against the block on the vector of its
leaves (`Tree.block_run_leaves` over ℝ): the largest difference. -/
def checkTree (seed : Nat) : Float :=
  let g : Rng := ⟨seed.toUInt64 * 40503 + 7⟩
  let (blk, g) := g.block 4 3 5
  let (xs, g) := g.dense [7, 4]
  let t : Tree (Vec 4 Float) := treeOf 0 g (Vec.toList xs)
  let scale := Float.sqrt 3
  let onTree := (blk.run (softmax scale) relu t).leaves
  let onVec := (blk.run (softmax scale) relu (Shaped.leavesVec t.shaped)).toList
  (onTree.zip onVec).foldl (fun m p => Max.max m (maxDiff [4] p.1 p.2)) 0

/-- `CSeq.blockT` on a backend against `CSeq.block`, 8 coefficients, 4 channels. -/
def checkCheb (T : List Nat → Type) [Backend T Float] (seed : Nat) : Float :=
  let g : Rng := ⟨seed.toUInt64 * 69069 + 5⟩
  let (blk, g) := g.block 4 3 5
  let (xs, _) := g.dense [8, 4]
  CSeq.checkBlockT T blk (Float.sqrt 3) (CSeq.ofDense (n := 8) xs)

end ProofFormer.TensorSuite

open ProofFormer ProofFormer.TensorSuite in
def main : IO UInt32 := do
  let seeds := 200
  let tol := 1e-12
  IO.println s!"ProofFormer backend suite: {seeds} seeds, tolerance {sci tol}\n"
  let mut failed := false
  for (name, r) in [("Dense (reference)", checkMany (Dense Float) seeds), ("Flat (FloatArray)", checkMany Flat seeds)] do
    let ok := r.ok tol
    failed := failed || !ok
    IO.println s!"{name}: {if ok then "ok" else "FAILED"}"
    IO.println s!"  round trip max diff     {sci r.roundTrip}"
    IO.println s!"  softmax row sum - 1     {sci r.softmaxSum}"
    IO.println s!"  vs Block.run max diff   {sci r.vsReference}"
    IO.println s!"  equivariance max diff   {sci r.equivariance}"
  IO.println "\nLowering (100 seeds each):"
  let tree := (List.range 100).foldl (fun m s => Max.max m (checkTree s)) 0
  let chebD := (List.range 100).foldl (fun m s => Max.max m (checkCheb (Dense Float) s)) 0
  let chebF := (List.range 100).foldl (fun m s => Max.max m (checkCheb Flat s)) 0
  let lowOk := tree ≤ 1e-12 && chebD ≤ 1e-9 && chebF ≤ 1e-9
  failed := failed || !lowOk
  IO.println s!"  random trees vs the vector of leaves        max diff {sci tree}"
  IO.println s!"  Chebyshev block on Dense vs CSeq.block      max diff {sci chebD}"
  IO.println s!"  Chebyshev block on Flat vs CSeq.block       max diff {sci chebF}"
  IO.println s!"  {if lowOk then "ok" else "FAILED"}"
  IO.println "\nOne block, 64 tokens, d = 32, k = 16, h = 64, 5 runs:"
  IO.println s!"  Dense {← timeBlock (Dense Float) 5} ms"
  IO.println s!"  Flat  {← timeBlock Flat 5} ms"
  return if failed then 1 else 0
