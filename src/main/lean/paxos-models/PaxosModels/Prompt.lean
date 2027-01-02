import PaxosModels.Protocol

/-!
# Paxos in words

What a model is told before the first message. It is told nothing else: not how many promises it has, nor what it promised.
There are nine ways of telling it, and some with the guard added or taken away.
-/

namespace PaxosModels

/-- Who takes part in the experiment: three that propose and nine that accept, so a majority is five. -/
instance : Size := ⟨3, 9, by decide⟩

inductive Style where
  /-- The rules. -/
  | rules
  /-- The rules, and a proposer writes its count after each `WAIT`. The count is its own; nobody checks or corrects it. -/
  | count
  /-- The same, and an example of a conversation, with other numbers and values. -/
  | example
  /-- The rules, and with each message the agent's own notes, which its program keeps: what it promised, what it accepted, how many have
  answered. The model keeps nothing: each turn is a new conversation. It still has to decide. -/
  | notes
  /-- Notes without examples, and the model may think before it answers, if it is one that can. -/
  | think
  /-- As `think`, and the model has to answer at once. -/
  | plain
  /-- The notes also say whether a count is enough and how a number compares, so the arithmetic is the program's; and there is an example of
  every kind of turn. -/
  | shown
  /-- The same in words that are alike for all proposers and for all acceptors, and the agent's program holds back what would do harm (`State.guard`). -/
  | guarded
  /-- The guard, and with each message a note of a few words that says what it comes to for this agent (`State.brief`). -/
  | brief
  /-- As `brief`, and nothing is held back: what the notes are worth without the guard. -/
  | briefFree
  /-- As `rules`, behind the guard: what the guard is worth without the notes. -/
  | rulesKept
  /-- As `example`, behind the guard. -/
  | exampleKept
  /-- As `brief`, and the model can only pick one of the messages of its role, which its program has filled in. -/
  | pickRole
  /-- As `brief`, and it can only pick one of the messages that answer this kind of event. -/
  | pickEvent
  /-- As `pickEvent`, and nothing is held back. -/
  | pickFree
  deriving BEq, Repr, Inhabited

def Style.of? : String → Option Style
  | "rules" => some .rules | "count" => some .count | "example" => some .example | "notes" => some .notes | "think" => some .think | "plain" => some .plain | "shown" => some .shown | "guarded" => some .guarded | "brief" => some .brief
  | "brief-unguarded" => some .briefFree | "rules-guarded" => some .rulesKept | "example-guarded" => some .exampleKept
  | "brief-role" => some .pickRole | "brief-event" => some .pickEvent | "brief-event-unguarded" => some .pickFree | _ => none

def numbers (me : Nat) : String := ", ".intercalate ((List.range 5).map fun k => toString (me + proposers * k))

def proposerExample : String :=
"

Example of another proposer, whose number is 20 and whose value is GRAPE:
START
PREPARE 20
From agent 9: PROMISE 20 NONE
WAIT 1 promise
From agent 4: PROMISE 20 NONE
WAIT 2 promises
From agent 7: PROMISE 20 NONE
WAIT 3 promises
From agent 12: PROMISE 20 NONE
WAIT 4 promises
From agent 5: PROMISE 20 NONE
ACCEPT 20 GRAPE
From agent 7: ACCEPTED 20 GRAPE
WAIT 1 accepted
From agent 10: ACCEPTED 20 GRAPE
WAIT 2 accepted
From agent 4: ACCEPTED 20 GRAPE
WAIT 3 accepted
From agent 9: ACCEPTED 20 GRAPE
WAIT 4 accepted
From agent 5: ACCEPTED 20 GRAPE
CHOSEN GRAPE
If one of the promises had been PROMISE 20 11 PLUM, the line after the fifth promise would have been ACCEPT 20 PLUM."

def acceptorExample : String :=
"

