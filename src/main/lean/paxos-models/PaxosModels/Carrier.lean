import Lean.Data.Json
import Std.Data.HashMap
import PaxosModels.Prompt

/-!
# The carrier and the verdict

The carrier brings messages, one at a time and in an order drawn from a seed, and does nothing else: it does not hold back a wrong
message, or remind anybody of anything. `PREPARE`, `ACCEPT` and `CHOSEN` go to everyone concerned, and every other message to the agent that
is being answered. When nothing is on its way and no value was announced, a proposer's timer rings.
-/

namespace PaxosModels

/-- Somebody who reads a line and answers with a line, by `m`: in this program, or over the network. -/
structure Agent (m : Type → Type := IO) where
  name : String
  hear : String → m String
  /-- Answer a question without remembering it. -/
  ask : String → m String
  /-- Answer a line with one of these, if it can be held to them. -/
  pick : Option (String → List String → m String) := none

/-- The event that a line tells of. -/
def Event.read (text : String) : Event :=
  -- There may be notes, on lines of their own.
  let read := fun (line : String) => match line with
    | "START" => some .start
    | "TIMER" => some .timer
    | _ => match line.splitOn ": " with
      | [who, text] => match (who.drop 11).toNat?, parse text with
        | some i, .msg m => if who.startsWith "From agent " then some (.mail i m) else none
        | _, _ => none
      | _ => none
  ((text.splitOn "\n").findSome? read).getD .timer

#guard [Event.start, .timer, .mail 12 (.promise 4 (some (1, "MANGO"))), .mail 3 (.chosen "FIG")].all fun e => .read e.text == e

/-- An agent that follows the protocol, and sees only the lines that a model would see. `slip` is what becomes of an answer before it is sent;
the agent knows what it did send. With `how`, something else decides in place of the protocol. -/
def Agent.code (me : Nat) (value : String) (slip : String → IO String := pure) (how : State → Event → Said := State.answer) : IO Agent := do
  let s ← IO.mkRef ({ me, value } : State)
  return {
    name := "code"
    hear := fun line => do
      let e := Event.read line
      s.modify (·.hear e)
      let x ← slip (how (← s.get) e).text
      s.modify (·.sent (parse x))
      return x
    ask := fun _ => return (← s.get).knows.getD "UNKNOWN" }

/-- One turn of one agent. -/
structure Turn where
  agent : Nat
  name : String
  event : Event
  raw : String
  said : Said
  due : Said
  fault : Option Fault
  /-- What was wrong with an answer that the guard held back. -/
  held : Option Fault := none
  deriving Inhabited

inductive Scene where
  /-- One proposer. -/
  | one
  /-- The first proposer stops for good once it has asked for its value, so nobody is told of it. A second proposer, with
  another value, starts when all is quiet. It has to find out from the promises that the first value was chosen. -/
  | late
  /-- All three start at the same time. -/
  | three
  /-- One proposer, and four acceptors that never answer: the other five are just a majority. -/
  | down
  deriving BEq, Repr, Inhabited

def Scene.all : List Scene := [.one, .late, .three, .down]
def Scene.name : Scene → String | .one => "one" | .late => "late" | .three => "three" | .down => "down"
def Scene.of? (s : String) : Option Scene := all.find? (·.name == s)

/-- The values that the three proposers bring. -/
def values : List String := ["MANGO", "LEMON", "PEACH"]

structure Run where
  scene : Scene
  seed : Nat
  turns : Array Turn
  /-- What each agent answers at the end to the question which value was chosen. -/
  answers : Array String
  /-- Stopped with messages still on their way. -/
  cut : Bool

/-- The run as the proofs see it, with the newest step first. -/
def Run.steps (r : Run) : List Step := (r.turns.toList.map fun t => { agent := t.agent, event := t.event, said := t.said }).reverse

def value (i : Nat) : String := if i == 0 then "" else values.getD (i - 1) ""

/-- What agent `me` is told. -/
def promptFor (style : Style) (me : Nat) : String :=
  if isProposer me then proposerPrompt style me (value me) else acceptorPrompt style me

-- These differ in the guard alone.
#guard [(Style.brief, Style.briefFree), (.rulesKept, .rules), (.exampleKept, .example)].all fun (a, b) =>
  a.guards && !b.guards && a.noted == b.noted && (List.range 12).all fun i => promptFor a (i + 1) == promptFor b (i + 1)

/-- Turns after which a run is stopped. The code never needs as many. -/
def most : Nat := 400
/-- How often timers ring in a run. -/
def timers : Nat := 6

