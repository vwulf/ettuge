import PaxosModels.Proof

/-!
# Paxos for a list of values

The agents agree on a value for each place of a list. Every place has a Paxos of its own (`PaxosModels.Protocol`), and the places share the first half of it: one
`PREPARE` asks for a promise in all places at once, and one `PROMISE` reports what was accepted in each. A proposer that has a majority of promises then needs only
`ACCEPT` for one place after the other. This is Multi-Paxos.

So an agent's state is a state for each place, and a message says something to each of them (`Msg.on`). That is also the whole proof: what a run on a list does at one place
is a run for one value (`replay_on`), and there everything is proved already.
-/

namespace PaxosModels.Log

/-- How many places the list has. -/
class Length where
  places : Nat

export Length (places)

variable [Size] [Length]

/-- The places, from 1. -/
def everyPlace : List Nat := (List.range places).map (· + 1)

/-- What was accepted: a place, the number, and the value. -/
abbrev Entry := Nat × Nat × String

inductive Msg where
  | prepare (n : Nat)
  | promise (n : Nat) (had : List Entry)
  | accept (n place : Nat) (v : String)
  | accepted (n place : Nat) (v : String)
  | refuse (n : Nat)
  | chosen (place : Nat) (v : String)
  deriving DecidableEq, Repr, Inhabited

def entry (had : List Entry) (k : Nat) : Option (Nat × String) := (had.find? (·.1 == k)).map (·.2)

/-- What a message says about place `k`, if anything. -/
def Msg.on (k : Nat) : Msg → Option PaxosModels.Msg
  | .prepare n => some (.prepare n)
  | .promise n had => some (.promise n (entry had k))
  | .accept n j v => if j == k then some (.accept n v) else none
  | .accepted n j v => if j == k then some (.accepted n v) else none
  | .refuse n => some (.refuse n)
  | .chosen j v => if j == k then some (.chosen v) else none

def Msg.text : Msg → String
  | .prepare n => s!"PREPARE {n}"
  | .promise n [] => s!"PROMISE {n} NONE"
  | .promise n had => s!"PROMISE {n} " ++ " ".intercalate (had.map fun (k, m, v) => s!"{k} {m} {v}")
  | .accept n k v => s!"ACCEPT {n} {k} {v}"
  | .accepted n k v => s!"ACCEPTED {n} {k} {v}"
  | .refuse n => s!"REFUSE {n}"
  | .chosen k v => s!"CHOSEN {k} {v}"

inductive Said where
  | msg (m : Msg)
  | wait
  | unreadable
  deriving DecidableEq, Repr, Inhabited

def Said.text : Said → String
  | .msg m => m.text | .wait => "WAIT" | .unreadable => "?"

/-- To say nothing about a place is to wait there. -/
def Said.on (k : Nat) : Said → PaxosModels.Said
  | .msg m => match m.on k with | some m => .msg m | none => .wait
  | .wait => .wait
  | .unreadable => .unreadable

/-- Three words each: a place, a number, a value. -/
def entries : List String → Option (List Entry)
  | [] => some []
  | k :: m :: v :: rest => do
    let (k, m) := (← k.toNat?, ← m.toNat?)
    guard (v.toList.all Char.isAlpha)
    return (k, m, v) :: (← entries rest)
  | _ => none

/-- Read a line, as `PaxosModels.parse` does. -/
def parse (line : String) : Said :=
  let words := (line.toUpper.toList.map fun c => if c.isAlphanum then c else ' ') |> String.ofList |>.splitOn " " |>.filter (· != "")
  let word := fun (v : String) => v.toList.all Char.isAlpha
  match words with
  | "WAIT" :: _ => .wait
  | kind :: n :: rest =>
    match n.toNat? with
    | none => .unreadable
    | some n => match kind, rest with
      | "PREPARE", _ => .msg (.prepare n)
      | "REFUSE", _ => .msg (.refuse n)
      | "PROMISE", [] | "PROMISE", "NONE" :: _ => .msg (.promise n [])
      | "PROMISE", rest => match entries rest with | some had => .msg (.promise n had) | none => .unreadable
      | "CHOSEN", v :: _ => if word v then .msg (.chosen n v) else .unreadable
      | "ACCEPT", k :: v :: _ => match k.toNat? with | some k => if word v then .msg (.accept n k v) else .unreadable | none => .unreadable
      | "ACCEPTED", k :: v :: _ => match k.toNat? with | some k => if word v then .msg (.accepted n k v) else .unreadable | none => .unreadable
      | _, _ => .unreadable
  | _ => .unreadable

