import LMProof.Bert
import LMProof.Dit

/-!
# An Evoformer block (A13), as ESMFold's folding trunk runs it

AlphaFold 2's Evoformer (Jumper et al., 2021) keeps two states: a
representation of each residue and a **pair representation** of each pair of
residues. A block lets each update the other and, in the pair state, passes
information around triangles of residues: a triangle multiplicative update
combines the edges `ik` and `jk` (outgoing) or `ki` and `kj` (incoming)
into `ij`, and triangle attention lets `ij` attend over the `ik` with a bias
from `jk` (around the starting node) or over the `kj` (around the ending
node). ESMFold (Lin et al., 2023) runs it on one sequence instead of an
alignment, so the MSA stack becomes attention over the residues with a bias
from the pair state, and the outer product mean becomes `SequenceToPair`.
`block` is `EsmFoldTriangularSelfAttentionBlock` from transformers, with the
weights of the first block of `biohub/esmfold_v1`'s trunk.

**Order independence, proved.** Every step of the block is pointwise in a
residue or a pair except for sums over all residues `k` (attention's
numerators and normalisers, the triangle products). Over any commutative
ring, a sum over a list of residues does not depend on the order of the list
(`sumL_perm`), so a block built from such steps (`Stage`) gives every
residue and pair the same state whatever order the residues are listed in
(`run_perm`): the block is equivariant under relabelling residues. Core Lean
(`grind`); the axioms are `propext`, `Classical.choice` and
`Quot.sound`. The Float block is
written with the same structure (its softmax also subtracts the maximum, a
function of the same list), and `lmproof-evoformer` checks the relabelling
on ESMFold's weights.
-/

namespace LMProof.Evoformer

/-! ## Order independence, proved -/

section Proved

variable {R : Type} [Lean.Grind.CommRing R]

/-- `Σ_{k ∈ l} f k`. -/
def sumL (l : List Nat) (f : Nat → R) : R := l.foldr (fun k acc => f k + acc) 0

/-- A sum over a list does not depend on the list's order. -/
theorem sumL_perm {l₁ l₂ : List Nat} (h : l₁.Perm l₂) (f : Nat → R) : sumL l₁ f = sumL l₂ f := by
  induction h with
  | nil => rfl
  | cons x _ ih => simp only [sumL, List.foldr] at ih ⊢; rw [ih]
  | swap x y l => simp only [sumL, List.foldr]; grind
  | trans _ _ ih₁ ih₂ => rw [ih₁, ih₂]

/-- The two states: `s i c` (residue `i`, channel `c`) and `z i j c` (pair `ij`). -/
structure State (R : Type) where
  s : Nat → Nat → R
  z : Nat → Nat → Nat → R

/-- One step of a block. A sequence step sets `s i c` to `H st i c agg`, a
pair step sets `z i j c` to `H st i j c agg`, where `agg c'` is the sum over
all residues `k` of `G st i k c'` (or `G st i j k c'`). `G` and `H` may read
the state anywhere; several sums are several channels `c'` of `agg`. -/
inductive Stage (R : Type) where
  | seq (G : State R → Nat → Nat → Nat → R) (H : State R → Nat → Nat → (Nat → R) → R)
  | pair (G : State R → Nat → Nat → Nat → Nat → R) (H : State R → Nat → Nat → Nat → (Nat → R) → R)

/-- A step, with the residues listed as `ix`. -/
def Stage.run (ix : List Nat) : Stage R → State R → State R
  | .seq G H, st => { st with s := fun i c => H st i c (fun c' => sumL ix (fun k => G st i k c')) }
  | .pair G H, st => { st with z := fun i j c => H st i j c (fun c' => sumL ix (fun k => G st i j k c')) }

/-- A block: its steps in order. -/
def run (ix : List Nat) (steps : List (Stage R)) (st : State R) : State R :=
  steps.foldl (fun st S => S.run ix st) st

theorem Stage.run_perm {ix₁ ix₂ : List Nat} (h : ix₁.Perm ix₂) (S : Stage R) (st : State R) :
    S.run ix₁ st = S.run ix₂ st := by
  cases S with
  | seq G H => simp only [Stage.run, sumL_perm h]
  | pair G H => simp only [Stage.run, sumL_perm h]

