import Ele.Async
import Ele.Interrupt
import Std.Sync

/-!
# Chan: channels between fibers

Go's channels, Kyo's `Channel`, ZIO's `Queue`: fibers pass values to each
other. `Chan τ` carries values of type `τ`; a program can make any number of
channels of that type (use a sum type to send different kinds of message).

- `Chan.make` makes an unbounded channel: `send` never waits.
- `Chan.makeBounded cap` makes a channel that holds at most `cap` values:
  a `send` to a full channel waits until a `recv` makes room, so a slow
  consumer slows its producer instead of letting the buffer grow
  (backpressure). With `cap = 0`, a `send` waits for a `recv` (a rendezvous).
- `Chan.send c v` puts `v` on `c`; if a fiber is waiting on `c`, it receives
  `v` directly.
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
  | makeBounded (cap : Nat)

abbrev Chan (τ : Type) : Sig :=
  { Op := ChanOp τ, Ret := fun | .make => ChanId τ | .send _ _ => Unit | .recv _ => τ
                               | .makeBounded _ => ChanId τ }

namespace Chan
variable {τ α : Type} {es es₁ es₂ : List Sig}

/-- Make a new channel. -/
def make [Member (Chan τ) es] : Pending es (ChanId τ) := send (Chan τ) .make

/-- Make a channel that holds at most `cap` values; `send` waits while it is
full. -/
def makeBounded [Member (Chan τ) es] (cap : Nat) : Pending es (ChanId τ) := send (Chan τ) (.makeBounded cap)

/-- Put a value on a channel; never waits. -/
def send [Member (Chan τ) es] (c : ChanId τ) (v : τ) : Pending es Unit :=
  Ele.send (Chan τ) (.send c v)

/-- Take the oldest value from a channel, waiting until there is one. -/
def recv [Member (Chan τ) es] (c : ChanId τ) : Pending es τ := Ele.send (Chan τ) (.recv c)

/-- A fiber waiting on a channel, and what it does with the value. -/
structure Waiter (es : List Sig) (τ α : Type) where
  chan   : ChanId τ
  fiber  : Async.Fiber es α
  resume : τ → Pending es α

/-- A fiber waiting to send `value` on a full channel. -/
structure Sender (es : List Sig) (τ α : Type) where
  chan   : ChanId τ
  fiber  : Async.Fiber es α
  value  : τ
  resume : Unit → Pending es α

/-- Remove the first fiber waiting to send on `c`. -/
def takeSender {es : List Sig} {α : Type} (c : ChanId τ) : List (Sender es τ α) → Option (Sender es τ α × List (Sender es τ α))
  | [] => none
  | w :: ws =>
    if w.chan.id == c.id then some (w, ws) else (takeSender c ws).map fun (w', ws') => (w', w :: ws')

/-- Remove the first fiber waiting on `c`. -/
def takeWaiter {es : List Sig} {α : Type} (c : ChanId τ) : List (Waiter es τ α) → Option (Waiter es τ α × List (Waiter es τ α))
  | [] => none
  | w :: ws =>
    if w.chan.id == c.id then some (w, ws) else (takeWaiter c ws).map fun (w', ws') => (w', w :: ws')

/-- The scheduler's state with channels: the fibers waiting to receive and to
send (oldest first), and each channel's buffer and capacity (`none`:
unbounded), indexed by its number. `lost` are the fibers that use a channel
that was never made: they wait for ever, as Go's do on a `nil` channel. -/
structure State (es : List Sig) (τ α : Type) where
  sched   : Async.Sched es α
  waiting : List (Waiter es τ α) := []
  senders : List (Sender es τ α) := []
  lost    : List (Async.Fiber es α) := []
  bufs    : List (List τ × Option Nat) := []

/-- The fibers waiting on channels. -/
def State.parked (s : State es τ α) : List (Async.Fiber es α) :=
  s.waiting.map (·.fiber) ++ s.senders.map (·.fiber) ++ s.lost

/-- Replace the queue. -/
def State.queue (s : State es τ α) (q : List (Async.Fiber es α)) : State es τ α :=
  { s with sched := { s.sched with queue := q } }

