/-!
# Podcast scripts: turns and chunks

A script is a list of turns, `Speaker: text`, one per line; a line without a
speaker continues the previous turn. A line starting with `===` is a heading,
and is never spoken. Before the first turn, a script may have a header:

    Speakers: Mira (voice Sulafat), Arjun (voice Sadaltager)
    Style instructions: Mira is warm. Arjun is dry. Both speak slowly.

Long scripts are sent to the TTS API in
chunks of whole turns, so that requests stay small and can run in parallel.
Gemini's multi-speaker TTS takes at most two speakers per request, so a chunk
also ends where a third speaker would join it. A script may have any number of
speakers; each keeps one voice throughout, so the joined audio sounds like one
conversation.

The properties the tool depends on are proved: chunking keeps every turn
exactly once, in order (`chunk_flatten`), no chunk is empty (`chunk_ne_nil`),
and no chunk has more than two speakers (`chunk_atMostTwo`).
-/

namespace EleTts

structure Turn where
  speaker : String
  text    : String
  deriving Repr, BEq

/-- A turn's size, as counted against the chunk limit. -/
def Turn.size (t : Turn) : Nat := t.text.length

/-! ## Parsing -/

/-- `Speaker: text` → `some (speaker, text)`, for a short speaker name. -/
def splitSpeaker (line : String) : Option (String × String) :=
  match line.splitOn ":" with
  | name :: rest@(_ :: _) =>
    let name := name.trimAscii.toString
    if name.isEmpty || name.length > 40 then none
    else some (name, (":".intercalate rest).trimAscii.toString)
  | _ => none

/-- A heading, such as `===== Segment 1: The book =====`. -/
def isHeading (line : String) : Bool := line.startsWith "==="

/-- A header line, `Speakers: …` or `Style…: …`, as its key (`speakers` or
`style`) and value. Only meaningful before the first turn. -/
def headerField (line : String) : Option (String × String) :=
  match line.splitOn ":" with
  | key :: rest@(_ :: _) =>
    let key := key.trimAscii.toString.toLower
    let value := (":".intercalate rest).trimAscii.toString
    if key == "speakers" then some ("speakers", value)
    else if key == "style" || key.startsWith "style instructions" then some ("style", value)
    else none
  | _ => none

/-- Parse a script: one turn per `Speaker: text` line; other non-blank lines
continue the previous turn. Headings and header lines are skipped. -/
def parse (script : String) : List Turn :=
  let step (acc : List Turn) (line : String) : List Turn :=
    let line := line.trimAscii.toString
    if line.isEmpty || isHeading line || (acc.isEmpty && (headerField line).isSome) then acc
    else match splitSpeaker line, acc with
      | some (speaker, text), _ => { speaker, text } :: acc
      | none, t :: rest => { t with text := t.text ++ " " ++ line } :: rest
      | none, [] => acc
  ((script.splitOn "\n").foldl step []).reverse

/-- The speakers of a script, in order of first appearance. -/
def speakers (turns : List Turn) : List String :=
  turns.foldl (fun acc t => if acc.contains t.speaker then acc else acc ++ [t.speaker]) []

/-! ## The header -/

/-- The value of a header field, from the lines before the first turn. -/
def headerValue (key script : String) : Option String :=
  let lines := (script.splitOn "\n").map (·.trimAscii.toString)
  let header := lines.takeWhile fun l =>
    isHeading l || (headerField l).isSome || (splitSpeaker l).isNone
  (header.filterMap headerField).lookup key

/-- The voices in the header: `Mira (voice Sulafat), …` → `[("Mira", "Sulafat"), …]`. -/
def headerVoices (script : String) : List (String × String) :=
  (((headerValue "speakers" script).getD "").splitOn ",").filterMap fun entry =>
    match entry.splitOn "(voice " with
    | [name, voice] => some (name.trimAscii.toString, ((voice.splitOn ")").headD "").trimAscii.toString)
    | _ => none

/-- Each speaker's style, from the header: the sentences that start with their
name, and those that start with no speaker's name. Short styles that are only
about the speaker keep a voice from drifting. -/
def headerStyles (script : String) : List (String × String) :=
  match headerValue "style" script with
  | none => []
  | some style =>
    let names := speakers (parse script)
    names.map fun name =>
      (name, ". ".intercalate <| (style.splitOn ". ").filter fun sentence =>
        !(names.any fun n => n != name && sentence.startsWith (n ++ " ")))

/-- Fallback voices, in order of the speakers' first appearance. -/
def defaultVoices : List String :=
  ["Kore", "Puck", "Charon", "Gacrux", "Leda", "Orus", "Aoede", "Fenrir"]

/-- A voice for each speaker: the one given, or else the next of
`defaultVoices` (`Kore` for the first speaker, `Puck` for the second, …;
`Kore` again past the end of the list). The first entry for a speaker wins. -/
def chooseVoices (names : List String) (chosen : List (String × String)) : List (String × String) :=
  names.zipIdx.map fun (name, i) =>
    (name, (chosen.lookup name).getD (defaultVoices.getD i "Kore"))