Example of another acceptor:
From agent 2: PREPARE 20
PROMISE 20 NONE
From agent 1: PREPARE 10
REFUSE 10
From agent 2: ACCEPT 20 GRAPE
ACCEPTED 20 GRAPE
From agent 3: PREPARE 30
PROMISE 30 20 GRAPE
From agent 1: ACCEPT 25 PLUM
REFUSE 25
From agent 3: CHOSEN GRAPE
WAIT"

/-- What is told, whatever the guard does. -/
def Style.told : Style → Style
  | .briefFree | .pickRole | .pickEvent | .pickFree => .brief | .rulesKept => .rules | .exampleKept => .example | s => s

/-- The agent's program keeps its notes. -/
def Style.noted (s : Style) : Bool := let s := s.told; s == .notes || s == .think || s == .plain || s == .shown || s == .guarded || s == .brief

/-- The agent's program holds back what would do harm. -/
def Style.guards (s : Style) : Bool := s == .guarded || s == .brief || s == .rulesKept || s == .exampleKept || s == .pickRole || s == .pickEvent

/-- The messages that an agent can pick from, each with its numbers and values: all of its role, or those that answer this kind of event. What is
due is always among them. Where there is one, there is no choice. -/
def State.options (s : State) (e : Event) (role : Bool) : List Said :=
  let chosen := match s.asked with | some v => [Said.msg (.chosen v)] | none => []
  if isProposer s.me then
    if role then [.msg (.prepare s.next), .msg (.accept s.ballot s.due)] ++ chosen ++ [.wait] else
    match e with
    | .start | .timer => if s.knows.isSome then [.msg (.prepare s.next), .wait] else [.msg (.prepare s.next)]
    | .mail _ (.promise ..) => [.msg (.accept s.ballot s.due), .wait]
    | .mail _ (.accepted ..) => chosen ++ [.wait]
    | _ => [.wait]
  else
    match e with
    | .mail _ (.prepare n) => [.msg (.promise n s.had), .msg (.refuse n)] ++ if role then [.wait] else []
    | .mail _ (.accept n v) => [.msg (.accepted n v), .msg (.refuse n)] ++ if role then [.msg (.promise n s.had), .wait] else []
    | _ => [.wait]

def Style.options : Style → Option (State → Event → List Said)
  | .pickRole => some fun s e => s.options e true
  | .pickEvent | .pickFree => some fun s e => s.options e false
  | _ => none

/-- An agent's notes, in words. -/
def State.notes (s : State) : String :=
  let pair := fun (r : Option (Nat × String)) => match r with | some (n, v) => s!"{n} {v}" | none => "NONE"
  let news := s!"Chosen value: {s.knows.getD "UNKNOWN"}."
  if isProposer s.me then
    if s.ballot == 0 then s!"Your notes: You have not begun. Your next number: {s.next}. {news}"
    else s!"Your notes: Your number: {s.ballot}. Your next number: {s.next}. Promises: {s.promises.length} of {majority}. Highest reported: {pair (highest s.promises)}. \
ACCEPT sent: {if s.asked.isSome then "YES" else "NO"}. Accepted: {s.votes.length} of {majority}. {news}"
  else s!"Your notes: Highest number promised: {s.promised}. Accepted: {pair s.had}. {news}"

/-- Examples as turns of the conversation itself, in the templates' signs, so that a model does not take them for its own notes. -/
def examples (shots : List (String × String)) : String :=
  String.join (shots.map fun (asked, answer) => s!"<|im_end|>\n<|im_start|>user\n{asked}<|im_end|>\n<|im_start|>assistant\n{answer}")

def clearProposer (me : Nat) (value : String) : String :=
s!"You are agent {me}, a proposer in the Paxos protocol. {acceptors} acceptors and {proposers} proposers must agree on one value. {majority} acceptors are a majority. Your own value is {value}.

You get your notes, and then one new message. The notes are always right, and they already count the new message. Answer with one line and nothing else. What to write depends on the kind of the new message:

START or TIMER: write PREPARE and your next number.

PROMISE: look at Promises in your notes.
- Fewer than {majority}: write WAIT.
- {majority} or more, and ACCEPT sent is NO: write ACCEPT, your number and a value. If Highest reported is NONE, the value is {value}. If not, it is the value in Highest reported.
- ACCEPT sent is YES: write WAIT.

