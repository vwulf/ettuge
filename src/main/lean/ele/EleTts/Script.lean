import EleAi.Speech

/-!
# Podcast scripts: turns and chunks

A script is a list of turns, `Speaker: text`, one per line; a line without a
speaker continues the previous turn. A line starting with `===` is a heading,
and is never spoken. Before the first turn, a script may have a header:

    Speakers: Mira (voice Sulafat), Arjun (voice Sadaltager)
    Style instructions: Mira is warm. Arjun is dry. Both speak slowly.
    Language: en-IN

`Language:` is optional: a BCP-47 code that Gemini takes as the locale to
speak in (its accent), instead of detecting the language itself.

Long scripts are sent to the TTS API in
chunks of whole turns, so that requests stay small and can run in parallel.
Gemini's multi-speaker TTS takes at most two speakers per request, so a chunk
also ends where a third speaker would join it. A script may have any number of
speakers; each keeps one voice throughout, so the joined audio sounds like one
conversation.

The properties the tool depends on are proved: chunking keeps every turn
exactly once, in order (`chunk_flatten`), no chunk is empty (`chunk_ne_nil`),
and no chunk has more than two speakers (`chunk_atMostTwo`). For providers
that take one voice per request, `plan` also splits each chunk into runs of
one speaker, again keeping every turn once, in order (`plan_flatten`), with
one speaker per request (`plan_one`).
-/

namespace EleAi.Speech

/-- A turn's size, as counted against the chunk limit. -/
def Turn.size (t : Turn) : Nat := t.text.length

end EleAi.Speech

namespace EleTts

/-- A turn of a script: EleAi's `Speech.Turn`, so chunks go to the `Speech`
effect as they are. -/
abbrev Turn := EleAi.Speech.Turn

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
    else if key == "language" then some ("language", value)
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

/-- Words that end in a full stop without ending a sentence: titles, and
single letters (initials such as `D. N.`). -/
def abbreviations : List String := ["Dr", "Mr", "Mrs", "Ms", "Prof", "St", "Sr", "Jr", "vs", "e.g", "i.e"]

/-- Does this piece of text end in an abbreviation, so that the `. ` after it
does not end the sentence? -/
def endsInAbbreviation (piece : String) : Bool :=
  let word := (piece.splitOn " ").getLastD ""
  word.length == 1 || abbreviations.contains word

/-- Split a style paragraph into sentences at `. `, except after an
abbreviation (`Dr. Vani Hegde`, `D. N. Shankara Bhat` stay whole). -/
def sentences (style : String) : List String :=
  let pieces := style.splitOn ". "
  let joined := pieces.foldl (fun acc piece =>
    match acc with
    | last :: rest => if endsInAbbreviation last then (last ++ ". " ++ piece) :: rest else piece :: acc
    | [] => [piece]) []
  joined.reverse

/-- The words of a sentence: maximal runs of letters, digits, `-` and `'`. -/
def words (sentence : String) : List String :=
  let inWord (c : Char) := c.isAlphanum || c == '-' || c == '\'' || c.toNat > 127
  let (done, cur) := sentence.toList.foldl (fun (done, cur) c =>
    if inWord c then (done, cur.push c)
    else if cur.isEmpty then (done, cur) else (cur :: done, "")) ([], "")
  (if cur.isEmpty then done else cur :: done).reverse

/-- Does the sentence name the speaker? A one-word name must be a whole word
(`Vani` names Vani, `Vanishing` does not); a longer name is matched as text. -/
def names (sentence name : String) : Bool :=
  if name.contains ' ' then (sentence.splitOn name).length > 1
  else (words sentence).any fun w => w == name || w == name ++ "'s"

