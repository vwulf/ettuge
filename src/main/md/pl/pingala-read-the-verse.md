# Read the Verse: Piṅgala's Algorithms, from Sūtra to Lean Proof

*Started Dec 1, 2026 · Vishwas*

> The Lean code lives in the repo as a Lake project, [`src/main/lean/pingala`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/pingala) (Lean 4.36.0, core Lean only, no Mathlib); CI builds it on every change and fails if any proof or `#guard` fails; all of it checked Dec 1, 2026. The main theorems use only Lean's standard axioms (`propext`, `Quot.sound`, and `Classical.choice` for the meru count, via `simp`). The Haskell snippets are sketches and have not been compiled. Every sūtra's text and number below was checked Dec 2, 2026 against the Calcutta edition with Halāyudha's commentary ([archive.org scan](https://archive.org/details/ChhandaSutra-Pingala/page/n194/mode/2up), printed pp. 178–188); where that edition reads differently, the section says so. Its companion, [Read the Verse: Piṅgala, compiled](https://vwulf.github.io/ettuge/FP/pingala-literate/), goes from each sūtra to running code to theorem as literate Lean, with Lean's own output at each step. The paper version, [Read the Verse: Piṅgala's Algorithms on Syllable Patterns and Virahāṅka's *mātrā-meru*](pingala-paper.pdf) (PDF, 8 pages), gives every theorem and proof as mathematics, each linked to its Lean declaration.
>
> **Listen:** [Combinatorics of Pingala's tradition](https://open.spotify.com/episode/1g2oMHZEQtY8bsD5ld5zMN), an audio discussion of this entry and the next (20 min, *Shannon speaks* on Spotify).
>
> **ಕನ್ನಡದಲ್ಲಿ:** [ಪಿಂಗಳನ ಸೇರಿಕೆಯರಿಮೆ](https://open.spotify.com/episode/7zE1xyLcmw5Tn44vJ6Cpwx), a separate Ellara Kannada episode on Piṅgala and Virahāṅka (25 min, voiced with EleTts from [pingala.kn.txt](https://github.com/vwulf/ettuge/blob/master/src/main/podcasts/pingala/pingala.kn.txt)). Words coined for it: [Podcast Scripts](../kannaDa/wordcoining/podcasts).

<!-- section-index:begin -->
## Contents {#contents}

- [Summary](#summary)
- [1. Why read the verse](#s1)
- [2. Piṅgala and the problem he was solving](#s2)
- [3. naṣṭa: from a row number to a pattern](#s3)
- [4. uddiṣṭa: from a pattern to its row number](#s4)
- [5. prastāra: the whole table, recursively and iteratively](#s5)
- [6. saṅkhyā and adhvayoga: counting with a stack](#s6)
- [7. meru: the triangle](#s7)
- [8. ya-mā-tā-rā-ja-bhā-na-sa-la-gā](#s8)
- [9. The recursion schemes, all in one table](#s9)
- [10. And Fibonacci?](#s10)
- [11. Next in the series](#s11)
- [Tool and computational resource disclosure](#tool-and-computational-resource-disclosure)
- [References](#references)

*Every heading links to itself: hover (or tap the link icon) and copy the link to share a section.*
<!-- section-index:end -->

## Summary {#summary}

Chapter 8 of Piṅgala's *Chandaḥśāstra*, a treatise on Sanskrit metre from the last few centuries BCE, contains six procedures on patterns of heavy and light syllables. Read with modern eyes, they are binary numbers counted from 1, conversion both ways between a number and its bits, exponentiation by squaring with an explicit stack, a geometric sum, and the binomial coefficients. This page takes each procedure from the sūtra, to the algorithm the sūtra describes, to code, to a theorem proved in Lean. Each "same as" claim is a theorem in `src/main/lean/pingala`; the page quotes the statements and links the proofs.

The reading of the sūtras follows Amba Kulkarni's lecture *Recursion and Combinatorial Mathematics in Chandaśāstra* (University of Hyderabad; given at the Institute for Advanced Study, Paris). Her thesis is that Piṅgala's algorithms are recursive and use an implicit stack, while Kedārabhaṭṭa's later *Vṛttaratnākara* gives iterative versions of the same procedures. Lean lets us state that thesis exactly and prove it: the two give the same answers.

[↑ Contents](#contents)

## 1. Why read the verse {#s1}

Much of what is written about the history of Indian mathematics talks about its importance and says little about the mathematics. Credit gets argued over without anyone reading the source: Western accounts often undercredit or leave out the original texts, partly because reading a sūtra takes work, and popular Indian accounts often claim more than the text says. Both are fixed the same way: put the verse on the page, say what each word does, turn it into an algorithm, and check the algorithm.

This series does that, one text at a time. Each entry follows the same pipeline:

```text
verse  →  words and meaning  →  what the commentator added  →  algorithm  →  code  →  Lean proof
```

The "what the commentator added" step matters. Piṅgala's sūtras are terse, and some readings now taken for granted come from commentaries written a thousand years later. Where a claim rests on a commentary rather than on the sūtra, this page says so.

[↑ Contents](#contents)

## 2. Piṅgala and the problem he was solving {#s2}

The *Chandaḥśāstra* is one of the six *vedāṅga*s, the auxiliary sciences for studying the Vedas, and the earliest known treatise on Sanskrit prosody. Like Pāṇini's grammar it is written in eight chapters of short sūtras, compressed so that they can be memorised, which makes them hard to read without a commentary. The main commentary is Halāyudha's *Mṛtasañjīvanī* (10th century CE).

A syllable is either *guru* (heavy, two time units) or *laghu* (light, one unit). Piṅgala abbreviates them **g** and **l**. A metre of `k` syllables is a string of `k` g's and l's, so there are `2^k` of them. Chapter 8 asks six questions about these strings:

| Procedure | Question | Modern reading |
|---|---|---|
| prastāra | list them all, in order | count in binary |
| naṣṭa | what is in row `n`? | number → bits |
| uddiṣṭa | which row is this pattern in? | bits → number |
| laghukriyā / meru | how many have exactly `r` l's? | binomial coefficient |
| saṅkhyā | how many are there? | `2^k`, by squaring |
| adhvayoga | how many of every length up to `k`? | `2 + 4 + … + 2^k` |

In Lean a syllable is a two-constructor type, and a pattern is a list with its first syllable at the head:

```lean
inductive Syl where
  | G   -- guru, heavy
  | L   -- laghu, light
```

[↑ Contents](#contents)

## 3. naṣṭa: from a row number to a pattern {#s3}

**The sūtras.** 8.24 *lardhe*, 8.25 *sa-eke g*. Unpacked: *l ardhe* "(write) l when (the number) halves"; *sa eke g* "with one (added), g". That is the whole algorithm, in five syllables of Sanskrit:

> Given the row number, if it halves evenly, write **l** and continue with the half. Otherwise add one, halve, and write **g**. Do this once per syllable.

**Code.** This is the version that fit in a tweet (March 2025), written as an unfold. It follows the later, spelled-out statement of the rule (Kedārabhaṭṭa's tradition, as explained in Kulkarni's lecture); Piṅgala's own two sūtras above are shorter still.

```haskell
naSTam :: Natural -> [Char]
naSTam = unfold (\case 1  -> Nil
                       n1 -> Cons (if even n1 then 'l' else 'g') ((n1 + 1) `div` 2))

-- ghci> naSTam 5
-- "ggl"
```

One expression handles both cases, because for an even `n` integer division gives `(n + 1) div 2 = n div 2`. One small difference from Piṅgala: this version stops as soon as the number reaches 1, so it drops any g's at the end of the row. Row 5 of the three-syllable table comes out right as `ggl`, but row 1 comes out as the empty string instead of `ggg`. Piṅgala runs the step once per syllable, so the Lean version takes the length `k` as an argument:

```lean
def nashta : Nat → Nat → List Syl
  | 0,     _ => []
  | k + 1, n => if n % 2 = 0 then .L :: nashta k (n / 2) else .G :: nashta k ((n + 1) / 2)

#guard showP (nashta 3 5) = "ggl"
#guard showP (nashta 3 1) = "ggg"
```

**What it is.** naṣṭa writes `n − 1` in binary, lowest bit first, with **l** for 1 and **g** for 0. Rows are counted from 1, which is why the odd case adds one before halving. That is a theorem, proved in [§4](#s4) once we have uddiṣṭa (`placeSum_nashta` in [`Nashta.lean`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/pingala/Pingala/Nashta.lean)).

[↑ Contents](#contents)

## 4. uddiṣṭa: from a pattern to its row number {#s4}

**The sūtras.** 8.26 *pratiloma-gaṇaṃ dvir l-ādyam*, 8.27 *tato gy ekaṃ jahyāt*. "Counting in reverse order, double, starting with l"; "then, at g, drop one".

The Calcutta edition (pp. 183–184) reads 8.27 as *tato 'py ekaṃ jahyāt*, "then drop one as well", with no *g* in the sūtra itself; Halāyudha's commentary supplies it: if the count falls on a g, double it and drop one. The same edition prints 8.26 as *pratiloma-guṇaṃ*, which its editor corrects in brackets to *-gaṇaṃ*.

> Start at 1. Go through the pattern from the right. At each syllable double the number, and at a **g** take one away.

For `ggl`: start 1; `l` → 2; `g` → 4 − 1 = 3; `g` → 6 − 1 = 5. Row 5.

**Kedārabhaṭṭa's version** (*Vṛttaratnākara*) is iterative: write 1, 2, 4, 8, … over the syllables from the left, add up the numbers over the l's, and add one. For `ggl`: only the third syllable is l, so 4 + 1 = 5.

In Lean, Piṅgala's version is a right fold (a catamorphism), and Kedārabhaṭṭa's is a sum of place values:

```lean
def uddishta : List Syl → Nat
  | []      => 1
  | .G :: r => 2 * uddishta r - 1
  | .L :: r => 2 * uddishta r

def placeSum : List Syl → Nat        -- Kedārabhaṭṭa's uddiṣṭa is placeSum + 1
  | []      => 0
  | .G :: r => 2 * placeSum r
  | .L :: r => 2 * placeSum r + 1
```

**The theorems.** The two procedures always agree, and naṣṭa and uddiṣṭa undo each other:

```lean
theorem uddishta_eq_kedara : ∀ xs, uddishta xs = placeSum xs + 1

theorem uddishta_nashta : ∀ k n, 1 ≤ n → n ≤ 2 ^ k → uddishta (nashta k n) = n
theorem nashta_uddishta : ∀ xs, nashta xs.length (uddishta xs) = xs
```

Together the last two say that naṣṭa matches the row numbers `1 … 2^k` one-to-one with the patterns of length `k`. This is the precise sense in which Piṅgala's table *is* binary counting. Each proof is an induction of a few lines; the only arithmetic fact needed is that halving an even number and doubling it gets back where you started, which `omega` checks.

[↑ Contents](#contents)

## 5. prastāra: the whole table, recursively and iteratively {#s5}

**Piṅgala (recursive).** 8.20–8.23 (*dvikau glau*, *miśrau ca*, *pṛthag lā miśrāḥ*, *vasavas trikāḥ*) build the table up: the one-syllable table is `g`, `l`; to get the table for one more syllable, write the whole table with a `g` added, then the whole table again with an `l` added. In Kulkarni's notation, `Aₙ = [Aₙ₋₁ × G] ∪ [Aₙ₋₁ × L]`.

```lean
def prastara : Nat → List (List Syl)
  | 0     => [[]]
  | k + 1 => (prastara k).map (· ++ [.G]) ++ (prastara k).map (· ++ [.L])

#guard (prastara 3).map showP = ["ggg", "lgg", "glg", "llg", "ggl", "lgl", "gll", "lll"]
```

**Kedārabhaṭṭa (iterative).** Start with a row of all g's. To get the next row, find the first g, write l under it, copy everything after it, and fill everything before it with g. Stop when the row is all l. (The lecture summary says "the first G from the right"; with the first syllable written on the left, as in the table above, it is the first g from the *left*.)

```lean
def next : List Syl → List Syl
  | []      => []
  | .G :: r => .L :: r
  | .L :: r => .G :: next r
```

This is adding one to a binary number written lowest bit first: l's are 1s that carry and turn into g's (0s) until the first g (0) becomes l (1).

**The theorems.** Row `n + 1` is the next row after row `n`; both procedures produce naṣṭa's rows `1, 2, …, 2^k`; so they produce the same table:

```lean
theorem nashta_succ (k n : Nat) (h1 : 1 ≤ n) (h2 : n < 2 ^ k) :
    nashta k (n + 1) = next (nashta k n)

theorem prastara_eq : ∀ k, prastara k = rowsFrom k 1 (2 ^ k)
theorem kedaraPrastara_eq (k : Nat) : kedaraPrastara k = rowsFrom k 1 (2 ^ k)

theorem kedara_eq_pingala (k : Nat) : kedaraPrastara k = prastara k
```

`kedara_eq_pingala` is Kulkarni's thesis as a theorem: Piṅgala's recursion and Kedārabhaṭṭa's iteration compute the same table. The interesting step in the proof is `nashta_snoc`: the *last* syllable of a `k + 1`-syllable row is its highest bit, so rows `1 … 2^k` end in `g`, rows `2^k + 1 … 2^(k+1)` end in `l`, and dropping it leaves the `k`-syllable row. That is exactly why "the table with g added, then the table with l added" is the next table.

[↑ Contents](#contents)

## 6. saṅkhyā and adhvayoga: counting with a stack {#s6}

**The sūtras.** 8.28 *dvir ardhe*, 8.29 *rūpe śūnyam*, 8.30 *dviḥ śūnye*, 8.31 *tāvad ardhe tad-guṇitam*.

> To find how many patterns of `n` syllables there are: if `n` halves, halve it and mark **two**; otherwise take one away and mark **zero** (*śūnya*). Repeat until nothing is left. Then go back through the marks, starting from 1: at a **zero** double, at a **two** multiply the number by itself.

For `n = 6`: 6 halves, mark two, 3; 3 does not, mark zero, 2; 2 halves, mark two, 1; mark zero, 0. Back up: 1 → ×2 = 2 → squared 4 → ×2 = 8 → squared 64 = 2⁶.

This is exponentiation by squaring, which takes about `log n` steps instead of `n`, and it is the method Knuth credits to Piṅgala. It is also where *śūnya* appears as a working symbol: a mark in a calculation, before it is a digit. How this fits the wider story of zero is in [Other Roads to Zero](../kannaDa/eke/zero-other-origins#india-before).

The marks form a stack: the way down pushes, the way up pops in reverse. In recursion-scheme terms that is a **hylomorphism**: an unfold that builds the stack followed by a fold that consumes it. In Haskell, as a sketch:

```haskell
data Mark = Shunya | Dvi

down :: Natural -> Maybe (Mark, Natural)
down 0 = Nothing
down n | even n    = Just (Dvi, n `div` 2)
       | otherwise = Just (Shunya, n - 1)

up :: Mark -> Natural -> Natural
up Shunya acc = 2 * acc
up Dvi    acc = acc * acc

sankhya :: Natural -> Natural
sankhya = foldr up 1 . unfoldr down      -- hylo: unfold, then fold
```

In Lean the stack is written out (`marks` and `unstack`) and also left implicit in a recursive definition (`sankhya`), and we prove all three agree with `2^n`:

```lean
theorem sankhya_eq_pow : ∀ n, sankhya n = 2 ^ n
theorem unstack_marks : ∀ n, unstack (marks n) = sankhya n
theorem length_prastara_eq_sankhya (k : Nat) : (prastara k).length = sankhya k
```

The last one ties saṅkhyā back to the table: it really does count the rows of the prastāra.

**adhvayoga.** 8.32 *dvir dvy-ūnaṃ tad-antānām*: "twice, less two, (is the count) of those ending there". The number of patterns of every length from 1 to `n` together is twice the count for `n`, minus two:

```lean
theorem adhvayoga_eq (n : Nat) : adhvayoga n = 2 * 2 ^ n - 2
```

[↑ Contents](#contents)

## 7. meru: the triangle {#s7}

**The question** (*laghukriyā*): of the `2^k` patterns of `k` syllables, how many have exactly `r` light syllables? The answer is the *meru-prastāra*, a triangle in which each cell is the sum of the two cells above it, what Europe later called Pascal's triangle.

**Who said it.** This one needs care. Kedārabhaṭṭa describes building the triangle explicitly. Crediting it to Piṅgala rests on Halāyudha's reading of the chapter's last two sūtras, 8.33 *pare pūrṇam* ("in the next, full") and 8.34 *pare pūrṇam iti*. In the Calcutta edition (p. 188) Halāyudha takes 8.33 as the doubling rule (the count for the next metre is the full double) and builds the triangle, his *varṇameru*, under 8.34; Albrecht Weber disputed that reading in the 19th century, and Kulkarni's course material on Piṅgala discusses the dispute. What the sūtras certainly contain is the question and a way to answer it; whether they contain the triangle is a matter of reading.

```lean
def meru : Nat → Nat → Nat
  | _, 0         => 1
  | 0, _ + 1     => 0
  | k + 1, r + 1 => meru k r + meru k (r + 1)

#guard (List.range 5).map (meru 4) = [1, 4, 6, 4, 1]
#guard (List.range 7).map (meru 6) = [1, 6, 15, 20, 15, 6, 1]

theorem countL_prastara : ∀ k r, countL r (prastara k) = meru k r
```

`countL r xs` counts the patterns in `xs` with exactly `r` l's. The proof follows Piṅgala's recursion: a `k + 1`-syllable table is the `k`-syllable table with g added (same number of l's) and again with l added (one more l), so cell `r` of the new row is cell `r` plus cell `r − 1` of the old one, which is the meru's rule. (`meru k r` is `Nat.choose k r` in Mathlib; this project uses only core Lean.) The triangle printed on p. 188 of the Calcutta edition has 25 in place of 15 in the six-syllable row; the second `#guard` checks that row.

[↑ Contents](#contents)

## 8. ya-mā-tā-rā-ja-bhā-na-sa-la-gā {#s8}

Prosodists name the eight three-syllable patterns (*gaṇa*s) by letters: ya, ma, ta, ra, ja, bha, na, sa. The mnemonic *yamātārājabhānasalagāḥ* fits all eight into ten syllables:

```text
ya mā tā rā ja bhā na sa la gā
l  g  g  g  l  g   l  l  l  g
```

Slide a window of three along it. Each gaṇa starts at its own letter: *ya-mā-tā* (lgg) is the ya-gaṇa, *mā-tā-rā* (ggg) the ma-gaṇa, and so on to *sa-la-gā* (llg), the sa-gaṇa. The last two syllables repeat the first two, so read in a circle it is eight syllables long and contains every three-syllable pattern exactly once: a de Bruijn sequence, centuries before de Bruijn.

```lean
theorem yamata_complete :
    (windows3 yamata).length = 8 ∧ ∀ p ∈ prastara 3, p ∈ windows3 yamata := by
  decide

theorem yamata_circular : yamata.drop 8 = yamata.take 2 := by decide
```

Both are finite checks, so `decide` proves them by computing.

[↑ Contents](#contents)

## 9. The recursion schemes, all in one table {#s9}

This connects back to [Lazy Min-K in Haskell](qsortof.md), which went from naive recursion to folds, unfolds and recursion schemes. Piṅgala's chapter 8 uses almost the whole vocabulary:

| Procedure | Scheme | What is consumed or produced |
|---|---|---|
| naṣṭa | anamorphism (unfold) | a number unfolded into syllables |
| uddiṣṭa (Piṅgala) | catamorphism (right fold) | syllables folded into a number |
| uddiṣṭa (Kedārabhaṭṭa) | iteration with place values | the same number, left to right |
| prastāra (Piṅgala) | recursion on the length | the table for `k` built from `k − 1` |
| prastāra (Kedārabhaṭṭa) | iterate a step function | the table one row at a time |
| saṅkhyā | hylomorphism (unfold, then fold) | a stack of marks, built and consumed |

Kulkarni's point is that the recursive versions came first, and the iterative ones are a later reformulation. The Lean proofs show the reformulation is faithful.

[↑ Contents](#contents)

## 10. And Fibonacci? {#s10}

The sequence 1, 2, 3, 5, 8, … counts the patterns with a fixed total *duration* (l = 1 unit, g = 2) rather than a fixed number of syllables. It is often credited to Piṅgala, but the sūtras above do not contain it. The explicit sequence and the rule for building it were given by Virahāṅka (between 600 and 800 CE), Gopāla (before 1135) and Hemacandra (about 1150), all before Fibonacci's *Liber Abaci* (1202), as Parmanand Singh showed in 1985. The link to Piṅgala is the sūtra *miśrau ca* ("and mixed", 8.21): Singh reports that the 10th-century commentator Yādava read it as also covering duration metres (the *mātrā-meru*), while Halāyudha, in the same century, glosses a different rule there. That is a reading, not something the sūtra states.

So the honest name depends on what you are crediting. If it is the first written statement, it is Virahāṅka's. The [next entry](virahanka-matra-meru.md) takes his rule as the specification and proves, in Lean, that the l/g patterns lasting `n` units are listed exactly once each and number `F(n + 1)`.

[↑ Contents](#contents)

## 11. Next in the series {#s11}

1. **Virahāṅka and Hemacandra**: [the mātrā-meru](virahanka-matra-meru.md), as above.
2. **Mādhava of Saṅgamagrāma**: [the series for π, by Mādhava's route](madhava-read-the-verse.md), proved in Lean.

[↑ Contents](#contents)

## Tool and computational resource disclosure {#tool-and-computational-resource-disclosure}

Claude Opus 5.5 (Anthropic), used through Claude Code, was used extensively to write the Lean development and to draft and revise this page, at the author's direction; the commits record this. Lean checks the proofs. The readings of the verses and the prose are interpretation, which Lean does not check. The author takes responsibility for the content. This statement follows the [Leiden Declaration](https://arxiv.org/abs/2609.35334) and Tao's [Mathematics in the age of AI](https://arxiv.org/abs/2608.16753): say openly which tools were used and for what, and keep credit and responsibility with humans. The AI system is therefore acknowledged here rather than listed as an author.

[↑ Contents](#contents)

## References {#references}

- Vishwas Srinivasan, [Read the Verse: Piṅgala's Algorithms on Syllable Patterns and Virahāṅka's *mātrā-meru*](pingala-paper.pdf) (PDF; [LaTeX source](https://github.com/vwulf/ettuge/tree/master/src/main/tex/pingala-paper)): this entry as a paper
- Amba Kulkarni, *Recursion and Combinatorial Mathematics in Chandaśāstra*, lecture at the Institute for Advanced Study, Paris (host: Jan Houben): the reading of the sūtras used throughout, and the recursive-vs-iterative thesis
- Amba Kulkarni, *Algorithms in Ancient India*, course material on Piṅgala, University of Hyderabad ([PDF](https://sanskrit.uohyd.ac.in/Algorithms_in_Ancient_India/Material/Pingala.pdf)): also covers Weber's criticism of Halāyudha's meru attribution
- Piṅgala, *Chandaḥsūtra*, with Halāyudha's commentary and a Bengali translation, Calcutta edition ([archive.org scan](https://archive.org/details/ChhandaSutra-Pingala/page/n194/mode/2up)): sūtras 8.20–8.34 on printed pp. 178–188
- Parmanand Singh, "The So-called Fibonacci Numbers in Ancient and Medieval India", *Historia Mathematica* 12 (1985) 229–244
- [Pingala](https://en.wikipedia.org/wiki/Pingala), Wikipedia
- Donald Knuth, *The Art of Computer Programming*, vol. 2, §4.6.3 (evaluation of powers) and vol. 4A, §7.2.1.7 (history of combinatorial generation)
- [Lazy Min-K in Haskell](qsortof.md): the folds, unfolds and recursion schemes used in [§9](#s9)
- [No Magic](lean-no-magic.md): what it means when Lean says "proved"
- The original tweets: [naṣṭa in a tweet](https://x.com/vishwasms/status/1900091684693958950) and [Piṅgala's original was shorter](https://x.com/vishwasms/status/1900097591611973760)
