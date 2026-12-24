<a id="ch1"></a>
# Arithmetic Tensor Geometry II: The Modular Plane

> "GPT-6.3 Astra" (as credited on the title page) · December 22, 2026 · 387 PDF pages, 6 chapters with problems and worked solutions · [Volume I: Multilinear Algebra and Diophantine Approximation](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/arithmetic-tensor-geometry-1-multilinear-algebra) · [the PDF in Drive](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

PDF page = printed page + 10. **Authorship and status.** The title page and PDF metadata give the author as "GPT-6.3 Astra"; no human author, editor or publisher is named. It is not peer-reviewed, and the text mentions no machine-checked proofs. It draws closely on two OpenAI preprints, *Euclidean geometry in the asymptotic spectrum of tensors* (Nov 24) and *Arithmetic tensor geometry* (Dec 11, 2026), and its chapter notes give section-by-section attributions. This page describes what the book claims to prove; the proofs have not been checked here. The argument follows Sections 9–15 of the December 11 preprint and proves only the plane case. Problems, chapter notes, solutions (PDF pp. 356–380), bibliography and index are not broken out. Summaries are in our own words.

**How to read it.** The whole volume proves one theorem by contradiction. The preface suggests reading Section 3.1 next to Section 6.13, where the two incompatible bounds meet, before the constructions; Figure 3.1 (PDF p. 39) is the dependency map. For a short outline first, read [Chapter 7 of Volume I](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/arithmetic-tensor-geometry-1-multilinear-algebra/ch7). For a gentler introduction to the theory, see [Arithmetic Tensor Geometry Done Right](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/arithmetic-tensor-geometry-done-right).

**The proof on one line.** No modular plane → every modular space misses the unit square by a fixed amount → wires can be compressed (Ch. 3–4) and addresses shortened (Ch. 5) → a self-reading program cancels the leftovers (Ch. 6) → the identity on E bits gets a two-error approximation of cost (2 − c)E → contradiction with the rank bound of Theorem 1.25.

## The book in one paragraph

Volume II proves the theorem Volume I depends on: over ℚ there is a system of costs on the whole Euclidean plane that gives every binary wire its length and never increases under modular comparison, that is, under approximations with one small and one highly divisible error. Suppose there were none. Then no modular spectral space can contain even an approximate unit square, and this rigidity can be exploited twice. It produces bounded-degree graphs that let a tensor network's wires be compressed again and again, and it forces long routing paths into line, which lets permutations be carried out with much shorter addresses. Together these replace a large network, up to the two errors, by a sum of much smaller ones. A program that reads its own code then arranges for the smaller networks to cancel, leaving an approximation of an identity matrix with a fixed fraction of its rank saved and modest denominators. An elementary determinant argument rules that out. The strategy resembles a complexity-theoretic diagonal argument: geometry supplies the speed-up, and self-reference turns the speed-up into a contradiction.

**Contents**

1. [Chapter 1. Preliminaries](ch1): Recalls everything needed from Volume I, so the book can be read alone by a reader who accepts the quoted results.
2. [Chapter 2. Squares and costs on a line](ch2): Reduces building a whole plane to realising the six distances of one unit square as closely as we like.
3. [Chapter 3. Compression on the line](ch3): The analytical core: assuming square exclusion, a network of wires on the line can be replaced, up to two errors, by a dyadic sum of networks carrying far fewer bits.
4. [Chapter 4. Computing the compressed network](ch4): After compression the tables are too large to write down, so this chapter gives short programs that compute any entry on demand, and arranges for each computation to be checked by a small network.
5. [Chapter 5. Routing a permutation](ch5): The second use of square exclusion: permuting 2^g words needs g-bit addresses, and this chapter rewrites such a permutation as a dyadic sum of networks whose permutations have shorter addresses.
6. [Chapter 6. The modular plane](ch6): Iterates compression and routing until only small tables remain, then uses a program that reads its own code to turn the saving into a forbidden approximation of the identity.


---

## Chapter 1. Preliminaries

*PDF pp. 11–28*

Recalls everything needed from Volume I, so the book can be read alone by a reader who accepts the quoted results. The one estimate the final contradiction turns on, the rank bound for two errors, is proved again in full.

**1.1. Tensors and restriction**  
Tensors on a finite set of sites, restriction by local maps, direct sums and products, unit tensors, rank and cut rank, with the basic rules.  
*Terms:* restriction, unit tensor, cut rank, flattening  
→ PDF pp. 11–13 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**1.2. Hypergraph tensors**  
Tensors made of indices shared along the edges of a hypergraph, their cut ranks as products over crossing edges, and restriction along trees.  
*Terms:* hypergraph tensor, wire, identity blocks, tree  
→ PDF pp. 13–15 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**1.3. Spectral points and costs**  
Mean width, spectral points and systems of compatible costs, with transport of a leg along a wire and suprema over families of systems.  
*Terms:* mean width, spectral point, compatible costs, transport, supremum of costs  
→ PDF pp. 15–19 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**1.4. Approximation with two errors and modular comparison**  
The decomposition Y = Z + G + L and the bound on cut ranks of Z (Theorem 1.25), proved here. Then modular comparison, its duality with modular spectral points, and the existence of costs on the line.  
*Terms:* two-error approximation, Theorem 1.25, modular comparison, spectral comparison, line  
→ PDF pp. 19–22 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**1.5. Spectral spaces**  
Metric spaces whose distance comes from compatible costs, their ultralimits, convexity of cost along geodesics, and embedding in complete uniquely geodesic spaces.  
*Terms:* modular spectral space, ultralimit, division point, joint convexity, completion  
→ PDF pp. 23–25 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**1.6. Curvature**  
Geodesic spectral spaces over ℚ have nonpositive curvature (Theorem 1.43), with the comparison inequalities and barycentres used later.  
*Terms:* CAT(0), triangle comparison, barycentre  
→ PDF pp. 25–26 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)


