import Ele.Async
import Std.Sync

/-!
# Chan: channels between fibers

Go's channels, Kyo's `Channel`, ZIO's `Queue`: fibers pass values to each
other. `Chan τ` carries values of type `τ`; a program can make any number of
channels of that type (use a sum type to send different kinds of message).

- `Chan.make` makes a channel.
- `Chan.send c v` puts `v` on `c`. Channels are unbounded, so `send` never
  waits; if a fiber is waiting on `c`, it receives `v` directly.
- `Chan.recv c` takes the oldest value on `c`, or waits until one is sent.

## Why the scheduler handles channels

Waiting is the scheduler's business: a fiber blocked on `recv` must be put
aside and woken by a later `send`. Shared state handled outside the scheduler
cannot do that (it cannot pause a fiber). So `Chan.run` is the round-robin
scheduler of `Async.run`, extended with the channels' buffers and the fibers
waiting on them.

On the real runtime there is no such problem: a fiber is a task, so a `recv`
just blocks that task, and `Chan.io` performs channels with `Std.Channel`
like any other effect.

## Deadlock

If every fiber still running is waiting on a channel, nothing can ever
happen again: the run ends, with the main fiber's result if it had finished,
and with none otherwise.
-/

namespace Ele

/-- A channel carrying values of type `τ`, by number. The type is part of the
handle, as in Go's `chan T`: it flows from `make` to every use, and sending a
value of the wrong type does not compile. -/
structure ChanId (τ : Type) where
  id : Nat
  deriving Repr

inductive ChanOp (τ : Type) where
  | make
  | send (c : ChanId τ) (v : τ)
  | recv (c : ChanId τ)

abbrev Chan (τ : Type) : Sig :=
  { Op := ChanOp τ, Ret := fun | .make => ChanId τ | .send _ _ => Unit | .recv _ => τ }

namespace Chan
variable {τ α : Type} {es es₁ es₂ : List Sig}

/-- Make a new channel. -/
def make [Member (Chan τ) es] : Pending es (ChanId τ) := send (Chan τ) .make

/-- Put a value on a channel; never waits. -/
def send [Member (Chan τ) es] (c : ChanId τ) (v : τ) : Pending es Unit :=
  Ele.send (Chan τ) (.send c v)

/-- Take the oldest value from a channel, waiting until there is one. -/
def recv [Member (Chan τ) es] (c : ChanId τ) : Pending es τ := Ele.send (Chan τ) (.recv c)

/-- A fiber waiting on a channel: the channel, the fiber's id and parent,
and what it does with the value. -/
structure Waiter (es : List Sig) (τ α : Type) where
  chan   : ChanId τ
  id     : Nat
  parent : Nat
  resume : τ → Pending es α

/-- Remove the first fiber waiting on `c`. -/
def takeWaiter {es : List Sig} {α : Type} (c : ChanId τ) : List (Waiter es τ α) → Option (Waiter es τ α × List (Waiter es τ α))
  | [] => none
  | w :: ws =>
    if w.chan.id == c.id then some (w, ws) else (takeWaiter c ws).map fun (w', ws') => (w', w :: ws')

