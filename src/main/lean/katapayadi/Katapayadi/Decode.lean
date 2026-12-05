/-
The kaṭapayādi decoder, rule by rule.

  1: k ṭ p y   2: kh ṭh ph r   3: g ḍ b l   4: gh ḍh bh v   5: ṅ ṇ m ś
  6: c t ṣ     7: ch th s      8: j d h     9: jh dh ḷ      0: ñ n, or a bare vowel

* Each syllable gives one digit, from its consonant cluster.
* In a conjunct only the last consonant counts (Kerala practice). `Conjunct.first`
  is the other reading, which six mēḷakarta names need.
* A consonant with no vowel after it gives nothing; so do anusvāra and visarga.
* Digits are read right to left: the first syllable is the units digit. Āryabhaṭa II
  reads left to right.

The input is IAST in Unicode NFC, lower case. This is a port of `scripts/kp.py`;
`Katapayadi/Checks.lean` runs both readings over the same table.
-/

namespace Katapayadi

/-- The digit of one consonant, written as IAST (one letter, or a letter plus h). -/
def digitOf : String → Nat
  | "k" | "ṭ" | "p" | "y" => 1
  | "kh" | "ṭh" | "ph" | "r" => 2
  | "g" | "ḍ" | "b" | "l" => 3
  | "gh" | "ḍh" | "bh" | "v" => 4
  | "ṅ" | "ṇ" | "m" | "ś" => 5
  | "c" | "t" | "ṣ" => 6
  | "ch" | "th" | "s" => 7
  | "j" | "d" | "h" => 8
  | "jh" | "dh" | "ḷ" => 9
  | _ => 0  -- ñ, n

/-- What one character is. Vowels are single letters here; ai and au are read as
one vowel by `clusters`. Vocalic ṛ is a vowel (so it gives 0 when it stands alone);
ḷ is the consonant of 9. -/
inductive Kind where
  | skip | vowel | cons | bad
  deriving DecidableEq, Repr

def classify (c : Char) : Kind :=
  if " -’'ʼ·/|.,;:ṃḥ".contains c then .skip
  else if "aāiīuūṛṝeo".contains c then .vowel
  else if "kgṅcjñṭḍṇtdnpbmyrlvśṣshḷ".contains c then .cons
  else .bad

/-- Stops that take a following h as their aspiration: kh gh ch jh ṭh ḍh th dh ph bh. -/
def aspirable (c : Char) : Bool := "kgcjṭḍtdpb".contains c

/-- Split a phrase into syllables, keeping each syllable's consonant cluster
(possibly empty). Consonants left over at the end are dropped; an unknown
character is an error. -/
def clusters : List Char → List String → Except String (List (List String))
  | [], _ => .ok []
  | 'a' :: 'i' :: t, cl => (cl :: ·) <$> clusters t []
  | 'a' :: 'u' :: t, cl => (cl :: ·) <$> clusters t []
  | c :: rest@('h' :: t), cl =>
    if aspirable c then clusters t (cl ++ [String.ofList [c, 'h']])
    else match classify c with
      | .skip => clusters rest cl
      | .vowel => (cl :: ·) <$> clusters rest []
      | .cons => clusters rest (cl ++ [c.toString])
      | .bad => .error s!"unknown character {c}"
  | c :: t, cl =>
    match classify c with
    | .skip => clusters t cl
    | .vowel => (cl :: ·) <$> clusters t []
    | .cons => clusters t (cl ++ [c.toString])
    | .bad => .error s!"unknown character {c}"

/-- Which consonant of a conjunct carries the digit. -/
inductive Conjunct where
  | last | first
  deriving DecidableEq, Repr

/-- One syllable's digit. -/
def syllableDigit (conj : Conjunct) (cl : List String) : Nat :=
  match conj with
  | .last => match cl.getLast? with | some c => digitOf c | none => 0
  | .first => match cl.head? with | some c => digitOf c | none => 0

/-- The digits in written order, first syllable first. -/
def digits (s : String) (conj : Conjunct := .last) : Except String (List Nat) :=
  (·.map (syllableDigit conj)) <$> clusters s.toList []

/-- Right to left: the first digit is the units. -/
def valueRtl (ds : List Nat) : Nat := ds.foldr (fun d acc => d + 10 * acc) 0

/-- Left to right, as Āryabhaṭa II reads. -/
def valueLtr (ds : List Nat) : Nat := ds.foldl (fun acc d => 10 * acc + d) 0

/-- Decode a phrase. `syllables` keeps only the first n syllables (mēḷakarta names
encode their number in the first two). -/
def decode (s : String) (ltr : Bool := false) (conj : Conjunct := .last)
    (syllables : Option Nat := none) : Except String Nat := do
  let ds ← digits s conj
  let ds := match syllables with | some n => ds.take n | none => ds
  return if ltr then valueLtr ds else valueRtl ds

/-- `decode`, with errors as `none`. -/
def decode? (s : String) (ltr : Bool := false) (conj : Conjunct := .last)
    (syllables : Option Nat := none) : Option Nat :=
  (decode s ltr conj syllables).toOption

/-! ## The rules on small cases -/

#guard decode? "ka" == some 1
#guard decode? "kha" == some 2           -- an aspirate is one consonant
#guard decode? "a" == some 0             -- a bare vowel is 0
#guard decode? "kaṭa" == some 11
#guard decode? "kara" == some 21         -- right to left
#guard decode? "kara" (ltr := true) == some 12
#guard decode? "kṣa" == some 6           -- conjunct: the last consonant, ṣ
#guard decode? "kṣa" (conj := .first) == some 1
#guard decode? "kaṃ" == some 1           -- anusvāra counts for nothing
#guard decode? "kat" == some 1           -- a final consonant counts for nothing
#guard decode? "kai" == some 1           -- ai is one vowel
#guard decode? "ṛ" == some 0             -- vocalic ṛ as a vowel
#guard decode? "aha" == some 80          -- a h that follows a vowel is the consonant h
#guard decode? "x" == none           -- not a letter of the scheme

end Katapayadi
