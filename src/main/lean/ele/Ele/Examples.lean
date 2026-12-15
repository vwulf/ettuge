import Ele.Abort
import Ele.Env
import Ele.Var
import Ele.Emit
import Ele.Resource
import Ele.Scope
import Ele.Async
import Ele.Collect
import Ele.Chan

/-!
# Examples

Handlers take effects out of the row, wherever each effect sits in it, so
they can be applied in any order.
-/

namespace Ele.Examples
open Ele

/-! ## Three effects -/

/-- Count one step, failing if the count passes the configured limit. -/
def step : Pending [Env Nat, Var Nat, Abort String] Nat := do
  let limit ← Env.get
  Var.update (· + 1)
  let n ← Var.get
  if n > limit then Abort.fail s!"count {n} over limit {limit}"
  pure n

def runStep (limit start : Nat) : Except String (Nat × Nat) :=
  step |> Env.run limit |> Var.run start |> Abort.run String |> Pending.run

#guard runStep 5 0 matches .ok (1, 1)
#guard runStep 5 5 matches .error "count 6 over limit 5"

/-- The same handlers in a different order: errors first, then state, then
the environment. -/
def runStep' (limit start : Nat) : Except String Nat × Nat :=
  let r := step |> Abort.run String |> Var.run start |> Env.run limit |> Pending.run
  (r.2, r.1)

#guard runStep' 5 0 matches (.ok 1, 1)
#guard runStep' 5 5 matches (.error "count 6 over limit 5", 6)

/-! ## Typed errors

Two independent error types. Each is part of the type of every computation
that can raise it, and each is handled where it makes sense. -/

inductive ParseError where
  | notANumber (s : String)

inductive RangeError where
  | tooBig (n limit : Nat)

/-- Raises `ParseError`, in any row that has it. -/
def parse {es : List Sig} [Member (Abort ParseError) es] (s : String) : Pending es Nat :=
  match s.toNat? with
  | some n => pure n
  | none   => Abort.fail (ParseError.notANumber s)

/-- Raises both error types. Written for any row that has the effects it
needs, as a Kyo function would be. -/
def checked {es : List Sig} [Member (Env Nat) es] [Member (Abort ParseError) es]
    [Member (Abort RangeError) es] (s : String) : Pending es Nat := do
  let n ← parse s
  let limit ← Env.get
  if n > limit then Abort.fail (RangeError.tooBig n limit)
  pure n

abbrev Both := [Env Nat, Abort ParseError, Abort RangeError]

/-- Parse errors fall back to 0; range errors stay typed. `ParseError` is in
the middle of the row, and `recover` removes it from there. -/
def lenient (s : String) : Pending [Env Nat, Abort RangeError] Nat :=
  Abort.recover (fun (_ : ParseError) => pure 0) (checked (es := Both) s)

def runLenient (s : String) : Except RangeError Nat :=
  lenient s |> Env.run 10 |> Abort.run RangeError |> Pending.run

#guard runLenient "7"  matches .ok 7
#guard runLenient "x"  matches .ok 0
#guard runLenient "70" matches .error (.tooBig 70 10)

/-- The same, with Lean's own `try ... catch`. The error stays in the row,
because a handler may fail again. -/
def lenient' (s : String) : Pending Both Nat := do
  try checked s
  catch _ : ParseError => pure 0

#guard (lenient' "x" |> Env.run 10 |> Abort.run ParseError |> Abort.run RangeError
  |> Pending.run) matches .ok (.ok 0)

/-! ## One error type for the application

At the edge of a program, the separate error types are usually gathered into
one. `mapError` replaces each with the application's error type. -/

inductive AppError where
  | parse (e : ParseError)
  | range (e : RangeError)

def app (s : String) : Pending [Env Nat, Abort AppError] Nat :=
  checked (es := [Env Nat, Abort ParseError, Abort RangeError, Abort AppError]) s
    |> Abort.mapError AppError.parse
    |> Abort.mapError AppError.range

def runApp (s : String) : Except AppError Nat :=
  app s |> Env.run 10 |> Abort.run AppError |> Pending.run