/-- Each speaker's style, from the header: the sentences that name them, and the
sentences that name no speaker. A sentence about other speakers is left out, so
each voice gets a short style that is only about itself; long, shared director's
notes are what make a voice drift (Google's speech guide). -/
def headerStyles (script : String) : List (String × String) :=
  match headerValue "style" script with
  | none => []
  | some style =>
    let speakerNames := speakers (parse script)
    speakerNames.map fun name =>
      (name, ". ".intercalate <| (sentences style).filter fun sentence =>
        names sentence name || !(speakerNames.any (names sentence)))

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

/-! ## One speaker per request

OpenAI's and ElevenLabs' speech APIs take one voice per request. For them,
each chunk is split further into runs of turns by the same speaker. -/

/-- All the turns have the same speaker. -/
def OneSpeaker (ts : List Turn) : Prop := ∀ x ∈ ts, ∀ y ∈ ts, x.speaker = y.speaker

instance (ts : List Turn) : Decidable (OneSpeaker ts) := by
  unfold OneSpeaker; infer_instance

theorem oneSpeaker_single (t : Turn) : OneSpeaker [t] := by
  intro x hx y hy
  simp only [List.mem_singleton] at hx hy
  subst hx; subst hy; rfl

/-- Greedy runs: `cur` is the current run, newest turn first. -/
def runsGo : List Turn → List Turn → List (List Turn)
  | cur, [] => if cur.isEmpty then [] else [cur.reverse]
  | [], t :: ts => runsGo [t] ts
  | c :: cs, t :: ts =>
    if c.speaker = t.speaker then runsGo (t :: c :: cs) ts
    else (c :: cs).reverse :: runsGo [t] ts

/-- Split turns into maximal runs by one speaker. -/
def runs (turns : List Turn) : List (List Turn) := runsGo [] turns

theorem runsGo_flatten (cur ts : List Turn) : (runsGo cur ts).flatten = cur.reverse ++ ts := by
  induction ts generalizing cur with
  | nil => cases cur <;> simp [runsGo]
  | cons t ts ih =>
    cases cur with
    | nil => simp [runsGo, ih]
    | cons c cs =>
      simp only [runsGo]
      split <;> simp [ih]

theorem runs_flatten (turns : List Turn) : (runs turns).flatten = turns := by
  simp [runs, runsGo_flatten]

theorem runsGo_ne_nil (cur ts : List Turn) : ∀ r ∈ runsGo cur ts, r ≠ [] := by
  induction ts generalizing cur with
  | nil => cases cur <;> simp [runsGo]
  | cons t ts ih =>
    cases cur with
    | nil => simp only [runsGo]; exact ih _
    | cons c cs =>
      simp only [runsGo]
      split
      · exact ih _
      · intro r hr
        simp only [List.mem_cons] at hr
        rcases hr with rfl | hr
        · simp
        · exact ih _ r hr

theorem runsGo_one (cur ts : List Turn) (h : OneSpeaker cur) :
    ∀ r ∈ runsGo cur ts, OneSpeaker r := by
  induction ts generalizing cur with
  | nil =>
    intro r hr
    cases cur with
    | nil => simp [runsGo] at hr
    | cons c cs =>
      simp only [runsGo, List.isEmpty_cons, Bool.false_eq_true, ite_false,
        List.mem_singleton] at hr
      subst hr
      intro x hx y hy
      exact h x (List.mem_reverse.mp hx) y (List.mem_reverse.mp hy)
  | cons t ts ih =>
    cases cur with
    | nil => simp only [runsGo]; exact ih [t] (oneSpeaker_single t)
    | cons c cs =>
      simp only [runsGo]
      split
      · rename_i heq
        apply ih
        have key : ∀ z ∈ t :: c :: cs, z.speaker = c.speaker := by
          intro z hz
          simp only [List.mem_cons] at hz
          rcases hz with rfl | rfl | hz
          · exact heq.symm
          · rfl
          · exact h z (by simp [hz]) c (by simp)
        intro x hx y hy
        rw [key x hx, key y hy]
      · intro r hr
        simp only [List.mem_cons] at hr
        rcases hr with rfl | hr
        · intro x hx y hy
          exact h x (List.mem_reverse.mp hx) y (List.mem_reverse.mp hy)
        · exact ih [t] (oneSpeaker_single t) r hr

/-- Every run has one speaker. -/
theorem runs_one (turns : List Turn) : ∀ r ∈ runs turns, OneSpeaker r :=
  runsGo_one [] turns (by intro x hx; simp at hx)

/-- No run is empty. -/
theorem runs_ne_nil (turns : List Turn) : ∀ r ∈ runs turns, r ≠ [] := runsGo_ne_nil [] turns

/-! ## The plan: requests that fit the provider -/

/-- The requests for a script, for a provider that takes `maxSpeakers`
speakers per request: chunks of at most two speakers, each split into runs
of one speaker if the provider takes fewer than two. -/
def plan (maxSpeakers max : Nat) (turns : List Turn) : List (List Turn) :=
  if 2 ≤ maxSpeakers then chunk max turns else (chunk max turns).flatMap runs

theorem flatten_flatMap_runs (cs : List (List Turn)) : (cs.flatMap runs).flatten = cs.flatten := by
  induction cs with
  | nil => rfl
  | cons c cs ih => simp [List.flatMap_cons, List.flatten_append, runs_flatten, ih]

/-- The plan keeps every turn exactly once, in order. -/
theorem plan_flatten (k max : Nat) (turns : List Turn) : (plan k max turns).flatten = turns := by
  unfold plan
  split
  · exact chunk_flatten max turns
  · rw [flatten_flatMap_runs, chunk_flatten]

/-- No request in the plan is empty. -/
theorem plan_ne_nil (k max : Nat) (turns : List Turn) : ∀ c ∈ plan k max turns, c ≠ [] := by
  unfold plan
  split
  · exact chunk_ne_nil max turns
  · intro c hc
    obtain ⟨d, _, hd⟩ := List.mem_flatMap.mp hc
    exact runs_ne_nil d c hd

/-- For a provider that takes two speakers, no request has more. -/
theorem plan_atMostTwo {k : Nat} (max : Nat) (turns : List Turn) (h : 2 ≤ k) :
    ∀ c ∈ plan k max turns, AtMostTwo c := by
  simp only [plan, h, ↓reduceIte]
  exact chunk_atMostTwo max turns

/-- For a provider that takes one speaker, every request has one. -/
theorem plan_one {k : Nat} (max : Nat) (turns : List Turn) (h : ¬ 2 ≤ k) :
    ∀ c ∈ plan k max turns, OneSpeaker c := by
  simp only [plan, h, ↓reduceIte]
  intro c hc
  obtain ⟨d, _, hd⟩ := List.mem_flatMap.mp hc
  exact runs_one d c hd

end EleTts
