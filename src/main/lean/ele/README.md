# Ele: Extensible Lean Effects

*Ele* (ಎಲೆ) is Kannada for "leaf". A computation here is a tree: each pending
operation branches on its result, and a finished value is a leaf. Handlers
walk the tree down to its leaves.

Ele is a Kyo-inspired effect system for Lean, stepped through for
understanding. The aim is an application stack with Kyo's ergonomics, built so
each layer can be read and understood. Performance comes later, and only where
it does not cost clarity.

```lean
def step : Pending [Env Nat, Var Nat, Abort String] Nat := do
  let limit ← Env.get
  Var.update (· + 1)
  let n ← Var.get
  if n > limit then Abort.fail s!"count {n} over limit {limit}"
  pure n

step |> Env.run 5 |> Var.run 0 |> Abort.run String |> Pending.run   -- .ok (1, 1)
```

## Design rules

- **One type, `Pending es α`.** Kyo's `A < S`: a value of type `α` with the
  effects in the row `es` still to handle. No transformer stacks.
- **Laws live in proofs, not in signatures.** Cats exposes its category theory
  in the API (`MonadError`, `Concurrent`, `Kleisli`, ...), so using it needs
  that vocabulary. Here a user sees named effects and `do`; the algebra is in
  theorems next to each handler.
- **Typed errors are just an effect.** `Abort ε` sits in the row like any
  other effect, and several error types can coexist as separate `Abort`s.
  Unexpected failures (Lean's `IO.Error`, panics) will stay a separate channel
  at the `IO` boundary, as ZIO separates errors from defects.
- **Everything total.** Every definition is structural recursion, so there is
  no `partial` and laws are provable by `rfl` or induction.

## Encoding notes

- An effect is a `Sig`: its operations `Op` and a return type per operation
  `Ret : Op → Type`. Giving the return type as a function, not hiding it
  behind an existential as in the usual freer monad, keeps `Pending` in
  `Type`, so computations can be passed through effects.
- `Union es`, an operation from the row, is computed by recursion on the list
  (`e.Op ⊕ Union es`). An inductive indexed by the row would store a `Sig`
  in its constructors and land in `Type 1`; the first draft did exactly that.
- `Remove e es es'` takes effect `e` out of the row `es`, leaving `es'`, and
  `Pending.handle` is the general fold that interprets `e` wherever it sits.
  `Member` instances come from `Remove`, and `Remove.view_inj` proves that an
  operation raised through `Member` is seen as a hit by `Remove`. Without that
  coherence, "raise then catch" laws could not be proved for an arbitrary row.
- Every effect's `run` is built on `Pending.handle`, or on `Pending.handleS`
  when the handler keeps state (`Var`), so every effect can be handled wherever
  it sits in the row and the `run`s can be applied in any order.
- Effect laws follow from two general ones: `handle_send_bind` (sending an
  operation and handling it gives the handler) and `handle_bind` (fusion).
- `Pending` is finite: it cannot express an infinite loop. Long-running loops
  belong to the runtime (see Fibers), not to the model.

## Typed errors

```lean
def checked [Member (Env Nat) es] [Member (Abort ParseError) es]
    [Member (Abort RangeError) es] (s : String) : Pending es Nat := do
  let n ← parse s                                       -- may fail with ParseError
  let limit ← Env.get
  if n > limit then Abort.fail (RangeError.tooBig n limit)
  pure n
```

| Operation | Effect on the row | Kyo |
|---|---|---|
| `Abort.fail e` | needs `Abort ε` | `Abort.fail` |
| `Abort.get x` | lifts an `Except ε α` | `Abort.get` |
| `Abort.run ε x` | removes `Abort ε`, result is `Except ε α` | `Abort.run[E]` |
| `Abort.recover h x` | removes `Abort ε` | `Abort.recover` |
| `Abort.tryCatch x h` | keeps `Abort ε` (the handler may fail again) | |
| `Abort.mapError f x` | replaces `Abort ε` with `Abort ε'` | |
| `Abort.orElse ε x y` | keeps `Abort ε`; runs `y` if `x` fails | ZIO `orElse` |
| `Abort.fold f g x` | removes `Abort ε`; both outcomes become a value | ZIO `fold` |
| `Abort.catchAll h x` | removes `Abort ε` (same as `recover`) | ZIO `catchAll` |
| `Abort.filter p e x` | needs `Abort ε`; fails when `p` does not hold | ZIO `filterOrFail` |
| `Abort.fromOption e o` | lifts an `Option` | `Abort.get` |
| `Sys.attempt f act` | runs an `IO` action; an exception becomes `Abort ε` | ZIO `attempt` |

`Pending es` is a `MonadExceptOf ε` for each `Abort ε` in its row, so Lean's
own `throw`, `try ... catch _ : ε => ...`, `throwThe` and `tryCatchThe` work.
With more than one `Abort` in the row, name the type (`catch _ : ε`,
`throwThe ε`).

**Rules for the layers still to come:**

- An effect that can fail says so in the row with its own error type. The HTTP
  client will raise `Abort HttpError`, not a string or an exception.
- Error types are handled where they make sense and gathered at the edge of a
  program with `mapError` (see `Examples.lean`).
- Fibers will carry their typed errors across: joining a fiber re-raises its
  `Abort`s in the parent.
- The `IO` runner keeps typed errors (`Abort`) apart from defects
  (`IO.Error`, panics): the first are part of a function's type, the second
  are not.

## Resources

A failure discards the rest of the computation, so a finalizer that is merely
sequenced after a body never runs when the body fails.
`Resource.acquireRelease ε acquire release use` intercepts failures of type
`ε`, releases, and raises the same failure again:

```lean
def guarded : Pending [Emit String, Abort String] Unit :=
  Resource.acquireRelease String (Emit.emit "open") (fun _ => Emit.emit "close")
    (fun _ => do Emit.emit "use"; Abort.fail "boom")

-- log: ["open", "use", "close"], result: .error "boom"
```

The guarantee is for the error types named; nest `ensuring` for several. Since
error types are in the row, the compiler shows which ones a body can raise.

`Scope` collects finalizers registered anywhere in a block and runs them all,
newest first, when `Scope.run ε fs` closes it, also after an `ε` failure:

```lean
abbrev Fin := [Emit String]          -- the row finalizers run in

def twoFiles : Pending [Scope Fin, Emit String, Abort String] Unit := do
  Emit.emit "open a"; Scope.ensure (fs := Fin) (Emit.emit "close a")
  Emit.emit "open b"; Scope.ensure (fs := Fin) (Emit.emit "close b")
  Abort.fail "boom"

-- log: ["open a", "open b", "close b", "close a"], result: .error "boom"
```

Two things shape `Scope`. A finalizer has a row of its own, and it cannot be
the block's row (that row contains `Scope`, which would have to mention
itself), so `Scope fs` names the row `fs` its finalizers run in. And because
a failure discards whatever a handler further out would have returned,
`Scope.run` turns failures into values *before* closing the scope, so the
finalizers registered before a failure are still known.

**Handler order matters.** Handling failures before collecting output keeps
the output written before the failure; collecting output first loses it,
because the failure discards what the output handler would have returned
(`Examples.lean` checks both).

## Fibers

`Async` runs fibers on a pure, deterministic round-robin scheduler:

```lean
def twoWorkers : Pending [Async, Emit String] Unit := do
  Async.fork (worker "a" 2)      -- emits a1, yields, a2, yields
  Async.fork (worker "b" 2)
  Async.awaitAll
  Emit.emit "main done"

-- log: ["a1", "b1", "a2", "b2", "main done"]
```

- **`fork` returns twice**, like Unix `fork()`: `true` in the new fiber,
  `false` in the parent. An operation cannot hold a computation of its own row,
  so the child's body lives in the continuation, which the scheduler resumes
  with both values. `Async.fork child` packages this.
- **Fuel.** A scheduler switches between fibers instead of recursing into one
  computation, so Lean cannot see that it terminates. `Async.run fuel` spends
  one unit per scheduling step and returns `none` when it runs out. The model
  stays total; the `IO` runner will not need fuel.
- The run ends when every fiber has ended, and its result is the main
  fiber's: no fiber outlives the run (structured concurrency).
- Typed errors cross fibers: a failure a fiber does not handle passes out of
  the scheduler and fails the run; a fiber that handles its own errors keeps
  them to itself (`Examples.lean` checks both).
- **Handler order is the memory model.** Because `fork` resumes one
  continuation twice, state handled *inside* the scheduler (`Var.run` before
  `Async.run`) is copied for each fiber, as memory is by Unix `fork()`; state
  handled *outside* it is shared by all fibers.

`Async.collectAll ε xs` runs each computation in its own fiber and returns
the results in order. Each fiber stores its result, or its `ε` failure, in
shared `Slots`; once all have finished, the first failure by position is
raised again in the caller. This is the shape of the TTS tool:

```lean
abbrev Par := [Async, Slots (Except String Nat), Emit String, Abort String]

def synthAll : Pending Par (List Nat) :=
  Async.collectAll String [synthChunk 1, synthChunk 2, synthChunk 3]

-- chunks interleave: start 1, start 2, start 3, end 1, end 2, end 3
-- results in order: [10, 20, 30]; if chunk 2 fails, the others still
-- finish and "chunk 2 failed" is raised afterwards
```

**Fiber trees.** Every fiber has an id and a parent. `Async.forkWith child`
starts a child that knows its own id and gives the parent that id;
`Async.join ids` waits for exactly those fibers and all that they started; `Async.interrupt ids` stops
them and all their descendants, after their finalizers (see Interruption).
`collectAll` keys each result by its fiber's
id and joins only its own children, so it nests: λ-RLM's MAP runs as a tree
of fibers, each node's `collectAll` inside its parent's.
`Ele.Gather` proves for every schedule that no result is lost, taken twice or
given to another caller (see Traces).
Each runtime fiber has its own thread (`Task.Priority.dedicated`), so a
blocking call (an HTTP transfer, a file read) does not starve the other
fibers of Lean's worker pool.

**Virtual time.** The pure scheduler has a clock (`Async.now`). `Async.sleep
ms` puts a fiber to sleep until that clock reads `ms` more, and the clock
moves only when every fiber is asleep or waiting for one that is, straight to
the next waking time. So sleeps take no time in a test, and fibers wake in the
order real ones would. `Clock.viaAsync` performs `Clock` on the same clock.

## Interruption and timeouts

`Async.timeout ε ms x` runs `x` for at most `ms` milliseconds. It is a race
between two fibers: one runs `x`, the other sleeps and then interrupts it.

```lean
Async.timeout HttpError 2000 do          -- some n, or none at the deadline
  match ← Http.foldLinesEnsured { url } 0 fun n _ => pure (.yield (n + 1)) with
  | .ok n => pure n
  | .error e => Abort.fail e
```

- **It stops a blocked operation.** On the runtime every fiber has a stop
  token (`Ele.Interrupt`). Interrupting the fiber cancels the token, and the
  operation it is blocked in gives up: a sleep, a wait on a channel or on
  other fibers, and an HTTP request at any point, also one whose server never
  answers (the libcurl binding looks at the token at least every 50 ms). The
  fibers `x` started are interrupted with it. An operation that never looks,
  such as an `IO` action under `Sys`, still finishes first.
- **Nothing is left running.** The timeout returns when `x` has ended,
  finalizers included.
- **It ends by its deadline**, on the scheduler's clock. `Ele.Deadline` proves it
  for whole runs of `Async.run` and `Chan.run` and every `x` that interrupts only
  fibers it started and whose finalizers neither sleep nor fail (`Stoppable`). A
  finalizer that sleeps is waited for.
- **Finalizers.** An interrupted fiber never reaches the code after the point
  it was stopped at. `Async.ensuring fin x` runs `fin` after `x`, also then,
  exactly once, and `fin` itself cannot be interrupted. Finalizers run from the
  inside out: one at a time, newest first, each after the fibers forked under
  it have ended, with their own finalizers. `ensuringOn ε` also
  covers an `ε` failure. A finalizer is a computation in the fiber's own row,
  which no operation can carry, so it uses `fork`'s trick: `guard` returns
  `false` now, and the scheduler keeps the same continuation applied to
  `true`, which runs `fin`.
- **No value is lost on the way.** A `guard` right after another operation
  belongs to it. `Semaphore.withPermit` takes its permit with a `recv` and
  then `ensuring`, so a fiber stopped just as it gets the permit gives it back.
  A `recv` that is interrupted has taken nothing from the channel.

`Clock.timeout` stays for a program with no fibers (below).

## Channels

