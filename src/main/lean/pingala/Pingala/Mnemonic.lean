import Pingala.Prastara

/-!
# ya-mā-tā-rā-ja-bhā-na-sa-la-gā

Prosodists name the eight three-syllable patterns (*gaṇa*s) by letters:
ya, ma, ta, ra, ja, bha, na, sa. The traditional mnemonic
*yamātārājabhānasalagāḥ* packs all eight into ten syllables. Slide a window
of three along it: each gaṇa starts at its own letter (*ya-mā-tā* is the
ya-gaṇa, *mā-tā-rā* the ma-gaṇa, …). Its last two syllables repeat its first
two, so read in a circle it is an eight-syllable de Bruijn sequence: every
three-syllable pattern occurs exactly once.

    ya mā tā rā ja bhā na sa la gā
    l  g  g  g  l  g   l  l  l  g
-/

namespace Pingala

def yamata : List Syl := [.L, .G, .G, .G, .L, .G, .L, .L, .L, .G]

/-- Every window of three consecutive syllables. -/
def windows3 : List Syl → List (List Syl)
  | a :: b :: c :: rest => [a, b, c] :: windows3 (b :: c :: rest)
  | _ => []

#guard (windows3 yamata).map showP = ["lgg", "ggg", "ggl", "glg", "lgl", "gll", "lll", "llg"]

/-- Eight windows, and every row of the three-syllable prastāra is one of
them, so each pattern appears exactly once. -/
theorem yamata_complete :
    (windows3 yamata).length = 8 ∧ ∀ p ∈ prastara 3, p ∈ windows3 yamata := by
  decide

/-- The last two syllables repeat the first two: read circularly it is a de
Bruijn sequence of length 8. -/
theorem yamata_circular : yamata.drop 8 = yamata.take 2 := by decide

end Pingala
