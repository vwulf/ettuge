import Ele.Runtime
import Ele.Collect
import Ele.Chan

/-!
# Runtime examples

These run on real Lean tasks during the build, and `#guard_msgs` checks what
they print, so the runtime is tested by CI like the pure model.
-/

namespace Ele.RuntimeExamples
open Ele

/-! ## Shared state across real threads

A hundred fibers each add one to a shared counter. `Var.update` is a single
atomic operation, so no update is lost. -/

def manyIncrements (n : Nat) : Pending [Async, Var Nat] Nat := do
  for _ in List.range n do
    Async.fork (Var.update (· + 1))
  Async.awaitAll
  Var.get

def runIncrements (n : Nat) : IO (Option Nat) := do
  let counter ← IO.mkRef 0
  Runtime.run (Exec.cons (Var.io counter) Exec.nil) (manyIncrements n)

/-- info: some 100 -/
#guard_msgs in #eval runIncrements 100

/-! A `get` followed by a `set` is not atomic: with real threads, fibers
interleave between the two and updates are lost (a local run of 1000 such
fibers counted 236). That is why `update` is its own operation. It is not
checked here, since the count it gives varies from run to run. -/

/-! ## Collecting results on real threads

The same `collectAll` as in the pure examples. Typed errors are handled with
`Abort.run` before running, so they come back as a value. -/

def chunk (bad i : Nat) : Pending [Async, Slots (Except String Nat), Abort String] Nat := do
  Async.yield
  if i == bad then Abort.fail s!"chunk {i} failed"
  pure (i * 10)

def runChunks (bad : Nat) : IO (Option (Except String (List Nat))) := do
  let slots ← IO.mkRef ([] : List (Nat × Except String Nat))
  Runtime.run (Exec.cons (Var.io slots) Exec.nil)
    (Async.collectAll String ((List.range 3).map fun i => chunk bad (i + 1)) |> Abort.run String)

/-- info: some (Except.ok [10, 20, 30]) -/
#guard_msgs in #eval runChunks 0

/-- info: some (Except.error "chunk 2 failed") -/
#guard_msgs in #eval runChunks 2

/-! ## Channels on real threads

The same kind of programs as in the pure examples, with `Chan.io` performing
channels on `Std.Channel`: a `recv` blocks its fiber's task until a value
arrives. -/

/-- A server fiber doubles each request; main sends `n` requests and adds up
the replies. -/
def pingPong (n : Nat) : Pending [Async, Chan Nat] Nat := do
  let ping ← Chan.make
  let pong ← Chan.make
  Async.fork do
    for _ in List.range n do
      let v ← Chan.recv ping
      Chan.send pong (v * 2)
  let mut total := 0
  for i in List.range n do
    Chan.send ping (i + 1)
    total := total + (← Chan.recv pong)
  pure total

/-- `producers` fibers each send `each` ones; main receives them all. -/
def fanIn (producers each : Nat) : Pending [Async, Chan Nat] Nat := do
  let c ← Chan.make
  for _ in List.range producers do
    Async.fork do
      for _ in List.range each do Chan.send c 1
  let mut total := 0
  for _ in List.range (producers * each) do
    total := total + (← Chan.recv c)
  pure total

def runChan (x : Pending [Async, Chan Nat] Nat) : IO (Option Nat) := do
  let reg ← IO.mkRef (#[] : Array (Std.Channel Nat))
  Runtime.run (Exec.cons (Chan.io reg) Exec.nil) x

-- 2 × (1 + 2 + … + 100) = 10100
/-- info: some 10100 -/
#guard_msgs in #eval runChan (pingPong 100)

/-- info: some 1000 -/
#guard_msgs in #eval runChan (fanIn 10 100)

/-! ## Nesting and interruption on real threads -/

def nestedSums : Pending [Async, Slots (Except String Nat), Abort String] (List Nat) :=
  Async.collectAll String ((List.range 4).map fun i =>
    (Async.collectAll String ((List.range 4).map fun j => do Async.sleep 5; pure (i * 10 + j))).bind
      fun l => pure (l.foldl (· + ·) 0))

def runNested : IO (Option (Except String (List Nat))) := do
  let slots ← IO.mkRef ([] : List (Nat × Except String Nat))
  Runtime.run (Exec.cons (Var.io slots) Exec.nil) (nestedSums |> Abort.run String)

/-- info: some (Except.ok [6, 46, 86, 126]) -/
#guard_msgs in #eval runNested

/-- A fiber counting forever (in 1 ms sleeps) is interrupted: after `join`
returns, the count no longer moves. -/
def stopCounter : Pending [Async, Var Nat] Bool := do
  let id ← Async.forkWith fun _ => do
    for _ in [0:100000] do
      Async.sleep 1
      Var.update (· + 1)
  Async.sleep 30
  Async.interrupt [id]
  Async.join [id]
  let n ← Var.get
  Async.sleep 30
  let m ← Var.get
  pure (n > 0 && n == m)

def runStop : IO (Option Bool) := do
  let counter ← IO.mkRef 0
  Runtime.run (Exec.cons (Var.io counter) Exec.nil) stopCounter

/-- info: some true -/
#guard_msgs in #eval runStop

end Ele.RuntimeExamples
