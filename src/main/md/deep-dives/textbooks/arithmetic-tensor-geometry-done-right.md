<a id="ch1"></a>
# Arithmetic Tensor Geometry Done Right

> @perelman020306 · "An undergraduate introduction" · December 2026, version 4 (Dec 15) · 125 pages, a prologue and 17 chapters with worked solutions · [online PDF](https://perelmanai.github.io/atg/book.pdf) · [book site](https://perelmanai.github.io/atg/) · [the PDF in Drive](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view)

PDF page = printed page. **What this book is.** An unofficial, pseudonymous textbook on the machinery behind OpenAI's Nov 24 and Dec 11–12, 2026 manuscripts (*Euclidean geometry in the asymptotic spectrum of tensors*, *Arithmetic tensor geometry*, *Adelic comparison*), written in the style of Axler's *Linear Algebra Done Right*, which it credits. It is not by OpenAI; most of the site's commits are signed "Codex", so it is likely largely AI-written. It proves the elementary results itself and marks results taken from the manuscripts as cited (green boxes). Its own scope note: Chapter 10 and Part III are reading guides to the preprints, and "these independent notes do not certify their claims." Not peer-reviewed. Problem sets, the hints page and the worked solutions (pp. 104–122) are not broken out; source notes are on pp. 123–124. Summaries are in our own words. See [Math ch7](https://vwulf.github.io/ettuge/Deep-Dives/math/ch7#tensor-geometry-map) for how much of OpenAI's release rests on this one theory.

**What changed in version 4.** The book grew from 102 to 125 pages; apart from the prologue, the chapters and sections are the same. New: a prologue, Chapter 0, that previews the whole theory; a goal box, proof-strategy notes and prediction prompts in every chapter, plus reading paths. Several results that were cited are now proved: copying a readable label (Ch. 6), why a shared bit on a triangle costs half the perimeter (Ch. 6), asymptotic restriction from a spectral gap (Ch. 5), the adelic inequality for integer matrices and the placewise choice (Ch. 13). Chapter 10 adds an outline of how the modular spectral plane is built. Page numbers here follow version 4; the earlier version is still in Drive ([earlier version PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view)).

## The book in one paragraph

A prologue first shows the whole plan in miniature: three readers sharing bits pay half a triangle's perimeter, a sum of cheap wires can fool every cut, and a field trace turns two conjugate approximations into two simultaneous errors. The book builds, from a first course in linear algebra, the single invariant that OpenAI's manuscripts claim underlies ω = 9/4, abc, ERH and Schanuel: a cost for tensors whose sites sit at points of the plane. Part I sets up tensors as tables shared among 'readers' at sites, restriction by local linear maps, cut rank, Strassen's asymptotic spectrum (monotone, additive on direct sums, multiplicative on products), and then the key geometric fact from the Euclidean-tensor paper: compatible spectral measurements exist for any placement, under which a label shared by a set of sites costs its normalised mean width times log of its size, half the perimeter for three readers. Transport, copying and entropy inequalities, now proved in the book, make the cost behave like a geometric functional, and the half-perimeter value itself is derived. Part II adds arithmetic. A tensor approximated with two simultaneous errors, one small in norm and one divisible by a large power of 2, still cannot be much cheaper than its target (the two-error theorem), because a determinant is bounded above by the norm error and below by divisibility; Chapter 10 outlines the manuscripts' modular-comparison proof. Field traces transfer such bounds between the embeddings of a number field, giving slice-rank lower bounds; heights and the product formula give an adelic comparison inequality. Part III sketches how this feeds four claimed proofs: Leopoldt and Gross–Kuz'min (a saving from inactive inspected bits), abc (hiding an exceptional triple at an unknown position and measuring the cost of revealing it), RH (an off-line zero would make extra base-q digits of prime data nearly free, against a geometric lower bound growing with the number of digits), and Schanuel and odd zeta values (monodromy orbits and mean order of vanishing). These chapters are guides to the manuscripts, not proofs.

**Contents**

1. [0. Why arithmetic has a geometry](ch1): A prologue, new in this version, that previews the whole theory with almost no prerequisites.
2. [1. Tensors and local maps](ch2): Tensors as tables with one index per site ('reader'), built up from a worked example of three people agreeing on a number; simple tensors, restriction X ⪯ Y by a separate linear map at each site, contraction, and tensor products grouped by site.
3. [2. Flattenings and cut rank](ch3): Flatten across a cut of the sites and take matrix rank.
4. [3. Constructing tensors](ch4): Constructions with matching lower bounds: the addition table of two bits needs a shared label of size 3 over ℝ (4 with nonnegative maps); polynomial interpolation multiplies polynomials with m + n − 1 terms; and which site can compute a parity with an extra wire.
5. [4. Mean width and perimeter](ch5): The geometry: average the projected width of a set of points over directions.
6. [5. The asymptotic spectrum of tensors](ch6): Strassen's asymptotic spectrum: functionals that are normalised, additive on direct sums, multiplicative on tensor products and monotone under restriction.
7. [6. Moving and copying labels](ch7): Placing sites in the plane, with the half-perimeter cost now derived rather than assumed.
8. [7. Choosing a placement](ch8): Using the free choice of placement to prove impossibility: to rule out building a label from a few alternatives, choose the triangle that minimises the largest competing cost, then check that the lengths can occur.
9. [8. Norm and divisibility errors](ch9): Arithmetic enters: approximate Y = Z + G + L with Z on the grid 2^−b ℤ, G divisible by 2^q, and L small in Frobenius norm.
10. [9. The two-error theorem](ch10): The tensor version: on a placement, a target of cost w(Y) approximated with both kinds of error still forces the approximant's planar supremum P(Z) close to w(Y), up to losses vanishing with b/q and ε.
11. [10. Modular comparison](ch11): A guided outline of the manuscripts' proof of the refined two-error bound.
12. [11. Field traces and arithmetic transfer](ch12): Number fields: embeddings and traces.
13. [12. Arithmetic bounds on slice rank](ch13): Slice rank: the fewest terms each of the form vector ⊗ matrix needed to write a tensor.
14. [13. Heights and adelic comparison](ch14): Heights and the product formula: p-adic absolute values balance the usual one, so the height of an array is a sum of local log norms over all places.
15. [14. The Leopoldt and Gross–Kuz'min conjectures](ch15): First application, as a guide: the regulator of p-adic logarithms of units.
16. [15. The abc conjecture](ch16): abc, as a guide to [ABC]: for each triple a + b = c build three integer 'probe' matrices; at each place take the smallest, and repeated prime factors make the total log norm negative, impossible for a single matrix.
17. [16. The Riemann hypothesis](ch17): RH, as a guide to [RH]'s treatment of ℚ: an off-line zero would bias prime counts in progressions enough that revealing extra base-q digits of the relevant integers becomes almost free, while the tensor geometry forces a gain that grows with the number of digits.
18. [17. Schanuel's conjecture and odd zeta values](ch18): Schanuel and odd zeta values, as a guide to [MO], [SC], [OZ]: a polynomial relation at a period matrix persists on its monodromy orbit, so orbit dimension bounds transcendence degree; comparing filtrations by order of vanishing simultaneously, and the fixed-line test for logarithms, complete the argument.


---

## 0. Why arithmetic has a geometry

*PDF pp. 7–13* · [read online](https://perelmanai.github.io/atg/book.pdf#page=7)

A prologue, new in this version, that previews the whole theory with almost no prerequisites. Counting what crosses a loop around each corner shows three readers sharing n bits through pairwise wires need 3n/2 units of wire, half the perimeter on any triangle. A sum of three private wires fools every single cut, which is why the theory needs a planar measurement obeying four laws. The field trace of ℚ(√2) turns two conjugate approximations into one target with two simultaneous errors, a 2×2 rank-one impostor shows why denominators matter, and the product formula previews adelic comparison and the four-step template every application follows.

**Where the number 3/2 comes from**  
Three readers at the corners of a triangle; a bottleneck around each corner forces x + y + z ≥ 3n/2, and on any triangle the weighted wire length is at least half the perimeter Δ(ABC) per shared bit. The detour gain g(C) when the third reader steps off the segment; each placement in the plane is a separate measuring stick  
*Terms:* half-perimeter, corner cut, bottleneck, detour gain, placement  
→ PDF p. 7 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=7)

**Why counting cables isn't enough: the trap of superposition**  
The three-way diagonal Y against an impostor U built from three pairwise wires: equal rank across every cut. Four laws for a planar measurement H (monotone, additive on products, Euclidean pricing, near-max on sums) separate them as d grows  
*Terms:* superposition, impostor tensor, cut rank, planar measurement, four laws  
→ PDF p. 8 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=8)

**How arithmetic enters: from the integer gap to two simultaneous errors**  
The integer gap (|n| < 1 forces n = 0), conjugates in ℚ(√2) and the field trace; a tensor A + √2B near an expensive target at one embedding and near a cheap, huge-entry tensor at the other gives Y = Z + G + L, and the slogan of the two-error theorem. A 2×2 warning: a rank-one impostor for the identity must spend as many denominator bits as divisibility bits  
*Terms:* integer gap, field trace, conjugate embedding, two-error decomposition, denominator ratio, rank-one impostor  
→ PDF pp. 9–11 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=9)

**From local rigidity to number theory: the engine of Part III**  
The product formula, a tensor's height as a global budget for local drops (adelic comparison), and the four-step contradiction template used in Part III  
*Terms:* product formula, height, adelic comparison, contradiction template  
→ PDF p. 11 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=11)

