import TileProof.Case
import TileProof.Examples
import TileProof.Decoder
import TileProof.Encoder
import TileProof.Ssm
import TileProof.Delta
import TileProof.Dit
import TileProof.Egnn
import TileProof.Evoformer
import TileProof.Triton

/-!
# The example farm

Every kernel of `TileProof.Examples`, with a reference written directly in Lean
(plain loops over the matrices, sharing nothing with the kernel) and a generator
of random cases. Sizes are drawn so that blocks are partial in both directions
and loops take several steps; seed 0 is the smallest case, a single entry.

`tileproof-check` runs every example over the seeds in the interpreter and
writes the first cases of each for Triton, and `GALLERY.md`: each kernel's
source, the Triton it prints to and its results.

Core Lean only.
-/

namespace TileProof.Farm

open ProofFormer.TensorSuite TileProof Examples Kernels Decoder Encoder

/-- One example: the kernel at the block sizes used, what it shows, and a case
per seed. -/
structure Example where
  name : String
  kernel : Kernel
  source : String
  shows : String
  gen : Nat → Except String Case

def rng (s : Nat) : Rng := ⟨s.toUInt64 * 2862933555777941757 + 3037000493⟩

/-- Draw a size in `[1, hi]`; seed 0 always gets `1`. -/
def size (s : Nat) (g : Rng) (hi : Nat) : Nat × Rng :=
  if s == 0 then (1, g) else natIn g 1 hi

/-- `Σ j < m.cols, f j`, from `j = 0` upwards. -/
def sumCols (m : Mat) (f : Nat → Float) : Float := Id.run do
  let mut acc : Float := 0
  for j in [0:m.cols] do acc := acc + f j
  return acc

/-- One launch binding the kernel's parameters to matrices of the same names. -/
def launch1 (k : Kernel) (scalars : List (String × Float) := []) : List Launch :=
  [{ kernel := k, mats := k.mats.map fun p => (p.name, p.name), scalars }]

def label (s : Nat) (dims : List (String × Nat)) : String :=
  s!"seed {s}: " ++ " ".intercalate (dims.map fun (n, v) => s!"{n}={v}")

/-! ## The examples -/

def exVadd : Example :=
  let k := vadd 32
  { name := "vadd", kernel := k, source := vadd.source
    shows := "a 1-D grid over a vector stored as `1 × N`; the last block is partial"
    gen := fun s => do
      let g := rng s
      let (n, g) := size s g 300
      let (x, g) := randMat g 1 n
      let (y, _) := randMat g 1 n
      let ref := Mat.ofFn 1 n fun i j => x.read i j + y.read i j
      Case.build "vadd" (label s [("N", n)]) [("x", x), ("y", y), ("out", Mat.zeros 1 n)]
        (launch1 k) [("out", ref.data)] }

def exAxpy : Example :=
  let k := axpy 32
  { name := "axpy", kernel := k, source := axpy.source
    shows := "a float argument broadcast over a tile"
    gen := fun s => do
      let g := rng s
      let (n, g) := size s g 300
      let (a, g) := g.next
      let (x, g) := randMat g 1 n
      let (y, _) := randMat g 1 n
      let ref := Mat.ofFn 1 n fun i j => a * x.read i j + y.read i j
      Case.build "axpy" (label s [("N", n)]) [("x", x), ("y", y), ("out", Mat.zeros 1 n)]
        (launch1 k [("a", a)]) [("out", ref.data)] }

def exRelu2d : Example :=
  let k := relu2d 16 16
  { name := "relu2d", kernel := k, source := relu2d.source
    shows := "a 2-D grid, `let … : index` for the block corner"
    gen := fun s => do
      let g := rng s
      let (n, g) := size s g 70
      let (m, g) := size s g 70
      let (x, _) := randMat g n m
      let ref := Mat.ofFn n m fun i j => let v := x.read i j; if v < 0 then 0 else v
      Case.build "relu2d" (label s [("N", n), ("M", m)]) [("x", x), ("out", Mat.zeros n m)]
        (launch1 k) [("out", ref.data)] }

def exClamp : Example :=
  let k := clamp 16 16
  { name := "clamp", kernel := k, source := clamp.source
    shows := "`min` and `max` against scalars"
    gen := fun s => do
      let g := rng s
      let (n, g) := size s g 70
      let (m, g) := size s g 70
      let (x, _) := randMat g n m
      let lo := -0.25
      let hi := 0.5
      let ref := Mat.ofFn n m fun i j =>
        let v := x.read i j
        if v < lo then lo else if hi < v then hi else v
      Case.build "clamp" (label s [("N", n), ("M", m)]) [("x", x), ("out", Mat.zeros n m)]
        (launch1 k [("lo", lo), ("hi", hi)]) [("out", ref.data)] }

def exOuter : Example :=
  let k := outer 16 16
  { name := "outer", kernel := k, source := outer.source
    shows := "broadcasting a column against a row"
    gen := fun s => do
      let g := rng s
      let (n, g) := size s g 70
      let (m, g) := size s g 70
      let (u, g) := randMat g n 1
      let (v, _) := randMat g 1 m
      let ref := Mat.ofFn n m fun i j => u.read i 0 * v.read 0 j
      Case.build "outer" (label s [("N", n), ("M", m)])
        [("u", u), ("v", v), ("out", Mat.zeros n m)] (launch1 k) [("out", ref.data)] }

def exTranspose : Example :=
  let k := transpose 16
  { name := "transpose", kernel := k, source := transpose.source
    shows := "`trans`, and a store whose block is the load's, swapped"
    gen := fun s => do
      let g := rng s
      let (n, g) := size s g 70
      let (m, g) := size s g 70
      let (x, _) := randMat g n m
      let ref := Mat.ofFn m n fun i j => x.read j i
      Case.build "transpose" (label s [("N", n), ("M", m)]) [("x", x), ("out", Mat.zeros m n)]
        (launch1 k) [("out", ref.data)] }

def exDiff : Example :=
  let k := diff 16 16
  { name := "diff", kernel := k, source := diff.source
    shows := "two loads of one matrix at shifted corners; masks from two shapes"
    gen := fun s => do
      let g := rng s
      let (n, g) := size s g 70
      let (m, g) := size s g 70
      let m := m + 1
      let (x, _) := randMat g n m
      let ref := Mat.ofFn n (m - 1) fun i j => x.read i (j + 1) - x.read i j
      Case.build "diff" (label s [("N", n), ("M", m)]) [("x", x), ("out", Mat.zeros n (m - 1))]
        (launch1 k) [("out", ref.data)] }

