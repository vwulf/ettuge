import ProofFormer.Instances

/-!
# The continuous Funcformer: `CVector` as Chebyshev series

The post's `CVector a = Float -> a` is the Reader applicative read over a real
interval, with integration over `[-1, 1]` as its counit. `ProofFormer.Proofs.Cheb`
states that version over `ℝ`; this file is the executable one the post runs:

* a function on `[-1, 1]` is kept as its first `n` Chebyshev coefficients
  (`CFun n α`, meaning `∑ k, c k * T_k x`);
* a dot product `∫ f g` becomes `aᵀ W b`, with `W j k = ∫ T_j T_k` in closed form
  (`chebWeight`; proved exact in `ProofFormer.Proofs.Cheb`);
* a matrix is a two-argument function, kept as an `n × n` coefficient matrix, and
  matrix multiplication becomes integration over the shared argument;
* pointwise nonlinearities (ReLU, the MLP) go through the values at the Chebyshev
  nodes and back (a discrete Chebyshev transform). The softmax is applied to the
  coefficients of each row of the score kernel, as in the post, which calls it
  "a slightly less faithful implementation".

The closed forms (`chebIntT`, `chebWeight`, `CFun.eval`, `CFun.dot`, `CKer.apply`)
are generic in the scalar, so the theorems over `ℝ` are about the same code that
runs on `Float`.
-/

namespace ProofFormer

/-- `Float` has no `IntCast` in core; the closed-form weights need one. -/
instance : IntCast Float := ⟨Float.ofInt⟩

section Generic
variable {α : Type}

/-- `∫_{-1}^{1} T_k(x) dx`: zero for odd `k`, `2 / (1 - k²)` for even `k`. -/
def chebIntT [IntCast α] [Div α] [Zero α] (k : Nat) : α :=
  if k % 2 = 1 then 0 else ((2 : Int) : α) / ((1 - (k : Int) ^ 2 : Int) : α)

/-- `W j k = ∫_{-1}^{1} T_j T_k`, from `2 T_j T_k = T_{j+k} + T_{|j-k|}`. -/
def chebWeight [IntCast α] [Div α] [Zero α] [Add α] (j k : Nat) : α :=
  (chebIntT (j + k) + chebIntT ((j : Int) - k).natAbs) / ((2 : Int) : α)

/-- `(T_k x, T_{k+1} x)` by the three-term recurrence `T_{k+2} = 2x T_{k+1} - T_k`. -/
def chebTPair [Add α] [Sub α] [Mul α] [OfNat α 1] [OfNat α 2] (x : α) : Nat → α × α
  | 0 => (1, x)
  | k + 1 => let p := chebTPair x k; (p.2, 2 * x * p.2 - p.1)

/-- `T_k x`. -/
def chebT [Add α] [Sub α] [Mul α] [OfNat α 1] [OfNat α 2] (x : α) (k : Nat) : α :=
  (chebTPair x k).1

end Generic

/-- A function on `[-1, 1]` as its first `n` Chebyshev coefficients. -/
structure CFun (n : Nat) (α : Type) where
  coeff : Vec n α

/-- A function of two variables on `[-1, 1]²`: `K x y = ∑ j k, A j k * T_j x * T_k y`.
This is the continuous version of a matrix. -/
structure CKer (n : Nat) (α : Type) where
  coeff : Vec n (Vec n α)

namespace CFun
variable {n : Nat} {α : Type}

/-- Evaluate the series at a point. -/
def eval [Add α] [Sub α] [Mul α] [Zero α] [OfNat α 1] [OfNat α 2] (c : CFun n α) (x : α) : α :=
  Vec.sumFn fun k => c.coeff.get k * chebT x k.val

/-- `∫_{-1}^{1} f g`, computed as `aᵀ W b`. This is the counit of the post's
`CVector` applied to the pointwise product. -/
def dot [IntCast α] [Div α] [Zero α] [Add α] [Mul α] (a b : CFun n α) : α :=
  Vec.sumFn fun j => Vec.sumFn fun k => a.coeff.get j * chebWeight j.val k.val * b.coeff.get k

instance [Add α] : Add (CFun n α) := ⟨fun a b => ⟨a.coeff + b.coeff⟩⟩
instance [Zero α] : Zero (CFun n α) := ⟨⟨0⟩⟩

def smul [Mul α] (s : α) (c : CFun n α) : CFun n α := ⟨(s * ·) <$> c.coeff⟩

end CFun

