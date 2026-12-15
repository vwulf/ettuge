<a id="ch1"></a>
# Arithmetic Tensor Geometry Done Right

> @perelman020306 · "An undergraduate introduction" · December 2026 · 102 pages, 17 chapters with worked solutions · [online PDF](https://perelmanai.github.io/atg/book.pdf) · [book site](https://perelmanai.github.io/atg/) · [the PDF in Drive](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view)

PDF page = printed page. **What this book is.** An unofficial, pseudonymous textbook on the machinery behind OpenAI's Nov 24 and Dec 11–12, 2026 manuscripts (*Euclidean geometry in the asymptotic spectrum of tensors*, *Arithmetic tensor geometry*, *Adelic comparison*), written in the style of Axler's *Linear Algebra Done Right*, which it credits. It is not by OpenAI; the site's commits are signed "Codex", so it is likely AI-written. It proves the elementary results itself and marks results taken from the manuscripts as cited (green boxes). Its own scope note: Chapter 10 and Part III "are guides to arguments in the December 2026 preprints. These independent notes do not certify their claims." Not peer-reviewed. Problem sets, the hints page and the worked solutions (pp. 82–99) are not broken out. Summaries are in our own words. See [Math ch7](https://vwulf.github.io/ettuge/Deep-Dives/math/ch7#tensor-geometry-map) for how much of OpenAI's release rests on this one theory.

## The book in one paragraph

The book builds, from a first course in linear algebra, the single invariant that OpenAI's manuscripts claim underlies ω = 9/4, abc, ERH and Schanuel: a cost for tensors whose sites sit at points of the plane. Part I sets up tensors as tables shared among 'readers' at sites, restriction by local linear maps, cut rank, Strassen's asymptotic spectrum (monotone, additive on direct sums, multiplicative on products), and then the key geometric fact from the Euclidean-tensor paper: compatible spectral measurements exist for any placement, under which a label shared by a set of sites costs its normalised mean width times log of its size, half the perimeter for three readers. Transport and entropy inequalities make the cost behave like a geometric functional. Part II adds arithmetic. A tensor approximated with two simultaneous errors, one small in norm and one divisible by a large power of 2, still cannot be much cheaper than its target (the two-error theorem), because a determinant is bounded above by the norm error and below by divisibility; Chapter 10 outlines the manuscripts' modular-comparison proof. Field traces transfer such bounds between the embeddings of a number field, giving slice-rank lower bounds; heights and the product formula give an adelic comparison inequality. Part III sketches how this feeds four claimed proofs: Leopoldt and Gross–Kuz'min (a saving from inactive inspected bits), abc (hiding an exceptional triple at an unknown position and measuring the cost of revealing it), RH (an off-line zero would make extra base-q digits of prime data nearly free, against a geometric lower bound growing with the number of digits), and Schanuel and odd zeta values (monodromy orbits and mean order of vanishing). These chapters are guides to the manuscripts, not proofs.

**Contents**

1. [1. Tensors and local maps](ch1): Tensors as tables with one index per site ('reader'), restriction X ⪯ Y by a separate linear map at each site, contraction, and tensor products grouped by site.
2. [2. Flattenings and cut rank](ch2): Flatten across a cut of the sites and take matrix rank.
3. [3. Constructing tensors](ch3): Constructions with matching lower bounds: the addition table of two bits needs a shared label of size 3 over ℝ (4 with nonnegative maps); polynomial interpolation multiplies polynomials with m + n − 1 terms; and which site can compute a parity with an extra wire.
4. [4. Mean width and perimeter](ch4): The geometry: average the projected width of a set of points over directions.
5. [5. The asymptotic spectrum of tensors](ch5): Strassen's asymptotic spectrum: functionals that are normalised, additive on direct sums, multiplicative on tensor products and monotone under restriction.
6. [6. Moving and copying labels](ch6): Placing sites in the plane: the cited theorem that compatible measurements exist at every placement with a binary wire costing its length (from the Euclidean-tensor paper).
7. [7. Choosing a placement](ch7): Using the free choice of placement to prove impossibility: to rule out building a label from a few alternatives, choose the triangle that minimises the largest competing cost, then check that the lengths can occur.
8. [8. Norm and divisibility errors](ch8): Arithmetic enters: approximate Y = Z + G + L with Z on the grid 2^−b ℤ, G divisible by 2^q, and L small in Frobenius norm.
9. [9. The two-error theorem](ch9): The tensor version: on a placement, a target of cost w(Y) approximated with both kinds of error still forces the approximant's planar supremum P(Z) close to w(Y), up to losses vanishing with b/q and ε.
10. [10. Modular comparison](ch10): A guided outline of the manuscripts' proof of the refined two-error bound.
11. [11. Field traces and arithmetic transfer](ch11): Number fields: embeddings and traces.
12. [12. Arithmetic bounds on slice rank](ch12): Slice rank: the fewest terms each of the form vector ⊗ matrix needed to write a tensor.
13. [13. Heights and adelic comparison](ch13): Heights and the product formula: p-adic absolute values balance the usual one, so the height of an array is a sum of local log norms over all places.
14. [14. The Leopoldt and Gross–Kuz'min conjectures](ch14): First application, as a guide: the regulator of p-adic logarithms of units.
15. [15. The abc conjecture](ch15): abc, as a guide to [ABC]: for each triple a + b = c build three integer 'probe' matrices; at each place take the smallest, and repeated prime factors make the total log norm negative, impossible for a single matrix.
16. [16. The Riemann hypothesis](ch16): RH, as a guide to [RH]'s treatment of ℚ: an off-line zero would bias prime counts in progressions enough that revealing extra base-q digits of the relevant integers becomes almost free, while the tensor geometry forces a gain that grows with the number of digits.
17. [17. Schanuel's conjecture and odd zeta values](ch17): Schanuel and odd zeta values, as a guide to [MO], [SC], [OZ]: a polynomial relation at a period matrix persists on its monodromy orbit, so orbit dimension bounds transcendence degree; comparing filtrations by order of vanishing simultaneously, and the fixed-line test for logarithms, complete the argument.


---

## 1. Tensors and local maps

*PDF pp. 7–11* · [read online](https://perelmanai.github.io/atg/book.pdf#page=7)

Tensors as tables with one index per site ('reader'), restriction X ⪯ Y by a separate linear map at each site, contraction, and tensor products grouped by site. A tree of wires can always be collapsed to one label shared at every vertex.

**Tensor restrictions**  
Tensors in coordinates and the restriction order: X ⪯ Y if local maps at each site turn Y into X; locality means no site sees another's index  
*Terms:* tensor, site, restriction, local map, contraction  
→ PDF p. 7 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=7)

**Tensor products at the same sites**  
Kronecker and tensor products grouped by site; legs; tensor powers as independent copies  
*Terms:* Kronecker product, tensor power, leg  
→ PDF p. 8 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=8)

**Wires and shared labels**  
Wires (labels on two sites) and shared labels D_I(d); a site holding two legs can test equality, so wires on a tree restrict to one common label (Theorem 1.3)  
*Terms:* wire, shared label, tree, Theorem 1.3  
→ PDF pp. 9–10 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=9)


---

<a id="ch2"></a>
## 2. Flattenings and cut rank

*PDF pp. 12–15* · [read online](https://perelmanai.github.io/atg/book.pdf#page=12)

Flatten across a cut of the sites and take matrix rank. Local maps never raise cut rank, and for products of shared labels log cut rank is the sum of log sizes of labels crossing the cut. But tensors with identical cut ranks can still differ in cost, which motivates finer measurements.

**Cut rank of shared labels**  
Cut rank and its monotonicity under restriction; the crossing-label formula (Theorem 2.3)  
*Terms:* cut, flattening, cut rank, monotonicity, crossing-label formula  
→ PDF p. 12 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=12)

**Tensors with identical cut ranks**  
Two tensors with every nontrivial cut rank equal to d, the common label and a cheaper sum, whose costs differ under the geometric rules to come  
*Terms:* block matrices, prediction, limits of cut rank  
→ PDF pp. 13–14 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=13)


