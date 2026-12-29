import LMProof.HfJson
import LMProof.Kernels
import LMProof.Moe
import LMProof.Compose

/-!
# Multi-head latent attention (Roadmap 6, A4)

DeepSeek's MLA: keys and values are not projected from the hidden state
directly but from a small latent `cⱼ = norm(W_DKV hⱼ)` (`kv_lora_rank` wide),
`kⱼ = W_UK cⱼ` and `vⱼ = W_UV cⱼ` per head, plus one RoPE key `krⱼ` shared by
every head. Decoding caches only `cⱼ` and `krⱼ`.

**Absorption.** Because `q · (W_UK c) = (q W_UK) · c` and
`W_UV (Σ pⱼ cⱼ) = Σ pⱼ (W_UV cⱼ)`, a head can fold `W_UK` into its query,
attend over the latents themselves and apply `W_UV` once to the weighted
latent, never forming the per-head keys and values. `headAbsorbed_eq` proves
the two forms equal for one head, any query, any latents and RoPE keys, and
any map from scores to attention weights (softmax, with or without the causal
mask), over any commutative semiring (`Lean.Grind.CommSemiring`): the
property Roadmap 6 names for A4. `Float` is not one (its addition does not
associate), so on `Float` the two forms are tested (`lmproof-mla`: about 1e-15
apart on random layers and the checkpoint).

**The decoder** (`logits`) is DeepSeek-V3's as Hugging Face's
`DeepseekV3ForCausalLM` computes it: the query through its own low rank
(`q_a_proj`, RMSNorm, `q_b_proj`) when `q_lora_rank` is set; the latent and
shared RoPE key from `kv_a_proj_with_mqa`; RoPE on interleaved pairs with
YaRN's frequencies and attention factor; the softmax scale `1/√(nope + rope)`
times YaRN's `mscale²`; dense SwiGLU MLPs in the first `first_k_dense_replace`
layers, then DeepSeek's MoE (`routeDs`: sigmoid scores, the correction bias
for choosing only, the best `topk_group` of `n_group` groups by their top-two
sum, the top `k` experts in those, weights renormalised and scaled, plus the
shared experts), dispatched by `Moe.dispatch`.
-/

namespace LMProof.Mla

open LMProof.Model
open ProofFormer.Buffer (tabulate rows sumTo)

/-! ## Absorption, proved -/

section Proofs
variable {α : Type} [Lean.Grind.CommSemiring α]


def dot : List α → List α → α
  | a :: as, b :: bs => a * b + dot as bs
  | _, _ => 0

def matVec (W : List (List α)) (c : List α) : List α := W.map (dot · c)

def addV (a b : List α) : List α := List.zipWith (· + ·) a b
def smulV (k : α) (v : List α) : List α := v.map (k * ·)
def zerosV (n : Nat) : List α := List.replicate n 0

def vecMat : List α → List (List α) → List α → List α
  | q :: qs, w :: ws, acc => vecMat qs ws (addV acc (smulV q w))
  | _, _, acc => acc

def wsum : List α → List (List α) → List α → List α
  | p :: ps, v :: vs, acc => wsum ps vs (addV acc (smulV p v))
  | _, _, acc => acc

theorem dot_addV (a b c : List α) (h1 : a.length = c.length) (h2 : b.length = c.length) :
    dot (addV a b) c = dot a c + dot b c := by
  induction c generalizing a b with
  | nil => cases a <;> cases b <;> simp_all [dot, addV] <;> grind
  | cons z zs ih =>
    cases a <;> cases b <;> simp_all [dot, addV] <;> grind

theorem dot_smulV (k : α) (w c : List α) : dot (smulV k w) c = k * dot w c := by
  induction w generalizing c with
  | nil => simp [dot, smulV]; grind
  | cons x xs ih => cases c <;> simp_all [dot, smulV] <;> grind

theorem dot_zeros (n : Nat) (c : List α) : dot (zerosV n) c = 0 := by
  induction n generalizing c with
  | zero => simp [dot, zerosV]
  | succ n ih => cases c <;> simp_all [dot, zerosV, List.replicate_succ] <;> grind

theorem length_addV (a b : List α) : (addV a b).length = min a.length b.length := by simp [addV]
theorem length_smulV (k : α) (v : List α) : (smulV k v).length = v.length := by simp [smulV]

/-- Absorbing `W` into the query: `q · (W c) = (qᵀ W) · c`. -/
theorem dot_matVec (q acc c : List α) (W : List (List α))
    (hW : ∀ w ∈ W, w.length = c.length) (hq : q.length = W.length) (ha : acc.length = c.length) :
    dot acc c + dot q (matVec W c) = dot (vecMat q W acc) c := by
  induction q generalizing W acc with
  | nil => cases W <;> simp_all [dot, vecMat] <;> grind
  | cons x xs ih =>
    cases W with
    | nil => simp at hq
    | cons w ws =>
      simp only [vecMat, matVec, List.map_cons, dot]
      have hw := hW w (by simp)
      rw [← ih (addV acc (smulV x w)) ws (fun v hv => hW v (by simp [hv])) (by simpa using hq)
        (by simp [length_addV, length_smulV, ha, hw])]
      rw [dot_addV _ _ _ ha (by simp [length_smulV, hw]), dot_smulV]
      simp only [matVec]; grind