---

<a id="ch2"></a>
## Chapter 2. Squares and costs on a line

*PDF pp. 29–38*

Reduces building a whole plane to realising the six distances of one unit square as closely as we like. If that is impossible there is a fixed gap, square exclusion, which drives everything after.

**2.1. Flat triangles**  
When one comparison inequality in a CAT(0) space is an equality, the whole triangle is flat and Euclidean.  
*Terms:* flat triangle lemma, comparison angle, equality case, convex hull  
→ PDF pp. 29–31 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**2.2. Parallel lines**  
Lines that stay a bounded distance apart span flat strips, and all lines parallel to a given one form a product with ℝ. Used later when long routing columns become parallel in a limit.  
*Terms:* flat strip theorem, product decomposition, parallel geodesics, Bridson–Haefliger  
→ PDF pp. 31–32 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**2.3. Squares in modular spectral spaces**  
Four points with a rectangle's six distances extend to a full flat rectangle, and magnifying a square about its centre gives a plane. So either there is a modular plane, or every modular spectral space misses the unit square by at least a fixed η (Proposition 2.5).  
*Terms:* square exclusion, rectangle extension, magnification, pointed ultralimit, Proposition 2.5  
→ PDF pp. 33–35 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**2.4. Costs on the Euclidean line**  
On the line, where modular costs exist unconditionally, every shared index costs the spread of its sites, costs are translation invariant, and on two sites the cost is distance times log rank.  
*Terms:* supremum on the line P₁, translation invariance, homogenisation, weighted width  
→ PDF pp. 35–37 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)


---

<a id="ch3"></a>
## Chapter 3. Compression on the line

*PDF pp. 39–110*

The analytical core: assuming square exclusion, a network of wires on the line can be replaced, up to two errors, by a dyadic sum of networks carrying far fewer bits.

