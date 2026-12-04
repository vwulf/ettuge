/-
Technical terms (saṃjñā) the sandhi rules need.

  1.1.9  tulyāsyaprayatnaṃ savarṇam       — same mouth-place and inner effort: savarṇa
  1.1.10 nājjhalau                         — but a vowel and a consonant never are
  1.1.69 aṇudit savarṇasya cāpratyayaḥ     — aṇ (and u-marked) sounds stand for their savarṇas
  1.1.70 taparas tatkālasya                — a sound followed by t stands for same-length savarṇas
  1.2.27 ūkālo 'j ghrasvadīrghaplutaḥ      — hrasva / dīrgha by length
  1.1.1  vṛddhir ādaic                     — ā ai au are vṛddhi
  1.1.2  adeṅ guṇaḥ                        — a e o are guṇa
-/
import Panini.Sivasutra

-- The sounds are named by SLP1 letter (.v, .x, .c, ...), so ordinary local names like
-- v, x, c look like constructors to this linter. Every such use here means a variable.
set_option linter.constructorNameAsVariable false

namespace Panini

/-- The mouth-places only. Kāśikā on 1.1.9: āsye bhavam āsyam, so the nose does not count;
that is why ṅ is savarṇa with k ("vargyo vargyeṇa savarṇaḥ"). -/
def asya (v : Varna) : List Sthana := (sthana v).filter (fun s => s != .nasika)

/-- 1.1.9 alone: same mouth-places and same inner effort. -/
def tulyasyaPrayatna (x y : Varna) : Bool :=
  sameSet (asya x) (asya y) && prayatna x == prayatna y

/-- The ac of 1.1.10 is the bare list from the Śiva-sūtras, read with ā joined to it
(SK: ākārasahito 'c āc). It is not yet widened by 1.1.69, which comes later and
itself depends on savarṇa. -/
def acWithA : List Varna := ac ++ [.A]

/-- 1.1.10 nājjhalau: a member of āc and a consonant are never savarṇa. -/
def najjhalau (x y : Varna) : Bool :=
  (acWithA.contains x && hal.contains y) || (hal.contains x && acWithA.contains y)

/-- SK on 1.1.69: e/ai and o/au are not savarṇa with each other, or the separate
Śiva-sūtra ai au c would be pointless (aiauj iti sūtrārambhasāmarthyāt). -/
def aicException (x y : Varna) : Bool :=
  (x == .e && y == .E) || (x == .E && y == .e) || (x == .o && y == .O) || (x == .O && y == .o)

/-- Vārttika on 1.1.9 quoted in the Kāśikā: ṛ and ḷ are to be called savarṇa
(ṛkāraḷkārayoḥ savarṇasaṃjñā vaktavyā). -/
def rlVarttika (x y : Varna) : Bool :=
  let rx := [Varna.f, .F, .x]
  rx.contains x && rx.contains y

/-- savarṇa, by 1.1.9 as limited by 1.1.10, SK's ai/au point and the ṛ/ḷ vārttika. -/
def savarna (x y : Varna) : Bool :=
  (tulyasyaPrayatna x y && !najjhalau x y && !aicException x y) || rlVarttika x y

/-- 1.1.69: a sound in aṇ (second ṇ) stands for all its savarṇas; any other stands for itself. -/
def grahana (v : Varna) : List Varna :=
  if aR2.contains v then Varna.all.filter (savarna v) else [v]

/-- A pratyāhāra as a rule uses it: each member widened by 1.1.69. -/
def expand (l : List Varna) : List Varna := dedup (concatAll (l.map grahana))

/-- 1.1.70 taparas tatkālasya: v followed by t stands for savarṇas of the same length. -/
def tapara (v : Varna) : List Varna :=
  Varna.all.filter (fun w => savarna v w && w.matra == v.matra)

def acS : List Varna := expand ac
def ikS : List Varna := expand ik
def akS : List Varna := expand ak

/-- 1.2.27 with 1.2.28 acaś ca: the long vowels. -/
def dirgha : List Varna := acS.filter (fun v => v.matra == 2)

/-- 1.1.1 vṛddhir ādaic: āt (tapara ā) and aic. -/
def vrddhi : List Varna := tapara .A ++ aic

/-- 1.1.2 adeṅ guṇaḥ: at (tapara a) and eṅ. -/
def guna : List Varna := tapara .a ++ eN

/-- The a-sounds (avarṇa): a widened by 1.1.69, as in 6.1.87's āt (ablative of a). -/
def avarna : List Varna := grahana .a

/-- "uḥ" of 1.1.51: ṛ widened by 1.1.69; with the vārttika it covers ḷ too
(SK: ṛ iti triṃśataḥ saṃjñā). -/
def rvarna : List Varna := grahana .f

end Panini
