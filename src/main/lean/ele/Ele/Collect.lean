import Ele.Async
import Ele.Var
import Ele.Abort

/-!
# Collecting fibers' results

Kyo's `Async.collectAll`, ZIO's `foreachPar`: run several computations in
parallel fibers and get their results, in order, with their typed errors
carried back to the caller.

## Handler order is the memory model

`fork` resumes one continuation twice. A `Var` handled *inside* the scheduler
(`Var.run` before `Async.run`) threads its state along each continuation
separately, so every fiber has its own copy, as memory is copied by Unix
`fork()`. A `Var` handled *outside* the scheduler sees every fiber's
operations in one stream, so its state is shared. `Examples.lean` checks both.

So results go in shared state: `Slots τ`, a `Var` of indexed results, which
must be handled outside the scheduler.

## Typed errors

Each fiber catches its own `ε` failure and stores it as a value, so one
failing fiber does not stop the others. Once all have finished, the first
failure by position is raised again in the caller, which is how a child's
typed errors reach the parent.

## Nesting

Each child stores its result under its own fiber id, and `collectAll` waits
with `join` for exactly its own children, then takes their slots out. So
calls nest and overlap: a child may run a `collectAll` of its own, as a tree
of fibers does (λ-RLM's MAP at every level). The slots are shared by every
`collectAll` over the same result type, and fiber ids keep them apart.
-/

namespace Ele

/-- Shared result slots: each fiber's result with its position. Handle this
`Var` outside the scheduler, so that all fibers share it. -/
abbrev Slots (τ : Type) : Sig := Var (List (Nat × τ))

namespace Async
variable {es es' : List Sig} {ε τ : Type}

/-- Run each computation in its own fiber and return their results in order.
If any fails with an `ε` error, the others still run, and the first failure
by position is raised afterwards. -/
def collectAll (ε : Type) [Member Async es] [Remove (Abort ε) es es']
    [Member (Slots (Except ε τ)) es] (xs : List (Pending es τ)) : Pending es (List τ) := do
  let ids ← xs.mapM fun x => Async.forkWith fun me => do
    let r ← Abort.tryCatch (ε := ε) (x.bind fun v => .pure (Except.ok v))
      (fun e => .pure (Except.error e))
    Var.update (σ := List (Nat × Except ε τ)) ((me, r) :: ·)
  Async.join ids
  let slots ← Var.get (σ := List (Nat × Except ε τ))
  Var.update (σ := List (Nat × Except ε τ)) (·.filter fun p => !ids.contains p.1)
  let results := ids.filterMap (fun i => List.lookup i slots)
  Abort.get (results.mapM id)

end Async
end Ele
