import Ele
import ServeSim.Machine
import ServeSim.Traffic

/-!
# Servers as programs on Ele

Each server is a fiber: it takes what is waiting, sleeps for as long as the pass would
take, and hands out the tokens. Another fiber brings the requests, and one more carries
each cache over the link. On `Async.run`'s clock a sleep takes no time, so an hour of
traffic takes seconds, and a run depends on nothing but its input.

| Plan | Who reads the prompts |
|---|---|
| `mixed n chunk` | each of `n` machines reads and writes; a pass takes at most `chunk` tokens of prompts beside the texts it writes |
| `split p d` | `p` machines read, at most `piece` tokens a pass, and send the keys and values to `d` that write |

What is idealized: a router knows how much work each server has; a prompt's stored part is
in store everywhere, so only what was computed is sent; an answer's length is known when
its memory is set aside.
-/

namespace ServeSim

open Ele

inductive Plan where
  | mixed (machines chunk : Nat)
  | split (readers writers : Nat) (piece : Nat := 4096)
  deriving Repr, BEq, Inhabited

def Plan.machines : Plan → Nat
  | .mixed n _ => n
  | .split p d _ => p + d

def Plan.name : Plan → String
  | .mixed _ c => s!"chunks of {c}"
  | .split p d _ => s!"split {p}:{d}"

/-- What happened to a request, in microseconds. -/
structure Outcome where
  arrived : Nat := 0
  first : Nat := 0
  last : Nat := 0
  /-- Tokens handed out. -/
  got : Nat := 0
  /-- The longest wait between two of them. -/
  gap : Nat := 0
  deriving Inhabited, Repr

/-- A request in a server's hands. -/
structure Text where
  id : Nat
  req : Request
  /-- Rows of keys and values it has here. -/
  rows : Nat
  /-- Tokens written. -/
  wrote : Nat := 0
  /-- What has happened to it so far. -/
  past : Outcome := {}
  deriving Inhabited

def Text.done (t : Text) : Bool := t.req.answer ≤ t.wrote

structure Server where
  /-- Arrived, and no memory set aside yet. -/
  waiting : Array Text := #[]
  /-- Prompts being read, oldest first. -/
  reading : Array Text := #[]
  /-- Texts being written. -/
  writing : Array Text := #[]
  /-- Tokens that memory is set aside for. -/
  held : Nat := 0
  /-- Asleep until something comes. -/
  idle : Bool := false
  /-- Its link is busy until then. -/
  link : Nat := 0
  /-- Time in passes, their number, and the most tokens held. -/
  busy : Nat := 0
  passes : Nat := 0
  peak : Nat := 0
  deriving Inhabited

structure World where
  servers : Array Server
  /-- What happened to the requests that are done, the latest first. -/
  ended : List (Nat × Outcome) := []
  deriving Inhabited

structure Setup where
  model : Model
  machine : Machine
  plan : Plan
  /-- Bytes per second from a reading machine to a writing one. -/
  link : Float := 50e9
  /-- Texts that a server writes at once, at most. -/
  batch : Nat := 256

/-- Tokens of keys and values that fit beside the weights. -/
def Setup.room (s : Setup) : Nat := ((s.machine.memory - s.model.weights) / s.model.kv).toUInt64.toNat

/-- What a text will need here at most: a reading machine never holds the answer. -/
def need (reader : Bool) (r : Request) : Nat :=
  if reader then r.prompt else r.prompt + r.answer

abbrev Fx := [Async, Chan Unit, Var World]

/-- Take texts from `waiting` while there is room, in order. One that would never fit is
taken when the server is empty, so that it cannot block the rest for ever. -/
def Server.admit (s : Setup) (reader : Bool) (v : Server) : Server := Id.run do
  let mut v := v
  let mut k := 0
  for t in v.waiting do
    let need := need reader t.req
    if !(v.held + need ≤ s.room || v.held == 0) then break
    if v.reading.size + v.writing.size ≥ s.batch then break
    v := { v with held := v.held + need }
    if t.wrote == 0 then v := { v with reading := v.reading.push t }
    else v := { v with writing := v.writing.push t }
    k := k + 1
  if k == 0 then return v
  return { v with waiting := v.waiting.extract k v.waiting.size, peak := max v.peak v.held }

