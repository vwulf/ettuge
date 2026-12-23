import LMProof.Bert
import LMProof.Vit

/-!
# Diffusion transformers with flow matching: Stable Diffusion 3's MMDiT (A10)

**Flow matching.** A data point `x₀` and noise `ε` are joined by the straight
path `x_σ = (1 − σ) x₀ + σ ε`, `σ ∈ [0, 1]`, whose velocity is `ε − x₀`
everywhere along it. A model `v(x, σ)` is trained to predict that velocity
(the conditional flow-matching loss `‖v(x_σ, σ) − (ε − x₀)‖²`), and an image
is made by running the learned field from pure noise (`σ = 1`) to `σ = 0`
with Euler steps `x ← x + (σ' − σ) v(x, σ)` (diffusers'
`FlowMatchEulerDiscreteScheduler`).

**The sampler step is the Euler step of the field, and it is exact on the
path, proved.** `sample` is written once, generic in the state and the
field; the Float sampler below is that same function. Over any commutative
ring, an Euler step along the exact conditional velocity lands on the path
for any two noise levels (`euler_on_path`), so the sampler, for any schedule,
ends on the path at the last level (`sample_exact`): from noise at `σ = 1`
to `x₀` itself at `σ = 0` (`sample_exact_to_data`). Euler's method makes no
error on a straight line; a learned field is only as good as its fit.
Core Lean (`grind`); the axioms are `propext`, `Classical.choice` and
`Quot.sound`.

**The model.** `forward` is diffusers' `SD3Transformer2DModel` (Esser et al.,
2024), the multimodal DiT:

* the latent is cut into `p × p` patches, embedded by a linear map, plus 2-D
  sine-cosine position embeddings cropped from the centre of a larger table;
* the conditioning vector is an MLP of the timestep's sinusoidal embedding
  plus an MLP of the pooled text embedding;
* each block runs image tokens and text tokens side by side with their own
  weights, but through **one joint attention** over both;
* adaLN-Zero: each block's LayerNorms (no affine weights) are shifted and
  scaled, and its residual branches gated, by a linear map of `SiLU(c)`;
* the last block only reads the text (no text output), and the output is an
  adaptive LayerNorm, a linear map, and patches back to a latent.
-/

namespace LMProof.Dit

/-! ## The sampler and the straight path, proved -/

section Proved