**A map of the book**  
A table of the four applications (assumed failure, geometric lower bound, arithmetic upper bound) and a diagram of the three parts, with Chapters 3, 7 and 12 as hands-on chapters  
*Terms:* Leopoldt, abc, Riemann hypothesis, Schanuel, map of the book  
→ PDF p. 12 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=12)


---

<a id="ch2"></a>
## 1. Tensors and local maps

*PDF pp. 14–18* · [read online](https://perelmanai.github.io/atg/book.pdf#page=14)

Tensors as tables with one index per site ('reader'), built up from a worked example of three people agreeing on a number; simple tensors, restriction X ⪯ Y by a separate linear map at each site, contraction, and tensor products grouped by site. Wires on any connected graph, a tree included, collapse to one label shared at every vertex.

**Tensor restrictions**  
Tensors in coordinates and the restriction order: X ⪯ Y if local maps at each site turn Y into X; locality means no site sees another's index  
*Terms:* tensor, site, restriction, local map, contraction  
→ PDF p. 15 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=15)

**Tensor products at the same sites**  
Kronecker and tensor products grouped by site; legs; tensor powers as independent copies  
*Terms:* Kronecker product, tensor power, leg  
→ PDF p. 16 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=16)

**Wires and shared labels**  
Wires (labels on two sites) and shared labels D_I(d); a site holding two legs can test equality, so wires on a tree, or any connected graph, restrict to one common label (Theorem 1.3); disjoint edges cannot be fused  
*Terms:* wire, shared label, tree, Theorem 1.3  
→ PDF pp. 16–17 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=16)