---

<a id="ch3"></a>
## 3. Constructing tensors

*PDF pp. 16–19* · [read online](https://perelmanai.github.io/atg/book.pdf#page=16)

Constructions with matching lower bounds: the addition table of two bits needs a shared label of size 3 over ℝ (4 with nonnegative maps); polynomial interpolation multiplies polynomials with m + n − 1 terms; and which site can compute a parity with an extra wire.

**Addition with and without subtraction**  
The cost of adding two bits, with and without subtraction (Theorem 3.1)  
*Terms:* addition table, nonnegative rank, Theorem 3.1  
→ PDF p. 16 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=16)

**Polynomial interpolation**  
Polynomial multiplication by sampling and interpolation; the lower bound from the output cut; characteristic-two caveats  
*Terms:* interpolation, Karatsuba, polynomial multiplication  
→ PDF p. 17 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=17)

**Which site can test parity?**  
Testing parity: a site with access to both wires can route i ⊕ j to a fourth site  
*Terms:* parity, XOR, local test  
→ PDF p. 18 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=18)


---

<a id="ch4"></a>
## 4. Mean width and perimeter

*PDF pp. 20–23* · [read online](https://perelmanai.github.io/atg/book.pdf#page=20)

The geometry: average the projected width of a set of points over directions. For a planar point set this normalised mean width Δ is half the perimeter of the convex hull, the cost of a label shared at those points. A third reader slightly off a segment costs only quadratically more.

**The half-perimeter formula**  
The half-perimeter formula Δ(I) = ½∫b_I(θ)dθ for convex polygons  
*Terms:* mean width, half-perimeter, convex hull, shadow  
→ PDF p. 20 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=20)

