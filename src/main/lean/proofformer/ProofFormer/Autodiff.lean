import ProofFormer.Tape
import ProofFormer.Tensor

/-!
# Reverse-mode autodiff on the flat backend (roadmap phase T3)

A small tape, in the style of torch's autograd: every operation records its
value, its inputs and its vector–Jacobian product (VJP), and `backward` walks the
tape from the end, adding each node's contribution into its inputs' gradients
(`ProofFormer.Tape`).

The operations are the seven of `Backend`, on row-major arrays, plus a
mean-squared-error loss. `BlockV.run` is the block on the tape; its forward
value is checked against `BlockT.run` on `Flat` bit for bit
(`ProofFormer.Train`), and its gradients against central finite differences.

Everything is written for any array type `A` with entries in any `α`
(`ProofFormer.Buffer`). Training runs it at `FloatArray`. The proof that
`lossAndGrad` returns the gradient of the loss is about the same definitions at
`Array ℝ` (`ProofFormer.Proofs.Autodiff`); the finite differences then test what
rounding does to it.

This is the oracle the libtorch backend (phase T5) is compared with: torch's
autograd must produce the same gradients, and a training run the same loss
curve, without either side trusting PyTorch.

Core Lean only.
-/

namespace ProofFormer

/-- A natural number as a scalar, so that a mean can be taken on `Float` and on `ℝ`. -/
instance : NatCast Float := ⟨Nat.toFloat⟩

end ProofFormer

namespace ProofFormer.AD

open ProofFormer ProofFormer.Buffer

/-! ## The tape -/

/-- A node of the tape that training runs on. -/
abbrev Node := NodeOf FloatArray

/-- A tensor variable of shape `s`: a position on the tape. -/
structure Var (s : List Nat) where
  id : Nat

/-- Programs that record on a tape of values `V`. -/
abbrev TapeOf (V : Type) := StateM (Array (NodeOf V))

abbrev Tape := TapeOf FloatArray

@[inline] def record {V : Type} {s : List Nat} (value : V) (parents : Array Nat)
    (vjp : V → Array V) : TapeOf V (Var s) := do
  let t ← get
  set (t.push { value, parents, vjp })
  return ⟨t.size⟩

@[inline] def val {V : Type} [Inhabited V] {s : List Nat} (v : Var s) : TapeOf V V := do
  return ((← get)[v.id]?.map (·.value)).getD default

/-- `out[i] = a[i] + b[i]`. -/
def addArr (a b : FloatArray) : FloatArray := zipWith (· + ·) a b

section
variable {A α : Type} [Inhabited A] [Buffer A α] [Add α] [Mul α] [Sub α] [Div α] [Zero α] [One α]
  [NatCast α] [Max α] [Exp α] [LT α] [DecidableLT α]

/-- A leaf: an input or a parameter. Its gradient is read back after `backward`. -/
@[inline] def leaf {s : List Nat} (x : Buf A s) : TapeOf A (Var s) := record x.data #[] fun _ => #[]

/-! ## The operations and their VJPs -/

/-- `c[r, j] = Σ l, a r l * b l j` for an `n × k` by `k × m` product, where `a`
and `b` read entries through index functions (so transposes cost nothing). -/
@[inline] def mm (n k m : Nat) (a : Nat → Nat → α) (b : Nat → Nat → α) : A :=
  tabulate n m fun r j => sumTo k fun l => a r l * b l j

/-- `y = x Wᵀ`. `dW = dyᵀ x`, `dx = dy W`. The sums run in the order `Buf.backend` uses. -/
@[specialize] def linear {o i n : Nat} (w : Var [o, i]) (x : Var [n, i]) : TapeOf A (Var [n, o]) := do
  let W ← val w
  let X ← val x
  record (tabulate n o fun r c => rowDot W X i c r) #[w.id, x.id] fun dy =>
    #[mm o n i (fun c r => at! dy (r * o + c)) (fun r l => at! X (r * i + l)),
      mm n o i (fun r c => at! dy (r * o + c)) (fun c l => at! W (c * i + l))]

/-- `s = q kᵀ`. `dq = ds k`, `dk = dsᵀ q`. -/
@[specialize] def scores {n m k : Nat} (q : Var [n, k]) (kk : Var [m, k]) : TapeOf A (Var [n, m]) := do
  let Q ← val q
  let K ← val kk
  record (tabulate n m fun r c => rowDot Q K k r c) #[q.id, kk.id] fun ds =>
    #[mm n m k (fun r c => at! ds (r * m + c)) (fun c l => at! K (c * k + l)),
      mm m n k (fun c r => at! ds (r * m + c)) (fun r l => at! Q (r * k + l))]

