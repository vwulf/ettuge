/-
The decoder against the table.

Every phrase decodes to the value its source prints, except for three listed by
name below. Those three are recorded rather than hidden: if a corrected reading or a
changed rule moves any of them, the list check fails and someone has to look.
-/
import Katapayadi.Decode
import Katapayadi.Phrases

namespace Katapayadi

/-- A row decodes to its printed value. -/
def Row.matches (r : Row) : Bool := decode? r.phrase r.ltr == some r.printed

/-- Every phrase is made of letters the decoder knows. -/
#guard phrases.all (fun r => (decode? r.phrase r.ltr).isSome)

#guard phrases.length == 114

/-- The three places where the decoder and the printed value disagree, with what
each decodes to. All three differ by one digit or one syllable; the printed editions
were not checked, so which side holds the error is open. -/
def knownDisagreements : List (String × Nat × Nat) :=
  [ -- Yuktidīpikā 2.457 via sankara.net, printed −12402 (a minus sign is never encoded)
    ("ratnaughapuṣṭo", 12402, 11402),
    -- same verse, printed −1390528
    ("jāyamānāndhalokena", 1390528, 1390518),
    -- Bhāskara II commentary, Sarma 2012 prints 3321: no reading of the three
    -- syllables gives it (first consonant of ṅg: 521; both: 3521; left to right: 123),
    -- so a fourth syllable worth 3 (ga ḍa ba la) has probably been lost.
    ("karaṅgā", 3321, 321) ]

/-- Exactly these rows fail, and each decodes to the value recorded for it. -/
#guard (phrases.filter (! ·.matches)).map (fun r => (r.phrase, r.printed, (decode? r.phrase r.ltr).getD 0))
  == knownDisagreements

/-- So the decoder matches 111 of the 114 printed values. -/
#guard (phrases.filter (·.matches)).length == 111

/-! ## Single rows worth pinning -/

-- ḷ = 9: printed 1703790 needs it (read as l, 3, it gives 1703730).
#guard decode? "nāḷo'sau gānasampat" == some 1703790
#guard decode? "nālo'sau gānasampat" == some 1703730
-- Variant readings are numeric variants: one syllable, one digit (26″ against 29″).
#guard decode? "taruṇo balīyānāḍhyaḥ" == some 10133526
#guard decode? "dharaṇo balīyānāḍhyaḥ" == some 10133529
-- Āryabhaṭa II reads left to right.
#guard decode? "ghaḍaphenanenananūnīnāḥ" (ltr := true) == some 4320000000
-- Mādhava's π verse: the circumference for diameter 10^10.
#guard decode? "caṇḍāṃśucandrādhamakumbhipālaiḥ" == some 31415926536

/-! ## Mēḷakarta names: the first two syllables, right to left -/

#guard melakarta.length == 72
#guard melakarta.map (·.1) == List.range' 1 72

def melaBy (conj : Conjunct) (name : String) : Option Nat :=
  decode? name (conj := conj) (syllables := some 2)

/-- Which rule a name fits. -/
def melaRule (n : Nat) (name : String) : String :=
  if melaBy .last name == some n then "standard"
  else if melaBy .first name == some n then "first consonant of conjunct"
  else "neither"

/-- 63 of the 72 fit the standard rule. -/
#guard (melakarta.filter (fun (n, s) => melaRule n s == "standard")).length == 63

/-- Six fit only if the first consonant of a conjunct counts, the opposite of
Kerala practice. -/
#guard (melakarta.filter (fun (n, s) => melaRule n s == "first consonant of conjunct")).map (·.1)
  == [16, 48, 54, 55, 66, 68]

/-- Three fit neither as usually spelled: naṭabhairavī gives 10; siṃhendramadhyamam
needs ṃh read as m + h with the m counted; ṛṣabhapriyā needs ṛ read as the syllable ri. -/
#guard (melakarta.filter (fun (n, s) => melaRule n s == "neither")).map (fun (n, s) => (n, s, (melaBy .last s).getD 0))
  == [(20, "naṭabhairavī", 10), (57, "siṃhendramadhyamam", 87), (62, "ṛṣabhapriyā", 60)]

/-- Spelled out, the two readings give the right numbers: ṃh as the conjunct mh with its
first consonant counted, and ṛ as ri. -/
#guard decode? "simhendramadhyamam" (conj := .first) (syllables := some 2) == some 57
#guard decode? "riṣabhapriyā" (syllables := some 2) == some 62

end Katapayadi