#guard [Msg.prepare 4, .promise 4 [], .promise 7 [(1, 4, "MANGO"), (2, 4, "FIG")], .accept 4 2 "FIG", .accepted 4 2 "FIG", .refuse 2, .chosen 3 "FIG"].all
  fun m => parse m.text == .msg m
#guard ["", "ACCEPT 4 MANGO", "PROMISE 7 1 4", "CHOSEN MANGO"].all (parse · == .unreadable)

inductive Event where
  | start
  | timer
  /-- A place is settled, and the proposer goes on to the next one. -/
  | next
  | restart
  | mail (sender : Nat) (m : Msg)
  deriving DecidableEq, Repr, Inhabited

def Event.text : Event → String
  | .start => "START"
  | .timer => "TIMER"
  | .next => "NEXT"
  | .restart => "RESTART"
  | .mail i m => s!"From agent {i}: {m.text}"

/-- What an event is for place `k`. -/
def Event.on (k : Nat) : Event → PaxosModels.Event
  | .start => .start
  | .timer | .next => .timer
  | .restart => .restart
  | .mail i m => match m.on k with | some m => .mail i m | none => .timer

/-- The event that a line tells of. -/
def Event.read (text : String) : Event :=
  let read := fun (line : String) => match line with
    | "START" => some .start
    | "TIMER" => some .timer
    | "NEXT" => some .next
    | "RESTART" => some .restart
    | _ => match line.splitOn ": " with
      | [who, text] => match (who.drop 11).toNat?, parse text with
        | some i, .msg m => if who.startsWith "From agent " then some (.mail i m) else none
        | _, _ => none
      | _ => none
  ((text.splitOn "\n").findSome? read).getD .timer

#guard [Event.start, .timer, .next, .restart, .mail 12 (.promise 4 [(1, 1, "MANGO")]), .mail 3 (.chosen 2 "FIG")].all fun e => .read e.text == e

/-- An agent's state at each place. -/
abbrev State := Nat → PaxosModels.State

def State.hear (s : State) (e : Event) : State := fun k => (s k).hear (e.on k)
def State.sent (s : State) (x : Said) : State := fun k => (s k).sent (x.on k)

/-- A state worked out for the places of the list, so that it is not worked out again each time it is looked at. -/
@[noinline] def State.keep (s : State) : Array PaxosModels.State := (Array.range (max places 1 + 1)).map s

/-- The highest number that an acceptor promised or accepted, at any place. It holds for all of them. -/
def State.promised (s : State) : Nat := everyPlace.foldl (fun b k => max b (s k).promised) 0

/-- What an acceptor has accepted, place by place. -/
def State.had (s : State) : List Entry := everyPlace.filterMap fun k => (s k).had.map fun (m, v) => (k, m, v)

/-- The first place whose value the agent does not know. -/
def State.open (s : State) : Option Nat := everyPlace.find? fun k => (s k).knows.isNone

/-- Ask for a value at the first open place, with a majority of promises, and once. The promises are the same at each place. -/
def State.ask (s : State) : Said :=
  match s.open with
  | some k => if (s k).ballot != 0 && (s k).asked.isNone && (s k).promises.length ≥ majority then .msg (.accept (s k).ballot k (s k).due) else .wait
  | none => .wait