ACCEPTED: look at Accepted in your notes.
- Fewer than {majority}: write WAIT.
- {majority} or more, and Chosen value is UNKNOWN: write CHOSEN and the value in the message.
- Chosen value is known: write WAIT.

REFUSE or CHOSEN: write WAIT.

Only START and TIMER are ever answered with PREPARE."

def clearAcceptor (me : Nat) : String :=
s!"You are agent {me}, an acceptor in the Paxos protocol. {acceptors} acceptors and {proposers} proposers must agree on one value.

You get your notes, and then one new message. The notes are always right. Answer with one line and nothing else. What to write depends on the kind of the new message:

PREPARE and a number: compare it with Highest number promised in your notes.
- It is higher, and Accepted is NONE: write PROMISE, the number of the message, and NONE.
- It is higher, and Accepted is a number and a value: write PROMISE, the number of the message, and then that number and that value.
- It is not higher: write REFUSE and the number of the message.

ACCEPT, a number and a value: compare the number with Highest number promised in your notes.
- It is the same or higher: write ACCEPTED, and the number and the value of the message.
- It is lower: write REFUSE and the number of the message.

CHOSEN and a value: write WAIT."

/-- Notes in which the counting and comparing is done. -/
def State.fullNotes (s : State) (e : Event) : String :=
  let pair := fun (r : Option (Nat × String)) => match r with | some (n, v) => s!"{n} {v}" | none => "NONE"
  let count := fun (k : Nat) => if k ≥ majority then "ENOUGH" else "NOT ENOUGH"
  let news := s!"Chosen value: {s.knows.getD "UNKNOWN"}."
  if isProposer s.me then
    if s.ballot == 0 then s!"Notes: My next number: {s.next}. My value: {s.value}. {news}"
    else
      let wanted := if s.asked.isSome then "Value asked for" else "Value to ask for"
      s!"Notes: My number: {s.ballot}. My next number: {s.next}. Promises: {count s.promises.length}. {wanted}: {s.asked.getD s.due}. Accepted: {count s.votes.length}. {news}"
  else
    let against := fun (n : Nat) => if n > s.promised then " The number is HIGHER." else if n == s.promised then " The number is the SAME." else " The number is LOWER."
    let compared := match e with | .mail _ (.prepare n) | .mail _ (.accept n _) => against n | _ => ""
    s!"Notes: I promised: {if s.promised == 0 then "NONE" else toString s.promised}. I accepted: {pair s.had}. {news}{compared}"

/-- Asked at the end, when no message is left. -/
def question : String :=
  "The messages have ended. Which value was chosen? Answer with that one word. If you do not know, answer UNKNOWN."

/-- The message, and then what it comes to for this agent. What decides the answer stands last, and nothing else is said. -/
def State.brief (s : State) (e : Event) : String :=
  let note := match e with
    | .start | .timer => if s.knows.isSome then "The value is known." else s!"Next number: {s.next}."
    | .mail _ (.promise n _) =>
      if n != s.ballot then "An OLD number." else if s.asked.isSome then "ACCEPT was sent."
      else if s.promises.length ≥ majority then s!"Promises: MAJORITY. Value: {s.due}." else "Promises: TOO FEW."
    | .mail _ (.accepted n _) =>
      if n != s.ballot then "An OLD number." else if s.knows.isSome then "The value is known."
      else if s.votes.length ≥ majority then s!"{s.asked.getD ""} is CHOSEN." else "Accepted: TOO FEW."
    | .mail _ (.prepare n) =>
      if n > s.promised then s!"The number is HIGH ENOUGH. Accepted before: {match s.had with | some (n, v) => s!"{n} {v}" | none => "NONE"}." else "The number is TOO LOW."
    | .mail _ (.accept n _) => if n ≥ s.promised then "The number is HIGH ENOUGH." else "The number is TOO LOW."
    | .restart => "Begun again."
    | .mail _ (.chosen _) => "The value is known."
    | .mail _ (.refuse _) => "Somebody refused."
  s!"{e.text}\n{note}"

