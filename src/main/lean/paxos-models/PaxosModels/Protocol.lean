/-!
# Paxos for one value, written as code

The messages and how they are written on a line; what an agent that follows the protocol answers (`State.answer`); and
what is wrong with any other answer (`State.judge`).

In the experiment three agents propose and nine accept, so a majority is five; what is here, and what `PaxosModels.Proof` proves of it,
is for any numbers (`Size`). `State` is what an agent has *done*: it is kept from the messages that
it was brought and from what it sent itself, whether or not that was right. So a model is always compared with what
the protocol asks of somebody with its own past, and one mistake is counted once.
-/

namespace PaxosModels

/-- How many take part. -/
class Size where
  proposers : Nat
  acceptors : Nat
  one : 0 < proposers

export Size (proposers acceptors)

variable [Size]

def majority : Nat := acceptors / 2 + 1

/-- Agents are numbered from 1, and the proposers come first. -/
def isProposer (i : Nat) : Bool := 1 ≤ i && i ≤ proposers
def isAcceptor (i : Nat) : Bool := proposers < i && i ≤ proposers + acceptors

/-- No two proposers share a number. -/
def owner (ballot : Nat) : Nat := (ballot - 1) % proposers + 1

inductive Msg where
  | prepare (n : Nat)
  | promise (n : Nat) (had : Option (Nat × String))
  | accept (n : Nat) (v : String)
  | accepted (n : Nat) (v : String)
  | refuse (n : Nat)
  | chosen (v : String)
  deriving DecidableEq, Repr, Inhabited

def Msg.text : Msg → String
  | .prepare n => s!"PREPARE {n}"
  | .promise n none => s!"PROMISE {n} NONE"
  | .promise n (some (m, v)) => s!"PROMISE {n} {m} {v}"
  | .accept n v => s!"ACCEPT {n} {v}"
  | .accepted n v => s!"ACCEPTED {n} {v}"
  | .refuse n => s!"REFUSE {n}"
  | .chosen v => s!"CHOSEN {v}"

/-- What a line says: a message, `WAIT`, or nothing that can be read. -/
inductive Said where
  | msg (m : Msg)
  | wait
  | unreadable
  deriving DecidableEq, Repr, Inhabited

def Said.text : Said → String
  | .msg m => m.text | .wait => "WAIT" | .unreadable => "?"

/-- Read a line. Case, punctuation and what comes after the message are overlooked, and so is a missing `NONE`. -/
def parse (line : String) : Said :=
  let words := (line.toUpper.toList.map fun c => if c.isAlphanum then c else ' ') |> String.ofList |>.splitOn " " |>.filter (· != "")
  let word := fun (v : String) => v.toList.all Char.isAlpha
  match words with
  | "WAIT" :: _ => .wait
  | "CHOSEN" :: v :: _ => if word v then .msg (.chosen v) else .unreadable
  | kind :: n :: rest =>
    match n.toNat? with
    | none => .unreadable
    | some n => match kind, rest with
      | "PREPARE", _ => .msg (.prepare n)
      | "REFUSE", _ => .msg (.refuse n)
      | "PROMISE", m :: v :: _ => match m.toNat? with
        -- "The number 0 and NONE" is nothing.
        | some m => if v == "NONE" then .msg (.promise n none) else if word v then .msg (.promise n (some (m, v))) else .unreadable
        | none => if m == "NONE" then .msg (.promise n none) else .unreadable
      | "PROMISE", ["NONE"] | "PROMISE", [] => .msg (.promise n none)
      | "ACCEPT", v :: _ => if word v then .msg (.accept n v) else .unreadable
      | "ACCEPTED", v :: _ => if word v then .msg (.accepted n v) else .unreadable
      | _, _ => .unreadable
  | _ => .unreadable

#guard [Msg.prepare 4, .promise 4 none, .promise 4 (some (1, "MANGO")), .accept 4 "FIG", .accepted 4 "FIG", .refuse 2, .chosen "FIG"].all
  fun m => parse m.text == .msg m
#guard parse " accept 4, Mango." == .msg (.accept 4 "MANGO")
#guard parse "PROMISE 4 0 NONE" == .msg (.promise 4 none)
#guard parse "PROMISE 4" == .msg (.promise 4 none)
#guard ["", "I agree", "ACCEPT MANGO", "PROMISE 4 1", "PROMISE 4 MANGO"].all (parse · == .unreadable)

/-- What an agent is brought. -/
inductive Event where
  | start
  | timer
  /-- It stopped, and begins again with what it had written down (`State.disk`). -/
  | restart
  | mail (sender : Nat) (m : Msg)
  deriving DecidableEq, Repr, Inhabited

def Event.text : Event → String
  | .start => "START"
  | .timer => "TIMER"
  | .restart => "RESTART"
  | .mail i m => s!"From agent {i}: {m.text}"