def exMatmul : Example :=
  let k := matmul 16 16 16
  { name := "matmul", kernel := k, source := matmul.source
    shows := "`dot` with a loop over the inner dimension"
    gen := fun s => do
      let g := rng s
      let (n, g) := size s g 70
      let (kk, g) := size s g 70
      let (m, g) := size s g 70
      let (a, g) := randMat g n kk
      let (b, _) := randMat g kk m
      let ref := Mat.ofFn n m fun i j => sumCols a fun l => a.read i l * b.read l j
      Case.build "matmul" (label s [("N", n), ("K", kk), ("M", m)])
        [("a", a), ("b", b), ("out", Mat.zeros n m)] (launch1 k) [("out", ref.data)] }

def exRowStats : Example :=
  let k := rowStats 16 16
  { name := "rowStats", kernel := k, source := rowStats.source
    shows := "two reductions in one loop; `maskCols` so padding can't win a max"
    gen := fun s => do
      let g := rng s
      let (n, g) := size s g 70
      let (m, g) := size s g 70
      -- Entries all negative, so a maximum that let the zero padding in would be wrong.
      let (x, _) := randMat g n m
      let x := Mat.ofFn n m fun i j => x.read i j - 2
      let sums := Mat.ofFn n 1 fun i _ => sumCols x fun j => x.read i j
      let maxs := Mat.ofFn n 1 fun i _ => Id.run do
        let mut mx := -Float.inf
        for j in [0:m] do mx := if mx < x.read i j then x.read i j else mx
        return mx
      Case.build "rowStats" (label s [("N", n), ("M", m)])
        [("x", x), ("sums", Mat.zeros n 1), ("maxs", Mat.zeros n 1)] (launch1 k)
        [("sums", sums.data), ("maxs", maxs.data)] }

/-- The softmax of each row, from its definition: `exp xᵢⱼ / Σₖ exp xᵢₖ`. -/
def softmaxRef (x : Mat) : Mat :=
  Mat.ofFn x.rows x.cols fun i j => Float.exp (x.read i j) / sumCols x fun k => Float.exp (x.read i k)

def exRowSoftmax : Example :=
  let k := rowSoftmax 16 64
  { name := "rowSoftmax", kernel := k, source := rowSoftmax.source
    shows := "a whole row in one block (`M ≤ BN`)"
    gen := fun s => do
      let g := rng s
      let (n, g) := size s g 70
      let (m, g) := size s g 64
      let (x, _) := randMat g n m
      Case.build "rowSoftmax" (label s [("N", n), ("M", m)]) [("x", x), ("out", Mat.zeros n m)]
        (launch1 k) [("out", (softmaxRef x).data)] }

def exSoftmaxLoop : Example :=
  let k := softmaxLoop 16 16
  { name := "softmaxLoop", kernel := k, source := softmaxLoop.source
    shows := "rows wider than a block: online statistics, then a second pass that stores in the loop"
    gen := fun s => do
      let g := rng s
      let (n, g) := size s g 40
      let (m, g) := size s g 150
      let (x, _) := randMat g n m
      Case.build "softmaxLoop" (label s [("N", n), ("M", m)]) [("x", x), ("out", Mat.zeros n m)]
        (launch1 k) [("out", (softmaxRef x).data)] }

def exLayerNorm : Example :=
  let k := layerNorm 16 64
  { name := "layerNorm", kernel := k, source := layerNorm.source
    shows := "mean and variance with masked padding, `sqrt`, a scale and a shift"
    gen := fun s => do
      let g := rng s
      let (n, g) := size s g 70
      let (d, g) := size s g 64
      let (x, g) := randMat g n d
      let (gm, g) := randMat g 1 d
      let (b, _) := randMat g 1 d
      let eps := 1e-5
      let df := d.toFloat
      let ref := Mat.ofFn n d fun i j =>
        let mean := (sumCols x fun l => x.read i l) / df
        let var := (sumCols x fun l => (x.read i l - mean) * (x.read i l - mean)) / df
        (x.read i j - mean) / Float.sqrt (var + eps) * gm.read 0 j + b.read 0 j
      Case.build "layerNorm" (label s [("N", n), ("D", d)])
        [("x", x), ("g", gm), ("b", b), ("out", Mat.zeros n d)]
        (launch1 k [("invD", 1 / df), ("eps", eps)]) [("out", ref.data)] }

def exSqErr : Example :=
  let k := sqErr 16 16
  { name := "sqErr", kernel := k, source := sqErr.source
    shows := "a reduction of a difference to one number per row"
    gen := fun s => do
      let g := rng s
      let (n, g) := size s g 70
      let (m, g) := size s g 70
      let (p, g) := randMat g n m
      let (t, _) := randMat g n m
      let ref := Mat.ofFn n 1 fun i _ => sumCols p fun j =>
        (p.read i j - t.read i j) * (p.read i j - t.read i j)
      Case.build "sqErr" (label s [("N", n), ("M", m)])
        [("p", p), ("t", t), ("out", Mat.zeros n 1)] (launch1 k) [("out", ref.data)] }

/-- The ProofFormer kernels on their own, against the same plain references. -/
def exLinearBiasRelu : Example :=
  let k := linearBiasRelu 16 16 16
  { name := "linearBiasRelu", kernel := k, source := linearBiasRelu.source
    shows := "`x wᵀ + b` and `relu` fused before one store (ProofFormer's MLP)"
    gen := fun s => do
      let g := rng s
      let (n, g) := size s g 70
      let (i, g) := size s g 70
      let (o, g) := size s g 70
      let (x, g) := randMat g n i
      let (w, g) := randMat g o i
      let (b, _) := randMat g 1 o
      let ref := Mat.ofFn n o fun r c =>
        let v := (sumCols x fun l => x.read r l * w.read c l) + b.read 0 c
        if v < 0 then 0 else v
      Case.build "linearBiasRelu" (label s [("N", n), ("I", i), ("O", o)])
        [("x", x), ("w", w), ("b", b), ("out", Mat.zeros n o)] (launch1 k) [("out", ref.data)] }

