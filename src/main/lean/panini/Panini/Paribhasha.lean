/-
Meta-rules (paribhāṣā) that pick the substitute and say where it goes.

  1.1.50 sthāne 'ntaratamaḥ   — the substitute is the one closest to the original
  1.1.51 uraṇ raparaḥ         — an aṇ substitute for ṛ/ḷ is followed by r/l
  1.3.10 yathāsaṅkhyam anudeśaḥ samānām — equal lists pair off in order
-/
import Panini.Samjna

-- The sounds are named by SLP1 letter (.v, .x, .c, ...), so ordinary local names like
-- v, x, c look like constructors to this linter. Every such use here means a variable.
set_option linter.constructorNameAsVariable false

namespace Panini

/-- How close candidate `c` is to the places of the originals (`target`): places it shares,
minus places it adds. -/
def closeness (target : List Sthana) (c : Varna) : Int :=
  let s := sthana c
  Int.ofNat (s.filter (fun p => target.contains p)).length
    - Int.ofNat (s.filter (fun p => !target.contains p)).length

/-- 1.1.50 sthāne 'ntaratamaḥ, by place only. SK adds the paribhāṣā
"yatrānekavidham āntaryaṃ tatra sthānata āntaryaṃ balīyaḥ" (where closeness is of
several kinds, closeness of place is strongest), and every case here is decided by place.
Returns `none` when no single candidate is closest, so a tie shows up as a failure
rather than an arbitrary pick. -/
def antaratama (cands sthanins : List Varna) : Option Varna :=
  let target := dedup (concatAll (sthanins.map sthana))
  let best := cands.foldl (fun m c => max m (closeness target c)) (-100)
  match cands.filter (fun c => closeness target c == best) with
  | [c] => some c
  | _ => none

/-- 1.1.51 uraṇ raparaḥ: when an original is ṛ-varṇa (30 sounds, ḷ included) and the
substitute is in aṇ (first ṇ: a i u), it comes with r after it, or l by 1.1.50
(SK: kṛṣṇarddhiḥ with ar, tavalkāraḥ with al). -/
def rapara (sthanins : List Varna) (sub : Varna) : List Varna :=
  match sthanins.find? (fun s => rvarna.contains s) with
  | some s => if aR1.contains sub then sub :: (antaratama [.r, .l] [s]).toList else [sub]
  | none => [sub]

/-- 1.3.10 yathāsaṅkhyam anudeśaḥ samānām: the k-th original takes the k-th substitute. -/
def yathasankhya {β : Type} (sthanins : List Varna) (adesas : List β) (v : Varna) : Option β :=
  assoc v (sthanins.zip adesas)

end Panini
