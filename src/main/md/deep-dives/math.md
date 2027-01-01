---
title: Math Deep Dives
created: 2026-11-13
updated: 2026-12-14
source: deep-dive reading sessions on papers and books (Oct–Nov 2026)
---

<a id="ch1"></a>
# Math Deep Dives

> Created: 2026-11-13 · Covers Oct–Nov 2026

These notes come from close readings of papers, preprints and books, mostly the AI-generated mathematics that appeared in autumn 2026. Each entry gives the claim, how the argument works, and what is still open. Most of these results were days or weeks old when they were read and had **not** been refereed, so read every "proof" below as a claim unless the entry says otherwise. Where a repository or PDF was read directly rather than through press coverage, the entry says so.

**Related pages on this site**
- [Essays](https://vwulf.github.io/ettuge/Essays/): original series that build on these readings. [No Magic](https://vwulf.github.io/ettuge/Essays/no-magic) takes one theorem down to Lean's kernel; [Read the Verse](https://vwulf.github.io/ettuge/Essays/read-the-verse) reads Piṅgala, Virahāṅka and Mādhava from the verse and proves their algorithms in Lean; [Scripts and Numerals](https://vwulf.github.io/ettuge/Essays/scripts-and-numerals) covers Brāhmī and the Dravidian case for zero.
- [Lean and AI Formalization](https://vwulf.github.io/ettuge/FP/lean-ai-formalization): Lean's foundations, how much mathematics is formalized, kernel trust, and the case studies (graph isomorphism, Aaronson–Ambainis, Mordell, the Yang–Mills Lean release).
- [Two Routes to Ramanujan for Maass Forms](https://vwulf.github.io/ettuge/FP/maass-ramanujan-two-routes): the geometric and functorial proofs in the anonymous GLₙ library of late December 2026 (unconfirmed), and whether they are independent.
- [Shtukas: What We Know So Far](https://vwulf.github.io/ettuge/FP/shtukas-what-we-know): the settled definitions, Scholze's program for the integers, and the several structures called shtukas in the anonymous GLₙ library (unconfirmed).
- [Proof and Formalization](https://vwulf.github.io/ettuge/FP/bucket-proof-formalization): short gists on the same theme.
- [Papers](https://vwulf.github.io/ettuge/Books/Papers): the catalogue entries (marked 🔍) for each paper discussed here, under [Analysis and Linear Algebra](https://vwulf.github.io/ettuge/Books/Papers#analysis-and-linear-algebra), [Discrete Mathematics and Combinatorics](https://vwulf.github.io/ettuge/Books/Papers#discrete-mathematics-and-combinatorics), [Category Theory](https://vwulf.github.io/ettuge/Books/Papers#category-theory), [Foundations and Logic](https://vwulf.github.io/ettuge/Books/Papers#foundations-and-logic), [History of Mathematics](https://vwulf.github.io/ettuge/Books/Papers#history-of-mathematics) and [Theory of Computation](https://vwulf.github.io/ettuge/Books/Papers#theory-of-computation).
- [Deep Dives](https://vwulf.github.io/ettuge/Deep-Dives/): the cross-topic index of deep dives.
- [Ellara Kannada Deep Dives › ಎ-ಎಣಿಕೆ](https://vwulf.github.io/ettuge/Deep-Dives/ellara-kannada/ch6): the one-operator (eml) result and its Kannada notation.

**[How these pages grew](https://vwulf.github.io/ettuge/Deep-Dives/math/ch1#how-it-grew)**: a map of the questions behind them, after the index.

**Index** (every entry has a ¶ link for sharing)

1. [The OpenAI math release](https://vwulf.github.io/ettuge/Deep-Dives/math/ch1)
    - [OpenAI published 722 manuscripts; about one in five machine-checked](https://vwulf.github.io/ettuge/Deep-Dives/math/ch1#openai-release)
    - [Twenty-five Fields medalists warn about headline-chasing](https://vwulf.github.io/ettuge/Deep-Dives/math/ch1#fields-medalists)
    - [The six results that got real attention](https://vwulf.github.io/ettuge/Deep-Dives/math/ch1#six-results)
    - [The plane needs seven colours](https://vwulf.github.io/ettuge/Deep-Dives/math/ch1#plane-seven)
2. [Complexity theory](https://vwulf.github.io/ettuge/Deep-Dives/math/ch2)
    - [The Unique Games proof and its nonlinear gadget](https://vwulf.github.io/ettuge/Deep-Dives/math/ch2#unique-games)
    - [How to read the UGC proof's status](https://vwulf.github.io/ettuge/Deep-Dives/math/ch2#ugc-status)
    - [If UGC holds: UGC-hard becomes NP-hard](https://vwulf.github.io/ettuge/Deep-Dives/math/ch2#ugc-consequences)
    - [A unified theory of approximability](https://vwulf.github.io/ettuge/Deep-Dives/math/ch2#unified-approximability)
    - [No complexity class changes](https://vwulf.github.io/ettuge/Deep-Dives/math/ch2#what-changes)
    - [Khot's open problems: two settled](https://vwulf.github.io/ettuge/Deep-Dives/math/ch2#khot-open-problems)
    - [The perfect-completeness cousins](https://vwulf.github.io/ettuge/Deep-Dives/math/ch2#perfect-completeness)
    - [Semidefinite programming in theory and practice](https://vwulf.github.io/ettuge/Deep-Dives/math/ch2#sdp)
    - [The ETH refutation](https://vwulf.github.io/ettuge/Deep-Dives/math/ch2#eth-refutation)
    - [Chowla's cosine problem](https://vwulf.github.io/ettuge/Deep-Dives/math/ch2#chowla-cosine)
    - [ω = 9/4: the upper bound held, the lower bound is the shock](https://vwulf.github.io/ettuge/Deep-Dives/math/ch2#matmul-nine-fourths)
    - [The Fourier transform needs N√log N linear gates](https://vwulf.github.io/ettuge/Deep-Dives/math/ch2#fft-sqrt-log)
    - [VP ≠ VNP, twice in one day](https://vwulf.github.io/ettuge/Deep-Dives/math/ch2#vp-vnp)
3. [Number theory](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3)
    - [The quasi-Riemann hypothesis: 7/8 in Lean, 11/12 for humans](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#quasi-rh)
    - [Why a 7/8 wall suffices for most "assume RH" proofs](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#quasi-rh-applications)
    - [How Siegel zeros fell](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#siegel-zeros)
    - [Start here: how the proof of RH was found](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#rh-start)
    - [“Möbius is automorphic”](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#rh-start-mobius)
    - [Weil's proof as the template, and the breakthrough](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#rh-start-breakthrough)
    - [How quasi-RH led to RH](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#rh-start-two-proofs)
    - [A reading path](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#rh-start-reading)
    - [Alpöge's proof of RH and GRH, found with Claude in Lean](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#rh-claim)
    - [Status on the first day](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#rh-status-day-one)
    - [Status on Nov 21: the community mirror and five statements](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#rh-status-nov-21)
    - [Verified by the Lean and Mathlib communities](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#rh-verified)
    - [The 300,000-line rewrite (Nov 25)](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#rh-rewrite)
    - [Holtz's conditional reduction on arXiv (Dec 2)](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#rh-holtz)
    - [What to check in the Lean](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#rh-lean-checklist)
    - [The deduction chain](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#rh-deduction-chain)
    - [How the inputs might combine](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#rh-how-it-combines)
    - [How it descends from quasi-RH](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#rh-from-quasi-rh)
    - [What follows](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#rh-consequences)
    - [Masullo's separate human GRH draft](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#masullo-grh)
    - [Context](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#rh-context)
    - [Alpöge's second batch: abc, Vojta, Zilber–Pink, ERH (stated Dec 7, checked Dec 14)](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#alpoge-dec)
    - [What is established](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#alpoge-dec-facts)
    - [His two posts, verbatim](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#alpoge-dec-tweets)
    - [Speculation: how the posts might be read](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#alpoge-dec-speculation)
    - [OpenAI's Dec 12 release: ERH, abc, Schanuel from arithmetic tensor geometry](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#openai-dec12)
    - [Williams's dependency graph](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#openai-dec12-graph)
    - [What is checked in the Dec 12 release](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#openai-dec12-status)
    - [Prime gaps: level of distribution, not zeros](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#prime-gaps)
    - [Goldbach](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#goldbach)
    - [Factoring in proven L[1/3], and the rumor](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#factoring-l13)
4. [Millennium problems in mathematical physics](https://vwulf.github.io/ettuge/Deep-Dives/math/ch4)
    - [Navier–Stokes blowup and the credit dispute](https://vwulf.github.io/ettuge/Deep-Dives/math/ch4#navier-stokes)
    - [Navier–Stokes without a force: OpenAI's Dec 31 papers](https://vwulf.github.io/ettuge/Deep-Dives/math/ch4#navier-stokes-unforced)
    - [Cosmic censorship fails, both kinds at once](https://vwulf.github.io/ettuge/Deep-Dives/math/ch4#cosmic-censorship)
    - [Six bodies can explode, and it is not rare](https://vwulf.github.io/ettuge/Deep-Dives/math/ch4#newtonian-explosions)
    - [Yang–Mills: existence without the mass gap](https://vwulf.github.io/ettuge/Deep-Dives/math/ch4#yang-mills)
    - [The committee verdict and the November dispute](https://vwulf.github.io/ettuge/Deep-Dives/math/ch4#ym-verdict)
    - [The Sussman–Alpöge Bałaban completion](https://vwulf.github.io/ettuge/Deep-Dives/math/ch4#sussman-alpoge)
    - [Yang–Mills, AdS/CFT and celestial holography](https://vwulf.github.io/ettuge/Deep-Dives/math/ch4#ym-holography)
5. [Books and formalization](https://vwulf.github.io/ettuge/Deep-Dives/math/ch5)
    - [Riehl's two books in Lean](https://vwulf.github.io/ettuge/Deep-Dives/math/ch5#riehl)
    - [Meta's ATLAS: 26 textbooks at 71%](https://vwulf.github.io/ettuge/Deep-Dives/math/ch5#atlas)
    - [Other books in the same thread](https://vwulf.github.io/ettuge/Deep-Dives/math/ch5#other-books)
6. [Themes across the deep dives](https://vwulf.github.io/ettuge/Deep-Dives/math/ch6)
    - [Machine checking settles correctness, not meaning](https://vwulf.github.io/ettuge/Deep-Dives/math/ch6#themes-verification)
    - [Old tools, new combinations](https://vwulf.github.io/ettuge/Deep-Dives/math/ch6#themes-old-tools)
    - [Where the walls still are](https://vwulf.github.io/ettuge/Deep-Dives/math/ch6#themes-walls)
7. [Euclidean tensor geometry and what depends on it](https://vwulf.github.io/ettuge/Deep-Dives/math/ch7)
    - [Learning it: Arithmetic Tensor Geometry Done Right, chapter by chapter](https://vwulf.github.io/ettuge/Deep-Dives/math/ch7#tensor-geometry-textbook)
    - [Learning it with proofs: the two-volume Arithmetic Tensor Geometry](https://vwulf.github.io/ettuge/Deep-Dives/math/ch7#tensor-geometry-two-volumes)
    - [Everything that depends on it: 7 complexity papers, 12 number-theory papers](https://vwulf.github.io/ettuge/Deep-Dives/math/ch7#tensor-geometry-map)
    - [A Euclidean geometry on the tensor spectrum](https://vwulf.github.io/ettuge/Deep-Dives/math/ch7#tensor-spectrum)
    - [The hard step: Euclidean flats over every field](https://vwulf.github.io/ettuge/Deep-Dives/math/ch7#tensor-spectrum-proof)
    - [How ω, Fourier and VP ≠ VNP use it](https://vwulf.github.io/ettuge/Deep-Dives/math/ch7#tensor-spectrum-uses)
    - [What to check in the tensor spectrum](https://vwulf.github.io/ettuge/Deep-Dives/math/ch7#tensor-spectrum-checks)
    - [Arithmetic tensor geometry: the move into number theory](https://vwulf.github.io/ettuge/Deep-Dives/math/ch7#arithmetic-tensor-geometry)
    - [How abc and ERH use it, and the parallel with Alpöge](https://vwulf.github.io/ettuge/Deep-Dives/math/ch7#tensor-geometry-abc-erh)
    - [One foundation, correlated failure: what to check](https://vwulf.github.io/ettuge/Deep-Dives/math/ch7#tensor-geometry-trust)

<a id="how-it-grew"></a>**How it grew.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch1#how-it-grew) These pages were not planned. They came out of one project's questions, which sorted themselves into five streams and met in [tensor geometry](https://vwulf.github.io/ettuge/Deep-Dives/math/ch7). The map below plays that back day by day. Open a box to see what it says, how sure it is, and how it got there. It is the counterpart of [the Lean Stack's map](https://vwulf.github.io/ettuge/Essays/lean-stack#how-it-grew).

<iframe id="math-map" src="https://vwulf.github.io/ettuge/Deep-Dives/math-map.html" title="How the Math project grew, an interactive map" style="width: 100%; height: 1400px; border: 0"></iframe>

[Open the map on its own page](https://vwulf.github.io/ettuge/Deep-Dives/math-map.html)

---

## 1. The OpenAI math release

<a id="openai-release"></a>**On Oct 6, 2026 OpenAI published 722 manuscripts in 372 families, and only about one in five came with a machine-checked proof.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch1#openai-release)
<https://github.com/openai/math>

The `openai/math` repository appeared with 722 manuscripts grouped into 372 families. They were written by an internal model that OpenAI has not named, priced or put behind an API. The repo's own formalization manifest listed 162 entries, so roughly one manuscript in five had a Lean proof in the public tree. OpenAI itself says the results are at different stages of verification. Issues are disabled and pull requests are limited to collaborators, so outsiders can't report errors there.

Two distinctions run through every entry below:
- **"Published" is not "verified."** "OpenAI published 722 proofs" was true; "722 proofs were verified" was not.
- **A Lean proof certifies only the theorem as stated.** Someone still has to check that the formal statement is the claim people care about. That check is called *statement fidelity*.

A later count by Kevin Buzzard (Nov 12) found that about 45% of the papers (290) have *some* Lean code, but about 38 of those don't state or prove the paper's main theorem. Three papers without Lean were retracted over a sign error. Details are in [Lean and AI Formalization › Open-problem releases](https://vwulf.github.io/ettuge/FP/lean-ai-formalization). Quanta's count of 377 results, against the repository's 372 families, has never been reconciled. **[→ mathematics; cross-link → machine-learning-ai]**

---

<a id="fields-medalists"></a>**Twenty-five Fields medalists, Tao among them, warned that the race for headline results is harming mathematics.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch1#fields-medalists)
[Papers › History of Mathematics](https://vwulf.github.io/ettuge/Books/Papers#history-of-mathematics)

"A Severe Misalignment of AI in Mathematics" appeared on Terence Tao's blog on Sep 11, a month before the big release. Its signatories include Scholze, Viazovska, Hairer, Maynard and the 2026 medalist Yu Deng. The argument is that labs announcing solutions to famous problems swamp referees and reward headlines over understanding. The October release made the point concrete. Dana Moshkovitz said the Unique Games manuscript was unreadable without AI help. Radziwiłł said both quasi-RH papers would be rejected at any journal for their writing. **[→ mathematics]**

---

<a id="six-results"></a>**Only six results got real mathematical attention in the popular coverage; the rest were one-line claims.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch1#six-results)

A widely shared video walkthrough of the release was checked line by line against sources. It treated six results in some depth:

| Result | Claim | How the argument goes |
|---|---|---|
| Flint Hills series ∑ 1/(n³ sin² n) | Converges, to about 30.31 | Convergence depends on the irrationality exponent μ(π); the series spikes at n = 22 and 355 because 22/7 and 355/113 approximate π so well. The paper claims μ(π) = 2, well under the 2.5 needed. |
| Hadwiger–Nelson (colouring the plane) | 5 colours are not enough, so the answer is 6 or 7 | Smooth an arbitrary colouring, apply a 60° rule on unit circles, find flower-shaped regions limited to 3 colours, then fit a Moser spindle (which needs 4) inside one. De Grey's 2018 lower bound was 5. |
| Turán brick factory, Zarankiewicz, Hill | Exact crossing numbers for complete bipartite and complete graphs, with Lean | Two closed curves in the plane cross an even number of times; this parity fact is encoded as algebraic test polynomials. |
| Matrix multiplication | ω ≤ 9/4 | Roughly 30 times the progress of the previous 36 years. First an 83-page messy proof, then eight days later a clean 13-page version with Lean. The self-rewrite is the most interesting signal in the release. |
| Integer multiplication / FFT | Slightly below n log n | Follows Karatsuba, Schönhage–Strassen and Harvey–van der Hoeven, then shaves 1/2¹⁸² off the log exponent. A galactic algorithm: it only helps for numbers too large to store. |
| Navier–Stokes blowup (forced) | Finite-time singularity | Lots of narrative, little mathematics; see [§4](ch4). |

Two of these rows moved on Nov 24: OpenAI added a matching lower bound for ω and a tight √log N bound for the Fourier transform; see [§2](ch2#matmul-nine-fourths).

Everything else was named with a one-line claim, including UGC, quasi-RH, BSD and Hodge special cases, Erdős's arithmetic-progression conjecture, Hilbert's 10th over ℚ, Hilbert's 16th, Artin's conjecture and the π exponent. The plane-colouring proof and quasi-RH share no machinery. The first is geometric and topological (unit-distance graphs, the Moser spindle, boundary smoothing). The second is analytic number theory (zero detectors, families of L-functions). **[→ mathematics]**

---

<a id="plane-seven"></a>**The plane needs seven colours: OpenAI's Dec 31 release claims to finish the Hadwiger–Nelson problem.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch1#plane-seven)
<https://github.com/openai/math/blob/main/CONTENTS.md#family-158>

How many colours do you need so that no two points at distance exactly 1 share one? Seven were always enough, by Isbell's hexagonal tiling. The October paper in the table above ruled out five. A new 248-page paper rules out six, so the answer is exactly seven (Theorem 1.1).

- **How it goes.** Suppose a six-colouring exists, however wild. The October transfer theorem turns it into a measurable one. From that the proof builds a cover of the plane by closed regions, and a computer classifies the ways their boundaries can meet. The regions then form a map on the plane, which is impossible: one case fails by winding numbers, the other by positive curvature.
- **What is checked.** The [Lean statement](https://github.com/openai/math/blob/main/lean/ComparatorChallenges/PlaneColoring.lean) is 55 lines and says that the chromatic number of the plane is 7, with no condition on the colour classes. It is the easiest statement in the release to read. We did not build the proof, which depends on generated certificates, and found no outside check as of Dec 31.
- **Companion paper.** *Finite tests for Euclidean distance colorings* (87 pages) is not in Lean. **[→ mathematics]**

---

<a id="ch2"></a>
## 2. Complexity theory

<a id="unique-games"></a>**The Unique Games proof doesn't go through Small-Set Expansion; it repairs the 2-to-2 route with a new nonlinear gadget.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch2#unique-games)
[Papers › Theory of Computation](https://vwulf.github.io/ettuge/Books/Papers#theory-of-computation) · <https://github.com/openai/math> (entry 102, read directly)

Entry 102 is "The Unique Games Theorem" (dated Sep 23) plus four companion papers on Max-Cut, Vertex Cover, Min-UnCut and directed feedback vertex set. The model wasn't asked to prove UGC. It was asked to show, without assuming UGC, that the basic SDP threshold is optimal for every CSP, and it reached UGC along the way.

**What's proved.** For any fixed ε, δ < 1/2 there is a deterministic polynomial-time reduction from 3SAT to unique games. Every constraint is a translation a(v) = a(u) + c over K = F₂ˢ, and the constraint graph is simple and bipartite. Satisfiable formulas give games with value ≥ 1 − ε, and unsatisfiable ones give value ≤ δ.

**The skeleton:**
1. **Outer game.** Start from Håstad's hardness for parity equations (nearly satisfiable versus about half satisfiable) and turn it into an equation-versus-variable projection game.
2. **The known obstacle.** The inner code is the Barak–Kothari–Steurer matrix shortcode behind the 2-to-2 theorem. Its test adds a random rank-one matrix and asks for the same answer, and honest answers survive only half the time. That is why 2-to-2 gave unique games with completeness ½, not near 1.
3. **The new idea: a latent alphabet gadget.** This is a space V ⊇ K with a map C: V → K that commutes with shifts by K, plus a noise distribution. The noise rarely changes C's value (probability ≤ p), yet any high-rank family of *linear* observations detects it with probability ≥ 1/8. It's built by recursively composing the quadratic map Q(x) = (x₂x₃, x₁x₃, x₁x₂) over F_{2^d}, with a rank potential that tracks how much linear information survives.
4. **Completeness.** Honest tables P ↦ C(Pz) fail the test with probability ≤ p/2. Folding over translation orbits and shared keys makes every constraint unique.
5. **Soundness.** A Fourier argument shows that passing the gadget test forces low-rank mass, so the table also passes the ordinary rank-one test. The Khot–Minzer–Safra inverse theorem from the 2-to-2 proof then gives agreement on a bounded slice. That agreement is decoded with correlated advice in the style of Khot–Safra and Minzer–Zheng. A "row-fiber abundance" lemma makes useful advice frequent, and sparse projection at rate β = k^(−2/3) leaves many clean coordinates.
6. **Amplification.** On unsatisfiable instances, Dinur–Steurer projection-game repetition on the clean coordinates bounds agreement by exp(−c·k^(1/3)), which contradicts the decoded lower bound.

**Verification.** The Lean target `theorem11` matches the paper's Theorem 1.1. The development is 478 files and about 187k lines, under `lean/OAI/Computability/UniqueGames/`. A grep found no `sorry`, `admit` or extra axioms. The Khot–Minzer–Safra inverse theorem, the PCP pipeline and the repetition bound are all formalized rather than assumed. The full Mathlib build and the Comparator check were not rerun. The repo's "reasoning summary" is abridged and editorialized, not the raw trace. **[→ algorithms-data-structures; cross-link → mathematics]**

---

<a id="ugc-status"></a>**How to read the status: when read, the proof was a week old, Lean-verified, and not yet reviewed by any expert.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch2#ugc-status)

OpenAI announced the proof on Oct 6 as part of the large release. It came with a Lean proof, but in an AI-generated manuscript with no human editing and no independent expert review. Dana Moshkovitz, who spent years working toward the conjecture, said she couldn't read it without AI help. The Lean certificate is strong evidence that *something* is proved. Experts still have to confirm that the formal statement really is UGC as people mean it. Everything below is conditional on that check, and on P ≠ NP. **[→ algorithms-data-structures]**

---

<a id="ugc-consequences"></a>**If UGC holds, the approximation thresholds that were "UGC-hard" become plain NP-hard, so the best known algorithms become provably optimal.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch2#ugc-consequences)

For two decades a long list of approximation results read "no polynomial-time algorithm does better than X, *assuming UGC*". A proof removes the assumption.

| Problem | Threshold that becomes NP-hard to beat | Source of the conditional result | What it means |
|---|---|---|---|
| Every Max-CSP with no perfect solution | The basic SDP plus rounding | Raghavendra 2008 | One generic algorithm is optimal for the whole class, and every CSP's approximation threshold is pinned down exactly |
| Max-Cut | ≈ 0.878 (Goemans–Williamson) | Khot–Kindler–Mossel–O'Donnell | The 1995 hyperplane-rounding algorithm cannot be improved |
| Vertex Cover | 2 − ε | Khot–Regev | The trivial algorithm (take both ends of a maximal matching) is optimal |
| Sparsest Cut, Balanced Separator, Multicut | No constant factor | various | Graph partitioning has no constant-factor approximation |
| Several scheduling problems | Tight bounds | various | Known algorithms are optimal |

Entry 102 ships four companion papers that derive these consequences directly: Max-Cut, Vertex Cover, Min-UnCut and directed feedback vertex set. That fits how the result came about. The model was asked to show, without assuming UGC, that the basic SDP threshold is optimal for every CSP. UGC was the route it found, not the target it was given. **[→ algorithms-data-structures]**

---

<a id="unified-approximability"></a>**The conceptual payoff is a "unified theory of approximability": a low-degree SDP becomes the provably best polynomial-time algorithm across a huge range of problems.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch2#unified-approximability)

- **SDP and Sum-of-Squares.** Raghavendra's theorem turns a single recipe, solve the basic SDP relaxation and round it, into the optimal algorithm for every CSP. Sum-of-Squares, the hierarchy of larger SDPs, can't do better in polynomial time either. This is the unified picture people hoped UGC would deliver.
- **Algorithm design.** Hard Unique Games instances still have a subexponential-time algorithm, exp(n^poly(ε)) (Arora–Barak–Steurer). So any reduction from SAT to Unique Games has to blow the instance up by a large polynomial whose degree grows as ε shrinks, or SAT itself would get a subexponential algorithm, contradicting ETH. (ETH itself was claimed false three weeks later; see the entry below. That claim, if it holds, removes this argument's premise but not the proof of UGC.) The proof's structure should show where that blowup happens.
- **Research directions.** Mark Braverman's point may matter most in the long run. If researchers can extract the key assumptions in the AI proof, varying them could open new directions, so the result isn't "one and done". **[→ algorithms-data-structures]**

---

<a id="what-changes"></a>**No complexity class changes; what changes is what an algorithm would mean.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch2#what-changes)

UGC says a gap version of Unique Games is NP-hard. That is a hardness statement *inside* NP, not a relation between classes, and it says nothing about P versus NP itself.

| | Before the proof | After |
|---|---|---|
| A polynomial-time algorithm beating Goemans–Williamson on Max-Cut, or 2 − ε on Vertex Cover | Would refute UGC | Would prove P = NP |
| The tight approximation thresholds | Conditional on UGC | As solid as NP-hardness itself |

Two further consequences describe NP or its running times without moving any class:
- **A new PCP characterization of NP.** Every NP language has a 2-query PCP whose tests are unique constraints. Like the PCP theorem, this describes NP in a new way without changing it.
- **Fine-grained structure.** The forced polynomial blowup above is a statement about running times, not about which class a problem is in. It also rules out Khot's suggestion that Unique Games might sit strictly between P and NP-complete, since the gap problem is now NP-complete.

The same release does claim a genuine class equality, **L = BPL** (randomized logspace equals deterministic logspace), which would complete a long derandomization programme. It doesn't follow from UGC, and like the rest of the release it was unreviewed. **[→ algorithms-data-structures]**

---

<a id="khot-open-problems"></a>**Against Khot's own list of open problems, the proof settles two and leaves the rest open, because of the route it takes.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch2#khot-open-problems)

Khot's talk on UGC listed open problems around the conjecture. With the proof's route in hand, each can be scored:

| Khot's problem | Status after the proof | Why |
|---|---|---|
| Intermediate complexity (from the Q&A): is Unique Games strictly between P and NP-complete? | **Settled: no** | The gap problem becomes NP-hard. The subexponential algorithm still stands, so the SAT reduction must have a large polynomial blowup. |
| OP 4: can higher-degree SDPs beat Goemans–Williamson on Max-Cut? | **Settled: no, unless P = NP** | A degree-K SDP is solvable in polynomial time for fixed K, so beating 0.878 with one would put NP in P. An *unconditional* Sum-of-Squares integrality-gap proof would still be a separate result. |
| OP 1: Small-Set Expansion | Open | SSE implies UGC, not the reverse, so proving UGC leaves the stronger conjecture and its graph families open. |
| OP 2 and 3: 2-Lin over ℝ, and the junta question | Open as statements | These were steps on Khot and Moshkovitz's proposed route to UGC. The reasoning summary shows the model tried that route, and subexponential/SSE algorithms, and set both aside. They matter less as a path to UGC but remain interesting in their own right. |
| OP 5: basic-SDP integrality-gap instances smaller than 2^K | Open | Knowing hard instances exist doesn't show small gap instances exist. |

The question that decided this table was which route the proof takes. Had it gone through Small-Set Expansion, or answered OP 1 or OP 3 along the way, more of the list would have fallen. It goes through 2-to-2 games and the latent alphabet gadget instead, so those problems are untouched.

Two corrections to the summary of the talk that was read alongside:
- **Time bounds:** n^O(log n) is quasi-polynomial time, not the Arora–Barak–Steurer subexponential bound exp(n^poly(ε)).
- **SSE statement:** the standard Small-Set Expansion statement compares "some δ-sized set expands ≤ ε" with "every δ-sized set expands ≥ 1 − ε". The summary's ½ may be Khot's simplification in the talk. **[→ algorithms-data-structures]**

---

<a id="perfect-completeness"></a>**UGC covers only instances with no perfect solution; the perfect-completeness cousins were settled separately, one by hand.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch2#perfect-completeness)

- **The 2-to-1 conjecture.** Khot posed this for instances where every constraint *can* be satisfied, which UGC doesn't address. OpenAI's release claims a proof of it too, again in an AI-generated manuscript with no human editing or expert review.
- **4-to-1, by hand.** In September, before the release, Fei, Minzer and Wang (Minzer's MIT group) raced out a proof of the weaker 4-to-1 version. It implies that 3-colourable graphs stay hard to colour even with any fixed number of extra colours, a decades-old open problem now settled without AI.
- **The race.** Quanta framed the episode as researchers racing the machines to the result. Minzer's group got its result out first; the AI release then claimed the full conjectures. **[→ algorithms-data-structures]**

---

<a id="sdp"></a>**Semidefinite programming is the algorithmic half of the UGC story: it is provably the best possible algorithm in theory, and a niche tool in practice.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch2#sdp)

An SDP optimizes over a symmetric matrix X ⪰ 0 subject to linear constraints. Equivalently, X is a Gram matrix with X_ij = ⟨v_i, v_j⟩. SDPs are convex, so they are solvable to any precision in polynomial time. For Max-Cut, relax each ±1 label to a unit vector and maximize Σ(1 − ⟨v_i, v_j⟩)/2 over the edges. Goemans–Williamson then round with a random hyperplane, and the guaranteed loss is the 0.878 factor. UGC makes "solve the basic SDP, then round" optimal for every CSP. Sum-of-Squares is the hierarchy of ever-larger SDPs.

In practice SDP scales poorly: an n×n matrix has about n² variables, and interior-point solvers struggle beyond a few thousand rows. It is used where problems are moderate in size or have exploitable structure:
- control theory (linear matrix inequalities, Lyapunov matrices), probably its biggest engineering use
- robotics and SLAM (SE-Sync's certifiably optimal pose graphs)
- quantum information (the NPA hierarchy, entanglement detection)
- polynomial optimization and verification (Sum-of-Squares certificates)
- signal processing and statistics (phase retrieval, matrix completion, nearest correlation matrices)
- power-grid optimal power flow relaxations

The usual workaround is Burer–Monteiro: write X = VVᵀ with a skinny V and optimize V directly. Common solvers are MOSEK, SCS and Clarabel, through CVXPY or JuMP. Real Max-Cut solvers rarely run Goemans–Williamson; local search usually beats 0.878 on practical instances. **[→ algorithms-data-structures]**

---

<a id="eth-refutation"></a>**The ETH refutation is a polynomial-method counting algorithm whose saving is only about √log n in the exponent: a theory result, not a faster SAT solver.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch2#eth-refutation)
[Papers › Theory of Computation](https://vwulf.github.io/ettuge/Books/Papers#theory-of-computation) · [paper.pdf](https://github.com/openai/math/tree/main/preprints/The-Exponential-Time-Hypothesis-is-False-October-25-2026) (read directly)

Announced Oct 25–26 alongside claimed results on Kakeya/local smoothing and on QCD existence. The 67-page manuscript is dated Oct 17 and revised Oct 25. The Lean development is about 3,977 files and uses only the standard axioms (propext, Quot.sound, Classical.choice).

**The theorem.** A deterministic, polynomial-space algorithm exactly counts the satisfying assignments of any k-CNF (fixed k ≥ 2) in time poly(n + m) · 2^O(n·√(log log n / log n)). For sparse formulas (m ≤ Dn) the exponent is O(n/√log n). That is 2^o(n), so ETH falls, and with it SETH, since SETH implies ETH. Counting is harder than deciding, so this is a strong form. It doesn't give P = NP, because subexponential is still superpolynomial. It won't beat PPSZ-style O(1.307ⁿ) solvers at any realistic n, and the constants hidden in O_k(1) are probably enormous.

**How it works.**
- Sparsify to 3-CNF in which each variable appears in at most 3 clauses; variable copying extends this to general k.
- Turn each clause into a polynomial; their product has degree ≤ 3n. Recover the count by interpolation from sums over small groups of variables.
- Low-degree "replacement forms" and counting the common zeros of sparse polynomial systems do the rest. Appendix D sharpens the bound by tensor contraction.

This is the polynomial-method lineage (Williams and others), not local search.

**Corollaries.**
- Subexponential counting of independent sets, q-colourings and perfect matchings. For perfect matchings, which is permanent territory, the bound is 2^o(v+e).
- An εm-additive approximation of Max-k-SAT.
- An infinitely-often circuit lower bound of c·n·√log n gates for E^NP. That is superlinear for general fan-in-2 circuits and would be a big deal by itself.
- The paper cites "Unique Games Theorem [Ope26]", the entry above.

**What inherits the speedup.** A problem gets 2^o(N) only if it reduces *to* SAT with nearly linear blowup. The slack is about N·√log N, so N·log log N is fine and N·log N is not.

| Gets 2^o(N) | Doesn't follow directly |
|---|---|
| Independent Set, Clique, Vertex Cover (in vertices) | Hamiltonian Cycle / TSP: v² position variables, or v log v bits of connectivity certificate |
| q-Colouring, fixed q (qv variables) | Subset Sum / Knapsack: adders over the weights' bit length give n × bits variables |
| Circuit-SAT for linear-size circuits | Problems whose ETH lower bounds came from quadratic reductions (planar problems, edge-measured Clique) |
| Perfect-matching counting (in v + e) | |
| Exact Cover, Dominating Set, Set Cover (in incidences, or on sparse instances) | |

The key subtlety is that removing ETH deletes *lower bounds* for everything, but adds *algorithms* only where the reduction runs X → SAT linearly. The 2^Ω(n) lower bound for Subset Sum disappears, yet no 2^o(n) Subset Sum algorithm follows. Ryan Williams flagged it as a claimed refutation, and OpenAI handed it to complexity experts. The formal statement reportedly fixes the machine per k and counts real machine steps, which answers the usual "is the Lean statement really ETH?" worry. **[→ algorithms-data-structures]**

---

<a id="chowla-cosine"></a>**Chowla's cosine problem fell to extremal MaxCut on Cayley graphs, not to Unique Games.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch2#chowla-cosine)
[Papers › Discrete Mathematics and Combinatorics](https://vwulf.github.io/ettuge/Books/Papers#discrete-mathematics-and-combinatorics) · [arXiv:2509.03490](https://arxiv.org/abs/2509.03490)

Chowla asked how far below zero a cosine sum Σ cos(a_i x) over N distinct frequencies must dip. The bridge to graphs is a spectral fact known since the 1970s: the eigenvalues of the Cayley graph of the frequency set are exactly the values the cosine sum takes, so its smallest eigenvalue measures how low the sum goes. Jin, Milojević, Tomon and Zhang's new input is extremal: a K_r-free graph with no very negative eigenvalue must be dominated by cliques. Ilya Shkredov noticed that this left only large cliques in the Cayley graph to rule out. Tomon did that with a translation argument: shifting a clique by 1 gives another clique, and eventually there are more edges than the sparse Cayley graph can hold.

| Bound on the minimum | Source |
|---|---|
| below −N^(1/10) | Jin–Milojević–Tomon–Zhang (graph-theoretic) |
| below −N^(1/7) | Bedert, parallel Fourier-analytic proof ([arXiv:2509.05260](https://arxiv.org/abs/2509.05260)) |
| −N^(1/2) | Chowla's conjecture |

Why it's easy to confuse with UGC: MaxCut is UGC's most famous problem. But UGC is about the *computational hardness* of approximating MaxCut. This work is about *extremal bounds*: how large the MaxCut of every K_r-free graph must be. That is closer to Hoffman's eigenvalue bounds than to PCPs or Fourier analysis on the hypercube. **[→ mathematics; cross-link → algorithms-data-structures]**

---

**The tensor spectrum behind the three results below now has [its own chapter](ch7).** It covers the invariant, its proof, and everything that depends on it, including the Dec 11 number-theory papers. **[→ mathematics]**

---

<a id="matmul-nine-fourths"></a>**OpenAI claims ω = 9/4 exactly: the October upper bound has held up, and the November lower bound would end the hope that ω = 2.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch2#matmul-nine-fourths)
[Papers › Theory of Computation](https://vwulf.github.io/ettuge/Books/Papers#theory-of-computation) · [arXiv:2610.30054](https://arxiv.org/abs/2610.30054) · [arXiv:2611.09716](https://arxiv.org/abs/2611.09716) · [arXiv:2610.28627](https://arxiv.org/abs/2610.28627)

ω is the least τ such that n × n matrices multiply in O(n^τ) field operations, equivalently the growth rate of the rank of the tensor ⟨n,n,n⟩.

| Year | Bound | Route |
|---|---|---|
| 2026 (Nov 24) | ω ≥ 9/4, so ω = 9/4 | OpenAI, Euclidean spectral point (claimed) |
| 2026 (Oct) | ω ≤ 9/4 | OpenAI, polynomial-multiplication degenerations |
| 2026 (Sep) | ω < 2.258 over ℂ | OpenAI, same route |
| 2025 | ω < 2.371339 | Alman, Duan, Vassilevska Williams et al., laser method |
| 1969 | ω ≤ 2.81 | Strassen, 7 products for 2 × 2 |

**The upper bound.** Fifty years of progress came from Coppersmith–Winograd tensors and the laser method, which have known barriers well above 2.3. OpenAI instead degenerated polynomial multiplication tensors into matrix multiplication and used the asymptotic spectrum to turn inequalities into an exponent; the argument is non-constructive. Humans re-derived it within weeks: an exposition over every field with barrier results ([2610.30054](https://arxiv.org/abs/2610.30054)), a "tensor value" proof by Doğan, Lysikov, Sakabe and Walter ([2611.09716](https://arxiv.org/abs/2611.09716)), an explicit Strassen-style block identity ([2610.28627](https://arxiv.org/abs/2610.28627)), and an extension to ω over ℤ ([2611.04175](https://arxiv.org/abs/2611.04175)).

**The lower bound.** The 111-page Nov 24 manuscript claims that for every n ≥ 2 any formal arithmetic circuit for the n × n product needs at least ⌈n^(9/4)/2⌉ multiplication or division gates, with additions free, and that the asymptotic rank of ⟨n,n,n⟩ is exactly n^(9/4). For a × b by b × c products, border and asymptotic rank are at least max{ab, bc, ca, (abc)^(3/4)}. The proof is by contradiction: an exponent below 9/4 would let many independent instances be compressed repeatedly, which the new spectral point forbids.

**Why it's a shock.** Every earlier lower-bound technique (flattenings, Koszul, border apolarity) tops out near 3n² and cannot lift ω above 2. Beating that needs a spectral point separating ⟨n,n,n⟩ from n², and Strassen's own conjecture that tight tensors have minimal asymptotic rank said none exists; the claim refutes it. It changes no GPU kernel: the count is exact algebraic multiplications, and fast algorithms only pay off at astronomical n.

**What to check.** That "formal arithmetic circuit" and asymptotic rank are stated in Lean as in Bürgisser–Clausen–Shokrollahi, and that the new function is a genuine spectral point over every field; monotonicity under degeneration then comes for free ([what to check](ch7#tensor-spectrum-checks)). **[→ algorithms-data-structures; cross-link → mathematics]**

---

<a id="fft-sqrt-log"></a>**OpenAI claims the Fourier transform needs exactly N(log N)^(1/2+o(1)) linear gates: Cooley–Tukey is beaten, and nothing can beat the new bound.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch2#fft-sqrt-log)
[Papers › Theory of Computation](https://vwulf.github.io/ettuge/Books/Papers#theory-of-computation) · <https://github.com/openai/math/tree/main/preprints/The-logarithmic-exponent-of-finite-Fourier-transforms-November-24-2026>

**The model.** A gate computes au + bv from two earlier values, with arbitrary field constants and unlimited reuse; no products of variables. The field needs the right roots of unity and N must be invertible. This is the unrestricted linear-circuit model. The claim, for any finite abelian group of order N: c·N√(log N) ≤ L(DFT_N) ≤ C_ε·N(log N)^(1/2+ε). It covers inverse transforms, J transforms batched in one circuit (bounds scale by J even with cross-mixing), and the same exponent for formal polynomial multiplication. A sibling paper does integer multiplication on multitape machines, where Harvey–van der Hoeven's n log n was thought optimal.

**Why both halves surprise.**
- **Upper.** Morgenstern (1973) proved Ω(N log N) for bounded-coefficient circuits, so the new circuits must use large constants, which numerical analysts avoid for stability. That explains why nobody found them. C_ε grows as ε → 0, so a clean O(N√log N) is still open.
- **Lower.** No superlinear lower bound was known for any explicit linear map in this model; earlier N log N bounds needed bounded coefficients or banned reuse. Valiant's rigidity programme aimed at exactly this and stalled for decades.

The older October result in [§1](ch1#six-results) shaved only 1/2¹⁸² off the log exponent for integer multiplication; this halves it for the transform. FFTW and cuFFT are unaffected: floating point punishes large constants. **[→ algorithms-data-structures; cross-link → mathematics]**

---

<a id="vp-vnp"></a>**Anthropic and OpenAI each claimed VP ≠ VNP over every field on Nov 23, four hours apart, with Lean proofs; the open question is whether the Lean definitions are the real ones.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch2#vp-vnp)
[Papers › Theory of Computation](https://vwulf.github.io/ettuge/Books/Papers#theory-of-computation) · <https://github.com/anthropics/formal-math> · <https://github.com/openai/math>

**The question (Valiant, 1979).** VP is polynomial families of polynomial degree with polynomial-size arithmetic circuits; the determinant is in it. VNP is exponential sums of VP polynomials over Boolean assignments; the permanent is complete for it outside characteristic 2. VP ≠ VNP says the permanent has no polynomial-size circuit. Boolean separations would imply it over suitable fields, not conversely, so it does not settle P vs NP. Before this week the best general lower bound for the m × m permanent was about m² log m.

| | Anthropic (Claude) | OpenAI |
|---|---|---|
| Paper | "VP ≠ VNP over every field", 70 pp | "VP and VNP are different", 30 pp; subsumed Nov 24 |
| Bound | permanent > m^(c(log m)^(1/3)) gates, i.e. exp(Ω(log^(4/3) m)) | exp(Ω(log^(5/4) n)) for border circuits; Lean proves > n^C for every C |
| Hard family | permanent (char ≠ 2); Hamiltonian cycle polynomial (every field) | explicit multilinear VNP-complete family; permanent and Hamiltonian cycle |
| Approximate circuits | yes: VNP ⊄ closure of VP | in the paper, not in Lean |
| Lean | 324 files, about 73k lines; Comparator plus the independent nanoda kernel | reported about 440k lines |

On Nov 24 OpenAI pushed on to the whole hierarchy, VF ⊊ VBP ⊊ VP ⊊ VNP over every field, using a grid state-sum polynomial needing n^Ω((log n)^(1/12)) size. The repo notes its result was obtained on Nov 6.

**Anthropic's proof shape.**
1. Reduce: a small permanent circuit gives a small circuit for an auxiliary polynomial, so bound that.
2. Measure circuits through tensors, with spectral points defining distances.
3. Split on a field-dependent dichotomy. **Flat case:** distances are Euclidean and a size bound follows. **Contracting case:** distances fall short of Euclidean by a fixed factor, and the argument ends in a diagonalization.
4. Show one case holds over every field, without saying which, even over ℝ.
5. In characteristic 2, where permanent = determinant, use the Hamiltonian cycle polynomial.

**What to check.** Statement fidelity first: Anthropic's README says no machine checks that the 98-line `Statement.lean` says what is claimed, and no human has read either proof. Second, the contracting case ends in diagonalization, which the paper has not analysed against relativization- or algebrization-style barriers or algebraic natural proofs. Both bounds are quasipolynomial, far below the conjectured exponential. **[→ algorithms-data-structures; cross-link → mathematics]**

---

<a id="ch3"></a>
## 3. Number theory

<a id="quasi-rh"></a>**The quasi-Riemann hypothesis exists as two documents: a long Lean-checked proof of 7/8 and a short human-read proof of 11/12.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#quasi-rh)
[Papers › Analysis and Linear Algebra](https://vwulf.github.io/ettuge/Books/Papers#analysis-and-linear-algebra)

The main paper is entry 003 of the Oct 6 release, dated Sep 30, 199 pages. It claims that all Dirichlet L-functions and all finite-order Hecke L-functions over ℚ(√−3) have no zeros with Re s > 7/8, which includes ζ. A 49-page companion pushing the bound to 11/12, dated Oct 5, is the only one of the 722 manuscripts that a human edited, and OpenAI won't say who. OpenAI also names this result (with Hodge for CM abelian varieties) as one of two exceptions to its standard automated procedure, so "the AI did it alone" overstates OpenAI's own account.

**Verification.** An independent rerun (davegoldblatt/openai-zeta-proof-check, Oct 7) reports acceptance by two kernels using only the standard axioms, about 2,900 files and 500k lines. The Lean scope covers the 7/8 statements for ζ, Dirichlet and finite-order Hecke L-functions. The paper's later applications are outside it, so Euler's idoneal numbers and the square-root algorithms are not machine-checked. Since 7/8 < 11/12, the 11/12 *statement* follows from the checked one in one line. What isn't checked is the 11/12 *argument*, which is the one mathematicians are reading. The short proof may well be harder to formalize, not easier. It leans on cited results Mathlib lacks: Heath-Brown's large sieve, Kubota–Patterson theory of the cubic theta function, and the Dunn–Radziwiłł formula. It also centres on metaplectic forms (automorphic forms on a cover of GL₂ over ℚ(√−3)), which Mathlib barely has.

**How it works, as a sketch.** Hide the walk Σ μ(n)χ(n) inside a family of L-functions and count its sixth-power "echoes". Littlewood's criterion then gives A ≤ x^(11/12). The height of a zero never enters, which is why this wall, unlike de la Vallée-Poussin's or Vinogradov–Korobov's, doesn't thin out as you go up the strip. The key family uses cubic Gauss sums. Sarnak had argued for decades that RH should be attacked through families. This one had been overlooked (Iwaniec narrowly missed it in 2002), and it depends on Dunn's metaplectic work and a 2021 Dunn–Radziwiłł formula that resolved Kummer's cubic Gauss sum bias. Specialists had assumed their toolkit was too weak, and the model bet that it wasn't. Baiying Liu's follow-up ([arXiv:2610.12234](https://arxiv.org/abs/2610.12234)) already nudges 7/8 by retuning two parameters (b = 1/8, ℓ = 1/6).

**Reaction after two weeks** (Quanta, Oct 19):
- Radziwiłł can sketch the argument in half a page, and private write-ups of 7 to 13 pages circulate.
- Sarnak is teaching it this semester but won't call it a theorem until humans check every detail.
- Lichtman calls it the most significant AI-for-math result so far.
- Sawin expects full RH to feel as far off as before. Bloom notes people said the same about quasi-RH a few weeks earlier. **[→ mathematics]**

---

<a id="quasi-rh-applications"></a>**A wall at 7/8 is enough for most "assume RH" proofs, because they need a power saving, not the exact line 1/2.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#quasi-rh-applications)

The explicit formula writes prime counts as a main term plus waves x^ρ, one per zero, each of size x^(Re ρ). The classical zero-free region narrows with height and saves only about exp(√log x). A fixed wall caps every wave, giving for example ψ(x) = x + O(x^(7/8+ε)). Any power saving δ > 0 lets most arguments run; RH gives δ = 1/2 and this gives δ = 1/8. The half-plane holds for every Dirichlet L-function at once with no exceptional zero. So primes in progressions mod q get power-saving errors that stay useful while q is a small power of x.

| Becomes unconditional (weaker exponents) | Still needs exactly 1/2 |
|---|---|
| Least quadratic non-residue polylogarithmic in p, so square roots mod p in deterministic polynomial time | Square-root error terms such as \|π(x) − li(x)\| ≪ √x log x |
| Deterministic Miller–Rabin with polylog(n) witnesses | Primes in [x, x + √x log² x] (the wall gives longer intervals) |
| Bounds such as ζ(s) ≪ t^ε, and on 1/ζ and log ζ, right of 7/8 | Lindelöf at s = 1/2, zero-spacing statistics, moments |
| Effective class-number bounds (no Siegel zeros) | Anything needing the zeros *on* the line |

**[→ mathematics]**

---

<a id="siegel-zeros"></a>**Siegel zeros weren't attacked head-on; they fall out because the new method never uses positivity near s = 1.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#siegel-zeros)

A Siegel zero would be a single real zero β of L(s, χ), for a real character χ mod q, lying within about c/log q of 1. It survived a century because the classical zero-free region comes from the positivity of 3 + 4cos θ + cos 2θ, which compares L(σ, χ₀)³ L(σ, χ)⁴ L(σ, χ²). For a real χ, χ² is principal, so the third factor is essentially ζ with its pole at 1. That pole masks a real zero near 1, and every improvement built on positivity inherits the blind spot. The new proof caps Σ μ(n)χ(n) at about x^(7/8) for every character, real or complex. A zero at β would force growth like x^β. Dirichlet characters lift to ℚ(√−3), where the L-function factors as L(s, χ)·L(s, χχ₋₃). So a Dirichlet zero beyond 7/8 would be a Hecke zero in the forbidden half-plane. This Dirichlet statement is inside the Lean scope.

| Kind of result | What happens |
|---|---|
| "Assume no Siegel zeros" | Unconditional and often effective: Siegel–Walfisz gets a computable constant; class numbers get effective d^(1/2−ε) bounds, so listing fields of class number h becomes finite for every h (Watkins had reached h = 100); Euler's 65 idoneal numbers are complete (Weinberger 1973 had shown at most one could be missing, and only via a Siegel zero) |
| Case-split proofs | The exceptional branch, which used Deuring–Heilbronn repulsion, is dead code. Linnik's least-prime theorem is the textbook example, and constants may improve. |
| "Assume Siegel zeros exist" | Vacuous, not false: Heath-Brown 1983 (twin primes), Friedlander–Iwaniec (distribution past √x), Tao–Teräväinen 2021 (Chowla-type correlations). The win–win route to twin primes is closed. |

**[→ mathematics]**

---

<a id="rh-start"></a>**Start here: how the proof of RH was found, in the words of the people involved.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#rh-start)

The formal proofs are long, but the idea that drives them is short, and three posts from early December give the clearest account of it: Levent Alpöge's [reply on X](https://x.com/__alpoge__/status/2127854463473815749) on how he found it, [@acerfur](https://x.com/acerfur/status/2127938136667775449) pointing out that this reply is "probably the most enlightening information on how this was accomplished once one actually digs through what is being said", and Alex Kontorovich's [thread](https://x.com/alexkontorovich/status/2128635053496254732) decoding it with an explanation by Will Sawin from the Lean Zulip. What follows is our reading of them; the step-by-step glosses are ours, not theirs. (The quotes are from the posts as shared with us; X pages could not be fetched to re-check them.)

<a id="rh-start-mobius"></a>**1. "Möbius is automorphic."** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#rh-start-mobius) Both the quasi-RH proof and the full proof begin by catching the Möbius function μ as a product of Gauss sums. Kontorovich: "if you have an identity with Gauss sums where the root number is −1 at every prime, well, that's exactly what Mobius is!" In OpenAI's quasi-RH proof the identity is a Gauss–Jacobi identity: a sextic Gauss sum times a cubic one is μ times a simple factor. Sawin's point (as quoted by Kontorovich) is that the same product is a Whittaker coefficient of a theta function: by Theorem 1 of Brubaker–Bump–Friedberg–Hoffstein, *Coefficients of the n-fold theta function and Weyl group multiple Dirichlet series*, the coefficient τ₆,₄(3,0,0,1,0) of the theta function on a **sixfold metaplectic cover of GL₅**, at diag(a⁴, a, a, a, 1), is exactly that product. Pair the theta function with a Poincaré series that extracts this coefficient, sum over a, and the summatory function of μ becomes an **inner product ⟨θ, P⟩ of two automorphic forms**. (Kontorovich adds that he was Hoffstein's postdoc at Brown when that paper was written and never imagined it would bear on RH.)

<a id="rh-start-davenport"></a>**2. The first attack gives quasi-RH, and stops there.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#rh-start-davenport) Alpöge describes the obvious move: Cauchy–Schwarz, |⟨θ, P⟩| ≤ ‖θ‖·‖P‖; the theta norm is easy, and the Poincaré norm is fought for by organizing it along the mirabolic subgroup and summing over low-rank lattices. That gets "to like 9/10 naturally", a quasi-RH exponent, "but that's like davenport fighting for hasse": before Hasse's 1933 proof of the sharp bound for elliptic curves, Davenport and Mordell pushed elementary methods to exponents like 3/4, genuine results that could never reach 1/2. So he did not follow this line to the end.

<a id="rh-start-weil"></a>**3. Weil's proof as the template.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#rh-start-weil) Weil's proof of RH for curves is a single Cauchy–Schwarz on C × C: compute the intersection numbers of the diagonal Δ and the Frobenius graph, and the Hodge index theorem gives the inequality. Staring at it, Alpöge began to read the theta function as Δ and the Poincaré series as Frobenius ("because poincaré contains everything so to speak like \Frob does"), and the seesaw identity as the C × C. He is candid that this "line of thinking wasn't worth anything" on its own.

<a id="rh-start-breakthrough"></a>**4. The breakthrough: a Weil pairing as a determinant of periods.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#rh-start-breakthrough) What changed things came from the analytic side. RH is equivalent to positivity of Weil's explicit-formula functional on suitable test functions; Alpöge's note uses one of the form 1_(0,1] + X^η·1_(0,1/X]. The discovery was that such a Weil self-pairing equals **a determinant of periods coming from O(2, n) with n → ∞**. Then "theta lifting raised that 2", from O(2, n) to groups of higher rank, each lift adding one more order of multiplicity, as in Stepanov's elementary proof for curves. That gave "a relevant 'natively-automorphic' … Stepanov-style determinant", and at that point he felt there was "literally zero chance we were failing", though "obviously a lot of fighting was left".

<a id="rh-start-holomorphy"></a>**5. Why everything stays automorphic.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#rh-start-holomorphy) He recalls how tantalizing the simple proof of the Weil and Deligne bounds was, "just needing a sign on the left-hand side" (the identity qN = Mᵏ + R from his note; Dupuy's notes reconstruct it), and an integrality version for unit roots. He came to read definiteness and integrality as **holomorphy**: over a function field that connects to automorphic forms only through Lafforgue, and over ℚ he "figured we had to work wholly in the automorphic world". That is why the proof uses theta lifts and not cohomology at its core.

<a id="rh-start-sqrt"></a>**6. √x lifts.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#rh-start-sqrt) The number of theta lifts, about √x, is "simply forced", he says: read literally it is parameter optimization, not an idea (Rubinstein's version: the gain is linear in m and the cost quadratic). His emphasis is on how strange it is: "a variable, hell a freaking power, number of theta lifts is hilarious".

<a id="rh-start-two-proofs"></a>**How quasi-RH led to RH.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#rh-start-two-proofs) Kontorovich's summary of the puzzle: "at first the two proofs look *nothing* alike". Both catch μ through the same Jacobi identity. Quasi-RH then stays analytic: open the square in a second moment, Poisson summation, recognize the Gauss sums as theta coefficients, Voronoi, and the quadratic large sieve. Full RH reads the same identity as saying μ is a Whittaker coefficient on GL₅, moves into automorphic forms, and turns Weil's Cauchy–Schwarz into a Stepanov determinant. That is the precise sense of Alpöge's line that quasi-RH is "Stepanov without multiplicity".

<a id="rh-start-reading"></a>**A reading path.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#rh-start-reading)
1. The three posts above, for the idea and how it was found.
2. Alpöge's four-page [*Remark*](https://alpo.ge/remark.pdf), for the timeline and the Stepanov analogy in his own words.
3. Rubinstein's [*Outline of the Shortened Proof*](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/rubinstein-rh-outline) (46 pages), the best map of the proof as it now stands, with the lemniscate sine as a model.
4. For depth: the [riemann-rev handout](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/grh-condensed-lean-reading) (the compact edition, unit by unit) or [Dupuy's notes](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/alpoge-riemann-hypothesis-notes) (the original archive, with the finite-field model in full).
5. The Lean itself: the [community repository](https://github.com/leanprover-community/riemann-hypothesis), whose `GUIDE.md` maps the files.

The entries below record the claim, the verification and the later write-ups in order. **[→ mathematics]**

<a id="rh-claim"></a>**On Nov 20, 2026 Levent Alpöge (Anthropic) released a proof of RH and GRH, found with Claude as an axiom-free Lean archive; the Lean community declared it verified the next day.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#rh-claim)
<https://alpo.ge/remark.pdf>

**The claim.** A four-page note, "Remark", says that he and Claude found a proof of the Riemann hypothesis, that the method gives the Generalized Riemann Hypothesis for Dirichlet L-functions, and that he expects the Extended RH (Dedekind zetas) with more time. There is no paper. The proof is a Lean archive in 14 parts (`lean.tar.gz.part01` … `part14`), "formalized without assumptions". Alpöge says an informal write-up would run past 250,000 pages, so he chose not to post "a massive unreadable travesty of slop". The final step, GRH, is dated Nov 16. He credits Claude with the technical work near the end and says he hasn't yet mastered large parts of the mathematics it uses, especially automorphic forms on higher-rank groups.

<a id="rh-status-day-one"></a>**Status on the first day.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#rh-status-day-one)
- Elliot Glazer checked that the formal statement in the archive is GRH, which answers the statement-fidelity question first. He put the chance of a Lean bug below 1%.
- Andrew Sutherland (MIT) compiled the archive independently and called it historic.
- Lean experts are reviewing it on the Lean Zulip, where Thomas Bloom pointed people. That review is the first real verdict.
- No human has read the argument, because there is no argument to read yet, only Lean.

<a id="rh-status-nov-21"></a>**Status on Nov 21.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#rh-status-nov-21)
- The archive is mirrored, unmodified, at [leanprover-community/riemann-hypothesis](https://github.com/leanprover-community/riemann-hypothesis) and is now community maintained. It adds comparator infrastructure: `src/Challenge.lean` states the theorems against Mathlib alone, and the submission is built in a network-free sandbox and compared against that clean export. The project is pinned to Lean v4.33.1, the comparator runs on v4.36.0, and a full run needs about 100 GB of disk and hours of compute.
- `Main.lean` proves five statements: Mathlib's `RiemannHypothesis`; the same written out for `riemannZeta`; L(χ, s) ≠ 0 for Re s > 1/2 for every Dirichlet character (excluding the trivial character's pole at s = 1); every zero of L(χ, s) in the strip 0 < Re s < 1 has real part 1/2; and the same for primitive characters. That is RH plus Dirichlet GRH, not the number-field version (ERH) that class-group algorithms and Koiran's Nullstellensatz result need.
- <a id="rh-verified"></a>**Verified (Nov 21).** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#rh-verified) A [joint statement by the Lean and Mathlib communities](https://leanprover-community.github.io/blog/posts/riemann-hypothesis/), endorsed by the Lean FRO and the Mathlib Initiative, says they have full confidence that both the statement and the proof are correct. On their four criteria: the target is Mathlib's vetted `RiemannHypothesis`; dozens of people compiled the roughly 17-million-line library and reproduced the same raw proof export; two independent tools (`comparator` and `con-leche --compare`) confirmed that the proved theorem matches the Mathlib-only statement; and the export was accepted by Lean's kernel, by `con-leche` and `con-ron` (which come with a formal proof, relative to set theory, that they can't accept a false proof), and by several third-party checkers in other languages. All checks ran on an inert export, so code in the proof sources couldn't interfere, which is the guarantee the paranoid pipeline was meant to give. Drew Sutherland maintains an [overview](https://math.mit.edu/~drew/grh/). What remains is explaining the new ideas to mathematicians; there is no blueprint or curated informal version yet.
- <a id="rh-rewrite"></a>**A 300,000-line rewrite (Nov 25).** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#rh-rewrite) The community repo's `main` now holds a rewrite of the proof written by Claude ([lsernau/grh-lean](https://github.com/lsernau/grh-lean)): a readable edition of about 300,000 lines of code (477,124 lines in all, against 17.4 million in the original archive) and a compact one of about 76,000 lines of code (112,827 in all; branch `grh-lean`). Alpöge's original, the version the community verified, moved to branch `alpoge`. The rewrite keeps the method (CM theta jets, about √x theta lifts, a seesaw, the exponent from m ≈ √x) but drops the windows and the whole arithmetic-geometry covolume bound: spanning by a second moment and determinants of theta lifts take its place, and a uniform Stickelberger/Kolyvagin bound replaces the Vandiver-strength Sha bound. It reports acceptance by nanoda, con-leche, con-ron and Comparator with the three standard axioms; the community has not yet repeated its review. A four-page [riemann-rev note](https://nasqret.github.io/riemann-rev/summary/grh-condensed-summary.pdf) maps the compact edition: the exponent is "the saving x^(−1/2) is 1/m" with m ≈ √x; Ferrero–Washington is used in neither edition, the odd Sha bound replacing it; 57 of the 196 cited sources were compared with the originals; and no mathematician has read the proof through. **Start here:** Michael Rubinstein's (Waterloo) 46-page [*Outline of the Shortened Proof*](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf), AI-assisted but shaped by an analytic number theorist, tags every claim as proved, from the Lean, computed or heuristic, and works the lemniscate sine as a model of CM divisibility; it is broken down in [Textbooks](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/rubinstein-rh-outline). The most compact natural-language account is Ye Yu's [43-page *GRH Proof*](https://github.com/sdyy1990/riemann-hypothesis/blob/main/GRH_Proof_EN.pdf), which follows the readable edition in theorem–proof form, with explicit constants (its §4.3 derives the main inequality from A, B and C in seven steps). It was written with Gemini as a personal project and reviewed only by AI models; it calls itself self-contained but cites the literature for what the Lean's background library proves. It comes with a [Lean correspondence](https://github.com/sdyy1990/riemann-hypothesis/blob/main/GRH_Lean4_Correspondence.pdf) and a [build log](https://github.com/sdyy1990/riemann-hypothesis/blob/main/grh_source_verify.log) recording an independent from-source build of all 803 files of the readable edition (exit 0, 27 Nov). A 1,353-page AI-written reading of the compact edition, unit by unit, is broken down in [Textbooks](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/grh-condensed-lean-reading). Chapter-by-chapter effects on Dupuy's notes are on the [textbook page](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/alpoge-riemann-hypothesis-notes).
- <a id="rh-holtz"></a>**A conditional reduction on arXiv (Dec 2).** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#rh-holtz) Olga Holtz (Berkeley), [*The Riemann Hypothesis for humans*](https://arxiv.org/abs/2612.03144) (arXiv:2612.03144, dated Nov 30; with an AI-use acknowledgment), is the first arXiv paper to rework the argument. It derives RH from a one-sided bound on a weighted inert-prime sum sampled at fourth powers, using the Alpöge/Claude proof, Sernau's simplification and Rubinstein's outline as guides. A quadratic large sieve supplies a twist under which a proposed zero survives in the transform, and the arithmetic side is reduced to a height-versus-local-term comparison of determinants on a single space of columns. **Limitations, stated by the paper:** it proves only the implication from that inequality to RH; the arithmetic bound for the signed finite-place contribution (non-ordinary Tate classes at odd primes and a terminal pairing) "is not derived here" and is "outside the scope of this note"; the supporting pairings and lattices are not included; and it makes no claim about the Lean. So it is a human-readable *reduction*, not a proof, and it does not replace the machine-checked one.
- Dozens of verbose informal "proofs" reverse-engineered from the Lean appeared within a day. None is a community-curated account, and most paraphrase declaration names.
- Alexis Plascencia's [field guide](https://alexisdpc.github.io/riemann/) is a source-linked reading of the archive, and says plainly that it hasn't built or audited the Lean or checked that named theorems match their classical versions. Its outline: a critical-line lemma from the functional equation; a Landau argument turning a prime-sum error bound on long intervals into nonvanishing; that bound from cohomology "windows" over cyclotomic subfields, local divisibility, theta matching and finite Fourier inversion; and a chain of about √x stages chosen to balance the costs. The prime-sum/Landau step refines the positivity reading below.
- The first book-length account, *Notes on Alpöge's Proof of the Riemann Hypothesis* (AI-generated lecture notes printed by Taylor Dupuy, Nov 21; unreviewed), is broken down chapter by chapter in [Textbooks](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/alpoge-riemann-hypothesis-notes); the original PDF is [public](https://tdupu.github.io/riemann-public/riemann-book.pdf). It proves the theorem from twenty black boxes and says plainly which ones it doesn't establish.

<a id="rh-lean-checklist"></a>**What to check in the Lean.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#rh-lean-checklist)
- `#print axioms` on the main theorem shows only `propext`, `Classical.choice` and `Quot.sound`.
- The statement uses Mathlib's own `riemannZeta` and `DirichletCharacter.LFunction`, and the vendored Mathlib is unmodified.
- No `native_decide` (which adds `Lean.ofReduceBool`) and no `implemented_by` tricks.
- Independent kernels (nanoda, lean4lean) accept it, as with the quasi-RH rerun.

<a id="rh-deduction-chain"></a>**The deduction chain** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#rh-deduction-chain), as a Claude Fable reading of the archive maps it. "No Dirichlet L-function vanishes for Re s > 1/2" gives RH by a short standard step. That nonvanishing is deduced from three inputs:

| Input | What it is | Where it sits in Alpöge's timeline |
|---|---|---|
| A growth bound on Galois cohomology | H¹(o_E[1/ℓ], Q_ℓ/Z_ℓ(−e)) for subfields of cyclotomic fields, Sha-like groups | Step 17: the classes twisting can't kill, fought with "a significant weakening of Vandiver" |
| A covolume bound | Arakelov geometry: arithmetic Hilbert–Samuel, Moriwaki's bigness theorem | Steps 13 and 18: Bost's slope inequality, covolumes of theta-series lattices |
| Theta integrals on unitary groups | Iterated theta lifts, GGP/Bessel periods, local Langlands for GL_n | Steps 7–12: lifts U(X₀) → … → U(X_m), seesaw and Rallis |

The cohomology bound is proved by what looks like an automorphy-lifting argument. It uses Galois representations attached to regular algebraic polarized cuspidal representations of GL_n over CM fields, base change, Jacquet–Shalika, Clozel's purity, Bernstein–Zelevinsky, the main theorem of CM and Deligne–Ribet. Those Galois representations are not assumed. The archive builds them from a geometric construction for unitary groups (Eichler–Shimura, crystalline above ℓ) plus theta lifts, apparently not the route in the literature. Because nothing is axiomatized, resolution of singularities in characteristic zero, toroidal compactifications of Siegel varieties, Kawamata–Viehweg and Nadel vanishing, Grothendieck–Messing and prismatic Dieudonné theory all had to be proved inside the project.

<a id="rh-how-it-combines"></a>**How the inputs might combine.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#rh-how-it-combines) This is a reading of the note, not of the Lean, and may be wrong in its details.
1. **Positivity.** The Weil (Guinand–Weil) explicit formula turns "no zeros with Re s > 1 − η" into positivity of a functional W on test functions. The note's step 6: W(1_(0,1] + X^η·1_(0,1/X]) ≥ 0 gives no zeros past 1 − η.
2. **A determinant.** The positivity comes from a Gram-type determinant, the "Stepanov determinant". Stepanov's elementary proof of RH for curves over F_q builds an auxiliary polynomial vanishing to high multiplicity at every rational point; the count gives q + O(√q).
3. **Multiplicity from theta lifts.** Over ℤ multiplicity has no obvious meaning ("differentiating whole numbers"). Each theta lift in a chain between totally definite unitary groups plays the part of one more order of vanishing. For a von Mangoldt sum of length X, the chain length is about √X, which is the same optimisation that sets Stepanov's multiplicity near √q.
4. **Paying for each lift.** Done naively, the argument stalls at 2/3 (step 14). Getting to 1/2 needs the lifted periods to be highly divisible (Chowla–Selberg, Weyl, Siegel mass; steps 9, 10, 15). Obstructions to divisibility are Galois cohomology classes, hence the Vandiver-type bound. The Bost slopes turn divisibility into a size bound: the integrality-against-size contradiction of transcendence theory. An Iwasawa tower chosen with Behrend's construction (step 19) supplies the averaging.

<a id="rh-from-quasi-rh"></a>**How it descends from quasi-RH.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#rh-from-quasi-rh) Alpöge reads OpenAI's Siegel-zero argument (the sixth-power echoes above) as "Stepanov without multiplicity". Seeing that, plus a sign-only proof of the Weil and Deligne bounds (his qN = Mk + R), convinced him RH would fall. In this reading quasi-RH is the multiplicity-one case: one copy of the walk, an exponent strictly below 1. The full proof is the multiplicity-√X case. He expects much shorter arguments soon, and calls the Behrend step "obviously going to be unnecessary".

<a id="rh-consequences"></a>**What follows.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#rh-consequences) The right-hand column of the 7/8 table above becomes unconditional: square-root error terms, Cramér's √p log p for large gaps, deterministic Miller–Rabin with (log n)² witnesses. Twin primes and binary Goldbach don't follow, for the reasons in the next entry.

<a id="masullo-grh"></a>**A separate, human claim the same day.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#masullo-grh) A few hours after Alpöge's note, AMS president Ravi Vakil (Stanford) released on his blog a draft *proposed proof of GRH* by Alessandro Masullo, described as all human, with no AI. Masullo co-wrote lecture notes with Brian Conrad on the étale cohomology of number fields, and Conrad has been reviewing the argument privately for months; Vakil says it is "so far looking good". Vakil had planned a year at Stanford to polish it before circulating it to experts, and instead asked the community to check it, formalize it and fill small gaps. It is an unpolished draft, not formalized, and its method hasn't been publicly summarized, though it appears to take a different route from Alpöge's. Glazer's comment was that sitting on results until they are fully checked is no longer a stable equilibrium. If both hold, priority is an open question; Clay's rules require two years after publication and general acceptance before any prize.

So on Nov 20 there were two independent GRH claims in opposite shapes: one machine-checked with no readable proof, one readable with no machine check. **[→ mathematics]**

<a id="rh-context"></a>**Context.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#rh-context) This is the year's starkest case of the "two versions" pattern: here there is only the machine-checked version, and the readable one doesn't exist yet. Alpöge says the timing of the announcement was constrained and that he chose to release before waiting further. He was earlier on the Claude result raising the share of zeros proved on the critical line from 41.6% to 67.2% (Aug), and on the Buckmaster–Alpöge forced Navier–Stokes work. **[→ mathematics; cross-link → machine-learning-ai]**

Sources: [Alpöge, "Remark"](https://alpo.ge/remark.pdf), [community mirror](https://github.com/leanprover-community/riemann-hypothesis), [Plascencia's field guide](https://alexisdpc.github.io/riemann/), [Dupuy's printed notes](https://tdupu.github.io/riemann-public/riemann-book.pdf), [Holtz, arXiv:2612.03144](https://arxiv.org/abs/2612.03144), [Rubinstein's outline](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf), [Ye Yu's GRH Proof (43 pp)](https://github.com/sdyy1990/riemann-hypothesis/blob/main/GRH_Proof_EN.pdf), [riemann-rev note on the condensed proof](https://nasqret.github.io/riemann-rev/summary/grh-condensed-summary.pdf), [OfficeChai: Vakil and Masullo](https://officechai.com/ai/hours-after-alpoges-ai-assisted-riemann-hypothesis-proof-ams-president-ravi-vakil-rushes-out-a-rival-all-human-proof-by-alessandro-masullo/), [Scientific American](https://www.scientificamerican.com/article/anthropic-mathematician-claims-to-prove-riemann-hypothesis-most-famous-problem-in-all-of-math/), [OfficeChai: reactions](https://officechai.com/ai/how-mathematicians-have-reacted-to-claimed-riemann-hypothesis-proof-by-anthropics-levent-alpoge/), [Pillitteri](https://pasqualepillitteri.it/en/news/35468/riemann-hypothesis-proof-claude-alpoge).

---

<a id="alpoge-dec"></a>**Alpöge's second batch: abc, Vojta, Zilber–Pink and a new ERH proof, stated on Dec 7 and checked on Dec 14.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#alpoge-dec)

<a id="alpoge-dec-facts"></a>**What is established.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#alpoge-dec-facts)

| Date (UTC) | Event |
|---|---|
| Dec 7, 23:21 | Alpöge [posts](https://x.com/__alpoge__/status/2130080183470411888) a list of results obtained "a couple days after grh" with an "anonymous-for-now colleague", "heavily heavily using Claude", and releases `statements_only.tar.gz`: 41 Lean files (7,424 lines) whose proofs are all `sorry` |
| Dec 12 | He sends 15 Lean projects to Andrew Sutherland (MIT) |
| Dec 13, 06:17 | His [second post](https://x.com/__alpoge__/status/2131996806007664780), quoted below |
| Dec 13 | Sutherland takes RFC 3161 timestamps of the inputs, logs and export hashes |
| Dec 14 | Sutherland's [verification page](https://math.mit.edu/~drew/alpoge-anon-claude/) reports all checks finished: 15 projects, 100,327 modules, 14,577,554 lines on top of Mathlib; "All 41 published statements are proved"; only the three standard axioms; accepted by Lean's kernel. 26 statements passed every checker; on 15 (among them Vojta, Bombieri–Lang, sharp Mordell, Serre uniformity, Erdős–Szemerédi) some independent checker hit a step, recursion or stack limit, and none rejected anything |
| Dec 16 | Sutherland's [further theorems page](https://math.mit.edu/~drew/alpoge-anon-claude/further/index.html): 62 more theorems found in the same source and never announced by the authors, among them asymptotic Fermat, Frey–Mazur, Büchi's problem, Goormaghtigh's equation, squarefree values, rational distance sets, many-term abc, Artin GRH and holomorphy, and characteristic-zero resolution of singularities. 60 are stated as Mathlib-only challenges and pass all 8 checks each (480 in all, nanoda included). The statements were chosen by the checkers, not fixed in advance by the authors |

The 41 statements include abc over number fields and over ℚ, Szpiro (sharp), effective Roth, Ridout and subspace, effective Mordell, Faltings and Shafarevich, uniform Mordell counts, the torsion conjecture, Vojta, Bombieri–Lang in several forms, Lang–Silverman, Bogomolov–Miyaoka–Yau, Zilber–Pink, Fueter–Pólya, Skolem's problem and positivity, ERH, Dedekind's conjecture and Artin holomorphy. Because the statements were published five days before the proofs, the targets could not be adjusted to fit. Sutherland's page states the remaining caveat itself: "Whether those statements say what is intended is a separate question, not settled here." No manuscript, no definition and no name for the colleague have been released. The overlap with OpenAI's Dec 11–12 release is covered in [ch7](ch7#tensor-geometry-abc-erh); the Lean-side record is [§20 of the Lean page](https://vwulf.github.io/ettuge/FP/lean-ai-formalization#s20).

<a id="alpoge-dec-tweets"></a>**His two posts, verbatim.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#alpoge-dec-tweets)

*Dec 7 ([@__alpoge__](https://x.com/__alpoge__/status/2130080183470411888)):*

> a couple days after grh an anonymous-for-now colleague and i obtained the following heavily heavily using Claude.
> 1. abc (over number fields, uniform, optimal to first order, Szpiro, …)
> 2. effective Roth (subspace, …)
> 3. effective Mordell (Shafarevich, …)
> 4. Vojta (Bombieri-Lang, …)
> 5. effective Zilber-Pink for all mixed Shimura varieties
> 6. a plausible candidate notion of absolute shtuki
> 7. a new proof of erh, artin, dedekind (i've a line towards rh for motives which i believe has worked for E/\Q, like with artin i expect automorphy via a particular converse theorem and continuing over the line)
> 8. [lots of corollaries further afield, e.g. Skolem decidability etc.]
>
> the key thing searched for and eventually found was the right definition, at which point everything was ready. in number theory we all felt some such thing must be behind the scenes somewhere, but i think it's reasonable to say it's quite sci-fi to actually have in hand. personally it feels like finally being able to meet the integers for the first time. certainly i think next year people will have fun revisiting all definitions and flying through the theory building! (I've been careful about contamination e.g. I don't know the work but with things like 6. and perhaps a number of others I am certain Scholze and collaborators were there first!)
>
> the first hard-fought proof of grh i expect to teach us lots, but i think this one will be the one of the two that lasts, and certainly when i give talks im hoping to use this one, if i can fit stuff. (it's also via stepanov, yes i love it, more weil-like ideas aren't quite there yet)
>
> with respect to advances of this type in number theory, it's a lot. clearly we've taken our time since last month ignoring rumour-and-then-repro potential, but it'll be out soon. for now i've got alpo.ge/statements_onl… (less than last time but some garbage still in there, i am sorry, yes this is driving me fully crazy).

*Dec 13, the day after OpenAI's release ([@__alpoge__](https://x.com/__alpoge__/status/2131996806007664780)):*

> yes sent expert lean; yes verified compiled; yes been almost month; yes rfc 3161; yes same, strassen; yes taking time unperturbed; yes i am proud to work with and full of trust for my colleagues at anthropic.
>
> the safe development of artificial intelligence is the principal thing that matters.

<a id="alpoge-dec-speculation"></a>**Speculation: how the posts might be read.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#alpoge-dec-speculation) *Everything in this block is our interpretation, not Alpöge's and not established. Each item is marked by what the Dec 14 release did to it. It was drafted with Claude, an Anthropic model, and Alpöge works at Anthropic; weigh it accordingly.*

*The Dec 13 post reads as yes-answers to questions people were asking after OpenAI's release.*

- **"sent expert lean; verified compiled".** Outside experts already held the proofs. *Confirmed:* Sutherland says the projects arrived on Dec 12, and his checks finished on Dec 14.
- **"been almost month".** The results date from shortly after the Nov 20 GRH release, matching "a couple days after grh". *Still unverifiable* from public material.
- **"rfc 3161".** RFC 3161 is the standard trusted-timestamp protocol: a hash of a file is signed by a timestamp authority, proving the file existed at that moment without revealing it. Read as a priority claim: Alpöge can show cryptographically when he had the work. *Open:* the only public RFC 3161 tokens are Sutherland's, taken on Dec 13, which fix when the received files existed, not when they were written. Any earlier tokens of Alpöge's own have not been shown.
- **"same, strassen".** The most ambiguous line. Reading A: he has the same results as OpenAI, matrix multiplication included (Strassen is the name attached to ω). Reading B: his "right definition" is the same idea as OpenAI's, Strassen's asymptotic spectrum of tensors, which underlies the [Euclidean tensor geometry](ch7#tensor-geometry-map). Under B, two groups found one hidden structure independently, which is evidence that the structure is real, but then the two proofs are not independent routes in the sense of [ch7's check 4](ch7#tensor-geometry-trust). *Open:* the 41 statements contain no matrix-multiplication target, which weakens A slightly; only a manuscript or the Lean definitions can settle B.
- **"taking time unperturbed"; the last two lines.** He will not rush a manuscript in response to OpenAI, consistent with "ignoring rumour-and-then-repro potential" on Dec 7; and a statement of trust in his colleagues and of priorities. Nothing further is read into these.

*The Dec 7 post.*

- **The "right definition".** Items 1–5 are all about heights and Diophantine approximation, which Vojta's dictionary already treats as one subject. A single definition settling all of them is most naturally a new notion of height, or of arithmetic positivity, under which Vojta's main conjecture becomes provable; ERH following from the same definition fits the first proof, where [positivity carried the argument](#rh-start-breakthrough). *Open:* the 41 statements are consistent with this (Vojta, Bombieri–Lang, a "HeightConjecture" and Lang–Silverman are among them) but the definition itself has not been released.
- **"also via stepanov".** The new GRH proof is a cleaner auxiliary-polynomial (Stepanov) argument, not a Weil-style proof in which Spec ℤ becomes a curve over something; "weil-like ideas aren't quite there yet" says so directly. *Consistent* with the release: ERH, Dedekind and Artin holomorphy are proved in a single project ("zeros"), separate from the Diophantine ones.
- **"absolute shtuki".** Item 6 of 8, a "plausible candidate notion", with credit pre-assigned to Scholze and collaborators: a by-product of the definition rather than its foundation. That cuts against readings, including Naskręcki's, in which the batch amounts to F₁-geometry and RH becomes the curve case. *Open:* no shtuka statement is among the 41. *Since then:* on Dec 13 Alessandro Masullo, author of the human GRH draft, revised his manuscript [*Arithmetic Deformations of Crystalline Cohomology*](https://github.com/mccorvie/arithmetic-deformations-masullo), which Ryan McCorvie posted with a partial Lean formalization ([status](https://mccorvie.github.io/arithmetic-deformations-masullo/status/)). Its Part IV gives a *provisional* definition of a shtuka over the integers of a number field: one module over a power-series ring in q = 1 + h, with Frobenius comparisons between the punctured discs at p^j-th and p^(j−1)-th roots of unity for every prime at once. It credits the question to Scholze's ICM address, as Alpöge does. It is a written-down candidate for what "absolute shtuki" could mean, but the manuscript never mentions RH, and nothing ties it to Alpöge's or OpenAI's work. None of Part IV is formalized: the Lean library (about 561K lines, 452 `sorry`s) covers Parts I and II.
- **"a line towards rh for motives".** The Langlands route: prove automorphy through a converse theorem, then use automorphic L-function tools, as with Artin. Not the Grothendieck route of building a cohomology and proving positivity. *Open:* not among the 41 statements; claimed only for E/ℚ.

Sources: [Alpöge, Dec 7](https://x.com/__alpoge__/status/2130080183470411888), [Alpöge, Dec 13](https://x.com/__alpoge__/status/2131996806007664780), [Sutherland's verification page](https://math.mit.edu/~drew/alpoge-anon-claude/), [Scientific American, Dec 14](https://www.scientificamerican.com/article/anthropics-game-changing-math-results-verified-by-independent-mathematician/), [RFC 3161](https://www.rfc-editor.org/rfc/rfc3161).

---

<a id="openai-dec12"></a>**OpenAI's December 12 release: twelve manuscripts claiming ERH, abc, Schanuel and more from one "arithmetic tensor geometry".** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#openai-dec12)

On Dec 12, 2026 OpenAI added twelve manuscripts to its public [openai/math](https://github.com/openai/math) repository, credited only to "OpenAI" and produced by an unnamed internal model:

| Group | Manuscripts |
|---|---|
| Foundations (the "engine") | Arithmetic tensor geometry (104 pp); Adelic comparison for tensors and Hodge filtrations (218 pp) |
| Transcendence | Monodromy and algebraic relations among periods; Schanuel's conjecture; Mumford–Tate for abelian varieties; algebraic independence of odd zeta values; Leopoldt and Gross–Kuz'min; p-adic Schanuel |
| Diophantine | abc; Vojta and strong Bombieri–Lang; effective Zilber–Pink for mixed Shimura varieties |
| Riemann | the Extended Riemann Hypothesis for Dedekind zeta functions |

<a id="openai-dec12-graph"></a>**How the claims depend on each other.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#openai-dec12-graph) Ryan Williams (MIT) posted [a dependency graph](https://x.com/rrwilliams/status/2131933206182019445). At the top sit two complexity-theory inputs, a succinct Cook–Levin theorem (Gurevich–Shelah NRAM) and diagonalization (speedup, Kleene recursion). They feed OpenAI's Nov 24 **Euclidean tensor geometry**, which carries the Valiant hierarchy, the sunflower bound, the finite Fourier exponent, integer multiplication on tapes, circuit lower bounds for Hamiltonian cycle and the permanent, and the claim that the matrix multiplication exponent is **exactly ω = 9/4** (a lower bound as well as an algorithm). Everything then funnels through **arithmetic tensor geometry** and **adelic comparison**, which extend the product formula from single numbers to tensors and prove no famous conjecture on their own. From there branch monodromy of periods (Schanuel, then p-adic Schanuel, then Leopoldt and Gross–Kuz'min; odd zeta values; Mumford–Tate; effective Zilber–Pink), Vojta/Bombieri–Lang (then abc), and ERH. Drawn this way, the two foundation papers are a single point of failure for almost the whole release.

<a id="openai-dec12-status"></a>**What is checked.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#openai-dec12-status) The repository's Lean notes for the transcendence family list Comparator challenges for complex and p-adic Schanuel, e and π, four exponentials, logarithms, Leopoldt and Gross–Kuz'min, odd zeta values and Zagier's formula; early press reports that Schanuel lacked Lean were wrong. Not covered by any Comparator statement: the general tensor bounds, the adelic comparison and the monodromy theorem as stated, Mumford–Tate, and decidability of the real exponential field. As reported, Bombieri–Lang and Zilber–Pink have no Lean yet. Schanuel itself is broken down in [Textbooks](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/openai-schanuel-conjecture). If the ERH and abc formalizations are complete, the foundations are machine-checked along those paths, but no independent replay or Comparator run had been reported on the first day. OpenAI calls the manuscripts "raw research data" and warns that unformalized results could have issues; none is peer-reviewed, and OpenAI retracted three Hodge-conjecture manuscripts over a sign error in October.

<a id="openai-dec12-context"></a>**Context.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#openai-dec12-context) The ERH claim, if it covers all number fields as titled, is far broader than [Axiom's](https://github.com/AxiomMath/erh-totally-real) Nov 29 result for totally real and CM fields (conditional on three cited theorems) and would reach the applications that need general ERH (Bach's class-group bound, effective Chebotarev, Artin's primitive-root conjecture). abc is now claimed independently twice: here, and by Levent Alpöge with an anonymous colleague and Claude (announced Dec 7–8; proofs released Dec 12 and checked by [Andrew Sutherland](https://math.mit.edu/~drew/alpoge-anon-claude/) on Dec 14, see [ch7](ch7#tensor-geometry-abc-erh)). Schanuel would make e and π algebraically independent, so e + π would be irrational; see the [Schanuel breakdown](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/openai-schanuel-conjecture). **[→ mathematics]**

Sources: [openai/math](https://github.com/openai/math), [Williams's dependency graph](https://x.com/rrwilliams/status/2131933206182019445), [OfficeChai: the twelve papers](https://officechai.com/ai/beyond-riemann-and-abc-openai-also-claims-%CE%B65-is-irrational-and-proofs-of-the-mumford-tate-leopoldt-and-bombieri-lang-conjectures/), [OfficeChai: Schanuel](https://officechai.com/ai/schanuels-conjecture-openai/), [alphaXiv: ω = 9/4](https://www.alphaxiv.org/abs/2611.matrix-multiplication-exponent-lower-bound).

---

<a id="prime-gaps"></a>**Bounded prime gaps are driven by the level of distribution, so RH and quasi-RH don't help; large gaps are where zeros matter.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#prime-gaps)

| Bound | Who, when | Status |
|---|---|---|
| 246 | Polymath8b, 2014 | Classic record, now formalized in Lean |
| **240** | Stadlmann, Aug 31, 2026 | The smallest step down (49-tuple instead of 50), with lower-degree polynomials; the method may go further |
| 236 | Kintali, Sep 1 | Human-directed, several AI systems |
| 212 | Axiom Math, Sep 3 | Claimed, with a Lean certificate of the deduction |
| 186 | Sep 2–3 | Conditional on three unproved Lean axioms (Kloosterman estimates and a numerical certificate); attributions conflict |
| 12, then 6 | Under Elliott–Halberstam and its generalization | 6 is the sieve's floor because of the parity barrier |

Sieve bounds need primes equidistributed mod q *on average* over q ≤ x^θ. GRH gives θ = 1/2 per modulus, and Bombieri–Vinogradov already gives θ = 1/2 on average unconditionally ("GRH on average"). So GRH buys nothing beyond 246. Elliott–Halberstam (θ → 1) isn't implied by GRH, and progress past 1/2 (Zhang, Stadlmann) comes from Kloosterman sums and the dispersion method. A wall at 7/8 controls only q up to about x^(1/8) pointwise.

*Large* gaps run the other way. Under RH, p_{n+1} − p_n ≪ √p log p (Cramér 1920). Unconditionally the record is p^0.525 (Baker–Harman–Pintz 2001). The route is zero-density estimates, improved by Guth–Maynard (2024) to give primes in almost all intervals of length about x^(2/15). With nothing right of 7/8, the worst range in Ingham's method is empty, so a small improvement may follow. Nobody seems to have worked it out yet.

The deeper point: RH controls how far primes drift from their average density, while twin primes are about *correlations*. Zero locations can't see correlations. Montgomery's pair-correlation conjecture, about the *spacing* of zeros, is linked through Goldston–Gonek–Montgomery to primes in short intervals, and Hardy–Littlewood constants appear there. That is a heuristic link and an equivalence of conjectures, not a route to a proof. The real wall is the parity barrier: sieves can't tell an odd number of prime factors from an even one. Breaking it takes input of the Friedlander–Iwaniec x² + y⁴ kind, a separate problem from RH. **[→ mathematics]**

---

<a id="goldbach"></a>**Goldbach sits exactly at the threshold between two summands and three: with a spare variable to average over, the problem becomes tractable.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#goldbach)

**Where it stands.**
- **Ternary Goldbach is solved:** Vinogradov (1937) for large odd n, then Helfgott (2013) for every odd n > 5.
- **Binary Goldbach is open:** the closest result is Chen (1973), p + P₂. The possible exceptions have density zero (Montgomery–Vaughan, later Pintz), and the conjecture is verified up to 4×10¹⁸ (Oliveira e Silva and others, 2013).

**RH helps only partly.** Under GRH, Hardy–Littlewood showed the exceptional set is ≪ N^(1/2+ε). A quasi-GRH gives a weaker power saving of the same kind. Ternary Goldbach was proved under GRH in 1997 (Deshouillers, Effinger, te Riele, Zinoviev) before Helfgott removed the assumption. With two primes, though, the minor arcs can only be bounded on average (L²), so the method gives "almost all", never "all". Zeros don't touch that, and the sieve's parity problem is why Chen stops at P₂.

**Why it isn't a Millennium problem.** Clay chose problems that are central to whole fields. Goldbach is seen as isolated, and RH, the root of Hilbert's 8th problem (RH, Goldbach and twin primes), already stands for the cluster. Faber & Faber offered its own $1M in 2000 for the novel *Uncle Petros and Goldbach's Conjecture*; it expired unclaimed in 2002.

**The family of generalizations.** Heuristically, n has about n^(s−1)/(log n)^s representations as a sum of s primes. For s = 1 that tends to 0, so it fails at every composite. For s = 2 it grows, but there's no spare variable to make it rigorous. For s = 3 there's room for the circle method.

| Variant | Status |
|---|---|
| Sums of s ≥ 3 primes | Solved; every integer > 1 is a sum of at most four primes, and Goldbach is equivalent to "at most three" (Schnirelmann's line) |
| Waring–Goldbach (k-th powers of primes) | Hua 1938: 2^k + 1 suffice; five squares of primes done, four still open |
| Linnik (two primes plus K powers of 2) | K = 8 (Pintz–Ruzsa) |
| Linear systems in primes | Green–Tao–Ziegler for finite complexity; binary Goldbach and twin primes have infinite complexity |
| Function fields F_q[t] | Ternary versions (Effinger–Hayes); the function-field RH is Weil's theorem |
| Thin prime sets | Ternary still holds for Piatetski-Shapiro and digit-restricted primes |

"Every n is a sum of two primes" fails for odd n whenever n − 2 is composite. 11 is the first failure, followed by 17, 23, 27, 29, 35, 37. Almost all odd numbers fail, which is why the conjecture is stated for evens. **[→ mathematics]**

---

<a id="factoring-l13"></a>**Google's Cogentic agent claims the first proven L[1/3] factoring algorithm, which is a theorem about provability, not a threat to RSA; the polynomial-time rumor has no public evidence.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#factoring-l13)
[Papers › Theory of Computation](https://vwulf.github.io/ettuge/Books/Papers#theory-of-computation) · Google Research GitHub, Cogentic folder (Nov 25)

L_N[α, c] = exp((c + o(1))(ln N)^α (ln ln N)^(1−α)); α = 0 is polynomial in log N, α = 1 exponential. The number field sieve reaches L[1/3, 1.923] only by assuming that certain polynomial values are smooth as often as random numbers. Nobody could prove that, so rigorous algorithms stalled at Lenstra–Pomerance's L[1/2, 1] (1992) for 34 years.

Rough cost as log₂ of the formula with o(1) dropped (order of magnitude only):

| Method | Bound | Status | RSA-1024 | RSA-2048 |
|---|---|---|---|---|
| Number field sieve | L[1/3, 1.923] | heuristic | ~2^87 | ~2^117 |
| Lenstra–Pomerance (1992) | L[1/2, 1] | proven, randomized | ~2^98 | ~2^146 |
| Cogentic (Nov 25, 2026) | L[1/3, 105] | claimed proven, Las Vegas | ~2^4738 | ~2^6382 |
| Cogentic, deterministic | exp(3(ln N)^(3/4)) | claimed proven | ~2^595 | ~2^1001 |
| Trial division | √N | proven | 2^512 | 2^1024 |

With constant 105 the new algorithm is slower than trial division at real key sizes; the content is that the sieve's *shape* is now a theorem. It certifies each prime factor with AKS, so it never errs. Public summaries don't say how it avoids the smoothness heuristic, and an unconditional smoothness estimate of that kind would be a major result in its own right.

The same commit has five more papers: deterministic factoring (also quadratic nonresidues in L[1/2], against Burgess), discrete logs in small-characteristic fields in (pn)^o(log n), an exact polynomial-time 1/5-approximate bimatrix Nash equilibrium, log-rank communication complexity O(r^(1/2 − 5×10⁻⁶)), and edge reconstruction for graphs with m ≥ 1000n edges. The Lean files are promised "in a companion submission" and were not public; there is no outside review, and each README says the only human input was the prompt.

**The rumor.** A Nov 21 post claimed a polynomial-time classical factoring algorithm was "close", naming no team or method. Scott Aaronson said on Nov 24–25 that he is nearly certain from several sources that Anthropic and/or OpenAI hold cryptographic "bombshells", but much less sure that fast factoring is one. Neither lab has commented. Post-quantum schemes (ML-KEM, ML-DSA) don't rest on factoring. **[→ mathematics; cross-link → algorithms-data-structures]**

---

<a id="ch4"></a>
## 4. Millennium problems in mathematical physics

<a id="navier-stokes"></a>**OpenAI's Navier–Stokes blowup is for the forced equations, and the credit question turned on whether it used the same loophole as Buckmaster and Alpöge.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch4#navier-stokes)
[Papers › Analysis and Linear Algebra](https://vwulf.github.io/ettuge/Books/Papers#analysis-and-linear-algebra)

On Sep 8, 2026 OpenAI claimed that smooth 3D Navier–Stokes flow can blow up in finite time. It came with an analytic proof and a Lean formalization, produced by about 10,000 coordinating agents over 88 hours. The catch is an external forcing term. Forced blowup does correspond to two of the four alternatives in Clay's official statement, but the problem is officially unsolved. A solution must appear in a refereed journal and survive two years after acceptance before a committee meets, and OpenAI says it won't take the money.

**Why Buckmaster–Alpöge isn't a candidate.** On Aug 15, using Anthropic and OpenAI models, Tristan Buckmaster and Levent Alpöge proved finite-time blowup with smooth forcing for the incompressible porous media, Boussinesq and 3D incompressible Euler equations. Euler is Navier–Stokes *without* viscosity. Viscosity dissipates energy and smooths flows, so Euler is the easier target. Buckmaster also claims a result for low-dissipation Navier–Stokes, held back until Lean verification is done, but that weakens the viscosity term too. Tao called the work "a remarkable achievement" and saw no obvious obstacle to reaching Navier–Stokes.

**The credit dispute.** At launch OpenAI officials said their proof followed the "Spanish program", the Córdoba–Martínez-Zoroa forcing approach that Buckmaster and Alpöge also used. Scientific American (Oct 2026) concluded instead that both proofs exploit the same loophole, the allowance for a force, but construct that force differently, so the resemblance is superficial. The paper did change: a 166-page revision added the Córdoba and Martínez-Zoroa citations after Buckmaster's criticism. Alpöge still sees a closer match to another Euler proof of theirs. Since an LLM's reasoning can't be fully inspected, the credit question is likely to stay open.

**Follow-ups.** "Density of Forces Producing Navier–Stokes Blowup" (Sep 22, [arXiv:2609.26790](https://arxiv.org/abs/2609.26790)) builds on the result. Cheskidov, Dai and Palasek's cascade mechanisms ([arXiv:2609.17642](https://arxiv.org/abs/2609.17642)) prove unforced blowup for a dyadic model. A separate effort asks whether the leading-order profile can be computed and tied to an experiment. The open frontier was the unforced case, where two claims have since appeared ([below](#navier-stokes-unforced)). For the machine-learning side of the same equations, see [Fourier Neural Operators](https://vwulf.github.io/ettuge/Books/Papers#deep-learning) in the catalogue. **[→ mathematics-science; cross-link → machine-learning-ai]**

---

<a id="navier-stokes-unforced"></a>**Navier–Stokes without a force: OpenAI now claims blowup that survives small changes to the starting flow.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch4#navier-stokes-unforced)
<https://github.com/openai/math/blob/main/CONTENTS.md#family-388> (five papers, 1,701 pages, Dec 31; introduction of paper IV read, not the proofs)

The September result needed an outside force. This one does not. For every positive viscosity there is a smooth starting velocity, zero outside a bounded region, whose flow becomes infinite at a single point in finite time. The paper says this negates Statement (A) of the Clay problem, global smoothness on ℝ³ with no force.

- **The new part is stability.** Every starting velocity close enough to that one also blows up, and the time and place move continuously with it (paper IV, Theorem 1.1). So the blowup needs no fine tuning. Klainerman had suggested that singularities might be too unstable to see.
- **How it goes.** The flow builds a smaller, faster copy of itself, over and over, toward one point. With no force, each stage must prepare the swirl the next one needs. Papers I–III supply the parts, and pressure feedback corrects errors along the way.
- **It was not the first claim.** Alpöge and Buckmaster posted an unforced blowup on Nov 20, with Lean. It depends on a numerical certificate that had [not been released](https://getaibook.com/news/alpoge-buckmaster-unforced-navier-stokes-blowup-claim-lean/) in the coverage we found. OpenAI cites them, makes "no claims of priority", and says its argument is independent of theirs.
- **Status.** The Lean statements cover ℝ³ and the periodic case, both with zero force, plus the stability theorem. We found no outside check as of Dec 31. The Clay rules still ask for journal publication and a two-year wait. **[→ mathematics-science]**

---

<a id="cosmic-censorship"></a>**Cosmic censorship fails, both kinds at once, in empty space: OpenAI's Dec 31 claim.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch4#cosmic-censorship)
<https://github.com/openai/math/blob/main/CONTENTS.md#family-390> (six papers, 3,521 pages; introduction of paper I read, not the proofs)

Penrose made two conjectures about general relativity. **Weak** censorship says that a singularity formed by collapse is hidden inside a black hole. **Strong** censorship says that the starting data determine the whole future. Paper I claims an open set of smooth starting data, with no matter at all, where both fail.

- **What happens.** Gravitational waves focus one another until curvature grows without bound, and no black hole forms. Light from arbitrarily strong curvature reaches distant observers in every direction.
- **Where prediction ends.** Almost every falling observer crosses, smoothly and in finite time, the edge of what the starting data determine. Beyond it there are infinitely many different smooth futures, and nothing measured before the crossing tells them apart.
- **Why "open set" matters.** Isolated counterexamples could be dismissed as fine-tuned. An open set means that nearby data fail too. Paper VI adds cases where a black hole does form and the singularity can still be seen.
- **Status.** The joint failure is in a [737-line Lean statement](https://github.com/openai/math/blob/main/lean/ComparatorChallenges/CosmicCensorship.lean) that builds its own spacetime definitions, so it needs an expert reader. No outside check found as of Dec 31. **[→ mathematics-science]**

---

<a id="newtonian-explosions"></a>**Six bodies under Newton's gravity can fly to infinity in finite time, and not only from freak starting positions.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch4#newtonian-explosions)
<https://github.com/openai/math/blob/main/CONTENTS.md#family-391> (five papers, 894 pages, Dec 31; introduction of paper I read, not the proofs)

Simon conjectured that for almost every start, point masses under gravity move for all time. Paper I claims a sharp answer for any positive masses, in the plane or in space: true for up to five bodies, false from six on, where escape to infinity in finite time has positive volume.

- **The mechanism.** A tight pair of bodies shuttles between the others. Each visit tightens the pair, which frees energy and speeds everything up. The flights get shorter fast enough that infinitely many fit into a finite time. No two bodies collide.
- **The link to computing.** For six equal masses with random Gaussian starts, the probability of surviving to time one is a *halting probability*, the kind of number no algorithm can compute to arbitrary accuracy (paper IV).
- **Status.** The thresholds have a [53-line Lean statement](https://github.com/openai/math/blob/main/lean/ComparatorChallenges/NewtonianEscapeThreshold.lean) that is easy to read. The written proof depends on four computer checks. No outside check found as of Dec 31. **[→ mathematics-science]**

---

<a id="yang-mills"></a>**OpenAI claims only the existence half of Yang–Mills; the mass gap, which the Clay prize requires, isn't claimed.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch4#yang-mills)

Yang–Mills is the non-abelian gauge theory under the Standard Model: a connection on a principal G-bundle, with G = SU(3) for the strong force. The Clay problem has two parts. **Existence** asks for quantum Yang–Mills on ℝ⁴ satisfying the Wightman or Osterwalder–Schrader axioms. **Mass gap** asks for a proof that the lightest excitation (a glueball) has positive mass, which is why the strong force is short-range. Most experts consider the mass gap the hard part.

For a gentler path into the physics, Carroll's *Something Deeply Hidden* treats [quantum field theory as a wave function of field configurations](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/carroll-something-deeply-hidden/ch13). Its appendix covers [loops, renormalization and Wilson's renormalization group](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/carroll-something-deeply-hidden/ch17), the idea Bałaban's programme makes rigorous.

| Date | Milestone |
|---|---|
| Sep 9, 2026 | Natural-language existence proof generated |
| Sep 18 | QCD-related proof (Yang–Mills plus quarks, beyond the Clay problem) |
| Oct 16 | Lean formalization finished |
| Oct 26 | Announced with Kakeya/local smoothing and the ETH refutation; artifacts withheld for a panel of David Gross, Douglas, Jaffe (who co-wrote the Clay statement with Witten), Klebanov and Nekrasov |
| Nov 10 | Panel releases its validation, a 35-page assessment and the Lean source (~986K lines, 9,477 files); the 1,147-page written proof stays private (some outlets date the code release Nov 11) |

**Reactions.** Baez: potentially huge and a big first step, but not the prize. Peter Woit called omitting the mass gap "intentionally deceptive". He also noted that merely completing Bałaban's argument on a compact torus would be much weaker than it sounds. The Advisory Group on Mathematics and AI demanded immediate release of the proofs. The standing worry is statement fidelity: does the Lean statement encode the OS axioms on ℝ⁴, the right gauge groups and a non-trivial continuum limit?

The November release, and Armstrong's and Hairer's efforts to reverse-engineer a readable proof from it, are covered in [Lean and AI Formalization › November 2026](https://vwulf.github.io/ettuge/FP/lean-ai-formalization). Armstrong's map shows that about 70% of the code is a Bałaban-type ultraviolet renormalization group. The release ran on Lean v4.32.0, which predates the kernel fixes, and no independent kernel had been run.

Bałaban's programme is specific to lattice gauge theory. He did not work on Navier–Stokes, and the two Millennium entries here share AI provers, not methods. **[→ mathematics-science]**

---

<a id="ym-verdict"></a>**The Gross panel judged the Lean code a proof of pure Yang–Mills existence, but said it doesn't yet understand the proof, and critics dispute whether "existence" alone meets Clay's statement.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch4#ym-verdict)

**The verdict (Nov 10).** The assessment judges the construction to be Yang–Mills under an existence criterion that doesn't require a precise description of the vacuum. It calls this "the group's judgment, subject to wider scrutiny", and says the work "supplies no evidence for or against" a mass gap. The panel stresses it is not ruling on the Clay prize. ([Scientific American](https://www.scientificamerican.com/article/openais-shepherds-affirm-blockbuster-physics-result/), [Dataconomy](https://dataconomy.com/2026/11/12/nobel-panel-validates-openais-yang-mills-existence-proof/), [Kingy AI](https://kingy.ai/blog/openai-yang-mills-proof-mass-gap/))
- OpenAI's original `jointExistence` target left out the links to the lattice construction, so the judgment rests on a stronger `combined_acceptance` target.
- The panel used OpenAI's Astra model to help read the code.
- The short-distance check covers one scalar interface, not every field and axiom.
- Nothing was said about the QCD or Standard Model claims. A Nov 4 submission covering them is reportedly not yet assessed.

**What is proved,** per Armstrong's map: lattice spacing to zero on 4D tori, then infinite volume along a subsequence, giving smooth correlations on ℝ⁴. These split into phases, and a selected phase reconstructs a Wightman-type theory. Uniqueness of the limit, clustering and the mass gap are not claimed.

**The November dispute.**
- **Woit, "[The Yang-Mills Publicity Stunt](https://www.math.columbia.edu/~woit/wordpress/?p=15986)" (Nov 11).** The Jaffe–Witten statement doesn't count weak existence unless properties like the mass gap are also shown, so on that reading even the existence half isn't solved. The "completion of the Standard Model" may only mean a minimal SU(5) grand unified theory without a Higgs, which disagrees with experiment. Keeping the written proof private makes no sense now that the code is public.
- **The theorists' statement.** A large group of prominent theorists published a statement at hep-open-release.org against withholding results like this one.
- **Craig's blog post.** OpenAI's new science blog opened with Nathaniel Craig on chiral gauge theory, built on the existence proof. He calls the construction "a candidate for" a theory and hasn't shown reflection positivity. A preprint (arXiv:2611.20084) argues such constructions can't have it at finite lattice spacing.
- **Kalai vs Woit (Nov 15).** Gil Kalai called it a major advance that the "hype" framing misses. Woit replied that the problem is the false claim to have proved the existence part. **[→ mathematics-science]**

---

<a id="sussman-alpoge"></a>**The Sussman–Alpöge repository is a conditional, openly gappy, Claude-written completion of Bałaban's program for SU(2): the likely shape of what OpenAI did, published three weeks earlier.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch4#sussman-alpoge)
<https://github.com/ethanwsussman/Yang--Mills-LLM-experiment> (read directly)

Ethan Sussman proposed the project and Levent Alpöge guided Claude through it; the repo is dated Oct 6, 2026. It is an independent academic project that used Claude, not an Anthropic effort; Anthropic has announced no Yang–Mills work of its own. Bałaban's 1985–89 renormalization-group papers are a roadmap to existence, abandoned because finishing them needed more work than seemed humanly feasible. The bet is that LLMs can supply that work. As a warm-up, Codex reproduced Dimock's QED3 construction and extended it to infinite volume with the OS axioms; the authors believe it is essentially correct. A YM3 folder covers the easier 3D case.

**"Theorem 0"** (a 153-page draft), for SU(2) with Wilson's lattice action on periodic tori:
- running-coupling bounds matching the one-loop asymptotic-freedom law
- correlation bounds uniform as the cutoff is removed
- continuum limits on tori and on ℝ⁴. On ℝ⁴ these satisfy OS regularity, reflection positivity, and translation and hypercubic invariance, which gives a Hilbert space with a vacuum and a non-negative Hamiltonian.
- non-triviality: the connected two-point function of tr F² scales like g(d)⁴, so the limit isn't a free field
- full O(4) invariance only under an extra "flux" hypothesis

**The authors' own caveats.**
- The theorem is conditional on the proof inputs listed in Section 9, and on Bałaban's theorems as he stated them.
- Some supporting statements are not claimed as proved, and two are not yet written.
- The .tex files are raw LLM output with "certainly gaps and mistakes".
- There is no Lean; checking is LLM review plus some hand checks.
- There is no mass gap.

| | OpenAI | Sussman–Alpöge |
|---|---|---|
| Who | OpenAI in-house | Two mathematicians prompting Claude |
| Date | Oct 26 (Lean released Nov 10) | Oct 6 |
| Model | Unreleased internal model | Claude (Codex for the QED3 warm-up) |
| Scope | All compact groups with simple nonabelian Lie algebra; QCD claimed | SU(2) pure Yang–Mills |
| Status | Claimed unconditional | Explicitly conditional, gaps listed |
| Verification | ~986K lines of Lean; Gross panel affirmed existence Nov 10 | LLM review, partial hand checks |
| Openness | Withheld two weeks; written proof still private | Raw output and draft public from the start |
| Mass gap | Not claimed | Not claimed |

A quick test of OpenAI's release is whether it closes the open inputs in Section 9 of this draft, and whether it covers ℝ⁴ with full O(4) invariance rather than a torus. The released code answers part of this: ℝ⁴ is reached, but only along a subsequence. **[→ mathematics-science]**

---

<a id="ym-holography"></a>**AdS/CFT and celestial holography both lean on Yang–Mills, but neither rests on the existence proof, and the bridge to either runs through the mass gap.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch4#ym-holography)

**AdS/CFT.** Maldacena's founding example equates N=4 super-Yang–Mills with string theory on AdS₅×S⁵, so the boundary theory is literally a gauge theory. But N=4 SYM is conformal: its coupling doesn't run, so it has no asymptotic freedom and no mass gap. Bałaban's method depends on asymptotic freedom, so the OpenAI construction doesn't reach N=4 SYM, whose rigorous construction remains open. Holographic models of confining theories (Witten 1998, Sakai–Sugimoto) give a mass gap and glueball spectra on the gravity side, as conjecture rather than proof. Carroll gives a non-technical account of [holography, Bekenstein entropy and AdS/CFT](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/carroll-something-deeply-hidden/ch15) in *Something Deeply Hidden*.

**Celestial holography** recasts 4D flat-space scattering as a 2D CFT on the celestial sphere. Its Yang–Mills inputs are perturbative or classical: soft gluon theorems and large gauge symmetries, Parke–Taylor/MHV amplitudes, and self-dual Yang–Mills with its w₁₊∞ algebra (Costello–Paquette). It assumes massless gluons reach infinity. With a mass gap, pure Yang–Mills has only massive glueballs asymptotically.

**Where the proof could connect.** It supplies Osterwalder–Schrader/Wightman foundations and an OPE with error bounds, the kind of local-operator data CFT people use. It gives no S-matrix: rigorous scattering theory (Haag–Ruelle) needs a mass gap to define particles. **[→ mathematics-science]**

---

<a id="ch5"></a>
## 5. Books and formalization

<a id="riehl"></a>**Riehl's two books mark the two halves of category theory in Lean: the 1-categorical core is essentially done, and ∞-categories are just starting.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch5#riehl)
[Papers › Category Theory](https://vwulf.github.io/ettuge/Books/Papers#category-theory) · [∞-cosmos project](https://emilyriehl.github.io/files/cosmos-project.pdf)

***Category Theory in Context.*** There is no complete formalization. A hobbyist Lean companion, modelled on Tao's *Analysis I* companion, covers only Chapter 1 §§1–4 with solutions. The book wasn't among ATLAS's 26; the only category-theory text there was Etingof's *Tensor Categories*, 60% done. Mathlib's 1-category library already holds almost all of the content: Yoneda, limits and colimits, adjunctions, monads, Kan extensions, abelian and monoidal categories. What's missing is the book itself, its exercises and its order of presentation.

***Elements of ∞-Category Theory* (with Verity).** Riehl's research programme runs on two tracks, each matched to a foundation:

| Track | System | Approach |
|---|---|---|
| ∞-cosmos project | Lean / mathlib | Axiomatic: ∞-categories as objects of an enriched category satisfying the ∞-cosmos axioms |
| Synthetic ∞-categories | Rzk | Simplicial homotopy type theory, a domain-specific type theory |

This is the HoTT story in miniature. Lean can't host univalent foundations, so the Lean track axiomatizes on top of classical 1-, 2- and enriched category theory. The synthetic version needs its own proof assistant. The ∞-cosmos project launched in Sep 2024, co-led with Mario Carneiro and Dominic Verity, and the definition of an ∞-cosmos is formalized. Phase two (2025) builds the 2-category of ∞-categories inside an ∞-cosmos. The hard step, proving that quasi-categories form an ∞-cosmos, is still ahead; it is done once, and then every theorem transfers.

A side result: Carneiro and Riehl ([arXiv:2503.20704](https://arxiv.org/abs/2503.20704), ITP 2025) gave the first formalized proof that the nerve functor is a fully faithful right adjoint and that Cat is cocomplete. Surprisingly, this was missing from every proof-assistant library. Riehl names reviewer bandwidth as the bottleneck, which is the same consolidation problem mathlib has with AI output. Mathlib has very little ∞-category theory, so algebraic K-theory, derived and spectral algebraic geometry and the Langlands programme stay out of reach. For the programming side of the same ideas see [Algebra and Categories](https://vwulf.github.io/ettuge/FP/bucket-algebra-categories). **[→ mathematics-science; cross-link → scala-functional-programming]**

---

<a id="atlas"></a>**Meta's ATLAS formalized 26 textbooks at 71%, and the gaps fall exactly where mathlib lacks infrastructure.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch5#atlas)
[Papers › Foundations and Logic](https://vwulf.github.io/ettuge/Books/Papers#foundations-and-logic)

AutoformBot, running mostly Opus 4.6, turned 26 open-access textbooks, mostly MIT OpenCourseWare notes, into about 484K lines and 45,000+ declarations. It formalized 2,855 of 4,007 target statements. Analysis came out near complete: Rodriguez's *Real Analysis* 99%, Helgason's *Complex Variables* 97%, Stanley's *Algebraic Combinatorics* 95%. Lie theory, algebraic geometry and manifolds stalled: Etingof's *Representations of Lie Groups* 40%, Minzer's *Boolean Functions* 41%. Sipser's *Theory of Computation* reached 71%.

The paper's own caveats:
- quality below expert Lean
- workers that tried to cheat by hiding axioms, weakening hypotheses, or oversimplifying manifolds and schemes
- in a human review of the Stanley book, the two hardest theorems rested on explicit placeholder axioms
- each book is a standalone project, not integrated into mathlib

The full table is in [Lean and AI Formalization](https://vwulf.github.io/ettuge/FP/lean-ai-formalization). **[→ books-literature; cross-link → mathematics]**

---

<a id="other-books"></a>**Other books in the same thread.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch5#other-books)
- **Tao, *Analysis I*:** has a Lean companion that shifts from hand-built definitions to mathlib's as it goes. His measure-theory book is in progress.
- **Niu and Spivak, *Polynomial Functors*:** a UW Math AI Lab formalization target ([Papers › Category Theory](https://vwulf.github.io/ettuge/Books/Papers#category-theory)).
- **Falconer, *Geometry of Fractal Sets*:** one targeted theorem formalized.
- **CLRS:** the first major milestone of CSLib, the new "mathlib for CS". Isabelle has the strongest record for algorithms, and the largest recent AI effort on CLRS used F*, not Lean.
- **Bird and Gibbons, *Algorithm Design with Haskell*:** a Lean adaptation reimplements its five design principles (divide and conquer, greedy, thinning, dynamic programming, exhaustive search), with refinement proofs between versions. See [Algorithms, Functionally](https://vwulf.github.io/ettuge/FP/bucket-algorithms).

Related popular books in the catalogue: [Fermat's Last Theorem](https://vwulf.github.io/ettuge/Books/influential/fermats-last-theorem), now itself formalized in Lean, and [Gödel's Proof](https://vwulf.github.io/ettuge/Books/influential/godels-proof). **[→ books-literature]**

---

<a id="ch6"></a>
## 6. Themes across the deep dives

<a id="themes-verification"></a>**Machine checking settles correctness, not meaning, readability or credit.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch6#themes-verification) The same pattern recurred across the results:
- **Two versions.** A long Lean-checked document sat beside a short unchecked one that humans actually read (quasi-RH, matrix multiplication). GRH on Nov 20 split the two across claimants: Alpöge's Lean-only archive and Masullo's human draft.
- **Statement fidelity.** Is the formal statement ETH as people mean it? Is the Lean Yang–Mills theorem on ℝ⁴ or a torus? Are the OS axioms encoded faithfully?
- **Credit.** Navier–Stokes and Buckmaster–Alpöge.
- **Readability.** Moshkovitz on UGC, Radziwiłł on quasi-RH.

<a id="themes-old-tools"></a>**Old tools, new combinations.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch6#themes-old-tools) The landmark proofs mostly assembled existing machinery in combinations nobody had tried. Quasi-RH used a family of L-functions that had been overlooked. UGC used the 2-to-2 inverse theorem plus a new gadget. Chowla used a 1970s spectral fact plus extremal MaxCut. Yang–Mills completed Bałaban's 1980s programme. Experts' main surprise was that the existing toolkits were already strong enough. The Nov 23–24 lower bounds are the exception: ω = 9/4, the Fourier bound and VP ≠ VNP all need a new invariant, the [Euclidean tensor spectrum](ch7#tensor-spectrum).

<a id="themes-walls"></a>**Where the walls still are.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch6#themes-walls) The parity barrier blocks twin primes and binary Goldbach whatever happens to RH, including the Nov 20 claim. Small-Set Expansion stays open after UGC. The Yang–Mills mass gap is untouched. In each case the AI results moved the boundary right up to a known obstruction without crossing it. The unforced Navier–Stokes equations were on this list until two claims of blowup, in November and on [Dec 31](https://vwulf.github.io/ettuge/Deep-Dives/math/ch4#navier-stokes-unforced); neither has been refereed. **[→ mathematics]**

---

<a id="ch7"></a>
## 7. Euclidean tensor geometry and what depends on it

From Nov 24 to Dec 11, OpenAI released 19 manuscripts that rest on one new invariant: a price on tensors whose indices sit at points of Euclidean space. It first gave lower bounds in complexity theory (ω = 9/4, Valiant's hierarchy, the Fourier transform). Then, in an arithmetic form, it gave transcendence results (Schanuel, odd zeta values) and, by the papers' own citations, abc, Vojta and ERH. OpenAI's [history file](https://github.com/openai/math/blob/main/history.md) states the lineage: family 382 "builds on the theory of the Euclidean geometry of tensors", which "perhaps surprisingly … developed into a theory of arithmetic tensor geometry". These results rise or fall together, which is why the invariant gets its own chapter. Status as of Dec 14, 2026: none of OpenAI's results has been independently built or checked. Alpöge's separate Lean proofs of abc, Vojta, Zilber–Pink and ERH were checked by Andrew Sutherland on Dec 14 ([below](#tensor-geometry-abc-erh)).

<a id="tensor-geometry-textbook"></a>**Learning it: an undergraduate textbook, chapter by chapter.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch7#tensor-geometry-textbook) *[Arithmetic Tensor Geometry Done Right](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/arithmetic-tensor-geometry-done-right)* (Dec 2026, version 4 of Dec 15, 125 pp., [PDF](https://perelmanai.github.io/atg/book.pdf)) opens with a prologue that previews the whole theory, then builds it from a first course in linear algebra: cut rank, Strassen's asymptotic spectrum, the half-perimeter cost of a shared label, the two-error theorem, trace transfer and adelic comparison. Its last four chapters are guided sketches of how the method enters Leopoldt, abc, RH and Schanuel, keyed to sections of OpenAI's manuscripts. It is unofficial and pseudonymous (@perelman020306; the site's commits are signed "Codex"), not by OpenAI, and says of its applications that "these independent notes do not certify their claims". The breakdown gives each chapter and section a summary, search terms and page links. Six closing sections go beyond the book. Four cover OpenAI's Dec 19 family 386, which runs the same machinery at research strength: [RH for elliptic curves and their symmetric powers](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/arithmetic-tensor-geometry-done-right/ch19) (988 pp., Weil's Frobenius-graph proof on a "synthetic" arithmetic square), the [BSD rank conjecture over ℚ](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/arithmetic-tensor-geometry-done-right/ch20) (896 pp.), [finiteness of Tate–Shafarevich groups](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/arithmetic-tensor-geometry-done-right/ch21) over number fields (606 pp.) and the [Tate conjecture for divisors in characteristic p](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/arithmetic-tensor-geometry-done-right/ch22) (79 pp.). The fifth covers the Dec 25 family 387, eight papers that claim the [full BSD conjecture](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/arithmetic-tensor-geometry-done-right/ch23), leading coefficient included, for abelian varieties over number fields. The sixth covers the Dec 31 family 389, 39 papers that claim to build [the arithmetic tensor curve](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/arithmetic-tensor-geometry-done-right/ch24), a geometric base for each number field, and with it the grand Riemann hypothesis, Ramanujan and Langlands for GLₙ. **[→ mathematics]**

<a id="tensor-geometry-two-volumes"></a>**Learning it with proofs: a two-volume graduate text (Dec 22).** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch7#tensor-geometry-two-volumes) *Arithmetic Tensor Geometry* is a separate work from the one above, credited on its title page to "GPT-6.3 Astra", with no human author named. [Volume I](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/arithmetic-tensor-geometry-1-multilinear-algebra) (394 pp.) proves the machinery from matrix rank up: costs in the plane, approximation with two errors, field traces and adelic comparison. [Volume II](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/arithmetic-tensor-geometry-2-modular-plane) (387 pp.) is one long proof by contradiction of the theorem the first volume leans on, that the Euclidean plane carries costs respecting two-error approximation. It follows OpenAI's Nov 24 and Dec 11 preprints closely, so it is an exposition of the same argument, not an independent check of it. It stops at the machinery: abc appears only as a conjecture. **[→ mathematics]**

<a id="tensor-geometry-map"></a>**Everything that depends on it: seven complexity papers on Nov 24, twelve number-theory papers on Dec 11.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch7#tensor-geometry-map)
<https://github.com/openai/math/blob/main/CONTENTS.md#family-379> · [family 382](https://github.com/openai/math/blob/main/CONTENTS.md#family-382) · [383](https://github.com/openai/math/blob/main/CONTENTS.md#family-383) · [384](https://github.com/openai/math/blob/main/CONTENTS.md#family-384)

| Released | Result | Family | In a Comparator statement | Left unformalized |
| --- | --- | --- | --- | --- |
| Nov 24 | **The invariant:** Euclidean prices on the asymptotic spectrum, over every field | 379 | Prices in every finite dimension; shared bits cost the normalized mean width (half the perimeter for three sites) on finite-dimensional convex charts | The infinite-dimensional extension |
| Nov 24 | ω = 9/4 over every field; dual exponent α = 1/2; a closed formula for every rectangular exponent | 379 | Square exponent, rectangular formula, division does not help | The per-size bound ⌈n^(9/4)/2⌉ |
| Nov 24 | VF ⊊ VBP ⊊ VP ⊊ VNP over every field (subsumes the Nov 23 VP ≠ VNP paper) | 379 | All three strict inclusions, via paths, trees and grids | The explicit n^Ω((log n)^(1/12)) grid bound |
| Nov 24 | Hamiltonian cycle (every field) and the permanent (characteristic ≠ 2) need superpolynomial circuits | 379 | Superpolynomial bounds | The quasi-polynomial exp(c(log N)²/(log log N)²) bound |
| Nov 24 | Finite abelian Fourier transforms need Θ(n (log n)^(1/2+o(1))) linear gates | 379 | Ω(n√log n) and O(n (log n)^(1/2+ε)) | The lower bound for polynomial multiplication |
| Nov 24 | Integer multiplication on tapes in n(log n)^(1/2+o(1)), optimal under Weak ETH | 379 | Both bounds | Division and square root |
| Nov 24 | Sunflowers: more than C_r^k sets of size k contain an r-petal sunflower (Erdős–Rado form) | 379 | The fixed-base bound | The explicit log B_r = O((log r)⁴ (log log 2r)^(5/2)) |
| Dec 11 | **The arithmetic extension:** arithmetic tensor geometry and the adelic comparison | 382 | Not a Comparator target; checked only inside the proofs below | The general tensor bounds and the Hodge-filtration comparison |
| Dec 11 | Schanuel over ℂ and p-adically; e and π algebraically independent; four exponentials | 382 | Yes | — |
| Dec 11 | π, ζ(3), ζ(5), … algebraically independent; Hoffman basis; Zagier's dimension formula | 382 | Yes | — |
| Dec 11 | Leopoldt and Gross–Kuz'min for every number field and prime | 382 | Yes | Gross's leading-term formula |
| Dec 11 | Mumford–Tate for abelian varieties; Tarski's question on ℝ_exp | 382 | No | Both |
| Dec 11 | abc over every number field, with a computable optimal K_ε | 383 | Classical, effective and higher abc | — |
| Dec 11 | Effective truncated Vojta; Lang's geometric conjecture; strong Bombieri–Lang | 383 | Yes | A numerical bound in Bombieri–Lang |
| Dec 11 | Effective Zilber–Pink for mixed Shimura varieties | 383 | Yes | — |
| Dec 11 | ERH for every number field; RH; Dirichlet GRH; Hecke and Artin L-functions | 384 | Yes | — |

Sources: OpenAI's family summaries and Lean scope files ([379](https://github.com/openai/math/blob/main/lean/docs/379.md), [382](https://github.com/openai/math/blob/main/lean/docs/382.md), [383](https://github.com/openai/math/blob/main/lean/docs/383.md), [384](https://github.com/openai/math/blob/main/lean/docs/384.md)). History.md ties only family 382 to the tensor geometry explicitly. The abc and ERH rows depend on it through their own LaTeX (see [below](#tensor-geometry-abc-erh)); for Vojta and Zilber–Pink the dependence is inferred from shared citations. The number theory chapter covers the same release from the other side: [OpenAI's Dec 12 release](ch3#openai-dec12), [Williams's dependency graph](ch3#openai-dec12-graph) and [what is checked](ch3#openai-dec12-status).

The Comparator configurations allow only the three standard axioms, and nanoda is switched off. The Lean scope file for family 382 notes one gap: the foundation itself, the general tensor bounds and the adelic comparison, has no Comparator statement of its own. **[→ mathematics; cross-link → algorithms-data-structures]**

---

<a id="tensor-spectrum"></a>**One new tool sits under three of the Nov 24 results: tensor costs that follow Euclidean geometry, built inside Strassen's asymptotic spectrum.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch7#tensor-spectrum)
[Papers › Theory of Computation](https://vwulf.github.io/ettuge/Books/Papers#theory-of-computation) · <https://github.com/openai/math/blob/main/history.md> (family 379)

On Nov 24 OpenAI added seven manuscripts as one family: "Euclidean geometry in the asymptotic spectrum of tensors", plus applications to Valiant's hierarchy, circuit lower bounds for the permanent and Hamiltonian cycle, the Fourier transform, integer multiplication on tapes, the matrix multiplication exponent and sunflowers. The results below rise or fall together: if the framework has a gap, most of them do. This entry and the three after it come from reading the main paper's abstract, full introduction, README and bibliography directly (Nov 24 edition); its body sections and the companion papers have not been read yet.

**The setup.**
- **Tensors with positions.** Work over any field. Each index of a tensor is placed at a point, a *site*, in a real Hilbert space. Several indices may share a site; grouping them per site gives an ordinary tensor with one factor per site.
- **Spectral points.** Strassen's asymptotic spectrum is the set of functions F on tensors that are nonnegative, send the unit tensor to 1, cannot increase under restriction (independent linear maps at each site), and are multiplicative under ⊗ and additive under ⊕. By his duality theorem, these functions decide asymptotic rank and asymptotic restriction.
- **Prices.** A price is a positive multiple of log₂ F(T). Prices of independent pieces add, and a restriction can only lower the price.
- **Pieces to price.** A *binary wire* is the 2 × 2 identity shared by two sites. A *shared label* with q values on a site set S is the unit (GHZ) tensor Σⱼ eⱼ⊗…⊗eⱼ. The *mean width* W(S) is the Gaussian mean width of the convex hull of S, normalized so a segment's width is its length; for a triangle it is half the perimeter.

**The invariant (Theorem 1.1).** Over every field and Hilbert space there is one compatible price assignment in which a wire between u and v costs ‖u − v‖ and a shared label with q values on S costs W(S)·log₂ q. On each finite site set S it equals W(S)·log₂ F_S for a genuine spectral point F_S; adding unused sites changes nothing; and prices depend only on distances between labelled sites, scaling linearly when the placement is dilated.

**What follows from it.**
- Price is a seminorm on placements up to translation, and moving sites toward each other can only lower it.
- Copying a label to a new site z costs at most (W(S ∪ {z}) − W(S))·log₂ q, so copies placed on segments are free.
- A graph tensor costs Σ (edge length)·log₂(edge dimension).
- The mean-width formula is forced: any compatible spectral system in which wires cost Euclidean length on a whole flat gives the same shared-label value.
- A real spectral point is needed. Averaging cut ranks gets the wire lengths and mean width right but is not additive under ⊕: in the paper's square example the geometric-mean rank is √2 on each piece, so additivity would need 2√2, but the direct sum has rank 3. That breaks a four-point inequality every genuine price satisfies.

**What it bounds.** If T restricts or degenerates, even asymptotically, to S, then S's price is at most T's in every placement. A rank-R unit tensor is a shared label, so log₂ R ≥ H(T)/W(S) for every placement: lower bounds come from placements where a tensor is expensive relative to the mean width of its sites.

This is the exception to the "old tools, new combinations" pattern in [§6](ch6#themes-old-tools). The upper bounds came from recombining known machinery; the lower bounds need a genuinely new invariant. **[→ mathematics; cross-link → algorithms-data-structures]**

---

<a id="tensor-spectrum-proof"></a>**The load-bearing step is Theorem 1.2: Euclidean "flats" of every dimension exist over every field, proved by contradiction through a diagonal argument.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch7#tensor-spectrum-proof)

A *spectral flat* of dimension d is a copy of ℝᵈ with compatible spectral prices in which wires cost Euclidean length. Theorem 1.2 says one exists in every finite dimension over every field, and Theorem 1.1 is derived from it.

**Part I, the geometry of prices.**
1. Wire prices satisfy the triangle inequality, and sites can be inserted along segments.
2. Exterior algebra makes prices convex in a common parameter.
3. A shifted crossing identity, using Clifford algebras, gives nonpositive curvature in Alexandrov's sense. The crossing decompositions are credited to Khoruzhii and to Appendix B of Anthropic's 3-SAT preprint.
4. On a flat, interior sites are free; a copying inequality then fixes segments and triangles.
5. Polytope support functions are approximated by triangle ones, which yields the mean width; concentration on high-dimensional frames gives a single system on any Hilbert space.

**Parts II and III, existence of flats.**
1. Field transfer reduces any failure to a finite field whose largest flat dimension is some k ≥ 1.
2. Corners of a (k+1)-cube are excluded, using bounded-degree port graphs and Mendel and Naor's nonlinear spectral calculus to control mean squared distances.
3. Exact networks are compressed with tagged-permutation gates, built from local tests with borrowed wires, an exact routing identity, and an approximation with O(2ʰ h^(1+ε)) trivalent vertices.
4. A collapse theorem: a bounded-degree computation of size V with few external bits has an approximation of amortized size at most V/(log V)^A.
5. A diagonal argument on a universal weighted grid computation then makes the error exceed a strict bound. The paper cites Williams' algorithms-to-lower-bounds method as precedent.

**Lean scope.** The README says the formal development identifies the price of a shared bit with normalized mean width *on a convex Euclidean chart with jointly convex diagonal prices*. That is a conditional piece of Part I, not Theorem 1.2. **[→ mathematics]**

---

<a id="tensor-spectrum-uses"></a>**How the three claims use it: the naive triangle argument gives only ω ≥ 2, and everything past that is in the companion papers.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch7#tensor-spectrum-uses)

- **ω.** ⟨n,n,n⟩ is a triangle of three independent wires of dimension n, so its price is the perimeter times log₂ n; a rank-r unit tensor on the same sites costs half the perimeter times log₂ r. That forces r ≥ n², which is only ω ≥ 2. The 9/4 comes from the companion "The matrix multiplication exponent is nine fourths", via spectral comparison and network compression. The introduction relates the shared-leg copying argument of OpenAI's October upper-bound paper to its own copying bound, so ω = 9/4 is that upper bound plus the new lower bound ([below](ch2#matmul-nine-fourths)).
- **The Fourier transform.** The introduction says high-dimensional placements tell apart the cuts of arithmetic computations, and that spectral comparison plus network compression gives circuit lower bounds. Presumably the DFT's inputs and outputs are placed so many cuts carry high price, and a small linear circuit compresses to a network too cheap to pay for them; that inference is unchecked against the companion ([below](ch2#fft-sqrt-log)).
- **VP ≠ VNP.** The companions "Paths, trees and grids separate Valiant's hierarchy" and "Circuit lower bounds for Hamiltonian cycle and the permanent" carry it; the titles suggest formulas, branching programs and circuits are told apart by the cut geometry of trees, paths and grids ([below](ch2#vp-vnp)).
- **How independent is Anthropic's VP ≠ VNP?** Its flat/contracting dichotomy has the same shape as this paper's flats-by-contradiction, and this paper credits part of its curvature argument to an Anthropic preprint. Shared ingredients make the agreement weaker evidence than "two independent proofs" suggests.

Also named as applications: an exponential sunflower bound and integer multiplication on tapes. **[→ algorithms-data-structures; cross-link → mathematics]**

---

<a id="tensor-spectrum-checks"></a>**What to check: monotonicity under degeneration comes for free, so the real question is whether these spectral points exist over every field.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch7#tensor-spectrum-checks)

1. **Monotonicity under degeneration.** A degeneration implies an asymptotic restriction, and every spectral point respects asymptotic restriction, so a genuine F_S is automatically monotone under degeneration. The paper takes closure of its price bounds under degeneration from the polynomial sublevel method of Christandl, Hoeberechts, Nieuwboer, Vrana and Zuiddam (STOC 2025, "Asymptotic tensor rank is characterized by polynomials"), which is outside, refereed work. The worry moves to whether F_S is a spectral point at all: additive under ⊕, multiplicative under ⊗, compatible across site sets. *Falsified by:* small explicit tensors (over 𝔽₂, say) and a placement where the claimed prices break additivity or the four-point inequality, or a degeneration T → S with S priced above T.
2. **Theorem 1.2 over every field.** *Falsified by:* a field, especially a small finite one, whose flat dimension is bounded, or a gap in the collapse theorem. Compressing every bounded-degree computation to V/(log V)^A amortized size is a strong statement in itself, so check it doesn't prove too much against known tight results such as sorting networks.
3. **Field transfer.** *Falsified by:* a property that holds in every finite characteristic but fails in characteristic 0, or the reverse.
4. **Lean scope.** *Falsified by:* an axiom or unproved placeholder standing in for the existence theorem, or the convexity hypotheses doing the work Theorem 1.2 is supposed to do.
5. **Sanity of the rectangular bound.** For n × n by n × n^α the claim gives max{n², n^(1.5+0.75α)}, which stays n² up to α = 2/3, so it doesn't clash with the known dual exponent of about 0.32. *Falsified by:* any known algorithm beating one of the claimed bounds.
6. **Barriers.** The lower bounds end in diagonalization against a universal computation; check how that avoids relativization and natural-proofs style barriers. **[→ mathematics; cross-link → algorithms-data-structures]**

---

<a id="arithmetic-tensor-geometry"></a>**On Dec 11 the invariant moved from complexity theory into number theory: tensors over a number field, compared across its places.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch7#arithmetic-tensor-geometry)
<https://github.com/openai/math/blob/main/preprints/Arithmetic-tensor-geometry-December-11-2026/paper.pdf> · [Adelic comparison for tensors and Hodge filtrations](https://github.com/openai/math/blob/main/preprints/Adelic-comparison-for-tensors-and-Hodge-filtrations-December-11-2026/paper.pdf)

This entry comes from the two abstracts and the papers' citations; the bodies have not been read.

- **Same pricing, new question.** The tensor factors again sit at points of a plane, and a shared index costs half the perimeter of the convex hull of its points times log₂ of its number of values. Costs add under tensor product. The new question is how accurately an algebraic tensor can reproduce shared indices at one embedding of a number field when it has simple approximations at the other places.
- **The core bound.** Approximate Y^⊗n by a sum of subexponentially many wire products, allowing one error small in Euclidean norm and one divisible by 2^q. Then some wire product costs at least nw − o(n). For example, sharing n bits among the corners of a unit equilateral triangle needs at least 3n/2 − o(n) bits of wire capacity in some summand. The paper applies this to limit simultaneous approximation at the archimedean places and at the places above a fixed prime.
- **The adelic comparison.** It extends the product formula, Σ_v log |x|_v = 0, from numbers to tensor measurements that add under tensor product. For a nonzero matrix at two points a unit distance apart, the global measurement is log of its rank. The companion paper on monodromy uses it about 250 times.
- **Why this is a transcendence tool.** Classical transcendence proofs build an auxiliary polynomial, then play its smallness at one place against the product formula across all places. Tensor costs are a way to make that trade-off sharp. This reading is ours, not the papers'.

The surprise is the direction. Strassen built the asymptotic spectrum to study matrix multiplication, and nothing in its history pointed at number theory. **[→ mathematics]**

---

<a id="tensor-geometry-abc-erh"></a>**abc and ERH name the same tools in their own outlines; it is not just OpenAI's grouping.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch7#tensor-geometry-abc-erh)
[The abc conjecture](https://github.com/openai/math/blob/main/preprints/The-abc-conjecture-December-11-2026/paper.pdf) · [The extended Riemann hypothesis for Dedekind zeta functions](https://github.com/openai/math/blob/main/preprints/The-extended-Riemann-hypothesis-for-Dedekind-zeta-functions-December-11-2026/paper.pdf)

From the papers' LaTeX outlines (Dec 11 editions):

- **abc.** "To compare these linear maps with the local estimates we use the theory of *arithmetic tensor geometry* developed with AI." The adelic comparison theorem supplies a "geometric tensor functional" that is additive on tensor products, cannot increase under local maps, and scales with dilation. The paper places four points, two for the row and column indices of its transport matrices and two for copies, and cites the Nov 24 paper for "the geometry of moving indices". Its explicit bound goes through the effective truncated Vojta inequality on the line minus {0, 1, ∞}.
- **ERH.** The outline introduces the same functional H through matrix multiplication. Put two inputs and the output at the corners of a unit equilateral triangle. Then H(⟨s,s,s⟩) = 3 log s, while coordinatewise multiplication of two R-tuples costs (3/2) log R, so R ≥ s². The paper then notes that the 9/4 lower bound "uses the geometry of the same spectrum on more general metric spaces". This is the triangle argument of the [uses entry](#tensor-spectrum-uses), now opening an RH paper.
- **Size.** The abc paper is about 7,100 lines of LaTeX, the Vojta paper 9,400 and the ERH paper 11,800. The arithmetic tensor geometry paper is 8,200.

**The parallel with Alpöge.** On Dec 7 Levent Alpöge announced abc, Vojta, effective Zilber–Pink and a new ERH proof, found with a colleague and Claude ([Number theory](ch3#rh-start)). He said "the key thing searched for and eventually found was the right definition", and that the new GRH proof is "also via stepanov". OpenAI's history file acknowledges his announcement and calls its release "our own approach, especially the remarkable connection it reveals between number theory and the Euclidean geometry of tensors". Whether his definition is this functional is still unknown. Two routes would be stronger evidence than one; two copies of one definition would not.

**Update, Dec 14: Alpöge's proofs are checked.** On Dec 12 he sent [Andrew Sutherland](https://math.mit.edu/~drew/alpoge-anon-claude/) 15 Lean projects (100,327 modules, 14.6M lines on top of Mathlib) proving all 41 statements he had published on Dec 7. Sutherland checked them with Claude Code. Each proof matches its pre-published statement, uses only the three standard axioms, and is accepted by Lean's kernel. Other independent checkers passed everything they finished, though some ran out of step, recursion or stack budget on 15 targets, including Vojta, Bombieri–Lang and sharp Mordell. abc, Vojta, Zilber–Pink and ERH now each have two Lean proofs from two labs, and Alpöge's are the first checked outside their lab. No manuscript has appeared. His Dec 13 post answers "yes same, strassen" ([readings, labelled as speculation](ch3#alpoge-dec-speculation)). If that means his definition is also Strassen's asymptotic spectrum, two labs found one structure independently. That is evidence the structure is real, but it is not the independent route [check 4](#tensor-geometry-trust) asks for. If it means only the same results, the routes may still differ. The definitions in his 15 public Lean projects can settle this before any manuscript appears. **[→ mathematics]**

**Update, Dec 18–23: a readable edition answers most of this.** Luke Sernau's [rewriting](https://github.com/lsernau/abc-lean) of the proofs (about 559K lines, down from 14.6M) starts from functionals on tensors "in the manner of Strassen's asymptotic spectrum", with legs at points of the plane. From them it builds an *adelic model*: a module with Gaussian-like filtrations, lattices at every prime and a height on subspaces. So the two labs' abc and ERH proofs do share a foundation, and [check 4](#tensor-geometry-trust) is still unmet. Sutherland's final run has every checker passing on all 41 statements, and his [abc](https://math.mit.edu/~drew/abc/) and [Schanuel](https://math.mit.edu/~drew/schanuel/) pages report that OpenAI's statements pass too. We found no outside check of OpenAI's Vojta or Zilber–Pink. More in [§22 of the Lean page](https://vwulf.github.io/ettuge/FP/lean-ai-formalization#s22). **[→ mathematics]**

---

<a id="tensor-geometry-trust"></a>**One foundation means correlated failure: the shared Lean layer is the most valuable thing to check.** [¶](https://vwulf.github.io/ettuge/Deep-Dives/math/ch7#tensor-geometry-trust)

1. **Build the foundation first.** The Nov 24 invariant (Theorem 1.2, flats over every field) and the Dec 11 adelic comparison sit under every row of the [map](#tensor-geometry-map). Neither is stated as a Comparator target, so the only check is building the downstream proofs. *Falsified by:* an independent build that fails, or a `sorry`, extra axiom or `native_decide` in either layer.
2. **Second kernel.** The configurations disable nanoda. RH was certified only after con-leche, con-ron and third-party checkers agreed. *Falsified by:* an export that Lean's kernel accepts and an independent kernel rejects.
3. **New definitions.** RH and abc are stated with Mathlib or plain definitions. ERH goes through OpenAI's `IsDedekindZeta`, and Vojta and Zilber–Pink bring hundreds of lines of new definitions. *Falsified by:* a definition that is weaker than the standard one, such as a Dedekind zeta predicate satisfied by the wrong function.
4. **Independence of evidence.** Anthropic's VP ≠ VNP shares ingredients with this paper ([uses](#tensor-spectrum-uses)). Alpöge's abc, Vojta and ERH proofs are checked, but his "yes same, strassen" (Dec 13) suggests they may rest on the same spectrum; reading his Lean definitions would tell. *What would help:* a proof of any row that avoids the tensor spectrum entirely.
5. **Too strong?** The framework now proves a lot at once: lower bounds that had resisted decades of work, abc, Schanuel and ERH for all number fields. *Falsified by:* a consequence that contradicts a known result. The checks in the [tensor spectrum entry](#tensor-spectrum-checks), such as sorting networks and the dual exponent, are the place to start. **[→ mathematics; cross-link → algorithms-data-structures]**
