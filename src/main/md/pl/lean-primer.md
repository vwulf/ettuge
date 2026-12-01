# A Short Primer: The Words Used in No Magic and MiniLean

*Started Nov 30, 2026 · last updated Nov 30, 2026 · Vishwas*

> A reference for [No Magic](lean-no-magic.md), [MiniLean](minilean.md), [How a Theorem Prover Is Written](minilean-step-by-step.md) and [Validating MiniLean](minilean-validation.md). Each entry gives the meaning in a line, an example from the articles, and where MiniLean implements it. For full definitions, see the [MiniLean4](https://learn.h5i.dev/) book, Part III and its glossary (Appendix F).

<!-- section-index:begin -->
## Contents {#contents}

- [1. Terms: the lambda calculus](#s1)
- [2. Computation: reduction and equality](#s2)
- [3. Meaning: operational and denotational semantics](#s3)
- [4. Types: judgments, rules and inference](#s4)
- [5. Inductive types](#s5)
- [6. Properties of the whole system](#s6)

*Every heading links to itself: hover (or tap the link icon) and copy the link to share a section.*
<!-- section-index:end -->

## 1. Terms: the lambda calculus {#s1}

| Word | Meaning | Example | In MiniLean |
| --- | --- | --- | --- |
| term | an expression: a variable, a constant, a function, an application, a type | `add zero n` | `Expr` |
| abstraction (λ) | a function: `λ (x : A) => t` takes `x` and returns `t` | `λ (n : Nat) => NatEq (add zero n) n` | `Expr.lam` |
| application | a function applied to an argument, written side by side | `succ k` | `Expr.app` |
| bound variable | a variable introduced by a `λ` or `∀` inside the term | `n` in `λ (n : Nat) => succ n` | `Expr.bvar` |
| free variable | a variable not bound in the term, such as a hypothesis in context | `k`, `ih` inside a tactic goal | `Expr.fvar` |
| α-equivalence | terms that differ only in the names of bound variables are the same term | `λ x => x` and `λ y => y` | free with de Bruijn indices: `Expr.eqv` |
| substitution | replacing a variable by a term: `t[x := a]` | the body of `λ n => …` with `zero` for `n` | `instantiate1` |
| capture | a substitution going wrong because a free variable falls under a binder with the same name | why MiniLean names an arrow's variable `"_"` | avoided by indices |
| de Bruijn index | a bound variable written as a number: how many binders out its binder is | both `n`s in `∀ (n : Nat), NatEq (add zero n) n` are `bvar 0` | `Raw.toExpr` |
| locally nameless | indices for bound variables, fresh ids for free ones. Open a binder with a fresh free variable; close it again afterwards | `intro n`: open, then the builder closes | `instantiate1`, `abstract1` |

[↑ Contents](#contents)

## 2. Computation: reduction and equality {#s2}

| Word | Meaning | Example | In MiniLean |
| --- | --- | --- | --- |
| redex | a part of a term that can take a reduction step | `(λ n => t) zero` | `whnfStep?` finds one at the head |
| β-reduction | apply a function: `(λ x => t) a ⟶ t[x := a]` | the two steps after unfolding `add` | `"β"` in `#mini_trace` |
| δ-reduction | unfold a definition to its body | `add ⟶ λ m n => Nat.rec …` | `"δ add"` |
| ι-reduction | run a recursor on a constructor | `Nat.rec … zero ⟶` the base case | `"ι Nat.rec"`, `iota?` |
| η | `λ x => f x` is the same as `f` | not in MiniLean; Lean has it | — |
| normal form | a term with no redex anywhere | `Nat.succ^6 Nat.zero` | `#mini_reduce` |
| weak head normal form (whnf) | no redex at the head; the arguments may still reduce | `Nat.succ (add zero k)` | `whnf` |
| stuck term | cannot reduce, because a recursor meets a variable instead of a constructor | `Nat.rec … k` | why `show` is needed before `rw` |
| definitional equality (≡) | equal by computation: both sides reduce to the same term. Checked by the kernel, needs no proof | `add zero zero ≡ zero` | `isDefEq` |
| propositional equality (=) | equal by proof: a term of type `Eq a b` | `zero_add : ∀ n, NatEq (add zero n) n` | `Eq`, `NatEq` |
| conversion | using definitional equality silently while type checking | a proof of `Eq … zero zero` accepted for `NatEq (add zero zero) zero` | `isDefEq` inside `infer` |

[↑ Contents](#contents)

## 3. Meaning: operational and denotational semantics {#s3}

There are two ways to say what a term means.

**Operational semantics: what it does.** The meaning of a term is how it computes: the reduction rules of §2. `add zero zero` means what it reduces to:

```text
add zero zero  ⟶δ  (λ m n => Nat.rec … m … n) zero zero  ⟶β ⟶β  Nat.rec … zero … zero  ⟶ι  zero
```

The kernel is built on this view: `whnf` takes the steps, and `isDefEq` compares results.

**Denotational semantics: what it stands for.** The meaning of a term is a mathematical object, written ⟦t⟧. A type denotes a set and a term denotes an element of it: ⟦Nat⟧ is ℕ, ⟦add⟧ is addition on ℕ, ⟦succ k⟧ is ⟦k⟧ + 1. A proposition denotes a set with at most one element, non-empty exactly when it is true, and ⟦False⟧ is the empty set. A collection of such meanings that respects every typing rule is a **model**.

The two must agree: if `t ⟶ t'` then ⟦t⟧ = ⟦t'⟧. Reduction never changes meaning. The articles use each where it fits:

- No Magic §5 and MiniLean's kernel: operational. Checking is computing.
- No Magic §6, Carneiro's model and con-leche: denotational. "Everything accepted has a model", so `False`, whose meaning is empty, has no proof.
- Validating MiniLean, Route B: the same denotational argument for MiniLean.

[↑ Contents](#contents)

## 4. Types: judgments, rules and inference {#s4}

| Word | Meaning | In MiniLean |
| --- | --- | --- |
| context (Γ) | the free variables in scope, with their types | `Goal.locals`, `withLocal` |
| judgment | a claim the rules can derive. Γ ⊢ t : T reads "in context Γ, term t has type T" | what `infer` establishes |
| sort, universe | a type of types: `Prop` (`Sort 0`), `Type` (`Sort 1`), `Sort u` | `Expr.sort`, `Level` |
| Π type | the dependent function type `∀ (x : A), B`; `A → B` when `B` doesn't mention `x` | `Expr.pi` |
| `imax` | the universe of a Π type: `imax u v` is `0` when `v` is `0`, else the larger of the two | `Level.imax` |
| impredicative `Prop` | a `∀` into `Prop` is a `Prop`, whatever it ranges over: `∀ (P : Prop), P` is itself a proposition | `imax u 0 = 0` |
| type inference | computing a term's type from the term | `infer` |
| type checking | confirming a term has a given type: infer it, then compare with `isDefEq` | `check` |
| elaboration | turning surface syntax with holes (implicit arguments, notation) into a full term. Not part of the kernel | Lean's elaborator; MiniLean has none (every argument is written) |
| unification, metavariable | solving for unknown parts of a term (`?m`) so two terms match | Lean's elaborator; MiniLean's `rw` only matches, one way |

The typing rules, each one case of `infer`:

```text
                      x : A in Γ
(var)                ───────────
                      Γ ⊢ x : A

                      Γ ⊢ A : Sort u     Γ, x : A ⊢ B : Sort v
(Π)                  ──────────────────────────────────────────
                      Γ ⊢ ∀ (x : A), B : Sort (imax u v)

                      Γ ⊢ A : Sort u     Γ, x : A ⊢ t : B
(λ)                  ──────────────────────────────────────
                      Γ ⊢ λ (x : A) => t : ∀ (x : A), B

                      Γ ⊢ f : ∀ (x : A), B     Γ ⊢ a : A'     A' ≡ A
(app)                ───────────────────────────────────────────────
                      Γ ⊢ f a : B[x := a]
```

Read (app) against the kernel's derivation in [How a Theorem Prover Is Written §6.2](minilean-step-by-step.md#s6-2): "head" is `f`'s type, "has type" is `A'`, "expected" is `A`, and "definitionally equal ✓" is `A' ≡ A`.

**Curry–Howard** reads the same rules as logic: a type is a proposition, a term is a proof, (λ) is "assume `x : A`, prove `B`", (app) is modus ponens, and type checking is proof checking ([No Magic §4](lean-no-magic.md#s4)).

[↑ Contents](#contents)

## 5. Inductive types {#s5}

| Word | Meaning | Example |
| --- | --- | --- |
| inductive type | a type given by its constructors | `Nat`, with `zero` and `succ` |
| constructor | a way to build a value of the type | `succ : Nat → Nat` |
| parameter, index | arguments fixed for the whole type, and arguments that vary per constructor | `Eq.{u} (α) (a)` has parameters `α`, `a` and one index |
| recursor | the one primitive way to use a value of the type: induction (into `Prop`) and recursion (into data) at once | `Nat.rec`, `Eq.rec` |
| motive | the recursor's first argument: the property being proved, or the type being computed, for each value | `λ (n : Nat) => NatEq (add zero n) n` |
| minor premise | one case of the recursor, one per constructor | the base case and the step |
| major premise | the value being recursed on | `n` in `Nat.rec motive base step n` |
| strict positivity | the type may appear in a constructor's argument only as the whole argument type, never to the left of an arrow | why `mk : (Bad → Nat) → Bad` is refused |
| large elimination | a recursor whose motive may return data (`Sort w`), not only proofs | `Nat.rec` has it; `Or.rec` does not |

[↑ Contents](#contents)

## 6. Properties of the whole system {#s6}

| Property | Statement | Status for MiniLean |
| --- | --- | --- |
| subject reduction | reduction preserves types: if Γ ⊢ t : T and `t ⟶ t'`, then Γ ⊢ t' : T | assumed (cited in the book's Ch. 14) |
| confluence | the order of reduction steps does not matter: any two reductions of a term can be joined | assumed |
| strong normalization | every reduction sequence of a well-typed term ends | assumed; the hard one |
| decidability | the kernel can always answer yes or no | follows from normalization |
| consistency | no closed term has type `False` (or `∀ (P : Prop), P`) | follows from a model, or from normalization ([Validating MiniLean §5.4](minilean-validation.md#s5-4)) |
| soundness of a checker | anything it accepts is derivable by the rules (or has a model) | Validating MiniLean's Phase 4 |
| completeness of a checker | anything derivable by the rules is accepted | needs normalization; not planned |

[↑ Contents](#contents)