**3.1. A lower bound for the rank**  
Sets the target. On E bits, a two-error approximation C of the identity costs at least 2E − o(E) unless its denominators are enormous, while the rest of the book shows that square exclusion would give one costing (2 − c)E (Theorem 3.2).  
*Terms:* rail identity, Lemma 3.1, Theorem 3.2, proof by contradiction  
→ PDF pp. 40–41 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**3.2. Trivalent networks and replication**  
Defines networks of small tables, elementary factors of size V = 2^h and their many copies, and replication by lanes. States the acceleration theorem, which brings the size per pin from h^A down to h^ε (Theorem 3.8).  
*Terms:* trivalent network, pins, elementary factor, replicated network, lanes, acceleration theorem  
→ PDF pp. 41–45 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**3.3. Substitution of wires**  
How to swap one bundle of wires for another. If the demand never costs more than the best supply at any modular spectral point, templates realise the swap in bulk, with controlled digits and errors.  
*Terms:* wire templates, motifs, demand and supply, digit expansion  
→ PDF pp. 46–51 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**3.4. Energies of width vectors**  
Measures a network by the weighted sum of squared widths. A quadratic distance inequality with constant J gives a substitution that multiplies the energy by about J, so J < 2 is what is needed.  
*Terms:* energy, width vector, quadratic inequality, minimax net, rounding  
→ PDF pp. 51–57 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**3.5. An inequality for six points**  
An inequality between distances of six points in a CAT(0) space gives J = 31/16. This is the improvement over the triangle inequality, which gives exactly 2.  
*Terms:* six-point inequality, CAT(0), energy factor 31/16  
→ PDF pp. 57–59 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**3.6. A Poincaré inequality on Grassmannians**  
First use of square exclusion. For maps from a Grassmannian over 𝔽₂ into a modular spectral space, average squared distances are controlled by adjacent subspaces with a constant strictly better than the one a flat square would allow (Lemma 3.30).  
*Terms:* Poincaré inequality, Grassmannian, quadrilateral inequality, nonlinear spectral gap  
→ PDF pp. 59–62 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**3.7. Sparse stochastic matrices with small Poincaré constant**  
Random linear maps turn that gain into sparse stochastic matrices whose Poincaré constant grows more slowly than their size.  
*Terms:* stochastic matrix, sparsification, random linear map, tensor powers  
→ PDF pp. 63–66 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**3.8. Port graphs**  
A replacement product with a fixed inner graph yields graphs of bounded degree that satisfy a Poincaré inequality for all maps into modular spectral spaces (Theorem 3.36): expanders relative to these spaces, available only under the contradiction hypothesis.  
*Terms:* port graph, zig-zag and replacement product, Mendel–Naor, expanders, Reingold–Vadhan–Wigderson  
→ PDF pp. 66–69 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**3.9. Packing a wire network**  
Packs six-point configurations into a wire network so that each of the two groupings acts in all copies at once, even at shared vertices. No square exclusion here.  
*Terms:* wire network, bases and lanes, packing, position maps  
→ PDF pp. 69–73 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**3.10. Reducing the energy and restoring the degree**  
A packing step lowers the energy but raises the degree; a restoring step with a port graph brings the degree back at bounded cost. Several of the first pay for one of the second, giving a compression cycle (Theorem 3.48).  
*Terms:* packing step, restoring step, compression cycle, degree sequence  
→ PDF pp. 73–81 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**3.11. Loads and changes of coordinates**  
The error terms are only safe if no few configurations carry most of the load. Random affine changes of the lane coordinates spread the load evenly between groups.  
*Terms:* load, histogram, affine maps, groups and slices  
→ PDF pp. 81–86 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**3.12. Regrouping and the decrease in load**  
Groups are sized to the load at each base, with influence decaying over graph distance, and one round then halves a bound on the total load (Theorem 3.55).  
*Terms:* regrouping, load halving, potential, graph distance  
→ PDF pp. 86–93 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**3.13. The tables after a substitution**  
Entrywise errors can blow up when wires are contracted, so the expansion is rewritten in exact digits and the new tables are followed through each step.  
*Terms:* digit expansion, contraction error, table images  
→ PDF pp. 93–95 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**3.14. Error estimates for one substitution**  
Bounds the entries and row sums of the new tables after one substitution, so that the number of terms stays countable.  
*Terms:* row bound, integral tables, substitution error  
→ PDF pp. 95–98 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**3.15. Compression of a replicated network**  
Iterates the rounds: a replicated network equals a dyadic sum of compressed networks plus a small and a divisible error (Theorem 3.61).  
*Terms:* compression theorem, rounds, dyadic sum, Theorem 3.61  
→ PDF pp. 98–105 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)


---

<a id="ch4"></a>
## Chapter 4. Computing the compressed network

*PDF pp. 111–190*

After compression the tables are too large to write down, so this chapter gives short programs that compute any entry on demand, and arranges for each computation to be checked by a small network.

