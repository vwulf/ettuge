import TileProof.Interp
import TileProof.Kernels
import ProofFormer.Tensor

/-!
# A ProofFormer block as six kernel launches

`Backend.BlockT.run` (ProofFormer's tensor block) as a program of launches over
named matrices:

1. `qs = x Wqᵀ`, `ks = x Wkᵀ`, `vs = x Wvᵀ` (three `linear`s);
2. `ys = x + softmax(qs ksᵀ / scale) vs` (`attentionRes`);
3. `hid = relu(ys W₁ᵀ + b₁)` (`linearBiasRelu`);
4. `out = ys + (hid W₂ᵀ + b₂)` (`linearBiasRes`).

A launch names its matrices and floats; the sizes are read off the matrices'
shapes (`LaunchOf.resolve`).

`TileProof.Check` runs it in the interpreter and compares every stage with
ProofFormer's `Flat` backend; the same launches are written out for Triton.

Core Lean only.
-/

namespace TileProof

open ProofFormer ProofFormer.Backend Kernels

/-- An argument of a launch, in the kernel's order: a matrix by its name in the
program, or a value. -/
inductive PArgOf (α : Type) where
  | mat (name : String)
  | size (n : Nat)
  | scalar (x : α)

abbrev PArg := PArgOf Float

/-- A launch binds the kernel's matrix parameters to the program's matrices,
and its float parameters to values, **by name**. The sizes are not given: they
are read off the matrices' shapes, so they can't be passed in the wrong order. -/
structure LaunchOf (α : Type) where
  kernel : Kernel
  mats : List (String × String)
  scalars : List (String × α) := []

abbrev Launch := LaunchOf Float

variable {α : Type} [Scalar α]

/-- Bind a size read from a matrix, or check it against an earlier binding. -/
def bindSize (k : Kernel) (p : MatArg) (sizes : List (String × Nat)) (e : IExpr) (v : Nat) :
    Except String (List (String × Nat)) :=
  match e with
  | .size n => match sizes.lookup n with
    | none => .ok (sizes ++ [(n, v)])
    | some w => if w == v then .ok sizes else
      .error s!"{k.name}: {p.name} has {n} = {v}, but an earlier matrix has {n} = {w}"
  | _ => .ok sizes

/-- The launch's arguments in the kernel's order, and its grid. Every matrix
and float parameter must be bound exactly once. -/
def LaunchOf.resolve (l : LaunchOf α) (mem : MemOf α) : Except String (List (PArgOf α) × (Nat × Nat)) := do
  let k := l.kernel
  for (p, _) in l.mats do
    unless k.mats.any (·.name == p) do throw s!"{k.name} has no matrix parameter {p}"
  for (p, _) in l.scalars do
    unless k.scalars.contains p do throw s!"{k.name} has no float parameter {p}"
  let mut sizes : List (String × Nat) := []
  let mut mats : List (PArgOf α) := []
  for p in k.mats do
    let some g := l.mats.lookup p.name | throw s!"{k.name}: matrix {p.name} isn't bound"
    let m ← lookup "matrix" mem g
    sizes ← bindSize k p sizes p.rows m.rows
    sizes ← bindSize k p sizes p.cols m.cols
    mats := mats ++ [.mat g]
  let sizeArgs ← k.sizes.mapM fun n => match sizes.lookup n with
    | some v => pure (PArgOf.size v)
    | none => throw s!"{k.name}: size {n} appears in no matrix"
  let scalarArgs ← k.scalars.mapM fun n => match l.scalars.lookup n with
    | some v => pure (PArgOf.scalar v)
    | none => throw s!"{k.name}: float {n} isn't bound"
  return (mats ++ sizeArgs ++ scalarArgs, ← k.gridFor sizes)

/-- Run the launches in order over the program's matrices; each kernel's
matrices are written back to the program's afterwards. -/
def runProgram (mem : MemOf α) (ls : List (LaunchOf α)) : Except String (MemOf α) :=
  ls.foldlM (init := mem) fun mem l => do
    let (pargs, _) ← l.resolve mem
    let args ← pargs.mapM fun
      | .mat n => return ArgOf.mat (← lookup "matrix" mem n)
      | .size n => pure (ArgOf.size n)
      | .scalar x => pure (ArgOf.scalar x)
    let out ← l.kernel.run args
    return l.mats.foldl (init := mem) fun mem (p, g) =>
      match out.lookup p with
      | some m => mem.set g m
      | none => mem

/-- The block's launches, with blocks of `BK` and `BD` for the attention
kernel's head widths (the other sizes are read off the matrices). -/
def blockProgramWith (BK BD : Nat) (scale : α) : List (LaunchOf α) :=
  [{ kernel := linear 16 16 16, mats := [("x", "x"), ("w", "wq"), ("out", "qs")] },
   { kernel := linear 16 16 16, mats := [("x", "x"), ("w", "wk"), ("out", "ks")] },
   { kernel := linear 16 16 16, mats := [("x", "x"), ("w", "wv"), ("out", "vs")] },
   { kernel := attentionRes 16 16 BK BD
     mats := [("q", "qs"), ("k", "ks"), ("v", "vs"), ("res", "x"), ("out", "ys")]
     scalars := [("scale", scale)] },
   { kernel := linearBiasRelu 16 16 16,
     mats := [("x", "ys"), ("w", "w1"), ("b", "b1"), ("out", "hid")] },
   { kernel := linearBiasRes 16 16 16,
     mats := [("x", "hid"), ("w", "w2"), ("b", "b2"), ("res", "ys"), ("out", "out")] }]

/-- The block's launches for `n` tokens of width `d` and key width `k` (the
hidden width is read off the weights). -/
def blockProgram (d k : Nat) (scale : α) : List (LaunchOf α) :=
  blockProgramWith (blockFor k) (blockFor d) scale

def matOf (rows cols : Nat) (a : FloatArray) : Except String Mat :=
  match Mat.ofArray? rows cols a with
  | some m => .ok m
  | none => .error s!"{a.size} floats for a {rows}×{cols} matrix"

/-- The program's matrices for a block's weights and an input: weights and `x`
from `Flat` tensors, the intermediates and the output zero. -/
def blockMem {d k h n : Nat} (t : BlockT Flat d k h) (xs : Flat [n, d]) : Except String Mem := do
  return [("x", ← matOf n d xs.data), ("wq", ← matOf k d t.wq.data), ("wk", ← matOf k d t.wk.data),
    ("wv", ← matOf d d t.wv.data), ("w1", ← matOf h d t.w₁.data), ("b1", ← matOf 1 h t.b₁.data),
    ("w2", ← matOf d h t.w₂.data), ("b2", ← matOf 1 d t.b₂.data),
    ("qs", Mat.zeros n k), ("ks", Mat.zeros n k), ("vs", Mat.zeros n d), ("ys", Mat.zeros n d),
    ("hid", Mat.zeros n h), ("out", Mat.zeros n d)]

/-- The reference for each stage, from ProofFormer's `Flat` backend:
`qs`, `ys = x + attention` and the block's output. -/
def blockReference {d k h n : Nat} (t : BlockT Flat d k h) (scale : Float) (xs : Flat [n, d]) :
    List (String × FloatArray) :=
  let qs := linear t.wq xs
  let ks := linear t.wk xs
  let vs := linear t.wv xs
  let ys := Backend.add xs (mix (softmaxRows scale (scores qs ks)) vs)
  [("qs", qs.data), ("ys", ys.data), ("out", (t.run scale xs).data)]

end TileProof
