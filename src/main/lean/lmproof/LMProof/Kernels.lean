/-!
# The decoder's arithmetic

The forward computations of every operation in the A1 decoder, on plain
row-major `FloatArray`s, with no tape and no gradients. Two callers use them:

* `LMProof.Model` records each one on ProofFormer's tape, together with its
  vector–Jacobian product, to train and to compute logits for whole sequences;
* `LMProof.Decode` runs them one row at a time against the KV cache.

Because both call the same functions, a cached decode does the same floating
point operations in the same order as the full forward pass, and their logits
agree bit for bit (`lmproof-decode`, `lmproof-smol`).

Part of namespace `LMProof.Model`. Core Lean only.
-/

namespace LMProof.Model

def zeros (n : Nat) : FloatArray := ⟨Array.replicate n 0⟩

/-! ## Linear maps and embeddings -/

/-- `y[r, c] = Σ l, x[r, l] · w[c, l]`: `x` is `n × i`, `w` is `o × i` (torch's
`F.linear`, no bias). -/
def matNT (n o i : Nat) (x w : FloatArray) : FloatArray := Id.run do
  let mut out := FloatArray.emptyWithCapacity (n * o)
  for r in [0:n] do
    for c in [0:o] do
      let mut acc := 0.0
      for l in [0:i] do
        acc := acc + x[r * i + l]! * w[c * i + l]!
      out := out.push acc
  return out

/-- Rows of an embedding table `E` (`vocab × d`): row `r` of the result is
`E[ids[r]]`. -/
def embedRows (d : Nat) (ids : Array Nat) (E : FloatArray) : FloatArray := Id.run do
  let mut y := FloatArray.emptyWithCapacity (ids.size * d)
  for t in ids do
    for c in [0:d] do
      y := y.push E[t * d + c]!
  return y

/-! ## RMSNorm -/

/-- RMSNorm over `rows` rows of width `d`: `y = x · inv ⊙ w` with
`inv = 1/√(mean x² + ε)`. Also returns each row's `inv`, which the gradient
needs. -/
def rmsnormRows (eps : Float) (rows d : Nat) (X W : FloatArray) : FloatArray × FloatArray :=
  Id.run do
  let mut inv := FloatArray.emptyWithCapacity rows
  let mut y := FloatArray.emptyWithCapacity (rows * d)
  for r in [0:rows] do
    let mut ss := 0.0
    for c in [0:d] do
      ss := ss + X[r * d + c]! * X[r * d + c]!
    let k := 1 / Float.sqrt (ss / d.toFloat + eps)
    inv := inv.push k
    for c in [0:d] do
      y := y.push (X[r * d + c]! * k * W[c]!)
  return (y, inv)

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
def rotate (tbl : FloatArray × FloatArray) (sign : Float) (rows n heads hd : Nat)
    (x : FloatArray) : FloatArray := Id.run do
  let half := hd / 2
  let width := heads * hd
  let mut y := zeros (rows * width)
  for r in [0:rows] do
    let p := r % n
    for h in [0:heads] do
      for i in [0:half] do
        let c := tbl.1[p * half + i]!
        let s := sign * tbl.2[p * half + i]!
        let j₁ := r * width + h * hd + i
        let j₂ := j₁ + half
        y := y.set! j₁ (x[j₁]! * c - x[j₂]! * s)
        y := y.set! j₂ (x[j₂]! * c + x[j₁]! * s)
  return y

/-! ## Attention -/