**Integrated cut rank**  
Integrated cut rank: averaging cut ranks over threshold lines gives a monotone, product-additive cost w(Y); the third-reader calculation √(1+h²) − 1  
*Terms:* integrated cut rank, w(Y), third reader  
→ PDF p. 21 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=21)

**Direct sums and the limits of averaging**  
Gaussian mean-width form for higher dimensions; why averaging alone fails on direct sums  
*Terms:* Gaussian width, direct sum  
→ PDF p. 22 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=22)


---

<a id="ch5"></a>
## 5. The asymptotic spectrum of tensors

*PDF pp. 24–27* · [read online](https://perelmanai.github.io/atg/book.pdf#page=24)

Strassen's asymptotic spectrum: functionals that are normalised, additive on direct sums, multiplicative on tensor products and monotone under restriction. Sums cost at most the maximum plus a log m overhead, asymptotic restriction makes overheads vanish per copy, and interpolation of tensor powers extracts cheap coefficients.

**The cost of a sum**  
Spectral points and the bound H(ΣTᵢ) ≤ max H(Tᵢ) + a log m (Theorem 5.2)  
*Terms:* asymptotic spectrum, spectral point, Strassen, direct sum, tensor product  
→ PDF p. 24 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=24)

**Asymptotic restriction**  
Asymptotic restriction X ≲ Y: a subexponential number of blocks suffices; counting successes instead of strings  
*Terms:* asymptotic restriction, subexponential  
→ PDF p. 25 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=25)

**Interpolation of tensor powers**  
Interpolating (a + tb)^⊗3 − a^⊗3 to get the W tensor from two products per sample  
*Terms:* W tensor, border rank, interpolation  
→ PDF p. 26 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=26)


---

<a id="ch6"></a>
## 6. Moving and copying labels

*PDF pp. 28–32* · [read online](https://perelmanai.github.io/atg/book.pdf#page=28)

Placing sites in the plane: the cited theorem that compatible measurements exist at every placement with a binary wire costing its length (from the Euclidean-tensor paper). Consequences: moving a leg changes cost by at most distance × log dimension, and copying a label readable at a group, or a mixture of labels, obeys an entropy bound.

**The transport inequality**  
Compatible planar measurements (cited, [AT] Thms 1.1, 4.2 and [EG]); the transport inequality (Theorem 6.2) and grid discretisation  
*Terms:* compatible measurements, placement, Euclidean tensor geometry, transport inequality, grid  
→ PDF p. 28 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=28)

**Copying readable labels**  
Copying a readable label to more sites costs at most the increase in mean width  
*Terms:* readable label, copying  
→ PDF p. 29 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=29)

**Word counts and entropy**  
Word counts and multinomial entropy  
*Terms:* multinomial, entropy  
→ PDF p. 30 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=30)

**Entropy of a readable label**  
The entropy inequality H(T) ≥ Δ(A)h(p) + Σ pⱼH(Tⱼ) (Theorem 6.4)  
*Terms:* Theorem 6.4  
→ PDF pp. 30–31 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=30)


---

<a id="ch7"></a>
## 7. Choosing a placement

