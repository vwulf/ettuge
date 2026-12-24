import ProofFormer.Basic

/-!
# The post's instances: vectors, trees and finite distributions

* `Vec n` is `Fin n → α` (stored as an array), the Reader applicative on `Fin n`. The
  continuous `CVector` of the post (`ProofFormer.Cheb`) is the same functor read
  over a real interval instead of `Fin n`.
* `Tree` pairs two trees by their common refinement and sums its leaves.
* `Dist p` is a finite weighted list: `pair` multiplies weights (independent
  product) and the counit is expectation.

Core Lean only.
-/

namespace ProofFormer

/-! ## Vectors: the Reader applicative on `Fin n` -/

/-- A length-`n` vector: an array of length `n`, read as a function out of
`Fin n` through `get`. Storing the entries (rather than a bare `Fin n → α`)
means each one is computed once; a vector built from other vectors would
otherwise recompute them at every read, exponentially in the depth of a block.
Being a structure, its instances never clash with Mathlib's on functions. -/
structure Vec (n : Nat) (α : Type) where
  data : Array α
  size_eq : data.size = n

namespace Vec
variable {n m : Nat} {α β : Type}

/-- The `i`th entry. -/
def get (v : Vec n α) (i : Fin n) : α := v.data[i.val]'(by rw [v.size_eq]; exact i.isLt)

/-- Tabulate a function: every entry is computed once, here. -/
def ofFn (f : Fin n → α) : Vec n α := ⟨Array.ofFn f, Array.size_ofFn⟩

@[simp] theorem get_ofFn (f : Fin n → α) (i : Fin n) : (ofFn f).get i = f i := by
  simp [ofFn, get]

@[ext] theorem ext {v w : Vec n α} (h : ∀ i, v.get i = w.get i) : v = w := by
  obtain ⟨a, ha⟩ := v
  obtain ⟨b, hb⟩ := w
  have : a = b := Array.ext (ha.trans hb.symm) fun i hi _ => h ⟨i, ha ▸ hi⟩
  subst this; rfl

@[simp] theorem ofFn_get (v : Vec n α) : ofFn v.get = v := by ext; simp

instance : Applicative (Vec n) where
  map f v := ofFn fun i => f (v.get i)
  pure a := ofFn fun _ => a
  seq f x := ofFn fun i => f.get i ((x ()).get i)

/-- Summation of `f 0 + f 1 + … + f (n-1)`, from index 0 upwards. -/
def sumFn [Add α] [Zero α] (f : Fin n → α) : α :=
  Fin.foldl n (fun acc i => acc + f i) 0

def sum [Add α] [Zero α] (v : Vec n α) : α := sumFn v.get

instance [Add α] [Zero α] : Counit (Vec n) α := ⟨sum⟩

instance [Add α] : Add (Vec n α) := ⟨fun v w => ofFn fun i => v.get i + w.get i⟩
instance [Zero α] : Zero (Vec n α) := ⟨ofFn fun _ => 0⟩

/-! Reading entries back out (core Lean, so the tensor backends can use them). -/

@[simp] theorem get_map (f : α → β) (v : Vec n α) (i : Fin n) : (f <$> v).get i = f (v.get i) :=
  get_ofFn _ _

@[simp] theorem get_pure (a : α) (i : Fin n) : (pure a : Vec n α).get i = a :=
  get_ofFn _ _

@[simp] theorem get_seq (f : Vec n (α → β)) (x : Vec n α) (i : Fin n) :
    (f <*> x).get i = f.get i (x.get i) :=
  get_ofFn _ _

@[simp] theorem get_pair (a : Vec n α) (b : Vec n β) (i : Fin n) :
    (pair a b).get i = (a.get i, b.get i) := by
  simp [pair]

@[simp] theorem get_add [Add α] (v w : Vec n α) (i : Fin n) : (v + w).get i = v.get i + w.get i :=
  get_ofFn _ _

