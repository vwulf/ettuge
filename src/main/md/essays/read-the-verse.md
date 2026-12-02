# Read the Verse: Indian Mathematics

Indian mathematics read from the source: each entry puts the verse on the page, says what each word does, notes what the commentators added, turns it into an algorithm, and proves the algorithm correct in Lean. The aim is to discuss the mathematics itself, and to settle questions of credit by reading the text rather than by repeating claims about it.

## Read in this order

1. [Piṅgala's Algorithms, from Sūtra to Lean Proof](../FP/pingala-read-the-verse) *(work in progress; Lean code checked in CI)*: the six procedures of *Chandaḥśāstra* 8 (prastāra, naṣṭa, uddiṣṭa, meru, saṅkhyā, adhvayoga) as binary counting, exponentiation by squaring with a stack, and the binomial triangle; Piṅgala's recursive versions proved equal to Kedārabhaṭṭa's iterative ones.
2. [Virahāṅka's Mātrā-meru, the So-called Fibonacci Numbers](../FP/virahanka-matra-meru) *(work in progress; Lean code checked in CI)*: how many l/g patterns last `n` mātrās; Virahāṅka's "mix the two earlier" rule as an algorithm, proved to list every pattern exactly once and to give `F(n + 1)` of them; what each text actually contains, and whose numbers they are.
3. [Mādhava's Series for π, by Mādhava's Route, in Lean](../FP/madhava-read-the-verse) *(work in progress; Lean code checked in CI, on Mathlib)*: starting from Stillwell's *The Story of Proof*, the *Yuktibhāṣā*'s proof of π/4 = 1 − 1/3 + 1/5 − ⋯ (arc divided into bits, geometric series, power sums by repeated summation) proved in Lean with the error bound 1/(2N+1), Mādhava's three end corrections proved with error bounds `1/(16n²)`, `1/(16n⁴)`, `1/(16n⁶)`, and his 11-decimal value of π checked.

## Planned

- **Mādhava, continued**: the Sanskrit of the verses and the sine series (after Stillwell §6.2).
- **Powell's π paradox** (after Mathologer's video *Powell's Pi Paradox: the genius 14th century Indian solution*): why 4·(1 − 1/3 + 1/5 − ⋯) stopped after a million terms is wrong in the 6th decimal and then agrees with π again in long runs of digits. Mādhava's end corrections explain it; the plan is to prove the explanation in Lean on top of the corrections already proved.

## Where this thread meets the others

- **Reading the verse** needs the script and the numerals: see [Scripts and Numerals](scripts-and-numerals) for how the letters and the place-value zero came to be written.
- **Proving the algorithm** uses the same Lean that [No Magic](no-magic) takes apart down to the kernel; if a Lean step looks like magic, that thread explains it.
- **Background reading**: [The Story of Proof](../Deep-Dives/textbooks/stillwell-story-of-proof) (Stillwell) and the [Mathematics deep dives](../Deep-Dives/math).
