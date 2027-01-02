# Shtukas: What We Know So Far

*Started Dec 30, 2026 · updated Jan 1, 2027 · Vishwas*

> **Status: a reading note on a moving subject.** Shtukas are settled over function fields and at a single prime. Over the integers there is a program by Peter Scholze, whose lecture notes are marked as not proofread, an anonymous Lean library, [`constantterm/gln`](https://github.com/constantterm/gln), and a new series of papers from OpenAI. We found no expert confirmation of the last two. We read the library at one fixed commit and did not compile it. What we did not check is in [§8](#s8).

<!-- section-index:begin -->
## Contents {#contents}

- [Summary](#summary)
- [1. The settled definitions](#s1)
- [2. The same definition with time in it](#s2)
- [3. The proposals for ℤ](#s3)
- [4. Scholze's program](#s4)
- [5. What the Lean library defines](#s5)
  - [5.1 The closest match to the classical definition](#s5-1)
  - [5.2 The one with two legs](#s5-2)
  - [5.3 The one the Riemann hypothesis uses](#s5-3)
  - [5.4 The one for Galois representations](#s5-4)
  - [5.5 Is the shift by log p really Frobenius?](#s5-5)
- [6. OpenAI's arithmetic tensor curve](#s6)
  - [6.1 Number fields as covers, and what happens at ramified primes](#s6-1)
- [7. What this says about number](#s7)
- [8. What is checked and what is not](#s8)
- [Tool and computational resource disclosure](#tool-and-computational-resource-disclosure)
- [References](#references)

*Every heading links to itself: hover (or tap the link icon) and copy the link to share a section, e.g. `#s6` for section 6.*
<!-- section-index:end -->

## Summary {#summary}

A shtuka is a bundle compared with its own Frobenius twist, where the comparison may fail at a few points called legs. The difficulty over ℤ is that there is no single Frobenius to twist by.

| Level | What is known | Where |
|---|---|---|
| **Settled** | Shtukas for a curve over a finite field, and at one prime p | [§1](#s1) |
| **Settled, in a new form** | The finite-field case rewritten with a time line: waiting log q is the same as applying Frobenius | [§2](#s2) |
| **Program** | Scholze's hoped-for space for ℤ. "I cannot currently construct the theory" | [§3](#s3), [§4](#s4) |
| **Claimed in Lean** | Several structures called "shtuka" in an anonymous library. Outside checks support the proofs, not the meaning of the definitions | [§5](#s5) |
| **Claimed by OpenAI** | A space with a flow for every number field, used in place of shtukas. It defines no shtuka over ℤ | [§6](#s6) |
| **Unknown** | Whether the library's shtukas are the ones Scholze's program asks for. Scholze says the relation is unclear. Also whether OpenAI's space is the one Scholze hopes for | [§4](#s4), [§6](#s6) |

The idea shared by the recent proposals is that size is a direction of motion, and a prime p is a loop of length log p in that motion. [§7](#s7) says what that means for the question behind this note: what is a number, geometrically?

[↑ Contents](#contents)

## 1. The settled definitions {#s1}

Let X be a curve over a finite field and S a test space over the same field. A shtuka over S is a bundle E on X × S, together with an isomorphism away from the legs x₁, …, xₘ:

```text
φ : (id_X × Frob_S)* E  ≅  E      on (X × S) minus the graphs of x₁, …, xₘ
```

This works because X and S share a base field, so Frobenius can act on S and leave X alone. The integers have no such base. That is the missing ingredient.

| Setting | What is twisted | Legs | Source |
|---|---|---|---|
| Curve over a finite field, GLₙ | Vector bundle, by Frobenius of S | Points of the curve | Drinfeld, with two legs ([survey](https://arxiv.org/html/2411.10248v1)) |
| Curve over a finite field, any G | G-torsor, by Frobenius of S | Points of the curve | Varshavsky; [V. Lafforgue](https://arxiv.org/abs/1803.03791) |
| One prime p | Bundle on "S × Spa ℤₚ", by Frobenius of S | Untilts of S: ways to lift S out of characteristic p | [Scholze 2018, Def. 7.4](https://www.math.uni-bonn.de/people/scholze/Rio.pdf); [Pappas–Rapoport, Def. 2.4.3](https://arxiv.org/abs/2106.08270) |

[↑ Contents](#contents)

## 2. The same definition with time in it {#s2}

[Scholze's notes](https://people.mpim-bonn.mpg.de/scholze/Jugendtraum.pdf) (Definition 2.7, Propositions 2.8 and 2.9) rewrite the finite-field case. Take the curve over the algebraic closure k, add a time line, and glue so that waiting log q equals applying Frobenius:

```text
X^Weil = (X_k × ℝ) / (Frob_k × log q)^ℤ
```

- **With no legs**, a shtuka is just a vector bundle on this space.
- **With legs**, it is a vector bundle away from finitely many points (xᵢ, tᵢ). A leg now has a time as well as a place.

To see why, follow the bundle E_t as t runs once round the circle. It stays constant until t passes some tᵢ, where it is modified at xᵢ. After time log q it must agree with the Frobenius twist of where it started. That chain of modifications, closed up by Frobenius, is the old definition.

Definition 5.3 of the notes does the same at one prime. This is the form meant to extend to ℤ, because it asks for a flow rather than for one Frobenius.

[↑ Contents](#contents)

## 3. The proposals for ℤ {#s3}

| Proposal | Stand-in for Frobenius | Standing |
|---|---|---|
| [Deninger](https://arxiv.org/abs/math/0204110) | A flow whose closed orbits are the primes, with orbit p of length log p | An analogy. Deninger says a system realizing it would be "very desirable" |
| [Scholze, 2018](https://www.math.uni-bonn.de/people/scholze/Rio.pdf) | None given for ℤ | "There should exist a theory of shtukas in the number field case" |
| [Chojecki, September 2026](https://www.ulam.ai/archive/arithmetic_shtukas.pdf) | The same kind of flow, with legs that must move along it | Proved for an explicit model, not tied to Scholze's space |
| [ULAM.AI, December 15, 2026](https://www.ulam.ai/archive/shtukas-over-spec-z.pdf) | Raising matrix entries to the p-th power at each prime | The authors' own label for a condition in an earlier Lean release. That release does not contain the shtuka definition, according to what Alpöge told Scholze |
| [Scholze, December 2026](https://people.mpim-bonn.mpg.de/scholze/Jugendtraum.pdf) | An action of the real numbers ≥ 1 on a hoped-for space (Spec ℤ)^Weil | A program, described in [§4](#s4) |
| [`constantterm/gln`](https://github.com/constantterm/gln), December 2026 | A flow in scale | Lean definitions and proofs, described in [§5](#s5) |
| [OpenAI, December 31, 2026](https://github.com/openai/math/blob/a2bbc6fd79ca59f967fa6599169d1e688ca75185/preprints/The-arithmetic-tensor-curve-December-30-2026/README.md) | A time flow on a new space C_F | Not a shtuka theory. It is a claimed space on which legs could move, described in [§6](#s6) |

[↑ Contents](#contents)

## 4. Scholze's program {#s4}

Scholze's notes, *Shtukas over Spec(ℤ): Ein Jugendtraum*, state the goal as a dream: "There is a theory of shtukas over Spec(ℤ)." The disclaimer follows: "I cannot currently construct the theory." On [MathOverflow](https://mathoverflow.net/a/519575), Scholze dates the work to about 2014. Five points matter here.

- **The space comes first.** The goal is a "Weil-type incarnation of Spec(ℤ)". For diophantine problems Scholze says the space matters more than the shtukas on it, because it should support differentials and so an arithmetic Kodaira–Spencer class.
- **An obstacle that is mostly cleared.** At one prime, the test objects used to define the space depend on p (Warning 5.1). Lecture VI rebuilds them in a common setting, Gestalten, and says the issue then "largely disappears". What remains is to join the pieces into one global space.
- **Duality is an adjunction.** Lecture VII expects the space to have a duality, stated through the right adjoint to compactly supported cohomology (Expectation 8.1). This would explain where Fourier transforms come from.
- **The place at infinity has a shape.** Lecture VIII argues, heuristically, that the part over the real numbers is the twistor-P¹, a sphere-like curve with no real points (Definition 9.2).
- **The link to the Lean library is open.** The notes credit the library with a proposed definition "resolving virtually all the questions mentioned above", made with very heavy use of AI, and say that its relation to the course "is not clear to me".

[↑ Contents](#contents)

## 5. What the Lean library defines {#s5}

The word "shtuka" names several different structures in the library. Four matter for this comparison.

### 5.1 The closest match to the classical definition {#s5-1}

[`ShtukaCondition`](https://github.com/constantterm/gln/blob/9924a353b78b2920c20fdf585ae0e302d6206451/Results/Clauses/Shtukas/Defs.lean#L221) takes a filtration T(μ) that depends on a scale μ > 0. Stretching the scale by a small factor t > 1 must change nothing, except just after each leg aᵢ:

```text
T(μ/t) = T(μ)    unless μ is in (aᵢ, t·aᵢ], where the two differ by a fixed type ℓᵢ
```

Stretching replaces the Frobenius twist, and the legs are scales rather than primes. This resembles the time tᵢ of a leg in [§2](#s2), but that comparison is ours, not the library's or Scholze's. We found no theorem in the library that uses this condition, so it reads as a dictionary entry rather than the engine of a proof.

### 5.2 The one with two legs {#s5-2}

[`Sht`](https://github.com/constantterm/gln/blob/9924a353b78b2920c20fdf585ae0e302d6206451/GaussianModel/AllRanks/ShtukaField/Defs.lean) is built as a limit of lattices with a chosen direction. It carries a flow and [two legs](https://github.com/constantterm/gln/blob/9924a353b78b2920c20fdf585ae0e302d6206451/GaussianModel/AllRanks/ShtukaField/Legs.lean).

- On each leg, the flow restricts to a map that the code calls `frob`, defined for every real time.
- A matrix h leaves the first leg alone and moves the second by time log of the absolute value of det h.
- A Fourier-type "mirror" [swaps the two legs](https://github.com/constantterm/gln/blob/9924a353b78b2920c20fdf585ae0e302d6206451/GaussianModel/AllRanks/ShtukaField/ReflectionExchange.lean).

### 5.3 The one the Riemann hypothesis uses {#s5-3}

[`Shtukas n`](https://github.com/constantterm/gln/blob/9924a353b78b2920c20fdf585ae0e302d6206451/GaussianModel/AllRanks/Defs/Shtukas.lean#L28) is not a bundle. It is a table of intersection numbers of degree 2r for GLᵣ, with rules for sign and symmetry. The library derives the critical line from its [existence](https://github.com/constantterm/gln/blob/9924a353b78b2920c20fdf585ae0e302d6206451/GaussianModel/AllRanks/HodgeSign/Main.lean) for r ≥ 2, and it states that one [exists for every number field](https://github.com/constantterm/gln/blob/9924a353b78b2920c20fdf585ae0e302d6206451/GaussianModel/AllRanks/ModeratePlaces/NumberFieldShtukas.lean).

The degree fits the classical picture, where Drinfeld's space of rank r shtukas with two legs has dimension 2r. That match is our inference. The code does not say it.

### 5.4 The one for Galois representations {#s5-4}

[`ShtukaOf`](https://github.com/constantterm/gln/blob/9924a353b78b2920c20fdf585ae0e302d6206451/Challenge.lean#L28665) attaches to a representation a family of lattices Z(s), one for each scale s. At a good prime p, conjugating by Frobenius carries Z(s) to Z(p·s) and back, within bounds. Here the scale and the actual Galois Frobenius are tied together directly.

### 5.5 Is the shift by log p really Frobenius? {#s5-5}

Yes at p, but not everywhere at once. The flow exists for all real times and belongs to no prime. In the definition of [A(t)](https://github.com/constantterm/gln/blob/9924a353b78b2920c20fdf585ae0e302d6206451/GaussianModel/Foundations/Statement/Codes.lean), the library's curve-like object for the integers, the shift enters as a congruence at p:

```text
A(t + j·log p) ≈ A(t)    measured at p, for j = 1, 2, 3, …
```

So A(t) moves, but seen from p it nearly returns to itself after time log p. That is a closed loop of length log p, as in Deninger's picture. The library's [`IsFrobenius`](https://github.com/constantterm/gln/blob/9924a353b78b2920c20fdf585ae0e302d6206451/GaussianModel/LanglandsGroup/Defs.lean#L12) says the same for covers: a Frobenius at p is an element of degree log p that fixes a point where the shortest such loop has length log p.

[Two Routes to Ramanujan for Maass Forms](maass-ramanujan-two-routes.md#s2) follows A(t) through one complete argument.

[↑ Contents](#contents)

## 6. OpenAI's arithmetic tensor curve {#s6}

On December 31, 2026 OpenAI released 39 papers and a [guide](https://github.com/openai/math/blob/a2bbc6fd79ca59f967fa6599169d1e688ca75185/preprints/The-arithmetic-tensor-curve-December-30-2026/README.md) under the title *The arithmetic tensor curve*. They claim to build a space for each number field F, and to prove the Riemann hypothesis, Ramanujan and the Langlands correspondence for GLₙ with it. The space is written C_F.

**It defines no shtuka over ℤ.** In a text search of all the papers, the word turns up in comparisons with earlier work and in arguments at a single prime, where shtukas are already settled. We found no global definition. But the series claims something close to what a shtuka needs: a space with a flow, and copies of it that move separately.

| Classical ingredient | Counterpart on C_F |
|---|---|
| Frobenius acting on the curve | A time flow. Each prime v of norm q is a closed orbit of period log q, and each place at infinity is a fixed point |
| The product of the curve with itself | Cartesian powers of C_F. The flow can act on one factor while the others stay fixed |
| Legs, where a bundle is modified | Chains of lattice modifications at marked positions ([Paper VII.A](https://github.com/openai/math/blob/a2bbc6fd79ca59f967fa6599169d1e688ca75185/preprints/The-arithmetic-tensor-curve-December-30-2026/VII.A/README.md)) |
| Partial Frobenius, which moves one leg at a time | Moving one position through one period, in a function of n positions |

The second row matters most. Over ℤ, the product of Spec ℤ with itself is just Spec ℤ again, so two legs have no room to move apart. Powers of C_F are meant to supply that room.

The [guide](https://github.com/openai/math/blob/a2bbc6fd79ca59f967fa6599169d1e688ca75185/preprints/The-arithmetic-tensor-curve-December-30-2026/guide/guide.tex#L775) makes the comparison itself. Drinfeld and L. Lafforgue work with moduli of shtukas, where "partial Frobenius moves one leg at a time". Then: "Here we translate individual lattice modifications at a prime." So the series keeps the moving legs and does without the moduli space. The table is our summary of that comparison.

**On Scholze's program**, the guide cites the lecture notes twice. It says that a local comparison between C_ℚ and the hoped-for (Spec ℤ)^Weil ["remains open"](https://github.com/openai/math/blob/a2bbc6fd79ca59f967fa6599169d1e688ca75185/preprints/The-arithmetic-tensor-curve-December-30-2026/guide/guide.tex#L257). It also recalls Scholze's request for complex local systems that would cover even nonalgebraic cuspidal representations, and offers local systems on C_F for them.

The papers do not cite `constantterm/gln`, and we did not compare the two constructions.

### 6.1 Number fields as covers, and what happens at ramified primes {#s6-1}

[Paper I](https://github.com/openai/math/blob/a2bbc6fd79ca59f967fa6599169d1e688ca75185/preprints/The-arithmetic-tensor-curve-December-30-2026/I/paper.tex#L412) describes how the spaces for different number fields fit together. The space C_F is a cover of C_ℚ, and the arithmetic of F shows up as the shape of that cover.

- **Sheets are embeddings.** The number of sheets is the degree of F over ℚ, one for each way of embedding F in the algebraic numbers.
- **Frobenius shuffles the sheets.** Going once round the loop at p takes time log p. It permutes the sheets, once sheets that inertia exchanges are grouped together.
- **Places are cycles.** A place v above p is one cycle of this shuffle. It closes up after f_v laps, where f_v is the residue degree, so its loop has length f_v·log p = log q_v.

The simplest example is F = ℚ(i), with two sheets (our example, not the paper's):

| Prime | In ℚ(i) | Loops above p | Sheets in each loop's group |
|---|---|---|---|
| 5 | Splits into two places | Two, each of length log 5 | 1 |
| 3 | Stays prime, f = 2 | One, of length 2·log 3 | 1 |
| 2 | Ramifies, e = 2 and f = 1 | One, of length log 2 | 2 |

The last row is the catch. At 2 there is one loop of length log 2, the same length as the loop at 2 for ℚ itself. Loop length gives f but says nothing about e, so **loop length alone cannot see ramification**.

The paper's answer is to keep track of the symmetries that fix a position. In its words, "To recover its ramification we must retain the symmetries that fix a position." This is why C_F is a stack, a space whose points carry their own symmetry groups:

```text
C_ℚ = [K \ Y]        C_F = [K_F \ Y]

Y     the positions
K     a compact group of symmetries that maps onto the Galois group of ℚ
K_F   the part of K that lies over the Galois group of F
```

The symmetries that fix a position at p and take no time map onto inertia. Passing from C_ℚ to C_F shrinks that group, and the index is exactly the ramification index e (Paper I, Theorem 1.2). So nothing is lost: f is in the length of the loop, and e is in the symmetry of its points.

With the symmetries kept, the cover has no branching, "even at a ramified prime". An orbifold works in a similar way. The map z ↦ z² branches at 0, but it becomes an honest two-sheeted cover once 0 remembers its symmetry of order 2. That comparison is ours.

**How near is this to a shtuka?** On X, Chojecki wrote that the arithmetic tensor curve "looks like the closest we have to the absolute shtuka". We would put it a little differently: it is closer to the space that a shtuka over ℤ would live on. A shtuka would also need a bundle on that space, or on its powers, that matches its own Frobenius shift except at a few legs. We found no such definition in the papers.

[↑ Contents](#contents)

## 7. What this says about number {#s7}

The question behind this note was what a number is, geometrically. Is it like Fourier analysis and time series, like an adjunction, or like points with lines acting as fields? Each picture lands on a different part of the structure.

| Picture | Where it appears |
|---|---|
| **Points and fields** | A number n is a function on the primes, with value n mod p in the field 𝔽ₚ. In the flow picture each prime is also a loop of length log p |
| **Fourier and time series** | Scale is the time axis and the primes are its periods. In `Sht`, Fourier duality swaps the two legs. In Scholze's Lecture VII, Fourier transforms come from the expected duality |
| **Adjunction** | This justifies the first row: maps from a space X to Spec A match ring maps from A to functions on X. Scholze's expected duality is also stated through an adjoint |

The first two rows are one picture. Over a finite field, points and time already sit together in the space X^Weil, where Frobenius is the same as waiting log q. Over ℤ each prime wants its own waiting time, log p, and the space must hold them all at once. That is what Scholze hopes for and what OpenAI claims to have built.

This is our reading, put together from the sources above. None of them states it in this form.

[↑ Contents](#contents)

## 8. What is checked and what is not {#s8}

- **The Lean proofs have outside support.** On [Andrew Sutherland's page](https://math.mit.edu/~drew/gln/), in the copy we read on Dec 31, six of eight checks had passed, two gave no verdict, and none had rejected the library. Lean's Comparator passed on Dec 30.
- **That does not settle what the definitions mean.** The checks show that proofs match their formal statements. The shtuka entry, [`shtukas_definition`](https://github.com/constantterm/gln/blob/9924a353b78b2920c20fdf585ae0e302d6206451/Challenge.lean#L37755), is a statement about the library's own structures, so calling them shtukas over ℤ is a judgement for experts. We found no such expert review as of Jan 1, 2027.
- **Our reading of the library was partial.** We read the definitions and top-level statements at commit `9924a35`, still the latest on Jan 1. We compiled nothing, and we did not read the proofs that the intersection numbers in [§5.3](#s5-3) exist.
- **Scholze's notes are preliminary.** We read the version dated Dec 29, 2026, which stops at Lecture VIII for the Christmas break. We read the introduction, the program and Lectures VI to VIII directly, and the rest partly through summaries.

- **OpenAI's series is new and we read little of it.** We read parts of the guide, parts of the introduction to Paper I, the passages in Papers I, VII, VII.A and XV.B that mention shtukas, and the [Lean scope note](https://github.com/openai/math/blob/a2bbc6fd79ca59f967fa6599169d1e688ca75185/lean/docs/389.md), which lists Papers I–VIII and XI–XIII but not VII.A. We checked no proof and ran no Lean.

What would change this page: later lectures in Scholze's course, a paper or expert account of the library's definitions, or a proof that connects any of these to Scholze's space.

[↑ Contents](#contents)

## Tool and computational resource disclosure {#tool-and-computational-resource-disclosure}

Claude Opus 5.6 (Anthropic), used through Claude Code, was used extensively to read the sources and the Lean library and to draft this page, at the author's direction; the commits record this. The text is not machine-checked. The author takes responsibility for the content. This statement follows the [Leiden Declaration](https://arxiv.org/abs/2609.35334) and Tao's [Mathematics in the age of AI](https://arxiv.org/abs/2608.16753): say openly which tools were used and for what, and keep credit and responsibility with humans. The AI system is therefore acknowledged here rather than listed as an author.

[↑ Contents](#contents)

## References {#references}

- Peter Scholze, [Shtukas over Spec(ℤ): Ein Jugendtraum](https://people.mpim-bonn.mpg.de/scholze/Jugendtraum.pdf), lecture notes, MPIM Bonn, winter 2026/27, version of Dec 29, 2026.
- Peter Scholze, [answer on MathOverflow](https://mathoverflow.net/a/519575) about absolute shtukas, December 2026.
- Peter Scholze, [p-adic geometry](https://www.math.uni-bonn.de/people/scholze/Rio.pdf), ICM 2018.
- Georgios Pappas and Michael Rapoport, [p-adic shtukas and the theory of global and local Shimura varieties](https://arxiv.org/abs/2106.08270).
- Vincent Lafforgue, [Shtukas for reductive groups and Langlands correspondence for function fields](https://arxiv.org/abs/1803.03791).
- Christopher Deninger, [arXiv:math/0204110](https://arxiv.org/abs/math/0204110), on flows and the primes.
- Przemysław Chojecki, post on X about the arithmetic tensor curve, Jan 1, 2027.
- Przemysław Chojecki, [arithmetic shtukas](https://www.ulam.ai/archive/arithmetic_shtukas.pdf), Sept 26, 2026.
- ULAM.AI, [shtukas over Spec ℤ](https://www.ulam.ai/archive/shtukas-over-spec-z.pdf), Dec 15, 2026.
- [constantterm/gln](https://github.com/constantterm/gln/tree/9924a353b78b2920c20fdf585ae0e302d6206451), anonymous Lean 4 library, December 2026, read at commit `9924a35`.
- OpenAI, [The arithmetic tensor curve](https://github.com/openai/math/blob/a2bbc6fd79ca59f967fa6599169d1e688ca75185/preprints/The-arithmetic-tensor-curve-December-30-2026/README.md), 39 papers and a guide, edition of Dec 30, 2026, released Dec 31, read at commit `a2bbc6f`.
- Andrew Sutherland, [verification files for the GLₙ library](https://math.mit.edu/~drew/gln/), copy read on Dec 31, 2026.
