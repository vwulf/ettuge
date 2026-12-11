/-!
# Podcast scripts: turns and chunks

A script is a list of turns, `Speaker: text`, one per line; a line without a
speaker continues the previous turn. Long scripts are sent to the TTS API in
chunks of whole turns, so that requests stay small and can run in parallel.

The property the tool depends on is proved: chunking keeps every turn exactly
once, in order (`chunk_flatten`), and no chunk is empty (`chunk_ne_nil`).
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

/-- Parse a script: one turn per `Speaker: text` line; other non-blank lines
continue the previous turn. -/
def parse (script : String) : List Turn :=
  let step (acc : List Turn) (line : String) : List Turn :=
    let line := line.trimAscii.toString
    if line.isEmpty then acc
    else match splitSpeaker line, acc with
      | some (speaker, text), _ => { speaker, text } :: acc
      | none, t :: rest => { t with text := t.text ++ " " ++ line } :: rest
      | none, [] => acc
  ((script.splitOn "\n").foldl step []).reverse

/-- The speakers of a script, in order of first appearance. -/
def speakers (turns : List Turn) : List String :=
  turns.foldl (fun acc t => if acc.contains t.speaker then acc else acc ++ [t.speaker]) []

/-! ## Chunking -/

/-- Greedy chunking. `cur` is the current chunk, newest turn first, and `size`
its size. A turn joins the current chunk if it fits under `max` (or the chunk
is empty, so a turn longer than `max` gets a chunk of its own). -/
def chunkGo (max : Nat) : List Turn → Nat → List Turn → List (List Turn)
  | cur, _, [] => if cur.isEmpty then [] else [cur.reverse]
  | cur, size, t :: ts =>
    if cur.isEmpty ∨ size + t.size ≤ max then chunkGo max (t :: cur) (size + t.size) ts
    else cur.reverse :: chunkGo max [t] t.size ts

/-- Split turns into chunks of whole turns, each at most `max` in size unless
it is a single longer turn. -/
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

end EleTts
