# MiniLean: The No Magic Proof in a Kernel You Can Read

*Started Nov 26, 2026 · last updated Nov 30, 2026 · Vishwas*

> MiniLean lives in the repo as [`src/main/lean/minilean`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/minilean), about 1,400 lines of Lean 4. It builds with Lean 4.36.0, and the build checks every proof on this page with MiniLean's own kernel. Its companion, [No Magic, implemented](https://vwulf.github.io/ettuge/FP/minilean-literate/), walks the sum formula through MiniLean stage by stage, with the kernel's source alongside. [How a Theorem Prover Is Written](minilean-step-by-step.md) goes one level deeper: it follows one proof through MiniLean's code, function by function. The paper version, [No Magic, Top Down](minilean-paper.pdf) (PDF, 10 pages), writes the same development as mathematics: the proof line by line, then the tactics, typing rules, reduction and conversion as inference rules, each linked to the Lean it was read from.

> **New to the terms?** [A Short Primer](lean-primer.md) defines the words used here (β, δ, ι, whnf, de Bruijn indices, judgments, motive, model, …) in a page.

<!-- section-index:begin -->
## Contents {#contents}

- [Summary](#summary)
- [1. Why a smaller Lean](#s1)
- [2. What MiniLean is](#s2)
  - [2.1 MiniLean keywords used in this article](#s2-1)
- [3. MiniLean and Lean 4, side by side](#s3)
- [4. The No Magic stages, in MiniLean](#s4)
- [5. The sum formula, from nothing](#s5)
  - [5.1 Definitions](#s5-1)
  - [5.2 The lemmas](#s5-2)
  - [5.3 The theorem](#s5-3)
- [6. The DSL](#s6)
- [7. What the kernel refuses](#s7)
- [8. The companion, and what comes next](#s8)
- [Tool and computational resource disclosure](#tool-and-computational-resource-disclosure)
- [References](#references)

*Every heading links to itself: hover (or tap the link icon) and copy the link to share a section.*
<!-- section-index:end -->

## Summary {#summary}

[No Magic](lean-no-magic.md) followed one theorem, 1 + 2 + ⋯ + n = n(n+1)/2, down from a hand proof to Lean's kernel. Its claim was that every layer is ordinary mathematics. Its [companion](https://vwulf.github.io/ettuge/FP/no-magic-literate/) let Lean show each layer. But the last layer, the kernel, was still Lean's own: a large C++ program you are asked to trust, or to replace with one of five independent checkers you are also asked to trust.

This page takes the next step. It builds a **MiniLean**: a type checker for a small dependent type theory, written in Lean 4, following Hideaki Takahashi's book [MiniLean4](https://learn.h5i.dev/). The book builds such a kernel in Rust in under three thousand lines, with no dependencies. MiniLean's trusted kernel is about 745 lines of Lean, small enough to read in an afternoon. It checks the *same* theorem, defined and proved from nothing.

The comparison is the point. Section 3 lists, row by row, what Lean 4 has and MiniLean leaves out. Every row MiniLean leaves out is something that makes Lean pleasant to use. None of them is needed to check the proof.

[↑ Contents](#contents)

## 1. Why a smaller Lean {#s1}

"Trust the kernel" is only reassuring if the kernel is something you could, in principle, read. Lean's is small *for what it does*. It handles mutual and nested inductive types, quotients, efficient arithmetic on number literals, and a decade of engineering for speed. It is still not something most readers will audit.

MiniLean is built to be read. It keeps only what a proof checker needs, and it implements each piece in the simplest way that works. Speed doesn't matter here. It answers a concrete question: **what is the least machinery that can still check 2 · S(n) = n(n+1)?**

Writing it in Lean 4 rather than Rust has two benefits for this series:

- The same Lean project can hold the kernel, the proof it checks, and the tests, and `lake build` runs all three.
- Lean 4 can *also* check the sum formula. So each step can be shown twice, once by Lean and once by MiniLean, with the same expected answer.

[↑ Contents](#contents)

## 2. What MiniLean is {#s2}

MiniLean follows the structure of the MiniLean4 book. Each part below is one module of the implementation, with its size. The first four are the trusted kernel (about 745 lines). The rest is front end, which the kernel does not trust (about 650 lines).

1. **Universes** (book chapter 13; `Level.lean`, 110 lines). Levels built from `0`, successor, `max`, `imax` and parameters, so `Prop = Sort 0` and `Type = Sort 1`. The hierarchy is what blocks Hurkens' paradox (book Appendix C). Two levels are equal when they have the same value for every value of their parameters; trying values up to a bound set by the levels' constants decides it.
2. **Terms** (chapters 2 and 11; `Expr.lean`, 180 lines). Sorts, bound variables as de Bruijn indices, constants, application, λ and Π. To go under a binder, the checker replaces its bound variable with a fresh *free* variable, so every term it works on has no dangling indices and substitution never needs to shift them. (This "locally nameless" style is what Lean's kernel does too.)
3. **The environment** (`Env.lean`, 62 lines). An ordered list of definitions, theorems, inductive types, constructors and recursors. Nothing joins it except through the kernel's checks.
4. **The kernel** (chapters 3, 5, 7–9 and 12; `Kernel.lean`, 393 lines).
    - `whnf` reduces by β (apply a function), δ (unfold a definition) and ι (run a recursor on a constructor). `isDefEq` reduces both sides and compares.
    - `infer` computes a term's type, one case per typing rule.
    - `addInductive` checks an inductive declaration and *generates* its recursor and ι-rule by the book's fixed recipe. `Nat` and `Eq` are just two such declarations.
5. **Names** (`Surface.lean`, 68 lines). Resolves each name to a bound variable, a local or a constant.
6. **Tactics** (chapter 10; `Tactic.lean`, 240 lines). `intro`, `exact`, `refl`, `show`, `induction` and `rw`. Each turns a goal into new goals plus a way to build the old goal's proof from theirs. Tactics are outside the trusted part: the kernel checks the term they build.
7. **The DSL** (`DSL.lean`, 338 lines). Lean 4 commands that feed all of the above (section 6).

There is deliberately no elaborator, unifier, type-class search, pattern-match compiler or axiom. Section 6 explains how terms are written without them.

> **Step by step:** [How a Theorem Prover Is Written](minilean-step-by-step.md) follows one proof through these modules in the order they run: the DSL and Lean's parser ([§1–2](minilean-step-by-step.md#s1)), names to de Bruijn indices ([§3](minilean-step-by-step.md#s3)), tactics as goal-to-goals-plus-builder functions ([§5](minilean-step-by-step.md#s5)), the kernel's `infer`, `whnf` and `isDefEq` ([§6](minilean-step-by-step.md#s6)), and the environment ([§7](minilean-step-by-step.md#s7)). Its [pipeline table](minilean-step-by-step.md#pipeline) names the function behind each step.

### 2.1 MiniLean keywords used in this article {#s2-1}

The same idea as the [keywords table in No Magic](lean-no-magic.md#s2-1), for MiniLean. The last column gives the nearest Lean 4 form, so you can read MiniLean code next to the Lean version.

**Terms**

| Keyword | What it does | Lean 4 |
| --- | --- | --- |
| `Prop`, `Type`, `Sort u` | the universes: `Prop` is `Sort 0`, `Type` is `Sort 1` | same |
| `name.{u, v}` | gives a constant's universe levels explicitly, as in `Eq.{1}` or `Nat.rec.{1}`. MiniLean never infers them | same syntax, but Lean usually infers the levels |
| `f a b` | application: `f` applied to `a`, then to `b` | same |
| `A → B` | function type; a `∀` whose body does not mention the variable | same |
| `λ (x : A) => t` | a function. The binder type must be written | `fun x => t`; the type can often be left out |
| `∀ (x : A), B` | dependent function type: a proof of it is a function from `x` to a proof of `B` | same; the type can often be left out |
| `(x y : A)` | explicit arguments, after a name or in `λ` and `∀`. MiniLean has no implicit `{x}` or instance `[x]` arguments, so every argument is written | also `{x}` and `[inst]` |

**Commands**

| Keyword | What it does | Lean 4 |
| --- | --- | --- |
| `mini_inductive` | declares an inductive type. The kernel checks positivity and universes, then generates `I.rec` | `inductive` |
| `mini_def` | declares a definition. No pattern matching or recursive calls: recursion is written with `I.rec` | `def` |
| `mini_theorem … := term` | declares a theorem proved by a term | `theorem` |
| `mini_theorem … := by …` | declares a theorem proved by a tactic script | `theorem … := by …` |
| `mini_open I` | lets `I.c` be written `c` | `open I` |
| `#mini_check t` | shows the type the kernel infers for `t` | `#check` |
| `#mini_reduce t` | shows the normal form of `t` | `#reduce` |
| `#mini_print name` | shows a declaration: its type, and its value or recursor | `#print` |
| `#mini_trace t` | shows each β, δ or ι step that `whnf` takes on `t` | nothing built in |
| `#mini_expr t` | shows `t` as the kernel stores it, with de Bruijn indices | nothing built in |
| `#mini_verdict … := term` | reports whether the kernel accepts the term, without failing the build | an `example` checked with `#guard_msgs` |
| `mini_statement t (binders) : statement` | freezes a statement without a proof, after checking it is a proposition ([§7](#s7)) | a `theorem … := sorry` in a challenge file |
| `#mini_compare C against S` | checks that module `S` proves exactly the statements frozen in module `C`, about identical definitions ([§7](#s7)) | `lake comparator` |
| `#guard_msgs` | Lean's own command, used here to pin each output above, so the build fails if one changes | same |

**Tactics**

| Keyword | What it does | Lean 4 |
| --- | --- | --- |
| `by` | starts a tactic script | same |
| `intro x y` | moves `∀` variables or `→` premises into the context, by name | same |
| `exact t` | closes the goal with the term `t` | same |
| `refl` | closes `Eq a b` when `a` and `b` compute to the same term; builds `Eq.refl` | `rfl` |
| `show T` | replaces the goal with `T`, after checking that `T` is definitionally equal to it | same |
| `induction n` | splits the goal into one goal per constructor of `n`'s type and builds `I.rec`. In each step goal, `intro k ih` names the variable and the induction hypothesis | `induction n with \| zero => … \| succ k ih => …` |
| `rw [h, ← h']` | rewrites with `h` left to right, then `h'` right to left; builds `Eq.rec`, and closes the goal by `refl` if it can. Finds the first match by plain one-way matching, so arguments sometimes have to be given (`mul_comm (add k two) (succ k)`) | same, but Lean finds the match by unification |
| `·` | focuses on the first remaining goal | same |

[↑ Contents](#contents)

## 3. MiniLean and Lean 4, side by side {#s3}

MiniLean against Lean 4.36, the version the No Magic project builds with. "Kernel" marks what the trusted checker itself must handle. "Front end" marks conveniences that run *before* the kernel and produce plain terms for it.

| Feature | Lean 4 | MiniLean | Where it lives |
| --- | --- | --- | --- |
| Term formers | sort, bound/free/meta variables, constant, application, λ, Π, `let`, literals, projection, metadata | sort, bound variable, free variable, constant, application, λ, Π | kernel |
| Variable representation | de Bruijn indices plus locally nameless free variables | the same: de Bruijn indices, plus free variables while checking | kernel |
| Universes | `Sort u` with `succ`, `max`, `imax`, universe polymorphism | the same levels; universe arguments are always written out | kernel |
| β, δ, ι reduction | yes | yes | kernel |
| ζ reduction (`let`) | yes | no `let` at all | kernel |
| η for functions | yes | no | kernel |
| η for structures | yes | no structures | kernel |
| Definitional proof irrelevance | yes | no; equal proofs are not identified | kernel |
| Number literals | built-in, with GMP arithmetic | none: `2` is `succ (succ zero)` | kernel |
| Inductive types | mutual, nested, indexed families | single inductive types, with parameters and indices; a recursive field must be exactly `I params idx` | kernel |
| Recursors | generated | generated by the book's recipe | kernel |
| Quotients | `Quot` built in | none | kernel |
| Axioms | `propext`, `Quot.sound`, `Classical.choice` | none | kernel |
| Structural recursion and `match` | compiled to recursors (`Nat.brecOn`, `Nat.below`) | none: recursors are written directly | front end |
| Notation (`*`, `+`, `=`, numerals) | user-extensible syntax | none: plain applications | front end |
| Implicit arguments and unification | yes | none: every argument explicit | front end |
| Type classes and instances | yes | none | front end |
| Tactics | hundreds, user-extensible | `intro`, `exact`, `refl`, `show`, `induction`, `rw` | front end |
| Surface language | Lean's parser and elaborator | a Lean 4 DSL (section 6) | front end |
| Implementation | C++ kernel, Lean front end | Lean 4, one Lake project: a 745-line kernel and a 650-line front end | both |
| Independent checkers | five, run by `lake check --paranoid` | none; MiniLean is itself a second checker for this one proof | both |
| Consistency | modelled in ZFC plus inaccessible cardinals (Carneiro) | consistency of the book's core system: book Appendix D | both |

Two things follow from this table.

**Everything in the "front end" rows is a convenience.** The No Magic companion showed Lean's front end turning `2 * sumTo n` into `HMul.hMul …` and a `match` into `Nat.brecOn`. MiniLean has no front end, so its terms are already in the form those stages produce. The proof is longer to write and identical in substance.

**MiniLean's proof uses no axioms.** Lean's proof reported one axiom, `propext`, which came in through the core library's proofs of `Nat.add_mul` and `Nat.mul_div_cancel_left`. MiniLean has no axioms to use. Every lemma below is proved by induction from the recursors, so the axiom list is provably empty.

[↑ Contents](#contents)

## 4. The No Magic stages, in MiniLean {#s4}

The companion walked through nine stages. Here is what each becomes when the checker is MiniLean.

| Stage (No Magic, compiled) | In MiniLean |
| --- | --- |
| 1. Surface syntax | DSL terms; no notation, so this stage and stage 2 coincide |
| 2. Notation removed | nothing to remove: `mul two (sumTo n)` is already plain |
| 3. Tactics become terms | the same, on a smaller scale: six tactics, each a term builder you can read |
| 4. Recursion becomes a recursor | skipped: `add`, `mul` and `sumTo` are written with `Nat.rec` from the start |
| 5. The primitives | the same idea, now visible as code: the recursor generator *is* the recipe |
| 6. Curry–Howard | the same: `∀` is Π, and the theorem is a function from `n` to a proof; two proofs are also written directly as terms ([§5.3](#s5-3)) |
| 7. Computation | β, δ and ι only; each `refl` that checks is a run of `whnf` |
| 8. The kernel alone | this is all of MiniLean: `check env decl` accepts the proof and rejects `2 · S(3) = 13` |
| 9. Checking the checker | MiniLean becomes one more checker, and a second implementation to compare against Lean |

So the MiniLean companion will be shorter in some places and deeper in others. Stages 2 and 4 vanish. Stages 5, 7 and 8 stop being outputs to look at and become functions to read.

> **Step by step:** the same stages, traced through the code for one proof: surface syntax down to `Expr` in [§1–3](minilean-step-by-step.md#s1); tactics becoming terms in [§5.2](minilean-step-by-step.md#s5-2), with `induction` reading its goals off `Nat.rec`'s type in [§5.3](minilean-step-by-step.md#s5-3); computation, each β, δ and ι step, in [§5.4](minilean-step-by-step.md#s5-4); the kernel alone in [§6](minilean-step-by-step.md#s6).

[↑ Contents](#contents)

## 5. The sum formula, from nothing {#s5}

MiniLean starts with an empty environment. Everything the proof needs is declared and checked in order, in one file: [`MiniLean/Prelude.lean`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/minilean/MiniLean/Prelude.lean). Every snippet below is taken from it, and every output shown is pinned with `#guard_msgs`.

### 5.1 Definitions {#s5-1}

Two inductive types:

```lean
mini_inductive Nat : Type where
  | zero : Nat
  | succ : Nat → Nat

mini_inductive Eq.{u} (α : Sort u) (a : α) : α → Prop where
  | refl : Eq.{u} α a a
```

From these, MiniLean's kernel generates the recursors. They come out exactly as Lean's own:

```text
recursor Nat.rec.{w} : ∀ (motive : Nat → Sort w), motive Nat.zero →
  (∀ (x : Nat), motive x → motive (Nat.succ x)) → ∀ (t : Nat), motive t

recursor Eq.rec.{w, u} : ∀ (α : Sort u), ∀ (a : α), ∀ (motive : ∀ (x : α), Eq.{u} α a x → Sort w),
  motive a (Eq.refl.{u} α a) → ∀ (x : α), ∀ (t : Eq.{u} α a x), motive x t
```

Everything else is a *definition*: a term the kernel type-checks once and can then unfold (δ). With no implicit arguments, universe levels are written out (`Nat.rec.{1}` recurses into `Type`):

```lean
mini_def NatEq (a b : Nat) : Prop := Eq.{1} Nat a b

mini_def add (m n : Nat) : Nat :=
  Nat.rec.{1} (λ (k : Nat) => Nat) m (λ (k ih : Nat) => succ ih) n

mini_def mul (m n : Nat) : Nat :=
  Nat.rec.{1} (λ (k : Nat) => Nat) zero (λ (k ih : Nat) => add ih m) n

mini_def sumTo (n : Nat) : Nat :=
  Nat.rec.{1} (λ (k : Nat) => Nat) zero (λ (k ih : Nat) => add ih (succ k)) n

mini_def two : Nat := succ (succ zero)
```

`add` and `mul` recurse on their second argument, as Lean's do, so `add m zero` reduces to `m` and `mul m (succ n)` to `add (mul m n) m`. MiniLean computes with them: `#mini_reduce mul two (sumTo three)` prints `Nat.succ^12 Nat.zero`. (The printer abbreviates long `succ` chains; the term itself is twelve nested `succ`s.)

> **Step by step:** how `add zero zero` reduces to `zero`, one δ, β or ι step at a time, and the `whnfStep?` code that takes each step: [§5.4](minilean-step-by-step.md#s5-4).

### 5.2 The lemmas {#s5-2}

Lean's library supplied `Nat.mul_add`, `Nat.add_mul` and `Nat.mul_comm`. In MiniLean each is proved by induction, with the addition facts it rests on:

| Lemma | Statement | Induction on | Uses |
| --- | --- | --- | --- |
| `zero_add` | 0 + n = n | n | — |
| `succ_add` | succ m + n = succ (m + n) | n | — |
| `add_comm` | m + n = n + m | n | `zero_add`, `succ_add` |
| `add_assoc` | (a + b) + c = a + (b + c) | c | — |
| `mul_add` | a · (b + c) = a · b + a · c | c | `add_assoc` |
| `zero_mul` | 0 · n = 0 | n | — |
| `succ_mul` | succ m · n = m · n + n | n | `add_assoc`, `add_comm` |
| `mul_comm` | m · n = n · m | n | `zero_mul`, `succ_mul` |
| `add_mul` | (a + b) · c = a · c + b · c | — | `mul_comm`, `mul_add` |

A typical one:

```lean
mini_theorem mul_add (a b c : Nat) : NatEq (mul a (add b c)) (add (mul a b) (mul a c)) := by
  induction c
  · refl
  · intro k ih
    show NatEq (add (mul a (add b k)) a) (add (mul a b) (add (mul a k) a))
    rw [ih, add_assoc]
```

The base case is `refl`: both sides compute to `mul a b`. In the step, `show` restates the goal in a form the kernel accepts by computation (it checks that the new statement is definitionally equal to the old), so that `rw` can find the subterms it needs.

> **Step by step:** what `refl`, `show` and `rw` do in the code ([§5.3](minilean-step-by-step.md#s5-3)), and why `show` has to come before `rw`: `rw` matches syntactically, and the subterm it needs appears only after the restatement ([§5.4](minilean-step-by-step.md#s5-4)).

### 5.3 The theorem {#s5-3}

```lean
mini_theorem two_mul_sumTo (n : Nat) : NatEq (mul two (sumTo n)) (mul n (succ n)) := by
  induction n
  · refl
  · intro k ih
    show NatEq (mul two (add (sumTo k) (succ k))) (mul (succ k) (succ (succ k)))
    rw [mul_add, ih, ← add_mul, mul_comm (add k two) (succ k)]
```

It is the hand proof's chain, line for line:

```text
mul two (sumTo (succ k))
  ≡ mul two (add (sumTo k) (succ k))            show: definition of sumTo
  = add (mul two (sumTo k)) (mul two (succ k))  mul_add
  = add (mul k (succ k)) (mul two (succ k))     ih
  = mul (add k two) (succ k)                    add_mul, read backwards
  = mul (succ k) (add k two)                    mul_comm
  ≡ mul (succ k) (succ (succ k))                refl: add k two computes to succ (succ k)
```

Lines marked ≡ cost nothing: the kernel checks them by computing. Lines marked = are rewrites. `rw` closes the goal by `refl` when the two sides become definitionally equal, as Lean's does.

**What the tactics build.** Tactics are untrusted: each script builds an ordinary proof term, and the kernel checks that term. For `zero_add` the term is:

```text
λ (n : Nat) => Nat.rec.{0} (λ (n1 : Nat) => NatEq (add Nat.zero n1) n1)
  (Eq.refl.{1} Nat (add Nat.zero Nat.zero))
  (λ (k : Nat) => λ (ih : NatEq (add Nat.zero k) k) =>
    Eq.rec.{0, 1} Nat k (λ (b : Nat) => λ (h : Eq.{1} Nat k b) => NatEq (Nat.succ b) (Nat.succ k))
      (Eq.refl.{1} Nat (Nat.succ k)) (add Nat.zero k)
      (Eq.rec.{0, 1} Nat (add Nat.zero k) (λ (b : Nat) => λ (h : Eq.{1} Nat (add Nat.zero k) b) => Eq.{1} Nat b (add Nat.zero k))
        (Eq.refl.{1} Nat (add Nat.zero k)) k ih))
  n
```

`induction` became `Nat.rec`. `rw [ih]` became an `Eq.rec` (transport), wrapped around a second `Eq.rec` that flips `ih` around. Nothing else is in it: no axiom, no lemma from anywhere else.

> **Step by step:** how this term is assembled, one tactic and one hole at a time ([§5.2](minilean-step-by-step.md#s5-2)), and the kernel's derivation that checks it ([§6.2](minilean-step-by-step.md#s6-2)).

**Curry–Howard in action.** Every proof above was built by tactics. [Stage 6 of the companion](https://vwulf.github.io/ettuge/FP/minilean-literate/MiniLean/Walkthrough/S6_CurryHoward/) writes two proofs directly as terms, so the correspondence does the proving:

```lean
mini_theorem modus_ponens (A B : Prop) (h : A → B) (a : A) : B := h a

mini_theorem succ_add_term (m n : Nat) : NatEq (add (succ m) n) (succ (add m n)) :=
  Nat.rec.{0} (λ (n : Nat) => NatEq (add (succ m) n) (succ (add m n)))
    (Eq.refl.{1} Nat (succ m))
    (λ (k : Nat) (ih : NatEq (add (succ m) k) (succ (add m k))) =>
      Eq.rec.{0, 1} Nat (add (succ m) k)
        (λ (b : Nat) (h : Eq.{1} Nat (add (succ m) k) b) => NatEq (succ (add (succ m) k)) (succ b))
        (Eq.refl.{1} Nat (succ (add (succ m) k)))
        (succ (add m k)) ih)
    n
```

A proof of `A → B` is a function, and using it is applying it. Induction is `Nat.rec` applied to the property (the motive), a proof for `zero`, and a function from `k` and a proof for `k` to a proof for `succ k`. The one equational step, "apply `succ` to both sides of `ih`", is a single `Eq.rec`; the tactic version of the same lemma uses two, because `rw` first flips `ih` around. The kernel checks the hand-written term exactly as it checks the tactics' terms.

**The kernel's verdicts** on the claims that stage 8 of the companion tested on Lean:

```text
#mini_verdict : NatEq (mul two (sumTo three)) twelve := Eq.refl.{1} Nat twelve
  MiniLean's kernel accepts it

#mini_verdict : NatEq (mul two (sumTo three)) thirteen := Eq.refl.{1} Nat thirteen
  MiniLean's kernel rejects it: type mismatch.
    term: Eq.refl.{1} Nat thirteen
    has type: Eq.{1} Nat thirteen thirteen
    expected: NatEq (mul two (sumTo three)) thirteen
```

> **Step by step:** what `addTheorem` checks, in order ([§6.1](minilean-step-by-step.md#s6-1)), and where the kernel computes: every "definitionally equal" in its derivation is a run of `isDefEq` ([§6.3](minilean-step-by-step.md#s6-3)).

[↑ Contents](#contents)

## 6. The DSL {#s6}

MiniLean has no parser of its own. Lean 4's parser reads a small set of commands, and [`MiniLean/DSL.lean`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/minilean/MiniLean/DSL.lean) turns them into MiniLean terms.

> **Step by step:** the `Syntax` tree Lean's parser builds, how `toRaw` turns it into `Raw`, and how `Raw.toExpr` resolves names ([§1–3](minilean-step-by-step.md#s1)); how tactic syntax becomes a list of `Tac`s ([§4](minilean-step-by-step.md#s4)). The display commands used there (`#mini_tactics`, `#mini_kernel` and others) are in [`MiniLean/Explain.lean`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/minilean/MiniLean/Explain.lean).

The commands are `mini_inductive`, `mini_def`, `mini_theorem`, `mini_open` and the `#mini_…` display commands; [§2.1](#s2-1) lists each one with its Lean 4 counterpart.

The tactics are `intro`, `exact`, `refl`, `show`, `induction` and `rw`, with `·` to focus on a goal. They do no unification. `rw` finds the first instance of an equation's left-hand side by plain one-way matching, so occasionally it has to be told which instance to use: `mul_comm (add k two) (succ k)` in the theorem above.

If MiniLean's kernel rejects a declaration, the Lean build fails at that line. Lean 4 is only the editor and the build tool. The verdict is MiniLean's.

[↑ Contents](#contents)

## 7. What the kernel refuses {#s7}

A checker that accepts everything is useless. [`MiniLean/Rejections.lean`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/minilean/MiniLean/Rejections.lean) holds one wrong declaration for each thing the kernel guards against. Each rejection is pinned with `#guard_msgs`, so the project builds only if every one is refused.

| Declaration | Why it must fail | MiniLean says |
| --- | --- | --- |
| `bad (n) : Eq Nat (add n zero) (succ n) := Eq.refl Nat (succ n)` | a false equation | type mismatch: `Eq Nat (succ n) (succ n)` is not `Eq Nat (add n zero) (succ n)` |
| `typeInType : Type := Type` | `Type : Type` makes the logic inconsistent (Hurkens' paradox) | type mismatch: `Type` has type `Sort 2` |
| `Bad` with `mk : (Bad → Nat) → Bad` | a non-positive type allows non-termination, and so a proof of anything | strict positivity: `Bad` may only appear as a field's whole type |
| `Big : Type` with `mk : Type → Big` | storing a `Type` inside a `Type` breaks the universe hierarchy | a field lives in a universe larger than `Big`'s |
| `Or (a b : Prop)` with two constructors | a proof of `a ∨ b` must not be used to compute data | allowed, but `Or.rec` can only eliminate into `Prop` |

**What the kernel cannot refuse: a proof of the wrong statement.** The kernel checks a proof against the statement it is given. If the definition of `sumTo` were wrong, or the theorem quietly weaker, every proof above would still be accepted. So the statement is also frozen apart from the proofs, in [`MiniLean/Challenge/SumFormula.lean`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/minilean/MiniLean/Challenge/SumFormula.lean): its own copies of `Nat`, `Eq`, `NatEq`, `add`, `mul`, `sumTo` and `two`, and the statement, recorded unproved by `mini_statement`. Then

```lean
#mini_compare MiniLean.Challenge.SumFormula against MiniLean.Prelude
```

rebuilds the two environments separately and requires the prelude's `two_mul_sumTo` to state exactly the frozen statement, about the same twelve constants (`Eq`, `Eq.rec`, `Eq.refl`, `Nat`, `Nat.rec`, `Nat.succ`, `Nat.zero`, `NatEq`, `add`, `mul`, `sumTo`, `two`), declared identically. It is MiniLean's version of Lean's `lake comparator` ([No Magic §6](lean-no-magic.md#s6)), and like it, it has negative controls, both pinned:

| Frozen version | `#mini_compare` says |
| --- | --- |
| the statement claims 2 · S(n) = n · n | theorem `two_mul_sumTo`: the statements differ |
| `sumTo` adds `k` instead of `succ k`, statement unchanged | `sumTo` is declared differently in the solution |

> **Step by step:** for contrast, a declaration that passes: `addTheorem`'s checks on `zero_add`, one by one, with the kernel's derivation ([§6](minilean-step-by-step.md#s6)).

[↑ Contents](#contents)

## 8. The companion, and what comes next {#s8}

1. **The companion, [No Magic, implemented](https://vwulf.github.io/ettuge/FP/minilean-literate/)**, now exists. The first companion showed Lean's *output* at each stage; this one shows MiniLean doing each stage, with `#mini_trace` printing every β, δ and ι step, and the source of every kernel module on the same site.
2. **[How a Theorem Prover Is Written](minilean-step-by-step.md)** follows one proof, `zero_add`, through MiniLean's code one function at a time, from Lean's parser to the kernel's derivation, with the real output of each step.
3. **[Validating MiniLean](minilean-validation.md)** plans the way from today's pinned tests to a proof that everything MiniLean accepts is true, phase by phase, with Lean 4's verified kernels as the comparison.
4. **[No Magic, Top Down](minilean-paper.pdf)** (PDF) is the paper version: the theorem and its nine lemmas as line-by-line calculations, then each layer below as equations and inference rules, every one linked to its line of Lean.
5. **Later, perhaps:** translate Lean's own proof term into MiniLean and check it there. That would mean handling numerals, instances and `Nat.brecOn`, so it is a project of its own.

[↑ Contents](#contents)

## Tool and computational resource disclosure {#tool-and-computational-resource-disclosure}

Claude Opus 5.5 (Anthropic), used through Claude Code, was used extensively to write MiniLean and to draft and revise this page, at the author's direction; the commits record this. MiniLean's kernel checks the proofs; the prose around them is not machine-checked. The author takes responsibility for the content. This statement follows the [Leiden Declaration](https://arxiv.org/abs/2609.35334) and Tao's [Mathematics in the age of AI](https://arxiv.org/abs/2608.16753): say openly which tools were used and for what, and keep credit and responsibility with humans. The AI system is therefore acknowledged here rather than listed as an author.

[↑ Contents](#contents)

## References {#references}

- Hideaki Takahashi, [MiniLean4](https://learn.h5i.dev/): a kernel for a small dependent type theory, built up chapter by chapter in Rust, with tactics and the leanmini script language
- [`src/main/lean/minilean`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/minilean): this MiniLean, in Lean 4
- Vishwas Srinivasan, [No Magic, Top Down: The Sum Formula, from Calculation to a Fifteen-Rule Kernel](minilean-paper.pdf) (PDF; [LaTeX source](https://github.com/vwulf/ettuge/tree/master/src/main/tex/minilean-paper)): this article and No Magic as a paper, with full references
- [No Magic: Proving 1 + 2 + … + n = n(n+1)/2 from Paper to Lean's Kernel](lean-no-magic.md)
- [No Magic, compiled](https://vwulf.github.io/ettuge/FP/no-magic-literate/): the companion, one stage per page, as literate Lean
- [Lean and AI Formalization](lean-ai-formalization.md), §1 (Lean's type theory) and §11 (kernel trust)
- [Calculus of constructions](https://en.wikipedia.org/wiki/Calculus_of_constructions), Wikipedia
