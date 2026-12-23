# Read the Verse, Almost: A Surreal Take on Bhāskara's 0/0

*Started Dec 7, 2026 · Vishwas*

<!-- section-index:begin -->
## Contents {#contents}

- [Summary](#summary)
- [1. Why "almost"](#s1)
- [2. What the texts say](#s2)
- [3. The reading: two zeros, and the surreals](#s3)
- [4. The rules as theorems](#s4)
- [5. *Līlāvatī* 48: exact](#s5)
- [6. *Bījagaṇita* §§135–136: where the reading breaks](#s6)
  - [6.1 §136](#s6-1)
  - [6.2 §135](#s6-2)
  - [6.3 The actual solutions](#s6-3)
- [7. Why it has to break](#s7)
- [8. Why the surreals: the simplest kept zero](#s8)
- [9. Where this sits](#s9)
- [10. Next](#s10)
- [Tool and computational resource disclosure](#tool-and-computational-resource-disclosure)
- [References](#references)

*Every heading links to itself: hover (or tap the link icon) and copy the link to share a section, e.g. `#s6` for section 6.*
<!-- section-index:end -->

> **Work in progress.** Fourth entry in the Read the Verse series, after [Piṅgala](pingala-read-the-verse.md), [Virahāṅka](virahanka-matra-meru.md) and [Mādhava](madhava-read-the-verse.md), and a different kind of entry: the others read a verse and prove what it says; this one reads a set of verses *with a modern lens* and proves how far the lens fits. It is a reconstruction, not a claim about what Bhāskara meant or anticipated. The Lean code is a separate Lake project on Mathlib, [`src/main/lean/bhaskara`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/bhaskara) (Lean 4.36.0, with the Mathlib commit that combinatorial-games pins), built by CI; every theorem quoted below is checked. What Lean checks is the algebra of the reading: the step from the verses to the formulas is interpretation, argued in prose. Its companion, [Read the Verse, Almost: Bhāskara's zero, compiled](https://vwulf.github.io/ettuge/FP/bhaskara-literate/), goes through the same rules and examples as literate Lean, with Lean's own output at each step. The paper version, [Read the Verse, Almost: A Surreal Take on Bhāskara's 0/0](bhaskara-paper.pdf) (PDF, 10 pages), follows the same sections and gives every theorem and proof as mathematics, each linked to its Lean declaration. The Sanskrit below is as printed in Sathaye's paper (read from an OCR copy, so diacritics should still be checked against a printed edition); the English follows Colebrooke's 1817 translation.
>
> **Listen:** [A surreal take on Bhaskara's 0/0](https://open.spotify.com/episode/7a9NGdFSGnKwvaV68JnzlJ), an audio discussion of this entry (20 min, *Shannon speaks* on Spotify). In Ellara Kannada: [ಭಾಸ್ಕರನ 0/0: ನೆನಪಿಟ್ಟ ಸೊನ್ನೆ](https://open.spotify.com/episode/1a9PZ0zREPHHCqbsuZhDBO) (26 min).

## Summary {#summary}

Bhāskara II (12th century) gives rules for zero in the *Līlāvatī* and the *Bījagaṇita*. Most are ordinary: zero added changes nothing, the square of zero is zero. Two are not. A number multiplied by zero is a *khaguṇa*, and is to be *kept in mind* while the calculation continues; a number divided by zero is a *khahara*; and a khaguṇa later divided by zero gives the number back, so `(a·0)/0 = a`. He also says the khahara is not changed by adding or taking away finite quantities, as the infinite is not changed by beings entering or leaving it.

No algebra with a true zero can have `(a·0)/0 = a`: if `a·0 = b·0` for all `a` and `b`, dividing gives `a = b`. The rules make sense if the zero that is kept in mind is not zero but a positive infinitesimal `ε`, which in the surreal numbers is `1/ω`. Then a khaguṇa is `a·ε`, a khahara is `a·ω`, and the cancellation is exact.

This page proves, in Lean, that with one relaxation (the khahara is unchanged *to leading order*) every rule holds in any ordered field with a positive infinitesimal, the surreals included, and that the *Līlāvatī*'s worked example comes out to Bhāskara's answer, fourteen. It then proves that two worked examples in the *Bījagaṇita* do *not* come out, and solves them exactly: §136 has a root five less an infinitesimal (Bhāskara says two) and a negative infinite one; §135 has two infinitesimal roots, about `±√(90ε)` (Bhāskara says nine). There Bhāskara squares a kept zero (§136) or a khahara (§135) and gets the same thing back, and no associative arithmetic can have either step together with the cancellation rule. So the reading is exact for the *Līlāvatī* and almost right for the *Bījagaṇita*: hence the title.

Why the surreals, when any ordered field with an infinitesimal would do? Because there the kept zero is not a choice: `1/ω` is the *simplest* positive infinitesimal, the only one born on day `ω` of Conway's construction, and that is proved in Lean too (§8). What Lean checks is the algebra of the reading; turning the verses into formulas is interpretation, argued in prose.

[↑ Contents](#contents)

## 1. Why "almost" {#s1}

The other entries in this series read what a text says and check it. Here the starting point was the other way round: a generative construction of the numbers, the surreals, which build every real, every ordinal, and every infinitesimal from nothing, by placing each new number between earlier ones. Bhāskara's rules looked like they might have a model there. They mostly do.

So this is a reconstruction in the sense of model theory: a structure in which the rules, read a certain way, are true. That is a mathematical claim, and Lean checks it. It is not a historical claim. Bhāskara did not have the surreals, and nothing here says he anticipated them; it says he got a lot right, and shows exactly where the modern reading and his own working part company.

**What the formalization guarantees.** Given the definitions of §3 and the formulas for the three worked examples in §§5–6, every theorem here holds, and Lean checks it. Lean does not check the step from the verses to those formulas, which is where the reading can be contested. That step is made in prose, from Colebrooke's translation and Sathaye's reconstruction of the working.

The literature has algebras that make division by zero total (meadows, wheels, transreals; §9), and a historical reading of Bhāskara's khaguṇa as an infinitesimal. I have not found the rules mapped to the surreals, or the line drawn between the examples that fit and the ones that do not.

[↑ Contents](#contents)

## 2. What the texts say {#s2}

Verse numbers follow Sathaye; Colebrooke numbers the same material differently, and his § numbers are given where his translation is the source.

**Plain zero.** *Līlāvatī* 46, first half:

> *yoge khaṃ kṣepasamaṃ vargādau khaṃ …*

In addition, zero makes the sum equal to the number added; in squaring and the rest (square root, cube, cube root), the result is zero. The *Bījagaṇita* (Colebrooke's §12) adds the signs: subtracting zero changes nothing, and a quantity subtracted from zero has its sign reversed.

**Division and multiplication.** *Līlāvatī* 46, second half:

> *… khabhājito rāśiḥ । khaharaḥ syāt khaguṇaḥ khaṃ khaguṇaś cintyaś ca śeṣavidhau ॥*

A number divided by zero is a *khahara* ("that which has zero for divisor"). A number multiplied by zero is a *khaguṇa* ("that which has zero for multiplier"); it is zero, but it is to be kept in mind for the rest of the operation. *Bījagaṇita* 2.18 says the same: *vadhādau viyat khasya khaṃ khena ghāte khahāro bhavet khena bhaktaś ca rāśiḥ* (zero times zero is zero; a number divided by zero is a khahara).

**Cancellation.** *Līlāvatī* 47:

> *śūnye guṇake jāte khaṃ hāraś cet punas tadā rāśiḥ । avikṛta eva jñeyas …*

If zero has become the multiplier, and then zero is the divisor, the number is to be known as unchanged.

**The khahara is not changed.** *Bījagaṇita* 2.20 begins *asmin vikāraḥ khahare na rāśāv api praviṣṭeṣv api niḥsṛteṣu*: in this quantity with zero for divisor there is no change when quantities enter or leave it, as there is no change in the infinite, unchanging one when worlds are created and dissolved. The commentator Kṛṣṇa's illustration, in Colebrooke's notes: the shadow of a gnomon at sunrise is infinite, whatever the gnomon's height.

**Against Brahmagupta.** These rules partly break with Bhāskara's predecessors. Brahmagupta's *Brāhmasphuṭasiddhānta* (628), the first text with rules for computing with zero, keeps zero absorbing: a number times zero is zero, and "cipher, divided by cipher, is nought" (Colebrooke's translation); a number divided by zero is left as a fraction with zero for denominator, with no rule for using it. Mahāvīra (9th century) has a number divided by zero stay unchanged. Bhāskara names the quotient (the khahara), calls it infinite, and adds the cancellation `(a·0)/0 = a`, where Brahmagupta's rules would give `0`.

**Worked examples.** *Līlāvatī* 48: a number multiplied by zero, its half added, multiplied by three, divided by zero, gives sixty-three; Bhāskara's answer is fourteen. The *Bījagaṇita* has two more, in its chapter on equations with one unknown (Colebrooke's §§135–136, Sathaye's 120–121), taken up in §6.

[↑ Contents](#contents)

## 3. The reading: two zeros, and the surreals {#s3}

The reading separates the two uses of zero, as Bhāskara's own wording does:

- zero **added, subtracted or raised to a power** is plain `0`;
- zero **as a multiplier or a divisor** is the kept zero, a positive infinitesimal `ε`.

In the surreal numbers `ε = 1/ω`, where `ω` is the first infinite number. A khaguṇa `a·0` is `a·ε`, infinitesimal but not zero; a khahara `a/0` is `a·ω`, infinite, and different khaharas stay different (`3/0 = 3ω` is not `5/0 = 5ω`, unlike the single `∞` of the projective line). Past infinity the reals appear again: there is a whole copy of them around `ω`, as `ω + r` for every real `r`, so a khahara plus a finite number is a definite number, `aω + b`.

That last point is where one rule has to be relaxed. *Bījagaṇita* 2.20 says the khahara is unchanged by adding `b`; in the surreals `aω + b ≠ aω`. But the two agree to leading order: their ratio is `1 + b/(aω)`, which is `1` plus an infinitesimal. The finite part is still there, tracked exactly; it is negligible beside the khahara, which is arguably what the verse says. With that reading, every rule holds.

The Lean code does not use the surreals directly. It assumes only an ordered field `K` with a positive infinitesimal:

```lean
/-- `x` is infinitesimal: smaller in size than every positive rational. -/
def IsInfinitesimal (x : K) : Prop := ∀ q : ℚ, 0 < q → |x| < q

/-- The zero that Bhāskara keeps in mind: a positive infinitesimal. -/
structure Kha (K : Type*) [Field K] [LinearOrder K] [IsStrictOrderedRing K] where
  ε : K
  pos : 0 < ε
  infinitesimal : IsInfinitesimal ε

def khaguna (a : K) : K := a * z.ε     -- a · 0, kept in mind
def khahara (a : K) : K := a / z.ε     -- a / 0, that is, a · ω
```

Every theorem below therefore holds in every such field. The surreals are the universal one (every ordered field embeds in them), so the theorems hold there. Mathlib at v4.36.0 has no surreal field, but the [combinatorial-games](https://github.com/vihdzp/combinatorial-games) project (Violeta Hernández and others, Apache 2.0) builds the surreals in Lean and proves they form a field. The `bhaskara` package depends on it (pinned to its last commit on Lean v4.36.0; only the surreal modules it imports are built), and `Bhaskara.Surreal` instantiates the kept zero as `1/ω` there, with `ω` the first infinite ordinal:

```lean
noncomputable def surrealOmega : Surreal :=
  NatOrdinal.toSurreal (NatOrdinal.of Ordinal.omega0)

theorem natCast_lt_surrealOmega (n : ℕ) : (n : Surreal) < surrealOmega

noncomputable def surrealKha : Kha Surreal where
  ε := surrealOmega⁻¹
  ...

theorem surreal_khahara (a : Surreal) : khahara surrealKha a = a * surrealOmega
theorem surreal_lilavati : lilavati surrealKha (14 : Surreal) = 63
```

So every theorem below is, in particular, a theorem about the surreals. Why the surreals, and why `1/ω` among all their infinitesimals, is §8. Mathlib's hyperreals `ℝ*` are a second model (`Bhaskara.Hyperreal`, with Mathlib's `ε = ω⁻¹`), and the smallest is `ℚ(ε)`, rational functions in one infinitesimal.

[↑ Contents](#contents)

## 4. The rules as theorems {#s4}

Plain zero needs nothing new (`add_kha`, `sub_kha`, `kha_sub`, `kha_pow`: `a + 0 = a`, `0 - a = -a`, `0² = 0`, and `0` is the only square root of `0`).

A khaguṇa "is zero" in the sense that it is infinitesimal, for every rational `a`:

```lean
theorem khaguna_infinitesimal (a : ℚ) : IsInfinitesimal (khaguna z (a : K))
```

A khahara is infinite:

```lean
theorem khahara_infinite {a : ℚ} (ha : a ≠ 0) : IsInfinite (khahara z (a : K))
```

*Līlāvatī* 47, the cancellation, holds exactly, for every `a` in the field:

```lean
theorem khaguna_div (a : K) : khaguna z a / z.ε = a
```

*Bījagaṇita* 2.20 is false read literally, and true read to leading order:

```lean
theorem khahara_add_ne (a : K) {b : K} (hb : b ≠ 0) : khahara z a + b ≠ khahara z a

/-- `a/ε + b` and `a/ε` have ratio `1` plus an infinitesimal. -/
theorem khahara_add {a : ℚ} (ha : a ≠ 0) (b : ℚ) :
    Asymp (khahara z (a : K) + b) (khahara z (a : K))
```

The proof of `khahara_add` is one line of algebra: `(a/ε + b)/(a/ε) − 1 = (b/a)·ε`, which is a khaguṇa, so infinitesimal by the first theorem.

One rule already strains. *Līlāvatī* 46 says the square of zero is zero. For plain zero, yes. For the kept zero, `ε² ≠ ε` (`ε_sq_ne`), although `ε²` is still infinitesimal (`ε_sq_infinitesimal`). Section 6 is about what this costs.

[↑ Contents](#contents)

## 5. *Līlāvatī* 48: exact {#s5}

"A number multiplied by zero, its half added, multiplied by three, divided by zero, gives sixty-three." Bhāskara keeps the zero in mind: `x·0`, plus half, is `(3/2)x·0`; times three, `(9/2)x·0`; divided by zero, the zeros cancel and `(9/2)x = 63`, so `x = 14`.

In the reading the zeros are `ε`, and they cancel exactly:

```lean
def lilavati (x : K) : K := ((khaguna z x + khaguna z x / 2) * 3) / z.ε

theorem lilavati_eq (x : K) : lilavati z x = 9 / 2 * x
theorem lilavati_63 (x : K) : lilavati z x = 63 ↔ x = 14
```

Fourteen, and only fourteen, in every ordered field with an infinitesimal. The companion runs the same calculation in `ℚ` with `ε` replaced by `1/10`, `1/1000` and `10⁻⁹`: the answer is `63` each time, because `ε` cancels before it can matter.

[↑ Contents](#contents)

## 6. *Bījagaṇita* §§135–136: where the reading breaks {#s6}

### 6.1 §136 {#s6-1}

"A number, its half added, multiplied by zero, the product squared, twice its root added, divided by zero, gives fifteen." Colebrooke's translation of the working says the multiplication by zero is not to be made zero but kept, with further operations to come, and that at the end the multiplier and divisor, being equal, vanish. As Sathaye reconstructs the working, it squares `(3/2)x·0` to `(9/4)x²·0`: one zero, not two. Then the zeros cancel, leaving `(9/4)x² + 3x = 15`, and the answer is `2`.

In the reading, the square of `(3/2)x·ε` is `(9/4)x²·ε²`, and dividing by one `ε` leaves an `ε` behind:

```lean
theorem bija136_eq (x : K) : bija136 z x = 9 / 4 * x ^ 2 * z.ε + 3 * x

/-- Bhāskara's answer `2` does not solve it: it would force `ε = 1`. -/
theorem bija136_two : bija136 z (2 : K) ≠ 15

/-- Every nonnegative solution is five, up to an infinitesimal. -/
theorem bija136_near_five {x : K} (hx : 0 ≤ x) (h : bija136 z x = 15) : Near x 5
```

So the infinitesimal reading's answer is five (to within an infinitesimal), not two. Bhāskara's own working is proved too: `(9/4)x² + 3x = 15` exactly when `x = 2` or `x = −10/3` (`bhaskara136`), and he keeps the positive root.

### 6.2 §135 {#s6-2}

"A number divided by zero, the number added, nine taken away, the remainder squared, its root added, multiplied by zero, gives ninety." Bhāskara's working (Sathaye's reconstruction): the finite parts beside the khahara are dropped (2.20), the square of `x/0` is `x²/0` (again one zero), its root is `x/0`, and multiplied by zero the zeros cancel: `x² + x = 90`, so `x = 9`.

In the reading the square of `x/ε` is `x²/ε²`, and one multiplication by `ε` leaves the result infinite. Nine is not a solution, and in fact no rational number is (there are solutions, but they are infinitesimal: §6.3):

```lean
theorem bija135_eq (x : K) :
    bija135 z x = x ^ 2 / z.ε + (2 * x * (x - 9) + x) + ((x - 9) ^ 2 + (x - 9)) * z.ε

theorem bija135_nine : bija135 z (9 : K) ≠ 90

/-- No rational number solves it: for `x ≠ 0` the left side is infinite, and
for `x = 0` it is `72ε`. -/
theorem bija135_none (x : ℚ) : bija135 z (x : K) ≠ 90
```

And Bhāskara's working: `x² + x = 90` exactly when `x = 9` or `x = −10` (`bhaskara135`).

### 6.3 The actual solutions {#s6-3}

"No rational solution" says less than it seems to: there is a lot more in the surreals than the rationals, and they are real closed, so square roots exist. Both equations are quadratics with infinitesimal coefficients, and the Lean solves them exactly, given a square root `s` of the discriminant:

```lean
/-- §136: with `s² = 9 + 135ε`, the solutions are `2(s - 3)/(9ε)` and `-2(s + 3)/(9ε)`. -/
theorem bija136_roots {s : K} (hs : s ^ 2 = 9 + 135 * z.ε) (x : K) :
    bija136 z x = 15 ↔ x = 2 * (s - 3) / (9 * z.ε) ∨ x = -2 * (s + 3) / (9 * z.ε)

/-- §136: every negative solution is infinite. -/
theorem bija136_neg_infinite {x : K} (h : bija136 z x = 15) (hx : x < 0) : IsInfinite x

/-- §135: with `s² = ε² + 360ε`, the solutions are `(17ε ± s) / (2(1 + ε))`. -/
theorem bija135_roots {s : K} (hs : s ^ 2 = z.ε ^ 2 + 360 * z.ε) (x : K) :
    bija135 z x = 90 ↔
      x = (17 * z.ε + s) / (2 * (1 + z.ε)) ∨ x = (17 * z.ε - s) / (2 * (1 + z.ε))

/-- §135: every solution is infinitesimal, and `x²/ε` is near ninety. -/
theorem bija135_infinitesimal {x : K} (h : bija135 z x = 90) : IsInfinitesimal x
theorem bija135_sq_div_near {x : K} (h : bija135 z x = 90) : Near (x ^ 2 / z.ε) 90
```

So §136 has the root `30/(3 + s)`, just below five, and a negative infinite root about `−(4/3)ω`. The expansion of the first is checked to second order:

```lean
/-- §136: the nonnegative root is `5 - (75/4) ε` up to `O(ε²)`. -/
theorem bija136_expansion {x : K} (hx : 0 ≤ x) (h : bija136 z x = 15) :
    0 ≤ x - (5 - 75 / 4 * z.ε) ∧ x - (5 - 75 / 4 * z.ε) ≤ 1125 / 8 * z.ε ^ 2
```

§135 has two infinitesimal roots, `x ≈ ±√(90ε) = ±√90·ω^(−1/2)`. That is a stronger failure than §136. There the reading misses Bhāskara's answer but still has a root close to a real number, five. Here "the number" of the problem stops being a finite quantity at all: whatever it is, it is smaller than every positive rational. Lean checks the leading order too: `√ε = ω^(−1/2)` in the surreals, and for any `r > 0` with `r² = 90ε` every root has `x/r` near `1` or `−1`:

```lean
theorem bija135_asymp {x r : K} (hr0 : 0 < r) (hr : r ^ 2 = 90 * z.ε)
    (h : bija135 z x = 90) : Near (x / r) 1 ∨ Near (x / r) (-1)

theorem wpow_neg_half_sq : (ω^ (-(1 / 2) : Surreal)) ^ 2 = surrealOmega⁻¹

theorem surreal_bija135_asymp {x : Surreal} (h : bija135 surrealKha x = 90) :
    Near (x / surrealRoot90) 1 ∨ Near (x / surrealRoot90) (-1)
```

Here `surrealRoot90 = √90 · ω^(−1/2)`, built from the reals inside the surreals.

There is a neat way to see §135. Call the squared quantity `u = x/ε + x − 9`. Then the equation is `(u² + u)·ε = 90`, that is, `u² + u = 90ω`: Bhāskara's own `x² + x = 90`, but for `u`, with ninety multiplied by the khahara. His working cancels one zero too many. Lean has this as a theorem as well:

```lean
theorem surreal_bija135_u (x : Surreal) :
    bija135 surrealKha x = 90 ↔
      (x * surrealOmega + x - 9) ^ 2 + (x * surrealOmega + x - 9) = 90 * surrealOmega
```

The exact square roots exist. In the hyperreals Lean builds them, by taking the square root of each term of a sequence that represents the number, and so the solutions are constructed there, not just characterised:

```lean
theorem hyper_exists_sqrt {x : ℝ*} (hx : 0 ≤ x) : ∃ s : ℝ*, 0 ≤ s ∧ s ^ 2 = x

theorem hyper_bija136_solved : ∃ x y : ℝ*, bija136 hyperKha x = 15 ∧ bija136 hyperKha y = 15 ∧
    Near x 5 ∧ y < 0 ∧ IsInfinite y

theorem hyper_bija135_solved : ∃ x y : ℝ*, x ≠ y ∧ bija135 hyperKha x = 90 ∧
    bija135 hyperKha y = 90 ∧ IsInfinitesimal x ∧ IsInfinitesimal y
```

The surreals are real closed too, but that is not yet in the combinatorial-games library, so for them the exact-root theorems take `s` as a hypothesis. (The leading-order root `√90·ω^(−1/2)` above needs no hypothesis.)

| Example | Bhāskara's answer | Infinitesimal reading |
|---|---|---|
| *Līlāvatī* 48 | 14 | 14, exactly (`lilavati_63`) |
| *Bījagaṇita* §136 | 2 | `5 − (75/4)ε + O(ε²)` (`bija136_roots`, `bija136_expansion`) and about `−(4/3)ω` (`bija136_neg_infinite`); 2 fails (`bija136_two`) |
| *Bījagaṇita* §135 | 9 | two infinitesimals, about `±√(90ε)`: the number is no longer finite (`bija135_roots`, `bija135_asymp`, `surreal_bija135_u`) |

In both *Bījagaṇita* examples the difference is one step. In §136 the square of a kept zero is taken to be that same zero, `((3/2)x·0)² = (9/4)x²·0`, where `ε² ≠ ε`. In §135 it is the khahara that is squared to itself, `(x/0)² = x²/0`, where `ω² ≠ ω`.

[↑ Contents](#contents)

## 7. Why it has to break {#s7}

This is not a weakness of the infinitesimal reading in particular. Write `k` for "multiply by zero" and `h` for "divide by zero". *Līlāvatī* 47 says `k·h = 1`: multiplying by zero and then dividing by zero does nothing. The §136 working says `k·k = k`: the square of a zero is that zero. In any associative arithmetic,

```
k = k·(k·h) = (k·k)·h = k·h = 1,
```

so multiplying by zero is multiplying by one. In Lean:

```lean
theorem no_idempotent_cancel {M : Type*} [Monoid M] {k h : M}
    (hk : k * k = k) (hc : k * h = 1) : k = 1
```

The §135 working squares the khahara instead, `h·h = h`, and the mirror argument gives `h = (k·h)·h = k·(h·h) = k·h = 1`: dividing by zero is dividing by one.

```lean
theorem no_idempotent_cancel_left {M : Type*} [Monoid M] {k h : M}
    (hh : h * h = h) (hc : k * h = 1) : h = 1
```

So no field, ring, or monoid reading reproduces all of Bhāskara's working: something has to give, either the squaring, or the cancellation, or associativity. The infinitesimal reading gives up the squaring (`ε² ≠ ε`) and keeps the rest, and so matches the *Līlāvatī* exactly and misses the two *Bījagaṇita* answers.

Sathaye goes the other way. In his reading, zero and the khahara are idempotent (`0² = 0`, `∞² = ∞`), which he says is the key to the *Bījagaṇita* exercises, and with it Bhāskara's answers `9` and `2` come out. By the theorem above, that reading cannot also keep the cancellation as an associative law; Bhāskara's own working gets away with it because it is procedural: it applies the rules in the order the problem states, squaring before the final division, and never multiplies out the other way.

That is the honest place to leave it. Bhāskara's rules are consistent with a precise modern structure up to one step, and the step is exactly where his worked examples use them: squaring a kept zero in §136, squaring a khahara in §135. Read exactly, §136 has a root just below five and one near `−(4/3)ω`, and §135 has two infinitesimal roots near `±√(90ε)` (§6.3).

[↑ Contents](#contents)

## 8. Why the surreals: the simplest kept zero {#s8}

Nothing so far needs the surreals: `ℚ(ε)`, the hyperreals, or any other ordered field with a positive infinitesimal would do. In `ℚ(ε)` or `ℝ*` the kept zero is a choice: `2ε` would serve as well as `ε`. The surreals are different, because every surreal number has a *birthday*, the stage of Conway's construction at which it first appears. The numbers born on finite days are exactly the dyadic rationals, none of them infinitesimal. On day `ω` the first infinite and infinitesimal numbers appear, among them `ω` and `1/ω = {0 | 1, 1/2, 1/4, …}`. `Bhaskara.Simplest` proves, with the library's birthdays, that `1/ω` is the only positive infinitesimal born that early:

```lean
/-- Every positive infinitesimal is born on day `ω` or later. -/
theorem omega0_le_birthday {x : Surreal} (hx : 0 < x) (hi : IsInfinitesimal x) :
    NatOrdinal.of Ordinal.omega0 ≤ x.birthday

theorem birthday_surrealOmega_inv :
    surrealOmega⁻¹.birthday = NatOrdinal.of Ordinal.omega0

/-- **`1/ω` is the simplest kept zero.** -/
theorem surrealOmega_inv_simplest {x : Surreal} (hx : 0 < x) (hi : IsInfinitesimal x)
    (hne : x ≠ surrealOmega⁻¹) : surrealOmega⁻¹.birthday < x.birthday
```

The uniqueness argument is short: if two different positive infinitesimals were both born on day `ω`, the simplest number between them would be born earlier, and it would be a positive infinitesimal too, which is impossible. So of all the quantities that could play Bhāskara's kept zero, the construction of the numbers picks out exactly one. The same argument shows that `ω` is the simplest positive infinite number:

```lean
theorem surrealOmega_simplest_infinite {x : Surreal} (hx : 0 < x) (hi : IsInfinite x)
    (hne : x ≠ surrealOmega) : surrealOmega.birthday < x.birthday
```

This is the sense in which the model is surreal, and not merely a model in some ordered field.

(The birthday modules of combinatorial-games need a Mathlib two days newer than the v4.36.0 tag, so the `bhaskara` package pins the Mathlib commit that combinatorial-games itself uses, on the same Lean v4.36.0.)

[↑ Contents](#contents)

## 9. Where this sits {#s9}

Several modern algebras make division total, and none is this one:

- **Meadows** (Bergstra, Tucker and others) set `0⁻¹ = 0`, close to Brahmagupta's `0/0 = 0`. This is also Lean's own convention: in Lean, `a / 0 = 0` and so `(a·0)/0 = 0`, not `a` (`lean_div_zero`). The kept zero of this page is not Lean's `0`.
- **Common meadows** (Bergstra and Ponse) send `x/0` to an extra absorbing value, an error element, so every khahara is the same thing.
- **Wheels** (Carlström) make `x/0` a single `∞` and `0/0` a bottom element `⊥`; again all khaharas are one, and `(a·0)/0` is `⊥`.
- **Transreals** (Anderson) have `+∞`, `−∞` and a "nullity".

All of these keep zero absorbing, so none can have `(a·0)/0 = a`. Bhāskara's rule needs a zero that remembers what was multiplied by it, which is what an infinitesimal does. Historians have read his khaguṇa that way, and compared it with Newton's fluxions; Sathaye reads it algebraically, with idempotents. The surreal model, with the line drawn between the examples that fit and the ones that do not, I have not found elsewhere.

Mathlib's `ArchimedeanClass` and `ArchimedeanClass.stdPart` generalise "infinitesimal" and "standard part" to any ordered field; `IsInfinitesimal` here is the elementary version, stated against the rationals.

[↑ Contents](#contents)

## 10. Next {#s10}

- Read the verses from a printed edition (the *Līlāvatī* with the *Kriyākramakarī*, as for the Mādhava entry; the *Bījagaṇita* with Kṛṣṇa's commentary), and check the §§135–136 working line by line rather than from Colebrooke and Sathaye. Of the open questions this is the one that matters most: is the squaring step a rule, a shortcut, or a slip?
- Formalise that the surreals are real closed, so that the solutions of §§135–136 are constructed in the surreals too, as they already are in the hyperreals.
- Formalise Sathaye's idempotent reading, and show which of the rules it keeps.

[↑ Contents](#contents)

## Tool and computational resource disclosure {#tool-and-computational-resource-disclosure}

Claude Opus 5.5 (Anthropic), used through Claude Code, was used extensively to write the Lean development and to draft and revise this page, at the author's direction; the commits record this. Lean checks the proofs. The readings of the verses and the prose are interpretation, which Lean does not check. The author takes responsibility for the content. This statement follows the [Leiden Declaration](https://arxiv.org/abs/2609.35334) and Tao's [Mathematics in the age of AI](https://arxiv.org/abs/2608.16753): say openly which tools were used and for what, and keep credit and responsibility with humans. The AI system is therefore acknowledged here rather than listed as an author.

[↑ Contents](#contents)

## References {#references}

- H. T. Colebrooke (tr.), *Algebra, with Arithmetic and Mensuration, from the Sanscrit of Brahmegupta and Bháscara*, John Murray, London, 1817 ([scan, Internet Archive](https://archive.org/details/algebrawitharith00brahuoft)): *Līlāvatī* ch. 2 §4 (cipher), *Bījagaṇita* ch. 1 §3 (§§12–16, cipher), and the examples §§135–136
- Avinash Sathaye, "Bhāskarācārya's Treatment of the Concept of Infinity", *Gaṇita Bhāratī* 37 (2015), pp. 55–67 ([copy](https://www.ms.uky.edu/~sohum/ma330/files/bhaskara_infinity.pdf)): the Sanskrit of §2, the idempotent reading, and the reconstruction of the §§135–136 working
- A. B. Padmanabha Rao, "Ideas of infinitesimals of Bhāskarācārya in Līlāvatī and Siddhāntaśiromaṇi", *Indian Journal of History of Science* 52(1) (2017) 17–27 ([PDF](https://cahc.jainuniversity.ac.in/assets/ijhs/Vol52_1_2017_Art02.pdf)): the infinitesimal reading of khaguṇa and khahara, compared with Newton and Leibniz
- J. H. Conway, *On Numbers and Games*, 1976; D. E. Knuth, *Surreal Numbers*, 1974: the surreals
- Philip Ehrlich, "The absolute arithmetic continuum and the unification of all numbers great and small", *Bulletin of Symbolic Logic* 18 (2012): the surreals as the universal ordered field
- J. A. Bergstra, Y. Hirshfeld, J. V. Tucker, "Meadows and the equational specification of division", *Theoretical Computer Science* 410 (2009); J. A. Bergstra, A. Ponse, "Division by zero in common meadows", 2015 ([arXiv:1406.6878](https://arxiv.org/abs/1406.6878)); J. A. Bergstra, "Division by zero, a survey of options", *Transmathematica* (2019)
- Jesper Carlström, "Wheels — on division by zero", *Mathematical Structures in Computer Science* 14 (2004)
- Violeta Hernández et al., [combinatorial-games](https://github.com/vihdzp/combinatorial-games) (Lean 4, Apache 2.0): `CombinatorialGames.Surreal.Division` (the surreals are a field) and `CombinatorialGames.Surreal.Ordinal` (ordinals as surreals)
- Mathlib: `Mathlib.Analysis.Real.Hyperreal` (the hyperreals, `ε`, `ω`), `Mathlib.Algebra.Order.Ring.StandardPart` (`ArchimedeanClass.stdPart`)
- [Read the Verse: Piṅgala](pingala-read-the-verse.md), [Virahāṅka](virahanka-matra-meru.md) and [Mādhava](madhava-read-the-verse.md): the earlier entries