/-- Euler steps over the noise levels `σ₀ σ₁ …`: at step `i`, `x ← x + (σᵢ₊₁ − σᵢ) · v i x`,
with `axpy a u x = x + a · u`. The field sees the step's index (a model reads its
timestep from the schedule). -/
def sample {R α : Type} [Sub R] (axpy : R → α → α → α) (v : Nat → α → α) : Nat → α → List R → α
  | i, x, s :: s' :: rest => sample axpy v (i + 1) (axpy (s' - s) (v i x) x) (s' :: rest)
  | _, x, _ => x

/-- `sample` with a field in a monad (a backend's forward pass runs in `IO`). -/
def sampleM {m : Type → Type} [Monad m] {R α : Type} [Sub R] (axpy : R → α → α → α) (v : Nat → α → m α) :
    Nat → α → List R → m α
  | i, x, s :: s' :: rest => do sampleM axpy v (i + 1) (axpy (s' - s) (← v i x) x) (s' :: rest)
  | _, x, _ => pure x

/-- With a pure field, `sampleM` is `sample`. -/
theorem sampleM_pure {R α : Type} [Sub R] (axpy : R → α → α → α) (v : Nat → α → α) :
    ∀ (i : Nat) (x : α) (l : List R), sampleM (m := Id) axpy (fun i x => pure (v i x)) i x l = sample axpy v i x l
  | i, x, s :: s' :: rest => by
    simp only [sampleM, sample]
    exact sampleM_pure axpy v (i + 1) _ (s' :: rest)
  | _, _, [] => rfl
  | _, _, [_] => rfl

variable {R ι : Type} [Lean.Grind.CommRing R]

/-- Vectors indexed by `ι`: `x + a · u`, entrywise. -/
def axpyV (a : R) (u x : ι → R) : ι → R := fun i => x i + a * u i

/-- The straight path from data `x₀` (`σ = 0`) to noise `ε` (`σ = 1`). -/
def path (x0 e : ι → R) (s : R) : ι → R := fun i => (1 - s) * x0 i + s * e i

/-- The path's velocity, the flow-matching target. -/
def target (x0 e : ι → R) : ι → R := fun i => e i - x0 i

theorem euler_on_path (x0 e : ι → R) (s s' : R) :
    axpyV (s' - s) (target x0 e) (path x0 e s) = path x0 e s' := by
  funext i
  simp only [axpyV, target, path]
  grind

theorem sample_exact (x0 e : ι → R) (rest : List R) :
    ∀ (i : Nat) (s : R), sample axpyV (fun _ _ => target x0 e) i (path x0 e s) (s :: rest) =
      path x0 e ((s :: rest).getLast (List.cons_ne_nil _ _)) := by
  induction rest with
  | nil => intro i s; rfl
  | cons s' rest ih =>
    intro i s
    simp only [sample]
    rw [euler_on_path, ih]
    simp

theorem path_one (x0 e : ι → R) : path x0 e 1 = e := by
  funext i; simp only [path]; grind

theorem path_zero (x0 e : ι → R) : path x0 e 0 = x0 := by
  funext i; simp only [path]; grind

theorem getLast_snoc' {R : Type} (z : R) : ∀ (mid : List R) (o : R) (h : (o :: (mid ++ [z])) ≠ []),
    (o :: (mid ++ [z])).getLast h = z
  | [], _, _ => rfl
  | m :: mid, _, _ => by
    simp only [List.cons_append]; rw [List.getLast_cons_cons]; exact getLast_snoc' z mid m _

/-- From pure noise, any schedule from `1` down to `0`, along the exact field: the data. -/
theorem sample_exact_to_data (x0 e : ι → R) (mid : List R) :
    sample axpyV (fun _ _ => target x0 e) 0 e (1 :: (mid ++ [0])) = x0 := by
  have h := sample_exact x0 e (mid ++ [0]) 0 1
  rw [path_one] at h
  rw [h, getLast_snoc', path_zero]

/-- info: 'LMProof.Dit.sample_exact_to_data' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms sample_exact_to_data

/-- info: 'LMProof.Dit.sampleM_pure' depends on axioms: [propext] -/
#guard_msgs in #print axioms sampleM_pure

end Proved

/-! ## On Float -/

def axpyF (a : Float) (u x : FloatArray) : FloatArray :=
  ⟨(Array.range x.size).map fun i => x[i]! + a * u[i]!⟩

/-- The sampler on `FloatArray` states: `sample` itself. -/
def sampleF (v : Nat → FloatArray → FloatArray) (x : FloatArray) (sigmas : List Float) : FloatArray :=
  sample axpyF v 0 x sigmas

/-- The shift of noise levels towards noise, `σ ↦ shift·σ / (1 + (shift − 1) σ)`. -/
def shiftSigma (shift s : Float) : Float := shift * s / (1 + (shift - 1) * s)

/-- diffusers' `FlowMatchEulerDiscreteScheduler.set_timesteps(n)` in float64.
The scheduler's lowest level is `1/1000` already shifted (it shifts its
training levels when built); `n` timesteps run evenly from `1000` down to
`1000 ×` that level, and are shifted again (as diffusers does), then a final
`σ = 0`. Returns the sigmas (`n + 1`) and the timesteps (`1000 σ`, `n`). -/
def schedule (n : Nat) (shift : Float) (train : Nat := 1000) : Array Float × Array Float :=
  let T := train.toFloat
  let sMax := shiftSigma shift 1
  let sMin := shiftSigma shift (1 / T)
  let ts := (Array.range n).map fun i =>
    if n == 1 then sMax * T else sMax * T + (sMin * T - sMax * T) * i.toFloat / (n - 1).toFloat
  let sig := ts.map fun t => shiftSigma shift (t / T)
  (sig.push 0, sig.map (· * T))

/-- The conditional flow-matching loss at level `σ`: the mean of
`(v(x_σ) − (ε − x₀))²`, `x_σ = (1 − σ) x₀ + σ ε`. -/
def fmLoss (v : FloatArray → FloatArray) (x0 e : FloatArray) (s : Float) : Float := Id.run do
  let xs : FloatArray := ⟨(Array.range x0.size).map fun i => (1 - s : Float) * x0[i]! + s * e[i]!⟩
  let p := v xs
  let mut acc := 0.0
  for i in [0:x0.size] do
    let d := p[i]! - (e[i]! - x0[i]!)
    acc := acc + d * d
  return acc / x0.size.toFloat

/-! ## Stable Diffusion 3's transformer -/

open LMProof.Model

structure Config where
  patch : Nat
  inC : Nat
  outC : Nat
  nLayers : Nat
  nHeads : Nat
  headDim : Nat
  jointDim : Nat
  pooledDim : Nat
  posMax : Nat
  deriving Repr

def Config.dim (c : Config) : Nat := c.nHeads * c.headDim

def silu (x : Float) : Float := x * sigmoid x

/-- PyTorch's `gelu(approximate="tanh")`, its constants as its CPU kernel writes them. -/
def geluTanh (x : Float) : Float :=
  let kBeta := 1.41421356237309504880 * 1.12837916709551257390 * 0.5
  let inner := kBeta * (x + 0.044715 * (x * x * x))
  0.5 * x * (1 + Float.tanh inner)

/-- `x Wᵀ + b` with the weights named `nm.weight`, `nm.bias`. -/
def lin (w : String → FloatArray) (nm : String) (rows o i : Nat) (x : FloatArray) : FloatArray :=
  Bert.dense rows o i x (w (nm ++ ".weight")) (w (nm ++ ".bias"))

/-- LayerNorm with no weights, `eps = 1e-6`, then `· (1 + scale) + shift` (`scale`, `shift` of width `d`). -/
def modulate (rows d : Nat) (x scale shift : FloatArray) : FloatArray := Id.run do
  let mut y := FloatArray.emptyWithCapacity (rows * d)
  for r in [0:rows] do
    let mut s := 0.0
    for c in [0:d] do s := s + x[r * d + c]!
    let mean := s / d.toFloat
    let mut v := 0.0
    for c in [0:d] do
      let t := x[r * d + c]! - mean
      v := v + t * t
    let k := 1 / Float.sqrt (v / d.toFloat + 1e-6)
    for c in [0:d] do y := y.push ((x[r * d + c]! - mean) * k * (1 + scale[c]!) + shift[c]!)
  return y

/-- `x + gate ⊙ y` on `rows` rows, `gate` of width `d`. -/
def gated (rows d : Nat) (x gate y : FloatArray) : FloatArray :=
  ⟨(Array.range (rows * d)).map fun i => x[i]! + gate[i % d]! * y[i]!⟩

/-- Entries `a … b − 1`. -/
def seg (x : FloatArray) (a b : Nat) : FloatArray := ⟨x.data.extract a b⟩

/-- Entries `k·d … (k+1)·d − 1`. -/
def chunk (d k : Nat) (x : FloatArray) : FloatArray := seg x (k * d) ((k + 1) * d)

/-- The timestep's sinusoidal embedding (256 wide, cosines first). -/
def timestepEmb (t : Float) : FloatArray := Id.run do
  let half := 128
  let mut cs := FloatArray.emptyWithCapacity 256
  let mut sn := FloatArray.emptyWithCapacity half
  for j in [0:half] do
    let a := t * Float.exp (-Float.log 10000 * j.toFloat / half.toFloat)
    cs := cs.push (Float.cos a)
    sn := sn.push (Float.sin a)
  return ⟨cs.data ++ sn.data⟩

/-- The conditioning vector `c` (width `D`) from the timestep and the pooled text embedding. -/
def conditioning (c : Config) (w : String → FloatArray) (t : Float) (pooled : FloatArray) : FloatArray :=
  let D := c.dim
  let te := "time_text_embed.timestep_embedder."
  let tx := "time_text_embed.text_embedder."
  let a := lin w (te ++ "linear_2") 1 D D (Bert.mapArr silu (lin w (te ++ "linear_1") 1 D 256 (timestepEmb t)))
  let b := lin w (tx ++ "linear_2") 1 D D (Bert.mapArr silu (lin w (tx ++ "linear_1") 1 D c.pooledDim pooled))
  ProofFormer.AD.addArr a b

/-- The latent (`C × H × W`) as `(H/p · W/p)` embedded tokens, plus the position
embeddings cropped from the centre of the `posMax × posMax` table. -/
def embedPatches (c : Config) (w : String → FloatArray) (H W : Nat) (x : FloatArray) : FloatArray := Id.run do
  let g : Vit.Grid := { C := c.inC, Gh := H / c.patch, Gw := W / c.patch, p := c.patch }
  let D := c.dim
  let toks := Bert.dense g.N D g.F (Vit.patchifyArr g x) (w "pos_embed.proj.weight") (w "pos_embed.proj.bias")
  let pos := w "pos_embed.pos_embed"
  let top := (c.posMax - g.Gh) / 2
  let left := (c.posMax - g.Gw) / 2
  let mut out := FloatArray.emptyWithCapacity (g.N * D)
  for r in [0:g.Gh] do
    for q in [0:g.Gw] do
      let t := r * g.Gw + q
      let pr := (top + r) * c.posMax + (left + q)
      for j in [0:D] do out := out.push (toks[t * D + j]! + pos[pr * D + j]!)
  return out

/-- Tokens (`(H/p · W/p) × (p · p · C)`, ordered `p, q, c`) back to a `C × H × W` latent. -/
def unpatch (c : Config) (H W : Nat) (y : FloatArray) : FloatArray := Id.run do
  let p := c.patch
  let Gw := W / p
  let C := c.outC
  let mut out := FloatArray.emptyWithCapacity (C * H * W)
  for ch in [0:C] do
    for i in [0:H] do
      for j in [0:W] do
        let t := (i / p) * Gw + j / p
        out := out.push y[t * (p * p * C) + ((i % p) * p + j % p) * C + ch]!
  return out

/-- Rows `0 … n − 1` then `n … n + m − 1` of two `_ × d` matrices, stacked. -/
def stack (x y : FloatArray) : FloatArray := ⟨x.data ++ y.data⟩

/-- One joint block on `n` image tokens `x` and `m` text tokens `e`; the last
block (`last`) returns no text. -/
def block (c : Config) (w : String → FloatArray) (i n m : Nat) (last : Bool) (temb x e : FloatArray) :
    FloatArray × FloatArray := Id.run do
  let D := c.dim
  let p := s!"transformer_blocks.{i}."
  let sc := Bert.mapArr silu temb
  let mo := lin w (p ++ "norm1.linear") 1 (6 * D) D sc
  let nx := modulate n D x (chunk D 1 mo) (chunk D 0 mo)
  let (ne, mc) := if last then
      let m2 := lin w (p ++ "norm1_context.linear") 1 (2 * D) D sc
      (modulate m D e (chunk D 0 m2) (chunk D 1 m2), m2)
    else
      let m6 := lin w (p ++ "norm1_context.linear") 1 (6 * D) D sc
      (modulate m D e (chunk D 1 m6) (chunk D 0 m6), m6)
  let a := p ++ "attn."
  let q := stack (lin w (a ++ "to_q") n D D nx) (lin w (a ++ "add_q_proj") m D D ne)
  let k := stack (lin w (a ++ "to_k") n D D nx) (lin w (a ++ "add_k_proj") m D D ne)
  let v := stack (lin w (a ++ "to_v") n D D nx) (lin w (a ++ "add_v_proj") m D D ne)
  let att := Bert.attention 1 (n + m) c.nHeads c.headDim q k v
  let ax := lin w (a ++ "to_out.0") n D D (seg att 0 (n * D))
  let x := gated n D x (chunk D 2 mo) ax
  let ff (nm : String) (rows : Nat) (h : FloatArray) :=
    lin w (nm ++ ".net.2") rows D (4 * D) (Bert.mapArr geluTanh (lin w (nm ++ ".net.0.proj") rows (4 * D) D h))
  let x := gated n D x (chunk D 5 mo) (ff (p ++ "ff") n (modulate n D x (chunk D 4 mo) (chunk D 3 mo)))
  if last then return (x, .empty)
  let ae := lin w (a ++ "to_add_out") m D D (seg att (n * D) ((n + m) * D))
  let e := gated m D e (chunk D 2 mc) ae
  let e := gated m D e (chunk D 5 mc) (ff (p ++ "ff_context") m (modulate m D e (chunk D 4 mc) (chunk D 3 mc)))
  return (x, e)

/-- The predicted velocity (`outC × H × W`) for the latent `x` (`inC × H × W`) at
timestep `t`, with text embeddings `ctx` (`m × jointDim`) and pooled text
embedding `pooled`. -/
def forward (c : Config) (w : String → FloatArray) (H W : Nat) (x : FloatArray) (t : Float)
    (ctx pooled : FloatArray) : FloatArray := Id.run do
  let D := c.dim
  let n := (H / c.patch) * (W / c.patch)
  let m := ctx.size / c.jointDim
  let temb := conditioning c w t pooled
  let mut h := embedPatches c w H W x
  let mut e := lin w "context_embedder" m D c.jointDim ctx
  for i in [0:c.nLayers] do
    let (h', e') := block c w i n m (i + 1 == c.nLayers) temb h e
    h := h'
    e := e'
  let mo := lin w "norm_out.linear" 1 (2 * D) D (Bert.mapArr silu temb)
  let y := lin w "proj_out" n (c.patch * c.patch * c.outC) D (modulate n D h (chunk D 0 mo) (chunk D 1 mo))
  return unpatch c H W y

/-- Classifier-free guidance: `v_u + g (v_c − v_u)` from the unconditional and conditional text. -/
def guided (c : Config) (w : String → FloatArray) (H W : Nat) (g : Float) (ts : Array Float)
    (ctxU pooledU ctxC pooledC : FloatArray) (i : Nat) (x : FloatArray) : FloatArray :=
  let vu := forward c w H W x ts[i]! ctxU pooledU
  let vc := forward c w H W x ts[i]! ctxC pooledC
  ⟨(Array.range vu.size).map fun j => vu[j]! + g * (vc[j]! - vu[j]!)⟩

/-- Every weight the model reads, with its shape. -/
def Config.specs (c : Config) : Array (String × List Nat) := Id.run do
  let D := c.dim
  let p := c.patch
  let mut out := #[("pos_embed.proj.weight", [D, c.inC, p, p]), ("pos_embed.proj.bias", [D]),
    ("pos_embed.pos_embed", [1, c.posMax * c.posMax, D]),
    ("time_text_embed.timestep_embedder.linear_1.weight", [D, 256]),
    ("time_text_embed.timestep_embedder.linear_1.bias", [D]),
    ("time_text_embed.timestep_embedder.linear_2.weight", [D, D]),
    ("time_text_embed.timestep_embedder.linear_2.bias", [D]),
    ("time_text_embed.text_embedder.linear_1.weight", [D, c.pooledDim]),
    ("time_text_embed.text_embedder.linear_1.bias", [D]),
    ("time_text_embed.text_embedder.linear_2.weight", [D, D]),
    ("time_text_embed.text_embedder.linear_2.bias", [D]),
    ("context_embedder.weight", [D, c.jointDim]), ("context_embedder.bias", [D]),
    ("norm_out.linear.weight", [2 * D, D]), ("norm_out.linear.bias", [2 * D]),
    ("proj_out.weight", [p * p * c.outC, D]), ("proj_out.bias", [p * p * c.outC])]
  for i in [0:c.nLayers] do
    let b := s!"transformer_blocks.{i}."
    let last := i + 1 == c.nLayers
    let lw := fun (nm : String) (o inp : Nat) => #[(b ++ nm ++ ".weight", [o, inp]), (b ++ nm ++ ".bias", [o])]
    out := out ++ lw "norm1.linear" (6 * D) D ++ lw "norm1_context.linear" ((if last then 2 else 6) * D) D
    for nm in ["to_q", "to_k", "to_v", "add_q_proj", "add_k_proj", "add_v_proj", "to_out.0"] do
      out := out ++ lw ("attn." ++ nm) D D
    out := out ++ lw "ff.net.0.proj" (4 * D) D ++ lw "ff.net.2" D (4 * D)
    if !last then
      out := out ++ lw "attn.to_add_out" D D ++ lw "ff_context.net.0.proj" (4 * D) D ++ lw "ff_context.net.2" D (4 * D)
  return out

open Lean (Json)

/-- A diffusers `SD3Transformer2DModel` `config.json` (no dual attention, no q/k norm). -/
def config (j : Json) : Except String Config := do
  let nat (k : String) : Except String Nat := (j.getObjVal? k >>= Json.getNat?).mapError (s!"{k}: " ++ ·)
  if let .ok (.arr a) := j.getObjVal? "dual_attention_layers" then
    if a.size > 0 then throw "dual attention layers are not supported"
  if let .ok s := j.getObjVal? "qk_norm" then
    if s != .null then throw "q/k norm is not supported"
  let D := (← nat "num_attention_heads") * (← nat "attention_head_dim")
  if (← nat "caption_projection_dim") != D then throw "caption_projection_dim must equal the inner width"
  return { patch := ← nat "patch_size", inC := ← nat "in_channels", outC := ← nat "out_channels",
           nLayers := ← nat "num_layers", nHeads := ← nat "num_attention_heads", headDim := ← nat "attention_head_dim",
           jointDim := ← nat "joint_attention_dim", pooledDim := ← nat "pooled_projection_dim",
           posMax := ← nat "pos_embed_max_size" }

def loadConfig (path : System.FilePath) : IO Config := do
  match Json.parse (← IO.FS.readFile path) >>= config with
  | .ok c => return c
  | .error e => throw (IO.userError s!"{path}: {e}")

end LMProof.Dit
