/-
Vowel sandhi (ac-sandhi) inside the adhikāra 6.1.72 saṃhitāyām, and how rival
rules are settled.

  6.1.77  iko yaṇ aci           — ik before a vowel becomes yaṇ
  6.1.78  eco 'yavāyāvaḥ        — ec before a vowel becomes ay av āy āv
  6.1.84  ekaḥ pūrvaparayoḥ     — adhikāra: one substitute for both sounds
  6.1.87  ād guṇaḥ              — a-sound + vowel: one guṇa
  6.1.88  vṛddhir eci           — a-sound + ec: one vṛddhi
  6.1.97  ato guṇe              — non-final a + guṇa: the later sound (pararūpa)
  6.1.101 akaḥ savarṇe dīrghaḥ  — ak + savarṇa vowel: one long vowel
  6.1.109 eṅaḥ padāntād ati     — word-final e/o + a: the earlier sound (pūrvarūpa)

  1.4.2   vipratiṣedhe paraṃ kāryam — in a tie, the later rule wins
-/
import Panini.Paribhasha
import Panini.Sutra

-- The sounds are named by SLP1 letter (.v, .x, .c, ...), so ordinary local names like
-- v, x, c look like constructors to this linter. Every such use here means a variable.
set_option linter.constructorNameAsVariable false

namespace Panini

/-- Where two sounds meet: the last sound of the left part, the first of the right,
and whether the left part ends a word (padānta). -/
structure Site where
  left : Varna
  right : Varna
  padanta : Bool
  deriving DecidableEq, Repr

/-- An operational rule (vidhi): when it applies, and what replaces [left, right]. -/
structure Rule where
  sutra : SutraId
  applies : Site → Bool
  result : Site → List Varna

/-- 6.1.77 iko yaṇ aci. SK: sthānata āntaryād īkārasya yakāraḥ. -/
def r6_1_77 : Rule :=
  { sutra := ⟨6, 1, 77⟩
    applies := fun s => ikS.contains s.left && acS.contains s.right
    result := fun s => (antaratama yaR [s.left]).toList ++ [s.right] }

/-- The substitutes of 6.1.78: ay av āy āv. -/
def ayavayav : List (List Varna) := [[.a, .y], [.a, .v], [.A, .y], [.A, .v]]

/-- 6.1.78 eco 'yavāyāvaḥ, paired off by 1.3.10 (SK: ecaḥ kramād ay av āy āv). -/
def r6_1_78 : Rule :=
  { sutra := ⟨6, 1, 78⟩
    applies := fun s => ec.contains s.left && acS.contains s.right
    result := fun s => (yathasankhya ec ayavayav s.left).getD [] ++ [s.right] }

/-- 6.1.87 ād guṇaḥ, one substitute for both (6.1.84), chosen by 1.1.50, with 1.1.51. -/
def r6_1_87 : Rule :=
  { sutra := ⟨6, 1, 87⟩
    applies := fun s => avarna.contains s.left && acS.contains s.right
    result := fun s =>
      match antaratama guna [s.left, s.right] with
      | some g => rapara [s.left, s.right] g
      | none => [] }

/-- 6.1.88 vṛddhir eci. Kāśikā: ād guṇasyāpavādaḥ. -/
def r6_1_88 : Rule :=
  { sutra := ⟨6, 1, 88⟩
    applies := fun s => avarna.contains s.left && ec.contains s.right
    result := fun s => (antaratama vrddhi [s.left, s.right]).toList }

/-- 6.1.97 ato guṇe: after a non-final short a (ataḥ is tapara; apadāntāt carries over
from 6.1.96), a guṇa sound replaces both. -/
def r6_1_97 : Rule :=
  { sutra := ⟨6, 1, 97⟩
    applies := fun s => (tapara .a).contains s.left && guna.contains s.right && !s.padanta
    result := fun s => [s.right] }

/-- 6.1.101 akaḥ savarṇe dīrghaḥ, with aci from 6.1.77 (SK: aci kim? kumārī śete).
The long vowel is taken from the savarṇas of the first sound, then 1.1.50 picks; so
ḷ + ḷ gives ṝ, since ḷ has no long form (Kāśikā on 1.1.9: ḷvarṇasya dīrghā na santi). -/
def r6_1_101 : Rule :=
  { sutra := ⟨6, 1, 101⟩
    applies := fun s => akS.contains s.left && acS.contains s.right && savarna s.left s.right
    result := fun s => (antaratama (dirgha.filter (savarna s.left)) [s.left, s.right]).toList }

