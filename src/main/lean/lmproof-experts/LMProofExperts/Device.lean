import LMProofExperts.Model

/-!
# The same model on any device

A `Device` runs a layer's arithmetic and keeps its rows and the KV cache to itself: a GPU has them in
its own buffers. What comes back is only what the router says, and logits. So the loop here,
which chooses the experts, fetches them and hands them over, is all that is left of the model, and it is the
same for every device. An expert is an `X`, whatever the device wants one to be.

* `Device.forward`, with `W i e` simply being expert `e` of layer `i`;
* `Device.forwardM`, with experts from a `Source` through a pool, as in `LMProofExperts.Model`.

`cpu` is lmproof's arithmetic as a device. `LMProofExperts.DeviceExact` proves that on it this
loop is `LMProofExperts.forward`, and that no device can tell how much memory there is: it is
given the same calls with the same arguments, in the same order. Core Lean only.
-/

namespace LMProofExperts

open LMProof LMProof.Model
open Ele (Cache)

/-- One text's state on some device, and the steps of a layer. -/
structure Device (m : Type → Type) (X : Type := Expert) where
  /-- Forget the text. -/
  reset : m Unit
  /-- The next tokens: look their rows up. -/
  start : Array Nat → m Unit
  /-- The attention half of layer `i`, and the logits of its router, a row of them for each token.
  With them, for guessing: what the next layer's router says of the same rows. -/
  attend : (i : Nat) → m (FloatArray × FloatArray)
  /-- Run expert `e` on the rows that go to it, and add up what it gives, with each row's weight. -/
  expert : (e : Nat) → (sel : Array (List (Nat × Float))) → X → m Unit
  /-- The layer is over: add the experts' sum to the rows. -/
  close : m Unit
  /-- The logits after row `r` of the last `start`. -/
  logits : (r : Nat) → m FloatArray

namespace Device
variable {m : Type → Type} [Monad m] {X : Type} (D : Device m X) (c : Config)

/-! ## With every expert at hand -/

/-- Layer `i`, for `n` tokens. -/
def turn (W : Nat → Nat → X) (n i : Nat) : m Unit := do
  let (l, _) ← D.attend i
  let sel := choices c n l
  (needed c sel).forM fun e => D.expert e sel (W i e)
  D.close

/-- The next tokens of a text. -/
def forward (W : Nat → Nat → X) (ids : Array Nat) : m Unit := do
  D.start ids
  (List.range c.base.nLayers).forM (D.turn c W ids.size)

/-- Feed a prompt in pieces: the logits after its last token. -/
def prefill (W : Nat → Nat → X) (pieces : List (Array Nat)) : m FloatArray := do
  D.reset
  pieces.foldlM (fun _ ids => do D.forward c W ids; D.logits (ids.size - 1)) .empty

/-- Write `count` tokens, the likeliest each time; `l` are the logits so far. -/
def write (W : Nat → Nat → X) : Nat → FloatArray → m (List Nat)
  | 0, _ => pure []
  | count + 1, l => do
    let t := Decode.argmax l
    D.forward c W #[t]
    return t :: (← write W count (← D.logits 0))

/-- Continue a prompt, fed in pieces, by `count` tokens. -/
def generate (W : Nat → Nat → X) (pieces : List (Array Nat)) (count : Nat) : m (List Nat) := do
  D.write c W count (← D.prefill c W pieces)

/-! ## From a source of experts -/

variable (S : Source m X) (cap : Nat) (keep : Cache.Keep X) (plan : Plan)

/-- Run the experts `es` of layer `i`, one after another. -/
def serve (i : Nat) (sel : Array (List (Nat × Float))) : List Nat → StateT (Pool X) m Unit
  | [] => pure ()
  | e :: es => do
    if plan.window ≠ 0 then announce S (((e :: es).take plan.window).map (i, ·))
    let E ← Cache.through cap keep S.get (i, e)
    D.expert e sel E
    serve i sel es

@[inherit_doc turn]
def turnM (n i : Nat) : StateT (Pool X) m Unit := do
  let (l, next) ← D.attend i
  let sel := choices c n l
  let es := needed c sel
  if plan.guess ≠ 0 then
    announce S ((es.take plan.window).map (i, ·))
    if i + 1 < c.base.nLayers then
      announce S (((needed c (choices c n next)).take plan.guess).map (i + 1, ·))
  D.serve S cap keep plan i sel es
  D.close

@[inherit_doc forward]
def forwardM (ids : Array Nat) : StateT (Pool X) m Unit := do
  D.start ids
  (List.range c.base.nLayers).forM (D.turnM c S cap keep plan ids.size)

@[inherit_doc prefill]
def prefillM (pieces : List (Array Nat)) : StateT (Pool X) m FloatArray := do
  D.reset
  pieces.foldlM (fun _ ids => do D.forwardM c S cap keep plan ids; D.logits (ids.size - 1)) .empty

@[inherit_doc write]
def writeM : Nat → FloatArray → StateT (Pool X) m (List Nat)
  | 0, _ => pure []
  | count + 1, l => do
    let t := Decode.argmax l
    D.forwardM c S cap keep plan #[t]
    return t :: (← writeM count (← D.logits 0))

@[inherit_doc generate]
def generateM (pieces : List (Array Nat)) (count : Nat) : StateT (Pool X) m (List Nat) := do
  D.writeM c S cap keep plan count (← D.prefillM c S cap keep plan pieces)

end Device

/-! ## lmproof's arithmetic as a device -/

/-- What `cpu` keeps. -/
structure Cpu where
  /-- The rows, how many, and the position of the first. -/
  x : FloatArray := .empty
  n : Nat := 0
  pos : Nat := 0
  past : Past
  /-- Within a layer: the rows as the experts see them, and the experts' sum so far. -/
  rows : Array FloatArray := #[]
  out : Array FloatArray := #[]

/-- The arithmetic of `LMProofExperts.forward`, step by step. -/
def cpu (c : Config) (w : Weights) : Device (StateM Cpu) where
  reset := set { past := .empty c : Cpu }
  start ids := modify fun s =>
    { x := embedPacked c.base.vocab c.base.dModel ids w.embed, n := ids.size, pos := s.past.len
      past := { s.past with len := s.past.len + ids.size } }
  attend i := do
    let s ← get
    let B := w.blocks[i]!
    let (x, K, V) := LMProofExperts.attend c B s.pos s.n s.x s.past.keys[i]! s.past.values[i]!
    let (rows, l) := scored c B s.n x
    set { s with x, rows, out := Array.replicate s.n (zeros c.base.dModel)
                 past := { s.past with keys := s.past.keys.set! i K, values := s.past.values.set! i V } }
    return (l, if i + 1 < c.base.nLayers then (scored c w.blocks[i + 1]! s.n x).2 else .empty)
  expert e sel E := modify fun s => { s with out := addExpert c s.rows sel e E s.out }
  close := modify fun s => { s with x := ProofFormer.AD.addArr s.x (Moe.ofRows s.out), rows := #[], out := #[] }
  logits r := do return LMProofExperts.logits c w (← get).x r

end LMProofExperts