#guard runApp "7"  matches .ok 7
#guard runApp "x"  matches .error (.parse (.notANumber "x"))
#guard runApp "70" matches .error (.range (.tooBig 70 10))

/-! ## Releasing a resource when the body fails

`Emit` logs each step, so the examples show whether `close` happened. -/

/-- Closing is just sequenced after the body, so a failure discards it. -/
def unguarded : Pending [Emit String, Abort String] Unit := do
  Emit.emit "open"
  Emit.emit "use"
  Abort.fail "boom"
  Emit.emit "close"

/-- With `acquireRelease`, closing runs although the body fails, and the
failure is raised again afterwards. -/
def guarded : Pending [Emit String, Abort String] Unit :=
  Resource.acquireRelease String (Emit.emit "open") (fun _ => Emit.emit "close")
    (fun _ => do Emit.emit "use"; Abort.fail "boom")

/-- Handle failures first, then collect the log. -/
def trace (x : Pending [Emit String, Abort String] Unit) : List String × Except String Unit :=
  x |> Abort.run String |> Emit.run |> Pending.run

#guard trace unguarded matches (["open", "use"], .error "boom")
#guard trace guarded   matches (["open", "use", "close"], .error "boom")

/-- Handler order decides what survives a failure. Collecting the log first
and handling failures last loses the log: the failure discards everything
the log handler would have returned. -/
def traceLogFirst (x : Pending [Emit String, Abort String] Unit) :
    Except String (List String × Unit) :=
  x |> Emit.run |> Abort.run String |> Pending.run

#guard traceLogFirst guarded matches .error "boom"

/-! ## A scope with several resources

Finalizers are registered as resources are opened, anywhere in the block,
and all run when the scope closes: newest first, also after a failure. -/

/-- The row the finalizers run in, and what remains once the scope closes. -/
abbrev Fin := [Emit String]

/-- Open two files, use them, and maybe fail. -/
def twoFiles (fail? : Bool) : Pending [Scope Fin, Emit String, Abort String] Unit := do
  Emit.emit "open a"
  Scope.ensure (fs := Fin) (Emit.emit "close a")
  Emit.emit "open b"
  Scope.ensure (fs := Fin) (Emit.emit "close b")
  if fail? then Abort.fail "boom"
  Emit.emit "use a and b"

def traceScope (fail? : Bool) : List String × Except String Unit :=
  twoFiles fail? |> Scope.run String Fin |> Emit.run |> Pending.run

#guard traceScope false matches
  (["open a", "open b", "use a and b", "close b", "close a"], .ok ())
#guard traceScope true matches
  (["open a", "open b", "close b", "close a"], .error "boom")

/-! ## Fibers

Two workers take turns. `Emit` sits outside the scheduler, so the log shows
the interleaving. -/

/-- Emit `name1 … nameN`, yielding after each. -/
def worker {es : List Sig} [Member Async es] [Member (Emit String) es] (name : String) (n : Nat) :
    Pending es Unit := do
  for i in List.range n do
    Emit.emit s!"{name}{i + 1}"
    Async.yield

def twoWorkers : Pending [Async, Emit String] Unit := do
  Async.fork (worker "a" 2)
  Async.fork (worker "b" 2)
  Async.awaitAll
  Emit.emit "main done"

def traceFibers (fuel : Nat) (x : Pending [Async, Emit String] Unit) : List String × Option Unit :=
  x |> Async.run fuel |> Emit.run |> Pending.run

#guard traceFibers 100 twoWorkers matches (["a1", "b1", "a2", "b2", "main done"], some ())

-- Without enough fuel, the run stops early: the work done so far is still
-- in the log, and there is no result.
#guard traceFibers 6 twoWorkers matches (["a1", "b1"], none)

/-! ### Typed errors across fibers

A failure that a fiber does not handle passes out of the scheduler and fails
the whole run. A fiber that handles its own errors keeps them to itself. -/

def failingChild : Pending [Async, Emit String, Abort String] Unit := do
  Async.fork (do Emit.emit "child starts"; Abort.fail "child failed")
  Async.awaitAll
  Emit.emit "main done"

