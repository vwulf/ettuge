import Ele.Runtime
import Ele.Collect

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

end Ele.RuntimeExamples