/-- `y = a v`. `da = dy vᵀ`, `dv = aᵀ dy`. -/
@[specialize] def mix {n m d : Nat} (a : Var [n, m]) (v : Var [m, d]) : TapeOf A (Var [n, d]) := do
  let W ← val a
  let V ← val v
  record (mm n m d (fun r l => at! W (r * m + l)) (fun l c => at! V (l * d + c))) #[a.id, v.id] fun dy =>
    #[mm n d m (fun r c => at! dy (r * d + c)) (fun c l => at! V (l * d + c)),
      mm m n d (fun l r => at! W (r * m + l)) (fun r c => at! dy (r * d + c))]

/-- `y = softmax(x / scale)` per row. `dx = y ⊙ (dy - Σ_row dy ⊙ y) / scale`. -/
@[specialize] def softmaxRows {n m : Nat} (scale : α) (x : Var [n, m]) : TapeOf A (Var [n, m]) := do
  let X ← val x
  let y := Buf.softmaxRows n m scale X
  record y #[x.id] fun dy =>
    let dots : A := tabulate n 1 fun r _ => sumTo m fun l => at! dy (r * m + l) * at! y (r * m + l)
    #[tabulate n m fun r c => at! y (r * m + c) * (at! dy (r * m + c) - at! dots (r * 1 + 0)) / scale]

@[specialize] def add {s : List Nat} (a b : Var s) : TapeOf A (Var s) := do
  let X ← val a
  let Y ← val b
  record (zipWith (· + ·) X Y) #[a.id, b.id] fun dy => #[dy, dy]

/-- `y[r, c] = x[r, c] + b[c]`. The bias gradient sums over rows. -/
@[specialize] def addBias {n o : Nat} (x : Var [n, o]) (b : Var [o]) : TapeOf A (Var [n, o]) := do
  let X ← val x
  let B ← val b
  record (tabulate n o fun r c => at! X (r * o + c) + at! B c) #[x.id, b.id] fun dy =>
    #[dy, ofFn o fun c => sumTo n fun r => at! dy (r * o + c)]

@[specialize] def relu {s : List Nat} (x : Var s) : TapeOf A (Var s) := do
  let X ← val x
  record (map ProofFormer.relu X) #[x.id] fun dy => #[zipWith (fun g v => if 0 < v then g else 0) dy X]

/-- `Σ (y - t)² / numel`. -/
@[inline] def meanSquare (y target : A) : α :=
  (sumTo (size y) fun i => let e := at! y i - at! target i; e * e) / (size y : Nat)

/-- Mean squared error against a fixed target. `dy = 2 (y - t) / numel`. -/
@[specialize] def mse {s : List Nat} (y : Var s) (target : A) : TapeOf A (Var []) := do
  let Y ← val y
  record (ofFn 1 fun _ => meanSquare Y target) #[y.id] fun g =>
    #[map (· * ((2 : Nat) * at! g 0 / (size Y : Nat))) (zipWith (· - ·) Y target)]

/-! ## Backward -/

/-- Gradients of the last node (a scalar loss) with respect to every node: the
loop of `ProofFormer.Tape`, from the gradient `1` of the loss. -/
@[specialize] def backward (tape : Array (NodeOf A)) : Array A :=
  backwardOf (fun v => ofFn (size v) fun _ => 0) (zipWith (· + ·)) (ofFn 1 fun _ => 1) tape

/-! ## The block on the tape -/

open Backend in
/-- The block's parameters as tape variables. -/
structure BlockV (d k h : Nat) where
  wq : Var [k, d]
  wk : Var [k, d]
  wv : Var [d, d]
  w₁ : Var [h, d]
  b₁ : Var [h]
  w₂ : Var [d, h]
  b₂ : Var [d]

open Backend in
@[specialize] def BlockV.ofBlockT {d k h : Nat} (blk : BlockT (Buf A) d k h) : TapeOf A (BlockV d k h) :=
  return { wq := ← leaf blk.wq, wk := ← leaf blk.wk, wv := ← leaf blk.wv,
           w₁ := ← leaf blk.w₁, b₁ := ← leaf blk.b₁, w₂ := ← leaf blk.w₂, b₂ := ← leaf blk.b₂ }

/-- The same steps as `BlockT.run`, recorded on the tape. -/
@[specialize] def BlockV.run {d k h n : Nat} (p : BlockV d k h) (scale : α) (xs : Var [n, d]) :
    TapeOf A (Var [n, d]) := do
  let qs ← linear p.wq xs
  let ks ← linear p.wk xs
  let vs ← linear p.wv xs
  let att ← mix (← softmaxRows scale (← scores qs ks)) vs
  let ys ← add xs att
  let hid ← relu (← addBias (← linear p.w₁ ys) p.b₁)
  add ys (← addBias (← linear p.w₂ hid) p.b₂)