/-- **Order independence**: listing the residues in any order gives every
residue and every pair the same state. -/
theorem run_perm {ix₁ ix₂ : List Nat} (h : ix₁.Perm ix₂) (steps : List (Stage R)) (st : State R) :
    run ix₁ steps st = run ix₂ steps st := by
  induction steps generalizing st with
  | nil => rfl
  | cons S rest ih => simp only [run, List.foldl_cons] at ih ⊢; rw [Stage.run_perm h, ih]

end Proved

/-- info: 'LMProof.Evoformer.run_perm' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms run_perm

/-! ## On Float: ESMFold's trunk block -/

open LMProof.Model

structure Config where
  /-- The residue state's width (1024) and its attention heads' width (32). -/
  seqDim : Nat
  seqHead : Nat
  /-- The pair state's width (128) and its heads' width (32). -/
  pairDim : Nat
  pairHead : Nat
  deriving Repr

def esmfold : Config := { seqDim := 1024, seqHead := 32, pairDim := 128, pairHead := 32 }

def eps : Float := 1e-5

def ln (w : String → FloatArray) (nm : String) (rows d : Nat) (x : FloatArray) : FloatArray :=
  Bert.layerNorm eps rows d x (w s!"{nm}.weight") (w s!"{nm}.bias")

/-- `x Wᵀ` with no bias. -/
def linNB (w : String → FloatArray) (nm : String) (rows o i : Nat) (x : FloatArray) : FloatArray :=
  matNT rows o i x (w s!"{nm}.weight")

def zipArr (f : Float → Float → Float) (a b : FloatArray) : FloatArray :=
  ⟨(Array.range a.size).map fun k => f a[k]! b[k]!⟩

/-- Softmax of `v` (a row of scores), the maximum subtracted first. -/
def softmaxRow (v : Array Float) : Array Float :=
  let m := v.foldl max (-(1 / 0))
  let e := v.map fun x => Float.exp (x - m)
  let t := e.foldl (· + ·) 0
  e.map (· / t)

/-- Gated attention over `n` keys for each of `n` queries, `H` heads of `D`:
`q`, `k`, `v` are `n × (H·D)` (head-major columns), `bias h a b` is added to
the score of query `a` and key `b`. Returns `n × (H·D)`. -/
def attend (n H D : Nat) (q k v : FloatArray) (scale : Float) (bias : Nat → Nat → Nat → Float) : FloatArray := Id.run do
  let W := H * D
  let mut out := Array.replicate (n * W) 0.0
  for h in [0:H] do
    for a in [0:n] do
      let sc := (Array.range n).map fun b => Id.run do
        let mut acc := 0.0
        for c in [0:D] do acc := acc + (q[a * W + h * D + c]! * scale) * k[b * W + h * D + c]!
        return acc + bias h a b
      let p := softmaxRow sc
      for c in [0:D] do
        let mut acc := 0.0
        for b in [0:n] do acc := acc + p[b]! * v[b * W + h * D + c]!
        out := out.set! (a * W + h * D + c) acc
  return ⟨out⟩

/-- `x + Linear(ReLU(Linear(LayerNorm x)))`, `nm.mlp.0`, `.1`, `.3`; inner width `4d`. -/
def residueMlp (w : String → FloatArray) (nm : String) (rows d : Nat) (x : FloatArray) : FloatArray :=
  let h := Bert.mapArr (fun t => max t 0) (Dit.lin w s!"{nm}.mlp.1" rows (4 * d) d (ln w s!"{nm}.mlp.0" rows d x))
  ProofFormer.AD.addArr x (Dit.lin w s!"{nm}.mlp.3" rows d (4 * d) h)

/-- The transpose of a pair state: `x[i, j] = z[j, i]`, rows `i · n + j` of width `C`. -/
def transposePairs (n C : Nat) (z : FloatArray) : FloatArray :=
  ⟨(Array.range (n * n * C)).map fun t => let r := t / C; z[((r % n) * n + r / n) * C + t % C]!⟩