*PDF pp. 33–36* · [read online](https://perelmanai.github.io/atg/book.pdf#page=33)

Using the free choice of placement to prove impossibility: to rule out building a label from a few alternatives, choose the triangle that minimises the largest competing cost, then check that the lengths can occur. Flat (degenerate) triangles, ellipses of constant gain and the quadratic cost of a third reader.

**Minimizing the largest wire cost**  
Minimising the largest wire cost; the bound d ≤ 3⁵ for the example  
*Terms:* placement, optimisation, triangle inequality  
→ PDF p. 33 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=33)

**When is a flat triangle optimal?**  
When the optimal triangle is flat  
*Terms:* flat triangle, degenerate  
→ PDF p. 34 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=34)

**The cost of a third reader**  
The gain g(C) = √(1+h²) − 1 along ellipses with foci A, B, and how n bits make a quadratic gain absorb logarithmic costs (used in Chapter 14)  
*Terms:* ellipse, gain, third reader  
→ PDF pp. 34–35 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=34)


---

<a id="ch8"></a>
## 8. Norm and divisibility errors

*PDF pp. 37–40* · [read online](https://perelmanai.github.io/atg/book.pdf#page=37)

Arithmetic enters: approximate Y = Z + G + L with Z on the grid 2^−b ℤ, G divisible by 2^q, and L small in Frobenius norm. A rank-one approximation of the identity shows such pairs can hide a lot, but only with denominators growing with dimension; a determinant bounded below by divisibility and above by Hadamard gives the matrix two-error theorem.

**A rank-one approximation to the identity**  
Two-error decompositions and a rank-one near-identity  
*Terms:* two-error decomposition, divisible error, norm error, dyadic, rank one, identity  
→ PDF p. 37 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=37)

**Denominators in the rank-one construction**  
Denominator growth b ≈ q(r − 1) in that construction  
*Terms:* denominators  
→ PDF p. 37 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=37)

**Two bounds on a determinant**  
A minor is a nonzero dyadic number divisible by a large power of 2 yet bounded by Hadamard's inequality  
*Terms:* determinant, Hadamard inequality  
→ PDF p. 38 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=38)

**The matrix two-error theorem**  
The matrix two-error theorem: rank lower bound in terms of b, q, ε  
*Terms:* two-error theorem, matrix rank  
→ PDF p. 39 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=39)


---

<a id="ch9"></a>
## 9. The two-error theorem

*PDF pp. 41–44* · [read online](https://perelmanai.github.io/atg/book.pdf#page=41)

The tensor version: on a placement, a target of cost w(Y) approximated with both kinds of error still forces the approximant's planar supremum P(Z) close to w(Y), up to losses vanishing with b/q and ε. Applied per copy it shows wire networks cannot be much cheaper than the label they approximate, with a worked finite example.

**The planar two-error bound**  
The planar supremum P and the planar two-error bound (cited from [AT] Theorem 1.1); the exact modulo-2 special case  
*Terms:* planar supremum, two-error theorem  
→ PDF p. 41 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=41)

**Wire capacity per copy**  
Wire capacity per copy (Theorem 9.3)  
*Terms:* wire capacity, tensor power  
→ PDF p. 42 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=42)

**A finite example on the unit triangle**  
A finite example with n = 1000: some summand must use at least 1419 unit wires  
*Terms:* finite example, unit triangle  
→ PDF p. 43 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=43)


---

<a id="ch10"></a>
## 10. Modular comparison

*PDF pp. 45–50* · [read online](https://perelmanai.github.io/atg/book.pdf#page=45)

A guided outline of the manuscripts' proof of the refined two-error bound. Expand many copies, discard terms with too many norm errors (they are tiny) or too many divisible errors (they vanish dyadically), and bound what remains through a box of check-and-copy tiles whose boundary grows slower than its volume.

**Thresholds for discarding terms**  
Modular comparison X ⪯_M Y and the two thresholds α, β with α + β < 1  
*Terms:* modular comparison, thresholds, binomial tail  
→ PDF p. 45 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=45)

**Boundary data in a network of tiles**  
Boundary data in a network of tiles: why a box of copies beats a plain product  
*Terms:* tiles, boundary, check, copy  
→ PDF p. 46 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=46)

**The order of contraction**  
The order of contraction along a generic direction  
*Terms:* contraction order  
→ PDF p. 47 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=47)

**Random signs and norm estimates**  
Random signs and root-mean-square norm estimates for the discarded tail  
*Terms:* random signs, norm estimate  
→ PDF pp. 47–48 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=47)

