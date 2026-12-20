# Read the Verse: Indian Mathematics

Indian mathematics read from the source: each entry puts the verse on the page, says what each word does, notes what the commentators added, turns it into an algorithm, and proves the algorithm correct in Lean. The aim is to discuss the mathematics itself, and to settle questions of credit by reading the text rather than by repeating claims about it.

## Read in this order

1. [Piṅgala's Algorithms, from Sūtra to Lean Proof](../FP/pingala-read-the-verse) *(Lean code checked in CI)*: the six procedures of *Chandaḥśāstra* 8 (prastāra, naṣṭa, uddiṣṭa, meru, saṅkhyā, adhvayoga) as binary counting, exponentiation by squaring with a stack, and the binomial triangle; Piṅgala's recursive versions proved equal to Kedārabhaṭṭa's iterative ones. Companion: [Piṅgala, compiled](https://vwulf.github.io/ettuge/FP/pingala-literate/), sūtra by sūtra as literate Lean (it covers Virahāṅka too).
2. [Virahāṅka's Mātrā-meru, the So-called Fibonacci Numbers](../FP/virahanka-matra-meru) *(Lean code checked in CI)*: how many l/g patterns last `n` mātrās; Virahāṅka's "mix the two earlier" rule as an algorithm, proved to list every pattern exactly once and to give `F(n + 1)` of them; what each text actually contains, and whose numbers they are.
3. [Mādhava's Series for π, by Mādhava's Route, in Lean](../FP/madhava-read-the-verse) *(Lean code checked in CI, on Mathlib)*: starting from Stillwell's *The Story of Proof*, the *Yuktibhāṣā*'s proof of π/4 = 1 − 1/3 + 1/5 − ⋯ (arc divided into bits, geometric series, power sums by repeated summation) proved in Lean with the error bound 1/(2N+1), Mādhava's verses read from Sarma's *Kriyākramakarī* (the series, the end corrections, and the 11-digit value decoded from its word-numerals in Lean), the three end corrections proved with error bounds `1/(16n²)`, `1/(16n⁴)`, `1/(16n⁶)`, Powell's π paradox explained and proved (the million-term sum is π minus four Euler-number terms, to within `2·10⁻⁴⁸`), the sine and cosine series proved twice (by Stillwell's argument with Tannery's theorem, and by the *Yuktibhāṣā*'s second differences and repeated sums), the series for any arc with its remainder, the √12 series (23 terms confirm the 11-decimal value from the series alone), the arc from its sine, and second-order interpolation between sine-table entries. Companion: [Mādhava, compiled](https://vwulf.github.io/ettuge/FP/madhava-literate/), verse by verse as literate Lean.
4. [Read the Verse, Almost: A Surreal Take on Bhāskara's 0/0](../FP/bhaskara-read-the-verse) *(work in progress; Lean code checked in CI, on Mathlib)*: a different kind of entry, a modern reading tested against the text rather than the text proved. Bhāskara's zero "kept in mind" (*khaguṇa*, *khahara*, and `(a·0)/0 = a`) read as a positive infinitesimal, `1/ω` in the surreals: every rule holds in any ordered field with an infinitesimal once "the khahara is unchanged" is read to leading order, and the *Līlāvatī*'s example comes out to his fourteen; but the two *Bījagaṇita* examples do not, because there he squares a kept zero and gets the same zero back, and no associative arithmetic can have that and the cancellation unless zero is one. Companion: [Bhāskara's zero, compiled](https://vwulf.github.io/ettuge/FP/bhaskara-literate/), as literate Lean.

## Podcast

Audio discussions of the entries, on *Shannon speaks* (Spotify):

- [Combinatorics of Pingala's tradition](https://open.spotify.com/episode/1g2oMHZEQtY8bsD5ld5zMN) (20 min): entries 1 and 2.
- [Madhava's Pi](https://open.spotify.com/episode/02xBt1OTnM7ECAEF1BWlf5) (30 min): entry 3, a panel in which a historian presents the case and two critics push back, from [madhava.txt](https://github.com/vwulf/ettuge/blob/master/src/main/podcasts/madhava/madhava.txt).
- [A surreal take on Bhaskara's 0/0](https://open.spotify.com/episode/7a9NGdFSGnKwvaV68JnzlJ) (20 min): entry 4, a panel in which the author of the Lean proofs presents the surreal reading and three critics push back, from [bhaskara.txt](https://github.com/vwulf/ettuge/blob/master/src/main/podcasts/bhaskara/bhaskara.txt).
- [ಪಿಂಗಳನ ಸೇರಿಕೆಯರಿಮೆ](https://open.spotify.com/episode/7zE1xyLcmw5Tn44vJ6Cpwx) (25 min): entries 1 and 2 in Ellara Kannada, from [pingala.kn.txt](https://github.com/vwulf/ettuge/blob/master/src/main/podcasts/pingala/pingala.kn.txt). Its words for metre, recursion and proof are in [Podcast Scripts](../kannaDa/wordcoining/podcasts).
- [ಮಾಧವನ ಸುತ್ತುಪಾಲು (π)](https://open.spotify.com/episode/0834vgK7cRtuU4gA5rY6uY) (25 min): entry 3 in Ellara Kannada, from [madhava.kn.txt](https://github.com/vwulf/ettuge/blob/master/src/main/podcasts/madhava/madhava.kn.txt).
- [ಭಾಸ್ಕರನ 0/0: ನೆನಪಿಟ್ಟ ಸೊನ್ನೆ](https://open.spotify.com/episode/1a9PZ0zREPHHCqbsuZhDBO) (26 min): entry 4 in Ellara Kannada, from [bhaskara.kn.txt](https://github.com/vwulf/ettuge/blob/master/src/main/podcasts/bhaskara/bhaskara.kn.txt).

All scripts, with English and Ellara Kannada descriptions: [`src/main/podcasts`](https://github.com/vwulf/ettuge/tree/master/src/main/podcasts).

## Papers

- [Read the Verse: Piṅgala's Algorithms on Syllable Patterns and Virahāṅka's *mātrā-meru*](../FP/pingala-paper.pdf) *(paper, PDF, draft)*: entries 1 and 2 as one paper, every theorem and proof as mathematics, each linked to its Lean declaration.
- [Read the Verse: Mādhava's Series for π, by Mādhava's Route](../FP/madhava-paper.pdf) *(paper, PDF, draft)*: entry 3 as a paper, from the power sums to the end corrections, the *Kriyākramakarī* series, the 11-digit value and the sine series.
- [Read the Verse, Almost: A Surreal Take on Bhāskara's 0/0](../FP/bhaskara-paper.pdf) *(paper, PDF, draft)*: entry 4 as a paper, the rules, the three worked examples in both readings, the idempotent-and-cancellation theorem, and the surreal and hyperreal models.

## Notes and work in progress

- [Kaṭapayādi Phrases: Do the Number-Words Also Mean Something?](../FP/katapayadi-phrases) *(research note)*: 114 attested phrases decoded and rated for whether their sense fits what they encode. Dates mostly fit (15 of 25 Kali-day chronograms); table values almost never do (2 of 75), so the second reading comes from the composer, not the code. Also the Siribhūvalaya, which runs the code the other way round.
- [Semantics in Pāṇini and in Indian Number Encodings: What's Been Studied](../FP/panini-semantics-survey) *(literature note)*: meaning drives Pāṇini's derivations but word meaning is left to usage (1.2.56); what is settled and what is open about kārakas and about double meanings in number encodings.
- **Pāṇini in Lean** *(code only, no article yet)*: [`src/main/lean/panini`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/panini) models the Śiva-sūtras, pratyāhāras, savarṇa, 1.1.50/51 and ac-sandhi (6.1.77–109), with three policies for settling rival rules; about 30 sandhi examples from the Kāśikā and Siddhānta-kaumudī are checked in CI.

## Where this thread meets the others

- **Reading the verse** needs the script and the numerals: see [Scripts and Numerals](scripts-and-numerals) for how the letters and the place-value zero came to be written.
- **Proving the algorithm** uses the same Lean that [No Magic](no-magic) takes apart down to the kernel; if a Lean step looks like magic, that thread explains it.
- **Background reading**: [The Story of Proof](../Deep-Dives/textbooks/stillwell-story-of-proof) (Stillwell) and the [Mathematics deep dives](../Deep-Dives/math).