theorem dot_addV_right (w a b : List α) (h1 : a.length = w.length) (h2 : b.length = w.length) :
    dot w (addV a b) = dot w a + dot w b := by
  induction w generalizing a b with
  | nil => cases a <;> cases b <;> simp_all [dot] <;> grind
  | cons z zs ih => cases a <;> cases b <;> simp_all [dot, addV] <;> grind

theorem dot_smulV_right (k : α) (w c : List α) : dot w (smulV k c) = k * dot w c := by
  induction w generalizing c with
  | nil => simp [dot]; grind
  | cons x xs ih => cases c <;> simp_all [dot, smulV] <;> grind

theorem addV_cons (a b : α) (as bs : List α) : addV (a :: as) (b :: bs) = (a + b) :: addV as bs := rfl

theorem matVec_addV (W : List (List α)) (a b : List α) (hW : ∀ w ∈ W, w.length = a.length)
    (hb : b.length = a.length) : matVec W (addV a b) = addV (matVec W a) (matVec W b) := by
  induction W with
  | nil => rfl
  | cons w ws ih =>
    have hw := hW w (by simp)
    show dot w (addV a b) :: matVec ws (addV a b) = addV (dot w a :: matVec ws a) (dot w b :: matVec ws b)
    rw [addV_cons, dot_addV_right w a b hw.symm (by rw [hb]; exact hw.symm),
      ih (fun v hv => hW v (by simp [hv]))]

theorem matVec_smulV (W : List (List α)) (k : α) (c : List α) :
    matVec W (smulV k c) = smulV k (matVec W c) := by
  unfold matVec
  conv => rhs; unfold smulV
  rw [List.map_map]
  apply List.map_congr_left
  intro w _
  exact dot_smulV_right k w c

/-- Absorbing `W` into the output: `W (Σ pⱼ cⱼ) = Σ pⱼ (W cⱼ)`. -/
theorem matVec_wsum (W : List (List α)) (p : List α) (cs : List (List α)) (acc : List α)
    (hc : ∀ c ∈ cs, c.length = acc.length) (hW : ∀ w ∈ W, w.length = acc.length) :
    matVec W (wsum p cs acc) = wsum p (cs.map (matVec W)) (matVec W acc) := by
  induction p generalizing cs acc with
  | nil => cases cs <;> simp [wsum]
  | cons x xs ih =>
    cases cs with
    | nil => simp [wsum]
    | cons c cs =>
      simp only [wsum, List.map_cons]
      have hcl := hc c (by simp)
      have hl : (addV acc (smulV x c)).length = acc.length := by
        simp [length_addV, length_smulV, hcl]
      rw [ih cs _ (fun v hv => by rw [hl]; exact hc v (by simp [hv])) (fun w hw => by rw [hl]; exact hW w hw)]
      rw [matVec_addV W acc _ hW (by simp [length_smulV, hcl]), matVec_smulV]

theorem zipWith_congr {β γ δ : Type} (f g : β → γ → δ) (xs : List β) (ys : List γ)
    (h : ∀ x ∈ xs, ∀ y, f x y = g x y) : List.zipWith f xs ys = List.zipWith g xs ys := by
  induction xs generalizing ys with
  | nil => rfl
  | cons x xs ih =>
    cases ys with
    | nil => rfl
    | cons y ys =>
      simp only [List.zipWith_cons_cons]
      rw [h x (by simp) y, ih ys (fun x' hx' => h x' (by simp [hx']))]

/-- One head of attention over keys `W_UK cⱼ ++ krⱼ` and values `W_UV cⱼ`, with
any map `weights` from scores to attention weights (softmax, masked or not). -/
def headExpanded (weights : List α → List α) (Wuk Wuv : List (List α)) (qn qr : List α)
    (cs krs : List (List α)) : List α :=
  let s := List.zipWith (fun c kr => dot qn (matVec Wuk c) + dot qr kr) cs krs
  wsum (weights s) (cs.map (matVec Wuv)) (zerosV Wuv.length)

/-- The same head absorbed: the query folded through `W_UK`, attention over the
latents `cⱼ` themselves, and `W_UV` applied once to the weighted latent. -/
def headAbsorbed (weights : List α → List α) (Wuk Wuv : List (List α)) (qn qr : List α)
    (cs krs : List (List α)) (dc : Nat) : List α :=
  let qa := vecMat qn Wuk (zerosV dc)
  let s := List.zipWith (fun c kr => dot qa c + dot qr kr) cs krs
  matVec Wuv (wsum (weights s) cs (zerosV dc))

