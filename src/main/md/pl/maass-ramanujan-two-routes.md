# Two Routes to Ramanujan for Maass Forms

*Started Dec 29, 2026 · updated Dec 30, 2026 · Vishwas*

> **Status: a reading note on an unconfirmed proof.** The source is an anonymous Lean library, [`constantterm/gln`](https://github.com/constantterm/gln), released in late December 2026 with no paper. We read the main statements and the top-level arguments at one fixed commit, which every code link here points to. We did not compile the library, and we did not check the long geometric and automorphic lemmas underneath. What is known about outside checks is in [§7](#s7).

<!-- section-index:begin -->
## Contents {#contents}

- [Summary](#summary)
- [1. The statement](#s1)
- [2. Route 1: the geometric argument](#s2)
- [3. The correlation step](#s3)
  - [3.1 The averages are too small](#s3-1)
  - [3.2 One prime makes the vector longer, or pins an inner product](#s3-2)
  - [3.3 It cannot be pinned at all K primes](#s3-3)
  - [3.4 What this hides](#s3-4)
- [4. Route 2: functoriality](#s4)
- [5. The converse theorem](#s5)
- [6. Are the two routes independent?](#s6)
  - [6.1 The headline theorem uses both routes](#s6-1)
  - [6.2 Ramanujan comes before the Riemann hypothesis](#s6-2)
- [7. How far to trust this](#s7)
- [Tool and computational resource disclosure](#tool-and-computational-resource-disclosure)
- [References](#references)

*Every heading links to itself: hover (or tap the link icon) and copy the link to share a section, e.g. `#s6` for section 6.*
<!-- section-index:end -->

## Summary {#summary}

A Maass form is a wave on the hyperbolic plane that is symmetric under integer matrices. The Ramanujan conjecture bounds the numbers `a_p` attached to it, one per prime, by 2 in absolute value. For Maass forms this was a famous open problem. Their `a_p` are not expected to be algebraic numbers in general, so the usual tool, a Galois representation, is not available.

The library proves the bound twice.

- **Route 1, geometric.** Build a curve-like object for the integers, show that the `a_p` must correlate with the traces of a representation attached to it, get the Riemann hypothesis for the form's L-function from geometry, and read off Ramanujan.
- **Route 2, functoriality.** Show that every tensor power of the form is again automorphic. A crude bound on all the powers at once forces the sharp bound on the form. The Riemann hypothesis is never used.

The two proofs have no file of the library in common. An error in one would leave the other standing. That holds for Maass forms. The library's headline Ramanujan theorem, for GLₙ over every number field, [uses both routes](#s6-1).

[↑ Contents](#contents)

## 1. The statement {#s1}

Take a Maass cusp form `f` of level 1 that is an eigenfunction of all the Hecke operators, normalised so that the operator at `p` has eigenvalue `a_p`. Write `a_p = α + α⁻¹`. The conjecture says `α` lies on the unit circle, which is the same as saying `a_p` has absolute value at most 2.

What was known before gives `‖α‖ < p^θ` for some `θ` below 1/2, where `‖·‖` is absolute value. That bound grows with `p`, so it is far from the conjecture. Both routes use a bound of this kind as an input, and each turns it into `‖α‖ = 1`.

The two final theorems are not the same:

| | Route 1 | Route 2 |
| --- | --- | --- |
| Lean theorem | [`level_one`](https://github.com/constantterm/gln/blob/9924a353b78b2920c20fdf585ae0e302d6206451/GaussianModel/RankTwo/Main.lean#L14) | [`Maass.final`](https://github.com/constantterm/gln/blob/9924a353b78b2920c20fdf585ae0e302d6206451/Functoriality/SmallRank/Assembly/MainTheorems/SelbergRamanujan.lean) |
| Forms covered | Level 1 as stated; it is a special case of a theorem for GL₂ over any number field | Every level N, any character, at primes not dividing N |
| Riemann hypothesis for the form | Yes, and Ramanujan is deduced from it | Not proved, not used |
| Selberg's 1/4 bound | Not part of `level_one` | [Yes](https://github.com/constantterm/gln/blob/9924a353b78b2920c20fdf585ae0e302d6206451/Functoriality/SmallRank/Statements/MaassForms/Classical.lean#L31) |

[↑ Contents](#contents)

## 2. Route 1: the geometric argument {#s2}

1. **A curve for the integers.** The library builds a family [`A(t)`](https://github.com/constantterm/gln/blob/9924a353b78b2920c20fdf585ae0e302d6206451/GaussianModel/Foundations/Statement/Codes.lean#L33) indexed by a real number `t`. Moving `t` by `log p` changes almost nothing "near `p`", so each prime acts like a closed loop of length `log p`. [Covers](https://github.com/constantterm/gln/blob/9924a353b78b2920c20fdf585ae0e302d6206451/GaussianModel/RankTwo/BaseField/Defs.lean#L77) of this object have symmetry groups with a degree map to ℝ, and each prime gives a Frobenius class of degree `log p`.
2. **The Riemann hypothesis for covers.** Finite-dimensional unitary representations `ρ` of these groups have L-functions that satisfy it. As we read it, the argument follows Weil's proof for curves, with positivity on the curve times itself.
3. **The form becomes geometry.** A Maass form is a function on lattices in the plane, and the Hecke operator at `p` averages over the `p + 1` neighbouring lattices. On a suitable surface, `a_p/2` becomes an [inner product of two classes](https://github.com/constantterm/gln/blob/9924a353b78b2920c20fdf585ae0e302d6206451/GaussianModel/RankTwo/Arithmetic/FieldProperties.lean#L68).
4. **Correlation.** The `a_p` cannot be uncorrelated with every Frobenius trace of dimension at most 2. This is the heart of the route, and [§3](#s3) works it out.
5. **From correlation to equality.** [Rankin–Selberg theory](https://github.com/constantterm/gln/blob/9924a353b78b2920c20fdf585ae0e302d6206451/GaussianModel/RankTwo/Automorphic/Primes/Correlation.lean) shows that a correlated `a_p` is either a trace, or close on average to minus a trace, up to a twist `p^(iτ)`. A [separate geometric argument](https://github.com/constantterm/gln/blob/9924a353b78b2920c20fdf585ae0e302d6206451/GaussianModel/RankTwo/SignComparison/NoOppositeForm.lean) rules out the minus sign. [Saha's survey](https://drive.google.com/file/d/1nDNHbssd7UH2sUpFBiCtylaklH9fvTDu/view) (§3.4) explains why only these cases are left: the possible correlations are whole numbers, and their squares add up to at most 1, so exactly one is nonzero. So `a_p = tr ρ(Frob_p)` for almost all `p`, with `ρ` unitary of dimension 2.
6. **Finish.** `L(s, f)` agrees with `L(s, ρ)` up to finitely many factors, so its zeros with positive real part are on the line 1/2. Suppose `‖α‖ > 1` at some `p`. [Removing the factor at `p`](https://github.com/constantterm/gln/blob/9924a353b78b2920c20fdf585ae0e302d6206451/GaussianModel/RankTwo/Automorphic/Primes/RiemannRamanujan.lean) creates a zero with real part `log_p ‖α‖`, which must then be 1/2. That means `‖α‖ = √p`, and the known bounds exclude it.

This reaches forms with no Galois representation because `ρ` is a representation of the new group, not of a Galois group. Nothing asks the `a_p` to be algebraic.

[↑ Contents](#contents)

## 3. The correlation step {#s3}

**Claim.** The numbers `a_p` have a nonzero correlation with `tr σ(Frob_p)`, for some irreducible unitary `σ` of dimension 1 or 2. In [Lean](https://github.com/constantterm/gln/blob/9924a353b78b2920c20fdf585ae0e302d6206451/GaussianModel/RankTwo/Arithmetic/GeometricHypotheses.lean#L23), the sums of `(log p / p) · a_p · tr σ(Frob_p)` over windows of primes do not tend to 0.

Suppose not. The proof builds a vector of length at most 1, then a longer one, then a longer one again, each time adding at least a fixed amount to the squared length. After finitely many steps the length passes 1, which is a contradiction. Here is where the fixed amount comes from.

### 3.1 The averages are too small {#s3-1}

Average over primes in a window, with weight `log p / p`. A window of length 1 in `log p` has total weight close to 1. Three facts are needed.

- **The `a_p` are not small.** The average of `a_p²` tends to 1. A fourth-moment bound shows that this is not carried by a few huge values. Along a sequence of windows, the primes with `‖a_p‖ ≤ Λ` contribute [at least 1/2](https://github.com/constantterm/gln/blob/9924a353b78b2920c20fdf585ae0e302d6206451/GaussianModel/RankTwo/Automorphic/Ideals/Main.lean#L36), for a fixed `Λ`.
- **Dimensions 1 and 2 contribute nothing.** That is the assumption we are trying to contradict.
- **Dimensions 3 and up contribute little.** An irreducible of dimension `d` can account for at most `1/d²`, so [at most 1/9](https://github.com/constantterm/gln/blob/9924a353b78b2920c20fdf585ae0e302d6206451/GaussianModel/RankTwo/Arithmetic/Sampling/FrobeniusMeans.lean#L100).

From here on, averages run only over the primes with `‖a_p‖ ≤ Λ`; the rest are a small error. Let `F` be any continuous function on the symmetry group with values in a finite-dimensional space and length at most 1. Expanding `F` into irreducibles gives, up to small errors:

```text
length of  average( a_p · F(Frob_p) )   ≤   average(a_p²)/4 + 1/9
```

The average of `a_p²` is at least 1/2, and a quarter of that is 1/8, which is more than 1/9. So the right side is strictly less than `average(a_p²)/2`. There is a fixed gap `γ > 0`:

```text
length of  average( a_p · F(Frob_p) )  +  γ   ≤   average(a_p²)/2
```

This is where "dimension at most 2" comes from. Had the claim allowed only dimension 1, the leftover would be 1/4 instead of 1/9, and 1/8 would not beat it. The code asks for a second moment above [4/9](https://github.com/constantterm/gln/blob/9924a353b78b2920c20fdf585ae0e302d6206451/GaussianModel/RankTwo/Arithmetic/Sampling/FrobeniusConjugates.lean#L8), which is four times 1/9.

By a sampling argument, the inequality holds for [a fixed number `K` of primes](https://github.com/constantterm/gln/blob/9924a353b78b2920c20fdf585ae0e302d6206451/GaussianModel/RankTwo/Arithmetic/Sampling/FrobeniusConjugates.lean#L72) `p₁, …, p_K` as well as for the average, with a smaller gap. The primes can also be chosen to avoid any small bad set.

### 3.2 One prime makes the vector longer, or pins an inner product {#s3-2}

At each stage the proof holds a vector `X` of length at most 1, built from the [form's own class](https://github.com/constantterm/gln/blob/9924a353b78b2920c20fdf585ae0e302d6206451/GaussianModel/RankTwo/HybridCorrelationCriterion/EigenvalueCorrelation/AlgebraicPart.lean#L16) `η` at an earlier scale. Go to a new prime `p` at a much larger scale. There are now two vectors whose inner product with the new class `η` is known:

- the old vector, moved by a group element `g` that depends on the prime: `⟨gX, η⟩ = ‖X‖²`;
- a "far" vector `D` of length at most 1, which sees the Hecke operator: `⟨D, η⟩ = a_p/2`.

Project `η` to the space containing both, and call the result `X′`. The part of `X′` along `gX` is `gX` itself. What is left, `X′ − gX`, is orthogonal to `gX`, and its inner product with `D` is `a_p/2 − ⟨D, gX⟩`. Since `D` has length at most 1, Cauchy–Schwarz gives [the key inequality](https://github.com/constantterm/gln/blob/9924a353b78b2920c20fdf585ae0e302d6206451/GaussianModel/RankTwo/HybridCorrelationCriterion/EigenvalueCorrelation/MatrixCoefficients.lean):

```text
‖X′‖²   ≥   ‖X‖²  +  ( a_p/2 − ⟨D, gX⟩ )²
```

So either the vector grows, or `⟨D, gX⟩` is very close to `a_p/2`.

### 3.3 It cannot be pinned at all K primes {#s3-3}

`D` does not depend on which of the `K` primes is used. Suppose none of them makes the vector grow by `ε²`. Then `⟨D, g_k X⟩` is within `ε` of `a_k/2` for every `k`. Multiply by `a_k` and average:

```text
⟨ D , average(a_k · g_k X) ⟩   ≥   average(a_k²)/2 − Λε
```

But `D` has length at most 1, so the left side is at most the length of `average(a_k · g_k X)`. Taking `F(g) = gX` in 3.1, that length is at most `average(a_k²)/2 − γ′`, with `γ′` the gap for `K` primes. For `ε` small enough that `Λε < γ′`, the two contradict each other.

So one of the primes gives a vector with `‖X′‖² ≥ ‖X‖² + ε²`. The number `ε` does not depend on the stage, so [the step can be repeated](https://github.com/constantterm/gln/blob/9924a353b78b2920c20fdf585ae0e302d6206451/GaussianModel/RankTwo/HybridCorrelationCriterion/EigenvalueCorrelation/Main.lean). Every `X` built this way has length at most 1, because the form is normalised to have mean square 1 and projection does not lengthen. More than `1/ε²` steps give the contradiction, and the claim follows.

### 3.4 What this hides {#s3-4}

The algebra above is short. The hard part is that the vectors exist:

- the surface, and the positivity that makes the pairing an inner product;
- the far vector `D`, whose pairing with the form at every new prime is `a_p/2`;
- the statement that old and new scales are independent enough for `X`, `D` and `η` to interact only through the two inner products in 3.2.

These are separate developments in the library, [assembled here](https://github.com/constantterm/gln/blob/9924a353b78b2920c20fdf585ae0e302d6206451/GaussianModel/RankTwo/Geometry.lean), and we have not read them closely. In the code each stage is a limit along an ultrafilter, not a single prime, so the picture above is a simplification. If the argument has a gap, this is where we would expect it.

[↑ Contents](#contents)

## 4. Route 2: functoriality {#s4}

This route follows the outline Abhishek Saha posted on X on Dec 29, with the caveat that AI tools helped write it. We compared the outline with the code, and it matches. His [survey of the library](https://drive.google.com/file/d/1nDNHbssd7UH2sUpFBiCtylaklH9fvTDu/view) (§2.2 and §3.1) gives a longer account.

Write `π` for the Maass form and `⊠` for the tensor product, the operation that multiplies the parameters `α` together. Asking that `π ⊠ σ` be *automorphic* means asking that the products come from an actual form on a larger group.

**Why powers are enough.** Suppose the `m`-th tensor power of `π` is automorphic for every `m`. Its parameters at `p` include `α^m`. The general bound for a unitary automorphic form says every parameter is below `√p`. So `‖α‖^m < √p` for [every `m`](https://github.com/constantterm/gln/blob/9924a353b78b2920c20fdf585ae0e302d6206451/Functoriality/SmallRank/AutomorphicForms/MaassRamanujan/RamanujanFromBaseChange.lean), with `p` fixed. If `‖α‖` were above 1, its powers would pass `√p`. So `‖α‖ ≤ 1`, and the same argument for `α⁻¹` gives equality.

**Swapping brackets.** To prove `π ⊠ σ` automorphic, the proof uses a *converse theorem*: an object is automorphic if its L-functions, twisted by enough known forms `τ`, behave as they should. Such a twist can be regrouped:

```text
L( s, (π ⊠ σ) × τ )   =   L( s, π × (σ ⊠ τ) )
```

If `σ ⊠ τ` is already known to be automorphic, the right side is a classical Rankin–Selberg L-function and behaves well. The proof runs this twice, with two auxiliary families `τ` and `τ′` of large rank:

1. [`τ ⊠ τ′` is automorphic](https://github.com/constantterm/gln/blob/9924a353b78b2920c20fdf585ae0e302d6206451/Functoriality/SmallRank/AutomorphicForms/TensorProduct/Defs.lean#L83). Both families are algebraic, so they have Galois representations, and automorphy lifting in the style of Taylor and Wiles applies.
2. [`σ ⊠ τ` is automorphic](https://github.com/constantterm/gln/blob/9924a353b78b2920c20fdf585ae0e302d6206451/Functoriality/SmallRank/AutomorphicForms/TensorProduct/EnlargingTypes.lean#L130), by the converse theorem with twists by `τ′`.
3. [`π ⊠ σ` is automorphic](https://github.com/constantterm/gln/blob/9924a353b78b2920c20fdf585ae0e302d6206451/Functoriality/SmallRank/AutomorphicForms/TensorProduct/MaassForms.lean#L44), by the converse theorem with twists by `τ`.

Starting from the trivial form and repeating gives every power of `π`. The Maass form itself never needs a Galois representation. Only the auxiliary families do.

[↑ Contents](#contents)

## 5. The converse theorem {#s5}

Classical converse theorems ask for twists by *all* forms of smaller rank. That would be useless here, because step 1 above works only for algebraic families. The library proves [a version with a restricted family](https://github.com/constantterm/gln/blob/9924a353b78b2920c20fdf585ae0e302d6206451/Functoriality/SmallRank/Statements/BaseChangeAndInduction/ConverseTheorem.lean#L63). An object of rank `n` is automorphic if its twists by one family on GL(2m+1) are entire, have polynomial growth and satisfy the expected functional equation, where:

- `n ≤ m`, and `2m + 1` is prime. Saha describes GL(2n+1), which is the case `m = n`.
- The [family](https://github.com/constantterm/gln/blob/9924a353b78b2920c20fdf585ae0e302d6206451/Functoriality/SmallRank/AutomorphicForms/TensorProduct/Basic.lean#L52) is algebraic, conjugate self-dual, with prescribed supercuspidal behaviour at a few chosen primes. Its weights are regular and larger than some bound.
- The base field is a CM field, of a kind that avoids ramification problems. ℚ is not one, so a Maass form over ℚ is first moved up to such a field by base change, and the bound is brought back down at the end.

The output may be a sum of smaller forms (an *isobaric* sum), which is enough for the bound.

The proof goes through [unitary groups of odd size 2m+1](https://github.com/constantterm/gln/blob/9924a353b78b2920c20fdf585ae0e302d6206451/Functoriality/SmallRank/LFunctions/UnitaryConverse/Main.lean). Forms on these groups lift to the conjugate self-dual family on GL(2m+1), which is why that family is the natural one to twist by.

[↑ Contents](#contents)

## 6. Are the two routes independent? {#s6}

**Yes, as code.** We took every file that each final theorem depends on, directly or through other files:

| | Files it depends on |
| --- | --- |
| Route 2, `Maass.final` | 4,281 |
| Route 1, `level_one` | 5,413 |
| **In both** | **0** |

These counts are for the library's own files. Both routes also use Mathlib, Lean's standard mathematics library. A Lean proof can use only what its file imports, so zero overlap settles the question without tracing individual theorems.

**Not entirely, as mathematics.** Both use Rankin–Selberg theory, and both start from a bound of the kind in §1. Each route develops these in its own files.

**The independence is for this theorem only.** The next two subsections look at GLₙ, where the library combines the routes.

Independence is useful but limited. An error in one route's files would not affect the other. It does not show that either is right, and one author's misunderstanding could appear in both.

### 6.1 The headline theorem uses both routes {#s6-1}

The headline theorem [`ramanujan_selberg`](https://github.com/constantterm/gln/blob/9924a353b78b2920c20fdf585ae0e302d6206451/Results/Main.lean#L127) has six parts. We traced the first, which is Ramanujan for GLₙ: every unitary cuspidal form over every number field is *tempered* at every place, and its parameters at the good primes lie on the unit circle. The proof has three layers.

1. **Good primes, by geometry.** [One theorem](https://github.com/constantterm/gln/blob/9924a353b78b2920c20fdf585ae0e302d6206451/GaussianModel/Ramanujan/Main.lean#L11) gives `‖α‖ = 1` at every good prime, for every `n`. For `n = 2` it takes the result from Route 1. For `n ≥ 3` it has [its own geometric argument](https://github.com/constantterm/gln/blob/9924a353b78b2920c20fdf585ae0e302d6206451/GaussianModel/Ramanujan/GramIntersectionMatrix/Main.lean#L172), with intersection numbers on a variety attached to one prime and a sign rule for them. That argument needs a residue field with more than `p` elements. The general case follows by [passing to a quadratic extension](https://github.com/constantterm/gln/blob/9924a353b78b2920c20fdf585ae0e302d6206451/GaussianModel/Ramanujan/Automorphic/Main.lean#L21) where the prime stays prime, which replaces `α` by `α²`.
2. **A global group, by both.** The library builds a group whose unitary representations match the automorphic forms of every rank. The [construction](https://github.com/constantterm/gln/blob/9924a353b78b2920c20fdf585ae0e302d6206451/AutomorphicForms/GeneralLinear/NumberFields/GaloisRepresentations/LanglandsGroupLocalParameters/Main.lean#L11) takes functoriality as its input. It also uses the covers from Route 1, and showing that a form gives a representation of the group [uses layer 1](https://github.com/constantterm/gln/blob/9924a353b78b2920c20fdf585ae0e302d6206451/AutomorphicForms/GeneralLinear/NumberFields/AutomorphicForms/PotentialAutomorphy/EigenformParameters.lean#L105).
3. **Every place, from the group.** The form's representation is unitary, and that [forces temperedness](https://github.com/constantterm/gln/blob/9924a353b78b2920c20fdf585ae0e302d6206451/Reciprocity/LocalLanglands/Consequences/GlobalCorrespondence.lean#L125) at every place, including the bad primes and infinity.

The file counts agree with this:

| | Files it depends on | From `GaussianModel` (geometry) | From `Functoriality` |
| --- | --- | --- | --- |
| Good primes only (layer 1) | 6,563 | 6,563 | 0 |
| The headline statement | 67,868 | 22,089 | 6,318 |

The second row counts the [file that proves the first part](https://github.com/constantterm/gln/blob/9924a353b78b2920c20fdf585ae0e302d6206451/Results/Clauses/NumberFields/ReciprocityModels/RamanujanGrandRiemann.lean#L25), which also proves the Riemann hypothesis. Its count is therefore an upper bound for Ramanujan, so we read the proof terms as well. They go through all three layers.

So an error in either route would break the headline proof. An error in functoriality alone would leave layer 1 standing, which is already Ramanujan for GLₙ at the good primes.

### 6.2 Ramanujan comes before the Riemann hypothesis {#s6-2}

For a single Maass form, Route 1 proves the Riemann hypothesis first and reads off Ramanujan. For GLₙ the order is reversed. The proof of the general Riemann hypothesis [needs Ramanujan at the good primes](https://github.com/constantterm/gln/blob/9924a353b78b2920c20fdf585ae0e302d6206451/GaussianModel/AllRanks/CuspForms/Tempered.lean#L11), and takes it from layer 1, not from functoriality.

That proof then uses a number-field version of the intersection theory of [shtukas](https://github.com/constantterm/gln/blob/9924a353b78b2920c20fdf585ae0e302d6206451/GaussianModel/AllRanks/Defs/Shtukas.lean#L28), which Drinfeld and the Lafforgues developed over function fields. Saha's survey (§3.3) calls the existence of this intersection pairing "a major input". We have not read its construction.

[↑ Contents](#contents)

## 7. How far to trust this {#s7}

- **Outside checks are partly done.** On [Andrew Sutherland's page](https://math.mit.edu/~drew/gln/), last updated Dec 29 at 15:31 UTC in the copy we read, five of eight checks had passed, two gave no verdict because of size limits, and Lean's Comparator was still running. None had rejected the library. [Lean and AI Formalization](lean-ai-formalization.md) covers AI-written Lean proofs more widely.
- **A checked proof still needs its statement read.** The checks show that a proof matches its formal statement, not that the statement means what its name says. Here that risk is lower than elsewhere in the library, because the [Maass form statements](https://github.com/constantterm/gln/blob/9924a353b78b2920c20fdf585ae0e302d6206451/Functoriality/SmallRank/Statements/MaassForms/Classical.lean#L31) are short and close to a textbook.
- **Our own checks were light.** A text search found no `sorry` (Lean's placeholder for a missing proof) and no added axioms in the `GaussianModel` and `Functoriality` folders. We compiled nothing.
- **We found no expert review** of either argument as of Dec 30. [Saha's survey](https://drive.google.com/file/d/1nDNHbssd7UH2sUpFBiCtylaklH9fvTDu/view) is a guide to the statements, not a check of the proofs. It was written by an AI system (Astra 6.3) to Saha's specifications and lightly edited by Saha. It says that it compared statements with definitions and selected proof files, but did not rebuild the Lean or audit every dependency.

Where a specialist's time would help most: the construction of the far vector in §3, the exclusion of the minus sign in §2, the restricted converse theorem in §5, and the intersection arguments in §6.

[↑ Contents](#contents)

## Tool and computational resource disclosure {#tool-and-computational-resource-disclosure}

Claude Opus 5.6 (Anthropic), used through Claude Code, was used extensively to read the Lean library and to draft this page, at the author's direction; the commits record this. The text is not machine-checked. The author takes responsibility for the content. This statement follows the [Leiden Declaration](https://arxiv.org/abs/2609.35334) and Tao's [Mathematics in the age of AI](https://arxiv.org/abs/2608.16753): say openly which tools were used and for what, and keep credit and responsibility with humans. The AI system is therefore acknowledged here rather than listed as an author.

[↑ Contents](#contents)

## References {#references}

- [constantterm/gln](https://github.com/constantterm/gln/tree/9924a353b78b2920c20fdf585ae0e302d6206451), anonymous Lean 4 library, late December 2026, read at commit `9924a35`. Route 1 is in `GaussianModel/RankTwo`, Route 2 in `Functoriality/SmallRank`, and Ramanujan for GLₙ at good primes in `GaussianModel/Ramanujan`.
- Abhishek Saha, thread on X about Ramanujan and the Riemann hypothesis for Maass forms, Dec 29, 2026: the question behind §2 and the outline compared in §4 and §5.
- Abhishek Saha with Astra 6.3, [Reciprocity, functoriality and the zeros of L-functions: selected theorems from constantterm/gln](https://drive.google.com/file/d/1nDNHbssd7UH2sUpFBiCtylaklH9fvTDu/view), Dec 30, 2026. §3 covers Ramanujan and both routes for Maass forms.
- Andrew Sutherland, [verification files for the GLₙ library](https://math.mit.edu/~drew/gln/), Dec 29, 2026.