`Chan τ` passes values of type `τ` between fibers, through typed handles
(`ChanId τ`, like Go's `chan T`):

```lean
def pingPong : Pending [Async, Chan Nat] (List Nat) := do
  let ping ← Chan.make
  let pong ← Chan.make
  Async.fork do                       -- a server: doubles each request
    for _ in [1, 2, 3] do
      Chan.send pong (2 * (← Chan.recv ping))
  let mut out := []
  for i in [1, 2, 3] do
    Chan.send ping i
    out := out ++ [← Chan.recv pong]
  pure out                            -- [2, 4, 6]
```

- `send` on a `Chan.make` channel never waits (it is unbounded); `recv`
  waits for a value.
- **Backpressure**: `Chan.makeBounded cap` holds at most `cap` values, and a
  `send` to a full one waits until a `recv` makes room, so a slow consumer
  slows its producer instead of letting memory grow (`run_bounded_full`;
  `boundedPipeline` shows the interleaving). Capacity 0 is a rendezvous. On
  the runtime this is `Std.Channel.new (some cap)`, and `send` waits for the
  value to be accepted.
- **Hubs**: `Hub.make cap n` and `h.publish v` hand every value to `n`
  subscribers, one bounded channel each, so the slowest subscriber sets the
  pace. The gate, `runHubPace` in `TimeExamples`, runs it on real threads:
  ten values to a fast and a 20 ms consumer take about 160 ms to publish,
  and both see all ten.
- **Waiting is the scheduler's business**, so in the pure model channels are
  handled by `Chan.run`, the round-robin scheduler extended with the
  channels' buffers and the fibers waiting on them. Shared state outside the
  scheduler could not pause a fiber.
- **Deadlock ends the run**: when every fiber still running waits on a
  channel, nothing can happen again, so the run ends, with the main fiber's
  result if it had finished. `Ele.ChanSched` proves that such a run is really
  stuck: each channel that a `recv` waits on is empty, each that a `send` waits
  on is full, and none has both. A fiber that uses a channel that was never made
  waits for ever, as Go's do on a `nil` channel.
- On the real runtime, `Chan.io` performs channels with `Std.Channel`; a
  `recv` blocks its fiber's task. Stress-tested locally: 10,000 round trips,
  and 200 producers × 100 messages, repeatedly exact on two cores.

**Acquiring in a scope.** `Scope.acquire acq release` acquires a resource and
registers its release with the enclosing scope, so it runs when the scope
closes: after success, after an `ε` failure, and after a timeout abandons the
rest of the block, which a release merely sequenced after the work would miss.
`run_ensureAll_pure` and `run_ensureAll_fail` prove that finalizers
registered in the order `l` run exactly once each, in the order `l.reverse`.
`Http.openScoped` and `Http.foldLinesScoped` register a stream's `close` this
way. At the `IO` edge, `Http.withStreams` closes any stream a run leaves open,
even when it throws, and `Streams.openCount` is the leak counter.
`ele-ai leak-check URL` is the gate: it abandons an endless event stream with
a timeout and checks no stream, transfer or file descriptor is left.

## Settings and layers

`Config` asks for settings by name, and the handler decides where they come
from: `Config.io sources` reads the process environment, then each source
(`Config.fromFile ".env"`, defaults), and `Config.runWith kvs` answers from a
list in tests. `Config.require` and `Config.parse` turn a missing or
malformed setting into the typed `ConfigError`. Provider choice in `EleAi`
(`chooseFrom`) is a `Config` program, tested over fixed settings.

A `Layer es ρ` builds a service with effects (often from `Config`), and
`l.provide x` hands it to `x` as its `Env ρ`. `Layer.provide_fail`: if
building fails, the program never runs, and the failure is the result.

```lean
def endpoint : Layer [Config, Abort ConfigError] Endpoint :=
  ⟨do
    let url ← Config.require "API_URL"
    let retries ← Config.parse "API_RETRIES" Config.nat
    pure { url, retries := retries.getD 3 }⟩

-- endpoint.provide describe |> Config.runWith [] |> Abort.run ConfigError
--   = .error (.missing "API_URL")
```

## Time, randomness, logs and retries

Phase 1 of the robustness roadmap: what a program needs before it talks to
flaky model APIs. Each is an effect with a pure handler for tests and a real
one for `Runtime.run`, so a retry loop runs the same under a virtual clock in
a `#guard` as against a real server.

| Effect | Operations | Test handler | Real handler |
|---|---|---|---|
| `Clock` | `now`, `sleep`, `timed`, `timeout` | `Clock.runTest t`: virtual time, moved only by `sleep` | `Clock.io`: `IO.monoMsNow`, `IO.sleep` |
| `Random` | `nat bound`, `between lo hi` | `Random.runSeeded seed`: SplitMix64 | `Random.io` |
| `Log` | `debug`, `info`, `warn`, `error`, with JSON fields | `Log.run` collects | `Log.io level`: JSON lines on stderr |
| `Sys α` | `attempt f act`: run `IO`, exceptions typed | `Sys.runWith answers` | `Sys.io` |

```lean
def twoNaps : Pending [Clock] Nat := do
  Clock.sleep 30; Clock.sleep 30; pure 7

Clock.timeout 100 twoNaps |> Clock.runTest 0 |> Pending.run   -- (60, some 7)
Clock.timeout 50 twoNaps |> Clock.runTest 0 |> Pending.run    -- (50, none)
```

**Retries.** A `Schedule` is data: a limit, a wait per retry, and a jitter
(`Schedule.exponential 1000 4 |>.capped 30000 |>.jittered 20`), composed with
`both` and `either`. `Retry.retry s classify attempt onRetry` asks the
classifier about each failure: `stop`, `retry`, or `retryAfter ms` when the
server said how long to wait, in which case the longer wait wins.
`Http.classify` is the classifier for HTTP: transport errors, 408, 429 and 5xx
(including 529, "overloaded") are retried, honouring `Retry-After` and
`retry-after-ms`; every other 4xx is not.

**Two timeouts.** `Clock.timeout` needs only `Clock`. It caps sleeps at the
deadline and checks it after every other operation, so under the test clock it
returns by its deadline (proved), but it waits for an operation that blocks.
`Async.timeout` interrupts it (see Interruption and timeouts). An HTTP request
can also carry its own limit (`Http.Request.timeoutMs`, libcurl's
`CURLOPT_TIMEOUT_MS`).

**In EleAi.** `LLM.via` now retries with the configuration's schedule on
`Clock`, with jitter from `Random`, and writes every completion (`llm.complete`,
with provider, model, latency and tokens), retry (`llm.retry`, with its wait)
and failure (`llm.failed`) to `Log`. The command-line tools write the log as
JSON lines on stderr, from the level in `ELE_LOG` (`warn` by default). CI runs
λ-RLM against a fake model that refuses every third request with 429, through
both the OpenAI-compatible and the Anthropic handler, and checks the log shows
each retry with its wait.

## Fault injection

`Http.faulty f` sits between a handler and the network and fails a share of
requests (a 503 or a transport error) or cuts streams short, drawing from
`Random`, so a seed replays one exact run. `Faults.sweep seeds check` runs a
check over many seeds and lists the ones that fail, with no dependency
(`ele-props`, below, has real property tests). In `EleAi.Tests`, 50 seeded runs with 30% of requests
failing and five retries all answer (18 retries in all); without retries, 15
of the 50 fail.

**Streams that are cut.** A stream cut before any of its text went to
`onDelta` is retried like a refused request. One cut after that is an error,
not a second attempt, which would show the answer again from its start. Over
200 seeds with one read in ten cut, 69 runs end before any text without
retries and none with five, and no text is ever shown twice. CI checks both
cases against a server that drops the connection (`EleAi/cut-stream.js`).

At the `IO` edge, `Http.faultyIO` wraps the real handler, and `ele-ai ask` and
`ele-rlm` turn it on with `ELE_FAULTS=pct` (`ELE_FAULTS_CUT=pct` for stream
cuts, `ELE_FAULTS_SEED`). CI soaks `ele-rlm` on ten seeds at 30% and checks
each run still finds the needle and no `curl` is left running (with the
native transport none is ever started).

### Readable errors (`Ele.HttpExplain`)

`HttpError.summary` is one plain line (`HTTP 429 (too many requests): the
daily request quota (100) for gemini-3.8-flash-tts is used up`), and
`HttpError.explain` adds what the provider said (`error.message`, which
Google, OpenAI-compatible servers and Anthropic all send) and what to do: a
wrong or missing key, an API not enabled for the key's project, a retired
model, which quota ran out and when Google's daily quotas reset, or, for a
transport failure, whether it looks like DNS, a refused connection, a timeout
or TLS. `ele-tts`, `ele-ai`, `ele-rlm` and `ele-media` print it on failure;
`ELE_DEBUG=1` adds the raw response and headers. `TtsError.explain` and
`AiError.explain` do the same for their own errors.

## Property tests and soaks (`ele-props`)

[`../ele-props`](../ele-props) checks Ele on random inputs with
[Plausible](https://github.com/leanprover-community/plausible). It is a package
of its own, so Ele itself still depends only on core Lean.

    cd ../ele-props && lake exe ele-props [--runs N] [--seed S] [--real N] [--soak SECONDS]

Its main input is a random concurrent program (`EleProps.Prog`: say, sleep,
yield, fail, fork, timeout, finalizer), and a failure is shrunk to a small one.

| Property | |
|---|---|
| any program | finishes; each finalizer runs exactly once, from the inside out; nothing under a timeout happens after it, except finalizers; every timeout ends by its deadline |
| one timeout | what is said and when agrees with adding up the sleeps |
| `collectAll` | results in order, in the time of the slowest, or the first failure |
| channels, semaphores | every value arrives once and in order for any capacity; never more inside than permits, and no permit is lost to a timeout |
| `RandomAccess`, `Cache`, `Ahead` | a real file answers as its model; the cache holds what a plain list would; several threads working ahead get the right values, none computed twice; vectors searched on the disk give the answers of memory; the dot product in C is the one in Lean |
| `Retry`, `Gcra` | attempts and waits follow the schedule; the rate holds in every window |
| `Lines`, `Sse`, `Files.Path` | lines do not depend on how a body is cut; events survive writing and reading; normalized paths are stable |
| the runtime | the same random programs on real threads do what the model does; with timeouts, the finalizer and silence rules hold |
| traces | the trace of a real run replays on the model to its end; the same trace with an event missing or doubled, or a fiber's end moved to the back, is refused |
| handlers | random programs on the real channels, files, clock, semaphore, rate limiter and counter have an order that the model allows, and leave the model's files on the disk; broken handlers are caught |
| `Http` | random programs send requests and read streams, over libcurl, from a local server that refuses, stalls and breaks off, with faults injected and timeouts: every answer is one the server's model allows, and no stream stays open; broken handlers are caught |

They found one thing while being written: work made of several sleeps that
ends exactly at its deadline was cut off, while a single sleep of that length
was not. Both are now in time.

CI checks 2,000 inputs of each, and 300 programs on threads (300 more
replayed, 300 on the real handlers and 300 against the server), for every
change.
`ele-soak.yml` runs weekly, and on demand for as long as asked: rounds of new
seeds in one process, which must not grow in open files, threads or memory,
beside `ele-rlm` under injected faults with a new seed each time.

## Worker processes (`Ele.Workers`)

Some work can't be stopped from inside: a proof search that never returns, or
code that may crash. `Workers.run` starts it as a process, writes its input,
passes on each line it prints, and kills it with its children if it stays silent
past a limit. It says whether the worker finished, was killed or crashed.
`Workers.inParallel` runs a list of such jobs a few at a time. Both are plain
`IO`, tested in `WorkersExamples.lean` and not modelled. [`holes`](../holes)
judges proofs with them.

## Meters, budgets and breakers

`Ele.Meter` has the two limits model APIs impose. A `Semaphore` is a channel
of permits (`withPermit`), so it waits on the pure scheduler and on real
threads alike. `Ele.Permits` proves for every schedule that at most `k` fibers are
inside, and that no permit is lost or made up, whoever is interrupted and when. `Gcra`, the token bucket as one number, spaces requests at
`rate` a second with bursts of `burst`; `admits_spaced` proves any two
requests started `n` apart start at least `n · interval − tolerance` ms apart,
so no window admits more than the rate allows. `RateLimiter.limited` keeps the
state in a `Var` shared by all fibers, updated atomically with the new
`Var.updateGet`.

`EleAi.Meter` applies them to every model call a program makes
(`LLM.wrapEach`): `LLM.capped sem`, `LLM.rateLimited`, `LLM.budgeted limit`
(stop at a token budget, as `AiError.budget`), and `LLM.breaker` (after
`threshold` failures in a row, hold calls back for `cooldownMs`, as
`AiError.circuitOpen`, then let one through). `ele-rlm` takes
`RLM_MAX_INFLIGHT` and `RLM_RATE`; CI runs it capped at 2 against a fake model
that refuses a third request in flight, and checks no request was refused.

## Containers (`Ele.Sandbox`, `Ele.Sealed`)

Code that nobody has checked, such as a script a model wrote, runs in a container.
What it may touch is a `Perms` (the network, files to read or write, and datasets, services and secrets by name), and that is
in the effect's type:

```lean
def tryIt (script : String) : Pending [Sandbox {}, Console] Unit := do
  match ← Sandbox.run {} { image := "debian:stable-slim", cmd := ["sh", "-c", script] } with
  | .ok o => Console.println o.stdout
  | .error e => Console.println (toString e)
```

`Sandbox {}` allows neither, so a job with `net := true` does not compile here. A job
put together at run time goes through `tryRun`, which refuses one that asks for more.

**From the row to the container.** `Ele.Perms` adds up what the effects of a row need:
`permsOf [Http, Console]` has the network, `permsOf [Files, Clock]` has files, and
`permsOf [Dataset "wiki", Clock]` has the dataset `wiki` and no other. An effect
that does not say what it needs is a compile error, `Sys` among them, since it runs any `IO`.
Proved, for every program and every answer it may get:

- it performs no operation that its row does not allow (`Pending.uses_le`);
- without the network, the container is started with `--network=none` and no other word
  on networks (`Sandbox.offline`);
- without files, it is shown no folder but the handler's own tools, read only
  (`Sandbox.no_files`, `Sandbox.read_only`);
- the options are from a short list with nothing in it that opens a container up
  (`Spec.options_known`), the code's own words never become options (`Spec.argv_split`),
  and a folder's name cannot add a setting (`Bind.fields_render`).

The proofs end at the engine's command line. That Docker does as it is told is trusted,
and tried: `ele-sandbox selftest` makes 36 checks, most of them attempts to get out, reach the network,
gain rights or use the machine up.

```sh
docker pull debian:stable-slim
lake exe ele-sandbox run -- sh -c 'id; ls /'
lake exe ele-sandbox run --read . -- ls /work
lake exe ele-sandbox selftest
lake exe ele-ai mcp-sandbox          # a run_code tool for an agent, over MCP
```

**Our own programs.** `Sealed.main` is for a program's `main`: started, it packs itself
and its libraries into an image, with no shell in it, and runs there with the permissions
of its row. `ele-sandbox quiet` has no `Http` in its row but a handler that tries to
connect anyway. Outside a container it does; in its own it cannot.

**Datasets.** `Dataset "wiki"` in a row lets a program read the folder of that name: whole
texts, or any part of a file, which is what the search in a table of vectors on the disk needs
(`Dataset.file`). The name is in the type, so a program with `wiki` in its row has no operation that reads
`news` (`Pending.uses_named`), and none that writes to either. `ELE_PLACES` names a file that says where each one is:

```json
{"datasets": {
  "wiki": {"here": "/srv/wiki", "cluster": {"claim": "shared", "folder": "wiki"}},
  "news": {"cluster": {"claim": "news"}}}}
```

The container shows the program's datasets at `/data/<name>`, read only, and no others, whatever the
file has (`Sealed.no_files`, `no_data`). As it starts, a program also reads the kernel's list of what is
mounted, and goes no further if a dataset is missing, empty or can be written to, or if there is one too many
(`Dataset.check`, `wrong_none`).

**How strong it is.** Docker's containers share the host's Linux kernel, so a hole in the
kernel is a way out. With `ELE_SANDBOX_RUNTIME=runsc` they run on
[gVisor](https://gvisor.dev/docs/)'s kernel instead, which is the one to use for code that
may be hostile. The checks run with both. If there is no engine the job is refused, and never run without one.

**Limits.**

- The network is all or nothing: a job that has it can reach this machine and its neighbours too.
- A folder given to write to has no limit on its size, and must let `nobody` write.
- A folder is checked for links before it is shared, so nothing else should be
  rearranging it at that moment.
- A program with a `Service` or a `Secret` in its row runs only on a cluster, so far. In Docker it is refused.
- A sealed program has to be built on Linux, and is given no settings or keys.
- Code run by `Sandbox` cannot ask for a dataset by name yet, only for a folder.
- A program in a container has no engine, so its own `Sandbox` jobs are refused.

## On a cluster (`Ele.Keep`, `Ele.Cluster`)

A sealed program can run on Kubernetes, in as many copies as asked for, and a loop
written in Ele keeps them going: when a copy dies it starts another, and an update
replaces them one by one. The cluster is a local one, made by
[kind](https://kind.sigs.k8s.io) out of Docker containers.

```sh
kind create cluster --name ele
lake exe ele-cluster tick --deploy web --replicas 3 -- hello   # any Sealed.main program has --deploy
lake exe ele-cluster keeper web                                # the loop, in the cluster
lake exe ele-cluster status web
lake exe ele-cluster tick --deploy web --replicas 3 -- bye     # an update
lake exe ele-cluster remove web
```

**The loop.** `Keep.keep` has the row `[Fleet, Clock, Log]`. Each round it looks at what is
wanted and what runs, and `plan` says what to delete and how many to create. It remembers
nothing, so killing it does no harm. Proved on a model of a cluster in which, between any two of
the loop's steps, pods may start, crash or vanish, an action may be lost, and the
loop may be told of an error where there was none:

- it never stops one too many: if `p` copies served and `p` were always wanted, then at every
  moment `p` serve, less those the cluster itself lost, also during updates (`never_below`);
- there are never more than `replicas + surge` (`never_above`);
- once failures stop it settles: `distance` counts the pods that are too many or too few, and
  after as many looks at a cluster whose pods have all started, what runs is what is wanted
  (`settles`, `settled`), and the loop does nothing more (`settled_plan`).

`keep_safe` and `keep_settles` say this of `keep`, the program that runs, not only of `plan`.

**The network.** Kubernetes gives every pod a network. Its way to forbid one, a
NetworkPolicy, is left to an add-on, and one that cannot enforce it says nothing: on the first
cluster we tried, a kind cluster whose add-on kept failing to set its rules, every pod with
such a policy was online. So a program with no network in its row gets a pod whose
interfaces are taken down before it starts, by a container of another image, and it has no
right to turn them on again (`Cluster.App.offline`, `no_rights`, `Sealed.app_offline`).

**One service.** `Http` is the whole network. `Service "model"` is HTTP to one server, by name:

```lean
def ask : Pending [Dataset "wiki", Service "model", Console] Unit := do
  match ← Service.attempt "model" { url := "/v1/models" } with
  | .ok r => Console.println r.body
  | .error e => Console.println (repr e).pretty
```

This program has no operation that speaks to another server (`Pending.uses_reach`). A program written with `Http`
runs on a service unchanged: in `program |> LLM.via OpenAI.provider cfg |> Service.via "model"` the
host in its URLs is dropped, and the request goes to `model` (`Service.aim_there`). `ELE_PLACES` says which
Kubernetes Service that is:

```json
{"services": {"model": {"cluster": {"service": "llama", "port": 8080}}}}
```

A container of another image first gives the pod a packet filter. TCP to the address and port of the
services in the row leaves, their answers come in, and all else is dropped. `Sealed.app_reaches`
proves that of the rules: a packet passes exactly if it goes to a service that the row names. That
`nft` and the kernel read the rules as `Gate.Rule.takes` does is trusted, and tried.

Two simpler ways did not hold when we tried them on a local cluster:

| What | What happened |
|---|---|
| a NetworkPolicy | it was not enforced, and nothing said so |
| no filter, and only a route to the service | a program without rights bound its socket to the network card, and Linux sent to any address as if it were next door: it reached the node's API server and kubelet. On GitHub's cluster such packets were sent too, but TCP got no answer |

A program without `Http` in its row also looks for itself, by sending a datagram to an address that nobody has. If that
leaves, it does not start (`Service.check`).

`EleCluster/check-services.sh` has two programs with different datasets ask one model server, whose
handlers try nine other addresses: another service, the pods behind both, the node, the cluster's own server and its
name server. Then a script tries each of them in eight ways from a pod with the same rights, and from one with
the whole network, to see that the attempts are good ones.

**Being the service.** `Serve "model"` in a row makes a program the service `model`: it may answer HTTP calls on one port,
and it still has no operation that calls anybody (`Ele.Serve`).

```lean
def hello : Pending [Async, Serve "model"] Unit := do
  match ← Serve.next "model" with
  | some call => discard <| Serve.reply "model" call.id { body := s!"you asked for {call.path}" }
  | none => pure ()
```

- **The filter.** A new connection to the program's port comes in, and its answers leave. A packet that starts a connection
  leaves only to a service that the row names, also from that port (`Gate.starts`, `Sealed.app_reaches`). So a model
  server with `[Serve "model", Dataset "weights"]` in its row can tell what it is told to nobody but the one who asked.
- **The address.** Deploying makes the Kubernetes Service that `ELE_PLACES` names, and `remove` takes it away. One that is there
  already and belongs to something else is refused.
- **The limits** are 2 GiB of memory and two processors a copy, unless `--memory MB` or `--cpus N` follows `--deploy NAME`. They change nothing
  of what a program may touch (`App.sized_same`).
- **Ready** means that the port is listened on. Until then the Service sends nobody there, and an update waits for it.
- Lean's own `Std.Http.Server` reads the calls. A body over 1 MiB gets 413, and a call beyond 128 open ones gets 503.

`EleAi.ChatServer` turns a model into such a service, in the format of OpenAI's chat completions, streams included, so that
`LLM.via OpenAI.provider` and any other client of that format can ask it. The model is an effect too, `Talker`, with three operations:
start a text, go a step further with several, drop one. So a model can do a step for all callers in one pass. What it cannot do (tools, a
temperature, several answers) it refuses rather than ignores.

`EleCluster/check-serve.sh` runs one with a pretend model, `parrot`, shared by two programs. Then a script in a pod with the
server's rights tries every way out, also from the port that it answers on, and others try to call it on another port. With a
real model, SmolLM2 on MLX: [`lmproof-cluster`](../lmproof-cluster).

**Datasets.** On the cluster a dataset is a folder of a persistent volume claim, which whoever
runs the cluster has made. The pod shows the program those that its row names and no others, and asks for no
volume but theirs (`Sealed.app_shows`, `app_claims`). All are read only: there is no way to
say otherwise.

```sh
export ELE_PLACES=places.json
lake exe ele-cluster wiki --deploy wiki -- 7 stay    # reads the dataset wiki
lake exe ele-cluster news --deploy news -- 7 stay    # reads news, from the same drive
```

What we saw Kubernetes 1.34 do on a local cluster, without an error in any of the cases:

| What | What a pod gets | What we do |
|---|---|---|
| `readOnly`, and another drive is mounted inside the folder | that inner drive, writable | ask for `recursiveReadOnly`, with which a pod does not start where it cannot be had |
| a folder with its name misspelt, on a claim marked read only | a new, empty folder, made on the drive | the program stops: the dataset is empty |
| a link where the folder should be | what the link leads to, such as another dataset | the program stops: it is not the folder it was told |

`EleCluster/check-data.sh` tries these, and two programs with different datasets on one drive, whose
handlers look for others and try to write. Both search a table of vectors where it lies, and find what the search in memory
finds.

**Secrets.** `Secret "model-key"` in a row lets a program ask for that key, and it has no operation that asks for
another (`Pending.uses_secrets`):

```lean
def ask : Pending [Secret "model-key", Service "model", Console] Unit := do
  match ← Secret.get "model-key" with
  | .error e => Console.println e
  | .ok key =>
    let r ← Service.attempt "model" { url := "/v1/models", headers := [("authorization", "Bearer " ++ key.reveal)] }
    Console.println (if r.toBool then "it answered" else "it did not")
```

With `Service "model"` and no `Http`, the pod can send that key to one server only. The places file names a
Kubernetes Secret and a key in it, and has no secret in it itself:

```json
{"secrets": {"model-key": {"cluster": {"secret": "llama", "key": "token"}}}}
```

- The pod asks for the secrets that the row names and no others (`Sealed.app_holds`). The program gets each as a file
  under `/secrets`, and reads it anew each time, so a changed key is noticed without a new start.
- A key is a `Hidden`: printed it is `‹hidden›`, and `reveal` gives its text. That prevents accidents, not intent.
- It is not in the image, the environment, the app's record or the pod's description. The one who deploys looks only
  whether it is there.
- Kubernetes leaves a pod whose Secret is missing waiting, for ever if need be, so that is looked for before. And it gives
  every pod a key to the cluster itself unless told not to. A program with that key, a secret too many, or an
  empty one does not start (`Secret.check`).

`EleCluster/check-secrets.sh` tries this with made-up keys and a model server that wants one, and looks for the
key in all those places.

**On a real cluster.** `EleCluster/check-cluster.sh` tries all this: copies deleted, killed from inside
and all at once with their keeper, an update during which the keeper is killed three times
(every change is watched: never fewer than 3 served, never more than 4 were there), an update to a program that
crashes, and a shell that tries to get its network back.

**On a Mac.** A sealed program has to be built on Linux, so on a Mac `lake build` alone does not do. `EleCluster/check-on-mac.sh`
needs only Docker: it builds Ele in a Linux container, makes a cluster next to it, runs the five checks from there,
and takes the cluster away again. Name one, such as `cluster`, to run only that; `--clean` removes the build that it keeps.
All but `serve`, which is newer and has not been tried there, pass on an M1 MacBook Air with Docker Desktop (Kubernetes 1.37, December 2026). The first try there did not: Docker's
Linux lists a file, `bonding_masters`, among the network interfaces, and the step that cuts a pod's network failed on it,
so no program without the network started.

**Limits.**

- One loop per app. A StatefulSet sees to that inside the cluster, and `keep` refuses to run
  outside while there is one there; two run by hand could each stop a pod.
- That the cluster does an action at once or never is assumed. So is that pods start, for settling.
- "Serving" means running for five seconds, and for a service, that its port has been listened on for so long. Whether it
  answers well is not looked at.
- Programs with `Files` are refused, and no settings are passed in. A dataset cannot be written to.
- Datasets were tried on a folder of the cluster's own machine, not on a network drive such as NFS.
- The files have to be readable by `nobody`, whom the program runs as.
- Whoever may make pods in the namespace can show them any claim and any Secret there, the keepers among them. So the
  row limits a program, and not the people who deploy.
- The pods share the machine's kernel. gVisor is not set up on the cluster.
- A service's address is looked up when the program is deployed. If the Service is made anew, with another
  address, deploy again. Until then the old address could come to belong to another Service.
- Two programs that share a server can tell each other whatever that server passes on.
- Kubernetes keeps Secrets in its own database, and not encrypted unless that is set up.
- A service has to have an IPv4 address of its own and speak plain HTTP.
- Only local clusters: every command names the context `kind-…`, never the one `kubectl` is set to.

## Files, jailed

`Ele.Files` is the filesystem as an effect (`read`, `write`, `list`, `stat`,
`remove`, `mkdirs`), brought forward from the interop roadmap because agent
tools need it. Every path is relative to the handler's root: a leading `/`
means the root and `..` goes up, but a `..` at the root is refused
(`FilesError.outside`), not clamped. `normalize_safe` proves a normalized path
has no `..`, `.` or empty segment and no `/` inside one, so joining it under the
root cannot climb out. The real handler, `Files.io root`, also resolves symbolic
links and refuses a path if it, or its directory, lands outside the resolved
root, and writes atomically
(a temporary file, then a rename; `list` does not show the temporary ones).
`Files.runMemory` is the pure model, with read-after-write proved
(`runMemory_write_read`). It fails where a disk does: a file is written only
into a directory that exists, and a directory is not read or removed as a
file. Making several levels with one `mkdirs` is several steps on a disk, and
another fiber can see it half done.

```lean
def notes : Pending [Files, Abort FilesError] String := do
  Files.mkdirs "notes"
  Files.write "notes/a.txt" "first"
  Files.read "notes/sub/../a.txt"     -- "first"

def escape : Pending [Files, Abort FilesError] Unit :=
  Files.write "../secret" "x"         -- refused
```

`ele-ai mcp-files ROOT` serves `read_file`, `write_file`, `list_dir` and
`make_dir` over MCP, jailed to `ROOT`. The build runs a traversal suite
against the real handler in a temporary directory (`FilesExamples.lean`), and
CI runs it again through the MCP server.

## Files of records, caches and working ahead

Three parts for programs that keep more data than fits in memory. They were built
for [`../lmproof-kv`](../lmproof-kv), a language model's cache on an SSD, and know
nothing about it or about each other.

| Module | What it does |
|---|---|
| `Ele.RandomAccess` | one open file, read and written at any position by any number of threads, past the system's cache if you ask (`c/ele_file.c`); as an effect with a pure model, and as plain `IO` |
| `Ele.Cache` | at most `cap` values in memory by key, with a rule for what to keep: `lru`, `lfu`, `fifo` or your own. Plain data, so it fits in a `Var` that fibers share; `Cache.through` puts it in front of a load in any monad, which is proved to change no answer |
| `Ele.Ahead` | starts slow work on other threads before its result is asked for, a bounded number at a time; as an effect, `Fetch` |
| `Ele.Metal` | the Mac's GPU, in `IO`: kernels compiled from source, memory that both sides see, and commands. Plain C that loads Metal when it is first used (`c/ele_metal.c`), so it builds on Linux too, where `open'` fails. Used by [`lmproof-experts`](../lmproof-experts), whose tests are its tests |

```lean
let file ← RandomAccess.File.open "records" .read (uncached := true)
let ahead ← Ahead.new 64 fun n => file.pread (n * 4096) 4096
ahead.hint [7, 8, 9]       -- returns at once
let block ← ahead.get 8    -- waits only for what is not there yet

-- In a program: from the cache in its `Var`, or else fetched and kept.
let block ← Cache.get 256 .lru 8 (Fetch.get 8)
```

Proved: what is written is read back, and a write leaves the rest of the file alone
(`Bytes.slice_splice`, `Bytes.slice_splice_apart`, about the model); a cache in front
of a load changes no answer, never holds more than `cap`, holds what was just put in,
and drops the value least worth keeping; a hint changes no result (`Fetch.run_hint`)
and at most `cap` are kept. Tested by `ele-props`: that a real file answers as the model
does, and that several threads working ahead do no piece of work twice. A failure while
working ahead is not reported: `get` tries again, and its own failure is the one you see.

**What must survive a crash** goes into an `Ele.Journal`: a file of entries, where a new one is written behind the others and
`add` returns when the drive has it. A program that is stopped at any moment, also in the middle of `add`, and started again
finds what was there before, or that and the new entry, and nothing in between (`Journal.open_after_crash`, for an entry of which any
beginning was written). Each entry has a check sum, for drives that keep the end of a write and lose its beginning; that is tested, not proved.

```lean
let (journal, entries) ← Journal.open "notes"   -- the oldest first; an entry that is not all there is cut off
journal.add bytes                               -- what is said after this is still known after a crash
```

[`../paxos-models`](../paxos-models) keeps its agents' promises in one.

Only positions are checked, not paths: whoever opens the file decides which one it is,
and a program that has the effect can reach no other.

## Finding the nearest

For looking things up: which `k` of many are closest to what is asked. It was built for
[`../lmproof-search`](../lmproof-search), which finds passages for a small language
model to read, and knows nothing about texts or models.

| Module | What it does |
|---|---|
| `Ele.Nearest` | `search k n score`: the `k` best of `n` candidates by a whole-number score, best first, equal scores by number; `fuse` joins the answers of several searches by rank |
| `Ele.Vectors` | a table of vectors, 16 bits a number, searched by dot product; `encode` and `decode` for its file |
| `Ele.OnDisk` | the same table searched in its file, part by part on several cores, and a `Writer` that makes such a file from a few rows at a time |
| `Ele.Rough` | a copy of a table at 4 bits a number, and the most that each row can score by it. `Ele.OnDisk` skips rows with it |
| `Ele.Keywords` | keyword search (BM25) over documents given as lists of words |
| `Ele.Keywords.OnDisk` | the same search in a file: for each word, the documents that hold it. A search reads those of the question's words only |
| `Ele.Records` | a file of byte strings read by number, such as the texts of a collection |

```lean
let some table := table.push vector | …        -- a row from any encoder, as floats
let hits := table.nearest 5 question            -- [⟨id, score⟩, …], closest first
let hits := Nearest.fuse 5 [table.nearest 100 question, words.search 100 ["cat", "sat"]]
```

It looks at every row, so nothing is missed, and that is proved about the code that
runs: `search_best` (the `k` best, in order, and none left out that comes before one of
them), `best_unique` (no other list is right, so a faster index must return this one),
`dot_exact` (a dot product is an exact whole number and cannot overflow), `at_pushRow`
and `decode_encode` (what is stored is what is read). The one rounding is when a vector
goes in, to 16 bits a number. The sum inside a dot product runs in C (`c/ele_dot.c`), several
numbers at a time. The proofs are about its definition in Lean, and `ele-props` tests that
the two agree. One question takes about 0.3 ms for 1,000 rows of 384 and 16 ms for 50,000,
on one core of a cloud machine.

A table need not fit in memory:

```lean
let w ← Vectors.Writer.new "table.ele" 384
let w ← w.add someRows                          -- as often as you like
let table ← w.finish
let hits ← table.nearest 5 question             -- the list that memory would give
```

The file is read in parts of a megabyte. Each part is searched for its own best `k`, and the
answers are merged. `Ahead` starts on the next parts early, so the reading and the arithmetic
use all cores, and only the parts in work are in memory. `runMemory_nearest` proves that the
answer is that of `Vectors.nearest`, for any size of part, on a file that behaves as
`RandomAccess`'s model does. That real files do, and that `Ahead` gives each part's own answer,
is tested by `ele-props`. A million rows of 384 (768 MB) take about 15 MB of memory
and as long as the drive needs to read them. From the system's cache it is 0.06 s a question
on four cores of a cloud machine.

Most rows need not be read. The `Writer` puts a rough copy behind the rows, a quarter of their
size, and `open` loads it (`rough := false` leaves it on the disk, and then every row is read).
The copy of a row is `step · c` with 4 bits for each number of `c`, and beside it stands how
much it misses at most. That gives a score that the row cannot exceed: `Rough.upper_ge`, by
Cauchy and Schwarz's inequality, in whole numbers. The search reads the rows that could score
the most, and then only those that could still beat what it has. `runMemory_skipping` proves
that the answer is the one of `Vectors.nearest`. How the copy is made needs no proof, as
`Rough.of` checks each piece against its rows before the piece is used. The file is trusted
to hold what was written. Of 324,482 real passages this reads 14 rows for the best one, 173
for the best ten and 1,403 for the best hundred ([measurements](../lmproof-search/README.md#skipping-rows)).

Words and texts can stay on the disk too:

```lean
let w ← Keywords.OnDisk.Writer.new "words.ele"
let w ← w.add ["the", "cat", "sat"]             -- once for each document
let index ← w.finish
let hits ← index.search 100 ["cat"]             -- the list that `Keywords.search` would give
let text ← records.get hits.head!.id            -- `records : Records`, a file of byte strings
```

Documents are cut into parts of 65,536, each with its own table of words, and a part's scores
are added up in one array. So a search needs memory for a few parts, whatever the size of the
collection. BM25 adds floats, whose sum depends on the order. Both searches add in the same
order, so `runMemory_search` can prove that the lists are equal, not just close. The file
format uses Lean's own hash of strings. An index that a Lean with another hash made is refused,
and has to be made again. While an index is being written, memory holds the table of one part
and the number of documents for each word.

## Serving many texts from one memory

A language model that writes for many people at once keeps some memory for each text. Three
modules decide who gets it. They know nothing of models: a model is anything that can read
the next tokens of several texts in one pass, and copy a block.

| Module | What it does |
|---|---|
| `Ele.Prefix` | finds the stored blocks that a text begins with. How is an argument: whole blocks by their hash (`Rule.blocks`), or as far as the tokens agree (`Rule.tree`), or not at all (`Rule.off`) |
| `Ele.Blocks` | a fixed number of blocks. It counts who uses which, keeps those that a later text may want, and gives up the one unused for longest when it needs room |
| `Ele.Batching` | who runs. Requests join and leave at every step, long prompts are read in pieces beside the texts being written, a block is copied before it is written to if somebody else has it, and when no block is left the text that joined last is paused, to be read again later |

```lean
let cfg : Batching.Config τ L := { blocks := 256, slots := 8, chunk := 128, rule := .tree, order := .longestKnown }
let st ← submit cfg (.start cfg memory) { prompt, limit := 64, pick := fun _ answer => best answer }
let st := step cfg model st        -- one pass; requests may be submitted between steps
```

The state is plain data and `step` is a function, so a program can keep it in a `Var`, and the
proofs are about the code that runs.

**Proved**, for every model that satisfies `Model.Lawful`, every lookup and every order, whatever
requests come and when (`Ele.BatchingLaws`):

* **Each request gets what it would get alone** (`Reach.alone`), also if it was paused.
* **Every request is finished** (`Reach.all_done`), after at most as many steps as there
  are tokens to read, and exactly once.
* **No block is freed or written to while another text uses it.** This is what the first rests on:
  no block in use is ever free (`Reach.good`), and a block that a pass writes to is in one
  table, once, and not in the index (`fill_spec`, `Filled.fits`).

`Ele.BatchingExamples` runs all of it as it compiles, with a model whose memory is the tokens
themselves. [`lmproof-kv`](../lmproof-kv) runs a real model on it.

Two things to know. With `Order.longestKnown` a request with an unusual beginning can wait
behind others for as long as those keep coming; it is finished once they stop. And a request that
could not be finished even alone in the memory is refused when it is submitted.

## Running for real

`Runtime.run` runs a program on Lean's real tasks and performs each effect left
in the row with a real `IO` action, chosen per effect with `Exec`:

```lean
def manyIncrements (n : Nat) : Pending [Async, Var Nat] Nat := do
  for _ in List.range n do
    Async.fork (Var.update (· + 1))
  Async.awaitAll
  Var.get

def runIncrements (n : Nat) : IO (Option Nat) := do
  let counter ← IO.mkRef 0
  Runtime.run (Exec.cons (Var.io counter) Exec.nil) (manyIncrements n)   -- some 100
```

- **The same program runs on both runtimes.** `collectAll` and the other
  examples need no change; only the handlers differ, so a program can be
  tested on the pure scheduler, or against fake `IO` handlers, and run for
  real.
- **`Var` is an `IO.Ref`**, shared by all fibers, as state handled outside
  the scheduler is in the pure model. `Var.update` is one atomic operation:
  a `get` followed by a `set` is not, and on real threads it loses updates (a
  local run of 1000 fibers doing get-then-set counted 236).
- **Typed errors stay values.** `Abort` has no `IO` handler: handle it with
  `Abort.run` before running. `IO.Error`s (defects) stay exceptions.
- **Structured concurrency.** A fiber's task ends after the fibers it forked;
  `awaitAll` waits for the current fiber's children. Interrupting a fiber
  stops the operation it is blocked in, and its descendants.
- The model is total; the runtime shell has `partial` loops (`awaitTasks`,
  `Ctx.join`, and the fiber loop, whose finalizers may have finalizers), where `IO` makes
  them harmless.

`RuntimeExamples.lean` runs these on real tasks during the build, and
`#guard_msgs` checks the results, so CI tests the runtime too.

## Traces: tying real runs to the model (`Ele.Trace`)

The laws of the scheduler are about one fixed order of fibers. Threads run in
an order nobody chose, so those laws say nothing about a real run by
themselves. A trace closes part of that gap:

```lean
let (result, log) ← Runtime.runTraced ex program      -- run, and write down what each fiber did
Trace.linearize rules program log                     -- a trace that the model allows, or refused
Trace.replay rules program trace                      -- some state, or none if the model refuses it
```

`Trace.step` says what each event may do. It leaves open which fiber moves
next, and is strict about the rest: the operation must be the one the program
asked for, the answer must be possible, and whoever had to end first must have
ended. `Trace.Rules` gives the same for the other effects:

| Rule | A real handler must |
|---|---|
| `varRule`, `emitRule` | answer what the last change left; emit what the program did |
| `chanRule` | give a `recv` the oldest value not yet received; let a `send` in only if there is room |
| `clockRule` | never go back, and sleep at least as long as asked |
| `randomRule` | draw below the bound |
| `filesRule` | answer as the pure `Files.Memory.step`, up to the wording of system errors |
| `httpRule f` | give what a server that answers `r` with `f r` sends: the status, headers and whole body; whole lines, or all bytes in order; an error where the connection breaks |

Semaphores, rate limiters and retries are programs over these.

**Operations that overlap.** A `recv` or a write to a file takes time, and on
threads such operations overlap. The runtime writes down when each began and
when it was done, and holds no lock in between. `Ele.Linearize` then looks for a
moment for each, between its two marks, such that the model allows the whole:
Herlihy and Wing's linearizability. What it finds is proved to replay
(`linearize_replays`), so the laws below hold for it. A handler that is not
atomic, or a channel that loses a value when its reader is stopped, has no such
order and is refused.

`Ele.TraceLaws` proves laws of **every trace that replays**, for any program
and any schedule:

| Law | |
|---|---|
| `finalizers_once` | in a complete run, each fiber started as many finalizers as it registered, each one once |
| `finalizers_inside_out` | the finalizer of a body that is over starts when all that the fiber started has ended |
| `final_completes` | a finalizer is never cut short |
| `interrupt_quiet` | an interrupted fiber finishes at most the operation it was in |
| `joined_ended`, `ended_children`, `ended_silent` | when `join` returns, those fibers have ended; a fiber ends after all it started; then it does nothing more |
| `sleep_long` | a `sleep ms` between two readings of the clock takes at least `ms` |

| | |
|---|---|
| **Proved** | the laws above, for every trace that replays |
| **Proved** | the pure scheduler (`Async.run`) gives only such traces, for every program, so the laws hold for it (`Ele.TraceSched`) |
| **Proved** | every program on it comes to a stop, and no fiber starves (`Ele.Progress`) |
| **Proved** | both for the scheduler with channels too (`Chan.run`), and why each fiber waits when a run is stuck (`Ele.ChanSched`) |
| **Proved** | on every trace that replays, a semaphore of `k` permits has at most `k` fibers inside, and all `k` are free at the end (`Ele.Permits`) |
| **Proved** | on both schedulers, a timeout ends by its deadline (`Ele.Deadline`) |
| **Proved** | on every trace that replays, `collectAll` gives a result of each program, in order, or the failure of the first that failed, also nested, under timeouts and with permits (`Ele.Gather`) |
| **Tested** | that real runs replay: random programs on real threads, for every change and in the soak (`ele-props`) |
| **Tested** | the real `Chan`, `Files`, `Clock`, `Random`, `Var` and `Http` handlers against their rules, with semaphores, a rate limiter and retries on top; ten handlers broken on purpose must be caught |
| **Trusted** | the recorder; that `linearize` keeps each operation between its marks; `IO.Ref`, tasks and stop tokens |
| **Open** | that every run on threads replays, which Lean cannot see |

**The pure scheduler.** `traced_replays` says that `Async.run` is one of the
schedules the model allows: whatever the program, its trace replays, and when
the run comes to its end, so has the model's, with the same result. It holds
for any fuel, and however the other effects are performed, if that follows
their rules.

`traced_ends` says that some amount of fuel is enough for every program, and
`traced_result` that more changes nothing. So a run stops in one of three ways:
every fiber has ended; or every one that is left waits for another and none is
asleep (`pass_none`), as when two fibers `join` each other; or a typed failure
that no fiber caught ended the run. `turn` says that the
first fiber that can go on is next, after one step that passes over the blocked
ones before it. The proof counts the work left as a multiset of programs: a step replaces one
by smaller ones.

**`collectAll` over whole runs.** `EndsIn τ P E x` says how `x` may end: in a value
of which `P` holds, or in an `ε` failure of which `E` holds. There is a rule for each
way to build a program (`EndsIn.bind`, `EndsIn.tryCatch`, `EndsIn.timeout`,
`EndsIn.ensuring`, `EndsIn.withPermit` …), and the one for `collectAll` is its law:

```lean
theorem EndsIn.collectAll (hx : ∀ n (h : n < xs.length), EndsIn τ (P n) (E n) xs[n]) :
    EndsIn τ (fun vs => vs.length = xs.length ∧ ∀ n (h : n < vs.length), P n vs[n])
      (fun e => ∃ n, n < xs.length ∧ E n e ∧ ∀ m, m < n → ∃ v, P m v)
      (Async.collectAll ε xs)
```

`EndsIn.run` and `EndsIn.run_chan` carry it to the results of `Async.run` and
`Chan.run`. Since the rule asks the same of each `xs[n]` as it gives, calls nest: the
example `count_run` counts the leaves of a tree of any depth and width, whose leaves
share a semaphore. What a program must keep to: it does not interrupt a child of
`collectAll` by the child's id, nor touch the slots by itself; a fiber or finalizer
that it starts by itself handles its own `ε` failures; and all the calls in it share
one failure type and one result type. The time that `collectAll` takes is still only
tested.

**A gap in the theorems, now closed.** Until Dec 26 2026 the theorems about
whole runs (`traced_replays`, `chan_replays`, `timeout_by_deadline` …) asked for somebody
who answers every operation (`Answers`), also a typed failure, which has no answer. So
nobody could be an `Answers` for a row with `Abort` left in it, and for such programs
the theorems were true but said nothing. A failure may now go without an answer; the run
then stops as `failed`. Examples run such rows, so that the theorems are seen to apply.

Building the replay turned up these bugs, all fixed (Dec 23 2026):

- A timeout that hit while an inner finalizer was running started the outer
  one beside it, on the scheduler and on the runtime.
- A finalizer did not wait for the finalizers of fibers forked under it, and on
  the scheduler `join` returned before they were done.
- `join` returned at once for a fiber that had told its id to others before its
  parent had stored its task. This was never seen by chance, only with a delay
  put there on purpose.
- A write to the path `""`, the root itself, failed but left its temporary file
  beside the root, outside the jail. A write to any directory left one too, and
  `list` showed the temporary files of writes under way.
- The in-memory files allowed what a disk refuses, such as a write into a
  directory that does not exist. Ele's own example did that.
- An interruption that cut an HTTP transfer short was handed to the program as
  a transport error, so for a moment it looked like a failure of the network.
  Now the operation ends without an answer, as every other does.
- Two writes at once could share a temporary file, and one of them failed.
  Lean's `IO.rand` reads its generator and then writes it back, so two threads
  can draw the same number. `Random` now draws in one atomic step, and the
  file's name also has a counter in it.
- The pure `Http.runWith` turned a status such as 404 into an error for `send`,
  where the real handler returns the response.
- On the pure scheduler, a second interruption of a fiber whose finalizer was
  already running dropped that finalizer and what it had started. An
  interruption during a sleep still entered the `ensuring` after it, and one
  before two nested `ensuring`s entered only the first. The runtime did all three
  right. Preparing the proof brought these out; the scheduler now runs each
  finalizer in a fiber of its own, as the model does.

**What rules each of them out now.** A test finds a bug; a proof keeps its kind
from coming back, as far as Lean can see. What a disk, a thread or libcurl does
is outside Lean, and there the tests are all there is.

| Kind of bug | Proved | Only tested |
|---|---|---|
| a temporary file outside the jail | every path the handler uses is made from a `Place`, a list of plain names under the root; a temporary file has the directory of its file (`Place.beside_dir`, `Place.path_beside`) | where links lead, on a disk |
| two writes share a temporary file | the name gives back the process and the write's number (`tmpLabel_inj`) | that the counter's step is atomic |
| `join` returns too early | it goes on only past a fiber that is not entered (`Runtime.look_over`) | that a fiber is entered before it starts and leaves last |
| an interruption reported as a failure | `Interrupt.report_interrupted`, for every `Http` operation | that the transfer is cut |
| the pure handler differs from the real one | `Trace.served_follows` (`Http`) and `Trace.memory_follows` (`Files`): the pure handlers obey the rules | that the real ones do |
| finalizers beside each other, or before what they wait for | for every trace that replays (`finalizers_inside_out`, `ended_children`), and so for every run of the pure scheduler (`traced_replays`) | that real runs replay |
| a finalizer cut short, dropped or started twice | the same (`finalizers_once`, `final_completes`; `traced_finalizers_once` for the scheduler) | the same |

Writing the first row's proof turned up one more bug. A link out of the root, to
a directory with a link back in, passed the check, because where the path ends is
inside; so a `write` could replace a file outside. The directory is now checked
too.

## The TTS tool

`EleTts` voices a podcast script, built on Ele and EleAi's `Speech` layer
(below): Gemini TTS by default, or OpenAI-compatible speech or ElevenLabs.

    GEMINI_API_KEY=… lake exe ele-tts script.txt out.wav [Host=Kore,Guest=Puck]
    ELE_TTS_PROVIDER=openai OPENAI_API_KEY=… lake exe ele-tts script.txt out.wav [Host=coral,Guest=ash]
    ELE_TTS_PROVIDER=openai ELE_TTS_BASE_URL=http://localhost:8880/v1 ELE_TTS_MODEL=kokoro \
        lake exe ele-tts script.txt out.wav     # a local OpenAI-compatible server, no key

A script is `Speaker: text` lines (a line without a speaker continues the
previous turn). Lines starting with `===` are headings and are not spoken. A
script may start with a header, one line per field:

    Speakers: Mira (voice Sulafat), Arjun (voice Sadaltager)
    Style instructions: Mira is warm. Arjun is dry. Both speak slowly.

Voices given on the command line win over the header's; voice names are the
provider's (Gemini `Kore`, OpenAI `coral`, an ElevenLabs voice id). A script
may have any number of speakers: Gemini takes at most two per request, so a
chunk ends where a third speaker would join it, and each request configures
only its own chunk's speakers. OpenAI and ElevenLabs take one voice per
request, so each chunk is split further into runs of one speaker (`plan`). Every speaker keeps one voice, so the joined audio sounds
like one conversation. The podcast scripts live in
[`src/main/podcasts`](../../podcasts/), one folder per podcast:
`podcasts/pingala/pingala.txt` (Piṅgala, two speakers) and
`podcasts/no-magic/no-magic.txt` (No Magic, a four-way talk show) are examples.

`ELE_TTS_PROVIDER` picks the provider (`gemini`, `openai`, `elevenlabs`);
its key is `GEMINI_API_KEY`, `OPENAI_API_KEY` or `ELEVENLABS_API_KEY`, from
the environment or `~/.config/<provider>/key`. `ELE_TTS_MODEL` picks the
model (Gemini's default `gemini-3.8-flash-tts`, or
`gemini-3.8-flash-lite-tts`; OpenAI `gpt-4o-mini-tts`; ElevenLabs
`eleven_multilingual_v2`); quotas are per model. The chunks are shared among `ELE_TTS_RPM` lanes, and
every request, retries included, is first counted by the `Usage` effect
(`EleTts/Usage.lean`) against the model's limits: per minute (`ELE_TTS_RPM`,
default 10, Gemini's Tier 1 limit for `gemini-3.8-flash-tts`), per hour
(`ELE_TTS_RPH`) and per Pacific day (`ELE_TTS_RPD`, or the size Google
states in a daily 429, remembered). Minutes and hours are sliding windows,
checked by simulation to never hold more than the limit. The counts live in
`~/.cache/ele-tts/<model>.requests` (`ELE_TTS_STATE`), so they carry over
between runs and scripts; a run prints how many requests are left, and stops
before sending when the day's count is used up. A rate limit
(429) is retried after the wait the provider asks for (Gemini's
`retryDelay`, a `Retry-After` header) or a minute, whichever is longer;
transport errors (DNS, say) and server errors back off from about 2 s up to a
minute, with a fifth of jitter either way so that lanes do not come back
together. The loop is Ele's `Retry`, so a chunk is sent at most `retries + 1`
times (`retry_attempts`). A rate limit that asks for longer than `ELE_TTS_MAX_WAIT` seconds
(default 300), as Gemini does once an hourly or daily quota is used up, is not
waited out: the run stops with `TtsError.quota`, says which quota ran out, how
many chunks are saved and the clock time to run again. Each finished chunk is
saved at once under `out.wav.chunks/`, so a run that stops part way resumes
when the same command is run again. Each speaker's style is
the sentences that start with their name plus the shared ones; Gemini gets it
as `speech_metadata.style` with every turn, OpenAI as `instructions`
(ElevenLabs has no such field). The tool chunks the script, synthesizes the chunks in parallel
fibers with `collectAll`, retries rate limits and server errors with
exponential backoff, and joins the audio, in order, into one WAV file.

- **Layered like a Kyo or ZIO service.** The program says only what it needs,
  in its own terms: EleAi's `Speech`, turning a chunk of turns into audio.

  ```lean
  def synthesize (opts : Options) (script : String) :
      Pending [Async, Speech, Cache, Slots (…), Abort TtsError, Clock, Random, Console] ByteArray
  ```

  `Speech.viaMetered cfg` interprets `Speech` in terms of `Http` for any
  provider: one request per chunk, counted by `Usage` against the model's
  quotas, with retries, and `HttpError` turned into `TtsError` there, once.
  The program never sees HTTP, providers or API keys.
- **Tested at each layer, with no network.** `Tests.lean` runs the program
  against a fake `Speech` (chunking, parallel synthesis, joining, a failing
  chunk), and the metered handler against a fake `Http` (Gemini's and
  OpenAI's request formats, a 400 not retried, a 429 retried then raised, a
  quota that stops the run, a response without audio, two speakers refused
  by a one-voice provider). `Main.lean` runs the same program for real.
- **Typed errors throughout:** `TtsError` is EleAi's `SpeechError`: `input`
  (a script with no turns), `unsupported`, `http` (wrapping `HttpError`),
  `badResponse`, `quota` or `limit`.
- **`Http`** is a general effect: `Http.io` performs requests with libcurl
  in process (so API keys never reach a command line or a file);
  `Http.runWith f` answers them with a pure function.
- **Proved:** chunking keeps every turn exactly once, in order, with no empty
  chunk and no chunk with more than two speakers; for one-voice providers,
  the plan keeps every turn once, in order, with one speaker per request; the WAV header is 44 bytes; a WAV file is header plus audio; joining
  chunks adds exactly the gaps between them.

## Streaming HTTP

`Http` sends a request and returns the response, or opens it as a stream:
`openStream` waits for the status and headers, `next` reads one line of the
body as it arrives, and `close` ends the stream early. `Http.foldLines` and
`Http.foldSse` wrap the three, and `Ele.Sse` parses Server-Sent Events one
line at a time, which is how LLM token streams and MCP's HTTP transport
arrive. Every loop has fuel, so the model stays total.

```lean
def fetch (url : String) : Pending [Http, Abort HttpError] String := do
  let r ← Http.request { url, timeoutMs := some 5000 }
  pure r.body

def countLines (url : String) : Pending [Http] (Except HttpError Nat) :=
  Http.foldLines { url } 0 fun n _ => pure (.yield (n + 1))       -- or .done, to stop early
```

`read` is the raw form of `next`: the next chunk of the body as bytes, in
whatever pieces the network delivered it, for bodies that are not lines
(`Http.foldChunks`).

### The native transport

The real handler no longer runs the `curl` command. Lean's `Std` has an HTTP
server but no HTTP client and no TLS, so `c/ele_curl.c` binds libcurl
directly, about 300 lines of C over libcurl's multi interface, and
`Ele.Curl` declares it to Lean. Two choices keep it small and portable:

- **libcurl is loaded at run time** (`dlopen`), so building Ele needs no
  curl headers and no link flags, and the Lean toolchain's linker never meets
  the system's libcurl. `ELE_LIBCURL` names a library to use instead.
- **A transfer is driven only when it is read.** `Curl.read` runs libcurl
  until a chunk has arrived and hands it over; nothing runs in the
  background, so a stream nobody reads is not read from the network either.

Lines are cut from chunks in Lean by `Lines.Decoder`: it splits at
line-feed bytes and only then decodes UTF-8, so a line, a CRLF or a
three-byte Kannada character cut across chunks comes out whole. Its byte
model has two proofs: feeding a body in any chunks gives the same state as
feeding it at once (`feed_chunks`), and nothing is lost (`feed_lossless`);
`#guard`s check the decoder against the model for every chunk size up to 12.

The `curl` command stays as a fallback transport (`Http.cli`): Ele uses it
where libcurl cannot be loaded (with a warning), or when `ELE_HTTP=cli`
asks. Both are `Http.Transport`s under the same `Http.io`, so programs do
not change.

Building Ele now needs a C compiler (`cc`): Xcode's command-line tools on
macOS, gcc or clang on Linux. The Lean toolchain's own clang ships no libc
headers, so Lake compiles `c/ele_curl.c` with `cc` (see `lakefile.lean`,
which replaces `lakefile.toml` because TOML cannot describe a C target).

### Streaming extensions (`Ele.HttpStream`)

| | |
|---|---|
| `Http.foldChunks`, `Http.emitChunks` | raw bytes as they arrive |
| `Http.foldNdjson`, `Http.emitNdjson` | one JSON value per line (Ollama, log exports) |
| `Http.emitLines`, `Http.emitSse` | lines and Server-Sent Events as `Emit` streams |
| `Http.Paged`, `Http.foldPaged`, `Http.emitPaged` | paged JSON APIs: items stream across pages, and the next page is requested only when the consumer wants more |
| `Http.query`, `Http.form`, `Http.basicAuth` | query strings, form bodies, Basic credentials |

The `emit…` forms make a body a stream in Kyo's `Emit` style: the consumer is
a handler (`Emit.runForeach` to act on each value as it arrives, `Emit.run`
to collect them in a test), and the producer does not know which.

## YouTube and Spotify (`EleMedia`)

The exercise for the streaming layer: two real APIs, both paged.

- **YouTube Data API v3** (`EleMedia.YouTube`): a channel by handle, then
  its uploads playlist page by page (50 a page, `nextPageToken`), or a
  search. The API key goes in the `X-Goog-Api-Key` header, not the URL.
- **Spotify Web API** (`EleMedia.Spotify`): a client-credentials token
  (form POST with Basic credentials), an episode and its show, and the
  show's episodes page by page (`next` URLs). These endpoints survived
  Spotify's February 2026 cuts; a Personal-tier app's owner needs Premium.

```
lake exe ele-media fetch --trace URL           # the body chunk by chunk, sizes and times on stderr
lake exe ele-media sse URL | ndjson URL
YOUTUBE_API_KEY=… lake exe ele-media youtube uploads @handle 20
YOUTUBE_API_KEY=… lake exe ele-media youtube search "D. N. Shankara Bhat" 10
SPOTIFY_CLIENT_ID=… SPOTIFY_CLIENT_SECRET=… lake exe ele-media spotify episode https://open.spotify.com/episode/…
SPOTIFY_CLIENT_ID=… SPOTIFY_CLIENT_SECRET=… lake exe ele-media spotify show SHOW_ID 20
```

`EleMedia/Tests.lean` checks both clients against canned pages with no
network: what each request sends (headers, query, form body), that items
stream across pages, and that stopping early fetches no further page. In CI,
`EleMedia/fake-media.js` serves the same APIs and a deliberately cut event
stream, and `ele-media` runs against it over the native transport.

## AI, tools and MCP (`EleAi`)

`EleAi` is the base for ele-λ, λ-RLM on Ele: the parts of kyo-ai that agents need,
with Kyo's traditional interop (databases, filesystems, protobufs) left for
when a production stack is the goal.

```lean
structure Finding where
  /-- Whether this text contains the answer. -/
  found  : Bool
  answer : String
  deriving ToJson, FromJson, JsonSchema

def add : Tool Row := Tool.make "add" "Add two integers." fun (x : AddArgs) => pure (x.a + x.b)

def find : Pending [LLM, Conversation, Abort AiError] Finding :=
  AI.genFor Finding "Is 7319-ALPHA in this log?" [add]
```

| Piece | What it is | kyo-ai |
|---|---|---|
| `LLM` | the one neural operation: a conversation and tools in, text and tool calls out | the provider's `completion` |
| `Conversation` | `Var Context`, the conversation as state in the row | `AI` = `Var[Context] & Async` |
| `AI.gen α`, `AI.genFor α` | a typed answer, through a `result` tool whose schema is `α`'s | `AI.gen[A]` and its result tool |
| `AI.chat`, `AI.ask` | talk until the model answers in text, running the tools it calls | |
| `AI.fresh`, `AI.forget` | run on an empty conversation, or discard what a call adds | `AI.fresh`, `AI.forget` |
| `Tool es` | a typed function the model can call, running in the program's own row | `Tool.init` |
| `deriving JsonSchema` | JSON Schema from a structure or enumeration; doc comments become descriptions | ZIO Schema and `@doc` |

- **Providers are handlers.** `LLM.via p cfg` sends completions through
  `Http` in one of three wire formats: OpenAI-compatible chat completions
  (OpenAI, and llama-server for local Liquid models, Ollama, vLLM, LM
  Studio, OpenRouter), Anthropic messages, and Gemini `generateContent`
  (Gemini's thought signatures are sent back with tool calls). Transient
  failures are retried with backoff, a stream only while none of its text has
  been shown. With `stream := true` the answer is read
  as events and each piece of text goes to `onDelta` as it arrives; the
  program gets the same completion either way.
- **Tests replay a model.** `LLM.replay replies` answers with fixed
  completions and records every request, so a test checks what the program
  sent as well as what it did. The number of requests is the number of
  neural calls, which is what λ-RLM's bounds count.
- **Bounded loops.** The tool loop is structurally recursive on
  `maxIterations` (8 by default). A model that never answers ends in
  `AiError.noResult`, not in a hang. The `IO` shells (`serveStdio`, the stdio
  connection's read loop, `Http`'s header reader) are `partial`, as the
  runtime's `awaitTasks` is.
- **Typed errors.** `AiError` is `http`, `badResponse`, `noResult` or
  `tool`. A tool's own failure, and arguments that do not decode, go back to
  the model as tool errors, so it can try again.

**Doc comments and `deriving`.** Lean attaches a type's and its
constructors' doc comments after it runs `deriving` handlers, so an inline
`deriving JsonSchema` sees only the fields' doc comments. For an
enumeration whose constructor docs should reach the model, write
`deriving instance JsonSchema for T` after the type.

### Speech (`EleAi.Speech`)

`Speech` is EleAi's second neural operation, beside `LLM`: a few turns of
dialogue in, audio out.

```lean
structure Speech.Request where
  turns  : List Speech.Turn            -- `Speaker: text`, in order
  voices : List (String × String) := [] -- a provider voice per speaker
  styles : List (String × String) := [] -- how each should sound; never spoken

def greet : Pending [Speech, Abort SpeechError] Speech.Audio :=
  Speech.speak { turns := [⟨"Host", "Welcome to Read the Verse."⟩], voices := [("Host", "Kore")] }
```

- **Providers are handlers**, as for `LLM`. A `SpeechProvider` is pure
  functions (`EleAi.SpeechProviders`): Gemini `generateContent` with audio
  output (two speakers per request, styles as speech metadata),
  OpenAI-compatible `/audio/speech` (one voice, styles as `instructions`;
  local servers such as Kokoro-FastAPI or LocalAI with another base URL),
  and ElevenLabs (one voice). All give 16-bit mono PCM at 24 kHz.
  `Speech.via p cfg` sends requests through `Http`, reads the answer as
  bytes (OpenAI and ElevenLabs answer with raw audio, which is not text),
  and retries transient failures with backoff, taking a wait the provider
  names (Gemini's `retryDelay`, `Retry-After`) when it is longer.
- **Speakers per request** differ by provider (`maxSpeakers`). `Speech.via`
  refuses a request with more, before anything is sent
  (`SpeechError.unsupported`), and EleTts's `plan` splits scripts so every
  request fits, with that proved.
- **Tests answer it purely.** `Speech.runWith f` and `Speech.record f`;
  `SpeechTests.lean` checks the three request formats, reading answers,
  and the handler's retries against a fake `Http`.
- **EleTts is built on it.** The podcast program (chunks, lanes, cache, WAV)
  speaks through `Speech`, and its handler adds what long jobs need on top:
  request counting against quotas, and stopping on a long quota wait.

`lake exe ele-ai say [--provider gemini|openai|elevenlabs] [--voice V] OUT.wav TEXT`
speaks one passage through `Speech.via`.

Not done yet: speech to text (Gemini and OpenAI both transcribe; OpenAI's
API needs multipart uploads, which `Http` does not send yet), streaming
audio, and a live run against OpenAI or ElevenLabs (checked so far against a
local fake server over the native transport, raw PCM bytes intact).

### Looking something up (`EleAi.Lookup`)

`Lookup.answer rule search question` answers from the best passage that a search finds, and
says where the answer is from, or that nothing fits:

```lean
match (← Lookup.answer { least := 4000000 } search "Who wrote the commentary?").reply with
| .cited c => Console.println s!"{c.answer}  “{c.quote}”  ({c.hit.passage.source})"
| .memory a => Console.println s!"{a}  (no source)"   -- only with `memory := true`
| .nothing => Console.println "nothing found answers this"
```

The model only reads. Whether there is something to read is up to the search's score, and
whether the answer comes from the passage is up to the words they share, because small
models judge both badly ([`lmproof-search`](../lmproof-search) has the measurements). A
citation carries its proofs: the passage is one that the search found, it scored `least` or
more, and the quote stands in it letter for letter. The model is asked once at most, or
twice with `memory` (`answer_calls`), and not at all when nothing scores high enough and
`memory` is off (`answer_nothing`). That the passage is true, or that the sentence supports
the answer, is not proved.

### MCP

`Mcp.Server.handle info tools` answers one JSON-RPC message, so any list of
Ele tools is an MCP server; `serveStdio` runs it on standard input and
output. On the client side, `Mcp.connect` opens a session, `Mcp.listTools`
and `Mcp.callTool` use it, and `Mcp.tools` turns a server's tools into Ele
tools for `AI.chat` and `AI.gen`.

The client speaks through the `McpRpc` effect, whose handlers are the
transports: `McpRpc.io` (servers as subprocesses, stdio),
`McpRpc.viaHttp` (Streamable HTTP over the `Http` effect, reading either a
JSON response or an event stream), and `McpRpc.loopback` (an in-process
server, for tests).

MCP changed shape in revision 2026-07-28: no `initialize` handshake, the
version and client info on every request in `_meta`, `server/discover`,
`resultType` on results, and no sessions. Both ends handle both eras. The
server answers modern requests statelessly and `initialize` the old way. The
client probes with `server/discover` and falls back to `initialize` (keeping
the HTTP session id) when the answer is not a modern one, as the
specification's compatibility rules say.

Checked for real: Ele's client against Ele's server over stdio (CI runs
this), the official TypeScript SDK client against Ele's server, and Ele's
client against the reference `server-everything` over stdio and over
Streamable HTTP (both legacy, so the fallback works).

Not done yet: `x-mcp-header` parameter headers, multi-round-trip requests
(`input_required`), resources and prompts, and subscriptions.

### `ele-ai`

    lake exe ele-ai ask [--provider anthropic|openai|gemini|local] [--model M] [--stream] \
        [--mcp NAME -- CMD ARGS… ;]… PROMPT
    lake exe ele-ai mcp-serve
    lake exe ele-ai mcp-tools [--call TOOL JSON] -- CMD ARGS…
    lake exe ele-ai mcp-tools [--call TOOL JSON] --url URL
    lake exe ele-ai say [--provider gemini|openai|elevenlabs] [--voice V] [--model M] OUT.wav TEXT

`ask` picks a provider from `ANTHROPIC_API_KEY`, `OPENAI_API_KEY` or
`GEMINI_API_KEY`, else a local OpenAI-compatible server at
`ELE_AI_BASE_URL` (default `http://localhost:8080/v1`, llama-server's), and
gives the model the tools of every `--mcp` server. `mcp-serve` serves example
tools (Piṅgala's count of metres, a word count, addition); to use them from
Claude Code, run `claude mcp add ele -- lake exe ele-ai mcp-serve` in this
directory.

## ele-λ: λ-RLM (`EleRlm`)

ele-λ is a rewrite of λ-RLM in Lean on Ele, seeded from
[kyo-lambda-rlm](https://github.com/vwulf/kyo-lambda-rlm), the Kyo
reproduction of λ-RLM (Roy et al., *The Y-Combinator for LLMs*,
[arXiv:2603.20105](https://arxiv.org/abs/2603.20105)): answer a question
about a text longer than the model's window by a fixed recursion, splitting
until each piece fits, asking the model only at the leaves and the root, and
combining the answers symbolically.

| Layer | kyo-lambda-rlm | `EleRlm` |
|---|---|---|
| Combinators (SPLIT, PEEK, CONCAT, CROSS, REDUCE) | pure Scala | pure Lean, `Combinators`; SPLIT's laws proved in `Plan` |
| Planner (k, τ, d) | `PlanParams` | the same, with `d` the least depth with `n ≤ τ·kᵈ` |
| Recursion | named recursion, argued to terminate | the tree `build` and the executor `phi`, both well-founded, so Lean checks termination |
| Call count `N(n) = kᵈ + 1` (Theorem 1) | a formula, tested | `leaves_le`: at most `kᵈ` leaves, proved; counted on runs by `LLM.record` |
| Neural calls | `< LLM`, fresh `AI` per call | `subM`/`subText`, each on its own conversation (`AI.run`) |
| MAP in parallel | a fiber per piece, nested | every leaf at once in one `collectAll`, then the tree put back together by levels |
| Task detection | `Decider.choose`, Jev optional (`RLM_DECIDER`) | one typed call with the same state and option descriptions, or TypeSafe's Jev with `RLM_DECIDER=jev` (`EleRlm.Jev`, the same request kyo-ai's `Decider` sends) |

**Proved** (`EleRlm/Plan.lean`): SPLIT's pieces concatenate back to the text
and number at most `k`; each is strictly shorter, so the recursion
terminates; the tree's leaves read the text exactly once, in order, each
within `τ`; and there are at most `kᵈ` of them.

**Ported from the live runs**: a Search leaf answers with a `found` flag and
contributes nothing when it is false, so long non-answers cannot beat the
real one (kyo-lambda-rlm issue #2); every call that reads combined partial
results is told so, or the model rejects a bare answer for "not mentioning"
the question (issue #1); and Liquid's LFM2.5 settings (32K window, 512-token
ceiling, temperature 0.3). That issue on Liquid, prose instead of a forced
tool call, is avoided where it can be: only typed calls force a tool here,
so leaves, synthesis and a text root are plain completions.

`EleRlm/Tests.lean` ports kyo-lambda-rlm's tests and runs the demo against
fake models that answer by what they are asked: the needle is found with
1 + 4 + 1 calls, sequentially and in parallel fibers, each on a fresh
conversation; a summary makes one synthesis call per fitting node; a pairwise
task reads the CROSS of the leaves' labels; a model that never answers gives
a typed failure; a model that cannot call tools still runs a task that needs
no typed answer.

    lake exe ele-rlm [QUESTION]

hides a fact in a ~97,000-character log and finds it, with the provider
chosen as for `ele-ai`, or `RLM_PROVIDER=liquid` for a local LFM2.5. It takes
kyo-lambda-rlm's demo knobs: `RLM_WINDOW`, `RLM_LINES`, `RLM_QUESTION`,
`RLM_DEBUG`, `RLM_DECIDER` (`inherit`, `completion`, `jev`, `jev-preview`) and
`RLM_PROVIDER`, plus `RLM_TASK` to skip detection. API keys can live in
`~/.config/<name>/key` (`gemini`, `anthropic`, `openai`, `typesafe`, `youtube`;
`spotify/client_id` and `client_secret`), as kyo-lambda-rlm's scripts keep
the TypeSafe key; the environment wins over the files. CI runs
it against `EleRlm/fake-model.js`, a fake OpenAI-compatible model, and checks
that the four leaves were in flight at once.

## Laws proved so far

| Module | Law |
|---|---|
| Core | `bind_pure`, `bind_assoc`, `LawfulMonad` instance; `Pending.All P x` (every branch ends in `P`) and `All.bind` |
| Row | `Remove.view_inj`: raising and handling an effect agree; `handle_send_bind`, `handleS_send_bind`: handling a sent operation gives the handler; `handle_bind`: fusion; `handle_bind_ret`: handlers that pass their continuation along commute with `bind` |
| Abort | for any row with `Abort ε`: `fail e >>= k = fail e`; `run ε (fail e >>= k) = pure (.error e)`; `run ε (pure a) = pure (.ok a)`; `recover h (fail e) = h e`; `tryCatch (fail e) h = h e`; `tryCatch (pure a) h = pure a`; `mapError f (fail e) = fail (f e)` |
| Env | for any row with `Env ρ`: `run r (get >>= f) = run r (f r)`; `run r (x >>= f) = run r x >>= (run r ∘ f)` |
| Emit | for any row with `Emit ω`: `runFrom acc (emit w *> k ()) = runFrom (w :: acc) (k ())`; `runForeach f (emit w *> k ()) = f w *> runForeach f (k ())` |
| Resource | for any row with `Abort ε`: `ensuring ε fin (pure a) = fin *> pure a`; `ensuring ε fin (fail e >>= k) = fin *> fail e`; a resource is released after a failing use and the failure raised again; a failed acquire releases nothing |
| Scope | for a block in `Scope fs :: Abort ε :: fs`: a finalizer runs after success; a finalizer registered before a failure still runs and the failure is reported; finalizers run newest first; `run_ensureAll_pure`, `run_ensureAll_fail`: any number of finalizers each run exactly once, in reverse order of registration, on success and on failure |
| Async | for any row with `Async`: out of fuel there is no result; a finished main fiber gives its result; with no other fiber, `yield` and `awaitAll` only cost a step, and `run_sleep_bind`: a sleep moves the clock by exactly its length; `interrupt_stops`: after an `interrupt`, each of those fibers and their descendants is stopped, or is a finalizer; `stopped_over`: the body of a stopped fiber is over, unless a `guard` comes next; `stopped_ensuring`: a fiber stopped when it is about to run `ensuring fin x` still registers `fin`; `nested_collect` (Examples): a `collectAll` of `collectAll`s gives every result and leaves no slot behind |
| EleTts | `chunk_flatten`: chunking keeps every turn exactly once, in order; `chunk_ne_nil`: no chunk is empty; `chunk_atMostTwo`: no chunk has more than two speakers; `plan_flatten`, `plan_ne_nil`: the plan for any provider keeps every turn once, in order, with no empty request; `plan_atMostTwo`, `plan_one`: each request has at most two speakers for Gemini, one for one-voice providers; `header_length`: the WAV header is 44 bytes; `wav_size`: a WAV file is header plus audio; `join_size`: joining adds exactly the gaps |
| Chan | waiting on a channel no one sends to ends the run without a result; a value sent and then received by the same fiber comes back; `run_bounded_full`: a second send to a full channel of capacity 1, with no receiver, never returns |
| Faults | `faulty_none_send`: with no faults configured, a request reaches the real handler unchanged |
| Config | `runWith_get_bind`: a `get` is answered from the list; `Layer.provide_fail`: a layer that fails to build never runs the program |
| Sse | a comment line leaves the event being read as it was (`feed_comment`) |
| EleRlm | `flatten_split`, `length_split_le`, `length_lt_of_mem_split`: SPLIT keeps the text, makes at most `k` pieces, each shorter; `flatten_leaves`: the leaves read the text once, in order; `length_le_of_mem_leaves`: each fits `τ`; `leaves_le`: at most `kᵈ` leaves for the planned depth `d` (Theorem 1) |
| Clock | `runTest_sleep`: a sleep moves the virtual clock by exactly its length; `runTest_timed_sleep`: `timed` measures it exactly; `timeout_by_deadline`: under the virtual clock, `timeout ms x` ends by `t + ms` on every branch, whatever `x` does |
| Timeout (examples, by evaluation) | `in_time`, `at_deadline`, `too_late`, `fails_too_late`: work under a limit; `cleaned_after_timeout`, `cleaned_after_success`, `cleaned_after_failure`: a finalizer runs once each way; `cleaned_in_turn`, `cleaned_across_fibers`: finalizers wait for those inside them; `interrupted_twice`: a second interruption leaves a running finalizer alone |
| Trace | for every trace that replays, whatever the schedule: `finalizers_once`, `finalizers_inside_out`, `final_completes`, `interrupt_quiet`, `joined_ended`, `ended_children`, `ended_silent`, `sleep_long` (see Traces); `linearize_replays`: what the search finds is such a trace |
| Scheduler, over whole runs | `traced_replays`: every run of `Async.run` is such a trace; `traced_finalizers_once`; `traced_ends`, `traced_result`: some fuel is enough, and more changes nothing; `turn`, `pass_none`: no fiber starves |
| Semaphore, over whole runs | `permits_kept`: the free permits and those held add up to `k` at every moment of every trace; `permits_bound`: so at most `k` fibers are inside; `permits_back`: when all have ended, all `k` are free. The program uses the semaphore only through `withPermit` (`Keeps`), and makes it first |
| `collectAll`, over whole runs | `EndsIn.collectAll`: as many values as programs, each one its program's, in order, or the failure of the first that failed; `EndsIn.replayed`, `EndsIn.run`, `EndsIn.run_chan`: for every trace that replays, and for both schedulers; `EndsIn.timeout`: a timeout gives a value of its program, or nothing |
| Timeout, over whole runs | `timeout_by_deadline`, `timeout_by_deadline_chan`: for every `Stoppable x`, at most `ms` milliseconds pass until `Async.timeout ε ms x` returns |
| Retry | `retry_attempts`: `retry` never asks for an attempt numbered above the schedule's limit, so it makes at most `limit + 1`; `retry_stop`: a permanent failure is not retried; `both_assoc`, `either_assoc`, `both_comm`: schedule composition |
| Abort (fallbacks) | `orElse ε (fail e) y = y`; `orElse ε (pure a) y = pure a`; `fold f g (fail e) = pure (f e)`; `fold f g (pure a) = pure (g a)` |
| Random | `nat_lt`: a seeded draw is below its bound |
| Meter | `admits_spaced`: GCRA starts requests `n` apart at least `n · interval − tolerance` ms apart; `admitsFrom_lower`: none starts before the schedule allows |
| Files | `normalize_safe`: a normalized path has only plain segments, so it stays under the root; `runMemory_write_read`: a read after a write that worked gives what was written; `step_write_outside`: a path that leaves the root is refused and nothing changes; `Place.beside_dir`, `Place.path_beside`: a temporary file is inside the root; `tmpLabel_inj`: no two share a name |
| Perms, Sandbox, Sealed | `Pending.uses_le`, `uses_offline`, `uses_no_files`, `uses_named`, `uses_reach`, `uses_serves`, `uses_secrets`: a program uses no more than its row says, down to the names of its datasets, services and secrets; `offline`, `no_files`, `no_data`, `read_only`: nor is its container told to give more; `options_known`, `argv_split`, `fields_render`: nothing else gets into the options; `tryRun_refused`: a job that asks for too much is not run |
| Keep, Cluster | `never_below`, `never_above`, `settles`, `settled`, `settled_plan`; `keep_safe`, `keep_settles`: the same of the program, against every schedule of failures; `App.offline`, `App.no_rights`: a pod with no network in its row has it cut first, and cannot undo that; `App.shows_only`, `App.claims_only`, `Sealed.app_shows`, `Sealed.app_claims`: a pod shows the datasets its row names, and nothing else; `App.gated`, `Gate.leaves`, `Gate.starts`, `Gate.enters`, `Sealed.app_reaches`, `Sealed.app_quiet`: by its rules a connection that a pod starts goes to a service that the row names, and only answers from the ports it serves on leave besides; `Sealed.app_serves`: it is no service that its row does not name; `Service.aim_there`: a request goes to the named service, whatever URL the program gives; `App.holds_only`, `Sealed.app_holds`: a pod asks for the secrets its row names, and no others; `Secret.wrong_none`: if the look at what is there finds nothing wrong, they are the ones asked for |
| Dataset, Places | `wrong_none`, `wrong_none_all`: if the look at what is mounted finds nothing wrong, every dataset is there, and all that is there is read only and was asked for; `missing_none`: a program starts only if each name has a place |
| RandomAccess | `slice_splice`, `runMemory_write_read`: a read after a write gives what was written; `slice_splice_apart`: a write leaves the rest as it was |
| Cache | `find?_holds`, `insert_holds`: if what goes in is right for its key, so is what is found; `insert_size`: never more than `cap`; `insert_finds`: what was just put in is there; `evict_least`: the one least worth keeping goes; `run_get_hit`: a hit loads nothing |
| Nearest | `search_best`: `search` returns the `k` best; `best_unique`: there is one right answer |
| OnDisk | `runMemory_nearest`: searching the file in parts gives the answer of `nearest`; `Nearest.merge_scan`: searching in two parts and merging is searching once; `runMemory_skipping`: so does the search that skips rows by a rough copy |
| Rough | `upper_ge`: no row scores more than its copy says; `of_holds`: a copy that `of` made may be trusted |
| Records | `runMemory_get`: what is read is what was written |
| Journal | `entries_whole`: what was added is read back; `entries_cut`, `open_after_crash`: an entry that was cut short anywhere is as if it had never been begun, and the others are all there |
| Keywords | `search_best`; `runMemory_search`: the search in the file gives the list of the search in memory |
| Vectors | `dot_exact`, `nearest_best`: the rows returned have the largest exact dot products; `at_pushRow`: a new row is read back and the others stay; `decode_encode`: the file gives the table back |
| Lookup | `Cite`: a citation's passage was found, scored enough, shares half of the answer's new words, and holds the quote; `flatten_sentences`; `answer_calls`: at most one model call, two with `memory`; `answer_nothing` |
| Ahead | `push_size`: at most `cap` results are kept; `Fetch.run_hint`: a hint changes nothing |
| Prefix, Blocks | `find_spec`, `add_spec`: if every block put in is right for its text, so is every block found, and no hash is trusted; `Owns`: a block in use is never free, each is counted as often as it is used, and with nothing in use all can be had (`Owns.idle_le`) |
| Batching | `Reach.alone`: each request gets what it would get alone; `Reach.all_done`: all are finished, once each; `fill_spec`: a block written to is in one table only |
| Var | for any row with `Var σ`: `run s (set t *> get >>= k) = run t (k t)`; `run s (set t *> set u *> k ()) = run u (k ())`; `run s (update f *> k ()) = run (f s) (k ())` |

## Roadmap

1. **Core** (this): `Pending`, `Abort`, `Env`, `Var`, laws. Done.
2. **Handle anywhere and typed errors**: `Remove`, `Pending.handle` and
   `handleS`, the typed-error API on `Abort`, and `Env` and `Var` on the same
   footing. Done.
3. **Emit and Resource**: streaming output, and `acquireRelease` with
   "released even on failure" as a theorem, and `Scope` for finalizers
   registered anywhere in a block. Done.
4. **Fibers**: an `Async` effect (`fork`, `yield`, `awaitAll`, `done`).
   - A *pure* round-robin scheduler as a handler, keeping a queue of
     suspended continuations. Deterministic, so interleavings can be tested
     and simple properties proved. Done.
   - `collectAll`: parallel results in order, with typed errors carried
     back to the caller. Done.
   - An `IO` runner on Lean's real tasks (`Runtime.run`), with `Exec`
     choosing a real handler per effect. Done.
   - Channels between fibers: `Chan.run` in the pure model, `Std.Channel`
     on the runtime. Done.
   - Later, if blocking fibers become costly:
     suspended fibers as continuations registered on `IO.Promise`s (via
     `Std.Async`) instead of one task each, which is how Kyo's and ZIO's
     fibers work.
5. **HTTP client** on top (streaming since `EleAi`), then the Gemini TTS tool with its chunking and
   WAV invariants proved. Done: `Ele.Http` and `EleTts`.
6. **Run the TTS tool against Gemini with a real key**, and adjust the model
   name or audio format if the API asks.
7. **End target: ele-λ, [kyo-lambda-rlm](https://github.com/vwulf/kyo-lambda-rlm)
   rewritten on Ele.** The λ-RLM reproduction is about 920 lines of Scala on Kyo: pure
   combinators (`Split`, `Map`, `Filter`, `Reduce`), a planner, a recursive
   executor, and LLM calls as the only neural leaf. Done: `Async`,
   `Console`, typed errors, and `EleAi`: the `LLM` effect over `Http`
   (OpenAI-compatible endpoints for local Liquid models, Anthropic and
   Gemini, with streaming), typed answers from derived JSON schemas, tools,
   and MCP both ways. What remains:
   - small `Log` and `Clock` effects (done: `Ele.Clock`, `Ele.Log`, with
     `Retry` and `Random`);
   - a proof that `phi` makes exactly the calls the tree predicts. Done for
     the tree walk at its call sites (`EleRlm.Calls`): run with a recorder,
     the walk reads chunks 1 … n once each, in order, synthesises only at the
     tree's nodes with the scopes `Coverage` proves, and makes at most
     leaves + inner nodes calls. Still open: from call sites down to `LLM`
     operations (a typed call may take several completions), and parallel
     `par` (same calls, another order);
   - runs against more real models (Gemini done), and Jev for task detection (done: `RLM_DECIDER=jev`).

   Done: the combinators, planner and executor (`EleRlm`), with the
   executor's termination checked by the compiler rather than argued, and the
   paper's bound on the leaves proved.
8. **Performance**, behind `@[implemented_by]`, only once the above works.

### TBD

- **More about schedules**: `collectAll` with slots of several types in one
  program, how long it takes, and the rate limiter over whole runs.
- **Live Spotify run of `ele-media`.** Needs `SPOTIFY_CLIENT_ID` and
  `SPOTIFY_CLIENT_SECRET`; a Personal-tier app needs its owner on Premium.

Done:

- ~~A trace semantics, with real runs replayed against it~~ (Dec 23 2026):
  `Ele.Trace`, `Ele.TraceLaws`, `Runtime.runTraced`. The pure scheduler is
  proved to be one of its schedules (`Ele.TraceSched`), and to be fair
  (`Ele.Progress`); and so is the one with channels (`Ele.ChanSched`).
  Semaphores and timeouts are proved over whole runs (`Ele.Permits`,
  `Ele.Deadline`; Dec 25 2026), and so is `collectAll` (`Ele.Gather`;
  Dec 26 2026).
- ~~Timeouts that interrupt, finalizers, property tests and a soak~~
  (Dec 23 2026): `Async.timeout`, `Async.ensuring`, `ele-props` and the
  weekly `ele-soak.yml`.
- ~~Live YouTube run of `ele-media`~~ (Dec 16 2026): `youtube search` with a
  YouTube Data API v3 key returned 10 results through the native libcurl
  stream, Kannada titles intact. A Gemini API key does not work for YouTube
  (`401 API keys are not supported by this API`).
- ~~Retest kyo-lambda-rlm on `EleRlm` against a real model~~ (Dec 16 2026):
  Gemini 3.5 Flash-Lite found the needle in 6 calls, λ-RLM's tight count;
  recorded as `EleRlm/cassettes/gemini-3.5-flash-lite.jsonl`, which CI
  replays. Anthropic and a local LFM2.5 are still untried live.

## Acknowledgements and licenses

Ele is original Lean code under ettuge's MIT license. It borrows
ideas, designs and API names, not code, from:

- [Kyo](https://github.com/getkyo/kyo) (Apache-2.0): the pending-effect type
  `A < S`, effect names (`Abort`, `Env`, `Var`) and the overall application
  stack this aims to resemble.
- [ZIO](https://github.com/zio/zio) (Apache-2.0): separating typed errors
  from unexpected failures (defects).
- [cats-effect](https://github.com/typelevel/cats-effect) (Apache-2.0):
  law-based design, and fibers as continuations on a scheduler.
- [LeanEff](https://github.com/palladin/lean-eff) (MIT): extensible effects
  in Lean, used as a reference design.
- Oleg Kiselyov and Hiromi Ishii, "Freer Monads, More Extensible Effects"
  (Haskell Symposium 2015): the freer-monad encoding.

If code is ever ported from one of these projects (for example Kyo's
scheduler), it goes in its own module that keeps the original copyright
notice, names its license, and says it was translated and modified.
