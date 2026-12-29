import LMProof.Bert
import LMProof.BertUnicode
import LMProof.Unicode

/-!
# BERT's uncased tokenizer for any text

`Bert.Vocab.encode` reads ASCII only. This is the whole of what Hugging Face's
`tokenizers` does for an uncased BERT: control characters go, accents and other
nonspacing marks go (so `Mādhava` is read as `madhava`), letters become lower case,
every punctuation mark and every Chinese character is a word of its own, and each word
is cut by WordPiece. `lmproof-minilm` compares the ids with `tokenizers`' own.
-/

namespace LMProof.BertText

open LMProof.Bert (Vocab)

private def foldMap : Std.HashMap Char (List Char) :=
  (BertUnicode.folds.splitOn " ").foldl (init := {}) fun m s =>
    match s.toList with
    | c :: cs => m.insert c cs
    | [] => m

/-- A Hangul syllable in its letters (Unicode's arithmetic for them). -/
private def hangul (c : Char) : List Char :=
  let s := c.toNat - 0xac00
  let jamo := [Char.ofNat (0x1100 + s / 588), Char.ofNat (0x1161 + s % 588 / 28)]
  if s % 28 = 0 then jamo else jamo ++ [Char.ofNat (0x11a7 + s % 28)]

/-- What is left of a character: nothing, itself, or its base in lower case. -/
def fold (c : Char) : List Char :=
  if c.toNat < 128 then if 32 ≤ c.toNat && c.toNat ≠ 127 then [c.toLower] else []
  else if Unicode.inRanges BertUnicode.dropRanges c then []
  else if 0xac00 ≤ c.toNat && c.toNat < 0xd7a4 then hangul c
  else foldMap.getD c [c]

/-- The blocks of Chinese characters that BERT's authors listed. -/
def isChinese (c : Char) : Bool :=
  let x := c.toNat
  (0x4e00 ≤ x && x ≤ 0x9fff) || (0x3400 ≤ x && x ≤ 0x4dbf) || (0x20000 ≤ x && x ≤ 0x2a6df) ||
    (0x2a700 ≤ x && x ≤ 0x2b73f) || (0x2b740 ≤ x && x ≤ 0x2b81f) || (0x2b920 ≤ x && x ≤ 0x2ceaf) ||
    (0xf900 ≤ x && x ≤ 0xfaff) || (0x2f800 ≤ x && x ≤ 0x2fa1f)

def isPunct (c : Char) : Bool := Bert.isPunct c || (c.toNat > 127 && Unicode.inRanges BertUnicode.punctRanges c)

/-- The words that WordPiece gets. -/
def words (text : String) : Array String := Id.run do
  let mut out := #[]
  let mut word := ""
  for c in text.toList do
    if Unicode.isSpace c then
      if !word.isEmpty then out := out.push word
      word := ""
    else
      let alone := isChinese c
      for d in fold c do
        if alone || isPunct d then
          if !word.isEmpty then out := out.push word
          out := out.push d.toString
          word := ""
        else word := word.push d
  return if word.isEmpty then out else out.push word

#guard words "Mādhava's π, ಕನ್ನಡ!" == #["madhava", "'", "s", "π", ",", "ಕನನಡ", "!"]

def ids (v : Vocab) (text : String) : Array Nat := (words text).flatMap v.word

def cls (v : Vocab) : Nat := v.ids.getD "[CLS]" 101
def sep (v : Vocab) : Nat := v.ids.getD "[SEP]" 102

/-- `[CLS] text [SEP]`, the text cut so that all fits in `max` tokens. -/
def encode (v : Vocab) (max : Nat) (text : String) : Array Nat :=
  (#[cls v] ++ (ids v text).take (max - 2)).push (sep v)

/-- `[CLS] question [SEP] passage [SEP]`, and each token's type (0, then 1). The passage
is cut to fit, which is what `tokenizers` does while the passage is the longer one. -/
def encodePair (v : Vocab) (max : Nat) (question passage : String) : Array Nat × Array Nat :=
  let q := encode v max question
  let p := ((ids v passage).take (max - q.size - 1)).push (sep v)
  (q ++ p, Array.replicate q.size 0 ++ Array.replicate p.size 1)

end LMProof.BertText