theorem dot_zeros_right (w : List α) (n : Nat) : dot w (zerosV n) = 0 := by
  induction w generalizing n with
  | nil => rfl
  | cons x xs ih =>
    cases n with
    | zero => rfl
    | succ n => show x * 0 + dot xs (zerosV n) = 0; rw [ih]; grind

theorem matVec_zeros (W : List (List α)) (n : Nat) : matVec W (zerosV n) = zerosV W.length := by
  induction W with
  | nil => rfl
  | cons w ws ih =>
    show dot w (zerosV n) :: matVec ws (zerosV n) = zerosV (ws.length + 1)
    rw [dot_zeros_right, ih]; rfl

/-- **MLA's absorption**: attention with `W_UK` folded into the query and `W_UV`
applied after the weighted sum over latents equals attention over the
decompressed keys and values. -/
theorem headAbsorbed_eq (weights : List α → List α) (Wuk Wuv : List (List α)) (qn qr : List α)
    (cs krs : List (List α)) (dc : Nat)
    (hc : ∀ c ∈ cs, c.length = dc) (hk : ∀ w ∈ Wuk, w.length = dc) (hv : ∀ w ∈ Wuv, w.length = dc)
    (hq : qn.length = Wuk.length) :
    headAbsorbed weights Wuk Wuv qn qr cs krs dc = headExpanded weights Wuk Wuv qn qr cs krs := by
  have hz : (zerosV dc : List α).length = dc := by simp [zerosV]
  have hs : List.zipWith (fun c kr => dot (vecMat qn Wuk (zerosV dc)) c + dot qr kr) cs krs =
      List.zipWith (fun c kr => dot qn (matVec Wuk c) + dot qr kr) cs krs := by
    apply zipWith_congr
    intro c hcm kr
    have := dot_matVec qn (zerosV dc) c Wuk (fun w hw => by rw [hk w hw, hc c hcm]) hq
      (by rw [hz, hc c hcm])
    rw [dot_zeros] at this
    rw [← this]; grind
  unfold headAbsorbed headExpanded
  simp only []
  rw [hs, matVec_wsum Wuv _ cs (zerosV dc) (fun c h => by rw [hz]; exact hc c h)
    (fun w h => by rw [hz]; exact hv w h), matVec_zeros]