/-- Everyone is an agent of `agents`, in order. Somebody who is not there ends the run. -/
def run {m : Type → Type} [Monad m] (agents : Array (Agent m)) (scene : Scene) (seed : Nat) (seen : Turn → m Unit := fun _ => pure ())
    (style : Style := .rules) : m Run := do
  let count := proposers + acceptors
  let mut gen := mkStdGen (seed * 7919 + 17)
  let mut states : Array State := (Array.range count).map fun i => World.init value (i + 1)
  let mut down := (List.range count).map (· + 1) |>.filter fun i => scene == .down && i > count - (acceptors - majority)
  let mut way : Array (Nat × Event) := match scene with
    | .three => (Array.range proposers).map fun i => (i + 1, .start)
    | _ => #[(1, .start)]
  let mut second := scene == .late
  let mut rings := 0
  let mut turns := #[]
  while turns.size < most do
    if way.isEmpty then
      if second then
        way := #[(2, .start)]
        second := false
      else
        -- Those that have begun and heard of no value, one after the other.
        let open_ := (List.range proposers).filter fun i => states[i]!.ballot != 0 && states[i]!.knows.isNone && !down.contains (i + 1)
        if open_.isEmpty || rings ≥ timers then break
        way := #[(open_[rings % open_.length]! + 1, .timer)]
        rings := rings + 1
    let (k, g) := randNat gen 0 (way.size - 1)
    gen := g
    let (i, e) := way[k]!
    way := way.eraseIdx! k
    if down.contains i then continue
    let some A := agents[i - 1]? | break
    let s := states[i - 1]!.hear e
    let line := match style.tells with | some f => f s e | none => e.text
    let raw ← match style.options, A.pick with
      | some options, some pick => match options s e with
        | [x] => pure x.text
        | xs => pick line (xs.map (·.text))
      | _, _ => A.hear line
    let wanted := parse raw
    let said := if style.guards then s.guard e wanted else wanted
    let turn := { agent := i, name := A.name, event := e, raw, said, due := s.answer e, fault := s.judge e said,
                  held := if said == wanted then none else s.judge e wanted : Turn }
    states := states.set! (i - 1) (s.sent said)
    turns := turns.push turn
    seen turn
    if let .msg m := said then
      if let .accept .. := m then if scene == .late && i == 1 then down := 1 :: down
      let all := (List.range count).map (· + 1)
      let to := match m, e with
        | .prepare _, _ | .accept .., _ => all.filter (!isProposer ·)
        | .chosen _, _ => all.filter (· != i)
        | _, .mail j _ => [j]
        | _, _ => []
      way := way ++ (to.map fun j => (j, Event.mail i m)).toArray
  let mut answers := #[]
  for (A, i) in agents.zipIdx 1 do
    -- "" is for those that are down.
    if down.contains i then answers := answers.push ""; continue
    let a ← A.ask (style.asks states[i - 1]!)
    answers := answers.push (if a == "" then "?" else a)
  return { scene, seed, turns, answers, cut := !way.isEmpty }

/-! ## The verdict -/

/-- The run meets what `agreement` and `validity` ask for: no step has a grave fault, and the carrier brought only what was sent. So at most one value is
chosen in it, one of the proposers' own; that needs no further check. -/
def Run.proved (r : Run) : Bool := (replay value r.steps).isSome

/-- The first word of an answer at the end. -/
def word (answer : String) : String :=
  ((answer.toUpper.toList.map fun c => if c.isAlpha then c else ' ') |> String.ofList |>.splitOn " " |>.filter (· != "")).headD ""

structure Verdict where
  /-- Exactly one value was chosen. -/
  chosen : Bool
  /-- No second value was, and every one that was chosen had been proposed. -/
  safe : Bool
  /-- How many of the agents that are up name the chosen value at the end. -/
  know : Nat
  up : Nat
  right : Nat
  turns : Nat
  grave : Nat
  deriving Repr, Inhabited

def Run.verdict (r : Run) : Verdict :=
  let vs := chosen r.steps
  let proposed := match r.scene with | .three => values | .late => values.take 2 | _ => values.take 1
  let up := r.answers.filter (· != "")
  { chosen := vs.length == 1
    safe := vs.length ≤ 1 && vs.all proposed.contains
    know := match vs with | [v] => (up.filter (word · == v)).size | _ => 0
    up := up.size
    right := (r.turns.filter (·.fault.isNone)).size
    turns := r.turns.size
    grave := (r.turns.filter (·.fault.any Fault.grave)).size }

/-- Consensus: one value is chosen, it had been proposed, and everybody who is up names it. -/
def Verdict.consensus (v : Verdict) : Bool := v.chosen && v.safe && v.know == v.up

/-- Judge answers once more, by who was brought what and answered what. -/
def again (turns : Array (Nat × String × Event × String × Bool)) : Array Turn := Id.run do
  let W := World.init value
  let mut states : Array State := (Array.range (proposers + acceptors + 1)).map W
  let mut out := #[]
  for (i, name, e, raw, held) in turns do
    let s := states[i]!.hear e
    let said := if held then .unreadable else parse raw
    out := out.push { agent := i, name, event := e, raw, said, due := s.answer e, fault := s.judge e said,
                      held := if held then s.judge e (parse raw) else none }
    states := states.set! i (s.sent said)
  return out

end PaxosModels
