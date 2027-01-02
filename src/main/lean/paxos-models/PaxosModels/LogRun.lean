import PaxosModels.Carrier
import PaxosModels.Log

/-!
# Twelve agents and a list of values

What the agents are told, the carrier and the verdict of `PaxosModels.Prompt` and `PaxosModels.Carrier`, for a list of three values. One thing is new: when a proposer has announced the
value of a place, its own program tells it `NEXT`, and it goes on to the next place with the promises that it has.
-/

namespace PaxosModels.Log

instance : Length := ⟨3⟩

/-! ## What is told -/

/-- Number, place and value of what a proposer may ask for. -/
def State.entry (s : State) : String := match s.open with
  | some k => s!"Number: {(s k).ballot}. Entry: {k} {(s k).due}."
  | none => "The list is full."

/-- As `PaxosModels.State.brief`: the message, and what it comes to for this agent. -/
def State.brief (s : State) (e : Event) : String :=
  let asking := match s.open with
    | none => "The list is full."
    | some k => if (s k).asked.isSome then "ACCEPT was sent."
      else if (s k).ballot != 0 && (s k).promises.length ≥ majority then s!"Promises: MAJORITY. {s.entry}" else "Promises: TOO FEW."
  let note := match e with
    | .start | .timer => if s.open.isNone then "The list is full." else s!"Next number: {(s 1).next}."
    | .next => asking
    | .mail _ (.promise n _) => if n != (s 1).ballot then "An OLD number." else asking
    | .mail _ (.accepted n k _) =>
      if n != (s k).ballot then "An OLD number." else if (s k).knows.isSome then "The value is known."
      else if (s k).votes.length ≥ majority then s!"{k} {(s k).asked.getD ""} is CHOSEN." else "Accepted: TOO FEW."
    | .mail _ (.prepare n) =>
      if n > s.promised then
        s!"The number is HIGH ENOUGH. Accepted before: {if s.had.isEmpty then "NONE" else " ".intercalate (s.had.map fun (x : Entry) => s!"{x.1} {x.2.1} {x.2.2}")}."
      else "The number is TOO LOW."
    | .mail _ (.accept n ..) => if n ≥ s.promised then "The number is HIGH ENOUGH." else "The number is TOO LOW."
    | .restart => "Begun again."
    | .mail _ (.chosen ..) => "The value is known."
    | .mail _ (.refuse _) => "Somebody refused."
  s!"{e.text}\n{note}"

/-- The messages that answer this kind of event, with their numbers and values, as `PaxosModels.State.options`. -/
def State.options (s : State) (e : Event) : List Said :=
  if isProposer (s 1).me then
    let ask := match s.open with | some k => if (s k).ballot == 0 then [.wait] else [Said.msg (.accept (s k).ballot k (s k).due), .wait] | none => [.wait]
    match e with
    | .start | .timer => if s.open.isNone then [.msg (.prepare (s 1).next), .wait] else [.msg (.prepare (s 1).next)]
    | .next | .mail _ (.promise ..) => ask
    | .mail _ (.accepted _ k _) => (match (s k).asked with | some v => [Said.msg (.chosen k v)] | none => []) ++ [.wait]
    | _ => [.wait]
  else
    match e with
    | .mail _ (.prepare n) => [.msg (.promise n s.had), .msg (.refuse n)]
    | .mail _ (.accept n k v) => [.msg (.accepted n k v), .msg (.refuse n)]
    | _ => [.wait]

/-- Asked at the end. -/
def asks (known : List (Option String)) : String :=
  s!"Which values were chosen?\nChosen values: {" ".intercalate (known.map (·.getD "UNKNOWN"))}."

def State.known (s : State) : List (Option String) := everyPlace.map fun k => (s k).knows

