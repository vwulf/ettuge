import ProofFormer.Instances

/-!
# A tensor backend for ProofFormer

`ProofFormer.Basic` writes the block against an applicative and a counit, one
token at a time. A tensor library works the other way round: it has a handful of
whole-array operations (matrix products, a row softmax, broadcasting) and no
notion of `pair`. This file is the bridge.

* `Backend T α` is the interface: tensors `T s` indexed by their shape
  `s : List Nat`, with scalars in `α`, and the seven operations a block needs.
  `linear` is torch's `F.linear` (`x Wᵀ`), `scores` is `q kᵀ` and `mix` is `a v`.
* `BlockT.run` is the block written once over that interface.
* `Dense α` nests `Vec`: a tensor of shape `[n, d]` is literally a
  `Vec n (Vec d α)`, and its operations are the generic ProofFormer ones. So it is
  the proved code, and `BlockT.run_dense` says the tensor block on `Dense` is
  `Block.run`, for any scalar type.
* `Flat` keeps a row-major `FloatArray`, the storage a torch tensor has. It adds in
  the same order as `Dense`, so on `Float` the two agree bit for bit
  (`ProofFormer.TensorSuite` checks this on random blocks).

A libtorch backend is the next instance of the same class (roadmap phase T5).

Core Lean only.
-/

namespace ProofFormer

/-! ## Dense tensors: nested vectors -/

/-- A tensor of shape `s` as nested `Vec`s. `Dense α [n, d]` unfolds to
`Vec n (Vec d α)`. -/
@[reducible] def Dense (α : Type) : List Nat → Type
  | [] => α
  | n :: s => Vec n (Dense α s)

namespace Dense
variable {α : Type}

/-- The entries in row-major order. -/
def toList : (s : List Nat) → Dense α s → List α
  | [], a => [a]
  | _ :: s, v => (Vec.toList v).flatMap (toList s)

/-- The number of entries of a tensor of shape `s`. -/
def numel (s : List Nat) : Nat := s.foldr (· * ·) 1

/-- Build from row-major entries; `d` fills in if the list is too short. -/
def ofList (d : α) : (s : List Nat) → List α → Dense α s
  | [], xs => xs.headD d
  | n :: s, xs => Vec.ofFn fun i : Fin n => ofList d s (xs.drop (i.val * numel s))

end Dense

/-! ## The interface -/

/-- What a tensor library has to provide to run a ProofFormer block. Shapes are in
the types; a backend whose tensors carry their shape at run time (libtorch)
checks it at the boundary. -/
class Backend (T : List Nat → Type) (α : outParam Type) where
  /-- Load and read back, through the reference representation. -/
  ofDense {s : List Nat} : Dense α s → T s
  toDense {s : List Nat} : T s → Dense α s
  /-- `x Wᵀ`: every row of `x` through the weight matrix `W`, torch's `F.linear`. -/
  linear {o i n : Nat} : T [o, i] → T [n, i] → T [n, o]
  /-- `q kᵀ`: every query dotted with every key. -/
  scores {n m k : Nat} : T [n, k] → T [m, k] → T [n, m]
  /-- `a v`: each output row is a weighted sum of the rows of `v`. -/
  mix {n m d : Nat} : T [n, m] → T [m, d] → T [n, d]
  /-- Softmax along the last axis, after dividing by `scale`. -/
  softmaxRows {n m : Nat} : α → T [n, m] → T [n, m]
  /-- Entrywise sum. -/
  add {s : List Nat} : T s → T s → T s
  /-- Add a bias to every row. -/
  addBias {n o : Nat} : T [n, o] → T [o] → T [n, o]
  /-- ReLU on every entry. -/
  relu {s : List Nat} : T s → T s

namespace Backend

/-! ## The block over any backend -/