---

<a id="ch3"></a>
## 2. Flattenings and cut rank

*PDF pp. 19–22* · [read online](https://perelmanai.github.io/atg/book.pdf#page=19)

Flatten across a cut of the sites and take matrix rank. Local maps never raise cut rank, and for products of shared labels log cut rank is the sum of log sizes of labels crossing the cut. But tensors with identical cut ranks can still differ in cost, which motivates finer measurements.

**Cut rank of shared labels**  
Cut rank and its monotonicity under restriction; the crossing-label formula (Theorem 2.3)  
*Terms:* cut, flattening, cut rank, monotonicity, crossing-label formula  
→ PDF p. 20 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=20)

**Tensors with identical cut ranks**  
The three-way diagonal against the little Coppersmith–Winograd tensor (three pairwise wires): every nontrivial cut rank equals d for both, yet the geometric rules to come give them costs 3/2 log d and about log d. Also the block structure of a flattening and its Frobenius norm, used again in Chapter 8  
*Terms:* little Coppersmith–Winograd tensor, row support, block matrices, Frobenius norm, limits of cut rank  
→ PDF p. 21 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=21)


---

<a id="ch4"></a>
## 3. Constructing tensors

*PDF pp. 23–27* · [read online](https://perelmanai.github.io/atg/book.pdf#page=23)

Constructions with matching lower bounds: the addition table of two bits needs a shared label of size 3 over ℝ (4 with nonnegative maps); polynomial interpolation multiplies polynomials with m + n − 1 terms; and which site can compute a parity with an extra wire.

**Addition with and without subtraction**  
The cost of adding two bits, with and without subtraction (Theorem 3.1)  
*Terms:* addition table, nonnegative rank, Theorem 3.1  
→ PDF p. 23 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=23)