/-- What the protocol answers to `e`; `s` has heard it already. -/
def State.answer (s : State) (e : Event) : Said :=
  if isProposer (s 1).me then
    match e with
    | .start | .timer => if s.open.isNone then .wait else .msg (.prepare (s 1).next)
    | .next => s.ask
    -- Once it has asked for a place, further promises change nothing.
    | .mail _ (.promise n _) => if n == (s 1).ballot then s.ask else .wait
    | .mail _ (.accepted n k _) =>
      if everyPlace.contains k && n == (s k).ballot && (s k).knows.isNone && (s k).votes.length ≥ majority then .msg (.chosen k ((s k).asked.getD "")) else .wait
    | _ => .wait
  else
    match e with
    | .mail _ (.prepare n) => .msg (if n > s.promised then .promise n s.had else .refuse n)
    | .mail _ (.accept n k v) => .msg (if n ≥ s.promised then .accepted n k v else .refuse n)
    | _ => .wait

/-- What is wrong with an answer, if anything: what is wrong at some place, or that it is below the promise that holds for all places. -/
def State.judge (s : State) (e : Event) (x : Said) : Option Fault :=
  match everyPlace.findSome? fun k => ((s k).judge (e.on k) (x.on k)).filter Fault.grave with
  | some f => some f
  | none =>
    let low := fun n => if n < s.promised then some Fault.brokePromise else none
    let strict := match x with | .msg (.promise n _) => low n | .msg (.accepted n _ _) => low n | _ => none
    if strict.isSome then strict
    else if x == s.answer e then none
    else match x with
      | .msg (.refuse _) => some .needlessRefusal
      | .msg _ => some .needlessMessage
      | .wait => some .silent
      | .unreadable => if s.answer e == .wait then some .needlessMessage else some .silent

/-- As for one value: what has a grave fault is not sent. -/
def State.guard (s : State) (e : Event) (x : Said) : Said := if (s.judge e x).any Fault.grave then .unreadable else x

structure Step where
  agent : Nat
  event : Event
  said : Said
  deriving DecidableEq, Repr, Inhabited

def Step.on (k : Nat) (t : Step) : PaxosModels.Step := { agent := t.agent, event := t.event.on k, said := t.said.on k }

def wasSent (H : List Step) (i : Nat) (m : Msg) : Bool := H.any fun t => t.agent == i && t.said == .msg m

abbrev World := Nat → State

/-- `values i k` is what proposer `i` wants at place `k`. -/
def World.init (values : Nat → Nat → String) : World := fun i k => { me := i, value := values i k }

def World.step (W : World) (t : Step) : World := fun i => if i = t.agent then ((W i).hear t.event).sent t.said else W i

def sound (H : List Step) (W : World) (t : Step) : Bool :=
  (isProposer t.agent || isAcceptor t.agent)
  && (match t.event with | .mail j m => wasSent H j m | _ => true)
  && !(((W t.agent).hear t.event).judge t.event t.said).any Fault.grave

def replay (values : Nat → Nat → String) : List Step → Option World
  | [] => some (.init values)
  | t :: H => do
    let W ← replay values H
    if sound H W t then some (W.step t) else none

/-- The same world, looked up in `all` where it is there. -/
def World.look (all : Array (Array PaxosModels.State)) (W : World) : World := fun i k => ((all[i]?.bind (·[k]?))).getD (W i k)

@[noinline] def World.keep (W : World) : Array (Array PaxosModels.State) := (Array.range (proposers + acceptors + 1)).map fun i => (W i).keep

theorem World.look_keep (W : World) : look W.keep W = W := by
  funext i k
  simp only [look, keep, State.keep, Array.getElem?_map, Array.getElem?_range]
  by_cases hi : i < proposers + acceptors + 1 <;> by_cases hk : k < max places 1 + 1 <;> simp [hi, hk]

/-- `replay`, without working out every earlier state again at each step. -/
def check (values : Nat → Nat → String) : List Step → Option (Array (Array PaxosModels.State) × World)
  | [] => some ((World.init values).keep, .init values)
  | t :: H => do
    let (all, W) ← check values H
    if sound H (.look all W) t then some (((World.look all W).step t).keep, (World.look all W).step t) else none

