import EleAi.ChatServer
import LMProof.HfTokenizer
import LMProofMlx.Qwen3

/-!
# Speaker: SmolLM2 or Qwen3 on MLX as a `Talker`

The handler behind the model server. Each text that is being written has its own keys and values, so the texts do not
touch each other, and a token more of one costs the same whoever else is there.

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
  /-- The next token. It may still be on its way. -/
  token : Arr D .u32 [1]
  /-- How many more there may be. -/
  left  : Nat
  /-- The beginning of a character. -/
  bytes : ByteArray := .empty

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

/-- A prompt is worth keeping if so many of its tokens were new. -/
def long : Nat := 256

/-- Read a prompt, 128 tokens at a time, and not what is kept of it. -/
def Speaker.start (S : Speaker) (ids : Array Nat) (most : Nat) : IO Nat := do
  let room := ids.size + most
  let kept ← S.kept.get
  -- The last token is always read, since the answer begins with what follows it.
  let best := kept.foldl (fun (n, K?) K => let m := min (alike K.ids ids) (ids.size - 1); if m > n then (m, some K) else (n, K?)) ((0, none) : Nat × Option (Kept S.D S.t S.b))
  let mut past : Past S.D S.t S.b room := match best with
    | (n, some K) => K.take n room
    | _ => .empty S.b room
  let mut row : Arr S.D S.t [1, S.b.vocab] := .full 0 _
  for i in [0:(ids.size - best.1 + 127) / 128] do
    let part := ids.extract (best.1 + 128 * i) (best.1 + 128 * (i + 1))
    let (x, p) ← S.net.feed past part
    past := p
    if h : part.size - 1 + 1 ≤ part.size then row := S.net.logits (x.slice (part.size - 1) 1 h)
    Raw.eval (past.kv.flatMap fun (k, v) => #[k.raw, v.raw]) false
  if ids.size - best.1 > long then S.kept.set (({ ids, room, past } :: kept).take S.keep)
  let token := Arr.argmax (s := [1]) row
  evalLater #[token.raw]
  S.texts.modifyGet fun (n, m) => (n, n + 1, m.insert n { room, past, token, left := most })

/-- One token more. The one after it is begun at once, so that it can be worked on while others have their turn. -/
def Speaker.step (S : Speaker) (id : Nat) : IO (Except String Talker.Step) := do
  let some x := (← S.texts.get).2[id]? | return .error "there is no such text"
  let some now := (← x.token.nats)[0]? | return .error "no token"
  if now == S.stop then return .ok { text := (characters x.bytes true).1, ended := some "stop", token := false }
  let last := x.left ≤ 1
  let special := S.tok.specials.any (·.2 == now)
  let (text, bytes) := characters (if special then x.bytes else x.bytes ++ ⟨(S.tok.decode [now]).toArray⟩) last
  if last then return .ok { text, ended := some "length" }
  if h : x.past.len + 1 ≤ x.room then
    let (row, past) := S.net.forward x.past x.token h
    let token := Arr.argmax (s := [1]) (S.net.logits row)
    evalLater #[token.raw]
    S.texts.modify fun (n, m) => (n, m.insert id { x with past, token, left := x.left - 1, bytes })
    return .ok { text }
  else return .error "there is no room for more"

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
  | .step id => do try S.step id catch e => return .error (toString e)
  | .drop id => S.texts.modify fun (n, m) => (n, m.erase id)

end
end LMProofCluster
