import LMProofExperts.Hybrid
import Ele.Cache

/-!
# A mixture-of-experts decoder that asks for its experts

`forward` runs some tokens of a text through the model: a whole prompt, a piece of one, or
the one token just written. What is kept of the past is in memory. It covers Mixtral and
OLMoE, which differ in two switches of `Config`, and Qwen3.5 and Qwen3.6, which have two other kinds of attention
(`LMProofExperts.Hybrid`) and in each layer one more expert that every token goes to. That one stays in memory.

Everything but the experts is in `Weights`, in memory. There are two versions of the rest:

* `forward`, where `W layer e` simply is expert `e` of a layer. This is the model.
* `forwardM`, which gets them from a `Source` through a pool of `cap` experts. In each layer the
  router says which experts the tokens need. They are fetched one after another, each is run
  once on all the rows that want it, and it can leave memory before the next one comes.

`Plan` says how much is fetched before it is asked for: `window` experts of this layer, whose
names are known, and up to `guess` of the next layer, by asking the next layer's router
about the present row before this layer's experts have changed it.

`LMProofExperts.Exact` proves that the two versions agree. Core Lean only.
-/

namespace LMProofExperts

open LMProof LMProof.Model
open LMProofKv (Fast.appendRow Fast.attendRow)
open LMProofKv.Batch (cut)
open Ele (Cache)

structure Config where
  /-- Attention, norms, sizes; `ffn` is each expert's width. -/
  base : Model.Config
  experts : Nat
  topK : Nat
  /-- Normalise all of a token's queries, and all its keys, before they are rotated (OLMoE). -/
  qkNorm : Bool := false
  /-- Divide the chosen experts' weights by their sum (Mixtral). -/
  normTopK : Bool := true
  /-- The width of the expert that every token goes to, in layers that have one (Qwen). -/
  sharedFfn : Nat := 0
  /-- The sizes of Qwen's two kinds of attention. -/
  hybrid : Option Qwen35.Config := none
  deriving Repr

/-- How a layer's tokens see each other. -/
inductive Mixer where
  /-- Attention. The norms are used only with `qkNorm`. -/
  | attention (q k v o : Packed) (qNorm kNorm : FloatArray)
  /-- Qwen's gated attention, its norms for one head. -/
  | gated (q k v o : Packed) (qNorm kNorm : FloatArray)
  /-- The gated delta rule. -/
  | delta (D : Delta)
  deriving Inhabited

/-- An expert that every row goes to, with a weight of its own for each: the sigmoid of `gate` (`1 × d`) times the row. -/
structure Shared where
  expert : Expert
  gate : Packed
  deriving Inhabited

/-- What a layer keeps in memory. -/
structure Block where
  attnNorm : FloatArray
  mixer : Mixer
  mlpNorm : FloatArray
  /-- `experts × d` -/
  router : Packed
  shared : Option Shared := none
  deriving Inhabited

structure Weights where
  embed : Packed
  blocks : Array Block
  norm : FloatArray
  head : Packed

/-- What each layer keeps of the tokens so far: keys and values, or for the delta rule its window and its states. -/
structure Past where
  keys : Array FloatArray
  values : Array FloatArray
  len : Nat

def Past.empty (c : Config) : Past :=
  { keys := Array.replicate c.base.nLayers .empty, values := Array.replicate c.base.nLayers .empty, len := 0 }

/-! ## A layer, without its experts -/

