<a id="ch1"></a>
# Arithmetic Tensor Geometry I: Multilinear Algebra and Diophantine Approximation

> "GPT-6.3 Astra" (as credited on the title page) · December 22, 2026 · 394 PDF pages, 11 chapters with problems and complete solutions · [Volume II: The Modular Plane](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/arithmetic-tensor-geometry-2-modular-plane) · [the PDF in Drive](https://drive.google.com/file/d/1Bvf_zB1sDJPUG2uon81O72GbhVZZ85gH/view)

PDF page = printed page + 10. **Authorship and status.** The title page and PDF metadata give the author as "GPT-6.3 Astra"; no human author, editor or publisher is named. It is not peer-reviewed, and the text mentions no machine-checked proofs. It draws closely on two OpenAI preprints, *Euclidean geometry in the asymptotic spectrum of tensors* (Nov 24) and *Arithmetic tensor geometry* (Dec 11, 2026), and its chapter notes give section-by-section attributions. This page describes what the book claims to prove; the proofs have not been checked here. Problems, chapter notes, solutions (PDF pp. 298–382), bibliography and index are not broken out. Summaries are in our own words.

**How it differs from "Done Right".** This is a separate work from [Arithmetic Tensor Geometry Done Right](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/arithmetic-tensor-geometry-done-right). That one is a 125-page undergraduate introduction that cites the hard theorems and sketches the applications to abc, RH and Schanuel. This one is a graduate text that proves its results, with one theorem (the modular plane) deferred to Volume II, and it stops at the machinery: abc appears only as a conjecture. Start with "Done Right" for the idea and come here for the proofs. For what rests on the theory, see [Math ch7](https://vwulf.github.io/ettuge/Deep-Dives/math/ch7#tensor-geometry-map).

**Reading paths.** Chapters 1–4 are the foundation. Chapter 5 is optional apart from Section 5.3, the convexity of cost. The road to the main theorem is Chapters 6, 7 (statement only), 8 and 9. For the number theory, read Chapters 4 and 10; Chapter 11 is about matrices and can be read mostly on its own.

## The book in one paragraph

Take a tensor whose indices live at different sites, and allow only a separate linear map at each site. What can be made from what, and at what price? The volume starts from matrix rank, where rank answers everything, and builds up to tensors on sites in the plane, where sharing one bit between two sites costs their distance. Over ℚ that rule alone forces the price of a bit shared by any set of sites: half the perimeter of its convex hull. Then arithmetic enters. A target may be approximated with two errors, one small in size and one divisible by a high power of 2, and the question is whether that makes it cheaper. If denominators stay small compared with the divisibility, it does not: first for the rank at every cut (Theorem 4.6), and then, for targets in the plane, for sums of many cheap terms (Theorem 9.13). The second step needs a geometric input, a system of costs on the whole Euclidean plane that respects such approximations, whose existence is stated here and proved in Volume II. The last two chapters turn to number theory. Field traces convert closeness at several embeddings into a two-error approximation, and an adelic inequality compares a matrix at the real place and at all primes, ending with a height problem for four rational points that is equivalent to the abc conjecture.

**Contents**

1. [Chapter 1. Matrices and tensors](ch1): Matrix rank becomes the first example of a cost that no local operation can increase.
2. [Chapter 2. Graph tensors and asymptotic subrank](ch2): Tensors built from shared indices on the edges of a graph, and what they can produce after taking large powers.
3. [Chapter 3. Mean width and spectral points](ch3): Sites are placed in the plane and wires are charged their length.
4. [Chapter 4. Approximation with two errors](ch4): Arithmetic enters: a target is approximated as Y = Z + G + L, with L small in norm, G divisible by 2^q and Z having at most b binary places, and the cut ranks of Z must still be nearly those of Y when b is small compared with q.
5. [Chapter 5. Codes, determinants and matrix products](ch5): Applications and a tool: group codes, determinants and matrix product states are priced by placement, and the cost of any tensor is shown to be a convex function of where its legs sit.
6. [Chapter 6. Boundary tensors and spectral spaces](ch6): Two themes meet here: the boundary comparison problem asks what a tensor's incoming legs say about the cost of approximating it, and spectral spaces turn out to be spaces of nonpositive curvature.
7. [Chapter 7. The modular plane theorem](ch7): States the theorem the rest of the theory rests on and explains its proof in outline: over ℚ there is a modular spectral space isometric to the Euclidean plane.
8. [Chapter 8. The boundary comparison](ch8): Proves that approximating a boundary tensor, even with both kinds of error, cannot cost less than its flux to first order.
9. [Chapter 9. The planar two-error theorem](ch9): The main theorem of the volume: a planar target approximated with a small relative error and a divisible error still has nearly its full cost, even for sums of many cheap terms and even when the relative error stays fixed.
10. [Chapter 10. Field traces and approximation at several embeddings](ch10): The trace of a number field turns closeness at different embeddings into one approximation with a small and a divisible error, so geometric lower bounds transfer from one embedding to another.
11. [Chapter 11. Singular values and heights at the places of Q](ch11): Compares a rational matrix at the real place and at every prime together.


---

## Chapter 1. Matrices and tensors

*PDF pp. 11–32*

Matrix rank becomes the first example of a cost that no local operation can increase. The chapter then builds tensor products, restriction, rank and subrank on any number of sites, and applies them to bilinear algorithms, where rank counts multiplications.

**1.1. Matrices as two-site tensors**  
A matrix is a tensor on two sites, and applying a linear map at each site gives a restriction. One matrix restricts to another exactly when its rank is at least as large, so rank says everything on two sites; it adds on direct sums and multiplies on products. Examples show how a small error or a relaxed pattern can save rank.  
*Terms:* rank factorisation, restriction, local maps, equivalence of matrices, direct sum, Kronecker product, Theorem 1.4  
→ PDF pp. 11–15 in [the PDF](https://drive.google.com/file/d/1Bvf_zB1sDJPUG2uon81O72GbhVZZ85gH/view)

**1.2. Tensor products and restriction**  
Tensors on a finite set of sites, with flattenings across cuts, unit tensors, and rank and subrank defined as the smallest unit tensor above and the largest below. Subrank ≤ every cut rank ≤ rank (Theorem 1.15), and cut rank is monotone, additive and multiplicative.  
*Terms:* universal property, flattening, cut rank, unit tensor, tensor rank, subrank, slice space  
→ PDF pp. 16–21 in [the PDF](https://drive.google.com/file/d/1Bvf_zB1sDJPUG2uon81O72GbhVZZ85gH/view)

**1.3. Bilinear algorithms**  
The least number of multiplications for a bilinear map is the rank of its tensor. Karatsuba and Strassen are worked out, seven multiplications are shown to be necessary for 2×2 matrices over every field, and the W tensor shows that cut ranks alone do not decide restriction.  
*Terms:* Karatsuba, bilinear algorithm, matrix multiplication tensor, Strassen's algorithm, Hopcroft–Kerr–Winograd lower bound, W tensor  
→ PDF pp. 22–28 in [the PDF](https://drive.google.com/file/d/1Bvf_zB1sDJPUG2uon81O72GbhVZZ85gH/view)


---

<a id="ch2"></a>
## Chapter 2. Graph tensors and asymptotic subrank

*PDF pp. 33–57*

Tensors built from shared indices on the edges of a graph, and what they can produce after taking large powers. On trees the cut ranks decide everything; on cycles they fail for single copies but give the right answer asymptotically.

**2.1. Graph tensors**  
Each edge of a hypergraph shares one index among its ends, and the cut rank is the product of the dimensions of the edges crossing the cut. A tensor is a restriction of a tree tensor exactly when its rank across each edge fits (Theorem 2.6). With a cycle present this breaks: a triangle of n-dimensional wires never yields n² shared values.  
*Terms:* hypergraph tensor, graph tensor, wire, tensor network, tree tensor networks, bond dimension, cycle  
→ PDF pp. 33–39 in [the PDF](https://drive.google.com/file/d/1Bvf_zB1sDJPUG2uon81O72GbhVZZ85gH/view)

**2.2. Tensor powers**  
Asymptotic rank and subrank exist as limits, and the matrix multiplication exponent ω is one of them. Asymptotic restriction allows a subexponential loss, degenerations imply it by interpolation, and slice rank bounds the subrank of W strictly below 2.  
*Terms:* Fekete's lemma, asymptotic rank, asymptotic subrank, exponent ω, asymptotic restriction, degeneration, border rank, slice rank, Tao's lemma  
→ PDF pp. 39–47 in [the PDF](https://drive.google.com/file/d/1Bvf_zB1sDJPUG2uon81O72GbhVZZ85gH/view)

**2.3. Asymptotic subrank of cycles**  
Zeroing out coordinates using sets with no solutions to an averaging equation turns a cycle of n-dimensional wires into a unit tensor of size n²·2^(−K√log n), so the asymptotic subrank is n² (Theorem 2.30). For unequal wires it is the product of the two smallest dimensions.  
*Terms:* Behrend sets, progression-free sets, coordinate restriction, zeroing out, matrix multiplication subrank, Theorem 2.34  
→ PDF pp. 47–53 in [the PDF](https://drive.google.com/file/d/1Bvf_zB1sDJPUG2uon81O72GbhVZZ85gH/view)


---

<a id="ch3"></a>
## Chapter 3. Mean width and spectral points

*PDF pp. 58–80*

Sites are placed in the plane and wires are charged their length. The question is what a bit shared by many sites must then cost, and the answer is the mean width of the set: half the perimeter of its convex hull.

**3.1. Mean width and cut ranks**  
Integrating the logarithm of cut rank over all lines gives a lower bound J that is monotone and additive on products, and equals the weighted mean width on every hypergraph tensor. It is not well behaved on direct sums, since different summands can dominate at different cuts.  
*Terms:* Cauchy's perimeter formula, mean width, integral geometry of lines, integrated logarithmic cut rank, diversity, Gaussian width  
→ PDF pp. 58–63 in [the PDF](https://drive.google.com/file/d/1Bvf_zB1sDJPUG2uon81O72GbhVZZ85gH/view)

**3.2. Spectral points and distances**  
Strassen's spectral points fix the problem with sums: functions that are additive on direct sums, multiplicative on products and monotone. Their logarithms, chosen consistently on all finite subsets, form a system of compatible costs, and the cost of a binary wire is a pseudometric. Moving a leg costs at most distance times its bits.  
*Terms:* spectral point, asymptotic spectrum, system of compatible costs, pseudometric, transport inequality, planar system, supremum P(X)  
→ PDF pp. 63–70 in [the PDF](https://drive.google.com/file/d/1Bvf_zB1sDJPUG2uon81O72GbhVZZ85gH/view)

**3.3. The cost of unit tensors in the plane**  
Over ℚ, prescribing only the Euclidean lengths of two-site wires forces the cost of every shared bit: it is exactly the mean width (Theorem 3.25). The proof bounds the cost of copying a label to a further site by the detour, then handles parallelograms by copying to points far away.  
*Terms:* common label, copying inequality, detour bound, parallelogram lemma, mean width formula  
→ PDF pp. 70–76 in [the PDF](https://drive.google.com/file/d/1Bvf_zB1sDJPUG2uon81O72GbhVZZ85gH/view)


---

<a id="ch4"></a>
## Chapter 4. Approximation with two errors

*PDF pp. 81–112*

Arithmetic enters: a target is approximated as Y = Z + G + L, with L small in norm, G divisible by 2^q and Z having at most b binary places, and the cut ranks of Z must still be nearly those of Y when b is small compared with q.

**4.1. Lower bounds for the rank of an approximation**  
The central estimate (Theorem 4.6): at every cut the rank of Z is at least (1 − ε²)·(q − log(1 + ε))/(q + b) times that of Y. A determinant is large modulo 2^q and small in absolute value at once unless the rank is high. Cyclic examples show the factor q/(q + b) is sharp.  
*Terms:* two-error approximation, divisible error, binary places, determinant argument, Theorem 4.6, sharpness examples  
→ PDF pp. 81–86 in [the PDF](https://drive.google.com/file/d/1Bvf_zB1sDJPUG2uon81O72GbhVZZ85gH/view)

**4.2. Simultaneous cut bounds**  
The estimate applied at all cuts together: a sum of few restrictions of products of wires that approximates Y must contain, at each cut, a term with nearly the full rank. The section also bounds approximation by overlap and defines the asymptotic wire length of a tensor. Different cuts may still use different terms.  
*Terms:* simultaneous cut bounds, overlap, asymptotic wire length, logarithmic cut rank, planar cuts  
→ PDF pp. 86–94 in [the PDF](https://drive.google.com/file/d/1Bvf_zB1sDJPUG2uon81O72GbhVZZ85gH/view)

**4.3. Modular comparison**  
Modular comparison X ⪯ Y says that large powers of X can be made from powers of Y up to both errors, with denominators negligible next to the divisibility. It is a preorder compatible with sums and products, respects cut ranks, and on two sites is the same as comparing ranks.  
*Terms:* modular comparison, dyadic tensors, transitivity, preorder, amplification  
→ PDF pp. 94–98 in [the PDF](https://drive.google.com/file/d/1Bvf_zB1sDJPUG2uon81O72GbhVZZ85gH/view)

**4.4. Spectral comparison**  
The analogue of Strassen's duality: X ⪯ Y holds exactly when every modular spectral point gives X at most the value of Y (Theorem 4.36). The same proof covers ordinary asymptotic restriction.  
*Terms:* modular spectral point, Strassen duality, spectral comparison, positive functionals  
→ PDF pp. 98–102 in [the PDF](https://drive.google.com/file/d/1Bvf_zB1sDJPUG2uon81O72GbhVZZ85gH/view)

**4.5. Compatible costs on a line**  
A spectral point can be extended to a new site placed anywhere between two old ones. Repeating this and taking limits gives compatible costs on the whole real line in which every wire costs its length (Theorem 4.44); averaging over projections then gives costs in the plane, though not Euclidean ones.  
*Terms:* extension of a spectral point, intermediate site, compactness, compatible costs on the line, projection  
→ PDF pp. 102–108 in [the PDF](https://drive.google.com/file/d/1Bvf_zB1sDJPUG2uon81O72GbhVZZ85gH/view)


---

<a id="ch5"></a>
## Chapter 5. Codes, determinants and matrix products

*PDF pp. 113–146*

Applications and a tool: group codes, determinants and matrix product states are priced by placement, and the cost of any tensor is shown to be a convex function of where its legs sit.

**5.1. Code tensors**  
The tensor of a group code has cut ranks given by a quotient group, and on a line the minimal trellis attains all of them at once, so the cost is exact. In the plane a four-letter code on a rectangle shows what cut ranks miss.  
*Terms:* group code, minimal trellis, state space, Forney–Trott, Viterbi decoding, path graph tensor  
→ PDF pp. 113–120 in [the PDF](https://drive.google.com/file/d/1Bvf_zB1sDJPUG2uon81O72GbhVZZ85gH/view)

**5.2. Determinant tensors**  
The Levi-Civita tensor with columns grouped by site has binomial cut ranks. Remembering which rows are used gives a cheapest network on a line, and in the plane the integrated cut rank is a sum of perimeters.  
*Terms:* Levi-Civita tensor, exterior power, binomial cut rank, free rows, weighted width  
→ PDF pp. 120–123 in [the PDF](https://drive.google.com/file/d/1Bvf_zB1sDJPUG2uon81O72GbhVZZ85gH/view)

**5.3. Convexity of the cost in the placement**  
In any planar system the cost H(T; placement) is jointly convex when all legs move along straight segments (Theorem 5.19), and so it is unchanged by translation. Exterior multiplication splits a wire into two endpoint terms. Later chapters use this.  
*Terms:* joint convexity, translation invariance, exterior multiplication, geodesic convexity  
→ PDF pp. 123–127 in [the PDF](https://drive.google.com/file/d/1Bvf_zB1sDJPUG2uon81O72GbhVZZ85gH/view)

**5.4. Determinant tensors with varying degrees on a line**  
Adding a score to each column's position prices determinant tensors with varying degrees. The best cost per column is the expected maximum of t_i + x_i Z for a logistic random variable Z, with a logarithmic error (Theorem 5.27).  
*Terms:* logistic distribution, Lagrange multipliers, scores, support function, minors  
→ PDF pp. 127–133 in [the PDF](https://drive.google.com/file/d/1Bvf_zB1sDJPUG2uon81O72GbhVZZ85gH/view)

**5.5. Matrix product representations with repeated blocks**  
Matrix product representations where part of the bond index passes unchanged through a site need less than the obvious path of wires. With repeated blocks and low-rank corrections the cost drops further (Theorem 5.37), an ingredient of the Leopoldt manuscript.  
*Terms:* matrix product state, bond dimension, repeated blocks, low-rank perturbation, Leopoldt and Gross–Kuz'min  
→ PDF pp. 133–142 in [the PDF](https://drive.google.com/file/d/1Bvf_zB1sDJPUG2uon81O72GbhVZZ85gH/view)


---

<a id="ch6"></a>
## Chapter 6. Boundary tensors and spectral spaces

*PDF pp. 147–177*

Two themes meet here: the boundary comparison problem asks what a tensor's incoming legs say about the cost of approximating it, and spectral spaces turn out to be spaces of nonpositive curvature.

**6.1. The boundary comparison problem**  
For a boundary tensor, in each direction some set of incoming legs determines the rest; integrating their projected bits gives the flux. The problem is whether every approximation with two errors must still cost at least the flux. On two sites it is proved directly.  
*Terms:* boundary tensor, incoming legs, flux, chambers, uniform bound, admissible approximation  
→ PDF pp. 147–152 in [the PDF](https://drive.google.com/file/d/1Bvf_zB1sDJPUG2uon81O72GbhVZZ85gH/view)

**6.2. Geodesics in spectral spaces**  
A spectral space is a metric space with compatible costs realising its distance. Midpoints can always be added without changing old costs, costs are convex along geodesics, and every spectral space embeds in a complete one with unique geodesics, keeping modularity (Corollary 6.18).  
*Terms:* spectral space, modular spectral space, ultralimit, division point, Busemann convexity, unique geodesics  
→ PDF pp. 152–160 in [the PDF](https://drive.google.com/file/d/1Bvf_zB1sDJPUG2uon81O72GbhVZZ85gH/view)

**6.3. Splitting a pair of wires across two cuts**  
Two crossing wires of t and u bits can be written as a sum of two tensors, one cheap at each of the two cuts that separate both pairs. The exponents are √(t² + u² ± δ), so squares appear where one expects a sum. The construction uses fermion operators and counts partitions by energy.  
*Terms:* shifted crossing, creation and annihilation operators, normal ordering, partitions, energy, growth of partitions  
→ PDF pp. 160–168 in [the PDF](https://drive.google.com/file/d/1Bvf_zB1sDJPUG2uon81O72GbhVZZ85gH/view)

**6.4. Curvature of spectral spaces**  
The squares in the crossing give the parallelogram inequality, and hence every geodesic spectral space over ℚ is CAT(0): its triangles are no fatter than Euclidean ones (Theorem 6.33).  
*Terms:* CAT(0), triangle comparison, CN inequality, parallelogram law, barycentre, projection onto convex sets  
→ PDF pp. 168–174 in [the PDF](https://drive.google.com/file/d/1Bvf_zB1sDJPUG2uon81O72GbhVZZ85gH/view)


---

<a id="ch7"></a>
## Chapter 7. The modular plane theorem

*PDF pp. 178–191*

States the theorem the rest of the theory rests on and explains its proof in outline: over ℚ there is a modular spectral space isometric to the Euclidean plane. The full proof is Volume II, and readers may take this chapter as a map.

**7.1. The theorem**  
The statement (Theorem 7.1) and its first consequence: a planar system over ℚ exists, so the supremum P over planar systems used throughout is well defined.  
*Terms:* modular plane, planar system, Theorem 7.1  
→ PDF pp. 178–179 in [the PDF](https://drive.google.com/file/d/1Bvf_zB1sDJPUG2uon81O72GbhVZZ85gH/view)

**7.2. Low-rank approximation of an identity matrix**  
The proof is by contradiction and ends on two sites. If no modular plane existed, the identity matrix on E bits would have a two-error approximation that saves a fixed fraction of the E bits with denominators only E^(1+o(1)) places long, which Theorem 4.6 forbids.  
*Terms:* rail identity, rank saving, denominator bound, contradiction  
→ PDF pp. 179–180 in [the PDF](https://drive.google.com/file/d/1Bvf_zB1sDJPUG2uon81O72GbhVZZ85gH/view)

**7.3. Plan of the proof**  
Building the plane reduces to realising the six distances of a unit square as closely as we like, because nonpositive curvature fills in the square and magnification gives the plane. If this fails, some fixed error is unavoidable (square exclusion), which feeds two branches: compressing wires and shortening addresses.  
*Terms:* square exclusion, pointed ultralimit, magnification, proof diagram  
→ PDF pp. 180–181 in [the PDF](https://drive.google.com/file/d/1Bvf_zB1sDJPUG2uon81O72GbhVZZ85gH/view)

**7.4. Trivalent networks and replication**  
The objects being compressed: networks of small tables with at most three binary indices each, taken in many copies. The claimed acceleration replaces them by a dyadic sum of much smaller networks, up to two errors, with a cheap difference.  
*Terms:* trivalent network, table, pins, elementary factor, replication, lanes, accelerated tensor  
→ PDF pp. 182–183 in [the PDF](https://drive.google.com/file/d/1Bvf_zB1sDJPUG2uon81O72GbhVZZ85gH/view)

**7.5. Reducing the total width**  
Wires are replaced by cheaper combinations at a cost measured by an energy, the weighted sum of squared widths. A six-point inequality gives energy factor 31/16 < 2, and each of two groupings then removes half. Port graphs, which exist under square exclusion, restore the degree.  
*Terms:* demand and supply, wire templates, energy, six-point inequality, port graphs, Poincaré inequality  
→ PDF pp. 183–186 in [the PDF](https://drive.google.com/file/d/1Bvf_zB1sDJPUG2uon81O72GbhVZZ85gH/view)

**7.6. Verification of a computation by a network**  
Large tables are computed on demand by a machine, and checking a run means sorting its memory accesses. That needs permutations with long addresses, which the second use of square exclusion shortens.  
*Terms:* random-access machine, signed runs, sorting memory accesses, tagged permutation, address length  
→ PDF pp. 186–188 in [the PDF](https://drive.google.com/file/d/1Bvf_zB1sDJPUG2uon81O72GbhVZZ85gH/view)

**7.7. The controller**  
A program that can read its own text arranges two sums that share the accelerated term. Subtracting cancels it and leaves the identity on one side and a low-rank approximation on the other.  
*Terms:* controller, diagonal argument, self-reference, cancellation  
→ PDF pp. 189–190 in [the PDF](https://drive.google.com/file/d/1Bvf_zB1sDJPUG2uon81O72GbhVZZ85gH/view)


---

<a id="ch8"></a>
## Chapter 8. The boundary comparison

*PDF pp. 192–216*

Proves that approximating a boundary tensor, even with both kinds of error, cannot cost less than its flux to first order. This is where the modular plane is first put to work.

**8.1. Extension of costs from a finite set**  
Kirszbraun-type extension into CAT(0) spaces shows that any costs on a finite set of planar points with short distances extend to the whole plane. So bounds need only be tested on the finite set.  
*Terms:* Kirszbraun theorem, Lang–Schroeder, 1-Lipschitz extension, spectral bound, minimax in CAT(0) spaces  
→ PDF pp. 192–196 in [the PDF](https://drive.google.com/file/d/1Bvf_zB1sDJPUG2uon81O72GbhVZZ85gH/view)

**8.2. Approximation of hypergraph tensors with small errors**  
For growing products of shared indices, a cheap approximation with small errors must still cost nearly the full weighted width, provided the number of binary places grows slowly (Theorem 8.9).  
*Terms:* precision, hypergraph tensors, dyadic height, comparison lemma  
→ PDF pp. 197–204 in [the PDF](https://drive.google.com/file/d/1Bvf_zB1sDJPUG2uon81O72GbhVZZ85gH/view)

**8.3. The midpoint construction**  
Copies of two labels are brought to the midpoint of two sites and multiplied there, at a cost matching the geometry, using progression-free sets again. Iterating reaches points far from both.  
*Terms:* midpoint construction, Behrend sets, multiplication at a site  
→ PDF pp. 204–207 in [the PDF](https://drive.google.com/file/d/1Bvf_zB1sDJPUG2uon81O72GbhVZZ85gH/view)

**8.4. Extension of a common index to a further site**  
A common index can be copied to one more site at a main cost equal to the increase in mean width, by interpolation that also works when the old indices disagree.  
*Terms:* label copying, interpolation, mean width increment  
→ PDF pp. 207–209 in [the PDF](https://drive.google.com/file/d/1Bvf_zB1sDJPUG2uon81O72GbhVZZ85gH/view)

**8.5. Proof of the boundary comparison**  
Put one far-away site for each chamber of directions, reconstruct the whole boundary point there from the incoming legs, and compare with a unit tensor. The result is the boundary comparison, Theorem 8.15.  
*Terms:* boundary comparison, zonotope, chambers, flux lower bound, Theorem 8.15  
→ PDF pp. 209–215 in [the PDF](https://drive.google.com/file/d/1Bvf_zB1sDJPUG2uon81O72GbhVZZ85gH/view)


---

<a id="ch9"></a>
## Chapter 9. The planar two-error theorem

*PDF pp. 217–237*

The main theorem of the volume: a planar target approximated with a small relative error and a divisible error still has nearly its full cost, even for sums of many cheap terms and even when the relative error stays fixed.

**9.1. Reduction to finitely many test wires**  
The boundary comparison for exact products of wires is equivalent to having a planar system. A finite list of tensors can be tested against finitely many wires at once.  
*Terms:* test wires, finite reduction, equivalence with planar system  
→ PDF pp. 217–219 in [the PDF](https://drive.google.com/file/d/1Bvf_zB1sDJPUG2uon81O72GbhVZZ85gH/view)

**9.2. A tensor network on a lattice box**  
Many copies of the target are tiled over a lattice box so that the boundary is small next to the volume, which magnifies precision per boundary bit. Random signed permutations keep the error from growing under contraction (Theorem 9.7).  
*Terms:* lattice box, tiles, check tensors, random signed permutations, boundary flux  
→ PDF pp. 220–226 in [the PDF](https://drive.google.com/file/d/1Bvf_zB1sDJPUG2uon81O72GbhVZZ85gH/view)

**9.3. The planar two-error bound**  
Expanding a tensor power by how often each error occurs, and pricing each type by its entropy, gives Theorem 9.13. In the asymptotic form (Corollary 9.17), if 2^o(n) products of wires approximate the n-th power with vanishing relative error and b/q → 0, then some product has length at least n·w(Y) − o(n).  
*Terms:* planar two-error bound, method of types, entropy, Theorem 9.13, Corollary 9.17, overlap bound  
→ PDF pp. 226–235 in [the PDF](https://drive.google.com/file/d/1Bvf_zB1sDJPUG2uon81O72GbhVZZ85gH/view)


---

<a id="ch10"></a>
## Chapter 10. Field traces and approximation at several embeddings

*PDF pp. 238–261*

The trace of a number field turns closeness at different embeddings into one approximation with a small and a divisible error, so geometric lower bounds transfer from one embedding to another.

**10.1. The trace in a quadratic field**  
In ℚ(√2), if T is close to Y and its conjugate is close to a cheap U, multiply by an element that is small at one embedding and divisible by a power of 2, then take the trace. The rank of U is then bounded below in terms of that of Y (Theorem 10.6).  
*Terms:* conjugation, trace, trace multiplier, units, quadratic field, Theorem 10.6  
→ PDF pp. 238–243 in [the PDF](https://drive.google.com/file/d/1Bvf_zB1sDJPUG2uon81O72GbhVZZ85gH/view)

**10.2. Polynomial families and dyadic rounding**  
Rounding a low-rank matrix to b binary places can raise the rank to about b. Tensors given by polynomial families can be rounded at a polynomial cost in rank, uniformly for all compatible costs (Theorem 10.15), and an example shows some loss is needed.  
*Terms:* polynomial family, certificate, dyadic rounding, truncation, rank growth  
→ PDF pp. 243–249 in [the PDF](https://drive.google.com/file/d/1Bvf_zB1sDJPUG2uon81O72GbhVZZ85gH/view)

**10.3. Approximation at several embeddings**  
The general archimedean transfer theorem for a number field: if T is close to a target at one embedding, then a cheap approximation at another embedding has to be charged for heights and degree (Theorem 10.28).  
*Terms:* number field, order, archimedean place, logarithmic height, codifferent, archimedean transfer  
→ PDF pp. 249–257 in [the PDF](https://drive.google.com/file/d/1Bvf_zB1sDJPUG2uon81O72GbhVZZ85gH/view)


---

<a id="ch11"></a>
## Chapter 11. Singular values and heights at the places of Q

*PDF pp. 262–297*

Compares a rational matrix at the real place and at every prime together. Local singular values, the product formula and entropy give a sum inequality over places, and the chapter ends with a height problem equivalent to abc.

**11.1. Smith form and local singular values**  
Smith normal form supplies p-adic singular values, parallel to the real ones. They measure the best approximation of given rank at each place, and count ranks modulo primes and modulo any integer.  
*Terms:* product formula, Smith normal form, invariant factors, local singular values, Eckart–Young, determinantal divisors  
→ PDF pp. 262–268 in [the PDF](https://drive.google.com/file/d/1Bvf_zB1sDJPUG2uon81O72GbhVZZ85gH/view)

**11.2. Adelic comparison for matrices**  
A local functional weighs rank against size at each place. Summed over all places its excess over log rank is at least (λ/2)·log r (Theorem 11.19), with equality for the identity. The derivative at zero reads off the invariant factors and bounds how much rank can drop modulo primes.  
*Terms:* adelic comparison, local functional, entropy variational formula, rank drop modulo p, Theorem 11.19, Theorem 11.25  
→ PDF pp. 268–276 in [the PDF](https://drive.google.com/file/d/1Bvf_zB1sDJPUG2uon81O72GbhVZZ85gH/view)

**11.3. Simultaneous approximation of powers**  
If low-rank matrices approximate the powers of M at several places at once, the product of the errors is bounded below by a minor of M (Theorem 11.30), even though the approximants differ from place to place.  
*Terms:* simultaneous approximation, Σ-integral, minors, exponential rate  
→ PDF pp. 276–278 in [the PDF](https://drive.google.com/file/d/1Bvf_zB1sDJPUG2uon81O72GbhVZZ85gH/view)

**11.4. Low-rank approximation of matrix powers**  
The exact exponent of the best rank-2^(tm) approximation to the m-th power is an entropy-constrained maximum over the singular values (Theorem 11.34), and the local functional is recovered from it by a further maximisation.  
*Terms:* error exponent, entropy maximum, best low-rank approximation  
→ PDF pp. 278–282 in [the PDF](https://drive.google.com/file/d/1Bvf_zB1sDJPUG2uon81O72GbhVZZ85gH/view)

**11.5. Tensors on several sites**  
The same bounds hold for tensors on several sites, cut by cut, as long as the same cut is used at every place.  
*Terms:* flattening, several sites, Corollary 11.38  
→ PDF pp. 282–283 in [the PDF](https://drive.google.com/file/d/1Bvf_zB1sDJPUG2uon81O72GbhVZZ85gH/view)

**11.6. Minimising heights on the projective line**  
The least product of lengths of several rows under a determinant-one change of coordinates is given by a fractional perfect matching weighted by the pairwise determinants (Theorem 11.44), attained in isotropic position when no line has too much mass.  
*Terms:* twisted height, projective line, fractional perfect matching, isotropic position, geometric invariant theory, Julia invariant  
→ PDF pp. 284–290 in [the PDF](https://drive.google.com/file/d/1Bvf_zB1sDJPUG2uon81O72GbhVZZ85gH/view)

**11.7. Four rational points**  
For four points the minimum is the largest of three products of determinants, two of which sum to the third. If points only collide modulo 2 and 3, the only values are 2, 3, 4 and 9. Bounding the minimum by the radical is equivalent to the abc conjecture; the book states this and does not use OpenAI's claimed proof.  
*Terms:* pairings of four points, determinant identity, coincidence modulo p, radical, abc conjecture, Masser–Oesterlé  
→ PDF pp. 290–292 in [the PDF](https://drive.google.com/file/d/1Bvf_zB1sDJPUG2uon81O72GbhVZZ85gH/view)

