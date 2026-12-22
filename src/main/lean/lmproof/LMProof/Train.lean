import LMProof.Bpe
import LMProof.Safetensors
import LMProof.Model

/-!
# Training the A1 decoder on CPU, with checkpoint and resume

* **Data**: the corpus is encoded once; batch `t` is `batch` windows of `n + 1`
  tokens at offsets drawn from a generator seeded by `(seed, t)`. A batch depends
  only on the step number, so resuming needs no data-loader state.
* **AdamW** with decoupled weight decay (none on norm weights), global gradient
  clipping, linear warm-up then cosine decay.
* **Checkpoint**: one safetensors file, Float64 so a resume is exact. It holds the
  weights under their Hugging Face names, AdamW's moments under
  `optimizer.m.<name>` and `optimizer.v.<name>`, and in `__metadata__` the step,
  the model and training settings, and the tokenizer's merges. Loading checks the
  settings against the ones asked for, so a checkpoint cannot silently resume a
  different model.

Resuming from a checkpoint gives bit for bit the run that never stopped
(`lmproof-train --check`).

Core Lean only.
-/

namespace LMProof.Train

open LMProof.Model LMProof.Bpe
open LMProof.Safetensors (Tensor DType)

structure Settings where
  seed : Nat := 0
  batch : Nat := 8
  /-- Context length: windows of `n` inputs and `n` targets. -/
  n : Nat := 32
  lr : Float := 3e-3
  minLr : Float := 3e-4
  warmup : Nat := 20
  steps : Nat := 300
  beta1 : Float := 0.9
  beta2 : Float := 0.95
  adamEps : Float := 1e-8
  weightDecay : Float := 0.1
  clip : Float := 1.0
  deriving Repr

structure State where
  step : Nat
  params : Params
  m : Params
  v : Params

def State.init (c : Config) (s : Settings) : State :=
  let ps := c.init s.seed
  { step := 0, params := ps, m := ps.map (zeros ·.size), v := ps.map (zeros ·.size) }

/-! ## Data -/