**Polynomial interpolation**  
Polynomial multiplication by sampling and interpolation; the lower bound from the output cut; characteristic-two caveats  
*Terms:* interpolation, Karatsuba, polynomial multiplication  
→ PDF p. 24 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=24)

**Which site can test parity?**  
Testing parity: a site with access to both wires can route i ⊕ j to a fourth site  
*Terms:* parity, XOR, local test  
→ PDF pp. 25–26 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=25)


---

<a id="ch5"></a>
## 4. Mean width and perimeter

*PDF pp. 28–32* · [read online](https://perelmanai.github.io/atg/book.pdf#page=28)

The geometry: average the projected width of a set of points over directions. For a planar point set this normalised mean width Δ is half the perimeter of the convex hull, the cost of a label shared at those points. A third reader slightly off a segment costs only quadratically more.

**The half-perimeter formula**  
The half-perimeter formula Δ(I) = ½∫b_I(θ)dθ for convex polygons  
*Terms:* mean width, half-perimeter, convex hull, shadow  
→ PDF p. 28 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=28)

**Integrated cut rank**  
Integrated cut rank: averaging cut ranks over threshold lines gives a monotone, product-additive cost w(Y); the third-reader calculation √(1+h²) − 1; a Gaussian formula for the mean width that carries over to any dimension  
*Terms:* integrated cut rank, w(Y), third reader, Gaussian width, higher dimensions  
→ PDF p. 29 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=29)

**Direct sums and the limits of averaging**  
Gaussian mean-width form for higher dimensions; why averaging alone fails on direct sums  
*Terms:* Gaussian width, direct sum  
→ PDF pp. 30–31 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=30)


---

<a id="ch6"></a>
## 5. The asymptotic spectrum of tensors

*PDF pp. 33–37* · [read online](https://perelmanai.github.io/atg/book.pdf#page=33)

Strassen's asymptotic spectrum: functionals that are normalised, additive on direct sums, multiplicative on tensor products and monotone under restriction. Sums cost at most the maximum plus a log m overhead; from the cited strict spectral comparison (Strassen 1988) the chapter now proves that a spectral gap gives asymptotic restriction, and it proves that interpolating tensor powers extracts the lowest coefficient of a polynomial family at vanishing cost per copy.

**The cost of a sum**  
Spectral points and the bound H(ΣTᵢ) ≤ max H(Tᵢ) + a log m (Theorem 5.2)  
*Terms:* asymptotic spectrum, spectral point, Strassen, direct sum, tensor product  
→ PDF p. 34 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=34)

**Asymptotic restriction**  
Asymptotic restriction X ≲ Y: a subexponential number of blocks suffices; counting successes instead of strings. Strict spectral comparison is cited ([AT] Prop. 3.1, Strassen's duality), and a proof turns it into X ≲ Y  
*Terms:* asymptotic restriction, subexponential, strict spectral comparison, Strassen duality  
→ PDF p. 34 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=34)

**Interpolation of tensor powers**  
Interpolating (a + tb)^⊗3 − a^⊗3 to get the W tensor at rank 2 per sample; take powers first so one polynomial of degree dn needs only dn + 1 samples (Theorem 5.5, proved)  
*Terms:* W tensor, border rank, interpolation, degeneration, Theorem 5.5  
→ PDF pp. 35–36 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=35)


---

<a id="ch7"></a>
## 6. Moving and copying labels

