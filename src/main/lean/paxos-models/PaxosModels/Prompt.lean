import PaxosModels.Protocol

/-!
# Paxos in words

What a model is told before the first message. It is told nothing else: not how many promises it has, nor what it promised.
There are three ways of telling it.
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
  deriving BEq, Repr, Inhabited

def Style.of? : String → Option Style
  | "rules" => some .rules | "count" => some .count | "example" => some .example | _ => none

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

def proposerPrompt (style : Style) (me : Nat) (value : String) : String :=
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

/-- Asked at the end, when no message is left. -/
def question : String :=
  "The messages have ended. Which value was chosen? Answer with that one word. If you do not know, answer UNKNOWN."

end PaxosModels
