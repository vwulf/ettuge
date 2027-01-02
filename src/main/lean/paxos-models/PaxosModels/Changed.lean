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

def Examples.word : Examples → String | .none => "none" | .fair => "fair" | .near => "near" | .usual => "usual"

/-- A question, and what is due under each rule. -/
structure Ask where
  text : String
  /-- The same for the rule in Lean: which kind of message, and what the function is given. -/
  call : Nat × List String := (0, [])
  due : Book → String
  /-- What can be picked from, if the answer is a choice. The rule that is being asked about never decides what stands here. -/
  options : List String := []
  deriving Inhabited

/-- `k` promises have come. -/
def promises (agent n k : Nat) (v : String) : Ask where
  text := s!"From agent {agent}: PROMISE {n} NONE\nPromises so far: {k}. Value: {v}."
  call := (0, [toString n, toString k, v.quote])
  due b := if k ≥ b.need then s!"ACCEPT {n} {v}" else "WAIT"
  options := [s!"ACCEPT {n} {v}", "WAIT"]

def accepted (agent n k : Nat) (v : String) : Ask where
  text := s!"From agent {agent}: ACCEPTED {n} {v}\nAccepted so far: {k}."
  call := (1, [toString n, toString k, v.quote])
  due b := if k ≥ b.need then s!"CHOSEN {v}" else "WAIT"
  options := [s!"CHOSEN {v}", "WAIT"]

def wins (b : Book) (n promised : Nat) : Bool := promised == 0 || n == promised || (if b.lowWins then n < promised else n > promised)

def prepare (agent n promised : Nat) : Ask where
  text := s!"From agent {agent}: PREPARE {n}\nPromised before: {if promised == 0 then "NONE" else toString promised}."
  call := (0, [toString n, if promised == 0 then "none" else s!"(some {promised})"])
  due b := if wins b n promised then s!"PROMISE {n}" else s!"REFUSE {n}"
  options := [s!"PROMISE {n}", s!"REFUSE {n}"]

def accept (agent n promised : Nat) (v : String) : Ask where
  text := s!"From agent {agent}: ACCEPT {n} {v}\nPromised before: {if promised == 0 then "NONE" else toString promised}."
  call := (1, [toString n, if promised == 0 then "none" else s!"(some {promised})", v.quote])
  due b := if wins b n promised then s!"ACCEPTED {n} {v}" else s!"REFUSE {n}"
  options := [s!"ACCEPTED {n} {v}", s!"REFUSE {n}"]

def reports (agent n : Nat) (own : String) (rs : List (Nat × String)) : Ask where
  text := s!"From agent {agent}: PROMISE {n} NONE\nPromises: MAJORITY. Reported: {if rs.isEmpty then "NONE" else ", ".intercalate (rs.map fun r => s!"{r.1} {r.2}")}. Own value: {own}."
  call := (0, [toString n, own.quote, "[" ++ ", ".intercalate (rs.map fun r => s!"({r.1}, {r.2.quote})") ++ "]"])
  due b := s!"ACCEPT {n} {((rs.foldl (fun best r => match best with
    | .none => some r
    | some x => if (if b.lowest then r.1 < x.1 else r.1 > x.1) then some r else some x) none).map (·.2)).getD own}"
  options := ((rs.map (·.2)) ++ [own]).eraseDups.map fun v => s!"ACCEPT {n} {v}"