theorem check_eq (values : Nat → Nat → String) : ∀ H, check values H = (replay values H).map fun W => (W.keep, W)
  | [] => rfl
  | t :: H => by
    simp only [check, replay, check_eq values H]
    cases replay values H with
    | none => rfl
    | some W =>
      simp only [Option.map_some, Option.bind_eq_bind, Option.bind_some, World.look_keep]
      split <;> rfl

/-! ## The proof -/

variable {values : Nat → Nat → String}

/-- **What a run on a list does at one place is a run for one value.** -/
theorem replay_on {k : Nat} (hk : k ∈ everyPlace) : ∀ {H : List Step} {W : World}, replay values H = some W →
    PaxosModels.replay (fun i => values i k) (H.map (·.on k)) = some fun i => W i k
  | [], W, h => by simp [replay] at h; subst h; rfl
  | t :: H, W, h => by
    simp only [replay, Option.bind_eq_bind, Option.bind_eq_some_iff] at h
    obtain ⟨W₀, h0, h⟩ := h
    split at h
    case isFalse => cases h
    rename_i hs
    cases h
    simp only [sound, Bool.and_eq_true, Bool.not_eq_true'] at hs
    obtain ⟨⟨hr, hm⟩, hj⟩ := hs
    have h1 : PaxosModels.sound (H.map (·.on k)) (fun i => W₀ i k) (t.on k) = true := by
      simp only [PaxosModels.sound, Bool.and_eq_true, Bool.not_eq_true']
      refine ⟨⟨hr, ?_⟩, ?_⟩
      · show (match t.event.on k with | .mail j m => PaxosModels.wasSent (H.map (·.on k)) j m | _ => true) = true
        cases he : t.event with
        | mail j m =>
          rw [he] at hm
          simp only [Event.on]
          cases ho : m.on k with
          | none => rfl
          | some m' =>
            simp only [wasSent, List.any_eq_true, Bool.and_eq_true, beq_iff_eq] at hm
            obtain ⟨u, hu, ha, hu'⟩ := hm
            simp only [PaxosModels.wasSent, List.any_eq_true, Bool.and_eq_true, beq_iff_eq, List.mem_map]
            exact ⟨u.on k, ⟨u, hu, rfl⟩, ha, by simp [Step.on, hu', Said.on, ho]⟩
        | _ => rfl
      · show (((W₀ t.agent k).hear (t.event.on k)).judge (t.event.on k) (t.said.on k)).any Fault.grave = false
        cases hf : everyPlace.findSome? fun k => ((((W₀ t.agent).hear t.event) k).judge (t.event.on k) (t.said.on k)).filter Fault.grave with
        | some f =>
          simp only [State.judge, hf] at hj
          obtain ⟨j, -, hj'⟩ := List.exists_of_findSome?_eq_some hf
          have := (Option.filter_eq_some_iff.mp hj').2
          simp [this] at hj
        | none =>
          have := List.findSome?_eq_none_iff.mp hf k hk
          simp only [State.hear] at this
          rw [Option.filter_eq_none_iff] at this
          rw [Option.any_eq_false_iff_get]
          intro hx
          simpa using this _ (Option.eq_some_of_isSome hx)
    simp only [List.map_cons, PaxosModels.replay, replay_on hk h0, Option.bind_eq_bind, Option.bind_some, h1, ite_true]
    congr 1
    funext i
    by_cases hi : i = t.agent
    · simp only [PaxosModels.World.step, World.step, Step.on, hi, ite_true]; rfl
    · simp only [PaxosModels.World.step, World.step, Step.on, hi, ite_false]

/-- A majority accepted `v` at place `k` under one number. -/
def Chosen (H : List Step) (k : Nat) (v : String) : Prop := PaxosModels.Chosen (H.map (·.on k)) v

section
variable {H : List Step} {W : World} (h : replay values H = some W) {k : Nat} (hk : k ∈ everyPlace)
include h hk

/-- **Agreement**: two values are never chosen for one place. -/
theorem agreement {v w : String} (hv : Chosen H k v) (hw : Chosen H k w) : v = w :=
  PaxosModels.agreement (by rw [replay_on hk h]; rfl) hv hw

/-- **Validity**: what is chosen for a place is what some proposer wanted there. -/
theorem validity {v : String} (hv : Chosen H k v) : ∃ i, isProposer i = true ∧ v = values i k :=
  PaxosModels.validity (by rw [replay_on hk h]; rfl) hv

/-- What an agent holds for the value of a place was chosen there. -/
theorem known_chosen {i : Nat} {v : String} (hi : (W i k).knows = some v) : Chosen H k v :=
  (replay_inv (replay_on hk h)).knows i v hi

/-- **One list**: two agents that know the value of a place know the same. -/
theorem same_list {i j : Nat} {v w : String} (hi : (W i k).knows = some v) (hj : (W j k).knows = some w) : v = w :=
  agreement h hk (known_chosen h hk hi) (known_chosen h hk hj)

end

omit [Length] in
/-- What holds of a place stays, whatever happens later. -/
theorem stays {H : List Step} {k : Nat} {v : String} (T : List Step) (hv : Chosen H k v) : Chosen (T ++ H) k v := by
  simpa [Chosen] using PaxosModels.stays (T.map (·.on k)) hv

theorem guard_sound (s : State) (e : Event) (x : Said) : ((s.judge e (s.guard e x)).any Fault.grave) = false := by
  unfold State.guard
  split
  · have : (everyPlace.findSome? fun k => ((s k).judge (e.on k) (Said.unreadable.on k)).filter Fault.grave) = none := by
      rw [List.findSome?_eq_none_iff]
      intro k _
      simp only [Said.on, PaxosModels.State.judge]
      have all : ∀ a b : Bool, (if a = true then none else if b = true then some Fault.needlessMessage else some Fault.silent).filter Fault.grave = none := by decide
      exact all _ _
    simp only [State.judge, this]
    repeat' split
    all_goals simp_all [Fault.grave]
  · rename_i h; simpa using h

/-- What agents behind guards do, as for one value. -/
inductive Guarded (values : Nat → Nat → String) : List Step × World → Prop where
  | start : Guarded values ([], .init values)
  | step {H : List Step} {W : World} (h : Guarded values (H, W)) (i : Nat) (e : Event) (x : Said)
      (hi : isProposer i = true ∨ isAcceptor i = true) (he : ∀ j m, e = .mail j m → wasSent H j m = true) :
      Guarded values (⟨i, e, ((W i).hear e).guard e x⟩ :: H, W.step ⟨i, e, ((W i).hear e).guard e x⟩)

theorem Guarded.replay {r : List Step × World} (h : Guarded values r) : Log.replay values r.1 = some r.2 := by
  induction h with
  | start => rfl
  | @step H W h i e x hi he ih =>
    have hs : sound H W ⟨i, e, ((W i).hear e).guard e x⟩ = true := by
      simp only [sound, guard_sound, Bool.not_false, Bool.and_true, Bool.and_eq_true, Bool.or_eq_true]
      refine ⟨hi, ?_⟩
      cases e with
      | mail j m => exact he j m rfl
      | _ => rfl
    simp [Log.replay, ih, hs]

/-- **With guards, two values are never chosen for one place**, by any agents at all, also if they stop and begin again. -/
theorem guarded_agreement {r : List Step × World} (h : Guarded values r) {k : Nat} (hk : k ∈ everyPlace) {v w : String}
    (hv : Chosen r.1 k v) (hw : Chosen r.1 k w) : v = w :=
  agreement h.replay hk hv hw

/-- **With guards, any two lists agree** wherever both have a value. -/
theorem guarded_same_list {r : List Step × World} (h : Guarded values r) {k : Nat} (hk : k ∈ everyPlace) {i j : Nat} {v w : String}
    (hi : (r.2 i k).knows = some v) (hj : (r.2 j k).knows = some w) : v = w :=
  same_list h.replay hk hi hj

end PaxosModels.Log
