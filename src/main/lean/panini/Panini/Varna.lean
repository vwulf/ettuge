/-
The sounds (varṇa) of the Śiva-sūtras, written in SLP1 (the scheme vidyut uses),
with the phonetic facts the Siddhānta-kaumudī gives under 1.1.9
tulyāsyaprayatnaṃ savarṇam: place (sthāna) and inner effort (ābhyantara prayatna).
-/

-- The sounds are named by SLP1 letter (.v, .x, .c, ...), so ordinary local names like
-- v, x, c look like constructors to this linter. Every such use here means a variable.
set_option linter.constructorNameAsVariable false

namespace Panini

/-! ## Small list helpers (kept local so the project needs only core Lean) -/

def concatAll {α : Type} : List (List α) → List α
  | [] => []
  | l :: ls => l ++ concatAll ls

def dedup {α : Type} [BEq α] (l : List α) : List α :=
  l.foldl (fun acc x => if acc.contains x then acc else acc ++ [x]) []

def sameSet {α : Type} [BEq α] (l m : List α) : Bool :=
  l.all (fun x => m.contains x) && m.all (fun x => l.contains x)

def assoc {α β : Type} [BEq α] (k : α) : List (α × β) → Option β
  | [] => none
  | (a, b) :: rest => if a == k then some b else assoc k rest

/-! ## Sounds -/

/-- The sounds of the grammar, by SLP1 letter. Long ḹ, pluta, anunāsika vowels,
visarga, anusvāra, jihvāmūlīya and upadhmānīya are left out for now. -/
inductive Varna where
  | a | A | i | I | u | U | f | F | x | e | E | o | O
  | h | y | v | r | l
  | Y | m | N | R | n
  | J | B | G | Q | D
  | j | b | g | q | d
  | K | P | C | W | T | c | w | t
  | k | p
  | S | z | s
  deriving DecidableEq, Repr, Inhabited

namespace Varna

def all : List Varna :=
  [.a, .A, .i, .I, .u, .U, .f, .F, .x, .e, .E, .o, .O,
   .h, .y, .v, .r, .l,
   .Y, .m, .N, .R, .n,
   .J, .B, .G, .Q, .D,
   .j, .b, .g, .q, .d,
   .K, .P, .C, .W, .T, .c, .w, .t,
   .k, .p,
   .S, .z, .s]

/-- SLP1 letter. -/
def toChar : Varna → Char
  | .a => 'a'
  | .A => 'A'
  | .i => 'i'
  | .I => 'I'
  | .u => 'u'
  | .U => 'U'
  | .f => 'f'
  | .F => 'F'
  | .x => 'x'
  | .e => 'e'
  | .E => 'E'
  | .o => 'o'
  | .O => 'O'
  | .h => 'h'
  | .y => 'y'
  | .v => 'v'
  | .r => 'r'
  | .l => 'l'
  | .Y => 'Y'
  | .m => 'm'
  | .N => 'N'
  | .R => 'R'
  | .n => 'n'
  | .J => 'J'
  | .B => 'B'
  | .G => 'G'
  | .Q => 'Q'
  | .D => 'D'
  | .j => 'j'
  | .b => 'b'
  | .g => 'g'
  | .q => 'q'
  | .d => 'd'
  | .K => 'K'
  | .P => 'P'
  | .C => 'C'
  | .W => 'W'
  | .T => 'T'
  | .c => 'c'
  | .w => 'w'
  | .t => 't'
  | .k => 'k'
  | .p => 'p'
  | .S => 'S'
  | .z => 'z'
  | .s => 's'

/-- IAST spelling. -/
def iast : Varna → String
  | .a => "a"
  | .A => "ā"
  | .i => "i"
  | .I => "ī"
  | .u => "u"
  | .U => "ū"
  | .f => "ṛ"
  | .F => "ṝ"
  | .x => "ḷ"
  | .e => "e"
  | .E => "ai"
  | .o => "o"
  | .O => "au"
  | .h => "h"
  | .y => "y"
  | .v => "v"
  | .r => "r"
  | .l => "l"
  | .Y => "ñ"
  | .m => "m"
  | .N => "ṅ"
  | .R => "ṇ"
  | .n => "n"
  | .J => "jh"
  | .B => "bh"
  | .G => "gh"
  | .Q => "ḍh"
  | .D => "dh"
  | .j => "j"
  | .b => "b"
  | .g => "g"
  | .q => "ḍ"
  | .d => "d"
  | .K => "kh"
  | .P => "ph"
  | .C => "ch"
  | .W => "ṭh"
  | .T => "th"
  | .c => "c"
  | .w => "ṭ"
  | .t => "t"
  | .k => "k"
  | .p => "p"
  | .S => "ś"
  | .z => "ṣ"
  | .s => "s"