/-- A layer's attention on `n` normalised rows, the first at position `pos`: what it gives, and the layer's keys and values with
theirs. -/
def mix (c : Config) (M : Mixer) (pos n : Nat) (h K V : FloatArray) : FloatArray × FloatArray × FloatArray :=
  let b := c.base
  let d := b.dModel
  match M with
  | .attention q k v o qNorm kNorm =>
    let tbl := ropeTablesFrom b.ropeTheta pos n b.headDim
    let norm := fun w y => if c.qkNorm then (rmsnormRows b.eps n w y.1 y.2).1 else y.1
    let q := rotate tbl 1 n n b.nHeads b.headDim (norm b.qDim (matPacked n b.qDim d h q, qNorm))
    let K := Fast.appendRow K (rotate tbl 1 n n b.nKv b.headDim (norm b.kvDim (matPacked n b.kvDim d h k, kNorm)))
    let V := Fast.appendRow V (matPacked n b.kvDim d h v)
    let a := (List.range n).foldl (fun a r =>
      Fast.appendRow a (Fast.attendRow b.nHeads b.nKv b.headDim (pos + r + 1) (cut q (r * b.qDim) ((r + 1) * b.qDim)) K V)) .empty
    (matPacked n d b.qDim a o, K, V)
  | .gated q k v o qNorm kNorm => match c.hybrid with
    | some y => gatedMix y q k v o qNorm kNorm pos n h K V
    | none => (zeros (n * d), K, V)
  | .delta D => match c.hybrid with
    | some y => deltaMix y D n h K V
    | none => (zeros (n * d), K, V)

/-- The attention half of a layer on `n` rows, the first at position `pos`: the rows after
it, and the layer's keys and values with theirs. -/
def attend (c : Config) (B : Block) (pos n : Nat) (x K V : FloatArray) : FloatArray × FloatArray × FloatArray :=
  let (y, K, V) := mix c B.mixer pos n (rmsnormRows c.base.eps n c.base.dModel x B.attnNorm).1 K V
  (ProofFormer.AD.addArr x y, K, V)

/-- A row's experts and their weights. -/
def choose (c : Config) (logits : FloatArray) (r : Nat) : List (Nat × Float) :=
  if c.normTopK then Moe.route c.experts c.topK logits r
  else Moe.topK (Moe.softmaxAt logits (r * c.experts) c.experts) c.topK

/-- Each row's experts. -/
def choices (c : Config) (n : Nat) (logits : FloatArray) : Array (List (Nat × Float)) := (Array.range n).map (choose c logits)

/-- The rows as the experts see them, and what the router says of them. -/
def scored (c : Config) (B : Block) (n : Nat) (x : FloatArray) : Array FloatArray × FloatArray :=
  let d := c.base.dModel
  let h := (rmsnormRows c.base.eps n d x B.mlpNorm).1
  ((Array.range n).map fun r => cut h (r * d) ((r + 1) * d), matPacked n c.experts d h B.router)

/-- The rows as the experts see them, and whom each goes to. -/
def routed (c : Config) (B : Block) (n : Nat) (x : FloatArray) : Array FloatArray × Array (List (Nat × Float)) :=
  let (rows, logits) := scored c B n x
  (rows, choices c n logits)

/-- What the experts' sum begins with for each row: zeros, or what the expert gives that every row goes to. -/
def common (c : Config) (B : Block) (n : Nat) (rows : Array FloatArray) : Array FloatArray :=
  match B.shared with
  | none => Array.replicate n (zeros c.base.dModel)
  | some S =>
    let ys := (S.expert.rows c.base.dModel c.sharedFfn rows (List.range n)).toArray
    (Array.range n).map fun r => Moe.scaleRow (sigmoid (matPacked 1 1 c.base.dModel rows[r]! S.gate)[0]!) ys[r]!

/-- An expert's outputs on the rows that go to it, added into `out`. -/
def addExpert (c : Config) (rows : Array FloatArray) (sel : Array (List (Nat × Float))) (e : Nat) (E : Expert)
    (out : Array FloatArray) : Array FloatArray :=
  Moe.scatter Moe.addRow out
    (Moe.contributions Moe.scaleRow sel e (E.rows c.base.dModel c.base.ffn rows (Moe.routedTo sel e)))

/-! ## The model -/

