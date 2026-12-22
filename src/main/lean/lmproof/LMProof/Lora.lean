import LMProof.Model
import LMProof.Safetensors
import LMProof.Train

/-!
# LoRA: low-rank adapters, fine-tuning and merge (Roadmap 6, A2 / pipeline step 3)

LoRA (Hu et al., 2021) freezes a model and learns, for some of its projections
`W : out × in`, a pair `A : r × in`, `B : out × r` with `r` small:

```
y = x Wᵀ + (α / r) · (x Aᵀ) Bᵀ
```

`A` starts uniform in `±1/√in` (PEFT's `kaiming_uniform_(a = √5)`), `B` at zero,
so a fresh adapter leaves the model unchanged. Only `A` and `B` are trained.

**Merge**: `W' = W + (α / r) · B A` gives a plain model with the adapter folded
in, which `forward`, the KV cache and the checkpoint format already run with no
extra cost per token.

Names and layout follow Hugging Face PEFT: the adapter for
`model.layers.0.self_attn.q_proj` is stored as
`base_model.model.model.layers.0.self_attn.q_proj.lora_A.weight` (and `lora_B`),
and `saveDir` writes `adapter_model.safetensors` with an `adapter_config.json`
that `PeftModel.from_pretrained` reads.

The base model is held as constants, not tape variables: its weights get no
gradient and no memory for one, which is what makes a 135M-parameter model fit a
CPU backward pass. Dropout on the adapter input is not implemented (PEFT's
`lora_dropout = 0`).

Core Lean only.
-/

namespace LMProof.Lora

open LMProof.Model
open ProofFormer.AD
open LMProof.Safetensors (Tensor DType)

structure LoraConfig where
  rank : Nat := 8
  alpha : Float := 16
  /-- Module names, as PEFT's `target_modules`: any of `q_proj k_proj v_proj o_proj
  gate_proj up_proj down_proj`. -/
  targets : List String := ["q_proj", "v_proj"]
  deriving Repr

def LoraConfig.scale (l : LoraConfig) : Float := l.alpha / l.rank.toFloat

/-- A projection with an adapter. -/
structure Target where
  /-- Its weight's index in `Config.specs`. -/
  index : Nat
  /-- Its module's name, `model.layers.0.self_attn.q_proj`. -/
  module : String
  out : Nat
  inp : Nat
  deriving Repr, Inhabited

/-- The adapted projections, in `Config.specs` order. -/
def targets (c : Config) (l : LoraConfig) : Array Target := Id.run do
  let specs := c.specs
  let mut out := #[]
  for j in [0:specs.size] do
    let (name, shape) := specs[j]!
    if name.startsWith "model.layers." && name.endsWith ".weight" then
      let module := name.dropEnd ".weight".length |>.toString
      let leafName := (module.splitOn ".").getLast!
      if l.targets.contains leafName then
        if let [o, i] := shape then
          out := out.push { index := j, module, out := o, inp := i }
  return out

/-- Adapter tensors' PEFT names and shapes: `lora_A` then `lora_B` for each
target. -/
def specs (c : Config) (l : LoraConfig) : Array (String × List Nat) :=
  (targets c l).flatMap fun t =>
    #[(s!"base_model.model.{t.module}.lora_A.weight", [l.rank, t.inp]),
      (s!"base_model.model.{t.module}.lora_B.weight", [t.out, l.rank])]

def numParams (c : Config) (l : LoraConfig) : Nat :=
  (specs c l).foldl (fun n (_, s) => n + numel s) 0

/-- PEFT's initialisation: `A` uniform in `±1/√in`, `B` zero. -/
def init (c : Config) (l : LoraConfig) (seed : Nat) : Params := Id.run do
  let mut g : Rng := ⟨seed.toUInt64 * 0x9E3779B97F4A7C15 + 3⟩
  let mut out := #[]
  for t in targets c l do
    let bound := 1 / Float.sqrt t.inp.toFloat
    let mut a := FloatArray.emptyWithCapacity (l.rank * t.inp)
    for _ in [0:l.rank * t.inp] do
      let (u, g') := g.uniform
      a := a.push (bound * (2 * u - 1))
      g := g'
    out := out.push a |>.push (zeros (t.out * l.rank))
  return out

/-- Every adapter entry uniform in `±bound`, `B` included: an adapter that
changes the model, for tests. `scripts/make-lora-fixtures.py` draws the same
numbers. -/
def random (c : Config) (l : LoraConfig) (seed : Nat) (bound : Float) : Params := Id.run do
  let mut g : Rng := ⟨seed.toUInt64 * 0x9E3779B97F4A7C15 + 5⟩
  let mut out := #[]
  for (_, s) in specs c l do
    let mut a := FloatArray.emptyWithCapacity (numel s)
    for _ in [0:numel s] do
      let (u, g') := g.uniform
      a := a.push (bound * (2 * u - 1))
      g := g'
    out := out.push a
  return out

/-! ## The adapted model on the tape -/

/-- `y = x Wᵀ` with `W` a constant: only `x` gets a gradient. -/
def linearConst (rows o i : Nat) (W : FloatArray) (x : Var []) : Tape (Var []) := do
  let X ← val x
  record (matNT rows o i X W) #[x.id] fun dy => #[matNN rows o i dy W]

/-- Embedding rows from a constant table: no gradient at all. -/
def embedConst (d : Nat) (ids : Array Nat) (E : FloatArray) : Tape (Var []) := do
  let mut y := FloatArray.emptyWithCapacity (ids.size * d)
  for t in ids do
    for c in [0:d] do
      y := y.push E[t * d + c]!
  record y #[] fun _ => #[]

def scaleArr (k : Float) (a : FloatArray) : FloatArray := Id.run do
  let mut out := FloatArray.emptyWithCapacity a.size
  for x in a do out := out.push (k * x)
  return out

def scaleBy (k : Float) (x : Var []) : Tape (Var []) := do
  let X ← val x
  record (scaleArr k X) #[x.id] fun dy => #[scaleArr k dy]

/-- The frozen base `base` with adapters `ad` (tape variables, `specs` order). -/
def weights (c : Config) (l : LoraConfig) (base : Params) (ad : Array (Var [])) : Weights :=
  let ts := targets c l
  let slot := fun j => ts.findIdx? (·.index == j)
  { embed := fun ids => embedConst c.dModel ids base[0]!
    norm := fun j => record base[j]! #[] fun _ => #[]
    linear := fun j rows o i x => do
      let y ← linearConst rows o i base[j]! x
      match slot j with
      | none => return y
      | some k =>
        let xa ← Model.linear rows l.rank i ad[2 * k]! x
        let xb ← Model.linear rows o l.rank ad[2 * k + 1]! xa
        add y (← scaleBy l.scale xb) }

def logits (c : Config) (l : LoraConfig) (base ad : Params) (batch n : Nat) (ids : Array Nat) :
    FloatArray :=
  let prog : Tape (Var []) := do forwardWith c (weights c l base (← leaves ad)) batch n ids
  let (y, tape) := prog.run #[]
  tape[y.id]!.value

/-- Mean next-token cross-entropy and its gradient for every adapter tensor. -/
def lossAndGrad (c : Config) (l : LoraConfig) (base ad : Params) (batch n : Nat)
    (ids targets : Array Nat) : Float × Params :=
  let prog : Tape (Array (Var []) × Var []) := do
    let vs ← leaves ad
    let y ← forwardWith c (weights c l base vs) batch n ids
    return (vs, ← crossEntropy (batch * n) c.vocab targets y)
  let ((vs, loss), tape) := prog.run #[]
  let g := backward tape
  (tape[loss.id]!.value[0]!, vs.map fun v => g[v.id]!)

def loss (c : Config) (l : LoraConfig) (base ad : Params) (batch n : Nat)
    (ids targets : Array Nat) : Float :=
  let prog : Tape (Var []) := do
    crossEntropy (batch * n) c.vocab targets
      (← forwardWith c (weights c l base (← leaves ad)) batch n ids)
  let (y, tape) := prog.run #[]
  tape[y.id]!.value[0]!

/-! ## Merge -/

/-- The base with every adapter folded in: `W' = W + (α / r) · B A`. -/
def merge (c : Config) (l : LoraConfig) (base ad : Params) : Params := Id.run do
  let mut ps := base
  let ts := targets c l
  for k in [0:ts.size] do
    let t := ts[k]!
    let ba := matNN t.out l.rank t.inp ad[2 * k + 1]! ad[2 * k]!
    let w := ps[t.index]!
    let mut w' := FloatArray.emptyWithCapacity w.size
    for j in [0:w.size] do
      w' := w'.push (w[j]! + l.scale * ba[j]!)
    ps := ps.set! t.index w'
  return ps

/-! ## Fine-tuning -/

/-- Fine-tune adapters from `st` (its `params` are the adapters) until step
`upTo`, on batches drawn as in `Train.run`. -/
def run (c : Config) (l : LoraConfig) (s : Train.Settings) (base : Params) (tokens : Array Nat)
    (st : Train.State) (upTo : Nat)
    (report : Train.State → Float → Float → IO Unit := fun _ _ _ => pure ()) :
    IO Train.State := do
  let mut st := st
  while st.step < upTo do
    let (ids, tgt) := Train.batchAt s tokens st.step
    let (loss, g) := lossAndGrad c l base st.params s.batch s.n ids tgt
    let gn := Train.gradNorm g
    st := Train.adamStep s (fun _ => s.weightDecay) st g
    report st loss gn
  return st

def start (c : Config) (l : LoraConfig) (seed : Nat) : Train.State :=
  let ad := init c l seed
  { step := 0, params := ad, m := ad.map (zeros ·.size), v := ad.map (zeros ·.size) }

/-! ## Saving: PEFT's adapter format, and a resumable checkpoint -/

def configMeta (l : LoraConfig) : List (String × String) :=
  [("lora_r", toString l.rank), ("lora_alpha", toString l.alpha),
   ("target_modules", ",".intercalate l.targets)]

/-- `adapter_config.json` as PEFT writes it, with the fields it needs to load. -/
def adapterConfigJson (l : LoraConfig) (baseModel : String) : String :=
  let mods := ", ".intercalate (l.targets.map fun t => s!"\"{t}\"")
  "{\n" ++
  s!"  \"peft_type\": \"LORA\",\n  \"task_type\": \"CAUSAL_LM\",\n" ++
  s!"  \"base_model_name_or_path\": \"{baseModel}\",\n" ++
  s!"  \"r\": {l.rank},\n  \"lora_alpha\": {l.alpha.toUInt64},\n  \"lora_dropout\": 0.0,\n" ++
  s!"  \"target_modules\": [{mods}],\n  \"bias\": \"none\",\n  \"fan_in_fan_out\": false,\n" ++
  "  \"inference_mode\": true\n}\n"

/-- Write a PEFT adapter directory: `adapter_model.safetensors` (Float64) and
`adapter_config.json`. -/
def saveDir (dir : System.FilePath) (c : Config) (l : LoraConfig) (ad : Params)
    (baseModel : String) : IO Unit := do
  IO.FS.createDirAll dir
  let sp := specs c l
  let ts := (List.range sp.size).map fun i => (sp[i]!.1, (⟨.f64, sp[i]!.2, ad[i]!⟩ : Tensor))
  LMProof.Safetensors.save (dir / "adapter_model.safetensors") ts [("format", "pt")]
  IO.FS.writeFile (dir / "adapter_config.json") (adapterConfigJson l baseModel)

/-- Read the adapter tensors of a PEFT `adapter_model.safetensors` for this model
and this LoRA configuration, in any dtype. -/
def loadAdapter (path : System.FilePath) (c : Config) (l : LoraConfig) : IO Params := do
  let f ← LMProof.Safetensors.load path
  (specs c l).mapM fun (name, shape) => do
    match f.get? name with
    | some t => if t.shape == shape then pure t.data
                else throw (IO.userError s!"{path}: {name} has shape {t.shape}, expected {shape}")
    | none => throw (IO.userError s!"{path}: missing {name}")

/-- A resumable fine-tuning checkpoint: adapters, AdamW moments, the step and
the settings. -/
def save (path : System.FilePath) (c : Config) (l : LoraConfig) (s : Train.Settings)
    (st : Train.State) : IO Unit := do
  let sp := specs c l
  let mut ts : List (String × Tensor) := []
  for i in [0:sp.size] do
    let (name, shape) := sp[i]!
    ts := ts ++ [(name, ⟨.f64, shape, st.params[i]!⟩),
                 ("optimizer.m." ++ name, ⟨.f64, shape, st.m[i]!⟩),
                 ("optimizer.v." ++ name, ⟨.f64, shape, st.v[i]!⟩)]
  let md := [("format", "lmproof-lora"), ("step", toString st.step)] ++ configMeta l ++
    Train.configMeta c ++ Train.settingsMeta s
  LMProof.Safetensors.save path ts md

def load (path : System.FilePath) (c : Config) (l : LoraConfig) (s : Train.Settings) :
    IO Train.State := do
  let f ← LMProof.Safetensors.load path
  let fail {α} (msg : String) : IO α := throw (IO.userError s!"{path}: {msg}")
  if f.meta? "format" != some "lmproof-lora" then fail "not an lmproof-lora checkpoint"
  for (k, v) in configMeta l ++ Train.configMeta c ++ Train.settingsMeta s do
    if f.meta? k != some v then fail s!"{k} is {(f.meta? k).getD "missing"}, expected {v}"
  let some step := (f.meta? "step").bind String.toNat? | fail "no step"
  let get (name : String) (shape : List Nat) : IO FloatArray := do
    match f.get? name with
    | some t => if t.shape == shape then pure t.data else fail s!"{name} has shape {t.shape}"
    | none => fail s!"missing {name}"
  let mut ps := #[]
  let mut ms := #[]
  let mut vs := #[]
  for (name, shape) in specs c l do
    ps := ps.push (← get name shape)
    ms := ms.push (← get ("optimizer.m." ++ name) shape)
    vs := vs.push (← get ("optimizer.v." ++ name) shape)
  return { step, params := ps, m := ms, v := vs }

end LMProof.Lora
