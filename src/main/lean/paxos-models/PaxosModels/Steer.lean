import PaxosModels.Changed
import PaxosModels.Models

/-!
# A rule told by an edit of what was read

After a model has read its prompt, the values that it kept for the last token are changed once, in every layer, and then it answers
(KV cache steering, arXiv:2507.08799). The change is a mean difference: what the model keeps after prompts of one kind, less what it keeps
after prompts of the other kind, on the same questions. It is learned on questions that are not the ones it is scored on.

Nothing here is needed for safety: `guarded_agreement` holds for agents that answer anything at all.
-/

namespace PaxosModels

open MlxProof LMProofMlx

/-- One token's values, of each layer. -/
abbrev Mark (D : Dev) (t : DType) (b : LMProof.Model.Config) := Array (Arr D t [b.nKv, 1, b.headDim])

section
variable {D : Dev} {t : DType} {b : LMProof.Model.Config} {room : Nat}

/-- The values of the token read last. -/
def lastValues (p : Past D t b room) : IO (Mark D t b) := do
  if h : p.len - 1 + 1 ≤ room then
    let m := p.kv.map fun (_, v) => v.slice₂ (p.len - 1) 1 h
    Raw.eval (m.map (·.raw)) false
    return m
  else throw (.userError "nothing was read")

/-- The same past, with `c` times `m` added to the values of the token read last. -/
def edited (p : Past D t b room) (m : Mark D t b) (c : Float) : Past D t b room :=
  if h : p.len - 1 + 1 ≤ room then
    { p with kv := (p.kv.zip m).map fun ((k, v), x) => (k, v.update₂ (v.slice₂ (p.len - 1) 1 h + x * .const c) (p.len - 1) h) }
  else p

/-- `x` and `c` times `y`. -/
def Mark.plus (x y : Mark D t b) (c : Float) : IO (Mark D t b) := do
  let m := (x.zip y).map fun (x, y) => x + y * .const c
  Raw.eval (m.map (·.raw)) false
  return m

end

/-- A model that has read a system prompt. -/
structure Told (B : Brain) where
  talk : Talk B.D B.t B.b

def Brain.told (B : Brain) (prompt : String) : IO (Told B) := do
  return ⟨(← B.read { room := 0, past := .empty B.b 0 } s!"<|im_start|>system\n{prompt}<|im_end|>\n").2⟩

/-- Read a question up to the last token before the answer, which is left. -/
def Told.ask {B : Brain} (T : Told B) (question : String) : IO (Nat × Talk B.D B.t B.b) := do
  let ids := (← B.ids s!"<|im_start|>user\n{question}<|im_end|>\n<|im_start|>assistant\n") ++ (← B.ids B.thought)
  let need := T.talk.past.len + ids.size + longest + 8
  let K := if need ≤ T.talk.room then T.talk else T.talk.widen ((need / 512 + 1) * 512)
  let (_, past) ← B.net.feed K.past ids.pop
  Raw.eval (past.kv.flatMap fun (k, v) => #[k.raw, v.raw]) false
  return (ids.back!, { room := K.room, past })

/-- The answer to a question that was read, after the edit if there is one. -/
def Brain.say (B : Brain) (read : Nat × Talk B.D B.t B.b) (edit : Option (Mark B.D B.t B.b × Float) := none) : IO String := do
  let (last, K) := read
  let past := match edit with | some (m, c) => edited K.past m c | none => K.past
  let (x, past) ← B.net.feed past #[last]
  let row := B.net.logits x
  let out ← B.net.write longest row past (stop := fun id => id == B.stop || (B.tok.tbl id).contains 10)
  let special := B.tok.specials.map (·.2)
  return lossy ⟨(B.tok.decode (out.filter (!special.contains ·)).toList).toArray⟩

/-- The mean difference between what is kept after the questions of `pairs`: the first told one way, the second another. -/
def difference {B : Brain} (yes no : Told B) (pairs : List (String × String)) : IO (Mark B.D B.t B.b) := do
  let mut sum : Mark B.D B.t B.b := (Array.range B.b.nLayers).map fun _ => .full 0 _
  for (a, b) in pairs do
    sum ← sum.plus (← lastValues (← yes.ask a).2.past) 1
    sum ← sum.plus (← lastValues (← no.ask b).2.past) (-1)
  Mark.plus ((Array.range B.b.nLayers).map fun _ => .full 0 _) sum (1 / (max 1 pairs.length).toFloat)

namespace Changed

/-- The questions of the examples, each with what is due under `b`. -/
def Family.answered (f : Family) (b : Book) : List (String × String) := (f.shots .fair ++ f.shots .usual).map fun a => (a.text, a.due b)

/-- The rule that an edit is to lead away from. -/
def Family.rival (f : Family) (b : Book) : Book := if b == usual then f.changed.headD usual else usual

end Changed

end PaxosModels