/-- The experts' half of a layer. `W e` is the layer's expert `e`. -/
def mixture (c : Config) (W : Nat → Expert) (B : Block) (n : Nat) (x : FloatArray) : FloatArray :=
  let (rows, sel) := routed c B n x
  ProofFormer.AD.addArr x <| Moe.ofRows <|
    Moe.dispatch Moe.addRow Moe.scaleRow c.experts sel (fun e rs => (W e).rows c.base.dModel c.base.ffn rows rs)
      (common c B n rows)

/-- Layer `i` on `n` rows. -/
def turn (c : Config) (w : Weights) (W : Nat → Nat → Expert) (pos n : Nat)
    (s : FloatArray × Array FloatArray × Array FloatArray) (i : Nat) : FloatArray × Array FloatArray × Array FloatArray :=
  let B := w.blocks[i]!
  let (x, K, V) := attend c B pos n s.1 s.2.1[i]! s.2.2[i]!
  (mixture c (W i) B n x, s.2.1.set! i K, s.2.2.set! i V)

/-- The next tokens of a text: their rows after the last layer, and the past with them. -/
def forward (c : Config) (w : Weights) (W : Nat → Nat → Expert) (p : Past) (ids : Array Nat) : FloatArray × Past :=
  let s := (List.range c.base.nLayers).foldl (turn c w W p.len ids.size)
    (embedPacked c.base.vocab c.base.dModel ids w.embed, p.keys, p.values)
  (s.1, { keys := s.2.1, values := s.2.2, len := p.len + ids.size })

/-- The logits after row `r` of what `forward` returns. -/
def logits (c : Config) (w : Weights) (x : FloatArray) (r : Nat) : FloatArray :=
  let d := c.base.dModel
  matPacked 1 c.base.vocab d (rmsnormRows c.base.eps 1 d (cut x (r * d) ((r + 1) * d)) w.norm).1 w.head

/-- Feed a prompt in pieces: the logits after its last token, and the past. -/
def prefill (c : Config) (w : Weights) (W : Nat → Nat → Expert) (pieces : List (Array Nat)) : FloatArray × Past :=
  pieces.foldl (fun s ids => let (x, p) := forward c w W s.2 ids; (logits c w x (ids.size - 1), p)) (.empty, .empty c)

/-- From `s`, write `count` tokens, the likeliest each time. -/
def write (c : Config) (w : Weights) (W : Nat → Nat → Expert) : Nat → FloatArray × Past → List Nat
  | 0, _ => []
  | count + 1, (l, p) =>
    let t := Decode.argmax l
    let (x, p) := forward c w W p #[t]
    t :: write c w W count (logits c w x 0, p)

/-- Continue a prompt, fed in pieces, by `count` tokens. -/
def generate (c : Config) (w : Weights) (W : Nat → Nat → Expert) (pieces : List (Array Nat)) (count : Nat) : List Nat :=
  write c w W count (prefill c w W pieces)

/-! ## The same, from a source of experts -/

/-- An expert's name: its layer, and its number there. -/
abbrev Name := Nat × Nat

/-- Where the experts are. `X` is what an expert is there: its bytes, or a buffer of the GPU. -/
structure Source (m : Type → Type) (X : Type := Expert) where
  get : Name → m X
  /-- These will probably be asked for soon. A source may ignore it. -/
  hint : List Name → m Unit := by exact fun _ => pure ()

/-- How much to fetch before it is asked for. -/
structure Plan where
  /-- Experts of the present layer that may be on their way at once. -/
  window : Nat := 0
  /-- Experts of the next layer to fetch on a guess. -/
  guess : Nat := 0
  /-- Layers that a device may run on its own at once, for a single token (`Device.sweep`). 0: it is asked layer by layer. -/
  reach : Nat := 0
  deriving Repr

/-- The experts that are kept. -/
abbrev Pool (X : Type := Expert) := Cache Name X