/-- The pieces of prompts for the next pass, at most `chunk` tokens in all, oldest prompt
first: for each of the first prompts in `reading`, how many tokens. -/
def Server.pieces (chunk : Nat) (v : Server) : Array Nat := Id.run do
  let mut left := chunk
  let mut out := #[]
  for t in v.reading do
    if left == 0 then break
    let n := min left (t.req.prompt - t.rows)
    out := out.push n
    left := left - n
  return out

def Server.work (v : Server) (pieces : Array Nat) : Work :=
  { writes := v.writing.map fun t => t.rows + 1
    reads := (v.reading.zip pieces).map fun (t, n) => (t.rows, n) }

def Outcome.token (o : Outcome) (now : Nat) : Outcome :=
  { o with first := if o.got == 0 then now else o.first, last := now, got := o.got + 1,
           gap := if o.got == 0 then 0 else max o.gap (now - o.last) }

/-- The end of a pass at `now`: every text in it has one more token, and prompts that are
read have their first. With `reader`, those leave: they are returned with the time at
which their keys and values have arrived. -/
def Server.finish (s : Setup) (reader : Bool) (pieces : Array Nat) (now took : Nat) (v : Server)
    (ended : List (Nat × Outcome)) : Server × List (Nat × Outcome) × Array (Text × Nat) := Id.run do
  let mut ended := ended
  let mut held := v.held
  let mut link := v.link
  let mut writing := Array.emptyWithCapacity (v.writing.size + 1)
  let mut reading := Array.emptyWithCapacity v.reading.size
  let mut sent := #[]
  for t in v.writing do
    let t := { t with rows := t.rows + 1, wrote := t.wrote + 1, past := t.past.token now }
    if t.done then
      held := held - need reader t.req
      ended := (t.id, t.past) :: ended
    else writing := writing.push t
  for i in [0:v.reading.size] do
    let t := v.reading[i]!
    let n := pieces[i]?.getD 0
    let t := { t with rows := t.rows + n }
    -- Each piece is sent when it is read, after what is on the link already.
    if reader && n > 0 && t.req.answer > 1 then
      link := max link now + (n.toFloat * s.model.kv / s.link * 1e6).ceil.toUInt64.toNat
    if t.rows < t.req.prompt then reading := reading.push t
    else
      let t := { t with wrote := 1, past := t.past.token now }
      if t.done then
        held := held - need reader t.req
        ended := (t.id, t.past) :: ended
      else if reader then
        held := held - need reader t.req
        sent := sent.push (t, link)
      else writing := writing.push t
  return ({ v with reading, writing, held, link, busy := v.busy + took, passes := v.passes + 1 }, ended, sent)

/-- How much a server has to do, for the router: prompt tokens to read, and texts held. -/
def Server.load (v : Server) : Nat :=
  let unread := fun (a : Array Text) => a.foldl (fun n t => n + (t.req.prompt - t.rows)) 0
  unread v.waiting + unread v.reading + 32 * (v.waiting.size + v.writing.size)

