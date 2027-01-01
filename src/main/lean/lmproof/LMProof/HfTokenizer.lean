import Lean.Data.Json
import LMProof.BpeCore
import LMProof.Unicode

/-!
# Hugging Face byte-level BPE tokenizers (Roadmap 6, pipeline step 2)

Loads a `tokenizer.json` of the GPT-2 family (GPT-2, SmolLM, Qwen, Llama 3 and
others): a byte-level BPE model with a vocabulary of byte strings and a ranked
list of merges. Encoding follows the `tokenizers` library:

1. **special tokens** (`added_tokens`, such as `<|endoftext|>`) are cut out of
   the text first and become their own ids;
2. **pre-tokenizers** cut the rest into pieces: `Digits` (each number on its
   own, when the file asks for it) and then GPT-2's regex
   `'s|'t|'re|'ve|'m|'ll|'d| ?\p{L}+| ?\p{N}+| ?[^\s\p{L}\p{N}]+|\s+(?!\S)|\s+`,
   written out by hand below (`gpt2Lens`), or Qwen's (`qwenLens`, Qwen2 to
   Qwen3.5), chosen by the regex in the file;
3. **BPE** on each piece's bytes: repeatedly merge the adjacent pair with the
   lowest rank.

**Proved** (`decode_encode`): whenever `encode` succeeds, `decode` gives back the
text's UTF-8 bytes. The cutting steps only choose where to cut, and cutting
never loses or adds anything (`flatten_splitLens`). Each merge is made only if
the merged token spells its two parts (a check against the vocabulary at run
time, so the theorem needs no assumption about the file), and `flat_mergePair`
from `LMProof.BpeCore` says such a merge keeps the bytes. The merge loop,
the cutting and the concatenation are `LMProof.BpeCore`'s, shared with
`LMProof.Bpe`.

That the ids are the *same* ids the `tokenizers` library produces is tested,
not proved (`lmproof-hf-tok`, against ids recorded from `tokenizers`).

Core Lean only.
-/

namespace LMProof.HfTokenizer

open LMProof.BpeCore (mergePair flat flat_mergePair bpe flat_bpe splitLens flatten_splitLens catMap
  flat_catMap utf8?)
open LMProof.Unicode
open Lean (Json)

/-! ## Pre-tokenizers, as piece lengths -/

/-- `Digits` with `individual_digits`: every number character is a piece of its
own, and the runs between them are pieces. -/
def digitLens (cs : Array Char) : List Nat := Id.run do
  let mut out := #[]
  let mut run := 0
  for c in cs do
    if isNumber c then
      if run > 0 then out := out.push run
      out := out.push 1
      run := 0
    else run := run + 1
  if run > 0 then out := out.push run
  return out.toList

/-- Length of the GPT-2 regex match that starts at `i` (at least 1). -/
def gpt2Match (cs : Array Char) (i : Nat) : Nat := Id.run do
  let n := cs.size
  let ch (k : Nat) : Char := cs[k]!
  let isOther (c : Char) := !isSpace c && !isLetter c && !isNumber c
  let runFrom (j : Nat) (p : Char → Bool) : Nat := Id.run do
    let mut e := j
    while e < n && p (ch e) do e := e + 1
    return e
  let c := ch i
  -- 's 't 're 've 'm 'll 'd
  if c == '\'' && i + 1 < n then
    let d := ch (i + 1)
    if d == 's' || d == 't' || d == 'm' || d == 'd' then return 2
    if i + 2 < n then
      let e := ch (i + 2)
      if (d == 'r' && e == 'e') || (d == 'v' && e == 'e') || (d == 'l' && e == 'l') then return 3
  -- ` ?\p{L}+`, ` ?\p{N}+`, ` ?[^\s\p{L}\p{N}]+`
  let j := if c == ' ' && i + 1 < n then i + 1 else i
  if j < n then
    let d := ch j
    if isLetter d then return runFrom j isLetter - i
    if isNumber d then return runFrom j isNumber - i
    if isOther d then return runFrom j isOther - i
  -- `\s+(?!\S)` then `\s+`
  if isSpace c then
    let e := runFrom i isSpace
    let k := e - i
    if e == n || k == 1 then return k
    return k - 1
  return 1