def exAttention : Example :=
  let k := attentionRes 16 16 32 32
  { name := "attentionRes", kernel := k, source := attentionRes.source
    shows := "fused attention with the online softmax; the score matrix is never stored"
    gen := fun s => do
      let g := rng s
      let (n, g) := size s g 60
      let (m, g) := size s g 60
      let (kk, g) := size s g 32
      let (d, g) := size s g 32
      let (q, g) := randMat g n kk
      let (km, g) := randMat g m kk
      let (v, g) := randMat g m d
      let (res, _) := randMat g n d
      let scale := Float.sqrt kk.toFloat
      let sc := Mat.ofFn n m fun i j => (sumCols q fun l => q.read i l * km.read j l) / scale
      let p := softmaxRef sc
      let ref := Mat.ofFn n d fun i j => res.read i j + sumCols p fun l => p.read i l * v.read l j
      Case.build "attentionRes" (label s [("N", n), ("M", m), ("K", kk), ("D", d)])
        [("q", q), ("k", km), ("v", v), ("res", res), ("out", Mat.zeros n d)]
        (launch1 k [("scale", scale)]) [("out", ref.data)] }

/-! ## The decoder's kernels (`TileProof.Decoder`) -/

def exRmsnorm : Example :=
  let k := rmsnorm 16 64
  { name := "rmsnorm", kernel := k, source := rmsnorm.source
    shows := "RMSNorm, a whole row in one block; the padding adds `0` to the sum of squares"
    gen := fun s => do
      let g := rng s
      let (n, g) := size s g 70
      let (d, g) := size s g 64
      let (x, g) := randMat g n d
      let (w, _) := randMat g 1 d
      let eps := 1e-5
      let ref := Mat.ofFn n d fun i j =>
        let inv := 1 / Float.sqrt ((sumCols x fun l => x.read i l * x.read i l) / d.toFloat + eps)
        x.read i j * inv * w.read 0 j
      Case.build "rmsnorm" (label s [("N", n), ("D", d)]) [("x", x), ("w", w), ("out", Mat.zeros n d)]
        (launch1 k [("dd", d.toFloat), ("eps", eps)]) [("out", ref.data)] }

def exRope : Example :=
  let k := rope 16 8
  { name := "rope", kernel := k, source := rope.source
    shows := "two loads of one row at the head's two halves, a program per head; `BH = H`"
    gen := fun s => do
      let g := rng s
      let (n, g) := size s g 70
      let (heads, g) := size s g 4
      let h := 8
      let (x, g) := randMat g n (heads * 2 * h)
      let (c, g) := randMat g n h
      let (sn, _) := randMat g n h
      let ref := Mat.ofFn n (heads * 2 * h) fun i j =>
        let l := j % (2 * h)
        if l < h then x.read i j * c.read i l - x.read i (j + h) * sn.read i l
        else x.read i j * c.read i (l - h) + x.read i (j - h) * sn.read i (l - h)
      Case.build "rope" (label s [("N", n), ("heads", heads)])
        [("x", x), ("c", c), ("s", sn), ("out", Mat.zeros n (heads * 2 * h))]
        (launch1 k) [("out", ref.data)] }

def exCausalAttention : Example :=
  let k := causalAttention 16 16 32 32
  { name := "causalAttention", kernel := k, source := causalAttention.source
    shows := "one head of causal attention: the online softmax with a `0`/`-∞` mask added to the scores"
    gen := fun s => do
      let g := rng s
      let (n, g) := size s g 60
      let (kk, g) := size s g 32
      let (d, g) := size s g 32
      let (q, g) := randMat g n kk
      let (km, g) := randMat g n kk
      let (v, _) := randMat g n d
      let scale := 1 / Float.sqrt kk.toFloat
      let mask := Mat.ofFn n n fun i j => if j ≤ i then 0 else -Float.inf
      let ref := Mat.ofFn n d fun i j =>
        let sc := fun l => (sumCols q fun t => q.read i t * km.read l t) * scale
        let z := (List.range (i + 1)).foldl (fun a l => a + Float.exp (sc l)) 0
        (List.range (i + 1)).foldl (fun a l => a + Float.exp (sc l) / z * v.read l j) 0
      Case.build "causalAttention" (label s [("N", n), ("K", kk), ("D", d)])
        [("q", q), ("k", km), ("v", v), ("mask", mask), ("out", Mat.zeros n d)]
        (launch1 k [("scale", scale)]) [("out", ref.data)] }

def exSwiglu : Example :=
  let k := swiglu 16 16
  { name := "swiglu", kernel := k, source := swiglu.source
    shows := "SwiGLU, `g σ(g) u`, elementwise"
    gen := fun s => do
      let g := rng s
      let (n, g) := size s g 70
      let (m, g) := size s g 70
      let (gm, g) := randMat g n m
      let (u, _) := randMat g n m
      let ref := Mat.ofFn n m fun i j =>
        let x := gm.read i j
        x * (1 / (1 + Float.exp (-x))) * u.read i j
      Case.build "swiglu" (label s [("N", n), ("F", m)]) [("g", gm), ("u", u), ("out", Mat.zeros n m)]
        (launch1 k) [("out", ref.data)] }

def exAddMat : Example :=
  let k := addMat 16 16
  { name := "addMat", kernel := k, source := addMat.source
    shows := "the residual add"
    gen := fun s => do
      let g := rng s
      let (n, g) := size s g 70
      let (m, g) := size s g 70
      let (a, g) := randMat g n m
      let (b, _) := randMat g n m
      Case.build "addMat" (label s [("N", n), ("M", m)]) [("a", a), ("b", b), ("out", Mat.zeros n m)]
        (launch1 k) [("out", (Mat.ofFn n m fun i j => a.read i j + b.read i j).data)] }

def exScaleMat : Example :=
  let k := scaleMat 16 16
  { name := "scaleMat", kernel := k, source := scaleMat.source
    shows := "a scalar times a matrix (LoRA's `α / r`)"
    gen := fun s => do
      let g := rng s
      let (n, g) := size s g 70
      let (m, g) := size s g 70
      let (kk, g) := g.next
      let (x, _) := randMat g n m
      Case.build "scaleMat" (label s [("N", n), ("M", m)]) [("x", x), ("out", Mat.zeros n m)]
        (launch1 k [("k", kk)]) [("out", (Mat.ofFn n m fun i j => kk * x.read i j).data)] }

