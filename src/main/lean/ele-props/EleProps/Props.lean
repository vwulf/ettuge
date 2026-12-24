import EleProps.Prog

/-!
# The properties

Each is a `Bool` function of random inputs, checked by `EleProps.Main` on as
many of them as asked. The first group is about the scheduler, with random
programs (`EleProps.Prog`); the second about the pieces a client is made of.
-/

namespace EleProps
open Ele Plausible

/-! ## Any program -/

def count (es : List Event) (what at_ : String) : Nat := (es.filter fun e => e.what == what && e.at_ == at_).length

/-- Every block entered was left exactly once, through its finalizer, after
it was entered; and no finalizer ran twice. -/
def finalizedOnce (es : List Event) : Bool :=
  es.zipIdx.all fun (e, i) => match e.what with
    | "open" => count (es.drop i) "close" e.at_ == 1
    | "close" => count es "close" e.at_ == 1
    | _ => true

/-- Once a timeout has said `late`, nothing under it does anything more,
except for finalizers. -/
def silentAfterLate (es : List Event) : Bool :=
  es.zipIdx.all fun (e, i) => e.what != "late" ||
    (es.drop (i + 1)).all fun e' => e'.what == "close" || !e'.at_.startsWith (e.at_ ++ "t")

/-- Blocks are closed from the inside out: a finalizer runs after those of all
the blocks inside its own, except in fibers that were forked. -/
def insideOut (es : List Event) : Bool :=
  es.zipIdx.all fun (e, i) => e.what != "close" ||
    es.all fun e' => e'.what != "open" || !e'.at_.startsWith (e.at_ ++ "e")
      || (e'.at_.drop (e.at_.length + 1)).contains 'f' || count (es.take i) "close" e'.at_ == 1

/-- Virtual time never goes back. -/
def timeForward (es : List Event) : Bool := (es.zip (es.drop 1)).all fun (a, b) => a.time ≤ b.time

/-- The scheduler finishes every program, with all four of the above. -/
def scheduler (p : Prog) : Bool := match p.events with
  | none => false
  | some es => finalizedOnce es && insideOut es && silentAfterLate es && timeForward es

/-- How long each timeout took: the limit's node, its `enter` and its end. -/
def timeouts (es : List Event) : List (Event × Event) :=
  (es.filter (·.what == "enter")).filterMap fun e =>
    (es.find? fun e' => e'.at_ == e.at_ && ["done", "late", "failed"].contains e'.what).map (e, ·)

/-- The limits in a program, by path. -/
def limits (at_ : String) : Prog → List (String × Nat)
  | .seq p q => limits (at_ ++ "l") p ++ limits (at_ ++ "r") q
  | .fork p => limits (at_ ++ "f") p
  | .timeout ms p => (at_, ms) :: limits (at_ ++ "t") p
  | .ensuring p => limits (at_ ++ "e") p
  | _ => []

/-- A timeout ends by its deadline, and one that was `late` ends exactly at
it. (Finalizers here take no time.) -/
def onTime (p : Prog) : Bool := match p.events with
  | none => false
  | some es => (timeouts es).all fun (a, b) => match (limits "" p).lookup a.at_ with
    | some ms => b.time ≤ a.time + ms && (b.what != "late" || b.time == a.time + ms)
    | none => false

/-! ## One timeout against arithmetic -/

/-- Sleeps under a limit, each followed by a word: what is said is what fits,
and the work is done if all of it does. -/
def sleepsUnderLimit (ms : Nat) (ds : List Nat) : Bool :=
  let ds := ds.map (· + 1)
  let work : Prog := ds.foldr (fun d p => .seq (.seq (.sleep d) .say) p) .say
  let ends := (ds.foldl (fun (t, acc) d => (t + d, acc ++ [t + d])) (0, [])).2
  match (Prog.timeout ms work).events with
  | none => false
  | some es =>
    let said := (es.filter (·.what == "say")).map (·.time)
    let total := ends.getLast?.getD 0
    if total ≤ ms then said == ends ++ [total] && (es.getLast?.map (·.what)) == some "done"
    else said == ends.filter (· ≤ ms) && es.getLast? == some { what := "late", at_ := "", time := ms }

/-! ## Fibers -/

/-- `collectAll` answers in order, in the time of the slowest, or raises the
first failure by position. A task `(d, false)` fails after `d` ms. -/
def collects (xs : List (Nat × Bool)) : Bool :=
  let go : Pending [Async, Slots (Except String Nat), Abort String] (List Nat × Nat) := do
    let rs ← Async.collectAll String (xs.zipIdx.map fun ((d, ok), i) => do
      Async.sleep d
      if ok then pure (d * 2) else Abort.fail (toString i))
    pure (rs, ← Async.now)
  let want : Except String (List Nat × Nat) := match xs.zipIdx.find? (!·.1.2) with
    | some (_, i) => .error (toString i)
    | none => .ok (xs.map (·.1 * 2), xs.foldl (fun m x => max m x.1) 0)
  match go |> Async.run 100000 |> Var.run ([] : List (Nat × Except String Nat)) |> Abort.run String |> Pending.run, want with
  | .ok ([], some r), .ok w => r == w
  | .error e, .error w => e == w
  | _, _ => false

/-- Producers share a channel of capacity `cap` with one consumer that may be
slow: every value arrives once, and each producer's in the order sent. -/
def delivers (cap : Nat) (slow : List Nat) (producers : List Nat) : Bool :=
  let total := producers.foldl (· + ·) 0
  let go : Pending [Async, Chan (Nat × Nat)] (List (Nat × Nat)) := do
    let c ← Chan.makeBounded cap
    for (n, p) in producers.zipIdx do
      Async.fork do for i in [0:n] do Chan.send c (p, i); if i % 3 == p % 3 then Async.yield
    (List.range total).mapM fun i => do
      Async.sleep (slow.getD i 0)
      Chan.recv c
  match go |> Chan.run (Nat × Nat) 200000 |> Pending.run with
  | none => false
  | some got => producers.zipIdx.all fun (n, p) => (got.filter (·.1 == p)).map (·.2) == List.range n

/-- What `permits` keeps track of. -/
structure Inside where
  now   : Nat := 0
  most  : Nat := 0
  /-- Jobs whose timeout has returned. -/
  over  : List Nat := []
  /-- A job got in after that. -/
  ghost : Bool := false
  /-- A timeout returned after its deadline. -/
  late  : Bool := false

/-- Fibers that use a semaphore of one to three permits for a random time, each
under a random timeout, which ends in time also for a fiber waiting for a
permit: never more inside than there are permits, none let in after its timeout, and at the end every permit is back. -/
def permits (k : Nat) (jobs : List (Nat × Nat)) : Bool :=
  let k := k % 3 + 1
  let go : Pending [Async, Chan Unit, Slots (Except String Unit), Var Inside, Abort String] Bool := do
    let sem ← Semaphore.make k
    for ((hold, limit), i) in jobs.zipIdx do
      Async.fork do
        let t0 ← Async.now
        let _ ← Async.timeout String limit <| sem.withPermit <|
          Async.ensuring (Var.update (σ := Inside) fun s => { s with now := s.now - 1 }) do
            Var.update (σ := Inside) fun s =>
              { s with now := s.now + 1, most := max s.most (s.now + 1), ghost := s.ghost || s.over.contains i }
            Async.sleep hold
        let t1 ← Async.now
        Var.update (σ := Inside) fun s => { s with over := i :: s.over, late := s.late || t1 > t0 + limit }
    Async.awaitAll
    let rec takeAll : Nat → Pending _ Unit
      | 0 => pure ()
      | n + 1 => sem.withPermit (takeAll n)
    takeAll k
    pure true
  match go |> Chan.run Unit 200000 |> Var.run ([] : List (Nat × Except String Unit)) |> Var.run ({} : Inside)
      |> Abort.run String |> Pending.run with
  | .ok (s, _, some true) => s.now == 0 && s.most ≤ k && !s.ghost && !s.late
  | _ => false

/-! ## Retries, rate limits -/

/-- An attempt that fails `fails` times and then works: `retry` makes the
attempts the schedule allows, waits as it says, and answers with the first
success or the last failure. -/
def retries (fails limit base cap : Nat) : Bool :=
  let s := (Schedule.exponential base limit).capped cap
  let go : Pending [Clock, Random, Var Nat] (Except Nat Nat) :=
    Retry.retry s (fun _ => .retry) fun n => do
      Var.update (· + 1)
      pure (if n < fails then .error n else .ok n)
  let (made, t, r) := go |> Clock.runTest 0 |> Random.runSeeded 1 |> Var.run 0 |> Pending.run
  let retried := min fails limit
  made == retried + 1 && t == (s.delays.take retried).foldl (· + ·) 0 &&
    (match r with | .ok n => fails ≤ limit && n == fails | .error n => limit < fails && n == limit)

/-- The limiter never starts more in a window than the bucket holds. -/
def rateHolds (perSecond burst : Nat) (naps : List Nat) : Bool :=
  let g := Gcra.perSecond (perSecond % 50 + 1) (burst % 5 + 1)
  let go : Pending [Clock, RateLimiter] (List Nat) := naps.mapM fun d => do
    Clock.sleep d
    RateLimiter.limited Clock.now
  let starts := (go |> Clock.runTest 0 |> Var.run g |> Pending.run).2.2
  starts.zipIdx.all fun (t, i) => starts.zipIdx.all fun (u, j) => j ≤ i || t + (j - i) * g.interval ≤ u + g.tolerance

/-! ## Text -/

/-- Characters that matter to line and event parsers, and multi-byte ones. -/
def textOf (ns : List Nat) : String :=
  let alphabet := #['a', 'b', ' ', ':', '\n', '\r', '\n', 'ಎ', 'ಲ', 'ೆ', '€', '𝔼', 'd', '"']
  String.ofList (ns.map fun n => alphabet[n % alphabet.size]!)

/-- A body cut into chunks anywhere, also inside a character, gives the lines
of the uncut body, which are the proved model's. -/
def linesUncut (ns cuts : List Nat) : Bool :=
  let body := (textOf ns).toUTF8
  let rec chunks (b : ByteArray) : List Nat → List ByteArray
    | [] => [b]
    | c :: cs => let n := c % 7; b.extract 0 n :: chunks (b.extract n b.size) cs
  let got := Lines.ofChunks (chunks body cuts)
  got == Lines.ofChunks [body] && got == (Lines.Model.feed {} body.toList).lines

/-- Server-Sent Events survive being written and read, whatever their data. -/
def sseRoundTrip (evs : List (Nat × List Nat)) : Bool :=
  let evs : List Sse.Event := evs.map fun (n, ns) =>
    { event := if n % 2 == 0 then "message" else s!"e{n}", data := (textOf ns).replace "\r" "",
      id := if n % 3 == 0 then some (toString n) else none }
  Sse.parse (Sse.render evs) == evs

/-- A normalized path is a fixed point, and has no way out. -/
def pathNormal (ns : List Nat) : Bool :=
  let segs := #["a", "b", "..", ".", "", "c.d", "..."]
  match Files.Path.normalize ("/".intercalate (ns.map fun n => segs[n % segs.size]!)) with
  | none => true
  | some p => Files.Path.normalize (Files.Path.render p) == some p && p.all fun s => s != ".." && s != "." && s != ""

/-! ## The runtime against the model

The same program on real threads. Without a timeout, a program does the same
things in both, up to the order of fibers; with one, what is done depends on
real time, but the finalizers and the silence after `late` must hold. -/

def sameAsModel (p : Prog) : IO Bool := do
  let some real ← p.eventsIO | return false
  let safe := (real.all fun e => e.what != "open" || count real "close" e.at_ == 1)
    && (real.all fun e => e.what != "close" || count real "close" e.at_ == 1) && insideOut real && silentAfterLate real
  if p.any (· matches .timeout _ _) then return safe
  let some model := p.events | return false
  let names := fun (es : List Event) => (es.map fun e => e.what ++ " " ++ e.at_).mergeSort
  return safe && names real == names model

/-! ## Real runs, replayed

The trace of a real run must be one that the model allows, to the end; then the
laws of `Ele.TraceLaws` hold for that run. And the check must have teeth: the
same trace with something wrong in it must be refused. -/

/-- Traces with something wrong: one event missing or doubled, or a fiber's
end moved to after everything else. Only events of fibers that were not
interrupted: one that was could have been stopped a little earlier, so a trace
without its last operation may be a possible run. -/
def broken (p : Prog) (tr : Tr) : List Tr :=
  match Trace.replay rules (p.main |> Abort.run String) tr with
  | none => []
  | some s =>
    let whole := fun n => match s.fibers n with | some g => g.stop == .no | none => false
    (tr.zipIdx.filter fun (e, _) => whole e.who).flatMap fun (e, i) =>
      let without := tr.take i ++ tr.drop (i + 1)
      [without, tr.take i ++ e :: tr.drop i] ++
        match e with | .ended n => if n == 0 then [] else [without ++ [e]] | _ => []

/-- What is wrong with a real run of `p`, if anything. -/
def replays (p : Prog) : IO (Option String) := do
  let log ← p.logIO
  let some tr := (Trace.linearize rules (p.main |> Abort.run String) log).trace
    | return some s!"no order of its operations explains this run:\n  {"\n  ".intercalate (log.map toString)}"
  if let some w := p.refused tr then return some w
  match (broken p tr).find? fun bad => (p.refused bad).isNone with
  | some bad => return some s!"a broken trace was allowed:\n  {"\n  ".intercalate (bad.map toString)}"
  | none => return none

end EleProps
