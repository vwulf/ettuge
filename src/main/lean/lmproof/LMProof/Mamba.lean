import LMProof.Kernels
import LMProof.Hf
import Std.Data.HashMap

/-!
# Mamba (Roadmap 6, A8)

A selective state-space model, as Hugging Face's `MambaForCausalLM` computes
it. Each layer is RMSNorm, then the mixer, then a residual. The mixer
projects each token to `x` and a gate `z` (`in_proj`); runs a causal
depthwise convolution of width 4 over `x` and SiLU; projects `x` to a step
size `Δ` (rank `R`, then `dt_proj` and softplus) and to input-dependent `B`
and `C` (`x_proj`); and runs, for every channel `c` and state `n`, the
recurrence

  `h_t = exp(Δ_t[c] · A[c, n]) · h_{t−1} + Δ_t[c] · B_t[n] · x_t[c]`

with `A = −exp(A_log)`. Its output is `y_t[c] = Σ_n C_t[n] · h_t[c, n] + D[c] · x_t[c]`,
gated by `SiLU(z)` and projected back (`out_proj`). The head is the
embedding (tied). There is no attention.

**The parallel scan equals the sequential recurrence, proved.** A step
`h ↦ a·h + b` is the pair `(a, b)`, and two steps compose to
`comb (a₁, b₁) (a₂, b₂) = (a₁a₂, a₂b₁ + b₂)`, which is associative
(`comb_assoc`). `scanDC` scans the two halves of the sequence independently
(in parallel, on hardware) and composes the left half's total onto the
right half's prefixes. `scanDC_states` proves that its prefixes, applied to
the starting state, are exactly the states of the step-by-step recurrence
(`seqScan`), over any commutative semiring (`Lean.Grind.CommSemiring`, core
Lean). On `Float` the regrouping changes the rounding, so there it is tested
(`lmproof-mamba`: within 1e-15 of the sequential scan, whole model included).
`stepDecode` runs the model token by token with only the convolution window
and the `d_inner × N` state, Mamba's constant-memory decoding, and is checked
bit for bit against the whole-sequence forward.
-/

namespace LMProof.Mamba

open LMProof.Model

/-! ## The parallel scan equals the recurrence, proved -/

section Defs

variable {α : Type} [Add α] [Mul α] [OfNat α 0] [OfNat α 1]

/-- A step `h ↦ a·h + b` of the recurrence, as the pair `(a, b)`. -/
def apply (e : α × α) (h : α) : α := e.1 * h + e.2

/-- `x` then `y`, composed: `(a₁a₂, a₂b₁ + b₂)`. -/
def comb (x y : α × α) : α × α := (x.1 * y.1, y.1 * x.2 + y.2)

/-- The recurrence run step by step from `h`: every state. -/
def seqScan (h : α) : List (α × α) → List α
  | [] => []
  | e :: es => apply e h :: seqScan (apply e h) es

/-- Every prefix composed onto `acc`, one after another. -/
def prefixesFrom (acc : α × α) : List (α × α) → List (α × α)
  | [] => []
  | e :: es => comb acc e :: prefixesFrom (comb acc e) es

/-- The inclusive scan of `comb`, sequentially. -/
def prefixes : List (α × α) → List (α × α)
  | [] => []
  | e :: es => e :: prefixesFrom e es

/-- The parallel (divide and conquer) scan: scan both halves independently,
then compose the left half's total onto every prefix of the right. -/
def scanDC : List (α × α) → List (α × α)
  | [] => []
  | [e] => [e]
  | a :: b :: t =>
    let k := (t.length + 2) / 2
    let pl := scanDC ((a :: b :: t).take k)
    let pr := scanDC ((a :: b :: t).drop k)
    pl ++ pr.map (comb (pl.getLastD (1, 0)))
termination_by l => l.length
decreasing_by all_goals simp only [List.length_take, List.length_drop, List.length_cons]; all_goals omega

end Defs

section Proofs

variable {α : Type} [Lean.Grind.CommSemiring α]

