import ProofFormer.Tensor

/-!
# Reverse-mode autodiff on the flat backend (roadmap phase T3)

A small tape, in the style of torch's autograd: every operation records its
value, its inputs and its vector–Jacobian product (VJP), and `backward` walks the
tape from the end, adding each node's contribution into its inputs' gradients.

The operations are the seven of `Backend`, on row-major `FloatArray`s, plus a
mean-squared-error loss. `BlockT.runTape` is the block on the tape; its forward
value is checked against `BlockT.run` on `Flat` bit for bit
(`ProofFormer.Train`), and its gradients against central finite differences.

This is the oracle the libtorch backend (phase T5) is compared with: torch's
autograd must produce the same gradients, and a training run the same loss
curve, without either side trusting PyTorch.

Core Lean only.
-/

namespace ProofFormer.AD

open ProofFormer ProofFormer.Flat

/-! ## Dense linear algebra on flat arrays -/

/-- `c[r, j] = Σ l, a r l * b l j` for an `n × k` by `k × m` product, where `a`
and `b` read entries through index functions (so transposes cost nothing). -/
@[inline] def mm (n k m : Nat) (a : Nat → Nat → Float) (b : Nat → Nat → Float) : FloatArray :=
  tabulate n m fun r j => sumTo k fun l => a r l * b l j

/-- `out[i] = a[i] + b[i]`. -/
@[inline] def addArr (a b : FloatArray) : FloatArray := zipWith (· + ·) a b

/-! ## The tape -/

/-- One recorded operation: its value, the nodes it read, and how to turn the
gradient of its output into gradients for each input. -/
structure Node where
  value : FloatArray
  parents : Array Nat
  vjp : FloatArray → Array FloatArray

instance : Inhabited Node := ⟨{ value := .empty, parents := #[], vjp := fun _ => #[] }⟩

/-- A tensor variable of shape `s`: a position on the tape. -/
structure Var (s : List Nat) where
  id : Nat

abbrev Tape := StateM (Array Node)

def record {s : List Nat} (value : FloatArray) (parents : Array Nat)
    (vjp : FloatArray → Array FloatArray) : Tape (Var s) := do
  let t ← get
  set (t.push { value, parents, vjp })
  return ⟨t.size⟩

def val {s : List Nat} (v : Var s) : Tape FloatArray := do
  return ((← get)[v.id]?.map (·.value)).getD .empty

/-- A leaf: an input or a parameter. Its gradient is read back after `backward`. -/
def leaf {s : List Nat} (x : Flat s) : Tape (Var s) := record x.data #[] fun _ => #[]

/-! ## The operations and their VJPs -/

/-- `y = x Wᵀ`. `dx = dy W`, `dW = dyᵀ x`. -/
def linear {o i n : Nat} (w : Var [o, i]) (x : Var [n, i]) : Tape (Var [n, o]) := do
  let W ← val w
  let X ← val x
  let y := rowsDot n o i X W
  record y #[w.id, x.id] fun dy =>
    #[mm o n i (fun c r => at! dy (r * o + c)) (fun r l => at! X (r * i + l)),
      mm n o i (fun r c => at! dy (r * o + c)) (fun c l => at! W (c * i + l))]
where
  /-- `y[r, c] = Σ l, X[r, l] * W[c, l]`, in the order `Flat.linear` uses. -/
  rowsDot (n o i : Nat) (X W : FloatArray) : FloatArray :=
    tabulate n o fun r c => rowDot W X i c r

/-- `s = q kᵀ`. `dq = ds k`, `dk = dsᵀ q`. -/
def scores {n m k : Nat} (q : Var [n, k]) (kk : Var [m, k]) : Tape (Var [n, m]) := do
  let Q ← val q
  let K ← val kk
  let s := tabulate n m fun r c => rowDot Q K k r c
  record s #[q.id, kk.id] fun ds =>
    #[mm n m k (fun r c => at! ds (r * m + c)) (fun c l => at! K (c * k + l)),
      mm m n k (fun c r => at! ds (r * m + c)) (fun r l => at! Q (r * k + l))]

/-- `y = a v`. `da = dy vᵀ`, `dv = aᵀ dy`. -/
def mix {n m d : Nat} (a : Var [n, m]) (v : Var [m, d]) : Tape (Var [n, d]) := do
  let A ← val a
  let V ← val v
  let y := mm n m d (fun r l => at! A (r * m + l)) (fun l c => at! V (l * d + c))
  record y #[a.id, v.id] fun dy =>
    #[mm n d m (fun r c => at! dy (r * d + c)) (fun c l => at! V (l * d + c)),
      mm m n d (fun l r => at! A (r * m + l)) (fun r c => at! dy (r * d + c))]