/-- The scheduler of `Async.run`, also handling channels. Besides the ready
queue it keeps the fibers waiting on a channel (oldest first) and each
channel's buffer, indexed by its number. -/
def step [ra : Remove Async es es₁] [rc : Remove (Chan τ) es₁ es₂] :
    Nat → Option α → Nat → List (Nat × Nat) → List (Async.Fiber es α) → List (Waiter es τ α) →
      List (List τ) → Pending es₂ (Option α)
  | _, res, _, _, [], _, _ => .pure res
  | 0, _, _, _, _ :: _, _, _ => .pure none
  | n + 1, res, next, tree, ⟨id, _, .pure a⟩ :: rest, waiting, bufs =>
    step n (if id == 0 then some a else res) next tree rest waiting bufs
  | n + 1, res, next, tree, ⟨id, par, .suspend u k⟩ :: rest, waiting, bufs =>
    match ra.view u with
    | .hit o h =>
      match o, h with
      | .fork, h =>
        step n res (next + 1) ((next, id) :: tree)
          (⟨id, par, k (cast h.symm false)⟩ :: rest ++ [⟨next, id, k (cast h.symm true)⟩]) waiting bufs
      | .spawn, h =>
        step n res (next + 1) ((next, id) :: tree)
          (⟨id, par, k (cast h.symm (false, next))⟩ :: rest ++ [⟨next, id, k (cast h.symm (true, next))⟩])
          waiting bufs
      | .yield, h    => step n res next tree (rest ++ [⟨id, par, k (cast h.symm ())⟩]) waiting bufs
      | .sleep _, h  => step n res next tree (rest ++ [⟨id, par, k (cast h.symm ())⟩]) waiting bufs
      | .done, _     => step n res next tree rest waiting bufs
      | .awaitAll, h =>
        if rest.isEmpty then step n res next tree [⟨id, par, k (cast h.symm ())⟩] waiting bufs
        else step n res next tree (rest ++ [⟨id, par, .suspend u k⟩]) waiting bufs
      | .join ids, h =>
        if rest.any (fun f => ids.contains f.id) || waiting.any (fun w => ids.contains w.id) then
          step n res next tree (rest ++ [⟨id, par, .suspend u k⟩]) waiting bufs
        else step n res next tree (⟨id, par, k (cast h.symm ())⟩ :: rest) waiting bufs
      | .interrupt ids, h =>
        let gone := Async.descendants tree ids
        let rest' := rest.filter fun f => !gone.contains f.id
        let waiting' := waiting.filter fun w => !gone.contains w.id
        if gone.contains id then step n res next tree rest' waiting' bufs
        else step n res next tree (⟨id, par, k (cast h.symm ())⟩ :: rest') waiting' bufs
    | .miss u₁ h₁ =>
      match rc.view u₁ with
      | .hit o h₂ =>
        let k' := fun x => k (cast h₁.symm (cast h₂.symm x))
        match o, k' with
        | .make, k' => step n res next tree (⟨id, par, k' ⟨bufs.length⟩⟩ :: rest) waiting (bufs ++ [[]])
        | .send c v, k' =>
          match takeWaiter c waiting with
          | some (w, waiting') =>
            step n res next tree (⟨id, par, k' ()⟩ :: rest ++ [⟨w.id, w.parent, w.resume v⟩]) waiting' bufs
          | none => step n res next tree (⟨id, par, k' ()⟩ :: rest) waiting (bufs.set c.id (bufs.getD c.id [] ++ [v]))
        | .recv c, k' =>
          match bufs.getD c.id [] with
          | v :: vs => step n res next tree (⟨id, par, k' v⟩ :: rest) waiting (bufs.set c.id vs)
          | []      => step n res next tree rest (waiting ++ [⟨c, id, par, k'⟩]) bufs
      | .miss u₂ h₂ =>
        .suspend u₂ fun x => step n res next tree (⟨id, par, k (cast h₁.symm (cast h₂.symm x))⟩ :: rest) waiting bufs

/-- Run `x` as the main fiber, with fibers and channels, for at most `fuel`
steps. The channels' type is given explicitly, as with `Abort.run ε`.
The run ends when no fiber can run any more: all have ended, or the
rest are waiting on channels. Its result is the main fiber's. -/
def run (τ : Type) [Remove Async es es₁] [Remove (Chan τ) es₁ es₂] (fuel : Nat) (x : Pending es α) :
    Pending es₂ (Option α) :=
  step (τ := τ) fuel none 1 [] [⟨0, 0, x⟩] [] []

/-! ## Laws -/

/-- A fiber that waits on a channel no one sends to waits forever: with no
other fiber, the run ends without a result. -/
theorem run_make_recv (n : Nat) (k : τ → Pending [Async, Chan τ] α) :
    run τ (es₁ := [Chan τ]) (es₂ := []) (n + 2) ((make (τ := τ)).bind fun c => (recv c).bind k) =
      .pure none := by
  cases n <;> rfl

/-- A value sent and then received by the same fiber comes back. -/
theorem run_send_recv (n : Nat) (v : τ) (k : τ → Pending [Async, Chan τ] α) :
    run τ (es₁ := [Chan τ]) (es₂ := []) (n + 3)
      ((make (τ := τ)).bind fun c => (send c v).bind fun _ => (recv c).bind k) =
      step (τ := τ) (es₁ := [Chan τ]) n none 1 [] [⟨0, 0, k v⟩] [] [[]] := by
  rfl

/-! ## On the real runtime -/

/-- Perform channels with `Std.Channel`: an `Exec` handler for the runtime.
`reg` holds the channels made so far, by number. A `recv` blocks the
fiber's task until a value arrives. -/
def io [Inhabited τ] (reg : IO.Ref (Array (Std.Channel τ))) : (o : (Chan τ).Op) → IO ((Chan τ).Ret o)
  | .make => do
    let ch ← Std.Channel.new
    reg.modifyGet fun chans => (⟨chans.size⟩, chans.push ch)
  | .send c v => do
    let some ch := (← reg.get)[c.id]? | throw (IO.userError s!"no channel {c.id}")
    let _ ← ch.send v
  | .recv c => do
    let some ch := (← reg.get)[c.id]? | throw (IO.userError s!"no channel {c.id}")
    IO.wait (← ch.recv)

end Chan
end Ele