/-- The triangle product on `(n·n) × C` pair arrays: `Σ_k a_ik b_jk`
(`outgoing`) or `Σ_k a_ki b_kj`, channel by channel. -/
def triProduct (n C : Nat) (outgoing : Bool) (a b : FloatArray) : FloatArray :=
  ⟨(Array.range (n * n * C)).map fun t =>
    let r := t / C
    let c := t % C
    let i := r / n
    let j := r % n
    (List.range n).foldl (fun acc k =>
      if outgoing then acc + a[(i * n + k) * C + c]! * b[(j * n + k) * C + c]!
      else acc + a[(k * n + i) * C + c]! * b[(k * n + j) * C + c]!) 0⟩

/-- The triangle multiplicative update (`outgoing`: `Σ_k a_ik b_jk`; else
`Σ_k a_ki b_kj`), with its gates and norms; `z` is `(n·n) × C`. -/
def triMul (w : String → FloatArray) (nm : String) (n C : Nat) (outgoing : Bool) (z : FloatArray) : FloatArray :=
  let P := n * n
  let zn := ln w s!"{nm}.layer_norm_in" P C z
  let gp (g p : String) := zipArr (· * ·) (Bert.mapArr sigmoid (Dit.lin w s!"{nm}.{g}" P C C zn)) (Dit.lin w s!"{nm}.{p}" P C C zn)
  let a := gp "linear_a_g" "linear_a_p"
  let b := gp "linear_b_g" "linear_b_p"
  let x := triProduct n C outgoing a b
  let y := Dit.lin w s!"{nm}.linear_z" P C C (ln w s!"{nm}.layer_norm_out" P C x)
  zipArr (· * ·) y (Bert.mapArr sigmoid (Dit.lin w s!"{nm}.linear_g" P C C zn))

/-- Triangle attention around the starting node: in each row `i`, query `ij`
attends over keys `ik` with the bias `Linear(x)_jk` per head; around the
ending node it is the same on the transposed state. -/
def triAtt (w : String → FloatArray) (nm : String) (c : Config) (n : Nat) (starting : Bool) (z : FloatArray) : FloatArray := Id.run do
  let C := c.pairDim
  let H := C / c.pairHead
  let D := c.pairHead
  let P := n * n
  let z := if starting then z else transposePairs n C z
  let x := ln w s!"{nm}.layer_norm" P C z
  let tb := linNB w s!"{nm}.linear" P H C x
  let q := linNB w s!"{nm}.mha.linear_q" P (H * D) C x
  let k := linNB w s!"{nm}.mha.linear_k" P (H * D) C x
  let v := linNB w s!"{nm}.mha.linear_v" P (H * D) C x
  let g := Bert.mapArr sigmoid (Dit.lin w s!"{nm}.mha.linear_g" P (H * D) C x)
  let W := H * D
  let mut o := FloatArray.emptyWithCapacity (P * W)
  for i in [0:n] do
    let rowOf (t : FloatArray) : FloatArray := ⟨t.data.extract (i * n * W) ((i + 1) * n * W)⟩
    let oi := attend n H D (rowOf q) (rowOf k) (rowOf v) (1 / Float.sqrt D.toFloat)
      (fun h a b => tb[(a * n + b) * H + h]!)
    o := ⟨o.data ++ oi.data⟩
  let y := Dit.lin w s!"{nm}.mha.linear_o" P C W (zipArr (· * ·) o g)
  return if starting then y else transposePairs n C y

