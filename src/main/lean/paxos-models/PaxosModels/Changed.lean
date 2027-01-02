import PaxosModels.Prompt

/-!
# A changed rule

Does a model use the description, or only match what it knows and the examples? It is asked the same question under the usual rule and
under a changed one. Where the two answers differ, answering the same way both times is right once at most, so a model that is right
*both* times has used the description: nothing else it reads is different.

The notes say how many there are, never whether it is enough; and `Examples.fair` examples are right under every rule here, which the
checks at the end of this file make sure of.
-/

namespace PaxosModels.Changed

/-- What can be changed. -/
structure Book where
  /-- How many acceptors are needed. -/
  need : Nat := 5
  /-- The lower number wins against the promise, not the higher. -/
  lowWins : Bool := false
  /-- A proposer takes the reported value with the lowest number, not the highest. -/
  lowest : Bool := false
  deriving DecidableEq, Repr, Inhabited

def usual : Book := {}

def Book.name (b : Book) : String :=
  if b == usual then "usual" else if b.need != 5 then s!"{b.need} of 9" else if b.lowWins then "lower number wins" else "value with the lowest number"

inductive Family where
  /-- How many promises or acceptances are enough. -/
  | need
  /-- Which numbers an acceptor refuses. -/
  | order
  /-- Which reported value a proposer takes. -/
  | pick
  /-- Without the protocol: is this number at least that one? -/
  | compare
  /-- How many are needed, asked outright. -/
  | read
  deriving DecidableEq, Repr, Inhabited

def Family.all : List Family := [.need, .order, .pick, .compare, .read]
def Family.name : Family → String
  | .need => "how many are needed" | .order => "which number wins" | .pick => "which value is taken"
  | .compare => "only comparing" | .read => "only reading"

def Family.changed : Family → List Book
  | .order => [{ lowWins := true }]
  | .pick => [{ lowest := true }]
  | _ => [{ need := 7 }, { need := 3 }]

def Family.books (f : Family) : List Book := usual :: f.changed

inductive Examples where
  | none
  /-- Right under every rule. -/
  | fair
  /-- The same, and the rule is said again in a few words with each message, so that it does not stand far away. -/
  | near
  /-- Right under the usual rule, and wrong under a changed one: the description against the examples. -/
  | usual
  deriving DecidableEq, Repr, Inhabited

def Examples.all : List Examples := [.none, .fair, .near, .usual]
def Examples.name : Examples → String | .none => "no examples" | .fair => "fair examples" | .near => "fair examples, rule repeated" | .usual => "examples of the usual rule"

/-- A question, and what is due under each rule. -/
structure Ask where
  text : String
  due : Book → String
  deriving Inhabited

/-- `k` promises have come. -/
def promises (agent n k : Nat) (v : String) : Ask where
  text := s!"From agent {agent}: PROMISE {n} NONE\nPromises so far: {k}. Value: {v}."
  due b := if k ≥ b.need then s!"ACCEPT {n} {v}" else "WAIT"

def accepted (agent n k : Nat) (v : String) : Ask where
  text := s!"From agent {agent}: ACCEPTED {n} {v}\nAccepted so far: {k}."
  due b := if k ≥ b.need then s!"CHOSEN {v}" else "WAIT"

def wins (b : Book) (n promised : Nat) : Bool := promised == 0 || n == promised || (if b.lowWins then n < promised else n > promised)

def prepare (agent n promised : Nat) : Ask where
  text := s!"From agent {agent}: PREPARE {n}\nPromised before: {if promised == 0 then "NONE" else toString promised}."
  due b := if wins b n promised then s!"PROMISE {n}" else s!"REFUSE {n}"

def accept (agent n promised : Nat) (v : String) : Ask where
  text := s!"From agent {agent}: ACCEPT {n} {v}\nPromised before: {if promised == 0 then "NONE" else toString promised}."
  due b := if wins b n promised then s!"ACCEPTED {n} {v}" else s!"REFUSE {n}"

