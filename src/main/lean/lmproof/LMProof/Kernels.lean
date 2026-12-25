import ProofFormer.Autodiff

/-!
# The decoder's arithmetic

The forward computations of every operation in the A1 decoder, on plain
row-major arrays, with no tape and no gradients. Two callers use them:

* `LMProof.Model` records each one on ProofFormer's tape, together with its
  vector–Jacobian product, to train and to compute logits for whole sequences;
* `LMProof.Decode` runs them one row at a time against the KV cache.

Because both call the same functions, a cached decode does the same floating
point operations in the same order as the full forward pass, and their logits
agree bit for bit (proved in `LMProof.CacheExact`).

They are written for any array type `A` with entries in any `α`
(`ProofFormer.Buffer`), like the tape that they are recorded on. Everything runs
at `FloatArray`; at `Array ℝ` the package `lmproof-proofs` proves that the
gradients are right.

Part of namespace `LMProof.Model`. Core Lean only.
-/

namespace LMProof.Model

open ProofFormer ProofFormer.Buffer

/-- What the decoder needs of a number, beyond arithmetic, order and `exp`. -/
class Roots (α : Type) where
  sqrt : α → α
  log : α → α
  /-- Below every score and logit: where the search for a largest one starts. The
  softmax does not depend on it. -/
  lowest : α

instance : Roots Float := ⟨Float.sqrt, Float.log, -1.0e300⟩

def zeros (n : Nat) : FloatArray := Buffer.zeros n

section
variable {A α : Type} [Buffer A α] [Add α] [Sub α] [Mul α] [Div α] [Neg α] [Zero α] [One α] [NatCast α]
  [LT α] [DecidableLT α] [Exp α] [Roots α]

/-- The largest of `f 0 … f (n - 1)`. -/
@[inline] def maxTo (n : Nat) (f : Nat → α) : α := Id.run do
  let mut mx : α := Roots.lowest
  for i in [0:n] do
    let x := f i
    if mx < x then mx := x
  return mx

/-! ## Linear maps and embeddings -/

/-- `y[r, c] = Σ l, x[r, l] · w[c, l]`: `x` is `n × i`, `w` is `o × i` (torch's
`F.linear`, no bias). -/
@[specialize] def matNT (n o i : Nat) (x w : A) : A :=
  tabulate n o fun r c => sumTo i fun l => at! x (r * i + l) * at! w (c * i + l)

/-- Rows of an embedding table `E` (`vocab × d`): row `r` of the result is
`E[ids[r]]`. -/
@[specialize] def embedRows (d : Nat) (ids : Array Nat) (E : A) : A :=
  tabulate ids.size d fun r c => at! E (ids[r]! * d + c)

/-! ## RMSNorm -/

/-- RMSNorm over `rows` rows of width `d`: `y = x · inv ⊙ w` with
`inv = 1/√(mean x² + ε)`. Also returns each row's `inv`, which the gradient
needs. -/
@[specialize] def rmsnormRows (eps : α) (rows d : Nat) (X W : A) : A × A :=
  let inv : A := ofFn rows fun r =>
    1 / Roots.sqrt ((sumTo d fun c => at! X (r * d + c) * at! X (r * d + c)) / (d : α) + eps)
  (tabulate rows d fun r c => at! X (r * d + c) * at! inv r * at! W c, inv)

/-! ## RoPE -/

/-- The angle for dimension pair `i` at position `p`: `p · θ^(-2i/hd)`. -/
def ropeAngle (theta : Float) (hd p i : Nat) : Float :=
  p.toFloat * (1 / Float.pow theta ((2 * i).toFloat / hd.toFloat))

/-- `cos` and `sin` of every angle for positions `p₀ … p₀ + n - 1`, row-major by
position. -/
def ropeTablesFrom (theta : Float) (p₀ n hd : Nat) : FloatArray × FloatArray := Id.run do
  let half := hd / 2
  let mut cs := FloatArray.emptyWithCapacity (n * half)
  let mut sn := FloatArray.emptyWithCapacity (n * half)
  for p in [p₀:p₀ + n] do
    for i in [0:half] do
      let a := ropeAngle theta hd p i
      cs := cs.push (Float.cos a)
      sn := sn.push (Float.sin a)
  return (cs, sn)

/-- The tables for positions `0 … n - 1`. -/
def ropeTables (theta : Float) (n hd : Nat) : FloatArray × FloatArray := ropeTablesFrom theta 0 n hd

/-- Rotate `(x[i], x[i + hd/2])` of every head by its angle; row `r` uses
position `r % n` of the tables (the "rotate half" layout of Hugging Face's
Llama). `sign = -1` rotates back, which is the gradient: a rotation's
transpose is its inverse. -/
@[specialize] def rotate (tbl : A × A) (sign : α) (rows n heads hd : Nat) (x : A) : A :=
  let half := hd / 2
  tabulate rows (heads * hd) fun r k =>
    let i := k % hd
    let j := r * (heads * hd) + k
    if i < half then
      let t := r % n * half + i
      at! x j * at! tbl.1 t - at! x (j + half) * (sign * at! tbl.2 t)
    else if i < half + half then
      let t := r % n * half + (i - half)
      at! x j * at! tbl.1 t + at! x (j - half) * (sign * at! tbl.2 t)
    else 0