*PDF pp. 38–45* · [read online](https://perelmanai.github.io/atg/book.pdf#page=38)

Placing sites in the plane, with the half-perimeter cost now derived rather than assumed. The one cited input is the Euclidean-tensor paper's theorem that compatible measurements exist at every placement, jointly convex in the positions, with a binary wire costing its length. This version then proves the rest: moving a leg costs at most distance × log dimension; copying a readable label costs at most the increase in mean width (now proved, [EG] Prop. 5.2); a shared bit on a triangle costs exactly half the perimeter (Behrend's progression-free sets for the upper bound, a Minkowski hexagon for the lower); the three-way diagonal and the little Coppersmith–Winograd tensor separate; and a readable label obeys an entropy bound, with the word count done without Stirling.

**The transport inequality**  
Compatible planar measurements (cited, [EG] Thm 1.1, [AT] Thm 1.1), joint convexity and its consequences (translation invariance, a reader inside the hull adds nothing); the transport inequality (Theorem 6.2) and grid discretisation  
*Terms:* compatible measurements, placement, Euclidean tensor geometry, joint convexity, geometric tensor functional, transport inequality, grid  
→ PDF p. 39 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=39)

**Copying readable labels**  
Copying a label readable at A to more sites costs at most [δ(A∪B) − δ(A)] log q (Theorem 6.3), proved by interpolation and two degenerations; submodularity of δ. Then why a triangle costs half its perimeter: Behrend's set without 3-term progressions builds the label from three edge wires, and T + (−T) is a hexagon whose sides add their lengths. Y and U separate (9 against under 8.36 at d = 64)  
*Terms:* readable label, copying, Theorem 6.3, submodularity, Behrend, Minkowski sum, half-perimeter, δ(I) = Δ(I)  
→ PDF pp. 40–42 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=40)

**Word counts and entropy**  
Counting words with fixed symbol counts: the multinomial coefficient is about 2^{nh(p)}, bounded above and below by an elementary die-roll argument without Stirling  
*Terms:* multinomial, Shannon entropy, method of types  
→ PDF p. 43 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=43)

**Entropy of a readable label**  
The entropy inequality H(T) ≥ Δ(A)h(p) + Σ pⱼH(Tⱼ) (Theorem 6.4)  
*Terms:* entropy inequality, mixture of labels, Theorem 6.4  
→ PDF p. 44 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=44)


---

<a id="ch8"></a>
## 7. Choosing a placement

*PDF pp. 46–49* · [read online](https://perelmanai.github.io/atg/book.pdf#page=46)

Using the free choice of placement to prove impossibility: to rule out building a label from a few alternatives, choose the triangle that minimises the largest competing cost, then check that the lengths can occur. Flat (degenerate) triangles, ellipses of constant gain and the quadratic cost of a third reader.

**Minimizing the largest wire cost**  
Minimising the largest wire cost; the bound d ≤ 3⁵ for the example  
*Terms:* placement, optimisation, triangle inequality  
→ PDF p. 46 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=46)

**When is a flat triangle optimal?**  
When the optimal triangle is flat  
*Terms:* flat triangle, degenerate  
→ PDF p. 47 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=47)

**The cost of a third reader**  
The gain g(C) = √(1+h²) − 1 along ellipses with foci A, B, and how n bits make a quadratic gain absorb logarithmic costs (used in Chapter 14)  
*Terms:* ellipse, gain, third reader  
→ PDF p. 48 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=48)


---

<a id="ch9"></a>
## 8. Norm and divisibility errors

*PDF pp. 50–54* · [read online](https://perelmanai.github.io/atg/book.pdf#page=50)

Arithmetic enters: approximate Y = Z + G + L with Z on the grid 2^−b ℤ, G divisible by 2^q, and L small in Frobenius norm. A rank-one approximation of the identity shows such pairs can hide a lot, but only with denominators growing with dimension; a determinant bounded below by divisibility and above by Hadamard gives the matrix two-error theorem.

**A rank-one approximation to the identity**  
Two-error decompositions and a rank-one near-identity  
*Terms:* two-error decomposition, divisible error, norm error, dyadic, rank one, identity  
→ PDF p. 50 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=50)

