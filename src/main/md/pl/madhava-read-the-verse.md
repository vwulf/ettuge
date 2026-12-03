# Read the Verse: Mādhava's Series for π, by Mādhava's Route, in Lean

*Started Dec 2, 2026 · Vishwas*

> **Work in progress.** Third entry in the Read the Verse series, after [Piṅgala](pingala-read-the-verse.md) and [Virahāṅka](virahanka-matra-meru.md). The Lean code is a separate Lake project on Mathlib, [`src/main/lean/madhava`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/madhava) (Lean 4.36.0, Mathlib v4.36.0), built by CI; every theorem quoted below is checked. Still to do: add the Sanskrit of Mādhava's verses (from K. V. Sarma's editions).

<!-- section-index:begin -->
## Contents {#contents}

- [Summary](#summary)
- [1. Mādhava, and what has been found](#s1)
- [2. What Stillwell says](#s2)
- [3. The verse](#s3)
- [4. The proof, step by step](#s4)
- [5. The proof in Lean](#s5)
- [5½. The end corrections](#s5b)
- [5¾. Powell's π paradox](#s5c)
- [6. Mādhava's route and Leibniz's](#s6)
- [6½. The sine series, by Stillwell's argument](#s6b)
- [7. Eleven decimal places](#s7)
- [8. Next](#s8)
- [References](#references)

*Every heading links to itself: hover (or tap the link icon) and copy the link to share a section.*
<!-- section-index:end -->

## Summary {#summary}

Mādhava of Saṅgamagrāma (c. 1340–1425) found the series

```text
π/4 = 1 − 1/3 + 1/5 − 1/7 + ⋯
```

about 250 years before Gregory and Leibniz. His proof survives in Jyeṣṭhadeva's *Yuktibhāṣā* (16th century), and it does not use calculus as Leibniz did: it divides an arc of the circle into small bits, expands each bit as a geometric series, and sums powers. Mathlib proves the series the European way, with an integral and Abel's limit theorem. This page proves it in Lean the Kerala way, step by step, and gets an error bound for free:

```lean
theorem pi_near_L (N : ℕ) : L N - 1 / (2 * N + 1) ≤ π / 4 ∧ π / 4 ≤ L N + 1 / (2 * N + 1)
theorem madhava_pi :
    Tendsto (fun k => ∑ i ∈ range k, (-1 : ℝ) ^ i / (2 * i + 1)) atTop (𝓝 (π / 4))
```

The second is word for word Mathlib's statement of the series, proved without Mathlib's proof of it.

[↑ Contents](#contents)

## 1. Mādhava, and what has been found {#s1}

Most of what Mādhava wrote is lost. The series are known from his successors in the Kerala school: Nīlakaṇṭha, Jyeṣṭhadeva's *Yuktibhāṣā* (in Malayalam, with the proofs), and Śaṅkara Vāriyar's *Kriyākramakarī*, which quote him and credit him. That is why the series carry his name although no surviving work of his states them.

Some of his own works have been recovered. Litty Chacko (St. Joseph's College, Irinjalakuda) found a miscatalogued copy of his *Lagnaprakaraṇa* (chapters 1 to 6), and in 2018 a bundle of palm leaves bought from an antique dealer, which turned out to be its later chapters; together they complete the text. She also argues, from the name he gives his home (*Bakuḷādhiṣṭhita-vihāra*), from route descriptions in 15th-century poems and from inscriptions, that Saṅgamagrāma is Irinjalakuda rather than Kudallur in Palakkad. The recovered works are astronomy (the ascendant, the true moon); his masterpiece, the *Golavāda*, cited by his successors, is still missing. The series and their proofs may be in it.

[↑ Contents](#contents)

## 2. What Stillwell says {#s2}

John Stillwell's *The Story of Proof* (2022) is the starting point for this entry. Chapter 6, on calculus, comes back to Mādhava three times:

- **§6.2 (pp. 115–117)** lists the Kerala series for sine, cosine and inverse tangent, with π/4 as the special case, and then explains the *sine* series. Divide the angle `x` into `n` equal small angles `θ`; write `sin nθ` in powers of `sin θ` with the multiple-angle formula (Stillwell uses Newton's form of it); pull out powers of `n sin θ`; and let `n` grow, so that `n sin θ → x` because `sin θ / θ → 1`. Stillwell says explicitly that this shows *why* Mādhava's approach worked rather than exactly *how*, and points to Plofker (2009, pp. 235–246) for the details.
- **§6.6 (pp. 128–130)**, on areas, shows that `1^p + 2^p + ⋯ + (n−1)^p` has leading term `n^(p+1)/(p+1)`, and notes that Mādhava essentially used this fact in his proof of the π series.
- **§6.8 (p. 138)** gives the 17th-century rediscovery by Gregory and Leibniz: write `tan⁻¹ x` as the integral of `1/(1 + t²)`, expand the integrand as a geometric series, integrate term by term. Stillwell calls their argument distantly related to Mādhava's, streamlined by calculus.

So Stillwell names the two ingredients of the π proof (the geometric series and the power sums) but tells the proof itself only in its calculus form. This page fills in the Kerala form, from the *Yuktibhāṣā*, and proves it; [§6½](#s6b) then completes his sine argument.

[↑ Contents](#contents)

## 3. The verse {#s3}

The *Kriyākramakarī* quotes Mādhava's rule for the circumference. In Kim Plofker's translation it opens: <q>Add or subtract alternately the diameter multiplied by four</q>, divided in turn by the odd numbers 1, 3, 5, …. In symbols, for diameter `d`:

```text
circumference = 4d − 4d/3 + 4d/5 − 4d/7 + ⋯
```

which is the series for π/4 multiplied by `4d`. *(The Sanskrit text and a word-by-word reading are still to be added.)* Mādhava also gave correction terms, which make the series usable by telling how to adjust it after stopping at any term; they are proved in [§5½](#s5b).

[↑ Contents](#contents)

## 4. The proof, step by step {#s4}

This is the *Yuktibhāṣā*'s argument as restated in modern notation by Harikrishna, Rao and Bhat (arXiv, February 2026).

**The figure.** Take a circle of radius 1 with centre `O`, and the square around it. Along one side of the square, from the point `E` where it touches the circle to the corner `A`, is a segment of length 1. The line from `O` to the corner cuts off an eighth of the circle, so the arc from `E` to that line has length π/4.

**Step 1: divide the tangent, and the arc with it.** Divide `EA` into `n` equal parts at the points `A₁, A₂, …`. The lines from `O` to these points cut the arc into `n` bits. The distance from `O` to the `i`-th point is `kᵢ = √(1 + (i/n)²)`. The *Yuktibhāṣā* compares each arc bit with a half-chord, which by similar triangles is `(1/n) · 1/(kᵢ kᵢ₊₁)`. Replacing `kᵢ kᵢ₊₁` by `kᵢ²` or `kᵢ₊₁²` gives a slightly larger and a slightly smaller sum:

```text
Σ_{i<n} (1/n) · 1/(1 + ((i+1)/n)²)   ≤   arc   ≤   Σ_{i<n} (1/n) · 1/(1 + (i/n)²)
```

The two sums differ only in their first and last terms, by exactly `1/(2n)`, so as `n` grows both close in on the arc.

**Step 2: the geometric series** (*phala-paramparā*, "series of results"). Expand each term: `1/(1 + x²) = 1 − x² + x⁴ − x⁶ + ⋯`, with `x = i/n`. The sum becomes

```text
(1/n) Σ 1  −  (1/n³) Σ i²  +  (1/n⁵) Σ i⁴  −  ⋯
```

**Step 3: the power sums** (*samaghāta-saṅkalita*). For large `n`, `0^k + 1^k + ⋯ + (n−1)^k ≈ n^(k+1)/(k+1)`; this is the fact Stillwell points to. The Kerala derivation is by *saṅkalita*, repeated summation: adding up the running totals of the `k`-th powers gives

```text
Σ_{j<n} (0^k + ⋯ + (j−1)^k)  =  (n − 1)·(0^k + ⋯ + (n−1)^k)  −  (0^(k+1) + ⋯ + (n−1)^(k+1))
```

(count how often each `i^k` appears on the left), and approximating the left side by the case already known gives the case `k + 1`. So each term `(1/n^(2p+1)) Σ i^(2p)` tends to `1/(2p+1)`, and the arc is `1 − 1/3 + 1/5 − ⋯`.

[↑ Contents](#contents)

## 5. The proof in Lean {#s5}

Each step is a theorem in [`Madhava/Pi.lean`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/madhava/Madhava/Pi.lean). Two things need care that the text passes over quickly: how close the power sums are to their leading term, and why the infinitely many neglected terms of the geometric series don't add up to something. The Lean proof makes both explicit with inequalities.

**Power sums, by saṅkalita.** With `S k n = 0^k + ⋯ + (n−1)^k`:

```lean
theorem sum_S (k : ℕ) : ∀ n : ℕ, ∑ j ∈ range n, S k j = ((n : ℝ) - 1) * S k n - S (k + 1) n

theorem S_bounds : ∀ k n : ℕ,
    (n : ℝ) ^ (k + 1) - ((k : ℝ) + 1) * (n : ℝ) ^ k ≤ ((k : ℝ) + 1) * S k n ∧
      ((k : ℝ) + 1) * S k n ≤ (n : ℝ) ^ (k + 1)
```

`S_bounds` is the Kerala argument made exact: the bounds for `k` plugged into `sum_S` give the bounds for `k + 1`, by induction on `k`. Dividing through, `A k n = S k n / n^(k+1)` is within `1/n` of `1/(k+1)` (`A_bounds`).

**The arc.** Here the Lean proof departs from the text in one place. The *Yuktibhāṣā* bounds each arc bit by half-chords; Lean bounds it by the mean value theorem for arctan, since the bit over the tangent from `a` to `b` is exactly `arctan b − arctan a`:

```lean
theorem arctan_sub_bounds {a b : ℝ} (ha : 0 ≤ a) (hab : a ≤ b) :
    (b - a) * (1 / (1 + b ^ 2)) ≤ arctan b - arctan a ∧
      arctan b - arctan a ≤ (b - a) * (1 / (1 + a ^ 2))

theorem arc_split (n : ℕ) (hn : 0 < n) :
    ∑ i ∈ range n, (arctan (((i : ℝ) + 1) / n) - arctan ((i : ℝ) / n)) = π / 4

theorem R_bounds (n : ℕ) (hn : 0 < n) : R n - 1 / (2 * n) ≤ π / 4 ∧ π / 4 ≤ R n
```

The bounds are the same ones the text arrives at; only the reason for them differs. Formalizing the half-chord geometry itself is a separate project.

**The geometric series, with its remainder.** Instead of an infinite expansion, stop after `N` terms and bound what is left:

```lean
theorem geom_bounds (x : ℝ) (N : ℕ) :
    -x ^ (2 * N) ≤ 1 / (1 + x ^ 2) - ∑ p ∈ range N, (-1 : ℝ) ^ p * x ^ (2 * p) ∧
      1 / (1 + x ^ 2) - ∑ p ∈ range N, (-1 : ℝ) ^ p * x ^ (2 * p) ≤ x ^ (2 * N)
```

Summed over the bits, the leftover is at most `A (2N) n ≤ 1/(2N+1)`: the power-sum bound controls the remainder too. This is how Lean handles the step "neglect the rest": nothing is neglected; it is bounded.

**Putting it together.** For every `n` and `N`, the arc sum `R n` is within `N/n + 1/(2N+1)` of the partial sum `L N = 1 − 1/3 + ⋯ ± 1/(2N−1)` (`R_near_L`), and `π/4` is within `1/(2n)` of `R n`. Let `n` grow:

```lean
theorem pi_near_L (N : ℕ) : L N - 1 / (2 * N + 1) ≤ π / 4 ∧ π / 4 ≤ L N + 1 / (2 * N + 1)
```

Stopping after `N` terms, the error is at most the next term, `1/(2N+1)`. This is exactly the quantity Mādhava's correction terms are designed to reduce. The limit statement `madhava_pi` follows by squeezing.

**What the proof uses from Mathlib:** the real numbers, finite sums, `arctan` with its derivative and `arctan 1 = π/4`, the mean value theorem, and limits of `c/n`. It does not use integrals, power series, Abel's theorem, or Mathlib's own proof of the series.

[↑ Contents](#contents)

## 5½. The end corrections {#s5b}

The series converges slowly: stopping after `n` terms leaves an error of up to `1/(2n+1)`, so ten correct digits would need billions of terms. Mādhava's remedy, the end correction (*antya-saṃskāra*), is to stop after `n` terms and add one more cleverly chosen term instead of the rest. The texts give three, each better than the last:

```text
F₁(n) = 1/(4n)        F₂(n) = n/(4n² + 1)        F₃(n) = (n² + 1)/(4n³ + 5n)
```

added with the sign opposite to the last term kept: `π/4 ≈ L n + (−1)ⁿ F(n)`.

**Why they work.** The corrected sums `L n + (−1)ⁿ F(n)` would be exactly constant, and so exactly `π/4`, if `F(k) + F(k+1) = 1/(2k+1)` for every `k`: the correction would hand over perfectly from one stopping point to the next. No simple `F` does that, but the mismatch `1/(2k+1) − F(k) − F(k+1)` can be made very small, and the total error is at most the sum of the mismatches from `n` on. For Mādhava's three corrections the mismatch has a constant numerator:

```text
F₁:  −4 / ((2k+1)·4k·4(k+1))                     about 1/k³
F₂:  +4 / ((2k+1)(4k²+1)(4(k+1)²+1))             about 1/k⁵
F₃:  −9 / ((2k+1)·k(4k²+5)·(k+1)(4(k+1)²+5))     about 1/k⁷
```

Each correction gains two orders of accuracy. (Read the other way, this is how the corrections can be found: choose `F` to make the mismatch as small as possible. They are the successive approximations of a continued fraction for the tail of the series.)

**In Lean** ([`Madhava/Correction.lean`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/madhava/Madhava/Correction.lean)), the principle is one theorem, for any correction `F`:

```lean
theorem correction_bound (F g : ℕ → ℝ) (n : ℕ) (hF : Tendsto F atTop (𝓝 0))
    (hg : ∀ k, 0 ≤ g k)
    (he : ∀ k, n ≤ k → |1 / (2 * (k : ℝ) + 1) - F k - F (k + 1)| ≤ g k - g (k + 1)) :
    |π / 4 - corrected F n| ≤ g n
```

It rests on `madhava_pi`: the corrected sums still tend to `π/4`, and they move by at most the mismatch at each step. The three instances:

```lean
theorem madhava_f1 (n : ℕ) (hn : 1 ≤ n) : |π / 4 - corrected F1 n| ≤ 1 / (16 * (n : ℝ) ^ 2)
theorem madhava_f2 (n : ℕ) (hn : 1 ≤ n) : |π / 4 - corrected F2 n| ≤ 1 / (16 * (n : ℝ) ^ 4)
theorem madhava_f3 (n : ℕ) (hn : 1 ≤ n) : |π / 4 - corrected F3 n| ≤ 1 / (16 * (n : ℝ) ^ 6)
```

Each needs an inequality between rational functions of `k`, valid for every `k ≥ 1`. Writing `k = m + 1` turns it into "this polynomial in `m` is nonnegative", and in all three cases every coefficient is positive (for `F₃` the polynomial has degree 12, with coefficients from 48 to 2,494,731). The polynomials were computed outside Lean; inside, `ring` checks each identity and `positivity` checks the sign.

**What it buys.** With `F₃`, the proved bound alone says that 61 terms of the series give π to eleven decimal places (four times `1/(16 · 61⁶)` is below `5 × 10⁻¹²`), which is the accuracy of Mādhava's own value in [§7](#s7). Without a correction, the same bound would need some 400 billion terms.

[↑ Contents](#contents)

## 5¾. Powell's π paradox {#s5c}

Add up a million terms of the series and multiply by 4. The result is wrong in the 6th decimal place, as you would expect from a series whose error is about the size of the next term. But then it agrees with π again, for long stretches, and disagrees only in short bursts (a `^` marks each decimal that differs):

```text
π      3.1415926535897932384626433832795028841971693993751058209749
4·L    3.1415916535897932387126433832791903841971703525001058155647
              ^            ^^          ^^^^      ^^ ^^^^^    ^^^^ ^
```

Martin Powell noticed this in 1983; Mathologer's video *Powell's Pi Paradox: the genius 14th century Indian solution* tells the story. The explanation is that the error is not random. It expands in powers of `1/n`, with the Euler numbers 1, 1, 5, 61, 1385, … as coefficients (J. M. Borwein, P. B. Borwein and K. Dilcher, 1989):

```text
π − 4·L n  =  (−1)ⁿ ( 1/n − 1/(4n³) + 5/(16n⁵) − 61/(64n⁷) + 1385/(256n⁹) − ⋯ )
```

For a million terms these are `10⁻⁶`, `2.5 × 10⁻¹⁹`, `3.125 × 10⁻³¹`, `9.53125 × 10⁻⁴³`, …: each one changes only the few digits where it lands (decimals 6, 19–20, 31–34, 41–48 above, with carries), and leaves the digits in between alone. The first term, read as π/4, is exactly Mādhava's first end correction `F₁(n) = 1/(4n)`; his `F₂` and `F₃` agree with the expansion to two and three terms.

**In Lean** ([`Madhava/Powell.lean`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/madhava/Madhava/Powell.lean)), the four-term expansion becomes an end correction in its own right, `FE`, and `correction_bound` from [§5½](#s5b) does the rest. Its mismatch is positive and about `2.7/k⁹`, and a degree-22 polynomial with positive coefficients certifies that it never exceeds the step of `1/(2k⁸)`:

```lean
theorem powell_bound (n : ℕ) (hn : 1 ≤ n) :
    |π / 4 - corrected FE n| ≤ 1 / (2 * (n : ℝ) ^ 8)

theorem powell_million :
    |π - 4 * L 1000000 -
        (1 / 10 ^ 6 - 1 / (4 * 10 ^ 18) + 5 / (16 * 10 ^ 30) - 61 / (64 * 10 ^ 42))| ≤
      2 / 10 ^ 48
```

So the million-term sum is π, minus `10⁻⁶`, plus `2.5 × 10⁻¹⁹`, minus `3.125 × 10⁻³¹`, plus `9.53125 × 10⁻⁴³`, to within `2 × 10⁻⁴⁸`. Every coincidence and every disagreement up to the 47th decimal place follows from that line; Lean proves it without adding up the million terms. (Computing the sum to 80 digits separately agrees: the remaining difference is `5.41 × 10⁻⁵⁴`, the next Euler term `1385/(256n⁹)`.)

The video also suggests how the corrections were found: by comparing partial sums with good approximations of π such as 355/113. That is a reconstruction; what the texts say about it is still to be checked.

[↑ Contents](#contents)

## 6. Mādhava's route and Leibniz's {#s6}

Harikrishna, Rao and Bhat put the difference in one line: Mādhava's proof works with the *length* of the arc, Leibniz's with the *area* under a curve. Leibniz needs the fundamental theorem of calculus to turn the area into the arctangent; Mādhava divides the arc directly.

| | Mādhava (*Yuktibhāṣā*) | Gregory–Leibniz (Stillwell §6.8) |
|---|---|---|
| object | arc length | area under `1/(1 + t²)` |
| small pieces | arc bits over equal pieces of the tangent | strips of width `dt` |
| expansion | geometric series of each bit | geometric series of the integrand |
| key fact | `Σ i^k ≈ n^(k+1)/(k+1)`, by repeated summation | `∫ t^k dt = t^(k+1)/(k+1)` |
| the infinite step | sums of finitely many bits, `n → ∞` | term-by-term integration of a power series |

The key facts in the third row are the same fact: the integral of `t^k` is the limit of the scaled power sums. In that sense Mādhava's proof is calculus done by hand, and the Lean proof above never needs the general theory.

[↑ Contents](#contents)

## 6½. The sine series, by Stillwell's argument {#s6b}

Stillwell's §6.2 explains Mādhava's series for the sine,

```text
sin x = x − x³/3! + x⁵/5! − x⁷/7! + ⋯
```

by dividing the angle instead of the arc. Put `θ = x/n`. The multiple-angle formula (de Moivre's, in Stillwell's account Newton's) writes `sin nθ = sin x` exactly as a polynomial in `sin θ` and `cos θ`:

```text
sin x = Σ_j  C(n, j) · s_j · sin^j(x/n) · cos^(n−j)(x/n)
```

where `s_j` runs `0, 1, 0, −1, 0, 1, …`, so only odd powers of the sine appear, with alternating signs. Now let `n` grow. For each fixed `j`, `C(n, j)/n^j → 1/j!`, `n · sin(x/n) → x` and `cos^n(x/n) → 1`, so the `j`-th term tends to `s_j · x^j/j!`, and the sum becomes the series.

Stillwell is explicit that this shows *why* Mādhava's series is right rather than exactly *how*. The gap is the last step: the number of terms grows with `n`, and a limit cannot always be passed through such a sum term by term. The step is justified by **Tannery's theorem**, dominated convergence for series: if every term is bounded, uniformly in `n`, by a sequence with a finite sum, the limit of the sums is the sum of the limits. Here the bound is easy:

```text
|C(n, j) · s_j · sin^j(x/n) · cos^(n−j)(x/n)|  ≤  (n^j/j!) · (|x|/n)^j  =  |x|^j/j!
```

and `Σ |x|^j/j!` is finite. Mathlib has Tannery's theorem (`tendsto_tsum_of_dominated_convergence`), and with it the argument goes through as Stillwell tells it ([`Madhava/Sine.lean`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/madhava/Madhava/Sine.lean)):

```lean
theorem sin_nat_mul (n : ℕ) (θ : ℝ) :
    sin (n * θ) = ∑ j ∈ range (n + 1), (n.choose j : ℝ) * sgn j * sin θ ^ j * cos θ ^ (n - j)

theorem tendsto_term (x : ℝ) (j : ℕ) :
    Tendsto (fun n : ℕ => term x n j) atTop (𝓝 (sgn j * x ^ j / j !))

theorem term_bound (x : ℝ) : ∀ᶠ n in atTop, ∀ j, ‖term x n j‖ ≤ |x| ^ j / j !

theorem madhava_sin (x : ℝ) :
    sin x = ∑' k : ℕ, (-1) ^ k * x ^ (2 * k + 1) / ↑(2 * k + 1)!
```

The three limits inside `tendsto_term` are proved by squeezing: `C(n, j) · j!/n^j` lies between `(1 + (1 − j)/n)^j` and 1; `n · sin(x/n)` is within `|x|³/n` of `x`; and `cos^(n−j)(x/n)` lies between `1 − x²/(2n)` and 1, by `cos t ≥ 1 − t²/2` and Bernoulli's inequality. The last theorem is word for word Mathlib's `Real.sin_eq_tsum`. Mathlib proves its version from its definition of `sin` as a power series; this one uses only de Moivre's formula and the limits, which is the content of Stillwell's argument.

The *Yuktibhāṣā*'s own derivation of the sine series is different again: it sums second differences of sines around the arc, with the same power sums as in [§4](#s4). That route, closer to the π proof, is for a later pass.

[↑ Contents](#contents)

## 7. Eleven decimal places {#s7}

The *Kriyākramakarī* also quotes Mādhava's value: for a diameter of nine *nikharva* (`9 × 10¹¹`), the circumference is `2,827,433,388,233`. That is `π ≈ 3.14159265359…`. Mathlib's 20-digit bounds on π settle the usual claim about it:

```lean
theorem madhavaPi_eleven_places : |π - madhavaPi| < 1 / (2 * 10 ^ 11)
theorem madhavaPi_not_twelve : 1 / 10 ^ 12 < |π - madhavaPi|
```

Correct to eleven decimal places, and not to twelve. The verse writes the number in word-numerals (*bhūtasaṅkhyā*); reading it digit by digit is for the Sanskrit pass on this page.

[↑ Contents](#contents)

## 8. Next {#s8}

- **The Sanskrit**: Mādhava's verses as quoted in the *Kriyākramakarī* and *Yuktibhāṣā* (K. V. Sarma's editions), with word-by-word readings, and the *bhūtasaṅkhyā* decoding of the 11-digit value as a Lean `#guard`.
- **The *Yuktibhāṣā*'s sine series**, by second differences and power sums, alongside Stillwell's route of [§6½](#s6b).
- **The half-chord geometry** of Step 1, replacing the mean value theorem.

[↑ Contents](#contents)

## References {#references}

- John Stillwell, *The Story of Proof: Logic and the History of Mathematics*, Princeton University Press, 2022: §6.2 (power series for circular functions, pp. 115–117), §6.6 (power sums, pp. 128–130), §6.8 (rediscovery of the series for π, p. 138)
- Harikrishna VJ, Vittal Rao, Srikrishna Bhat, *Madhava's Pi-Series in the Modern Context*, [arXiv:2602.14484](https://arxiv.org/abs/2602.14484) (2026): the *Yuktibhāṣā* proof in modern notation
- Kim Plofker, *Mathematics in India*, Princeton University Press, 2009, pp. 235–246 (Stillwell's reference for the details)
- K. V. Sarma (ed. and tr.), *Gaṇita-Yukti-Bhāṣā* of Jyeṣṭhadeva, Hindustan Book Agency / Springer, 2008
- [Kriyakramakari](https://en.wikipedia.org/wiki/Kriyakramakari) and [Madhava series](https://en.wikipedia.org/wiki/Madhava_series), Wikipedia
- J. M. Borwein, P. B. Borwein, K. Dilcher, "Pi, Euler numbers, and asymptotic expansions", *American Mathematical Monthly* 96 (1989): the expansion behind Powell's paradox
- Mathologer, *Powell's Pi Paradox: the genius 14th century Indian solution* (YouTube)
- *Sangamagrama Madhava*, episode 4 of *SAGA with Manu S Pillai*, with Litty Chacko: the recovered manuscripts and the Irinjalakuda identification
- [Read the Verse: Piṅgala](pingala-read-the-verse.md) and [Virahāṅka](virahanka-matra-meru.md): the earlier entries