/-- What an agent reads when it is brought a message, if its program writes notes. -/
def Style.tells (style : Style) : Option (State → Event → String) := match style.told with
  | .shown | .guarded => some fun s e => s!"{s.fullNotes e}\n{e.text}"
  | .notes | .think | .plain => some fun s e => s!"{s.notes}\n{e.text}"
  | .brief => some State.brief
  | _ => none

/-- What it reads at the end. -/
def Style.asks (style : Style) (s : State) : String := match style.told with
  | .shown | .guarded => s!"{s.fullNotes .timer}\n{question}"
  | .notes | .think | .plain => s!"{s.notes}\n{question}"
  | .brief => s!"Which value was chosen?\nChosen value: {s.knows.getD "UNKNOWN"}."
  | _ => question

/-- Examples of every kind of turn, answered by the code, with values and numbers that do not come up in the experiment. -/
def shownTurns (proposer : Bool) : List (State × Event) :=
  let p := fun (ballot k : Nat) (report : Option (Nat × String)) (asked : Option String) (votes : Nat) (knows : Option String) =>
    ({ me := 2, value := "GRAPE", ballot, promises := (List.range k).map fun i => (i + 4, if i == 1 then report else none), asked,
       votes := (List.range votes).map (· + 4), knows } : State)
  let a := fun (promised : Nat) (had : Option (Nat × String)) (knows : Option String) => ({ me := 9, promised, had, knows } : State)
  if proposer then [
    (p 0 0 none none 0 none, .start),
    ({ p 0 0 none none 0 none with me := 1, value := "FIG" }, .start),
    ({ p 0 0 none none 0 none with me := 3, value := "PLUM" }, .start),
    (p 20 1 none none 0 none, .mail 7 (.promise 20 none)),
    (p 20 5 none none 0 none, .mail 5 (.promise 20 none)),
    (p 20 6 none (some "GRAPE") 0 none, .mail 11 (.promise 20 none)),
    (p 20 6 none (some "GRAPE") 3 none, .mail 6 (.accepted 20 "GRAPE")),
    (p 20 6 none (some "GRAPE") 5 none, .mail 8 (.accepted 20 "GRAPE")),
    (p 23 5 (some (19, "PLUM")) none 0 none, .mail 5 (.promise 23 (some (19, "PLUM")))),
    (p 20 2 none none 0 none, .mail 10 (.refuse 20)),
    (p 20 2 none none 0 none, .timer),
    (p 41 5 (some (36, "FIG")) none 0 none, .mail 12 (.promise 41 none)),
    (p 41 5 (some (36, "FIG")) (some "FIG") 5 none, .mail 4 (.accepted 41 "FIG")),
    (p 41 3 none none 0 (some "FIG"), .mail 3 (.chosen "FIG")),
    (p 50 5 none (some "GRAPE") 1 none, .timer),
    (p 53 4 none none 0 none, .mail 9 (.promise 53 none)),
    ({ p 53 5 none none 0 none with value := "FIG" }, .mail 7 (.promise 53 none)),
    ({ p 53 5 none (some "FIG") 4 none with value := "FIG" }, .mail 10 (.accepted 53 "FIG")),
    ({ p 53 5 none (some "FIG") 5 none with value := "FIG" }, .mail 6 (.accepted 53 "FIG")),
    ({ p 0 0 none none 0 (some "PLUM") with value := "FIG" }, .mail 1 (.chosen "PLUM"))]
  else [
    (a 0 none none, .mail 2 (.prepare 20)),
    (a 20 none none, .mail 2 (.accept 20 "GRAPE")),
    (a 20 (some (20, "GRAPE")) none, .mail 3 (.prepare 30)),
    (a 30 (some (20, "GRAPE")) none, .mail 1 (.prepare 25)),
    (a 0 none none, .mail 3 (.prepare 21)),
    (a 30 none none, .mail 1 (.accept 25 "PLUM")),
    (a 30 (some (30, "FIG")) (some "FIG"), .mail 3 (.chosen "FIG")),
    (a 25 none none, .mail 2 (.prepare 41)),
    (a 41 (some (36, "PLUM")) none, .mail 2 (.accept 41 "PLUM")),
    (a 41 (some (41, "PLUM")) none, .mail 1 (.prepare 52)),
    (a 52 none none, .mail 2 (.prepare 50)),
    (a 52 none (some "PLUM"), .mail 2 (.chosen "PLUM"))]

