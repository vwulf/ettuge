# Proof and Formalization

Dependent types as a working tool: Lean, mathlib, and the 2026 wave of AI-produced, machine-checked mathematics and software proofs.

## Articles

The No Magic and MiniLean series is also a thread in [Essays › No Magic](../Essays/no-magic), with the reading order.

- [Lean and AI Formalization](lean-ai-formalization.md) — Lean's foundations, the HoTT question, how much math is formalized, consolidation into mathlib, and case studies.
- [Two Routes to Ramanujan for Maass Forms](maass-ramanujan-two-routes.md) — how the anonymous GLₙ library of late December 2026 (unconfirmed) proves the Ramanujan conjecture for Maass forms twice, once by geometry and once by functoriality, with the correlation step worked out, a check that the two proofs share no files, and how the headline GLₙ theorem uses both.
- [Shtukas: What We Know So Far](shtukas-what-we-know.md) — the settled definitions over function fields and at one prime, Scholze's program for the integers, what the anonymous GLₙ library (unconfirmed) calls a shtuka, how OpenAI's arithmetic tensor curve compares, and what the picture says about number.
- [No Magic: Proving 1 + 2 + … + n = n(n+1)/2 from Paper to Lean's Kernel](lean-no-magic.md) *(work in progress; Lean code checked)* Companion: [No Magic, compiled](https://vwulf.github.io/ettuge/FP/no-magic-literate/), the same proof shown stage by stage as literate Lean, from surface syntax down to the kernel. — one theorem followed down: hand proof, Lean proof, elaboration to `Nat.rec`, Curry–Howard, the kernel's check, and who checks the checker.
- [MiniLean: The No Magic Proof in a Kernel You Can Read](minilean.md) — a small type checker written in Lean 4 (a 745-line kernel), after the MiniLean4 book; a feature-by-feature comparison with Lean 4, the sum formula proved from an empty environment with no axioms, and what the kernel refuses. Companion: [No Magic, implemented](https://vwulf.github.io/ettuge/FP/minilean-literate/), the same proof walked through MiniLean stage by stage, with the kernel's source.
- [How a Theorem Prover Is Written: One MiniLean Proof, Step by Step](minilean-step-by-step.md) — one declaration, `zero_add`, followed through MiniLean's code one function at a time: parser, `Raw`, name resolution to de Bruijn indices, tactics as goal-to-goals-plus-builder functions, the assembled proof term, and the kernel's derivation, with the real output of every step.
- [Validating MiniLean: A Long-Term Plan, Measured Against Lean 4](minilean-validation.md) *(work in progress)* — a ladder from tests to a soundness proof: property-based tests, differential testing against Lean's kernel and the MiniLean4 book's Rust kernel, then a con-leche-style semantic soundness proof, with effort estimates and a size comparison against Lean's 8,126-line C++ kernel.
- [A Short Primer: The Words Used in No Magic and MiniLean](lean-primer.md) — one-page reference: lambda-calculus terms (α, β, δ, ι, de Bruijn, locally nameless), reduction and definitional equality, operational vs denotational semantics, typing judgments and rules, inductive types and recursors, and the metatheoretic properties.
- [Lean's Type Theory: A Reading Outline](lean-type-theory-reading.md) *(work in progress)* — the papers behind Lean's kernel in reading order: Carneiro's 2019 thesis, Lean4Lean, MetaCoq for comparison, with CoC/CIC as background and the 2026 definitional-inversion paper as the frontier; each section grows into deep-dive notes as the papers are read.
- [The Ledger: What the Lean Stack Proves, Tests and Trusts](lean-ledger.md) — every claim of the [Lean Stack](../Essays/lean-stack) packages and every theorem of their papers, from Ele's effects to lmproof's language models, marked proved, tested, trusted or open, with a link to the proof or test.

## Deep-dive gists

**The pattern behind the 2026 headlines.** Several of the year's AI-produced results arrived as a Lean-checked version alongside a shorter unchecked one. Each also came with disputes over what exactly was proved and over credit, and 25 Fields medalists warned that headline races are distorting the field. Machine checking settles correctness. It doesn't settle significance, readability or attribution. The individual results are covered in [Math Deep Dives](../Deep-Dives/math).

**Autoformalization at scale moves the bottleneck.** Meta's ATLAS turned 26 open textbooks into 45,000+ verified declarations. Tao's *Analysis I* now has a Lean companion, and his measure-theory text is a formalization target. Proving is no longer the scarce step. Curating is: mathlib stays human-reviewed while staging libraries absorb unreviewed AI output.

**What formalizing category theory teaches.** Carneiro and Riehl's colimits in Cat and the ∞-cosmos blueprint both show that definitions which are routine on paper (size issues, coherence, "the obvious isomorphism") need real design work in a kernel. This is where [Algebra and Categories](bucket-algebra-categories.md) meets the proof assistant.

**Proofs over compiled binaries scale, but fuzz-derived specs only prove "never crashes".**
The specs come from OSS-Fuzz harnesses, and Rocq proofs are checked against RISC-V binaries in a modelled Linux environment, so the compiler doesn't have to be trusted. Rocq likely fits because of existing program-verification infrastructure (CompCert, VST). Rust's ownership rules make source-level tools practical (Verus, Kani, Creusot, Prusti, Aeneas). Still open: correctness specs, which need a formal semantics of the source language, and translating proofs between Rocq, Lean and newer systems.
[Papers › Programming Languages and Type Theory](../Books/Papers#programming-languages-and-type-theory)

Sources: [Papers › Foundations and Logic](../Books/Papers#foundations-and-logic), [Papers › Theory of Computation](../Books/Papers#theory-of-computation), [Papers › History of Mathematics](../Books/Papers#history-of-mathematics), [Technical › Analysis and Linear Algebra](../Books/Technical#analysis-and-linear-algebra).