**The refined two-error bound**  
The refined estimate θ(w − P(Z)) ≤ αK_L + βK_G + Δh (cited, [AT] Theorem 8.1)  
*Terms:* refined two-error bound, Theorem 8.1  
→ PDF p. 49 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=49)


---

<a id="ch11"></a>
## 11. Field traces and arithmetic transfer

*PDF pp. 51–54* · [read online](https://perelmanai.github.io/atg/book.pdf#page=51)

Number fields: embeddings and traces. If one conjugate of an algebraic tensor approximates the target and another is close to something cheap, their trace is divisible, so the two-error theorem transfers a lower bound from one embedding to another. Polynomial certificates trade rounding accuracy against denominator bits.

**Transfer over a quadratic field**  
Transfer over ℚ(√2): T⁺ + T⁻ is even, so −V is an approximant with a divisible error  
*Terms:* number field, embedding, trace, conjugate, ℚ(√2)  
→ PDF p. 51 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=51)

**Uniform polynomial certificates**  
Uniform polynomial certificates and the accuracy/denominator trade-off  
*Terms:* polynomial certificate, rounding, denominators  
→ PDF p. 52 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=52)

**The transfer theorems**  
The transfer theorems (cited, [AT] §16)  
*Terms:* transfer theorem  
→ PDF p. 53 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=53)


---

<a id="ch12"></a>
## 12. Arithmetic bounds on slice rank

*PDF pp. 55–58* · [read online](https://perelmanai.github.io/atg/book.pdf#page=55)

Slice rank: the fewest terms each of the form vector ⊗ matrix needed to write a tensor. The planar cost gives an upper bound log d + log r + (3/2) log 3 for slice-rank-r tensors, so a target of cost (3/2) log d needs many slices; trace transfer extends this to a second embedding.

**Who needs the slice number?**  
Why slice rank, and the cap-set connection  
*Terms:* slice rank, cap set  
→ PDF p. 55 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=55)

**A quantitative slice rank bound**  
A quantitative slice-rank bound from orienting slices on the unit triangle  
*Terms:* slice rank bound, orientation  
→ PDF p. 56 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=56)

**Slice rank at a second embedding**  
Slice rank at a second embedding via the trace decomposition  
*Terms:* second embedding, trace decomposition  
→ PDF p. 57 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=57)


---

<a id="ch13"></a>
## 13. Heights and adelic comparison

*PDF pp. 59–64* · [read online](https://perelmanai.github.io/atg/book.pdf#page=59)

Heights and the product formula: p-adic absolute values balance the usual one, so the height of an array is a sum of local log norms over all places. The cited adelic comparison inequality bounds the sum of local gaps between a tensor's cost and its local measurements by its height, and lets each place choose its own approximant (the step abc uses).

**Height and scale invariance**  
Height and scale invariance; p-adic absolute values  
*Terms:* height, p-adic absolute value, scale invariance  
→ PDF p. 59 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=59)

**Places of a number field**  
Places of a number field and the product formula  
*Terms:* places, number field, product formula  
→ PDF p. 60 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=60)

**The adelic comparison inequality**  
The adelic comparison inequality (cited, [AC] Theorem A.1)  
*Terms:* adelic comparison, Theorem A.1  
→ PDF p. 61 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=61)

**A diagonal matrix at one prime**  
A diagonal matrix at one prime; soft maxima  
*Terms:* diagonal matrix, soft maximum  
→ PDF p. 62 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=62)

**Local choices of approximants**  
Placewise choice of approximants (cited result 13.4)  
*Terms:* placewise choice  
→ PDF p. 63 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=63)


---

<a id="ch14"></a>
## 14. The Leopoldt and Gross–Kuz'min conjectures

*PDF pp. 65–69* · [read online](https://perelmanai.github.io/atg/book.pdf#page=65)

First application, as a guide: the regulator of p-adic logarithms of units. A cited weak p-adic Schanuel theorem turns a vanishing regulator into a polynomial identity, then an 'inspection' tensor with inactive coordinates gives a strict saving that tensor powers amplify into a contradiction.

**Local norms and logarithms**  
Units, the p-adic logarithm, and the cited weak p-adic Schanuel theorem ([LG] Theorem 1.1)  
*Terms:* units, Dirichlet unit theorem, p-adic logarithm, regulator, p-adic Schanuel  
→ PDF p. 65 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=65)

**A tensor for bitwise inspection**  
A tensor for bitwise inspection with stations along a path  
*Terms:* inspection tensor, stations  
→ PDF p. 66 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=66)

