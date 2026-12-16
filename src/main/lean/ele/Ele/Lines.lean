/-!
# Lines: turning a chunked body into lines

A response body arrives in chunks that fall wherever the network put them: in
the middle of a line, between the `\r` and `\n` of a line ending, or inside a
multi-byte UTF-8 character (`ಎ` is three bytes). Line-based protocols,
Server-Sent Events and NDJSON among them, need whole lines.

`Lines.Decoder` keeps the bytes of the line in progress and gives back every
line a chunk completes. It splits at line-feed bytes, and only then decodes
UTF-8: a line feed (`0x0A`) never occurs inside a multi-byte UTF-8 character,
so a character split across chunks is always whole again by the time its
line is decoded.

The decoder is checked against `Lines.Model`, a byte-at-a-time model with two
proved properties:

- **Chunking does not matter** (`feed_chunks`): feeding the chunks one at a
  time gives the same state as feeding all the bytes at once, however they
  were split.
- **Nothing is lost** (`feed_lossless`): the lines given back, each with its
  line feed, followed by the line in progress, are exactly the bytes fed.
-/

namespace Ele.Lines

/-! ## The model -/

/-- Lines given back so far, and the bytes of the line in progress. -/
structure Model where
  out : List (List UInt8) := []
  pending : List UInt8 := []
  deriving BEq, Repr

/-- The line feed byte, `\n`. -/
abbrev lf : UInt8 := 10

/-- Read one byte. -/
def Model.step (st : Model) (b : UInt8) : Model :=
  if b = lf then { out := st.out ++ [st.pending], pending := [] }
  else { st with pending := st.pending ++ [b] }

/-- Read a chunk. -/
def Model.feed (st : Model) (c : List UInt8) : Model := c.foldl Model.step st

/-- Feeding two chunks is feeding their concatenation. -/
theorem feed_append (st : Model) (a b : List UInt8) :
    st.feed (a ++ b) = (st.feed a).feed b := by
  simp [Model.feed, List.foldl_append]

/-- However a body is split into chunks, the decoder ends in the same state. -/
theorem feed_chunks (st : Model) (cs : List (List UInt8)) :
    cs.foldl Model.feed st = st.feed cs.flatten := by
  induction cs generalizing st with
  | nil => simp [Model.feed]
  | cons c cs ih => simp [ih, feed_append]

/-- Lines written back out, each followed by its line feed. -/
def unlines (ls : List (List UInt8)) : List UInt8 := (ls.map (· ++ [lf])).flatten

/-- The lines given back and the line in progress are exactly what was fed. -/
theorem feed_lossless (st : Model) (c : List UInt8) :
    unlines (st.feed c).out ++ (st.feed c).pending = unlines st.out ++ st.pending ++ c := by
  induction c generalizing st with
  | nil => simp [Model.feed]
  | cons b c ih =>
    have h : st.feed (b :: c) = (st.step b).feed c := rfl
    rw [h, ih]
    by_cases hb : b = lf
    · simp [Model.step, hb, unlines]
    · simp [Model.step, hb]

/-- No line given back contains a line feed, if none did before. -/
theorem feed_no_lf (st : Model) (c : List UInt8)
    (hout : ∀ l ∈ st.out, lf ∉ l) (hp : lf ∉ st.pending) :
    (∀ l ∈ (st.feed c).out, lf ∉ l) ∧ lf ∉ (st.feed c).pending := by
  induction c generalizing st with
  | nil => exact ⟨hout, hp⟩
  | cons b c ih =>
    have h : st.feed (b :: c) = (st.step b).feed c := rfl
    rw [h]
    apply ih
    · by_cases hb : b = lf
      · simp only [Model.step, hb, ite_true, List.mem_append, List.mem_singleton]
        rintro l (hl | rfl)
        · exact hout l hl
        · exact hp
      · simp only [Model.step, hb, ite_false]; exact hout
    · by_cases hb : b = lf
      · simp [Model.step, hb]
      · simp only [Model.step, hb, ite_false, List.mem_append, List.mem_singleton, not_or]
        exact ⟨hp, fun e => hb e.symm⟩

/-! ## The decoder -/

/-- Decode UTF-8; bytes that are not valid UTF-8 are read as Latin-1, so a
bad byte costs one odd character rather than the line. -/
def decode (b : ByteArray) : String :=
  match String.fromUTF8? b with
  | some s => s
  | none => b.foldl (fun s x => s.push (Char.ofNat x.toNat)) ""

/-- A line's text: decoded, with a `\r` before its line feed dropped. -/
def text (b : ByteArray) : String :=
  let b := if b.size > 0 && b.get! (b.size - 1) == 13 then b.extract 0 (b.size - 1) else b
  decode b

/-- The bytes of the line in progress. -/
structure Decoder where
  pending : ByteArray := .empty

/-- Read a chunk: the lines it completes, in order, and the decoder after it. -/
def Decoder.push (d : Decoder) (chunk : ByteArray) : Array String × Decoder := Id.run do
  let buf := d.pending ++ chunk
  let mut lines := #[]
  let mut start := 0
  for i in [d.pending.size:buf.size] do
    if buf.get! i == lf then
      lines := lines.push (text (buf.extract start i))
      start := i + 1
  return (lines, { pending := buf.extract start buf.size })

/-- At the end of the body: the last line, if it had no line feed. -/
def Decoder.finish (d : Decoder) : Option String :=
  if d.pending.isEmpty then none else some (text d.pending)

/-- Every line of a body that arrived as `chunks`. -/
def ofChunks (chunks : List ByteArray) : List String :=
  let step : List String × Decoder → ByteArray → List String × Decoder :=
    fun (acc, d) c => let (ls, d') := d.push c; (acc ++ ls.toList, d')
  let (ls, d) := chunks.foldl step ([], {})
  ls ++ d.finish.toList

/-- The model's lines, as the decoder writes them. -/
def Model.lines (st : Model) : List String :=
  st.out.map (fun l => text ⟨l.toArray⟩) ++
    (if st.pending.isEmpty then [] else [text ⟨st.pending.toArray⟩])

/-! ## Checks: the decoder agrees with the model, however a body is cut -/

/-- Cut `b` into chunks of `n` bytes. -/
def cut (b : ByteArray) (n : Nat) : List ByteArray :=
  let rec go : Nat → Nat → List ByteArray
    | 0, _ => []
    | fuel + 1, i => if i ≥ b.size then [] else b.extract i (i + n) :: go fuel (i + n)
  go (b.size + 1) 0

private def body : ByteArray :=
  "data: ಎಲೆ\r\ndata: leaf\r\n\r\n{\"k\": \"ಕ\"}\nlast".toUTF8

#guard (List.range 12).all fun n =>
  ofChunks (cut body (n + 1)) == (Model.feed {} body.toList).lines
#guard ofChunks (cut body 1) == ["data: ಎಲೆ", "data: leaf", "", "{\"k\": \"ಕ\"}", "last"]
-- A three-byte character cut after its first byte, and a CRLF cut in two.
#guard ofChunks ["x ".toUTF8 ++ ⟨#[0xE0]⟩, ⟨#[0xB2, 0x8E]⟩ ++ "\r".toUTF8, "\ny".toUTF8] == ["x ಎ", "y"]
#guard ofChunks [] == []
#guard ofChunks ["\n\n".toUTF8] == ["", ""]

end Ele.Lines