/-- Take the fibers in `gone` off their channels, unless they are finalizers.
They join the queue, interrupted. -/
def State.unpark (s : State es τ α) (gone : List Nat) : State es τ α :=
  if gone.isEmpty then s else
  let hit := fun (f : Async.Fiber es α) => gone.contains f.id && !f.final
  { s with
    sched := { s.sched with queue := s.sched.queue ++ (s.parked.filter hit).map (·.interrupt gone) }
    waiting := s.waiting.filter (!hit ·.fiber)
    senders := s.senders.filter (!hit ·.fiber)
    lost := s.lost.filter (!hit ·) }

/-- Perform one channel operation of the front fiber `f`, whose continuation
is `k`, with `rest` behind it. -/
def State.act (s : State es τ α) (f : Async.Fiber es α) (rest : List (Async.Fiber es α)) :
    (o : ChanOp τ) → ((Chan τ).Ret o → Pending es α) → State es τ α
  | .make, k => { s.queue ({ f with comp := k ⟨s.bufs.length⟩ } :: rest) with bufs := s.bufs ++ [([], none)] }
  | .makeBounded cap, k =>
    { s.queue ({ f with comp := k ⟨s.bufs.length⟩ } :: rest) with bufs := s.bufs ++ [([], some cap)] }
  | .send c v, k =>
    match s.bufs[c.id]? with
    | none => { s.queue rest with lost := s.lost ++ [f] }
    | some (buf, cap) =>
      match takeWaiter c s.waiting with
      | some (w, waiting) =>
        { s.queue ({ f with comp := k () } :: rest ++ [{ w.fiber with comp := w.resume v }]) with waiting }
      | none =>
        if cap.any (buf.length ≥ ·) then { s.queue rest with senders := s.senders ++ [⟨c, f, v, k⟩] }
        else { s.queue ({ f with comp := k () } :: rest) with bufs := s.bufs.set c.id (buf ++ [v], cap) }
  | .recv c, k =>
    match s.bufs[c.id]? with
    | none => { s.queue rest with lost := s.lost ++ [f] }
    | some (buf, cap) =>
      match buf, takeSender c s.senders with
      -- Room for one more: the oldest waiting sender's value joins the buffer.
      | v :: vs, some (w, senders) =>
        { s.queue ({ f with comp := k v } :: rest ++ [{ w.fiber with comp := w.resume () }]) with
          senders, bufs := s.bufs.set c.id (vs ++ [w.value], cap) }
      | v :: vs, none => { s.queue ({ f with comp := k v } :: rest) with bufs := s.bufs.set c.id (vs, cap) }
      -- A rendezvous: take a waiting sender's value directly.
      | [], some (w, senders) =>
        { s.queue ({ f with comp := k w.value } :: rest ++ [{ w.fiber with comp := w.resume () }]) with senders }
      | [], none => { s.queue rest with waiting := s.waiting ++ [⟨c, f, k⟩] }

/-- The scheduler of `Async.run`, also handling channels. -/
def step [ra : Remove Async es es₁] [rc : Remove (Chan τ) es₁ es₂] :
    Nat → State es τ α → Pending es₂ (Option α)
  | 0, s => match s.sched.queue with
    | [] => .pure s.sched.res
    | _ :: _ => .pure none
  | n + 1, s =>
    match s.sched.queue with
    | [] => .pure s.sched.res
    | f :: rest =>
      if f.blocked s.sched.now (s.sched.queue ++ s.parked) then
        match s.sched.pass s.parked with
        | some sched => step n { s with sched }
        | none => .pure s.sched.result
      else if f.over then step n { s with sched := s.sched.close f rest }
      else match f.comp with
        | .pure _ => step n { s with sched := s.sched.close f rest }
        | .suspend u k =>
          match ra.view u with
          | .hit o h =>
            let (sched, gone) := s.sched.act f rest o fun x => k (cast h.symm x)
            step n ({ s with sched }.unpark gone)
          | .miss u₁ h₁ =>
            match rc.view u₁ with
            | .hit o h₂ => step n (s.act f rest o fun x => k (cast h₁.symm (cast h₂.symm x)))
            | .miss u₂ h₂ =>
              .suspend u₂ fun x => step n (s.queue ({ f with comp := k (cast h₁.symm (cast h₂.symm x)) } :: rest))