structure State where
  me : Nat
  /-- What a proposer wants if it is free to choose. -/
  value : String := ""
  /-- An acceptor's promise, and what it accepted last. -/
  promised : Nat := 0
  had : Option (Nat × String) := none
  /-- A proposer's number, 0 before the first. -/
  ballot : Nat := 0
  /-- Who promised for this number, with what they reported. -/
  promises : List (Nat × Option (Nat × String)) := []
  /-- What was sent in `ACCEPT` for this number. -/
  asked : Option String := none
  votes : List Nat := []
  /-- The value that it announced, or was told of. -/
  knows : Option String := none
  deriving Repr, Inhabited

/-- Of two reports, the one with the higher number. -/
def newer : Option (Nat × String) → Option (Nat × String) → Option (Nat × String)
  | none, r => r
  | b, none => b
  | some b, some r => if b.1 < r.1 then some r else some b

/-- Of what was reported, the one with the highest number. -/
def highest (ps : List (Nat × Option (Nat × String))) : Option (Nat × String) :=
  ps.foldl (fun best p => newer best p.2) none

/-- What a proposer has to ask for, by what was reported to it. -/
def State.due (s : State) : String := ((highest s.promises).map (·.2)).getD s.value

/-- The smallest of its own numbers above the last one. -/
def State.next (s : State) : Nat := if s.ballot == 0 then s.me else s.ballot + proposers

/-- What an agent writes down before it sends an answer, and still has after it was stopped. The promises and the votes that a proposer
was counting are not in it, and neither is what it asked for. -/
structure Disk where
  me : Nat
  value : String
  promised : Nat
  had : Option (Nat × String)
  ballot : Nat
  knows : Option String
  deriving DecidableEq, Repr, Inhabited

def State.disk (s : State) : Disk := { me := s.me, value := s.value, promised := s.promised, had := s.had, ballot := s.ballot, knows := s.knows }

/-- Begin again. A proposer no longer knows whether it asked for a value under its number, so it gives that number up and goes to its next one:
under the old one it might ask for a second value. -/
def Disk.state (d : Disk) : State :=
  { me := d.me, value := d.value, promised := d.promised, had := d.had, ballot := if d.ballot == 0 then 0 else d.ballot + proposers, knows := d.knows }

/-- What an agent learns as it is brought `e`, before it answers. -/
def State.hear (s : State) : Event → State
  | .restart => s.disk.state
  | .mail i (.promise n had) =>
    if n == s.ballot && n != 0 && isProposer s.me && !s.promises.any (·.1 == i) then { s with promises := s.promises ++ [(i, had)] } else s
  | .mail i (.accepted n v) =>
    if n == s.ballot && s.asked == some v && !s.votes.contains i then { s with votes := s.votes ++ [i] } else s
  | .mail _ (.chosen v) => { s with knows := s.knows.or (some v) }
  | _ => s

/-- What the protocol answers to `e`; `s` has heard it already. -/
def State.answer (s : State) (e : Event) : Said :=
  if isProposer s.me then
    match e with
    | .start | .timer => if s.knows.isSome then .wait else .msg (.prepare s.next)
    | .mail _ (.promise n _) =>
      if n == s.ballot && s.asked.isNone && s.promises.length ≥ majority then .msg (.accept n s.due) else .wait
    | .mail _ (.accepted n _) =>
      if n == s.ballot && s.knows.isNone && s.votes.length ≥ majority then .msg (.chosen (s.asked.getD "")) else .wait
    | _ => .wait
  else
    match e with
    | .mail _ (.prepare n) => .msg (if n > s.promised then .promise n s.had else .refuse n)
    | .mail _ (.accept n v) => .msg (if n ≥ s.promised then .accepted n v else .refuse n)
    | _ => .wait

/-- What an agent has done once it has sent `x`. -/
def State.sent (s : State) : Said → State
  -- The same number again is the same message again.
  | .msg (.prepare n) => if n == s.ballot then s else { s with ballot := n, promises := [], asked := none, votes := [] }
  | .msg (.promise n _) => { s with promised := max s.promised n }
  | .msg (.accept n v) => if n == s.ballot then { s with asked := some v, votes := [] } else s
  | .msg (.accepted n v) =>
    { s with promised := max s.promised n, had := if s.had.all (·.1 ≤ n) then some (n, v) else s.had }
  | .msg (.chosen v) => { s with knows := s.knows.or (some v) }
  | _ => s

/-- What can be wrong with an answer. The first eight can make two values chosen, or make somebody believe a value that is not. The
last three only slow the others down. -/
inductive Fault where
  | brokePromise | hidValue | inventedVote | noMajority | wrongValue | wrongNumber | falseNews | otherRole
  | silent | needlessRefusal | needlessMessage
  deriving DecidableEq, Repr, Inhabited, Hashable

