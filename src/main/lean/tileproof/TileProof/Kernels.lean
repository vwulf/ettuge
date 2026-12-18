import TileProof.IR

/-!
# The kernels

Two kernels, in variants chosen by flags, are enough for a whole ProofFormer
block (`TileProof.Block`):

* `linear`: `x Wᵀ` (torch's `F.linear`), optionally `+ b`, then `relu`, then
  `+ res`, all before the one store. The grid tiles the output in `bm × bn`
  blocks and each program loops over the inner dimension in steps of `bk`.
* `attention`: fused attention for a block, `softmax(q kᵀ / scale) v`, optionally
  `+ res`. One program per `bm` queries; it streams the keys and values in blocks
  of `bn` with the online softmax (a running row maximum `m`, a running
  denominator `l`, and the output rescaled by `exp(m_old - m_new)` whenever the
  maximum grows), so the `n × m` score matrix is never stored. The head widths
  must fit one block (`K ≤ bk`, `D ≤ bd`).

Block sizes are literals; Triton wants powers of two, and `tl.dot` at least 16.

Core Lean only.
-/

namespace TileProof.Kernels

open TileProof

private def pid0 : IExpr := .pid 0
private def pid1 : IExpr := .pid 1
private def v (x : String) : FExpr := .var x

/-- Block sizes for `linear`. -/
structure LinearCfg where
  bm : Nat := 16
  bn : Nat := 16
  bk : Nat := 16
  bias : Bool := false
  relu : Bool := false
  residual : Bool := false
  deriving Repr, BEq

def LinearCfg.name (c : LinearCfg) : String :=
  s!"linear{if c.bias then "_bias" else ""}{if c.relu then "_relu" else ""}" ++
  s!"{if c.residual then "_res" else ""}_{c.bm}x{c.bn}x{c.bk}"

/-- `out = [res +] relu?(x Wᵀ [+ b])` for `x : N × I`, `W : O × I`, `b : 1 × O`,
`res, out : N × O`. Grid: `(cdiv N bm, cdiv O bn)`. -/
def linear (c : LinearCfg) : Kernel :=
  let N := IExpr.size "N"
  let O := IExpr.size "O"
  let I := IExpr.size "I"
  let r0 := pid0 * .lit c.bm
  let c0 := pid1 * .lit c.bn
  let mats := [{ name := "x", rows := N, cols := I : MatArg }, { name := "w", rows := O, cols := I }] ++
    (if c.bias then [{ name := "b", rows := 1, cols := O }] else []) ++
    (if c.residual then [{ name := "res", rows := N, cols := O }] else []) ++
    [{ name := "out", rows := N, cols := O }]
  let body : List Stmt :=
    [.set "acc" (.full c.bm c.bn 0),
     .loop "k" 0 I c.bk
       [.set "acc" (v "acc" + .dotT (.load ⟨"x", r0, .var "k", c.bm, c.bk⟩)
                                     (.load ⟨"w", c0, .var "k", c.bn, c.bk⟩))]] ++
    (if c.bias then [.set "acc" (v "acc" + .load ⟨"b", 0, c0, 1, c.bn⟩)] else []) ++
    (if c.relu then [.set "acc" (.un .relu (v "acc"))] else []) ++
    (if c.residual then [.set "acc" (v "acc" + .load ⟨"res", r0, c0, c.bm, c.bn⟩)] else []) ++
    [.store ⟨"out", r0, c0, c.bm, c.bn⟩ (v "acc")]
  { name := c.name, mats, sizes := ["N", "O", "I"], scalars := [], body }

def LinearCfg.grid (c : LinearCfg) (n o : Nat) : Nat × Nat := (cdiv n c.bm, cdiv o c.bn)

/-- Block sizes for `attention`. -/
structure AttnCfg where
  bm : Nat := 16
  bn : Nat := 16
  bk : Nat := 16
  bd : Nat := 16
  residual : Bool := false
  deriving Repr, BEq

def AttnCfg.name (c : AttnCfg) : String :=
  s!"attention{if c.residual then "_res" else ""}_{c.bm}x{c.bn}x{c.bk}x{c.bd}"

/-- `out = [res +] softmax(q kᵀ / scale) v` for `q : N × K`, `k : M × K`,
`v : M × D`, `res, out : N × D`. Grid: `(cdiv N bm, 1)`. Needs `K ≤ bk` and
`D ≤ bd`. -/
def attention (c : AttnCfg) : Kernel :=
  let N := IExpr.size "N"
  let Mk := IExpr.size "M"
  let K := IExpr.size "K"
  let D := IExpr.size "D"
  let r0 := pid0 * .lit c.bm
  let j := IExpr.var "j"
  let mats := [{ name := "q", rows := N, cols := K : MatArg }, { name := "k", rows := Mk, cols := K },
    { name := "v", rows := Mk, cols := D }] ++
    (if c.residual then [{ name := "res", rows := N, cols := D }] else []) ++
    [{ name := "out", rows := N, cols := D }]
  let body : List Stmt :=
    [.set "qb" (.load ⟨"q", r0, 0, c.bm, c.bk⟩),
     .set "m_i" (.full c.bm 1 (-Float.inf)),
     .set "l_i" (.full c.bm 1 0),
     .set "acc" (.full c.bm c.bd 0),
     .loop "j" 0 Mk c.bn
       [-- Scores for this block of keys; keys past `M` must not count.
        .set "s" (.maskCols j Mk (-Float.inf)
          (.dotT (v "qb") (.load ⟨"k", j, 0, c.bn, c.bk⟩) / .scalar "scale")),
        .set "m_new" (max (v "m_i") (.rowMax (v "s"))),
        .set "p" (.un .exp (v "s" - v "m_new")),
        .set "alpha" (.un .exp (v "m_i" - v "m_new")),
        .set "l_i" (v "l_i" * v "alpha" + .rowSum (v "p")),
        .set "acc" (v "acc" * v "alpha" + .dot (v "p") (.load ⟨"v", j, 0, c.bn, c.bd⟩)),
        .set "m_i" (v "m_new")],
     .set "o" (v "acc" / v "l_i")] ++
    (if c.residual then [.set "o" (v "o" + .load ⟨"res", r0, 0, c.bm, c.bd⟩)] else []) ++
    [.store ⟨"out", r0, 0, c.bm, c.bd⟩ (v "o")]
  { name := c.name, mats, sizes := ["N", "M", "K", "D"], scalars := ["scale"], body }

def AttnCfg.grid (c : AttnCfg) (n : Nat) : Nat × Nat := (cdiv n c.bm, 1)

/-- The smallest power of two that is at least `n` and at least 16. -/
def blockFor (n : Nat) : Nat := Id.run do
  let mut b := 16
  while b < n do b := 2 * b
  return b

end TileProof.Kernels