/-! ## The encoder's kernels (`TileProof.Encoder`) -/

def exAddRow : Example :=
  let k := addRow 16 16
  { name := "addRow", kernel := k, source := addRow.source
    shows := "a bias row added to every row (a `1 × BN` block broadcast down the rows)"
    gen := fun s => do
      let g := rng s
      let (n, g) := size s g 70
      let (m, g) := size s g 70
      let (x, g) := randMat g n m
      let (b, _) := randMat g 1 m
      Case.build "addRow" (label s [("N", n), ("M", m)]) [("x", x), ("b", b), ("out", Mat.zeros n m)]
        (launch1 k) [("out", (Mat.ofFn n m fun i j => x.read i j + b.read 0 j).data)] }

/-- `erfc x` for `x ≥ 1.5` by the continued fraction (the reference for `gelu`). -/
def erfcRef (x : Float) : Float := Id.run do
  let mut t := x
  for i in [0:200] do
    t := x + ((200 - i).toFloat / 2) / t
  return Float.exp (-x * x) / (Float.sqrt 3.141592653589793 * t)

/-- `x/2 · (1 + erf(x/√2))` with branches: the series for `|z| < 1.5`, the
continued fraction beyond. -/
def geluRef (x : Float) : Float := Id.run do
  let z := x / Float.sqrt 2
  if z ≤ -1.5 then return x / 2 * erfcRef (-z)
  if z ≥ 1.5 then return x / 2 * (2 - erfcRef z)
  let mut term := z
  let mut s := z
  for n in [1:80] do
    term := -term * (z * z) / n.toFloat
    s := s + term / (2 * n + 1).toFloat
  return x / 2 * (1 + 2 / Float.sqrt 3.141592653589793 * s)

def exGelu : Example :=
  let k := gelu 16 16
  { name := "gelu", kernel := k, source := gelu.source
    shows := "the erf GELU with no `erf` and no select: two loops (series, continued fraction) blended by 0/1 masks"
    gen := fun s => do
      let g := rng s
      let (n, g) := size s g 40
      let (m, g) := size s g 40
      let (x0, _) := randMat g n m
      let x := Mat.ofFn n m fun i j => 6 * x0.read i j
      Case.build "gelu" (label s [("N", n), ("F", m)]) [("x", x), ("out", Mat.zeros n m)]
        (launch1 k [("invSqrt2", 1 / Float.sqrt 2), ("lim", 1.5), ("big", 1e300),
          ("twoInvSqrtPi", 2 / Float.sqrt 3.141592653589793), ("sqrtPi", Float.sqrt 3.141592653589793)])
        [("out", (Mat.ofFn n m fun i j => geluRef (x.read i j)).data)] }

/-! ## The state-space kernels (`TileProof.Ssm`) -/

def exCausalConv : Example :=
  let k := Ssm.causalConv 16 16
  { name := "causalConv", kernel := k, source := Ssm.causalConv.source
    shows := "a causal depthwise convolution: a loop over the taps, each a row of weights times rows of input further down"
    gen := fun s => do
      let g := rng s
      let (n, g) := size s g 40
      let (m, g) := size s g 40
      let kk := 1 + s % 4
      let (x, g) := randMat g n m
      let (w, g) := randMat g kk m
      let (b, _) := randMat g 1 m
      let xp := Mat.ofFn (n + kk - 1) m fun i j => if i + 1 < kk then 0 else x.read (i + 1 - kk) j
      Case.build "causalConv" (label s [("N", n), ("M", m), ("K", kk)])
        [("xp", xp), ("w", w), ("b", b), ("out", Mat.zeros n m)] (launch1 k)
        [("out", (Mat.ofFn n m fun t c => Id.run do
          let mut acc := b.read 0 c
          for j in [0:kk] do
            if t + j + 1 ≥ kk then acc := acc + w.read j c * x.read (t + j + 1 - kk) c
          return acc).data)] }

def exSilu : Example :=
  let k := Ssm.silu 16 16
  { name := "silu", kernel := k, source := Ssm.silu.source
    shows := "SiLU, `x · σ(x)`"
    gen := fun s => do
      let g := rng s
      let (n, g) := size s g 50
      let (m, g) := size s g 50
      let (x0, _) := randMat g n m
      let x := Mat.ofFn n m fun i j => 8 * x0.read i j
      Case.build "silu" (label s [("N", n), ("M", m)]) [("x", x), ("out", Mat.zeros n m)] (launch1 k)
        [("out", (Mat.ofFn n m fun i j => x.read i j / (1 + Float.exp (-x.read i j))).data)] }

def exSoftplus : Example :=
  let k := Ssm.softplus 16 16
  { name := "softplus", kernel := k, source := Ssm.softplus.source
    shows := "softplus with no `log` and no select: an `artanh` series for `log(1 + e^{−|x|})`, a 0/1 mask past the threshold"
    gen := fun s => do
      let g := rng s
      let (n, g) := size s g 40
      let (m, g) := size s g 40
      let (x0, _) := randMat g n m
      let x := Mat.ofFn n m fun i j => 40 * x0.read i j
      let ref := fun (v : Float) => if v > 20 then v else Float.log (1 + Float.exp v)
      Case.build "softplus" (label s [("N", n), ("M", m)]) [("x", x), ("out", Mat.zeros n m)]
        (launch1 k [("thr", 20), ("big", 1e300)]) [("out", (Mat.ofFn n m fun i j => ref (x.read i j)).data)] }

def exSsmSteps : Example :=
  let k := Ssm.ssmSteps 16 16
  { name := "ssmSteps", kernel := k, source := Ssm.ssmSteps.source
    shows := "two outputs from one load; a column and a row broadcast"
    gen := fun s => do
      let g := rng s
      let (d, g) := size s g 40
      let (t, g) := size s g 40
      let (dt0, g) := randMat g d t
      let (u, g) := randMat g d t
      let (al, g) := randMat g d 1
      let (br, _) := randMat g 1 t
      let dt := Mat.ofFn d t fun i j => (dt0.read i j).abs
      Case.build "ssmSteps" (label s [("D", d), ("T", t)])
        [("dt", dt), ("u", u), ("aLog", al), ("bRow", br), ("a", Mat.zeros d t), ("b", Mat.zeros d t)] (launch1 k)
        [("a", (Mat.ofFn d t fun i j => Float.exp (dt.read i j * -Float.exp (al.read i 0))).data),
         ("b", (Mat.ofFn d t fun i j => dt.read i j * u.read i j * br.read 0 j).data)] }