/-- The weights of one block, as tensors: model width `d`, key width `k`, hidden
width `h`. `w₁ b₁ w₂ b₂` are the MLP's two affine layers. -/
structure BlockT (T : List Nat → Type) (d k h : Nat) where
  wq : T [k, d]
  wk : T [k, d]
  wv : T [d, d]
  w₁ : T [h, d]
  b₁ : T [h]
  w₂ : T [d, h]
  b₂ : T [d]

variable {T : List Nat → Type} {α : Type} [Backend T α]

/-- The two-layer MLP on every row. -/
def BlockT.mlp {d k h n : Nat} (blk : BlockT T d k h) (ys : T [n, d]) : T [n, d] :=
  addBias (linear blk.w₂ (relu (addBias (linear blk.w₁ ys) blk.b₁))) blk.b₂

/-- One block on `n` tokens: self-attention with a residual connection, then the
MLP with a residual connection. The same steps as `Block.run`, but as whole-tensor
operations. -/
def BlockT.run {d k h n : Nat} (blk : BlockT T d k h) (scale : α) (xs : T [n, d]) : T [n, d] :=
  let qs := linear blk.wq xs
  let ks := linear blk.wk xs
  let vs := linear blk.wv xs
  let att := mix (softmaxRows scale (scores qs ks)) vs
  let ys := add xs att
  add ys (blk.mlp ys)

/-- Load a block's weights into a backend. -/
def BlockT.ofBlock {d k h : Nat} (blk : Block (Vec d) (Vec k) (Vec h) α) : BlockT T d k h where
  wq := ofDense (s := [k, d]) blk.wq
  wk := ofDense (s := [k, d]) blk.wk
  wv := ofDense (s := [d, d]) blk.wv
  w₁ := ofDense (s := [h, d]) blk.l₁.weight
  b₁ := ofDense (s := [h]) blk.l₁.bias
  w₂ := ofDense (s := [d, h]) blk.l₂.weight
  b₂ := ofDense (s := [d]) blk.l₂.bias

end Backend

/-! ## The reference backend: `Dense` is the proved code -/

namespace Dense
variable {α : Type} [Add α] [Mul α] [Zero α] [Div α] [Max α] [Exp α]

/-- Entrywise sum of two dense tensors of the same shape. -/
def add : (s : List Nat) → Dense α s → Dense α s → Dense α s
  | [], a, b => a + b
  | _ :: s, a, b => (fun p => add s p.1 p.2) <$> pair a b

/-- ReLU on every entry. -/
def relu : (s : List Nat) → Dense α s → Dense α s
  | [], a => ProofFormer.relu a
  | _ :: s, a => relu s <$> a

/-- Every operation is the generic ProofFormer one on `Vec`. -/
instance backend : Backend (Dense α) α where
  ofDense x := x
  toDense x := x
  linear w x := mulMV w <$> x
  scores q k := mulMMT q k
  mix a v := mulMM a v
  softmaxRows scale a := (fun row => softmax scale row) <$> a
  add {s} a b := add s a b
  addBias x b := (fun r => (fun p : α × α => p.1 + p.2) <$> pair r b) <$> x
  relu {s} a := relu s a

end Dense

/-! ## The tensor block on `Dense` is `Block.run` -/

namespace Dense
variable {α : Type} [Add α] [Mul α] [Zero α] {n o i : Nat}

omit [Mul α] [Zero α] in
theorem add_pair (a b : Vec n α) : (fun p : α × α => p.1 + p.2) <$> pair a b = a + b := by
  apply Vec.ext; intro j; simp

/-- An affine layer as `linear` then `addBias` is `Linear.run`. -/
theorem linear_run (l : Linear (Vec o) (Vec i) α) (x : Vec i α) :
    mulMV l.weight x + l.bias = l.run x := by
  apply Vec.ext; intro j; simp [mulMV, Linear.run]

end Dense

namespace Backend
variable {α : Type} [Add α] [Mul α] [Zero α] [Div α] [Max α] [Exp α]