/-- Tell the source which of these experts are not in the pool. -/
def announce {m : Type → Type} [Monad m] {X : Type} (S : Source m X) (names : List Name) : StateT (Pool X) m Unit := fun P => do
  S.hint (names.filter fun k => !P.slots.contains k)
  pure ((), P)

section
variable {m : Type → Type} [Monad m] (S : Source m) (cap : Nat) (keep : Cache.Keep Expert) (plan : Plan)

/-- Run the experts `es` of layer `i`, one after another. -/
def serve (c : Config) (i : Nat) (rows : Array FloatArray) (sel : Array (List (Nat × Float))) :
    List Nat → Array FloatArray → StateT Pool m (Array FloatArray)
  | [], out => pure out
  | e :: es, out => do
    if plan.window ≠ 0 then announce S (((e :: es).take plan.window).map (i, ·))
    let E ← Cache.through cap keep S.get (i, e)
    serve c i rows sel es (addExpert c rows sel e E out)

/-- The experts that some row goes to. -/
def needed (c : Config) (sel : Array (List (Nat × Float))) : List Nat :=
  (List.range c.experts).filter fun e => !(Moe.routedTo sel e).isEmpty

/-- What layer `i` would need for the rows `x`. -/
def guesses (c : Config) (w : Weights) (i n : Nat) (x : FloatArray) : List Name :=
  if i < c.base.nLayers then ((needed c (routed c w.blocks[i]! n x).2).take plan.guess).map (i, ·) else []

def mixtureM (c : Config) (w : Weights) (i n : Nat) (x : FloatArray) : StateT Pool m FloatArray := do
  let (rows, sel) := routed c w.blocks[i]! n x
  let es := needed c sel
  if plan.guess ≠ 0 then
    announce S ((es.take plan.window).map (i, ·))
    announce S (guesses plan c w (i + 1) n x)
  let out ← serve S cap keep plan c i rows sel es (common c w.blocks[i]! n rows)
  return ProofFormer.AD.addArr x (Moe.ofRows out)

def turnM (c : Config) (w : Weights) (pos n : Nat) (s : FloatArray × Array FloatArray × Array FloatArray) (i : Nat) :
    StateT Pool m (FloatArray × Array FloatArray × Array FloatArray) := do
  let (x, K, V) := attend c w.blocks[i]! pos n s.1 s.2.1[i]! s.2.2[i]!
  let x ← mixtureM S cap keep plan c w i n x
  return (x, s.2.1.set! i K, s.2.2.set! i V)

@[inherit_doc forward]
def forwardM (c : Config) (w : Weights) (p : Past) (ids : Array Nat) : StateT Pool m (FloatArray × Past) := do
  let s ← (List.range c.base.nLayers).foldlM (turnM S cap keep plan c w p.len ids.size)
    (embedPacked c.base.vocab c.base.dModel ids w.embed, p.keys, p.values)
  return (s.1, { keys := s.2.1, values := s.2.2, len := p.len + ids.size })

@[inherit_doc prefill]
def prefillM (c : Config) (w : Weights) (pieces : List (Array Nat)) : StateT Pool m (FloatArray × Past) :=
  pieces.foldlM (fun s ids => do
    let (x, p) ← forwardM S cap keep plan c w s.2 ids
    return (logits c w x (ids.size - 1), p)) (.empty, .empty c)

@[inherit_doc write]
def writeM (c : Config) (w : Weights) : Nat → FloatArray × Past → StateT Pool m (List Nat)
  | 0, _ => pure []
  | count + 1, (l, p) => do
    let t := Decode.argmax l
    let (x, p) ← forwardM S cap keep plan c w p #[t]
    return t :: (← writeM c w count (logits c w x 0, p))

@[inherit_doc generate]
def generateM (c : Config) (w : Weights) (pieces : List (Array Nat)) (count : Nat) : StateT Pool m (List Nat) := do
  writeM S cap keep plan c w count (← prefillM S cap keep plan c w pieces)

end

end LMProofExperts