/-- Random steps of `h ↦ a h + b`, `a` in `(0, 1)`. -/
def scanSteps (g : Rng) (r t : Nat) : Mat × Mat × Rng :=
  let (a0, g) := randMat g r t
  let (b, g) := randMat g r t
  (Mat.ofFn r t fun i j => 0.5 + 0.5 * a0.read i j, b, g)

/-- Step by step from `h₀ = 0`: the states, row by row. -/
def scanRef (a b : Mat) : Mat := Id.run do
  let mut out := Mat.zeros a.rows a.cols
  for i in [0:a.rows] do
    let mut h := 0.0
    for j in [0:a.cols] do
      h := a.read i j * h + b.read i j
      out := out.write i j h
  return out

def exScanChunk : Example :=
  let k := Ssm.scanChunk 16 4
  { name := "scanChunk", kernel := k, source := Ssm.scanChunk.source
    shows := "a scan inside each chunk of time steps, storing every step, and the chunk's total in the column of its program"
    gen := fun s => do
      let g := rng s
      let (r, g) := size s g 40
      let (t, g) := size s g 30
      let (a, b, _) := scanSteps g r t
      let nc := (t + 3) / 4
      -- Steps past the end load as (0, 0), so a partial chunk's total is (0, 0).
      let aT := fun i j => if j < t then a.read i j else 0
      let bt := fun i j => if j < t then b.read i j else 0
      let loc := fun (i j : Nat) => Id.run do
        let mut pa := 1.0
        let mut pb := 0.0
        for q in [j / 4 * 4:j + 1] do
          pa := pa * aT i q
          pb := aT i q * pb + bt i q
        return (pa, pb)
      Case.build "scanChunk" (label s [("R", r), ("T", t)])
        [("a", a), ("b", b), ("pa", Mat.zeros r t), ("pb", Mat.zeros r t), ("ta", Mat.zeros r nc),
         ("tb", Mat.zeros r nc)] (launch1 k)
        [("pa", (Mat.ofFn r t fun i j => (loc i j).1).data), ("pb", (Mat.ofFn r t fun i j => (loc i j).2).data),
         ("ta", (Mat.ofFn r nc fun i c => (loc i (4 * c + 3)).1).data),
         ("tb", (Mat.ofFn r nc fun i c => (loc i (4 * c + 3)).2).data)] }

def exScanExcl : Example :=
  let k := Ssm.scanExcl 16
  { name := "scanExcl", kernel := k, source := Ssm.scanExcl.source
    shows := "a sequential scan along each row, stored one column over"
    gen := fun s => do
      let g := rng s
      let (r, g) := size s g 40
      let (c, g) := size s g 20
      let (a, b, _) := scanSteps g r c
      let h := scanRef a b
      Case.build "scanExcl" (label s [("R", r), ("C", c)])
        [("a", a), ("b", b), ("out", Mat.zeros r (c + 1))] (launch1 k)
        [("out", (Mat.ofFn r (c + 1) fun i j => if j == 0 then 0 else h.read i (j - 1)).data)] }

def exScanFix : Example :=
  let k := Ssm.scanFix 16 4
  { name := "scanFix", kernel := k, source := Ssm.scanFix.source
    shows := "the chunked scan whole: `scanChunk`, `scanExcl` on the totals, then each chunk's prefixes applied to the state before it, against the step-by-step recurrence"
    gen := fun s => do
      let g := rng s
      let (r, g) := size s g 40
      let (t, g) := size s g 30
      let (a, b, _) := scanSteps g r t
      let nc := (t + 3) / 4
      let chunk := Ssm.scanChunk 16 4
      let excl := Ssm.scanExcl 16
      Case.build "scanFix" (label s [("R", r), ("T", t)])
        [("a", a), ("b", b), ("pa", Mat.zeros r t), ("pb", Mat.zeros r t), ("ta", Mat.zeros r nc),
         ("tb", Mat.zeros r nc), ("carry", Mat.zeros r (nc + 1)), ("out", Mat.zeros r t)]
        [{ kernel := chunk, mats := chunk.mats.map fun p => (p.name, p.name) },
         { kernel := excl, mats := [("a", "ta"), ("b", "tb"), ("out", "carry")] },
         { kernel := k, mats := k.mats.map fun p => (p.name, p.name) }]
        [("out", (scanRef a b).data)] }

def exAddMulRow : Example :=
  let k := Ssm.addMulRow 16 16
  { name := "addMulRow", kernel := k, source := Ssm.addMulRow.source
    shows := "`acc + h · row`, a row broadcast down"
    gen := fun s => do
      let g := rng s
      let (n, g) := size s g 50
      let (m, g) := size s g 50
      let (acc, g) := randMat g n m
      let (h, g) := randMat g n m
      let (row, _) := randMat g 1 m
      Case.build "addMulRow" (label s [("N", n), ("M", m)])
        [("acc", acc), ("h", h), ("row", row), ("out", Mat.zeros n m)] (launch1 k)
        [("out", (Mat.ofFn n m fun i j => acc.read i j + h.read i j * row.read 0 j).data)] }

def exMulCol : Example :=
  let k := Ssm.mulCol 16 16
  { name := "mulCol", kernel := k, source := Ssm.mulCol.source
    shows := "`x · col`, a column broadcast across"
    gen := fun s => do
      let g := rng s
      let (n, g) := size s g 50
      let (m, g) := size s g 50
      let (x, g) := randMat g n m
      let (col, _) := randMat g n 1
      Case.build "mulCol" (label s [("N", n), ("M", m)]) [("x", x), ("col", col), ("out", Mat.zeros n m)]
        (launch1 k) [("out", (Mat.ofFn n m fun i j => x.read i j * col.read i 0).data)] }

/-! ## The gated delta rule kernels (`TileProof.Delta`) -/

