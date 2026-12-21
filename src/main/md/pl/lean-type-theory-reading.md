# Lean's Type Theory: A Reading Outline

*Started Dec 1, 2026 · last updated Dec 1, 2026 · Vishwas*

<!-- section-index:begin -->
## Contents {#contents}

- [1. Foundations: CoC and CIC (optional)](#s1)
- [2. Lean's type theory: Carneiro 2019 (core)](#s2)
- [3. Lean 4 and Lean4Lean (core)](#s3)
- [4. Comparison: MetaCoq (core)](#s4)
- [5. Frontier: metatheory without normalisation](#s5)
- [6. Side branch: why Haskell isn't a theorem prover](#s6)
- [7. Reading tracker](#s7)

*Every heading links to itself: hover (or tap the link icon) and copy the link to share a section, e.g. `#s6` for section 6.*
<!-- section-index:end -->

> **Work in progress.** A reading plan for the papers behind Lean's kernel, to be expanded into deep-dive notes as each paper is read. It is the background for [No Magic](lean-no-magic.md) and [MiniLean](minilean.md); the terms are defined in [A Short Primer](lean-primer.md).

The core path is Carneiro's 2019 thesis, then Lean4Lean, then MetaCoq; the Coq papers are optional background. Each section lists its sources and a short set of deep-dive topics. As each paper is read, its row in the reading tracker is updated and that section's topics grow into notes.

- **Core:** [§2](#s2)–[§3](#s3), Lean's own theory
- **Comparison:** [§4](#s4), the Coq-side equivalent
- **Optional:** [§1](#s1) history, [§5](#s5) frontier, [§6](#s6) side branch

## 1. Foundations: CoC and CIC (optional) {#s1}

Lean's theory descends from the Calculus of Constructions plus inductive types. Read this section only if the thesis's rules feel unmotivated.

1. **The Calculus of Constructions** — [Coquand & Huet, 1988](https://courses.grainger.illinois.edu/cs522/sp2016/TheCalculusOfConstructions.pdf)
   1. Π-types and the top of the lambda cube
   2. Impredicative Prop and the universe hierarchy
   3. Strong normalization and why it gives consistency
2. **Inductive types (CIC)** — [Paulin-Mohring, TLCA 1993](https://rocq-prover.org/papers/inductive-definitions-in-the-system-coq---rules-and-properties)
   1. Inductive declarations: constructors, positivity
   2. Recursors and elimination rules; large vs small elimination
   3. Strong normalization for weak eliminations

Open question: find a free PDF of Paulin-Mohring 1993 if the Springer copy is paywalled.

[↑ Contents](#contents)

## 2. Lean's type theory: Carneiro 2019 (core) {#s2}

The thesis is the reference specification of Lean's type theory and proves it consistent relative to ZFC plus inaccessible cardinals. Source: [The Type Theory of Lean](https://github.com/digama0/lean-type-theory/releases) (master's thesis, CMU, April 2019).

Topics to deep dive (chapter numbers to be filled in once the PDF is in Drive):

1. **Syntax and typing rules**
   1. Expressions, universes and universe levels
   2. Π-types, λ, application; let binders (ζ-reduction)
   3. Definitional equality: β, δ, ζ, η, proof irrelevance
2. **Inductive types**
   1. Declarations, recursors and ι-reduction
   2. Subsingleton elimination for Prop
   3. Quotients and the axioms (propext, choice)
3. **Negative results**
   1. Type checking is undecidable
   2. Lean's algorithmic definitional equality is not transitive
   3. How the kernel diverges from the ideal theory
4. **Soundness**
   1. The set-theoretic model (types as sets)
   2. Consistency relative to ZFC + n inaccessibles

Topic 1 (syntax and typing rules) grounds the kernel-checking section of [No Magic](lean-no-magic.md); topic 4 is where its inaccessible-cardinals claim gets checked.

[↑ Contents](#contents)

## 3. Lean 4 and Lean4Lean (core) {#s3}

Lean 4's kernel added nested inductive types and η for structures, so the 2019 soundness proof no longer applies directly. Lean4Lean re-implements the kernel in Lean and starts verifying it against a formal theory; the work has already found one soundness bug.

Sources:

- [Lean4Lean, arXiv v3 (Sep 2025)](https://arxiv.org/abs/2403.14064) — full version
- [Lean4Lean, TYPES 2025 proceedings](https://drops.dagstuhl.de/storage/00lipics/lipics-vol384-types2025/LIPIcs.TYPES.2025.2/LIPIcs.TYPES.2025.2.pdf) — peer-reviewed version
- [Code: digama0/lean4lean (types2025 tag)](https://github.com/digama0/lean4lean/tree/types2025)
- [Carneiro's HoTTEST talk slides](https://www.math.uwo.ca/faculty/kapulkin/seminars/hottestfiles/Carneiro-2025-02-06-HoTTEST.pdf) — gentle walkthrough

Topics to deep dive:

1. **What changed from Lean 3:** nested inductives, structure η, primitive projections, bignum literals
2. **The base theory:** `VExpr`, the typing judgment and its properties
3. **The typechecker:** core data structures and how they map to the typing rules
4. **The environment:** building global declarations from individual typing judgments
5. **Inductive types** as an extension of base MLTT
6. **Verification status:** what is proved, what is still open, the soundness bug found

[↑ Contents](#contents)

## 4. Comparison: MetaCoq (core) {#s4}

MetaCoq is the Coq-side equivalent of Lean4Lean: Coq's metatheory (PCUIC) formalized in Coq, plus a type checker proven correct against it. Lean4Lean compares itself to it directly.

Sources, in reading order:

1. [Touring the MetaCoq Project (2021)](https://arxiv.org/pdf/2107.07670) — short overview, skim first
2. [Coq Coq Correct!, POPL 2020](https://www.ps.uni-saarland.de/Publications/documents/SozeauEtAl_2020_CoqCoqCorrect.pdf)
3. [Correct and Complete Type Checking and Certified Erasure, JACM 2024](https://hal.sorbonne-universite.fr/ENS-PARIS-SACLAY/hal-04077552v3) — the full version; read this one if only one

Topics to deep dive:

1. PCUIC: the specified theory vs what Coq's kernel implements
2. Metatheory proved: confluence, subject reduction, principality
3. Assuming strong normalization: where Gödel's second incompleteness theorem bites
4. Verified erasure (extraction)
5. Side-by-side with Lean4Lean: what each project proves and assumes

[↑ Contents](#contents)

## 5. Frontier: metatheory without normalisation {#s5}

The 2026 paper proves injectivity and no-confusion of type constructors without relying on normalisation, which suits Lean4Lean and MetaRocq, where Gödel's second theorem blocks a normalisation proof inside the system. Source: [Definitional Inversion, Without Normalisation](https://arxiv.org/abs/2607.13662) (Carneiro, Coquand, Lennon-Bertrand, Weirich et al.).

Topics to deep dive:

1. Why definitional inversion matters for a typechecker
2. The domain-theoretic proof technique
3. Coverage: type-in-type, η laws, non-normalising systems (Lean, Idris, Dependent Haskell)

[↑ Contents](#contents)

## 6. Side branch: why Haskell isn't a theorem prover {#s6}

Dependent Haskell aims at stronger types for programs, not proofs: general recursion, laziness and `Type :: Type` make its logic inconsistent, since any type is inhabited by `undefined`. A proof in it counts only after it has been evaluated to normal form at runtime.

- **Dependent Haskell** — Eisenberg's 2016 thesis; useful contrast for why Lean demands termination and consistency
- **Liquid Haskell** — refinement types, SMT and termination checking; where Haskell-side theorem proving actually happens

[↑ Contents](#contents)

## 7. Reading tracker {#s7}

Core papers first, in reading order.

| Paper | § | Priority | Status |
| --- | --- | --- | --- |
| [The Type Theory of Lean (2019)](https://github.com/digama0/lean-type-theory/releases) | 2 | Core | Not read yet |
| [Lean4Lean, arXiv v3 (2025)](https://arxiv.org/abs/2403.14064) | 3 | Core | Not read yet |
| [Lean4Lean, TYPES 2025](https://drops.dagstuhl.de/storage/00lipics/lipics-vol384-types2025/LIPIcs.TYPES.2025.2/LIPIcs.TYPES.2025.2.pdf) | 3 | Core | Not read yet |
| [Touring the MetaCoq Project (2021)](https://arxiv.org/pdf/2107.07670) | 4 | Skim | Not read yet |
| [MetaCoq, JACM 2024](https://hal.sorbonne-universite.fr/ENS-PARIS-SACLAY/hal-04077552v3) | 4 | Core | Not read yet |
| [Coq Coq Correct!, POPL 2020](https://www.ps.uni-saarland.de/Publications/documents/SozeauEtAl_2020_CoqCoqCorrect.pdf) | 4 | Optional | Not read yet |
| [Definitional Inversion, Without Normalisation (2026)](https://arxiv.org/abs/2607.13662) | 5 | Optional | Not read yet |
| [Paulin-Mohring, Inductive Definitions in Coq (1993)](https://rocq-prover.org/papers/inductive-definitions-in-the-system-coq---rules-and-properties) | 1 | Optional | Not read yet |
| [Coquand & Huet, The Calculus of Constructions (1988)](https://courses.grainger.illinois.edu/cs522/sp2016/TheCalculusOfConstructions.pdf) | 1 | History | Not read yet |