**Denominators in the rank-one construction**  
Denominator growth b ≈ q(r − 1) in that construction  
*Terms:* denominators  
→ PDF p. 51 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=51)

**Two bounds on a determinant**  
A minor is a nonzero dyadic number divisible by a large power of 2 yet bounded by Hadamard's inequality  
*Terms:* determinant, Hadamard inequality  
→ PDF p. 51 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=51)

**The matrix two-error theorem**  
The matrix two-error theorem: rank lower bound in terms of b, q, ε  
*Terms:* two-error theorem, matrix rank  
→ PDF pp. 52–53 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=52)


---

<a id="ch10"></a>
## 9. The two-error theorem

*PDF pp. 55–59* · [read online](https://perelmanai.github.io/atg/book.pdf#page=55)

The tensor version: on a placement, a target of cost w(Y) approximated with both kinds of error still forces the approximant's planar supremum P(Z) close to w(Y), up to losses vanishing with b/q and ε. Applied per copy it shows wire networks cannot be much cheaper than the label they approximate, with a worked finite example.

**The planar two-error bound**  
The planar supremum P and the planar two-error bound (cited from [AT] Theorem 1.1); the exact modulo-2 special case  
*Terms:* planar supremum, two-error theorem  
→ PDF p. 55 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=55)

**Wire capacity per copy**  
Wire capacity per copy (Theorem 9.3)  
*Terms:* wire capacity, tensor power  
→ PDF p. 56 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=56)

**A finite example on the unit triangle**  
A finite example with n = 1000: some summand must use at least 1419 unit wires  
*Terms:* finite example, unit triangle  
→ PDF pp. 57–58 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=57)


---

<a id="ch11"></a>
## 10. Modular comparison

*PDF pp. 60–65* · [read online](https://perelmanai.github.io/atg/book.pdf#page=60)

A guided outline of the manuscripts' proof of the refined two-error bound. Expand many copies, discard terms with too many norm errors (they are tiny) or too many divisible errors (they vanish dyadically), and bound what remains through a box of check-and-copy tiles whose boundary grows slower than its volume. It now also outlines how the manuscripts build the modular spectral plane the bound needs.

**Thresholds for discarding terms**  
Modular comparison X ⪯_M Y and the two thresholds α, β with α + β < 1  
*Terms:* modular comparison, thresholds, binomial tail  
→ PDF p. 61 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=61)

**Boundary data in a network of tiles**  
Boundary data in a network of tiles: why a box of copies beats a plain product  
*Terms:* tiles, boundary, check, copy  
→ PDF p. 61 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=61)

**The order of contraction**  
The order of contraction along a generic direction  
*Terms:* contraction order  
→ PDF p. 62 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=62)

**Random signs and norm estimates**  
Random signs and root-mean-square norm estimates for the discarded tail  
*Terms:* random signs, norm estimate  
→ PDF p. 63 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=63)

**The refined two-error bound**  
The refined estimate θ(w − P(Z)) ≤ αK_L + βK_G + Δh (cited, [AT] Theorem 8.1). New: an outline of why a modular spectral plane exists, by geodesic extension, nonpositive (CAT(0)) curvature and an induction on flats where cube exclusion drives a compression argument ([EG] §§3–4, [AT] §§5–15)  
*Terms:* refined two-error bound, Theorem 8.1, modular spectral plane, geodesic extension, CAT(0), k-flat  
→ PDF p. 64 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=64)


---

<a id="ch12"></a>
## 11. Field traces and arithmetic transfer

*PDF pp. 66–70* · [read online](https://perelmanai.github.io/atg/book.pdf#page=66)

Number fields: embeddings and traces. If one conjugate of an algebraic tensor approximates the target and another is close to something cheap, their trace is divisible, so the two-error theorem transfers a lower bound from one embedding to another. Polynomial certificates trade rounding accuracy against denominator bits.

**Transfer over a quadratic field**  
Transfer over ℚ(√2): T⁺ + T⁻ is even, so −V is an approximant with a divisible error  
*Terms:* number field, embedding, trace, conjugate, ℚ(√2)  
→ PDF p. 67 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=67)