def exL2norm : Example :=
  let k := Delta.l2norm 16 8
  { name := "l2norm", kernel := k, source := Delta.l2norm.source
    shows := "each row times `1/√(Σ x² + eps)`, the whole row in one block"
    gen := fun s => do
      let g := rng s
      let (n, g) := size s g 50
      let (d, g) := size s g 8
      let (x, _) := randMat g n d
      let ref := Mat.ofFn n d fun i j =>
        x.read i j * (1 / Float.sqrt ((sumCols x fun l => x.read i l * x.read i l) + 1e-6))
      Case.build "l2norm" (label s [("N", n), ("D", d)]) [("x", x), ("out", Mat.zeros n d)]
        (launch1 k [("eps", 1e-6)]) [("out", ref.data)] }

def exSigmoidMul : Example :=
  let k := Delta.sigmoidMul 16 16
  { name := "sigmoidMul", kernel := k, source := Delta.sigmoidMul.source
    shows := "`x · σ(g)`, an output gate"
    gen := fun s => do
      let g := rng s
      let (n, g) := size s g 40
      let (m, g) := size s g 40
      let (x, g) := randMat g n m
      let (gt, _) := randMat g n m
      Case.build "sigmoidMul" (label s [("N", n), ("M", m)]) [("x", x), ("g", gt), ("out", Mat.zeros n m)]
        (launch1 k) [("out", (Mat.ofFn n m fun i j => x.read i j * (1 / (1 + Float.exp (-gt.read i j)))).data)] }

def exDeltaGates : Example :=
  let k := Delta.deltaGates 16 16
  { name := "deltaGates", kernel := k, source := Delta.deltaGates.source
    shows := "two outputs: the gate `−exp(A_log) · sp` (a row broadcast) and the rate `σ(b)`"
    gen := fun s => do
      let g := rng s
      let (n, g) := size s g 40
      let (m, g) := size s g 20
      let (sp, g) := randMat g n m
      let (b, g) := randMat g n m
      let (al, _) := randMat g 1 m
      Case.build "deltaGates" (label s [("N", n), ("M", m)])
        [("sp", sp), ("b", b), ("aLog", al), ("g", Mat.zeros n m), ("beta", Mat.zeros n m)] (launch1 k)
        [("g", (Mat.ofFn n m fun i j => -Float.exp (al.read 0 j) * sp.read i j).data),
         ("beta", (Mat.ofFn n m fun i j => 1 / (1 + Float.exp (-b.read i j))).data)] }

/-- Random heads for the rule: `t` tokens, `h` heads of keys `dk` and values
`dv` wide; unit keys, gates in `(−1, 0)`, rates in `(0, 1)`. -/
def deltaInputs (g : Rng) (t h dk dv : Nat) : (Mat × Mat × Mat × Mat × Mat) × Rng :=
  let (q, g) := randMat g t (h * dk)
  let (k0, g) := randMat g t (h * dk)
  let (v, g) := randMat g t (h * dv)
  let (g0, g) := randMat g t h
  let (b0, g) := randMat g t h
  let k := Mat.ofFn t (h * dk) fun i j =>
    let hh := j / dk
    let nrm := Float.sqrt ((List.range dk).foldl (fun acc l => acc + k0.read i (hh * dk + l) * k0.read i (hh * dk + l)) 0)
    k0.read i j / nrm
  ((q, k, v, Mat.ofFn t h fun i j => -0.5 * (1 + g0.read i j), Mat.ofFn t h fun i j => 0.5 + 0.5 * b0.read i j), g)

/-- The rule from a zero state, dense: `S ← e (I − β k kᵀ) S + β k vᵀ` and
`P ← e (I − β k kᵀ) P` for tokens `lo … t − 1` of head `hh`; returns per token
`(Pᵀ q, Sᵀ q)`, and the last `(P, S)`. -/
def deltaRef (q k v gm bm : Mat) (dk dv hh lo hi : Nat) :
    Array (Array Float × Array Float) × Array Float × Array Float := Id.run do
  let mut P : Array Float := (Array.range (dk * dk)).map fun i => if i / dk == i % dk then 1 else 0
  let mut S : Array Float := Array.replicate (dk * dv) 0
  let mut outs := #[]
  for t in [lo:hi] do
    let e := Float.exp (gm.read t hh)
    let be := bm.read t hh
    let kr := fun i => k.read t (hh * dk + i)
    let A := fun i l => e * ((if i == l then 1.0 else 0.0) - be * kr i * kr l)
    S := (Array.range (dk * dv)).map fun x =>
      let i := x / dv
      let j := x % dv
      (List.range dk).foldl (fun acc l => acc + A i l * S[l * dv + j]!) 0 + be * kr i * v.read t (hh * dv + j)
    P := (Array.range (dk * dk)).map fun x =>
      let i := x / dk
      let j := x % dk
      (List.range dk).foldl (fun acc l => acc + A i l * P[l * dk + j]!) 0
    let qr := fun i => q.read t (hh * dk + i)
    outs := outs.push ((Array.range dk).map fun j => (List.range dk).foldl (fun acc i => acc + P[i * dk + j]! * qr i) 0,
      (Array.range dv).map fun j => (List.range dk).foldl (fun acc i => acc + S[i * dv + j]! * qr i) 0)
  return (outs, P, S)

def exDeltaChunk : Example :=
  let k := Delta.deltaChunk 4 4 2
  { name := "deltaChunk", kernel := k, source := Delta.deltaChunk.source
    shows := "one head per program: the rule's rank-one updates through a chunk of tokens from zero, its prefix maps carried beside, a store per token and the chunk's total per program"
    gen := fun s => do
      let g := rng s
      let (t, g) := size s g 20
      let (h, g) := size s g 3
      let ((q, kk, v, gm, bm), _) := deltaInputs g t h 4 2
      let nc := (t + 3) / 4
      let refs := (List.range h).map fun hh => (List.range nc).map fun c => deltaRef q kk v gm bm 4 2 hh (4 * c) (min t (4 * c + 4))
      let get : Nat → Nat → Array (Array Float × Array Float) × Array Float × Array Float :=
        fun hh c => (refs[hh]!)[c]!
      let eye := Mat.ofFn 4 4 fun i j => if i == j then 1 else 0
      Case.build "deltaChunk" (label s [("T", t), ("H", h)])
        [("q", q), ("k", kk), ("v", v), ("g", gm), ("beta", bm), ("eye", eye), ("qh", Mat.zeros t (h * 4)),
         ("o0", Mat.zeros t (h * 2)), ("ta", Mat.zeros (nc * 4) (h * 4)), ("tb", Mat.zeros (nc * 4) (h * 2))] (launch1 k)
        [("qh", (Mat.ofFn t (h * 4) fun i j => ((get (j / 4) (i / 4)).1[i % 4]!).1[j % 4]!).data),
         ("o0", (Mat.ofFn t (h * 2) fun i j => ((get (j / 2) (i / 4)).1[i % 4]!).2[j % 2]!).data),
         ("ta", (Mat.ofFn (nc * 4) (h * 4) fun i j => (get (j / 4) (i / 4)).2.1[(i % 4) * 4 + j % 4]!).data),
         ("tb", (Mat.ofFn (nc * 4) (h * 2) fun i j => (get (j / 2) (i / 4)).2.2[(i % 4) * 2 + j % 2]!).data)] }

