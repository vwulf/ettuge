import Pingala
import Pingala.Math

/-!
# Read the Verse: Piṅgala, compiled

This is the companion to the article *Read the Verse: Piṅgala's Binary
Numbers, Algorithms and Proofs*
(<https://vwulf.github.io/ettuge/FP/pingala-read-the-verse>) and to its sequel
on Virahāṅka's *mātrā-meru*
(<https://vwulf.github.io/ettuge/FP/virahanka-matra-meru>). It follows the
article's sections in order. For each sūtra it gives the text, the Lean
function that carries it out, the function running on the article's examples,
and the theorem that says it is right. The output under each command is
Lean's own: this page is generated from a file that CI builds, so nothing
here can drift from the proofs.

Each theorem is shown twice: first as mathematics, printed from the
declaration itself by `#math` (using Kyle Miller's LeanTeX), then as Lean.
Both come from the same statement, so the mathematics is exactly what Lean
proved.

Every module of the proof is also on this site, under **Pingala** in the
sidebar, with all of its proofs.
-/

open Pingala

/-!
## §3. naṣṭa: from a row number to a pattern

**8.24** *l ardhe*, **8.25** *sa eke g*: "(write) l when (the number)
halves; with one (added), g". A syllable is `G` (guru) or `L` (laghu):
-/

#check (Syl.G : Syl)
#check (Syl.L : Syl)

/-!
The rule, once per syllable:
-/

example (k n : Nat) : nashta (k + 1) n =
    if n % 2 = 0 then .L :: nashta k (n / 2) else .G :: nashta k ((n + 1) / 2) := rfl

/-!
Row 5 of the table of three-syllable patterns. 5 is odd, so add one, halve
to 3, write g; 3 is odd, so 4, halve to 2, g; 2 halves, l.
-/

#eval showP (nashta 3 5)

/-!
All eight rows:
-/

#eval (List.range 8).map fun i => showP (nashta 3 (i + 1))

/-!
## §4. uddiṣṭa: from a pattern to its row number

**8.26** *pratiloma-gaṇaṃ dvir l-ādyam*, **8.27** *tato gy ekaṃ jahyāt*:
"counting in reverse order, double, starting with l; then, at g, drop one".
-/

example (r : List Syl) : uddishta (.L :: r) = 2 * uddishta r := rfl
example (r : List Syl) : uddishta (.G :: r) = 2 * uddishta r - 1 := rfl

#eval uddishta [.G, .G, .L]

/-!
The two procedures undo each other, on exactly the row numbers `1 … 2^k`:
-/

#math uddishta_nashta
#check @uddishta_nashta
#math nashta_uddishta
#check @nashta_uddishta

/-!
Kedārabhaṭṭa's iterative version adds the place values of the l's. It always
gives the same answer, less one. So rows are binary counting, from 1:
-/

example (r : List Syl) : placeSum (.L :: r) = 2 * placeSum r + 1 := rfl
example (r : List Syl) : placeSum (.G :: r) = 2 * placeSum r := rfl
#math uddishta_eq_kedara
#check @uddishta_eq_kedara

/-!
## §5. prastāra: the whole table

**8.20–8.23** *dvikau glau*, *miśrau ca*, *pṛthag lā miśrāḥ*, *vasavas
trikāḥ*. The table for one more syllable is the whole table with a g added,
then the whole table again with an l added:
-/

example (k : Nat) : prastara (k + 1) =
    (prastara k).map (· ++ [.G]) ++ (prastara k).map (· ++ [.L]) := rfl

#eval (prastara 3).map showP

/-!
Kedārabhaṭṭa starts from all g's and repeatedly writes l under the first g,
copying the rest and turning earlier l's into g's: adding one in binary.
-/

example (r : List Syl) : next (.G :: r) = .L :: r := rfl
example (r : List Syl) : next (.L :: r) = .G :: next r := rfl

#eval (kedaraPrastara 3).map showP

/-!
The two tables agree for every number of syllables:
-/

#math kedara_eq_pingala
#check @kedara_eq_pingala
#math length_prastara
#check @length_prastara

/-!
## §6. saṅkhyā and adhvayoga: counting with a stack

**8.28** *dvir ardhe*, **8.29** *rūpe śūnyam*, **8.30** *dviḥ śūnye*,
**8.31** *tāvad ardhe tad-guṇitam*. Going down from `n`, leave a mark
*two* where it halves and *zero* (*śūnya*) where one is taken away:
-/

#eval marks 6

/-!
Going back up through the marks: at a *zero* double, at a *two* square.
-/

example (r : List Mark) : unstack (.shunya :: r) = 2 * unstack r := rfl
example (r : List Mark) : unstack (.dvi :: r) = unstack r ^ 2 := rfl

#eval unstack (marks 6)

#math unstack_marks_eq_pow
#check @unstack_marks_eq_pow

/-!
**8.32** *dvir dvy-ūnaṃ tad-antānām*: all patterns of length 1 to `n`
together number twice the count for `n`, less two.
-/

#eval (List.range 6).map fun n => adhvayoga (n + 1)

#math adhvayoga_eq
#check @adhvayoga_eq

/-!
## §7. meru: the triangle

How many patterns of `k` syllables have exactly `r` laghus? Each cell is the
sum of the two above it:
-/

example (k r : Nat) : meru (k + 1) (r + 1) = meru k r + meru k (r + 1) := rfl

#eval (List.range 7).map (meru 6)

#math countL_prastara
#check @countL_prastara

/-!
## §8. ya-mā-tā-rā-ja-bhā-na-sa-la-gā

The mnemonic, as syllables. Each window of three is one *gaṇa*, and all
eight occur once:
-/

#eval showP yamata
#eval (windows3 yamata).map showP

#math yamata_complete
#check @yamata_complete

/-!
## Virahāṅka: the mātrā-meru

In a duration metre an l lasts one *mātrā* and a g two. Virahāṅka's rule:
the patterns for `n` are those for `n − 1` with an l added, and those for
`n − 2` with a g added.
-/

example (n : Nat) : matra (n + 2) =
    (matra n).map (.G :: ·) ++ (matra (n + 1)).map (.L :: ·) := rfl

#eval (matra 4).map showP

/-!
How many patterns last 1, 2, 3, … mātrās:
-/

#eval (List.range 10).map fun n => (matra (n + 1)).length

/-!
The list holds exactly the patterns of that duration, each once, and there
are Fibonacci-many of them:
-/

#math mem_matra
#check @mem_matra
#math nodup_matra
#check @nodup_matra
#math length_matra
#check @length_matra

/-!
The same numbers lie on the shallow diagonals of Piṅgala's meru:
-/

#eval (List.range 10).map fibDiag

#math fibDiag_eq_fib
#check @fibDiag_eq_fib

/-!
naṣṭa and uddiṣṭa for duration metres, inverse to each other:
-/

#eval (List.range 5).map fun i => showP (nashtaM 4 (i + 1))

#math rankM_nashtaM
#check @rankM_nashtaM
#math nashtaM_rankM
#check @nashtaM_rankM

/-!
## What the proofs rest on

Nothing beyond Lean's standard axioms:
-/

#print axioms kedara_eq_pingala
#print axioms countL_prastara
#print axioms length_matra