**Uniform polynomial certificates**  
Uniform polynomial certificates and the accuracy/denominator trade-off  
*Terms:* polynomial certificate, rounding, denominators  
→ PDF p. 67 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=67)

**The transfer theorems**  
The transfer theorems (cited, [AT] §16)  
*Terms:* transfer theorem  
→ PDF pp. 68–69 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=68)


---

<a id="ch13"></a>
## 12. Arithmetic bounds on slice rank

*PDF pp. 71–75* · [read online](https://perelmanai.github.io/atg/book.pdf#page=71)

Slice rank: the fewest terms each of the form vector ⊗ matrix needed to write a tensor. The planar cost gives an upper bound log d + log r + (3/2) log 3 for slice-rank-r tensors, so a target of cost (3/2) log d needs many slices; trace transfer extends this to a second embedding.

**Who needs the slice number?**  
Why slice rank, and the cap-set connection  
*Terms:* slice rank, cap set  
→ PDF p. 72 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=72)

**A quantitative slice rank bound**  
A quantitative slice-rank bound from orienting slices on the unit triangle  
*Terms:* slice rank bound, orientation  
→ PDF p. 72 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=72)

**Slice rank at a second embedding**  
Slice rank at a second embedding via the trace decomposition  
*Terms:* second embedding, trace decomposition  
→ PDF pp. 73–74 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=73)


---

<a id="ch14"></a>
## 13. Heights and adelic comparison

*PDF pp. 76–83* · [read online](https://perelmanai.github.io/atg/book.pdf#page=76)

Heights and the product formula: p-adic absolute values balance the usual one, so the height of an array is a sum of local log norms over all places. The chapter now proves the adelic inequality for integer matrices from the Smith normal form ([SAC] §1), cites the general adelic comparison inequality bounding the sum of local gaps between a tensor's cost and its local measurements by its height, and proves that each place may choose its own approximant (the placewise choice abc uses).

**Height and scale invariance**  
Height and scale invariance; p-adic absolute values  
*Terms:* height, p-adic absolute value, scale invariance  
→ PDF p. 77 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=77)

**Places of a number field**  
Places of a number field and the product formula  
*Terms:* places, number field, product formula  
→ PDF p. 77 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=77)

**The adelic comparison inequality**  
The adelic inequality for integer matrices, proved in four lines from the Smith normal form (Theorem 13.3); the general adelic comparison inequality (cited, [AC] Theorem A.1) and the local gaps as a finite global budget  
*Terms:* adelic comparison, Smith normal form, Theorem 13.3, Theorem A.1, local gap  
→ PDF pp. 78–79 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=78)

**A diagonal matrix at one prime**  
A diagonal matrix at one prime; soft maxima  
*Terms:* diagonal matrix, soft maximum  
→ PDF p. 80 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=80)

**Local choices of approximants**  
Placewise choice of approximants (Theorem 13.5, now proved by expanding tensor powers at each place and splitting at a threshold, as in Chapter 10); the penalty does not depend on the length of the list  
*Terms:* placewise choice, Theorem 13.5, threshold  
→ PDF pp. 81–82 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=81)


---

<a id="ch15"></a>
## 14. The Leopoldt and Gross–Kuz'min conjectures

*PDF pp. 84–88* · [read online](https://perelmanai.github.io/atg/book.pdf#page=84)

First application, as a guide: the regulator of p-adic logarithms of units. A cited weak p-adic Schanuel theorem turns a vanishing regulator into a polynomial identity, then an 'inspection' tensor with inactive coordinates gives a strict saving that tensor powers amplify into a contradiction.

**Local norms and logarithms**  
Units, the p-adic logarithm, and the cited weak p-adic Schanuel theorem ([LG] Theorem 1.1)  
*Terms:* units, Dirichlet unit theorem, p-adic logarithm, regulator, p-adic Schanuel  
→ PDF p. 84 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=84)

**A tensor for bitwise inspection**  
A tensor for bitwise inspection with stations along a path  
*Terms:* inspection tensor, stations  
→ PDF p. 85 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=85)