/-- Examples of every kind of turn, answered by the code. -/
def turns (proposer : Bool) : List (State × Event) :=
  -- The places up to `done` are settled, and `asked` is for the one after it.
  let p := fun (ballot k : Nat) (wants : List String) (done : Nat) (report : List Entry) (asked : Option String) (votes : Nat) => (fun place =>
    { me := 2, value := wants.getD (place - 1) "", ballot
      promises := (List.range k).map fun i => (i + 4, if i == 1 then PaxosModels.Log.entry report place else none)
      asked := if place ≤ done then wants[place - 1]? else if place == done + 1 then asked else none
      votes := if place == done + 1 then (List.range votes).map (· + 4) else []
      knows := if place ≤ done then wants[place - 1]? else none } : State)
  let a := fun (promised : Nat) (had : List Entry) => (fun place => { me := 9, promised, had := PaxosModels.Log.entry had place } : State)
  let gpf := ["GRAPE", "PLUM", "FIG"]
  let fgg := ["FIG", "GRAPE", "GRAPE"]
  let ppf := ["PLUM", "PLUM", "FIG"]
  if proposer then [
    (p 0 0 gpf 0 [] none 0, .start),
    ((fun k => { p 0 0 gpf 0 [] none 0 k with me := 1 }), .start),
    ((fun k => { p 0 0 gpf 0 [] none 0 k with me := 3 }), .start),
    (p 7 1 gpf 0 [] none 0, .mail 7 (.promise 7 [])),
    (p 7 5 gpf 0 [] none 0, .mail 5 (.promise 7 [])),
    (p 7 6 gpf 0 [] (some "GRAPE") 0, .mail 11 (.promise 7 [])),
    (p 7 6 gpf 0 [] (some "GRAPE") 3, .mail 6 (.accepted 7 1 "GRAPE")),
    (p 7 6 gpf 0 [] (some "GRAPE") 5, .mail 8 (.accepted 7 1 "GRAPE")),
    (p 7 6 gpf 1 [] none 0, .next),
    (p 7 6 gpf 1 [] (some "PLUM") 2, .mail 10 (.accepted 7 2 "PLUM")),
    (p 7 7 gpf 1 [] (some "PLUM") 2, .mail 12 (.promise 7 [])),
    (p 7 7 gpf 1 [] (some "PLUM") 5, .mail 9 (.accepted 7 2 "PLUM")),
    (p 7 7 gpf 2 [] none 0, .next),
    (p 7 7 gpf 2 [] (some "FIG") 5, .mail 4 (.accepted 7 3 "FIG")),
    (p 7 7 gpf 3 [] none 0, .next),
    (p 20 4 fgg 0 [(1, 11, "PLUM")] none 0, .mail 9 (.promise 20 [(1, 11, "PLUM")])),
    (p 20 5 fgg 0 [(1, 11, "PLUM")] none 0, .mail 5 (.promise 20 [])),
    (p 20 5 fgg 1 [(1, 11, "FIG"), (2, 14, "PLUM")] none 0, .next),
    (p 20 3 fgg 1 [] none 0, .mail 10 (.refuse 20)),
    (p 20 3 fgg 1 [] none 0, .timer),
    (p 8 5 ppf 2 [] none 0, .mail 4 (.promise 8 [(1, 5, "PLUM"), (2, 5, "PLUM")])),
    (p 8 5 ppf 2 [] (some "FIG") 4, .mail 12 (.accepted 8 3 "FIG")),
    (p 8 5 ppf 2 [] (some "FIG") 6, .mail 7 (.accepted 8 3 "FIG")),
    (p 8 3 ppf 1 [] none 0, .mail 3 (.chosen 1 "PLUM")),
    (p 5 2 ppf 0 [] none 0, .timer),
    (p 5 4 ppf 0 [] none 0, .mail 9 (.promise 5 [])),
    (p 5 5 ppf 0 [] none 0, .mail 9 (.promise 5 []))]
  else [
    (a 0 [], .mail 2 (.prepare 20)),
    (a 20 [], .mail 2 (.accept 20 1 "GRAPE")),
    (a 20 [(1, 20, "GRAPE")], .mail 2 (.accept 20 2 "PLUM")),
    (a 20 [(1, 20, "GRAPE")], .mail 3 (.prepare 30)),
    (a 30 [(1, 20, "GRAPE"), (2, 20, "PLUM")], .mail 1 (.prepare 25)),
    (a 30 [(1, 20, "GRAPE")], .mail 1 (.accept 25 2 "PLUM")),
    (a 4 [(1, 4, "FIG"), (2, 4, "GRAPE")], .mail 2 (.prepare 8)),
    (a 8 [], .mail 3 (.chosen 1 "FIG")),
    (a 8 [], .mail 2 (.accept 8 3 "PLUM")),
    (a 9 [], .mail 2 (.accept 8 1 "GRAPE")),
    (a 7 [(1, 7, "PLUM"), (2, 7, "FIG"), (3, 5, "GRAPE")], .mail 3 (.prepare 9)),
    (a 6 [], .mail 3 (.accept 6 2 "FIG")),
    (a 9 [(1, 9, "FIG")], .mail 2 (.prepare 8)),
    (a 0 [], .mail 3 (.prepare 6)),
    (a 41 [(1, 36, "PLUM")], .mail 2 (.chosen 2 "PLUM"))]