**4.1. Compaction and sorting**  
Two list operations that recur: compaction, moving marked items together through a sparse network, and sorting long lists with sorters of short length.  
*Terms:* compaction, sorting scheme, columnsort, Leighton  
→ PDF pp. 111–116 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**4.2. Computations in networks**  
Defines a random-access machine that can guess words and carries a sign; the value of a computation is the signed count of its accepting runs. Every run has to be counted exactly once, or cancellations fail.  
*Terms:* signed random-access machine, accepting runs, word length, unique counting  
→ PDF pp. 116–119 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**4.3. Verifying a run**  
A Boolean circuit becomes a network of three-index tables with one path per input, and a run is verified by sorting its memory accesses by address and time.  
*Terms:* circuit to network, memory consistency, trace sorting  
→ PDF pp. 119–122 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**4.4. Two implementations of sorting**  
Batcher's bitonic sorter gives fully explicit sorting, while tagged permutation tensors make sorting a call to an external permutation with long addresses.  
*Terms:* bitonic sort, tagged permutation tensor, address, tag network  
→ PDF pp. 123–127 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**4.5. Routines and plans**  
Subprograms are made clean, returning the same state whatever they guessed, so that their values multiply. A plan divides a computation into tasks that exchange messages.  
*Terms:* clean routine, plan of tasks, dictionary, free memory  
→ PDF pp. 127–132 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**4.6. Simulating short words by long words**  
Packs many short-word steps into one long word and checks pairs of packets from a precomputed table, which avoids losing a factor h.  
*Terms:* packets, table lookup, word simulation  
→ PDF pp. 132–139 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**4.7. Direct simulation**  
Where a polynomial loss is affordable, long words and arbitrary code are simulated step by step.  
*Terms:* direct simulation, polynomial overhead  
→ PDF pp. 139–141 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**4.8. Evaluating the compressed network by plans**  
The main statement of the chapter (Theorem 4.31): each compressed network is a sum, over a short global report and local reports, of plans with bounded work and message length, independently in each component.  
*Terms:* masked network, global report, local report, Theorem 4.31  
→ PDF pp. 142–146 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**4.9. Indexing the terms of the expansion**  
Fixes tie-breaking so that recorded histograms and digits determine every choice, giving each term of the expansion one history.  
*Terms:* layout, history, canonical choices, decisions  
→ PDF pp. 146–152 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**4.10. A recursive description of the tables**  
Each table entry has a record that can be checked against boundedly many others, so correctness is a local condition.  
*Terms:* position record, view, local checking, backward and forward patterns  
→ PDF pp. 152–161 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**4.11. Plans of tasks**  
Builds the tasks that check records and reported sums, with one sign and one count for each nonzero term.  
*Terms:* prescription, messages, task code  
→ PDF pp. 161–168 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**4.12. Global and local reports**  
Splits the data into what all components must agree on and what each can choose freely, which gives the product structure of the theorem.  
*Terms:* global report, fibre, independence of components  
→ PDF pp. 168–175 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**4.13. Stages of compression**  
A stage packages many components into identical modules that differ only in the settings of extra pins; a rearrangeable network connects them.  
*Terms:* stage, module, control pins, Beneš network  
→ PDF pp. 176–178 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**4.14. Compression of a trivalent stage**  
Divides components among modules so that one bound on message length fits all, and compresses a trivalent stage into a new one that calls tagged permutations.  
*Terms:* cyclic allocation, message length, stage compression  
→ PDF pp. 178–187 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)


---

<a id="ch5"></a>
## Chapter 5. Routing a permutation

*PDF pp. 191–292*

The second use of square exclusion: permuting 2^g words needs g-bit addresses, and this chapter rewrites such a permutation as a dyadic sum of networks whose permutations have shorter addresses.