open Backend in
/-- The program that `lossAndGrad` records: the parameters and the input as
leaves, the block, and the loss. -/
@[specialize] def lossTape {d k h n : Nat} (blk : BlockT (Buf A) d k h) (scale : α) (xs : Buf A [n, d])
    (target : A) : TapeOf A (BlockV d k h × Var [n, d] × Var []) := do
  let p ← BlockV.ofBlockT blk
  let x ← leaf xs
  let y ← p.run scale x
  let l ← mse y target
  return (p, y, l)

open Backend in
/-- Forward value, loss and the gradient for every parameter, for one input and
target. The gradients come back shaped like the block. -/
@[specialize] def lossAndGrad {d k h n : Nat} (blk : BlockT (Buf A) d k h) (scale : α) (xs : Buf A [n, d])
    (target : A) : Buf A [n, d] × α × BlockT (Buf A) d k h :=
  let ((p, y, l), tape) := (lossTape blk scale xs target).run #[]
  let g := backward tape
  let gr {s : List Nat} (v : Var s) : Buf A s := ⟨g[v.id]!⟩
  (⟨tape[y.id]!.value⟩, at! tape[l.id]!.value 0,
   { wq := gr p.wq, wk := gr p.wk, wv := gr p.wv, w₁ := gr p.w₁, b₁ := gr p.b₁,
     w₂ := gr p.w₂, b₂ := gr p.b₂ })

/-! ## The tape computes the block -/

/-- A leaf of the tape. -/
def leafNode (x : A) : NodeOf A := ⟨x, #[], fun _ => #[]⟩
omit [Inhabited A] in
theorem run_leaf {β : Type} {s : List Nat} (x : Buf A s) (f : Var s → TapeOf A β) (t : Array (NodeOf A)) :
    (leaf x >>= f).run t = (f ⟨t.size⟩).run (t.push (leafNode x.data)) := rfl

open Backend in
omit [One α] in
/-- The program puts the seven weights and the input on the tape, as nodes 0 to 7, and
then runs the block and the loss. -/
theorem lossTape_run {d k h n : Nat} (blk : BlockT (Buf A) d k h) (scale : α) (xs : Buf A [n, d]) (target : A) :
    let p : BlockV d k h := ⟨⟨0⟩, ⟨1⟩, ⟨2⟩, ⟨3⟩, ⟨4⟩, ⟨5⟩, ⟨6⟩⟩
    (lossTape blk scale xs target).run #[] =
      (do let y ← p.run scale (⟨7⟩ : Var [n, d])
          let l ← mse y target
          return (p, y, l) : TapeOf A (BlockV d k h × Var [n, d] × Var [])).run
        ((((((((#[].push (leafNode blk.wq.data)).push (leafNode blk.wk.data)).push (leafNode blk.wv.data)).push
          (leafNode blk.w₁.data)).push (leafNode blk.b₁.data)).push (leafNode blk.w₂.data)).push
          (leafNode blk.b₂.data)).push (leafNode xs.data)) := by
  intro p
  unfold lossTape BlockV.ofBlockT
  simp only [bind_assoc, pure_bind, run_leaf, Array.size_push, List.size_toArray, List.length_nil,
    Nat.zero_add, Nat.reduceAdd]
  rfl
open Backend in
/-- **The tape's forward pass is the block**, for any kind of number: on `Float`, bit
for bit. The operations record the same expressions that `Buf.backend` computes, so
nothing about arithmetic is used. -/
theorem lossAndGrad_forward {d k h n : Nat} (blk : BlockT (Buf A) d k h) (scale : α)
    (xs : Buf A [n, d]) (target : A) : (lossAndGrad blk scale xs target).1 = blk.run scale xs := by
  simp [lossAndGrad, lossTape, BlockV.ofBlockT, BlockV.run, leaf, record, val, linear, scores, mix,
    softmaxRows, add, addBias, relu, mse, StateT.run, bind, StateT.bind, pure, StateT.pure, get,
    getThe, MonadStateOf.get, StateT.get, set, StateT.set]
  rfl

open Backend in
/-- The loss on the tape is the mean squared error of the block's output. -/
theorem lossAndGrad_loss [LawfulBuffer A] {d k h n : Nat} (blk : BlockT (Buf A) d k h) (scale : α)
    (xs : Buf A [n, d]) (target : A) :
    (lossAndGrad blk scale xs target).2.1 = meanSquare (blk.run scale xs).data target := by
  simp [lossAndGrad, lossTape, BlockV.ofBlockT, BlockV.run, leaf, record, val, linear, scores, mix,
    softmaxRows, add, addBias, relu, mse, StateT.run, bind, StateT.bind, pure, StateT.pure, get,
    getThe, MonadStateOf.get, StateT.get, set, StateT.set]
  exact at_ofFn 1 _ (by omega)

end

end ProofFormer.AD
