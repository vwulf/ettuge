<a id="ch1"></a>
# Arithmetic Tensor Geometry Done Right

> @perelman020306 · "An undergraduate introduction" · December 2026, version 4 (Dec 15) · 125 pages, a prologue and 17 chapters with worked solutions · [online PDF](https://perelmanai.github.io/atg/book.pdf) · [book site](https://perelmanai.github.io/atg/) · [the PDF in Drive](https://drive.google.com/file/d/17ezWGGCDak5Qa6vovKzmWSU0nNDQC5Ij/view)

PDF page = printed page. **What this book is.** An unofficial, pseudonymous textbook on the machinery behind OpenAI's Nov 24 and Dec 11–12, 2026 manuscripts (*Euclidean geometry in the asymptotic spectrum of tensors*, *Arithmetic tensor geometry*, *Adelic comparison*), written in the style of Axler's *Linear Algebra Done Right*, which it credits. It is not by OpenAI; most of the site's commits are signed "Codex", so it is likely largely AI-written. It proves the elementary results itself and marks results taken from the manuscripts as cited (green boxes). Its own scope note: Chapter 10 and Part III are reading guides to the preprints, and "these independent notes do not certify their claims." Not peer-reviewed. Problem sets, the hints page and the worked solutions (pp. 104–122) are not broken out; source notes are on pp. 123–124. Summaries are in our own words. See [Math ch7](https://vwulf.github.io/ettuge/Deep-Dives/math/ch7#tensor-geometry-map) for how much of OpenAI's release rests on this one theory.

**What changed in version 4.** The book grew from 102 to 125 pages; apart from the prologue, the chapters and sections are the same. New: a prologue, Chapter 0, that previews the whole theory; a goal box, proof-strategy notes and prediction prompts in every chapter, plus reading paths. Several results that were cited are now proved: copying a readable label (Ch. 6), why a shared bit on a triangle costs half the perimeter (Ch. 6), asymptotic restriction from a spectral gap (Ch. 5), the adelic inequality for integer matrices and the placewise choice (Ch. 13). Chapter 10 adds an outline of how the modular spectral plane is built. Page numbers here follow version 4; the earlier version is still in Drive ([earlier version PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view)).

**New after the book (Dec 19).** Four OpenAI papers (family 386) run this machinery at research strength: [RH for elliptic curves and their symmetric powers](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/arithmetic-tensor-geometry-done-right/ch19), which copies Weil's proof without ever building the surface Spec ℤ ×_𝔽₁ Spec ℤ; the [BSD rank conjecture over ℚ](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/arithmetic-tensor-geometry-done-right/ch20); [finiteness of Tate–Shafarevich groups](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/arithmetic-tensor-geometry-done-right/ch21) of abelian varieties over number fields; and the [Tate conjecture for divisors in characteristic p](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/arithmetic-tensor-geometry-done-right/ch22), with full BSD over function fields. On Dec 25 eight more papers (family 387) claimed the [full BSD conjecture over number fields](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/arithmetic-tensor-geometry-done-right/ch23), exact leading coefficient included. On Dec 31, 39 more (family 389) claimed to build [the arithmetic tensor curve](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/arithmetic-tensor-geometry-done-right/ch24) itself, and with it the grand Riemann hypothesis and Langlands for GLₙ.

**Going further with proofs (Dec 22).** A separate two-volume graduate text covers the same theory with full proofs: [Arithmetic Tensor Geometry I](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/arithmetic-tensor-geometry-1-multilinear-algebra) and [II, The Modular Plane](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/arithmetic-tensor-geometry-2-modular-plane).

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
19. [Beyond the book: RH for elliptic curves and their symmetric powers](ch19): OpenAI's Dec 19 manuscript, which uses this machinery to build a synthetic intersection theory on the 'arithmetic square' Spec ℤ ×_𝔽₁ Spec ℤ and copy Weil's proof for curves: the idea, the 12 chapters, and how it relates to the book.
20. [Beyond the book: the BSD rank conjecture over ℚ](ch20): OpenAI's Dec 19 proof that rank E(ℚ) equals the order of vanishing of L(E, s) at 1, both inequalities via synthetic intersections of Frobenius graphs.
21. [Beyond the book: finiteness of Tate–Shafarevich groups](ch21): OpenAI's Dec 19 proof that Ш is finite for every abelian variety over a number field, a metric pigeonhole on a cone of filtrations.
22. [Beyond the book: the Tate conjecture for divisors in characteristic p](ch22): OpenAI's Dec 19 proof via Brauer classes, rank drops and a communication lower bound from the asymptotic spectrum; full BSD over function fields. Ends with a table of how the four papers fit together.
23. [Beyond the book: the full BSD conjecture](ch23): OpenAI's eight Dec 25 papers, which turn the synthetic intersections into a cohomology theory and compute one determinant twice, from the Euler product and from periods, heights and Ш.
24. [Beyond the book: the arithmetic tensor curve](ch24): OpenAI's 39 papers of Dec 31, which build a geometric base for each number field where primes are closed orbits of a flow, and claim the grand Riemann hypothesis, Ramanujan and Langlands for GLₙ.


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

RH, as a guide to [RH]'s treatment of ℚ: an off-line zero would bias prime counts in progressions enough that revealing extra base-q digits of the relevant integers becomes almost free, while the tensor geometry forces a gain that grows with the number of digits. The two estimates collide. For the Dec 19 sequel that proves RH for elliptic curves and their symmetric powers by Weil's other route, intersecting Frobenius graphs, see [Beyond the book](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/arithmetic-tensor-geometry-done-right/ch19).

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



---

<a id="ch19"></a>
## Beyond the book: RH for elliptic curves and their symmetric powers (Dec 19)

> OpenAI · *The Riemann hypothesis for elliptic curves over ℚ and their symmetric powers* · December 19, 2026 · 988 pages, 12 chapters in three parts · [paper PDF on GitHub](https://github.com/openai/math/blob/main/preprints/The-Riemann-hypothesis-for-elliptic-curves-over-Q-and-their-symmetric-powers-December-19-2026/paper.pdf) · [manuscript page](https://github.com/openai/math/tree/main/preprints/The-Riemann-hypothesis-for-elliptic-curves-over-Q-and-their-symmetric-powers-December-19-2026) · [family 386](https://github.com/openai/math/blob/main/CONTENTS.md#family-386) · [Lean scope](https://github.com/openai/math/blob/main/lean/docs/386.md)

PDF page = printed page. **Why it is here.** This manuscript is not part of the book: it came out four days after version 4, in the same OpenAI family as the claimed proofs of the [Birch and Swinnerton-Dyer rank conjecture](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/arithmetic-tensor-geometry-done-right/ch20) and [finiteness of Tate–Shafarevich groups](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/arithmetic-tensor-geometry-done-right/ch21), which both "use estimates developed here", and the [Tate conjecture for divisors](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/arithmetic-tensor-geometry-done-right/ch22). It belongs on this page because its whole first part is the book's machinery at research strength. It cites the Euclidean-tensor paper [ET], *Arithmetic tensor geometry* [AR], *Adelic comparison* [AH], *Simultaneous adelic comparison* [SA] and OpenAI's ERH paper as inputs, and its Chapter 3 opens with placed tensors, restriction by a linear map at each point and a value of s·log(rank) for a matrix at distance s: Chapters 1, 5 and 13 of the book. **Status.** An OpenAI preprint, not peer-reviewed. OpenAI's Lean guide says the case m = 1 (every zero of Λ(E, s) has real part 1) is proved in Lean as part of the BSD rank argument, and that the symmetric powers m ≥ 2 are *not* formalized. We have not built the Lean code. The page went round on X as a screenshot of p. 4 captioned "The Definition™ wants to reveal itself…"; that page is the core idea below. Summaries are in our own words.

**The claim.** For every elliptic curve E over ℚ and every m ≥ 1, all zeros of the completed L-function of Sym^m E lie on Re s = (m+1)/2 (Theorem 1.3; m = 1 is Theorem 1.1, the critical line Re s = 1). For E itself it also recovers the analytic rank at s = 1 as a limit of arithmetic degrees, without using BSD (Theorem 1.10). A practical corollary the paper names: the effective Sato–Tate count of Rouse–Thorner for non-CM curves of square-free conductor, which assumed RH for every symmetric power, no longer needs that hypothesis.

### The idea in one page: Weil's proof without the surface

*PDF pp. 3–13* · [paper PDF](https://github.com/openai/math/blob/main/preprints/The-Riemann-hypothesis-for-elliptic-curves-over-Q-and-their-symmetric-powers-December-19-2026/paper.pdf)

**Over a finite field, RH is an intersection count.** On a curve B over 𝔽_q, the points of B(𝔽_{qⁿ}) are where the graph of Fⁿ meets the diagonal in B × B. Weil's proof bounds the error term with the Hodge index theorem on that surface. Over ℚ the analogue would be Spec ℤ ×_{𝔽₁} Spec ℤ, which nobody knows how to build. The paper's move is never to build it.  
*Terms:* Frobenius graph, diagonal, Hodge index theorem, 𝔽₁, arithmetic square  
→ PDF pp. 3–4

**Project to one factor (the screenshot page).** Project B × B to the second factor. Above a point y, the graph of Fⁿ and the diagonal pick out Fⁿy and y. For a very ample L, evaluating a section at both gives a bundle map H⁰(B, L) ⊗ 𝒪_B → (Fⁿ)*L ⊕ L. You can prescribe the two values independently except where Fⁿy = y, where they must agree. So the intersection number on the surface is the *failure of surjectivity* of a map on one copy of B. Example 1.6 (pp. 8–9) does this on C × C for the reduction C of E: the kernel K_w(D) of evaluation along a sum of graphs has −deg K_w(D) − (w − µ)ν equal to the height −(D°)²/2, the quantity Hodge index makes nonnegative.  
*Terms:* projection to one factor, evaluation map, failure of surjectivity, kernel bundle K_w(D), height  
→ PDF pp. 4, 8–9

**Synthetic arithmetic intersection theory.** Keep one Spec ℤ and build over it, directly, the data that pushforward from the square would give: the other factor appears only through its spaces of sections, and the graphs only through the maps that evaluate them. These live in a "coherent arithmetic category" built from lattices (ℚ-linear, abelian, with real-valued rank and degree; Chapter 5). Positive real *frequencies* e^t replace the Frobenius degrees qⁱ. When two frequencies differ by a factor pʲ, i.e. log frequencies differ by j·log p, the paper looks for congruences at p between the two evaluations; these play the role of intersection points above p, and a cokernel of length k at p costs k·log p of degree, as an index does for ordinary lattices.  
*Terms:* synthetic intersection theory, coherent arithmetic category, log frequency, band of frequencies, congruence at p  
→ PDF pp. 4, 9

**Getting the trace, not just the count.** On C × C at a good prime, the graph of the j-th power of Frobenius meets the diagonal in #C(𝔽_{pʲ}) points, and pʲ + 1 minus that count is the trace a_{p,j}. To see the trace and not just the count, each restriction also carries a *phase* γ in a group G of unit quaternions (SU(2), or the normalizer of the circle for CM curves). Crossing at p moves (t, γ) to (t + j·log p, γ·h_pʲ) with 2·Re(h_pʲ) = b(pʲ), the normalized trace (Definition 1.7, Theorem 9.1). It matters that the rotation for pʲ is the j-th power of the one for p; quaternions are used because Re(hʲ) = cos(jθ) when Re h = cos θ.  
*Terms:* phase, unit quaternions, SU(2), Pin(2), Frobenius rotation h_p, normalized trace  
→ PDF pp. 9–10

**A profile and its three degrees.** A *profile* P on ℝ × G says how thick each restriction is. Its mass µ = ∫P, comass ν = ∫e^t P and mixed degree q(P) = ∫e^{t/2} γ P stand for Σnᵢ, Σnᵢpⁱ and Σnᵢπ_pⁱ on the elliptic square. Swapping the two factors reverses the profile and swaps µ with ν.  
*Terms:* profile, mass, comass, mixed degree, reversed profile  
→ PDF p. 10

**Global lower bound against local upper bound.** The *energy* E(P, w − µ) = −d(K_w(P)) − (w − µ)ν ≥ 0 is the analogue of the Hodge index inequality (1.5). It is proved by recovering the symmetry between the two factors from data on one of them (Theorem 10.19). The local intersections give the opposite bound: summing the overlaps at all good primes gives R(P), and R(P) − µν ≤ Σ ξ(P_I) (1.6).  
*Terms:* energy, global degree bound, symmetry of the two factors, local savings, R(P)  
→ PDF pp. 10–11

**From one-sided bounds to the critical line.** Local savings have a fixed sign but traces don't. So the paper uses two short intervals with thicknesses 2 + u(γ) and 2 ± v(γ): the scalar part stays fixed while the trace term flips sign, giving |B| ≤ C − A. Applied to the four quaternion coordinates, this bounds S_h(d) = Σ (log p / pʲ)·a_{p,j}·(h − |d − j·log p|)₊ by O(1) uniformly in d (1.2). Then the Laplace transform of S_h is holomorphic on Re z > 0 (1.3), so −L′/L has no pole right of the line. For symmetric powers, the matrix entries of the m-th representation replace the four coordinates.  
*Terms:* two-interval test, sign reversal, triangular weight, Laplace transform, explicit formula  
→ PDF pp. 6–7, 12

**The analytic rank as a degree.** Spread the restrictions over a long interval ("waves", Definition 1.9). Then the energy tends to r_an·|q(P)|², and for I = (−L, 0), −d(K_{µ+1}(P)) = r_an + O(1/L). So the order of vanishing at the center is a limit of arithmetic degrees (Theorem 1.10). This is the link to the BSD papers.  
*Terms:* wave, analytic rank, central order, degree at finite width  
→ PDF pp. 13–14

### Chapter by chapter

| Chapter | PDF pages | What it does |
| --- | --- | --- |
| 1. Introduction | 1–16 | Statements, the sketch above, and a table of where each main result's proof ends (p. 15) |
| **Part I. Arithmetic lattices and their degrees** | | |
| 2. Filtrations, specialization and height | 17–111 | A geometry of filtrations with real ranks; a height inequality and the product formula for intersections (Theorem 2.34): the excess of a reduced intersection over its generic rank is bounded by heights, as the determinant bounds the overlap of two lines mod pᵏ |
| 3. Adelic comparison and prescribed divisibility | 112–308 | The book's territory. Placed tensors and restriction (3.1), adelic comparison for tensors (Theorem 3.5), sections with prescribed divisibility at many primes from ERH-controlled interpolation (Theorem 3.24), and a Gaussian law for switching two identity tensors (Prop. 3.154, singled out as of independent interest) |
| 4. Simultaneous approximation of arithmetic lattices | 309–486 | One approximation that keeps ranks, heights and reductions of many subspaces at once (Theorem 4.41), the higher-dimensional form of [SA]'s planar result |
| 5. Arithmetic vector bundles and reduction at a prime | 487–545 | The category where rank and degree live (Theorem 5.29) and a splitting theorem after tensoring (Theorem 5.65) |
| **Part II. Synthetic intersection theory on the arithmetic square** | | |
| 6. Evaluation on frequency bands and at points of an elliptic curve | 546–712 | The evaluation maps T(w) → S_{I,c}(w) for all widths and short bands at once (Theorem 6.50); multiplying the frequency by p acts on coefficients by inverse Frobenius (6.18) |
| 7. Multiplication by sections on powers of an elliptic curve | 713–817 | Makes sections act by multiplication, so linear relations among products act as zero (Theorem 7.2) |
| 8. Quaternionic forms from an auxiliary elliptic curve | 818–872 | Brings in y² = x³ − x: at primes inert in ℚ(i), Frobenius swaps the two actions of ℤ[i], giving a second direction and tests labelled by any unit quaternion (Theorem 8.2) |
| 9. Frobenius graphs and local intersection estimates | 873–931 | The phase and its Frobenius rotation h_p (Theorem 9.1, using Sato–Tate or Hecke for the angular law) and the degree saved at each prime power (Prop. 9.46) |
| **Part III. The critical line and the order of vanishing** | | |
| 10. Symmetry of the two factors and the global degree bound | 932–966 | Swapping the factors on one copy of Spec ℤ: H(K_w(P), v) = H(K_v(P̌), w), hence energy ≥ 0 (Theorem 10.19) |
| 11. Sums of Frobenius traces and the critical line | 967–978 | The two-interval cancellation (11.4) and the critical line for every symmetric power (Theorem 11.17, p. 975) |
| 12. The analytic rank and uniform estimates for prime sums | 979–983 | Analytic rank from arithmetic degrees (12.1) and Gaussian truncation in prime sums (Theorem 12.3) |

### How it relates to the book

- **Same engine, new chassis.** The book's two-error theorem, adelic comparison and heights (Chapters 8–13) are, in the paper, the tools that make arithmetic lattices behave like bundles with degrees (Part I). What is new is Part II: those lattices are used to *fake an intersection theory* on a surface that does not exist.
- **Two routes to RH.** The book's Chapter 16 follows [RH]'s treatment of ℚ, where an off-line zero makes extra base-q digits nearly free while tensor geometry forces a gain that grows with the digits. This paper takes the other classical route, Weil's for curves: a positivity (energy ≥ 0) on the square versus local intersection counts. Both end in an upper bound against a lower bound on one quantity, the book's four-step template (Chapter 0).
- **ERH is an input.** The scalar prime sum and the divisibility packets use the extended Riemann hypothesis for Dedekind zeta functions (Lemma 3.20), so this result sits downstream of the Dec 11–12 papers in [Math ch7](https://vwulf.github.io/ettuge/Deep-Dives/math/ch7#tensor-geometry-map). It stands or falls with them.
- **"The Definition™".** The paper's success depends on whether the lattice-built evaluation maps and their congruences really behave like intersection theory (Theorem 6.50, Theorem 9.1, Theorem 10.19). Those are the three places to read first if you want to test it.
- **Shtukas?** The X post that circulated this family (Przemek Chojecki, with the p. 4 screenshot) read the proofs as alluding "to shtukas over Spec(ℤ)… computing heights on 'Spec ℤ × Spec ℤ'". That is the poster's interpretation: none of the four papers mentions shtukas, Drinfeld or Lafforgue (we searched the text). The analogy is still apt. A shtuka over a curve X/𝔽_q is a bundle on X × S together with an identification, away from finitely many "legs", with its pullback by Frobenius; it is data living on the graph of Frobenius in a product. These papers work with exactly such graphs on C × C, and over ℚ replace the missing product Spec ℤ ×_𝔽₁ Spec ℤ by one copy of Spec ℤ plus evaluation maps and congruences. The [Sha paper](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/arithmetic-tensor-geometry-done-right/ch21) puts it as "the square is synthetic… without assuming the existence of a product over a field with one element". *Update, Dec 31:* OpenAI's next series does name shtukas as the model for its key step; see [ch24](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/arithmetic-tensor-geometry-done-right/ch24).


---

<a id="ch20"></a>
## Beyond the book: the BSD rank conjecture over ℚ (Dec 19)

> OpenAI · *On the Birch and Swinnerton-Dyer Conjecture for elliptic curves over ℚ* · December 19, 2026 · 896 pages, 16 chapters in two parts · [paper PDF on GitHub](https://github.com/openai/math/blob/main/preprints/On-the-Birch-and-Swinnerton-Dyer-Conjecture-for-elliptic-curves-over-Q-December-19-2026/paper.pdf) · [manuscript page](https://github.com/openai/math/tree/main/preprints/On-the-Birch-and-Swinnerton-Dyer-Conjecture-for-elliptic-curves-over-Q-December-19-2026) · [family 386](https://github.com/openai/math/blob/main/CONTENTS.md#family-386) · [Lean scope](https://github.com/openai/math/blob/main/lean/docs/386.md)

PDF page = printed page. **Why it is here.** This is the headline paper of family 386, the one the X post calls "establishing BSD". It is built on top of the [RH paper](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/arithmetic-tensor-geometry-done-right/ch19) (its prefix "I" in Part II refers to that paper) and borrows the packing and simultaneous-interpolation theorems of the [Tate–Shafarevich paper](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/arithmetic-tensor-geometry-done-right/ch21). Its restriction families "use arithmetic tensor geometry", citing *Arithmetic tensor geometry* (Theorem 5.8) and *Simultaneous adelic comparison* (Theorem 1.3), and ERH for Dedekind zeta functions enters through the RH paper. It says explicitly that neither direction uses finiteness of Sha. **Status.** An OpenAI preprint, not peer-reviewed. OpenAI's Lean guide lists the rank equality as formalized (comparator statement BSD.lean). We have not built the Lean code. Summaries are in our own words.

**The claim.** For every elliptic curve E over ℚ, rank E(ℚ) = ord_{s=1} L(E, s) (Theorem 1.1), the rank conjecture in Wiles's Millennium Prize formulation. It is proved as two separate inequalities: m independent points force a zero of order at least m (Theorem 1.2, r_alg ≤ r_an), and a zero of order r yields r independent points (Theorem 1.3, r_an ≤ r_alg). The leading coefficient (periods, regulator, Tamagawa numbers, #Sha) is *not* determined in general; OpenAI's Oct 7 low-Selmer-corank paper gives the full formula only in coranks 0 and 1. (The [Dec 25 papers](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/arithmetic-tensor-geometry-done-right/ch23) claim it in general.) Applications in Chapter 16: Tunnell's congruent-number criterion becomes unconditional in the sufficient direction, and Stein's stopping rule for computing Mordell–Weil groups always terminates.

### The idea: points and zeros as intersections

*PDF pp. 3–11* · [paper PDF](https://github.com/openai/math/blob/main/preprints/On-the-Birch-and-Swinnerton-Dyer-Conjecture-for-elliptic-curves-over-Q-December-19-2026/paper.pdf)

**Independence from an intersection matrix.** Over a function field, a rational point on E is a section of the elliptic surface, hence a curve on a surface, and a nonsingular matrix of intersection numbers certifies that divisor classes are independent. Example 1.4: on a surface, prescribing a section's restrictions to two transverse curves C₁, C₂ costs exactly C₁·C₂ extra linear conditions, one for each crossing where the two restrictions must agree. For the diagonal and a Frobenius graph that number is a point count. The difficulty is that Frobenius graphs at different primes live on different surfaces; in the RH paper's synthetic intersection theory they share one source (a bundle of sections over Spec ℤ), and "agreement at an intersection point becomes a congruence between two evaluations", so congruences at many primes can be imposed on the same space of sections.  
*Terms:* elliptic surface, section as curve, intersection matrix, joint restriction, common source  
→ PDF pp. 3–4

**Point counts as conditions on sections.** On C × C for the reduction C of E at a good prime, (Γ₀ − H − V)·(Γ_j − pʲH − V) = −A(pʲ), where A(pʲ) = 1 + pʲ − #C(𝔽_{pʲ}) is the coefficient in L′/L (Example 1.5). Viewed over the second factor, joint evaluation f ↦ (f(Y), f(FʲY)) has a cokernel of length one at each fixed point. The explicit formula turns the order of vanishing into a weighted prime sum: T_L = −(2/L²) Σ A(pʲ) log p / pʲ · (L − j log p) → r_an (RH paper, Corollary 1.4). The weight L − j log p is a *triangular weight*: the overlap of an interval I of length L with its translate by j log p, the arithmetic stand-in for "M − j pairs of consecutive Frobenius graphs".  
*Terms:* Frobenius graph, fiber classes, explicit formula, T_L, triangular weight, frequency, common quotient (Definition 1.6)  
→ PDF pp. 5–6

**Points ⇒ vanishing (Part I).** Take m independent points. On a plane cubic, the linear forms vanishing at Q form a plane W_Q whose height is ½ log(x² + y² + z²); translating the vanishing condition from Q to Q + Pᵢ changes that height. Translate many conditions at once, in an orthonormal basis for the canonical height pairing, by a length t; the total change is Σ‖teᵢ‖² = mt². Arrange the changes in a table (rows = short intervals, columns = rounds of translation). Down a column, comparison with one global flag gives an upper bound m + Q, where Q collects coincidences of local conditions modulo primes. Along a row, an extra copy of each flag forces a lower bound 2m. So Q ≥ m. Averaging over auxiliary choices, the mean of Q tends to T_L, hence m ≤ r_an. The two-step correlation calculation is pleasing: with aₚ = 2√p cos θₚ, the normalized rates Uᵢ satisfy U_{i+2} − 2cos θₚ U_{i+1} + Uᵢ = 0, so E[UᵢU_{i+j}] = 2 cos(jθₚ) = p^{−j/2}A(pʲ), and the common quotient supplies the other p^{−j/2}.  
*Terms:* height of a space of sections, translation of flags, canonical height pairing, row and column bounds, 2m ≤ m + Q, simultaneous interpolation and packing  
→ PDF pp. 6–8

**Zeros ⇒ points (Part II).** Assume r_an = r > 0. On C × C, imposing vanishing to orders a, b along Δ and a Frobenius graph contributes ab(Δ·Γ) to ½(aΔ + bΓ)², so a point count is a coefficient of a quadratic form in orders of vanishing. The arithmetic analogue uses tensor products of two bundles of sections and a quaternionic phase γ (as in the RH paper); for a profile with mixed degree q, the limiting dimension is w₁w₂ − r|q|², so *r appears as a loss of dimension on coupling two variables*. Varying two mixed degrees together gives inner products, hence a random Gram matrix of rank ≤ 4r; a second-moment estimate (Lemma 10.80) shows rank exactly 4r with positive probability, and two commuting quaternion actions (ℍ ⊗ ℍ^op ≅ M₄(ℝ)) cut out r orthonormal directions.  
*Terms:* coupling loss, mixed degree, Gram matrix, second moment, ℍ ⊗ ℍ^op, orthonormal translation directions  
→ PDF pp. 8–10

**Recognizing and finding a point.** A real direction has no Weierstrass coordinates, so the paper identifies a point through functionals: a functional on H⁰(E, L) depending only on the first k Taylor coefficients at P, with 2k < deg L, determines P. A packing theorem (from the Sha paper) finds large translations returning near the origin at one prime p. At a second prime ℓ, comparing two variables with a third along the diagonal turns u(X) = u(Y)^ℓ into u(Z) = u(Z)^ℓ, forcing u(Z) ∈ 𝔽_ℓ; a test kills 98% of the local length. Injectivity failures then single out a point Pᵢ; 0.98d places of degree one above every large ℓ force its field of definition to be ℚ; orthogonality plus a height inequality proves the r points independent.  
*Terms:* Taylor-coefficient functionals, return at p, Frobenius test at ℓ, 98% bound, rationality from split places, independence by orthogonality  
→ PDF pp. 10–11

### Chapter by chapter

| Chapter | PDF pages | What it does |
| --- | --- | --- |
| 1. Introduction | 1–12 | Statements, earlier results in low rank (Gross–Zagier–Kolyvagin, Kato, Skinner, Zhang, Bhargava–Skinner–Zhang), and the sketch above |
| **Part I. From rational points to central vanishing** | | |
| 2. The analytic rank as a limit of prime sums | 13–20 | Joint law of two filtrations (Definition 2.1); the mean of Q tends to T_L |
| 3. Two estimates for the change in height | 21–117 | Reduces the lower bound to comparing heights (Proposition 3.1); the prime-power contribution (Lemma 3.87) |
| 4. The canonical height and translation of flags | 118–298 | Translating flags by division points over a common number field |
| 5. Translated flags on a common space of sections | 299–352 | Putting all translated flags on one bundle of sections |
| 6. Comparing translated flags at a prime | 353–416 | The local contributions at each prime |
| 7. The upper bound for the Mordell–Weil rank | 417–505 | Both height estimates for the same flags; Theorem 1.2 |
| **Part II. From a central zero to rational points** | | |
| 8. The order of vanishing in a count of sections | 506–556 | Coupling loss w₁w₂ − r\|q\|² (Definition 8.9) |
| 9. Recovering degrees by varying the vanishing conditions | 557–615 | Inner products from varying two conditions together |
| 10. Counting independent translations on an auxiliary elliptic curve | 616–730 | The Gram-matrix rank 4r (Lemma 10.80) |
| 11. Translation of vanishing conditions on the elliptic curve | 731–755 | Moving from the auxiliary curve back to E |
| 12. A basis compatible with Frobenius | 756–792 | r orthonormal vectors in one quaternionic summand (Theorem 12.1) |
| 13. The cost of translating several variables together | 793–827 | Slopes as minima of quadratic forms (Theorem 13.6) |
| 14. Local conditions for recovering a point | 828–871 | Return near the origin at p (Theorem 14.3) |
| 15. Construction of independent rational points | 872–888 | The Frobenius tests, rationality and independence (Theorem 15.1); Theorem 1.3 |
| 16. Applications of the rank formula | 889–893 | Weighted point counts (Corollary 16.1), twists, Selmer coranks, congruent numbers |

### How it relates to the book

- **Heights everywhere.** The book's Chapter 13 (heights, product formula, adelic comparison; [here](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/arithmetic-tensor-geometry-done-right/ch14)) is the daily currency of Part I: every bound is a change in the height of a subspace or flag.
- **The four-step template again.** An upper bound (m + Q from the column comparison) against a lower bound (2m from the extra copy) on one quantity, exactly the shape the book's prologue ([Chapter 0](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/arithmetic-tensor-geometry-done-right/ch1)) promises.
- **Downstream of everything.** It needs the RH paper (which needs ERH and adelic comparison) and the Sha paper's packing theorem. It stands or falls with them.


---

<a id="ch21"></a>
## Beyond the book: finiteness of Tate–Shafarevich groups (Dec 19)

> OpenAI · *Finiteness of Tate–Shafarevich groups of abelian varieties over number fields* · December 19, 2026 · 606 pages, 30 chapters in four parts · [paper PDF on GitHub](https://github.com/openai/math/blob/main/preprints/Finiteness-of-Tate-Shafarevich-groups-of-abelian-varieties-over-number-fields-December-19-2026/paper.pdf) · [manuscript page](https://github.com/openai/math/tree/main/preprints/Finiteness-of-Tate-Shafarevich-groups-of-abelian-varieties-over-number-fields-December-19-2026) · [family 386](https://github.com/openai/math/blob/main/CONTENTS.md#family-386) · [Lean scope](https://github.com/openai/math/blob/main/lean/docs/386.md)

PDF page = printed page. **Why it is here.** It says outright: "we use arithmetic tensor geometry to represent each multiple by a point in a metric cone of filtrations", citing *Arithmetic tensor geometry* and *Simultaneous adelic comparison*, plus the arithmetic tensor product formula (Theorem 3.5) of the RH paper and ERH for auxiliary Dedekind zeta functions. Notably it needs *no information about the L-function of A*. Its §1.4 is titled "The two directions on the arithmetic square", the same synthetic square as the RH paper. **Status.** An OpenAI preprint, not peer-reviewed. OpenAI's Lean guide lists finiteness for abelian varieties over number fields as formalized (ShaAV.lean), and also that the ℓ-primary Selmer corank equals the Mordell–Weil rank. We have not built the Lean code.

**The claim.** For every number field k and every abelian variety A/k, Ш(A/k) is finite (Theorem 1.1), the conjecture of Tate and Shafarevich. Consequences: the divisible part of every ℓ^∞-Selmer group is A(K) ⊗ ℚ_ℓ/ℤ_ℓ, so Selmer corank = rank (Corollary 1.8); the Cassels–Tate pairing is perfect, so the Brauer–Manin obstruction is the only one for torsors, and a locally soluble torsor of period m > 1 carries a single algebraic Brauer class whose invariants sum to 1/m (Corollary 1.10).

### The idea: a metric pigeonhole

*PDF pp. 3–14* · [paper PDF](https://github.com/openai/math/blob/main/preprints/Finiteness-of-Tate-Shafarevich-groups-of-abelian-varieties-over-number-fields-December-19-2026/paper.pdf)

**The function-field model.** Over 𝔽_q(B), Sha of a Jacobian is the Brauer group of a surface, so finiteness follows from the Tate conjecture (the [fourth paper](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/arithmetic-tensor-geometry-done-right/ch22)). There, a Brauer class of large order lets you add labels, y ↦ y + a, almost for free, and two additions, a subtraction and a sign change would swap two long messages with too little communication. Over a number field there is no surface, so the paper only tries to detect *one digit*.  
*Terms:* Artin–Grothendieck comparison, Ш ≅ Br(Y), translation as communication, exchanging messages  
→ PDF pp. 2, 4

**Many multiples, few labels.** Suppose Ш is infinite; reduce to A geometrically simple and principally polarized. Pick ξ of huge order M and look at 0, ξ, …, (n − 1)ξ, indexed by vertices of a cube {0,1}^{m₀}. Every difference still has order ≥ M/n. Make a table: a row per multiple, a column per place above a fixed prime p, and as entry a torsion label in A[D]. Each row's labels impose congruences on one space of sections and give one *filtration*, a point in a metric cone where distance is root-mean-square difference of levels. Since each column has fewer labels than rows, a *packing theorem* (Theorem 4.4) finds two rows with nearby filtrations, even though the coinciding pair varies with the place.  
*Terms:* period of a torsor, cube of multiples, torsion labels, metric cone of filtrations, Gaussian flags, packing theorem, mean flag Φ  
→ PDF pp. 3–9

**Large period pushes every pair apart.** On the torsor T_e of any nonzero difference, the large period lets you cut out, with g equations of small height, a Galois orbit of points whose conjugates reduce to *two prescribed marks* s_e and s_e + τ at p. (If the equations had a common zero, its degree would bound the period polynomially in P = log p, but the period is larger than every power of P.) Subtracting conjugates turns the two reductions into a translation by bτ for a random digit b. A one-bit lemma (Example 1.7: y and y − b are independent fair bits that together determine b) plus superadditivity of the pairing gives a gain ≥ c/P per revealed digit.  
*Terms:* small sections, index and period, two prescribed reductions, digit b, increment δ_e on adjoining a digit, superadditivity  
→ PDF pp. 9–12

**The contradiction.** Packing gives some pair with |δ_e| ≤ P⁻⁴; the period argument gives δ_e ≥ c_{A,k}/P for every pair (1.3). For large P (which grows with M) these are incompatible, so the orders in Ш are bounded, and finite descent finishes.  
*Terms:* two incompatible estimates, (1.3), finite descent  
→ PDF pp. 8, 12

**Two directions on the arithmetic square.** On 𝐏¹_u × 𝐏¹_t you can take a Harder–Narasimhan filtration along one factor and recover it from dimensions of pushed-forward sections on the other; the delay w + (w − 2)₊ records the difference of slopes. Over K, the arithmetic curve plays both lines: local conditions at v | p on the "vertical" copy, values at embeddings K ↪ ℚ_p on the "horizontal" one. Multiplication by a prime shifts digits as t shifts coefficients. The resulting "register" carries a vertical HN filtration, and slots carry its realizations. "In this sense the square is synthetic. We can work on the base without assuming the existence of a product over a field with one element." Part III (300+ pages) proves this square exists.  
*Terms:* vertical Harder–Narasimhan filtration, register, slots, synthetic square, 𝔽₁  
→ PDF pp. 12–13

### Chapter by chapter

| Part | Chapters | PDF pages | What it does |
| --- | --- | --- | --- |
| Introduction | 1 | 1–15 | Earlier work, reduction to the principally polarized case, the sketch, the arithmetic square, Brauer–Manin corollaries |
| **I. Comparing multiples of a Tate–Shafarevich class** | 2–4 | 16–71 | A Galois orbit of small height meeting two residue classes (Ch. 2); pairings and distances between flags (Ch. 3); the sharp packing theorem (Ch. 4) |
| **II. From local conditions to a global filtration** | 5–7 | 72–165 | How local conditions change spaces of sections; the Harder–Narasimhan filtration; an existence theorem for the arithmetic square (Ch. 7) |
| **III. Constructing the arithmetic square** | 8–20 | 166–515 | Simultaneous congruences, compatible heights, entropy to lengths, rank bounds from sampling, flags on graphs, Gaussian scores, minimax degree bounds, ramified primes; proof of the existence theorem (Ch. 20) |
| **IV. Bounding the order of a Tate–Shafarevich class** | 21–30 | 516–603 | Mean flags, packing, Taylor expansions at torsion points, complex places, two reductions to a translation, the gain per digit (Ch. 29), proof of finiteness (Ch. 30) |

### How it relates to the book

- **Tensor geometry in the open.** The metric on filtrations, Gaussian flags and "revealing one digit" are the book's language: compare the RH chapter's "revealing extra base-q digits becomes almost free" ([Chapter 16](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/arithmetic-tensor-geometry-done-right/ch17)) and the abc chapter's hidden marker ([Chapter 15](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/arithmetic-tensor-geometry-done-right/ch16)).
- **Pigeonhole with a metric.** Packing (upper bound for one pair) against period (lower bound for every pair) is the book's template again.
- **Feeds BSD.** The BSD paper uses this paper's packing and interpolation theorems (Theorems 4.4, 17.5, 18.5).
- **Corrected on Dec 25.** OpenAI [reworded one sentence](https://github.com/openai/math/blob/main/preprints/Finiteness-of-Tate-Shafarevich-groups-of-abelian-varieties-over-number-fields-December-19-2026/README.md#correction-december-25-2026) in the proof of Proposition 18.3 (p. 479), on the number of generators. The theorem is unchanged.


---

<a id="ch22"></a>
## Beyond the book: the Tate conjecture for divisors in characteristic p (Dec 19)

> OpenAI · *The Tate conjecture for divisors in positive characteristic* · December 19, 2026 · 79 pages, 14 chapters in three parts · [paper PDF on GitHub](https://github.com/openai/math/blob/main/preprints/The-Tate-conjecture-for-divisors-in-positive-characteristic-December-19-2026/paper.pdf) · [manuscript page](https://github.com/openai/math/tree/main/preprints/The-Tate-conjecture-for-divisors-in-positive-characteristic-December-19-2026) · [family 386](https://github.com/openai/math/blob/main/CONTENTS.md#family-386) · [Lean scope](https://github.com/openai/math/blob/main/lean/docs/386.md)

PDF page = printed page. **Why it is here.** The shortest of the four and the most directly "tensor": its sketch opens "Our proof uses arithmetic tensor geometry", and its contradiction is a lower bound from Strassen's asymptotic spectrum of tensors (the book's [Chapter 5](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/arithmetic-tensor-geometry-done-right/ch6)) via the Euclidean-tensor paper. It uses no ERH. **Status.** An OpenAI preprint, not peer-reviewed. OpenAI's Lean guide lists as formalized: the full BSD formula and finiteness of Sha over global function fields, and Tate for divisors on smooth projective schemes of dimension ≤ 2 over finite fields with ℚ_ℓ and ℤ_ℓ coefficients. The extension to arbitrary dimension over finitely generated fields is *outside* the Lean scope. We have not built the Lean code.

**The claim.** For Y smooth proper over a finitely generated field K of characteristic p > 0 and ℓ ≠ p, the cycle map Pic(Y) ⊗ ℚ_ℓ → H²(Y_K̄, ℚ_ℓ(1))^Gal is surjective, integrally (ℤ_ℓ) when K is finite (Main Theorem). It all comes from surfaces over finite fields (Theorem 1.1), with de Jong–Morrow and Ambrosi supplying the reduction to surfaces. Consequence: for every abelian variety over a global function field, Ш is finite (including its p-part), the rank equals ord_{s=1} L(A, s), and the full leading-coefficient formula holds (Theorem 1.2). That is the whole BSD conjecture, but over function fields, not ℚ.

### The idea: a Tate class would make communication too cheap

*PDF pp. 2–7* · [paper PDF](https://github.com/openai/math/blob/main/preprints/The-Tate-conjecture-for-divisors-in-positive-characteristic-December-19-2026/paper.pdf)

**Step 1. Tate class ⇒ Brauer classes of growing order.** A Frobenius-fixed class γ not in the span of divisors gives, via the Kummer sequence, Brauer classes β_t whose orders grow like ℓᵗ. The label x of xβ_t satisfies x = j ⇔ (x − j)β_t = 0. "This is the key point at which we use the fact that we started with a nonalgebraic Tate class."  
*Terms:* Kummer sequence, Brauer group, labels and guesses  
→ PDF p. 3

**Step 2. Brauer class ⇒ drop in rank.** Blow up so that two curves H₁, H₂ meet at one point z. A nonzero Brauer twist obstructs a twisted *line* bundle. Build bundles L₊, L₋ with opposite twists ±θ that become ordinary on a thickening D of H₁ ∪ H₂ (sections on D are sections on the two thickened curves that agree on the overlap at z). If both had sections, s₊ ⊗ s₋ would produce a line bundle with twist θ, impossible; so one of them loses all sections. In a complex computing cohomology, losing h⁰ shows up as a rank drop in d₁. Rank fraction: ≥ 1 − t⁻¹⁰ for the right guess, ≤ 1 − δ for wrong guesses.  
*Terms:* twisted bundle, gluing cocycle, opposite charge, thickened cross, rank fraction  
→ PDF pp. 4–5

**Step 3. Tensor power trick.** Tensor r ≈ t² such matrices: ranks multiply, so the right guess keeps rank fraction → 1 and the ℓᵗ wrong guesses together drop to ℓᵗ(1 − δ)^r → 0 (Figure 1.3: adding 3 mod 5, the wrong shifts drop from 2 to 1/8).  
*Terms:* tensor power trick, multiplicativity of rank, amplification  
→ PDF p. 5

**Step 4. Too-cheap message exchange.** Σⱼ Pⱼ(x) ⊗ Sⱼ ≈ P_x(x) ⊗ S_x implements y ↦ y + x up to small rank; three additions with Fourier changes of basis swap two messages. Comparing with a *Hermitian surface* Σuᵢ^{a+1} = 0 (Brauer group zero, so everything there is divisorial) through a pencil approximates the gluing matrices by small blocks from a short list, so specifying the algorithm costs o(s²t) bits while the messages carry s² log mₜ bits. Strassen's asymptotic spectrum says no bounded number of such operations can exchange the messages. Contradiction.  
*Terms:* shift operators, approximate exchange, Hermitian surface, pencil, communication lower bound, asymptotic spectrum  
→ PDF pp. 6–7

### Chapter by chapter

| Chapter | PDF pages | What it does |
| --- | --- | --- |
| 1. Introduction | 1–7 | Statements, previous work (de Jong, Morrow, Ambrosi, Madapusi Pera, Charles), the four-step sketch |
| **Part I. Testing sums by matrix rank** | | |
| 2. Detecting a sum by matrix rank | 8–16 | The communication lower bound (Lemma 2.12) and message exchange |
| 3. Transition matrices at the intersection of two curves | 17–21 | Gluing data at the crossing z |
| 4. Uniform estimates for twisted bundles | 22–24 | Estimates for the twisted bundles that hold uniformly as the order of the Brauer class grows |
| 5. Sections of opposite charge on the cross | 25–28 | One of L₊\|_D, L₋\|_D has no sections (Lemma 5.5) |
| 6. Restriction to Frobenius graphs | 29–34 | Restrictions to a product of Frobenius graphs, and the rank drop in d₁ |
| 7. Constructing the square matrix for the rank test | 35–39 | The matrices T(x, j) |
| **Part II. The geometric construction and the proof for surfaces** | | |
| 8. A semistable model of a pencil of surfaces | 40–44 | The pencil to a Hermitian surface (Br = 0 there, §8.1) |
| 9–12. Curves with ample sum, transport, frames, interpolation and rounding | 45–61 | Carrying the small-block approximation back to X; proof of Theorem 1.1 |
| **Part III. The BSD formula and the Main Theorem** | | |
| 13. From divisors to the Birch and Swinnerton-Dyer formula | 62–73 | Theorem 1.2 over global function fields |
| 14. Proof of the main theorem and the case of one-cycles | 74–75 | Any dimension, finitely generated fields, integral coefficients |

### How it relates to the book

- **Asymptotic spectrum as the referee.** The book's [Chapter 5](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/arithmetic-tensor-geometry-done-right/ch6) (monotone, additive, multiplicative functionals) is exactly what proves the message-exchange lower bound here; the prologue's three readers sharing labels ([Chapter 0](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/arithmetic-tensor-geometry-done-right/ch1)) is the same kind of cost.
- **Complexity as pigeonhole.** The paper's own framing: "computational complexity can be viewed as a refinement of the pigeonhole principle", the same move as abc (marking one of m tensor factors too cheaply) and Schanuel.
- **The model for the number-field case.** The Sha paper copies this argument but, lacking a surface, detects one digit at a time.

### How the four papers fit together

| Paper | Over | Proves | Uses |
| --- | --- | --- | --- |
| [RH for elliptic curves](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/arithmetic-tensor-geometry-done-right/ch19) | ℚ | RH for Sym^m E, all m; r_an as a limit of degrees | ERH, adelic comparison, arithmetic tensor geometry |
| [BSD rank](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/arithmetic-tensor-geometry-done-right/ch20) | ℚ | rank E(ℚ) = ord_{s=1} L(E, s) | RH paper, Sha paper's packing and interpolation |
| [Sha finiteness](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/arithmetic-tensor-geometry-done-right/ch21) | number fields | Ш(A/k) finite for every abelian variety | RH paper's tensor product formula, ERH, arithmetic tensor geometry |
| Tate for divisors (this section) | char p | Tate for divisors; full BSD over function fields | Strassen's asymptotic spectrum, Euclidean-tensor paper |

These four papers leave the full BSD formula over ℚ (leading coefficient with #Ш) open in general: Sha is finite and the ranks agree, but the special-value formula is proved only in Selmer corank ≤ 1 (Oct 7 papers) and over function fields (this paper). OpenAI claimed the general formula six days later; see [the next section](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/arithmetic-tensor-geometry-done-right/ch23).

---

<a id="ch23"></a>
## Beyond the book: the full BSD conjecture (Dec 25)

> OpenAI · eight papers, December 25, 2026 · 2,478 pages in all · [family 387](https://github.com/openai/math/blob/main/CONTENTS.md#family-387) · [Lean scope](https://github.com/openai/math/blob/main/lean/docs/387.md) · main paper: *The Birch and Swinnerton-Dyer conjecture for abelian varieties over number fields*, 99 pages, [PDF on GitHub](https://github.com/openai/math/blob/main/preprints/The-Birch-and-Swinnerton-Dyer-conjecture-for-abelian-varieties-over-number-fields-December-25-2026/paper.pdf)

PDF page = printed page. **Why it is here.** This release finishes what the [Dec 19 rank paper](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/arithmetic-tensor-geometry-done-right/ch20) left open. It turns that paper's synthetic intersection theory into a cohomology theory, which "grew out of arithmetic tensor geometry and the rank problem for elliptic curves" (paper IV, p. 9). **Status.** OpenAI preprints, not peer-reviewed. OpenAI's Lean guide lists the main theorem as formalized (NumberFieldBSD.lean). We have not built the Lean code, and as of Dec 27 we found no outside check. This section comes from the abstracts, introductions and contents pages, not the full proofs. Summaries are in our own words.

**The claim.** Let A be an abelian variety of rank r over a number field K. Then Ш(A/K) is finite, L(A/K, s) vanishes at s = 1 to order exactly r, and

L⁽ʳ⁾(A/K, 1) / r! = Ω · R · #Ш · ∏ cᵥ / (#A(K)\_tors · #A^∨(K)\_tors)

(Theorem 1.1). Here Ω is the period, R the regulator (a determinant of heights of points), cᵥ the Tamagawa numbers, and A^∨ the dual variety. The rank paper matched only the order of vanishing, and only for elliptic curves over ℚ.

### The idea: compute one determinant twice

*Paper I, pp. 1–5; paper III, pp. 1–6; paper IV, pp. 1–7*

**From intersection numbers to cohomology.** The rank paper recovered intersection numbers on the missing surface Spec ℤ ×_𝔽₁ Spec ℤ from spaces of sections. Serre's formula writes an intersection number as an alternating sum of four Euler characteristics, which suggests a full cohomology theory behind it. Paper I builds one. For pole bounds a, b and vanishing of order p(t) along translates of the diagonal, it proves a Riemann–Roch formula: χ(D) = (a − P(0))(b − P(1)) − ½ Σ_ρ |P(ρ)|², summed over the nontrivial zeros ρ of ζ. On a curve of genus g the correction would be g, half the number of zeros. RH for Artin L-functions goes in as an input here; it is not a by-product.  
*Terms:* synthetic arithmetic cohomology, twist, pole bound, seam, Serre's intersection formula, synthetic Riemann–Roch (Theorems 1.3 and 2.8)  
→ Paper I, pp. 1–5

**The analytic reading.** Allow poles at a finite set S of places and ask which local expansions come from one global section. The obstructions form a complex that depends on z = s − 1, where a shift in time by u carries the weight e^{−zu}. Adding a prime p to S changes half the logarithm of its determinant by log |det(1 − p^{−z} Frob_p)|, which is one Euler factor. Restoring the omitted factors gives log |L(A, 1 + z)| (paper IV, Theorem 1.4).  
*Terms:* section potential, nuclear logarithmic determinant, omitted Euler factor, restored half-potential P_A  
→ Paper IV, pp. 3–5

**The arithmetic reading.** At z = 0 the same complex sees the points of A. Following Bloch, extend A by r copies of the multiplicative group, one for each generator of the dual's points. Heights then become ordinary periods of the extension, so Ω and R sit in a single period matrix. At each prime, the same loops and paths give classes in a Selmer complex, whose integral lattice supplies #Ш and the torsion orders.  
*Terms:* Bloch's extension by a split torus, marks, period matrix, strict Selmer complex  
→ Paper III, pp. 3–5

**Making the two readings meet.** Three gaps remain, and each gets its own argument.

- **Reaching the center.** The arithmetic side gives only a limit "in planar density", which ignores small bad sets. A harmonicity theorem (elliptic paper, Theorem 1.4) shows that the function is harmonic on a punctured disk around the center, so that limit pins down its value there.
- **Fixing the constant.** Comparing isogenous varieties leaves one unknown number for each type of simple variety. Paper IV realizes the Lie-algebra coordinates at all places by a single isomorphism, and the product formula then makes every such number zero (Theorem 1.3).
- **Fixing the sign.** Determinants see only the absolute value of L. The main paper bounds smooth sums of Frobenius traces, each divided by its norm, by X^ε for norms near X. The Weil bound alone gives √X. That keeps L(A/K, s) nonzero for Re s > 1 and positive on the real axis, so the coefficient is positive.

*Terms:* planar density, harmonic representative, discrepancy δ, product formula, Frobenius cancellation (Theorem 1.3 of the main paper)  
→ Paper IV, pp. 2–7; main paper, pp. 1–5

**A worked case: conductor 389.** The curve E: y² + y = x³ + x² − 2x has rank 2, and its twists F₀, F₁ by −2 and −1 have ranks 0 and 1. The surfaces E × F₀ and F₁ × F₁ both have rank 2 and become isomorphic over the algebraic numbers. So in L(E, s)L(F₀, s)/L(F₁, s)² the zeros cancel, and the value at 1 is the predicted ratio of coefficients. The coefficients for F₀ and F₁ are found separately, which gives L″(E, 1)/2. The proof for every elliptic curve over ℚ uses the same trick, with E × T₀^{r−1} against T₁^r for twists T₀, T₁ of ranks 0 and 1.  
*Terms:* quadratic twist, geometric isogeny, relative central volume  
→ Elliptic paper, pp. 2–8

### Paper by paper

| Paper | Pages | What it does |
| --- | --- | --- |
| [Artin holomorphy and positive interpolation](https://github.com/openai/math/blob/main/preprints/Artin-holomorphy-and-positive-interpolation-December-25-2026/paper.pdf) | 34 | Replaces a test function by a nonnegative one with the same values at every Artin zero. Reproves Artin holomorphy and RH for Artin L-functions, with no claim of priority: it credits Alpöge, an anonymous collaborator and Claude |
| [Synthetic arithmetic cohomology I](https://github.com/openai/math/blob/main/preprints/Synthetic-arithmetic-cohomology-I-Construction-and-Riemann-Roch-December-25-2026/paper.pdf) | 441 | Builds the theory; Riemann–Roch |
| [II. Comparison to Galois cohomology](https://github.com/openai/math/blob/main/preprints/Synthetic-arithmetic-cohomology-II-Comparison-to-Galois-cohomology-December-25-2026/paper.pdf) | 546 | Recovers localization maps and Selmer groups from sections; a product formula for local determinants |
| [III. Periods, heights and regulators](https://github.com/openai/math/blob/main/preprints/Synthetic-arithmetic-cohomology-III-Periods-heights-and-regulators-December-25-2026/paper.pdf) | 641 | Computes the determinant at the center; compares varieties that are isogenous over the algebraic numbers and have equal rank |
| [Strong BSD for elliptic curves over ℚ](https://github.com/openai/math/blob/main/preprints/The-strong-Birch-and-Swinnerton-Dyer-conjecture-for-elliptic-curves-over-Q-December-25-2026/paper.pdf) | 192 | The harmonicity theorem; the full formula over ℚ; algebraic independence of the values L(E, m), m ≥ 2 |
| [IV. L-functions of abelian varieties](https://github.com/openai/math/blob/main/preprints/Synthetic-arithmetic-cohomology-IV-L-functions-of-abelian-varieties-December-25-2026/paper.pdf) | 315 | Continues L to s = 1 for every A; order r and the absolute value of the coefficient |
| [BSD for abelian varieties over number fields](https://github.com/openai/math/blob/main/preprints/The-Birch-and-Swinnerton-Dyer-conjecture-for-abelian-varieties-over-number-fields-December-25-2026/paper.pdf) | 99 | Frobenius cancellation, hence the sign and the full theorem; a second proof from the residue of ζ; Sato–Tate for abelian varieties |
| [Artin twists and equivariant BSD](https://github.com/openai/math/blob/main/preprints/Artin-twists-and-the-equivariant-Birch-and-Swinnerton-Dyer-conjecture-December-25-2026/paper.pdf) | 210 | Orders of twisted L-functions; every finite abelian p-group as the p-part of some Ш over ℚ; Kato's main conjecture for elliptic curves over ℚ away from 2 |

**Still open, by the papers' own account.** For Artin twists the modulus of the leading coefficient is computed, but there is no general arithmetic formula for its phase. The integral equivariant Tamagawa number conjecture is open. So is the value of χ(D) when the diagonal conditions form a cycle, even a triangle (paper I, p. 10).

### How it relates to the book and the Dec 19 papers

- **Same foundation, one level up.** The book's costs and [adelic comparison](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/arithmetic-tensor-geometry-done-right/ch14) produced intersection numbers in the [RH paper](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/arithmetic-tensor-geometry-done-right/ch19). Here they produce whole complexes, whose determinants carry the leading coefficient.
- **It leans on Dec 19.** The main theorem cites the [finiteness of Ш](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/arithmetic-tensor-geometry-done-right/ch21), and the elliptic paper also uses the [rank theorem](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/arithmetic-tensor-geometry-done-right/ch20) and RH for elliptic curves. A gap there would reach here.
- **Two proofs, one trunk.** The main theorem is proved twice, but both proofs use the same harmonicity theorem and the same cohomology.
- **Checking.** For what the Lean statement says and what a reader should audit, see [section 23 of the Lean page](https://vwulf.github.io/ettuge/FP/lean-ai-formalization#s23).

---

<a id="ch24"></a>
## Beyond the book: the arithmetic tensor curve (Dec 31)

> OpenAI · 39 papers and a guide, dated December 30, 2026, on GitHub December 31 · 19,125 pages without the guide · [family 389](https://github.com/openai/math/blob/main/CONTENTS.md#family-389) · [36-page guide (PDF)](https://github.com/openai/math/blob/main/preprints/The-arithmetic-tensor-curve-December-30-2026/guide/guide.pdf) · [table of papers](https://github.com/openai/math/blob/main/preprints/The-arithmetic-tensor-curve-December-30-2026/guide/README.md) · [Lean scope](https://github.com/openai/math/blob/main/lean/docs/389.md)

**Why it is here.** The Dec 19 and Dec 25 papers faked intersection numbers, then cohomology, on a surface that does not exist. This series says it has built the base itself: one geometric object for each number field, made from the book's tensor prices, on which Weil's picture can be drawn. **Status.** OpenAI preprints, not peer-reviewed. OpenAI's Lean guide lists results from eleven of the papers as formalized. We have not built the Lean code, and as of Dec 31 we found no outside check. This section comes from the guide, the abstracts and the introductions of papers I, VII and VII.A, not the full proofs. Summaries are in our own words.

**The claims.** For every number field F:

- **Grand Riemann hypothesis.** All zeros of the completed L-function of a unitary cuspidal representation of GLₙ lie on Re s = 1/2, for every n. The same holds for Rankin–Selberg L-functions of pairs (paper VII, Theorems 1.1 and 11.1).
- **Generalized Ramanujan conjecture.** Such a representation is tempered at every place. Over ℚ this includes Selberg's 1/4 conjecture (VII, Theorem 1.2).
- **Langlands for GLₙ.** One group Z\_F has the unitary cuspidal representations of GLₙ as its n-dimensional irreducible unitary representations, matching at every place. Functoriality for general linear groups and the strong Artin conjecture follow (VIII, Theorems 1.1–1.3).
- **Arithmetic consequences.** Hasse–Weil for smooth proper varieties (VI), the order of vanishing in the Bloch–Kato conjecture (XIII), and Fontaine–Mazur when the Hodge–Tate weights are 0 and 1 (XVII).

### The idea: a curve whose primes are loops in time

*Guide, pp. 1–9; paper I, pp. 1–5; paper VII, pp. 1–5*

**What is being imitated.** On a curve C over a finite field, Frobenius moves the points around. A point of degree f returns after f steps, so it is a loop of length f log q. The zeros of the zeta function are eigenvalues of Frobenius, and Weil bounds them by letting Frobenius act on one factor of C × C. Over ℚ there is no common step log q, since log 2 and log 3 are incommensurable. Deninger proposed a continuous flow instead, where each prime p is a closed orbit of length log p.  
*Terms:* Deninger's flow, closed orbit, explicit formula, return  
→ Guide, pp. 1–2; paper I, p. 2

**The object.** Start with an admissible Euclidean tensor price, the book's [cost for tensors with sites in the plane](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/arithmetic-tensor-geometry-done-right/ch7). It controls how arithmetic bundles can be evaluated at many positions at once. The positions form a space Y, acted on by time ℝ and a compact group K. Dividing by the part K\_F that belongs to F gives the curve 𝒞\_F = [K\_F\\Y]. A prime v of norm q\_v becomes a closed orbit of period log q\_v, and each infinite place a fixed point. It is a stack, not an algebraic curve in the usual sense.  
*Terms:* admissible price, arithmetic bundle, position, group of motions Z\_F = ℝ × K\_F  
→ Paper I, Theorem 1.2

**The square exists.** Over ℤ the product of Spec ℤ with itself is just Spec ℤ, so nothing can move separately. 𝒞\_F has honest Cartesian powers. The flow can act on one factor while the other stays still, which is what Weil's argument needs.  
*Terms:* Cartesian power, graph of a motion, intersection with the diagonal  
→ Guide, p. 2

**Zeros as frequencies.** Heights of elliptic curves mapped into this geometry give an inner product, and so a Hilbert space of harmonic one-forms. Pulling back along the flow for time x scales heights by eˣ, so dividing by e^{x/2} makes the action unitary. Its generator is self-adjoint and has real eigenvalues t, and the zeros are the points 1/2 + it. That is the Hilbert–Pólya strategy. The guide is careful about one thing: for Hecke L-functions, the *count* that matches eigenvalues to zeros uses OpenAI's earlier proof of RH for Dedekind zeta functions and of Artin holomorphy. So this is not a fresh proof of RH for ζ.  
*Terms:* harmonic one-form, height pairing, self-adjoint generator, Hilbert–Pólya  
→ Paper II, Theorem 1.2; guide, pp. 3–6

**From a cusp form to a local system.** To reach GLₙ, each cuspidal π needs its own n-dimensional representation V\_π of Z\_F. Paper VII does not build it directly. It builds a function m of n separate motions that satisfies the Hecke equations in each variable, modelled on a determinant: moving one row of a 2 × 2 determinant at a time and adding the results multiplies it by the trace. The representation is then read off from m. Once V\_π exists it is unitary, which gives Ramanujan, and its zeros are frequencies, which gives GRH.  
*Terms:* Satake parameter, simultaneous Hecke equations, alternating volume tensor  
→ Paper VII, Theorems 1.3 and 2.1

### Is this shtukas over Spec ℤ?

Closer than anything before it, but the papers do not say so. The [Dec 19 papers](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/arithmetic-tensor-geometry-done-right/ch19) never mention shtukas. This series does, as the model for its key step.

- **What shtukas did.** Over function fields, Drinfeld and the two Lafforgues use moduli of shtukas with several legs, and a partial Frobenius that moves one leg at a time.
- **What replaces them.** The guide says: "Here we translate individual lattice modifications at a prime" (p. 9). Paper VII.A builds spaces of sections for chains of lattice changes at marked positions. The chain is periodic up to Frobenius: going round by log p changes the lattice by Frobenius. That is the shape of a shtuka with legs, written in continuous time.
- **What is not claimed.** We found no definition of a global shtuka over Spec ℤ in the papers, though some proofs use shtukas at a single prime (XXII, for example). The guide cites Scholze's [notes on shtukas](https://people.mpim-bonn.mpg.de/scholze/Jugendtraum.pdf), which ask for such a theory, and says that a local comparison of his space with 𝒞\_ℚ "remains open" (p. 2).

The full comparison, past and present, is in [Shtukas: what we know so far](https://vwulf.github.io/ettuge/FP/shtukas-what-we-know#s6).

### The papers in groups

| Papers | Pages | What they do |
| --- | --- | --- |
| I–IV | 1,067 | Build the curve; harmonic forms and Hilbert–Pólya operators for Hecke L-functions; local Weil groups at each place; zeros as spectral determinants |
| V, VI | 1,372 | Weight–monodromy; geometric Galois representations matched with algebraic local systems; Hasse–Weil |
| VII.A, VII.B, VII | 1,194 | Sections for lattice modifications; GRH and Ramanujan for GLₙ |
| VIII, IX, X.A, X | 431 | Langlands reciprocity and functoriality for GLₙ; Higgs bundles; the structure of the global group |
| XI–XIII | 1,222 | Selmer groups and central zeros; the Bloch–Kato order of vanishing |
| XIV, XV, XV.A, XV.B | 1,392 | Heights as cup products; leading terms and signed special values |
| XVI, XVI.A–D, XVII, XVIII | 1,015 | Which extensions come from geometry; Fontaine–Mazur in weights 0 and 1; heights of rational points |
| XIX–XXIV | 3,843 | Poisson summation; transfer and multiplicity for other reductive groups; a reduction to two tests for split E₈ |
| XXV, XXVI, XXVI.A, XXVII, XXVIII | 6,739 | p-adic and integral Langlands; Shimura towers |
| XXIX | 850 | What depends on the choice of price; Euler's constant is not a period |

**Still open, by the papers' own account.** It is not clear whether two tensor prices give equivalent curves, though the group Z\_F, the zeros and their multiplicities agree. Fontaine–Mazur is open in general weights. Transfer to every quasi-split group is reduced to two statements about split E₈, and "neither assertion is settled here" (XXIV).

### How it relates to the book and the earlier papers

- **The price is now a choice of geometry.** In the book a tensor price is a measuring stick. Here each admissible price gives a curve, and paper XXIX asks which periods survive a change of price.
- **It leans on everything before it.** The Dedekind zeta RH, Artin holomorphy, the Dec 19 elliptic curve papers and the finiteness of Ш are all cited as inputs. A gap in [adelic comparison](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/arithmetic-tensor-geometry-done-right/ch14) would reach all of it.
- **A second claim to the same theorem.** Two days earlier an anonymous Lean library also claimed Langlands for GLₙ. OpenAI's 39 papers do not mention it. See [sections 24 and 25 of the Lean page](https://vwulf.github.io/ettuge/FP/lean-ai-formalization#s25) for what each one proves formally.
- **Where to start reading.** Paper I, Theorem 1.2 (the curve exists with the right orbits) and paper VII, Theorem 2.1 (one function m solves all the Hecke equations at once). If either fails, the rest does not follow.