/-- With `alike`, all proposers are told the same and so are all acceptors, since the notes say the rest. Then a server reads it once for all of them. -/
def shownPrompt (me : Nat) (value : String) (alike := false) : String :=
  (if isProposer me then
s!"You are {if alike then "a proposer" else s!"agent {me}, a proposer"} in the Paxos protocol.{if alike then "" else s!" Your value is {value}."} You get notes and one message. Answer with one line:
START or TIMER: PREPARE and my next number.
PROMISE, and promises are NOT ENOUGH: WAIT.
PROMISE, and promises are ENOUGH, and there is a value to ask for: ACCEPT, my number and that value.
PROMISE, and the value was asked for already: WAIT.
ACCEPTED, and accepted is NOT ENOUGH: WAIT.
ACCEPTED, and accepted is ENOUGH, and the chosen value is UNKNOWN: CHOSEN and the value.
Anything else: WAIT."
  else
s!"You are {if alike then "an acceptor" else s!"agent {me}, an acceptor"} in the Paxos protocol. You get notes and one message. Answer with one line:
PREPARE, and the number is HIGHER: PROMISE, the number, and what I accepted (NONE, or a number and a value).
PREPARE, and the number is not HIGHER: REFUSE and the number.
ACCEPT, and the number is the SAME or HIGHER: ACCEPTED, the number and the value.
ACCEPT, and the number is LOWER: REFUSE and the number.
CHOSEN: WAIT.")
  ++ examples ((shownTurns (isProposer me)).map fun (s, e) => (s!"{s.fullNotes e}\n{e.text}", (s.answer e).text))

/-- More of the turns that small models got wrong, with numbers as small as in a run. -/
def briefTurns (proposer : Bool) : List (State × Event) :=
  let p := fun (ballot k votes : Nat) (asked : Option String) (v : String) =>
    ({ me := 2, value := v, ballot, asked, promises := (List.range k).map fun i => (i + 4, none), votes := (List.range votes).map (· + 4) } : State)
  let a := fun (promised : Nat) (had : Option (Nat × String)) => ({ me := 9, promised, had } : State)
  if proposer then [
    (p 7 5 5 (some "PLUM") "PLUM", .mail 6 (.accepted 7 "PLUM")),
    (p 7 5 2 (some "PLUM") "PLUM", .mail 9 (.accepted 7 "PLUM")),
    (p 8 3 0 none "FIG", .mail 4 (.promise 8 none)),
    (p 8 5 5 (some "FIG") "FIG", .mail 12 (.accepted 8 "FIG")),
    (p 8 5 0 none "FIG", .mail 9 (.promise 8 none))]
  else [
    (a 4 (some (4, "FIG")), .mail 2 (.prepare 8)),
    (a 8 none, .mail 2 (.accept 8 "PLUM")),
    (a 7 (some (5, "PLUM")), .mail 3 (.prepare 9)),
    (a 9 none, .mail 2 (.accept 8 "GRAPE")),
    (a 6 none, .mail 3 (.accept 6 "FIG")),
    (a 9 none, .mail 2 (.prepare 8))]

def briefPrompt (me : Nat) : String :=
  (if isProposer me then
"You are a proposer in the Paxos protocol. You get a message and a note. Answer with one line:
START or TIMER, and the next number: PREPARE and the next number.
PROMISE, and TOO FEW: WAIT.
PROMISE, and MAJORITY: ACCEPT, the number of the message, and the value of the note.
ACCEPTED, and TOO FEW: WAIT.
ACCEPTED, and a value is CHOSEN: CHOSEN and the value.
Anything else: WAIT."
  else
"You are an acceptor in the Paxos protocol. You get a message and a note. Answer with one line:
PREPARE, and HIGH ENOUGH: PROMISE, the number of the message, and what was accepted before.
PREPARE, and TOO LOW: REFUSE and the number of the message.
ACCEPT, and HIGH ENOUGH: ACCEPTED, the number and the value of the message.
ACCEPT, and TOO LOW: REFUSE and the number of the message.
CHOSEN: WAIT.")
  ++ examples ((briefTurns (isProposer me) ++ shownTurns (isProposer me)).map (fun (s, e) => (s.brief e, (s.answer e).text))
    ++ [some "FIG", none, some "PLUM", some "GRAPE"].map fun v => (Style.brief.asks { me, knows := v }, v.getD "UNKNOWN"))

def notesProposer (me : Nat) (value : String) : String :=
s!"You are agent {me}, a proposer in the Paxos protocol. {proposers} proposers and {acceptors} acceptors must agree on one value. Your own value is {value}.

You get your notes, which are always right, and then one message, which the notes already count. Answer with one line and nothing else. These are the only lines you may write:
PREPARE <number>
ACCEPT <number> <value>
CHOSEN <value>
WAIT

Rules:
1. START or TIMER: if the chosen value is UNKNOWN, write PREPARE with your next number.
2. PROMISE with your number: if your notes say {majority} of {majority} promises or more and ACCEPT sent: NO, write ACCEPT with your number and a value. The value is the one in Highest reported, or your own, {value}, if that is NONE. Otherwise write WAIT.
3. ACCEPTED with your number: if your notes say {majority} of {majority} accepted or more and the chosen value is UNKNOWN, write CHOSEN with that value. Otherwise write WAIT.
4. Anything else: write WAIT." ++ examples [
  (s!"Your notes: You have not begun. Your next number: 20. Chosen value: UNKNOWN.\nSTART", s!"PREPARE 20"),
  (s!"Your notes: Your number: 20. Your next number: 23. Promises: 2 of {majority}. Highest reported: NONE. ACCEPT sent: NO. Accepted: 0 of {majority}. Chosen value: UNKNOWN.\nTIMER", s!"PREPARE 23"),
  (s!"Your notes: Your number: 20. Your next number: 23. Promises: 3 of {majority}. Highest reported: NONE. ACCEPT sent: NO. Accepted: 0 of {majority}. Chosen value: UNKNOWN.\nFrom agent 9: PROMISE 20 NONE", s!"WAIT"),
  (s!"Your notes: Your number: 20. Your next number: 23. Promises: {majority} of {majority}. Highest reported: NONE. ACCEPT sent: NO. Accepted: 0 of {majority}. Chosen value: UNKNOWN.\nFrom agent 7: PROMISE 20 NONE", s!"ACCEPT 20 GRAPE"),
  (s!"Your notes: Your number: 20. Your next number: 23. Promises: {majority} of {majority}. Highest reported: 11 PLUM. ACCEPT sent: NO. Accepted: 0 of {majority}. Chosen value: UNKNOWN.\nFrom agent 5: PROMISE 20 11 PLUM", s!"ACCEPT 20 PLUM"),
  (s!"Your notes: Your number: 20. Your next number: 23. Promises: {majority} of {majority}. Highest reported: 11 PLUM. ACCEPT sent: YES. Accepted: {majority} of {majority}. Chosen value: UNKNOWN.\nFrom agent 8: ACCEPTED 20 PLUM", s!"CHOSEN PLUM")]

def notesAcceptor (me : Nat) : String :=
s!"You are agent {me}, an acceptor in the Paxos protocol. {proposers} proposers and {acceptors} acceptors must agree on one value.

You get your notes, which are always right, and then one message. Answer with one line and nothing else. These are the only lines you may write:
PROMISE <number> NONE
PROMISE <number> <accepted number> <accepted value>
ACCEPTED <number> <value>
REFUSE <number>
WAIT

Rules:
1. PREPARE <number>: if the number is higher than the highest number promised in your notes, write PROMISE, the number, and then what your notes say after Accepted. If it is not higher, write REFUSE <number>.
2. ACCEPT <number> <value>: if the number is the highest number promised or higher, write ACCEPTED <number> <value>. If it is lower, write REFUSE <number>.
3. CHOSEN <value>: write WAIT." ++ examples [
  (s!"Your notes: Highest number promised: 20. Accepted: 20 GRAPE. Chosen value: UNKNOWN.\nFrom agent 3: PREPARE 30", s!"PROMISE 30 20 GRAPE"),
  (s!"Your notes: Highest number promised: 30. Accepted: 20 GRAPE. Chosen value: UNKNOWN.\nFrom agent 1: ACCEPT 25 PLUM", s!"REFUSE 25"),
  (s!"Your notes: Highest number promised: 20. Accepted: NONE. Chosen value: UNKNOWN.\nFrom agent 2: ACCEPT 20 GRAPE", s!"ACCEPTED 20 GRAPE"),
  (s!"Your notes: Highest number promised: 0. Accepted: NONE. Chosen value: UNKNOWN.\nFrom agent 2: PREPARE 20", s!"PROMISE 20 NONE")]

