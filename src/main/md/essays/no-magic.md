# No Magic: Lean All the Way Down

One theorem, 1 + 2 + … + n = n(n+1)/2, followed from a hand proof down to the check Lean's kernel does, and then rebuilt in a kernel small enough to read. The claim is that nothing in a machine-checked proof is magic: every step is a definition, a rule, or a check you can look at.

## Read in this order

1. [No Magic: from Paper to Lean's Kernel](../FP/lean-no-magic) *(work in progress; Lean code checked)*: hand proof, Lean proof, elaboration to `Nat.rec`, Curry–Howard, the kernel's check, and who checks the checker. Companion: [No Magic, compiled](https://vwulf.github.io/ettuge/FP/no-magic-literate/), the same proof stage by stage as literate Lean.
2. [MiniLean: The No Magic Proof in a Kernel You Can Read](../FP/minilean): a small type checker written in Lean 4, after the MiniLean4 book; the sum formula proved from an empty environment with no axioms. Companion: [No Magic, implemented](https://vwulf.github.io/ettuge/FP/minilean-literate/).
3. [How a Theorem Prover Is Written: One MiniLean Proof, Step by Step](../FP/minilean-step-by-step): `zero_add` followed through parser, name resolution, tactics, proof term and kernel derivation, with the real output of every step.
4. [Validating MiniLean](../FP/minilean-validation) *(work in progress)*: from property-based tests to differential testing against Lean's kernel to a soundness proof.
5. [No Magic, Top Down](../FP/minilean-paper.pdf) *(paper, PDF, draft)*: the whole thread as one paper, from the calculation down to the kernel's inference rules, every formula linked to its line of Lean.

## Podcast

- [In Lean we trust](https://open.spotify.com/episode/2RK6ealjXxwpuaVa4Mf4gd) (28 min, *Shannon speaks* on Spotify): an audio overview of the thread, why a proof checked by Lean can be trusted, from the hand proof down to the kernel.
- [ಲೀನಿನಲ್ಲಿನ ನಂಬಿಕೆ](https://open.spotify.com/episode/5NmM8BqPiTVMAu7A6R27pZ) (39 min, *Shannon speaks* on Spotify): the same episode in Ellara Kannada, from [no-magic.kn.txt](https://github.com/vwulf/ettuge/blob/master/src/main/podcasts/no-magic/no-magic.kn.txt). Its coined terms, such as type theory → ಬಗೆಯರಿಮೆ, are in [Podcast Scripts](../kannaDa/wordcoining/podcasts#no-magic-lean-types-logic).

## Reference

- [A Short Primer: The Words Used in No Magic and MiniLean](../FP/lean-primer): λ-terms, reduction, typing rules, inductive types and recursors on one page. Keep it open alongside the articles above.
- [Lean's Type Theory: A Reading Outline](../FP/lean-type-theory-reading) *(work in progress)*: the papers behind Lean's kernel in reading order (Carneiro's thesis, Lean4Lean, MetaCoq), growing as they are read.

## Where this thread meets the others

- [Read the Verse](read-the-verse) uses the same Lean to prove that Piṅgala's, Virahāṅka's and Mādhava's algorithms are correct.
- [Proof and Formalization](../FP/bucket-proof-formalization) collects the wider context: Lean and AI formalization, autoformalization, proofs over compiled binaries.
- Textbooks: [Theorem Proving in Lean 4](../Deep-Dives/textbooks/theorem-proving-in-lean-4), [Functional Programming in Lean](../Deep-Dives/textbooks/functional-programming-in-lean), [Mathematics in Lean](../Deep-Dives/textbooks/mathematics-in-lean).
