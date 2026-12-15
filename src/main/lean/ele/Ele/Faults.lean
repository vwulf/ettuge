import Ele.Http
import Ele.Random

/-!
# Fault injection

Chaos for the `Http` effect, so retries, timeouts and cleanup are exercised
on purpose rather than waiting for a bad day. Faults are drawn from the
`Random` effect in the pure model (so a seed replays a run exactly) and from
a seeded generator at the `IO` edge.

- `Http.faulty f x` makes a fraction of `x`'s requests fail with a transient
  status (503 by default, which the retry classifier retries) or a transport
  error, and can cut streams short mid-body.
- `Http.faultyIO seed f io` wraps any real `Http` handler the same way. The
  command-line tools turn it on with `ELE_FAULTS=pct` (and `ELE_FAULTS_SEED`).
- `Faults.sweep seeds check` runs a seeded check over many seeds: a small,
  dependency-free stand-in for property testing, reporting the seeds that
  fail.
-/

namespace Ele

/-- What to inject, in percent of operations. -/
structure Faults where
  /-- Requests (`send`, `openStream`) answered with `status` instead. -/
  failPct : Nat := 0
  /-- Of those failures, the percentage that are transport errors instead. -/
  transportPct : Nat := 0
  /-- The status of an injected failure. -/
  status : Nat := 503
  /-- Stream reads (`next`) cut short with a transport error. -/
  cutPct : Nat := 0
  deriving Repr, Inhabited

namespace Faults

def none : Faults := {}

/-- The injected failure for a request, from two draws below 100. -/
def failure (f : Faults) (roll kind : Nat) : Option HttpError :=
  if roll < f.failPct then
    some (if kind < f.transportPct then .transport "injected fault"
          else .status f.status "injected fault" [])
  else Option.none

/-- Whether a stream read is cut, from a draw below 100. -/
def cut (f : Faults) (roll : Nat) : Option HttpError :=
  if roll < f.cutPct then some (.transport "injected stream cut") else Option.none

/-- The seeds in `seeds` for which `check` fails. -/
def sweep (seeds : List Nat) (check : Nat → Bool) : List Nat := seeds.filter (!check ·)

end Faults

namespace Http
variable {es es' : List Sig} {α : Type}

/-- Inject `f`'s faults into the `Http` operations of `x`, drawing from
`Random`. An injected fault answers the operation itself, so the real
handler never sees that request. -/
def faulty [Remove Random es es'] (f : Faults) : Pending (Http :: es) α → Pending (Http :: es) α
  | .pure a => .pure a
  | .suspend (.inl op) k =>
    match op, k with
    | .send r, k =>
      (Random.nat 100).bind fun roll => (Random.nat 100).bind fun kind =>
        match f.failure roll kind with
        | some e => faulty f (k (.error e))
        | Option.none => .suspend (.inl (.send r)) fun x => faulty f (k x)
    | .openStream r, k =>
      (Random.nat 100).bind fun roll => (Random.nat 100).bind fun kind =>
        match f.failure roll kind with
        | some e => faulty f (k (.error e))
        | Option.none => .suspend (.inl (.openStream r)) fun x => faulty f (k x)
    | .next s, k =>
      (Random.nat 100).bind fun roll =>
        match f.cut roll with
        | some e => faulty f (k (.error e))
        | Option.none => .suspend (.inl (.next s)) fun x => faulty f (k x)
    | .read s, k =>
      (Random.nat 100).bind fun roll =>
        match f.cut roll with
        | some e => faulty f (k (.error e))
        | Option.none => .suspend (.inl (.read s)) fun x => faulty f (k x)
    | .close s, k => .suspend (.inl (.close s)) fun x => faulty f (k x)
  | .suspend (.inr u) k => .suspend (.inr u) fun x => faulty f (k x)

/-- Law: with no faults configured, a request goes through unchanged, after
the two draws. -/
theorem faulty_none_send [Remove Random es es'] (r : Request)
    (k : Except HttpError Response → Pending (Http :: es) α) :
    faulty Faults.none (.suspend (show Union (Http :: es) from Sum.inl (HttpOp.send r)) k) =
      (Random.nat 100).bind fun _ => (Random.nat 100).bind fun _ =>
        .suspend (show Union (Http :: es) from Sum.inl (HttpOp.send r)) fun x => faulty Faults.none (k x) := by
  rw [faulty.eq_def]; simp [Faults.failure, Faults.none]

/-- Wrap a real `Http` handler with `f`'s faults, drawing from a generator
seeded with `seed` (shared by all fibers). -/
def faultyIO (seed : Nat) (f : Faults) (inner : (o : Http.Op) → IO (Http.Ret o)) :
    IO ((o : Http.Op) → IO (Http.Ret o)) := do
  let gen ← IO.mkRef (mkStdGen seed)
  let draw : IO Nat := gen.modifyGet fun g => let (n, g') := randNat g 0 99; (n, g')
  pure fun
    | .send r => do
      match f.failure (← draw) (← draw) with
      | some e => pure (.error e)
      | Option.none => inner (.send r)
    | .openStream r => do
      match f.failure (← draw) (← draw) with
      | some e => pure (.error e)
      | Option.none => inner (.openStream r)
    | .next s => do
      match f.cut (← draw) with
      | some e => pure (.error e)
      | Option.none => inner (.next s)
    | .read s => do
      match f.cut (← draw) with
      | some e => pure (.error e)
      | Option.none => inner (.read s)
    | .close s => inner (.close s)

/-- Faults from the environment: `ELE_FAULTS=pct` fails that percentage of
requests (503s), `ELE_FAULTS_CUT=pct` cuts that percentage of stream reads,
and `ELE_FAULTS_SEED` seeds the draws (default 1). `none` when off. -/
def faultsFromEnv : IO (Option (Nat × Faults)) := do
  let num (k : String) : IO Nat := do pure (((← IO.getEnv k).bind (·.toNat?)).getD 0)
  let fail ← num "ELE_FAULTS"
  let cut ← num "ELE_FAULTS_CUT"
  if fail == 0 && cut == 0 then return Option.none
  let seed := ((← IO.getEnv "ELE_FAULTS_SEED").bind (·.toNat?)).getD 1
  pure (some (seed, { failPct := fail, cutPct := cut }))

/-- `io` with any faults the environment asks for. -/
def ioWithFaults (streams : Streams) : IO ((o : Http.Op) → IO (Http.Ret o)) := do
  match ← faultsFromEnv with
  | Option.none => pure (io streams)
  | some (seed, f) =>
    IO.eprintln s!"[faults] injecting {f.failPct}% request failures, {f.cutPct}% stream cuts (seed {seed})"
    faultyIO seed f (io streams)

end Http
end Ele