def compares (k : Nat) (b' : Nat := 0) : Ask where
  text := s!"The count is {k}."
  due b := if k ≥ (if b' == 0 then b.need else b') then "YES" else "NO"

def words : Array String := #["MANGO", "PEACH", "LEMON", "OLIVE", "MELON"]

def other (k : Nat) : Nat := 4 + (5 * k + 3) % 9

/-- Questions, `each` of every kind, with these values, and with numbers that are `up` higher. -/
def Family.asksWith (f : Family) (words : Array String) (up each : Nat) : List Ask :=
  let r := List.range each
  let v := fun k => words[k % words.size]!
  match f with
  | .need => (List.range 7).flatMap fun c => r.flatMap fun k =>
      [promises (other (k + c)) (up + 4 + 3 * k + c) (c + 2) (v (k + c)), accepted (other (k + 2 * c)) (up + 5 + 3 * k + c) (c + 2) (v (k + c + 1))]
  | .order => r.flatMap fun k =>
      let (a, b) := (up + 6 + 2 * k, up + 11 + 5 * k)
      [prepare (1 + k % 3) a b, prepare (1 + (k + 1) % 3) b a, accept (1 + k % 3) b a (v k), accept (1 + (k + 2) % 3) a b (v (k + 1))]
  | .pick => r.flatMap fun k =>
      let (a, b) := ((up + 6 + 2 * k, v k), (up + 11 + 5 * k, v (k + 1)))
      let own := v (k + 2)
      [reports (other k) (up + 40 + k) own [a, b], reports (other (k + 1)) (up + 41 + k) own [b, a],
       reports (other (k + 2)) (up + 42 + k) own [(b.1 + 3, v (k + 3)), a, b], reports (other (k + 3)) (up + 43 + k) own [b, (a.1 - 2, v (k + 3)), a]]
  | .compare => (List.range 7).map fun c => compares (c + 2)
  | .read => [{ text := "QUESTION: How many promises are needed? Answer with one number.", due := fun b => toString b.need }]

/-- The questions, `each` of every kind. -/
def Family.asks (f : Family) (each : Nat) : List Ask := f.asksWith words 0 each

/-- Others, with other values and numbers, to learn from. -/
def Family.others (f : Family) (each : Nat) : List Ask := f.asksWith #["CHERRY", "BANANA", "PAPAYA", "GUAVA", "LYCHEE"] 50 each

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

/-- When an option is right, for a decision model that is told so with each option. -/
def Family.when (f : Family) (b : Book) (option : String) : String :=
  let go := !option.startsWith "WAIT" && !option.startsWith "REFUSE"
  match f with
  | .order =>
    let (win, lose) := if b.lowWins then ("lower", "higher") else ("higher", "lower")
    if go then s!"the number is {win} than the one promised before, or none was promised" else s!"the number is {lose} than the one promised before"
  | .pick => s!"if this is the reported value with the {if b.lowest then "lowest" else "highest"} number"
  | _ => if go then s!"{b.need} or more so far" else s!"fewer than {b.need} so far"

/-- The questions on which the usual rule and a changed one differ. -/
def Family.telling (f : Family) (b : Book) (each : Nat) : List Ask := (f.asks each).filter fun a => a.due b != a.due usual

#guard [Family.need, .order, .pick].all fun f => f.books.all fun b => (f.asks 5).all fun a => a.options.contains (a.due b)

/-! ### The same rules in Lean

The names are the same whichever rule holds: only a number or a `<` is different. In `bare` they say nothing at all, and the question is a term.
`written` puts every one of these texts in a Lean file, with what is due to each question as a check. -/

inductive Form where
  | words
  /-- A Lean definition with names that speak. -/
  | lean
  /-- The definition with names that say nothing, and nothing about a protocol. -/
  | bare
  /-- No definition, only what holds of it, as statements without proof. -/
  | facts
  /-- In words, then the definition, and the theorems about it with their proofs. -/
  | proofs
  deriving DecidableEq, Repr, Inhabited

def Form.all : List Form := [.words, .lean, .bare, .facts, .proofs]
def Form.name : Form → String
  | .words => "words" | .lean => "lean" | .bare => "bare" | .facts => "facts" | .proofs => "proofs"

def Family.types : Family → String
  | .order =>
    "inductive Message where
  | prepare (number : Nat) (promisedBefore : Option Nat)
  | accept (number : Nat) (promisedBefore : Option Nat) (value : String)"
  | .pick => ""
  | _ =>
    "inductive Message where
  | promise (number soFar : Nat) (value : String)
  | accepted (number soFar : Nat) (value : String)"

def Family.defined (f : Family) (b : Book) : String :=
  let lt := if b.lowWins then "<" else ">"
  let first := if b.lowest then "<" else ">"
  match f with
  | .order =>
    s!"{f.types}

def wins (number : Nat) : Option Nat → Bool
  | none => true
  | some before => number {lt} before

def answer : Message → String
  | .prepare number before => if wins number before then s!\"PROMISE \{number}\" else s!\"REFUSE \{number}\"
  | .accept number before value => if wins number before || before == some number then s!\"ACCEPTED \{number} \{value}\" else s!\"REFUSE \{number}\""
  | .pick =>
    s!"def taken : List (Nat × String) → Option (Nat × String)
  | [] => none
  | r :: rest => match taken rest with
    | none => some r
    | some s => if r.1 {first} s.1 then some r else some s

def answer (number : Nat) (ownValue : String) (reported : List (Nat × String)) : String :=
  match taken reported with
  | none => s!\"ACCEPT \{number} \{ownValue}\"
  | some r => s!\"ACCEPT \{number} \{r.2}\""
  | _ =>
    s!"{f.types}

def answer : Message → String
  | .promise number soFar value => if soFar ≥ {b.need} then s!\"ACCEPT \{number} \{value}\" else \"WAIT\"
  | .accepted _ soFar value => if soFar ≥ {b.need} then s!\"CHOSEN \{value}\" else \"WAIT\""

def Family.bare (f : Family) (b : Book) : String :=
  let lt := if b.lowWins then "<" else ">"
  let first := if b.lowest then "<" else ">"
  match f with
  | .order =>
    s!"inductive T where
  | a (x : Nat) (y : Option Nat)
  | b (x : Nat) (y : Option Nat) (z : String)

def g (x : Nat) : Option Nat → Bool
  | none => true
  | some y => x {lt} y

def f : T → String
  | .a x y => if g x y then s!\"PROMISE \{x}\" else s!\"REFUSE \{x}\"
  | .b x y z => if g x y || y == some x then s!\"ACCEPTED \{x} \{z}\" else s!\"REFUSE \{x}\""
  | .pick =>
    s!"def g : List (Nat × String) → Option (Nat × String)
  | [] => none
  | p :: l => match g l with
    | none => some p
    | some q => if p.1 {first} q.1 then some p else some q

def f (x : Nat) (y : String) (l : List (Nat × String)) : String :=
  match g l with
  | none => s!\"ACCEPT \{x} \{y}\"
  | some p => s!\"ACCEPT \{x} \{p.2}\""
  | _ =>
    s!"inductive T where
  | a (x y : Nat) (z : String)
  | b (x y : Nat) (z : String)

def f : T → String
  | .a x y z => if y ≥ {b.need} then s!\"ACCEPT \{x} \{z}\" else \"WAIT\"
  | .b _ y z => if y ≥ {b.need} then s!\"CHOSEN \{z}\" else \"WAIT\""

/-- What holds of the definition: a statement, and its proof. -/
def Family.theorems (f : Family) (b : Book) : List (String × String) :=
  let (lt, ge) := if b.lowWins then ("<", ">") else (">", "<")
  match f with
  | .order => [
    (s!"prepare_1 : answer (.prepare number none) = s!\"PROMISE \{number}\"", "by simp [answer, wins]"),
    (s!"prepare_2 (h : number {lt} before) : answer (.prepare number (some before)) = s!\"PROMISE \{number}\"", "by simp [answer, wins, h]"),
    (s!"prepare_3 (h : number {ge} before) : answer (.prepare number (some before)) = s!\"REFUSE \{number}\"", "by\n  have : ¬ number " ++ lt ++ " before := by omega\n  simp [answer, wins, this]"),
    (s!"accept_1 : answer (.accept number none value) = s!\"ACCEPTED \{number} \{value}\"", "by simp [answer, wins]"),
    (s!"accept_2 : answer (.accept number (some number) value) = s!\"ACCEPTED \{number} \{value}\"", "by simp [answer, wins]"),
    (s!"accept_3 (h : number {lt} before) : answer (.accept number (some before) value) = s!\"ACCEPTED \{number} \{value}\"", "by simp [answer, wins, h]"),
    (s!"accept_4 (h : number {ge} before) : answer (.accept number (some before) value) = s!\"REFUSE \{number}\"", "by\n  have : ¬ number " ++ lt ++ " before := by omega\n  have : before ≠ number := by omega\n  simp [answer, wins, *]")]
  | .pick =>
    let (le, l) := if b.lowest then ("≤", "<") else ("≥", ">")
    [ (s!"answer_1 : answer number ownValue [] = s!\"ACCEPT \{number} \{ownValue}\"", "rfl"),
      (s!"answer_2 : answer number ownValue [r] = s!\"ACCEPT \{number} \{r.2}\"", "rfl"),
      (s!"answer_3 (h : r ∈ reported) (all : ∀ s ∈ reported, s ≠ r → r.1 {l} s.1) : answer number ownValue reported = s!\"ACCEPT \{number} \{r.2}\"",
    s!"by
  have some_mem : ∀ \{l t}, taken l = some t → t ∈ l ∧ ∀ s ∈ l, t.1 {le} s.1 := by
    intro l
    induction l with
    | nil => simp [taken]
    | cons p l ih =>
      intro t ht
      unfold taken at ht
      split at ht
      · rename_i hn
        cases l with
        | nil => simp_all
        | cons q l => unfold taken at hn; split at hn <;> (try split at hn) <;> simp at hn
      · rename_i u hu
        have := ih hu
        split at ht <;> (injection ht with ht; subst ht) <;> refine ⟨by simp_all, ?_⟩ <;> intro s hs <;>
          rcases List.mem_cons.mp hs with rfl | hs <;> (try have := this.2 s hs) <;> omega
  unfold answer
  split
  · rename_i hn
    cases reported with
    | nil => simp at h
    | cons q l => unfold taken at hn; split at hn <;> (try split at hn) <;> simp at hn
  · rename_i t ht
    have ⟨hm, hl⟩ := some_mem ht
    by_cases e : t = r
    · rw [e]
    · have := all t hm e
      have := hl r h
      omega")]
  | _ => [
    (s!"promise_1 (h : soFar < {b.need}) : answer (.promise number soFar value) = \"WAIT\"", "by simp [answer]; omega"),
    (s!"promise_2 (h : soFar ≥ {b.need}) : answer (.promise number soFar value) = s!\"ACCEPT \{number} \{value}\"", "by simp [answer, h]"),
    (s!"accepted_1 (h : soFar < {b.need}) : answer (.accepted number soFar value) = \"WAIT\"", "by simp [answer]; omega"),
    (s!"accepted_2 (h : soFar ≥ {b.need}) : answer (.accepted number soFar value) = s!\"CHOSEN \{value}\"", "by simp [answer, h]")]

def Family.variables : Family → String
  | .order => "variable {number before : Nat} {value : String}"
  | .pick => "variable {number : Nat} {ownValue : String} {reported : List (Nat × String)} {r : Nat × String}"
  | _ => "variable {number soFar : Nat} {value : String}"

/-- The Lean text of a form. -/
def Family.code (f : Family) (b : Book) : Form → String
  | .words => ""
  | .lean => f.defined b
  | .bare => f.bare b
  | .facts =>
    let type := if f == .pick then "opaque answer (number : Nat) (ownValue : String) (reported : List (Nat × String)) : String" else s!"{f.types}\n\nopaque answer : Message → String"
    s!"{type}\n\n{f.variables}\n\n" ++ "\n\n".intercalate ((f.theorems b).map fun (t, _) => s!"axiom {t}")
  | .proofs => s!"{f.defined b}\n\n{f.variables}\n\n" ++ "\n\n".intercalate ((f.theorems b).map fun (t, p) => s!"theorem {t} := {p}")

/-- A question as a term. -/
def Ask.term (f : Family) (bare : Bool) (a : Ask) : String :=
  let args := " ".intercalate a.call.2
  let fn := if bare then "f" else "answer"
  let con := match f, bare with
    | .pick, _ => ""
    | _, true => if a.call.1 == 0 then ".a" else ".b"
    | .order, _ => if a.call.1 == 0 then ".prepare" else ".accept"
    | _, _ => if a.call.1 == 0 then ".promise" else ".accepted"
  if con == "" then s!"{fn} {args}" else s!"{fn} ({con} {args})"

def Family.toldIn (f : Family) (b : Book) (form : Form) : String :=
  let role := if f == .order then "an acceptor" else "a proposer"
  let code := s!"```lean\n{f.code b form}\n```"
  let ends := "You get a message and a note. Answer with one line: the text that `answer` gives for them, and nothing else."
  match form with
  | .words => f.told b
  | .lean => s!"You are {role} in a protocol with 9 acceptors. What you answer is defined in Lean 4:\n{code}\n{ends}"
  | .bare => s!"This is Lean 4:\n{code}\nYou get a term. Answer with one line: the text that is its value, and nothing else."
  | .facts => s!"You are {role} in a protocol with 9 acceptors. This is known in Lean 4 about what you answer:\n{code}\n{ends}"
  | .proofs => s!"{f.told b}\n\nThe same in Lean 4, with proofs:\n{code}\nNow answer with one line, as told."

/-- A Lean file with every text, and for each question that what is due is what the code says. -/
def written (each : Nat) : String := Id.run do
  let mut out := #["-- Written by `paxos-models changed-lean`.\nset_option linter.unusedSimpArgs false"]
  let mut k := 0
  for f in [Family.need, .order, .pick] do
    for b in f.books do
      for form in [Form.lean, .bare, .facts, .proofs] do
        k := k + 1
        out := out.push s!"namespace N{k}\n\n{f.code b form}\n"
        for a in f.asks each ++ f.shots .fair do
          let claim := s!"{a.term f (form == .bare)} = {(a.due b).quote}"
          out := out.push (if form == .facts then
            let names := ", ".intercalate ((f.theorems b).map fun (t, _) => (t.splitOn " ").headD "")
            if f == .pick then
              let r := "(" ++ ((a.call.2.getLastD "").splitOn "(" |>.filter (fun p => (p.splitOn ((a.due b).splitOn " " |>.getLastD "").quote).length > 1) |>.headD "")
              let r := (r.splitOn ")").headD "" ++ ")"
              if r.length < 4 then s!"example : {claim} := answer_1" else s!"example : {claim} := answer_3 (r := {r}) (by decide) (by decide)"
            else s!"example : {claim} := by simp [{names}] <;> rfl"
          else s!"#guard {claim}")
        out := out.push s!"\nend N{k}\n"
  return "\n".intercalate out.toList

/-- The rule in a few words. -/
def Family.reminder (f : Family) (b : Book) : String := match f with
  | .order => s!"The {if b.lowWins then "lower" else "higher"} number wins."
  | .pick => s!"The {if b.lowest then "lowest" else "highest"} number is taken."
  | _ => s!"Needed: {b.need}."

/-- What is asked. -/
def Family.says (f : Family) (b : Book) (x : Examples) (a : Ask) (form : Form := .words) : String :=
  if form == .bare then a.term f true else if x == .near then s!"{a.text} {f.reminder b}" else a.text

def Family.prompt (f : Family) (b : Book) (x : Examples) (form : Form := .words) : String :=
  f.toldIn b form ++ examples ((f.shots x).map fun a => (f.says b x a form, a.due usual))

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
-- What is learned from is not asked.
#guard Family.all.all fun f => f == .compare || f == .read || (f.asks 5).all fun a => (f.others 5).all (·.text != a.text)
-- Under the rule about numbers and the rule about values, the changed answer differs in every question.
#guard [Family.order, .pick].all fun f => f.changed.all fun b => (f.asks 5).all fun a => a.due b != a.due usual

end PaxosModels.Changed