def exDeltaCarry : Example :=
  let k := Delta.deltaCarry 4 2
  { name := "deltaCarry", kernel := k, source := Delta.deltaCarry.source
    shows := "a sequential loop over row blocks, a `dot` per step, stored one block down"
    gen := fun s => do
      let g := rng s
      let (c, g) := size s g 8
      let (h, g) := size s g 3
      let (ta0, g) := randMat g (c * 4) (h * 4)
      let (tb, _) := randMat g (c * 4) (h * 2)
      let ta := Mat.ofFn (c * 4) (h * 4) fun i j => 0.4 * ta0.read i j
      let ref := Id.run do
        let mut out := Mat.zeros (c * 4 + 4) (h * 2)
        for hh in [0:h] do
          let mut st : Array Float := Array.replicate 8 0
          for jb in [0:c] do
            st := (Array.range 8).map fun x =>
              (List.range 4).foldl (fun acc l => acc + ta.read (jb * 4 + x / 2) (hh * 4 + l) * st[l * 2 + x % 2]!) 0 +
                tb.read (jb * 4 + x / 2) (hh * 2 + x % 2)
            for x in [0:8] do out := out.write (jb * 4 + 4 + x / 2) (hh * 2 + x % 2) st[x]!
        return out
      Case.build "deltaCarry" (label s [("C", c), ("H", h)])
        [("ta", ta), ("tb", tb), ("out", Mat.zeros (c * 4 + 4) (h * 2))] (launch1 k) [("out", ref.data)] }

def exDeltaFix : Example :=
  let k := Delta.deltaFix 4 4 2
  { name := "deltaFix", kernel := k, source := Delta.deltaFix.source
    shows := "the chunked delta rule whole: `deltaChunk`, `deltaCarry` on the totals, then each chunk's prefix maps against the state before it, vs the token-by-token recurrence"
    gen := fun s => do
      let g := rng s
      let (t, g) := size s g 24
      let (h, g) := size s g 3
      let ((q, kk, v, gm, bm), _) := deltaInputs g t h 4 2
      let nc := (t + 3) / 4
      let chunk := Delta.deltaChunk 4 4 2
      let carry := Delta.deltaCarry 4 2
      let refs := (List.range h).map fun hh => (deltaRef q kk v gm bm 4 2 hh 0 t).1
      let eye := Mat.ofFn 4 4 fun i j => if i == j then 1 else 0
      Case.build "deltaFix" (label s [("T", t), ("H", h)])
        [("q", q), ("k", kk), ("v", v), ("g", gm), ("beta", bm), ("eye", eye), ("qh", Mat.zeros t (h * 4)),
         ("o0", Mat.zeros t (h * 2)), ("ta", Mat.zeros (nc * 4) (h * 4)), ("tb", Mat.zeros (nc * 4) (h * 2)),
         ("carry", Mat.zeros (nc * 4 + 4) (h * 2)), ("out", Mat.zeros t (h * 2))]
        [{ kernel := chunk, mats := chunk.mats.map fun p => (p.name, p.name) },
         { kernel := carry, mats := [("ta", "ta"), ("tb", "tb"), ("out", "carry")] },
         { kernel := k, mats := k.mats.map fun p => (p.name, p.name) }]
        [("out", (Mat.ofFn t (h * 2) fun i j => ((refs[j / 2]!)[i]!).2[j % 2]!).data)] }

def exModulate : Example :=
  let k := Dit.modulate 16 64
  { name := "modulate", kernel := k, source := Dit.modulate.source
    shows := "adaLN: a LayerNorm with no weights, then `· (1 + scale) + shift` from rows"
    gen := fun s => do
      let g := rng s
      let (n, g) := size s g 70
      let (d, g) := size s g 64
      let (x, g) := randMat g n d
      let (sc, g) := randMat g 1 d
      let (sh, _) := randMat g 1 d
      let eps := 1e-6
      let df := d.toFloat
      let ref := Mat.ofFn n d fun i j =>
        let mean := (sumCols x fun l => x.read i l) / df
        let var := (sumCols x fun l => (x.read i l - mean) * (x.read i l - mean)) / df
        (x.read i j - mean) / Float.sqrt (var + eps) * (1 + sc.read 0 j) + sh.read 0 j
      Case.build "modulate" (label s [("N", n), ("D", d)])
        [("x", x), ("scale", sc), ("shift", sh), ("out", Mat.zeros n d)]
        (launch1 k [("invD", 1 / df), ("eps", eps)]) [("out", ref.data)] }

def exGeluTanh : Example :=
  let k := Dit.geluTanh 16 16
  { name := "geluTanh", kernel := k, source := Dit.geluTanh.source
    shows := "the tanh GELU, `tanh` from `exp`"
    gen := fun s => do
      let g := rng s
      let (n, g) := size s g 50
      let (m, g) := size s g 50
      let (x0, _) := randMat g n m
      let x := Mat.ofFn n m fun i j => 4 * x0.read i j
      let kb := 1.41421356237309504880 * 1.12837916709551257390 * 0.5
      let ref := Mat.ofFn n m fun i j =>
        let v := x.read i j
        0.5 * v * (1 + Float.tanh (kb * (v + 0.044715 * (v * v * v))))
      Case.build "geluTanh" (label s [("N", n), ("M", m)]) [("x", x), ("out", Mat.zeros n m)]
        (launch1 k [("k", kb), ("c", 0.044715)]) [("out", ref.data)] }