**5.1. Tagged permutations and routing stages**  
Routes any permutation through a fixed number of stages of crossbars, each handling only about 2^(tg) positions. Joining steps into chains gives extra links that will later be tested against the geometry.  
*Terms:* crossbar, routing structure, chains, tiles, edge colouring  
→ PDF pp. 191–196 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**5.2. Local realisability by modular pseudometrics**  
Asks which distances between positions a modular spectral space can realise, locally in a ball. Each position is a column with a centre and two far ends, and the excess measures how far proposed distances overshoot.  
*Terms:* modular pseudometric, core graph, demand pairs, discrepancy, excess  
→ PDF pp. 197–201 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**5.3. Rigidity of long columns**  
Without a modular plane, long columns with small error must be almost translates of one line, since two parallel lines at positive distance would span a flat square. This is the local flattening argument (Lemma 5.13).  
*Terms:* local flattening, parallel lines, ultralimit, rigidity  
→ PDF pp. 201–205 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**5.4. Reducing the distances by probes**  
On a single line, displacements in one direction along a chain must add up, contradicting the short link across it. Adding a few probe links therefore lowers the achievable distances (Theorem 5.15).  
*Terms:* probes, marked tiles, greedy selection, Theorem 5.15  
→ PDF pp. 205–208 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**5.5. Subroutines and colour strings**  
Turns the routing into programs: maps computed with advice, graph tests, and an edge colouring computed by short colour strings.  
*Terms:* subroutine with advice, colour strings, edge colouring  
→ PDF pp. 209–213 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**5.6. Computing the routing and the probe selection**  
The routing and the greedy choice of probes are computed from the permutation by an explicit program, without ever computing a pseudometric (Proposition 5.25).  
*Terms:* greedy chains, machine encoding, probe selection  
→ PDF pp. 213–218 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**5.7. Duality and local substitution rules**  
A minimax argument turns the failure of distances into lists of local rules for replacing data wires by cheaper combinations with catalyst wires.  
*Terms:* linear programming duality, substitution rule, ball class, catalyst  
→ PDF pp. 219–224 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**5.8. Powers of templates and truncation**  
Applies a rule to many copies and groups the outcomes by histogram instead of by order, truncating terms that are too small or too divisible.  
*Terms:* template powers, histograms, truncation, expansion forest  
→ PDF pp. 224–229 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**5.9. Routing terms and allocations**  
Bookkeeping for a partly rewritten permutation: which links carry how many bits, and how much of the demand is still active.  
*Terms:* allocation, routing term, parameter set, active demand  
→ PDF pp. 229–233 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**5.10. Rounds and the expansion tree**  
Each round applies rules on many disjoint balls; when too few are available, probes are added instead. The rounds form an expansion tree.  
*Terms:* rounds, expansion tree, reductions  
→ PDF pp. 233–238 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**5.11. Adding probes**  
A probe costs something even when empty. Temporarily halving the active demand and restoring it gradually makes a potential function decrease anyway.  
*Terms:* probe installation, potential function, scale parameter  
→ PDF pp. 238–241 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**5.12. Expansion for a fixed permutation**  
Combines the steps: for one permutation, a bounded number of rounds leaves total length about 10 times the data volume, down from N stages' worth, plus catalyst wires (Proposition 5.43).  
*Terms:* single-permutation expansion, length bound, depth of the tree  
→ PDF pp. 241–245 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**5.13. Grouping the terms by data vectors**  
Groups the leaves for all permutations by data vectors, so that one network with many settings can serve every address list, with each leaf counted once.  
*Terms:* cell tensor, link family, batches, data vector  
→ PDF pp. 245–251 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**5.14. A switching network for the transports**  
A deterministic switching network carries bits over whichever links a leaf uses, and is defined even for settings that never occur.  
*Terms:* switching network, deterministic network, transports  
→ PDF pp. 251–255 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**5.15. Sorting with calls of small address length**  
Sorts memory accesses digit by digit with very short addresses, packing many records with the same digit into one word.  
*Terms:* stable radix sort, call volume, tag network composition  
→ PDF pp. 255–263 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**5.16. The local maps as string operations**  
Describes the local linear maps as scripts of cutting, copying and joining strings, with positions fixed by the histograms alone.  
*Terms:* scripts, slots and stacks, substrings  
→ PDF pp. 263–269 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**5.17. Circuits for the local maps**  
Compiles the scripts to Boolean circuits of nearly linear size with exactly one accepting path per term.  
*Terms:* circuit size, segment extraction, unique decoding  
→ PDF pp. 269–273 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**5.18. Computing the settings**  
A program recovers every switch setting and script from the permutation and the histograms (Proposition 5.72).  
*Terms:* settings, descriptors, computation of leaves  
→ PDF pp. 274–281 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**5.19. Reducing the address length once**  
Assembles the chapter into one reduction, Lemma 5.73: calls with g-bit addresses become a dyadic sum of networks calling shorter addresses, with controlled volume and a saving on the catalyst wires.  
*Terms:* address reduction, active flags, descriptor length, Lemma 5.73  
→ PDF pp. 281–289 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)