**Amplifying the saving by tensor powers**  
Repeated blocks, low-rank corrections, and amplification by tensor powers  
*Terms:* inactive coordinates, amplification  
→ PDF p. 67 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=67)

**Leopoldt's conjecture in a totally real cubic field**  
Leopoldt's conjecture for a totally real cubic field as a worked case  
*Terms:* Leopoldt conjecture, totally real cubic  
→ PDF p. 68 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=68)


---

<a id="ch15"></a>
## 15. The abc conjecture

*PDF pp. 70–73* · [read online](https://perelmanai.github.io/atg/book.pdf#page=70)

abc, as a guide to [ABC]: for each triple a + b = c build three integer 'probe' matrices; at each place take the smallest, and repeated prime factors make the total log norm negative, impossible for a single matrix. The proof hides an exceptional triple at an unknown position in a list and bounds the cost of revealing it from both sides.

**Three probes for an abc triple**  
Three probes for a triple; radical, height and the cited classical abc statement  
*Terms:* abc conjecture, radical, Szpiro, probe matrices, height  
→ PDF p. 70 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=70)

**The hidden-position test**  
The hidden-position test: interpolation with congruence conditions selects a designated triple  
*Terms:* hidden position, interpolation, congruence  
→ PDF p. 71 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=71)

**Bounds for the position test**  
Upper bound by a pigeonhole on the cost increase along the list; lower bound from adelic comparison  
*Terms:* pigeonhole, adelic comparison, decoder  
→ PDF p. 72 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=72)


---

<a id="ch16"></a>
## 16. The Riemann hypothesis

*PDF pp. 74–77* · [read online](https://perelmanai.github.io/atg/book.pdf#page=74)

RH, as a guide to [RH]'s treatment of ℚ: an off-line zero would bias prime counts in progressions enough that revealing extra base-q digits of the relevant integers becomes almost free, while the tensor geometry forces a gain that grows with the number of digits. The two estimates collide.

**The rank gain from an extra digit**  
Rank gain from an extra digit, with and without auxiliary residue data  
*Terms:* extra digit, rank gain, base q, auxiliary data  
→ PDF p. 74 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=74)

**Zeros and the distribution of primes**  
Zeros and the distribution of primes: an off-line zero as an excess in prime counts, made simultaneous across directions  
*Terms:* explicit formula, off-line zero, primes in progressions  
→ PDF p. 75 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=75)

**Bounds on the gain from extra digits**  
The upper and lower bounds on the gain from extra digits (cited, [RH] Theorems 5.5–5.6)  
*Terms:* Dedekind zeta, ERH, Theorems 5.5 and 5.6  
→ PDF p. 76 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=76)


---

<a id="ch17"></a>
## 17. Schanuel's conjecture and odd zeta values

*PDF pp. 78–81* · [read online](https://perelmanai.github.io/atg/book.pdf#page=78)

Schanuel and odd zeta values, as a guide to [MO], [SC], [OZ]: a polynomial relation at a period matrix persists on its monodromy orbit, so orbit dimension bounds transcendence degree; comparing filtrations by order of vanishing simultaneously, and the fixed-line test for logarithms, complete the argument. Pairs with this site's [Schanuel breakdown](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/openai-schanuel-conjecture).

**Monodromy and polynomial relations**  
Schanuel's statement, e and π, and relations on monodromy orbits (cited, [MO] Theorem 7.3)  
*Terms:* Schanuel conjecture, monodromy, orbit, transcendence degree  
→ PDF p. 78 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=78)

**Simultaneous comparison of filtrations**  
Why both tests must act on one pair: simultaneous comparison of filtrations and mean order  
*Terms:* filtration, order of vanishing, mean order  
→ PDF p. 79 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=79)

**Logarithms with moving endpoints**  
Logarithms with algebraic and moving endpoints; the fixed-line test  
*Terms:* logarithms, paths, fixed-line test  
→ PDF p. 80 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=80)

**Algebraic independence of odd zeta values**  
Algebraic independence of ζ(3), ζ(5), …: orbit bound plus identifying the acting group  
*Terms:* odd zeta values, algebraic independence  
→ PDF pp. 80–81 in [the PDF](https://drive.google.com/file/d/1o5iuq50oLe_yiseWr7Ym3aZkacmatbRY/view) · [read online](https://perelmanai.github.io/atg/book.pdf#page=80)

