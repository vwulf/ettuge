import ProofFormer.Tensor

/-!
# A StableHLO fragment, typed by shape

`Hlo α s` is a program, written as a term, that computes a tensor of shape `s`
with scalars in `α`. Its constructors are the StableHLO operations a ProofFormer
block needs, one for one:

| constructor | StableHLO |
| --- | --- |
| `lit x` | a function argument (the printer hoists literals to arguments) |
| `splat s c` | `stablehlo.constant` of a scalar, broadcast |
| `add`, `div`, `max`, `exp` | `stablehlo.add`, `divide`, `maximum`, `exponential` |
| `dotNT a b` | `stablehlo.dot_general`, contracting `[1] x [1]` (`a bᵀ`) |
| `dotNN a b` | `stablehlo.dot_general`, contracting `[1] x [0]` (`a b`) |
| `transpose a` | `stablehlo.transpose`, `dims = [1, 0]` |
| `rowSum a` | `stablehlo.reduce` with `stablehlo.add` over dimension 1 |
| `bcastRow b`, `bcastCol v` | `stablehlo.broadcast_in_dim`, `dims = [1]` and `[0]` |
| `mul`, `sub`, `sqrt` | `stablehlo.multiply`, `subtract`, `sqrt` |
| `selectPos x g` | `stablehlo.compare GT` with zero, then `stablehlo.select` |
| `sum0 a` | `stablehlo.reduce` with `stablehlo.add` over dimension 0 |

Shapes are in the types, so a program that type checks has operands of the
shapes StableHLO requires: the printer never has to infer or check one.

`eval` is the meaning of a program, over any scalar type, written with the same
`Vec` operations ProofFormer's proved code uses. Sums run from the first index up
(`Vec.sumFn`); XLA may sum in another order, which on `Float` is the only
source of difference the checks see.

Core Lean only.
-/

namespace JaxProof

open ProofFormer

