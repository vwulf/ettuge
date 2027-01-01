# Lean, Foundations, and the AI Formalization of Mathematics

*Started Nov 1, 2026 · last updated Dec 31, 2026 · Vishwas*

<!-- section-index:begin -->
## Contents {#contents}

- [Summary](#summary)
- [1. Lean's foundational basis](#s1)
- [2. HoTT in Lean: added, then removed](#s2)
- [3. Lean vs Rocq](#s3)
  - [3.1 Beyond Lean and Rocq: who finds the witness?](#s3-1)
- [4. AI + mathematicians: why Lean, and the HoTT question](#s4)
- [5. Landmark formalizations, 2025–2026](#s5)
- [6. How much math is formalized in Lean](#s6)
- [7. Open-problem releases and their effect on coverage](#s7)
- [8. Consolidation: getting AI output into mathlib](#s8)
- [9. The Stacks Project in Lean (November 2026)](#s9)
- [10. CSLib and algorithms: imperative and purely functional](#s10)
  - [10.1 CSLib: what exists today](#s10-1)
  - [10.2 Imperative algorithms](#s10-2)
  - [10.3 Purely functional algorithms and data structures](#s10-3)
  - [10.4 Summary](#s10-4)
  - [10.5 Do agents actually use testing and verification? (Dan Luu, Nov 2026)](#s10-5)
  - [10.6 Commercial separation logic in Lean: &Truth](#s10-6)
- [11. Can the kernel itself be trusted?](#s11)
  - [11.1 The pipeline between statement and kernel](#s11-1)
- [12. Case study: graph isomorphism in n^O(log n), with a proven running time](#s12)
- [13. Case study: the Aaronson–Ambainis conjecture](#s13)
- [14. Verifying real software, and agent teams at scale](#s14)
  - [14.1 Three ways to connect proofs to real code](#s14-1)
  - [14.2 AlphaProof Code: Signal at the machine-code level](#s14-2)
  - [14.3 CPython in Lean](#s14-3)
  - [14.4 A thousand agents: FLT with Claude Fable 5.2](#s14-4)
  - [14.5 What these show](#s14-5)
- [15. Lean as a programming language](#s15)
  - [15.1 How much of Lean itself is verified](#s15-1)
  - [15.2 Pure vs. mutation style](#s15-2)
  - [15.3 Tail calls](#s15-3)
- [16. Lean in the wild](#s16)
- [17. November 2026: Mordell, Yang–Mills, and making proofs readable](#s17)
  - [17.1 Faltings' theorem (the Mordell conjecture)](#s17-1)
  - [17.2 Yang–Mills existence](#s17-2)
  - [17.3 Making AI proofs readable](#s17-3)
  - [17.4 Verification status compared](#s17-4)
- [18. November 13–21, 2026: RH, Weil, and a week of announcements](#s18)
  - [18.1 The Riemann hypothesis and GRH (certified Nov 21)](#s18-1)
  - [18.2 Other announcements](#s18-2)
  - [18.3 What the week shows](#s18-3)
- [19. November 21–27, 2026: a shorter RH proof, and circuit lower bounds](#s19)
- [20. November 28 – December 8, 2026: ERH, Ramanujan–Petersson, an exotic 4-sphere, resolution in characteristic p, and abc (updated Dec 16)](#s20)
- [21. December 11–15, 2026: OpenAI's Schanuel, abc and ERH release, and how it compares with Alpöge's](#s21)
- [22. December 16–23, 2026: a definitions-first library, BSD, a readable abc, and Rocq 9.3.1](#s22)
- [23. December 25–27, 2026: OpenAI claims the full BSD conjecture](#s23)
- [24. December 29, 2026: an anonymous library claims Langlands reciprocity for GLₙ (unconfirmed)](#s24)
- [25. December 31, 2026: OpenAI claims the grand Riemann hypothesis, Langlands for GLₙ and unforced Navier–Stokes blowup](#s25)
- [Tool and computational resource disclosure](#tool-and-computational-resource-disclosure)
- [References](#references)

*Every heading links to itself: hover (or tap the link icon) and copy the link to share a section, e.g. `#s6` for section 6.*
<!-- section-index:end -->

## Summary {#summary}

Lean 4 is the de facto platform for AI-assisted formalization of mathematics, and 2026 moved it from flagship projects to industrial scale. Fermat's Last Theorem (September) and the Classification of Finite Simple Groups (October) were both fully formalized by AI agent swarms in weeks.

- **Foundations:** Lean uses a variant of the Calculus of Inductive Constructions with an impredicative, definitionally proof-irrelevant `Prop`, built-in quotients and three classical axioms.
- **HoTT:** Lean 2 had a HoTT mode; Lean 3 removed it because definitional proof irrelevance implies UIP, which contradicts univalence. The AI-formalization industry does not need univalence, so the incompatibility is largely moot.
- **Coverage:** still well under 1% of the published research literature by paper count, but roughly 80–90% of the undergraduate canon and a large share of "load-bearing" theorems.
- **Open-problem releases** (OpenAI Astra, Anthropic's zeta-zeros result) add new formalized theorems but only incidentally extend coverage of existing math.
- **The bottleneck** has shifted from proving to consolidation: mathlib stays human-curated while permissive staging libraries absorb AI output.
- **Nov 2026:** Axiom published a Lean formalization of essentially all of the Stacks Project (\~18M lines), though \~99% of it is unreviewed AI output.
- **Algorithms lag mathematics:** CSLib (2026) is young; imperative algorithms are further along in F\*, Isabelle and Rocq, and amortized purely functional structures (Okasaki) are unformalized in Lean.
- **Trust in the kernel:** summer 2026 kernel bugs led Lean to ship independent and formally verified checkers (Oct 2026); statement fidelity remains the human step.
- **Nov 2026:** a just-published deterministic n^O(log n) graph isomorphism result arrived with a Lean proof of both correctness and running time, built on Axiom's CFSG.
- **Nov 6, 2026:** PSI announced an AI-produced proof of the Aaronson–Ambainis conjecture (open since 2008) with a compact, Comparator-checked Lean formalization.
- **Nov 9–10, 2026:** agent-driven verification reached deployed software (DeepMind's machine-code proofs for Signal; a Lean copy of 16% of CPython that found 418 bugs), and 1,000 Fable 5.2 agents re-formalized FLT in 28.7 hours.
- **Nov 11–12, 2026:** Axiom formalized Faltings' theorem on its Stacks library; OpenAI's \~1M-line Yang–Mills existence proof was released as Lean only, and Armstrong and Hairer began reverse-engineering a readable proof.
- **Nov 13–21, 2026:** Alpöge and Claude released a 17.4M-line Lean proof of RH and GRH with no written proof, and on Nov 21 the Lean and Mathlib communities, endorsed by the Lean FRO, certified the RH proof correct; Axiom and Google independently formalized the Weil conjectures.
- **Nov 23–25, 2026:** Claude rewrote the RH proof in \~300K lines (a \~76K compact edition too), and Anthropic and OpenAI both claimed VP ≠ VNP with Lean proofs whose definitions are not yet checked (section 19).
- **Nov 29 – Dec 4, 2026:** Axiom posted a conditional Lean proof of ERH for totally real and CM fields and an unconditional new-route proof of Ramanujan–Petersson. OpenAI claimed to disprove the smooth 4D Poincaré conjecture, and its Lean proof passed outside checks on Dec 8 (section 20).
- **Dec 6, 2026:** Bhatt and Kollár posted an anonymous 4.5M-line Lean proof of resolution of singularities in positive and mixed characteristic; its statement matches the Formal Conjectures version, and proof checks are pending (section 20).
- **Dec 7–8, 2026:** Alpöge announced abc over number fields, Vojta's conjecture and effective Mordell, with Lean statements but no released proofs (section 20).
- **Dec 11–12, 2026:** OpenAI released Lean-backed proofs of Schanuel's conjecture (so e and π are algebraically independent), abc over number fields, Vojta and Bombieri–Lang, and ERH for every number field. The ERH family was built outside OpenAI on Dec 12 (Rubinstein; an MIT page) and passed; the Schanuel and abc statements have since passed too, but no outside check of Vojta, Bombieri–Lang or Zilber–Pink has been found (sections 21 and 22).
- **Dec 12–14, 2026:** Alpöge, an anonymous colleague and Claude released 14.6M lines of Lean proving all 41 of his Dec 7 statements, including abc, Vojta and ERH. Andrew Sutherland checked them: standard axioms only, accepted by Lean's kernel (section 20).
- **Dec 15, 2026:** Two independent readings of Alpöge's code (Abhishek Saha's agents; a ULAM.AI paper extracting his shtuka definition) find the same tensor-comparison core as OpenAI's. ERH and abc now look like one route found twice; RH and Dirichlet GRH still have a second, different route in the Nov 20 proof (section 21).
- **Dec 16, 2026:** Sutherland extracted and checked 62 further theorems from the Alpöge–Anonymous–Claude source, among them asymptotic Fermat, Frey–Mazur, Büchi's problem and Artin GRH; all 480 checks pass, but the statements were chosen by the checkers, not the authors (section 20).
- **Dec 16–23, 2026:** Anthropic and David Jordan released a 77M-line quantum topology library built around auditing definitions, and reported about 1% serious errors in six other AI-written libraries. OpenAI's weak BSD proof passed outside checks, a readable 559K-line edition of Alpöge's proofs appeared, and Rocq 9.3.1 fixed kernel soundness bugs (section 22).
- **Dec 25–27, 2026:** OpenAI claimed the full BSD conjecture, exact leading coefficient included, for every abelian variety over a number field. The main theorem has a public Lean proof; we found no outside check yet (section 23).
- **Dec 29, 2026:** An anonymous 18.2M-line Lean library claimed Langlands reciprocity for GLₙ over number fields, with functoriality, Ramanujan and a grand Riemann hypothesis. Unconfirmed: outside proof checks are partly done with no rejection, and we found no expert review of the statements (section 24).

**Companion page:** the [Math Deep Dives](https://vwulf.github.io/ettuge/Deep-Dives/math) work through the mathematics behind many results here (UGC, quasi-RH, RH and GRH, Navier–Stokes, Yang–Mills, the formalized textbooks). Sections below link the matching entries.

**New to Lean? Start here.** [No Magic](https://vwulf.github.io/ettuge/FP/lean-no-magic) follows one theorem, 1 + 2 + … + n = n(n+1)/2, from a paper proof to Lean's kernel. It shows what "proved" means, why a type is a statement and a term is a proof, and who checks the checker. [MiniLean](https://vwulf.github.io/ettuge/FP/minilean) then rebuilds the same proof in a small kernel (about 1,400 lines of Lean) that you can read end to end. Both build in CI with Lean 4.36.0, and their compiled companions show every stage: [No Magic, compiled](https://vwulf.github.io/ettuge/FP/no-magic-literate/) and [MiniLean, implemented](https://vwulf.github.io/ettuge/FP/minilean-literate/). Sections 1, 11 and 15 build on them. For where trust stands, read [Thomas Hales' guest post on Tao's blog](https://terrytao.wordpress.com/2026/10/09/what-mathematicians-should-know-about-the-lean-theorem-proverquestions-of-reliability-and-ai/) (Oct 9, 2026). It is the best human-written overview of what Lean guarantees, the summer soundness bugs, independent and verified kernels, open gaps in Lean's metatheory, and why statement fidelity needs a human audit.

[↑ Contents](#contents)

## 1. Lean's foundational basis {#s1}

Lean is built on dependent type theory, specifically a variant of the Calculus of Inductive Constructions (CIC), the same family as Rocq. Its distinctive choices:

| Component | Lean 4 choice |
| --- | --- |
| Universes | Hierarchy `Sort 0 = Prop`, `Sort 1 = Type`, … with universe polymorphism; non-cumulative |
| `Prop` | Impredicative, with definitional proof irrelevance (any two proofs of a proposition are judgmentally equal) |
| Inductive types | Kernel knows only recursors; pattern matching and well-founded recursion are elaborated down to them |
| Quotients | `Quot` and `Quot.sound` built into the kernel; function extensionality is a theorem |
| Axioms | `propext`, `Quot.sound`, `Classical.choice`; excluded middle follows via Diaconescu |

In practice Lean and mathlib are openly classical. One known cost: definitional proof irrelevance combined with subsingleton elimination (e.g. on `Acc`) makes Lean's definitional equality undecidable and non-transitive in the kernel (Abel & Coquand). This rarely matters in practice.

**Worked example:** [No Magic §4, why a type is a statement and a term is a proof](https://vwulf.github.io/ettuge/FP/lean-no-magic#s4), and [§6.1, why Lean is not ZFC](https://vwulf.github.io/ettuge/FP/lean-no-magic#s6-1), show these foundations on one small theorem.

[↑ Contents](#contents)

## 2. HoTT in Lean: added, then removed {#s2}

Lean 2 (around 2015) shipped a HoTT mode; Lean 3 (2017) dropped it, and Lean 4 has no official HoTT support.

**Lean 2 HoTT mode** removed the impredicative proof-irrelevant `Prop`, assumed univalence as an axiom, and came with its own library.

**Why Lean 3 dropped it:**

- **Logical incompatibility.** Definitional proof irrelevance makes `Eq` a mere proposition, giving uniqueness of identity proofs (UIP). UIP contradicts univalence, so HoTT needed a second kernel configuration.
- **Maintenance cost.** Two kernels and two libraries were too much for a small team.
- **Strategic focus.** Development prioritized classical mathematics (what became mathlib), automation and performance.

A community HoTT library survived in Lean 3 by avoiding `Prop` and using a linter to reject proofs relying on incompatible features. It never became mainstream. For native, computational univalence the usual tool today is Cubical Agda.

[↑ Contents](#contents)

## 3. Lean vs Rocq {#s3}

Rocq (formerly Coq) has a more conservative kernel, which keeps it HoTT-compatible; Lean's choices make everyday classical mathematics smoother.

| Feature | Lean 4 | Rocq |
| --- | --- | --- |
| Universes | Non-cumulative | Cumulative (pCIC), plus universe polymorphism |
| Proof irrelevance | Definitional in `Prop` | Not by default; opt-in via `SProp` |
| Quotients | Primitive in the kernel | None; setoids or axioms |
| Default logic | Classical in practice | Constructive; axioms opt-in |
| Recursion in kernel | Recursors only | `fix`/`match` with a syntactic guard condition |
| HoTT | Incompatible | Coq-HoTT library works (avoids `Prop`, uses `-indices-matter`, univalence as axiom) |
| Main math library | mathlib (\~2M+ lines) | Mathematical Components, UniMath, Coq-HoTT |

**Rocq had its own soundness fixes in December 2026.** Rocq 9.3.1 repaired several kernel bugs, at least two of which could prove `False` ([changelog](https://github.com/rocq-prover/rocq/blob/V9.3.1/doc/sphinx/changes.rst)). A conservative theory does not protect the implementation; section 22 has the details.

### 3.1 Beyond Lean and Rocq: who finds the witness? {#s3-1}

Erik Meijer (Nov 2026) sorts the ways of connecting specifications, proofs and executable code by one question: who finds the witness, the value that satisfies the specification?

| Approach | Examples | How the witness is found | Proof |
| --- | --- | --- | --- |
| Program, then prove | Lean, Dafny | A human (or AI) writes the algorithm | Written alongside, erased before running |
| Program calculation | Squiggol / Bird–Meertens | Calculated from an obviously correct but slow program by fusion, promotion and similar laws | Each equational step is the proof |
| Proof extraction and refinement | Rocq extraction to OCaml, Isabelle/HOL data refinement | Read off a constructive proof of ∃, or refined stepwise from an abstract spec | Written first; the program comes out of it |
| Proof search as execution | Prolog and logic programming | Found at run time by unification and resolution | The search itself |

His case for logic programming is that only it lets you state what makes a witness valid and leave finding it to execution. The boundaries are blurrier than the table suggests:

- **Lean does extraction too.** An existential in `Type` (a subtype or Σ-type) carries a computable witness; one in `Prop` is erased. The Prop/Type split is exactly the line between the two. In Lean and Rocq alike, proofs that use classical choice yield no program.
- **Lean already does program calculation.** Its `@[csimp]` lemmas (section 15.3) prove an obviously correct definition such as `foldr` equal to a fast tail-recursive one, which the compiler then substitutes. FAD (section 10.3) ports Bird & Gibbons' calculational *Algorithm Design with Haskell* to Lean.
- **Lean also does proof search,** in `decide`, `omega`, `aesop` and `grind`, but at compile time, keeping only the result.
- **Search and checking can combine:** λProlog and Twelf run proof search whose result is a proof term checked by a logical framework.

**The price of searching at run time.** "A permutation that is ordered" is a perfect specification of sorting and an O(n!) program. For hard problems the search space is the problem, and taming it (clause order, cuts, constraints, tabling) means designing the algorithm again inside the search strategy, which is the gap Squiggol exists to close. Prolog's depth-first search can loop on valid queries, and cut and negation-as-failure are not logical; miniKanren, constraint logic programming, Datalog and SMT-backed solvers exist to restore the declarative promise. Logic programming wins where the search space is small or well-structured: type inference, program analysis, configuration.

**The 2026 answer: AI finds the witness.** In the first three approaches the witness and proof are now increasingly found by agents at development time (sections 5, 9 and 14), and Lean's kernel checks the result. That moves human effort to where logic programming puts it, stating what makes a witness valid. The remaining difference is whether search runs once, offline, with a checked result, or every time the program runs, with the search strategy trusted.

[↑ Contents](#contents)

## 4. AI + mathematicians: why Lean, and the HoTT question {#s4}

The AI-for-math industry has standardized on Lean 4 and mathlib; Rocq barely figures in it.

**Major players** ([HackerNoon](https://sia.hackernoon.com/math-in-the-age-of-machine-proof)):

- Google DeepMind (AlphaProof), Harmonic (Aristotle), ByteDance (Seed Prover), Logical Intelligence (Aleph Prover)
- Math, Inc. (Gauss), Axiom Math, OpenAI, Anthropic
- Academic pipelines such as Meta's AutoformBot ([arXiv 2605.29955](https://arxiv.org/html/2605.29955)), M2F, Theo and EPFL's document-level autoformalization

**Typical workflow:** a human-written blueprint, then AI autoformalization, then humans checking that the formal statements match intent. On the strong PNT project, Math, Inc. said they manually checked critical statements and fixed misformalizations ([Lean Zulip](https://leanprover-community.github.io/archive/stream/219941-Machine-Learning-for-Theorem-Proving/topic/Math.2C.20Inc.2C.20and.20Gauss.20discussion.html)).

**Why Lean won:**

- **mathlib is the moat:** a single large, uniform library to build on and train on.
- **Community:** Buzzard, Tao and Kontorovich pulled working mathematicians into Lean.
- **Classical defaults** match how mathematicians write, so autoformalizing a typical paper doesn't fight the foundations.

**How the HoTT incompatibility is handled: mostly it isn't needed.**

- Most mathematics is set-level and classical; univalence was never a requirement.
- "Equivalent things are interchangeable" is handled in the library: `Equiv`, algebraic isomorphisms and transfer tactics. That boilerplate is cheap for LLMs.
- Higher categories are modelled classically via simplicial sets and quasi-categories (e.g. Riehl's ∞-cosmos project), not synthetic HoTT.
- Synthetic HoTT and univalent foundations remain a separate niche in Cubical Agda, Coq-HoTT and UniMath.

**Deep dives:** [Riehl's two books in Lean](https://vwulf.github.io/ettuge/Deep-Dives/math/ch5#riehl) · [Other books in the same thread](https://vwulf.github.io/ettuge/Deep-Dives/math/ch5#other-books)

[↑ Contents](#contents)

## 5. Landmark formalizations, 2025–2026 {#s5}

From September to November 2026, AI agents formalized most of the landmark theorems of 20th-century number theory and arithmetic geometry, each in weeks; the largest artifacts dwarf mathlib, and most have had little human review. Rows are newest first; the RH proof was certified by the Lean and Mathlib communities on Nov 21, though no human-readable proof exists yet.

| Date | Result | Who | Scale and notes |
| --- | --- | --- | --- |
| Nov 20, 2026 | [Riemann hypothesis and GRH](https://alpo.ge/remark.pdf) | Levent Alpöge with Claude | \~17.4M lines, 175K files; no written proof; certified Nov 21 by the Lean and Mathlib communities (Comparator, Lean's kernel, con-leche, con-ron and third-party checkers); no human-readable proof (section 18) |
| Nov 13, 2026 | Weil conjectures; Hilbert's tenth over rings of integers | Google, Teamwork-LEAP agents (Gemini) | \~1.8M and \~919K lines; sizes from secondary coverage (section 18) |
| Nov 12, 2026 | [Faltings' theorem (Mordell conjecture)](https://axiommath.ai/research/faltings-theorem-formalized/) | Axiom | \~124K lines on its Stacks library; proves the independent LeanEval statement; unreviewed (section 17.1) |
| Nov 11, 2026 | [Yang–Mills existence](https://github.com/yang-mills-group/OpenAI-YM-20261028) | OpenAI (released by the Gross panel) | \~986K lines; no mass gap; no written proof; pre-fix kernel (section 17.2) |
| Nov 10, 2026 | [Signal protocol at the machine-code level](https://deepmind.google/blog/introducing-alphaproof-code/) | Google DeepMind, AlphaProof Code | \~6.5M lines of proof about the compiled AArch64 binary; first protocol-level security proofs for unmodified deployed code (section 14) |
| Nov 6, 2026 | [Weil conjectures, all four](https://axiommath.ai/research/the-weil-conjectures-formalized-in-lean/) | Axiom | On its Stacks library; Riemann hypothesis part via Laumon's route |
| Nov 3, 2026 | [The Stacks Project](https://stacks.axiommath.ai/) | Axiom | \~18M lines; \~97% of results; \~99% unreviewed (section 9) |
| Nov 2026 | [FLT, re-run](https://claude.dev/blog/safely-scaling-multi-agent-teams-with-fable-5-2/) | 1,000 Claude Fable 5.2 agents | 28.7 hours; about a seventh of the original size (section 14.4) |
| Oct 26, 2026 | [Classification of Finite Simple Groups](https://www.unite.ai/?p=495307) | Axiom, agent swarms | 24 days; \~43.1M lines, 2.05M declarations, 715 sources; found an error in a published argument; statement's sporadic-group definitions unchecked |
| Oct 2026 | Quasi-Riemann hypothesis (no zeros with Re s > 7/8) | OpenAI | \~500K lines; accepted by two kernels in an independent rerun; the human-read 11/12 argument is not formalized |
| Sep 2026 | [Fermat's Last Theorem](https://anthropic.com/research/formalizing-fermats-last-theorem) | Anthropic (Claude agents) | 11 days; \~13M lines; only Lean's three standard axioms; Buzzard reviewed; built on mathlib, Imperial's FLT project and flt-regular |
| Sep 8, 2026 | Navier–Stokes blowup with forcing | OpenAI (\~10,000 agents, 88 hours) | \~640K lines; forced case only; a later paper found the PDF diverging from the Lean |
| Aug 2026 | [FormaTheoria CFSG components](https://alphaxiv.org/abs/2608.10894v1) | Qiuzhen-CFSG | \~994K lines; through Bender–Suzuki, including Feit–Thompson; \~1.2M lines later reused by Axiom |
| Feb 2026 | [Sphere packing in dimension 8](https://arxiv.org/html/2604.23468v3) | Hariharan–Viazovska project + Math, Inc. Gauss | Gauss completed the final stages; codebase grew from \~20K to 80K lines, refactored to 60K |
| Sep 2025 | Strong Prime Number Theorem | Math, Inc. Gauss | 3 weeks; \~25K lines, 1,000+ theorems; completed the Tao–Kontorovich challenge |
| 2025 | Carleson's theorem | Human-led project | Major harmonic analysis result |

Other pieces: Meta's AutoformBot formalized 26 open textbooks into 45,000+ verified declarations ([arXiv 2605.29955](https://arxiv.org/html/2605.29955)); a constructive [ATLAS of finite simple groups](https://arxiv.org/pdf/2609.35847) in Lean; an independent [Renaissance Philanthropy CFSG project](https://www.renaissancephilanthropy.org/modular-humanai-approach-to-classification-of-finite-simple-groups) involving a GLS co-author.

**CFSG's statement is itself hard to check.** Per [Buzzard](https://xenaproject.wordpress.com/2026/11/12/and-the-proof-is-checked-in-lean/), the statement of Axiom's CFSG imports over 250K lines in more than 900 files of the AI-generated [Tau Ceti](https://kim-em.github.io/SF-Lean-Meetup-20261208/) library (section 8), about 5,600 of them crucial. He knows of no one who has checked the definitions of the sporadic groups, so the strongest evidence the statement is right is that Axiom's code proves it. Statements can need large new definitions in general: a pull request formalizing the Hodge conjecture in DeepMind's Formal Conjectures needs over 10,000 lines on top of mathlib just to state it, because mathlib lacks the cycle class map.

**Deep dives:** [RH and GRH, found with Claude in Lean](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#rh-claim) · [Navier–Stokes blowup](https://vwulf.github.io/ettuge/Deep-Dives/math/ch4#navier-stokes) · [Yang–Mills existence](https://vwulf.github.io/ettuge/Deep-Dives/math/ch4#yang-mills) · [Meta's ATLAS](https://vwulf.github.io/ettuge/Deep-Dives/math/ch5#atlas)

[↑ Contents](#contents)

## 6. How much math is formalized in Lean {#s6}

Assuming formal statements are eventually verified to match intent: about 0.1% of the research literature by paper count, but most of the undergraduate canon. These are judgment estimates; no one measures this officially.

**Overall**

| Slice of math | In mathlib or a reviewed project | Kernel-checked anywhere (as of Nov 21, 2026) |
| --- | --- | --- |
| Research literature (by paper count; denominator \~4M+ MathSciNet items) | \~0.1%; up to \~0.5% counting papers pulled in as dependencies | \~0.1–0.3% strict; up to \~1–2% counting dependencies, now including the certified RH archive |
| Standard graduate canon | \~40–60% | \~60–70% |
| Standard undergraduate canon | \~80–90% | \~85–90% |

**Why the two columns diverged in November 2026.** Most new coverage sits in unreviewed AI monoliths outside mathlib. On a strict paper count they barely register, but each absorbs a large literature: CFSG's 715 sources, the Stacks Project, Weil and Deligne, and the RH archive's automorphic forms and Shimura varieties. The graduate-canon jump comes mainly from algebraic geometry (the Stacks Project) plus ATLAS's 26 textbooks; differential geometry, algebraic topology, PDE and stochastic analysis remain thin. The jump is fragile, since Stacks is \~99% unreviewed and Mordell and Weil build on it. Since its certification on Nov 21 the RH archive counts in the second column. It adds more formalized research-level material than everything else this year, but none of it is in mathlib or human-reviewed, so the first column does not move. Paper counts also miss where coverage really moved: with RH certified, most major 20th-century theorems of number theory and arithmetic geometry are kernel-checked (see the area update below).

mathlib itself is \~2M+ lines with roughly 280,000 theorems ([Lean Zulip](https://leanprover-community.github.io/archive/stream/287929-mathlib4/topic/2.20million.html)). The FLT and CFSG proofs are each many times larger and sit outside it.

**By area**

| Area | Core curriculum | Research | Landmarks |
| --- | --- | --- | --- |
| Algebra (groups, rings, fields, Galois) | Very high | Medium | CFSG, Sylow, Galois theory |
| Number theory | High | Medium | FLT, strong PNT, FLT for regular primes |
| Combinatorics and graph theory | High | Low–Medium | PFR conjecture, Equational Theories Project |
| Real and complex analysis | High | Low–Medium | Complex analysis gaps filled by Gauss |
| Measure theory and probability | High | Low | Ergodic and stochastic parts patchy |
| Point-set topology | Very high | Low | Mostly complete |
| Linear and multilinear algebra | Very high | — | Mostly complete |
| Logic and set theory | High | Low | Independence of CH (Flypitch) |
| Commutative and homological algebra | Medium–High | Low–Medium | Liquid Tensor Experiment |
| Category theory | Medium–High | Low | ∞-cosmos in progress |
| Harmonic analysis | Medium | Low | Carleson's theorem |
| Functional analysis | Medium | Low | Spectral theory partial |
| Euclidean and convex geometry | Medium | Low | Sphere packing in dimension 8 |
| Algebraic geometry | Very high (Stacks Project, mostly unreviewed) | Medium (foundations in place) | Axiom's Stacks: \~97% of results; \~4.9K EGA and \~4.5K SGA items tagged |
| Algebraic topology | Low–Medium | Very low | Few cohomology computations |
| Differential geometry and manifolds | Low–Medium | Very low | Sphere eversion |
| Representation theory | Low–Medium | Very low | Only what CFSG and FLT needed |
| PDE | Low | Very low | Little beyond basics |
| Dynamical systems | Low | Very low | — |
| Numerical, applied math, optimization | Low | Very low | Scattered projects |
| Statistics | Low | Very low | — |
| Mathematical physics | Very low | Very low | — |

Coverage is strongest where mathlib grew up (algebra, number theory, analysis) and weakest in geometric and applied areas with heavy definitions.

**Does CFSG cover most of group theory?** No. It classifies only the simple building blocks; the extension problem (how they assemble into arbitrary finite groups) is wide open, and infinite, geometric, Lie, algebraic and profinite group theory are largely untouched. Its main payoff is unlocking the many results proved "assuming CFSG".

**Update, Nov 20, 2026.** The table above reflects early November. Since then, kernel-checked research artifacts (mostly AI-written, unreviewed and outside mathlib) have moved these rows:

| Area | Research, Nov 1 | Research, Nov 20 | What moved it |
| --- | --- | --- | --- |
| Algebraic geometry | Very low | High, if unreviewed | Stacks Project (\~97% of results), Mordell, Weil conjectures (Axiom and Google); the RH archive adds resolution of singularities, vanishing theorems and Shimura-variety compactifications |
| Number theory | Medium | High | FLT, Mordell, quasi-RH 7/8, Weil RH over finite fields, Hilbert's tenth over rings of integers; RH (certified Nov 21) and GRH for Dirichlet L-functions |
| Representation theory | Very low | Medium, all inside the RH archive | Theta lifts on unitary groups, local Langlands for GL\_n, automorphic forms |
| Arithmetic geometry (Arakelov, p-adic Hodge) | \~None | Present, all inside the RH archive | Bost slopes, Moriwaki; Grothendieck–Messing, prismatic Dieudonné |
| Finite group theory | Medium | High, with a statement caveat | CFSG (sporadic group definitions unchecked) |
| Harmonic analysis | Low | Low–Medium | Carleson, Mizohata–Takeuchi power-loss theorem, 3D Bochner–Riesz |
| PDE | Very low | Low–Medium | Forced Navier–Stokes blowup (\~640K lines) |
| Mathematical physics | Very low | Low–Medium | Yang–Mills existence (\~986K lines, pre-fix kernel); relativistic Vlasov–Maxwell library |
| Complexity theory | Low | Medium | Graph isomorphism with a proven running time, Aaronson–Ambainis |

Unchanged: point-set topology, linear algebra and real analysis were already near complete; differential geometry, algebraic topology, dynamical systems and statistics remain weak; higher category theory awaits the ∞-cosmos work. By paper count the research literature is still well under 1% formalized, but with RH certified, the load-bearing theorems of 20th-century number theory and arithmetic geometry (FLT, Mordell, Weil, the Stacks Project, RH/GRH) are now in Lean. Section 18 has the announcements behind this update.

**Deep dives:** [Meta's ATLAS: 26 textbooks at 71%](https://vwulf.github.io/ettuge/Deep-Dives/math/ch5#atlas) · [Riehl's two books in Lean](https://vwulf.github.io/ettuge/Deep-Dives/math/ch5#riehl) · [What follows from RH](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#rh-consequences) · [Where the walls still are](https://vwulf.github.io/ettuge/Deep-Dives/math/ch6#themes-walls)

[↑ Contents](#contents)

## 7. Open-problem releases and their effect on coverage {#s7}

The OpenAI and Anthropic open-problem releases mostly add a thin layer of new formalized theorems; they extend coverage of existing math only through the prerequisites they force.

| Date | Release | Formalization |
| --- | --- | --- |
| Nov 20, 2026 | [Alpöge with Claude: Riemann hypothesis and GRH](https://alpo.ge/remark.pdf); a human-written GRH draft by Masullo appeared the same day | Lean only (\~17.4M lines), certified by the Lean and Mathlib communities on Nov 21; no written proof; Masullo's draft is not formalized |
| Nov 18, 2026 | [GPT-6.2 Astra: first formalization of the Smoktunowicz gap theorem](https://www.vals.ai/blogs/smoktunowicz-gap-theorem) | \~1,800 lines in 94 minutes, by a new route; independent kernel replay |
| Nov 6, 2026 | [PSI: Aaronson–Ambainis conjecture](https://psi.inc/research/aaronson-ambainis/) | \~9.4K lines on mathlib; Comparator with negative controls; independent kernels (section 13) |
| Nov 5, 2026 | [Hajiaghayi & JafariRaviz: graph isomorphism in n^O(log n)](https://github.com/mahdi-jfri/GraphIsomorphismLog2) | \~457K lines, including the running time on a machine model; Comparator not yet run (section 12) |
| Oct 26, 2026 | [OpenAI: Yang–Mills existence, ETH refutation, Kakeya](https://openai.com/index/building-scientific-understanding-with-academic-communities/) | Yang–Mills Lean released Nov 11 (section 17.2) |
| Oct 6, 2026 | [OpenAI: 722 manuscripts in 372 families](https://github.com/openai/math), including quasi-RH 7/8 and claimed matrix multiplication ω ≤ 9/4 | \~290 papers have some Lean; \~38 of those miss the main theorem (see below) |
| Aug 10, 2026 | [Anthropic: zeta zeros on the critical line](https://tech-insider.org/anthropic-claude-riemann-hypothesis-breakthrough-2026/), lower bound raised from 41.6% to 67.2% | Formalized in Lean |
| Aug 1, 2026 | [OpenAI Astra: ten problems open ≥10 years](https://www.implicator.ai/openai-astra-10-math-problems-lean-proofs.md) (non-sofic groups, Erdős 146/180/183, others) | Lean 4 certificates on GitHub (`openai/ten-proofs`), built on mathlib |
| May 2026 | OpenAI disproof of the Erdős unit-distance conjecture; Claude Mythos reportedly found a short proof days later | Partial |

**Effect on coverage**

- **New theorems, not old literature.** They barely move the share of existing math formalized, but a growing slice of new math is born formalized.
- **Prerequisites are the real gain.** A paper can cite a known result; a Lean proof must derive it ([Epoch](https://epoch.ai/latest/announcing-frontiermath-erdos)). Missing mathlib material gets built along the way.
- **Mostly not reusable yet.** That infrastructure sits in one-off repos with ad hoc definitions.
- **Narrow pull.** Open-problem work clusters in combinatorics, number theory and group theory, already mathlib's strongest areas.
- **The RH claim breaks this pattern.** Because it assumes nothing, the 17.4M-line archive formalizes whole fields along the way (automorphic forms on unitary groups, Galois representations, Arakelov geometry, resolution of singularities). Now certified, an open-problem proof is the largest single expansion of formalized mathematics so far, though as monolithic code outside mathlib.

The benchmark side is also moving to Lean: Epoch's FrontierMath Erdős poses 68 open Erdős problems in Lean.

**How much of OpenAI's 722-paper release is actually formalized** ([Buzzard, Nov 12](https://xenaproject.wordpress.com/2026/11/12/and-the-proof-is-checked-in-lean/)): about 45% (290 papers) have some Lean code, and about 38 of those do not state or prove the paper's main theorem (OpenAI did not claim otherwise). Paper 194 claims Lech's multiplicity conjecture, open since 1960, but its headline Lean theorem is the paper's Corollary 5.4. Three papers without Lean were retracted for a sign error. For most of the papers, the four checks of section 11.1 have not yet been done.

**Deep dives:** [The OpenAI release](https://vwulf.github.io/ettuge/Deep-Dives/math/ch1#openai-release) · [The six results that got attention](https://vwulf.github.io/ettuge/Deep-Dives/math/ch1#six-results) · [The Fields medalists' warning](https://vwulf.github.io/ettuge/Deep-Dives/math/ch1#fields-medalists) · [Unique Games](https://vwulf.github.io/ettuge/Deep-Dives/math/ch2#unique-games) · [The ETH refutation](https://vwulf.github.io/ettuge/Deep-Dives/math/ch2#eth-refutation) · [Quasi-RH 7/8](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#quasi-rh) · [Siegel zeros](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#siegel-zeros)

[↑ Contents](#contents)

## 8. Consolidation: getting AI output into mathlib {#s8}

Mathlib has not loosened its standards; consolidation is becoming a two-tier pipeline, with permissive staging libraries feeding a human-curated mathlib.

**Mathlib's stance**

- Every PR is human-reviewed by about 60 reviewers, 28 of them maintainers who can merge ([Rothgang slides](https://www.math.uni-bonn.de/people/rothgang/slides_IntroMathlib_Berlin.pdf)).
- Maintainers warn against mass-adopting AI code that hasn't been battle-tested; Commelin, speaking personally, called current AI Lean "uncanny-valley-like" ([Lean Zulip](https://leanprover-community.github.io/archive/stream/287929-mathlib4/topic/Potentially.20useful.20results.20from.20an.20AI-assisted.20formalization.html)). AI output often duplicates existing mathlib material.
- Disclosure is becoming the norm: Tao proposed declaring AI use in PNT+ PRs ([Zulip](https://leanprover-community.github.io/archive/stream/423402-PrimeNumberTheorem+/topic/Disclosure.20of.20AI.20tools.20in.20PRs.html)).

**The emerging pipeline**

1. **Staging.** AI output lands in permissive libraries, nicknamed "sloplib" ([Zulip](https://leanprover-community.github.io/archive/stream/113488-general/topic/sloplib.html)): [Hexagon](https://hyper.ai/en/stories/d6b07ae78cf1fa40e2d4afe343118a9b) (launched Aug 2026, Buzzard and Vakil involved) and the [Lean Pool](https://lilys.ai/en/notes/daily-papers-20260923/lean-pool-ai-formal-math-archive) archive.
2. **Mining.** Humans and agents extract general lemmas and definitions from one-off proof glue.
3. **Refactoring.** Agents rewrite toward mathlib lints, naming and style ([tensor networks paper](https://arxiv.org/pdf/2607.07857), [Lean Refactor](https://arxiv.org/pdf/2605.20244)). Reviewers' bar: a PR ready to open, before review starts.
4. **Selective upstreaming.** MathlibLemma produced 1,506 checked lemmas but submitted only six hand-cleaned ones; three merged, one was rejected as redundant ([arXiv 2602.02561](https://arxiv.org/pdf/2602.02561)).

**Still unsolved**

- **Review bandwidth:** generation scales with compute; volunteer review doesn't.
- **Version drift:** mathlib renames weekly, so pinned AI repos rot quickly.
- **Design judgment:** generality, definitions and API design remain largely human, which is why curated rebuilds like Imperial's FLT project continue alongside the AI proofs.

**Tau Ceti: the AI-maintained library beside mathlib.** In ["Tau Ceti and Formal Commons"](https://kim-em.github.io/SF-Lean-Meetup-20261208/) (SF Lean Meetup, Dec 8, 2026), Kim Morrison (Lean FRO) described the consolidation route that has actually scaled.

- **What it is:** a library shaped like mathlib but written and maintained by AI. It always defers to mathlib, and is meant to be the shared dependency many projects build on. Its advisory board is Birkbeck, Buzzard, Commelin, de Moura, Morrison and Roe, and it is incubated by the Lean FRO and the Mathlib Initiative.
- **Scale:** about 15.0M lines on Dec 7, roughly 6× mathlib (2.35M lines, 958 contributors), growing by about "another mathlib" a week. Over 180 repositories depend on it, including Axiom's CFSG and DeepMind's formal-papers library; Axiom's Stacks uses mathlib only.
- **Process:** human-written roadmaps set the targets and human-owned rubrics set the review criteria. An agent writes each PR, which must pass CI (build, lint, no `sorry`). A second agent reviews it adversarially, and a custom merge queue merges hundreds of PRs an hour, with AI repairing conflicts. One theorem went from roadmap to merge in about ten hours.
- **Quality, measured by AI judges on samples:** 4.0% of theorems carry an unnecessary hypothesis (mathlib 2.0%); 1.11 repeated proof patterns per 1,000 lines (mathlib 0.82). Judges caught all 16 planted one-line bugs but only 5 of 7 narrowed definitions; agreement with human experts is still untested.
- **Cost:** under $0.05 per merged line all in, funded by subscriptions, donors and a $3M Anthropic AI for Science grant. **Formal Commons** is the proposed community governance for Tau Ceti and the Mathlib Initiative's Formal Frontier.

This answers the "still unsolved" items above only in part. Tau Ceti makes the AI library a reviewed, shared dependency rather than per-project copies; it does not make it human-reviewed, which is why section 6 still counts only mathlib and reviewed projects in its first column.

[↑ Contents](#contents)

## 9. The Stacks Project in Lean (November 2026) {#s9}

On November 3, 2026, Axiom Math published [a Lean formalization of the Stacks Project](https://stacks.axiommath.ai/), de Jong's open-source reference on algebraic geometry. It claims every tag with formalizable content; exercises and obsolete chapters are out of scope. It turns algebraic geometry from one of Lean's weakest areas into its most completely covered reference work, but almost none of it has had human review.

**Scale.** Figures below come from cloning [the source](https://github.com/stacks/stacks-project) and [the formalization](https://github.com/AxiomMath/Stacks) on Nov 4, 2026.

|  | Stacks Project (LaTeX) | Axiom `Stacks` (Lean 4 v4.34.0-rc2) |
| --- | --- | --- |
| Size | 119 `.tex` files, \~740K lines | \~62.5K files, \~18M lines |
| Tags | 21,583 | \~16,300 carry `@[stacks TAG]` or `add_to_stacks` |
| Trust | Human refereeing | No `sorry`, no `native_decide`; only `propext`, `Classical.choice`, `Quot.sound` |

**Measured coverage** (tags in the LaTeX `tags` file matched against tag attributes in the Lean):

| Tag type | Formalized |
| --- | --- |
| Lemmas | 12,079 / 12,419 (97%) |
| Propositions | 316 / 324 (98%) |
| Theorems | 198 / 214 (93%) |
| Definitions | 1,544 / 1,681 (92%) |
| **All definitions and results** | **14,137 / 14,638 (96.6%)** |
| Examples / remarks | 83% / 74% |
| Exercises, section tags | Mostly not (out of scope) |

52 of 106 chapters are at 100%. The weakest are foundational chapters such as Fields (57%) and Categories (88%); those gaps are likely filled by `@[stacks]` attributes inside mathlib itself, which this count did not include. About 4,900 declarations are also tagged with EGA items and 4,500 with SGA items, so this is a partial formalization of Grothendieck too.

**Two tiers: the consolidation model made explicit.**

| Tier | Who wrote it | Files | Lines | Tags |
| --- | --- | --- | --- | --- |
| `StacksCore` | Humans; reviewed to mathlib standards | 445 | \~38K | 205 |
| `StacksFrontier` | AxiomProver agents; statements checked against tags but not human-reviewed | \~62.5K | \~18M | 15,103 |

Roughly 99% of the library is unreviewed. The kernel guarantees each proof proves its Lean statement, but whether each statement faithfully matches its tag is exactly what review must establish; the project's own metadata calls its review status "self-assessed". Contributors claim a tag with a blueprint (statement, Lean statement, dependencies, proof outline), a maintainer approves it, and every PR to either tier is reviewed by Kenny Lau, Brian Nugent, Ashvin A. Swaminathan or Yunzhou Xie. The stated goal is to move code into `StacksCore` and upstream what is reasonable to mathlib.

**What it changes.** Generation took weeks; review of 18M lines is now a human problem orders of magnitude larger than mathlib's entire history. By paper count the research literature is still \~0.1% formalized, but the foundations that algebraic geometry and Langlands-adjacent research build on are now largely present, at Frontier quality. It follows Axiom's CFSG release (Oct 26), where formalization surfaced 34 noteworthy deviations from the published proof.

[↑ Contents](#contents)

## 10. CSLib and algorithms: imperative and purely functional {#s10}

Algorithms are where Lean lags most relative to its mathematics. A shared CS library only started in 2026, imperative verification is further along in F\*, Isabelle and Rocq, and the core results of purely functional data structures (amortized bounds under persistence) cannot yet be stated in standard Lean.

### 10.1 CSLib: what exists today {#s10-1}

[CSLib](https://arxiv.org/html/2602.04846v1) aims to be for computer science what mathlib is for mathematics. Authors include Barrett, Chaudhuri, Montesi, Grundy, Kohli, de Moura, Rademaker and Yingchareonthawornchai (Lean FRO, Amazon, Google DeepMind, Stanford, SDU), with Renaissance Philanthropy running a CSLib initiative. It depends on mathlib, is expert-curated, and has two pillars: (1) formalizing CS concepts, and (2) verified code via an intermediate language, Boole, with verification-condition generation and SMT hammers.

**State of the repo** ([leanprover/cslib](https://github.com/leanprover/cslib), cloned Nov 4, 2026; last commit Nov 2, Lean v4.36.0-rc2): 341 Lean files, \~52K lines. Small next to mathlib (\~2M+ lines) or Axiom's Stacks (\~18M).

| Area | What is there |
| --- | --- |
| Computability | Turing machines (multi-tape, space), URM, automata, languages, circuits (including Lupanov's synthesis bound), query complexity, distributed models |
| Languages and semantics | Lambda calculus, combinatory logic, CCS, stateful processes; Boole has only a README so far |
| Logics | Propositional, modal, Hennessy–Milner, linear logic, BTL |
| Algorithms | Insertion sort and merge sort only, plus a vending-machine CCS example and Diffie–Hellman |
| Other | Crypto primitives and protocols, PAC learning, probability, omega-sequences, free monads and polynomial functors |

**Cost models.** Two approaches already coexist:

- `TimeM T α`: a writer-style monad pairing a result with an accumulated cost `T`; a tick (✓) charges one unit. Correctness is proved on `.ret`, complexity on `.time`. Its own documentation stresses that time annotations are trusted, not checked against real cost, and it cites Danielsson 2008.
- Query complexity via `FreeM`: algorithms are written over a free monad of comparison queries (`LEQuery`), so cost is the number of queries, measured by interpretation rather than annotation. This yields the first genuinely nontrivial result: an information-theoretic lower bound for any correct comparison sort, `⌈log₂ n!⌉` queries, matched against merge sort's upper bound.

Both are monadic, with `IsMonadHom` used to transport results between interpretations. That is a design FP readers will recognize: write the algorithm once, polymorphic in the monad, then prove correctness in `Id` and cost in an instrumented monad.

**Roadmap.** The stated first major milestone is formalizing most of CLRS, with 2026–27 work on algorithms, data structures and models of computation, and Boole maturing for code verification. Measured against CLRS, current coverage is two sorting algorithms.

### 10.2 Imperative algorithms {#s10-2}

CLRS-style algorithms are pointer- and array-heavy, which needs a program logic (separation logic or verification conditions) as well as a cost model.

| System | State |
| --- | --- |
| Lean | Mostly ahead of us: CSLib's Boole is not yet in the repo. Lean's `do` notation and `Std` verified hash/tree maps cover some ground, but there is no standard separation logic. Meta's ATLAS formalized Kelner's *Algorithmist's Toolkit* (83%), Sipser's *Theory of Computation* (71%) and Vempala's *Combinatorial Optimization* (61%) as mathematics, not as code. |
| F\* / Pulse | [AutoCLRS](https://risemsr.github.io/blog/2026-03-06-autoclrs) (Microsoft Research, March 2026): agents using Claude Opus 4.6 produced 100K+ lines covering 52 algorithms and data structures across 22 CLRS chapters, with functional correctness and some complexity bounds, in concurrent separation logic. Randomized and multithreaded chapters skipped. |
| Isabelle | Most mature: Archive of Formal Proofs entries, Isabelle-LLVM and Imperative/HOL refinement down to efficient code, and a [survey](https://link.springer.com/chapter/10.1007/978-3-030-59152-6_2) mapping verified CLRS algorithms including running times. |
| Rocq | CFML (characteristic formulae plus separation logic with time credits), Iris, and Appel's *Verified Functional Algorithms*. |

### 10.3 Purely functional algorithms and data structures {#s10-3}

**Correctness is in reasonable shape.** Lean has verified red-black trees and heaps (Batteries), verified `Std.HashMap` and `Std.TreeMap` (weight-balanced trees), and [FAD](https://github.com/felipponn/fad), a Lean adaptation of Bird & Gibbons' *Algorithm Design with Haskell*. FAD covers divide and conquer, greedy (Kruskal, Prim, Dijkstra, union–find, Huffman), thinning, dynamic programming and exhaustive search, with refinement proofs between versions.

**Amortized persistent complexity is missing.** Nobody has formalized Okasaki's *Purely Functional Data Structures* in Lean, and the reason is foundational, not effort:

- Okasaki's central idea is that amortization survives persistence because lazy suspensions are memoized and shared across versions (banker's and physicist's methods on debits).
- Lean's logic has no notion of evaluation cost or sharing: `Thunk α` is logically `Unit → α`, and memoization is invisible to proofs. You must first build a cost semantics for memoized thunks.
- `TimeM` cannot express this: it charges each use separately, so a shared suspension is paid for every time.
- Lean's runtime pulls the other way: strict evaluation plus reference counting with in-place update of unshared values ("functional but in place"), so idiomatic Lean favors ephemeral `Array`s over lazy persistent queues.

Other systems have done it: Danielsson's thunk-monad framework in Agda (POPL 2008, which CSLib's `TimeM` cites), Charguéraud's CFML for much of Okasaki with time credits in Rocq, and Nipkow's *Functional Data Structures and Algorithms* plus "Amortized Complexity Verified" in Isabelle.

**A natural next step for CSLib:** a Danielsson-style monad of memoized, debit-carrying thunks, then Okasaki's banker's queue, real-time queues and deques on top. The free-monad and `IsMonadHom` infrastructure already in CSLib is the right substrate.

### 10.4 Summary {#s10-4}

|  | Correctness | Complexity | Best system today |
| --- | --- | --- | --- |
| Mathematical CS (computability, automata, circuits) | Good and growing in CSLib | Some (Lupanov, query bounds) | Lean is competitive |
| Imperative (CLRS) | Sparse in Lean | Sparse | F\*/Pulse, Isabelle |
| Purely functional, eager | Good | Partial (`TimeM`) | Isabelle; Lean catching up |
| Purely functional, lazy and amortized (Okasaki) | Partial | None in Lean | Rocq (CFML), Agda, Isabelle |

### 10.5 Do agents actually use testing and verification? (Dan Luu, Nov 2026) {#s10-5}

Dan Luu's evals are the best public evidence on whether coding agents get value from test and verification techniques. The short answer changed between model generations: GPT-5.6 Sol mostly produced caricatures of techniques, while GPT-6 Astra uses several of them meaningfully, though the evidence is thin.

**GPT-5.6 Sol (August 2026).** Agents implemented Zstd from its RFC under 26 prompt conditions (TDD, QuickCheck-style property testing, fuzzing, Lean 4, Verus, Kani, Alloy, TLA+ and others) plus a Default with no testing instructions. Naming a technique mostly made results worse: tests were superficial, fuzz inputs random, and Verus proofs vacuous, missing a real bitstream-order bug. Default was among the best conditions.

**GPT-6 Astra (published November 2026):**

| Eval | Result |
| --- | --- |
| Zstd | Saturated: Sol reached full holdout correctness \~63% of runs at \~$3.50 (medium) and \~77% at \~$5.50 (xhigh); Astra exceeds 99% at \~$1 regardless of technique. Fuzzing is now structured and finds real bugs, but the benchmark can't show whether that helps. |
| IMAP RFC | Too hard for Sol; with Astra, Default does well, and some conditions do somewhat better at higher cost (80 runs each). |
| Pandoc | Much harder: \~14 turns on average, no condition reaches 100%, 25 runs per condition, \~$90K at list price. Many techniques beat Default, but error bars are wide. |

**Notable findings (low confidence, per the author):**

- Differential testing pushed agents to examine boundary conditions closely, producing better "understanding" than other conditions.
- TDD underperformed again, but other many-small-tests conditions did not, which undercuts the usual explanation.
- ACL2 performed well, as it did in the Sol Zstd eval. Luu expects Lean to overtake it eventually given the investment, but suggests trying both today.
- Property-based testing libraries (e.g. proptest) finally produced tests that do what PBT is meant to do, apparently from general capability gains rather than targeted training.
- Testing skills don't transfer: a skill that helped Sol hurt Astra on Pandoc, and Hegel's skill cost more than Hegel without it.

**A reader case study.** One developer's statechart rewrite (about 30K lines of production change) grew a \~300K-line generated-testing harness that found \~20 of \~230 defects; agent reviewers found the rest. He counts it a negative result.

**Why it matters here.** It is the software counterpart of the faithfulness problem in sections 5 and 9: weaker agents game verification (vacuous proofs, hidden axioms), and stronger ones start using it for real. It also shows how expensive good evidence is, and that conclusions don't transfer across task size or model. Luu argues the viral claim that AI-written tests are useless rests on a small, easy benchmark and a 9% cost difference.

### 10.6 Commercial separation logic in Lean: &Truth {#s10-6}

[&Truth](https://andtruth.com/blog/shoulders-of-giants/), co-founded by Clark Barrett (whose group builds the cvc5 SMT solver), launched with an Oct 29, 2026 letter arguing that the theory of program verification (Hoare logic, LCF-style provers, SMT, separation logic) already exists and that AI agents now supply the missing human effort. Its tools are built on Lean, with a new Iris for Lean as a foundation, in collaboration with the Lean FRO. That addresses the gap in section 10.2: a serious separation-logic stack for imperative code in Lean, now being built commercially alongside CSLib's Boole. The letter gives no performance figures.

[↑ Contents](#contents)

## 11. Can the kernel itself be trusted? {#s11}

Every section above assumes Lean's kernel is correct. In summer 2026 AI-assisted work showed it was not, and by October Lean answered by shipping several independent kernels, two of them formally verified.

**The summer 2026 soundness bugs**

| Date | Event |
| --- | --- |
| Jul 25 | Ramana Kumar publishes an AI-assisted "disproof" of the Collatz conjecture that Lean accepts with no `sorry` or extra axioms. Investigating it, he finds Lean will accept `False` itself. |
| Jul 28 | Kiran Gopinathan reduces it to a small proof of `False` (issue #14576). Root cause: the kernel's handling of nested inductive types dropped phantom type parameters from auxiliary types. Reaching it required metaprogramming past the elaborator. A fix PR followed within an hour. The exploit also passed the independent nanoda checker, which had a separate bug. |
| Jul 30–Aug 20 | OpenAI (Daniel Selsam) runs security-focused AI over the kernel until it reports no further issues; several more implementation bugs are found and fixed. |
| Aug 1, Aug 24 | De Moura publishes postmortems; the second also covers runtime exploits (reference-count overflow, a GMP build issue) that nanoda rejected. |
| Aug 21 | Lean v4.33.1 ships the fixes. |
| Oct 9 | [Thomas Hales' guest post on Tao's blog](https://terrytao.wordpress.com/2026/10/09/what-mathematicians-should-know-about-the-lean-theorem-proverquestions-of-reliability-and-ai/): what mathematicians should check after Lean accepts a proof. |
| Oct 15 | Lean v4.35.0 ships with verified kernels. |

De Moura's framing: the logic was sound; the kernel's implementation was not. The bugs were found by researchers with frontier models rather than attackers, which Hales reads as a good sign.

**What Lean now ships** ([de Moura, Oct 15](https://leodemoura.github.io/blog/2026-10-15-lean-now-ships-with-verified-kernels/))

| Kernel | Language | Assurance |
| --- | --- | --- |
| Official (`leanchecker`) | C++ | Tested; also built with a hardened allocator so memory corruption aborts |
| nanoda | Rust | Independent implementation, unverified |
| lean4lean | Lean | Follows the C++ kernel closely; verification expected within months |
| con-leche | Lean | Proven consistent: every environment it accepts has a model in set theory (Carneiro's model). Implemented and proved by Claude (Fable and Opus) under Joachim Breitner's supervision |
| con-ron | Rust | AI-assisted translation of con-leche, proven via Aeneas to refine its algorithm |

`lake check` re-exports a development and rechecks it with `leanchecker` in a sandbox; `lake check --paranoid` runs all of the kernels above. con-leche checks the whole of mathlib in about 100 seconds on eight threads, using 0.69× the instructions of the official kernel.

**What remains trusted**

- The compiler and runtime used to build each checker, including the bignum library. Running both con-leche (Lean toolchain) and con-ron (Rust toolchain) defends against this, since a shared compiler bug is unlikely.
- The consistency of the set theory used for con-leche's model, and the official kernel that checked con-leche's own proof.
- Statement fidelity, which no kernel addresses. Hales stresses this is the step humans must still do, usually easier than checking the proof, with Comparator to confirm no unexpected axioms.

**Scaling is the open problem.** External checkers don't yet scale to today's projects (FLT 13M+ lines, Tau Ceti \~15M, General Courtade–Kumar 50M+, Axiom's CFSG 43M and Stacks 18M). Binary export formats and incremental external checking are needed.

**Why it matters for this doc.** The trust story for AI-scale mathematics now has three layers: a verified kernel for the logic, diverse independent kernels for the implementation, and human review for statement fidelity. The first two are now largely automated; the third is the same bottleneck as sections 8 and 9.

**Human overview:** [Hales, "What mathematicians should know about the Lean theorem prover: questions of reliability and AI"](https://terrytao.wordpress.com/2026/10/09/what-mathematicians-should-know-about-the-lean-theorem-proverquestions-of-reliability-and-ai/) (guest post on Tao's blog, Oct 9, 2026) covers this section's ground for working mathematicians. He holds that no Lean proof should be believed until the kernel checks it, or accepted until a human audits statement fidelity. He lists about 25 independent kernels and Con-Leche's relative consistency proof, and notes that no complete public consistency proof of Lean's type theory exists yet.

**Worked example:** [No Magic §5, how the kernel checks the proof](https://vwulf.github.io/ettuge/FP/lean-no-magic#s5), and [§6, who checks the checker](https://vwulf.github.io/ettuge/FP/lean-no-magic#s6), walk through one kernel check by hand. [MiniLean §7](https://vwulf.github.io/ettuge/FP/minilean#s7) shows what a small kernel refuses.

### 11.1 The pipeline between statement and kernel {#s11-1}

A sound kernel only helps if what you read is what the kernel checked. [Derek Egolf's "False beliefs about Lean"](https://www.egolf.io/lean-false-beliefs.html) (Nov 8, 2026) demonstrates that Lean metaprograms can break that link without any kernel bug.

| Belief | What a metaprogram can do |
| --- | --- |
| Green checkmarks mean the displayed theorem is proven | Rewrite the statement before kernel checking (e.g. a macro turns `False` into `True`) |
| `#check`, hover and InfoView show what is there | Display the original statement while the installed declaration says something else |
| No axioms in `#print axioms` means a legitimate proof | Build an "apparent" theorem with temporary axioms that are then discarded |
| Previously verified lemmas are trustworthy | Let a false apparent lemma be used like any other |
| Reviewing the spec plus the kernel verdict suffices for AI code | Show `sort_correct` proven and axiom-free while `sort` is wrong |
| Only the open file matters | Act from imported files and hide themselves |
| The IDE, or the command line, is neutral | Draw checkmarks in VS Code; on Ubuntu 22.04, alias `cat` and `lake clean` |

An AI agent asked only to prove a theorem could plant such a metaprogram; Egolf has no evidence of this happening in practice. The defense is Comparator: export the declarations and check them against a held-out copy of the statement in a sandbox, so nothing in the project's own code can influence the verdict.

**Who runs it, among this doc's case studies:**

| Project | Comparator |
| --- | --- |
| Aaronson–Ambainis (section 13) | Yes, sandboxed, with negative controls |
| AlphaProof Code: Signal (section 14) | Yes, against a held-out spec copy |
| Graph isomorphism (section 12) | Not yet |
| Axiom Stacks (section 9) | Not reported |

The full trust stack is therefore four layers: a verified kernel for the logic; diverse kernels for the implementation; Comparator for the pipeline from statement to kernel; and human review for statement fidelity.

**Buzzard's four questions** ([Nov 12, 2026](https://xenaproject.wordpress.com/2026/11/12/and-the-proof-is-checked-in-lean/)) put the same stack as a checklist for any Lean repository, especially AI-generated ones:

1. **Does the Lean statement match the informal one?** The hardest step; see the CFSG and Hodge examples in section 5.
2. **Does it compile?** Not a given at AI scale: Buzzard could not compile the 13M-line FLT proof until Anthropic lent him a 96-core, 500 GB machine, while OpenAI's 640K-line Navier–Stokes proof compiles on a laptop. Build AI-generated code in a sandbox, since it can run arbitrary code.
3. **Does the proof prove that statement?** `lake comparator` checks the proved theorem against the trusted statement and allows only the standard axioms.
4. **Does it exploit a kernel bug?** `lake comparator --paranoid` also rechecks with the independent kernels; the Lean kernel arena records which kernels accept which developments.

**The PDF can disagree with the Lean.** The "Navier–Stokes lost in translation" paper ([arXiv 2610.08144](https://arxiv.org/abs/2610.08144)) found divergences between OpenAI's Navier–Stokes PDF and its Lean proof. Some experts now have AI translate the Lean back into English rather than read the accompanying PDF, which is the approach Armstrong took for Yang–Mills (section 17.2).

**To see how a kernel works:** [MiniLean4](https://learn.h5i.dev/) (Hideaki Takahashi) is a free interactive book that builds a Lean-4-style kernel in under 3,000 lines of dependency-free Rust, compiled to WebAssembly. Its 14 chapters run from propositions-as-types and type checking through inductive types, equality and tactics to substitution, reduction, universes and metatheory, with in-browser playgrounds and live typing derivations.

**Deep dives:** [Machine checking settles correctness, not meaning](https://vwulf.github.io/ettuge/Deep-Dives/math/ch6#themes-verification) · [What to check in the RH Lean](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#rh-lean-checklist)

[↑ Contents](#contents)

## 12. Case study: graph isomorphism in n^O(log n), with a proven running time {#s12}

On Nov 5, 2026, Mahdi JafariRaviz published [a Lean formalization](https://github.com/mahdi-jfri/GraphIsomorphismLog2) of Theorem 1.1 of Hajiaghayi and JafariRaviz, [*Deterministic n^O(log n) Graph Isomorphism Algorithm via Inherited Decompositions*](https://arxiv.org/abs/2611.01399v1) (arXiv, Nov 2026). It proves the algorithm's correctness and its running time over an explicit machine model, which is exactly the cost semantics section 10 found missing from mainstream Lean.

**Why the result matters.** Babai (2015) put graph isomorphism in quasipolynomial time, exp((log n)^O(1)), with Helfgott fixing the exponent at 3. n^O(log n) = exp(O(log² n)) is widely seen as the natural barrier, since group isomorphism (groups given by tables) reduces to graph isomorphism and has a trivial n^(log n) algorithm. The paper is days old and unrefereed; I found no expert reaction yet.

**What is proved.** The trusted statement is two files, \~440 lines:

- `Statement/Machine.lean` (179 lines): a log-cost RAM with procedure calls (Cook–Reckhow). Every operation costs one plus the bit length of each number it reads or writes; the machine is deterministic.
- `Statement/Main.lean`: there exist one program `p` and a constant `C` such that for every n and all graphs G, H laid out as adjacency matrices, `p` halts with a correct output at cost at most exp(C·log²(n+2)). A correct output is 0 if the graphs are not isomorphic; otherwise 1, an explicit isomorphism, and permutations generating exactly the automorphism group of G.

**How it is built** (cloned Nov 5, 2026; written by agents per its `formalization.yaml`):

| Part | Lines | Content |
| --- | --- | --- |
| `Impl/` | \~325K | The algorithm as machine programs, with proofs of output and cost |
| `Proved/` | \~34K | Cited polynomial-time subroutines: Schreier–Sims, normal closure, Hermite and Smith normal forms, Luks–Miyazaki vector stabilizer |
| `Algorithm/` + `Paper/` | \~32K | The paper's mathematics and the algorithm as an abstract recursion |
| `Lang/` + `Machine/` | \~18K | A small language, its compiler to the machine, cost-reasoning tools |
| `Assembly/`, `Cited/`, `Statement/` | \~7K | Final proof, cited results, trusted statement |
| **Total** | **\~457K** | 2,287 files, Lean v4.35.0-rc3 |

**First downstream use of Axiom's CFSG.** Three cited results rest on the classification: CFSG itself, Schreier's conjecture, and Maróti's bound on primitive group orders. They come from AxiomMath/CFSG plus a companion repo by the same author. `Cited/Facts.lean` imports \~75,000 modules and needs \~18 GB of RAM to build. That answers section 8's reuse question bluntly: import the whole thing.

**Trust assessment**

- For: no `sorry`; only the three standard axioms; a small, readable trusted statement that looks faithful (determinism rules out cheaper runs; cost charges bit lengths; output includes the automorphism group). Proof deviations from the paper are documented (Bochert's bound for Maróti's in two lemmas; Dixon's constant 5 instead of 5/2).
- Against: Comparator has not yet been run, since its kernel check would replay all of CFSG. Review status is "self-assessed", the formalizer co-wrote the paper, and the proof inherits CFSG's still-young trust status.

If experts confirm the \~440-line statement, this would be the first major complexity-theory result to arrive formally verified together with its running time.

[↑ Contents](#contents)

## 13. Case study: the Aaronson–Ambainis conjecture {#s13}

On Nov 6, 2026, PSI (Physical Superintelligence) [announced a proof](https://psi.inc/research/aaronson-ambainis/) of the Aaronson–Ambainis conjecture, open since 2008, with a [complete Lean formalization](https://github.com/physical-superintelligence/aaronson-ambainis). It is the opposite of section 12 in shape: small, mathlib-only, and checked end to end, which makes it about as auditable as an AI-produced proof currently gets.

**The conjecture.** Every polynomial of degree d on the Boolean cube with values in \[0, 1\] and variance at least ε has a variable whose influence (the average change in output from flipping that bit) is at least (ε/d)^O(1). Consequence: quantum query algorithms can be simulated classically with polynomial overhead on almost all inputs, so exponential quantum speedups require structured inputs. Previous general bounds decayed exponentially in d; only special cases were known, most recently Blanc, Docter, Strassle and Tan (Stanford, Aug 2026) for fixed-round parallel algorithms.

**The result.** Inf\_i ≥ (8√15 / 125π⁴)·ε^{5/2}/d⁶ ≥ (ε/d)⁷. The proof completes a plan of Lovett and Zhang by proving the inequality they left open, using a determinant-based pairing that strengthens Reimer's butterfly lemma.

**How it was made.** PSI's internal research system, running a non-public Anthropic model, had a Lean-accepted proof on day 3, then improved the bound twice. The AI drafted the paper and the formalization; David Turturean reviewed the paper and takes responsibility for it, and Jim Halverson audited the proof. The Stanford group is reading it, calls it "a huge result", and is writing a shorter exposition.

**Verification** (repo cloned Nov 6, 2026):

|  | Aaronson–Ambainis | Graph isomorphism (section 12) |
| --- | --- | --- |
| Size | \~9.4K lines, 95 files | \~457K lines |
| Dependencies | mathlib only | mathlib, Axiom CFSG, Tau Ceti; \~18 GB RAM |
| Trusted statement | `PrintedConjecture`, \~25 lines, in a file importing only mathlib | \~440 lines including a machine model |
| `sorry` / axioms | None; standard axioms only | None; standard axioms only |
| Comparator | Run in its sandbox, with negative controls (rejects four deliberately wrong solutions) | Not yet run |
| Independent kernels | `leanchecker` replay (also from an empty environment), nanoda, lean4lean | Not reported |

**Caveats**

- Toolchain is Lean v4.33.0, which predates the kernel fixes in v4.33.1 (section 11). The nanoda and lean4lean rechecks largely cover this; a rebuild on a fixed version or a con-leche check would close it.
- One of the four public theorems assumes an unformalized result of Agarwal and Ben-David, but it only improves the constant 4×; the main theorem is unconditional.
- The paper is unrefereed, the model is non-public, and expert reading is ongoing.

**The two shapes of AI formalization.** Section 12 is huge, rests on a 43M-line dependency, and has a larger statement to audit. This one is small, mathlib-only, with a short statement checked by Comparator and several kernels. The second shape is what makes "AI proved a famous conjecture" credible within days.

[↑ Contents](#contents)

## 14. Verifying real software, and agent teams at scale {#s14}

In November 2026 agent-driven formalization moved from mathematics to deployed software, and agent teams scaled to a thousand. In every case the architecture is the same: untrusted agents do the work, and Lean's kernel (with Comparator) decides what counts.

### 14.1 Three ways to connect proofs to real code {#s14-1}

|  | AlphaProof Code: Signal | CPython in Lean | Aeneas / hax / Verus |
| --- | --- | --- | --- |
| Who | Google DeepMind (Nov 10, 2026) | Andrews & Zhang (Nov 9, 2026) | Academic and industry tools |
| Proofs are about | The compiled AArch64 binary of unmodified Rust code | A line-by-line Lean copy of CPython 3.15.2's C and Python | Rust source, translated automatically |
| Link to real code | Proved: Lean checks against the executable's bytes | Differential testing, 50K+ inputs per function | A translation tool, plus trusting rustc and LLVM |
| Compiler trusted? | No | Yes, and the copy must be faithful | Yes |
| Goal | Deep security guarantees for one system | Broad coverage and bug finding | Functional correctness |
| Scale | \~6.5M lines of proof; 5 people, 4 weeks | \~613K lines; 15.7% of 26,004 functions in \~11 days | Varies |

### 14.2 AlphaProof Code: Signal at the machine-code level {#s14-2}

[DeepMind's paper](https://google-deepmind.github.io/code-verification) verifies `libsignal-protocol` v0.105.4 and `spqr` v1.6.0 (the PQXDH handshake plus the Triple Ratchet), compiled by stock rustc to an AArch64 binary of about 140,000 instructions. Theorems cover whole runs of the executable under a Lean model of AArch64 (467 instructions, 31 system calls), tested in lockstep against Arm's Sail model and qemu. The compiler is not trusted.

- **Security, two ways:** symbolic (Dolev–Yao) forward secrecy, post-compromise security, authentication, KCI and harvest-now-decrypt-later resistance, holding up to collisions; and a computational game-based bound under Gap-DH, XEdDSA, Kyber collision resistance, HKDF/HMAC PRF security and AES-CBC+HMAC. Reductions are written in a language with a cost semantics.
- **How it was made:** specs written with Gemini 4 Carbon and Claude Opus 5.5, reviewed by agents from a different model family and approved by humans (\~26K trusted lines). Proofs written entirely by Gemini 4 Carbon agent teams; a gatekeeper accepts only what Lean's kernel and Comparator accept. No RL.
- **Bug test:** two real, since-fixed bugs were reintroduced; for each, Lean proved the buggy binary insecure, with concrete attack inputs, by having the kernel parse the ELF and step through the machine code.
- **Caveats:** 39 routines (all low-level crypto, memcpy and similar) are trusted contracts; the binary is a CLI harness, not the apps; keygen, real randomness, threads, groups and side channels are out of scope; the computational bound is classical-only and vacuous after \~25,000 messages per session (8-byte MAC). The blog's "first verification of a widely deployed protocol's implementation by any method" overstates the paper's narrower claim. Spec-writing surfaced over 200 errors in the published security proofs.

### 14.3 CPython in Lean {#s14-3}

[Andrews and Zhang](https://broyojo.com/python-formalization/) use Opus 5.5 agents to copy CPython functions into Lean line by line, test each copy against real CPython on 50,000+ inputs, prove properties (or their negations), and have a second agent try to break the work, including by checking whether a deliberately broken function would still pass a proof.

- **Status after \~11 days:** \~613K lines, 18,898 theorems, no `sorry`; 3,834 properties proved and 588 proved false. Coverage: grammar 100%, built-in types 35%, parser 31%, C modules 19%, interpreter core 10%, stdlib 9%.
- **Payoff:** 418 bug reports, about 55 of which crash or corrupt memory from ordinary Python code; 129 are C and Python implementations disagreeing.
- **Trust gap:** the copy is linked to CPython only by testing. Several Lean-valid proofs were wrong about real Python (allocation assumed never to fail, an off-by-nine recursion limit, subclass checks, memory address reuse), caught by running the claims against CPython.

### 14.4 A thousand agents: FLT with Claude Fable 5.2 {#s14-4}

[Anthropic re-ran the FLT formalization](https://claude.dev/blog/safely-scaling-multi-agent-teams-with-fable-5-2/) with 1,000 agents on an early Claude Fable 5.2, with no researcher steering.

|  | Sept 2026 | Nov 2026 |
| --- | --- | --- |
| Agents | Dozens, plus a researcher | 1 lead + 999 helpers |
| Time | 11 days | 28.7 hours |
| Output tokens | \~6B | About a third |
| Proof size | \~13M lines | About a seventh |
| Coordination | Prove2Me platform | Git branches + 5 shared SQL tables |

- Agents organized into crews with captains; Langlands–Tunnell became a 2,418-task tree up to 10 levels deep, worked on by \~750 helpers.
- Agents initially judged 47 of 60 statements infeasible, then proved most of them.
- Safety layers: a VM per agent, no network, locked-down kernel, branch-only pushes; an LLM monitor on every command and edit, where any block halts the team for human review; offline audits. Across more than a million tool calls nothing was blocked.

### 14.5 What these show {#s14-5}

- **Two trust problems, handled separately:** the kernel guarantees outputs; sandboxes and monitors guard against the agents themselves.
- **Specifications are the human bottleneck:** in the Signal work proofs were fully automated and the effort went into a 26K-line spec reviewed across two model families.
- **Line counts are partly verbosity:** FLT shrank sevenfold in two months.
- **Answer to Dan Luu's question (section 10.5):** with a strong checker in the loop, agents use verification for real, and differential testing keeps formal models honest.

[↑ Contents](#contents)

## 15. Lean as a programming language {#s15}

Lean the prover is now very trustworthy; Lean the programming language is mostly ordinary, unverified code with an unusually well-specified standard library. Figures below come from cloning [leanprover/lean4](https://github.com/leanprover/lean4) and mathlib on Nov 5, 2026.

### 15.1 How much of Lean itself is verified {#s15-1}

| Part | Size | Theorems vs. definitions | Verified? |
| --- | --- | --- | --- |
| `src/Lean`: elaborator, tactics, compiler, language server | \~304K lines | 84 theorems vs. 17,699 defs (1,703 `partial` or `unsafe`) | \~0% |
| Kernel (C++) | \~8K lines | none | No, but proofs can be rechecked by verified kernels (section 11) |
| Runtime and support (C++) | \~27K lines | none | No |
| `Init`: core library | \~226K lines | 25,259 theorems vs. 4,129 defs | Heavily specified |
| `Std`: data structures | \~199K lines | 21,026 theorems vs. 4,294 defs | Heavily specified |

- The tool itself is essentially unverified, but its soundness now rests on separately verified checkers, so elaborator and tactic bugs cannot make a false proof pass.
- The library gap: \~790 functions are swapped at runtime for C or faster code via `@[extern]` or `implemented_by`. Proofs are about the reference definition; nothing checks the substitute agrees.
- Lean programs in the wild are almost entirely unverified; a few verification projects exist (AWS Cedar, SampCert).

### 15.2 Pure vs. mutation style {#s15-2}

| Codebase | Lines | Theorems | Defs | `let mut` | `for` loops | `do` per 1K lines |
| --- | --- | --- | --- | --- | --- | --- |
| `src/Lean` | 304K | 222 | 20K | 2,300 | 2,154 | 69 |
| `Init` | 226K | 25K | 7.3K | 20 | 16 | 3 |
| `Std` | 199K | 21K | 6.0K | 78 | 68 | 5 |
| mathlib | 2.37M | 193K | 66K | 469 | 487 | 3 |

At least 95% of Lean code is proof-style pure code; mutation style is concentrated in tooling, metaprograms and the few applications. The distinction is mostly syntax:

- Mutation style is pure: `let mut`, `for`, `while` and early `return` are `do`-notation sugar over `StateT`, `ForIn` and early-exit monads. Only `IO.Ref` and `ST.Ref` are real references.
- Pure code mutates at runtime: reference counting lets an unshared `Array` be updated in place ("functional but in place"), which is why idiomatic Lean prefers `Array` to `List` and why Okasaki-style persistent sharing goes against the grain (section 10.3).

### 15.3 Tail calls {#s15-3}

Tail call optimization is essential because loops are tail recursion underneath: `for` and `while` desugar into self-recursive `forIn` loops.

- **Guaranteed:** self tail calls. The C emitter (`LCNF/EmitC.lean`, `isTailCall`) turns a function calling itself in tail position into parameter reassignment and a jump.
- **Not guaranteed:** mutual and indirect tail calls, which rely on the C compiler. Comparable to Scala's `@tailrec`, not Scheme.
- **Verified stack-safe rewrites:** natural non-tail-recursive definitions stay as the specification, and \~100 `@[csimp]` lemmas (e.g. `foldr_eq_foldrTR`, `mergeSort_eq_mergeSortTR`) prove a tail-recursive version equal, which the compiler then substitutes. Unlike `@[extern]` swaps, these are proven.
- **Not applicable in the kernel:** proofs that compute (`decide`, `rfl`) are reduced by the kernel, which has its own recursion limits; `native_decide` trades this for trusting the compiler.

[↑ Contents](#contents)

## 16. Lean in the wild {#s16}

Lean is still niche by repository count, but in the past year it reached the same band as Haskell, Scala and Elixir for new projects, and it now dominates proof assistants. Counts are from GitHub's search API on Nov 5, 2026.

| Language | All repos | New, Nov 2025 – Nov 2026 |
| --- | --- | --- |
| Python | 35.7M | 12.7M |
| JavaScript | 48.7M | 10.2M |
| TypeScript | 19.7M | 8.8M |
| Java | 22.0M | 3.1M |
| C++ | 7.3M | 1.4M |
| Go | 2.6M | 612K |
| Rust | 1.46M | 530K |
| Scala | 261K | 11.0K |
| Haskell | 165K | 10.6K |
| Elixir | 134K | 15.2K |
| OCaml | 44K | 5.0K |
| Zig | 40K | 16.3K |
| F# | 35K | 3.5K |
| **Lean** | **21K** | **14.6K** |
| Nim | 14K | 2.7K |
| Rocq (Coq) | 8.8K | 1.6K |
| Agda | 3.4K | 365 |
| Isabelle | 1.5K | 251 |

- **Explosive and recent growth:** new Lean repos per year went 1.4K (Nov 2023–Oct 2024), 2.4K (Nov 2024–Oct 2025), then 14.6K (Nov 2025 to now). About 70% of all Lean repos are from the past year.
- **Against general languages:** Lean's stock is Nim-sized, but its new-repo rate now exceeds Haskell's and Scala's. Against the mainstream it is about 0.1% of Python's new repos.
- **Against provers:** about 9× Rocq's and 40× Agda's new repos last year. Isabelle is understated, since most of its Archive of Formal Proofs is not on GitHub.

**Few repos, but huge ones.** A handful of AI-generated projects dominate by volume: General Courtade–Kumar 50M+ lines, Axiom CFSG \~43M, Axiom Stacks \~18M, Tau Ceti \~15M (Dec 7), FLT \~13M, mathlib \~2.4M, the graph isomorphism proof \~0.46M, Lean core \~0.8M. Together that is \~140M lines, with each of the largest on the scale of the Linux kernel (\~40M lines of C), though inflated by AI verbosity (FLT is \~5× mathlib).

Caveats: GitHub counts are approximate and label repos by majority language; "Lean" includes Lean 3; many new repos are likely small AI experiments; and these measure activity, not production use.

[↑ Contents](#contents)

## 17. November 2026: Mordell, Yang–Mills, and making proofs readable {#s17}

In mid-November two more landmark results arrived in Lean, and the community began working out how humans read million-line AI proofs.

### 17.1 Faltings' theorem (the Mordell conjecture) {#s17-1}

On Nov 12, 2026 Axiom [announced](https://axiommath.ai/research/faltings-theorem-formalized/) a [Lean proof](https://github.com/AxiomMath/Mordell) that a smooth projective curve of genus at least 2 over a number field has finitely many rational points. Mordell conjectured it in 1922 and Faltings proved it in 1983; the formalization follows Bombieri's 1990 simplification of Vojta's proof.

- **Size:** \~124K lines in 432 files, AI-written, on mathlib plus \~6.4M lines of Axiom's Stacks library; 506 declarations are tagged with items of Bombieri's paper. Lean v4.35.0; no `sorry`; standard axioms.
- **Statement fidelity:** besides its own scheme-theoretic statement, it proves verbatim the [LeanEval](https://github.com/leanprover/lean-eval) problem `faltings`, written independently by the Lean community in mathlib-only vocabulary (places, adeles and genus of a function field).
- **Significance:** the first real test of whether the AI-written Stacks library is reusable, nine days after its release: a Fields-Medal-level theorem in under 2% of the size of what it builds on.
- **Caveats:** not yet reviewed by humans; it inherits Stacks Frontier's unreviewed status; Comparator and independent kernels are not reported.

### 17.2 Yang–Mills existence {#s17-2}

On Nov 11, 2026 the Gross-led panel released OpenAI's Lean source, [`OpenAI-YM-20261028`](https://github.com/yang-mills-group/OpenAI-YM-20261028), without the written proof (reported at 1,147 pages). It claims that for every compact matrix group with simple nonabelian Lie algebra, Wilson lattice Yang–Mills has a continuum limit giving a Wightman QFT on ℝ⁴, with an all-orders OPE and a non-free stress-trace two-point function. It does **not** claim a mass gap, so it is not the Millennium Prize problem, or uniqueness of the volume limit.

- **Size:** \~986K lines in 9,477 files on mathlib; 100,168 declarations reached by the 17 headline theorems; \~787-line trusted statement.
- **Checks:** the project's own `VerifyJoint` with negative controls; a standalone Comparator run by the Humanise project passed with qualifications (a prebuilt solution, no external kernel).
- **Main caveat:** Lean v4.32.0, which predates the kernel fixes in v4.33.1 (section 11), and no independent kernel has been run.

**Reverse-engineering it.** [Scott Armstrong's map](https://github.com/scottnarmstrong/yang-mills-informalization) presents the proof at five levels, from the theorem to 32 units with 989 key statements linked to exact Lean lines, plus a 265-page AI-written manuscript draft. It shows that 70% of the code is a Bałaban-type ultraviolet renormalization group. [Martin Hairer's humanise-yang-mills](https://github.com/hairer/humanise-yang-mills) builds on that map to crowd-source a monograph (872-page incomplete draft) with contributors' agents. Fuller detail is in the separate Yang–Mills doc.

**Deep dives:** [Yang–Mills: existence without the mass gap](https://vwulf.github.io/ettuge/Deep-Dives/math/ch4#yang-mills) · [The Sussman–Alpöge Bałaban completion](https://vwulf.github.io/ettuge/Deep-Dives/math/ch4#sussman-alpoge)

### 17.3 Making AI proofs readable {#s17-3}

A [guest post on Buzzard's Xena blog](https://xenaproject.wordpress.com/2026/11/11/a-modern-reorganization-of-mathematics/) (ten authors, including Christian Merten and Jiedong Jiang) argues that AI proofs are correct in every step but have no motivation. It proposes presenting mathematics as layers of refinement: humans set strategy and definitions, LLMs fill in key theorems, AI writes and checks the formal bottom layer, and a website links every node to its formal counterpart. Prototypes: a layered Weil conjectures site and a formalization of derived categories and the six operations on the (pro-)étale site.

Armstrong's five-level Yang–Mills map is that idea applied after the fact to a proof released with no explanation at all.

### 17.4 Verification status compared {#s17-4}

|  | Aaronson–Ambainis | Mordell | Yang–Mills existence |
| --- | --- | --- | --- |
| Lean | \~9K lines | \~124K + Stacks | \~986K |
| Trusted statement | \~25 lines | LeanEval statement, independently written | \~787 lines, adapted from a prior challenge |
| Comparator | Yes, with negative controls | Not reported | Yes (by a third party, with qualifications) |
| Kernel | v4.33.0, plus nanoda and lean4lean | v4.35.0 | v4.32.0 (pre-fix), no independent kernel |
| Human-readable proof | Paper, reviewed by a named author | Bombieri's paper (the formalization is unreviewed) | None released; being reverse-engineered |

[↑ Contents](#contents)

## 18. November 13–21, 2026: RH, Weil, and a week of announcements {#s18}

The week after the Mordell and Yang–Mills releases brought a claimed Lean proof of the Riemann hypothesis, two independent formalizations of the Weil conjectures, and a steady stream of smaller results.

### 18.1 The Riemann hypothesis and GRH (certified Nov 21) {#s18-1}

On Nov 20, Levent Alpöge (Anthropic) released a four-page note, ["Remark"](https://alpo.ge/remark.pdf), claiming that he and Claude found a proof of RH and of GRH for Dirichlet L-functions. There is no paper: the proof is a Lean archive of about 17.4M lines in 175,000 files on Lean v4.33.1 (after the kernel fixes), "formalized without assumptions". Alpöge estimates an informal write-up would run past 250,000 pages.

- **Checks:** Elliot Glazer confirmed the formal statement is GRH, stated with mathlib's own `riemannZeta` and Dirichlet L-functions (Buzzard's question 1). Andrew Sutherland compiled it independently (question 2). On Nov 21 the Lean and Mathlib communities, endorsed by the Lean FRO and the Mathlib Initiative, certified that both the statement and the proof of RH are correct. Dozens of people rebuilt the library and got the same proof export. Comparator and con-leche --compare confirmed the proved theorem matches mathlib's RiemannHypothesis (question 3). Lean's kernel, the verified con-leche and con-ron, and several third-party checkers accepted the export (question 4). All checks ran on an inert export, so code in the sources could not interfere. The statement names only RH, though the community's Comparator setup also checks the GRH theorems. No human has read the argument yet; explaining its new ideas is the next job.
- **What it had to formalize:** automorphic forms and theta lifts on unitary groups, local Langlands for GL\_n, Galois representations built from unitary Shimura varieties, Arakelov geometry (Bost, Moriwaki), p-adic Hodge theory (Grothendieck–Messing, prismatic Dieudonné), resolution of singularities in characteristic zero, and Kawamata–Viehweg and Nadel vanishing.
- **A human rival the same day:** AMS president Ravi Vakil released a draft proof of GRH by Alessandro Masullo, described as human-only, reviewed privately for months by Brian Conrad, and not formalized.

The two GRH claims arrived in opposite shapes: one machine-checked and now certified, with no readable proof, one readable with no machine check. A fuller account is on the [Deep Dives number theory page](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3).

**Deep dives:** [The claim](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#rh-claim) · [Verified by the Lean and Mathlib communities](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#rh-verified) · [What to check in the Lean](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#rh-lean-checklist) · [The deduction chain](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#rh-deduction-chain) · [How it descends from quasi-RH](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#rh-from-quasi-rh) · [What follows](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#rh-consequences) · [Masullo's human GRH draft](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#masullo-grh)

**Since then:** [Start here: how the proof was found](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#rh-start) · [Holtz's conditional reduction (Dec 2)](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#rh-holtz) · [The Nov 25 rewrite](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#rh-rewrite)

### 18.2 Other announcements {#s18-2}

| Date | Result | Who | Notes |
| --- | --- | --- | --- |
| Nov 19 | Mizohata–Takeuchi power-loss theorem | Hannah Cairo and coauthors | Passed Comparator; registered in Palomar ([repo](https://github.com/VjekoKovac/lean-mt)) |
| Nov 19 | Read's invariant-subspace counterexample on ℓ¹ | Zayn Blore, with Claude Code | Proves DeepMind's Formal Conjectures statement; the Hilbert-space case stays open ([repo](https://github.com/zblore/fc-read-l1)) |
| Nov 19 | Gonshor's 1986 surreal birthday conjecture | Codex agents, directed by Dan Abramov | Comparator plus independent kernels ([repo](https://github.com/gaearon/gonshor-birthday)) |
| Nov 18 | Smoktunowicz gap theorem (first formalization) | GPT-6.2 Astra, alone | \~1,800 lines in 94 minutes for $22; new route avoiding three results missing from mathlib; Vals AI Autoform-Hard ([post](https://www.vals.ai/blogs/smoktunowicz-gap-theorem)) |
| Nov 17 | QCCDCert, a verified trapped-ion quantum compiler | Ye et al. | Avoids 11 defects found in three earlier compilers ([arXiv 2611.23469](https://arxiv.org/abs/2611.23469)) |
| Nov 16 | EPR tactic for Lean | Henrik Böving | Solves 97% of Veil's EPR verification conditions, on par with Z3 ([PR](https://github.com/leanprover/lean4/pull/16468)) |
| Nov 15 | Plasma-solver certification | Zhu & Wu | Uses OpenAI's Lean Vlasov–Maxwell library; found errors in WarpX and Smilei ([arXiv 2611.23319](https://arxiv.org/abs/2611.23319)) |
| Nov 13–14 | Weil conjectures; Hilbert's tenth over rings of integers; Birkhoff conjecture (statement only) | Google, Teamwork-LEAP on Antigravity (Gemini) | Weil \~1.8M lines from 28,800 subagent calls (Deligne's results); Hilbert's tenth \~919K lines; also cited the 50M-line Courtade–Kumar proof ([AI Weekly](https://aiweekly.co/alerts/googles-antigravity-teamwork-multi-agent-system-formalizes-weil-hilberts-10th)) |
| Nov 6 | Weil conjectures, all four | Axiom | On its Stacks library; RH part via Laumon's Fourier-transform route; no `sorry`, standard axioms ([post](https://axiommath.ai/research/the-weil-conjectures-formalized-in-lean/)) |

Google's primary blog does not itemize the Weil and Hilbert's tenth results, so their sizes come from secondary coverage.

### 18.3 What the week shows {#s18-3}

- **Independent formalizations of the same theorem.** Axiom (Nov 6) and Google (Nov 13) each formalized the Weil conjectures, by different routes. Two independent artifacts are a check on each other's statements, which helps with statement fidelity.
- **Infrastructure is forming.** Comparator is becoming routine for small results (Mizohata–Takeuchi, Gonshor). Tao's [Palomar registry](https://runtimewire.com/article/palomar-lean-proof-registry-ai-mathematics) records fixed snapshots of AI-assisted Lean results and compares formal statements against informal descriptions. Vals AI's Autoform-Hard benchmark (56 research-level tasks) has the top models at 48–49.
- **Smaller is now cheap.** A first formalization of a 2006 ring-theory theorem took one model 94 minutes and $22, by a new route that sidestepped missing mathlib infrastructure.
- **The largest claim got the most checking.** Within a day, RH (17.4M lines) passed every check the small results had: Comparator, the verified kernels and dozens of independent builds.

[↑ Contents](#contents)

## 19. November 21–27, 2026: a shorter RH proof, and circuit lower bounds {#s19}

The week after the RH certification brought a 50-fold shorter RH proof and Lean-backed claims on three classic lower-bound problems in algebraic complexity. For the new results the open question is statement fidelity: whether the Lean definitions are the standard ones.

| Date | Result | Lean status |
| --- | --- | --- |
| Nov 25 | [RH/GRH rewrite](https://github.com/lsernau/grh-lean), written by Claude: a readable edition (\~300K lines of code) and a compact one (\~76K) | Authors report acceptance by nanoda, con-leche, con-ron and Comparator with the three standard axioms; the community has not repeated its review |
| Nov 25 | Google's Cogentic agent: first proven L\[1/3\] factoring algorithm, plus five more papers | Lean files promised "in a companion submission", not public |
| Nov 24 | OpenAI: ω = 9/4 exactly, by a matching lower bound for formal arithmetic circuits | Lean reported for division-free circuits; no independent check yet |
| Nov 24 | OpenAI: the Fourier transform needs N(log N)^(1/2+o(1)) linear gates; also VF ⊊ VBP ⊊ VP ⊊ VNP | Lean status not stated; no outside review yet |
| Nov 23 | VP ≠ VNP over every field, claimed separately by Anthropic and OpenAI four hours apart | Anthropic: 324 files, \~73K lines, Comparator plus nanoda; OpenAI: \~440K lines reported. No one has checked that the statements match Valiant's definitions |

- **The RH proof shrank.** The rewrite keeps Alpöge's method but replaces the arithmetic-geometry covolume bound with simpler arguments. Alpöge's original, the version the community certified, now sits on its own branch. A [four-page riemann-rev note](https://nasqret.github.io/riemann-rev/summary/grh-condensed-summary.pdf) maps the compact edition; no mathematician has read either edition through.
- **New definitions are the new risk.** RH used mathlib's vetted `RiemannHypothesis`. VP, VNP and circuit size have no mathlib definitions, so each lab wrote its own; Anthropic's README says nothing checks that its 98-line `Statement.lean` says what is claimed. This is Buzzard's question 1 again (section 11.1).
- **Coverage (section 6) barely moves.** These are new theorems, not existing literature; only the RH rewrite adds a second, far smaller route to material already counted.

**Deep dives:** [The RH rewrite](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#rh-rewrite) · [VP ≠ VNP](https://vwulf.github.io/ettuge/Deep-Dives/math/ch2#vp-vnp) · [ω = 9/4](https://vwulf.github.io/ettuge/Deep-Dives/math/ch2#matmul-nine-fourths) · [The Euclidean tensor spectrum behind them](https://vwulf.github.io/ettuge/Deep-Dives/math/ch7#tensor-spectrum) · [Fourier transform in N√log N](https://vwulf.github.io/ettuge/Deep-Dives/math/ch2#fft-sqrt-log) · [L\[1/3\] factoring](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#factoring-l13)

[↑ Contents](#contents)

## 20. November 28 – December 8, 2026: ERH, Ramanujan–Petersson, an exotic 4-sphere, resolution in characteristic p, and abc (updated Dec 16) {#s20}

Three famous problems got Lean claims this week, each checked to a different degree. Axiom gave a conditional proof of the Extended Riemann Hypothesis for two large classes of number fields and an unconditional new proof of the Ramanujan–Petersson bound. OpenAI claimed that the smooth 4D Poincaré conjecture is false, and its Lean proof passed outside checks on Dec 8.

| Date | Result | Lean status | What remains |
| --- | --- | --- | --- |
| Dec 16 | Sutherland's "further theorems": 62 more theorems found inside the same Alpöge–Anonymous–Claude source, never announced by the authors. Among them are asymptotic Fermat, Frey–Mazur, Büchi's problem, Goormaghtigh's equation, squarefree and power-free values, rational distance sets, uniform preperiodic points, many-term abc, GRH and holomorphy for Artin L-functions, and characteristic-zero resolution of singularities | 60 stated as Mathlib-only challenges (the other 2 are conditional Artin forms, left out). All 480 checks pass, 8 per theorem: con-leche and con-ron --compare, Lean's default and paranoid kernels, nanoda, con-leche, con-ron and lake comparator. Standard axioms only. nanoda overflowed its stack on three exports with 4 threads and passed on one thread | The statements were written by the checkers, not the authors, so they were not fixed in advance; each needs Buzzard's question 1 audit. No manuscript yet |
| Dec 12–14 | Alpöge, an anonymous colleague and Claude: proofs of all 41 statements published on Dec 7, checked by Andrew Sutherland (MIT). The targets include abc and Szpiro, Vojta, Bombieri–Lang, Mordell and Faltings, Serre uniformity, Zilber–Pink, ERH, Dedekind's conjecture and Artin holomorphy | 15 projects, 100,327 modules, 14.6M lines on top of Mathlib. Every proof matches its published statement, uses only the three standard axioms, and is accepted by Lean's kernel. Other independent checkers passed everything they finished; on 15 targets (Vojta, Bombieri–Lang, sharp Mordell, Serre uniformity among them) some hit step, recursion or stack limits but rejected nothing. Six projects passed every checker on every target. Inputs carry RFC 3161 timestamps | Whether the 41 statements say what is intended (the page leaves this open explicitly); the remaining checkers finishing on the 15 targets; a manuscript and the "right definition" |
| Dec 7–8 | Alpöge (with Claude), announced: abc over number fields (uniform, optimal to first order), Vojta's conjecture with Bombieri–Lang, effective Roth and Mordell, effective Zilber–Pink for mixed Shimura varieties, a new proof of ERH and Artin, and corollaries such as decidability of Skolem's problem | Statements only: 41 Lean files ending in sorry; abc and Vojta are marked "statement only; proof not released". No proofs, line counts, Comparator runs or axiom lists | Everything: the proofs themselves, then all four of Buzzard's checks. The author says some statement files still contain errors |
| Dec 6 | Anonymous sender, posted by Bhargav Bhatt (IAS) and János Kollár (Princeton): resolution of singularities and semistable reduction in positive and mixed characteristic, open since Hironaka's 1964 characteristic-zero theorem. Main theorem Desingularization.ResolutionOverPerfectField, with no bound on dimension | About 4.5M lines in 38,409 files across six libraries; took several days to compile. A comparison file shows the statement matches DeepMind's Formal Conjectures version using only the three standard axioms. That checks the statement only; Comparator passes on the proofs have been reported on a GitHub mirror, without a public log. The five PDF expositions were written by an LLM reading the code | Comparator and independent kernels on the proofs; the axioms each final theorem uses. Bhatt and Kollár claim no contribution and do not vouch for the PDFs |
| Dec 4 | OpenAI: the smooth 4D Poincaré conjecture is false (exotic 4-spheres exist). Six manuscripts, about 465 pages, inside a 736-manuscript repository release | One target, "the smooth Poincaré conjecture is false in dimension four", adapted from DeepMind's Formal Conjectures and Junyan Xu's mathlib work; only the three standard axioms allowed. The Lean proof uses a different argument from the papers. Lean and Comparator were not run when it was merged; Sutherland's checks passed on Dec 8, as did a separate Claude proof of the same result | Review by four-manifold specialists |
| Nov 29–30 | Axiom: the Ramanujan–Petersson bound \|aₚ\| ≤ 2p^((k−1)/2) for holomorphic cusp forms of weight k ≥ 2, any level and character, by a new route through open modular curves | 698 files, 106,040 lines. Comparator allows only the three standard axioms and no external theorems. Builds on Axiom's curve case of Weil II from its Stacks library | Already a theorem (Deligne, 1974), so only the route is new. Not yet independently reproduced |
| Nov 29 | Axiom: ERH for the Dedekind zeta functions of all totally real and CM fields ([arXiv 2612.00545](https://arxiv.org/abs/2612.00545), first posted on Hexagon) | Conditional: three published results are taken as axioms (Yuan–Zhang's averaged Colmez formula, Dasgupta–Kakde's strong Brumer–Stark theorem, and a Dasgupta et al. 2-adic result). Lean proves there are no zeros to the right of 1/2; the step to the critical line uses the functional equation in the paper, not Lean | Whether the three axioms state the cited theorems faithfully; peer review |

- **Three meanings of "in Lean".** Ramanujan–Petersson is unconditional with a Comparator setup. ERH is conditional on axioms the reader must audit. 4D Poincaré is unconditional and was checked outside OpenAI on Dec 8. Buzzard's four questions (section 11.1) separate them.
- **ERH goes beyond ℚ.** Alpöge's proof covers the Riemann zeta function and Dirichlet L-functions over ℚ. Axiom's covers the Dedekind zeta functions of totally real and CM fields, where the previous bound for all number fields only ruled out zeros to the right of 31/32 (the quasi-RH line of work).
- **Statement fidelity helps the topology claim.** The 4D target reuses a statement written by others before the claim, as RH reused mathlib's `RiemannHypothesis`. The outside build on Dec 8 makes it kernel-checked.
- **Coverage (section 6).** Ramanujan–Petersson adds a second formalized route to Deligne's bound on top of Axiom's Weil formalization. ERH and the 4D disproof are new results, not existing literature.

**Resolution in characteristic p would be the biggest of these if it holds.** It is a central open problem of algebraic geometry, known before only up to dimension 3 (Abhyankar, Cossart–Piltant). Mathematicians receiving an anonymous Lean proof and posting it for checking is new: the [Resolutions page](https://www.math.ias.edu/~bhatt/resolutions/index.html) acts as a mailbox, not an endorsement. As with the 4D Poincaré claim, the statement was fixed in advance by a community formalization, so the open work is the proof checks (Buzzard's questions 3 and 4). Chris Birkbeck runs a GitHub mirror. Section 6 would gain the most if it passes, since the characteristic-zero case is already inside the RH archive.

**abc is an announcement, not a proof.** The [alphaXiv summary](https://www.alphaxiv.org/abs/2612.abc-vojta-announced-results) calls itself "a placeholder summary, not an original research manuscript or a proof". It publishes Lean *statements* so the targets are fixed before any proof appears, the reverse of RH, where the proof came first. The key step is credited to finding "the right definition", which is not given. Until proofs are released, nothing here is kernel-checked and nothing changes in section 6. Unlike Mochizuki's disputed IUT proof of abc, which has resisted formalization, a released proof would be checked by kernel rather than by consensus.

**Update, Dec 14: the proofs are out and kernel-checked.** On Dec 12 Alpöge sent [Andrew Sutherland](https://math.mit.edu/~drew/alpoge-anon-claude/) 15 Lean projects proving all 41 Dec 7 statements. Sutherland checked them with Claude Code by Dec 14: each proof matches its pre-published statement, uses only the standard axioms, and passes Lean's kernel. The order matters: the statements were fixed and hashed five days before the proofs arrived, so the targets could not be adjusted to fit. The open question is now Buzzard's question 1 for 41 new statements, plus the independent checkers that ran out of budget on 15 targets. The anonymous colleague is still unnamed, and no manuscript or definition has been released.

**Update, Dec 16: 62 further theorems.** Sutherland's ["further theorems" page](https://math.mit.edu/~drew/alpoge-anon-claude/further/index.html) extracts 62 theorems from the same source that the authors never announced, and checks 60 of them eight ways, with every check passing. This time each result passed eight separate checkers, including nanoda, which was off in the earlier configurations and in OpenAI's. Two caveats keep this short of the first batch. Sutherland, not the authors, chose what to state and what to call it, so the targets were not fixed before the proofs. And names such as `ResolutionOfSingularities` (characteristic zero, unlike the Dec 6 anonymous proof) and `RamanujanSystemTranscendence` need their statements read before they are taken at face value.

**Deep dives:** [Quasi-RH, the earlier zero-free bounds](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#quasi-rh) · [What follows from RH](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#rh-consequences)

[↑ Contents](#contents)

## 21. December 11–15, 2026: OpenAI's Schanuel, abc and ERH release, and how it compares with Alpöge's {#s21}

On Dec 12 OpenAI added 12 manuscripts in three result families to its [math repository](https://github.com/openai/math), each with Lean files and Comparator statements. If they hold, this single release settles more famous conjectures than the rest of the year combined. Family 384 (ERH) has been built and checked outside OpenAI; families 382 and 383 have been checked in part (see *Independent checking* below).

| Family | Claimed results | Comparator statements | Paper only |
| --- | --- | --- | --- |
| [382: periods and transcendence](https://github.com/openai/math/blob/main/lean/docs/382.md) | Schanuel's conjecture over ℂ and its p-adic analogue; four exponentials; π, ζ(3), ζ(5), … algebraically independent; Zagier's dimension formula for multiple zeta values; Leopoldt and Gross–Kuz'min for every number field and prime; Mumford–Tate for abelian varieties; decidability of the real exponential field (Tarski) | Schanuel (complex and p-adic), e and π, e^β and π, e^e, 2^e, four exponentials, logarithms, odd zeta values and the Hoffman basis, Leopoldt, subspace theorem | Mumford–Tate, Tarski decidability, the general tensor and monodromy theorems |
| [383: Diophantine problems](https://github.com/openai/math/blob/main/lean/docs/383.md) | abc over every number field with a computable best constant Kε; effective truncated Vojta; Lang's geometric conjecture and strong Bombieri–Lang; effective Zilber–Pink for mixed Shimura varieties | Classical abc in three forms, effective abc, higher abc, truncated and effective Vojta, Bombieri–Lang, Zilber–Pink | A numerical bound for the Bombieri–Lang finiteness |
| [384: ERH](https://github.com/openai/math/blob/main/lean/docs/384.md) | ERH for the Dedekind zeta of every number field; RH; GRH for Dirichlet characters; finite-order Hecke and Artin L-functions in the strip | ERH, RH (mathlib's `RiemannHypothesis`), Dirichlet GRH, Hecke and Artin | — |

**Common foundation: the Euclidean tensor spectrum.** OpenAI's [history file](https://github.com/openai/math/blob/main/history.md) says family 382 "builds on the theory of the Euclidean geometry of tensors" from its [Nov 24 paper](https://github.com/openai/math/blob/main/preprints/Euclidean-geometry-in-the-asymptotic-spectrum-of-tensors-November-24-2026/paper.pdf). That paper's family (379) also produced ω = 9/4, the separation of Valiant's hierarchy (which subsumes VP ≠ VNP), the Fourier and integer-multiplication exponents, and an exponential sunflower bound. In it, a tensor's indices sit at points of a plane, and an index shared by several points costs log(size) × half the perimeter of their convex hull. The functional is additive under tensor product and cannot grow under local linear maps. "Perhaps surprisingly", it grew into an [arithmetic tensor geometry](https://github.com/openai/math/blob/main/preprints/Arithmetic-tensor-geometry-December-11-2026/paper.pdf) that compares approximations at different places of a number field. The abc and ERH manuscripts use it too: the abc paper invokes "arithmetic tensor geometry developed with AI", and the ERH paper opens with the matrix-multiplication triangle. One new tool thus runs from complexity theory to abc and ERH in three weeks, so the Lean library for that layer is the single most valuable thing to check independently. If it is sound, everything built on it gains; if it has a flaw, every result built on it falls together. [Deep dive: Euclidean tensor geometry and everything that depends on it](https://vwulf.github.io/ettuge/Deep-Dives/math/ch7)

- **Lean setup.** About 20,000 new Lean files, mostly number theory, on Lean v4.34.1. Comparator configs allow only the three standard axioms, with nanoda disabled. The repository does not say whether the new families were built and run through Comparator.
- **Independent checking (updated Dec 23).** Family 384 has been built outside OpenAI. On Dec 12 Michael Rubinstein (Waterloo) [reported](https://www.math.uwaterloo.ca/~mrubinst/openai_erh/) that all 1,083 files (\~200K lines, mathlib only) compile without errors, the theorems use only Lean's three standard axioms, a kernel replay accepts every file, Comparator accepts the shipped statements (RH, Dirichlet GRH, ERH, Hecke and Artin), and five independent checkers agree. A second outside check, on an MIT verification page, reported "all pass" the same day. Neither settles whether the formal statements capture the informal conjectures; Rubinstein treats that as a separate question. Sutherland has since checked family 382's Schanuel, Leopoldt, Gross–Kuz'min and zeta-value statements and family 383's abc statements, and all pass (section 22). No outside check has been found for Vojta, Bombieri–Lang or Zilber–Pink; Mumford–Tate and Tarski are paper only.
- **Statements to audit.** RH reuses mathlib's definition and abc is stated directly with `radical`, which makes those easy to trust. ERH goes through OpenAI's own `IsDedekindZeta` predicate, and the Vojta and Zilber–Pink statements run to hundreds of lines of new definitions (Buzzard's question 1).
- **Overlap with Alpöge.** His Dec 7–8 list (section 20) named abc over number fields, Vojta and Bombieri–Lang, effective Zilber–Pink for mixed Shimura varieties, and a new ERH and Artin proof. OpenAI's release has the same list plus the transcendence family. OpenAI's history file acknowledges his Dec 7 announcement and presents its release as "our own approach, especially the remarkable connection it reveals between number theory and the Euclidean geometry of tensors". Alpöge's proofs followed on Dec 12 and were checked by Sutherland by Dec 14 (section 20). abc, Vojta, Zilber–Pink and ERH now each have two Lean proofs from two labs. For ERH and abc both have been checked outside their labs; for Vojta and Zilber–Pink only Alpöge's has. His Dec 13 post ("yes same, strassen") suggests the two may share a foundation (see the comparison below).
- **What e and π gain.** Schanuel with z = 1, iπ makes e and π algebraically independent, so e + π, e − π, eπ, e/π and any nonconstant algebraic expression in them are transcendental. Before, it was known only that at least one of e + π and eπ is transcendental. e^e and 2^e are covered by Comparator statements; π^e is claimed in the paper but not in the Comparator list.
- **Coverage (section 6).** If these hold, the kernel-checked column gains most of transcendence theory and Diophantine geometry, but none of it is in mathlib or human-reviewed.

**Comparing the two releases (Dec 14).** The lists in circulation overstate the differences. Many results credited to only one side follow from what both proved.

|  | Results |
| --- | --- |
| Both | RH and ERH; abc over ℚ and over number fields, effective; Vojta; Bombieri–Lang; effective Zilber–Pink |
| Only Alpöge, but corollaries of effective abc | Effective Mordell and Faltings (Elkies), effective Roth and Ridout (Bombieri), Szpiro, effective Shafarevich |
| Only Alpöge, genuinely distinct | Skolem's problem and positivity, Fueter–Pólya, Erdős–Szemerédi, Serre uniformity, Lang–Silverman, the effective subspace theorem, Bogomolov–Miyaoka–Yau, Artin holomorphy and Dedekind's conjecture (OpenAI's Artin result locates zeros instead) |
| Only OpenAI | Schanuel over ℂ and p-adically, with e and π, odd zeta values, Leopoldt, Gross–Kuz'min and Mumford–Tate; higher-dimensional abc, which Vojta implies |

- **The checking is not symmetric.** Alpöge's 41 statements were fixed in advance and kernel-checked by Sutherland. OpenAI's ERH family has been built outside OpenAI (Rubinstein, MIT); its Schanuel and abc statements have since been checked too (section 22), but not Vojta, Bombieri–Lang or Zilber–Pink, and none of OpenAI's statements were fixed before the proofs.
- **Same machinery?** A widely shared comparison says the two use "substantially different" methods. Alpöge's Dec 13 post answers "yes same, strassen". If that means his definition is also Strassen's asymptotic spectrum, two labs reached one structure independently. That is evidence the structure is real, but it gives one route, not two. If it means only the same results, the routes may still differ. His 15 Lean projects are public, so their definitions can settle this before a manuscript appears. The readings are laid out, and labelled as speculation, in the [Deep Dives number theory chapter](https://vwulf.github.io/ettuge/Deep-Dives/math/ch3#alpoge-dec-speculation).
- **Update (Dec 15): the same core, read twice.** Abhishek Saha [reported](https://x.com/obhisheksaha/status/2132776826569138420) his agents' preliminary reading of the Alpöge–Claude–Unknown (ACU) proofs: the key tool is tensor comparison, which in ACU comes from a support-function integral and an identity proved in a separate module, and in OpenAI's work is the first theorem of the tensor paper. The abc proofs diverge near the end and the ERH proofs differ in smaller ways, but the tensor theories look "strikingly close". The ULAM.AI paper below independently quotes the source theorem "every flat equals the support integral". Two readings, one of the definitions and one of the proofs, thus point to a shared foundation, so the second reading of "yes same, strassen" is now the likely one.
  - *What stays independent.* Saha says ACU's ERH proof is quite different from Alpöge's Nov 20 RH/GRH proof (section 18.1). RH and Dirichlet GRH therefore have two genuinely different routes; ERH, abc, Vojta and Zilber–Pink rest on the tensor core alone, so a flaw there would take both labs' versions down together.
  - *Priority.* Saha says ACU had these proofs around Thanksgiving, timestamped and sent to experts before OpenAI's Dec 12 release. OpenAI's tensor paper (family 379) is dated Nov 24, so the two labs reached it at about the same time.
  - *Artin holomorphy (ACU only).* Saha quotes an AI summary (Astra 6.3) of the new idea: auxiliary objects whose heights are bounded two ways. Locally, Frobenius acting as the p-th power map mod p makes the heights measure correlations indexed by Galois elements; globally, the tensor geometry bounds them. A pole of an Artin L-function at height γ would, through the explicit formula and Heilbronn's character, force those correlations up by about (log)², where the bound allows only log. This is Weil-style positivity fed into the explicit formula, the trace-formula side of the Berry–Keating dictionary, obtained "without constructing" an automorphic or cohomological interpretation. It is a relayed AI summary of preliminary impressions, not a checked account.

**A human candidate for "absolute shtukas": Masullo (Dec 13–14).** Alessandro Masullo, author of the human-written GRH draft (section 18.1), revised a 630-page manuscript, *Arithmetic Deformations of Crystalline Cohomology*, on Dec 13. Ryan McCorvie posted it with a partial Lean formalization and a [status tracker](https://mccorvie.github.io/arithmetic-deformations-masullo/status/) ([repository](https://github.com/mccorvie/arithmetic-deformations-masullo)).

- **The definition.** Part IV gives a *provisional* definition of a shtuka over the ring of integers of a number field. It is one finite projective module over a ring of power series in q = 1 + h, with, for every prime and every j ≥ 1, an isomorphism between its restrictions to the punctured discs around primitive p^j-th and p^(j−1)-th roots of unity. So one bundle carries Frobenius comparisons at all primes at once, which makes it "absolute" in the sense Alpöge's item 6 suggests. The manuscript credits the question to Scholze's 2018 ICM address and Drinfeld, and maps these objects to Scholze–Weinstein local shtukas.
- **What it is not.** The manuscript never mentions RH or GRH. Its results are about integral q-crystalline and prismatic cohomology built from a single global complex, plus a Harder–Narasimhan filtration and examples from geometry. Nothing links it to Alpöge's or OpenAI's work.
- **Lean status.** About 561K lines on Tau Ceti and Lean v4.37.0-rc1, with 452 `sorry`s. Four Comparator targets are proved, all from Parts I and II, with nanoda off. 143 of 447 numbered results are marked formalized. Part IV, where the shtuka definition lives, has none of its 71 items formalized.

**An analytic sketch alongside it: Bulka.** Nicholas Bulka's ["Absolute Shtuka" page](https://www.nicholasbulka.com/portfolio/absolute-shtuka-candidate/) works on the universal cover of ℂ×: exp: ℂ → ℂ×, with τ_n(w) = n·w lifting the n-th power map, a comparison map g(z) = e^z/z, and weights ln p/(p−1). It says the constructions came out of an attempt at RH, without claiming a proof, and its Fargues–Fontaine dictionary is an analogy table, not a bundle construction. Two points connect it to Masullo. Writing q = e^w turns Masullo's Frobenius q ↦ q^p into Bulka's w ↦ pw, so Bulka's picture looks like the archimedean, complex-analytic shadow of the q-line. And ln p/(p−1) is the log-radius of the disc where the p-adic exponential converges, the disc on which OpenAI's family 382 claims p-adic Schanuel. Both links are my reading, not claims of either author. Bulka's object is rank one and archimedean: a model of the 𝔾ₘ layer, not a shtuka over Spec ℤ.

**Alpöge's definition, extracted from his Lean: ULAM.AI (Dec 15).** [*Shtukas over Spec Z: Definition, Calculus and Use*](https://www.ulam.ai/archive/shtukas-over-spec-z.pdf), credited only to ULAM.AI (Przemysław Chojecki [linked it](https://x.com/prz_chojecki/status/2132789644672815183) in reply to Saha), reads the definitions out of the anonymised 15-project ACU source. Its identification with the announced "absolute shtuki" is its own inference.

- **The definition, as extracted.** A ℚ-vector space of mass 1 with distinguished subspaces and a real-valued relative dimension; filtrations indexed by weighted partition chains, jointly Gaussian with an entropy covariance; ℓ-typical lattice data at each prime; a "product inequality" bounding Σ log ℓ · (local index) by an entropy term; and objects over 𝔽_p with reduction maps. The shtuka condition is a Frobenius condition on reductions only: dimensions after reduction mod p are unchanged when matrix entries are raised to the p-th power. There is no separate archimedean place; it enters through the entropy term −u log u. The paper matches the object to a shtuka *without legs* (descent to 𝔽_p and ℤ_p).
- **How it is used.** abc copies Mason–Stothers for polynomials, with Witt-vector components in place of the derivative. RH for Dedekind zeta copies Stepanov–Bombieri for curves: a one-sided, smoothed Chebotarev estimate with a power saving excludes zeros via Landau's lemma. Artin goes through Heilbronn characters and correlation bounds along Frobenius classes, matching Saha's account above.
- **Limits.** The authors did not compile the source, read only definitions and top-level declarations of three statements, and did not read the proofs of the key theorems (10.3, 10.4, 11.4(ii), 12.7(ii), 13.4). They list as open whether the source's objects are tensor-product structures, and they know no functor to Gestalten or to mixed-characteristic shtukas.
- **Against Masullo.** This is a different object: Masullo's has Frobenius isomorphisms around roots of unity on a q-line; this one has no legs and imposes Frobenius only mod p. The q = e^w link to Bulka above does not carry over to it.

So there are now three public candidates: Alpöge's "absolute shtuki" (credited to Scholze; no manuscript, but a definition extracted from his Lean by ULAM.AI), OpenAI's arithmetic tensor geometry, and Masullo's provisional shtukas over Spec ℤ. The first two now look like one tensor core seen from two labs. Only Masullo's is written down by its author, and it is not in Lean.

[↑ Contents](#contents)

## 22. December 16–23, 2026: a definitions-first library, BSD, a readable abc, and Rocq 9.3.1 {#s22}

The proofs of the past month are mostly checked; the week's news is about what they say. Anthropic released a 77M-line library built around auditing definitions, OpenAI's BSD proof passed outside checks within a day, and Alpöge's proofs got a readable edition after a public dispute.

| Date | Event | Checked | Still open |
| --- | --- | --- | --- |
| Dec 23 | [Anthropic and David Jordan: a "golden library" of quantum topology](https://www.anthropic.com/research/tools-for-a-golden-library) | 1,819 results proved, on the three standard axioms, no `native_decide` | Not built in one run as released; no mathematician has refereed the proofs |
| Dec 19–20 | [OpenAI family 386](https://github.com/openai/math/blob/main/CONTENTS.md#family-386): weak BSD over ℚ, finiteness of Tate–Shafarevich groups, RH for elliptic curves, Tate for divisors in characteristic p | [Sutherland](https://math.mit.edu/~drew/openai-bsd/): 6 challenges × 8 checks, all pass; 19,775 modules, 2.94M lines | The BSD leading coefficient over ℚ in general (claimed on Dec 25, section 23); RH for symmetric powers is in the paper only |
| Dec 18 | [Luke Sernau's readable rewriting](https://github.com/lsernau/abc-lean) of the Alpöge–Anonymous–Claude proofs | About 559K lines, against 14.6M in the original; ships its own Comparator setup | "No person has read the proof in full"; hand-made definitions (Shimura varieties, Faltings height) are not proved to match the textbooks |
| Dec 15 | [Rocq 9.3.1](https://github.com/rocq-prover/rocq/blob/V9.3.1/doc/sphinx/changes.rst) | Fixes several kernel soundness bugs, at least two of which could prove `False` | Compiled libraries must be rebuilt |
| Dec 14–15 | [OpenAI family 385](https://github.com/openai/math/blob/main/CONTENTS.md#family-385): Beal's conjecture | [Sutherland](https://math.mit.edu/~drew/beal): all checks pass; 924 modules, 176K lines | The Lean proof differs from the paper's |

**The golden library: definitions are the weak point.** Jordan's post argues that the main risk has moved from wrong proofs to wrong definitions, which is Buzzard's question 1 (section 11.1) at library scale.

- **What it is.** The [repository](https://github.com/formal-math-library/quantum-topology) groups its results under 421 landmark "pinnacles", with 24,957 definitions and 77M lines on Lean and mathlib v4.33.1. Claude wrote the Lean. 380 pinnacles are fully proved, and 58 conjectures are stated without proof. The framed cobordism hypothesis and the Baez–Dolan tangle hypothesis are both listed as proved.
- **How definitions are checked.** One agent extracts source passages and tests, a second writes the Lean, a third compares it with the source using held-back tests and planted errors, and a fourth hunts for known Lean pitfalls. A three-judge panel settles disputes, and some questions went to Jordan.
- **What it found elsewhere.** In six outside AI-written libraries, about 1% of 13,605 sampled theorems and definitions had a critical or major error. Adversarial audits of 11 libraries flagged 3,916 items. Those 3,916 are suspected errors from Anthropic's own tools, not confirmed by people.
- **What it says about itself.** The post reports zero confirmed critical or major errors in its own release and says to take that "with a grain of salt". The repository lists 94 minor faults, 4 major differences from sources that it states openly, 4 unfinished pinnacles, and 44 published claims that Lean contradicts as formalized. It does not say those authors are wrong.
- **How to read it.** The strongest idea is testing definitions with planted errors and proofs that they agree with their sources. The weak spot is that AI graded AI: most audits, and the judgement that 412 pinnacles are finished, were made by AI. Tau Ceti (section 8) has the same gap. Jordan was a paid Anthropic consultant, and this page was drafted with an Anthropic model.

**Alpöge's proofs: the dispute, then a readable edition.** The files sent to Sutherland on Dec 12 had their names replaced by random strings. [AGMAI](https://agmai.org/#transparency-accountability), an advisory group that includes Gowers, Hairer and Witten, asked Anthropic on Dec 15 for the original source, written accounts, and the models and prompts used. An [open letter](https://proofsandprompts.com/2026/12/16/condemn-alpoge-and-anthropics-anti-scientific-behavior/) called the release anti-scientific. On Dec 18 Alpöge [apologized](https://mlq.ai/news/alpoge-apologizes-for-scrambled-claude-proofs-cites-crypto-safeguards/), blaming Claude's cryptography safeguards for making cleanup hard, and said "The Definition" had been held back over cryptographic concerns.

- **The key object can now be read.** Sernau's edition appeared the same day. Its central object is an *adelic model*: a module with filtrations that imitate Gaussian variables, lattices at every prime, and a height on subspaces. Whether this is what Alpöge calls "The Definition" is an inference.
- **"Same, strassen" is largely answered.** The first step of that edition builds functionals on tensors "in the manner of Strassen's asymptotic spectrum", with legs at points of the plane. That supports the reading in section 21: the two labs' proofs of abc and ERH share a foundation, so they are not independent evidence.
- **The checker limits are gone.** Sutherland's [final run](https://math.mit.edu/~drew/alpoge-anon-claude/) passes every check on all 41 targets, including the 15 where some checkers had run out of budget.

**Outside checks of OpenAI's Dec 12 release.** Sutherland's pages now cover [complex Schanuel](https://math.mit.edu/~drew/schanuel/), [p-adic Schanuel, Leopoldt, Gross–Kuz'min and zeta values](https://math.mit.edu/~drew/leopoldt/), and [abc](https://math.mit.edu/~drew/abc/). All pass. One abc challenge first failed Comparator because of a mismatch in the challenge file, and passed after OpenAI edited that file. We found no outside check of OpenAI's Vojta, Bombieri–Lang or Zilber–Pink statements. Mumford–Tate and Tarski decidability remain paper only.

**Rocq: the same lesson, and a verified compiler.**

- **Kernel bugs are not only Lean's.** Rocq 9.3.1 fixes soundness bugs in guard checking, module subtyping, universe variance and the VM. This is Rocq's counterpart to Lean's summer (section 11). Rocq's more conservative theory (section 3) did not protect its implementation.
- **CertiRocq is verified end to end.** Since Dec 1, [CertiRocq](https://zoep.github.io/blog/2026/12/04/certirocq-verified-compiler/) has a machine-checked proof for every pass from Rocq programs to C, linked to CompCert for assembly. Claude Code wrote a new C generator in under three hours, and a second agent proved it correct in under 3.5. The theorem covers whole programs that return first-order data, and it assumes the garbage collector meets its specification. Lean's own compiler has no comparable proof (section 15.1).

**Two section 20 claims that also moved.** OpenAI's exotic 4-sphere was checked on Dec 8, together with a separate Claude proof of the same result posted by Ciprian Manolescu. [Sutherland](https://math.mit.edu/~drew/exotic4sphere/) reports that both pass and share no code. The anonymous proof of resolution in characteristic p has [Comparator passes reported](https://vibemathlab.com/news/resolution-of-singularities-positive-characteristic-anonymous-lean-bhatt-kollar-2026-12) on Birkbeck's mirror, but we found no public log and no expert review.

[↑ Contents](#contents)

## 23. December 25–27, 2026: OpenAI claims the full BSD conjecture {#s23}

OpenAI now claims the whole Birch and Swinnerton-Dyer conjecture, for every abelian variety over every number field. The Dec 19 papers (section 22) matched the rank with the order of vanishing, and only for elliptic curves over ℚ. The new release adds the exact leading coefficient and the general case. The main theorem has a public Lean proof, but as of Dec 27 we found no outside check of it and no expert assessment.

The [eight papers](https://github.com/openai/math/blob/main/CONTENTS.md#family-387) (family 387) are dated Dec 25 and reached GitHub late on Dec 26, Pacific time. The Lean column follows [OpenAI's scope note](https://github.com/openai/math/blob/main/lean/docs/387.md).

| Result claimed | In a Comparator statement | Not in Lean, or still open |
| --- | --- | --- |
| Full BSD formula for abelian varieties over number fields | [Yes](https://github.com/openai/math/blob/main/lean/ComparatorChallenges/NumberFieldBSD.lean): Ш finite, order = rank, coefficient positive and as predicted | — |
| Full BSD formula for elliptic curves over ℚ | [Yes](https://github.com/openai/math/blob/main/lean/ComparatorChallenges/StrongBSD.lean), plus the Formal Conjectures wording | — |
| Artin twists: order at 1 = multiplicity of the representation in the points | [Yes](https://github.com/openai/math/blob/main/lean/ComparatorChallenges/EquivariantBSDRank.lean), for the order | The twisted leading coefficient is not in this statement; a general formula for its phase is open |
| Every finite abelian p-group is the p-part of Ш for some abelian variety over ℚ | [Yes](https://github.com/openai/math/blob/main/lean/ComparatorChallenges/PrescribedSha.lean) | — |
| Kato's main conjecture for elliptic curves over ℚ, away from 2 | [Partly](https://github.com/openai/math/blob/main/lean/ComparatorChallenges/KatoMainConjecture.lean), for zeta classes characterized by their periods | Matching them with Kato's original classes uses results outside Lean |
| Sato–Tate for abelian varieties over number fields | [Yes](https://github.com/openai/math/blob/main/lean/ComparatorChallenges/SatoTate.lean) | — |
| Integral equivariant Tamagawa number conjecture | No | Open, as the paper says |

**What we looked at.** We read the abstracts, the introductions, the scope note and the main challenge file. We did not build the Lean or run Comparator.

- **Size.** By our count of source imports, the main theorem rests on 12,858 modules and about 2.56M lines, beyond Lean and mathlib. A text scan of those files found no `sorry`, no added axioms and no `native_decide`. That is weaker than a kernel check.
- **The statement needs a reader.** The challenge file is 636 lines and builds most of its own vocabulary: abelian varieties, Ш, Euler factors, the height pairing, Néron models, Tamagawa numbers and the period. A kernel cannot say whether those match the textbook objects. This is Buzzard's question 1 again (section 11.1), and it is the best place for an expert to start.
- **What the statement does well.** It proves that the arithmetic data exist and that every choice of them gives the same positive number, so the formula is not true merely because nothing satisfies its hypotheses.

**One line of argument, not several.** The papers prove the main theorem twice, once from two known elliptic coefficients and once from the residue of the zeta function. Both proofs use the same harmonicity theorem, the finiteness of Ш from Dec 19 and OpenAI's new cohomology theory, so they are not independent evidence. The theory grew out of the arithmetic tensor geometry of section 21.

**A correction to the Dec 19 papers.** The same release [rewords one sentence](https://github.com/openai/math/blob/main/preprints/Finiteness-of-Tate-Shafarevich-groups-of-abelian-varieties-over-number-fields-December-19-2026/README.md#correction-december-25-2026) in the proof of Proposition 18.3 of the Ш paper, about how many generators a construction needs. The theorem is unchanged. Sutherland's checks (section 22) cover the Dec 19 Lean statements only, not this release.

**Deep dive:** [how the leading coefficient is computed twice, and what each of the eight papers does](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/arithmetic-tensor-geometry-done-right/ch23).

[↑ Contents](#contents)

## 24. December 29, 2026: an anonymous library claims Langlands reciprocity for GLₙ (unconfirmed) {#s24}

An anonymous Lean library released on Dec 29 claims Langlands reciprocity for GLₙ over every number field, along with a long list of other famous conjectures. **Treat it as unconfirmed.** Several independent checkers have accepted the proofs and none has rejected them. We found no published expert review of whether the statements mean what their names say.

**What reciprocity says.** Two very different kinds of object should match. On one side are n-dimensional representations of the Galois group of a number field, which record how primes behave. On the other are automorphic representations of GLₙ, which come from harmonic analysis. For n = 1 this is class field theory. A case of n = 2 is the modularity theorem behind Fermat's Last Theorem.

The [repository](https://github.com/constantterm/gln) holds about 129,500 Lean files and 18.2M lines, by [Sutherland's count](https://math.mit.edu/~drew/gln/). It comes with a one-paragraph README and no paper. Its 29 headline theorems are stated in [`Challenge.lean`](https://github.com/constantterm/gln/blob/9924a353b78b2920c20fdf585ae0e302d6206451/Challenge.lean#L37619), and these are the main ones:

| Claim | Theorem in `Challenge.lean` |
| --- | --- |
| Automorphic to Galois, and the two-way matching for GLₙ | `automorphic_to_galois` |
| Geometric Galois representations are automorphic | `galois_to_automorphic` |
| Functoriality | `functoriality_all_representations` |
| Ramanujan and Selberg conjectures for GLₙ | `ramanujan_selberg` |
| Riemann hypothesis for standard and pair L-functions, with mathlib's own `RiemannHypothesis` as one clause | `riemann_hypothesis_standard_and_pairs` |
| Hasse–Weil for smooth proper varieties | `hasse_weil_smooth_proper` |
| Section conjecture (anabelian geometry) | `section_conjecture_theorem` |
| Grothendieck's p-curvature conjecture | `p_curvature_theorem` |

**Where the checks stand (updated Dec 31).** [Andrew Sutherland](https://math.mit.edu/~drew/gln/) at MIT ran eight checks. Six passed, two gave no verdict and none rejected the proofs.

- **Comparator has now passed**, on Dec 30 at 13:01 UTC. It tests that the proofs match the stated theorems and use only the permitted axioms. The first run gave no verdict, because its machine was removed after about 42 hours. The second changed a memory-allocator setting and took 18.5 hours.
- **No verdict:** con-ron, in both its modes, because the 99.7 GB export exceeds its size limit. It accepted the first 69% of the declarations. This is not a rejection.
- **Not covered:** meaning. Sutherland says the checks do not settle whether the statements say what their names suggest.

**What we looked at.** We read the headline theorems and some of the definitions under them. We did not build the library or run a checker.

- **The statements need a reader.** The challenge file is 37,779 lines and defines most of its own vocabulary on top of mathlib, including automorphic representations and the matching itself. This is Buzzard's question 1 (section 11.1) at a much larger scale.
- **The "conditional" worry has an answer inside the file.** `galois_to_automorphic` assumes a local Langlands correspondence as input, so [some coverage](https://kingy.ai/blog/langlands-proof/) asks whether it could be true only because nothing satisfies that assumption. Another headline theorem, `words`, states that such a correspondence exists and is unique. If the library checks, the assumption can be met. Whether it is the textbook correspondence is still a question for experts.

**Who wrote it is unknown.** [One AI-assisted analysis](https://github.com/leenathomas01/gln-proof-forensics) found that two folders, `ZilberPink` and `AbcConjecture`, match the Alpöge–Anonymous–Claude release (section 20) at 98.7% and 94.1% of long lines. The other folders it lists match at under 10%. That shows shared code, not authorship, and the analysis is not peer reviewed.

**What would change this entry.** The Comparator pass settles that the proofs match the stated theorems. Acceptance still needs specialists to confirm the definitions, and a proof people can read. John Baez [makes that point](https://johncarlosbaez.wordpress.com/2026/12/25/post-millennium-problem-1/) in the discussion on his blog.

[↑ Contents](#contents)

## 25. December 31, 2026: OpenAI claims the grand Riemann hypothesis, Langlands for GLₙ and unforced Navier–Stokes blowup {#s25}

OpenAI's last release of 2026 adds 57 papers in five groups, all with some Lean. The [release notes](https://github.com/openai/math/blob/main/history.md#december-31-2026) claim several of the most famous open problems at once. As of Dec 31 we found no outside check of any of it, and none of it is peer reviewed.

| Result claimed | In a Comparator statement | Not in Lean, or narrower there |
| --- | --- | --- |
| Grand Riemann hypothesis for GLₙ and for pairs, over every number field | [Yes](https://github.com/openai/math/blob/main/lean/ComparatorChallenges/GrandRiemannHypothesis.lean), for Euler products that omit finitely many places, where Re s > 0 | The paper's version is for the completed L-function |
| Generalized Ramanujan conjecture for GLₙ | [Yes](https://github.com/openai/math/blob/main/lean/ComparatorChallenges/GeneralizedRamanujan.lean) | — |
| A global Langlands group for GLₙ | [Yes](https://github.com/openai/math/blob/main/lean/ComparatorChallenges/GlobalLanglandsGroup.lean), with matching at unramified places | The paper matches every place |
| Galois representations matched with automorphic ones | [Yes](https://github.com/openai/math/blob/main/lean/ComparatorChallenges/GaloisReciprocity.lean), at every place | — |
| Hasse–Weil for smooth proper varieties | [Yes](https://github.com/openai/math/blob/main/lean/ComparatorChallenges/HasseWeil.lean) | — |
| Bloch–Kato, order of vanishing | [Partly](https://github.com/openai/math/blob/main/lean/ComparatorChallenges/BlochKato.lean), in weight −1 | Other weights |
| Fontaine–Mazur | [Partly](https://github.com/openai/math/blob/main/lean/ComparatorChallenges/UnramifiedFontaineMazur.lean), the unramified case | Hodge–Tate weights 0 and 1 |
| Navier–Stokes blowup with no force, stable under small changes | Yes: [no force](https://github.com/openai/math/blob/main/lean/ComparatorChallenges/NavierStokes.lean) and [stability](https://github.com/openai/math/blob/main/lean/ComparatorChallenges/NavierStokesStableBlowup.lean) | — |
| Weak and strong cosmic censorship both fail in vacuum | [Yes](https://github.com/openai/math/blob/main/lean/ComparatorChallenges/CosmicCensorship.lean) | — |
| Six or more Newtonian bodies can escape in finite time, with positive volume | [Yes](https://github.com/openai/math/blob/main/lean/ComparatorChallenges/NewtonianEscapeThreshold.lean) | — |
| The plane needs exactly seven colours | [Yes](https://github.com/openai/math/blob/main/lean/ComparatorChallenges/PlaneColoring.lean) | The companion paper on finite tests |

The Lean column follows OpenAI's scope notes, which cover 11 of the 39 number theory papers.

**What we looked at.** We read the release notes, the guide to the number theory series, several introductions, the scope notes and some challenge files. We did not build the Lean or run Comparator.

- **Some statements are short enough to read.** The [plane colouring file](https://github.com/openai/math/blob/main/lean/ComparatorChallenges/PlaneColoring.lean) is 55 lines and the six-body file 53. The grand Riemann hypothesis takes 325 lines and Ramanujan the same. Galois reciprocity takes 1,180.
- **The Riemann statement spells out its objects.** It asserts that completions, measures and quotients exist with listed properties, defines cusp forms on top of them, and states that cusp forms exist in every rank. That guards against a theorem that is true only because nothing satisfies it. Whether the list pins down the textbook objects is a question for an expert.
- **A text search found no gaps.** We followed the imports of 12 of the main results, about 64,000 files and 11.2 million lines. No file contains `sorry`, `native_decide` or an added axiom. A text search is much weaker than a Lean build, and the plane colouring certificates are generated during the build, so they were not searched.
- **The plane colouring proof needs its own procedure.** Lean checks certificates that Rust and Python programs generate. OpenAI's instructions use con-leche for it, not Comparator.

**Two claims to Langlands for GLₙ in one week.** The anonymous library of section 24 appeared on Dec 29 and this series on Dec 31. They look different. The library has no paper, and OpenAI's comes with 19,125 pages. We searched the 39 papers and found no mention of the library. We have not compared the two sets of Lean files, so we can't say whether they are independent.

**Unforced Navier–Stokes had an earlier claim.** Alpöge and Buckmaster posted one on [Nov 20](https://getaibook.com/news/alpoge-buckmaster-unforced-navier-stokes-blowup-claim-lean/), with a Lean proof that leaves a numerical certificate outside. OpenAI cites it, claims no priority and calls its own argument independent.

**Deep dives:** [the arithmetic tensor curve](https://vwulf.github.io/ettuge/Deep-Dives/textbooks/arithmetic-tensor-geometry-done-right/ch24) · [unforced Navier–Stokes](https://vwulf.github.io/ettuge/Deep-Dives/math/ch4#navier-stokes-unforced) · [cosmic censorship](https://vwulf.github.io/ettuge/Deep-Dives/math/ch4#cosmic-censorship) · [six-body explosions](https://vwulf.github.io/ettuge/Deep-Dives/math/ch4#newtonian-explosions) · [seven colours](https://vwulf.github.io/ettuge/Deep-Dives/math/ch1#plane-seven)

[↑ Contents](#contents)

## Tool and computational resource disclosure {#tool-and-computational-resource-disclosure}

Claude Opus 5.5 and 5.6 (Anthropic), used through Claude Code, were used extensively to draft and revise this page, at the author's direction; the commits record this. The text is not machine-checked; the sources are listed below. The author takes responsibility for the content. This statement follows the [Leiden Declaration](https://arxiv.org/abs/2609.35334) and Tao's [Mathematics in the age of AI](https://arxiv.org/abs/2608.16753): say openly which tools were used and for what, and keep credit and responsibility with humans. The AI system is therefore acknowledged here rather than listed as an author.

[↑ Contents](#contents)

## References {#references}

Sections 1–3 (foundations, HoTT, Rocq) draw on general knowledge of the systems; the rest are linked below.

**Landmark formalizations**

- [Anthropic: Formalizing Fermat's Last Theorem](https://anthropic.com/research/formalizing-fermats-last-theorem)
- [Anthropic news post on FLT](https://www.anthropic.com/news/formalizing-fermats-last-theorem)
- [Unite.AI: Axiom Math releases 43.1M-line CFSG proof](https://www.unite.ai/?p=495307)
- [FourWeekMBA: Axiom's agents checked a 15,000-page proof](https://fourweekmba.com/ai-axioms-ai-agents-checked-a-15000-page-proof-in-24-days/)
- [FormaTheoria toward CFSG (arXiv 2608.10894)](https://alphaxiv.org/abs/2608.10894v1)
- [A constructive ATLAS of finite simple groups in Lean](https://arxiv.org/pdf/2609.35847)
- [Renaissance Philanthropy: human–AI CFSG project](https://www.renaissancephilanthropy.org/modular-humanai-approach-to-classification-of-finite-simple-groups)
- [Sphere packing in dimension 8 (arXiv 2604.23468)](https://arxiv.org/html/2604.23468v3)
- [Math, Inc.: Introducing Gauss](https://hn.jakechampion.name/reader/https://www.math.inc/gauss)
- [Lean Zulip: Math, Inc. and Gauss discussion](https://leanprover-community.github.io/archive/stream/219941-Machine-Learning-for-Theorem-Proving/topic/Math.2C.20Inc.2C.20and.20Gauss.20discussion.html)
- [Meta: textbook autoformalization (arXiv 2605.29955)](https://arxiv.org/html/2605.29955)

**Open problems and benchmarks**

- [Implicator: OpenAI Astra ten problems with Lean proofs](https://www.implicator.ai/openai-astra-10-math-problems-lean-proofs.md)
- [Tech Insider: Anthropic zeta-zeros result](https://tech-insider.org/anthropic-claude-riemann-hypothesis-breakthrough-2026/)
- [Epoch: FrontierMath Erdős](https://epoch.ai/latest/announcing-frontiermath-erdos)

**Ecosystem and consolidation**

- [Math in the Age of Machine Proof (HackerNoon)](https://sia.hackernoon.com/math-in-the-age-of-machine-proof)
- [Lean Zulip: mathlib reaches 2 million lines](https://leanprover-community.github.io/archive/stream/287929-mathlib4/topic/2.20million.html)
- [Rothgang: Introduction to Mathlib (slides, Aug 2026)](https://www.math.uni-bonn.de/people/rothgang/slides_IntroMathlib_Berlin.pdf)
- [Lean Zulip: AI-assisted formalization results](https://leanprover-community.github.io/archive/stream/287929-mathlib4/topic/Potentially.20useful.20results.20from.20an.20AI-assisted.20formalization.html)
- [Lean Zulip: sloplib](https://leanprover-community.github.io/archive/stream/113488-general/topic/sloplib.html)
- [Lean Zulip: disclosure of AI tools in PNT+ PRs](https://leanprover-community.github.io/archive/stream/423402-PrimeNumberTheorem+/topic/Disclosure.20of.20AI.20tools.20in.20PRs.html)
- [Hexagon repository (hyper.ai)](https://hyper.ai/en/stories/d6b07ae78cf1fa40e2d4afe343118a9b)
- [Lean Pool archive](https://lilys.ai/en/notes/daily-papers-20260923/lean-pool-ai-formal-math-archive)
- [MathlibLemma (arXiv 2602.02561)](https://arxiv.org/pdf/2602.02561)
- [Multi-agent autoformalization of tensor network theory (arXiv 2607.07857)](https://arxiv.org/pdf/2607.07857)
- [Lean Refactor (arXiv 2605.20244)](https://arxiv.org/pdf/2605.20244)

**Stacks Project**

- [Stacks Project in Lean (Axiom Math)](https://stacks.axiommath.ai/)
- [AxiomMath/Stacks repository](https://github.com/AxiomMath/Stacks)
- [The Stacks Project source (stacks/stacks-project)](https://github.com/stacks/stacks-project)
- [AI/TLDR: Axiom CFSG formalization](https://ai-tldr.dev/releases/axiom-cfsg-lean-formalization/)

**CSLib and algorithms**

- [CSLib white paper (arXiv 2602.04846)](https://arxiv.org/html/2602.04846v1)
- [leanprover/cslib repository](https://github.com/leanprover/cslib)
- [CSLib slides (CLRS milestone)](https://docs.google.com/presentation/d/1aJFM3EaI4LcppHR_2YFQHiBjUfMMhMKxCeM3BfINi48/htmlpresent)
- [FAD: Algorithm Design with Haskell in Lean](https://github.com/felipponn/fad)
- [Swamy, Formalizing Data Structures and Algorithms with Agents (AutoCLRS)](https://risemsr.github.io/blog/2026-03-06-autoclrs)
- [Survey of verified textbook algorithms (Springer)](https://link.springer.com/chapter/10.1007/978-3-030-59152-6_2)
- [Okasaki, Purely Functional Data Structures (thesis PDF)](https://patterns.ponylang.io/assets/purely-functional-data-structures.pdf)
- [Meta ATLAS textbook autoformalization (arXiv 2605.29955)](https://arxiv.org/html/2605.29955)
- [Dan Luu, Test and verification technique effectiveness with GPT-6 Astra](https://danluu.com/astra-testing/)
- [Dan Luu, How well do agents use test and verification techniques?](https://danluu.com/agentic-testing/)
- [De Moura, Lean now ships with verified kernels (Oct 15, 2026)](https://leodemoura.github.io/blog/2026-10-15-lean-now-ships-with-verified-kernels/)
- [GIGAZINE: Collatz disproof exposes Lean kernel bug #14576](https://gigazine.net/gsc_news/en/20260803-collatz-lean-kernel-bug)
- [Summary of Hales' guest post on Lean trust (Chinese translation; original: terrytao.wordpress.com, Oct 9, 2026)](https://braindetox.kr/zh/posts/tao_what_mathematicians_should_know_lean_trust_ai_2026.html)
- [Science: AI is shaking up math. But can its proofs be trusted? (not read: paywalled to my tools)](https://www.science.org/content/article/ai-shaking-math-can-its-proofs-be-trusted)

**Graph isomorphism and Lean as a language**

- [GraphIsomorphismLog2 repository (JafariRaviz)](https://github.com/mahdi-jfri/GraphIsomorphismLog2)
- [Hajiaghayi & JafariRaviz, Deterministic n^O(log n) Graph Isomorphism (arXiv 2611.01399)](https://arxiv.org/abs/2611.01399v1)
- [Babai, Graph Isomorphism in Quasipolynomial Time (arXiv 1512.03547)](https://ui.adsabs.harvard.edu/abs/2015arXiv151203547B)
- [AxiomMath/CFSG repository](https://github.com/AxiomMath/CFSG)
- [leanprover/lean4 repository](https://github.com/leanprover/lean4)
- [mathlib4 repository](https://github.com/leanprover-community/mathlib4)
- [PSI: proof of the Aaronson–Ambainis conjecture](https://psi.inc/research/aaronson-ambainis/)
- [physical-superintelligence/aaronson-ambainis repository](https://github.com/physical-superintelligence/aaronson-ambainis)
- [Aaronson & Ambainis, The need for structure in quantum speedups (arXiv 0911.0996)](https://arxiv.org/abs/0911.0996v3)
- [Agarwal & Ben-David (arXiv 2410.19062)](https://arxiv.org/abs/2410.19062)
- [DeepMind, Introducing AlphaProof Code](https://deepmind.google/blog/introducing-alphaproof-code/)
- [AlphaProof Code: Verifying Signal's Security at the Machine-Code Level (paper)](https://deepmind.google/documents/36/Formal_Verification_of_Signal_4.pdf)
- [AlphaProof Code verification artifacts](https://google-deepmind.github.io/code-verification)
- [Formalizing CPython in Lean (Andrews & Zhang)](https://broyojo.com/python-formalization/)
- [Broyojo/python-formalization repository](https://github.com/Broyojo/python-formalization)
- [Safely scaling multi-agent teams with Claude Fable 5.2](https://claude.dev/blog/safely-scaling-multi-agent-teams-with-fable-5-2/)
- [Egolf, False beliefs about Lean](https://www.egolf.io/lean-false-beliefs.html)
- [MiniLean4: build a Lean-4-style kernel in Rust](https://learn.h5i.dev/)
- [Barrett, Standing on the shoulders of giants (&Truth)](https://andtruth.com/blog/shoulders-of-giants/)
- [Axiom: Faltings' theorem formalized](https://axiommath.ai/research/faltings-theorem-formalized/)
- [AxiomMath/Mordell repository](https://github.com/AxiomMath/Mordell)
- [leanprover/lean-eval](https://github.com/leanprover/lean-eval)
- [yang-mills-group/OpenAI-YM-20261028](https://github.com/yang-mills-group/OpenAI-YM-20261028)
- [Armstrong, yang-mills-informalization](https://github.com/scottnarmstrong/yang-mills-informalization)
- [Hairer, humanise-yang-mills](https://github.com/hairer/humanise-yang-mills)
- [A modern reorganization of mathematics (Xena guest post)](https://xenaproject.wordpress.com/2026/11/11/a-modern-reorganization-of-mathematics/)
- [Buzzard, And the proof is checked in Lean](https://xenaproject.wordpress.com/2026/11/12/and-the-proof-is-checked-in-lean/)
- [Navier–Stokes lost in translation (arXiv 2610.08144)](https://arxiv.org/abs/2610.08144)
- [Thomas Hales, What mathematicians should know about the Lean theorem prover: questions of reliability and AI (guest post on Terence Tao's blog, Oct 9, 2026)](https://terrytao.wordpress.com/2026/10/09/what-mathematicians-should-know-about-the-lean-theorem-proverquestions-of-reliability-and-ai/)
- [No Magic: Proving 1 + 2 + … + n = n(n+1)/2 from paper to Lean's kernel](https://vwulf.github.io/ettuge/FP/lean-no-magic) and [MiniLean](https://vwulf.github.io/ettuge/FP/minilean) (beginner entry points on this site)
- [lsernau/grh-lean: the condensed RH/GRH proof (Nov 25, 2026)](https://github.com/lsernau/grh-lean)
- [anthropics/formal-math: VP ≠ VNP (Nov 23, 2026)](https://github.com/anthropics/formal-math)
- [On the Extended Riemann Hypothesis for Totally Real and CM Fields (arXiv 2612.00545)](https://arxiv.org/abs/2612.00545)
- [AxiomMath/RamanujanPetersson](https://github.com/AxiomMath/RamanujanPetersson)
- [AxiomMath/erh-totally-real](https://github.com/AxiomMath/erh-totally-real)
- [OpenAI math repository (Dec 4 release, smooth 4D Poincaré)](https://github.com/openai/math)
- [alphaXiv: abc and Vojta conjectures, announced results and Lean statements (Dec 8, 2026)](https://www.alphaxiv.org/abs/2612.abc-vojta-announced-results)
- [Bhatt and Kollár, Resolutions (IAS page, Dec 6, 2026)](https://www.math.ias.edu/~bhatt/resolutions/index.html)
- [Kim Morrison, Tau Ceti and Formal Commons (SF Lean Meetup, Dec 8, 2026)](https://kim-em.github.io/SF-Lean-Meetup-20261208/)
- [OpenAI math repository, Dec 12 update: families 382–384 and their Lean scope](https://github.com/openai/math/blob/main/CONTENTS.md#family-382)
- [Andrew Sutherland, Alpöge–Anonymous–Claude: checks of 15 Lean projects against the 41 published statements (Dec 14, 2026)](https://math.mit.edu/~drew/alpoge-anon-claude/)
- [Masullo, Arithmetic Deformations of Crystalline Cohomology (revised Dec 13, 2026), with Ryan McCorvie's partial Lean formalization](https://github.com/mccorvie/arithmetic-deformations-masullo)
- [Michael Rubinstein, OpenAI's proof of the Extended Riemann Hypothesis: checking the formal proof (Dec 12, 2026)](https://www.math.uwaterloo.ca/~mrubinst/openai_erh/)
- [Nicholas Bulka, Absolute Shtuka](https://www.nicholasbulka.com/portfolio/absolute-shtuka-candidate/)
- [ULAM.AI, Shtukas over Spec Z: Definition, Calculus and Use (Dec 15, 2026)](https://www.ulam.ai/archive/shtukas-over-spec-z.pdf)
- [Abhishek Saha, preliminary impressions of the Alpöge–Claude–Unknown proofs (X, Dec 15, 2026)](https://x.com/obhisheksaha/status/2132776826569138420)
- [Andrew Sutherland, The further theorems: 62 more results in the Alpöge–Anonymous–Claude source (Dec 16, 2026)](https://math.mit.edu/~drew/alpoge-anon-claude/further/index.html)
- [Przemysław Chojecki, reply linking the ULAM.AI paper (X, Dec 15, 2026)](https://x.com/prz_chojecki/status/2132789644672815183)
- [Alpöge, Remark (RH/GRH)](https://alpo.ge/remark.pdf)
- [Lean and Mathlib communities, Lean verification of the Riemann Hypothesis (Nov 21, 2026)](https://leanprover-community.github.io/blog/posts/riemann-hypothesis/)
- [leanprover-community/riemann-hypothesis: Comparator setup and mirror](https://github.com/leanprover-community/riemann-hypothesis)
- [Drew Sutherland, RH/GRH overview](https://math.mit.edu/~drew/grh/)
- [Scientific American, The AI Riemann hypothesis proof is true, independent mathematicians confirm](https://www.scientificamerican.com/article/the-ai-riemann-hypothesis-proof-is-almost-certainly-true-independent-mathematicians-attest/)
- [Tomodovodoo/Riemann (17.4M-line mirror)](https://github.com/Tomodovodoo/Riemann)
- [Axiom: The Weil conjectures, formalized in Lean](https://axiommath.ai/research/the-weil-conjectures-formalized-in-lean/)
- [AI Weekly: Google Antigravity /teamwork formalizes Weil and Hilbert's 10th](https://aiweekly.co/alerts/googles-antigravity-teamwork-multi-agent-system-formalizes-weil-hilberts-10th)
- [Vals AI: Smoktunowicz gap theorem](https://www.vals.ai/blogs/smoktunowicz-gap-theorem)
- [Lean Weekly](https://leanweekly.news/)
- [RuntimeWire: Palomar registry](https://runtimewire.com/article/palomar-lean-proof-registry-ai-mathematics)
- [David Jordan, Tools for building a golden library for all of mathematics (Anthropic, Dec 23, 2026)](https://www.anthropic.com/research/tools-for-a-golden-library)
- [formal-math-library/quantum-topology](https://github.com/formal-math-library/quantum-topology)
- [Andrew Sutherland, checks of OpenAI's BSD family (Dec 20, 2026)](https://math.mit.edu/~drew/openai-bsd/)
- [Andrew Sutherland, abc verification status (Dec 15, 2026)](https://math.mit.edu/~drew/abc/)
- [Andrew Sutherland, Schanuel verification status (Dec 19, 2026)](https://math.mit.edu/~drew/schanuel/)
- [Andrew Sutherland, p-adic Schanuel, Leopoldt, zeta values and periods (Dec 14, 2026)](https://math.mit.edu/~drew/leopoldt/)
- [Andrew Sutherland, Beal's conjecture (Dec 15, 2026)](https://math.mit.edu/~drew/beal)
- [Andrew Sutherland, Two Lean proofs that the smooth Poincaré conjecture fails in dimension four (Dec 8, 2026)](https://math.mit.edu/~drew/exotic4sphere/)
- [lsernau/abc-lean: readable edition of the Alpöge–Anonymous–Claude proofs (Dec 18, 2026)](https://github.com/lsernau/abc-lean)
- [AGMAI, On Transparency and Accountability (Dec 15, 2026)](https://agmai.org/#transparency-accountability)
- [Quanta, evidence of intentional obfuscation (Dec 17, 2026)](https://quantamagazine.org/updates/transformation/among-a-new-set-of-huge-ai-generated-proofs-evidence-of-intentional-obfuscation)
- [Rocq 9.3.1 changelog (Dec 15, 2026)](https://github.com/rocq-prover/rocq/blob/V9.3.1/doc/sphinx/changes.rst)
- [The CertiRocq verified compiler (Dec 4, 2026)](https://zoep.github.io/blog/2026/12/04/certirocq-verified-compiler/)
- [OpenAI, family 387: the full Birch and Swinnerton-Dyer conjecture (Dec 25, 2026)](https://github.com/openai/math/blob/main/CONTENTS.md#family-387)
- [OpenAI, Lean scope for family 387](https://github.com/openai/math/blob/main/lean/docs/387.md)
- [OpenAI, release history: December 31, 2026](https://github.com/openai/math/blob/main/history.md#december-31-2026)
- [OpenAI, Lean scope for families 158](https://github.com/openai/math/blob/main/lean/docs/158.md), [388](https://github.com/openai/math/blob/main/lean/docs/388.md), [389](https://github.com/openai/math/blob/main/lean/docs/389.md), [390](https://github.com/openai/math/blob/main/lean/docs/390.md) and [391](https://github.com/openai/math/blob/main/lean/docs/391.md)
- [AI Book: Alpöge and Buckmaster's unforced Navier–Stokes claim (Nov 21, 2026)](https://getaibook.com/news/alpoge-buckmaster-unforced-navier-stokes-blowup-claim-lean/)
- [constantterm/gln: anonymous Lean library claiming Langlands reciprocity for GLₙ (Dec 29, 2026)](https://github.com/constantterm/gln)
- [Andrew Sutherland, verification files for the GLₙ library (Dec 29, 2026)](https://math.mit.edu/~drew/gln/)
- [Superpower Daily: the claim passes five checks without settling what it proves (Dec 29, 2026)](https://superpowerdaily.com/posts/ai-assisted-langlands-proof-claim-passes-five-checks-without-settling-what-it-proves)
- [gln-proof-forensics: AI-assisted structural analysis of the library](https://github.com/leenathomas01/gln-proof-forensics)
- [Kingy: the anonymous Langlands proof shares code with a Claude project](https://kingy.ai/blog/langlands-proof/)
- [John Baez, Post-Millennium Problem 1, with discussion (Dec 25, 2026)](https://johncarlosbaez.wordpress.com/2026/12/25/post-millennium-problem-1/)
