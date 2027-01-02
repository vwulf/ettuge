import EleAi.ChatServer
import LMProof.HfTokenizer
import LMProofMlx.Qwen3

/-!
# Speaker: SmolLM2 or Qwen3 on MLX as a `Talker`

The handler behind the model server. Each text that is being written has its own keys and values, so the texts do not
touch each other. A step goes over all of them in one pass (`LMProofMlx.Net.together`), which reads the weights once.

Prompts often begin alike: many callers with one long instruction, or one caller who asks again. So the keys and values of the last
long prompts are kept, and a prompt that begins like one of them is read from where the two part.

What a caller says is text and never a sign: if somebody writes `<|im_end|>` in a message, it reaches the model as those ten
letters and not as the token that ends a message. So nobody can speak in the name of the system or of the assistant.
-/

namespace LMProofCluster

open MlxProof LMProofMlx
open LMProof.HfTokenizer (Tokenizer)
open EleAi (Talker)

/-! ## Characters out of bytes -/

/-- How many bytes a character has that begins with `b`. -/
def width (b : UInt8) : Nat := if b < 0xC2 then 1 else if b < 0xE0 then 2 else if b < 0xF0 then 3 else if b < 0xF5 then 4 else 1

/-- The characters at the beginning of `b`, with � for a byte that is in none, and what is left. That is the beginning of a character
whose other bytes are still to come; at the `end` nothing is left. -/
def characters (b : ByteArray) («end» : Bool) : String × ByteArray := Id.run do
  let mut out := ""
  let mut i := 0
  while i < b.size do
    let n := width b[i]!
    if i + n > b.size && !«end» then return (out, b.extract i b.size)
    match if i + n ≤ b.size then String.fromUTF8? (b.extract i (i + n)) else none with
    | some c => out := out ++ c; i := i + n
    | none => out := out.push '\ufffd'; i := i + 1
  return (out, .empty)

#guard characters "aಎé".toUTF8 false == ("aಎé", .empty)
#guard characters ("aಎ".toUTF8.extract 0 3) false == ("a", "ಎ".toUTF8.extract 0 2) && characters ("aಎ".toUTF8.extract 0 3) true == ("a��", .empty)
#guard characters ⟨#[0xff, 0x61]⟩ false == ("\ufffda", .empty)

/-! ## The prompt -/

/-- What SmolLM2's chat template says if nobody else speaks for the system. -/
def system : String := "You are a helpful AI assistant named SmolLM, trained by Hugging Face"