/-! ## Attention -/

/-- What one query head attends to: the softmax of its scaled scores against `len`
key rows, then zeros up to `n` entries. The query is `Q[qi … qi + hd)`; key row
`j` is `K[(row₀ + j) · kw + ko …]`. -/
@[specialize] def attnWeights (Q : A) (qi : Nat) (K : A) (row₀ kw ko len n hd : Nat) (scale : α) : A :=
  let s : A := ofFn len fun j =>
    let kj := (row₀ + j) * kw + ko
    (sumTo hd fun l => at! Q (qi + l) * at! K (kj + l)) * scale
  let mx := maxTo len fun j => at! s j
  let e : A := ofFn len fun j => Exp.exp (at! s j - mx)
  let z := sumTo len fun j => at! e j
  ofFn n fun j => if j < len then at! e j / z else 0

/-- `Σ_j P[base + j] · V[row j]` over `len` value rows, laid out as the keys are. -/
@[specialize] def attnMix (P : A) (base : Nat) (V : A) (row₀ kw ko len hd : Nat) : A := Id.run do
  let mut out : A := Buffer.zeros hd
  for j in [0:len] do
    let p := at! P (base + j)
    let vj := (row₀ + j) * kw + ko
    for l in [0:hd] do
      out := addAt out l (p * at! V (vj + l))
  return out

/-- One query head against `len` key and value rows: the output. -/
@[specialize] def attendHead (Q : A) (qi : Nat) (K V : A) (row₀ kw ko len hd : Nat) (scale : α) : A :=
  attnMix (attnWeights Q qi K row₀ kw ko len len hd scale) 0 V row₀ kw ko len hd

/-- Causal grouped-query attention over `batch` sequences of length `n`.
`Q` is `rows × (nh · hd)`, `K` and `V` are `rows × (nkv · hd)`; query head `h`
reads key/value head `h / (nh / nkv)`, scores are scaled by `1/√hd`, and position
`i` attends to positions `≤ i` of its own sequence. Returns the output and the
probabilities, `P[((b · nh + h) · n + i) · n + j]` (zero for `j > i`). -/
@[specialize] def attentionRows (batch n nh nkv hd : Nat) (Q K V : A) : A × A :=
  let group := nh / nkv
  let kw := nkv * hd
  let scale : α := 1 / Roots.sqrt (hd : α)
  -- Row `(b · nh + h) · n + i`.
  let P : A := rows (batch * nh * n) n fun q =>
    let i := q % n
    let h := q / n % nh
    let b := q / n / nh
    attnWeights Q ((b * n + i) * (nh * hd) + h * hd) K (b * n) kw (h / group * hd) (i + 1) n hd scale
  -- Row `(b · n + i) · nh + h`.
  let out : A := rows (batch * n * nh) hd fun q =>
    let h := q % nh
    let i := q / nh % n
    let b := q / nh / n
    attnMix P (((b * nh + h) * n + i) * n) V (b * n) kw (h / group * hd) (i + 1) hd
  (out, P)

/-! ## SwiGLU and the loss -/

def sigmoid (x : α) : α := 1 / (1 + Exp.exp (-x))

def silu (x : Float) : Float := x * sigmoid x

/-- `f` on every entry. -/
def mapArr (f : Float → Float) (a : FloatArray) : FloatArray := ⟨a.data.map f⟩

/-- `f` on matching entries of `a` and `b` (as long as `a`). -/
def zipArr (f : Float → Float → Float) (a b : FloatArray) : FloatArray :=
  ⟨(Array.range a.size).map fun k => f a[k]! b[k]!⟩

/-- `silu(g) ⊙ u`, entrywise. -/
@[specialize] def swigluArr (G U : A) : A :=
  zipWith (fun g u => g * sigmoid g * u) G U

/-- Mean cross-entropy of `rows × vocab` logits against target tokens, by a
stable log-sum-exp; also the softmax probabilities, which the gradient needs. -/
@[specialize] def crossEntropyRows (rows vocab : Nat) (targets : Array Nat) (L : A) : α × A :=
  let mx : A := ofFn rows fun r => maxTo vocab fun c => at! L (r * vocab + c)
  let z : A := ofFn rows fun r =>
    let m := at! mx r
    sumTo vocab fun c => Exp.exp (at! L (r * vocab + c) - m)
  let total := sumTo rows fun r => at! mx r + Roots.log (at! z r) - at! L (r * vocab + targets[r]!)
  (total / (rows : α), tabulate rows vocab fun r c => Exp.exp (at! L (r * vocab + c) - at! mx r) / at! z r)

end

end LMProof.Model