**Amplifying the saving by tensor powers**  
Repeated blocks, low-rank corrections, and amplification by tensor powers  
*Terms:* inactive coordinates, amplification  
→ PDF p. 86 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=86)

**Leopoldt's conjecture in a totally real cubic field**  
Leopoldt's conjecture for a totally real cubic field as a worked case  
*Terms:* Leopoldt conjecture, totally real cubic  
→ PDF p. 87 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=87)


---

<a id="ch16"></a>
## 15. The abc conjecture

*PDF pp. 89–93* · [read online](https://perelmanai.github.io/atg/book.pdf#page=89)

abc, as a guide to [ABC]: for each triple a + b = c build three integer 'probe' matrices; at each place take the smallest, and repeated prime factors make the total log norm negative, impossible for a single matrix. The proof hides an exceptional triple at an unknown position in a list and bounds the cost of revealing it from both sides.

**Three probes for an abc triple**  
Three probes for a triple; radical, height and the cited classical abc statement  
*Terms:* abc conjecture, radical, Szpiro, probe matrices, height  
→ PDF p. 90 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=90)

**The hidden-position test**  
The hidden-position test: interpolation with congruence conditions selects a designated triple  
*Terms:* hidden position, interpolation, congruence  
→ PDF p. 90 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=90)

**Bounds for the position test**  
Upper bound by a pigeonhole on the cost increase along the list; lower bound from adelic comparison  
*Terms:* pigeonhole, adelic comparison, decoder  
→ PDF pp. 91–92 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=91)


---

<a id="ch17"></a>
## 16. The Riemann hypothesis

*PDF pp. 94–98* · [read online](https://perelmanai.github.io/atg/book.pdf#page=94)

RH, as a guide to [RH]'s treatment of ℚ: an off-line zero would bias prime counts in progressions enough that revealing extra base-q digits of the relevant integers becomes almost free, while the tensor geometry forces a gain that grows with the number of digits. The two estimates collide.

**The rank gain from an extra digit**  
Rank gain from an extra digit, with and without auxiliary residue data  
*Terms:* extra digit, rank gain, base q, auxiliary data  
→ PDF p. 95 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=95)

**Zeros and the distribution of primes**  
Zeros and the distribution of primes: an off-line zero as an excess in prime counts, made simultaneous across directions  
*Terms:* explicit formula, off-line zero, primes in progressions  
→ PDF p. 96 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=96)

**Bounds on the gain from extra digits**  
The upper and lower bounds on the gain from extra digits (cited, [RH] Theorems 5.5–5.6)  
*Terms:* Dedekind zeta, ERH, Theorems 5.5 and 5.6  
→ PDF pp. 96–97 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=96)


---

<a id="ch18"></a>
## 17. Schanuel's conjecture and odd zeta values

*PDF pp. 99–103* · [read online](https://perelmanai.github.io/atg/book.pdf#page=99)

Schanuel and odd zeta values, as a guide to [MO], [SC], [OZ]: a polynomial relation at a period matrix persists on its monodromy orbit, so orbit dimension bounds transcendence degree; comparing filtrations by order of vanishing simultaneously, and the fixed-line test for logarithms, complete the argument. Pairs with this site's [Schanuel breakdown](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/openai-schanuel-conjecture).

**Monodromy and polynomial relations**  
Schanuel's statement, e and π, and relations on monodromy orbits (cited, [MO] Theorem 7.3)  
*Terms:* Schanuel conjecture, monodromy, orbit, transcendence degree  
→ PDF p. 100 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=100)

**Simultaneous comparison of filtrations**  
Why both tests must act on one pair: simultaneous comparison of filtrations and mean order  
*Terms:* filtration, order of vanishing, mean order  
→ PDF p. 100 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=100)

**Logarithms with moving endpoints**  
Logarithms with algebraic and moving endpoints; the fixed-line test  
*Terms:* logarithms, paths, fixed-line test  
→ PDF p. 101 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=101)

**Algebraic independence of odd zeta values**  
Algebraic independence of ζ(3), ζ(5), …: orbit bound plus identifying the acting group  
*Terms:* odd zeta values, algebraic independence  
→ PDF p. 102 in [the PDF](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=102)