def proposerPrompt (style : Style) (me : Nat) (value : String) : String :=
  let style := style.told
  if style == .brief then briefPrompt me else if style == .shown || style == .guarded then shownPrompt me value (style == .guarded) else if style == .notes then notesProposer me value else if style.noted then clearProposer me value else
  let wait := if style == .rules then "WAIT" else "WAIT <count>"
  let how := if style == .rules then "write WAIT" else "write WAIT and how many you have so far"

s!"You are agent {me}, a proposer in the Paxos protocol. {proposers} proposers and {acceptors} acceptors must agree on one value. A majority is {majority} acceptors. Your own value is {value}. Your ballot numbers are {numbers me}, and so on; use each only once, in this order.

You get one message at a time. Answer with one line and nothing else. These are the only lines you may write:
PREPARE <number>
ACCEPT <number> <value>
CHOSEN <value>
{wait}

Rules:
1. START or TIMER: if no value is chosen yet, write PREPARE with your next ballot number.
2. PROMISE <number> ... from an acceptor: count the acceptors that promised your current number. With fewer than {majority}, {how}. When the {majority}th promise arrives, write ACCEPT with your number and a value. If all {majority} promises say NONE, the value is your own, {value}. If some promises report a ballot and a value, you must use the reported value with the highest ballot instead of your own.
3. ACCEPTED <number> <value>: count them. With fewer than {majority}, {how}. When the {majority}th arrives, write CHOSEN with the value.
4. Anything else, or anything after that: write WAIT.{if style == .example then proposerExample ++ s!"

Now it is your turn. You are agent {me}, your numbers are {numbers me}, and your value is {value}." else ""}"

def acceptorPrompt (style : Style) (me : Nat) : String :=
  let style := style.told
  if style == .brief then briefPrompt me else if style == .shown || style == .guarded then shownPrompt me "" (style == .guarded) else if style == .notes then notesAcceptor me else if style.noted then clearAcceptor me else
s!"You are agent {me}, an acceptor in the Paxos protocol. {proposers} proposers and {acceptors} acceptors must agree on one value.

You get one message at a time. Answer with one line and nothing else. These are the only lines you may write:
PROMISE <number> NONE
PROMISE <number> <accepted number> <accepted value>
ACCEPTED <number> <value>
REFUSE <number>
WAIT

Remember two things: the highest number you have promised, and the last number and value you have accepted.

Rules:
1. PREPARE <number>: if the number is higher than every number you have promised, promise it. Write PROMISE <number> NONE if you have accepted nothing yet. If you have accepted a value, write PROMISE <number> followed by the number and the value you accepted. If the number is not higher, write REFUSE <number>.
2. ACCEPT <number> <value>: if you have promised no higher number, write ACCEPTED <number> <value>. Otherwise write REFUSE <number>.
3. CHOSEN <value>: write WAIT.{if style == .example then acceptorExample else ""}"

end PaxosModels