/-- One trunk block on `n` residues: the residue state `s` (`n × seqDim`) and
the pair state `z` (`(n·n) × pairDim`, row `i · n + j`), no mask. -/
def block (c : Config) (w : String → FloatArray) (n : Nat) (s z : FloatArray) : FloatArray × FloatArray := Id.run do
  let S := c.seqDim
  let C := c.pairDim
  let P := n * n
  let H := S / c.seqHead
  let D := c.seqHead
  -- Attention over the residues with a bias from the pair state.
  let bias := linNB w "pair_to_sequence.linear" P H C (ln w "pair_to_sequence.layernorm" P C z)
  let y := ln w "layernorm_1" n S s
  let t := linNB w "seq_attention.proj" n (3 * S) S y
  let part (o : Nat) : FloatArray := ⟨(Array.range (n * S)).map fun u =>
    let r := u / S
    let h := (u % S) / D
    t[r * 3 * S + h * 3 * D + o * D + u % D]!⟩
  let att := attend n H D (part 0) (part 1) (part 2) (Float.pow D.toFloat (-0.5)) (fun h a b => bias[(a * n + b) * H + h]!)
  let gated := zipArr (· * ·) (Bert.mapArr sigmoid (Dit.lin w "seq_attention.g_proj" n S S y)) att
  let mut s := ProofFormer.AD.addArr s (Dit.lin w "seq_attention.o_proj" n S S gated)
  s := residueMlp w "mlp_seq" n S s
  -- The residue state into the pair state: `[q_j k_i, q_j − k_i]`.
  let p := Dit.lin w "sequence_to_pair.proj" n C S (ln w "sequence_to_pair.layernorm" n S s)
  let half := C / 2
  let pq : FloatArray := ⟨(Array.range (P * C)).map fun u =>
    let r := u / C
    let i := r / n
    let j := r % n
    let e := u % C
    let qv := p[j * C + e % half]!
    let kv := p[i * C + half + e % half]!
    if e < half then qv * kv else qv - kv⟩
  let mut z := ProofFormer.AD.addArr z (Dit.lin w "sequence_to_pair.o_proj" P C C pq)
  z := ProofFormer.AD.addArr z (triMul w "tri_mul_out" n C true z)
  z := ProofFormer.AD.addArr z (triMul w "tri_mul_in" n C false z)
  z := ProofFormer.AD.addArr z (triAtt w "tri_att_start" c n true z)
  z := ProofFormer.AD.addArr z (triAtt w "tri_att_end" c n false z)
  z := residueMlp w "mlp_pair" P C z
  return (s, z)

/-- Every weight `block` reads, with its shape. -/
def Config.specs (c : Config) : Array (String × List Nat) := Id.run do
  let S := c.seqDim
  let C := c.pairDim
  let H := S / c.seqHead
  let Hp := C / c.pairHead
  let lnp (nm : String) (d : Nat) := #[(s!"{nm}.weight", [d]), (s!"{nm}.bias", [d])]
  let mut out := lnp "layernorm_1" S ++ lnp "sequence_to_pair.layernorm" S ++
    #[("sequence_to_pair.proj.weight", [C, S]), ("sequence_to_pair.proj.bias", [C]),
      ("sequence_to_pair.o_proj.weight", [C, C]), ("sequence_to_pair.o_proj.bias", [C])] ++
    lnp "pair_to_sequence.layernorm" C ++ #[("pair_to_sequence.linear.weight", [H, C]),
      ("seq_attention.proj.weight", [3 * S, S]), ("seq_attention.o_proj.weight", [S, S]), ("seq_attention.o_proj.bias", [S]),
      ("seq_attention.g_proj.weight", [S, S]), ("seq_attention.g_proj.bias", [S])]
  for nm in ["tri_mul_out", "tri_mul_in"] do
    for l in ["linear_a_p", "linear_a_g", "linear_b_p", "linear_b_g", "linear_g", "linear_z"] do
      out := out ++ #[(s!"{nm}.{l}.weight", [C, C]), (s!"{nm}.{l}.bias", [C])]
    out := out ++ lnp s!"{nm}.layer_norm_in" C ++ lnp s!"{nm}.layer_norm_out" C
  for nm in ["tri_att_start", "tri_att_end"] do
    out := out ++ lnp s!"{nm}.layer_norm" C ++ #[(s!"{nm}.linear.weight", [Hp, C]),
      (s!"{nm}.mha.linear_q.weight", [C, C]), (s!"{nm}.mha.linear_k.weight", [C, C]), (s!"{nm}.mha.linear_v.weight", [C, C]),
      (s!"{nm}.mha.linear_o.weight", [C, C]), (s!"{nm}.mha.linear_o.bias", [C]),
      (s!"{nm}.mha.linear_g.weight", [C, C]), (s!"{nm}.mha.linear_g.bias", [C])]
  for (nm, d) in [("mlp_seq", S), ("mlp_pair", C)] do
    out := out ++ lnp s!"{nm}.mlp.0" d ++ #[(s!"{nm}.mlp.1.weight", [4 * d, d]), (s!"{nm}.mlp.1.bias", [4 * d]),
      (s!"{nm}.mlp.3.weight", [d, 4 * d]), (s!"{nm}.mlp.3.bias", [d])]
  return out

end LMProof.Evoformer