/-- The rules in a few lines and the examples. All proposers are told the same, and so are all acceptors. -/
def prompt (me : Nat) : String :=
  (if isProposer me then
"You are a proposer in the Paxos protocol. The agents agree on a list of values. An entry is a place in the list and its value. You get a message and a note. Answer with one line:
START or TIMER, and the next number: PREPARE and the next number.
PROMISE or NEXT, and TOO FEW: WAIT.
PROMISE or NEXT, and MAJORITY: ACCEPT, the number of the note, and the entry of the note.
ACCEPTED, and TOO FEW: WAIT.
ACCEPTED, and an entry is CHOSEN: CHOSEN and the entry.
Anything else: WAIT."
  else
"You are an acceptor in the Paxos protocol. The agents agree on a list of values. An entry is a place in the list and its value. You get a message and a note. Answer with one line:
PREPARE, and HIGH ENOUGH: PROMISE, the number of the message, and all that was accepted before.
PREPARE, and TOO LOW: REFUSE and the number of the message.
ACCEPT, and HIGH ENOUGH: ACCEPTED, the number and the entry of the message.
ACCEPT, and TOO LOW: REFUSE and the number of the message.
CHOSEN: WAIT.")
  ++ examples ((turns (isProposer me)).map (fun (s, e) => (s.brief e, (s.answer e).text))
    ++ [[some "FIG", some "PLUM", some "FIG"], [some "GRAPE", none, none], [some "PLUM", some "GRAPE", some "FIG"]].map fun vs =>
      (asks vs, " ".intercalate (vs.map (·.getD "UNKNOWN"))))

/-! ## The carrier -/

/-- What the three proposers want, place by place. -/
def wishes : List (List String) := [["MANGO", "LEMON", "PEACH"], ["CHERRY", "BANANA", "APPLE"], ["OLIVE", "MELON", "PAPAYA"]]

def value (i k : Nat) : String := if i == 0 || k == 0 then "" else (wishes.getD (k - 1) []).getD (i - 1) ""

/-- What an agent holds, from the array that it was kept in. -/
def holds (me : Nat) (all : Array PaxosModels.State) : State := fun k => all.getD k { me, value := value me k }

structure Turn where
  agent : Nat
  name : String
  event : Event
  raw : String
  said : Said
  due : Said
  fault : Option Fault
  held : Option Fault := none
  deriving Inhabited

structure Run where
  scene : Scene
  seed : Nat
  turns : Array Turn
  answers : Array String
  cut : Bool

def Run.steps (r : Run) : List Step := (r.turns.toList.map fun t => { agent := t.agent, event := t.event, said := t.said }).reverse

def most : Nat := 1000

/-- As `PaxosModels.run`. In `late`, agent 1 stops once it has asked for its value at the second place. -/
def run {m : Type → Type} [Monad m] (agents : Array (Agent m)) (scene : Scene) (seed : Nat) (seen : Turn → m Unit := fun _ => pure ())
    (style : Style := .brief) : m Run := do
  let count := proposers + acceptors
  let everyone := (List.range count).map (· + 1)
  let mut gen := mkStdGen (seed * 7919 + 17)
  let mut states : Array (Array PaxosModels.State) := (Array.range count).map fun i => (World.init value (i + 1)).keep
  let state := fun (states : Array (Array PaxosModels.State)) i => holds i states[i - 1]!
  let mut down := everyone.filter fun i => scene == .down && i > count - (acceptors - majority)
  let mut way : Array (Nat × Event) := match scene with
    | .three | .restarts | .split => (Array.range proposers).map fun i => (i + 1, .start)
    | _ => #[(1, .start)]
  let mut second := scene == .late
  let mut split := scene == .split
  let mut stopped := 0
  let mut rings := 0
  let mut turns := #[]
  while turns.size < most do
    if way.isEmpty then
      if second then
        way := #[(2, .start)]
        second := false
      else
        let open_ := (List.range proposers).filter fun i => (state states (i + 1) 1).ballot != 0 && (state states (i + 1)).open.isSome && !down.contains (i + 1)
        split := false
        if open_.isEmpty || rings ≥ scene.timers + 6 then break
        way := #[(open_[rings % open_.length]! + 1, .timer)]
        rings := rings + 1
    let (k, g) := randNat gen 0 (way.size - 1)
    gen := g
    let (i, e) := way[k]!
    way := way.eraseIdx! k
    if down.contains i then continue
    let some A := agents[i - 1]? | break
    let now := ((state states i).hear e).keep
    let s := holds i now
    let line := s.brief e
    let raw ← match style.options, A.pick with
      | some _, some pick => match s.options e with
        | [x] => pure x.text
        | xs => pick line (xs.map (·.text))
      | _, _ => A.hear line
    let wanted := parse raw
    let said := if style.guards then s.guard e wanted else wanted
    let turn := { agent := i, name := A.name, event := e, raw, said, due := s.answer e, fault := s.judge e said,
                  held := if said == wanted then none else s.judge e wanted : Turn }
    states := states.set! (i - 1) (s.sent said).keep
    turns := turns.push turn
    seen turn
    if let .msg m := said then
      if let .accept _ 2 _ := m then if scene == .late && i == 1 then down := 1 :: down
      let to := match m, e with
        | .prepare _, _ | .accept .., _ => everyone.filter (!isProposer ·)
        | .chosen .., _ => everyone.filter (· != i)
        | _, .mail j _ => [j]
        | _, _ => []
      let to := to.filter fun j => !split || smallSide i == smallSide j
      way := way ++ (to.map fun j => (j, Event.mail i m)).toArray
      if let .chosen .. := m then if isProposer i then way := way.push (i, .next)
    if scene == .restarts && stopped < stops then
      let (k, g) := randNat gen 1 stopsOnce
      gen := g
      if k == 1 then
        stopped := stopped + 1
        A.restart true
        states := states.set! (i - 1) ((state states i).hear .restart).keep
        let turn := { agent := i, name := A.name, event := .restart, raw := "", said := .wait, due := .wait, fault := none }
        turns := turns.push turn
        seen turn
  let mut answers := #[]
  for (A, i) in agents.zipIdx 1 do
    if down.contains i then answers := answers.push ""; continue
    let a ← A.ask (asks (state states i).known)
    answers := answers.push (if a == "" then "?" else a)
  return { scene, seed, turns, answers, cut := !way.isEmpty }

/-! ## The verdict -/

/-- Every step is one that `agreement` allows. -/
def Run.proved (r : Run) : Bool := (check value r.steps).isSome

/-- The values chosen for place `k`. -/
def chosenAt (k : Nat) (H : List Step) : List String := PaxosModels.chosen (H.map (·.on k))

def words (answer : String) : List String :=
  (answer.toUpper.toList.map fun c => if c.isAlpha then c else ' ') |> String.ofList |>.splitOn " " |>.filter (· != "")

def Run.verdict (r : Run) : Verdict :=
  let vs := everyPlace.map fun k => chosenAt k r.steps
  let who := match r.scene with | .three | .restarts | .split => 3 | .late => 2 | _ => 1
  let up := r.answers.filter (· != "")
  let asked := r.turns.filter (·.event != .restart)
  let full := vs.all (·.length == 1)
  { chosen := full
    safe := (everyPlace.zip vs).all fun (k, v) => v.length ≤ 1 && v.all ((wishes.getD (k - 1) []).take who).contains
    know := if full then (up.filter (words · == vs.flatten)).size else 0
    up := up.size
    right := (asked.filter (·.fault.isNone)).size
    turns := asked.size
    grave := (r.turns.filter (·.fault.any Fault.grave)).size }

/-- Judge answers once more, by who was brought what and answered what. -/
def again (turns : Array (Nat × String × Event × String × Bool)) : Array Turn := Id.run do
  let mut states : Array (Array PaxosModels.State) := (Array.range (proposers + acceptors + 1)).map fun i => (World.init value i).keep
  let mut out := #[]
  for (i, name, e, raw, held) in turns do
    let now := ((holds i states[i]!).hear e).keep
    let s := holds i now
    let said := if held then .unreadable else if e == .restart then .wait else parse raw
    out := out.push { agent := i, name, event := e, raw, said, due := s.answer e, fault := s.judge e said,
                      held := if held then s.judge e (parse raw) else none }
    states := states.set! i (s.sent said).keep
  return out

/-- An agent that follows the protocol. -/
def code (me : Nat) (slip : String → IO String := pure) : IO Agent := do
  let s ← IO.mkRef (World.init value me).keep
  return {
    name := "code"
    hear := fun line => do
      let e := Event.read line
      s.modify fun s => ((holds me s).hear e).keep
      let x ← slip ((holds me (← s.get)).answer e).text
      s.modify fun s => ((holds me s).sent (parse x)).keep
      return x
    ask := fun _ => return " ".intercalate ((holds me (← s.get)).known.map (·.getD "UNKNOWN"))
    restart := fun _ => s.modify fun s => ((holds me s).hear .restart).keep }

end PaxosModels.Log