@[simp] theorem get_zero [Zero α] (i : Fin n) : (0 : Vec n α).get i = 0 :=
  get_ofFn _ _

/-- From a list, padding with `d` if it is too short. -/
def ofList (d : α) (xs : List α) : Vec n α := ofFn fun i => xs.getD i.val d

def toList (v : Vec n α) : List α := List.ofFn v.get

instance [Repr α] : Repr (Vec n α) := ⟨fun v p => reprPrec v.toList p⟩

instance instLawfulApplicative : LawfulApplicative (Vec n) where
  map_const := rfl
  id_map v := by ext; simp
  comp_map f g v := by ext; simp
  seqLeft_eq _ _ := rfl
  seqRight_eq _ _ := rfl
  pure_seq g x := by ext; simp
  map_pure g x := by ext; simp
  seq_pure g x := by ext; simp
  seq_assoc x g h := by ext; simp

end Vec

/-! ## Trees: pairing by common refinement -/

/-- A binary tree with values at the leaves. -/
inductive Tree (α : Type) where
  | leaf : α → Tree α
  | node : Tree α → Tree α → Tree α
  deriving Repr, BEq

namespace Tree
variable {α β γ : Type}

def map (f : α → β) : Tree α → Tree β
  | leaf a => leaf (f a)
  | node l r => node (map f l) (map f r)

/-- The post's `pair` on trees: walk both trees together, and where one of them
stops at a leaf, copy that leaf's value across the other's subtree. The result
has the shape of the common refinement of the two. -/
def zip : Tree α → Tree β → Tree (α × β)
  | leaf a, t => t.map (a, ·)
  | node l r, leaf b => (node l r).map (·, b)
  | node l r, node l' r' => node (zip l l') (zip r r')

instance : Applicative Tree where
  map := map
  pure := leaf
  seq tf tx := (zip tf (tx ())).map fun p => p.1 p.2

/-- Sum of the leaves, combined bottom-up. -/
def sum [Add α] : Tree α → α
  | leaf a => a
  | node l r => sum l + sum r

instance [Add α] : Counit Tree α := ⟨sum⟩

/-- Pointwise sum on the common refinement. -/
instance [Add α] : Add (Tree α) := ⟨fun a b => (zip a b).map fun p => p.1 + p.2⟩

def leaves : Tree α → List α
  | leaf a => [a]
  | node l r => leaves l ++ leaves r

end Tree

/-! ## Finite distributions: expectation as the counit -/

/-- A finite distribution over `α` with weights in `p`: a list of outcomes and
their weights. Nothing forces the weights to sum to one; `Dist ℂ` with the Born
rule as counit would give the post's quantum instance. -/
structure Dist (p α : Type) where
  items : List (α × p)
  deriving Repr

namespace Dist
variable {p α β : Type}

/-- `pure` is a point mass and `<*>` the independent product: weights multiply. -/
instance [One p] [Mul p] : Applicative (Dist p) where
  map f d := ⟨d.items.map fun x => (f x.1, x.2)⟩
  pure a := ⟨[(a, 1)]⟩
  seq df dx := ⟨df.items.flatMap fun f => (dx ()).items.map fun x => (f.1 x.1, f.2 * x.2)⟩

/-- Expectation of a scalar-valued distribution. -/
def expect [Add p] [Mul p] [Zero p] (d : Dist p p) : p :=
  d.items.foldl (fun acc x => acc + x.2 * x.1) 0

instance [Add p] [Mul p] [Zero p] : Counit (Dist p) p := ⟨expect⟩

/-- Expectation of a vector-valued distribution, coordinate by coordinate: what
attention needs to average the value vectors. -/
instance {n : Nat} [Add p] [Mul p] [Zero p] : Counit (Dist p) (Vec n p) :=
  ⟨fun d => Vec.ofFn fun i => expect ⟨d.items.map fun x => (x.1.get i, x.2)⟩⟩

end Dist

end ProofFormer