/-! ## Chunking -/

/-- No three turns of `ts` have three different speakers: the turns have at
most two speakers between them. Stated with membership only, so it does not
depend on the order of the turns. -/
def AtMostTwo (ts : List Turn) : Prop :=
  ∀ x ∈ ts, ∀ y ∈ ts, ∀ z ∈ ts,
    x.speaker = y.speaker ∨ x.speaker = z.speaker ∨ y.speaker = z.speaker

instance (ts : List Turn) : Decidable (AtMostTwo ts) := by
  unfold AtMostTwo; infer_instance

/-- Greedy chunking. `cur` is the current chunk, newest turn first, and `size`
its size. A turn joins the current chunk if it fits under `max` and brings no
third speaker (or the chunk is empty, so a turn longer than `max` gets a chunk
of its own). -/
def chunkGo (max : Nat) : List Turn → Nat → List Turn → List (List Turn)
  | cur, _, [] => if cur.isEmpty then [] else [cur.reverse]
  | cur, size, t :: ts =>
    if cur.isEmpty ∨ (size + t.size ≤ max ∧ AtMostTwo (t :: cur)) then
      chunkGo max (t :: cur) (size + t.size) ts
    else cur.reverse :: chunkGo max [t] t.size ts

/-- Split turns into chunks of whole turns, each at most `max` in size unless
it is a single longer turn, and each with at most two speakers. -/
def chunk (max : Nat) (turns : List Turn) : List (List Turn) :=
  chunkGo max [] 0 turns

theorem chunkGo_flatten (max : Nat) (cur : List Turn) (size : Nat) (ts : List Turn) :
    (chunkGo max cur size ts).flatten = cur.reverse ++ ts := by
  induction ts generalizing cur size with
  | nil => cases cur <;> simp [chunkGo]
  | cons t ts ih =>
    simp only [chunkGo]
    split <;> simp [ih]

/-- Chunking keeps every turn exactly once, in order. -/
theorem chunk_flatten (max : Nat) (turns : List Turn) : (chunk max turns).flatten = turns := by
  simp [chunk, chunkGo_flatten]

theorem chunkGo_ne_nil (max : Nat) (cur : List Turn) (size : Nat) (ts : List Turn) :
    ∀ c ∈ chunkGo max cur size ts, c ≠ [] := by
  induction ts generalizing cur size with
  | nil => cases cur <;> simp [chunkGo]
  | cons t ts ih =>
    simp only [chunkGo]
    split
    · exact ih _ _
    · intro c hc
      simp only [List.mem_cons] at hc
      rcases hc with rfl | hc
      · rename_i h
        simp only [not_or] at h
        simpa [List.isEmpty_iff] using h.1
      · exact ih _ _ c hc

/-- No chunk is empty. -/
theorem chunk_ne_nil (max : Nat) (turns : List Turn) : ∀ c ∈ chunk max turns, c ≠ [] :=
  chunkGo_ne_nil max [] 0 turns

theorem atMostTwo_single (t : Turn) : AtMostTwo [t] := by
  intro x hx y hy _ _
  simp only [List.mem_singleton] at hx hy
  subst hx; subst hy
  exact .inl rfl

theorem atMostTwo_reverse {ts : List Turn} (h : AtMostTwo ts) : AtMostTwo ts.reverse := by
  intro x hx y hy z hz
  exact h x (List.mem_reverse.mp hx) y (List.mem_reverse.mp hy) z (List.mem_reverse.mp hz)

theorem chunkGo_atMostTwo (max : Nat) (cur : List Turn) (size : Nat) (ts : List Turn)
    (hcur : AtMostTwo cur) : ∀ c ∈ chunkGo max cur size ts, AtMostTwo c := by
  induction ts generalizing cur size with
  | nil =>
    intro c hc
    cases cur with
    | nil => simp [chunkGo] at hc
    | cons t ts =>
      simp only [chunkGo, List.isEmpty_cons, Bool.false_eq_true, ite_false,
        List.mem_singleton] at hc
      subst hc
      exact atMostTwo_reverse hcur
  | cons t ts ih =>
    simp only [chunkGo]
    split
    · rename_i h
      apply ih
      rcases h with h | h
      · cases cur with
        | nil => exact atMostTwo_single t
        | cons _ _ => simp at h
      · exact h.2
    · intro c hc
      simp only [List.mem_cons] at hc
      rcases hc with rfl | hc
      · exact atMostTwo_reverse hcur
      · exact ih [t] t.size (atMostTwo_single t) c hc

/-- No chunk has more than two speakers, so each fits one Gemini request. -/
theorem chunk_atMostTwo (max : Nat) (turns : List Turn) :
    ∀ c ∈ chunk max turns, AtMostTwo c :=
  chunkGo_atMostTwo max [] 0 turns (by intro x hx; simp at hx)

end EleTts