theorem apply_comb (x y : α × α) (h : α) : apply (comb x y) h = apply y (apply x h) := by
  simp only [apply, comb]; grind

theorem comb_assoc (x y z : α × α) : comb (comb x y) z = comb x (comb y z) := by
  simp only [comb, Prod.mk.injEq]; constructor <;> grind




theorem prefixesFrom_eq (acc : α × α) (l : List (α × α)) :
    prefixesFrom acc l = (prefixes l).map (comb acc) := by
  induction l generalizing acc with
  | nil => rfl
  | cons e es ih =>
    simp only [prefixesFrom, prefixes, List.map_cons, ih (comb acc e), ih e, List.map_map]
    congr 1
    apply List.map_congr_left
    intro x _
    simp [Function.comp, comb_assoc]


theorem prefixesFrom_append (acc : α × α) (A B : List (α × α)) :
    prefixesFrom acc (A ++ B) = prefixesFrom acc A ++ prefixesFrom (A.foldl comb acc) B := by
  induction A generalizing acc with
  | nil => rfl
  | cons e es ih => simp [prefixesFrom, ih]

theorem getLastD_prefixesFrom (acc d : α × α) (l : List (α × α)) :
    (acc :: prefixesFrom acc l).getLastD d = l.foldl comb acc := by
  induction l generalizing acc d with
  | nil => rfl
  | cons e es ih =>
    simp only [prefixesFrom, List.foldl_cons]
    rw [List.getLastD_cons, ih]

theorem prefixes_append (L R : List (α × α)) (hL : L ≠ []) :
    prefixes (L ++ R) = prefixes L ++ (prefixes R).map (comb ((prefixes L).getLastD (1, 0))) := by
  match L, hL with
  | e :: es, _ =>
    simp only [List.cons_append, prefixes, prefixesFrom_append, prefixesFrom_eq (es.foldl comb e) R,
      getLastD_prefixesFrom]

theorem scanDC_eq (l : List (α × α)) : scanDC l = prefixes l := by
  fun_induction scanDC l with
  | case1 => rfl
  | case2 e => rfl
  | case3 a b t k pl pr ihl ihr =>
    simp only [pl, pr] at ihl ihr ⊢
    rw [ihl, ihr]
    have hk : (a :: b :: t).take k ≠ [] := by simp [k]
    rw [← prefixes_append _ _ hk, List.take_append_drop]

/-- The states of the recurrence are the scan's prefixes applied to the start. -/
theorem seqScan_eq (h : α) (l : List (α × α)) : seqScan h l = (prefixes l).map (apply · h) := by
  induction l generalizing h with
  | nil => rfl
  | cons e es ih =>
    rw [seqScan, ih, prefixes, List.map_cons, prefixesFrom_eq, List.map_map]
    congr 1
    apply List.map_congr_left
    intro x _
    simp [Function.comp, apply_comb]

/-- **The parallel scan equals the sequential recurrence.** -/
theorem scanDC_states (h : α) (l : List (α × α)) : (scanDC l).map (apply · h) = seqScan h l := by
  rw [scanDC_eq, seqScan_eq]


end Proofs

/-- info: 'LMProof.Mamba.scanDC_states' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms scanDC_states

/-! ## The model -/

structure Config where
  vocab : Nat
  dModel : Nat
  nLayers : Nat
  dInner : Nat
  nState : Nat
  dtRank : Nat
  convK : Nat
  eps : Float
  deriving Repr

def softplus (x : Float) : Float := if x > 20 then x else Float.log (1 + Float.exp x)

def silu (x : Float) : Float := x * sigmoid x

/-- The scan to use for the recurrence: step by step, or `scanDC`. -/
inductive Scan where
  | seq | dc
  deriving BEq

/-- One channel-state's states over the sequence, from `0`. -/
def runScan (s : Scan) (steps : List (Float × Float)) : List Float :=
  match s with
  | .seq => seqScan 0 steps
  | .dc => (scanDC steps).map (apply · 0)