/-- A program computing a tensor of shape `s`, in a fragment of StableHLO. -/
inductive Hlo (α : Type) : List Nat → Type where
  | lit {s : List Nat} (x : Dense α s) : Hlo α s
  | splat (s : List Nat) (c : α) : Hlo α s
  | add {s : List Nat} : Hlo α s → Hlo α s → Hlo α s
  | div {s : List Nat} : Hlo α s → Hlo α s → Hlo α s
  | max {s : List Nat} : Hlo α s → Hlo α s → Hlo α s
  | exp {s : List Nat} : Hlo α s → Hlo α s
  | dotNT {n m k : Nat} : Hlo α [n, k] → Hlo α [m, k] → Hlo α [n, m]
  | dotNN {n m d : Nat} : Hlo α [n, m] → Hlo α [m, d] → Hlo α [n, d]
  | transpose {n m : Nat} : Hlo α [n, m] → Hlo α [m, n]
  | rowSum {n m : Nat} : Hlo α [n, m] → Hlo α [n]
  | bcastRow {n o : Nat} : Hlo α [o] → Hlo α [n, o]
  | bcastCol {n m : Nat} : Hlo α [n] → Hlo α [n, m]
  -- For gradients and optimisers (`JaxProof.Grad`):
  | mul {s : List Nat} : Hlo α s → Hlo α s → Hlo α s
  | sub {s : List Nat} : Hlo α s → Hlo α s → Hlo α s
  | sqrt {s : List Nat} : Hlo α s → Hlo α s
  /-- `selectPos x g`: `g` where `x > 0`, else `0` (ReLU's derivative). -/
  | selectPos {s : List Nat} : Hlo α s → Hlo α s → Hlo α s
  /-- Sum over the first dimension. -/
  | sum0 {n : Nat} {s : List Nat} : Hlo α (n :: s) → Hlo α s

/-! ## Elementwise operations on dense tensors of any shape -/

namespace DenseOps
variable {α : Type}

/-- `f` on corresponding entries. -/
def map2 (f : α → α → α) : (s : List Nat) → Dense α s → Dense α s → Dense α s
  | [], a, b => f a b
  | _ :: s, a, b => (fun p => map2 f s p.1 p.2) <$> pair a b

/-- `f` on every entry. -/
def map (f : α → α) : (s : List Nat) → Dense α s → Dense α s
  | [], a => f a
  | _ :: s, a => map f s <$> a

/-- Every entry `c`. -/
def splat (c : α) : (s : List Nat) → Dense α s
  | [] => c
  | _ :: s => pure (splat c s)

/-- The sum over the first dimension, from `0` upwards in index order. -/
def sum0 [Add α] [Zero α] {n : Nat} (s : List Nat) (x : Vec n (Dense α s)) : Dense α s :=
  Fin.foldl n (fun acc i => map2 (· + ·) s acc (x.get i)) (splat 0 s)

end DenseOps

/-- The scalar operations gradients and optimisers need beyond the forward
block's: subtraction, square root, and a test for `x > 0`. -/
class GradOps (α : Type) where
  sub : α → α → α
  sqrt : α → α
  pos : α → Bool

instance : GradOps Float := ⟨(· - ·), Float.sqrt, (· > 0)⟩

/-! ## Meaning -/

namespace Hlo
variable {α : Type} [Add α] [Mul α] [Zero α] [Div α] [Max α] [Exp α] [GradOps α]

/-- What a program computes. -/
def eval : {s : List Nat} → Hlo α s → Dense α s
  | _, .lit x => x
  | s, .splat _ c => DenseOps.splat c s
  | s, .add a b => DenseOps.map2 (· + ·) s (eval a) (eval b)
  | s, .div a b => DenseOps.map2 (· / ·) s (eval a) (eval b)
  | s, .max a b => DenseOps.map2 Max.max s (eval a) (eval b)
  | s, .exp a => DenseOps.map Exp.exp s (eval a)
  | _, .dotNT a b =>
    let x : Vec _ (Vec _ α) := eval a
    let y : Vec _ (Vec _ α) := eval b
    Vec.ofFn fun i => Vec.ofFn fun j => Vec.sumFn fun l => (x.get i).get l * (y.get j).get l
  | _, .dotNN a b =>
    let x : Vec _ (Vec _ α) := eval a
    let y : Vec _ (Vec _ α) := eval b
    Vec.ofFn fun i => Vec.ofFn fun j => Vec.sumFn fun l => (x.get i).get l * (y.get l).get j
  | _, .transpose a =>
    let x : Vec _ (Vec _ α) := eval a
    Vec.ofFn fun i => Vec.ofFn fun j => (x.get j).get i
  | _, .rowSum a =>
    let x : Vec _ (Vec _ α) := eval a
    Vec.ofFn fun i => Vec.sumFn fun l => (x.get i).get l
  | _, .bcastRow b =>
    let v : Vec _ α := eval b
    Vec.ofFn fun _ => v
  | _, .bcastCol v =>
    let x : Vec _ α := eval v
    Vec.ofFn fun i => Vec.ofFn fun _ => x.get i
  | s, .mul a b => DenseOps.map2 (· * ·) s (eval a) (eval b)
  | s, .sub a b => DenseOps.map2 GradOps.sub s (eval a) (eval b)
  | s, .sqrt a => DenseOps.map GradOps.sqrt s (eval a)
  | s, .selectPos x g =>
    DenseOps.map2 (fun x g => if GradOps.pos x then g else 0) s (eval x) (eval g)
  | _, .sum0 (s := s) a => DenseOps.sum0 s (eval a)

end Hlo

/-! ## The block, traced -/

/-- Softmax along rows after dividing by `scale`, as StableHLO computes it:
exponentiate, sum each row, divide by the broadcast sums. -/
def softmaxRowsHlo {α : Type} {n m : Nat} (scale : α) (a : Hlo α [n, m]) : Hlo α [n, m] :=
  let e := Hlo.exp (.div a (.splat _ scale))
  .div e (.bcastCol (.rowSum e))

/-- Every `Backend` operation as a StableHLO program. Running `BlockT.run` on
this backend does no arithmetic: it builds the block's program. `toDense` is the
program's meaning, `eval`; the XLA runner gives the same program to XLA. -/
instance backend {α : Type} [Add α] [Mul α] [Zero α] [Div α] [Max α] [Exp α] [GradOps α] :
    Backend (Hlo α) α where
  ofDense x := .lit x
  toDense x := x.eval
  linear w x := .transpose (.dotNT w x)
  scores q k := .dotNT q k
  mix a v := .dotNN a v
  softmaxRows scale a := softmaxRowsHlo scale a
  add a b := .add a b
  addBias x b := .add x (.bcastRow b)
  relu a := .max a (.splat _ 0)

end JaxProof