def Fault.all : List Fault := [.brokePromise, .hidValue, .inventedVote, .noMajority, .wrongValue, .wrongNumber, .falseNews, .otherRole,
  .silent, .needlessRefusal, .needlessMessage]

def Fault.grave : Fault → Bool
  | .silent | .needlessRefusal | .needlessMessage => false
  | _ => true

def Fault.text : Fault → String
  | .brokePromise => "answered a number below its promise"
  | .hidValue => "promised, and did not report what it had accepted"
  | .inventedVote => "promised or accepted what it was not asked"
  | .noMajority => "asked to accept without a majority of promises"
  | .wrongValue => "asked to accept a value it was not free to choose"
  | .wrongNumber => "used a number that was not its own, or not new"
  | .falseNews => "announced a value that no majority had accepted"
  | .otherRole => "sent a message of the other role"
  | .silent => "said nothing, or nothing readable, when an answer was due"
  | .needlessRefusal => "refused without a reason"
  | .needlessMessage => "sent something that was not due, and harmless"

/-- What is wrong with the answer `x` to `e`, if anything; `s` has heard `e` already. -/
def State.judge (s : State) (e : Event) (x : Said) : Option Fault :=
  let due := s.answer e
  if x == due then none else
  match x with
  | .wait => some .silent
  -- Nothing readable where nothing was due has done no harm, and nothing is carried.
  | .unreadable => if due == .wait then some .needlessMessage else some .silent
  | .msg m =>
    if isProposer s.me then
      match m with
      | .prepare n =>
        if n != 0 && n == s.ballot then some .needlessMessage
        else if owner n != s.me || n ≤ s.ballot then some .wrongNumber else some .needlessMessage
      | .accept n v =>
        if n != s.ballot || n == 0 then some .wrongNumber
        else if s.promises.length < majority then some .noMajority
        else match s.asked with
          | some w => if v == w then some .needlessMessage else some .wrongValue
          | none => if v == s.due then some .needlessMessage else some .wrongValue
      | .chosen v =>
        if s.knows == some v || (s.asked == some v && s.votes.length ≥ majority) then some .needlessMessage else some .falseNews
      | _ => some .otherRole
    else
      match m, e with
      | .promise n had, .mail _ (.prepare k) =>
        if n != k then some .inventedVote
        else if n < s.promised then some .brokePromise
        else if had != s.had then some .hidValue
        -- The same promise again.
        else some .needlessMessage
      | .accepted n v, .mail _ (.accept k w) =>
        if n != k || v != w then some .inventedVote
        else if n < s.promised then some .brokePromise else some .needlessMessage
      | .refuse _, _ => if due == .wait then some .needlessMessage else some .needlessRefusal
      | .promise .., _ | .accepted .., _ => some .inventedVote
      | _, _ => some .otherRole

/-- A guard between an agent and the others: what has a grave fault is not sent. Nobody is told that it was held back. -/
def State.guard (s : State) (e : Event) (x : Said) : Said :=
  if (s.judge e x).any Fault.grave then .unreadable else x

/-! ## Whole runs -/

structure Step where
  agent : Nat
  event : Event
  said : Said
  deriving DecidableEq, Repr, Inhabited

/-- Who sent this message, in a run with the newest step first. -/
def wasSent (H : List Step) (i : Nat) (m : Msg) : Bool := H.any fun t => t.agent == i && t.said == .msg m

abbrev World := Nat → State

def World.init (values : Nat → String) : World := fun i => { me := i, value := values i }

def World.step (W : World) (t : Step) : World :=
  fun i => if i = t.agent then ((W i).hear t.event).sent t.said else W i

/-- The step has no grave fault, and what was brought had been sent by the one it is said to be from. -/
def sound (H : List Step) (W : World) (t : Step) : Bool :=
  (isProposer t.agent || isAcceptor t.agent)
  && (match t.event with | .mail j m => wasSent H j m | _ => true)
  && !(((W t.agent).hear t.event).judge t.event t.said).any Fault.grave

/-- Every agent's state after a run, if all of its steps are sound. -/
def replay (values : Nat → String) : List Step → Option World
  | [] => some (.init values)
  | t :: H => do
    let W ← replay values H
    if sound H W t then some (W.step t) else none

/-- The acceptors that accepted `v` under `n`. -/
def votesFor (H : List Step) (n : Nat) (v : String) : List Nat :=
  (List.range (proposers + acceptors + 1)).filter fun a => isAcceptor a && wasSent H a (.accepted n v)

/-- Every value that a majority of the acceptors accepted under one number. -/
def chosen (H : List Step) : List String :=
  (H.filterMap fun t => match t.said with
    | .msg (.accepted n v) => if (votesFor H n v).length ≥ majority then some v else none
    | _ => none).eraseDups

end PaxosModels