def exGraphNorm : Example :=
  let k := Egnn.graphNorm 64
  { name := "graphNorm", kernel := k, source := Egnn.graphNorm.source
    shows := "statistics of a whole row in passes, then a store inside a loop"
    gen := fun s => do
      let g := rng s
      let (m, g) := size s g 300
      let (x, g) := randMat g 1 m
      let (w, g) := randMat g 1 m
      let (b, _) := randMat g 1 m
      let eps := 1e-5
      let mf := m.toFloat
      let mean := (sumCols x fun l => x.read 0 l) / mf
      let sd := Float.sqrt ((sumCols x fun l => (x.read 0 l - mean) * (x.read 0 l - mean)) / mf) + eps
      let ref := Mat.ofFn 1 m fun _ j => (x.read 0 j - mean) / sd * w.read 0 j + b.read 0 j
      Case.build "graphNorm" (label s [("M", m)])
        [("x", x), ("w", w), ("b", b), ("out", Mat.zeros 1 m)]
        (launch1 k [("invM", 1 / mf), ("eps", eps)]) [("out", ref.data)] }

def exRowNorm : Example :=
  let k := Egnn.rowNorm 16 4
  { name := "rowNorm", kernel := k, source := Egnn.rowNorm.source
    shows := "the length of each row: a one-column store"
    gen := fun s => do
      let g := rng s
      let (n, g) := size s g 70
      let (d, g) := size s g 4
      let (x, _) := randMat g n d
      let ref := Mat.ofFn n 1 fun i _ => Float.sqrt (sumCols x fun l => x.read i l * x.read i l)
      Case.build "rowNorm" (label s [("N", n), ("D", d)]) [("x", x), ("out", Mat.zeros n 1)]
        (launch1 k) [("out", ref.data)] }

def exCoors : Example :=
  let k := Egnn.coors 16 4
  { name := "coors", kernel := k, source := Egnn.coors.source
    shows := "`max` against a scalar, columns broadcast across"
    gen := fun s => do
      let g := rng s
      let (n, g) := size s g 70
      let (dir, g) := randMat g n 3
      let (w, _) := randMat g n 1
      -- Some rows short, so the floor `eps` is taken.
      let dist := Mat.ofFn n 1 fun i _ =>
        if i % 5 == 0 then 1e-9 else Float.sqrt (dir.read i 0 ^ 2 + dir.read i 1 ^ 2 + dir.read i 2 ^ 2)
      let eps := 1e-8
      let sc := 0.37
      let ref := Mat.ofFn n 3 fun i j => dir.read i j / max (dist.read i 0) eps * sc * w.read i 0
      Case.build "coors" (label s [("N", n)]) [("dir", dir), ("dist", dist), ("w", w), ("out", Mat.zeros n 3)]
        (launch1 k [("scale", sc), ("eps", eps)]) [("out", ref.data)] }
def exMulMat : Example :=
  let k := Evoformer.mulMat 16 16
  { name := "mulMat", kernel := k, source := Evoformer.mulMat.source
    shows := "the entrywise product, on a 2-D grid"
    gen := fun s => do
      let g := rng s
      let (n, g) := size s g 50
      let (m, g) := size s g 50
      let (a, g) := randMat g n m
      let (b, _) := randMat g n m
      let ref := Mat.ofFn n m fun i j => a.read i j * b.read i j
      Case.build "mulMat" (label s [("N", n), ("M", m)]) [("a", a), ("b", b), ("out", Mat.zeros n m)]
        (launch1 k) [("out", ref.data)] }


def examples : List Example :=
  [exVadd, exAxpy, exRelu2d, exClamp, exOuter, exTranspose, exDiff, exMatmul, exRowStats,
   exRowSoftmax, exSoftmaxLoop, exLayerNorm, exSqErr, exLinearBiasRelu, exAttention,
   exRmsnorm, exRope, exCausalAttention, exSwiglu, exAddMat, exScaleMat, exAddRow, exGelu,
   exCausalConv, exSilu, exSoftplus, exSsmSteps, exScanChunk, exScanExcl, exScanFix, exAddMulRow, exMulCol,
   exL2norm, exSigmoidMul, exDeltaGates, exDeltaChunk, exDeltaCarry, exDeltaFix,
   exModulate, exGeluTanh, exGraphNorm, exRowNorm, exCoors, exMulMat]

-- At build time: one non-trivial seed of every example agrees with its reference.
#guard examples.all fun e => match e.gen 5 with
  | .ok c => c.worst ≤ 1e-12
  | .error _ => false

/-! ## The gallery -/

/-- `x` as `d.de±n`, two significant digits, or `0`. -/
def sci (x : Float) : String :=
  if x == 0 then "0" else if x.isNaN || x.isInf then toString x else
  let e := (Float.floor (Float.log10 (Float.abs x))).toInt64.toInt
  let k := (Float.round (Float.abs x / Float.pow 10 (Float.ofInt e) * 10)).toUInt64.toNat
  let (k, e) := if k ≥ 100 then (k / 10, e + 1) else (k, e)
  s!"{k / 10}.{k % 10}e{e}"

/-- `GALLERY.md`: for each example, what it shows, its source, its results in
the interpreter over `seeds` seeds, and the Triton it prints to. -/
def gallery (seeds : Nat) (results : List (String × Float)) : Except String String := do
  let mut out := "# tileproof example gallery\n\n" ++
    "Generated by `tileproof-check` (`TileProof/Farm.lean`); do not edit.\n\n" ++
    "Each kernel is written with `tile_kernel`, run in the Lean interpreter on random\n" ++
    s!"shapes over {seeds} seeds against a reference written directly in Lean, and\n" ++
    "printed as Triton, which CI runs under `TRITON_INTERPRET=1` on the same cases.\n\n" ++
    "| Kernel | Shows | Worst vs reference |\n| --- | --- | --- |\n"
  for e in examples do
    let w := (results.lookup e.name).getD Float.inf
    out := out ++ s!"| [`{e.name}`](#{e.name.toLower}) | {e.shows} | {sci w} |\n"
  for e in examples do
    let py ← e.kernel.py
    out := out ++ s!"\n## {e.name}\n\n{e.shows.capitalize}.\n\n```lean\n{e.source}\n```\n\n" ++
      s!"As `{e.kernel.name}`, it prints to:\n\n```python\n{py}```\n"
  return out

end TileProof.Farm
