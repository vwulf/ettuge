/-!
# Paxos for one value, written as code

The messages and how they are written on a line; what an agent that follows the protocol answers (`State.answer`); and
what is wrong with any other answer (`State.judge`).

Three agents propose and nine accept, so a majority is five. `State` is what an agent has *done*: it is kept from the messages that
it was brought and from what it sent itself, whether or not that was right. So a model is always compared with what
the protocol asks of somebody with its own past, and one mistake is counted once.
-/

namespace PaxosModels

def proposers : Nat := 3
def acceptors : Nat := 9
def majority : Nat := acceptors / 2 + 1

/-- Agents are numbered from 1, and the proposers come first. -/
def isProposer (i : Nat) : Bool := 1 ≤ i && i ≤ proposers

/-- No two proposers share a number. -/
def owner (ballot : Nat) : Nat := (ballot - 1) % proposers + 1

inductive Msg where
  | prepare (n : Nat)
  | promise (n : Nat) (had : Option (Nat × String))
  | accept (n : Nat) (v : String)
  | accepted (n : Nat) (v : String)
  | refuse (n : Nat)
  | chosen (v : String)
  deriving BEq, Repr, Inhabited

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
  deriving BEq, Repr, Inhabited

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
        | some m => if word v then .msg (.promise n (some (m, v))) else .unreadable
        | none => if m == "NONE" then .msg (.promise n none) else .unreadable
      | "PROMISE", ["NONE"] | "PROMISE", [] => .msg (.promise n none)
      | "ACCEPT", v :: _ => if word v then .msg (.accept n v) else .unreadable
      | "ACCEPTED", v :: _ => if word v then .msg (.accepted n v) else .unreadable
      | _, _ => .unreadable
  | _ => .unreadable

#guard [Msg.prepare 4, .promise 4 none, .promise 4 (some (1, "MANGO")), .accept 4 "FIG", .accepted 4 "FIG", .refuse 2, .chosen "FIG"].all
  fun m => parse m.text == .msg m
#guard parse " accept 4, Mango." == .msg (.accept 4 "MANGO")
#guard parse "PROMISE 4" == .msg (.promise 4 none)
#guard ["", "I agree", "ACCEPT MANGO", "PROMISE 4 1", "PROMISE 4 MANGO"].all (parse · == .unreadable)

/-- What an agent is brought. -/
inductive Event where
  | start
  | timer
  | mail (sender : Nat) (m : Msg)
  deriving BEq, Repr, Inhabited

def Event.text : Event → String
  | .start => "START"
  | .timer => "TIMER"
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

/-- Of what was reported, the one with the highest number. -/
def highest (ps : List (Nat × Option (Nat × String))) : Option (Nat × String) :=
  ps.foldl (fun best p => match best, p.2 with
    | none, r => r
    | some b, some r => some (if b.1 < r.1 then r else b)
    | b, none => b) none

/-- What a proposer has to ask for, by what was reported to it. -/
def State.due (s : State) : String := ((highest s.promises).map (·.2)).getD s.value

/-- The smallest of its own numbers above the last one. -/
def State.next (s : State) : Nat := if s.ballot == 0 then s.me else s.ballot + proposers

/-- What an agent learns as it is brought `e`, before it answers. -/
def State.hear (s : State) : Event → State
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
  | .msg (.prepare n) => { s with ballot := n, promises := [], asked := none, votes := [] }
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
  deriving BEq, Repr, Inhabited, Hashable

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
        if owner n != s.me || n ≤ s.ballot then some .wrongNumber else some .needlessMessage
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
        else if n ≤ s.promised then some .brokePromise
        else if had != s.had then some .hidValue else none
      | .accepted n v, .mail _ (.accept k w) =>
        if n != k || v != w then some .inventedVote
        else if n < s.promised then some .brokePromise else none
      | .refuse _, _ => if due == .wait then some .needlessMessage else some .needlessRefusal
      | .promise .., _ | .accepted .., _ => some .inventedVote
      | _, _ => some .otherRole

end PaxosModels
