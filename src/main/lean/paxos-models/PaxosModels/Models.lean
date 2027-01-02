import LMProof.HfTokenizer
import LMProofMlx.Qwen3
import PaxosModels.Carrier

/-!
# A model as an agent

One copy of a model's weights serves every agent that is this model. What is an agent's own is its conversation: the protocol, and then every
message that it was brought, with its own answers. That is kept as keys and values, so a turn reads only the new line.
-/

namespace PaxosModels

open Lean (Json)
open MlxProof LMProofMlx
open LMProof.HfTokenizer (Tokenizer)

/-- A model in memory. -/
structure Brain where
  name : String
  tok : Tokenizer
  stop : Nat
  /-- Qwen3's template has an empty thought before an answer that is to be given at once. -/
  thought : String
  {D : Dev} {t : DType} {b : LMProof.Model.Config}
  net : Net D t b

/-- In 16-bit numbers on a GPU, in which the models are published, and in 32-bit ones on a CPU, which is faster there. -/
def Brain.open (name : String) (dir : System.FilePath) : IO Brain := do
  let config ← LMProof.HfJson.load pure (dir / "config.json")
  let gpu ← hasGpu ()
  let D := if gpu then Dev.gpu else .cpu
  let ⟨_, net⟩ ← openDecoder D (if gpu then .bf16 else .f32) dir
  let qwen := LMProof.HfJson.str? config "model_type" == some "qwen3"
  return {
    name, net, tok := ← LMProof.HfTokenizer.load (dir / "tokenizer.json")
    -- Both templates end a message with this sign.
    stop := ← IO.ofExcept (LMProof.HfJson.nat config "eos_token_id")
    thought := if qwen then "<think>\n\n</think>\n\n" else "" }

def Brain.ids (B : Brain) (text : String) : IO (Array Nat) := do
  let some ids := B.tok.encode text | throw (.userError s!"{B.name} has no token for a byte of: {text}")
  return ids.toArray

/-- UTF-8, with � for each byte that is in no character. -/
def lossy (bytes : ByteArray) : String := Id.run do
  let mut out := ""
  let mut i := 0
  while i < bytes.size do
    let mut n := 0
    for k in [1:5] do
      if n == 0 && i + k ≤ bytes.size then
        if let some s := String.fromUTF8? (bytes.extract i (i + k)) then
          out := out ++ s
          n := k
    if n == 0 then out := out.push '\ufffd'
    i := i + max n 1
  return out

/-- A conversation so far. -/
structure Talk (D : Dev) (t : DType) (b : LMProof.Model.Config) where
  room : Nat
  past : Past D t b room

/-- Keys and values with more room. -/
def Talk.widen {D : Dev} {t : DType} {b : LMProof.Model.Config} (T : Talk D t b) (room : Nat) : Talk D t b :=
  if h : 0 + T.room ≤ room then
    { room, past := { len := T.past.len, kv := T.past.kv.map fun (k, v) =>
        ((Arr.full 0 [b.nKv, room, b.headDim]).update₂ k 0 h, (Arr.full 0 [b.nKv, room, b.headDim]).update₂ v 0 h) } }
  else T

/-- The longest answer that is read, in tokens. -/
def longest : Nat := 24