/-- Run `x` as the main fiber, with fibers and channels, for at most `fuel`
steps. The channels' type is given explicitly, as with `Abort.run ε`.
The run ends when no fiber can run any more: all have ended, or the
rest are waiting on channels. Its result is the main fiber's. -/
def run (τ : Type) [Remove Async es es₁] [Remove (Chan τ) es₁ es₂] (fuel : Nat) (x : Pending es α) :
    Pending es₂ (Option α) :=
  step (τ := τ) fuel { sched := { queue := [{ id := 0, parent := 0, under := 0, comp := x }] } }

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
      step (τ := τ) (es₁ := [Chan τ]) n
        { sched := { queue := [{ id := 0, parent := 0, under := 0, comp := k v }] }, bufs := [([], none)] } := by
  rfl

/-- A full bounded channel makes its sender wait: with no other fiber to
receive, a second `send` on a channel of capacity 1 never returns. -/
theorem run_bounded_full (n : Nat) (v w : τ) (k : Unit → Pending [Async, Chan τ] α) :
    run τ (es₁ := [Chan τ]) (es₂ := []) (n + 3)
      ((makeBounded (τ := τ) 1).bind fun c => (send c v).bind fun _ => (send c w).bind k) =
      .pure none := by
  cases n <;> rfl


/-! ## On the real runtime -/

/-- Perform channels with `Std.Channel`: an `Exec` handler for the runtime.
`reg` holds the channels made so far, by number. A `recv` blocks the
fiber's task until a value arrives, and a `send` on a full channel until the
value is accepted (the backpressure). Both waits end if the fiber is
interrupted, and then no value has been taken or left behind. -/
def io [Inhabited τ] (reg : IO.Ref (Array (Std.Channel τ))) : (o : (Chan τ).Op) → IO ((Chan τ).Ret o)
  | .make => do
    let ch ← Std.Channel.new
    reg.modifyGet fun chans => (⟨chans.size⟩, chans.push ch)
  | .makeBounded cap => do
    let ch ← Std.Channel.new (some cap)
    reg.modifyGet fun chans => (⟨chans.size⟩, chans.push ch)
  | .send c v => do
    let some ch := (← reg.get)[c.id]? | throw (IO.userError s!"no channel {c.id}")
    if ← ch.trySend v then return
    match ← Interrupt.current with
    | none => IO.wait (← ch.send v)
    -- A queued `send` cannot be taken back, so ask until there is room.
    | some _ => Interrupt.poll 1 (ch.trySend v)
  | .recv c => do
    let some ch := (← reg.get)[c.id]? | throw (IO.userError s!"no channel {c.id}")
    if let some v ← ch.tryRecv then return v
    match ← Interrupt.current with
    | none => IO.wait (← ch.recv)
    | some stop => Interrupt.select ch.recvSelector stop

end Chan

/-! ## Hubs: one stream, several consumers

A `Hub` hands every published value to each of its subscribers, through one
bounded channel per subscriber. `publish` waits on the fullest subscriber, so
the slowest consumer sets the producer's pace (and no buffer grows past its
capacity), as with Kyo's `Hub` and ZIO's bounded `Hub`. -/

structure Hub (τ : Type) where
  subscribers : List (ChanId τ)

namespace Hub

/-- A hub with `consumers` subscribers, each buffering at most `cap` values. -/
def make [Member (Chan τ) es] (cap consumers : Nat) : Pending es (Hub τ) := do
  let mut subs := []
  for _ in List.range consumers do
    subs := subs ++ [← Chan.makeBounded (τ := τ) cap]
  pure ⟨subs⟩

/-- Give `v` to every subscriber, waiting while any of them is full. -/
def publish [Member (Chan τ) es] (h : Hub τ) (v : τ) : Pending es Unit :=
  h.subscribers.forM fun c => Chan.send c v

/-- The `i`-th subscriber's channel. -/
def subscriber (h : Hub τ) (i : Nat) : ChanId τ := h.subscribers.getD i ⟨0⟩

end Hub

end Ele
