# No Magic: Proving 1 + 2 + … + n = n(n+1)/2 from Paper to Lean's Kernel

*Started Nov 22, 2026 · last updated Nov 26, 2026 · Vishwas*

> **Work in progress.** The Lean code below builds with Lean 4.36.0 (core Lean only, no Mathlib), checked Nov 26, 2026. It lives in the repo as a Lake project, [`src/main/lean/no-magic`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/no-magic), whose build also checks the `#print axioms` results quoted below. Its companion, [No Magic, compiled](https://vwulf.github.io/ettuge/FP/no-magic-literate/), walks the same proof down through every layer as literate Lean, with Lean's own output at each step. A follow-up, [MiniLean](minilean.md), checks the same proof with a small type checker written in Lean 4, and its companion, [No Magic, implemented](https://vwulf.github.io/ettuge/FP/minilean-literate/), shows the code that does each step. Both are condensed into a paper, [No Magic, Top Down](minilean-paper.pdf) (PDF), which writes every layer as equations and inference rules linked to the Lean. Notes marked **MiniLean** below point to the matching part. Still to do: check the inaccessible-cardinals claim in [6.1](#s6-1) against Carneiro's thesis.
>
> **Listen:** [In Lean we trust](https://open.spotify.com/episode/2RK6ealjXxwpuaVa4Mf4gd), an audio discussion of this thread (28 min, *Shannon speaks* on Spotify).
>
> **ಕನ್ನಡದಲ್ಲಿ:** [ಲೀನಿನಲ್ಲಿನ ನಂಬಿಕೆ](https://open.spotify.com/episode/5NmM8BqPiTVMAu7A6R27pZ), the same episode in Ellara Kannada (39 min). Words coined for it: [Podcast Scripts](../kannaDa/wordcoining/podcasts).

> **New to the terms?** [A Short Primer](lean-primer.md) defines the words used here (β, δ, ι, whnf, de Bruijn indices, judgments, motive, model, …) in a page.

<!-- section-index:begin -->
## Contents {#contents}

- [Summary](#summary)
- [1. The proof by hand](#s1)
- [2. The same proof in Lean](#s2)
  - [2.1 Lean keywords used in this article](#s2-1)
- [3. What the Lean program turns into](#s3)
- [4. Why a type is a statement and a term is a proof](#s4)
- [5. How the kernel checks the proof](#s5)
- [6. Who checks the checker](#s6)
  - [6.1 Sidebar: why Lean is not ZFC, and where the extra cardinals come from](#s6-1)
- [7. No magic](#s7)
- [Tool and computational resource disclosure](#tool-and-computational-resource-disclosure)
- [References](#references)

*Every heading links to itself: hover (or tap the link icon) and copy the link to share a section.*
<!-- section-index:end -->

## Summary {#summary}

When Lean says "proved", it means one thing: a small, fixed program checked that a term has a certain type. Every layer under that check is ordinary mathematics, the same kind you would use on paper. This article follows one small theorem all the way down to show it.

The theorem is the one Gauss is said to have used as a schoolboy:

```text
1 + 2 + ⋯ + n = n(n+1) / 2
```

We take it through six stages:

1. Prove it by hand, by induction.
2. Write a Lean program that follows the hand proof step by step.
3. See what Lean turns that program into: a single term, built from a few primitive constructions.
4. See why a term's type is a logical statement, and why a well-typed term is a proof (Curry–Howard).
5. See how Lean's kernel checks the term, by running a type-checking algorithm.
6. Ask who checks the kernel, and find that the answer ends in set theory, which is to say in mathematics.

Each stage also has a second, smaller version. [MiniLean](minilean.md) is a type checker written in Lean 4, after Hideaki Takahashi's book [MiniLean4](https://learn.h5i.dev/). It proves the same theorem from an empty environment, and its trusted part is about 745 lines, short enough to read. Notes marked **MiniLean** point to the matching part of it.

This matters more in 2026 than it used to. AI systems now write Lean proofs at scale. Agents produced a roughly 13-million-line formalization of Fermat's Last Theorem in September 2026, and a claimed Riemann hypothesis result arrived with a Lean proof on November 20 (see [Lean and AI Formalization](lean-ai-formalization.md)). Nobody reads 13 million lines. What makes such a proof worth anything is the type checker described below, and that checker contains nothing mysterious.

[↑ Contents](#contents)

## 1. The proof by hand {#s1}

The hand proof is two short checks: the formula holds at 0, and if it holds at k it holds at k + 1.

**Define the sum by recursion.** Writing "1 + 2 + ⋯ + n" leans on the dots. A precise definition says how to build the sum one step at a time:

```text
S(0)   = 0
S(k+1) = S(k) + (k+1)
```

**State the claim without division.** On the natural numbers, division truncates (7 / 2 = 3), so it is cleaner to prove the doubled form and divide at the end:

```text
P(n):   2 · S(n) = n(n+1)
```

**Base case, n = 0.** The left side is 2 · S(0) = 2 · 0 = 0. The right side is 0 · 1 = 0. They agree.

**Inductive step.** Assume P(k), that is, 2 · S(k) = k(k + 1). This assumption is the *induction hypothesis*. Then:

```text
2 · S(k+1) = 2 · (S(k) + (k+1))     definition of S
           = 2 · S(k) + 2(k+1)       distributivity
           = k(k+1) + 2(k+1)         induction hypothesis
           = (k+2)(k+1)              distributivity, backwards
           = (k+1)(k+2)              commutativity
```

The last line is P(k + 1), because (k + 1) + 1 = k + 2.

**Conclude.** By the principle of induction, P(n) holds for every natural number n. Since 2 · S(n) = n(n + 1), the number n(n + 1) is even, and dividing by 2 gives S(n) = n(n + 1) / 2 exactly.

**What the hand proof quietly relied on.** Five things, none of them written down:

- a definition of the natural numbers (start at 0, take successors);
- the recursive definition of S;
- the principle of induction itself;
- the laws of + and × (distributivity, commutativity);
- the meaning of "=", including that you may replace equals by equals.

On paper, a reader takes these on trust. Lean makes each one an explicit object, and that is the whole difference.

> **MiniLean:** these five things are, quite literally, the first declarations in MiniLean's prelude: `Nat`, `sumTo`, the generated `Nat.rec`, nine lemmas about + and ×, and `Eq` with its recursor ([MiniLean §5](minilean.md#s5)).

[↑ Contents](#contents)

## 2. The same proof in Lean {#s2}

The Lean version below is the hand proof line for line, using only core Lean (no Mathlib), so every lemma it cites is a few lines of library code you can read.

```lean
-- S(0) = 0,  S(k+1) = S(k) + (k+1)
def sumTo : Nat → Nat
  | 0     => 0
  | k + 1 => sumTo k + (k + 1)

-- P(n): 2 · S(n) = n(n+1)
theorem two_mul_sumTo (n : Nat) : 2 * sumTo n = n * (n + 1) := by
  induction n with
  | zero => rfl
  | succ k ih =>
    calc 2 * sumTo (k + 1)
        = 2 * (sumTo k + (k + 1))   := rfl
      _ = 2 * sumTo k + 2 * (k + 1) := Nat.mul_add 2 (sumTo k) (k + 1)
      _ = k * (k + 1) + 2 * (k + 1) := by rw [ih]
      _ = (k + 2) * (k + 1)         := (Nat.add_mul k 2 (k + 1)).symm
      _ = (k + 1) * (k + 2)         := Nat.mul_comm (k + 2) (k + 1)

-- Divide at the end: S(n) = n(n+1)/2
theorem sumTo_eq (n : Nat) : sumTo n = n * (n + 1) / 2 := by
  have two_pos : 0 < 2 := by decide
  calc sumTo n
      = 2 * sumTo n / 2 := (Nat.mul_div_cancel_left (sumTo n) two_pos).symm
    _ = n * (n + 1) / 2 := by rw [two_mul_sumTo n]

#eval sumTo 100          -- 5050
#print axioms sumTo_eq   -- 'sumTo_eq' depends on axioms: [propext]
```

Each piece maps to one move on paper:

| Hand proof | Lean |
| --- | --- |
| Define S by recursion | `def sumTo` with two pattern-matching cases |
| Claim P(n) for all n | `theorem two_mul_sumTo (n : Nat) : …` |
| "By induction on n" | `induction n with` |
| Base case: both sides are 0 | `zero => rfl` ("both sides compute to the same value") |
| Assume P(k) | `succ k ih` names the hypothesis `ih` |
| Unfold the definition of S | first `calc` step, `rfl` |
| Distributivity | `Nat.mul_add`, `Nat.add_mul` |
| Use the induction hypothesis | `rw [ih]` rewrites `2 * sumTo k` to `k * (k + 1)` |
| Commutativity | `Nat.mul_comm` |
| Divide by 2 | `calc`: multiply and divide by 2 (`Nat.mul_div_cancel_left`), then substitute (`rw [two_mul_sumTo n]`) |

Two details are worth noticing.

**`rfl` does real work.** In the base case, `rfl` claims that `2 * sumTo 0` and `0 * (0 + 1)` are the same. Lean accepts this by *computing* both sides to `0`. The same is true of the first `calc` step, where `sumTo (k + 1)` computes to `sumTo k + (k + 1)` by the definition. Computation is part of the logic, and [section 5](#s5) explains how.

**The goal for k + 1 is `(k + 1) * (k + 1 + 1)`, and the `calc` ends in `(k + 1) * (k + 2)`.** Lean accepts the match because `k + 1 + 1` and `k + 2` compute to the same number. Again, no step is waved through; the computation is checked.

**Dividing at the end: `sumTo_eq`.** The hand proof ends "since 2 · S(n) = n(n + 1), divide by 2". The `calc` in `sumTo_eq` does exactly that, in two steps:

```text
sumTo n = 2 * sumTo n / 2     multiply and divide by 2: Nat.mul_div_cancel_left, read backwards
        = n * (n + 1) / 2     rw [two_mul_sumTo n]: replace 2 * sumTo n by n * (n + 1)
```

The first step uses a lemma from Lean's core library:

```lean
protected theorem Nat.mul_div_cancel_left (m : Nat) {n : Nat} (H : 0 < n) : n * m / n = m
```

Read it as: for any `m`, and any positive `n`, n · m / n = m. Three details:

- `(m : Nat)` is an *explicit* argument, so we pass `sumTo n`. `{n : Nat}`, in braces, is *implicit*: Lean works it out from the other arguments. Here it reads it off the type of `two_pos : 0 < 2`, so `n` is `2`.
- `H : 0 < n` is a hypothesis: a proof the caller must supply. It is needed because Lean defines division by zero on `Nat` to be zero (`5 / 0 = 0`), so 0 · m / 0 = m would be false for any m ≠ 0. `have two_pos : 0 < 2 := by decide` supplies it; `decide` proves a statement like `0 < 2` by computing whether it is true.
- The lemma says `2 * sumTo n / 2 = sumTo n`, but the `calc` step runs the other way, so `.symm` flips it.

**Where the lemma comes from.** Lean defines division on natural numbers by repeated subtraction: count how many times y can be taken from x. `Nat.mul_div_cancel_left` is the end of a short chain of proofs built on that definition, in Lean's core library (`Init/Data/Nat/Div/Basic.lean`, Lean 4.36):

| Lemma | Statement | Proved by |
| --- | --- | --- |
| `Nat.div_eq` | x / y = if 0 < y ∧ y ≤ x then (x − y) / y + 1 else 0 | the definition: subtract y once and count it |
| `Nat.add_div_right` | (x + z) / z = x / z + 1, if 0 < z | one step of the definition |
| `Nat.add_mul_div_left` | (x + y · z) / y = x / y + z, if 0 < y | induction on z, using `add_div_right` at each step |
| `Nat.add_mul_div_right` | (x + y · z) / z = x / z + y, if 0 < z | the previous line, with the product commuted |
| `Nat.mul_div_cancel` | m · n / n = m, if 0 < n | the previous line with x = 0, then 0 + a = a and 0 / n = 0 |
| `Nat.mul_div_cancel_left` | n · m / n = m, if 0 < n | `rw [Nat.mul_comm, Nat.mul_div_cancel _ H]`: swap the factors, then use the previous line |

So "divide by 2" reaches back, through one induction, to division as repeated subtraction. `#print axioms Nat.mul_div_cancel_left` lists `propext`, so this chain is one of the two places the proof's single axiom comes from.

**One axiom, and where it comes from.** `#print axioms` reports exactly one axiom, `propext` (two propositions that imply each other are equal). It does not come from the induction. `sumTo`, the `rfl` base case, `Nat.mul_add` and `Nat.mul_comm` use no axioms at all. It comes in through the core library's own proofs of `Nat.add_mul` and `Nat.mul_div_cancel_left`. There is no `Classical.choice`, so the proof is constructive.

**Every declaration, not just the theorems.** `def sumTo` also produces declarations you never wrote: the compiled recursion `sumTo._f`, its unfolding lemma `sumTo._sunfold`, the pattern match `sumTo.match_1`, and `sumTo._unsafe_rec` for the code generator. Listing the axioms of all eight declarations the module exports gives `propext` for the three theorems and nothing for the other five.

**A puzzle in the CI log.** `lake check --paranoid` ends with `Uses axioms: Classical.choice, propext, Quot.sound`, which looks like a contradiction. It isn't: `lake check` replays the module's whole import closure, 58,550 declarations, nearly all of them Lean's core library, which does use all three. A package containing only `theorem t : True := trivial` gets the same line. The answer for *our* theorems comes from `#print axioms`, pinned in the source, and from `lake comparator` ([§6](#s6)), which permits only `propext` and replays just the 505 declarations the statements and proofs actually reach.

**Why not Mathlib?** With Mathlib, the last four `calc` steps collapse into `rw [Nat.mul_add, ih]; ring`. That is shorter, but `ring` hides the algebra, and here the algebra is the point.

> **MiniLean:** goes one step further and drops the library too. `mul_add`, `add_mul` and `mul_comm` are proved in the same file, each by one induction, so the finished proof uses no axioms at all, not even `propext` ([MiniLean §5.2](minilean.md#s5-2)).

**The same theorem in *Mathematics in Lean*.** Avigad and Massot's textbook proves this exact formula in its section on induction and recursion ([§5.2](https://leanprover-community.github.io/mathematics_in_lean/C05_Elementary_Number_Theory.html#induction-and-recursion); [our breakdown](../Deep-Dives/textbooks/mathematics-in-lean/ch5)), as the theorem `sum_id`. Its strategy is the one used here: clear the division first, then induct on the doubled statement. Three things differ, and each is a trade of transparency for reach:

| This article | *Mathematics in Lean*, `sum_id` |
| --- | --- |
| Our own `sumTo`, two equations | Mathlib's `∑ i ∈ range (n + 1), i`, a sum over a finite set |
| Divide at the end, with `Nat.mul_div_cancel_left` | Divide at the start: `Nat.div_eq_of_eq_mul_right` turns the goal into the doubled form |
| Unfold the sum by `rfl` | Unfold it by the lemma `Finset.sum_range_succ` |
| Spell out the algebra in `calc` | Rewrite with `mul_add` and the hypothesis, then `ring` |

Underneath, both elaborate to a `Nat.rec` term that the same kernel checks. The Mathlib version simply asks you to trust more library code on the way: the definition of finite sums, the lemma that peels off the last term, and the `ring` decision procedure. Nothing there is magic either; it is just more of it. *Mathematics in Lean* is the natural place to learn that style, since it teaches formalization the way Mathlib does it, starting from calculation and the logical connectives.

### 2.1 Lean keywords used in this article {#s2-1}

| Keyword | What it does | Used in |
| --- | --- | --- |
| `def f : A → B` | defines a function or value; the kernel may unfold it (δ-reduction, [section 5](#s5)) | `sumTo` |
| `theorem t (x : A) : P := proof` | states proposition `P` and proves it; the proof is checked once and never unfolded | every theorem |
| `(x : A)` / `{x : A}` | explicit argument (you pass it) / implicit argument (Lean works it out) | `Nat.mul_div_cancel_left` |
| `by` | switch from writing a proof term to running tactics, which build the term | `two_mul_sumTo`, `sumTo_eq` |
| `induction n with \| zero => … \| succ k ih => …` | proof by induction, one case per constructor; `ih` names the induction hypothesis | `two_mul_sumTo` |
| `rfl` | "both sides are the same": accepted when they compute to the same value | base case, first `calc` step |
| `calc a = b := p₁` then `_ = c := p₂` | a chain of equations; `_` is the previous right-hand side, and Lean joins the steps with `Eq.trans` | step case, `sumTo_eq` |
| `rw [h]` | rewrite: replace the left side of equation `h` by its right side in the goal, then try `rfl` | `rw [ih]`, `rw [two_mul_sumTo n]` |
| `rw [← h]` | rewrite right to left: replace the right side of `h` by its left side | — |
| `have h : P := proof` | prove an intermediate fact and give it a name | `two_pos` |
| `decide` | prove a statement such as `0 < 2` by computing whether it is true | `two_pos` |
| `h.symm`, `h.trans h'` | flip an equation; chain two equations | `sumTo_eq`, term proof ([section 3](#s3)) |
| `congrArg f h` | from `a = b`, get `f a = f b` | term proof ([section 3](#s3)) |
| `fun x => e` | a function (λ) | term proof ([section 3](#s3)) |
| `show T from e` | state the type `e` should have; checked up to computation | term proof ([section 3](#s3)) |
| `(e : T)` | type ascription: check that `e` has type `T` | `(rfl : 2 * sumTo 0 = …)` |
| `Nat.rec (motive := …)` | the recursor: induction itself, as a term; `(motive := …)` passes an argument by name | term proof ([section 3](#s3)) |
| `#eval`, `#check`, `#print` | compute a value; show a type; show a definition or proof | sections 2–5 |
| `#print axioms t` | list every axiom the proof of `t` depends on | `sumTo_eq` |
| `ring` (Mathlib) | prove an equation in a commutative ring automatically | "Why not Mathlib?" |

[↑ Contents](#contents)

## 3. What the Lean program turns into {#s3}

The tactic script is not the proof. It is a program that *builds* the proof: one term in a small core language, which is then handed to the kernel. The part of Lean that does this building is called the **elaborator**.

**Notation is unfolded.** `2 * sumTo n` is shorthand. After elaboration it is a function applied to arguments, with every hidden argument filled in:

```lean
@HMul.hMul Nat Nat Nat instHMul (@OfNat.ofNat Nat 2 _) (sumTo n)
```

The elaborator finds the missing pieces (which multiplication, which `2`) by unification and type-class search. These are search procedures, and they may be clever or buggy. That is safe, because their output is checked later.

**Numbers are an inductive type.** Core Lean declares the natural numbers in two lines:

```lean
inductive Nat where
  | zero : Nat
  | succ (n : Nat) : Nat
```

From this declaration Lean generates, by a fixed recipe, a **recursor**:

```lean
Nat.rec : {motive : Nat → Sort u} →
  motive Nat.zero →                              -- a value at 0
  ((n : Nat) → motive n → motive (Nat.succ n)) →  -- a way to step n ↦ n+1
  (t : Nat) → motive t                           -- gives a value at every t
```

Read `motive` as a proposition about n, and this is exactly the principle of induction. Read it as a data type, and it is primitive recursion. Same object, two readings. Induction is not an extra axiom in Lean; it comes from what it means for `Nat` to be *generated* by `zero` and `succ`. ([MiniLean4](https://learn.h5i.dev/), chapters 7–8, builds this recipe in Rust.)

> **MiniLean:** the same recipe, in Lean: `addInductive` in [`MiniLean.Kernel`](https://vwulf.github.io/ettuge/FP/minilean-literate/MiniLean/Kernel/) generates `Nat.rec` and `Eq.rec` from the two declarations, and they come out identical to Lean's ([walkthrough stage 4](https://vwulf.github.io/ettuge/FP/minilean-literate/MiniLean/Walkthrough/S4_Recursors/), [stage 5](https://vwulf.github.io/ettuge/FP/minilean-literate/MiniLean/Walkthrough/S5_Primitives/)).

**Definitions compile down to recursors.** The kernel knows only recursors. Pattern matching and recursion are translated into them before checking ([Lean and AI Formalization §1](lean-ai-formalization.md#s1)). So `sumTo` becomes a `Nat.rec` application (via a helper, `Nat.brecOn`, itself defined with `Nat.rec`).

> **MiniLean:** has no pattern matching, so there is nothing to compile: `sumTo` is written with `Nat.rec` from the start ([stage 4](https://vwulf.github.io/ettuge/FP/minilean-literate/MiniLean/Walkthrough/S4_Recursors/)).

**Equality is an inductive type too.**

```lean
inductive Eq : α → α → Prop where
  | refl (a : α) : Eq a a
```

There is only one way to build a proof of `a = b`: `Eq.refl a`, which needs `a` and `b` to be the same. `rfl` is that constructor. "Replace equals by equals", which `rw` does, is `Eq`'s recursor. `calc` chains steps with `Eq.trans`, a two-line theorem proved from the recursor.

> **MiniLean:** its `rw` builds exactly such an `Eq.rec` term. [Stage 3](https://vwulf.github.io/ettuge/FP/minilean-literate/MiniLean/Walkthrough/S3_Tactics/) prints the whole proof term of `zero_add`: `induction` became `Nat.rec`, and each `rw` an `Eq.rec`.

**The whole proof as one term.** Without tactics, the induction proof is a direct application of `Nat.rec`:

```lean
theorem two_mul_sumTo' (n : Nat) : 2 * sumTo n = n * (n + 1) :=
  Nat.rec (motive := fun m => 2 * sumTo m = m * (m + 1))
    -- base case: both sides compute to 0
    (rfl : 2 * sumTo 0 = 0 * (0 + 1))
    -- step: from ih : P k, build P (k+1)
    (fun k ih =>
      show 2 * (sumTo k + (k + 1)) = (k + 1) * (k + 2) from
        (Nat.mul_add 2 (sumTo k) (k + 1)).trans
          ((congrArg (· + 2 * (k + 1)) ih).trans
            ((Nat.add_mul k 2 (k + 1)).symm.trans
              (Nat.mul_comm (k + 2) (k + 1)))))
    n
```

Read it inside out and it is the hand proof. `Nat.rec` is induction. `rfl` is the base case. `fun k ih => …` is "assume P(k)". Each `.trans` is one `=` in the chain. `congrArg` is "apply the same operation to both sides". `#print two_mul_sumTo` shows the term the tactic version actually produced; it is longer, but it has the same shape.

**From source text to verdict.** Only the last step is trusted:

```text
  Source text        theorem two_mul_sumTo … := by induction n with …
       │
┌ ─ ─ ─│─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ┐
  UNTRUSTED · builds the term
│      ▼                                                               │
  Parser             turns characters into syntax trees
│      ▼                                                               │
  Elaborator         unfolds notation, fills implicit arguments,
│                    resolves type classes, runs tactics               │
                     (induction, rw, calc), compiles recursion
│                    to recursors                                      │
└ ─ ─ ─│─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ┘
       ▼
  Core term          Nat.rec (motive := …) rfl (fun k ih => …) n
       │
┌──────│───────────────────────────────────────────────────────────────┐
│ TRUSTED · checks the term                                            │
│      ▼                                                               │
│ Kernel             infers the term's type with a few typing rules;   │
│                    reduces both types (β, δ, ι) and compares them    │
└──────┬──────────────────────────────┬────────────────────────────────┘
       │ types match                  │ types differ
       ▼                              ▼
  Accepted: the theorem is proved    Rejected: an error; nothing is added
```

Everything in the untrusted zone can be replaced, rewritten, or written by an AI. None of it can make a false proof pass, because its only output is a term that the kernel checks.

> **MiniLean:** draws the same line in its source. Four modules are trusted (`Level`, `Expr`, `Env` and `Kernel`, about 745 lines). Name resolution, the tactics and the DSL are not (about 650 lines): everything they produce is checked ([MiniLean §2](minilean.md#s2)).

[↑ Contents](#contents)

## 4. Why a type is a statement and a term is a proof {#s4}

In Lean, a proposition is a type, and a proof of it is any term of that type. This is the **Curry–Howard correspondence**. The type of `two_mul_sumTo` is literally the statement ∀ n, 2 · S(n) = n(n + 1), and the term from [section 3](#s3) is an inhabitant of it.

The correspondence is not a metaphor. Each logical connective *is* a type former, and the rules for using it are the rules for using that type:

| Logic | Lean type | A proof is… |
| --- | --- | --- |
| A implies B | `A → B` (function type) | a function turning proofs of A into proofs of B |
| for all x : X, P x | `(x : X) → P x` (dependent function, Π) | a function taking any x to a proof of P x |
| A and B | `And A B` (a structure) | a pair: a proof of A and a proof of B |
| A or B | `Or A B` (inductive, two constructors) | a proof of A or a proof of B, tagged with which |
| there exists x, P x | `Exists P` (inductive) | a witness x and a proof of P x |
| false | `False` (inductive, no constructors) | impossible to build: there is nothing to build it with |
| not A | `A → False` | a function that would turn any proof of A into the impossible |
| a equals b | `Eq a b` (inductive family) | `Eq.refl`, only when a and b compute to the same thing |
| induction on ℕ | `Nat.rec` | (a primitive, generated from `Nat`) |

**One construction does most of the work.** The dependent function type Π covers both ∀ and → (an implication is a ∀ whose bound variable is never used). In the original Calculus of Constructions, Π is the *only* way to form propositions, and it is enough to define all the other connectives ([Wikipedia: Calculus of constructions](https://en.wikipedia.org/wiki/Calculus_of_constructions)). Lean uses a variant with inductive types added, the Calculus of Inductive Constructions, so `And`, `Or`, `Exists` and `Eq` are ordinary inductive declarations rather than encodings.

**Where first-order logic fits.** Our theorem is a sentence of first-order arithmetic: it quantifies only over numbers. In first-order Peano arithmetic, induction has to be an *axiom schema*, one axiom for each formula. Lean's logic is higher order. `Nat.rec` quantifies over the `motive`, which is any predicate at all, so a single theorem replaces the whole schema. First-order logic is a fragment of what Lean can say, and our proof lives inside that fragment.

**Two further properties of Lean's logic matter here.**

- **It is constructive at the core.** A proof of "A or B" must say which. Classical reasoning, such as the law of excluded middle, comes from three named axioms: `propext`, `Quot.sound` and `Classical.choice` ([Lean and AI Formalization §1](lean-ai-formalization.md#s1)). `#print axioms` tells you which of them a proof used. Ours uses only `propext`, and only through two library lemmas ([section 2](#s2)).
- **Types are stratified.** `Prop` is `Sort 0`, `Type` is `Sort 1`, and so on up. The hierarchy is there for consistency. If `Type` were allowed to contain itself, you could build a term of type `False` (Hurkens' paradox; [MiniLean4](https://learn.h5i.dev/), Appendix C), and every statement would be provable.

**Curry–Howard in action in this article.** The correspondence is explained here, but it does its work in three other places:

- **[Section 2](#s2), `sumTo_eq`:** `Nat.mul_div_cancel_left (sumTo n) two_pos` passes the proof `two_pos : 0 < 2` as an argument, exactly as `sumTo n` is passed, and `.symm` is a function from proofs of `a = b` to proofs of `b = a`. Using a lemma is applying a function.
- **[Section 3](#s3), the whole proof as one term:** `Nat.rec (motive := …) rfl (fun k ih => …) n` is the hand proof written as a program. `Nat.rec` is induction, `fun k ih =>` is "assume P(k)", `rfl` is the evidence for an equation that holds by computation.
- **[Section 5](#s5), the kernel:** checking the proof *is* inferring the term's type and comparing it with the statement. Nothing else is checked.

So "is this proof valid?" becomes "does this term have this type?" That question can be answered mechanically, and [section 5](#s5) shows how.

> **MiniLean:** the same picture with a single binder, Π. [Stage 6](https://vwulf.github.io/ettuge/FP/minilean-literate/MiniLean/Walkthrough/S6_CurryHoward/) checks that `∀ (n : Nat), NatEq n n` is a `Prop` and that `Type : Sort 2`. Declaring `Type : Type` is refused ([MiniLean §7](minilean.md#s7)). The same page now proves two theorems as terms, with no tactics: modus ponens as function application (`h a`), and `succ_add` as a hand-written `Nat.rec` with one `Eq.rec` for the step.

[↑ Contents](#contents)

## 5. How the kernel checks the proof {#s5}

The kernel does not search for a proof. It is given a finished term and a claimed type, and it runs a deterministic algorithm to check that they match. If they do, the proof is valid. If not, Lean reports an error.

**The rules.** The kernel works with judgments of the form Γ ⊢ t : T, read "in context Γ, the term t has type T". A handful of rules generate all valid judgments. Three carry almost all the weight:

```text
    Γ, x : A ⊢ b : B                 Γ ⊢ f : Πx:A. B    Γ ⊢ a : A           Γ ⊢ t : A    A ≡ B
 ─────────────────────── (λ)        ───────────────────────────── (app)    ───────────────── (conv)
  Γ ⊢ (λx. b) : Πx:A. B                   Γ ⊢ f a : B[a/x]                     Γ ⊢ t : B
```

In logical terms, the first rule says that to prove ∀ x, B, you prove B for an arbitrary x. The second says that from ∀ x, B and a particular a, you get B for that a. The third, the **conversion rule**, says that a proof of A is also a proof of B whenever A and B compute to the same thing. That third rule is where `rfl` gets its power.

**Definitional equality.** The relation A ≡ B is checked by reducing both sides with a few rewriting steps until they match:

| Reduction | What it does | Example in our proof |
| --- | --- | --- |
| β (beta) | apply a function to its argument | `(fun m => 2 * sumTo m = …) 0` becomes `2 * sumTo 0 = …` |
| δ (delta) | unfold a definition by name | `sumTo` unfolds to its `Nat.rec` term |
| ι (iota) | run a recursor on a constructor | `Nat.rec z s (succ k)` becomes `s k (Nat.rec z s k)` |
| ζ (zeta) | substitute a `let` | (not used here) |
| η (eta) | `fun x => f x` equals `f` | (not used here) |

Lean's kernel adds two practical extras: number literals are computed with fast big-integer arithmetic instead of unary `succ` chains, and any two proofs of the same proposition count as equal (definitional proof irrelevance).

> **MiniLean:** has only β, δ and ι, with no literals and no proof irrelevance. Its `#mini_trace` prints every step: [stage 7](https://vwulf.github.io/ettuge/FP/minilean-literate/MiniLean/Walkthrough/S7_Computation/) shows `add two two` taking δ, β, β, ι, β, β and stopping at `Nat.succ …`.

**Checking `two_mul_sumTo'` by hand.** Here is what the kernel does with the term from [section 3](#s3):

1. **Look up `Nat.rec`.** Its type is the induction principle. Plugging in the motive m ↦ (2 · sumTo m = m(m + 1)) fixes what the two cases must prove (rule app, plus β).
2. **Check the base case.** It needs `rfl : 2 * sumTo 0 = 0 * (0 + 1)`. `rfl` has type `x = x`. The kernel reduces `2 * sumTo 0`: δ unfolds `sumTo`, ι picks the `zero` case, and the literal arithmetic gives `0`. The right side `0 * (0 + 1)` also gives `0`. The two sides match, so the conversion rule accepts it.
3. **Check the step.** It needs a function of type (k : Nat) → P k → P (k + 1). By rule λ it checks the body with `k` and `ih` in the context. The body's stated type uses `sumTo k + (k + 1)`; the kernel confirms by δ and ι that this is what `sumTo (k + 1)` means. Each `.trans` link is then checked by rule app: the right side of one equation must be definitionally equal to the left side of the next.
4. **Check the result.** `Nat.rec … n` has type `motive n`, which β-reduces to `2 * sumTo n = n * (n + 1)`, the type the theorem claims. Accepted.

No step needs insight. Each is a lookup, a substitution, or a reduction followed by a syntactic comparison. That is why a kernel can be small. The MiniLean4 book builds one for this type theory, with its tactics and parser, in under three thousand lines of Rust with no dependencies ([MiniLean4](https://learn.h5i.dev/)). Its core idea: tactics only produce terms for the kernel to check, so a bug outside the kernel can stop a proof but should not let a false theorem through.

> **MiniLean:** is such a kernel, written in Lean 4. `infer` in [`MiniLean.Kernel`](https://vwulf.github.io/ettuge/FP/minilean-literate/MiniLean/Kernel/) has one case per typing rule above, `isDefEq` is the conversion rule, and `whnfStep?` takes one β, δ or ι step. [Stage 8](https://vwulf.github.io/ettuge/FP/minilean-literate/MiniLean/Walkthrough/S8_Kernel/) shows its verdicts: it accepts 2 · sumTo 3 = 12, rejects 13, and rejects a true lemma offered as a proof of the wrong statement.

**One honest wrinkle.** In theory, Lean's definitional equality is not fully decidable. Proof irrelevance interacts with certain inductive types in a way that can make the check fail to terminate or behave non-transitively (Abel and Coquand). In practice this almost never arises ([Lean and AI Formalization §1](lean-ai-formalization.md#s1)). When it does, the kernel rejects or times out. It does not accept a false proof.

[↑ Contents](#contents)

## 6. Who checks the checker {#s6}

Trust in Lean narrows to two questions. Is the logic consistent? Is the kernel a correct implementation of it? Since October 2026 both have machine-checked answers, and both answers end in set theory.

**Question 1: is the logic consistent?** Consistency means no closed term has type `False`. Gödel's second incompleteness theorem says a system strong enough for arithmetic cannot prove its own consistency. So this cannot be settled inside Lean alone. It has to be settled in a stronger system. Mario Carneiro's model of Lean's type theory does this in set theory: every type becomes a set, every term an element, and `False` becomes the empty set. If set theory (ZFC plus one inaccessible cardinal per universe level; see [6.1](#s6-1)) is consistent, so is Lean. This is the same footing as ordinary paper mathematics, which also rests on set theory. For a small kernel, MiniLean4 proves the simpler version directly: its Appendix D shows that no closed term inhabits "for all P, P" ([MiniLean4](https://learn.h5i.dev/)).

**Question 2: is the kernel a correct implementation?** This is the question that failed in 2026. The logic was sound; the C++ code was not.

| Date (2026) | Event |
| --- | --- |
| Oct 15 | Lean v4.35.0 ships with verified kernels |
| Aug 21 | Lean v4.33.1 ships the fixes |
| Jul 30 – Aug 20 | OpenAI runs security-focused AI over the kernel; several more implementation bugs are found and fixed |
| Jul 28 | Kiran Gopinathan reduces the exploit to a small proof of `False` (issue #14576): nested inductive types lost phantom type parameters. A fix follows within an hour |
| Jul 25 | Ramana Kumar publishes an AI-assisted "disproof" of the Collatz conjecture that Lean accepts; he then finds Lean would accept `False` itself |

Source: [Lean and AI Formalization §11](lean-ai-formalization.md#s11). The episode shows the system working as designed. The bug was in roughly the one place a bug could matter, it was found by people using AI, and it was fixed in days.

**The answer: several independent kernels, one of them proved correct.** Lean now ships with more than one checker, so a proof is only as weak as a bug that all of them share:

| Kernel | Written in | Assurance |
| --- | --- | --- |
| con-leche | Lean | Proved consistent: every environment it accepts has a model in set theory (Carneiro's model). Implemented and proved by Claude under Joachim Breitner's supervision |
| con-ron | Rust | A translation of con-leche, proved via Aeneas to refine its algorithm |
| lean4lean | Lean | Follows the C++ kernel closely; verification expected within months |
| nanoda | Rust | Independent implementation, not verified |
| Official (`leanchecker`) | C++ | Tested; built with a hardened allocator |

Source: [Lean and AI Formalization §11](lean-ai-formalization.md#s11). `lake check --paranoid` runs them all. con-leche checks all of Mathlib in about 100 seconds on eight threads.

> **MiniLean:** is one more independent checker for this particular proof: written separately, with no shared code, and small enough to read. A checker must also refuse, so its [rejection tests](minilean.md#s7) pin five refusals: a false equation, `Type : Type`, a non-positive type, an oversized field, and data computed from a proof of a disjunction ([stage 9](https://vwulf.github.io/ettuge/FP/minilean-literate/MiniLean/Walkthrough/S9_Checkers/)).

**Isn't Lean checking Lean circular?** Partly, and the circle is small and can be inspected. con-leche's correctness proof is a Lean proof, so it was itself checked by a kernel. What that proof shows is a mathematical statement: "whatever this checker accepts has a set-theoretic model". The remaining trust is narrow and spelled out:

- the consistency of the set theory behind the model;
- the kernel that checked con-leche's proof;
- the compilers and runtimes (including the big-number library) used to build each checker. Running con-leche on the Lean toolchain and con-ron on the Rust toolchain makes a shared compiler bug unlikely.

**Two gaps no kernel closes.** A kernel checks the term it is given against the statement it is given. Metaprograms can, in principle, make what you read in the editor differ from what the kernel checked. Comparator closes that gap: it re-checks the exported declarations, in a sandbox, against a held-out copy of the statement ([Lean and AI Formalization §11.1](lean-ai-formalization.md#s11-1)). The last gap is **statement fidelity**: does `2 * sumTo n = n * (n + 1)` really say what you meant? Only a human can judge that. For our theorem it takes a careful look at a few lines. For a research theorem it can take serious expert reading.

**Both checks, for this article.** The statement is frozen in [`challenge/Challenge.lean`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/no-magic/challenge/Challenge.lean): the definition of `sumTo` and the three theorem statements, with `sorry` in place of the proofs. On every change, CI runs

```text
lake comparator --paranoid --config comparator.json
```

which builds the proofs in a sandbox and accepts only if each theorem states exactly what `Challenge.lean` states, about exactly that `sumTo`, using no axiom but `propext`, and every bundled kernel agrees. A check that never fails proves nothing, so CI also runs three **negative controls**, each of which must be rejected, and each is, for the right reason:

| Negative control | Comparator's verdict |
| --- | --- |
| `sumTo_eq` claims `n * n / 2` instead | statements do not match: `NoMagic.sumTo_eq` |
| `sumTo` adds `k` instead of `k + 1`, statement unchanged | definitions do not match: `NoMagic.sumTo` (its compiled body, `sumTo._f`) |
| no axioms permitted | illegal axiom: `propext` |

The run's versions, exit codes and file hashes are kept as a JSON report with each CI run.

**What the reader still has to check.** Comparator only moves the question to `Challenge.lean`, which is short on purpose. Reading it against the mathematics comes down to two questions:

1. **Is `sumTo` really 1 + 2 + … + n?** The definition is part of the statement: `sumTo 0 = 0` and `sumTo (k + 1) = sumTo k + (k + 1)`. The second negative control shows why it matters. A one-character change makes it 0 + 1 + … + (n − 1), the theorem about it is false, and nothing in the proof's own file would have told you; only the comparison with the frozen definition does.
2. **What does `/` mean?** On `Nat` it rounds down: `7 / 2 = 3`. So `n * (n + 1) / 2` equals the paper formula only when n(n + 1) is even; otherwise it silently rounds. It always is even, since one of n and n + 1 is, so the statement is the formula we mean. But the clean statement is `two_mul_sumTo`, `2 * sumTo n = n * (n + 1)`, with no division at all. When a formal statement contains truncating division, subtraction on `Nat` (where `3 - 5 = 0`) or a default value, look for the version without it.

These are this proof's versions of the questions every formal statement raises: are the definitions the intended ones, and do the operations mean what they mean on paper?

**The trust stack.** Every layer of trust ends in mathematics:

```text
┌──────────────────────────────────────────────────────────────────────┐
│ Your statement: 2 * sumTo n = n * (n + 1)                            │
│ Checked by a person reading it: does it say what you meant?          │
└──────────────────────────────────┬───────────────────────────────────┘
                                   ▼ rests on
┌──────────────────────────────────────────────────────────────────────┐
│ Elaborator, tactics, AI provers                                      │
│ Untrusted. Comparator re-checks the exported result against a        │
│ held-out statement                                                   │
└──────────────────────────────────┬───────────────────────────────────┘
                                   ▼
┌──────────────────────────────────────────────────────────────────────┐
│ Kernel implementations                                               │
│ Five independent checkers; con-leche is proved to accept only what   │
│ has a model                                                          │
└──────────────────────────────────┬───────────────────────────────────┘
                                   ▼
┌──────────────────────────────────────────────────────────────────────┐
│ Type theory (Lean's Calculus of Inductive Constructions)             │
│ Consistent because it has a model in set theory (Carneiro)           │
└──────────────────────────────────┬───────────────────────────────────┘
                                   ▼
╔══════════════════════════════════════════════════════════════════════╗
║ Set theory (ZFC plus inaccessible cardinals)                         ║
║ The same foundation paper mathematics rests on                       ║
╚══════════════════════════════════════════════════════════════════════╝

Gödel: no system proves its own consistency, so each layer leans on the one below it.
```

Only the top layer needs human judgment. Each layer below it is a mathematical claim, and each claim is checked by the layer beneath.

### 6.1 Sidebar: why Lean is not ZFC, and where the extra cardinals come from {#s6-1}

ZFC is first-order logic plus axioms about one kind of object, the set. Lean is a type theory, and its design choices differ from ZFC's on purpose:

- **Types, not untyped sets.** In ZFC, "3 ∈ π" is a legitimate (meaningless) question. In Lean it does not type-check.
- **Proofs are objects.** A ZFC proof is a derivation outside the theory. A Lean proof is a term inside it, which a kernel can check.
- **Computation is built in.** `rfl` proves `2 * sumTo 0 = 0` by computing. ZFC has no notion of computation.
- **Induction is generated.** Declaring `Nat` produces `Nat.rec`. In ZFC, ℕ is a particular set and induction is a theorem about it.

**The universes.** Lean has a tower of types of types: `Prop`, `Type 0`, `Type 1`, …, with each `Type u` living in `Type (u+1)`. To model `Type u` as a set, you need a set closed under everything you can build inside it: function spaces, power sets, and unions of families indexed by its members. Such a set is a **Grothendieck universe**.

A Grothendieck universe exists exactly when there is a **strongly inaccessible cardinal** κ. Such a cardinal is uncountable, *regular* (not a union of fewer than κ smaller sets) and a *strong limit* (if λ < κ then 2^λ < κ). The sets of rank below κ then form a model of all of ZFC. That is exactly why ZFC cannot prove such a κ exists: it would prove its own consistency, which Gödel's second theorem forbids. So the existence of inaccessibles has to be added as an axiom.

**The model.** In Mario Carneiro's model (his 2019 thesis, *The Type Theory of Lean*), `Prop` becomes the two truth values, and each `Type u` becomes the universe at the (u+1)-th inaccessible. Any single proof uses only finitely many universe levels, so Lean's consistency follows from ZFC plus "there are n inaccessible cardinals", for each finite n. This is a strictly stronger assumption than ZFC alone. Mathematicians have used it since Grothendieck brought universes into algebraic geometry in the 1960s. Elementary results like our sum formula do not need it. *(To verify against the thesis before this page leaves WIP.)*

[↑ Contents](#contents)

## 7. No magic {#s7}

Followed all the way down, "Lean proved 1 + 2 + ⋯ + n = n(n + 1)/2" unpacks into a chain of ordinary mathematical facts:

1. The theorem is a **type**, built from Π, `Eq` and `Nat`.
2. The proof is a **term**, built from `Nat.rec` (induction), `Eq.refl` (equality) and a few lemmas that are themselves terms of the same kind.
3. Each of those primitives is **generated by a fixed recipe** from two short inductive declarations. Induction comes from what `Nat` is; it is not assumed separately.
4. The kernel **checks** the term with a handful of typing rules and reductions. It is a small, deterministic algorithm. [MiniLean](minilean.md)'s version is about 745 lines of Lean.
5. The kernel's **correctness** is a theorem: con-leche accepts only what has a model in set theory, and that proof was itself machine-checked.
6. The **logic's consistency** rests on set theory, the same foundation that paper mathematics uses.

Every layer is math, described in a way a machine can check. The tactics, the elaborator, the editor and the AI that may have written the proof all sit *outside* this chain. They can make finding a proof easier or harder, but they cannot make a false proof pass. What is left to trust is set theory, a small amount of code checked several independent ways, and your own reading of the statement. That is less than a paper proof asks you to trust.

To see each of these layers as running code, follow the same proof through [MiniLean](minilean.md) and its companion, [No Magic, implemented](https://vwulf.github.io/ettuge/FP/minilean-literate/).

[↑ Contents](#contents)

## Tool and computational resource disclosure {#tool-and-computational-resource-disclosure}

Claude Opus 5.5 (Anthropic), used through Claude Code, was used extensively to write the Lean code and to draft and revise this page, at the author's direction; the commits record this. Lean checks the proofs; the prose around them is not machine-checked. The author takes responsibility for the content. This statement follows the [Leiden Declaration](https://arxiv.org/abs/2609.35334) and Tao's [Mathematics in the age of AI](https://arxiv.org/abs/2608.16753): say openly which tools were used and for what, and keep credit and responsibility with humans. The AI system is therefore acknowledged here rather than listed as an author.

[↑ Contents](#contents)

## References {#references}

- [Lean (proof assistant)](https://en.wikipedia.org/wiki/Lean_(proof_assistant)), Wikipedia, especially the Artificial intelligence section
- [Calculus of constructions](https://en.wikipedia.org/wiki/Calculus_of_constructions), Wikipedia, General traits
- [Lean and AI Formalization](lean-ai-formalization.md), §1 (foundations) and §11 (kernel trust)
- [MiniLean4](https://learn.h5i.dev/), Hideaki Takahashi: a Lean-style kernel in Rust, built up chapter by chapter
- [MiniLean: The No Magic Proof in a Kernel You Can Read](minilean.md): this proof, checked by a small type checker written in Lean 4, with a feature-by-feature comparison to Lean
- [No Magic, implemented](https://vwulf.github.io/ettuge/FP/minilean-literate/): the companion, walking the proof through MiniLean stage by stage, with every kernel module's source
- [No Magic, Top Down](minilean-paper.pdf) (PDF): the paper version, from the calculation down to MiniLean's kernel rules, every formula linked to its line of Lean, with full references
- [No Magic, compiled](https://vwulf.github.io/ettuge/FP/no-magic-literate/): the companion for this article, one stage per page, with Lean's own output
- [Mathematics in Lean](../Deep-Dives/textbooks/mathematics-in-lean), Jeremy Avigad and Patrick Massot, textbook breakdown; §5.2 proves this article's theorem with Mathlib (`sum_id`), chapter 3 teaches the connectives of [section 4](#s4) as proof moves, and §6.3 builds inductive types like `Nat` from scratch ([online](https://leanprover-community.github.io/mathematics_in_lean/))
- [Functional Programming in Lean](../Deep-Dives/textbooks/functional-programming-in-lean), textbook breakdown; chapter 3 (propositions and proofs) and chapter 9 (tactics and induction) are the natural next reading
- Mario Carneiro, *The Type Theory of Lean* (MS thesis, Carnegie Mellon, 2019)