/-- The causal depthwise convolution of `x` (`n × di`) with `cw` (`di × K`) and
bias `cb`: `out[t, c] = cb[c] + Σ_k cw[c, k] · x[t + k + 1 − K, c]`, rows before
the first counting as zero. -/
def causalConv (n di K : Nat) (x cw cb : FloatArray) : FloatArray := Id.run do
  let mut out := FloatArray.emptyWithCapacity (n * di)
  for t in [0:n] do
    for ch in [0:di] do
      let mut acc := cb[ch]!
      for k in [0:K] do
        if t + k + 1 ≥ K then acc := acc + cw[ch * K + k]! * x[(t + k + 1 - K) * di + ch]!
      out := out.push acc
  return out

/-- The selective scan on `n` tokens: inputs `u` and step sizes `dt` (`n × di`),
`A_log` (`di × N`), `B` and `C` (`n × N`), skip `D` (`di`). For every channel and
state, the recurrence from zero by `scan`; returns `y + D ⊙ u` (`n × di`). -/
def selectiveScan (scan : Scan) (n di N : Nat) (u dt aLog B C D : FloatArray) : FloatArray := Id.run do
  let mut y : FloatArray := ⟨Array.replicate (n * di) 0⟩
  for ch in [0:di] do
    for s in [0:N] do
      let A := -Float.exp aLog[ch * N + s]!
      let steps := (List.range n).map fun t =>
        let d := dt[t * di + ch]!
        (Float.exp (d * A), d * B[t * N + s]! * u[t * di + ch]!)
      let hs := (runScan scan steps).toArray
      for t in [0:n] do
        y := y.set! (t * di + ch) (y[t * di + ch]! + hs[t]! * C[t * N + s]!)
  return ⟨(Array.range (n * di)).map fun i => y[i]! + D[i % di]! * u[i]!⟩

/-- Columns `c₀ … c₀ + k − 1` of a `rows × w` matrix. -/
def cols (rows w c₀ k : Nat) (x : FloatArray) : FloatArray :=
  ⟨(Array.range (rows * k)).map fun i => x[(i / k) * w + c₀ + i % k]!⟩

/-- The mixer on `n` tokens (`n × d`, already normalised): `n × d`. -/
def mixer (c : Config) (w : String → FloatArray) (p : String) (n : Nat) (x : FloatArray) (scan : Scan) :
    FloatArray :=
  let di := c.dInner
  let N := c.nState
  let R := c.dtRank
  let xz := matNT n (2 * di) c.dModel x (w (p ++ "in_proj.weight"))
  let u : FloatArray := ⟨(causalConv n di c.convK (cols n (2 * di) 0 di xz) (w (p ++ "conv1d.weight"))
    (w (p ++ "conv1d.bias"))).data.map silu⟩
  let dbc := matNT n (R + 2 * N) di u (w (p ++ "x_proj.weight"))
  let dtW := matNT n di R (cols n (R + 2 * N) 0 R dbc) (w (p ++ "dt_proj.weight"))
  let dtB := w (p ++ "dt_proj.bias")
  let dt : FloatArray := ⟨(Array.range (n * di)).map fun i => softplus (dtW[i]! + dtB[i % di]!)⟩
  let y := selectiveScan scan n di N u dt (w (p ++ "A_log")) (cols n (R + 2 * N) R N dbc)
    (cols n (R + 2 * N) (R + N) N dbc) (w (p ++ "D"))
  let z := cols n (2 * di) di di xz
  let g : FloatArray := ⟨(Array.range (n * di)).map fun i => y[i]! * silu z[i]!⟩
  matNT n c.dModel di g (w (p ++ "out_proj.weight"))

