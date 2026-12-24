import EleTts.Script
import EleAi.Audio

/-!
# Timed transcripts (WebVTT)

Spotify, YouTube and most players show a transcript that follows the audio
if they are given a WebVTT (or SRT) file. EleTts already knows where every
chunk of audio sits in the episode: chunks are joined in order with a fixed
gap between them (`Wav.join`). Inside a chunk, the model does not say when
each turn starts, so a chunk's time is shared among its sentences in
proportion to their length in characters. The cues are exact at chunk
boundaries and estimated inside a chunk.

Each cue is one sentence (or a few short ones), written `Speaker: text`,
with stage directions such as `<short pause>` removed.
-/

namespace EleTts.Vtt
open EleAi

/-- A cue: start and end in milliseconds, and its text. -/
structure Cue where
  startMs : Nat
  endMs   : Nat
  text    : String
  deriving Repr, BEq, Inhabited

/-- Milliseconds of 16-bit mono PCM at Gemini's rate. -/
def pcmMs (bytes : Nat) : Nat := bytes * 1000 / (Wav.sampleRate * Wav.bytesPerFrame)

/-- Remove `<…>` stage directions and squeeze the spaces they leave. -/
def clean (text : String) : String :=
  let (out, _) := text.toList.foldl (fun (acc, depth) c =>
    if c == '<' then (acc, depth + 1)
    else if c == '>' && depth > 0 then (acc, depth - 1)
    else if depth > 0 then (acc, depth)
    else (acc.push c, depth)) ("", 0)
  " ".intercalate ((out.splitOn " ").filter (!·.isEmpty))

/-- Split a turn into sentences after `.`, `?`, `!` or `।` followed by a space,
then join neighbours until each piece is at least `minLen` characters, so
that cues are neither single words nor whole paragraphs. -/
def pieces (minLen : Nat) (text : String) : List String :=
  let ends (c : Char) := c == '.' || c == '?' || c == '!' || c == '।'
  let (done, cur, _) := text.toList.foldl (fun (done, cur, prev) c =>
    if c == ' ' && ends prev then (cur :: done, "", c) else (done, cur.push c, c)) ([], "", ' ')
  let sents := ((if cur.isEmpty then done else cur :: done).reverse).filter (!·.isEmpty)
  let (out, last) := sents.foldl (fun (out, acc) s =>
    let acc := if acc.isEmpty then s else acc ++ " " ++ s
    if acc.length ≥ minLen then (acc :: out, "") else (out, acc)) ([], "")
  match last, out with
  | "", _ => out.reverse
  | l, [] => [l]
  | l, o :: os => ((o ++ " " ++ l) :: os).reverse

/-- The cues of one chunk that starts at `start` and lasts `dur` ms: its
pieces share the time in proportion to their length. -/
def chunkCues (start dur : Nat) (turns : List Turn) : List Cue :=
  let ps := turns.flatMap fun t => (pieces 60 (clean t.text)).map fun p => (t.speaker, p)
  let total := ps.foldl (· + ·.2.length) 0
  if total == 0 then [] else
  let (cues, _) := ps.foldl (fun (cues, used) (sp, p) =>
    let s := start + dur * used / total
    let e := start + dur * (used + p.length) / total
    (cues ++ [{ startMs := s, endMs := e, text := s!"{sp}: {p}" }], used + p.length)) ([], 0)
  cues

/-- All cues: chunk `i` starts after the audio of chunks `0 … i-1` and one
gap after each of them, as `Wav.join` lays them out. -/
def cues (gapMs : Nat) (chunks : List (List Turn × Nat)) : List Cue :=
  let (out, _) := chunks.foldl (fun (out, t) (turns, bytes) =>
    let dur := pcmMs bytes
    (out ++ chunkCues t dur turns, t + dur + gapMs)) ([], 0)
  out

def pad (w n : Nat) : String :=
  let s := toString n
  String.ofList (List.replicate (w - s.length) '0') ++ s

/-- When each turn starts, in order: the turns of a chunk share its time by
length, as their cues do. -/
def turnStarts (gapMs : Nat) (chunks : List (List Turn × Nat)) : List Nat :=
  let (out, _) := chunks.foldl (fun (out, t) (turns, bytes) =>
    let dur := pcmMs bytes
    let lens := turns.map fun x => (clean x.text).length
    let total := lens.foldl (· + ·) 0
    let (starts, _) := lens.foldl (fun (ss, used) l =>
      (ss ++ [t + (if total == 0 then 0 else dur * used / total)], used + l)) ([], 0)
    (out ++ starts, t + dur + gapMs)) ([], 0)
  out

/-- The script's `=====` headings, each with the number of turns before it. -/
def headings (script : String) : List (String × Nat) :=
  let lines := script.splitOn "\n"
  (lines.zipIdx.filter (isHeading ·.1.trimAscii.toString)).map fun (l, i) =>
    let title := String.ofList ((l.trimAscii.toString.toList.dropWhile (· == '=')).reverse.dropWhile (· == '=')).reverse
    (title.trimAscii.toString, (parse ("\n".intercalate (lines.take i))).length)

/-- `M:SS`, or `H:MM:SS` past an hour, as podcast chapter lists write them. -/
def clock (ms : Nat) : String :=
  let s := ms / 1000
  if s ≥ 3600 then s!"{s / 3600}:{pad 2 (s / 60 % 60)}:{pad 2 (s % 60)}"
  else s!"{pad 2 (s / 60)}:{pad 2 (s % 60)}"

/-- Chapters for an episode description (Spotify and YouTube read them from
`MM:SS Title` lines): one per heading, at its first turn. The first chapter
is put at `00:00`, as both require. -/
def chapters (gapMs : Nat) (script : String) (chunks : List (List Turn × Nat)) : String :=
  let starts := turnStarts gapMs chunks
  let hs := (headings script).filter (·.2 < starts.length)
  let lines := hs.zipIdx.map fun ((title, k), j) =>
    s!"{clock (if j == 0 then 0 else starts.getD k 0)} {title}"
  "\n".intercalate lines ++ (if lines.isEmpty then "" else "\n")

/-- `HH:MM:SS.mmm`. -/
def stamp (ms : Nat) : String :=
  s!"{pad 2 (ms / 3600000)}:{pad 2 (ms / 60000 % 60)}:{pad 2 (ms / 1000 % 60)}.{pad 3 (ms % 1000)}"

/-- A WebVTT file. -/
def render (cs : List Cue) : String :=
  "WEBVTT\n\n" ++ "\n".intercalate (cs.map fun c => s!"{stamp c.startMs} --> {stamp c.endMs}\n{c.text}\n")

end EleTts.Vtt
