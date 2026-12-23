# Validating MiniLean: A Long-Term Plan, Measured Against Lean 4

*Started Nov 29, 2026 · last updated Dec 3, 2026 · Vishwas*

> **Dec 3 revision.** Phases 3 and 4 are rewritten around the structure of con-leche's proof, as its [proof-idea paper](https://leanprover.github.io/con-leche/con-leche-proof-idea.html) lays it out. MiniLean turns out to be close to that paper's own fragment, so Route B is now a recipe to follow rather than a model to design.

> **Work in progress.** This is a plan, not a result. The effort figures are estimates for one experienced person working with AI assistance, and they will be revised as the work is done. Sizes of Lean's kernel were measured on Lean 4's `master` branch on Nov 28, 2026 (commit `80362ee`).

> **New to the terms?** [A Short Primer](lean-primer.md) defines the words used here (β, δ, ι, whnf, de Bruijn indices, judgments, motive, model, …) in a page.

<!-- section-index:begin -->
## Contents {#contents}

- [Summary](#summary)
- [1. What "validated" means: a ladder](#s1)
- [2. Where Lean 4 stands](#s2)
- [3. Where MiniLean stands](#s3)
- [4. How much smaller MiniLean is](#s4)
- [5. The plan](#s5)
  - [5.1 Phase 1: property-based tests](#s5-1)
  - [5.2 Phase 2: differential testing](#s5-2)
  - [5.3 Phase 3: a provable kernel and a written spec](#s5-3)
  - [5.4 Phase 4: soundness, by one of two routes](#s5-4)
  - [5.5 Phase 5: a second toolchain](#s5-5)
- [6. What the MiniLean4 book gives, and what it does not](#s6)
- [7. What stays trusted at the end](#s7)
- [8. The plan at a glance](#s8)
- [Tool and computational resource disclosure](#tool-and-computational-resource-disclosure)
- [References](#references)

*Every heading links to itself: hover (or tap the link icon) and copy the link to share a section.*
<!-- section-index:end -->

## Summary {#summary}

[MiniLean](minilean.md) is a 745-line kernel that checks the [No Magic](lean-no-magic.md) proof, and [How a Theorem Prover Is Written](minilean-step-by-step.md) follows one proof through all of its code. Today MiniLean is *tested*: its outputs are pinned, and it refuses five known-bad declarations. Nothing yet shows that it is *right*.

This page plans the way up, rung by rung, and compares each rung with where Lean 4 stands after the [summer 2026 soundness bugs](lean-ai-formalization.md#s11) and the verified kernels that followed. In short:

- **Testing gets most of the bug-finding value for about a tenth of the cost.** Property-based tests and differential testing against Lean's kernel come to roughly 1–2 months and 2,000 lines.
- **A soundness proof is a 3–6 month project**, and the route matters. The syntactic route (as MetaCoq and Lean4Lean take) must assume strong normalization to reach consistency. The semantic route, the one Lean's verified kernel con-leche took, proves that everything the checker accepts has a model, and consistency follows directly. For MiniLean, the semantic route is shorter, and con-leche's proof can be followed almost step for step: MiniLean is close to the fragment its paper presents.
- **MiniLean is about 11 times smaller than Lean's C++ kernel** (745 lines against 8,126), and the difference is mostly features whose theory is hard: η, definitional proof irrelevance, nested and mutual inductives, quotients. That is what makes a full proof feasible for one person.

[↑ Contents](#contents)

## 1. What "validated" means: a ladder {#s1}

"The checker is correct" can mean several things, each stronger than the last:

| Rung | Claim | Evidence |
| --- | --- | --- |
| 0 | It works on the examples | pinned outputs, a test suite |
| 1 | It refuses known-bad input | rejection tests |
| 2 | It survives random input | property-based tests |
| 3 | It agrees with an independent checker | differential testing |
| 4 | It implements a written specification | a proof that the code matches the rules |
| 5 | Anything it accepts is true | a proof that every accepted declaration has a model, or rung 4 plus consistency of the rules |

Each rung up removes one way to be wrong. Rungs 0–3 find bugs; only rungs 4–5 rule them out. And even rung 5 leaves something trusted underneath ([§7](#s7)).

[↑ Contents](#contents)

## 2. Where Lean 4 stands {#s2}

Lean 4 reached the top of this ladder in October 2026, after AI-assisted work in July showed that its C++ kernel accepted a proof of `False` through a bug in nested inductive types ([Lean and AI Formalization §11](lean-ai-formalization.md#s11)). As of v4.35.0:

| Rung | Lean 4 |
| --- | --- |
| 0–1 | a large test suite; the official C++ kernel, built with a hardened allocator |
| 2 | security-focused AI review of the kernel (OpenAI, Jul 30 – Aug 20, 2026), which found several more implementation bugs |
| 3 | independent kernels: nanoda (Rust, unverified), lean4lean (Lean), run together by `lake check --paranoid` |
| 4 | lean4lean, which follows the C++ kernel closely; its verification is expected "in the next few months" |
| 5 | **con-leche**, a kernel written in Lean and proved consistent: every environment it accepts has a model in set theory, following Carneiro's model of Lean's type theory. Implemented and proved by Claude (Fable and Opus) under Joachim Breitner's supervision |
| 5, second toolchain | **con-ron**, a Rust translation of con-leche, proved with Aeneas to refine con-leche's algorithm |

Three lessons for MiniLean:

1. **The logic was sound; the code was not.** Every 2026 bug was an implementation bug. Rung 4 or 5 is what catches those, not a better paper proof.
2. **The semantic route worked at full scale.** con-leche proved "accepted implies has a model" for all of Lean's kernel, which is the strongest claim on the ladder, and it did not need a proof of strong normalization. Nor did it need subject reduction, confluence, Π-injectivity or uniqueness of types, the usual first steps of the syntactic route.
3. **Independent checkers catch what proofs assume.** con-leche's proof trusts Lean's compiler and runtime. con-ron exists so that a compiler or bignum bug would have to occur in two toolchains at once.

[↑ Contents](#contents)

## 3. Where MiniLean stands {#s3}

| Rung | MiniLean today |
| --- | --- |
| 0 | every output in the articles is pinned with `#guard_msgs` in `Checks.lean`; the build fails if any changes |
| 1 | five pinned refusals in `Rejections.lean`: a false equation, `Type : Type`, a non-positive type, an oversized field, and data computed from a proof of a disjunction ([MiniLean §7](minilean.md#s7)) |
| 1½ | the display commands in `Explain.lean` retrace `isDefEq` and `infer` and fail if the retrace disagrees with the real function |
| 1½ | the statement is frozen apart from the proofs (`MiniLean/Challenge/`), and `#mini_compare` checks the prelude against it, with two negative controls ([MiniLean §7](minilean.md#s7)). con-leche's paper does the same at full scale, checking a challenge against a solution that fills its holes |
| 2–5 | nothing yet |

MiniLean has one advantage Lean's kernel did not: it implements a system with a published description, the [MiniLean4 book](https://learn.h5i.dev/), which also has its own kernel in Rust. And one disadvantage: nobody but us has looked at it.

[↑ Contents](#contents)

## 4. How much smaller MiniLean is {#s4}

Lean's kernel is `src/kernel` in the Lean 4 repository: 8,126 lines of C++ in 36 files (about 6,800 without blank lines and comments).

| Part | Lean 4 (C++) | MiniLean (Lean) | Ratio |
| --- | --- | --- | --- |
| Type checker (`infer`, `whnf`, `isDefEq`) | `type_checker.cpp`, 1,345 | `Kernel.lean`, 393, for both rows | ~7× |
| Inductive types and recursors | `inductive.cpp`, 1,432 | | |
| Universe levels | `level.cpp` + `level.h`, 725 | `Level.lean`, 110 | ~6.6× |
| Terms, substitution, equality | `expr*`, `instantiate`, `replace_fn`, `for_each_fn` and others, ~2,000 | `Expr.lean`, 180 | ~11× |
| Declarations and environment | `declaration.*`, `environment.cpp`, ~1,060 | `Env.lean`, 62 | ~17× |
| Everything else (errors, quotients, local contexts…) | ~1,500 | — | |
| **Total** | **8,126** | **745** | **~11×** |

The extra code buys three things:

- **Features MiniLean leaves out:** η for functions and structures, definitional proof irrelevance, `let` and projections, mutual and nested inductive types (most of `inductive.cpp`), quotients, and literals with fast arithmetic.
- **Speed:** caches for `infer` and `whnf`, shared subterms, and lazy unfolding guided by definition heights. MiniLean has none, which is fine for a dozen lemmas and hopeless for Mathlib.
- **C++ itself:** headers, manual memory management, error types.

For a proof, the features are what count. η, proof irrelevance and nested inductives are exactly where Lean's theory is hardest, and the July 2026 bug was in nested inductives. MiniLean's smaller feature set is why rung 5 is a one-person project here and was a supervised AI project for Lean.

There is independent evidence for this. When con-leche's paper presents its proof, it does so on a fragment that leaves out projections, literals, mutual inductives, quotients and axioms, and treats nested inductives only in sketch. That fragment is close to MiniLean. MiniLean also lacks η and proof irrelevance, which the fragment keeps, so it is if anything simpler.

[↑ Contents](#contents)

## 5. The plan {#s5}

### 5.1 Phase 1: property-based tests {#s5-1}

**Rung 2. About two weeks, 600 lines.** Lean has a property-testing library, [Plausible](https://github.com/leanprover-community/plausible), already among MiniLean's dependencies through Verso.

| Test | Property | What it catches | Effort |
| --- | --- | --- | --- |
| Universe levels | `Level.isEquiv l m` agrees with evaluating `l` and `m` under random values of their parameters | the bounded equality check, which is the least obviously correct code in the kernel | 1–2 days |
| Substitution | on random terms: opening a binder and closing it again is the identity; substituting into a term with no loose indices changes nothing; `eqv` is an equivalence | off-by-one errors in de Bruijn indices, variable capture | 2–3 days |
| Mutation | change the prelude's accepted proofs (swap an argument, change a constant or a universe level); every mutant MiniLean still accepts must also pass Lean's kernel ([5.2](#s5-2)) | checks missing from `infer` and `isDefEq` | about a week |

Generators are most of the cost. Random untyped terms are trivial to generate; well-typed dependent terms are not, which is why mutation of real proofs comes first.

These properties are also the first lemmas of Phase 4. The level test matters most: con-leche *assumes* its level comparison is sound and complete, while MiniLean's is a concrete bounded check that Phase 4 can prove ([5.4](#s5-4)). Testing them first is the cheapest way to find a statement that is false before spending a week failing to prove it.

### 5.2 Phase 2: differential testing {#s5-2}

**Rung 3. Two to four weeks, 800–1,200 lines.** Two oracles, each catching different bugs:

- **Lean's kernel.** Translate MiniLean declarations into a fresh Lean environment (MiniLean's `Nat` and `Eq` under new names) and compare verdicts with `Kernel.Environment.addDecl`, the API the NoMagicCompile companion already uses. Lean accepts more than MiniLean (η, proof irrelevance), so only one direction is a bug: **MiniLean accepts, Lean rejects** means MiniLean is unsound. Inductive declarations can be compared too: Lean generates its own recursors, so their types are an independent check of MiniLean's recipe.
- **The book's Rust kernel.** The MiniLean4 book's kernel implements the *same* system, in under three thousand lines of Rust with no dependencies. Against it, disagreement in *either* direction is a bug in one of the two. It needs a translator to the book's input language (its Appendix E).
- **con-leche.** It reads an exported Lean environment, so the translator built for Lean's kernel can also feed it. Like Lean's kernel it accepts more than MiniLean (it has proof irrelevance), so again only **MiniLean accepts, con-leche rejects** is a bug. Its verdicts carry a proof behind them, which makes it the strongest of the three oracles.

Then generate well-typed terms by type (generate a term to fit a given type) and check the metatheory's properties on them: reduction preserves types, the type of a type is a sort, each term has one type up to conversion.

This is rung 3 for MiniLean, Lean's rung 3 in miniature: several independent checkers, so a proof is only as weak as a bug they all share.

### 5.3 Phase 3: a provable kernel and a written spec {#s5-3}

**Groundwork for rungs 4–5. Two to four weeks, 1,000–1,500 lines.**

- **Make the kernel provable.** `whnf`, `isDefEq` and `infer` are `partial def`, and Lean cannot prove anything about a `partial def`. Rewrite them with a step budget ("fuel"): when it runs out, reject. That is enough for soundness ("accepts only good declarations"), though not for completeness. About a hundred lines change, and the tests from Phases 1–2 confirm nothing else did.
- **Write the specification, as the checker's own rules.** con-leche does not prove its checker against a declarative type system. It uses three inductive relations, `Red` (reduction), `DefEq` (the equality test's verdicts) and `Infer` (type inference), and each rule's premises are exactly the checks the checker makes at that point. For MiniLean that means writing `whnf`, `isDefEq` and `infer` out as relations, which is less work than transcribing the book's Figure 3.1, and the rules cannot drift from the code. The book's rules (Figure 3.1, Chapter 13 on universes, Chapter 8 on inductive types) remain the reference for what the checks are *for*, and Route A would still need them.
- **Add the checks the proof needs.** con-leche checks several things Lean's kernel skips, because its proof has no typing judgement to fall back on. Three of them apply to MiniLean:
  - *λ-congruence.* At the innermost of two λ-telescopes, con-leche also infers both bodies' types and compares them; it shows the untyped rule unsound. MiniLean compares domains and bodies but not body types. A few lines in `isDefEq`.
  - *ι.* Lean's kernel checks nothing at an ι step. con-leche compares the constructor's levels, parameters and index expressions with the recursor's, and certifies the major's type, whenever the family may be a proposition and the rule is not K-like. Families that are never propositions (`Nat`) need none of this. MiniLean's `iota?` makes no comparisons, and its `Eq.rec` is exactly the case that needs them: a proposition, reduced on `Eq.refl` as an ordinary ι step rather than by a K rule. Either add the comparisons to `iota?` or give `Eq` a K rule.
  - *Fields.* con-leche requires that no field's type depend on an earlier *recursive* field. MiniLean's positivity check does not test this. One more check in `addInductive`.
- **Keep `isDefEq` free of transitivity.** con-leche's `DefEq` has no transitivity rule on purpose: a `trans` rule would break the soundness proof, because its middle term has no invariant to draw on. MiniLean has none today. Any later speed-up, such as a cache of equalities already found, must not add one.

### 5.4 Phase 4: soundness, by one of two routes {#s5-4}

**Rungs 4–5. Three to six months by Route B, longer by Route A.** There are two ways up, and the difference decides the cost.

**Route A, syntactic** (MetaCoq, Lean4Lean). Prove that the kernel implements the spec, then that the spec is consistent.

| Step | Content | Size | Effort |
| --- | --- | --- | --- |
| A1. Variable plumbing | substitution, `abstract`, shifting, scoping, fresh free variables | 2–5k | 1–3 months |
| A2. The checker | each `whnf` step is a conversion of the spec; `isDefEq` yes means convertible; `infer` returning T means "has type T"; `addTheorem` adds only well-typed declarations | 2–6k | 2–4 months |
| A3. Universes and inductives | the level check is correct; the recursor generator matches the spec; positivity and elimination checks | 1–3k | 1–2 months |
| A4. Consistency | the book's Appendix D, mechanized: no closed term has type `∀ P : Prop, P` | 1–3k | 1–2 months, **assuming** strong normalization and subject reduction |

A4 is where the route gets stuck. The book's consistency proof covers only the core system without inductive types (so without `Nat` and `Eq`, which every MiniLean proof uses), and it takes strong normalization and subject reduction from Chapter 14, which cites them rather than proving them. MetaCoq, the most complete project of this kind, also postulates strong normalization. Proving it for an impredicative `Prop` with universes and inductive types is research.

**Route B, semantic** (con-leche). Skip the syntactic metatheory. Prove that every environment `addDefinition`, `addTheorem` and `addInductive` accept has a model in set theory in which each theorem's statement is true. Consistency is immediate: `False` denotes the empty set, so nothing can be a proof of it.

con-leche's paper gives the shape of this proof, and it fits MiniLean closely:

- **A total interpretation.** `interp` maps *every* term to a set, well-typed or not, and uses no typing information. The sets live in an abstract set theory with a chain of Grothendieck universes, not in Lean's own types, which is what lets the interpretation ignore typing. Universe levels map to universes in the chain, `imax` included.
- **An invariant in place of typing.** `WellDenoted` holds at every subterm: applications apply a function to a member of its domain, binder domains are types, and so on.
- **One induction.** Over the three relations of Phase 3 at once: a reduction step keeps the denotation and the invariant; a verdict "definitionally equal" means both sides denote the same set; an inferred type's set contains the term's set.
- **`Prop` by values.** Every proof denotes a single point, and a `∀` is a truth value when all its fibres are. MiniLean has no proof irrelevance rule, so it needs this reading but none of the rule's extra cases.

| Step | Content | Size | Effort |
| --- | --- | --- | --- |
| B1. Variable plumbing | only what `interp` needs: substitution commutes with interpretation (con-leche's `beta_sound`), and levels likewise | 1–3k | 3–6 weeks |
| B2. The model | the set-theory interface; `interp` for sorts, Π, λ, application; each inductive family as one least fixed point per index tuple, constructor values as tagged tuples (the point, for a proposition), and the recursor as a graph shown single-valued and total | 2–4k | 1–2 months |
| B3. The checker | `WellDenoted`, and the one induction over `Red`, `DefEq` and `Infer`; then `addInductive`'s checks | 2–4k | 1–2 months |
| B4. Universe levels | prove MiniLean's bounded `Level.isEquiv` and `leq` sound: checking every assignment up to the bound decides equality for all assignments | 0.3–1k | 1–3 weeks |

B4 is where MiniLean can go past con-leche, which takes its level comparison as an oracle (equality, `≤`, and "never zero") that answers yes only if the levels agree at every valuation, and does not prove it. MiniLean's `isEquiv`, `leq` and `mayBeZero` are concrete instances of exactly that oracle. Everything else follows con-leche's fragment, so it is adaptation, not design, and the effort figures above are lower than this page's first estimate.

Route B never needs strong normalization, subject reduction or confluence: the interpretation and the invariant do their job. Large elimination needs no new work. con-leche allows it when the family's sort is never zero, or when the block has at most one constructor and each field is a proposition or appears among the result indices. MiniLean allows it from a proposition only with at most one constructor and *no* fields, a special case, so con-leche's argument covers it. Universe-polymorphic declarations such as `Eq.{u}` are interpreted at every valuation of their level parameters, which the chain of universes handles.

**Recommendation: Route B, following con-leche.** It reaches rung 5, the claim that matters, for less than the cost of Route A's first three steps, and it avoids the step Route A cannot finish. Route A's step A2 is still worth having later, because a spec-level proof also gives completeness results and documents what each check is for.

Route B claims less than it seems in one respect. It proves that accepted declarations are *true in the model*, not that the kernel implements the book's typing rules. A kernel that rejected everything would satisfy it. Completeness, that every well-typed term is accepted, needs normalization, so it stays out of reach on either route; the tests of Phases 1–2 are what cover it.

### 5.5 Phase 5: a second toolchain {#s5-5}

**Optional. One to two months.** Route B's proof trusts the Lean compiler and runtime that run MiniLean. Lean answered this with con-ron: a Rust translation proved with Aeneas to refine con-leche. For MiniLean, the cheaper equivalent is to keep the book's Rust kernel as a permanent differential oracle (Phase 2), and to prove the refinement only if MiniLean is ever used for something that matters more than this proof.

[↑ Contents](#contents)

## 6. What the MiniLean4 book gives, and what it does not {#s6}

| Book part | What it contains | Use in this plan |
| --- | --- | --- |
| Figure 3.1, Chapters 8 and 13 | the typing rules, the recipe for inductive types, universes | Phase 3's spec, nearly verbatim |
| Appendix B | a paper proof that algorithmic α-equivalence matches the mathematical definition, via de Bruijn forms | a guide to Phase 4's variable lemmas; MiniLean uses indices directly, so the theorem itself is trivial for it |
| Chapter 14 | uniqueness of types, type correctness, subject reduction, strong normalization, consistency | statements only: cited to Barendregt, Girard, Coquand, Luo and Werner, not proved |
| Appendix D | a paper proof of consistency for the core system, from strong normalization and subject reduction | Route A's step A4; excludes inductive types |
| Appendix C | Hurkens' paradox under `Type : Type` | the reason for one of MiniLean's rejection tests |
| The Rust kernel | under three thousand lines, the same system | Phase 2's second oracle |

On the Rust code, the book is explicit that its theorems are about the type system, not the implementation: formulas were checked against the Rust kernel, but no correspondence between code and rules is proved. Its kernel stands where MiniLean stands today, at rungs 0–1.

[↑ Contents](#contents)

## 7. What stays trusted at the end {#s7}

After Route B, a proof accepted by MiniLean would rest on:

- **The statement.** Does `NatEq (mul two (sumTo n)) (mul n (succ n))` say what we mean? Only a person reading it can answer. This is the same for Lean ([No Magic §6](lean-no-magic.md#s6)).
- **The front end, but only for display.** The DSL could, in principle, show one statement and hand the kernel another. As with Lean's Comparator, the remedy is to re-check the stored declarations against a held-out copy of the statement, which `#mini_compare` now does for the sum formula. It reads only what the kernel stored, so what remains is the frozen file itself, which a person reads.
- **Lean's kernel**, which checks the soundness proof. con-leche is in the same position, and runs under `lake check --paranoid` alongside the other kernels.
- **Lean's compiler and runtime**, which run MiniLean. Phase 5 is the defence.
- **The set theory** behind the model. Following con-leche, the proof is about an abstract set theory (ZF without infinity, plus an ω-chain of Grothendieck universes), taken as a hypothesis: the theorem reads "if such a structure exists, every accepted environment has a model." Its existence follows from ω many inaccessible cardinals ([No Magic §6.1](lean-no-magic.md#s6-1)), and Lean cannot prove that it exists unless Lean is inconsistent.

That last item is unavoidable. By Gödel's second incompleteness theorem, no checker can prove its own logic consistent without assuming something stronger.

[↑ Contents](#contents)

## 8. The plan at a glance {#s8}

| Phase | Rung | Effort | Size | Lean 4 counterpart |
| --- | --- | --- | --- | --- |
| Today | 0–1½ | done | pinned outputs, 5 rejections, a frozen statement checked by `#mini_compare` with 2 negative controls | test suite; `lake comparator` |
| 1. Property tests | 2 | ~2 weeks | ~600 lines | AI security review, Jul–Aug 2026 |
| 2. Differential testing (Lean, the book's Rust kernel, con-leche) | 3 | 2–4 weeks | 800–1,200 | nanoda, lean4lean, `lake check --paranoid` |
| 3. Fuel and spec | groundwork | 2–4 weeks | 1,000–1,500 | the formal statement of Lean's type theory |
| 4. Soundness, Route B | 5 | 3–6 months | 5,000–12,000 | con-leche (and its level oracle, which con-leche assumes) |
| 5. Second toolchain | 5, twice | 1–2 months (optional) | — | con-ron |

Phases 1–3 take about two to three months and leave MiniLean tested, cross-checked and specified. Phase 4 is the long one. With every phase, the earlier ones keep it honest: the tests run on each change to the proofs as well as to the kernel.

The first concrete step is the smallest: the universe-level property test, which checks the one piece of the kernel whose correctness is least obvious from reading it.

[↑ Contents](#contents)

## Tool and computational resource disclosure {#tool-and-computational-resource-disclosure}

Claude Opus 5.5 (Anthropic), used through Claude Code, was used extensively to write MiniLean and to draft and revise this plan, at the author's direction; the commits record this. The text is not machine-checked; the sources are listed below. The author takes responsibility for the content. This statement follows the [Leiden Declaration](https://arxiv.org/abs/2609.35334) and Tao's [Mathematics in the age of AI](https://arxiv.org/abs/2608.16753): say openly which tools were used and for what, and keep credit and responsibility with humans. The AI system is therefore acknowledged here rather than listed as an author.

[↑ Contents](#contents)

## References {#references}

- [MiniLean: The No Magic Proof in a Kernel You Can Read](minilean.md) and [How a Theorem Prover Is Written](minilean-step-by-step.md), the kernel this page plans to validate.
- [No Magic §6, who checks the checker](lean-no-magic.md#s6), and [Lean and AI Formalization §11](lean-ai-formalization.md#s11): the summer 2026 bugs and the kernels that followed.
- Leonardo de Moura, [Lean now ships with verified kernels](https://leodemoura.github.io/blog/2026-10-15-lean-now-ships-with-verified-kernels/), Oct 15, 2026: con-leche, con-ron and lean4lean.
- [The con-leche proof idea](https://leanprover.github.io/con-leche/con-leche-proof-idea.html): the three relations, the total interpretation, the `WellDenoted` invariant, and the fragment that Phases 3–4 follow.
- Mario Carneiro, [Lean4Lean: Verifying a Typechecker for Lean, in Lean](https://arxiv.org/abs/2403.14064), TYPES 2025.
- Matthieu Sozeau, [Touring the MetaCoq Project](https://arxiv.org/abs/2107.07670), 2021; and [Correct and Complete Type Checking and Certified Erasure for Coq, in Coq](https://rocq-prover.org/papers/correct-and-complete-type-checking-and-certified-erasure-for-coq-in-coq).
- Mario Carneiro, *The Type Theory of Lean*, MS thesis, Carnegie Mellon University, 2019: the set-theoretic model.
- [MiniLean4](https://learn.h5i.dev/): Chapter 14 (properties), [Appendix B](https://learn.h5i.dev/b-proof-alpha.html) (α-equivalence), [Appendix D](https://learn.h5i.dev/d-proof-consistency.html) (consistency).
- Benjamin Werner, *Une théorie des constructions inductives*, PhD thesis, Université Paris 7, 1994: normalization and consistency with inductive types.
- [Plausible](https://github.com/leanprover-community/plausible), property-based testing for Lean 4.