/-- The inputs and targets of batch `t`: windows at seeded offsets of `tokens`. -/
def batchAt (s : Settings) (tokens : Array Nat) (t : Nat) : Array Nat × Array Nat := Id.run do
  let mut g : Rng := ⟨(s.seed.toUInt64 * 1000003 + t.toUInt64) * 0x9E3779B97F4A7C15 + 7⟩
  let span := tokens.size - s.n - 1
  let mut ids := Array.emptyWithCapacity (s.batch * s.n)
  let mut tgt := Array.emptyWithCapacity (s.batch * s.n)
  for _ in [0:s.batch] do
    let (x, g') := g.next
    g := g'
    let off := (x % span.toUInt64).toNat
    for i in [0:s.n] do
      ids := ids.push tokens[off + i]!
      tgt := tgt.push tokens[off + i + 1]!
  return (ids, tgt)

/-- Mean loss over `count` fixed windows spread evenly through `tokens`. -/
def evalLoss (c : Config) (s : Settings) (params : Params) (tokens : Array Nat) (count : Nat) :
    Float := Id.run do
  let stride := (tokens.size - s.n - 1) / count
  let mut ids := #[]
  let mut tgt := #[]
  for b in [0:count] do
    for i in [0:s.n] do
      ids := ids.push tokens[b * stride + i]!
      tgt := tgt.push tokens[b * stride + i + 1]!
  return loss c params count s.n ids tgt

/-! ## AdamW -/

def lrAt (s : Settings) (t : Nat) : Float :=
  if t < s.warmup then s.lr * (t + 1).toFloat / s.warmup.toFloat
  else
    let p := (t - s.warmup).toFloat / (max 1 (s.steps - s.warmup)).toFloat
    s.minLr + 0.5 * (s.lr - s.minLr) * (1 + Float.cos (3.141592653589793 * min 1 p))

def gradNorm (g : Params) : Float :=
  Float.sqrt <| g.foldl (fun acc a => a.foldl (fun acc x => acc + x * x) acc) 0

/-- One AdamW step from gradients `g`; `decay i` is parameter `i`'s weight decay. -/
def adamStep (s : Settings) (decay : Nat → Float) (st : State) (g : Params) : State := Id.run do
  let t := st.step + 1
  let lr := lrAt s st.step
  let gn := gradNorm g
  let k := if gn > s.clip then s.clip / gn else 1
  let bc1 := 1 - Float.pow s.beta1 t.toFloat
  let bc2 := 1 - Float.pow s.beta2 t.toFloat
  let mut ps := #[]
  let mut ms := #[]
  let mut vs := #[]
  for i in [0:st.params.size] do
    let wd := decay i
    let p := st.params[i]!
    let mut p' := FloatArray.emptyWithCapacity p.size
    let mut m' := FloatArray.emptyWithCapacity p.size
    let mut v' := FloatArray.emptyWithCapacity p.size
    for j in [0:p.size] do
      let gj := k * g[i]![j]!
      let mj := s.beta1 * st.m[i]![j]! + (1 - s.beta1) * gj
      let vj := s.beta2 * st.v[i]![j]! + (1 - s.beta2) * gj * gj
      let upd := (mj / bc1) / (Float.sqrt (vj / bc2) + s.adamEps)
      p' := p'.push (p[j]! - lr * (upd + wd * p[j]!))
      m' := m'.push mj
      v' := v'.push vj
    ps := ps.push p'
    ms := ms.push m'
    vs := vs.push v'
  return { step := t, params := ps, m := ms, v := vs }

/-- One AdamW step for the whole model: no weight decay on norm weights. -/
def adamw (c : Config) (s : Settings) (st : State) (g : Params) : State :=
  adamStep s (fun i => if c.params[i]!.isNorm then 0 else s.weightDecay) st g

/-- Train from `st` until step `upTo`, calling `report` after every step with the
new state, the step's training loss and its gradient norm. -/
def run (c : Config) (s : Settings) (tokens : Array Nat) (st : State) (upTo : Nat)
    (report : State → Float → Float → IO Unit := fun _ _ _ => pure ()) : IO State := do
  let mut st := st
  while st.step < upTo do
    let (ids, tgt) := batchAt s tokens st.step
    let (l, g) := lossAndGrad c st.params s.batch s.n ids tgt
    let gn := gradNorm g
    st := adamw c s st g
    report st l gn
  return st

/-! ## Checkpoints -/

def configMeta (c : Config) : List (String × String) :=
  [("vocab", toString c.vocab), ("d_model", toString c.dModel), ("n_layers", toString c.nLayers),
   ("n_heads", toString c.nHeads), ("n_kv_heads", toString c.nKv), ("head_dim", toString c.headDim),
   ("ffn", toString c.ffn), ("rope_theta", toString c.ropeTheta), ("rms_eps", toString c.eps)]

def settingsMeta (s : Settings) : List (String × String) :=
  [("seed", toString s.seed), ("batch", toString s.batch), ("context", toString s.n),
   ("lr", toString s.lr), ("min_lr", toString s.minLr), ("warmup", toString s.warmup),
   ("steps", toString s.steps), ("weight_decay", toString s.weightDecay)]

/-- Write a training state: each tensor of `specs` under its name, AdamW's
moments under `optimizer.m.<name>` and `optimizer.v.<name>`, and in
`__metadata__` the `format`, the step and `extra`. Float64 throughout, so a
resume is exact. Used for whole-model checkpoints (`save`) and LoRA ones
(`LMProof.Lora.save`). -/
def saveState (path : System.FilePath) (format : String) (specs : Array (String × List Nat))
    (st : State) (extra : List (String × String)) : IO Unit := do
  let tensors (pre : String) (ps : Params) : List (String × Tensor) :=
    (List.range specs.size).map fun i => (pre ++ specs[i]!.1, ⟨.f64, specs[i]!.2, ps[i]!⟩)
  LMProof.Safetensors.save path
    (tensors "" st.params ++ tensors "optimizer.m." st.m ++ tensors "optimizer.v." st.v)
    ([("format", format), ("step", toString st.step)] ++ extra)

/-- Read a state written by `saveState`, refusing it unless its format is
`format`, every pair of `expected` is in its metadata, and every tensor has the
shape `specs` gives. -/
def loadState (path : System.FilePath) (format : String) (specs : Array (String × List Nat))
    (expected : List (String × String)) : IO State := do
  let f ← LMProof.Safetensors.load path
  let fail {α} (msg : String) : IO α := throw (IO.userError s!"{path}: {msg}")
  if f.meta? "format" != some format then fail s!"not an {format} checkpoint"
  for (k, v) in expected do
    if f.meta? k != some v then
      let shown := fun (x : String) => if x.length ≤ 40 then x else "a different value"
      fail s!"{k} is {((f.meta? k).map shown).getD "missing"}, expected {shown v}"
  let some step := (f.meta? "step").bind String.toNat? | fail "no step"
  let get (name : String) (shape : List Nat) : IO FloatArray := do
    match f.get? name with
    | some t => if t.shape == shape then pure t.data else fail s!"{name} has shape {t.shape}"
    | none => fail s!"missing {name}"
  let ps ← specs.mapM fun (n, sh) => get n sh
  let ms ← specs.mapM fun (n, sh) => get ("optimizer.m." ++ n) sh
  let vs ← specs.mapM fun (n, sh) => get ("optimizer.v." ++ n) sh
  return { step, params := ps, m := ms, v := vs }

/-- A whole-model checkpoint: the weights under their Hugging Face names, the
model and training settings, and the tokenizer's merges. -/
def save (path : System.FilePath) (c : Config) (s : Settings) (tok : Tokenizer) (st : State) :
    IO Unit :=
  saveState path "lmproof-a1" c.specs st ([("merges", tok.toText)] ++ configMeta c ++ settingsMeta s)

/-- Load a checkpoint written by `save` for this model, these settings and this
tokenizer; refuse it if any of them differ. -/
def load (path : System.FilePath) (c : Config) (s : Settings) (tok : Tokenizer) : IO State :=
  loadState path "lmproof-a1" c.specs ([("merges", tok.toText)] ++ configMeta c ++ settingsMeta s)

def sameBits (a b : Params) : Bool :=
  a.size == b.size && (a.zip b).all fun (x, y) =>
    x.size == y.size && (List.range x.size).all fun j => x[j]!.toBits == y[j]!.toBits

end LMProof.Train
