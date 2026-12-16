import ProofFormer.Tensor
import TorchProof

/-!
# ProofFormer on libtorch

`Torch s` is a libtorch tensor of shape `s`, in Float64 on the CPU, and
`Backend Torch Float` runs each of the block's operations as one libtorch call:
`linear` is `F.linear`, `scores` is `q @ kᵀ`, `mix` is `a @ v`, `softmaxRows` is
`softmax(x / scale)` on the last axis, and `addBias` broadcasts. So
`BlockT.run` over `Torch` is the block torch would run, and the suite in
`ProofFormer.TensorSuite` compares it against the proved code (`Dense`).

The operations are pure functions of their inputs, as in tch-rs: each makes a
new tensor and none changes its arguments. libtorch is called from `IO`, so
`run` performs the call where the value is needed. The shapes in the types rule
out libtorch's shape errors; if libtorch still fails, `run` prints the error and
exits, because a pure function has no way to return it.

Tensors built from leaves that require gradients keep torch's autograd graph, so
`BlockT.run` over `Torch` can also be differentiated by torch (`Main.lean`
checks that against ProofFormer's own tape).
-/

namespace ProofFormer.TorchBackend

open TorchProof

/-- Perform an `IO` action whose result depends only on its inputs. -/
private unsafe def runImpl {α : Type} [Nonempty α] (x : IO α) : α :=
  match unsafeIO x with
  | .ok a => a
  | .error e =>
    match unsafeIO (do IO.eprintln s!"proofformer-torch: libtorch failed: {e}"; IO.Process.exit 1 : IO α) with
    | .ok a => a
    | .error _ => runImpl x  -- not reached: `exit` does not return

@[implemented_by runImpl]
opaque run {α : Type} [Nonempty α] (x : IO α) : α

/-- A libtorch tensor whose shape is `s`. -/
structure Torch (s : List Nat) where
  tensor : Tensor

instance {s : List Nat} : Nonempty (Torch s) :=
  let ⟨t⟩ := (inferInstance : Nonempty Tensor); ⟨⟨t⟩⟩

instance {s : List Nat} : Nonempty (Dense Float s) := ⟨Dense.ofList 0 s []⟩

/-- tch's kind code for Float64. -/
def f64 : Int32 := 7

/-- Load a dense tensor (copied, row-major) as a Float64 CPU tensor. -/
def ofDenseIO {s : List Nat} (x : Dense Float s) : IO (Torch s) := do
  return ⟨← Tensor.ofFloatArray ⟨(Dense.toList s x).toArray⟩ (s.toArray.map (·.toUInt64))⟩

def toDenseIO {s : List Nat} (x : Torch s) : IO (Dense Float s) := do
  return Dense.ofList 0 s (← x.tensor.toFloatArray).toList

/-- One libtorch call on tensors, as a pure function. -/
@[inline] def lift {s : List Nat} (f : IO Tensor) : Torch s := run (do return ⟨← f⟩)

instance backend : Backend Torch Float where
  ofDense x := run (ofDenseIO x)
  toDense x := run (toDenseIO x)
  linear w x := lift (Tensor.linear x.tensor w.tensor)
  scores q k := lift do q.tensor.matmul (← k.tensor.t)
  mix a v := lift (a.tensor.matmul v.tensor)
  softmaxRows scale a := lift do Ops.softmax (← Ops.div_scalar a.tensor scale) (-1) f64
  add a b := lift (a.tensor.add b.tensor)
  addBias x b := lift (x.tensor.add b.tensor)
  relu a := lift a.tensor.relu

/-- A copy of `x` that records operations for autograd. -/
def leaf {s : List Nat} (x : Torch s) : IO (Torch s) := return ⟨← x.tensor.setRequiresGrad true⟩

/-- The gradient accumulated on a leaf by `backward`. -/
def grad {s : List Nat} (x : Torch s) : IO (Torch s) := return ⟨← x.tensor.grad⟩

end ProofFormer.TorchBackend
