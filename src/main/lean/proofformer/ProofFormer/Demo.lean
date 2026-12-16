import ProofFormer.Cheb

/-!
# Running one ProofFormer block on every instance

`lake exe proofformer-demo` runs the same block weights over three sequence
containers: a vector of tokens, a tree of tokens and
a continuous function of position. The `#guard`s check small cases by hand, so
`lake build` fails if the definitions drift.
-/

namespace ProofFormer.Demo

open ProofFormer

abbrev V (n : Nat) := Vec n Float

def v {n : Nat} (xs : List Float) : V n := Vec.ofList 0 xs
def m {r c : Nat} (rows : List (List Float)) : Vec r (V c) := Vec.ofList 0 (rows.map v)

/-! ## Checkpoint: Linear algebra on vectors
The generic `dot`, `mulMV`, `mulMMT` and `mulMM`, written once against `pair` and
`counit`, on `Vec`. The `#eval` shows a softmax row; it should sum to one. -/

#eval (softmax 1 (v [1, 2, 3] : V 3)).toList
#guard dot (v [1, 2, 3] : V 3) (v [4, 5, 6]) == 32
#guard (mulMV (m [[1, 0], [0, 2], [1, 1]] : Vec 3 (V 2)) (v [3, 4])).toList == [3, 8, 7]
#guard ((mulMMT (m [[1, 0], [0, 1]] : Vec 2 (V 2)) (m [[1, 2], [3, 4], [5, 6]] : Vec 3 (V 2))).get 1).toList
  == [2, 4, 6]
#guard ((mulMM (m [[1, 0, 1], [0, 1, 0]] : Vec 2 (V 3)) (m [[1, 2], [3, 4], [5, 6]] : Vec 3 (V 2))).get 0).toList
  == [6, 8]
-- Softmax sums to one.
#guard (Float.abs (counit (softmax 1 (v [1, 2, 3] : V 3)) - 1) < 1e-12)

/-! ## Checkpoint: The same code on trees and distributions
On a tree the counit sums the leaves; on two independent distributions the dot
product is E[X] E[Y] = 2 × 5. -/

-- Trees: pairing refines the coarser tree, and the counit sums the leaves.
#guard dot (Tree.node (.leaf 1) (.node (.leaf 2) (.leaf 3)) : Tree Float) (Tree.node (.leaf 10) (.leaf 100))
  == 1 * 10 + 2 * 100 + 3 * 100

-- Distributions: the dot product of two independent variables is E[X] E[Y].
#guard dot (Dist.mk [(1.0, 0.5), (3.0, 0.5)] : Dist Float Float) (Dist.mk [(2.0, 0.25), (6.0, 0.75)]) == 2 * 5

/-! ## Checkpoint: Integrals on Chebyshev coefficients
On functions of position, `dot` is an integral over [-1, 1], computed from
Chebyshev coefficients with a closed-form weight matrix. -/

-- Chebyshev: `∫_{-1}^{1} x² dx = 2/3`, with `x² = (T₀ + T₂)/2`.
#guard Float.abs (CFun.dot (⟨v [0.5, 0, 0.5]⟩ : CFun 3 Float) ⟨v [1, 0, 0]⟩ - 2 / 3) < 1e-12
-- `∫ x³ · x dx = 2/5`, with `x³ = (3 T₁ + T₃)/4`.
#guard Float.abs (CFun.dot (⟨v [0, 0.75, 0, 0.25]⟩ : CFun 4 Float) ⟨v [0, 1, 0, 0]⟩ - 2 / 5) < 1e-12
-- Interpolating `x²` at the nodes recovers its coefficients.
#guard ((CFun.ofFn (fun x => x * x) : CFun 6 Float).coeff.toList.zip [0.5, 0, 0.5, 0, 0, 0]).all
  fun p => Float.abs (p.1 - p.2) < 1e-12

/-! ## Checkpoint: One block, three containers
The same weights run over a row of three tokens and over a tree with the same three
tokens at its leaves. Attention and the MLP see the same tokens, so the two outputs
should match row for row. -/

/-- Fixed weights for a block with model width 2, key width 2 and hidden width 3. -/
def blk : Block (Vec 2) (Vec 2) (Vec 3) Float where
  wq := m [[0.5, -0.2], [0.1, 0.3]]
  wk := m [[0.4, 0.1], [-0.3, 0.2]]
  wv := m [[1.0, 0.0], [0.0, 1.0]]
  l₁ := ⟨m [[0.2, -0.1], [0.3, 0.4], [-0.5, 0.1]], v [0.0, 0.1, 0.0]⟩
  l₂ := ⟨m [[0.3, -0.2, 0.1], [0.1, 0.2, -0.3]], v [0.0, 0.0]⟩

def runVec : Vec 3 (V 2) := blk.run (softmax (Float.sqrt 2)) relu (m [[1, 0], [0, 1], [1, 1]])

def runTree : Tree (V 2) :=
  blk.run (softmax (Float.sqrt 2)) relu (.node (.leaf (v [1, 0])) (.node (.leaf (v [0, 1])) (.leaf (v [1, 1]))))

def runCont : CSeq 8 2 :=
  CSeq.block blk (Float.sqrt 2) (Vec.ofFn fun c => CFun.ofFn fun x => if c.val = 0 then Float.sin (3 * x) else x * x)

def fmt (x : Float) : String :=
  let r := Float.round (x * 1000) / 1000
  toString r

def showV {n : Nat} (u : V n) : String := "[" ++ ", ".intercalate (u.toList.map fmt) ++ "]"

#eval runVec.toList.map showV
#eval runTree.leaves.map showV
#guard runVec.toList.map showV == runTree.leaves.map showV

end ProofFormer.Demo

open ProofFormer ProofFormer.Demo in
def main : IO Unit := do
  IO.println "ProofFormer: one block, the same weights, three sequence containers\n"
  IO.println "Vec 3 (tokens in a row):"
  for u in runVec.toList do IO.println s!"  {showV u}"
  IO.println "\nTree (tokens at the leaves):"
  for u in runTree.leaves do IO.println s!"  {showV u}"
  IO.println "\nContinuous (two channels on [-1, 1], 8 Chebyshev coefficients), sampled:"
  for x in [-0.9, -0.5, 0.0, 0.5, 0.9] do
    let u : V 2 := Vec.ofFn fun c => (runCont.get c).eval x
    IO.println s!"  x = {x}: {showV u}"
