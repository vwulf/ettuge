import ProofFormer.Tensor
import MlxProof

/-!
# ProofFormer on MLX

MLX's arrays already have their shapes in their types, so they are a `Backend` as they are: each of the
block's operations is one or two of MLX's. `BlockT.run` on `Arr D t` therefore builds MLX's graph for
the block, and the suite in `ProofFormer.TensorSuite` compares it with the proved code.

`Backend` reads arrays back with a pure function and MLX does it in `IO`. So `toDense` runs the action, whose result
depends only on the array. If MLX fails there, it prints why and exits, as a pure function cannot throw.
-/

namespace ProofFormer.MlxBackend

open MlxProof

private unsafe def runImpl {α : Type} [Nonempty α] (x : IO α) : α :=
  match unsafeIO x with
  | .ok a => a
  | .error e =>
    match unsafeIO (do IO.eprintln s!"proofformer-mlx: {e}"; IO.Process.exit 1 : IO α) with
    | .ok a => a
    | .error _ => runImpl x  -- not reached: `exit` does not return

/-- Perform an `IO` action whose result depends only on its inputs. -/
@[implemented_by runImpl]
opaque run {α : Type} [Nonempty α] (x : IO α) : α

instance {s : List Nat} : Nonempty (Dense Float s) := ⟨Dense.ofList 0 s []⟩

variable {D : Dev} {t : DType}

instance backend : Backend (Arr D t) Float where
  ofDense {s} x := .ofFloats ⟨(Dense.toList s x).toArray⟩ s
  toDense {s} x := run (do return Dense.ofList 0 s (← x.floats).toList)
  linear w x := x.matmul w.transpose
  scores q k := q.matmul k.transpose
  mix a v := a.matmul v
  softmaxRows {n m} scale a := Arr.softmax (s := [n]) (n := m) (show Arr D t [n, m] from a / .const scale)
  add a b := a + b
  addBias x b := x + b.broadcast _
  relu a := a.relu

/-! ## The gradient, from MLX -/

/-- The shapes of a block's parameters. -/
abbrev params (d k h : Nat) : List (List Nat) := [[k, d], [k, d], [d, d], [h, d], [h], [d, h], [d]]

def toArrs {d k h : Nat} (b : Backend.BlockT (Arr D t) d k h) : Arrs D t (params d k h) :=
  (b.wq, b.wk, b.wv, b.w₁, b.b₁, b.w₂, b.b₂, ())

def ofArrs {d k h : Nat} : Arrs D t (params d k h) → Backend.BlockT (Arr D t) d k h
  | (wq, wk, wv, w₁, b₁, w₂, b₂, _) => { wq, wk, wv, w₁, b₁, w₂, b₂ }

/-- The mean squared error of a block's output, and its gradient by every parameter. -/
def lossAndGrad {d k h n : Nat} (b : Backend.BlockT (Arr D t) d k h) (scale : Float) (x y : Arr D t [n, d]) :
    Arr D t [] × Backend.BlockT (Arr D t) d k h :=
  let (l, g) := valueAndGrad (fun p => ((ofArrs p).run scale x - y).square.meanAll) (toArrs b)
  (l, ofArrs g)

end ProofFormer.MlxBackend