namespace CKer
variable {n : Nat} {α : Type}

/-- `(K v) x = ∫_{-1}^{1} K x y * v y dy`: on coefficients, `A W v`. -/
def apply [IntCast α] [Div α] [Zero α] [Add α] [Mul α] (K : CKer n α) (v : CFun n α) : CFun n α :=
  ⟨Vec.ofFn fun j => CFun.dot ⟨K.coeff.get j⟩ v⟩

/-- The kernel `K x y = ∑ c, q_c x * k_c y` of query–key scores, summed over
channels: the continuous `queries * keysᵀ`. -/
def outer [Add α] [Mul α] [Zero α] {d : Nat} (qs ks : Vec d (CFun n α)) : CKer n α :=
  ⟨Vec.ofFn fun j => Vec.ofFn fun l =>
    Vec.sumFn fun c => (qs.get c).coeff.get j * (ks.get c).coeff.get l⟩

end CKer

/-! ## Float only: nodes, transforms and the block -/

namespace CFun
variable {n : Nat}

/-- The Chebyshev nodes `x_j = cos (π (j + ½) / n)`. -/
def node (n : Nat) (j : Fin n) : Float :=
  Float.cos (3.141592653589793 * (j.val.toFloat + 0.5) / n.toFloat)

/-- The degree-`< n` interpolant through the values at the Chebyshev nodes:
`c_k = (2/n) ∑_j f(x_j) T_k(x_j)`, with `c_0` halved. -/
def ofSamples (ys : Vec n Float) : CFun n Float :=
  ⟨Vec.ofFn fun k =>
    let s := Vec.sumFn fun j => ys.get j * chebT (node n j) k.val
    (if k.val = 0 then 1.0 else 2.0) * s / n.toFloat⟩

def ofFn (f : Float → Float) : CFun n Float := ofSamples (Vec.ofFn fun j => f (node n j))

def samples (c : CFun n Float) : Vec n Float := Vec.ofFn fun j => c.eval (node n j)

/-- A pointwise function, applied at the nodes and interpolated back. -/
def pointwise (f : Float → Float) (c : CFun n Float) : CFun n Float :=
  ofSamples (f <$> samples c)

end CFun

/-- A `d`-channel function of position: the post's `CVector (Vector d Float)`,
stored channel by channel. -/
abbrev CSeq (n d : Nat) := Vec d (CFun n Float)

namespace CSeq
variable {n d k h : Nat}

/-- A position-independent linear map on channels: `(W u)(x) = W (u x)`. -/
def mapLinear (w : Vec k (Vec d Float)) (u : CSeq n d) : CSeq n k :=
  Vec.ofFn fun o => Vec.sumFn fun c => CFun.smul ((w.get o).get c) (u.get c)

/-- Apply a function `Vec d Float → Vec d Float` at every node, then interpolate
each channel back. -/
def pointwiseVec (f : Vec d Float → Vec d Float) (u : CSeq n d) : CSeq n d :=
  let ss : Vec d (Vec n Float) := Vec.ofFn fun c => (u.get c).samples
  let out : Vec n (Vec d Float) := Vec.ofFn fun j => f (Vec.ofFn fun c => (ss.get c).get j)
  Vec.ofFn fun c => CFun.ofSamples (Vec.ofFn fun j => (out.get j).get c)

/-- Continuous single-head attention:
`out_c x = ∫ softmax_y (q(x) · k(y) / scale) v_c(y) dy`, with the softmax taken on
each row of the score kernel's coefficients, as in the post. -/
def attention (scale : Float) (qs ks : CSeq n k) (vs : CSeq n d) : CSeq n d :=
  let S := CKer.outer qs ks
  let A : CKer n Float := ⟨(fun row => softmax scale row) <$> S.coeff⟩
  Vec.ofFn fun c => A.apply (vs.get c)

/-- One continuous Funcformer block: the same weights as `Block` over `Vec`, with
positions on `[-1, 1]` instead of `Fin m`. -/
def block (blk : Block (Vec d) (Vec k) (Vec h) Float) (scale : Float) (u : CSeq n d) : CSeq n d :=
  let qs := mapLinear blk.wq u
  let ks := mapLinear blk.wk u
  let vs := mapLinear blk.wv u
  let att := attention scale qs ks vs
  let ys : CSeq n d := Vec.ofFn fun c => u.get c + att.get c
  pointwiseVec (fun y => y + mlp relu blk.l₁ blk.l₂ y) ys

end CSeq

end ProofFormer