def recoveringChild : Pending [Async, Emit String, Abort String] Unit := do
  Async.fork (Abort.tryCatch (do Emit.emit "child starts"; Abort.fail "child failed")
    (fun (e : String) => Emit.emit s!"child recovered: {e}"))
  Async.awaitAll
  Emit.emit "main done"

def traceErrors (x : Pending [Async, Emit String, Abort String] Unit) :
    List String × Except String (Option Unit) :=
  x |> Async.run 100 |> Abort.run String |> Emit.run |> Pending.run

#guard traceErrors failingChild matches (["child starts"], .error "child failed")
#guard traceErrors recoveringChild matches
  (["child starts", "child recovered: child failed", "main done"], .ok (some ()))

/-! ### Handler order is the memory model

`fork` resumes one continuation twice. State handled outside the scheduler is
shared by all fibers; state handled inside it is copied for each fiber, as
memory is by Unix `fork()`. -/

def counter : Pending [Async, Var Nat] Nat := do
  Async.fork (Var.update (· + 1))
  Async.fork (Var.update (· + 1))
  Async.awaitAll
  Var.get

-- Shared: both increments are seen. (final state, main's result)
#guard (counter |> Async.run 100 |> Var.run 0 |> Pending.run) matches (2, some 2)
-- Per fiber: main never sees the children's increments.
#guard (counter |> Var.run 0 |> Async.run 100 |> Pending.run) matches some (0, 0)

/-! ### Collecting results in parallel

The shape of the Gemini TTS tool: synthesize chunks in parallel fibers, get
the results back in order, and carry a typed error back to the caller. -/

abbrev Par := [Async, Slots (Except String Nat), Emit String, Abort String]

/-- A stand-in for synthesizing chunk `i`; chunk `bad` fails. -/
def synthChunk (bad i : Nat) : Pending Par Nat := do
  Emit.emit s!"start {i}"
  Async.yield
  if i == bad then Abort.fail s!"chunk {i} failed"
  Emit.emit s!"end {i}"
  pure (i * 10)

def synthAll (bad : Nat) : Pending Par (List Nat) :=
  Async.collectAll String ((List.range 3).map fun i => synthChunk bad (i + 1))

def traceSynth (bad : Nat) : List String × Except String (Option (List Nat)) :=
  let r := synthAll bad |> Async.run 200 |> Var.run ([] : List (Nat × Except String Nat)) |> Abort.run String |> Emit.run |> Pending.run
  (r.1, r.2.map (·.2))

-- The chunks interleave, but the results come back in order.
#guard traceSynth 0 matches
  (["start 1", "start 2", "start 3", "end 1", "end 2", "end 3"], .ok (some [10, 20, 30]))
-- Chunk 2 fails: the others still finish, then the failure is raised again.
#guard traceSynth 2 matches
  (["start 1", "start 2", "start 3", "end 1", "end 3"], .error "chunk 2 failed")

/-! ## Channels

Fibers pass values through typed channels. `Chan.run` is the scheduler,
extended to park a fiber waiting on `recv` and wake it on `send`. -/

/-- Values come out in the order they were sent. -/
def fifo : Pending [Async, Chan Nat] (List Nat) := do
  let c ← Chan.make
  Chan.send c 1; Chan.send c 2; Chan.send c 3
  let a ← Chan.recv c; let b ← Chan.recv c; let d ← Chan.recv c
  pure [a, b, d]

#guard (fifo |> Chan.run Nat 100 |> Pending.run) == some [1, 2, 3]

/-- A producer fiber and a consumer: the consumer waits on the empty channel,
the first `send` wakes it, and the rest are buffered. -/
def pipeline : Pending [Async, Chan Nat, Emit String] Nat := do
  let c ← Chan.make
  Async.fork do
    for i in [1, 2, 3] do
      Emit.emit s!"send {i}"
      Chan.send c i
  let mut total := 0
  for _ in [1, 2, 3] do
    let v ← Chan.recv c
    Emit.emit s!"recv {v}"
    total := total + v
  pure total

#guard (pipeline |> Chan.run Nat 100 |> Emit.run (ω := String) |> Pending.run) ==
  (["send 1", "send 2", "send 3", "recv 1", "recv 2", "recv 3"], some 6)

/-- Two channels, a request and a reply: a server fiber doubles what it gets. -/
def pingPong : Pending [Async, Chan Nat] (List Nat) := do
  let ping ← Chan.make
  let pong ← Chan.make
  Async.fork do
    for _ in [1, 2, 3] do
      let v ← Chan.recv ping
      Chan.send pong (v * 2)
  let mut out := []
  for i in [1, 2, 3] do
    Chan.send ping i
    out := out ++ [← Chan.recv pong]
  pure out

#guard (pingPong |> Chan.run Nat 100 |> Pending.run) == some [2, 4, 6]

/-- Deadlock: main waits on a channel no one sends to. Nothing can happen
again, so the run ends, without a result. -/
def stuck : Pending [Async, Chan Nat] Nat := do
  let c ← Chan.make
  Chan.recv c

#guard (stuck |> Chan.run Nat 100 |> Pending.run) == none

/-- A child left waiting forever does not keep a finished main fiber from
giving its result. -/
def childStuck : Pending [Async, Chan Nat] Nat := do
  let c ← Chan.make (τ := Nat)
  Async.fork (do let _ ← Chan.recv c; pure ())
  pure 7

#guard (childStuck |> Chan.run Nat 100 |> Pending.run) == some 7


/-! ### Bounded channels: backpressure -/

/-- The same producer and consumer as `pipeline`, on a channel holding one
value. `sent i` is logged once `send` returns: the first value goes
straight to the waiting consumer, the second fills the buffer, and the third
`send` waits until the consumer has taken one (it returns only after
`recv 2` has moved its value into the buffer). On an unbounded channel all
three would be sent before the first `recv` (compare `pipeline`). -/
def boundedPipeline : Pending [Async, Chan Nat, Emit String] Nat := do
  let c ← Chan.makeBounded 1
  Async.fork do
    for i in [1, 2, 3] do
      Chan.send c i
      Emit.emit s!"sent {i}"
  let mut total := 0
  for _ in [1, 2, 3] do
    let v ← Chan.recv c
    Emit.emit s!"recv {v}"
    total := total + v
  pure total

#guard (boundedPipeline |> Chan.run Nat 100 |> Emit.run (ω := String) |> Pending.run) ==
  (["sent 1", "sent 2", "recv 1", "recv 2", "recv 3", "sent 3"], some 6)

/-- Capacity 0 is a rendezvous: each `send` waits for its `recv`. The first
value goes straight to the already-waiting consumer; the second `send` waits
until the consumer's second `recv`. -/
def rendezvous : Pending [Async, Chan Nat, Emit String] Nat := do
  let c ← Chan.makeBounded 0
  Async.fork do
    for i in [1, 2] do
      Chan.send c i
      Emit.emit s!"sent {i}"
  let a ← Chan.recv c
  Emit.emit s!"got {a}"
  let b ← Chan.recv c
  Emit.emit s!"got {b}"
  pure (a + b)

#guard (rendezvous |> Chan.run Nat 100 |> Emit.run (ω := String) |> Pending.run) ==
  (["sent 1", "got 1", "got 2", "sent 2"], some 3)

/-- A hub: one producer, two consumers, each sees every value in order. -/
def hubBoth : Pending [Async, Chan Nat] (List Nat × List Nat) := do
  let h ← Hub.make (τ := Nat) 1 2
  Async.fork do
    for i in [1, 2, 3] do h.publish i
  let mut a := []
  let mut b := []
  for _ in [1, 2, 3] do
    a := a ++ [← Chan.recv (h.subscriber 0)]
    b := b ++ [← Chan.recv (h.subscriber 1)]
  pure (a, b)

#guard (hubBoth |> Chan.run Nat 200 |> Pending.run) == some ([1, 2, 3], [1, 2, 3])

/-- A producer to a full bounded channel no one reads waits forever, and
the run ends without a result (`run_bounded_full`). -/
def boundedStuck : Pending [Async, Chan Nat] Nat := do
  let c ← Chan.makeBounded 1
  Chan.send c 1
  Chan.send c 2
  pure 0

#guard (boundedStuck |> Chan.run Nat 100 |> Pending.run) == none

/-! ## The examples as theorems

The `#guard`s above evaluate the examples; these state the main ones as
theorems, checked by the kernel's own evaluation (`rfl`), so they hold by
proof and not only by running the compiled code. -/

/-- Closing a resource after the body, without `acquireRelease`, is lost when
the body fails. -/
theorem unguarded_loses_close : trace unguarded = (["open", "use"], .error "boom") := by rfl

/-- With `acquireRelease`, the resource is closed and the failure raised again. -/
theorem guarded_closes : trace guarded = (["open", "use", "close"], .error "boom") := by rfl

/-- A scope closes its resources newest first, after success … -/
theorem scope_closes_ok :
    traceScope false = (["open a", "open b", "use a and b", "close b", "close a"], .ok ()) := by rfl

/-- … and after failure. -/
theorem scope_closes_fail :
    traceScope true = (["open a", "open b", "close b", "close a"], .error "boom") := by rfl

/-- Two workers interleave round robin. -/
theorem workers_interleave :
    traceFibers 100 twoWorkers = (["a1", "b1", "a2", "b2", "main done"], some ()) := by rfl

/-- Out of fuel, the work done so far is kept and there is no result. -/
theorem workers_out_of_fuel : traceFibers 6 twoWorkers = (["a1", "b1"], none) := by rfl

/-- A child's unhandled failure fails the run. -/
theorem child_failure_fails_run :
    traceErrors failingChild = (["child starts"], .error "child failed") := by rfl

/-- Handler order is the memory model: state handled outside the scheduler is
shared by the fibers … -/
theorem counter_shared : (counter |> Async.run 100 |> Var.run 0 |> Pending.run) = (2, some 2) := by
  rfl

/-- … and state handled inside it is copied for each fiber. -/
theorem counter_copied : (counter |> Var.run 0 |> Async.run 100 |> Pending.run) = some (0, 0) := by
  rfl

/-! ## Nested `collectAll` and interruption -/

/-- A `collectAll` whose children run `collectAll`s of their own: each waits
for its own fibers, by id. -/
def nested : Pending [Async, Slots (Except String Nat), Abort String] (List Nat) :=
  Async.collectAll String [
    (Async.collectAll String [pure 1, pure 2]).bind (fun l => pure (l.foldl (· + ·) 0)),
    (Async.collectAll String [pure 3, pure 4, pure 5]).bind (fun l => pure (l.foldl (· + ·) 0))]

theorem nested_collect :
    (nested |> Async.run 1000 |> Var.run ([] : List (Nat × Except String Nat)) |> Abort.run String
      |> Pending.run) = .ok ([], some [3, 12]) := by
  rfl

/-- Two workers; the first is interrupted, with the child it started. -/
def interrupted : Pending [Async, Emit String] Unit := do
  let a ← Async.forkWith fun _ => do
    Async.fork do
      for i in [0:5] do Emit.emit s!"c{i}"; Async.yield
    for i in [0:5] do Emit.emit s!"a{i}"; Async.yield
  let b ← Async.forkWith fun _ => do
    for i in [0:5] do Emit.emit s!"b{i}"; Async.yield
  Async.yield; Async.yield
  Async.interrupt [a]
  Async.join [a, b]
  Emit.emit "joined"

def traceInterrupted : List String := (interrupted |> Async.run 1000 |> Emit.run |> Pending.run).1

-- `b` runs to the end; `a` and its child `c` stop at once and do nothing more.
#guard traceInterrupted.contains "b4" && traceInterrupted.getLast? == some "joined"
#guard !traceInterrupted.contains "a2" && !traceInterrupted.contains "c2"

/-- `collectAll`: a failing chunk does not stop the others, and its error
reaches the caller. -/
theorem collect_failing_chunk :
    traceSynth 2 = (["start 1", "start 2", "start 3", "end 1", "end 3"], .error "chunk 2 failed") := by
  rfl

/-- A request and a reply channel between two fibers. -/
theorem ping_pong : (pingPong |> Chan.run Nat 100 |> Pending.run) = some [2, 4, 6] := by rfl

/-- Deadlock ends the run, without a result. -/
theorem deadlock : (stuck |> Chan.run Nat 100 |> Pending.run) = none := by rfl

end Ele.Examples