/-- Read `text`; also what follows its last token. -/
def Brain.read (B : Brain) (T : Talk B.D B.t B.b) (text : String) (room := 0) : IO (Arr B.D B.t [1, B.b.vocab] × Talk B.D B.t B.b) := do
  let ids ← B.ids text
  -- With room for an answer.
  let need := T.past.len + ids.size + 8 + longest + room
  let T := if need ≤ T.room then T else T.widen ((need / 512 + 1) * 512)
  let mut past := T.past
  let mut row : Arr B.D B.t [1, B.b.vocab] := .full 0 _
  for i in [0:(ids.size + 127) / 128] do
    let part := ids.extract (128 * i) (128 * (i + 1))
    let (x, p) ← B.net.feed past part
    past := p
    if h : part.size - 1 + 1 ≤ part.size then row := B.net.logits (x.slice (part.size - 1) 1 h)
    Raw.eval (past.kv.flatMap fun (k, v) => #[k.raw, v.raw]) false
  return (row, { room := T.room, past })

/-- The longest thought, in tokens. One that is longer is broken off there. -/
def thinking : Nat := 600

/-- The thought of a model that has them. -/
def Brain.think (B : Brain) (T : Talk B.D B.t B.b) (text : String) : IO String := do
  let (row, T) ← B.read T (text ++ "<think>\n") (thinking + 8)
  let out ← B.net.write thinking row T.past (stop := fun id => id == B.stop || (B.tok.decode [id]) == "</think>".toUTF8.toList)
  return (lossy ⟨(B.tok.decode out.toList).toArray⟩ |>.splitOn "</think>").headD ""

/-- Read `text` and answer with a line: the answer, and the conversation before it. -/
def Brain.answer (B : Brain) (T : Talk B.D B.t B.b) (text : String) : IO (String × Talk B.D B.t B.b) := do
  let (start, T) ← B.read T text
  let thought ← B.ids B.thought
  if thought.size > 8 then throw (.userError "no room for the thought")
  let mut past := T.past
  let mut row := start
  let before := past
  if h : thought.size - 1 + 1 ≤ thought.size then
    let (x, p) ← B.net.feed past thought
    past := p
    row := B.net.logits (x.slice (thought.size - 1) 1 h)
  -- An answer is one line.
  let out ← B.net.write longest row past (stop := fun id => id == B.stop || (B.tok.tbl id).contains 10)
  let special := B.tok.specials.map (·.2)
  return (lossy ⟨(B.tok.decode (out.filter (!special.contains ·)).toList).toArray⟩, { room := T.room, past := before })

/-- Read `text` and answer with one of `options`: token by token the likeliest one with which one of them goes on. -/
def Brain.pick (B : Brain) (T : Talk B.D B.t B.b) (text : String) (options : List String) : IO String := do
  let (start, T) ← B.read T text
  let mut past := T.past
  let mut row := start
  let feed := fun (past : Past B.D B.t B.b T.room) (ids : Array Nat) => do
    let (x, p) ← B.net.feed past ids
    if h : ids.size - 1 + 1 ≤ ids.size then return (B.net.logits (x.slice (ids.size - 1) 1 h), p) else throw (.userError "nothing to read")
  let thought ← B.ids B.thought
  if thought.size > 0 then (row, past) ← feed past thought
  let mut left ← options.mapM fun o => return (o, (← B.ids o).push B.stop)
  for k in [0:longest] do
    let next := (left.map (·.2.getD k B.stop)).eraseDups
    let scores ← row.floats
    let best := next.foldl (fun (a : Nat) n => if scores[n]! > scores[a]! then n else a) (next.headD B.stop)
    left := left.filter (·.2.getD k B.stop == best)
    if left.length ≤ 1 then break
    (row, past) ← feed past #[best]
  return (left.headD ("", #[])).1

/-- An agent that is this model and was told `prompt`, and remembers nothing else if `fresh`. As in the templates, a thought is not kept in the conversation. -/
def Brain.agent (B : Brain) (prompt : String) (fresh := false) (think := false) (thought? : String → IO Unit := fun _ => pure ()) : IO Agent := do
  let talk ← IO.mkRef ({ room := 0, past := .empty B.b 0 } : Talk B.D B.t B.b)
  -- What has been said and not read yet.
  let unread ← IO.mkRef s!"<|im_start|>system\n{prompt}<|im_end|>\n"
  let forget := do
    talk.set { room := 0, past := .empty B.b 0 }
    unread.set s!"<|im_start|>system\n{prompt}<|im_end|>\n"
  let turn := fun (line : String) => return s!"{← unread.get}<|im_start|>user\n{line}<|im_end|>\n<|im_start|>assistant\n"
  let ask := fun line => do
    let text ← turn line
    if think && B.thought != "" then
      let thought ← B.think (← talk.get) text
      thought? thought
      return (← { B with thought := "" }.answer (← talk.get) s!"{text}<think>\n{thought.trimAscii}\n</think>\n\n").1
    return (← B.answer (← talk.get) text).1
  if fresh then
    -- The prompt itself is read only once.
    let before ← unread.get
    let (_, T) ← B.read (← talk.get) before
    talk.set T
    unread.set ""
  return {
    name := B.name
    hear := if fresh then ask else fun line => do
      let (a, T) ← B.answer (← talk.get) (← turn line)
      talk.set T
      unread.set s!"{a}<|im_end|>\n"
      return a
    ask
    -- What was said is gone. One that remembers nothing has nothing to lose but the notes, and those are its program's.
    restart := fun _ => if fresh then pure () else forget
    pick := if fresh then some fun line options => do B.pick (← talk.get) (← turn line) options else none }

end PaxosModels