/-- The GPT-2 regex's matches, as lengths, left to right. -/
def gpt2Lens (cs : Array Char) : List Nat := Id.run do
  let mut out := #[]
  let mut i := 0
  while i < cs.size do
    let k := max 1 (gpt2Match cs i)
    out := out.push k
    i := i + k
  return out.toList

/-- Length of the match of Qwen's regex (Qwen2 to Qwen3.5) that starts at `i`:
`(?i:'s|'t|'re|'ve|'m|'ll|'d)|[^\r\n\p{L}\p{N}]?[\p{L}\p{M}]+|\p{N}|`
` ?[^\s\p{L}\p{M}\p{N}]+[\r\n]*|\s*[\r\n]+|\s+(?!\S)|\s+`. Unlike GPT-2's:
contractions in any case, letters with marks and with any one non-letter in
front, numbers one digit at a time, newlines kept with punctuation and with
the white space before them. -/
def qwenMatch (cs : Array Char) (i : Nat) : Nat := Id.run do
  let n := cs.size
  let ch (k : Nat) : Char := cs[k]!
  let isLM (c : Char) := isLetter c || isMark c
  let isNl (c : Char) := c == '\r' || c == '\n'
  let isOther (c : Char) := !isSpace c && !isLetter c && !isMark c && !isNumber c
  let runFrom (j : Nat) (p : Char → Bool) : Nat := Id.run do
    let mut e := j
    while e < n && p (ch e) do e := e + 1
    return e
  let c := ch i
  -- (?i:'s|'t|'re|'ve|'m|'ll|'d)
  if c == '\'' && i + 1 < n then
    let d := (ch (i + 1)).toLower
    if d == 's' || d == 't' || d == 'm' || d == 'd' then return 2
    if i + 2 < n then
      let e := (ch (i + 2)).toLower
      if (d == 'r' && e == 'e') || (d == 'v' && e == 'e') || (d == 'l' && e == 'l') then return 3
  -- [^\r\n\p{L}\p{N}]?[\p{L}\p{M}]+
  if isLM c then return runFrom i isLM - i
  if !isNl c && !isNumber c && i + 1 < n && isLM (ch (i + 1)) then return runFrom (i + 1) isLM - i
  -- \p{N}
  if isNumber c then return 1
  -- ` ?[^\s\p{L}\p{M}\p{N}]+[\r\n]*`
  let j := if c == ' ' then i + 1 else i
  if j < n && isOther (ch j) then return runFrom (runFrom j isOther) isNl - i
  if isSpace c then
    let e := runFrom i isSpace
    -- `\s*[\r\n]+`: up to the last newline of the white space.
    let mut last := none
    for k in [i:e] do
      if isNl (ch k) then last := some k
    if let some k := last then return k + 1 - i
    -- `\s+(?!\S)` then `\s+`
    let k := e - i
    if e == n || k == 1 then return k
    return k - 1
  return 1

/-- Qwen's regex's matches, as lengths, left to right. -/
def qwenLens (cs : Array Char) : List Nat := Id.run do
  let mut out := #[]
  let mut i := 0
  while i < cs.size do
    let k := max 1 (qwenMatch cs i)
    out := out.push k
    i := i + k
  return out.toList

#guard qwenLens " Hello world's 123!\n\nok".toList.toArray == [6, 6, 2, 1, 1, 1, 1, 3, 2]

/-! ## The tokenizer -/

/-- The UTF-8 bytes of one character. -/
def charBytes (c : Char) : List UInt8 := (String.singleton c).toUTF8.toList

def bytesOf (cs : List Char) : List UInt8 := cs.flatMap charBytes

structure Tokenizer where
  /-- The bytes each token id stands for. -/
  pieces : Array (List UInt8)
  /-- The id of each single-byte token; a vocabulary may lack some bytes
  (SmolLM2's has 235 of the 256), and text containing them does not encode. -/
  byteId : Array (Option Nat)
  /-- `(a, b) ↦ (rank, id of the merged token)`. -/
  merges : Std.HashMap (Nat × Nat) (Nat × Nat)
  /-- Special tokens: their text and id, longest first. -/
  specials : Array (List Char × Nat)
  /-- Whether the `Digits` pre-tokenizer runs first. -/
  digits : Bool
  /-- Whether the split is Qwen's regex (`qwenLens`) instead of GPT-2's. -/
  qwen : Bool := false

def Tokenizer.vocabSize (t : Tokenizer) : Nat := t.pieces.size

def Tokenizer.tbl (t : Tokenizer) (i : Nat) : List UInt8 := t.pieces.getD i []

/-- The byte tokens of a piece, if every byte's token spells that byte. -/
def Tokenizer.byteIds (t : Tokenizer) : List UInt8 → Option (List Nat)
  | [] => some []
  | b :: bs =>
    match t.byteId.getD b.toNat none with
    | some i => if t.tbl i = [b] then (i :: ·) <$> t.byteIds bs else none
    | none => none

theorem flat_byteIds (t : Tokenizer) : ∀ (bs : List UInt8) (ids : List Nat),
    t.byteIds bs = some ids → flat t.tbl ids = bs
  | [], ids, h => by simp [Tokenizer.byteIds] at h; subst h; rfl
  | b :: bs, ids, h => by
    simp only [Tokenizer.byteIds] at h
    split at h
    · next i _ =>
      split at h
      · next hb =>
        cases hr : t.byteIds bs with
        | none => simp [hr] at h
        | some r =>
          simp only [hr, Option.map_some, Option.some.injEq, Functor.map] at h
          subst h
          simp only [flat, List.flatMap_cons] at *
          rw [hb]
          have := flat_byteIds t bs r hr
          simp only [flat] at this
          rw [this]; rfl
      · simp at h
    · simp at h

/-- One piece of ordinary text: bytes, then BPE. -/
def Tokenizer.encodePiece (t : Tokenizer) (cs : List Char) : Option (List Nat) := do
  let bs := bytesOf cs
  let ids ← t.byteIds bs
  return bpe (fun a b => t.merges.get? (a, b)) t.tbl ids.length ids

theorem flat_encodePiece (t : Tokenizer) (cs : List Char) (ids : List Nat)
    (h : t.encodePiece cs = some ids) : flat t.tbl ids = bytesOf cs := by
  simp only [Tokenizer.encodePiece, bind, Option.bind] at h
  split at h
  · simp at h
  · next r hr =>
    simp only [pure, Option.some.injEq] at h
    subst h
    rw [flat_bpe]
    exact flat_byteIds t _ _ hr

/-- Pre-tokenize a stretch of text without special tokens into pieces. -/
def Tokenizer.pretok (t : Tokenizer) (cs : List Char) : List (List Char) :=
  let outer := if t.digits then splitLens (digitLens cs.toArray) cs else [cs]
  outer.flatMap fun p => splitLens ((if t.qwen then qwenLens else gpt2Lens) p.toArray) p

theorem flatten_flatMap_split (L : List Char → List Nat) :
    ∀ ps : List (List Char), (ps.flatMap fun p => splitLens (L p) p).flatten = ps.flatten
  | [] => rfl
  | p :: ps => by
    rw [List.flatMap_cons, List.flatten_append, flatten_splitLens, flatten_flatMap_split L ps,
      List.flatten_cons]

theorem flatten_pretok (t : Tokenizer) (cs : List Char) : (t.pretok cs).flatten = cs := by
  unfold Tokenizer.pretok
  simp only
  rw [flatten_flatMap_split]
  split
  · exact flatten_splitLens _ _
  · simp

/-- A stretch of text: a special token's id if it is one (and its id spells it),
otherwise its pieces. -/
def Tokenizer.encodeSegment (t : Tokenizer) (cs : List Char) : Option (List Nat) :=
  match t.specials.find? (·.1 == cs) with
  | some (_, i) => if t.tbl i = bytesOf cs then some [i] else none
  | none => catMap t.encodePiece (t.pretok cs)

theorem bytesOf_append (a b : List Char) : bytesOf (a ++ b) = bytesOf a ++ bytesOf b := by
  simp [bytesOf]

theorem flatMap_bytesOf : ∀ ps : List (List Char), ps.flatMap bytesOf = bytesOf ps.flatten
  | [] => rfl
  | p :: ps => by
    rw [List.flatMap_cons, flatMap_bytesOf ps, List.flatten_cons, bytesOf_append]

theorem flat_encodeSegment (t : Tokenizer) (cs : List Char) (ids : List Nat)
    (h : t.encodeSegment cs = some ids) : flat t.tbl ids = bytesOf cs := by
  unfold Tokenizer.encodeSegment at h
  split at h
  · next i _ =>
    split at h
    · next hi => simp at h; subst h; simp [flat, hi]
    · simp at h
  · have := flat_catMap t.tbl t.encodePiece bytesOf (flat_encodePiece t) _ ids h
    rwa [flatMap_bytesOf, flatten_pretok] at this

/-- Where special tokens occur: lengths of alternating stretches, cutting before
and after each occurrence (longest special first at each position). -/
def specialLens (t : Tokenizer) (cs : Array Char) : List Nat := Id.run do
  if t.specials.isEmpty then return [cs.size]
  let mut out := #[]
  let mut run := 0
  let mut i := 0
  while i < cs.size do
    let hit := t.specials.find? fun (s, _) =>
      i + s.length ≤ cs.size && (List.range s.length).all fun k => cs[i + k]! == s[k]!
    match hit with
    | some (s, _) =>
      if s.length == 0 then
        run := run + 1; i := i + 1
      else
        if run > 0 then out := out.push run
        out := out.push s.length
        run := 0
        i := i + s.length
    | none => run := run + 1; i := i + 1
  if run > 0 then out := out.push run
  return out.toList

/-- Text to token ids; `none` only if the text has a byte the vocabulary lacks. -/
def Tokenizer.encodeChars (t : Tokenizer) (cs : List Char) : Option (List Nat) :=
  catMap t.encodeSegment (splitLens (specialLens t cs.toArray) cs)

def Tokenizer.encode (t : Tokenizer) (s : String) : Option (List Nat) := t.encodeChars s.toList

/-- Token ids to bytes. -/
def Tokenizer.decode (t : Tokenizer) (ids : List Nat) : List UInt8 := flat t.tbl ids

def Tokenizer.decodeString? (t : Tokenizer) (ids : List Nat) : Option String :=
  utf8? (t.decode ids)

theorem decode_encodeChars (t : Tokenizer) (cs : List Char) (ids : List Nat)
    (h : t.encodeChars cs = some ids) : t.decode ids = bytesOf cs := by
  have := flat_catMap t.tbl t.encodeSegment bytesOf (flat_encodeSegment t) _ ids h
  rwa [flatMap_bytesOf, flatten_splitLens] at this

/-- **Round trip**: if a text encodes, its ids decode to the text's UTF-8 bytes
(written character by character; `lmproof-hf-tok` also checks it equals
`String.toUTF8`). -/
theorem decode_encode (t : Tokenizer) (s : String) (ids : List Nat)
    (h : t.encode s = some ids) : t.decode ids = bytesOf s.toList :=
  decode_encodeChars t s.toList ids h

/-! ## Loading `tokenizer.json` -/

/-- GPT-2's map from bytes to printable characters: printable Latin-1 bytes stand
for themselves, the rest are shifted to `U+0100` onwards. Vocabulary strings are
written in these characters. -/
def byteChars : Array Char := Id.run do
  let keep (b : Nat) := (b ≥ 33 && b ≤ 126) || (b ≥ 161 && b ≤ 172) || (b ≥ 174 && b ≤ 255)
  let mut out := Array.replicate 256 ' '
  let mut n := 0
  for b in [0:256] do
    if keep b then out := out.set! b (Char.ofNat b)
    else
      out := out.set! b (Char.ofNat (256 + n))
      n := n + 1
  return out

def charByte : Std.HashMap Char UInt8 := Id.run do
  let mut m := {}
  for b in [0:256] do
    m := m.insert byteChars[b]! b.toUInt8
  return m

/-- A vocabulary string's bytes; characters outside the byte map (which a
byte-level vocabulary does not have) are taken as their UTF-8. -/
def vocabBytes (s : String) : List UInt8 :=
  s.toList.flatMap fun c => match charByte.get? c with
    | some b => [b]
    | none => charBytes c

def ofJson (j : Json) : Except String Tokenizer := do
  let model ← j.getObjVal? "model"
  let ty ← (model.getObjVal? "type" >>= Json.getStr?)
  if ty != "BPE" then throw s!"model type {ty}, expected BPE"
  let vocab ← (model.getObjVal? "vocab" >>= Json.getObj?)
  let mut pairs : Array (String × Nat) := #[]
  for ⟨k, v⟩ in vocab.toArray do
    pairs := pairs.push (k, ← v.getNat?)
  let added := ((j.getObjVal? "added_tokens" >>= Json.getArr?).toOption).getD #[]
  let mut specials : Array (List Char × Nat) := #[]
  let mut specialIds : Std.HashMap Nat String := {}
  for a in added do
    let content ← (a.getObjVal? "content" >>= Json.getStr?)
    let id ← (a.getObjVal? "id" >>= Json.getNat?)
    specials := specials.push (content.toList, id)
    specialIds := specialIds.insert id content
  let size := (pairs.foldl (fun m (_, i) => max m (i + 1)) 0)
  let size := specials.foldl (fun m (_, i) => max m (i + 1)) size
  let mut pieces : Array (List UInt8) := Array.replicate size []
  let mut ids : Std.HashMap String Nat := {}
  for (k, i) in pairs do
    ids := ids.insert k i
    pieces := pieces.set! i (match specialIds.get? i with
      | some c => (charBytes <$> c.toList).flatten
      | none => vocabBytes k)
  for (c, i) in specials do
    pieces := pieces.set! i (c.flatMap charBytes)
  let byteId := (List.range 256).toArray.map fun b => ids.get? (String.singleton byteChars[b]!)
  let mergesJ ← (model.getObjVal? "merges" >>= Json.getArr?)
  let mut merges : Std.HashMap (Nat × Nat) (Nat × Nat) := {}
  let mut rank := 0
  for m in mergesJ do
    -- Either "a b" or ["a", "b"].
    let (a, b) ← match m.getStr? with
      | .ok s => match s.splitOn " " with
        | [a, b] => pure (a, b)
        | _ => throw s!"bad merge {s}"
      | .error _ => do
        let arr ← m.getArr?
        if h : arr.size = 2 then pure (← arr[0].getStr?, ← arr[1].getStr?)
        else throw "bad merge"
    let some ia := ids.get? a | throw s!"merge names unknown token {a}"
    let some ib := ids.get? b | throw s!"merge names unknown token {b}"
    let some ic := ids.get? (a ++ b) | throw s!"merge result {a ++ b} not in vocab"
    if !merges.contains (ia, ib) then merges := merges.insert (ia, ib) (rank, ic)
    rank := rank + 1
  let pre := (j.getObjVal? "pre_tokenizer").toOption
  let digits := match pre with
    | some p => (p.compress.splitOn "\"Digits\"").length > 1
    | none => false
  -- Qwen's regex is the one with `\p{M}` in it, or, up to Qwen3, the one with contractions in any case and single digits.
  -- Those older files leave marks (`\p{M}`) out of the letters, which is not done here: text in scripts that
  -- write vowels as marks, such as Kannada, can be cut differently there.
  let has := fun (s : String) => match pre with
    | some p => (p.compress.splitOn s).length > 1
    | none => false
  let qwen := has "\\p{M}" || (has "(?i:'s" && !has "{1,3}")
  return { pieces, byteId, merges, digits, qwen,
           specials := specials.qsort (fun a b => a.1.length > b.1.length) }

def load (path : System.FilePath) : IO Tokenizer := do
  let text ← IO.FS.readFile path
  match Json.parse text >>= ofJson with
  | .ok t => return t
  | .error e => throw (IO.userError s!"{path}: {e}")

end LMProof.HfTokenizer
