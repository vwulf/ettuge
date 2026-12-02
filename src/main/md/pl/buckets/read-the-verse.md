# Read the Verse: Indian Mathematics

Indian mathematics read from the source: each entry puts the verse on the page, says what each word does, notes what the commentators added, turns it into an algorithm, and proves the algorithm correct in Lean. The aim is to discuss the mathematics itself, and to settle questions of credit by reading the text rather than by repeating claims about it.

## Articles

- [Read the Verse: Piṅgala's Algorithms, from Sūtra to Lean Proof](pingala-read-the-verse.md) *(work in progress; Lean code checked in CI)*: the six procedures of *Chandaḥśāstra* 8 (prastāra, naṣṭa, uddiṣṭa, meru, saṅkhyā, adhvayoga) as binary counting, exponentiation by squaring with a stack, and the binomial triangle; Piṅgala's recursive versions proved equal to Kedārabhaṭṭa's iterative ones.

- [Read the Verse: Virahāṅka's Mātrā-meru, the So-called Fibonacci Numbers](virahanka-matra-meru.md) *(work in progress; Lean code checked in CI)*: how many l/g patterns last `n` mātrās; Virahāṅka's "mix the two earlier" rule as an algorithm, proved to list every pattern exactly once and to give `F(n + 1)` of them; what each text actually contains, and whose numbers they are.
- [Read the Verse: Mādhava's Series for π, by Mādhava's Route, in Lean](madhava-read-the-verse.md) *(work in progress; Lean code checked in CI, on Mathlib)*: starting from Stillwell's *The Story of Proof*, the *Yuktibhāṣā*'s proof of π/4 = 1 − 1/3 + 1/5 − ⋯ (arc divided into bits, geometric series, power sums by repeated summation) proved in Lean with the error bound 1/(2N+1), and Mādhava's 11-decimal value of π checked.

## Planned

- **Mādhava, continued**: the Sanskrit of the verses, the sine series (after Stillwell §6.2), and the correction terms.