/-- The last hidden states (after `norm_f`), `n × d`. -/
def hidden (c : Config) (w : String → FloatArray) (ids : Array Nat) (scan : Scan := .seq) : FloatArray := Id.run do
  let n := ids.size
  let d := c.dModel
  let mut x := embedRows d ids (w "backbone.embeddings.weight")
  for i in [0:c.nLayers] do
    let p := s!"backbone.layers.{i}."
    let h := (rmsnormRows c.eps n d x (w (p ++ "norm.weight"))).1
    x := ProofFormer.AD.addArr x (mixer c w (p ++ "mixer.") n h scan)
  return (rmsnormRows c.eps n d x (w "backbone.norm_f.weight")).1

/-- Logits, `n × vocab` (the head is the embedding). -/
def logits (c : Config) (w : String → FloatArray) (ids : Array Nat) (scan : Scan := .seq) : FloatArray :=
  matNT ids.size c.vocab c.dModel (hidden c w ids scan) (w "backbone.embeddings.weight")

/-! ## Decoding with a constant-size state -/

/-- Per layer: the last `convK − 1` inputs of the convolution (`(K−1) × dInner`)
and the `dInner × N` state. -/
structure State where
  conv : Array FloatArray
  ssm : Array FloatArray

def State.init (c : Config) : State :=
  { conv := Array.replicate c.nLayers ⟨Array.replicate ((c.convK - 1) * c.dInner) 0⟩,
    ssm := Array.replicate c.nLayers ⟨Array.replicate (c.dInner * c.nState) 0⟩ }

/-- One token through the mixer, updating that layer's state. -/
def mixerStep (c : Config) (w : String → FloatArray) (p : String) (x : FloatArray) (conv ssm : FloatArray) :
    FloatArray × FloatArray × FloatArray := Id.run do
  let di := c.dInner
  let N := c.nState
  let R := c.dtRank
  let K := c.convK
  let xz := matNT 1 (2 * di) c.dModel x (w (p ++ "in_proj.weight"))
  let cw := w (p ++ "conv1d.weight")
  let cb := w (p ++ "conv1d.bias")
  -- The window: the K − 1 stored inputs, then this one.
  let win := fun (k ch : Nat) => if k + 1 == K then xz[ch]! else conv[k * di + ch]!
  let mut u := FloatArray.emptyWithCapacity di
  for ch in [0:di] do
    let mut acc := cb[ch]!
    for k in [0:K] do acc := acc + cw[ch * K + k]! * win k ch
    u := u.push (silu acc)
  let mut conv' := FloatArray.emptyWithCapacity ((K - 1) * di)
  for k in [1:K] do
    for ch in [0:di] do conv' := conv'.push (win k ch)
  let dbc := matNT 1 (R + 2 * N) di u (w (p ++ "x_proj.weight"))
  let dtW := matNT 1 di R ⟨dbc.data.extract 0 R⟩ (w (p ++ "dt_proj.weight"))
  let dtB := w (p ++ "dt_proj.bias")
  let aLog := w (p ++ "A_log")
  let D := w (p ++ "D")
  let mut ssm' := ssm
  let mut g := FloatArray.emptyWithCapacity di
  for ch in [0:di] do
    let d := softplus (dtW[ch]! + dtB[ch]!)
    let mut y := 0.0
    for s in [0:N] do
      let A := -Float.exp aLog[ch * N + s]!
      let h := apply (Float.exp (d * A), d * dbc[R + s]! * u[ch]!) ssm[ch * N + s]!
      ssm' := ssm'.set! (ch * N + s) h
      y := y + h * dbc[R + N + s]!
    g := g.push ((y + D[ch]! * u[ch]!) * silu xz[di + ch]!)
  return (matNT 1 c.dModel di g (w (p ++ "out_proj.weight")), conv', ssm')

