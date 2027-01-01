# Effects, Provably: Ele, an Application Stack in Lean

*Placeholder · started Dec 12, 2026 · Vishwas*

> **Work in progress.** This entry is the hub for the effects thread. The papers are written and the first is summarized below; the essays under *To come* are outlined and will be filled in.

## The parts of Ele {#parts}

Each part has a page, made from Ele's README, with examples, limits and the laws that are proved about it.

<!-- ele-parts -->

## The papers

[**Ele: Extensible Lean Effects**](ele-paper.pdf) *(paper, PDF, 38 pages, draft; [LaTeX source](https://github.com/vwulf/ettuge/tree/master/src/main/tex/ele-paper))*: a total model of row-typed effect handlers in Lean 4, with fibers, channels and resource safety, and machine-checked laws. New sections cover files read at a position with a bounded cache, a loop that batches many texts in one memory, exact nearest neighbours, and containers whose permissions come from the row. Every theorem and proof is given as mathematics, each linked to its line of Lean in [`src/main/lean/ele`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/ele).

Two companion papers cover what is built on Ele:

- [**EleAi: Language Models, Tools, MCP and Speech as Effects in Lean**](eleai-paper.pdf) *(paper, PDF, draft; [LaTeX source](https://github.com/vwulf/ettuge/tree/master/src/main/tex/eleai-paper))*: a language model as an effect and the conversation as state, tools in the program's row, typed answers from derived schemas, providers as handlers with retries, meters and cassettes, MCP in both eras, speech as an effect with Gemini, OpenAI-compatible and ElevenLabs providers, and a lookup whose citations carry a proof that the quotation stands in its source.
- [**EleTts: Voicing Podcast Scripts on an Effect System, with Proved Chunking**](eletts-paper.pdf) *(paper, PDF, draft; [LaTeX source](https://github.com/vwulf/ettuge/tree/master/src/main/tex/eletts-paper))*: the tool that voices the podcasts, on EleAi's speech effect, with a plan of requests proved to keep every turn once, in order, within each provider's limit on speakers, plus lanes, a resumable cache and quotas.

The thesis: **Lean checks the laws of an effect system while running it as a practical stack.** Scala's and Haskell's type systems can express an effect library's types, but not its laws: those live in documentation, or are sampled by property tests (cats' `discipline` with ScalaCheck, QuickCheck). In Lean, the same compiler that builds the application checks the laws as proofs, next to the handlers they are about, and the model has no `partial` definitions.

## Ele in one page

What follows is the paper from the top down, without the proofs: what a computation is, how effects are handled, which laws hold, and what has been built on it.

### From Kyo's `A < S` to Lean

In [Kyo](https://github.com/getkyo/kyo), a computation that may fail with an `E` and needs an environment `R` has the type `A < (Abort[E] & Env[R])`: a value of type `A`, with the effects in the set `S` still to be handled. The effects form a set through Scala's intersection types, so adding an effect widens the type by subtyping, and handling one (`Abort.run[E]`) removes it from wherever it sits. That gives the feel of a language with effect rows, such as Koka or Effekt, in a library.

Lean has no subtyping, so Kyo cannot be transcribed directly. What Lean has instead is proofs. Ele keeps Kyo's application stack (typed errors, resources, fibers, channels) and writes `A < S` as `Pending ρ A`, for a **row** `ρ` of effects. It is a *reference model* first: every definition is total and structurally recursive, so every law can be proved by computation or by induction, and a runtime then runs the same programs on real threads.

### A computation is a tree

An effect is a *signature*: a type of operations, and for each operation the type it returns. Reading the environment returns an `r`; failing with an error returns nothing at all (the empty type), because there is no value to carry on with.

```lean
structure Sig where
  Op  : Type
  Ret : Op → Type

inductive Pending (es : List Sig) (α : Type) : Type where
  | pure    : α → Pending es α
  | suspend : (u : Union es) → (Union.Ret es u → Pending es α) → Pending es α
```

A computation ([`Core.lean`](https://github.com/vwulf/ettuge/blob/86565fc/src/main/lean/ele/Ele/Core.lean#L43)) is a finite tree: either it has finished with a value, or it is suspended on one operation of some effect in the row, with a continuation waiting for that operation's result. This is the free monad of the "freer" style, with one change that matters: the result type is *computed* from the operation (`Union.Ret`) instead of hidden behind an existential. That keeps `Pending` in Lean's lowest universe, `Type`, so an operation can carry a whole computation as its argument. Scopes need exactly that, to register finalizers. (The first version of Ele got this wrong and landed in `Type 1`.)

`bind` grafts a continuation onto every leaf of the tree, and the monad laws hold by induction. A computation with no effects left, `Pending [] α`, can only be `pure a`, so running it is just reading off the value.

### Rows, and handling an effect wherever it is

A row is an ordered list of effects. To *perform* an operation, the program injects it into the row; to *handle* an effect, a handler must tell that effect's operations apart from the rest and know which row remains. Both come from one piece of evidence, `Remove e es es'` ([`Row.lean`](https://github.com/vwulf/ettuge/blob/86565fc/src/main/lean/ele/Ele/Row.lean#L23)), which type-class resolution finds wherever `e` sits in the row and which computes the remaining row `es'` as an output.

The design point the paper turns on is **coherence**: viewing an operation that was just injected must find it again. With membership and removal as two independent classes (Ele's first version), a law as simple as "handling a failure that was just raised runs the handler" cannot be proved for a general row. Deriving membership from removal, and requiring coherence, is the one fact about rows that every later law uses.

Handlers are folds over the tree ([`Row.lean`](https://github.com/vwulf/ettuge/blob/86565fc/src/main/lean/ele/Ele/Row.lean#L77)): operations of the handled effect go to the handler, which receives the already-handled continuation and may resume it once, many times, or never; every other operation is passed through, suspended again in the smaller row. A stateful variant threads a state through the fold.

### Three laws about handlers, and the rest follows

The equational theory of every effect rests on three theorems about handlers, each proved once, for any row:

- **β-law** (`handle_send_bind`): handling an operation that was just sent runs the handler's clause for it.
- **Fusion** (`handle_bind`): handling `x >>= f` is handling `x` with a return clause that handles `f`.
- **Commutation** (`handle_bind_ret`): a handler that only passes its continuation on commutes with what follows. A reader's handler does; `Abort`'s, which throws the continuation away, does not, and that difference is what resource safety is about.

From these, the laws of the basic effects come out in a line or two each: `Abort` (typed errors: `run (fail e >>= k) = error e`, and `tryCatch` of a failure is its handler), `Env` (reader), `Var` (state: set-then-get, set-then-set, update) and `Emit` (output).

### Resources, time and the edges of a program

On the same core, each with its laws:

- **Resources.** A resource is released when its use fails; a scope runs every finalizer registered in it exactly once, newest first, on success and on failure.
- **Time.** A clock with a virtual handler for tests, under which a timeout is proved to end by its deadline, and retry schedules proved to make at most their limit of attempts plus one. Randomness and structured logs are effects too.
- **Files in a jail.** A filesystem effect rooted at a directory, with a proof that a normalized path cannot climb out of it.
- **Meters.** Semaphores, and a rate limiter (the generic cell rate algorithm from ATM networks) proved never to start more requests in a window than its rate allows.
- **Configuration, layers and fault injection,** following ZIO's, with seeded sweeps that inject failures into HTTP.

### Concurrency, with the scheduler as a handler

Fibers run on a deterministic round-robin scheduler that is itself just a handler, made total by fuel. Every program is proved to finish with enough of it, or to stop in a deadlock, and no fiber starves. `fork` works like Unix `fork()`: the scheduler resumes the *same* continuation twice, once in the child and once in the parent, which is the multi-shot use of continuations a tree makes easy. Fibers have identities, joins and interruption; a failing fiber's typed error reaches its parent; parallel `collectAll` nests; and typed channels, bounded or not, detect deadlock.

A timeout is a race between two fibers. `Async.timeout` interrupts work at its deadline even inside an operation that blocks, such as a request the server never answers, and `Async.ensuring` runs cleanup exactly once, also then, from the inside out. It is proved that an interrupted fiber does nothing more except its finalizers. Random concurrent programs, checked with [Plausible](https://github.com/leanprover-community/plausible), test the rest on the scheduler and on real threads ([`ele-props`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/ele-props)).

Because `fork` resumes one continuation twice, **the order of handlers is the memory model**:

```lean
def counter : Pending [Async, Var Nat] Nat := do
  Async.fork (Var.update (· + 1))
  Async.fork (Var.update (· + 1))
  Async.awaitAll
  Var.get

-- state handled outside the scheduler is shared by the fibers …
theorem counter_shared : (counter |> Async.run 100 |> Var.run 0 |> Pending.run) = (2, some 2) := by rfl
-- … and state handled inside it is copied for each one, as fork() copies memory
theorem counter_copied : (counter |> Var.run 0 |> Async.run 100 |> Pending.run) = some (0, 0) := by rfl
```

Both are checked by evaluation in Lean's kernel ([`Examples.lean`](https://github.com/vwulf/ettuge/blob/86565fc/src/main/lean/ele/Ele/Examples.lean#L231)).

### Running for real

The model interprets effects into values; the runtime is where the remaining effects meet the world. An *executor* says how to perform each effect of a row in `IO`, and the runtime folds the same `Pending` program into `IO`, starting a Lean task on its own thread for each fiber, so a fiber blocked in a network transfer or a file read cannot starve the others. HTTP is an effect with a pure handler for tests and a native one that binds libcurl in process; lines are cut from chunks by a decoder whose model is proved not to depend on how the body was chunked, and Server-Sent Events, NDJSON and paged APIs (YouTube's and Spotify's) stream on top of it, fetching a page only when it is wanted.

Threads run fibers in an order nobody chose, so a second model gives meaning to **traces**, lists of what each fiber did. It leaves the schedule open, and laws are proved for every trace it accepts: each finalizer is started exactly once and never cut short, an interrupted fiber finishes at most the operation it was in, a sleep lasts as long as asked. The pure scheduler is proved to be one of these schedules, for every program, so the laws hold for it. The runtime can record what it did, with the real channels, files, clock and network code, and tests look for a trace that explains it (a linearizability check). For the network, a small local server gives known answers, and refuses, stalls and breaks off. Building that check turned up six bugs that Ele's laws and property tests had missed, one of them a file write that left the jail; where Lean can see the cause, a proof now rules out that kind of bug, and preparing the scheduler's proof found three more ([`Trace.lean`](https://github.com/vwulf/ettuge/blob/master/src/main/lean/ele/Ele/Trace.lean)).

### What has been built on it

- **`ele-tts`,** a text-to-speech tool with proved invariants on chunking and audio assembly, tested against fake providers at two levels. It voiced the [Piṅgala episode](pingala-read-the-verse.md) and the podcast series since, and runs on EleAi's speech effect, so Gemini, an OpenAI-compatible server or ElevenLabs can voice a script. Its [paper](eletts-paper.pdf).
- **`EleAi`,** a library for agents after Kyo's `kyo-ai`: a language model is an effect with one operation, `complete`, and the conversation is state (`Var Context`), so `AI.forget` and `AI.fresh` are the laws of `Var` put to use. Tools run in the program's own row, typed answers come back through a tool whose JSON Schema is derived from a Lean type, model loops are bounded by construction, and providers (OpenAI-compatible, Anthropic, Gemini) are handlers that reinterpret the model as streaming HTTP, with retries, logs, meters and cassettes that replay in CI without a network. It serves and uses tools over the Model Context Protocol, both the stateless 2026 revision and the earlier ones, checked against the official SDK. Speech is a second effect, `Speech`, with three providers as handlers. A [lookup](lookup-with-a-source.md) answers with a proved citation or says that nothing fits. Its [paper](eleai-paper.pdf).
- **`lmproof-kv`,** a [server for small language models](serving-from-lean.md): its files, cache, threads and batching loop are Ele's. Its [paper](lmproof-kv-paper.pdf).
- **λ-RLM,** ported onto `EleAi` in a [companion paper](rlm-paper.pdf), with its bound on leaves and its termination proved.

### What is proved, what is tested, what is next

About 24,000 lines of core Lean 4.36 (no Mathlib), 15,500 of them Ele itself; every theorem depends on at most Lean's standard axioms, and the paper's appendix lists them all. Some behaviours are stated on worked examples rather than in general (the memory model, nested `collectAll`), and some are tested rather than proved (that a semaphore of *k* admits at most *k*, that a timeout ends by its deadline). The agent library's first theorems are about its lookup: where a quotation stands, and how often the model is asked. The next will be that `AI.chat` makes at most its number of model calls under any handler. The main gap is **adequacy**: the proofs are about models. The pure scheduler is proved to agree with the model of every schedule. Real runs on threads are only checked against it, run by run with the network included; it is not proved that every run passes. Performance is a later concern; a faster kernel can sit behind the same definitions with `@[implemented_by]`, so the proofs stay about the reference model.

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
