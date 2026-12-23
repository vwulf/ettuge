# Read the Verse: Virahāṅka's Mātrā-meru, the So-called Fibonacci Numbers

*Started Dec 1, 2026 · Vishwas*

> Second entry in the Read the Verse series, after [Piṅgala](pingala-read-the-verse.md). The Lean code is [`Pingala/MatraMeru.lean`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/pingala/Pingala/MatraMeru.lean) in the same Lake project, built by CI. Its companion, [Read the Verse: Piṅgala, compiled](https://vwulf.github.io/ettuge/FP/pingala-literate/), runs every rule as literate Lean, with Lean's own output at each step. The Prakrit and Sanskrit in §2 were read Dec 2, 2026 from page images of Velankar's printed editions (on jainqq.org); the English follows Singh's translations. The paper version, [Read the Verse: Piṅgala's Algorithms on Syllable Patterns and Virahāṅka's *mātrā-meru*](pingala-paper.pdf) (PDF, 8 pages), gives every theorem and proof as mathematics, each linked to its Lean declaration.
>
> **Listen:** [Combinatorics of Pingala's tradition](https://open.spotify.com/episode/1g2oMHZEQtY8bsD5ld5zMN), an audio discussion of this entry and the previous one (20 min, *Shannon speaks* on Spotify).
>
> **ಕನ್ನಡದಲ್ಲಿ:** [ಪಿಂಗಳನ ಸೇರಿಕೆಯರಿಮೆ](https://open.spotify.com/episode/7zE1xyLcmw5Tn44vJ6Cpwx), a separate Ellara Kannada episode on Piṅgala and Virahāṅka (25 min, voiced with EleTts from [pingala.kn.txt](https://github.com/vwulf/ettuge/blob/master/src/main/podcasts/pingala/pingala.kn.txt)). Words coined for it: [Podcast Scripts](../kannaDa/wordcoining/podcasts).

<!-- section-index:begin -->
## Contents {#contents}

- [Summary](#summary)
- [1. The question: counting by duration](#s1)
- [2. What the texts say](#s2)
- [3. From "mixing" to an algorithm](#s3)
- [4. The theorems](#s4)
- [5. Back to Piṅgala's meru](#s5)
- [5½. naṣṭa and uddiṣṭa for duration metres](#s5b)
- [6. So whose numbers are they?](#s6)
- [7. Next](#s7)
- [Tool and computational resource disclosure](#tool-and-computational-resource-disclosure)
- [References](#references)

*Every heading links to itself: hover (or tap the link icon) and copy the link to share a section.*
<!-- section-index:end -->

## Summary {#summary}

Piṅgala counted patterns of heavy and light syllables with a fixed number of syllables, and got powers of two. Later prosodists asked a different question: how many patterns have a fixed *duration*, where a light syllable lasts one unit and a heavy one two? The answers are 1, 2, 3, 5, 8, 13, …, each the sum of the two before. Virahāṅka stated the rule (between 600 and 800 CE), Gopāla worked examples (by 1135), and Hemacandra stated it again and listed the numbers (about 1150), all before Fibonacci's *Liber Abaci* (1202).

This page takes the rule from the texts to an algorithm, and proves in Lean that the algorithm lists every pattern of a given duration exactly once, and that there are `F(n + 1)` of them.

[↑ Contents](#contents)

## 1. The question: counting by duration {#s1}

In a *mātrā-vṛtta* (duration metre) the line has a fixed number of *mātrā*s (morae), not of syllables. A laghu (**l**) is one mātrā, a guru (**g**) is two. The four-mātrā patterns are:

```text
gg   gll   lgl   llg   llll
```

Five of them, of different lengths (two, three or four syllables), so Piṅgala's syllable-count table does not answer the question directly.

```lean
def dur : List Syl → Nat        -- duration in mātrās
  | [] => 0
  | .G :: r => dur r + 2
  | .L :: r => dur r + 1
```

[↑ Contents](#contents)

## 2. What the texts say {#s2}

The original texts below are from H. D. Velankar's editions; the English follows Parmanand Singh's 1985 paper, which works from the same editions.

**Virahāṅka**, *Vṛttajātisamuccaya* (written in Prakrit; Singh translates Velankar's Sanskrit rendering): the variations of two earlier metres, mixed, give the number for the next. Velankar's edition, stanza 6.49 (p. 101):

> एवं च वण्णवित्ते मत्तावित्ताण अन्नहा होइ ।<br>
> दो दो पुव्वविअप्पे जा मेलविऊण जायए संखा ।<br>
> सा उत्तरमत्ताणं संखाए एस निद्देसो ॥ ४९ ॥

Velankar's Sanskrit rendering (*chāyā*), with his correction in brackets:

> एवं च [वर्ण]वृत्ते मात्रावृत्तानामन्यथा भवति ।<br>
> द्वौ द्वौ पूर्वविकल्पौ या मी(मे)लयित्वा जायते संख्या ।<br>
> सा उत्तरमात्राणां संख्याया एष निदेशः ॥

*do do puvva-viappe … melaviūṇa*, "the two previous variations, mixed": the count for the next duration is the sum of the counts for the two before it.

**Gopāla**, commentary on Virahāṅka (manuscript of 1133–35), works the rule out. For six mātrās, the variations of four and of five, mixed, give thirteen, and he says the same process applies to every mātrā metre.

**Hemacandra**, *Chandonuśāsana* (about 1150): <q>sum of the last and the last but one</q> is the number for the duration that comes next. His commentary lists 1, 2, 3, 5, 8, 13, 21, 34, "and so on". Velankar's edition, sūtra 8.16 (p. 239):

> अङ्कान्त्योपान्त्ययोगः परे परे मात्राणाम् ।

and from the commentary: <q>१ । २ । ३ । ५ । ८ । १३ । २१ । ३४ । एवमुत्तरत्रापि</q> ("and so on further"). The next sūtra, 8.17 *dvighnānekādhvayogaḥ*, is Hemacandra's counterpart of Piṅgala's *adhvayoga* (8.32).

**Piṅgala?** The sūtra *miśrau ca* ("and the two, mixed", 8.21) sits in the passage on building the syllable table. Singh reports that the 10th-century commentator Yādava read it as also covering duration metres, built by mixing the two earlier tables with a guru and a laghu respectively; Halāyudha, writing in the same century, glosses a different rule there. So the claim that Piṅgala had the sequence rests on one commentator's reading, a thousand years after the sūtra.

[↑ Contents](#contents)

## 3. From "mixing" to an algorithm {#s3}

What does "mixing" the two earlier tables mean? Every pattern lasting `n + 2` mātrās begins either with a **g** (and the rest lasts `n`) or with an **l** (and the rest lasts `n + 1`). So the table for `n + 2` is the table for `n` with a **g** put in front, followed by the table for `n + 1` with an **l** put in front:

```lean
def matra : Nat → List (List Syl)
  | 0 => [[]]
  | 1 => [[.L]]
  | n + 2 => (matra n).map (.G :: ·) ++ (matra (n + 1)).map (.L :: ·)

#guard (matra 4).map showP = ["gg", "gll", "lgl", "llg", "llll"]
#guard (List.range 8).map (fun n => (matra (n + 1)).length) = [1, 2, 3, 5, 8, 13, 21, 34]
```

The second check is Hemacandra's list. (The texts add the new syllable at one end; which end, and so the order of the rows, is a choice here. Putting it in front makes the proofs shortest. Section [§5 of the Piṅgala entry](pingala-read-the-verse.md#s5) adds at the back, to match Piṅgala's table.)

In Haskell the same definition is the textbook example of a recursion that needs memoising:

```haskell
matra :: Int -> [String]
matra 0 = [""]
matra 1 = ["l"]
matra n = map ('g':) (matra (n - 2)) ++ map ('l':) (matra (n - 1))
```

Counting instead of listing, and keeping the last two counts, is Hemacandra's rule and the usual linear-time Fibonacci.

[↑ Contents](#contents)

## 4. The theorems {#s4}

Building the table by a recursion and then counting it would prove nothing on its own: the count follows from the construction. What makes it a theorem is showing that the table is *right*, judged by a definition that does not mention the construction, namely duration:

```lean
theorem mem_matra : ∀ n p, p ∈ matra n ↔ dur p = n          -- every pattern of duration n, and only those
theorem nodup_matra : ∀ n, (matra n).Pairwise (· ≠ ·)      -- none listed twice
theorem length_matra : ∀ n, (matra n).length = fib (n + 1) -- and there are F(n+1) of them

theorem hemacandra (n : Nat) :
    (matra (n + 2)).length = (matra n).length + (matra (n + 1)).length
```

The first two together say the table lists the patterns of duration `n`, each exactly once. So the third really counts patterns of duration `n`, not just the length of a list we happened to build. `fib` is defined in the file (`fib 0 = 0`, `fib 1 = 1`, `fib (n+2) = fib n + fib (n+1)`) because core Lean doesn't include it; Mathlib's `Nat.fib` is the same function.

The proofs are short. Membership goes by cases on the first syllable: a pattern starting with **g** lasts `n + 2` exactly when its rest lasts `n`, which is in the first half by induction. No duplicates: within each half the patterns differ in their rest; across the halves they differ in the first syllable.

[↑ Contents](#contents)

## 5. Back to Piṅgala's meru {#s5}

The two counts are connected. A pattern of `k` syllables with `r` of them heavy lasts `k + r` mātrās. So the patterns of `n` mātrās with `r` gurus are exactly the patterns of `n − r` syllables with `r` gurus, and Piṅgala's meru counts those (row `n − r`, cell `r`; the meru is symmetric, so counting gurus or laghus gives the same cell). Adding over `r`:

```text
F(n + 1) = Σ_{r ≤ n}  meru (n − r) r
```

The Fibonacci numbers are the sums along the shallow diagonals of the meru (Pascal's triangle). This is now **proved** for every `n`, from the meru's addition rule alone:

```lean
def fibDiag (n : Nat) : Nat := sumTo (fun r => meru (n - r) r) (n + 1)

theorem fibDiag_succ_succ (n : Nat) : fibDiag (n + 2) = fibDiag n + fibDiag (n + 1)
theorem fibDiag_eq_fib : ∀ n, fibDiag n = fib (n + 1)
```

The proof is Hemacandra's rule read off the triangle. Take the diagonal for `n + 2`, split off its first cell (a 1), and split every other cell into the two cells above it by the meru's rule. One set of halves is the diagonal for `n`; the other, with the 1 put back, is the diagonal for `n + 1`. The last cell falls outside the triangle and is zero.

[↑ Contents](#contents)

## 5½. naṣṭa and uddiṣṭa for duration metres {#s5b}

Piṅgala's naṣṭa and uddiṣṭa ([Piṅgala entry, §3–4](pingala-read-the-verse.md#s3)) have duration-metre versions. Singh describes the *Prākṛta Paiṅgala*'s naṣṭa as subtracting the numbers 1, 2, 3, 5, 8, … from the row number. For the table above, the rule is:

> To find row `i` of the `n + 2` table: the first `F(n + 1)` rows start with **g**. If `i` is among them, write **g** and look up row `i` of the `n` table. Otherwise write **l**, subtract `F(n + 1)`, and look up that row of the `n + 1` table.

Going back, each **l** followed by a rest lasting `d` mātrās adds `F(d)` to the row number. So a row number is one plus a sum of Fibonacci numbers, one per laghu: in effect writing the number in a Fibonacci (Zeckendorf-style) number system, as Piṅgala's naṣṭa writes it in binary.

```lean
def nashtaM : Nat → Nat → List Syl
  | 0, _ => []
  | 1, _ => [.L]
  | n + 2, i => if i ≤ fib (n + 1) then .G :: nashtaM n i else .L :: nashtaM (n + 1) (i - fib (n + 1))

def rankM : List Syl → Nat
  | [] => 1
  | .G :: r => rankM r
  | .L :: r => fib (dur r) + rankM r

theorem dur_nashtaM : ∀ n i, dur (nashtaM n i) = n
theorem rankM_nashtaM : ∀ n i, 1 ≤ i → i ≤ fib (n + 1) → rankM (nashtaM n i) = i
theorem nashtaM_rankM : ∀ p, nashtaM (dur p) (rankM p) = p
```

As in Piṅgala's case, the last two say the row numbers `1 … F(n + 1)` and the patterns of `n` mātrās match up one-to-one. That naṣṭa's rows come out in the same order as the `matra` table is so far only checked by computation, for `n ≤ 12`. Whether this is exactly the *Prākṛta Paiṅgala*'s procedure, rather than the same idea with a different row order, needs checking against the text.

[↑ Contents](#contents)

## 6. So whose numbers are they? {#s6}

Reading the texts, the credit splits like this:

| Who | When | What the text contains |
|---|---|---|
| Piṅgala | last centuries BCE | the syllable table and the meru question; the duration rule only on Yādava's later reading of *miśrau ca* |
| Virahāṅka | 600–800 CE | the rule: mix the two earlier tables |
| Gopāla | by 1135 | worked examples, and the rule for all duration metres |
| Hemacandra | c. 1150 | the rule as "sum of the last two", and the list 1, 2, 3, 5, 8, 13, 21, 34 |
| Fibonacci | 1202 | the rabbit problem in *Liber Abaci* |

"Fibonacci numbers" credits the last of these. "Virahāṅka numbers", or "Virahāṅka–Hemacandra", credits the first written statement, which is what Singh argued for in 1985 and what the texts support. "Piṅgala's sequence" claims more than the sūtra says.

[↑ Contents](#contents)

## 7. Next {#s7}

- **Check §5½ against the *Prākṛta Paiṅgala*** itself: its row order, and its exact subtraction rule.
- **Mādhava**: see the plan at the end of the [Piṅgala entry](pingala-read-the-verse.md#s11).

[↑ Contents](#contents)

## Tool and computational resource disclosure {#tool-and-computational-resource-disclosure}

Claude Opus 5.5 (Anthropic), used through Claude Code, was used extensively to write the Lean development and to draft and revise this page, at the author's direction; the commits record this. Lean checks the proofs. The readings of the verses and the prose are interpretation, which Lean does not check. The author takes responsibility for the content. This statement follows the [Leiden Declaration](https://arxiv.org/abs/2609.35334) and Tao's [Mathematics in the age of AI](https://arxiv.org/abs/2608.16753): say openly which tools were used and for what, and keep credit and responsibility with humans. The AI system is therefore acknowledged here rather than listed as an author.

[↑ Contents](#contents)

## References {#references}

- Vishwas Srinivasan, [Read the Verse: Piṅgala's Algorithms on Syllable Patterns and Virahāṅka's *mātrā-meru*](pingala-paper.pdf) (PDF; [LaTeX source](https://github.com/vwulf/ettuge/tree/master/src/main/tex/pingala-paper)): this entry as a paper
- Parmanand Singh, "The So-called Fibonacci Numbers in Ancient and Medieval India", *Historia Mathematica* 12 (1985) 229–244 ([PDF](https://courses.cs.cornell.edu/cs2110/2017fa/L25-Fibonacci/Singh-so-called-Fibs.pdf)): source for all the quotations and dates above
- H. D. Velankar (ed.), Virahāṅka's *Vṛttajātisamuccaya*, Rajasthan Oriental Research Institute, Jodhpur (1962): stanza 6.49 on p. 101, with Gopāla's commentary
- H. D. Velankar (ed.), Hemacandra's *Chandonuśāsana*, Singhi Jain Series 49, Bharatiya Vidya Bhavan, Bombay (1961): sūtras 8.15–8.17 on p. 239
- [Virahanka](https://en.wikipedia.org/wiki/Virahanka), Wikipedia
- [Read the Verse: Piṅgala](pingala-read-the-verse.md): the syllable table, naṣṭa/uddiṣṭa and the meru that this page builds on
