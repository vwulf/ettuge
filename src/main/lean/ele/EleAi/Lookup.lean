import EleAi.AI

/-!
# Looking something up, and saying where the answer is from

A small model knows few facts, and is a poor judge of which ones it knows. Asked
whether a passage answers a question, or told that it may say "not in the text", it does
little better than guess (`lmproof-search`'s README has the numbers). So here the model
only does what it is good at, reading a passage. The rest is decided around it:

| Decision | Who takes it |
|---|---|
| Is there anything to read? | the search: its best passage must score `Rule.least` or more |
| Does the answer come from the passage? | words: at least half of what the answer adds to the question must be in it |
| Which sentence shows it? | words: the one with the most of them, copied out of the passage |
| Nothing fits | the reply is `nothing`, or, if `Rule.memory` is set, what the model says unaided, marked as such |

What a search is, and what its scores mean, is up to the caller.

## What is proved

A `Cite` cannot be made without its proofs: its passage is one that the search found, it
scored high enough, and its quote stands in the passage, letter for letter. `answer` asks
the model at most once, or twice with `memory` (`answer_calls`).

Not proved, because no proof could: that the passage is true, or that the quoted sentence
supports the answer. That is measured.
-/

namespace EleAi.Lookup

open Ele

/-- A piece of a document. -/
structure Passage where
  /-- Where it is from: a page, a file, an address. -/
  source : String
  text   : String
  deriving Repr, BEq, Inhabited

/-- A passage that a search found, and how well it fits. -/
structure Found where
  passage : Passage
  score   : Int
  deriving Repr, BEq, Inhabited

/-! ## Words and sentences -/

/-- Letters and digits. All of Latin-1's letters and everything beyond count, except
the general punctuation (dashes, curly quotes). -/
def inWord (c : Char) : Bool :=
  c.isAlphanum || (c.toNat ≥ 0xC0 && !(0x2000 ≤ c.toNat && c.toNat < 0x2070))

/-- The words of a text, in lower case. -/
def words (s : String) : List String :=
  ((s.toList.map fun c => if inWord c then c.toLower else ' ').splitBy fun a b => (a == ' ') == (b == ' '))
    |>.filterMap fun w => if w.contains ' ' then none else some (String.ofList w)

/-- Words that say nothing about where an answer is from. -/
def commonWords : List String :=
  ("a an the of in on at to for and or is was were are be been by with from as it its that this which " ++
   "who what when where how many much did does do has have had not no s they their his her he she").splitOn " "

/-- Whether a sentence ends at `c`: a full stop, question or exclamation mark, then a
space and neither a small letter nor a digit (as in *ca. 950*). -/
def endsAt (c : Char) : List Char → Bool
  | w :: n :: _ => (c == '.' || c == '?' || c == '!') && w.isWhitespace && !n.isLower && !n.isDigit
  | _ => false

/-- The sentences of a text; `acc` holds the start of the current one, backwards. -/
def sentencesFrom (acc : List Char) : List Char → List (List Char)
  | [] => [acc.reverse]
  | c :: rest =>
    if endsAt c rest then (c :: acc).reverse :: sentencesFrom [] rest else sentencesFrom (c :: acc) rest

def sentences (s : List Char) : List (List Char) := sentencesFrom [] s

theorem flatten_sentencesFrom (acc s : List Char) : (sentencesFrom acc s).flatten = acc.reverse ++ s := by
  induction s generalizing acc with
  | nil => simp [sentencesFrom]
  | cons c rest ih => unfold sentencesFrom; split <;> simp [ih]

/-- The sentences put back together are the text. -/
theorem flatten_sentences (s : List Char) : (sentences s).flatten = s := by
  simp [sentences, flatten_sentencesFrom]

theorem infix_of_mem_flatten {α : Type} {x : List α} {xs : List (List α)} (h : x ∈ xs) : x <:+: xs.flatten := by
  obtain ⟨a, b, rfl⟩ := List.append_of_mem h
  exact ⟨a.flatten, b.flatten, by simp⟩

/-- The first element for which `f` is largest. -/
def best {α : Type} (f : α → Nat) : List α → Option α
  | [] => none
  | x :: xs => match best f xs with
    | none => some x
    | some y => if f x < f y then some y else some x

theorem best_mem {α : Type} {f : α → Nat} {l : List α} {x : α} (h : best f l = some x) : x ∈ l := by
  induction l generalizing x with
  | nil => simp [best] at h
  | cons a l ih =>
    simp only [best] at h
    split at h
    · simp_all
    · next y hy =>
      split at h
      · exact .tail _ (ih (hy.trans h))
      · simp_all

/-! ## Citing -/

/-- When to answer from a passage. -/
structure Rule where
  /-- The least score of a passage worth reading, on the search's own scale. -/
  least  : Int
  /-- With nothing to cite, say what the model remembers, marked as such. -/
  memory : Bool := false
  /-- How words are told apart. -/
  words  : String → List String := Lookup.words
  common : List String := commonWords

/-- What `answer` says beyond the question: its words that are neither in the question
nor common. -/
def Rule.added (r : Rule) (question answer : String) : List String :=
  (r.words answer).filter fun w => !(r.words question).contains w && !r.common.contains w

/-- At least half of what the answer adds is in the passage. An answer that adds nothing
is not backed by anything. -/
def Rule.Backed (r : Rule) (question answer passage : String) : Prop :=
  let new := r.added question answer
  new ≠ [] ∧ new.length ≤ 2 * (new.filter (r.words passage).contains).length

instance (r : Rule) (q a p : String) : Decidable (r.Backed q a p) := by unfold Rule.Backed; infer_instance

/-- An answer with its source, among the passages `found`. -/
structure Cite (r : Rule) (question : String) (found : List Found) where
  answer : String
  hit    : Found
  /-- A sentence of the passage. -/
  quote  : String
  /-- The passage is one that the search found, -/
  isFound : hit ∈ found
  /-- it scored high enough, -/
  enough  : r.least ≤ hit.score
  /-- it has at least half of what the answer adds to the question, -/
  backed  : r.Backed question answer hit.passage.text
  /-- and the quote stands in it, letter for letter. -/
  inText  : quote.toList <:+: hit.passage.text.toList

/-- The sentence of a passage with the most of an answer's words. -/
def Rule.quote (r : Rule) (question answer passage : String) : List Char :=
  let new := r.added question answer
  ((best (fun s => let ws := r.words (String.ofList s); (new.filter ws.contains).length)
    (sentences passage.toList)).getD []).dropWhile (·.isWhitespace)

theorem Rule.quote_infix (r : Rule) (question answer passage : String) :
    r.quote question answer passage <:+: passage.toList := by
  unfold Rule.quote
  refine (List.dropWhile_suffix _).isInfix.trans ?_
  cases h : best _ (sentences passage.toList) with
  | none => exact List.nil_infix
  | some s => simpa [flatten_sentences] using infix_of_mem_flatten (best_mem h)

/-- The citation of an answer read from `hit`, if it is backed. -/
def cite (r : Rule) (question answer : String) (found : List Found) (hit : Found)
    (isFound : hit ∈ found) (enough : r.least ≤ hit.score) : Option (Cite r question found) :=
  if backed : r.Backed question answer hit.passage.text then
    some { answer, hit, quote := String.ofList (r.quote question answer hit.passage.text), isFound, enough, backed,
           inText := by simpa using r.quote_infix question answer hit.passage.text }
  else none

/-! ## Answering -/

inductive Reply (r : Rule) (question : String) (found : List Found) where
  /-- An answer, with the passage it is from. -/
  | cited (c : Cite r question found)
  /-- What the model says without a source. -/
  | memory (answer : String)
  /-- Nothing that was found answers the question. -/
  | nothing

/-- A question's reply, beside what the search found for it. -/
structure Outcome (r : Rule) (question : String) where
  found : List Found
  /-- What the model said to the best passage, if it was asked, backed or not. -/
  read  : Option String
  reply : Reply r question found

def fromText (question text : String) : String :=
  s!"Answer the question in a few words, using the text below.\n\n{text}\n\nQuestion: {question}"

def fromMemory (question : String) : String :=
  s!"Answer the question in a few words.\n\nQuestion: {question}"

variable {es es' : List Sig} [Remove (Abort AiError) es es']

/-- One completion of one message. -/
def say (opts : GenOptions) (prompt : String) : Pending (LLM :: es) String :=
  (LLM.attempt { messages := [.user prompt], temperature := opts.temperature, maxTokens := opts.maxTokens }).bind
    fun c => (Abort.get c).bind fun c => .pure c.text.trimAscii.toString

/-- With nothing to cite. -/
def otherwise (r : Rule) (opts : GenOptions) (question : String) (found : List Found) (read : Option String := none) :
    Pending (LLM :: es) (Outcome r question) :=
  if r.memory then (say opts (fromMemory question)).bind fun a => .pure ⟨found, read, .memory a⟩
  else .pure ⟨found, read, .nothing⟩

/-- Look a question up and answer it from the best passage, or say that nothing fits. -/
def answer (r : Rule) (search : String → Pending (LLM :: es) (List Found)) (question : String)
    (opts : GenOptions := { maxTokens := some 32 }) : Pending (LLM :: es) (Outcome r question) :=
  (search question).bind fun
    | [] => otherwise r opts question []
    | hit :: more =>
      if enough : r.least ≤ hit.score then
        (say opts (fromText question hit.passage.text)).bind fun a =>
          match cite r question a (hit :: more) hit (.head _) enough with
          | some c => .pure ⟨hit :: more, some a, .cited c⟩
          | none => otherwise r opts question (hit :: more) (some a)
      else otherwise r opts question (hit :: more)

/-! ## How often the model is asked -/

/-- `x` asks the model at most `n` times, whatever the model and the other effects
answer. -/
inductive AtMost {α : Type} : Nat → Pending (LLM :: es) α → Prop where
  | pure {n : Nat} {a : α} : AtMost n (.pure a)
  | ask {n : Nat} {o : LLMOp} {k : Except AiError LLM.Completion → Pending (LLM :: es) α} :
      (∀ c, AtMost n (k c)) → AtMost (n + 1) (.suspend (.inl o) k)
  | other {n : Nat} {u : Union es} {k : Union.Ret es u → Pending (LLM :: es) α} :
      (∀ x, AtMost n (k x)) → AtMost n (.suspend (.inr u) k)

omit [Remove (Abort AiError) es es'] in
theorem AtMost.mono {α : Type} {m n : Nat} {x : Pending (LLM :: es) α} (h : AtMost m x) (le : m ≤ n) :
    AtMost n x := by
  induction h generalizing n with
  | pure => exact .pure
  | ask _ ih =>
    obtain ⟨n, rfl⟩ : ∃ k, n = k + 1 := ⟨n - 1, by omega⟩
    exact .ask fun c => ih c (by omega)
  | other _ ih => exact .other fun x => ih x le

omit [Remove (Abort AiError) es es'] in
theorem AtMost.bind {α β : Type} {m n : Nat} {x : Pending (LLM :: es) α} {f : α → Pending (LLM :: es) β}
    (hx : AtMost m x) (hf : ∀ a, AtMost n (f a)) : AtMost (m + n) (x.bind f) := by
  induction hx with
  | pure => exact (hf _).mono (by omega)
  | @ask m _ _ _ ih => rw [show m + 1 + n = (m + n) + 1 by omega]; exact .ask ih
  | other _ ih => exact .other ih

theorem say_atMost (opts : GenOptions) (prompt : String) : AtMost 1 (say (es := es) opts prompt) := by
  refine .ask fun c => ?_
  cases c with
  | ok c => exact .pure
  | error e => exact .other fun x => Empty.elim (cast (Remove.inj_ret (e := Abort AiError) (es := es) (.fail e)) x)

theorem otherwise_atMost (r : Rule) (opts : GenOptions) (question : String) (found : List Found)
    (read : Option String) : AtMost r.memory.toNat (otherwise (es := es) r opts question found read) := by
  unfold otherwise
  split
  · next h => rw [h]; exact (say_atMost (es := es) ..).bind (n := 0) fun _ => .pure
  · exact .pure

/-- Beyond what the search itself asks (`n`), `answer` asks the model once at most, and
once more if it may answer from memory. -/
theorem answer_calls (r : Rule) (search : String → Pending (LLM :: es) (List Found)) (question : String)
    (opts : GenOptions) {n : Nat} (h : AtMost n (search question)) :
    AtMost (n + 1 + r.memory.toNat) (answer r search question opts) := by
  rw [Nat.add_assoc]
  refine h.bind fun found => ?_
  split
  · exact (otherwise_atMost (es := es) ..).mono (by omega)
  · split
    · refine (say_atMost (es := es) ..).bind fun a => ?_
      split
      · exact .pure
      · exact otherwise_atMost (es := es) ..
    · exact (otherwise_atMost (es := es) ..).mono (by omega)

/-- With no passage that scores high enough, and no answers from memory, the reply is
`nothing` and the model is not asked. -/
theorem answer_nothing (r : Rule) (question : String) (opts : GenOptions) (hit : Found) (more : List Found)
    (low : hit.score < r.least) (memory : r.memory = false) :
    answer (es := es) r (fun _ => .pure (hit :: more)) question opts = .pure ⟨hit :: more, none, .nothing⟩ := by
  simp [answer, otherwise, memory, Int.not_le.mpr low]

/-! ## Examples -/

private def pages : List Found :=
  [⟨⟨"prosody.md", "The book has eight chapters. Its sūtras are short! Halāyudha wrote the commentary, ca. 950."⟩, 7⟩]

private def run (r : Rule) (says : String) (found : List Found := pages) (q := "Who wrote the commentary?") :
    Except AiError (List LLM.Request × Outcome r q) :=
  answer (es := [Abort AiError]) r (fun _ => .pure found) q |> LLM.record (fun _ => .ok { text := says })
    |> Abort.run AiError |> Pending.run

private def shown {r : Rule} {q : String} (x : Except AiError (List LLM.Request × Outcome r q)) : Nat × String :=
  match x with
  | .error _ => (0, "error")
  | .ok (calls, o) => (calls.length, match o.reply with
    | .cited c => s!"{c.answer} [{c.hit.passage.source}: {c.quote}]"
    | .memory a => s!"from memory: {a}"
    | .nothing => "nothing")

#guard shown (run { least := 5 } "Halāyudha wrote it.") ==
  (1, "Halāyudha wrote it. [prosody.md: Halāyudha wrote the commentary, ca. 950.]")
-- Not in the passage, so not an answer.
#guard shown (run { least := 5 } "Pāṇini") == (1, "nothing")
#guard shown (run { least := 5, memory := true } "Pāṇini") == (2, "from memory: Pāṇini")
-- Nothing scores high enough: the model is not asked.
#guard shown (run { least := 8 } "Halāyudha") == (0, "nothing")
#guard shown (run { least := 5 } "Halāyudha" []) == (0, "nothing")
-- Only words of the question: nothing is backed.
#guard shown (run { least := 5 } "The commentary") == (1, "nothing")
#guard (sentences "A b. C d? e. F".toList).map String.ofList == ["A b.", " C d? e.", " F"]
#guard words "The Chandaḥśāstra’s 8 — (eight) parts" == ["the", "chandaḥśāstra", "s", "8", "eight", "parts"]

end EleAi.Lookup