---

<a id="ch6"></a>
## Chapter 6. The modular plane

*PDF pp. 293–355*

Iterates compression and routing until only small tables remain, then uses a program that reads its own code to turn the saving into a forbidden approximation of the identity. The contradiction proves the modular plane theorem.

**6.1. Iterating the reduction of the address length**  
Plans one pass (Lemma 6.2): compress a stage, then shorten its addresses step by step until no permutation calls are left, ending with a smaller trivalent network.  
*Terms:* one iteration, descent, stage  
→ PDF pp. 293–295 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**6.2. Compaction of active calls**  
Most calls are idle in any given term. Active ones are compacted into few large calls so that volume does not accumulate.  
*Terms:* switchable call, idle assignment, compaction  
→ PDF pp. 295–297 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**6.3. The splice of catalyst rails**  
Transfers the saving made on catalyst wires to the outer wires, by weaving catalyst rails into the old rails in a cyclic pattern on the line.  
*Terms:* splice, catalyst rails, grid construction, cyclic assignment  
→ PDF pp. 297–300 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**6.4. Address lengths and volume bounds**  
Fixes the sequence of address lengths and the budget at each level, so that the saving stays proportional to the number of rails.  
*Terms:* address sequence, volume bounds, stopping index  
→ PDF pp. 300–302 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**6.5. One level of the descent**  
Terms with a large positive exponent go into the divisible error and those with a very negative one into the small error, so only a middle range is routed. One level is then carried out.  
*Terms:* truncation by exponent, one level, error split  
→ PDF pp. 302–309 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**6.6. A rearrangeable network**  
Beneš's network realises all the rearrangements needed by settings of a single fixed network with lanes.  
*Terms:* Beneš network, lanes, control settings  
→ PDF pp. 309–311 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**6.7. The iterated descent**  
Repeats the pass a fixed number of times, taking the size per pin from h^A to h^ε. This proves the acceleration theorem (Proposition 6.15).  
*Terms:* acceleration, iteration count, Proposition 6.15  
→ PDF pp. 311–314 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**6.8. The elementary factor and the controller**  
Chooses the elementary factor to be a universal machine that runs whatever program is on its pins. A second program, the controller, selects which contractions of the network are summed.  
*Terms:* universal machine, controller, contraction datum  
→ PDF pp. 314–317 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**6.9. A network that permutes intervals**  
Routes rail pins to copies in intervals, needing only a few bits of description, using a linear-size superconcentrator.  
*Terms:* interval routing, superconcentrator, Valiant, functional network  
→ PDF pp. 317–325 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**6.10. Two approximations for every controller**  
For any controller u, the sum Z(u) has two approximations: a cheap one from acceleration, and one by an explicit sum F(u) of plans obtained from a second compression.  
*Terms:* Z(u), F(u), second compression, admissible triples  
→ PDF pp. 325–333 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**6.11. Executing a plan on the copies of the elementary factor**  
The original copies of the machine can themselves execute the compressed plans, once work, inputs and messages are balanced across copies (Lemma 6.32).  
*Terms:* load balancing, plan execution, rail intervals  
→ PDF pp. 333–339 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**6.12. Verifying the runs of the controller**  
The controller's own long run is split into small tasks that check consecutive steps and sorted memory accesses.  
*Terms:* run verification, supervising program, bitonic layers on lists  
→ PDF pp. 340–349 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

**6.13. The diagonal argument and the modular plane**  
A controller that reads its own code is built so that Z(u) = I + F(u). Subtracting cancels F and leaves the identity approximated at cost (2 − c)E, against the bound of Section 3.1. So square exclusion is false and the modular plane exists (Theorem 6.39).  
*Terms:* diagonal argument, self-reference, cancellation, Theorem 6.38, Theorem 6.39  
→ PDF pp. 349–353 in [the PDF](https://drive.google.com/file/d/1pBWznj8kysHSABIH52nVAko9_i4C1FRC/view)

