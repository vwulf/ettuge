# Read the Verse: Mādhava's Series for π, by Mādhava's Route, in Lean

*Started Dec 2, 2026 · Vishwas*

> Third entry in the Read the Verse series, after [Piṅgala](pingala-read-the-verse.md) and [Virahāṅka](virahanka-matra-meru.md). The Lean code is a separate Lake project on Mathlib, [`src/main/lean/madhava`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/madhava) (Lean 4.36.0, Mathlib v4.36.0), built by CI; every theorem quoted below is checked. Its companion, [Read the Verse: Mādhava, compiled](https://vwulf.github.io/ettuge/FP/madhava-literate/), goes through the same verses as literate Lean, with Lean's own output at each step. The paper version, [Read the Verse: Mādhava's Series for π, by Mādhava's Route](madhava-paper.pdf) (PDF, 11 pages), gives every theorem and proof as mathematics, each linked to its Lean declaration.
>
> **Listen:** [Madhava's Pi](https://open.spotify.com/episode/02xBt1OTnM7ECAEF1BWlf5), an audio discussion of this entry (30 min, *Shannon speaks* on Spotify). In Ellara Kannada: [ಮಾಧವನ ಸುತ್ತುಪಾಲು (π)](https://open.spotify.com/episode/0834vgK7cRtuU4gA5rY6uY) (25 min).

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
- [6½. The sine and cosine series, by Stillwell's argument](#s6b)
- [7. Eleven decimal places](#s7)
- [7½. The arc for any tangent, the √12 series, and the arc from its sine](#s7b)
- [8. Next](#s8)
- [Tool and computational resource disclosure](#tool-and-computational-resource-disclosure)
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

which is the series for π/4 multiplied by `4d`.

**The source.** The verses below are read from the page images of K. V. Sarma's edition, *Līlāvatī of Bhāskarācārya with the Kriyākramakarī of Śaṅkara and Nārāyaṇa* (Vishveshvaranand Vedic Research Institute, Hoshiarpur, 1975), commentary on *Līlāvatī* 199, pp. 377–390. This part of the commentary is Śaṅkara Vāriyar's (his portion ends on p. 391). Śaṅkara first quotes Mādhava's 11-digit value (§7), then introduces the series with *ito 'pi laghutara-paridhy-ānayanopāyo amunaiva uktaḥ*: "a still easier way to get the circumference was given by him too." So the attribution to Mādhava is the commentator's, a century after Mādhava.

**The series (p. 379).**

> व्यासे वारिधिनिहते रूपहृते व्याससागराभिहते ।  
> त्रिशरादिविषमसंख्याभक्तमृणं स्वं पृथक् क्रमात् कुर्यात् ॥ १ ॥  
>
> *vyāse vāridhi-nihate rūpa-hṛte vyāsa-sāgarābhihate /*  
> *tri-śarādi-viṣama-saṅkhyā-bhaktam ṛṇaṃ svaṃ pṛthak kramāt kuryāt //*  

| word | meaning |
|---|---|
| *vyāse vāridhi-nihate* | the diameter multiplied by the ocean (*vāridhi*, a word-numeral for 4) |
| *rūpa-hṛte* | divided by one (*rūpa*, "form", is 1) |
| *vyāsa-sāgarābhihate* | the diameter times the sea (*sāgara*, 4 again) |
| *tri-śarādi-viṣama-saṅkhyā-bhaktam* | divided by the odd numbers three, five (*śara*, "arrow", is 5), and so on |
| *ṛṇaṃ svaṃ pṛthak kramāt kuryāt* | make them negative and positive, each separately, in turn |

That is `4d/1 − 4d/3 + 4d/5 − ⋯`: the whole rule in one verse. The next three verses give the correction for stopping early:

> यत्संख्ययाऽत्र हरणे कृते निवृत्ता हृतिस्तु जामितया ।  
> तस्या ऊर्ध्वगताया समसंख्या तद्दलं गुणोऽन्ते स्यात् ॥ २ ॥  
> तद्वर्गो रूपयुतो हारो व्यासाब्धिघाततः प्राग्वत् ।  
> ताभ्यामाप्तं स्वमृणे कृते धने क्षेप एव करणीयः ॥ ३ ॥  
> लब्धः परिधिः सूक्ष्मो बहुकृत्वो हरणतोऽतिसूक्ष्मः स्यात् ॥ ४ ॥  
>
> *yat-saṅkhyayā 'tra haraṇe kṛte nivṛttā hṛtis tu jāmitayā /*  
> *tasyā ūrdhva-gatāyā sama-saṅkhyā tad-dalaṃ guṇo 'nte syāt //*  
> *tad-vargo rūpa-yuto hāro vyāsābdhi-ghātataḥ prāgvat /*  
> *tābhyām āptaṃ svam ṛṇe kṛte dhane kṣepa eva karaṇīyaḥ //*  
> *labdhaḥ paridhiḥ sūkṣmo bahu-kṛtvo haraṇato 'tisūkṣmaḥ syāt //*  

| word | meaning |
|---|---|
| *yat-saṅkhyayā … nivṛttā hṛtiḥ … jāmitayā* | the number at which the dividing is stopped, out of weariness |
| *tasyā ūrdhva-gatāyāḥ sama-saṅkhyā* | the even number above it |
| *tad-dalaṃ guṇo 'nte syāt* | half of that is the multiplier, at the end |
| *tad-vargo rūpa-yuto hāraḥ* | its square plus one is the divisor |
| *vyāsābdhi-ghātataḥ prāgvat* | applied, as before, to diameter × ocean (4d) |
| *tābhyām āptam* | what is got from those two (multiplier and divisor) |
| *svam ṛṇe kṛte* | is positive if the last term was made negative |
| *dhane kṣepa eva* | and if positive, … (see below) |
| *labdhaḥ paridhiḥ sūkṣmaḥ* | the circumference got is accurate |
| *bahu-kṛtvo haraṇato 'tisūkṣmaḥ syāt* | with more divisions, very accurate |

Stop at the odd divisor `2n − 1`, after `n` terms. The even number above it is `2n`; half of it, `n`, is the multiplier; the square of `2n` plus one, `4n² + 1`, is the divisor. The correction is `4d · n/(4n² + 1)`, which is `F₂` of [§5½](#s5b). The sign must be opposite to the last term. Sarma prints *kṣepa eva* ("it is to be added") for the positive case, which says the opposite. His footnote 10 gives the *Yuktibhāṣā*'s reading *śodhanaṃ ca* ("and subtracted"), and that is the one the mathematics needs.

**The better correction (p. 390).** Śaṅkara adds *ato 'pi kiñcit sūkṣmataraḥ saṃskāro likhyate*, "a correction finer still is written":

> अन्ते समसंख्यादलवर्गः सैको गुणः स एव पुनः ।  
> युगगुणितो रूपयुतः समसंख्यादलहतो भवेद्धारः ॥  
>
> *ante sama-saṅkhyā-dala-vargaḥ saiko guṇaḥ sa eva punaḥ /*  
> *yuga-guṇito rūpa-yutaḥ sama-saṅkhyā-dala-hato bhaved hāraḥ //*  

"At the end, the square of half the even number, plus one, is the multiplier. That same, times four (*yuga*, the four ages), plus one, times half the even number, is the divisor." With half the even number `n`: multiplier `n² + 1`, divisor `(4(n² + 1) + 1) · n = 4n³ + 5n`. That is `F₃`.

**Three more rules (p. 390), all corrections in disguise.** The same page goes on to three series that converge faster than Mādhava's from the start. Each one, it turns out, is a corrected sum rewritten as a series of its own. In Lean (`Madhava/Fast.lean`) each is a one-step induction on `corrected_succ`.

The first is introduced with *anayā dvārā paridhy-ānayanaṃ yathā*, "the circumference got by this route":

> समपञ्चाहतयो या रूपाद्ययुजां चतुर्घ्नमूलयुताः ।  
> ताभिः षोडशगुणिताद् व्यासात् पृथगाहृतेषु विषमयुते ।  
> समफलयुतिमपहाय स्यादिष्टव्याससम्भवः परिधिः ॥  
>
> *sama-pañcāhatayo yā rūpādy-ayujāṃ catur-ghna-mūla-yutāḥ /*  
> *tābhiḥ ṣoḍaśa-guṇitād vyāsāt pṛthag āhṛteṣu viṣama-yute /*  
> *sama-phala-yutim apahāya syād iṣṭa-vyāsa-sambhavaḥ paridhiḥ //*  

"The fifth powers (*sama-pañcāhati*, a number multiplied by itself five times) of the odd numbers from one, each plus four times its root; divide sixteen times the diameter by them separately; from the sum of the odd-place results take away the sum of the even-place ones: that is the circumference for the chosen diameter." So `π = 16/(1⁵+4) − 16/(3⁵+12) + 16/(5⁵+20) − ⋯`.

Why `p⁵ + 4p`? With `p = 2n + 1` it factors as `p · (4n² + 1) · (4(n+1)² + 1)`. Those are exactly the divisors of `F₂` at `n` and at `n + 1`. One term of this series is the change in the `F₂`-corrected sum from `n` terms to `n + 1`. So after `N` terms the series *is* the corrected sum (`fast_eq`), and it inherits the `F₂` error bound: within `1/(4N⁴)` of π (`fast_bound`). For ten terms the guarantee is `2.5 × 10⁻⁵`; the actual error is `2.4 × 10⁻⁶`.

The second is introduced with *atha kevalāyā eva dvighna-viṣama-saṅkhyāyāḥ saṃskāra-hāratve kalpite kācit kriyā*, "now a procedure, when a plain doubled number is taken as the correction's divisor":

> व्यासाद् वारिधिनिहतात् पृथगाप्तं त्र्याद्ययुग्विमूलघनैः ।  
> त्रिघ्नव्यासे स्वमृणं क्रमशः कृत्वापि परिधिरानेयः ॥  
>
> *vyāsād vāridhi-nihatāt pṛthag āptaṃ tryādy-ayug-vimūla-ghanaiḥ /*  
> *tri-ghna-vyāse svam ṛṇaṃ kramaśaḥ kṛtvāpi paridhir āneyaḥ //*  

"From four times the diameter, divided separately by the cubes of the odd numbers from three, each less its root (*vimūla-ghana*): making these positive and negative in turn, on three times the diameter, the circumference is found too." So `π = 3 + 4/(3³−3) − 4/(5³−5) + ⋯`, the series usually credited to Nīlakaṇṭha.

Here `p³ − p = (p−1)p(p+1)`, and the same telescoping gives the plainest correction, `F₁ = 1/(4n)`. After `N` terms the series is the `F₁`-corrected sum over `N + 1` terms (`nila_eq`). It is within `1/(4(N+1)²)` of π (`nila_bound`) and tends to it (`nila_tendsto`). It starts at 3 because the `F₁`-corrected sum after one term is `4 · (1 − 1/4) = 3`.

The third, *atha yady ante viṣama-saṅkhyāptasya dalaṃ saṃskriyate*, "if at the end half of the last quotient is applied", is the half-last-term rule. It begins at `2d` and adds `±4d/(k² − 1)` for the even `k` from two. After `n` terms it is the average of Mādhava's sums over `n` and `n + 1` terms (`half_eq`), which is the same as stopping and adding half of the next term. The verse:

> द्व्यादियुजां कृतयो वा व्येका हाराद् द्विनिघ्नविष्कम्भे ।  
> धनमृणमन्तेऽन्त्योर्ध्वगतौजकृतिर्द्विसहिता हरस्यार्धम् ॥  
>
> *dvy-ādi-yujāṃ kṛtayo vā vy-ekā hārād dvi-nighna-viṣkambhe /*  
> *dhanam ṛṇam ante 'ntyordhva-gataujakṛtir dvi-sahitā harasyārdham //*  

| word | meaning |
|---|---|
| *dvy-ādi-yujāṃ kṛtayo vy-ekāḥ* | the squares of the even numbers from two, less one |
| *hārāt* | (are) the divisors; from them, (the quotients) |
| *dvi-nighna-viṣkambhe* | on twice the diameter (the starting value, as *tri-ghna-vyāse* is in the series above) |
| *dhanam ṛṇam* | positive, negative, in turn |
| *ante 'ntyordhva-gataujakṛtiḥ* | at the end, the square of the odd number above the last |
| *dvi-sahitā harasyārdham* | plus two, is half the divisor |

Stopping at the even number `2n`, the end term is `4d/(2((2n+1)² + 2))`, with the sign continuing the alternation. In Lean this too is a corrected sum, with the hidden correction `FH k = (2k² − 3k + 2)/((2k − 1)(4k² − 4k + 3))` (`halfC_eq`). Its mismatch is exactly `−12/((4k² − 1)(16k⁴ + 8k² + 9))`. Four times the sum is within `1/(n+1)⁵` of π (`halfC_bound`); in practice the error is about `1/(10n⁶)`, as good as `F₃`.

The last verse is an alternative, *athavā* ("or else"):

> द्व्यादेश्चतुरादेर्वा चतुरधिकानां निरेकवर्गाश्चेत् ।  
> हारः कुञ्जरगुणितो विष्कम्भः स्वमतिकल्पितो भाज्यः ।  
> फलयुतिरेकत्र वृतिर्भाज्यदलं फलविहीनमन्यत्र ॥  
>
> *dvy-ādeś catur-āder vā catur-adhikānāṃ nireka-vargāś cet /*  
> *hāraḥ kuñjara-guṇito viṣkambhaḥ sva-mati-kalpito bhājyaḥ /*  
> *phala-yutir ekatra vṛtir bhājya-dalaṃ phala-vihīnam anyatra //*  

"If the divisors are the squares, less one, of the numbers going up by four, from two or from four, then the dividend is the diameter of one's choice times the elephant (*kuñjara*, 8; the elephants of the eight quarters). In the first case the sum of the results is the circumference; in the other, half the dividend less the results." So `π = 8/(2²−1) + 8/(6²−1) + 8/(10²−1) + ⋯` and `π = 4 − 8/(4²−1) − 8/(8²−1) − ⋯`. Each term is a pair of consecutive terms of Mādhava's series added together, `1/(4j+1) − 1/(4j+3) = 2/((4j+2)² − 1)`. So these series have no signs to alternate. After `N` terms they are Mādhava's sums over `2N` and `2N + 1` terms (`kunjaraA_eq`, `kunjaraB_eq`), and they tend to π (`kunjaraA_tendsto`, `kunjaraB_tendsto`). They are no faster; the gain is that every term is added (or every term subtracted).

So the "faster" series of the *Kriyākramakarī* are not separate discoveries. They are the end corrections, telescoped. That is also how the *Yuktibhāṣā* derives them.

Mādhava's end corrections are proved in [§5½](#s5b).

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

**The arc, by the half-chord.** The bit of arc over the tangent from `a` to `b` is `θ = arctan b − arctan a`. As in the *Yuktibhāṣā*, Lean bounds it by its half-chord. With `k_x = √(1 + x²)`, the subtraction formulas give the half-chord `sin θ = (b − a)/(k_a k_b)`, which is the text's similar triangles, and the tangent `tan θ = (b − a)/(1 + ab)`. The arc lies between them, `sin θ ≤ θ ≤ tan θ`. Since `k_a ≤ k_b` and `a² ≤ ab`, that pins the bit between `(b − a)/(1 + b²)` and `(b − a)/(1 + a²)`:

```lean
theorem sin_arc_bit (a b : ℝ) :
    sin (arctan b - arctan a) = (b - a) / (√(1 + a ^ 2) * √(1 + b ^ 2))

theorem arctan_sub_bounds {a b : ℝ} (ha : 0 ≤ a) (hab : a ≤ b) :
    (b - a) * (1 / (1 + b ^ 2)) ≤ arctan b - arctan a ∧
      arctan b - arctan a ≤ (b - a) * (1 / (1 + a ^ 2))

theorem arc_split (n : ℕ) (hn : 0 < n) :
    ∑ i ∈ range n, (arctan (((i : ℝ) + 1) / n) - arctan ((i : ℝ) / n)) = π / 4

theorem R_bounds (n : ℕ) (hn : 0 < n) : R n - 1 / (2 * n) ≤ π / 4 ∧ π / 4 ≤ R n
```

An earlier version proved these bounds with the mean value theorem for arctan. Lean now follows the text: no derivative is invoked anywhere in the proof.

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

**What the proof uses from Mathlib:** the real numbers, finite sums, `arctan` with `arctan 1 = π/4`, the subtraction formulas, `sin θ ≤ θ ≤ tan θ`, and limits of `c/n`. It does not use integrals, power series, Abel's theorem, or Mathlib's own proof of the series.

[↑ Contents](#contents)

## 5½. The end corrections {#s5b}

The series converges slowly: stopping after `n` terms leaves an error of up to `1/(2n+1)`, so ten correct digits would need billions of terms. Mādhava's remedy, the end correction (*antya-saṃskāra*), is to stop after `n` terms and add one more cleverly chosen term instead of the rest. Three such corrections are known, each better than the last:

```text
F₁(n) = 1/(4n)        F₂(n) = n/(4n² + 1)        F₃(n) = (n² + 1)/(4n³ + 5n)
```

added with the sign opposite to the last term kept: `π/4 ≈ L n + (−1)ⁿ F(n)`.

The *Kriyākramakarī* verses of [§3](#s3) state `F₂` and `F₃` (as do the *Yuktidīpikā*, 2.271–274 and 2.295–296). `F₁`, the plain "a quarter of the even number", is not stated as a rule of its own. It is the natural first guess, and modern accounts include it; see [arXiv:2405.11134](https://arxiv.org/abs/2405.11134). It is kept here because it shows the pattern most simply.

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

The video also suggests how the corrections were found: by comparing partial sums with good approximations of π such as 355/113. The texts do not say how they were found, so that is a reconstruction. The value was certainly at hand, though. Just before quoting Mādhava's 11-digit value, the *Kriyākramakarī* (p. 377) quotes a variant reading of *Līlāvatī* 199, *vyāse śareṣv-agni-hate vibhakte rāmendu-rūpaiḥ paridhiḥ su-sūkṣmaḥ*: "the diameter times arrow-arrow-fire (5, 5, 3, read from the right: 355), divided by Rāma-moon-form (3, 1, 1: 113), is the very accurate circumference." It adds that this reading is the one favoured by *yukti-vid*, those who know the rationale.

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

## 6½. The sine and cosine series, by Stillwell's argument {#s6b}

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

**The cosine series.** The same argument gives Mādhava's cosine series,

```text
cos x = 1 − x²/2! + x⁴/4! − x⁶/6! + ⋯
```

by taking the real part of de Moivre's formula instead of the imaginary part. The sign pattern becomes `c_j = 1, 0, −1, 0, 1, …`, so only even powers of the sine appear. The three limits and the bound `|x|^j/j!` are the same, since `|c_j| ≤ 1` just as `|s_j| ≤ 1`, so Tannery's theorem applies unchanged ([`Madhava/Cosine.lean`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/madhava/Madhava/Cosine.lean)):

```lean
theorem cos_nat_mul (n : ℕ) (θ : ℝ) :
    cos (n * θ) = ∑ j ∈ range (n + 1), (n.choose j : ℝ) * cgn j * sin θ ^ j * cos θ ^ (n - j)

theorem madhava_cos (x : ℝ) :
    cos x = ∑' k : ℕ, (-1) ^ k * x ^ (2 * k) / ↑(2 * k)!
```

This is word for word Mathlib's `Real.cos_eq_tsum`, again proved without Mathlib's power-series definition.

**Between the table entries.** A sine table gives values only at multiples of its step; Mādhava's has 24 entries in a quadrant, a step of 3°45′. For an arc between two entries, the Kerala texts correct the nearest tabulated sine with the cosine and a second-order term (Plofker, ch. 7):

```text
sin(x + h) ≈ sin x + h cos x − (h²/2) sin x
cos(x + h) ≈ cos x − h sin x − (h²/2) cos x
```

These are the first three terms of what is now Taylor's series. The addition formula splits the error into `sin x · (cos h − (1 − h²/2))` and `cos x · (sin h − h)`, and the usual bounds on `cos h` and `sin h` near 0 bound both. Lean proves an error of at most `|h|³/4` ([`Madhava/Interpolation.lean`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/madhava/Madhava/Interpolation.lean)). Within half a step of an entry, that is below `10⁻⁵` of the radius:

```lean
theorem sin_interp (x h : ℝ) (hh : |h| ≤ 1) :
    |sin (x + h) - (sin x + h * cos x - h ^ 2 / 2 * sin x)| ≤ |h| ^ 3 / 4
theorem cos_interp (x h : ℝ) (hh : |h| ≤ 1) :
    |cos (x + h) - (cos x - h * sin x - h ^ 2 / 2 * cos x)| ≤ |h| ^ 3 / 4
theorem sin_interp_table (x h : ℝ) (hh : |h| ≤ π / 96) :
    |sin (x + h) - (sin x + h * cos x - h ^ 2 / 2 * sin x)| < 1 / 10 ^ 5
```

With the traditional radius of 3438 minutes of arc, `10⁻⁵` of the radius is about two seconds of arc. Unlike the series above, these bounds use Mathlib's estimates for `sin` and `cos` near 0.

**The *Yuktibhāṣā*'s own route.** The *Yuktibhāṣā* derives the sine series differently, and closer to its proof for π: it divides the *arc*, not the angle, and uses repeated sums instead of de Moivre's formula. Divide the arc into `m` equal bits of size `h`, and let `B_i = sin(i h)` be the sines at the division points. The key observation is that the second differences of the sines are proportional to the sines themselves, the factor being the square of the chord of one bit:

```text
B_(i+1) − 2 B_i + B_(i−1) = −c · B_i,     c = (2 sin(h/2))²
```

Summing this twice from `B_0 = 0` says that the sine is the arc minus a repeated sum (*saṅkalita*) of sines:

```text
B_m = m · sin h − c · Σ_(j<m) Σ_(i≤j) B_i
```

The text substitutes this into itself again and again. Each pass adds one more double sum, so the coefficients are repeated sums of repeated sums of `1, 2, 3, …`: the triangular numbers summed, then those sums summed twice more, and so on. They turn out to be binomial coefficients, `C(m + k, 2k + 1)`, and after `m` passes the substitution stops, leaving an exact formula:

```text
sin(m h) = sin h · Σ_k (−c)^k · C(m + k, 2k + 1)
```

Now let the bits shrink, with `h = x/m`. The leading term of the repeated sums is `m^(2k+1)/(2k+1)!`, the same fact as the power sums of [§4](#s4); `m · sin h → x` and `m² c → x²`. So the `k`-th term tends to `(−1)^k x^(2k+1)/(2k+1)!`. Tannery's theorem again passes the limit through the sum, with every term bounded by `(2|x|)^(2k+1)/(2k+1)!`. In Lean ([`Madhava/Yukti.lean`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/madhava/Madhava/Yukti.lean)):

```lean
theorem sin_sank (h : ℝ) (m : ℕ) :
    sin ((m : ℝ) * h) = m * sin h - (2 * sin (h / 2)) ^ 2 *
      ∑ j ∈ range m, ∑ i ∈ range (j + 1), sin ((i : ℝ) * h)

def sank (m k : ℕ) : ℕ := (m + k).choose (2 * k + 1)
theorem sank_succ (m k : ℕ) :
    sank m (k + 1) = ∑ j ∈ range m, ∑ i ∈ range (j + 1), sank i k

theorem sin_eq_Q (h : ℝ) (N : ℕ) : ∀ m : ℕ, m ≤ N →
    sin ((m : ℝ) * h) = sin h * Q N ((2 * sin (h / 2)) ^ 2) m

theorem yukti_sine (x : ℝ) :
    sin x = ∑' k : ℕ, (-1) ^ k * x ^ (2 * k + 1) / ((2 * k + 1)! : ℝ)
```

This is a second, independent proof of the sine series. It uses no de Moivre, only the addition formula, repeated sums and one limit. The *Yuktibhāṣā* keeps only the leading term of each repeated sum and argues that the rest vanishes as the bits shrink. Lean keeps the exact binomial coefficients, so the dropped terms are accounted for by the limit and the bound. **The cosine, as a difference of sines.** The cosines come from the sines: the sines two steps apart differ by twice the cosine between them times the sine of one step,

```text
sin((m+2)h) − sin(m h) = 2 cos((m+1)h) · sin h
```

Subtracting two exact sine formulas therefore gives an exact cosine formula. Its coefficients are the differences of the sine coefficients, which by Pascal's rule are sums of two binomial coefficients, `C(m+k+1, 2k) + C(m+k, 2k)`. Each has leading term `m^(2k)/(2k)!`, and the same limit gives the cosine series a second time:

```lean
def cco (m k : ℕ) : ℕ := (m + (k + 1)).choose (2 * k) + (m + k).choose (2 * k)
theorem sank_add_two (m k : ℕ) : sank (m + 2) k = sank m k + cco m k

theorem cos_eq_cco (h : ℝ) (hs : sin h ≠ 0) (m : ℕ) :
    2 * cos (((m : ℝ) + 1) * h) =
      ∑ k ∈ range (m + 2), (-(2 * sin (h / 2)) ^ 2) ^ k * (cco m k : ℝ)

theorem yukti_cos (x : ℝ) : cos x = ∑' k : ℕ, (-1) ^ k * x ^ (2 * k) / ((2 * k)! : ℝ)
```

Dividing by `sin h` needs `sin h ≠ 0`, which holds once the bits are small (and `x = 0` is checked directly).

[↑ Contents](#contents)

## 7. Eleven decimal places {#s7}

The *Kriyākramakarī* also quotes Mādhava's value: for a diameter of nine *nikharva* (`9 × 10¹¹`), the circumference is `2,827,433,388,233`. That is `π ≈ 3.14159265359…`. Mathlib's 20-digit bounds on π settle the usual claim about it:

```lean
theorem madhavaPi_eleven_places : |π - madhavaPi| < 1 / (2 * 10 ^ 11)
theorem madhavaPi_not_twelve : 1 / 10 ^ 12 < |π - madhavaPi|
```

Correct to eleven decimal places, and not to twelve.

**The verse (p. 377).** *Mādhavācāryaḥ punar ato 'py āsannatamāṃ paridhi-saṅkhyām uktavān*, "Mādhavācārya gave a circumference closer still":

> विबुधनेत्रगजाहिहुताशनत्रिगुणवेदभवारणबाहवः ।  
> नवनिखर्वमिते वृतिविस्तरे परिधिमानमिदं जगदुर्बुधाः ॥  
>
> *vibudha-netra-gajāhi-hutāśana-tri-guṇa-veda-bha-vāraṇa-bāhavaḥ /*  
> *nava-nikharva-mite vṛti-vistare paridhi-mānam idaṃ jagadur budhāḥ //*  

"When the diameter of a circle measures nine *nikharva*, the wise have called this the measure of the circumference." The second line is plain; the first is the number, in word-numerals (*bhūtasaṅkhyā*). Each word stands for a number by a familiar count:

| word | | value |
|---|---|---|
| *vibudha* | the gods | 33 |
| *netra* | eyes | 2 |
| *gaja* | elephants (of the quarters) | 8 |
| *ahi* | serpents | 8 |
| *hutāśana* | fires | 3 |
| *tri* | three | 3 |
| *guṇa* | qualities | 3 |
| *veda* | Vedas | 4 |
| *bha* | lunar mansions | 27 |
| *vāraṇa* | elephants | 8 |
| *bāhu* | arms | 2 |

The words run from the units place up (*aṅkānāṃ vāmato gatiḥ*, "numerals go to the left"), so the number is read backwards: 2 8 27 4 3 3 3 8 8 2 33, that is `2,827,433,388,233`. Lean checks the decoding, and that it gives `madhavaPi`:

```lean
def bhuta : List ℕ → ℕ
  | [] => 0
  | w :: ws => w + 10 ^ (Nat.toDigits 10 w).length * bhuta ws

theorem madhava_words :
    bhuta [33, 2, 8, 8, 3, 3, 3, 4, 27, 8, 2] = 2827433388233 := by decide

theorem madhavaPi_words :
    madhavaPi = (bhuta [33, 2, 8, 8, 3, 3, 3, 4, 27, 8, 2] : ℝ) / (9 * 10 ^ 11)
```

The same page has two other values, so the commentary itself ranks three:

| value | source on p. 377 | error | Lean |
|---|---|---|---|
| 355/113 | *śareṣv-agni* / *rāmendu-rūpa*, a variant of *Līlāvatī* 199 | 2.7 × 10⁻⁷ | `pi_355` |
| 104348/33215 | *nāga-veda-vahny-abdhi-khendu* / *tithy-aśvi-vibudha*, "others" | 3.3 × 10⁻¹⁰ | `pi_104348` |
| 2827433388233/(9 × 10¹¹) | Mādhava | 2.4 × 10⁻¹² | `madhavaPi_eleven_places` |

The commentary lists Mādhava's value before the 104348/33215 verse, which it introduces as *sūkṣmatamam*, "finest". In fact Mādhava's value is the more accurate one.

[↑ Contents](#contents)

## 7½. The arc for any tangent, the √12 series, and the arc from its sine {#s7b}

The series for π/4 is one case of a rule for any arc. If the tangent of an arc is `x`, the arc is

```text
arctan x = x − x³/3 + x⁵/5 − x⁷/7 + ⋯     (|x| ≤ 1)
```

the series now called the Mādhava–Gregory series. The *Kriyākramakarī* quotes it a few pages after the π series, introduced with *atha anenaiva nyāyena iṣṭajyāyāḥ cāpānayanam api śakyam*: "now, by this same reasoning, the arc of a desired sine can also be found." Here the commentary does not repeat Mādhava's name; the verses carry on from his series, and modern historians (Roy; Plofker) credit them to him.

**The arc from its sine (pp. 385–386).**

> इष्टज्यात्रिज्ययोर्घातात् कोट्याप्तं प्रथमं फलम् ।  
> ज्यावर्गं गुणकं कृत्वा कोटिवर्गं च हारकम् ॥ १ ॥  
> प्रथमादिफलेभ्योऽथ नेया फलततिर्मुहुः ।  
> एकत्र्याद्योजसंख्याभिर्भक्तेष्वेतेष्वनुक्रमात् ॥ २ ॥  
> ओजानां संयुतेस्त्यक्त्वा युग्मयोगं धनुर्भवेत् ।  
> दोःकोट्योरल्पमेवेष्टं कल्पनीयमिह स्मृतम् ॥ ३ ॥  
> लब्धीनामवसानं स्यात् नान्यथापि मुहुर्मुहुः ॥ ४ ॥  
>
> *iṣṭa-jyā-tri-jyayor ghātāt koṭy-āptaṃ prathamaṃ phalam /*  
> *jyā-vargaṃ guṇakaṃ kṛtvā koṭi-vargaṃ ca hārakam // 1 //*  
> *prathamādi-phalebhyo 'tha neyā phala-tatir muhuḥ /*  
> *eka-try-ādy-oja-saṅkhyābhir bhakteṣv eteṣv anukramāt // 2 //*  
> *ojānāṃ saṃyutes tyaktvā yugma-yogaṃ dhanur bhavet /*  
> *doḥ-koṭyor alpam eveṣṭaṃ kalpanīyam iha smṛtam // 3 //*  
> *labdhīnām avasānaṃ syāt nānyathāpi muhur muhuḥ // 4 //*  

| words | meaning |
|---|---|
| *iṣṭa-jyā-tri-jyayor ghātāt koṭy-āptaṃ prathamaṃ phalam* | the desired sine times the radius, divided by the cosine (*koṭi*), is the first result |
| *jyā-vargaṃ guṇakaṃ kṛtvā koṭi-vargaṃ ca hārakam* | making the square of the sine the multiplier and the square of the cosine the divisor |
| *prathamādi-phalebhyo 'tha neyā phala-tatir muhuḥ* | from the first result on, the chain of results is to be found again and again |
| *eka-try-ādy-oja-saṅkhyābhir bhakteṣv eteṣv anukramāt* | these being divided in order by the odd numbers one, three, and so on |
| *ojānāṃ saṃyutes tyaktvā yugma-yogaṃ dhanur bhavet* | the sum of the even-placed ones taken from the sum of the odd-placed ones is the arc |
| *doḥ-koṭyor alpam eveṣṭaṃ kalpanīyam iha smṛtam* | here the smaller of the sine and the cosine is to be taken as the desired one |
| *labdhīnām avasānaṃ syāt nānyathāpi muhur muhuḥ* | (only so) do the results come to an end; not otherwise, however often (one goes on) |

With radius 1, sine `s` and cosine `c`, the results are `s/c`, then `(s/c)·(s²/c²)`, and so on, divided by 1, 3, 5, …, with alternating signs: the arc is `t − t³/3 + t⁵/5 − ⋯` with `t = s/c`, the tangent. Verses 3 and 4 add the condition for convergence: use the smaller of sine and cosine as the "desired" one, since otherwise the results never die away. This is exactly the condition `|t| ≤ 1` of the Lean theorem below, and the rule to use the complementary arc beyond 45° ([the arc from its sine](#arc-from-sine)).

**The √12 series (p. 386).** The next verse is introduced with *uktanyāyenaiva prakārāntareṇāpi paridhir ānetuṃ śakyaḥ*, "by the same reasoning the circumference can be found another way too":

> व्यासवर्गाद् रविहतात् पदं स्यात् प्रथमं फलम् ।  
> तदादितस्त्रिसंख्याप्तं फलं स्यादुत्तरोत्तरम् ॥  
> रूपाद्ययुग्मसंख्याभिर्हृतेष्वेषु यथाक्रमम् ।  
> विषमाणां युतेस्त्यक्त्वा समा हि परिधिर्भवेत् ॥  
>
> *vyāsa-vargād ravi-hatāt padaṃ syāt prathamaṃ phalam /*  
> *tad-āditas tri-saṅkhyāptaṃ phalaṃ syād uttarottaram //*  
> *rūpādy-ayugma-saṅkhyābhir hṛteṣv eṣu yathākramam /*  
> *viṣamāṇāṃ yutes tyaktvā samā hi paridhir bhavet //*  

| words | meaning |
|---|---|
| *vyāsa-vargād ravi-hatāt padaṃ syāt prathamaṃ phalam* | the square root of the square of the diameter times the sun (*ravi*, a word-numeral for 12, the twelve Ādityas) is the first result |
| *tad-āditas tri-saṅkhyāptaṃ phalaṃ syād uttarottaram* | from it, each following result is the one before divided by three |
| *rūpādy-ayugma-saṅkhyābhir hṛteṣv eṣu yathākramam* | these being divided in order by the odd numbers beginning with one |
| *viṣamāṇāṃ yutes tyaktvā samā hi paridhir bhavet* | the even-placed ones taken from the sum of the odd-placed ones: that is the circumference |

So the circumference of a circle of diameter `d` is `√(12d²) · (1 − 1/(3·3) + 1/(5·3²) − ⋯)`: with `d = 1`, the √12 series for π below. Sarma notes two manuscript variants on these pages: *muhuḥ kṛte* for *muhur muhuḥ* in verse 4, and *samānī* or *samāni* for *samā hi*. Neither changes the mathematics.

**The proof is the one of [§4](#s4), on a different segment.** Divide the tangent from 0 to `x` into `n` parts, instead of the tangent from 0 to 1. Each bit now has width `x/n`, so the `p`-th power sum comes with a factor `x^(2p+1)`, and its leading term `1/(2p+1)` turns into the term `x^(2p+1)/(2p+1)` of the series. The power sums, the geometric series and its remainder are used exactly as before. In Lean ([`Madhava/Arctan.lean`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/madhava/Madhava/Arctan.lean)), `T x N` is the partial sum with `N` terms:

```lean
noncomputable def T (x : ℝ) (N : ℕ) : ℝ :=
  ∑ p ∈ range N, (-1 : ℝ) ^ p * x ^ (2 * p + 1) / (2 * p + 1)

theorem T_one (N : ℕ) : T 1 N = L N
theorem madhava_arctan_bound (x : ℝ) (N : ℕ) :
    |arctan x - T x N| ≤ |x| ^ (2 * N + 1) / (2 * N + 1)
theorem madhava_arctan (x : ℝ) (hx : |x| ≤ 1) :
    Tendsto (fun N => T x N) atTop (𝓝 (arctan x))
```

The error after `N` terms is at most the first term left out. That bound holds for every `x`, even where the series diverges; it only shrinks to zero when `|x| ≤ 1`. Negative `x` comes from positive `x`, since both sides are odd.

**The √12 series.** The arc whose tangent is `1/√3` is a twelfth of the circle, π/6. Six times the series at `x = 1/√3` is, after taking out `6/√3 = √12`,

```text
π = √12 · (1 − 1/(3·3) + 1/(5·3²) − 1/(7·3³) + ⋯)
```

```lean
theorem arctan_inv_sqrt3 : arctan (1 / √3) = π / 6
noncomputable def M12 (N : ℕ) : ℝ := ∑ p ∈ range N, (-1 : ℝ) ^ p / ((2 * p + 1) * 3 ^ p)
theorem T_sqrt3 (N : ℕ) : 6 * T (1 / √3) N = √12 * M12 N
theorem pi_near_M12 (N : ℕ) : |π - √12 * M12 N| ≤ √12 / ((2 * N + 1) * 3 ^ N)
theorem madhava_sqrt12 : Tendsto (fun N => √12 * M12 N) atTop (𝓝 π)
```

Each term is about a third of the one before, so each term adds about half a decimal place. Ten terms give π to five decimals and twenty give ten, where ten terms of `1 − 1/3 + 1/5 − ⋯` do not get even the first decimal right.

**Enough for eleven places.** The error bound after 23 terms is below `8 × 10⁻¹³`. That is close enough to check Mādhava's value of [§7](#s7) from the series alone, using nothing about π except this series and bounds on `√12` checked by squaring:

```lean
theorem pi_near_M12_23 : |π - √12 * M12 23| < 8 / 10 ^ 13
theorem madhavaPi_by_series : |π - madhavaPi| < 1 / (2 * 10 ^ 11)
```

With 22 terms the bound is about `2.5 × 10⁻¹²`, too wide for this check. Whether Mādhava computed his value this way, or with the corrected series of [§5½](#s5b), the texts do not say. Both routes are within reach of hand computation: 23 terms here, or 61 terms with the correction `F₃`.

<a id="arc-from-sine"></a>**The arc from its sine.** As the verses above show, the *Kriyākramakarī* states the arctangent rule with the sine and cosine of the arc rather than its tangent. With radius 1 and sine `s`, the cosine is `√(1 − s²)`, so the rule computes the arc from its sine, `arcsin s`, as the arctangent series at `t = s/√(1 − s²)`. The series converges when `t ≤ 1`, that is, when the sine is at most the cosine: arcs up to an eighth of the circle. For a larger arc, verse 3's instruction to take the smaller of the two means applying the rule to the complementary arc, with sine and cosine exchanged. In Lean ([`Madhava/Arcsin.lean`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/madhava/Madhava/Arcsin.lean)):

```lean
noncomputable def tanOf (s : ℝ) : ℝ := s / √(1 - s ^ 2)
theorem madhava_arcsin_bound (s : ℝ) (h : s ^ 2 ≤ 1 / 2) (N : ℕ) :
    |arcsin s - T (tanOf s) N| ≤ |tanOf s| ^ (2 * N + 1) / (2 * N + 1)
theorem madhava_arcsin (s : ℝ) (h : s ^ 2 ≤ 1 / 2) :
    Tendsto (fun N => T (tanOf s) N) atTop (𝓝 (arcsin s))
theorem madhava_arcsin_swap (s : ℝ) (h0 : 0 < s) (h : 1 / 2 ≤ s ^ 2) :
    Tendsto (fun N => π / 2 - T (cotOf s) N) atTop (𝓝 (arcsin s))
theorem tanOf_half : tanOf (1 / 2) = 1 / √3
```

The last line closes a loop: the arc whose sine is 1/2 is a twelfth of the circle, its tangent is `1/√3`, and the rule there is the √12 series above.

[↑ Contents](#contents)

## 8. Next {#s8}

- Nothing pending for Mādhava's mathematics. The verses and results of this entry are all read from the scan and checked in Lean.

[↑ Contents](#contents)

## Tool and computational resource disclosure {#tool-and-computational-resource-disclosure}

Claude Opus 5.5 (Anthropic), used through Claude Code, was used extensively to write the Lean development and to draft and revise this page, at the author's direction; the commits record this. Lean checks the proofs. The readings of the verses and the prose are interpretation, which Lean does not check. The author takes responsibility for the content. This statement follows the [Leiden Declaration](https://arxiv.org/abs/2609.35334) and Tao's [Mathematics in the age of AI](https://arxiv.org/abs/2608.16753): say openly which tools were used and for what, and keep credit and responsibility with humans. The AI system is therefore acknowledged here rather than listed as an author.

[↑ Contents](#contents)

## References {#references}

- Vishwas Srinivasan, [Read the Verse: Mādhava's Series for π, by Mādhava's Route](madhava-paper.pdf) (PDF; [LaTeX source](https://github.com/vwulf/ettuge/tree/master/src/main/tex/madhava-paper)): this entry as a paper
- John Stillwell, *The Story of Proof: Logic and the History of Mathematics*, Princeton University Press, 2022: §6.2 (power series for circular functions, pp. 115–117), §6.6 (power sums, pp. 128–130), §6.8 (rediscovery of the series for π, p. 138)
- Harikrishna VJ, Vittal Rao, Srikrishna Bhat, *Madhava's Pi-Series in the Modern Context*, [arXiv:2602.14484](https://arxiv.org/abs/2602.14484) (2026): the *Yuktibhāṣā* proof in modern notation
- Kim Plofker, *Mathematics in India*, Princeton University Press, 2009, pp. 235–246 (Stillwell's reference for the details)
- K. V. Sarma (ed.), *Līlāvatī of Bhāskarācārya with the Kriyākramakarī of Śaṅkara and Nārāyaṇa*, Vishveshvaranand Vedic Research Institute, Hoshiarpur, 1975, pp. 377–390 ([scan, Internet Archive](https://archive.org/details/zNEE_lilavati-of-bhaskaracharya-with-kriya-karmakari-of-shankar-and-narayan-by-k.-v.-)): the verses of §3, §7 and §7½
- [arXiv:2405.11134](https://arxiv.org/abs/2405.11134): which corrections the texts state, with the *Yuktidīpikā* verse numbers
- Ranjan Roy, *Series and Products in the Development of Mathematics*, vol. 1, 2nd ed., Cambridge University Press, 2021, ch. 1: which series the *Kriyākramakarī* attributes to Mādhava, including the arctangent series and the √12 series
- K. V. Sarma (ed. and tr.), *Gaṇita-Yukti-Bhāṣā* of Jyeṣṭhadeva, Hindustan Book Agency / Springer, 2008
- [Kriyakramakari](https://en.wikipedia.org/wiki/Kriyakramakari) and [Madhava series](https://en.wikipedia.org/wiki/Madhava_series), Wikipedia
- J. M. Borwein, P. B. Borwein, K. Dilcher, "Pi, Euler numbers, and asymptotic expansions", *American Mathematical Monthly* 96 (1989): the expansion behind Powell's paradox
- Mathologer, *Powell's Pi Paradox: the genius 14th century Indian solution* (YouTube)
- *Sangamagrama Madhava*, episode 4 of *SAGA with Manu S Pillai*, with Litty Chacko: the recovered manuscripts and the Irinjalakuda identification
- [Read the Verse: Piṅgala](pingala-read-the-verse.md) and [Virahāṅka](virahanka-matra-meru.md): the earlier entries
