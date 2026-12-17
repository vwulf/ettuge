# Effects, Provably: Ele, an Application Stack in Lean

*Placeholder · started Dec 12, 2026 · Vishwas*

> **Work in progress.** This entry is the hub for the effects thread. The paper is written; the sections below it are outlined and will be filled in.

## The paper

[**Ele: Extensible Lean Effects**](ele-paper.pdf) *(paper, PDF, 19 pages, draft; [LaTeX source](https://github.com/vwulf/ettuge/tree/master/src/main/tex/ele-paper))*: a total model of row-typed effect handlers in Lean 4, with fibers, channels and resource safety, and machine-checked laws. Every theorem and proof is given as mathematics, each linked to its line of Lean in [`src/main/lean/ele`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/ele).

The thesis: **Lean checks the laws of an effect system while running it as a practical stack.** Scala's and Haskell's type systems can express an effect library's types, but not its laws: those live in documentation, or are sampled by property tests (cats' `discipline` with ScalaCheck, QuickCheck). In Lean, the same compiler that builds the application checks the laws as proofs, next to the handlers they are about, and the model has no `partial` definitions. The paper's evidence:

- **Laws, proved for any row:** the monad laws; a β-law, fusion and commutation for handlers, from which the laws of typed errors, reader, state and output each follow in a line or two.
- **Resource safety, proved:** a resource is released when its use fails, and a scope runs its finalizers newest first on success and on failure.
- **Concurrency in the model:** fibers on a deterministic scheduler written as a handler, made total by fuel; typed channels with deadlock detection; and *handler order is the memory model* (state handled outside the scheduler is shared by fibers, inside it is copied), stated as a theorem.
- **A real program:** `ele-tts`, which voiced the [Piṅgala episode](pingala-read-the-verse.md), with proved chunking and audio invariants, tested against fake providers at two levels.
- **Agents on the same stack:** streaming HTTP and Server-Sent Events as an effect; a language model as an effect and the conversation as state, with tools in the program's row, typed answers from derived JSON Schemas, bounded model loops and provider handlers; and a Model Context Protocol client and server for both the stateless 2026 revision and the earlier ones. This part is tested, not yet proved.

## To come

### 1. How effects evolved in Scala

From `scalaz.Validation` to Twitter's `Future`, cats and cats-effect, ZIO, and Kyo: what each step fixed, and why Kyo's `A < S`, with effects as a set in the type, fits Scala so well.

### 2. Ele: provable from first principles, while building an app stack

The paper above, told as a story: from containers and trees, through handlers and their laws, to fibers, a runtime on Lean's tasks, and a tool that runs.

### 3. Vertical: agents

Interoperating with language models and tools as Kyo's `kyo-ai` does, as typed effects with structured outputs. How [kyo-lambda-rlm](https://github.com/vwulf/kyo-lambda-rlm) carries category theory end to end, from combinators to the recursive executor, and why it is better expressed in Ele, as [ele-λ](../Essays/lean-stack): the executor's termination is checked by the compiler, and a bound on model calls can be proved by a handler that counts them.

### 4. Vertical: radio talk-show scripts

Writing and voicing talk-show scripts end to end, from script to audio, as `ele-tts` began with the Piṅgala and No Magic episodes.

### 5. The goal

A full stack of real-world software interoperating as Kyo's does, with the difference that Ele's laws are proved, natively and without `partial`s.

## Related

- [Decision Points as Effects](decision-points-as-effects.md): model-backed decisions as an effect in Kyo pipelines.
- [No Magic, Top Down](minilean-paper.pdf): the Lean kernel's own rules, the ground these proofs stand on.
