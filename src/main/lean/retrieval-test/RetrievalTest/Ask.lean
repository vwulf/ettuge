import LMProof.HfTokenizer
import LMProofMlx.Llama
import RetrievalTest.Questions

/-!
# Asking a model

SmolLM2-Instruct on MLX, a question at a time: the prompt as its chat template writes it, and the likeliest token each time, at
most 32 of them.
-/

namespace RetrievalTest

open Lean (Json ToJson FromJson toJson fromJson?)
open MlxProof LMProofMlx

/-- What a model is shown with the question. -/
inductive Cond where
  | none | right | wrong | top1 | top5 | rev5 | five
  deriving BEq, Repr, Inhabited, Hashable

def Cond.all : List Cond := [.none, .right, .wrong, .top1, .top5, .rev5, .five]

def Cond.name : Cond → String
  | .none => "none" | .right => "right" | .wrong => "wrong" | .top1 => "top1" | .top5 => "top5" | .rev5 => "rev5" | .five => "five"

def Cond.of? (name : String) : Option Cond := all.find? (·.name == name)

def Item.shown (i : Item) : Cond → List String
  | .none => [] | .right => [i.right] | .wrong => [i.wrong] | .top1 => i.top5.take 1 | .top5 => i.top5
  | .rev5 => i.top5.reverse | .five => i.five

/-- What the user says. -/
def request (question : String) : List String → String
  | [] => s!"Answer the question in a few words.\n\nQuestion: {question}"
  | ps => s!"Answer the question in a few words, using the text below.\n\n{"\n\n".intercalate ps}\n\nQuestion: {question}"

/-- SmolLM2-Instruct's chat template, for one message of a user. -/
def chat (text : String) : String :=
  "<|im_start|>system\nYou are a helpful AI assistant named SmolLM, trained by Hugging Face<|im_end|>\n" ++
  s!"<|im_start|>user\n{text}<|im_end|>\n<|im_start|>assistant\n"

/-- UTF-8 with � for each byte that is in no character. -/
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

#guard lossy ("ಕ a".toUTF8.extract 1 5) == "\ufffd\ufffd a"

/-- An answer, as it is written to a file. -/
structure Answer where
  id : String
  cond : String
  out : String
  deriving ToJson, FromJson, Repr, BEq, Inhabited

def readAnswers (path : System.FilePath) : IO (Array Answer) := do
  (← IO.FS.lines path).filter (!·.isEmpty) |>.mapM fun line => IO.ofExcept (Json.parse line >>= fromJson?)

/-- A model ready to be asked. -/
structure Reader where
  tok : LMProof.HfTokenizer.Tokenizer
  /-- The token that ends an answer. -/
  stop : Nat
  {D : Dev} {t : DType} {b : LMProof.Model.Config}
  net : Net D t b

def Reader.open (t : DType) (dir : System.FilePath) : IO Reader := do
  let config ← IO.ofExcept (Json.parse (← IO.FS.readFile (dir / "config.json")))
  let stop ← IO.ofExcept (config.getObjVal? "eos_token_id" >>= Json.getNat?)
  let D := if ← hasGpu () then Dev.gpu else .cpu
  let ⟨_, net⟩ ← openLlama D t dir
  return { tok := ← LMProof.HfTokenizer.load (dir / "tokenizer.json"), stop, net }

def Reader.ids (R : Reader) (text : String) : IO (Array Nat) := do
  let some ids := R.tok.encode text | throw (.userError s!"a byte of this text is not in the vocabulary: {text}")
  return ids.toArray

/-- The answer to a prompt. -/
def Reader.answer (R : Reader) (prompt : Array Nat) (most : Nat := 32) : IO String := do
  let out ← R.net.generate [prompt] most (· == R.stop)
  let special := R.tok.specials.map (·.2)
  return lossy ⟨(R.tok.decode (out.filter (!special.contains ·)).toList).toArray⟩

/-- Ask every item under every condition, and write a line for each answer. Those that `out` has already are not asked again, so
a run that was stopped goes on. -/
def askAll (R : Reader) (items : Array Item) (conds : List Cond) (out : System.FilePath) : IO Unit := do
  let have' ← if ← out.pathExists then readAnswers out else pure #[]
  let done := Std.HashSet.ofArray (have'.map fun a => (a.id, a.cond))
  let jobs := (items.flatMap fun i => (conds.map (i, ·)).toArray).filter fun (i, c) => !done.contains (i.id, c.name)
  let file ← IO.FS.Handle.mk out .append
  let start ← IO.monoMsNow
  let mut tokens := 0
  for ((i, c), n) in jobs.zipIdx 1 do
    let prompt ← R.ids (chat (request i.question (i.shown c)))
    tokens := tokens + prompt.size
    file.putStrLn (toJson ({ id := i.id, cond := c.name, out := ← R.answer prompt } : Answer)).compress
    file.flush
    if n % 50 == 0 || n == jobs.size then
      IO.println s!"{n} of {jobs.size} answers, {tokens} tokens read, {((← IO.monoMsNow) - start) / 1000} s"
      (← IO.getStdout).flush

end RetrievalTest