def ofChar? (ch : Char) : Option Varna := all.find? (fun v => v.toChar == ch)

/-- A vowel, by its sound (not by the pratyāhāra ac, which is derived in Sivasutra). -/
def isVowel : Varna → Bool
  | .a | .A | .i | .I | .u | .U | .f | .F | .x | .e | .E | .o | .O => true
  | _ => false

def isConsonant (v : Varna) : Bool := !v.isVowel

/-- Length in mātrās, as 1.2.27 ūkālo 'j ghrasvadīrghaplutaḥ measures it
(1 = hrasva, 2 = dīrgha). Consonants get 0. -/
def matra : Varna → Nat
  | .a | .i | .u | .f | .x => 1
  | .A | .I | .U | .F | .e | .E | .o | .O => 2
  | _ => 0

end Varna

/-- Parse an SLP1 string; characters that are not sounds (spaces, apostrophes) are dropped. -/
def slp (s : String) : List Varna := s.toList.filterMap Varna.ofChar?

def showSlp (l : List Varna) : String := l.foldl (fun acc v => acc.push v.toChar) ""

def showIast (l : List Varna) : String := l.foldl (fun acc v => acc ++ v.iast) ""

/-! ## Place and effort (SK under 1.1.9) -/

/-- Places of articulation. -/
inductive Sthana where
  | kantha | talu | murdha | danta | oshtha | nasika
  deriving DecidableEq, Repr

/-- Places, as the Siddhānta-kaumudī lists them under 1.1.9:
akuhavisarjanīyānāṃ kaṇṭhaḥ, icuyaśānāṃ tālu, ṛṭuraṣāṇāṃ mūrdhā, ḷtulasānāṃ dantāḥ,
upūpadhmānīyānām oṣṭhau, ñamaṅaṇanānāṃ nāsikā ca, edaitoḥ kaṇṭhatālu,
odautoḥ kaṇṭhoṣṭham, vakārasya dantoṣṭham. -/
def sthana : Varna → List Sthana
  | .a | .A | .k | .K | .g | .G | .h => [.kantha]
  | .N => [.kantha, .nasika]
  | .i | .I | .c | .C | .j | .J | .y | .S => [.talu]
  | .Y => [.talu, .nasika]
  | .f | .F | .w | .W | .q | .Q | .r | .z => [.murdha]
  | .R => [.murdha, .nasika]
  | .x | .t | .T | .d | .D | .l | .s => [.danta]
  | .n => [.danta, .nasika]
  | .u | .U | .p | .P | .b | .B => [.oshtha]
  | .m => [.oshtha, .nasika]
  | .e | .E => [.kantha, .talu]
  | .o | .O => [.kantha, .oshtha]
  | .v => [.danta, .oshtha]

/-- Inner effort (ābhyantara prayatna). -/
inductive Prayatna where
  | sprshta | ishatSprshta | vivrta | samvrta
  deriving DecidableEq, Repr

/-- SK under 1.1.9: spṛṣṭaṃ prayatanaṃ sparśānām, īṣatspṛṣṭam antaḥsthānām,
vivṛtam ūṣmaṇāṃ svarāṇāṃ ca. Short a is saṃvṛta in use but vivṛta while the
derivation runs (prakriyādaśāyāṃ tu vivṛtam eva); 8.4.68 a a restores it at the end.
We model the derivation stage, so a is vivṛta here. -/
def prayatna : Varna → Prayatna
  | .y | .v | .r | .l => .ishatSprshta
  | .h | .S | .z | .s => .vivrta
  | v => if v.isVowel then .vivrta else .sprshta

end Panini