/-- A head of latent attention, as functions of a row: its latent (`W_DKV`, then a
norm), the content part `qn` of its query, the positional parts of query and key
(which also see the row's place), and `W_UK` and `W_UV` that decompress a latent. -/
structure Head (α : Type) where
  latent : List α → List α
  qn : List α → List α
  Wuk : List (List α)
  Wuv : List (List α)
  qr : Nat → List α → List α
  kr : Nat → List α → List α

/-- The widths fit: latents have width `dc`, which `W_UK` and `W_UV` take, and the
query is as wide as a decompressed key. -/
structure Head.Fits (dc : Nat) (h : Head α) : Prop where
  latent : ∀ x, (h.latent x).length = dc
  q : ∀ x, (h.qn x).length = h.Wuk.length
  uk : ∀ w ∈ h.Wuk, w.length = dc
  uv : ∀ w ∈ h.Wuv, w.length = dc

/-- The head at row `t` (`x`) over the rows `ctx`, on decompressed keys and values. -/
def Head.expanded (weights : List α → List α) (h : Head α) (ctx : List (List α)) (t : Nat) (x : List α) : List α :=
  headExpanded weights h.Wuk h.Wuv (h.qn x) (h.qr t x) (ctx.map h.latent) (ctx.mapIdx h.kr)

/-- The same head on the latents themselves, of width `dc`. -/
def Head.absorbed (weights : List α → List α) (dc : Nat) (h : Head α) (ctx : List (List α)) (t : Nat)
    (x : List α) : List α :=
  headAbsorbed weights h.Wuk h.Wuv (h.qn x) (h.qr t x) (ctx.map h.latent) (ctx.mapIdx h.kr) dc

/-- A layer: its heads, the rows that row `t` sees (the earlier ones, for a decoder),
and what becomes of the row and its heads' outputs (projection, residual, norm, MLP). -/
structure Layer (α : Type) where
  heads : List (Head α)
  sees : Nat → List (List α) → List (List α)
  out : List α → List (List α) → List α

/-- A layer on all rows, its heads run by `head`. -/
def Layer.run (head : Head α → List (List α) → Nat → List α → List α) (l : Layer α) (xs : List (List α)) :
    List (List α) :=
  xs.mapIdx fun t x => l.out x (l.heads.map fun h => head h (l.sees t xs) t x)

/-- **A whole network, of any depth, is the same function absorbed**, so it may cache
the latents only. -/
theorem net_absorbed_eq (weights : List α → List α) (dc : Nat) (layers : List (Layer α))
    (hf : ∀ l ∈ layers, ∀ h ∈ l.heads, h.Fits dc) (xs : List (List α)) :
    Compose.stack (Layer.run (Head.absorbed weights dc)) layers xs =
      Compose.stack (Layer.run (Head.expanded weights)) layers xs := by
  refine Compose.stack_swap (fun _ => True) _ _ layers (fun l hl xs _ => ⟨?_, trivial⟩) xs trivial
  unfold Layer.run
  congr 1
  funext t x
  congr 1
  apply List.map_congr_left
  intro h hh
  have f := hf l hl h hh
  refine headAbsorbed_eq _ _ _ _ _ _ _ _ (fun c hc => ?_) f.uk f.uv (f.q x)
  obtain ⟨y, _, rfl⟩ := List.mem_map.mp hc
  exact f.latent y

end Proofs

/-- info: 'LMProof.Mla.headAbsorbed_eq' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms headAbsorbed_eq

/-! ## Configuration -/

/-- YaRN's RoPE scaling (`rope_scaling` of type `yarn`). -/
structure Yarn where
  factor : Float
  betaFast : Float := 32
  betaSlow : Float := 1
  mscale : Float := 0
  mscaleAllDim : Float := 0
  origMax : Nat
  deriving Repr

/-- `0.1 · m · ln s + 1`, or `1` for `s ≤ 1` (YaRN's eq. 21). -/
def yarnMscale (s : Float) (m : Float := 1) : Float := if s ≤ 1 then 1 else 0.1 * m * Float.log s + 1

structure Config where
  vocab : Nat
  dModel : Nat
  nLayers : Nat
  nHeads : Nat
  qLora : Option Nat
  kvLora : Nat
  nope : Nat
  rope : Nat
  vDim : Nat
  ffn : Nat
  eps : Float
  ropeTheta : Float
  yarn : Option Yarn
  interleave : Bool
  firstDense : Nat
  experts : Nat
  topK : Nat
  nGroup : Nat
  topKGroup : Nat
  moeFfn : Nat
  nShared : Nat
  routedScale : Float
  normTopK : Bool
  deriving Repr

def Config.qkDim (c : Config) : Nat := c.nope + c.rope

/-- The RoPE inverse frequencies (YaRN's blend of interpolated and extrapolated
ones, by a linear ramp over the correction range) and the factor on `cos`/`sin`. -/
def Config.ropeFreqs (c : Config) : Array Float × Float := Id.run do
  let dim := c.rope
  let base := c.ropeTheta
  let pos := (Array.range (dim / 2)).map fun i => Float.pow base ((2 * i).toFloat / dim.toFloat)
  match c.yarn with
  | none => return (pos.map (1 / ·), 1)
  | some y =>
    let att := if y.mscale != 0 && y.mscaleAllDim != 0 then
      yarnMscale y.factor y.mscale / yarnMscale y.factor y.mscaleAllDim else yarnMscale y.factor
    let corr (rot : Float) := (dim.toFloat * Float.log (y.origMax.toFloat / (rot * 2 * 3.141592653589793)))
      / (2 * Float.log base)
    let low := max (corr y.betaFast).floor 0
    let high0 := min (corr y.betaSlow).ceil (dim - 1).toFloat
    let high := if low == high0 then high0 + 0.001 else high0
    let inv := (Array.range (dim / 2)).map fun (i : Nat) =>
      let r : Float := min (max ((i.toFloat - low) / (high - low)) 0) 1
      let ef : Float := 1 - r
      let pi : Float := pos[i]!
      ((1 : Float) / (y.factor * pi)) * ((1 : Float) - ef) + ((1 : Float) / pi) * ef
    return (inv, att)

/-- The softmax scale: `1/√(nope + rope)`, times YaRN's `mscale(factor, mscale_all_dim)²`. -/
def Config.scale (c : Config) : Float :=
  let s := 1 / Float.sqrt c.qkDim.toFloat
  match c.yarn with
  | some y => if y.mscaleAllDim != 0 then let m := yarnMscale y.factor y.mscaleAllDim; s * m * m else s
  | none => s

/-- `cos` and `sin` (times the attention factor) by position and pair, for the
positions `p₀ … p₀ + n - 1`. -/
def Config.ropeTablesFrom (c : Config) (p₀ n : Nat) : FloatArray × FloatArray :=
  let (inv, att) := c.ropeFreqs
  let angle := fun p i => (p₀ + p).toFloat * inv[i]!
  (tabulate n (c.rope / 2) fun p i => Float.cos (angle p i) * att,
   tabulate n (c.rope / 2) fun p i => Float.sin (angle p i) * att)

/-- The tables for positions `0 … n - 1`. -/
def Config.ropeTables (c : Config) (n : Nat) : FloatArray × FloatArray := c.ropeTablesFrom 0 n

/-! ## Attention -/

/-- Numbers in a token's compressed row: its latent and the shared RoPE key. -/
def Config.keyDim (c : Config) : Nat := c.kvLora + c.rope

/-- Entry `i` of the `rope`-wide slice of `x` at `off`, rotated by row `p` of the
tables. Interleaved (DeepSeek): pairs `(x₂ᵢ, x₂ᵢ₊₁)`, written out as Hugging Face does,
all the first components then all the second; otherwise Llama's halves. -/
@[inline] def rotAt (c : Config) (tbl : FloatArray × FloatArray) (p : Nat) (x : FloatArray) (off i : Nat) : Float :=
  let half := c.rope / 2
  let cos := fun j => tbl.1[p * half + j]!
  let sin := fun j => tbl.2[p * half + j]!
  let fst := fun j => if c.interleave then x[off + 2 * j]! else x[off + j]!
  let snd := fun j => if c.interleave then x[off + (2 * j + 1)]! else x[off + (half + j)]!
  if i < half then fst i * cos i - snd i * sin i
  else if i < half + half then snd (i - half) * cos (i - half) + fst (i - half) * sin (i - half)
  else 0

/-- One layer's attention weights. -/
structure Attn where
  qa : Option (FloatArray × FloatArray)  -- `q_a_proj`, `q_a_layernorm`
  q : FloatArray                         -- `q_b_proj` (or `q_proj`)
  kva : FloatArray                       -- `kv_a_proj_with_mqa`
  kvNorm : FloatArray                    -- `kv_a_layernorm`
  kvb : FloatArray                       -- `kv_b_proj`
  o : FloatArray                         -- `o_proj`

/-- The queries, `rows × heads · (nope + rope)`, with RoPE applied; row `r` is at row
`r % n` of the tables. -/
def queries (c : Config) (A : Attn) (tbl : FloatArray × FloatArray) (n rows : Nat) (h : FloatArray) : FloatArray :=
  let qw := c.nHeads * c.qkDim
  let q0 := match A.qa, c.qLora with
    | some (wa, na), some r => matNT rows qw r (rmsnormRows c.eps rows r (matNT rows r c.dModel h wa) na).1 A.q
    | _, _ => matNT rows qw c.dModel h A.q
  tabulate rows qw fun r k =>
    if k % c.qkDim < c.nope then q0[r * qw + k]!
    else rotAt c tbl (r % n) q0 (r * qw + (k / c.qkDim * c.qkDim + c.nope)) (k % c.qkDim - c.nope)

/-- Each row compressed, `rows × (kvLora + rope)`: its normed latent and then its
rotated shared key. This is all that attention needs of a past token. -/
def compress (c : Config) (A : Attn) (tbl : FloatArray × FloatArray) (n rows : Nat) (h : FloatArray) : FloatArray :=
  let ckv := matNT rows c.keyDim c.dModel h A.kva
  let lat := (rmsnormRows c.eps rows c.kvLora
    (tabulate rows c.kvLora fun r i => ckv[r * c.keyDim + i]!) A.kvNorm).1
  tabulate rows c.keyDim fun r k =>
    if k < c.kvLora then lat[r * c.kvLora + k]!
    else rotAt c tbl (r % n) ckv (r * c.keyDim + c.kvLora) (k - c.kvLora)

/-- Softmax of `len` scores in place, as `Kernels.attendHead` (subtract the max). -/
def softmaxN (s : FloatArray) : FloatArray := Id.run do
  let mut mx := -1.0e300
  for v in s do if v > mx then mx := v
  let mut e := FloatArray.emptyWithCapacity s.size
  let mut z := 0.0
  for v in s do
    let x := Float.exp (v - mx)
    e := e.push x
    z := z + x
  let mut out := FloatArray.emptyWithCapacity e.size
  for v in e do out := out.push (v / z)
  return out

/-- Causal MLA as Hugging Face computes it: decompress every key and value,
`kᵢ = [W_UK cᵢ, krᵢ]`, `vᵢ = W_UV cᵢ`, then ordinary attention. `K` has the compressed
rows `[cᵢ, krᵢ]`. Returns `rows × heads · vDim`. -/
def attendExpanded (c : Config) (A : Attn) (batch n : Nat) (q K : FloatArray) : FloatArray := Id.run do
  let rows := batch * n
  let kw := c.keyDim
  let lat := tabulate rows c.kvLora fun r m => K[r * kw + m]!
  let H := c.nHeads
  let bw := c.nope + c.vDim
  let kv := matNT rows (H * bw) c.kvLora lat A.kvb
  let mut out := zeros (rows * H * c.vDim)
  for b in [0:batch] do
    for hh in [0:H] do
      for i in [0:n] do
        let qr := (b * n + i) * H * c.qkDim + hh * c.qkDim
        let mut s := FloatArray.emptyWithCapacity (i + 1)
        for j in [0:i + 1] do
          let kj := (b * n + j) * H * bw + hh * bw
          let mut acc := 0.0
          for l in [0:c.nope] do acc := acc + q[qr + l]! * kv[kj + l]!
          for l in [0:c.rope] do acc := acc + q[qr + c.nope + l]! * K[(b * n + j) * kw + c.kvLora + l]!
          s := s.push (acc * c.scale)
        let p := softmaxN s
        let o := ((b * n + i) * H + hh) * c.vDim
        for j in [0:i + 1] do
          let vj := (b * n + j) * H * bw + hh * bw + c.nope
          for l in [0:c.vDim] do out := out.set! (o + l) (out[o + l]! + p[j]! * kv[vj + l]!)
  return out

/-- Each head's query on the compressed rows: `[qnₕ W_UKₕ, qrₕ]`, `rows × heads · keyDim`. -/
def absorbQ (c : Config) (A : Attn) (rows : Nat) (q : FloatArray) : FloatArray :=
  let kw := c.keyDim
  let bw := c.nope + c.vDim
  tabulate rows (c.nHeads * kw) fun r k =>
    let entry := fun l => q[r * (c.nHeads * c.qkDim) + (k / kw * c.qkDim + l)]!
    if k % kw < c.kvLora then
      sumTo c.nope fun l => entry l * A.kvb[(k / kw * bw + l) * c.kvLora + k % kw]!
    else entry (c.nope + (k % kw - c.kvLora))

/-- One head's query `Q[qi …]` over `len` compressed rows of `K` from `row₀`: the weighted
latent. The scores take the whole row, and the sum only its latent. -/
def attendLatent (c : Config) (Q : FloatArray) (qi : Nat) (K : FloatArray) (row₀ len : Nat) : FloatArray :=
  attnMix (attnWeights Q qi K row₀ c.keyDim 0 len len c.keyDim c.scale) 0 K row₀ c.keyDim 0 len c.kvLora

/-- Each head's weighted latent through its `W_UV`: `rows × heads · vDim`. -/
def expandV (c : Config) (A : Attn) (rows : Nat) (o : FloatArray) : FloatArray :=
  tabulate rows (c.nHeads * c.vDim) fun r k =>
    sumTo c.kvLora fun m =>
      A.kvb[(k / c.vDim * (c.nope + c.vDim) + c.nope + k % c.vDim) * c.kvLora + m]! *
        o[r * (c.nHeads * c.kvLora) + (k / c.vDim * c.kvLora + m)]!

/-- The same attention absorbed: per head, the query folded through `W_UK`, attention over
the compressed rows themselves, then `W_UV` once. That is multi-query attention: every
head reads the same rows. -/
def attendAbsorbed (c : Config) (A : Attn) (batch n : Nat) (q K : FloatArray) : FloatArray :=
  let H := c.nHeads
  let Q := absorbQ c A (batch * n) q
  expandV c A (batch * n) <| rows (batch * n * H) c.kvLora fun k =>
    attendLatent c Q (k * c.keyDim) K (k / H / n * n) (k / H % n + 1)

/-! ## DeepSeek's MoE routing -/

/-- Indices of the `k` largest of `v`, largest first, lower index on a tie. -/
def topIdx (v : Array Float) (k : Nat) : Array Nat := (Moe.topK v k).toArray.map (·.1)

/-- Row `r`'s experts and weights (Hugging Face's `DeepseekV3TopkRouter`):
`sigmoid` scores; the scores plus `bias` choose: each group's score is the sum
of its top two, the best `topKGroup` groups stay; the top `k` experts in them;
their *unbiased* scores, divided by their sum (plus `1e-20`) if `normTopK`,
times `routedScale`. -/
def routeDs (c : Config) (bias logits : FloatArray) (r : Nat) : List (Nat × Float) := Id.run do
  let E := c.experts
  let per := E / c.nGroup
  let scores := (Array.range E).map fun e => sigmoid logits[r * E + e]!
  let choice := (Array.range E).map fun e => scores[e]! + bias[e]!
  let gs := (Array.range c.nGroup).map fun g =>
    (Moe.topK (choice.extract (g * per) ((g + 1) * per)) 2).foldl (fun a (_, v) => a + v) 0
  let keep := topIdx gs c.topKGroup
  let masked := (Array.range E).map fun e => if keep.contains (e / per) then choice[e]! else -(1.0 / 0.0)
  let sel := ((topIdx masked c.topK).qsort (· < ·)).toList
  let s := sel.foldl (fun a e => a + scores[e]!) 0
  let den := if c.normTopK then s + 1e-20 else 1
  return sel.map fun e => (e, scores[e]! / den * c.routedScale)

/-! ## The decoder -/

def layerPrefix (i : Nat) : String := s!"model.layers.{i}."

/-- A SwiGLU MLP on `rows` rows. -/
def mlp (rows d f : Nat) (g u dn h : FloatArray) : FloatArray :=
  matNT rows d f (swigluArr (matNT rows f d h g) (matNT rows f d h u)) dn

/-- A weight of expert `j`: `gate`, `up` or `down`. -/
def expertW (w : String → FloatArray) (p : String) (j : Nat) (name : String) : FloatArray :=
  w (p ++ s!"mlp.experts.{j}.{name}_proj.weight")

/-- What the routed experts give each row, by `Moe.dispatch`; `logits` are the router's. -/
def routedRows (c : Config) (w : String → FloatArray) (p : String) (rows : Nat) (h logits : FloatArray) :
    Array FloatArray :=
  let x := Moe.rowsOf c.dModel rows h
  Moe.dispatch Moe.addRow Moe.scaleRow c.experts
    ((Array.range rows).map (routeDs c (w (p ++ "mlp.gate.e_score_correction_bias")) logits))
    (fun j rs => Moe.expertRows c.dModel c.moeFfn (expertW w p j "gate") (expertW w p j "up") (expertW w p j "down") x rs)
    (Array.replicate rows (zeros c.dModel))

/-- An MoE layer: the routed experts plus the shared experts. Returns the output and the
router logits. -/
def moe (c : Config) (w : String → FloatArray) (p : String) (rows : Nat) (h : FloatArray) :
    FloatArray × FloatArray :=
  let logits := matNT rows c.experts c.dModel h (w (p ++ "mlp.gate.weight"))
  let routed := routedRows c w p rows h logits
  let shared := mlp rows c.dModel (c.moeFfn * c.nShared) (w (p ++ "mlp.shared_experts.gate_proj.weight"))
    (w (p ++ "mlp.shared_experts.up_proj.weight")) (w (p ++ "mlp.shared_experts.down_proj.weight")) h
  (ProofFormer.AD.addArr (ProofFormer.Buffer.rows rows c.dModel fun r => routed[r]!) shared, logits)

def attnOf (c : Config) (w : String → FloatArray) (p : String) : Attn :=
  let a := p ++ "self_attn."
  { qa := c.qLora.map fun _ => (w (a ++ "q_a_proj.weight"), w (a ++ "q_a_layernorm.weight"))
    q := w (a ++ (if c.qLora.isSome then "q_b_proj.weight" else "q_proj.weight"))
    kva := w (a ++ "kv_a_proj_with_mqa.weight"), kvNorm := w (a ++ "kv_a_layernorm.weight")
    kvb := w (a ++ "kv_b_proj.weight"), o := w (a ++ "o_proj.weight") }

/-- What layer `i`'s attention reads: the normed rows. -/
def attnIn (c : Config) (w : String → FloatArray) (rows i : Nat) (x : FloatArray) : FloatArray :=
  (rmsnormRows c.eps rows c.dModel x (w (layerPrefix i ++ "input_layernorm.weight"))).1

/-- Layer `i` after its attention, whose heads gave `a`: the rows for the next layer, and
the router logits if it is an MoE layer. -/
def finish (c : Config) (w : String → FloatArray) (rows i : Nat) (x a : FloatArray) :
    FloatArray × Option FloatArray :=
  let d := c.dModel
  let p := layerPrefix i
  let x := ProofFormer.AD.addArr x (matNT rows d (c.nHeads * c.vDim) a (attnOf c w p).o)
  let h := (rmsnormRows c.eps rows d x (w (p ++ "post_attention_layernorm.weight"))).1
  if i < c.firstDense then
    (ProofFormer.AD.addArr x (mlp rows d c.ffn (w (p ++ "mlp.gate_proj.weight"))
      (w (p ++ "mlp.up_proj.weight")) (w (p ++ "mlp.down_proj.weight")) h), none)
  else
    let (m, rl) := moe c w p rows h
    (ProofFormer.AD.addArr x m, some rl)

def finalLogits (c : Config) (w : String → FloatArray) (rows : Nat) (x : FloatArray) : FloatArray :=
  matNT rows c.vocab c.dModel (rmsnormRows c.eps rows c.dModel x (w "model.norm.weight")).1 (w "lm_head.weight")

/-- The `(batch · n) × vocab` logits and each MoE layer's router logits;
`absorbed` picks the attention form. -/
def logits (c : Config) (w : String → FloatArray) (batch n : Nat) (ids : Array Nat)
    (absorbed := false) : FloatArray × Array FloatArray := Id.run do
  let rows := batch * n
  let tbl := c.ropeTables n
  let mut x := embedRows c.dModel ids (w "model.embed_tokens.weight")
  let mut routers := #[]
  for i in [0:c.nLayers] do
    let A := attnOf c w (layerPrefix i)
    let h := attnIn c w rows i x
    let a := (if absorbed then attendAbsorbed else attendExpanded) c A batch n
      (queries c A tbl n rows h) (compress c A tbl n rows h)
    let (y, r) := finish c w rows i x a
    x := y
    routers := routers ++ r.toArray
  return (finalLogits c w rows x, routers)

/-- Every weight by Hugging Face name, with its shape. -/
def Config.specs (c : Config) : Array (String × List Nat) := Id.run do
  let d := c.dModel
  let H := c.nHeads
  let mut out := #[("model.embed_tokens.weight", [c.vocab, d])]
  for i in [0:c.nLayers] do
    let p := layerPrefix i
    let a := p ++ "self_attn."
    out := out.push (p ++ "input_layernorm.weight", [d])
    match c.qLora with
    | some r => out := out ++ #[(a ++ "q_a_proj.weight", [r, d]), (a ++ "q_a_layernorm.weight", [r]),
        (a ++ "q_b_proj.weight", [H * c.qkDim, r])]
    | none => out := out.push (a ++ "q_proj.weight", [H * c.qkDim, d])
    out := out ++ #[(a ++ "kv_a_proj_with_mqa.weight", [c.kvLora + c.rope, d]),
      (a ++ "kv_a_layernorm.weight", [c.kvLora]), (a ++ "kv_b_proj.weight", [H * (c.nope + c.vDim), c.kvLora]),
      (a ++ "o_proj.weight", [d, H * c.vDim]), (p ++ "post_attention_layernorm.weight", [d])]
    if i < c.firstDense then
      out := out ++ #[(p ++ "mlp.gate_proj.weight", [c.ffn, d]), (p ++ "mlp.up_proj.weight", [c.ffn, d]),
        (p ++ "mlp.down_proj.weight", [d, c.ffn])]
    else
      let e := p ++ "mlp."
      out := out ++ #[(e ++ "gate.weight", [c.experts, d]), (e ++ "gate.e_score_correction_bias", [c.experts])]
      for j in [0:c.experts] do
        let q := e ++ s!"experts.{j}."
        out := out ++ #[(q ++ "gate_proj.weight", [c.moeFfn, d]), (q ++ "up_proj.weight", [c.moeFfn, d]),
          (q ++ "down_proj.weight", [d, c.moeFfn])]
      let sh := c.moeFfn * c.nShared
      out := out ++ #[(e ++ "shared_experts.gate_proj.weight", [sh, d]),
        (e ++ "shared_experts.up_proj.weight", [sh, d]), (e ++ "shared_experts.down_proj.weight", [d, sh])]
  return out ++ #[("model.norm.weight", [d]), ("lm_head.weight", [c.vocab, d])]

