import ProofFormer.Tensor
import TorchProof

/-!
# ProofFormer on libtorch

`TorchOn p s` is a libtorch tensor of shape `s` on placement `p`: a device and
a dtype. `Torch` is Float64 on the CPU and `TorchMps` Float32 on Apple's GPU
(roadmap phase T6). `Backend (TorchOn p) Float` runs each of the block's operations as one libtorch call:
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

/-- Where the tensors live and in which dtype. The default, Float64 on the CPU,
is the backend the theorems' numbers are checked on to 1e-12; Apple's MPS device
has no Float64, so it runs in Float32 (`mps`). -/
structure Placement where
  device : Device := .cpu
  kind : Kind := .float64
  deriving Repr, BEq

/-- Float32 on Apple's GPU, through Metal Performance Shaders. -/
def Placement.mps : Placement := { device := .mps, kind := .float32 }

/-- Float32 on the CPU: the same arithmetic as `mps`, to compare it with. -/
def Placement.cpu32 : Placement := { kind := .float32 }

/-- A libtorch tensor whose shape is `s`, on `p`'s device in `p`'s dtype. -/
structure TorchOn (p : Placement) (s : List Nat) where
  tensor : Tensor

/-- Float64 on the CPU. -/
abbrev Torch := TorchOn {}

/-- Float32 on MPS. -/
abbrev TorchMps := TorchOn .mps

instance {p : Placement} {s : List Nat} : Nonempty (TorchOn p s) :=
  let ⟨t⟩ := (inferInstance : Nonempty Tensor); ⟨⟨t⟩⟩

instance {s : List Nat} : Nonempty (Dense Float s) := ⟨Dense.ofList 0 s []⟩

/-- tch's kind code for Float64. -/
def f64 : Int32 := Kind.float64.code

/-- Load a dense tensor (copied, row-major): built as Float64 on the CPU, cast to
`p`'s dtype there (MPS can't hold Float64), then moved to `p`'s device. -/
def ofDenseIO {s : List Nat} (x : Dense Float s) (p : Placement := {}) : IO (TorchOn p s) := do
  let t ← Tensor.ofFloatArray ⟨(Dense.toList s x).toArray⟩ (s.toArray.map (·.toUInt64))
  let t ← if p.kind == .float64 then pure t else t.toKind p.kind.code
  return ⟨← if p.device == .cpu then pure t else t.toDevice p.device⟩

/-- Read back to the CPU, widened to Float64. -/
def toDenseIO {p : Placement} {s : List Nat} (x : TorchOn p s) : IO (Dense Float s) := do
  return Dense.ofList 0 s (← x.tensor.toFloatArray).toList

/-- One libtorch call on tensors, as a pure function. -/
@[inline] def lift {p : Placement} {s : List Nat} (f : IO Tensor) : TorchOn p s := run (do return ⟨← f⟩)

/-- Every operation keeps its inputs' device and dtype, so the one instance serves
every placement. -/
instance backend {p : Placement} : Backend (TorchOn p) Float where
  ofDense x := run (ofDenseIO x p)
  toDense x := run (toDenseIO x)
  linear w x := lift (Tensor.linear x.tensor w.tensor)
  scores q k := lift do q.tensor.matmul (← k.tensor.t)
  mix a v := lift (a.tensor.matmul v.tensor)
  softmaxRows scale a := lift do Ops.softmax (← Ops.div_scalar a.tensor scale) (-1) p.kind.code
  add a b := lift (a.tensor.add b.tensor)
  addBias x b := lift (x.tensor.add b.tensor)
  relu a := lift a.tensor.relu

/-- A copy of `x` that records operations for autograd. -/
def leaf {p : Placement} {s : List Nat} (x : TorchOn p s) : IO (TorchOn p s) := return ⟨← x.tensor.setRequiresGrad true⟩

/-- The gradient accumulated on a leaf by `backward`. -/
def grad {p : Placement} {s : List Nat} (x : TorchOn p s) : IO (TorchOn p s) := return ⟨← x.tensor.grad⟩

end ProofFormer.TorchBackend