/-- One token's logits, and the state after it. -/
def step (c : Config) (w : String → FloatArray) (st : State) (id : Nat) : FloatArray × State := Id.run do
  let d := c.dModel
  let mut x := embedRows d #[id] (w "backbone.embeddings.weight")
  let mut st := st
  for i in [0:c.nLayers] do
    let p := s!"backbone.layers.{i}."
    let h := (rmsnormRows c.eps 1 d x (w (p ++ "norm.weight"))).1
    let (o, cv, sm) := mixerStep c w (p ++ "mixer.") h st.conv[i]! st.ssm[i]!
    x := ProofFormer.AD.addArr x o
    st := { conv := st.conv.set! i cv, ssm := st.ssm.set! i sm }
  let y := (rmsnormRows c.eps 1 d x (w "backbone.norm_f.weight")).1
  return (matNT 1 c.vocab d y (w "backbone.embeddings.weight"), st)

/-- The prompt's logits token by token (`n × vocab`), then `k` greedy tokens. -/
def stepDecode (c : Config) (w : String → FloatArray) (ids : Array Nat) (k : Nat) : FloatArray × Array Nat := Id.run do
  let mut st := State.init c
  let mut out := FloatArray.emptyWithCapacity (ids.size * c.vocab)
  let mut last := FloatArray.empty
  for t in ids do
    let (l, st') := step c w st t
    st := st'
    out := ⟨out.data ++ l.data⟩
    last := l
  let mut gen := #[]
  for _ in [0:k] do
    let mut best := 0
    for v in [0:c.vocab] do
      if last[v]! > last[best]! then best := v
    gen := gen.push best
    let (l, st') := step c w st best
    st := st'
    last := l
  return (out, gen)

/-- Every weight the model reads, with its shape. -/
def Config.specs (c : Config) : Array (String × List Nat) := Id.run do
  let di := c.dInner
  let mut out := #[("backbone.embeddings.weight", [c.vocab, c.dModel]), ("backbone.norm_f.weight", [c.dModel])]
  for i in [0:c.nLayers] do
    let p := s!"backbone.layers.{i}."
    out := out ++ #[(p ++ "norm.weight", [c.dModel]), (p ++ "mixer.A_log", [di, c.nState]), (p ++ "mixer.D", [di]),
      (p ++ "mixer.conv1d.weight", [di, 1, c.convK]), (p ++ "mixer.conv1d.bias", [di]),
      (p ++ "mixer.dt_proj.weight", [di, c.dtRank]), (p ++ "mixer.dt_proj.bias", [di]),
      (p ++ "mixer.in_proj.weight", [2 * di, c.dModel]), (p ++ "mixer.out_proj.weight", [c.dModel, di]),
      (p ++ "mixer.x_proj.weight", [c.dtRank + 2 * c.nState, di])]
  return out

open Lean (Json)

/-- A Mamba `config.json` (`model_type` `mamba`, RMSNorm, SiLU, conv bias, no projection biases). -/
def config (j : Json) : Except String Config := do
  let nat (k : String) : Except String Nat := (j.getObjVal? k >>= Json.getNat?).mapError (s!"{k}: " ++ ·)
  let bool (k : String) : Option Bool := (j.getObjVal? k >>= Json.getBool?).toOption
  if (j.getObjVal? "model_type" >>= Json.getStr?).toOption != some "mamba" then throw "expected model_type mamba"
  if bool "use_bias" == some true then throw "projection biases are not supported"
  if bool "use_conv_bias" == some false then throw "a convolution without bias is not supported"
  if bool "rms_norm" == some false then throw "only RMSNorm"
  let eps := ((j.getObjVal? "layer_norm_epsilon" >>= Json.getNum?).toOption.map (·.toFloat)).getD 1e-5
  let vocab ← nat "vocab_size"
  let dModel ← nat "hidden_size"
  let nLayers ← nat "num_hidden_layers"
  let dInner ← nat "intermediate_size"
  let nState ← nat "state_size"
  let dtRank ← nat "time_step_rank"
  let convK ← nat "conv_kernel"
  return { vocab, dModel, nLayers, dInner, nState, dtRank, convK, eps }

def loadConfig (path : System.FilePath) : IO Config := do
  match Json.parse (← IO.FS.readFile path) >>= config with
  | .ok c => return c
  | .error e => throw (IO.userError s!"{path}: {e}")

end LMProof.Mamba