/-! ## Hugging Face checkpoints -/

open Lean (Json)

/-- A `DeepseekV3ForCausalLM` (or V2) `config.json`. Refuses what `logits`
does not compute: biases, `q_lora_rank` with V2's `group_limited_greedy`,
softmax scoring, tied embeddings. -/
def config (j : Json) : Except String Config := do
  HfJson.expectArch j "DeepseekV3ForCausalLM"
  let nat := HfJson.nat j
  let num (k : String) (o : Json := j) : Except String Float := HfJson.num o k
  let str := HfJson.str? j
  let flag := HfJson.flag j
  if flag "attention_bias" false then throw "attention_bias is not supported"
  if flag "tie_word_embeddings" false then throw "tied embeddings are not supported"
  if (str "scoring_func").getD "sigmoid" != "sigmoid" then throw "only sigmoid scoring is supported"
  if (str "topk_method").getD "noaux_tc" != "noaux_tc" then throw "only noaux_tc routing is supported"
  if (str "hidden_act").getD "silu" != "silu" then throw "only silu is supported"
  if ((nat "moe_layer_freq").toOption.getD 1) != 1 then throw "moe_layer_freq ≠ 1 is not supported"
  let yarnOf (s : Json) : Except String Yarn := do
    let ty := (s.getObjVal? "type" >>= Json.getStr?).toOption <|> (s.getObjVal? "rope_type" >>= Json.getStr?).toOption
    if ty != some "yarn" then throw s!"rope_scaling {s.compress} is not supported"
    let opt (k : String) (dflt : Float) : Float := ((num k s).toOption).getD dflt
    let factor ← num "factor" s
    let origMax ← (s.getObjVal? "original_max_position_embeddings" >>= Json.getNat?)
    return { factor, origMax, betaFast := opt "beta_fast" 32, betaSlow := opt "beta_slow" 1,
             mscale := opt "mscale" 0, mscaleAllDim := opt "mscale_all_dim" 0 }
  let yarn ← match j.getObjVal? "rope_scaling" with
    | .ok s => if s.isNull then pure none else some <$> yarnOf s
    | .error _ => pure none
  let qLora := match j.getObjVal? "q_lora_rank" with
    | .ok v => v.getNat?.toOption
    | .error _ => none
  return {
    vocab := ← nat "vocab_size", dModel := ← nat "hidden_size", nLayers := ← nat "num_hidden_layers",
    nHeads := ← nat "num_attention_heads", qLora, kvLora := ← nat "kv_lora_rank",
    nope := ← nat "qk_nope_head_dim", rope := ← nat "qk_rope_head_dim", vDim := ← nat "v_head_dim",
    ffn := ← nat "intermediate_size", eps := (num "rms_norm_eps").toOption.getD 1e-6,
    ropeTheta := (num "rope_theta").toOption.getD 10000, yarn,
    interleave := flag "rope_interleave" true, firstDense := (nat "first_k_dense_replace").toOption.getD 3,
    experts := ← nat "n_routed_experts", topK := ← nat "num_experts_per_tok", nGroup := ← nat "n_group",
    topKGroup := ← nat "topk_group", moeFfn := ← nat "moe_intermediate_size",
    nShared := (nat "n_shared_experts").toOption.getD 0, routedScale := (num "routed_scaling_factor").toOption.getD 1,
    normTopK := flag "norm_topk_prob" true }

def loadConfig (path : System.FilePath) : IO Config := HfJson.load config path

end LMProof.Mla
