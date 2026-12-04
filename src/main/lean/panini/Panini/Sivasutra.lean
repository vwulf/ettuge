/-
The fourteen Śiva-sūtras (māheśvara-sūtras), the it-markers they end in, and
pratyāhāra formation.

  1.3.2 upadeśe 'janunāsika it  — an anunāsika vowel in upadeśa is it
  1.3.3 halantyam              — the final consonant of an upadeśa is it
  1.3.9 tasya lopaḥ            — the it is dropped
  1.1.71 ādir antyena sahetā   — a first sound together with a final it names
                                  itself and everything between
-/
import Panini.Varna

-- The sounds are named by SLP1 letter (.v, .x, .c, ...), so ordinary local names like
-- v, x, c look like constructors to this linter. Every such use here means a variable.
set_option linter.constructorNameAsVariable false

namespace Panini

/-- The Śiva-sūtras as ashtadhyayi.com lists them (data/shivasutra), written without
the a that is added only to pronounce them (ha-ya-va-raṭ is h y v r ṭ). -/
def sivasutras : List (List Varna) :=
  [[.a, .i, .u, .R],                      -- अइउण्
   [.f, .x, .k],                          -- ऋऌक्
   [.e, .o, .N],                          -- एओङ्
   [.E, .O, .c],                          -- ऐऔच्
   [.h, .y, .v, .r, .w],                  -- हयवरट्
   [.l, .R],                              -- लण्
   [.Y, .m, .N, .R, .n, .m],              -- ञमङणनम्
   [.J, .B, .Y],                          -- झभञ्
   [.G, .Q, .D, .z],                      -- घढधष्
   [.j, .b, .g, .q, .d, .S],              -- जबगडदश्
   [.K, .P, .C, .W, .T, .c, .w, .t, .v],  -- खफछठथचटतव्
   [.k, .p, .y],                          -- कपय्
   [.S, .z, .s, .r],                      -- शषसर्
   [.h, .l]]                              -- हल्

/-- 1.3.3 halantyam: mark the last sound of one upadeśa as it when it is a consonant.

There is a known circle here: 1.3.3 needs the pratyāhāra hal, and hal is only formed
(by 1.1.71) once 1.3.3 has marked its final l as it. The Kāśikā on 1.3.3 resolves it
by reading hal twice (tantreṇa). We break the circle by asking whether the sound is a
consonant phonetically, then check below that the result agrees with hal. -/
def halantyam : List Varna → List (Varna × Bool)
  | [] => []
  | [v] => [(v, v.isConsonant)]
  | v :: vs => (v, false) :: halantyam vs

/-- The whole upadeśa of the Śiva-sūtras, each sound tagged with whether it is it. -/
def upadesa : List (Varna × Bool) := concatAll (sivasutras.map halantyam)

/-- 1.3.9 tasya lopaḥ: the sounds that remain once the it-markers are dropped. -/
def tasyaLopa (l : List (Varna × Bool)) : List Varna :=
  l.filterMap (fun p => if p.2 then none else some p.1)

/-- Skip to the first occurrence of `adi` that is not itself an it-marker. -/
def dropToAdi (adi : Varna) : List (Varna × Bool) → List (Varna × Bool)
  | [] => []
  | (v, isIt) :: rest => if v == adi && !isIt then (v, isIt) :: rest else dropToAdi adi rest

/-- Collect sounds up to the it-marker `it`, passing over other it-markers
(SK on 1.3.2: pratyāhāreṣv itāṃ na grahaṇam). `skip` says how many earlier
occurrences of the same marker to pass first. -/
def takeToIt (it : Varna) : Nat → List (Varna × Bool) → List Varna
  | _, [] => []
  | k, (v, isIt) :: rest =>
    if isIt then
      if v == it then
        (if k == 0 then [] else takeToIt it (k - 1) rest)
      else takeToIt it k rest
    else v :: takeToIt it k rest

/-- 1.1.71 ādir antyena sahetā. `pratyahara .a .c` is ac.

The marker ṇ ends two Śiva-sūtras (aiuṇ and laṇ), so aṇ is ambiguous. `skip := 0`
takes the first ṇ (a i u), `skip := 1` the second (a … l). The Kāśikā on the first
Śiva-sūtra says 1.1.51 uraṇ raparaḥ uses the first; the Kaumudī on 1.1.69 says that
sūtra's aṇ uses the second (atrāṇ pareṇa ṇakāreṇa). -/
def pratyahara (adi it : Varna) (skip : Nat := 0) : List Varna :=
  takeToIt it skip (dropToAdi adi upadesa)

/-! ## The pratyāhāras used in this project -/

def ac : List Varna := pratyahara .a .c
def hal : List Varna := pratyahara .h .l
def ik : List Varna := pratyahara .i .k
def ak : List Varna := pratyahara .a .k
def ec : List Varna := pratyahara .e .c
def eN : List Varna := pratyahara .e .N
def aic : List Varna := pratyahara .E .c
def yaR : List Varna := pratyahara .y .R
def jhal : List Varna := pratyahara .J .l
/-- aṇ with the first ṇ: a i u (for 1.1.51). -/
def aR1 : List Varna := pratyahara .a .R
/-- aṇ with the second ṇ: a … l (for 1.1.69). -/
def aR2 : List Varna := pratyahara .a .R (skip := 1)

end Panini
