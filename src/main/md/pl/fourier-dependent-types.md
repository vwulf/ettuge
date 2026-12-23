# The Fourier Transform of a Typing Rule

*Started Dec 22, 2026 · Vishwas*

> The Lean code is a small Lake project, [`src/main/lean/fourier-types`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/fourier-types) (Lean 4.36.0, core Lean only, no Mathlib). Every theorem and `#guard` quoted here was checked on Dec 22, 2026, using only Lean's three standard axioms.
>
> **Status: a brainstorming note.** The group theory in §2–§4 is standard. Reading it as a statement about types is our own; none of the papers cited says it. Each claim is marked with where it comes from.

<!-- section-index:begin -->
## Contents {#contents}

- [Summary](#summary)
- [1. Where the question came from](#s1)
- [2. The typing rule as a sum over frequencies](#s2)
- [3. In Lean](#s3)
- [4. The same rule as a tensor](#s4)
- [5. What it does not do](#s5)
- [6. Other bridges between Fourier and types](#s6)
- [7. Open questions](#s7)
- [Tool and computational resource disclosure](#tool-and-computational-resource-disclosure)
- [References](#references)

*Every heading links to itself: hover (or tap the link icon) and copy the link to share a section.*
<!-- section-index:end -->

## Summary {#summary}

`append : Vec m → Vec n → Vec (m + n)` puts one constraint on three lengths: `l = m + n`. Taken modulo `N`, that constraint is a subgroup of `(ℤ/N)³`, and a Fourier transform writes a subgroup as a sum over frequencies. At each frequency the three lengths separate into a product of one factor each. Adding the frequencies up gives `N` when the lengths fit and 0 when they don't.

It works for constraints that are linear equations between indices, such as lengths and shapes. It gives a different *description* of the rule, not a faster type checker, and it does not extend to dependent types in general.

[↑ Contents](#contents)

## 1. Where the question came from {#s1}

A [post by Matti Palli](https://x.com/tritlo/status/2134849905348771988) (Dec 20, 2026) shows a cropped heading, "The first crazy trick: dependent typing via Fourier transforms. Look again at `append`", with the remark that "these are technically NTTs". Tim Sweeney replied, "What's the cosine of a type?"

We did not find the text the heading comes from. **What follows is a reconstruction from the heading alone, and may not be the trick its author had in mind.**

It does answer Sweeney's question. Nobody takes the cosine of a type. The transform acts on the type's *index*: `Vec n` gets the phase `ω^(kn)`, whose real part over ℂ is `cos(2πkn/N)`.

[↑ Contents](#contents)

## 2. The typing rule as a sum over frequencies {#s2}

Fix `N` and an element `ω` with `ω^N = 1`, a primitive `N`-th root of unity. For lengths `m`, `n` and a claimed result length `l`:

```text
 N−1
  Σ   ω^(km) · ω^(kn) · ω^(−kl)   =   N  if m + n ≡ l (mod N)
 k=0                                  0  otherwise
```

**Why.** The `k`-th term is `z^k` for the single element `z = ω^(m+n−l)`. If the lengths fit, `z = 1` and the sum is `N` ones. If they don't, `z ≠ 1` but `z^N = 1`, and the geometric sum `(z^N − 1)/(z − 1)` is 0.

Adding indices has become multiplying phases, so within one frequency no factor needs to know about the other two lengths. The dependency between them is carried entirely by the shared `k`.

**Why an NTT.** Type checking wants exactly 0 or not 0, and floating-point cosines give 0.0000001. A number-theoretic transform runs the same formula in the integers modulo a prime `q`, where `N` divides `q − 1` so that `ω` exists. The example below uses `N = 16`, `q = 17`, `ω = 3`, and all the arithmetic is exact.

[↑ Contents](#contents)

## 3. In Lean {#s3}

The theorem holds over any commutative ring with a suitable `ω`. `Root R N` packages what is needed: `ω^N = 1`, an inverse `ω'`, and `ω^d − 1` invertible for `0 < d < N`, which is what lets the geometric sum cancel without dividing.

```lean
/-- One frequency's vote on the lengths: a product of one factor per length. -/
def Root.term (r : Root R N) (m n l k : Nat) : R :=
  r.phase k m * r.phase k n * r.phase' k l

/-- The transform's verdict on `append : Vec α m → Vec α n → Vec α l`. -/
def Root.verdict (r : Root R N) (m n l : Nat) : R := sum N (r.term m n l)

theorem Root.verdict_eq (r : Root R N) (hN : 0 < N) (m n l : Nat) :
    r.verdict m n l = if (m + n) % N = l % N then (N : R) else 0

theorem Root.sound (r : Root R N) {m n l : Nat} (hs : m + n < N) (hl : l < N)
    (h : r.verdict m n l ≠ 0) : m + n = l
```

`sound` turns a nonzero verdict into a proof of `m + n = l`, and that proof is all `append` needs to change its type:

```lean
def appendAt (l : Nat) (v : Vec α m) (w : Vec α n)
    (small : m + n < 16 ∧ l < 16 := by decide)
    (verdict : root17.verdict m n l ≠ 0 := by decide) : Vec α l :=
  root17.sound small.1 small.2 verdict ▸ v.append w
```

Now the caller claims a length and the transform checks the claim at compile time:

```lean
def abxyz : Vec Char 5 := appendAt 5 ab xyz          -- 2 + 3 = 5: accepted

#check_failure (appendAt 6 ab xyz : Vec Char 6)      -- 2 + 3 ≠ 6: rejected
-- Tactic `decide` proved that the proposition
--   root17.verdict 2 3 6 ≠ 0
-- is false
```

These are the sixteen votes, mod 17:

| Claim | Votes at `k = 0, 1, …, 15` | Sum mod 17 |
|---|---|---|
| `2 + 3 = 5` | 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 | 16 |
| `2 + 3 = 6` | 1 6 2 12 4 7 8 14 16 11 15 5 13 10 9 3 | 0 |

The wrong claim runs once through every nonzero residue, and those cancel.

[↑ Contents](#contents)

## 4. The same rule as a tensor {#s4}

List every valid triple `(m, n, l)` as a 1 in an `N × N × N` table. This is a **code tensor**: a tensor with one nonzero entry for each element of a subgroup, here `{(m, n, m + n)}`. Code tensors are studied in OpenAI's *Arithmetic tensor geometry* (Appendix A) and in Volume I of the two-volume *Arithmetic Tensor Geometry* (§5.1).

**From the sources**
- Volume I, Example 5.3 (PDF p. 115) works out the smallest case of the formula in §2. For three bits that sum to zero, the tensor is `½((e₀+e₁)^⊗3 + (e₀−e₁)^⊗3)`, "since the terms of odd weight cancel". The two terms are the two frequencies of ℤ/2.
- The same example shows why the field matters. In characteristic 2 there is no usable root of unity, and the rank goes up from two to three.
- Both texts use a Fourier change of basis to turn the character table of a group into the code tensor of `{(x, y, x, x + y)}` (paper, p. 93; Volume I, p. 119 and Problem 5.7).
- The rank of a code tensor `C` across a cut is `#(π_S C) · #(π_S' C) / #C`, where `S` and `S'` are the two sides and `#` counts elements (paper, p. 92; Volume I, Prop. 5.2).

**Our reading for `append`**
- The table has `N²` ones, but §2 writes it with `N` product terms. No fewer will do: cutting off any one length gives rank `N · N² / N² = N`, and tensor rank is at least the rank of any cut.
- So one length's worth of information, `log₂ N` bits, has to cross between any one argument and the other two. That is the cost of the dependency in the type.
- **The Fourier dual of `append` is `zip`.** The transform of a subgroup's table is, up to scale, the table of its annihilator. For `{(m, n, m + n)}` that is `{(k, k, −k)}`: three indices that agree, up to a sign on the output. This is the constraint in `zip : Vec k → Vec k → Vec k`. One rule adds lengths, the other shares one, and the transform swaps them. The shared `k` in §2 is that index.

Neither text mentions types, type checking or NTTs; we searched the paper, both volumes and *Arithmetic Tensor Geometry Done Right* for those words.

[↑ Contents](#contents)

## 5. What it does not do {#s5}

- **It only sees lengths modulo `N`.** With `N = 16`, the claim `10 + 10 = 4` passes, which `aliasing` in the Lean file proves. That is why `appendAt` also asks for `m + n < 16` and `l < 16`. In practice `N` must exceed every length in the program.
- **It is not a faster check.** Comparing `m + n` with `l` is one addition and one comparison, and the transform does `N` times the work. Even inside the Fourier picture the sum is unnecessary for a yes-or-no answer: the single frequency `k = 1` decides, since `ω^a = ω^b` exactly when `a ≡ b (mod N)` (`Root.pow_eq_iff`). The full sum matters when the rule itself must be a linear object, such as a tensor to be factored or contracted.
- **It needs a group.** Equations such as `l = m + n`, or the matching inner dimension in `Mat m k → Mat k n → Mat m n`, define subgroups. `reshape`, with `l = m · n`, does not define a subgroup of the additive group. An index computed by an arbitrary program has no evident group at all, and that is most of what makes dependent types powerful.
- **It covers one rule, not the calculus.** Nothing here interprets Π-types, universes or conversion. It is a transform of one constraint on indices.

[↑ Contents](#contents)

## 6. Other bridges between Fourier and types {#s6}

These are older than the `append` trick, and most of them run through *linear* logic.

**Duality as negation.** Pontryagin duality sends a group to its maps into the circle, and doing it twice gives the group back. Barr was looking for categories where duality is the internal hom into a dualizing object, and built one from topological abelian groups with the circle as that object. These are his \*-autonomous categories. He learned of Girard's linear logic in 1987, and they turned out to give models of it ([Barr's history](https://www.math.mcgill.ca/barr/ftp/pdffiles/chu-hist.pdf)). Linear negation `A ⊸ ⊥` has the same shape as `Hom(G, circle)`. Ordinary intuitionistic types do not have this: `A → ((A → ⊥) → ⊥)` has no inverse in general.

**Differential linear logic.** In Kerjean's smooth model, `!E` is the space of distributions with compact support, the dual of the smooth functions on `E` ([slides](https://www.cl.cam.ac.uk/events/syco/3/slides/Kerjean.pdf)). The co-contraction rule `!A ⊗ !A → !A` is interpreted as convolution. Kerjean and Lemay add a Laplace transformation `!A → ?A` that turns the co-structural rules into the structural ones ([FSCD 2024](https://drops.dagstuhl.de/entities/document/10.4230/LIPIcs.FSCD.2024.9)). It is the closest thing here to a transform acting on proofs, and it is Laplace, not Fourier.

**Transforms as Kan extensions.** Day defines the transform of a functor `f` along a kernel `K` as the coend `∫^a K(a, x) ⊗ f(a)`, a left Kan extension. When `K` is multiplicative, the transform preserves convolution ([*Monoidal functor categories and graphic Fourier transforms*](https://arxiv.org/abs/math/0612496)). This is the categorical form of "adding indices becomes multiplying phases", and it joins the Kan extension gists in [Algebra and Categories](bucket-algebra-categories.md).

**Linear homotopy type theory.** Schreiber's [*Quantization via Linear homotopy types*](https://arxiv.org/abs/1402.7041) describes quantization as pull-push through correspondences of linear homotopy types, and names Fourier–Mukai as an integral transform of that kind.

**Fourier analysis inside type theory.** Carleson's theorem, that the Fourier series of a continuous periodic function converges almost everywhere, has been [formalized in Lean](https://arxiv.org/abs/2609.31334); the project finished in July 2025. This is a theorem about Fourier series checked by a type theory, not a structural link between the two.

[↑ Contents](#contents)

## 7. Open questions {#s7}

1. What is the actual "first crazy trick"? If the full text turns up, §2 should be checked against it.
2. A whole program has many index equations. Together they define one subgroup, and its cut ranks would measure how much index information passes between two halves of the program. Is that number useful, for instance for separate compilation or for sharded tensor programs?
3. `append` and `zip` are Fourier duals as constraints. Is there a duality between the *functions*, or only between their types?
4. Is there a useful transform for multiplicative indices such as `reshape`, using characters of a multiplicative group instead?

[↑ Contents](#contents)

## Tool and computational resource disclosure {#tool-and-computational-resource-disclosure}

Claude Opus 5.6 (Anthropic), used through Claude Code, was used extensively to write the Lean code and to draft this page, at the author's direction; the commits record this. Lean checks the proofs; the prose around them is not machine-checked. The author takes responsibility for the content. This statement follows the [Leiden Declaration](https://arxiv.org/abs/2609.35334) and Tao's [Mathematics in the age of AI](https://arxiv.org/abs/2608.16753): say openly which tools were used and for what, and keep credit and responsibility with humans. The AI system is therefore acknowledged here rather than listed as an author.

[↑ Contents](#contents)

## References {#references}

- OpenAI, [*Arithmetic tensor geometry*](https://github.com/openai/math/blob/main/preprints/Arithmetic-tensor-geometry-December-11-2026/paper.pdf), Dec 11, 2026. Appendix A, pp. 92–93.
- OpenAI, [*The logarithmic exponent of finite Fourier transforms*](https://github.com/openai/math/blob/main/preprints/The-logarithmic-exponent-of-finite-Fourier-transforms-November-24-2026/paper.pdf), Nov 24, 2026. Theorem 1.1 needs only a field where `N` is invertible and the roots of unity exist, so a suitable prime field qualifies.
- "GPT-6.3 Astra", *Arithmetic Tensor Geometry I: Multilinear Algebra and Diophantine Approximation*, Dec 22, 2026. §5.1, PDF pp. 113–120 ([PDF in Drive](https://drive.google.com/file/d/1Bvf_zB1sDJPUG2uon81O72GbhVZZ85gH/view)). Not peer-reviewed.
- M. Barr, [*The Chu construction: history of an idea*](https://www.math.mcgill.ca/barr/ftp/pdffiles/chu-hist.pdf).
- M. Kerjean and J.-S. P. Lemay, [*Laplace Distributors and Laplace Transformations for Differential Categories*](https://drops.dagstuhl.de/entities/document/10.4230/LIPIcs.FSCD.2024.9), FSCD 2024.
- B. Day, [*Monoidal functor categories and graphic Fourier transforms*](https://arxiv.org/abs/math/0612496), 2006.
- U. Schreiber, [*Quantization via Linear homotopy types*](https://arxiv.org/abs/1402.7041), 2014.
- L. Becker et al., [*Formalizing Carleson's Theorem in Lean*](https://arxiv.org/abs/2609.31334), 2026.
