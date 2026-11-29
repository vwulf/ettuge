<a id="ch1"></a>
# An Outline of the Shortened Proof of the Riemann Hypothesis

> Michael O. Rubinstein (Waterloo) · version 1.5.6, 29 November 2026 · written with Claude, Codex and Gemini, which the author says did most of the writing; he shaped and guided it · [online PDF](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf) · [the PDF in Drive](https://drive.google.com/file/d/1pHeR4aNwP0badZDEMCSDkoY8b-Ylex3A/view)

PDF page = printed page. This is the **recommended starting point** among the write-ups so far: a 46-page outline by a working analytic number theorist, following the shortened proof (Sernau et al., the 300,000-line readable edition). Every claim carries a tag: [proved], [from the Lean], [computed], or a label as heuristic, so you can see what is argued here and what is only reported from the code. It proves or sketches the analytic reduction (Steps 1–4), the two-scale identity, the main inequality from Theorems A, B and C, and the final bound. Theorems A, B and C are stated precisely and outlined, not proved; that is where the length of the Lean lies. Rubinstein updates the online file in place (we read 1.5.1 on 27 Nov and 1.5.6 is saved in Drive), so the online page links below can drift between versions. For the other accounts see the [riemann-rev handout](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/grh-condensed-lean-reading), [Dupuy's notes](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/alpoge-riemann-hypothesis-notes) and [Math Deep Dives › RH](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#rh-rewrite). Summaries are in our own words; the text stays in the PDF.

## The book in one paragraph

A 15-step outline of the shortened proof. Steps 1–4 are classical in their tools: Landau's 1905 positivity lemma means only an *upper* bound on a prime-sum error is needed; the sum runs over odd powers of primes inert in K = ℚ(√−d), congruent to 1 mod Q = 18480 (1680 would do); zeros of the twists L(s, ψχ_d) enter with the opposite sign to zeros of ζ, so there is no circularity; and a zero-density estimate picks a d whose twists have no zeros in a box. Steps 5–8 explain the mechanism. Chebyshev's 1850 principle: a number forced to be divisible by many prime powers but not too large bounds a sum over those primes. At inert primes, CM elliptic curves are supersingular, which forces derivatives of CM theta functions to be divisible by p at the rate ap/(p²−1); the lemniscate sine and primes p ≡ 3 mod 4 are the worked model. A Gaussian (Fischer) norm makes size and divisibility agree to leading order, and the Chowla–Selberg period supplies the constant L′/L(1, χ_d) − γ. A Gram determinant replaces the single integer of Chebyshev. Steps 9–10: Theorems A and B bound it above and C below, relative to the same enormous main term h that is never evaluated; h cancels, giving m·rem ≤ f·a·(log b)⁵, and since the gain is linear in the number m of theta lifts while the costs are quadratic, m ≍ √x gives the exponent 1/2. Steps 11–14 outline the seesaw identity and Theorems A, B and C; Step 15 extends to all Dirichlet L-functions. The author's verdict on novelty: the analytic reduction and the local CM arithmetic are classical; what is new is the global object, Gram determinants of algebraic modular forms built from iterated theta lifts, and Theorem C. Whether the proof can be simplified is open. An appendix works small numerical models.

**Contents**

1. [0. The outline](ch1): A two-page summary of all fifteen steps, the notation, and the provenance: Alpöge's proof with Claude, the shortened proof by Sernau et al.
2. [1. A one-sided bound is enough](ch2): Landau's lemma (a Laplace transform of a non-negative function is singular at its abscissa of convergence) shows that an upper bound alone on ψ(x) − x excludes zeros right of the bound; a zero off the line makes ψ(x) − x swing both ways, so ruling out large positive swings is enough.
3. [2. A sum over inert primes](ch3): Defines the prime sum: Q = 18480, a prime d ≡ 9239 mod Q, the Legendre symbol χ_d as the character of K = ℚ(√−d), and the smoothed sum S_d over n ≡ 1 mod Q with weight Λ(n)(1 − χ_d(n)), which counts odd powers of inert primes; proves its expected value by the prime number theorem in progressions.
4. [3. Why it is not circular](ch4): Why bounding R doesn't need RH for the 3,840 twists: in the Mellin transform of R, zeros of L(s, ψ) and of L(s, ψχ_d) appear as simple poles with residues of opposite sign, and for n ≡ 1 mod Q all weights are 1 so shared zeros add; the one-sided criterion follows.
5. [4. Choosing d by a zero-density estimate](ch5): For fixed β > 1/2 and height H, all but a power-saving proportion of primes d ≡ 9239 mod Q have no twist zeros in the box Re s ≥ β, |Im s| ≤ H; zeros get denser with the conductor, but a zero-density estimate counts characters with any zero in the box.
6. [5. Chebyshev's principle](ch6): Chebyshev's 1850 idea (the central binomial coefficient is divisible by every prime between n and 2n but is at most 4ⁿ) generalised: a quantity forced to be divisible by many prime powers but of bounded size bounds a prime sum from above.
7. [6. Complex multiplication forces divisibility by the inert primes](ch7): Why inert primes divide: at an inert prime Frobenius acts on K as complex conjugation and CM curves are supersingular.
8. [7. A Gaussian norm and the period](ch8): Divisibility must be compared with size, and to leading order: a single lemniscate derivative has only half its size explained by inert primes.
9. [8. A Gram determinant](ch9): Replaces Chebyshev's single integer by the Gram determinant H of many vectors of theta derivatives on definite unitary lattices: bounded above at every conjugate by Hadamard's inequality, and below as a whole through the product formula, with denominators controlled by an index.
10. [9. One main term, bounded from both sides](ch10): The core deduction.
11. [10. Iteration and the square root](ch11): From the main inequality to R(y) ≤ y^(−1/2+η): de la Vallée Poussin's error term makes the second-scale terms negligible, and since m ≥ √x the bound is y^(−1/2+ε).
12. [11. The seesaw identity](ch12): The seesaw identity makes the construction computable: lifts along a chain starting at an indefinite unitary group, which are integrals, equal a fixed constant times lifts along definite lattices, which are finite matrices of CM theta derivatives.
13. [12. Short forms: Theorem A](ch13): Theorem A: normalised ramified source forms have short lifts at every conjugate.
14. [13. Enough forms: Theorem B](ch14): Theorem B: a controlled number of translates of the Poincaré images span all but a proportion 4/b² of the target space, by a four-step second-moment argument.
15. [14. Integral forms are long: Theorem C](ch15): Theorem C, the analogue of 'a nonzero integer is at least 1' and the hard part: complete the family to a basis cheaply, apply the product formula to the Gram determinant of the whole chain, and estimate each local valuation with a twist chosen per prime and embedding, through ratios of Hecke L-values, Galois representations of unitary groups (in a weak form built through Shimura varieties and p-adic Hodge theory), class field theory and Euler systems.
16. [15. Dirichlet L-functions](ch16): GRH for all Dirichlet L-functions by three substitutions: Q → Q·q_χ, the class Q/2 − 1 accordingly, and the induced character's Euler factors at the end.
17. [What is classical and what is new](ch17): The author's verdict.
18. [Appendix A. Worked examples](ch18): Small exact computations on one-variable models showing the upper-bound bookkeeping: size against divisibility, the period, a Gram determinant and its factorisation, classes of lattices and class sums.


---

## 0. The outline

*PDF pp. 1–5* · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=1)

A two-page summary of all fifteen steps, the notation, and the provenance: Alpöge's proof with Claude, the shortened proof by Sernau et al. that this outline follows, and what the outline proves versus what it only states.

**The argument in brief**  
The argument in brief: the analytic side (the sum S_d with one prime parameter d, why Q is a multiple of 1680), the divisibility-and-size mechanism, and the three theorems  
*Terms:* outline, sum over inert primes, modulus 1680, Chebyshev principle, Theorems A B C  
→ PDF pp. 2–4 in [the PDF](https://drive.google.com/file/d/1pHeR4aNwP0badZDEMCSDkoY8b-Ylex3A/view) · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=2)

**Notation**  
Notation  
*Terms:* notation  
→ PDF p. 5 in [the PDF](https://drive.google.com/file/d/1pHeR4aNwP0badZDEMCSDkoY8b-Ylex3A/view) · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=5)

**Background and status**  
Background and status: the two formal proofs, their sizes, independent checking, what is retained from Alpöge (theta derivatives with prescribed divisibility compared with size) and what is replaced (explicit local formulas, Poisson summation, a Gram determinant instead of lattice slopes, no Vandiver-type bound)  
*Terms:* Alpöge, Sernau, readable edition, proof checkers, Vandiver  
→ PDF p. 5 in [the PDF](https://drive.google.com/file/d/1pHeR4aNwP0badZDEMCSDkoY8b-Ylex3A/view) · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=5)


---

<a id="ch2"></a>
## 1. A one-sided bound is enough

*PDF p. 6* · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=6)

Landau's lemma (a Laplace transform of a non-negative function is singular at its abscissa of convergence) shows that an upper bound alone on ψ(x) − x excludes zeros right of the bound; a zero off the line makes ψ(x) − x swing both ways, so ruling out large positive swings is enough.

*Terms:* Landau lemma, one-sided bound, Laplace transform, abscissa of convergence, positivity, ψ(x) − x

→ PDF p. 6 in [the PDF](https://drive.google.com/file/d/1pHeR4aNwP0badZDEMCSDkoY8b-Ylex3A/view) · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=6)


---

<a id="ch3"></a>
## 2. A sum over inert primes

*PDF pp. 7–8* · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=7)

Defines the prime sum: Q = 18480, a prime d ≡ 9239 mod Q, the Legendre symbol χ_d as the character of K = ℚ(√−d), and the smoothed sum S_d over n ≡ 1 mod Q with weight Λ(n)(1 − χ_d(n)), which counts odd powers of inert primes; proves its expected value by the prime number theorem in progressions.

*Terms:* prime sum, inert primes, Legendre symbol, quadratic reciprocity, smoothing ramp, expected value, prime number theorem in progressions, remainder R

→ PDF pp. 7–8 in [the PDF](https://drive.google.com/file/d/1pHeR4aNwP0badZDEMCSDkoY8b-Ylex3A/view) · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=7)


---

<a id="ch4"></a>
## 3. Why it is not circular

*PDF pp. 9–10* · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=9)

Why bounding R doesn't need RH for the 3,840 twists: in the Mellin transform of R, zeros of L(s, ψ) and of L(s, ψχ_d) appear as simple poles with residues of opposite sign, and for n ≡ 1 mod Q all weights are 1 so shared zeros add; the one-sided criterion follows.

*Terms:* circularity, twists, Mellin transform, residues, opposite sign, one-sided criterion, Landau

→ PDF pp. 9–10 in [the PDF](https://drive.google.com/file/d/1pHeR4aNwP0badZDEMCSDkoY8b-Ylex3A/view) · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=9)


---

<a id="ch5"></a>
## 4. Choosing d by a zero-density estimate

*PDF p. 11* · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=11)

For fixed β > 1/2 and height H, all but a power-saving proportion of primes d ≡ 9239 mod Q have no twist zeros in the box Re s ≥ β, |Im s| ≤ H; zeros get denser with the conductor, but a zero-density estimate counts characters with any zero in the box. Proved with theta series, a mollifier and the Pólya–Vinogradov inequality, much weaker than Heath-Brown's bound.

**Why this is plausible although zeros get denser**  
Why this is plausible although zeros get denser: the box sits a fixed distance right of the line  
*Terms:* zero density, conductor, box, Heath-Brown  
→ PDF p. 11 in [the PDF](https://drive.google.com/file/d/1pHeR4aNwP0badZDEMCSDkoY8b-Ylex3A/view) · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=11)

**The proof in outline**  
The proof in outline: a three-lines argument for one character, then a mean-square bound for the theta series of Jacobi-symbol characters by Pólya–Vinogradov  
*Terms:* three-lines theorem, mollifier, theta series, Pólya–Vinogradov, Jacobi symbol  
→ PDF p. 11 in [the PDF](https://drive.google.com/file/d/1pHeR4aNwP0badZDEMCSDkoY8b-Ylex3A/view) · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=11)


---

<a id="ch6"></a>
## 5. Chebyshev's principle

*PDF p. 12* · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=12)

Chebyshev's 1850 idea (the central binomial coefficient is divisible by every prime between n and 2n but is at most 4ⁿ) generalised: a quantity forced to be divisible by many prime powers but of bounded size bounds a prime sum from above. Two changes: a Gram determinant in place of an integer, with the product formula in place of the norm; and smooth ramps of divisibility, rounded once per prime, so the rounding loss is negligible.

*Terms:* Chebyshev principle, central binomial coefficient, divisibility versus size, product formula, ramp, rounding, Legendre formula

→ PDF p. 12 in [the PDF](https://drive.google.com/file/d/1pHeR4aNwP0badZDEMCSDkoY8b-Ylex3A/view) · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=12)


---

<a id="ch7"></a>
## 6. Complex multiplication forces divisibility by the inert primes

*PDF pp. 13–18* · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=13)

Why inert primes divide: at an inert prime Frobenius acts on K as complex conjugation and CM curves are supersingular. The cyclotomic CM field E = K(ζ_q), its embeddings indexed by residues, and the partner congruence α(τ)^(p^h) ≡ conjugate of α(−p^h τ) mod p; the lemniscate model, where derivatives of sl(z) at 0 are divisible by p^⌊ap/(p²−1)⌋ for p ≡ 3 mod 4 (checked numerically, attained 99.6% of the time); the normalised sigma function θ the proof differentiates.

**The fields K and E, and the partner congruence**  
The fields K and E, embeddings as residues mod q, the partner residue −p^h τ, and why every prime dividing q must split in K  
*Terms:* CM field, cyclotomic field, embeddings, partner residue, Frobenius, split primes  
→ PDF pp. 13–14 in [the PDF](https://drive.google.com/file/d/1pHeR4aNwP0badZDEMCSDkoY8b-Ylex3A/view) · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=13)

**The lemniscate model**  
The lemniscate model: Gauss's lemniscate sine, its integer derivatives, and the divisibility theorem for p ≡ 3 mod 4, with numerical examples  
*Terms:* lemniscate sine, Gauss, Hurwitz, divisibility  
→ PDF pp. 15–16 in [the PDF](https://drive.google.com/file/d/1pHeR4aNwP0badZDEMCSDkoY8b-Ylex3A/view) · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=15)

**Why the inert primes divide**  
Why the inert primes divide: a congruence at every prime, and why split primes divide only sporadically (the Hasse invariant)  
*Terms:* supersingular reduction, Hasse invariant  
→ PDF p. 17 in [the PDF](https://drive.google.com/file/d/1pHeR4aNwP0badZDEMCSDkoY8b-Ylex3A/view) · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=17)

**Two kinds of CM functions**  
Two kinds of CM functions  
*Terms:* CM functions  
→ PDF p. 17 in [the PDF](https://drive.google.com/file/d/1pHeR4aNwP0badZDEMCSDkoY8b-Ylex3A/view) · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=17)

**In the proof**  
In the proof: the translated, normalised sigma function of a lattice with CM by O_K, algebraic derivatives, and the pairing of a derivative with its partner variable  
*Terms:* sigma function, Weierstrass, half-period, theta derivatives  
→ PDF p. 18 in [the PDF](https://drive.google.com/file/d/1pHeR4aNwP0badZDEMCSDkoY8b-Ylex3A/view) · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=18)


---

<a id="ch8"></a>
## 7. A Gaussian norm and the period

*PDF pp. 19–20* · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=19)

Divisibility must be compared with size, and to leading order: a single lemniscate derivative has only half its size explained by inert primes. Vectors of derivatives measured in the Gaussian (Bargmann–Fock) norm, where zʲ has squared length j!, fix the leading term; the CM period fixes the linear term, and by Chowla–Selberg and Lerch's formula its logarithm is exactly the constant L′/L(1, χ_d) − γ of the prime sum.

*Terms:* Gaussian norm, Bargmann–Fock, Fischer inner product, CM period, Chowla–Selberg formula, Lerch formula, class number formula, L′/L(1)

→ PDF pp. 19–20 in [the PDF](https://drive.google.com/file/d/1pHeR4aNwP0badZDEMCSDkoY8b-Ylex3A/view) · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=19)


---

<a id="ch9"></a>
## 8. A Gram determinant

*PDF pp. 21–29* · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=21)

Replaces Chebyshev's single integer by the Gram determinant H of many vectors of theta derivatives on definite unitary lattices: bounded above at every conjugate by Hadamard's inequality, and below as a whole through the product formula, with denominators controlled by an index. Three properties (H1)–(H3), and how the vectors are built through source forms, target forms and chains of lifts.

**Why a Gram determinant**  
Why a Gram determinant: a bound at one embedding isn't enough, and the product formula needs all conjugates  
*Terms:* Gram determinant, product formula, conjugates  
→ PDF p. 22 in [the PDF](https://drive.google.com/file/d/1pHeR4aNwP0badZDEMCSDkoY8b-Ylex3A/view) · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=22)

**How the vectors are built**  
How the vectors are built: hermitian lattices, genus and classes, theta derivatives as class-sum matrices, orders of differentiation, source and target forms, and the definite and indefinite chains  
*Terms:* hermitian lattice, genus, classes, class sums, source forms, target forms  
→ PDF pp. 23–25 in [the PDF](https://drive.google.com/file/d/1pHeR4aNwP0badZDEMCSDkoY8b-Ylex3A/view) · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=23)

**The vectors vi**  
The vectors vᵢ as finite class sums of products of theta derivatives  
*Terms:* vectors, theta derivatives  
→ PDF p. 26 in [the PDF](https://drive.google.com/file/d/1pHeR4aNwP0badZDEMCSDkoY8b-Ylex3A/view) · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=26)

**How large D and n are**  
How large the dimension D and the number of vectors n are (heuristic estimates)  
*Terms:* dimension estimates  
→ PDF p. 27 in [the PDF](https://drive.google.com/file/d/1pHeR4aNwP0badZDEMCSDkoY8b-Ylex3A/view) · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=27)

**How the inner products are used**  
How the inner products are used: never evaluated entry by entry; bounded above through lengths and below as a whole, through twisted determinants and squared norms of single lifts given by Siegel–Weil and Hecke L-values  
*Terms:* Hadamard inequality, twisted determinants, Siegel–Weil, Hecke L-values  
→ PDF pp. 28–29 in [the PDF](https://drive.google.com/file/d/1pHeR4aNwP0badZDEMCSDkoY8b-Ylex3A/view) · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=28)


---

<a id="ch10"></a>
## 9. One main term, bounded from both sides

*PDF pp. 30–32* · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=30)

The core deduction. A two-scale identity writes the prime-sum remainder rem through R at the scales x and x₁; a single comparison fails because of an uncontrolled cofactor, so the proof bounds one family above (A, B) and below (C) relative to the same main term h, which cancels without being evaluated and leaves the main inequality m·rem ≤ f·a·(log b)⁵.

**The main inequality**  
The main inequality (M)  
*Terms:* main inequality  
→ PDF p. 30 in [the PDF](https://drive.google.com/file/d/1pHeR4aNwP0badZDEMCSDkoY8b-Ylex3A/view) · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=30)

**Two scales in one identity**  
Two scales in one identity: the bijection of residues that brings in the progression 1 mod Q  
*Terms:* two-scale identity, residues  
→ PDF p. 30 in [the PDF](https://drive.google.com/file/d/1pHeR4aNwP0badZDEMCSDkoY8b-Ylex3A/view) · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=30)

**Why a single number fails**  
Why a single number fails: the cofactor not made of inert primes  
*Terms:* cofactor  
→ PDF p. 31 in [the PDF](https://drive.google.com/file/d/1pHeR4aNwP0badZDEMCSDkoY8b-Ylex3A/view) · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=31)

**The proof's way out**  
The proof's way out: a common enormous baseline h  
*Terms:* main term h  
→ PDF p. 32 in [the PDF](https://drive.google.com/file/d/1pHeR4aNwP0badZDEMCSDkoY8b-Ylex3A/view) · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=32)

**The cancellation**  
The cancellation: n ≤ D and h ≥ 0 drop the h term  
*Terms:* cancellation  
→ PDF p. 32 in [the PDF](https://drive.google.com/file/d/1pHeR4aNwP0badZDEMCSDkoY8b-Ylex3A/view) · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=32)


---

<a id="ch11"></a>
## 10. Iteration and the square root

*PDF p. 33* · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=33)

From the main inequality to R(y) ≤ y^(−1/2+η): de la Vallée Poussin's error term makes the second-scale terms negligible, and since m ≥ √x the bound is y^(−1/2+ε). Why √x: each lift's gain is linear in m and the accumulated costs are quadratic.

**From (M) to the bound for R**  
From (M) to the bound for R, with the constant 64·φ(Q) + 3  
*Terms:* iteration, theta lifts, square root, de la Vallée Poussin, gain linear, cost quadratic, exponent 1/2  
→ PDF p. 33 in [the PDF](https://drive.google.com/file/d/1pHeR4aNwP0badZDEMCSDkoY8b-Ylex3A/view) · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=33)


---

<a id="ch12"></a>
## 11. The seesaw identity

*PDF pp. 34–35* · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=34)

The seesaw identity makes the construction computable: lifts along a chain starting at an indefinite unitary group, which are integrals, equal a fixed constant times lifts along definite lattices, which are finite matrices of CM theta derivatives. The data at scale x (scales, residues, a Behrend-type set) and the spaces, twists and Poincaré series.

**The data at scale x**  
The data at scale x: the ordering of the scales and the Behrend-type set of residues  
*Terms:* scales, Behrend set  
→ PDF p. 34 in [the PDF](https://drive.google.com/file/d/1pHeR4aNwP0badZDEMCSDkoY8b-Ylex3A/view) · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=34)

**Spaces, lifts and twists**  
Spaces, lifts and twists: the definite chain X_j, the indefinite chain Y_j, twists as finite-order characters of norm-one ideles  
*Terms:* definite chain, indefinite chain, twists, ideles  
→ PDF p. 35 in [the PDF](https://drive.google.com/file/d/1pHeR4aNwP0badZDEMCSDkoY8b-Ylex3A/view) · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=35)

**The Poincaré series and the finite group**  
The Poincaré series and the finite group  
*Terms:* Poincaré series, finite group  
→ PDF p. 35 in [the PDF](https://drive.google.com/file/d/1pHeR4aNwP0badZDEMCSDkoY8b-Ylex3A/view) · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=35)

**The identity**  
The identity Θ_ξ(Pφ) = c·L_ξ φ, an iterated seesaw in Kudla's sense  
*Terms:* seesaw identity, Kudla  
→ PDF p. 35 in [the PDF](https://drive.google.com/file/d/1pHeR4aNwP0badZDEMCSDkoY8b-Ylex3A/view) · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=35)


---

<a id="ch13"></a>
## 12. Short forms: Theorem A

*PDF pp. 36–38* · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=36)

Theorem A: normalised ramified source forms have short lifts at every conjugate. Each derivative is charged a size log j! + j log(M/Ω); at non-split primes the composite lift is divisible by p^gain up to a bounded loss; dividing out gives a squared length at most the main term minus m·rem plus errors.

**The statement**  
The statement: size, divisibility and normalisation  
*Terms:* Theorem A, size charge  
→ PDF p. 36 in [the PDF](https://drive.google.com/file/d/1pHeR4aNwP0badZDEMCSDkoY8b-Ylex3A/view) · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=36)

**Where hmain-mrem comes from**  
Where h_main − m·rem comes from: subtracting guaranteed divisibility from size  
*Terms:* main term, remainder  
→ PDF pp. 36–37 in [the PDF](https://drive.google.com/file/d/1pHeR4aNwP0badZDEMCSDkoY8b-Ylex3A/view) · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=36)

**What goes into the divisibility**  
What goes into the divisibility: the partner coupling through a resolution of the identity, the prime N, and Hecke repairs  
*Terms:* divisibility, partner coupling, resolution of identity, level prime N  
→ PDF p. 38 in [the PDF](https://drive.google.com/file/d/1pHeR4aNwP0badZDEMCSDkoY8b-Ylex3A/view) · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=38)


---

<a id="ch14"></a>
## 13. Enough forms: Theorem B

*PDF p. 39* · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=39)

Theorem B: a controlled number of translates of the Poincaré images span all but a proportion 4/b² of the target space, by a four-step second-moment argument.

*Terms:* Theorem B, enough forms, second moment, translates, Poincaré map, spanning

→ PDF p. 39 in [the PDF](https://drive.google.com/file/d/1pHeR4aNwP0badZDEMCSDkoY8b-Ylex3A/view) · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=39)


---

<a id="ch15"></a>
## 14. Integral forms are long: Theorem C

*PDF p. 40* · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=40)

Theorem C, the analogue of 'a nonzero integer is at least 1' and the hard part: complete the family to a basis cheaply, apply the product formula to the Gram determinant of the whole chain, and estimate each local valuation with a twist chosen per prime and embedding, through ratios of Hecke L-values, Galois representations of unitary groups (in a weak form built through Shimura varieties and p-adic Hodge theory), class field theory and Euler systems.

*Terms:* Theorem C, product formula, completion to basis, twists per prime, Hecke L-values, Galois representations, Shimura varieties, p-adic Hodge theory, Euler systems

→ PDF p. 40 in [the PDF](https://drive.google.com/file/d/1pHeR4aNwP0badZDEMCSDkoY8b-Ylex3A/view) · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=40)


---

<a id="ch16"></a>
## 15. Dirichlet L-functions

*PDF p. 41* · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=41)

GRH for all Dirichlet L-functions by three substitutions: Q → Q·q_χ, the class Q/2 − 1 accordingly, and the induced character's Euler factors at the end.

*Terms:* Dirichlet L-functions, GRH, induced character, modulus

→ PDF p. 41 in [the PDF](https://drive.google.com/file/d/1pHeR4aNwP0badZDEMCSDkoY8b-Ylex3A/view) · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=41)


---

<a id="ch17"></a>
## What is classical and what is new

*PDF p. 41* · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=41)

The author's verdict. Classical: the analytic reduction, the local CM arithmetic (℘, Deuring's supersingular reduction, Chowla–Selberg) and Chebyshev's principle, though the uniform many-variable estimate is new to the formal development. New: Gram determinants of algebraic modular forms on unitary groups built from iterated theta lifts, and Theorem C. Open: whether it can be simplified, e.g. with classical theta series of quadratic forms or a more transparent Theorem C.

*Terms:* classical versus new, Deuring, Chowla–Selberg, Chebyshev, Gram determinants, Theorem C, simplification

→ PDF p. 41 in [the PDF](https://drive.google.com/file/d/1pHeR4aNwP0badZDEMCSDkoY8b-Ylex3A/view) · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=41)


---

<a id="ch18"></a>
## Appendix A. Worked examples

*PDF pp. 42–46* · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=42)

Small exact computations on one-variable models showing the upper-bound bookkeeping: size against divisibility, the period, a Gram determinant and its factorisation, classes of lattices and class sums. They omit Poincaré series, twists and anything like Theorem C.

**A.1. One vector: size against the prime sum**  
One vector: the size of a lemniscate derivative against the prime-sum ramp  
*Terms:* lemniscate, size, ramp  
→ PDF p. 42 in [the PDF](https://drive.google.com/file/d/1pHeR4aNwP0badZDEMCSDkoY8b-Ylex3A/view) · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=42)

**A.2. An 8×8 Gram determinant**  
An 8×8 Gram determinant and its factorisation  
*Terms:* Gram determinant, factorisation  
→ PDF p. 43 in [the PDF](https://drive.google.com/file/d/1pHeR4aNwP0badZDEMCSDkoY8b-Ylex3A/view) · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=43)

**A.3. Three classes: K=Q(-23)**  
Three lattice classes for K = ℚ(√−23)  
*Terms:* class number, ℚ(√−23)  
→ PDF p. 44 in [the PDF](https://drive.google.com/file/d/1pHeR4aNwP0badZDEMCSDkoY8b-Ylex3A/view) · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=44)

**A.4. Class sums and a chain of lifts**  
Class sums and a chain of lifts  
*Terms:* class sums, chain of lifts  
→ PDF p. 45 in [the PDF](https://drive.google.com/file/d/1pHeR4aNwP0badZDEMCSDkoY8b-Ylex3A/view) · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=45)

**A.5. How the proof deals with the cofactor**  
How the proof deals with the cofactor  
*Terms:* cofactor  
→ PDF p. 46 in [the PDF](https://drive.google.com/file/d/1pHeR4aNwP0badZDEMCSDkoY8b-Ylex3A/view) · [read online](https://www.math.uwaterloo.ca/~mrubinst/alpoge_claude_grh/rh-outline.pdf#page=46)