/-- The server from `lo` to `hi - 1` with the least to do. -/
def World.least (w : World) (lo hi : Nat) : Nat :=
  (List.range' lo (hi - lo)).foldl (fun b i => if w.servers[i]!.load < w.servers[b]!.load then i else b) lo

/-- Put a text before a server, and wake it if it sleeps. -/
def deliver (bells : Array (ChanId Unit)) (i : Nat) (t : Text) : Pending Fx Unit := do
  let w ← Var.get (σ := World)
  let idle := w.servers[i]!.idle
  Var.update (σ := World) fun w => { w with servers := w.servers.modify i fun v =>
    { v with waiting := v.waiting.push t, idle := false } }
  if idle then Chan.send (bells[i]?.getD ⟨0⟩) () else pure ()

/-- Bring every text to a server between `lo` and `hi`, each at its time. -/
def bring (bells : Array (ChanId Unit)) (lo hi : Nat) : List (Text × Nat) → Pending Fx Unit
  | [] => pure ()
  | (t, at') :: rest => do
    let now ← Async.now
    if now < at' then Async.sleep (at' - now) else pure ()
    let w ← Var.get (σ := World)
    deliver bells (w.least lo hi) t
    bring bells lo hi rest

/-- Server `i`, for at most `fuel` rounds. A reader sends what it has read to the servers
from `lo` to `hi - 1`. -/
def serve (s : Setup) (bells : Array (ChanId Unit)) (i chunk : Nat) (to : Option (Nat × Nat)) :
    Nat → Pending Fx Unit
  | 0 => pure ()
  | fuel + 1 => do
    let reader := to.isSome
    let w ← Var.updateGet (σ := World) fun w => { w with servers := w.servers.modify i (·.admit s reader) }
    let v := w.servers[i]!
    let pieces := v.pieces chunk
    let took := passTime s.model s.machine (v.work pieces)
    if took == 0 then
      Var.update (σ := World) fun w => { w with servers := w.servers.modify i ({ · with idle := true }) }
      Chan.recv (bells[i]?.getD ⟨0⟩)
      serve s bells i chunk to fuel
    else
      Async.sleep took
      let now ← Async.now
      let w ← Var.get (σ := World)
      let (v, ended, sent) := w.servers[i]!.finish s reader pieces now took w.ended
      Var.set (σ := World) { servers := w.servers.set! i v, ended }
      match to with
      | some (lo, hi) => sendAll lo hi sent.toList
      | none => pure ()
      serve s bells i chunk to fuel
where
  sendAll (lo hi : Nat) : List (Text × Nat) → Pending Fx Unit
    | [] => pure ()
    | x :: rest => do Async.fork (bring bells lo hi [x]); sendAll lo hi rest

def cluster (s : Setup) (rs : List Request) (fuel : Nat) : Pending Fx Unit := do
  let n := s.plan.machines
  let bells ← makeBells n
  let start : Nat → Pending Fx Unit := fun i => match s.plan with
    | .mixed _ chunk => serve s bells i chunk none fuel
    | .split p d piece => if i < p then serve s bells i piece (some (p, p + d)) fuel else serve s bells i 0 none fuel
  forkAll start n
  let texts := rs.zipIdx.map fun (r, id) => (({ id, req := r, rows := r.stored, past := { arrived := r.at' } } : Text), r.at')
  bring bells 0 (match s.plan with | .mixed n _ => n | .split p _ _ => p) texts
where
  makeBells : Nat → Pending Fx (Array (ChanId Unit))
    | 0 => pure #[]
    | n + 1 => do return (← makeBells n).push (← Chan.make)
  forkAll (start : Nat → Pending Fx Unit) : Nat → Pending Fx Unit
    | 0 => pure ()
    | n + 1 => do Async.fork (start n); forkAll start n

/-- Serve the requests, and say what happened to each and to each server. The run ends when
all servers sleep. -/
def simulate (s : Setup) (rs : Array Request) : World :=
  let world : World := { servers := Array.replicate s.plan.machines {} }
  let fuel := 1000000000
  (cluster s rs.toList fuel |> Chan.run Unit fuel |> Var.run world |> Pending.run).1

/-- What happened to each of the requests `rs`, in their order. -/
def World.outcomes (w : World) (rs : Array Request) : Array Outcome :=
  w.ended.foldl (fun os (id, o) => os.set! id o) (rs.map fun r => { arrived := r.at' })

end ServeSim