/-- On the reference backend, the tensor block computes exactly what the
applicative block of `ProofFormer.Basic` computes, for any scalar type: the
theorems proved about `Block.run` (permutation equivariance, agreement with
`Matrix.mulVec`) hold for `BlockT.run` on `Dense` as stated. -/
theorem BlockT.run_dense {d k h n : Nat} (blk : Block (Vec d) (Vec k) (Vec h) α) (scale : α)
    (xs : Vec n (Vec d α)) :
    (BlockT.ofBlock (T := Dense α) blk).run scale xs = blk.run (softmax scale) ProofFormer.relu xs := by
  apply Vec.ext; intro i
  simp only [BlockT.run, BlockT.mlp, BlockT.ofBlock, Block.run, ProofFormer.mlp, Backend.add,
    Backend.addBias, Backend.linear, Backend.relu, Backend.scores, Backend.mix,
    Backend.softmaxRows, Backend.ofDense, Dense.add, Dense.relu, attention]
  simp only [Vec.get_map, Vec.get_add, Dense.add_pair, Dense.linear_run]

end Backend

/-! ## A flat backend: row-major `FloatArray`, as torch stores a tensor -/

/-- A tensor of shape `s` as `numel s` floats in row-major order. -/
structure Flat (s : List Nat) where
  data : FloatArray

namespace Flat

/-- Entry `i` (zero past the end, which the shapes rule out). -/
@[inline] def at! (a : FloatArray) (i : Nat) : Float := a.get! i

/-- `out[r, c] = f r c` for an `n × m` result. -/
@[inline] def tabulate (n m : Nat) (f : Nat → Nat → Float) : FloatArray := Id.run do
  let mut out := FloatArray.emptyWithCapacity (n * m)
  for r in [0:n] do
    for c in [0:m] do
      out := out.push (f r c)
  return out

/-- `∑ l < len, f l`, added from `l = 0` upwards starting at `0`, the order
`Vec.sum` uses, so results match `Dense` exactly. -/
@[inline] def sumTo (len : Nat) (f : Nat → Float) : Float := Id.run do
  let mut acc : Float := 0
  for l in [0:len] do
    acc := acc + f l
  return acc

/-- `Σ l, a[ra, l] * b[rb, l]` over rows of width `k`. -/
@[inline] def rowDot (a b : FloatArray) (k ra rb : Nat) : Float :=
  sumTo k fun l => at! a (ra * k + l) * at! b (rb * k + l)

def map (f : Float → Float) (a : FloatArray) : FloatArray := Id.run do
  let mut out := FloatArray.emptyWithCapacity a.size
  for x in a do out := out.push (f x)
  return out

def zipWith (f : Float → Float → Float) (a b : FloatArray) : FloatArray := Id.run do
  let mut out := FloatArray.emptyWithCapacity a.size
  for i in [0:a.size] do out := out.push (f (at! a i) (at! b i))
  return out

instance backend : Backend Flat Float where
  ofDense {s} x := ⟨⟨(Dense.toList s x).toArray⟩⟩
  toDense {s} x := Dense.ofList 0 s x.data.toList
  linear {o i n} w x := ⟨tabulate n o fun r c => rowDot w.data x.data i c r⟩
  scores {n m k} q kk := ⟨tabulate n m fun r c => rowDot q.data kk.data k r c⟩
  mix {n m d} a v := ⟨tabulate n d fun r c => sumTo m fun l => at! a.data (r * m + l) * at! v.data (l * d + c)⟩
  softmaxRows {n m} scale a :=
    let e := map (fun x => Float.exp (x / scale)) a.data
    ⟨tabulate n m fun r c => at! e (r * m + c) / sumTo m fun l => at! e (r * m + l)⟩
  add a b := ⟨zipWith (· + ·) a.data b.data⟩
  addBias {n o} x b := ⟨tabulate n o fun r c => at! x.data (r * o + c) + at! b.data c⟩
  relu a := ⟨map ProofFormer.relu a.data⟩

end Flat

end ProofFormer