/-- One query head against `len` key rows: the softmax of the scaled scores and
the weighted sum of the value rows. The query is `Q[qi … qi + hd)`; key row `j`
is `K[(row₀ + j) · kw + ko …]`, and likewise in `V`. Returns the `len`
probabilities and the `hd` outputs. -/
def attendHead (Q : FloatArray) (qi : Nat) (K V : FloatArray) (row₀ kw ko len hd : Nat)
    (scale : Float) : FloatArray × FloatArray := Id.run do
  let mut probs := zeros len
  let mut mx := -1.0e300
  for j in [0:len] do
    let kj := (row₀ + j) * kw + ko
    let mut s := 0.0
    for l in [0:hd] do
      s := s + Q[qi + l]! * K[kj + l]!
    probs := probs.set! j (s * scale)
    if s * scale > mx then mx := s * scale
  let mut z := 0.0
  for j in [0:len] do
    let e := Float.exp (probs[j]! - mx)
    probs := probs.set! j e
    z := z + e
  let mut out := zeros hd
  for j in [0:len] do
    let p := probs[j]! / z
    probs := probs.set! j p
    let vj := (row₀ + j) * kw + ko
    for l in [0:hd] do
      out := out.set! l (out[l]! + p * V[vj + l]!)
  return (probs, out)

/-- Causal grouped-query attention over `batch` sequences of length `n`.
`Q` is `rows × (nh · hd)`, `K` and `V` are `rows × (nkv · hd)`; query head `h`
reads key/value head `h / (nh / nkv)`, scores are scaled by `1/√hd`, and position
`i` attends to positions `≤ i` of its own sequence. Returns the output and the
probabilities, `P[((b · nh + h) · n + i) · n + j]` (zero for `j > i`). -/
def attentionRows (batch n nh nkv hd : Nat) (Q K V : FloatArray) : FloatArray × FloatArray :=
  Id.run do
  let group := nh / nkv
  let qw := nh * hd
  let kw := nkv * hd
  let scale := 1 / Float.sqrt hd.toFloat
  let mut probs := zeros (batch * nh * n * n)
  let mut out := zeros (batch * n * qw)
  for b in [0:batch] do
    for h in [0:nh] do
      for i in [0:n] do
        let qi := (b * n + i) * qw + h * hd
        let base := ((b * nh + h) * n + i) * n
        let (p, o) := attendHead Q qi K V (b * n) kw (h / group * hd) (i + 1) hd scale
        for j in [0:i + 1] do
          probs := probs.set! (base + j) p[j]!
        for l in [0:hd] do
          out := out.set! (qi + l) o[l]!
  return (out, probs)

/-! ## SwiGLU and the loss -/

def sigmoid (x : Float) : Float := 1 / (1 + Float.exp (-x))

def silu (x : Float) : Float := x * sigmoid x

/-- `f` on every entry. -/
def mapArr (f : Float → Float) (a : FloatArray) : FloatArray := ⟨a.data.map f⟩

/-- `f` on matching entries of `a` and `b` (as long as `a`). -/
def zipArr (f : Float → Float → Float) (a b : FloatArray) : FloatArray :=
  ⟨(Array.range a.size).map fun k => f a[k]! b[k]!⟩

/-- `silu(g) ⊙ u`, entrywise. -/
def swigluArr (G U : FloatArray) : FloatArray := Id.run do
  let mut y := FloatArray.emptyWithCapacity G.size
  for i in [0:G.size] do
    y := y.push (G[i]! * sigmoid G[i]! * U[i]!)
  return y

/-- Mean cross-entropy of `rows × vocab` logits against target tokens, by a
stable log-sum-exp; also the softmax probabilities, which the gradient needs. -/
def crossEntropyRows (rows vocab : Nat) (targets : Array Nat) (L : FloatArray) :
    Float × FloatArray := Id.run do
  let mut total := 0.0
  let mut probs := FloatArray.emptyWithCapacity L.size
  for r in [0:rows] do
    let mut mx := -1.0e300
    for c in [0:vocab] do
      if L[r * vocab + c]! > mx then mx := L[r * vocab + c]!
    let mut z := 0.0
    for c in [0:vocab] do
      z := z + Float.exp (L[r * vocab + c]! - mx)
    for c in [0:vocab] do
      probs := probs.push (Float.exp (L[r * vocab + c]! - mx) / z)
    total := total + (mx + Float.log z - L[r * vocab + targets[r]!]!)
  return (total / rows.toFloat, probs)

end LMProof.Model