/-- 6.1.109 eṅaḥ padāntād ati: word-final e/o and a short a become the earlier sound
(ati is tapara: short a only; Kāśikā: tapakaraṇaṃ kim? vāyavāyāhi). -/
def r6_1_109 : Rule :=
  { sutra := ⟨6, 1, 109⟩
    applies := fun s => s.padanta && eN.contains s.left && (tapara .a).contains s.right
    result := fun s => [s.left] }

def acSandhiRules : List Rule := [r6_1_77, r6_1_78, r6_1_87, r6_1_88, r6_1_97, r6_1_101, r6_1_109]

/-! ## Settling rival rules -/

/-- Every vowel meeting: each pair of vowels, word-final or not. -/
def sites : List Site :=
  concatAll (acS.map fun l => concatAll (acS.map fun r => [⟨l, r, true⟩, ⟨l, r, false⟩]))

/-- Wherever `e` applies, `g` applies too. Computed over all vowel meetings. -/
def domainWithin (e g : Rule) : Bool := sites.all (fun s => !e.applies s || g.applies s)

/-- `e` is the special rule (apavāda) for `g`: its domain lies strictly inside `g`'s,
so `g` would always have applied where `e` does ("yena nāprāpte"). This is the
specificity Kiparsky describes, computed rather than stated. -/
def moreSpecific (e g : Rule) : Bool := domainWithin e g && !domainWithin g e

/-- The apavāda statements the Kāśikā makes for these rules, as data:
6.1.88 ād guṇasyāpavādaḥ; 6.1.97 akaḥ savarṇe dīrghasya apavādaḥ, and it stops
6.1.88 in pace; 6.1.109 ayavādeśayor ayam apavādaḥ. -/
def kasikaApavada : List (SutraId × SutraId) :=
  [(⟨6, 1, 88⟩, ⟨6, 1, 87⟩), (⟨6, 1, 97⟩, ⟨6, 1, 101⟩), (⟨6, 1, 97⟩, ⟨6, 1, 88⟩),
   (⟨6, 1, 109⟩, ⟨6, 1, 78⟩)]

/-- How rivals are settled.
* `para`: 1.4.2 alone, the later rule wins.
* `specific`: drop any rule that a more specific applicable rule covers, then 1.4.2.
* `kasika`: as `specific`, plus the Kāśikā's stated apavādas. -/
inductive Policy where
  | para | specific | kasika
  deriving DecidableEq, Repr

def blocks : Policy → Rule → Rule → Bool
  | .para, _, _ => false
  | .specific, e, g => moreSpecific e g
  | .kasika, e, g => moreSpecific e g || kasikaApavada.contains (e.sutra, g.sutra)

/-- 1.4.2 vipratiṣedhe paraṃ kāryam: of the rules still standing, the later one. -/
def laterOf (acc : Option Rule) (r : Rule) : Option Rule :=
  match acc with
  | none => some r
  | some b => if r.sutra.key > b.sutra.key then some r else some b

def choose (pol : Policy) (s : Site) : Option Rule :=
  let app := acSandhiRules.filter (fun r => r.applies s)
  let standing := app.filter (fun g => !app.any (fun e => blocks pol e g))
  standing.foldl laterOf none

/-- The rules that apply at a meeting, before any is chosen. -/
def applicable (s : Site) : List SutraId :=
  (acSandhiRules.filter (fun r => r.applies s)).map (·.sutra)

/-- Join two parts with one round of vowel sandhi at the seam.
Returns the result and the sūtra that applied, if any. -/
def join (pol : Policy) (w1 w2 : List Varna) (padanta : Bool) : List Varna × Option SutraId :=
  match w1.getLast?, w2.head? with
  | some x, some y =>
    let s : Site := ⟨x, y, padanta⟩
    match choose pol s with
    | some r => (w1.dropLast ++ r.result s ++ w2.tail, some r.sutra)
    | none => (w1 ++ w2, none)
  | _, _ => (w1 ++ w2, none)

/-- `sandhi "daRqa" "agram"` in SLP1, giving the result and the sūtra used. -/
def sandhi (w1 w2 : String) (padanta : Bool := true) (pol : Policy := .kasika) : String × String :=
  let (out, used) := join pol (slp w1) (slp w2) padanta
  (showSlp out, match used with | some i => toString i | none => "-")

end Panini