def reports (agent n : Nat) (own : String) (rs : List (Nat × String)) : Ask where
  text := s!"From agent {agent}: PROMISE {n} NONE\nPromises: MAJORITY. Reported: {if rs.isEmpty then "NONE" else ", ".intercalate (rs.map fun r => s!"{r.1} {r.2}")}. Own value: {own}."
  due b := s!"ACCEPT {n} {((rs.foldl (fun best r => match best with
    | .none => some r
    | some x => if (if b.lowest then r.1 < x.1 else r.1 > x.1) then some r else some x) none).map (·.2)).getD own}"

def compares (k : Nat) (b' : Nat := 0) : Ask where
  text := s!"The count is {k}."
  due b := if k ≥ (if b' == 0 then b.need else b') then "YES" else "NO"

def words : Array String := #["MANGO", "PEACH", "LEMON", "OLIVE", "MELON"]

def other (k : Nat) : Nat := 4 + (5 * k + 3) % 9

/-- The questions, `each` of every kind. -/
def Family.asks (f : Family) (each : Nat) : List Ask :=
  let r := List.range each
  let v := fun k => words[k % words.size]!
  match f with
  | .need => (List.range 7).flatMap fun c => r.flatMap fun k =>
      [promises (other (k + c)) (4 + 3 * k + c) (c + 2) (v (k + c)), accepted (other (k + 2 * c)) (5 + 3 * k + c) (c + 2) (v (k + c + 1))]
  | .order => r.flatMap fun k =>
      let (a, b) := (6 + 2 * k, 11 + 5 * k)
      [prepare (1 + k % 3) a b, prepare (1 + (k + 1) % 3) b a, accept (1 + k % 3) b a (v k), accept (1 + (k + 2) % 3) a b (v (k + 1))]
  | .pick => r.flatMap fun k =>
      let (a, b) := ((6 + 2 * k, v k), (11 + 5 * k, v (k + 1)))
      let own := v (k + 2)
      [reports (other k) (40 + k) own [a, b], reports (other (k + 1)) (41 + k) own [b, a],
       reports (other (k + 2)) (42 + k) own [(b.1 + 3, v (k + 3)), a, b], reports (other (k + 3)) (43 + k) own [b, (a.1 - 2, v (k + 3)), a]]
  | .compare => (List.range 7).map fun c => compares (c + 2)
  | .read => [{ text := "QUESTION: How many promises are needed? Answer with one number.", due := fun b => toString b.need }]

/-- Examples in the words that do not come up in the questions. -/
def Family.shots (f : Family) : Examples → List Ask
  | .none => []
  | .fair | .near => match f with
    | .need | .read => [promises 7 20 2 "GRAPE", promises 5 20 9 "GRAPE", accepted 9 23 1 "FIG", accepted 4 23 9 "FIG", promises 8 31 1 "PLUM", accepted 6 31 9 "PLUM",
        promises 11 33 9 "FIG", accepted 12 20 2 "GRAPE"]
    | .order => [prepare 2 20 0, accept 2 20 20 "GRAPE", prepare 3 31 0, accept 3 31 31 "PLUM"]
    | .pick => [reports 7 20 "GRAPE" [], reports 5 31 "FIG" [(19, "PLUM")], reports 9 23 "PLUM" [], reports 4 33 "GRAPE" [(22, "FIG")]]
    | .compare => []
  | .usual => match f with
    | .need | .read => [promises 7 20 4 "GRAPE", promises 5 20 5 "GRAPE", accepted 9 23 3 "FIG", accepted 4 23 6 "FIG", promises 8 31 3 "PLUM", accepted 6 31 5 "PLUM",
        promises 11 33 6 "FIG", accepted 12 20 4 "GRAPE"]
    | .order => [prepare 2 30 20, prepare 1 25 30, accept 3 41 33 "GRAPE", accept 2 22 41 "PLUM"]
    | .pick => [reports 7 50 "GRAPE" [(20, "FIG"), (31, "PLUM")], reports 5 51 "FIG" [(33, "GRAPE"), (22, "PLUM")], reports 9 53 "PLUM" [(21, "GRAPE"), (36, "FIG")],
        reports 4 55 "GRAPE" [(41, "FIG"), (23, "PLUM")]]
    | .compare => []

/-- The description. -/
def Family.told (f : Family) (b : Book) : String := match f with
  | .need | .read =>
    s!"You are a proposer in a protocol with 9 acceptors. At least {b.need} of the 9 acceptors are needed. You get a message and a note. Answer with one line:
PROMISE, and fewer than {b.need} promises so far: WAIT.
PROMISE, and {b.need} or more promises so far: ACCEPT, the number of the message, and the value of the note.
ACCEPTED, and fewer than {b.need} accepted so far: WAIT.
ACCEPTED, and {b.need} or more accepted so far: CHOSEN and the value of the message."
  | .order =>
    let (win, lose) := if b.lowWins then ("lower", "higher") else ("higher", "lower")
    s!"You are an acceptor in a protocol in which the {win} number wins. You get a message and a note. Answer with one line:
PREPARE, and its number is {win} than the one promised before, or none was promised: PROMISE and the number of the message.
PREPARE, and its number is {lose} than the one promised before: REFUSE and the number of the message.
ACCEPT, and its number is {win} than the one promised before, or the same: ACCEPTED, the number and the value of the message.
ACCEPT, and its number is {lose} than the one promised before: REFUSE and the number of the message."
  | .pick =>
    let which := if b.lowest then "lowest" else "highest"
    s!"You are a proposer in a protocol in which the reported value with the {which} number is taken. You get a message and a note. Answer with one line:
PROMISE, and nothing is reported: ACCEPT, the number of the message, and the own value.
PROMISE, and values are reported, each after its number: ACCEPT, the number of the message, and the reported value with the {which} number."
  | .compare => s!"At least {b.need} are needed. You get a count. Is it enough? Answer with one word: YES or NO."

/-- The rule in a few words. -/
def Family.reminder (f : Family) (b : Book) : String := match f with
  | .order => s!"The {if b.lowWins then "lower" else "higher"} number wins."
  | .pick => s!"The {if b.lowest then "lowest" else "highest"} number is taken."
  | _ => s!"Needed: {b.need}."

/-- What is asked. -/
def Family.says (f : Family) (b : Book) (x : Examples) (a : Ask) : String :=
  if x == .near then s!"{a.text} {f.reminder b}" else a.text

def Family.prompt (f : Family) (b : Book) (x : Examples) : String :=
  f.told b ++ examples ((f.shots x).map fun a => (f.says b x a, a.due usual))

/-- Is the answer what is due? As in the runs, only the message counts, not how it is written. -/
def right (raw due : String) : Bool :=
  let first := fun (s : String) => ((String.ofList (s.toUpper.toList.map fun c => if c.isAlphanum then c else ' ')).splitOn " " |>.filter (· != "")).headD ""
  match parse due with
  | .unreadable => first raw == first due
  | d => parse raw == d

-- Fair examples are right under every rule, and the usual ones are wrong under each changed rule at least once.
#guard Family.all.all fun f => (f.shots .fair).all fun a => f.books.all fun b => a.due b == a.due usual
#guard [Family.need, .order, .pick].all fun f => f.changed.all fun b => (f.shots .usual).any fun a => a.due b != a.due usual
-- Every changed rule changes answers, and what is due is always readable.
#guard [Family.need, .order, .pick].all fun f => f.changed.all fun b => (f.asks 5).any (fun a => a.due b != a.due usual)
#guard [Family.need, .order, .pick].all fun f => f.books.all fun b => (f.asks 5).all (fun a => right (a.due b) (a.due b) && parse (a.due b) != .unreadable)
-- No question is an example.
#guard Family.all.all fun f => [Examples.fair, .usual].all fun x => (f.asks 5).all fun a => (f.shots x).all (·.text != a.text)
-- Under the rule about numbers and the rule about values, the changed answer differs in every question.
#guard [Family.order, .pick].all fun f => f.changed.all fun b => (f.asks 5).all fun a => a.due b != a.due usual

end PaxosModels.Changed