/-- `y = softmax(x / scale)` per row. `dx = y ⊙ (dy - Σ_row dy ⊙ y) / scale`. -/
def softmaxRows {n m : Nat} (scale : Float) (x : Var [n, m]) : Tape (Var [n, m]) := do
  let X ← val x
  let y := (Backend.softmaxRows (T := Flat) (n := n) (m := m) scale ⟨X⟩).data
  record y #[x.id] fun dy =>
    let dots := tabulate n 1 fun r _ => sumTo m fun l => at! dy (r * m + l) * at! y (r * m + l)
    #[tabulate n m fun r c => at! y (r * m + c) * (at! dy (r * m + c) - at! dots r) / scale]

def add {s : List Nat} (a b : Var s) : Tape (Var s) := do
  let y := addArr (← val a) (← val b)
  record y #[a.id, b.id] fun dy => #[dy, dy]

/-- `y[r, c] = x[r, c] + b[c]`. The bias gradient sums over rows. -/
def addBias {n o : Nat} (x : Var [n, o]) (b : Var [o]) : Tape (Var [n, o]) := do
  let X ← val x
  let B ← val b
  let y := tabulate n o fun r c => at! X (r * o + c) + at! B c
  record y #[x.id, b.id] fun dy => #[dy, tabulate 1 o fun _ c => sumTo n fun r => at! dy (r * o + c)]

def relu {s : List Nat} (x : Var s) : Tape (Var s) := do
  let X ← val x
  record (map ProofFormer.relu X) #[x.id] fun dy => #[zipWith (fun g v => if v > 0 then g else 0) dy X]

/-- Mean squared error against a fixed target: `Σ (y - t)² / numel`. -/
def mse {s : List Nat} (y : Var s) (target : FloatArray) : Tape (Var []) := do
  let Y ← val y
  let k := Y.size.toFloat
  let l := sumTo Y.size fun i => let e := at! Y i - at! target i; e * e
  record (FloatArray.mk #[l / k]) #[y.id] fun g =>
    #[map (· * (2 * at! g 0 / k)) (zipWith (· - ·) Y target)]

/-! ## Backward -/

/-- Gradients of the last node (a scalar loss) with respect to every node. Nodes
are recorded after their parents, so one pass from the end suffices. -/
def backward (tape : Array Node) : Array FloatArray := Id.run do
  let mut grads : Array FloatArray := tape.map fun nd => FloatArray.mk (Array.replicate nd.value.size 0)
  if tape.size = 0 then return grads
  grads := grads.set! (tape.size - 1) (FloatArray.mk #[1])
  for j in [0:tape.size] do
    let i := tape.size - 1 - j
    let nd := tape[i]!
    let gs := nd.vjp grads[i]!
    for (p, g) in nd.parents.toList.zip gs.toList do
      grads := grads.set! p (addArr grads[p]! g)
  return grads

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
def BlockV.ofBlockT {d k h : Nat} (blk : BlockT Flat d k h) : Tape (BlockV d k h) :=
  return { wq := ← leaf blk.wq, wk := ← leaf blk.wk, wv := ← leaf blk.wv,
           w₁ := ← leaf blk.w₁, b₁ := ← leaf blk.b₁, w₂ := ← leaf blk.w₂, b₂ := ← leaf blk.b₂ }

/-- The same steps as `BlockT.run`, recorded on the tape. -/
def BlockV.run {d k h n : Nat} (p : BlockV d k h) (scale : Float) (xs : Var [n, d]) :
    Tape (Var [n, d]) := do
  let qs ← linear p.wq xs
  let ks ← linear p.wk xs
  let vs ← linear p.wv xs
  let att ← mix (← softmaxRows scale (← scores qs ks)) vs
  let ys ← add xs att
  let hid ← relu (← addBias (← linear p.w₁ ys) p.b₁)
  add ys (← addBias (← linear p.w₂ hid) p.b₂)

open Backend in
/-- Forward value, loss and the gradient for every parameter, for one input and
target. The gradients come back shaped like the block. -/
def lossAndGrad {d k h n : Nat} (blk : BlockT Flat d k h) (scale : Float) (xs : Flat [n, d])
    (target : FloatArray) : Flat [n, d] × Float × BlockT Flat d k h :=
  let prog : Tape (BlockV d k h × Var [n, d] × Var []) := do
    let p ← BlockV.ofBlockT blk
    let x ← leaf xs
    let y ← p.run scale x
    let l ← mse y target
    return (p, y, l)
  let ((p, y, l), tape) := prog.run #[]
  let g := backward tape
  let gr {s : List Nat} (v : Var s) : Flat s := ⟨g[v.id]!⟩
  (⟨tape[y.id]!.value⟩, at! tape[l.id]!.value 0,
   { wq := gr p.wq, wk := gr p.wk, wv := gr p.wv, w₁ := gr p.w₁, b₁ := gr p.b₁,
     w₂ := gr p.w₂, b₂ := gr p.b₂ })

end ProofFormer.AD