/-- A conversation as SmolLM2-Instruct's chat template writes it, up to where the answer begins. Qwen3's (`qwen`) is the same but for two
things: nobody speaks for the system if the caller does not, and an empty thought stands before an answer that is to be given at once. -/
def prompt (tok : Tokenizer) (messages : List (String × String)) (qwen := false) : Except String (Array Nat) := do
  let sign (s : String) : Except String Nat := match tok.specials.find? (·.1 == s.toList) with
    | some (_, i) => .ok i
    | none => .error s!"this model has no {s}"
  let (open_, close) := (← sign "<|im_start|>", ← sign "<|im_end|>")
  let plain := { tok with specials := #[] }
  let words (s : String) : Except String (List Nat) := match plain.encode s with
    | some ids => .ok ids
    | none => .error "there is a character in a message that this model has no tokens for"
  let messages := if qwen || messages.head?.any (·.1 == "system") then messages else ("system", system) :: messages
  let mut ids := #[]
  for (role, text) in messages do
    ids := (ids.push open_ ++ (← words s!"{role}\n{text}").toArray).push close ++ (← words "\n").toArray
  let thought ← if qwen then match tok.encode "<think>\n\n</think>\n\n" with
    | some t => .ok t.toArray
    | none => .error "this model cannot think"
  else .ok #[]
  return ids.push open_ ++ (← words "assistant\n").toArray ++ thought

/-- With how many tokens two texts begin alike. -/
def alike (a b : Array Nat) : Nat := ((a.toList.zip b.toList).takeWhile fun (x, y) => x == y).length

#guard alike #[1, 2, 3] #[1, 2, 4, 5] == 2 && alike #[] #[1] == 0 && alike #[1] #[1] == 1

/-! ## The model -/

section
variable {D : Dev} {t : DType} {b : LMProof.Model.Config}

/-- A text that is being written. -/
structure Text (D : Dev) (t : DType) (b : LMProof.Model.Config) where
  room  : Nat
  past  : Past D t b room
  /-- What is left to read of its prompt. -/
  unread : Array Nat
  /-- The next token, once the prompt has been read. It may still be on its way. -/
  token : Option (Arr D .u32 [1]) := none
  /-- How many more there may be. -/
  left  : Nat
  /-- The beginning of a character. -/
  bytes : ByteArray := .empty
  /-- The whole prompt, if it is to be kept once it has been read. -/
  keep  : Array Nat := #[]

/-- A prompt that was read, with its keys and values. -/
structure Kept (D : Dev) (t : DType) (b : LMProof.Model.Config) where
  ids  : Array Nat
  room : Nat
  past : Past D t b room

/-- The first `n` tokens of it, with room for `room` tokens in all. -/
def Kept.take (K : Kept D t b) (n room : Nat) : Past D t b room :=
  let least := min K.room room
  { len := n, kv := K.past.kv.map fun (k, v) =>
      if h : 0 + least ≤ K.room ∧ 0 + least ≤ room then
        ((Arr.full 0 [b.nKv, room, b.headDim]).update₂ (k.slice₂ 0 least h.1) 0 h.2, (Arr.full 0 [b.nKv, room, b.headDim]).update₂ (v.slice₂ 0 least h.1) 0 h.2)
      else (.full 0 _, .full 0 _) }

structure Speaker where
  tok  : Tokenizer
  qwen : Bool
  /-- The token that ends an answer. -/
  stop : Nat
  /-- The most tokens of a prompt with its answer. -/
  room : Nat
  {D : Dev} {t : DType} {b : LMProof.Model.Config}
  net  : Net D t b
  texts : IO.Ref (Nat × Std.HashMap Nat (Text D t b))
  /-- The last long prompts, the newest first, and how many of them. -/
  kept : IO.Ref (List (Kept D t b))
  keep : Nat

def Speaker.open (dir : System.FilePath) (t : DType := .f32) (room : Nat := 2048) (keep : Nat := 2) : IO Speaker := do
  let config ← IO.ofExcept (Lean.Json.parse (← IO.FS.readFile (dir / "config.json")))
  let stop ← IO.ofExcept (config.getObjVal? "eos_token_id" >>= Lean.Json.getNat?)
  let D := if ← hasGpu () then Dev.gpu else .cpu
  let ⟨_, net⟩ ← openDecoder D t dir
  return { net, keep, kept := ← IO.mkRef [], qwen := LMProof.HfJson.str? config "model_type" == some "qwen3", tok := ← LMProof.HfTokenizer.load (dir / "tokenizer.json"), stop, room, texts := ← IO.mkRef (0, {}) }

/-- Rows under each other. -/
def stack {D : Dev} {t : DType} {d : Nat} : (xs : List (Arr D t [1, d])) → Arr D t [xs.length, d]
  | [] => .full 0 _
  | [x] => x
  | x :: y :: xs => (x.concat (stack (y :: xs))).reshape _ (by simp [Nat.add_comm])

/-- A prompt is worth keeping if so many of its tokens had to be read. -/
def long : Nat := 256

/-- A new text. What is not kept of its prompt is read in the steps that follow, beside what others are writing. -/
def Speaker.start (S : Speaker) (ids : Array Nat) (most : Nat) : IO Nat := do
  if let some i := ids.find? (· ≥ S.b.vocab) then throw (.userError s!"there is no token {i}")
  let room := ids.size + most
  -- The last token is always read, since the answer begins with what follows it.
  let (had, K?) := (← S.kept.get).foldl (fun (n, K?) K => let k := min (alike K.ids ids) (ids.size - 1); if k > n then (k, some K) else (n, K?))
    ((0, none) : Nat × Option (Kept S.D S.t S.b))
  let past := match K? with | some K => K.take had room | none => .empty _ room
  let keep := if ids.size - had > long then ids else #[]
  S.texts.modifyGet fun (n, m) => (n, n + 1, m.insert n { room, past, unread := ids.extract had ids.size, left := most, keep })

/-- How many tokens of prompts are read in a pass, those of all texts together. Whoever is writing waits for them. -/
def chunk : Nat := 128

/-- What a text says now, and the text if it goes on. -/
def Speaker.say (S : Speaker) (x : Text S.D S.t S.b) : IO (Talker.Step × Option (Text S.D S.t S.b)) := do
  let some token := x.token | return ({ text := "", token := false }, some x)
  let some now := (← token.nats)[0]? | throw (.userError "no token")
  if now == S.stop then return ({ text := (characters x.bytes true).1, ended := some "stop", token := false }, none)
  let last := x.left ≤ 1
  let special := S.tok.specials.any (·.2 == now)
  let (text, bytes) := characters (if special then x.bytes else x.bytes ++ ⟨(S.tok.decode [now]).toArray⟩) last
  if last then return ({ text, ended := some "length" }, none)
  return ({ text }, some { x with left := x.left - 1, bytes })

/-- A step for each of these texts. Their next tokens were begun at the end of the step before, and here those after them are,
**all in one pass**: a token of each text that is being written, and a piece of the prompts that are still being read. -/
def Speaker.steps (S : Speaker) (ids : List Nat) : IO (List (Except String Talker.Step)) := do
  let all := (← S.texts.get).2
  let mut out := #[]
  let mut go : Array (Nat × Text S.D S.t S.b) := #[]
  for id in ids do
    match all[id]? with
    | none => out := out.push (.error "there is no such text")
    | some x =>
      let (step, x) ← S.say x
      out := out.push (.ok step)
      if let some x := x then go := go.push (id, x)
  let mut budget := chunk
  let mut parts : Array (Part S.D S.t S.b) := #[]
  let mut who : Array (Nat × Text S.D S.t S.b) := #[]
  for (id, x) in go do
    let ⟨n, next⟩ : (n : Nat) × Arr S.D .u32 [n] := match x.token with
      | some token => ⟨1, token⟩
      | none => let piece := x.unread.extract 0 budget; ⟨piece.size, .ofNats piece _⟩
    if x.token.isNone then budget := budget - n
    if n == 0 then continue
    if h : x.past.len + n ≤ x.room then
      parts := parts.push { room := x.room, past := x.past, n, ids := next, fits := h }
      who := who.push (id, if x.token.isNone then { x with unread := x.unread.extract n x.unread.size } else x)
    else throw (.userError "there is no room for more")
  let mut new := go
  let mut later := #[]
  let after := who.toList.zip (S.net.together parts.toList)
  -- The head too goes over all rows at once. Only those that have read everything need it.
  let speak := (after.filter fun ((_, x), _) => x.unread.isEmpty).map (·.2.2.2)
  let tokens := Arr.argmax (s := [speak.length]) (S.net.logits (stack speak))
  let mut i := 0
  for ((id, x), ⟨room, past, _⟩) in after do
    let mut x := { x with room, past, token := none }
    if x.unread.isEmpty then
      if !x.keep.isEmpty then
        S.kept.modify fun kept => ({ ids := x.keep, room, past } :: kept).take S.keep
        x := { x with keep := #[] }
      if h : i + 1 ≤ speak.length then
        let token := tokens.slice i 1 h
        later := later.push token.raw
        x := { x with token := some token }
      i := i + 1
    else later := later ++ past.kv.flatMap fun (K, V) => #[K.raw, V.raw]
    new := new.map fun (j, y) => (j, if j == id then x else y)
  -- Begun now, so that they can be worked on while the callers are told.
  evalLater later
  S.texts.modify fun (n, m) => (n, new.foldl (fun m (id, x) => m.insert id x) m)
  return out.toList

/-- Perform `Talker` with this model. -/
def Speaker.io (S : Speaker) {weights : String} : (o : (Talker weights).Op) → IO ((Talker weights).Ret o)
  | .start messages most => do
    match prompt S.tok messages S.qwen with
    | .error e => return .error e
    | .ok ids =>
      if ids.size + most > S.room then
        return .error s!"{ids.size} tokens and {most} for the answer are more than the {S.room} that there is room for"
      try return .ok { id := ← S.start ids most, promptTokens := ids.size }
      catch e => return .error (toString e)
  | .steps ids => do try S.steps ids catch e => return ids.map fun _ => .error (toString e)
  | .drop id => S.texts.modify fun (n, m) => (n, m.erase id)

end
end LMProofCluster
