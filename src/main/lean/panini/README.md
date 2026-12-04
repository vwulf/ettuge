# panini-lean

A Lean 4 model of the core machinery of Pāṇini's Aṣṭādhyāyī, following the readings
ashtadhyayi.com gives. Plain Lean 4, no Mathlib.

## Layout

| File | What it encodes |
|---|---|
| `Panini/Sutra.lean` | `SutraId` (a.p.n) and the `Sutra` record |
| `Panini/Sutrapatha.lean` | 26 sūtra records generated from ashtadhyayi.com's data: text, padaccheda, anuvṛtti, type, Kaumudī gloss |
| `Panini/Varna.lean` | the sounds (SLP1), IAST, mātrā (1.2.27), sthāna and prayatna as SK gives them under 1.1.9 |
| `Panini/Sivasutra.lean` | the 14 Śiva-sūtras, 1.3.3 halantyam, 1.3.9, 1.1.71 pratyāhāra |
| `Panini/Samjna.lean` | 1.1.9 savarṇa, 1.1.10 nājjhalau, 1.1.69 grahaṇa, 1.1.70 tapara, 1.1.1 vṛddhi, 1.1.2 guṇa |
| `Panini/Paribhasha.lean` | 1.1.50 sthāne 'ntaratamaḥ, 1.1.51 uraṇ raparaḥ, 1.3.10 yathāsaṅkhyam |
| `Panini/AcSandhi.lean` | 6.1.77, 78, 87, 88, 97, 101, 109; specificity; 1.4.2; three policies for settling rivals |
| `Panini/Examples.lean` | checks: pratyāhāras, savarṇa edge cases, ~30 sandhi examples from the Kāśikā and SK |
| `scripts/gen_sutrapatha.py` | regenerates `Sutrapatha.lean` from the site's `sutraani/data.txt` and `sutraani/kaumudi.txt` |
| `data/shivasutra.json` | the site's Śiva-sūtra file, with Kāśikā and its own vyākhyā |

Build: `lake build` (toolchain in `lean-toolchain`). Every check is a `#guard` or a
`theorem … := by decide`, so a clean build means every example passes.

## Sources

ashtadhyayi.com reads all its data from github.com/ashtadhyayi-com/data. This project
uses `sutraani/data.txt` (sūtra, padaccheda, anuvṛtti, type), `sutraani/kaumudi.txt`
and `sutraani/kashika.txt` (the glosses quoted in comments), and `shivasutra/data.txt`.
Where the Kāśikā and the Kaumudī differ, the comment says which one the code follows.

## Design choices worth a second look

1. **Derived, not tabulated.** vidyut-prakriya hardcodes savarṇa as a table
   (`savarna_str`) and picks substitutes by a heuristic phonetic distance. Here savarṇa
   is computed from sthāna and prayatna (1.1.9) and then limited by 1.1.10, so the
   checks can show *why*: i and ś are savarṇa by 1.1.9 alone and 1.1.10 removes it.
2. **1.1.10's ac is the bare Śiva-sūtra list plus ā.** Following SK, nājjhalau uses ac
   before 1.1.69 widens it. A consequence SK states under 6.1.101: ī and ś *are*
   savarṇa (`savarna .I .S` holds). The Kāśikā says ūṣmans have no savarṇa. The code
   follows SK; this is the one place the two commentaries pull apart in this slice.
3. **The 1.3.3 circle.** halantyam needs hal, and hal needs 1.3.3. The code decides
   "consonant" phonetically and a check confirms the result agrees with hal.
4. **aṇ is two pratyāhāras.** `aR1` (a i u) for 1.1.51 and `aR2` (a … l) for 1.1.69,
   as the Kāśikā and SK say. vidyut does the same with `R` and `R2`.
5. **1.1.50 by place only, ties fail.** `antaratama` returns `none` on a tie rather
   than guess. SK's paribhāṣā "sthānata āntaryaṃ balīyaḥ" justifies place first;
   meaning, guṇa and quantity closeness are not modelled.
6. **Settling rivals (the Kiparsky question).** Specificity is *computed*: rule E is an
   apavāda of G if E's domain lies strictly inside G's over all vowel meetings. That
   finds 6.1.88 > 6.1.87, 6.1.97 > 6.1.87 and 6.1.109 > 6.1.78 without being told.
   Three policies are checked side by side:
   - `para` (1.4.2 alone) and `specific` (specificity, then 1.4.2) both give the wrong
     *pacānti* for pac + a + anti, because 6.1.97's domain (a + a/e/o, not word-final)
     is not inside 6.1.101's (ak + savarṇa vowel).
   - `kasika` adds the apavāda statements the Kāśikā makes, and gets *pacanti*. SK
     justifies this one with the paribhāṣā *purastād apavādā anantarān vidhīn bādhante
     nottarān*. Kiparsky's "specificity against a set of rules" is the principled
     replacement to try next.
7. **One application at a seam.** `join` applies one rule once at a word or morpheme
   boundary. Penn & Kiparsky (COLING 2012) show that unrestricted reapplication of
   contextual replacement can generate non-regular counting languages, so a full
   prakriyā engine here would need the precedence machinery (and the tripādī's strict
   order from 8.2.1, the as-if-simultaneous section under 6.4.22) to guarantee
   termination. Proving that is a natural next theorem.

## Not yet modelled

Visarga, anusvāra, pluta, anunāsika vowels, accent (1.2.29–32), 8.4.68 a a (short a is
vivṛta throughout, as in prakriyā), sthānivadbhāva (1.1.56), the asiddha sections, and
everything morphological (dhātu, pratyaya, aṅga).

## Prior art

- vidyut-prakriya (github.com/ambuda-org/vidyut): a working Rust derivation engine. It
  applies rules in a fixed procedural order (an if/else chain encodes which rule wins),
  records each step in a `Prakriya`, and explores optional rules with a stack. This
  project borrows its SLP1 encoding and its two-ṇ handling; it differs by deriving
  savarṇa and specificity, and by making the conflict policy an explicit parameter.
- learnsanskrit.org/vyakarana: builds ac-sandhi rule by rule, each fixing the previous
  one's wrong output (6.1.77 → 6.1.78 → 6.1.87/88 → 1.1.50 → 1.1.51 → 6.1.101). The
  checks here cover the same sequence.
