/-!
# Piṅgala's syllables, and the two lookup procedures

Piṅgala's *Chandaḥśāstra* (chapter 8) works with two kinds of syllable:
*guru* (heavy, written `g`) and *laghu* (light, written `l`). A metre of `k`
syllables is a list of `k` of them, read left to right.

The rows of the *prastāra* (the full table of `2^k` patterns, see
`Pingala.Prastara`) are numbered from 1. Two sūtras move between a row number
and its pattern:

* **naṣṭa** (8.24–8.25, *lardhe* / *sa-eke g*): from a row number, recover the
  pattern. Halve the number: if it halves evenly write `l`; otherwise add one,
  halve, and write `g`.
* **uddiṣṭa** (8.26–8.27, *pratiloma-gaṇaṃ dvir l-ādyam* / *tato gy ekaṃ
  jahyāt*): from a pattern, recover its row. Count from the right starting at
  one, doubling at each syllable, and at a `g` drop one.

Kedārabhaṭṭa's *Vṛttaratnākara* (later) gives an iterative uddiṣṭa: write
1, 2, 4, … over the syllables from the left, add up the numbers over the
`l`s, and add one. That is `placeSum` below, plus one.

Reading of the sūtras follows Amba Kulkarni's lecture *Recursion and
Combinatorial Mathematics in Chandaśāstra*.
-/

namespace Pingala

/-- A syllable: `G` is guru (heavy), `L` is laghu (light). -/
inductive Syl where
  | G
  | L
  deriving DecidableEq, Repr

/-- `g` or `l`, as Piṅgala abbreviates them. -/
def Syl.toChar : Syl → Char
  | .G => 'g'
  | .L => 'l'

/-- A pattern written the way Piṅgala writes it, e.g. `"ggl"`. -/
def showP (p : List Syl) : String := String.ofList (p.map Syl.toChar)

/-- **naṣṭa**: the pattern of `k` syllables in row `n` (rows counted from 1).
*lardhe*: if `n` halves, write `l` and go on with `n / 2`;
*sa-eke g*: otherwise write `g` and go on with `(n + 1) / 2`. -/
def nashta : Nat → Nat → List Syl
  | 0,     _ => []
  | k + 1, n => if n % 2 = 0 then .L :: nashta k (n / 2) else .G :: nashta k ((n + 1) / 2)

/-- **uddiṣṭa** (Piṅgala): the row number of a pattern. Reading from the
right, start at 1, double at each syllable, and drop one at a `g`. With the
pattern's first syllable at the head of the list, "from the right" is a
right fold. -/
def uddishta : List Syl → Nat
  | []      => 1
  | .G :: r => 2 * uddishta r - 1
  | .L :: r => 2 * uddishta r

/-- Kedārabhaṭṭa's place values: 1, 2, 4, … from the left, summed over the
`l`s. His uddiṣṭa is `placeSum p + 1`. -/
def placeSum : List Syl → Nat
  | []      => 0
  | .G :: r => 2 * placeSum r
  | .L :: r => 2 * placeSum r + 1

theorem nashta_even (k n : Nat) (h : n % 2 = 0) :
    nashta (k + 1) n = .L :: nashta k (n / 2) := by
  simp only [nashta, h, ↓reduceIte]

theorem nashta_odd (k n : Nat) (h : n % 2 ≠ 0) :
    nashta (k + 1) n = .G :: nashta k ((n + 1) / 2) := by
  simp only [nashta, h, ↓reduceIte]

theorem uddishta_G (r : List Syl) : uddishta (.G :: r) = 2 * uddishta r - 1 := rfl
theorem uddishta_L (r : List Syl) : uddishta (.L :: r) = 2 * uddishta r := rfl
theorem placeSum_G (r : List Syl) : placeSum (.G :: r) = 2 * placeSum r := rfl
theorem placeSum_L (r : List Syl) : placeSum (.L :: r) = 2 * placeSum r + 1 := rfl

/-! The worked example from the tweet: row 5 of the three-syllable table. -/

#guard nashta 3 5 = [.G, .G, .L]
#guard showP (nashta 3 5) = "ggl"
#guard uddishta [.G, .G, .L] = 5
#guard placeSum [.G, .G, .L] + 1 = 5
-- Row 1 is all heavy: naṣṭa runs for exactly `k` syllables.
#guard showP (nashta 3 1) = "ggg"

end Pingala
