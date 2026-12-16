/-!
# ProofFormer: transformers from applicative functors

ProofFormer is this repository's name for the Lean port of Laakkonen's
Funcformer.

A Lean port of Tuomas Laakkonen's *Generalized Transformers from Applicative
Functors* (GLAIVe / Cybercat Institute, 2025). The post's observation is that
attention and the MLP only use two pieces of structure on `Vector n`:

* `pair : f α → f β → f (α × β)`, the monoidal laxator of an applicative, and
* `counit : f α → α`, which generalises summation.

Every definition below is written against those two, so `Vector n` can be
replaced by trees, finite distributions, or functions `ℝ → α` (see
`ProofFormer.Instances` and `ProofFormer.Cheb`).

Scalars only need `+`, `*` and `0`, so the same code runs on `Float` and is
stated and proved about over `ℝ` in `ProofFormer.Proofs.*`.

Core Lean only: this file imports nothing from Mathlib.
-/

namespace ProofFormer


/-- The counit of the post: a way to collapse an `f`-shaped container of `α`s into
one `α`. For vectors it is summation, for distributions expectation, for
functions on an interval integration. -/
class Counit (f : Type → Type) (α : Type) where
  counit : f α → α

export Counit (counit)

section
variable {f : Type → Type} [Applicative f] {α β : Type}

/-- The monoidal laxator `f α × f β → f (α × β)`. For an applicative it is
`Prod.mk <$> a <*> b`; it is the operation the post draws as joining two tubes. -/
def pair (a : f α) (b : f β) : f (α × β) :=
  Prod.mk <$> a <*> b

end

section Linear
variable {f g h : Type → Type} {α : Type}

/-- Generic dot product: multiply pointwise along `pair`, then collapse with the
counit. For `Vec n` this is `∑ i, a i * b i`. -/
def dot [Applicative f] [Counit f α] [Mul α] (a b : f α) : α :=
  counit ((fun p : α × α => p.1 * p.2) <$> pair a b)

/-- Matrix–vector product, a matrix being an `f`-container of `g`-rows. The post
writes it as `uncurry dot <$> pair m (pure v)`; `fmap` is the same thing and needs
only a functor. -/
def mulMV [Functor f] [Applicative g] [Counit g α] [Mul α] (m : f (g α)) (v : g α) : f α :=
  (fun row => dot row v) <$> m

/-- `a * bᵀ`: every row of `a` dotted with every row of `b`. In attention this is
the matrix of query–key scores. -/
def mulMMT [Functor f] [Functor h] [Applicative g] [Counit g α] [Mul α]
    (a : f (g α)) (b : h (g α)) : f (h α) :=
  (fun q => (fun k => dot q k) <$> b) <$> a

/-- Scale every entry of a `g`-container. -/
def smul [Functor g] [Mul α] (c : α) (v : g α) : g α :=
  (c * ·) <$> v

/-- `a * b` where `a : f (h α)` holds weights and `b : h (g α)` holds rows: each
output row is the weighted sum of the rows of `b`. Collapsing `h`-many `g`-rows
needs a counit on `g α`, which for `Vec` is pointwise vector addition. -/
def mulMM [Functor f] [Applicative h] [Functor g] [Mul α] [Counit h (g α)]
    (a : f (h α)) (b : h (g α)) : f (g α) :=
  (fun w => counit ((fun p : α × g α => smul p.1 p.2) <$> pair w b)) <$> a

/-- Pointwise sum of two containers of the same shape. -/
def addC [Applicative f] [Add α] (a b : f α) : f α :=
  (fun p : α × α => p.1 + p.2) <$> pair a b

/-- An affine layer: weight rows (one per output) and one bias per output. -/
structure Linear (o i : Type → Type) (α : Type) where
  weight : o (i α)
  bias : o α

/-- Run an affine layer: `W x + b`, written as `pair`ing each weight row with its
bias. -/
def Linear.run [Applicative o] [Applicative i] [Counit i α] [Add α] [Mul α]
    (l : Linear o i α) (x : i α) : o α :=
  (fun p : i α × α => dot p.1 x + p.2) <$> pair l.weight l.bias

end Linear

section Activations
variable {f : Type → Type} {α : Type}

/-- ReLU on one scalar. -/
def relu [Max α] [Zero α] (x : α) : α := max x 0

/-- The exponential, so softmax can run on `Float` and be reasoned about on `ℝ`. -/
class Exp (α : Type) where
  exp : α → α

instance : Exp Float := ⟨Float.exp⟩

/-- Softmax over an `f`-container: exponentiate, then divide by the counit of the
exponentials. `scale` divides the scores first, the `√d_k` of scaled dot-product
attention; pass `1` for the plain softmax. -/
def softmax [Functor f] [Counit f α] [Exp α] [Div α] (scale : α) (v : f α) : f α :=
  let e := (fun x => Exp.exp (x / scale)) <$> v
  let z := counit e
  (· / z) <$> e

end Activations

section Transformer
variable {f g k d h : Type → Type} {α : Type}

/-- Single-head attention, the post's

```haskell
attention softmax queries keys values = attMatrix `mulMM` values
  where attMatrix = fmap softmax (queries `mulMMT` keys)
```

Queries live in an `f`-container, keys and values in a `g`-container; `k` is the
key space and `d` the value space. Nothing requires `f = g` (cross-attention) or
that any of them is a vector. -/
def attention [Functor f] [Applicative g] [Applicative k] [Functor d] [Mul α]
    [Counit k α] [Counit g (d α)]
    (soft : g α → g α) (queries : f (k α)) (keys : g (k α)) (values : g (d α)) : f (d α) :=
  mulMM ((fun row => soft row) <$> mulMMT queries keys) values

/-- The two-layer MLP of the post: `linear₂ ∘ fmap act ∘ linear₁`. -/
def mlp [Applicative h] [Applicative d] [Counit d α] [Counit h α] [Add α] [Mul α]
    (act : α → α) (l₁ : Linear h d α) (l₂ : Linear d h α) (x : d α) : d α :=
  l₂.run (act <$> l₁.run x)

/-- The weights of one single-head transformer block, with model space `d`,
key space `k` and hidden MLP space `h`. Layer norm is left out, as in the post. -/
structure Block (d k h : Type → Type) (α : Type) where
  wq : k (d α)
  wk : k (d α)
  wv : d (d α)
  l₁ : Linear h d α
  l₂ : Linear d h α

/-- One block over a sequence container `f`: self-attention with a residual
connection, then the MLP with a residual connection, token by token. -/
def Block.run [Applicative f] [Applicative d] [Applicative k] [Applicative h]
    [Add α] [Mul α] [Counit d α] [Counit k α] [Counit h α] [Counit f (d α)] [Add (d α)]
    (blk : Block d k h α) (soft : f α → f α) (act : α → α) (xs : f (d α)) : f (d α) :=
  let qs := mulMV blk.wq <$> xs
  let ks := mulMV blk.wk <$> xs
  let vs := mulMV blk.wv <$> xs
  let att := attention soft qs ks vs
  let ys := (fun p : d α × d α => p.1 + p.2) <$> pair xs att
  (fun y => y + mlp act blk.l₁ blk.l₂ y) <$> ys

end Transformer

end ProofFormer
