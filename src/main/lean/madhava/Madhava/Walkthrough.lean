import Madhava
import Madhava.Math

/-!
# Read the Verse: Mādhava, compiled

This is the companion to the article *Read the Verse: Mādhava's Series for π,
by Mādhava's Route, in Lean*
(<https://vwulf.github.io/ettuge/FP/madhava-read-the-verse>). It follows the
article in order: the verse, the rule as a computation, and the theorem that
proves it. The output under each command is Lean's own. This page is
generated from a file that CI builds, so it cannot drift from the proofs.

Each main theorem is shown twice: first as mathematics, printed from the
declaration itself by `#math` (using Kyle Miller's LeanTeX), then as Lean.
Both come from the same statement, so the mathematics is exactly what Lean
proved.

The proofs themselves are in the modules under **Madhava** in the sidebar:
`Pi` (the series), `Correction` (the end corrections), `Powell` (Powell's π
paradox), `Sine` and `Cosine` (the sine and cosine series), `Yukti` (the sine series
by the *Yuktibhāṣā*'s route), `Interpolation`
(between the table entries), `Value` (the 11-digit value), `Fast`
(the faster series), `Arctan` (the series for any arc, and the √12
series) and `Arcsin` (the arc from its sine).

The verses are quoted from K. V. Sarma's edition of the *Kriyākramakarī*
(1975), commentary on *Līlāvatī* 199.
-/

open Real Finset

namespace Madhava.Walkthrough

/-!
## §3. The verse (p. 379)

> *vyāse vāridhi-nihate rūpa-hṛte vyāsa-sāgarābhihate /*
> *tri-śarādi-viṣama-saṅkhyā-bhaktam ṛṇaṃ svaṃ pṛthak kramāt kuryāt //*

"The diameter times four, divided by one; the diameter times four, divided by
the odd numbers three, five and so on: make them negative and positive, in
turn." For diameter 1, the circumference is `4 · L n` after `n` terms, where
`L n` is the partial sum of `1 − 1/3 + 1/5 − ⋯`:
-/

#math L

/-!
`L` is a real number, which Lean cannot print. The same sum over the
rationals can be computed exactly, and it is the same sum:
-/

/-- `L n`, computed in `ℚ`. -/
def Lq (n : ℕ) : ℚ := ∑ i ∈ range n, (-1 : ℚ) ^ i / (2 * i + 1)

theorem Lq_cast (n : ℕ) : (Lq n : ℝ) = L n := by
  simp [Lq, L]

#math Lq

/-- `m / 10^d` written out with `d` decimals (`m ≥ 0`), for display only. -/
def placeDot (m d : ℕ) : String :=
  let cs := (toString m).toList
  let cs := List.replicate (d + 1 - cs.length) '0' ++ cs
  String.ofList (cs.take (cs.length - d)) ++ "." ++ String.ofList (cs.drop (cs.length - d))

/-- A nonnegative rational to 15 decimals (truncated), for display only. -/
def dec (q : ℚ) : String := placeDot (q * 10 ^ 15).floor.toNat 15

/-!
Ten terms, and a hundred: the series creeps towards π.
-/

#eval dec (4 * Lq 10)
#eval dec (4 * Lq 100)

/-!
## §4–5. The proof

Each bit of arc lies between its half-chord (its sine) and its tangent. The
half-chord, by the *Yuktibhāṣā*'s similar triangles:
-/

#math sin_arc_bit
#math arctan_sub_bounds

/-!
The *Yuktibhāṣā*'s proof, in Lean, gives the limit and an error bound for
each partial sum:
-/

#math madhava_pi
#check @madhava_pi
#math pi_near_L
#check @pi_near_L

/-!
## §5½. The end corrections (pp. 379, 390)

> *yat-saṅkhyayā 'tra haraṇe kṛte nivṛttā hṛtis tu jāmitayā /*
> *tasyā ūrdhva-gatāyā sama-saṅkhyā tad-dalaṃ guṇo 'nte syāt //*
> *tad-vargo rūpa-yuto hāro …*

"Where the dividing stops, out of weariness: half the even number above is
the multiplier, its square plus one the divisor." After `n` terms the even
number is `2n`, so the correction is `n / (4n² + 1)`:
-/

/-- `F₂`, in `ℚ`. -/
def F2q (n : ℕ) : ℚ := n / (4 * n ^ 2 + 1)

#math F2q

/-!
> *ante sama-saṅkhyā-dala-vargaḥ saiko guṇaḥ sa eva punaḥ /*
> *yuga-guṇito rūpa-yutaḥ sama-saṅkhyā-dala-hato bhaved hāraḥ //*

"The square of half the even number, plus one, is the multiplier; that, times
four, plus one, times half the even number, is the divisor":
-/

/-- `F₃`, in `ℚ`. -/
def F3q (n : ℕ) : ℚ := (n ^ 2 + 1) / (4 * n ^ 3 + 5 * n)

#math F3q

/-- Stop after `n` terms and add the correction, with the sign opposite to
the last term kept. -/
def correctedq (F : ℕ → ℚ) (n : ℕ) : ℚ := Lq n + (-1) ^ n * F n

/-!
Ten terms of the series, with each correction. Compare π = 3.141592653589793…
-/

#eval dec (4 * Lq 10)
#eval dec (4 * correctedq F2q 10)
#eval dec (4 * correctedq F3q 10)

/-!
The theorems give the error bounds `1/(16n⁴)` and `1/(16n⁶)` (for π/4), so
ten terms with `F₃` are guaranteed to about seven decimals:
-/

#math madhava_f2
#check @madhava_f2
#math madhava_f3
#check @madhava_f3

/-!
## §3, continued. The faster series (p. 390)

> *sama-pañcāhatayo yā rūpādy-ayujāṃ catur-ghna-mūla-yutāḥ / …*

"Sixteen times the diameter, divided by the fifth powers of the odd numbers,
each plus four times its root; odd places added, even places taken away":
-/

/-- `16/(1⁵+4) − 16/(3⁵+12) + ⋯` in `ℚ`. -/
def fastq (N : ℕ) : ℚ :=
  ∑ k ∈ range N, (-1 : ℚ) ^ k * 16 / ((2 * k + 1) ^ 5 + 4 * (2 * k + 1))

#math fastq

#eval dec (fastq 10)

/-!
> *vyāsād vāridhi-nihatāt pṛthag āptaṃ tryādy-ayug-vimūla-ghanaiḥ / …*

"Four times the diameter, divided by the cubes of the odd numbers from three,
each less its root, added and taken away in turn, on three times the
diameter":
-/

/-- `3 + 4/(3³−3) − 4/(5³−5) + ⋯` in `ℚ`. -/
def nilaq (N : ℕ) : ℚ :=
  3 + ∑ k ∈ range N, (-1 : ℚ) ^ k * 4 / ((2 * k + 3) ^ 3 - (2 * k + 3))

#math nilaq

#eval dec (nilaq 10)

/-!
Both are the corrected sums of §5½, telescoped: the `F₂`-corrected sum, and
the `F₁`-corrected sum one term further on. So they inherit the error bounds:
-/

#math fast_eq
#check @fast_eq
#math fast_bound
#check @fast_bound
#math nila_eq
#check @nila_eq
#math nila_bound
#check @nila_bound

/-!
The half-last-term rule is the average of two consecutive partial sums:
-/

#math half_eq
#check @half_eq

/-!
## §5¾. Powell's π paradox

Sum the series to a million terms, in floating point:
-/

/-- `4 · L n` in floating point, for display only. -/
def fourLf (n : ℕ) : Float := Id.run do
  let mut s := 0.0
  for i in [0:n] do
    let t := 4.0 / (2.0 * i.toFloat + 1.0)
    s := if i % 2 = 0 then s + t else s - t
  return s

#eval placeDot (fourLf 1000000 * 1e13).round.toUInt64.toNat 13

/-!
`fourLf` adds up four times Mādhava's partial sum, which is:
-/

#math L

/-!
That is printed to 13 decimals, about as many as floating point carries
here. Most digits are right, but the sixth is off by exactly one: the sum is
π − 10⁻⁶ plus much smaller terms. Lean proves the expansion, to 48 places,
without adding up the million terms:
-/

#math powell_million
#check @powell_million

/-!
## §6½. The sine and cosine series

Stillwell's argument, completed with Tannery's theorem:
-/

#math stillwell_sine
#check @stillwell_sine
#math madhava_sin
#check @madhava_sin

/-!
The cosine series is the real part of the same argument: the sign pattern
`1, 0, −1, 0, …` replaces `0, 1, 0, −1, …`, and everything else is unchanged.
-/

#math cgn
#math stillwell_cosine
#check @stillwell_cosine
#math madhava_cos
#check @madhava_cos

/-!
### The *Yuktibhāṣā*'s own route

The *Yuktibhāṣā* divides the arc, not the angle. With bits of size `h`, the
sines at the division points have second differences proportional to
themselves, the factor being the square of the chord of one bit:
-/

#math sin_step
#math two_cos
#math sin_sank

/-!
Substituting this into itself, again and again, brings in repeated sums of
repeated sums. They are binomial coefficients:
-/

#math sank
#math sank_succ

#eval (List.range 7).map fun m => (List.range 4).map (sank m)

/-!
Row `m`, column `k`: column 0 is `m`, column 1 the sums of the triangular
numbers, and so on. After `m` passes the substitution stops, exactly:
-/

#math sin_eq_Q
#math tendsto_sank

/-!
The leading term of the repeated sums is `m^(2k+1)/(2k+1)!`, and with `h = x/m`
the limit gives the series a second time, by an independent proof:
-/

#math yukti_sine
#check @yukti_sine

/-!
The cosines come from the sines: the difference of two sines two steps apart
is twice the cosine between them times the sine of one step. Subtracting
two exact sine formulas gives an exact cosine formula, and the same limit
gives the cosine series:
-/

#math cco
#math sank_add_two
#math cos_eq_cco
#math yukti_cos
#check @yukti_cos

/-!
### Between the table entries

A sine table gives values only at multiples of its step. In between, the
tabulated sine is corrected with the cosine and a second-order term, the
first three terms of what is now Taylor's series. The error is at most a
quarter of the cube of the step taken:
-/

#math sin_interp
#math cos_interp

/-!
For a table with step 3°45′, an arc is never more than `π/96` from an entry,
and the error is then below `10⁻⁵` of the radius:
-/

#math sin_interp_table
#check @sin_interp_table

/-!
## §7. The value (p. 377)

> *vibudha-netra-gajāhi-hutāśana-tri-guṇa-veda-bha-vāraṇa-bāhavaḥ /*
> *nava-nikharva-mite vṛti-vistare paridhi-mānam idaṃ jagadur budhāḥ //*

"When the diameter measures nine *nikharva*, the wise have called this the
circumference." The words are numbers: gods 33, eyes 2, elephants 8,
serpents 8, fires 3, three 3, qualities 3, Vedas 4, lunar mansions 27,
elephants 8, arms 2. They run from the units place up:
-/

#math bhuta

#eval bhuta [33, 2, 8, 8, 3, 3, 3, 4, 27, 8, 2]

/-!
The same page's other two values, *śara-iṣu-agni* / *rāma-indu-rūpa* and
*nāga-veda-vahni-abdhi-kha-indu* / *tithi-aśvi-vibudha*:
-/

#eval (bhuta [5, 5, 3], bhuta [3, 1, 1])
#eval (bhuta [8, 4, 3, 4, 0, 1], bhuta [15, 2, 33])

/-!
As decimals, against π = 3.141592653589793…:
-/

#eval dec (355 / 113)
#eval dec (104348 / 33215)
#eval dec (2827433388233 / 900000000000)

#math madhavaPi

/-!
And the theorems: Mādhava's value is correct to 11 places and no more, and
it is the best of the three.
-/

#check @madhavaPi_words
#math madhavaPi_eleven_places
#check @madhavaPi_eleven_places
#check @madhavaPi_not_twelve
#math pi_355
#check @pi_355
#math pi_104348
#check @pi_104348

/-!
## §7½. The arc for any tangent, and the √12 series (pp. 385–386)

The series for π/4 is the case `x = 1` of a rule for any arc: if the
tangent of an arc is `x`, the arc is `x − x³/3 + x⁵/5 − ⋯`. The
*Kriyākramakarī* states it with the sine and cosine:

    iṣṭa-jyā-tri-jyayor ghātāt koṭy-āptaṃ prathamaṃ phalam /
    jyā-vargaṃ guṇakaṃ kṛtvā koṭi-vargaṃ ca hārakam // 1 //

"the desired sine times the radius, divided by the cosine, is the first
result; the square of the sine is the multiplier and the square of the
cosine the divisor". The proof divides the tangent segment `[0, x]` into
bits instead of `[0, 1]`.
-/

#math T
#math T_one

/-!
The proof also gives the remainder: it is no bigger than the first term left
out, for every `x`. The series converges when `|x| ≤ 1`:
-/

#math madhava_arctan_bound
#check @madhava_arctan_bound
#math madhava_arctan
#check @madhava_arctan

/-!
The next verse on p. 386 gives a new series for the circumference:

    vyāsa-vargād ravi-hatāt padaṃ syāt prathamaṃ phalam /
    tad-āditas tri-saṅkhyāptaṃ phalaṃ syād uttarottaram //

"the square root of twelve (*ravi*, the sun, is 12) times the square of the
diameter is the first result; each following result is the one before
divided by three", then divided by `1, 3, 5, …` with alternating signs. It
is the arctangent series at `x = 1/√3`, where the arc is π/6:
-/

#math arctan_inv_sqrt3
#math M12
#math T_sqrt3
#math madhava_sqrt12
#check @madhava_sqrt12

/-- `√12 · M12 N` in floating point, for display only. -/
def sqrt12f (N : ℕ) : Float := Id.run do
  let mut s := 0.0
  let mut t := 1.0
  for p in [0:N] do
    s := s + t / (2.0 * p.toFloat + 1.0)
    t := -t / 3.0
  return Float.sqrt 12.0 * s

/-!
Ten terms of the π/4 series do not get even the first decimal right; ten
terms of this one give five decimals, and twenty give ten:
-/

#eval placeDot (fourLf 10 * 1e13).round.toUInt64.toNat 13
#eval placeDot (sqrt12f 10 * 1e13).round.toUInt64.toNat 13
#eval placeDot (sqrt12f 20 * 1e13).round.toUInt64.toNat 13

/-!
The error bound after `N` terms, and what it says for 23 terms:
-/

#math pi_near_M12
#math pi_near_M12_23

/-!
Twenty-three terms are enough to confirm Mādhava's 11-digit value from the
series alone, without Mathlib's digits of π. Twenty-two are not enough for
this argument: their error bound, about `2.5 · 10⁻¹²`, is too wide.
-/

#math madhavaPi_by_series
#check @madhavaPi_by_series

/-!
### The arc from its sine

The *Kriyākramakarī* states the arctangent rule with the sine and cosine of
the arc: the first result is the sine divided by the cosine. So the same
series gives the arc from its sine, as long as the sine is at most the
cosine; past an eighth of the circle, the rule is applied to the
complementary arc:
-/

#math madhava_arcsin_bound
#math madhava_arcsin
#math madhava_arcsin_swap
#math tanOf_half

/-!
## What the proofs rest on

Lean's standard axioms, and no theorem about π's series from Mathlib:
-/

#print axioms madhava_pi
#print axioms madhava_f3
#print axioms powell_million
#print axioms madhavaPi_words
#print axioms fast_tendsto
#print axioms nila_tendsto
#print axioms madhava_arctan
#print axioms madhava_sqrt12
#print axioms madhavaPi_by_series
#print axioms madhava_arcsin
#print axioms madhava_cos
#print axioms sin_interp_table
#print axioms yukti_sine
#print axioms yukti_cos

end Madhava.Walkthrough
