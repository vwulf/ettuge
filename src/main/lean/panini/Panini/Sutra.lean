/-
Sūtra identifiers and the record we keep for each sūtra we encode.
The records themselves are generated into `Panini/Sutrapatha.lean` from
ashtadhyayi.com's own data.
-/

namespace Panini

/-- A sūtra number: adhyāya.pāda.sūtra, as numbered on ashtadhyayi.com. -/
structure SutraId where
  adhyaya : Nat
  pada : Nat
  sutra : Nat
  deriving DecidableEq, Repr

namespace SutraId

/-- Position in the text, used for "para" (later) in 1.4.2 vipratiṣedhe paraṃ kāryam. -/
def key (s : SutraId) : Nat := s.adhyaya * 10000 + s.pada * 1000 + s.sutra

instance : ToString SutraId := ⟨fun s => s!"{s.adhyaya}.{s.pada}.{s.sutra}"⟩

end SutraId

/-- One sūtra as ashtadhyayi.com gives it. -/
structure Sutra where
  id : SutraId
  /-- The sūtra text (Devanagari). -/
  text : String
  /-- The site's word split (padaccheda). -/
  padaccheda : String
  /-- Words carried over from earlier sūtras (anuvṛtti), per the site. -/
  anuvrtti : String
  /-- The site's type code: S saṃjñā, P paribhāṣā, V vidhi, AD adhikāra, AT atideśa. -/
  kind : String
  /-- First sentence of the Siddhānta-kaumudī gloss, as the site gives it. -/
  kaumudi : String
  deriving Repr

end Panini
