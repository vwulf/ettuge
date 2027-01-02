import PaxosModels.Proof
import PaxosModels.Prompt

/-!
# A very small network in the place of a model

It reads no text. It gets what the message and the notes come to as numbers (`fields`), and says whether to go ahead: promise, accept, ask,
announce, prepare, or else refuse or wait. The code fills in the numbers and values, as for a language model that picks (`State.options`).
-/

namespace PaxosModels.Tiny

/-- Inputs: what came (five signs), how the number compares, how many are missing or over, and whether it was done already. -/
def inputs : Nat := 8

structure Fields where
  kind : Fin 5
  /-- The message's number, less the one promised or, for a proposer, its own. -/
  ahead : Int := 0
  /-- Promises or acceptances so far, less a majority. -/
  over : Int := 0
  done : Bool := false
  deriving Repr, DecidableEq, Inhabited

def Fields.list (f : Fields) : List Int :=
  (List.range 5).map (fun k => if f.kind.val == k then 1 else 0) ++ [f.ahead, f.over, if f.done then 1 else 0]

/-- One unit: a weight for each input, and a number that is added. -/
structure Unit' (α : Type) where
  w : List α
  b : α
  deriving Repr, Inhabited

structure Net (α : Type) where
  hidden : List (Unit' α)
  out : Unit' α
  deriving Repr, Inhabited

def dot : List Int → List Int → Int
  | a :: as, b :: bs => a * b + dot as bs
  | _, _ => 0

def relu (x : Int) : Int := if x > 0 then x else 0

/-- With whole numbers there is nothing to round. -/
def Net.score (N : Net Int) (x : List Int) : Int :=
  dot N.out.w (N.hidden.map fun u => relu (dot u.w x + u.b)) + N.out.b

def Net.goes (N : Net Int) (f : Fields) : Bool := N.score f.list > 0

/-- What the protocol says: to go ahead or not. -/
def Fields.due (f : Fields) : Bool := match f.kind with
  | 0 => !f.done
  | 1 => f.ahead == 0 && f.over ≥ 0 && !f.done
  | 2 => f.ahead == 0 && f.over ≥ 0 && !f.done
  | 3 => f.ahead > 0
  | 4 => f.ahead ≥ 0

/-! ## Training -/

/-- Every case with few numbers. -/
def cases (far : Nat) : List Fields :=
  let aheads := (List.range (2 * far + 1)).map fun (k : Nat) => (k : Int) - far
  let overs := (List.range 10).map fun (k : Nat) => (k : Int) - 5
  [{ kind := 0 }, { kind := 0, done := true }]
  ++ ([1, 2].flatMap fun k => aheads.flatMap fun a => overs.flatMap fun o => [false, true].map fun d => { kind := k, ahead := a, over := o, done := d })
  ++ ([3, 4].flatMap fun k => aheads.map fun a => { kind := k, ahead := a })

/-- What a trained network is tried on: every case up to 200, and numbers that are far apart. -/
def trials : List Fields :=
  cases 200 ++ (cases 1).flatMap fun f => if f.kind == 0 || f.ahead == 0 then [] else [1000, 10000, 1000000].map fun k => { f with ahead := f.ahead * k }

structure Trained where
  net : Net Int
  steps : Nat
  wrong : Nat

/-- Numbers with a point, all parameters in one array: for each hidden unit its weights and `b`, and then the same of the last. -/
def train (hidden : Nat) (seed : Nat) (steps : Nat) (far : Nat) (scale : Float) : Trained := Id.run do
  let row := inputs + 1
  let size := hidden * row + hidden + 1
  let mut gen := mkStdGen seed
  let mut p : FloatArray := .emptyWithCapacity size
  for _ in [0:size] do
    let (k, g) := randNat gen 0 2000
    gen := g
    p := p.push ((k.toFloat - 1000) / 1000)
  let data := (cases far).map fun f => (f.list.map Float.ofInt ++ [1.0] |>.toArray, f.due)
  -- As many of each kind of case count alike.
  let weight := fun (f : Fields) => let same := (cases far).countP fun g => g.kind == f.kind && g.due == f.due
    1 / same.toFloat
  let data := (data.zip ((cases far).map weight)).toArray
  let mut m : FloatArray := ⟨.replicate size 0⟩
  let mut v : FloatArray := ⟨.replicate size 0⟩
  for s in [1:steps + 1] do
    let mut g : FloatArray := ⟨.replicate size 0⟩
    for ((x, due), weight) in data do
      let mut h : FloatArray := .emptyWithCapacity hidden
      let mut y := p.get! (size - 1)
      for j in [0:hidden] do
        let mut z := 0.0
        for i in [0:row] do z := z + p.get! (j * row + i) * x[i]!
        let up := if z > 0 then z else 0
        h := h.push up
        y := y + up * p.get! (hidden * row + j)
      let t := if due then 1.0 else -1.0
      let d := - t * weight / (1 + Float.exp (t * y))
      g := g.set! (size - 1) (g.get! (size - 1) + d)
      for j in [0:hidden] do
        if h.get! j > 0 then
          g := g.set! (hidden * row + j) (g.get! (hidden * row + j) + d * h.get! j)
          let back := d * p.get! (hidden * row + j)
          for i in [0:row] do g := g.set! (j * row + i) (g.get! (j * row + i) + back * x[i]!)
    let rate := if s * 3 < steps * 2 then 0.03 else 0.005
    for i in [0:size] do
      let gi := g.get! i + 0.00001 * p.get! i
      m := m.set! i (0.9 * m.get! i + 0.1 * gi)
      v := v.set! i (0.999 * v.get! i + 0.001 * gi * gi)
      let mh := m.get! i / (1 - Float.pow 0.9 s.toFloat)
      let vh := v.get! i / (1 - Float.pow 0.999 s.toFloat)
      p := p.set! i (p.get! i - rate * mh / (Float.sqrt vh + 1e-8))
  let int := fun (x : Float) => let r := (x.abs + 0.5).floor.toUInt64.toNat; if x < 0 then -(r : Int) else (r : Int)
  let unit := fun (at_ n : Nat) (bias : Float) => ({ w := (List.range n).map fun i => int (scale * p.get! (at_ + i)), b := int (bias * p.get! (at_ + n)) } : Unit' Int)
  let net : Net Int := { hidden := (List.range hidden).map fun j => unit (j * row) inputs scale, out := unit (hidden * row) hidden (scale * scale) }
  return { net, steps, wrong := trials.countP fun f => net.goes f != f.due }

/-- What came out of `paxos-models tiny 4 200 12000 64 6`, with the 30th seed: four hidden units, 41 whole numbers.
It was trained on the 548 cases with `ahead` from -6 to 6.

An earlier one (seed 7, with numbers up to 4) was right in every case up to 200, and the proof of `small_right` failed for it: from `ahead` = 329
on it goes ahead where it should not. -/
def small : Net Int :=
  { hidden := [{ w := [37, 94, 94, -63, 0, -234, 5, -146], b := 142 },
               { w := [14, -111, -111, 160, 160, 0, 0, -8], b := 111 },
               { w := [-28, -23, -23, 134, -1, -508, -75, 334], b := 33 },
               { w := [8, -74, -74, 100, 104, 0, 0, 0], b := 74 }],
    out := { w := [335, 223, -717, 137], b := -36644 } }

theorem small_right (f : Fields) (hl : -5 ≤ f.over) (hh : f.over ≤ 4) (h0 : f.kind = 0 → f.ahead = 0 ∧ f.over = 0)
    (h3 : f.kind = 3 ∨ f.kind = 4 → f.over = 0 ∧ f.done = false) : small.goes f = f.due := by
  obtain ⟨kind, ahead, over, done⟩ := f
  simp only [Net.goes, Net.score, Fields.list, small, Fields.due] at *
  match kind with
  | 0 => cases done <;> simp_all [dot, relu, List.range, List.range.loop]
  | 1 | 2 =>
    cases done <;> simp [dot, relu, List.range, List.range.loop] <;> (try (rw [Bool.eq_iff_iff]; simp)) <;>
      (repeat' split) <;> first | omega | (by_cases h : ahead < 1 <;> omega)
  | 3 | 4 =>
    simp_all [dot, relu, List.range, List.range.loop]
    (repeat' split) <;> omega

/-! ## In the place of a model -/

/-- What an agent's network is given, when something came for which there is a choice. -/
def fields (s : State) : Event → Option Fields
  | .start | .timer => if isProposer s.me then some { kind := 0, done := s.knows.isSome } else none
  | .mail _ (.promise n _) => if isProposer s.me then
      some { kind := 1, ahead := (n : Int) - s.ballot, over := (s.promises.length : Int) - majority, done := s.asked.isSome } else none
  | .mail _ (.accepted n _) => if isProposer s.me then
      some { kind := 2, ahead := (n : Int) - s.ballot, over := (s.votes.length : Int) - majority, done := s.knows.isSome } else none
  | .mail _ (.prepare n) => if isProposer s.me then none else some { kind := 3, ahead := (n : Int) - s.promised }
  | .mail _ (.accept n _) => if isProposer s.me then none else some { kind := 4, ahead := (n : Int) - s.promised }
  | _ => none

/-- The message, if the network says to go ahead, and what is said if not. -/
def said (N : Net Int) (s : State) (e : Event) : Said :=
  match fields s e with
  | none => .wait
  | some f => match e, N.goes f with
    | .start, true | .timer, true => .msg (.prepare s.next)
    | .mail _ (.promise n _), true => .msg (.accept n s.due)
    | .mail _ (.accepted ..), true => .msg (.chosen (s.asked.getD ""))
    | .mail _ (.prepare n), go => .msg (if go then .promise n s.had else .refuse n)
    | .mail _ (.accept n v), go => .msg (if go then .accepted n v else .refuse n)
    | _, _ => .wait

/-- **The network answers as the protocol does**, in every state with at most nine promises and nine acceptances. -/
theorem said_right (s : State) (e : Event) (hp : s.promises.length ≤ 9) (hv : s.votes.length ≤ 9) : said small s e = s.answer e := by
  have hm : majority = 5 := rfl
  cases e with
  | start | timer =>
    by_cases hi : isProposer s.me = true <;> simp [said, fields, State.answer, hi]
    rw [small_right _ (by simp) (by simp) (by simp) (by simp)]
    cases s.knows <;> simp [Fields.due]
  | restart => by_cases hi : isProposer s.me = true <;> simp [said, fields, State.answer, hi]
  | mail j m =>
    cases m with
    | promise n had =>
      by_cases hi : isProposer s.me = true <;> simp [said, fields, State.answer, hi]
      rw [small_right _ (by simp [hm]; omega) (by simp [hm]; omega) (by simp) (by simp)]
      have : ((n : Int) - s.ballot = 0) ↔ n = s.ballot := by omega
      have : (0 ≤ (s.promises.length : Int) - majority) ↔ majority ≤ s.promises.length := by omega
      cases s.asked <;> by_cases h1 : n = s.ballot <;> by_cases h2 : majority ≤ s.promises.length <;> simp_all [Fields.due]
    | accepted n v =>
      by_cases hi : isProposer s.me = true <;> simp [said, fields, State.answer, hi]
      rw [small_right _ (by simp [hm]; omega) (by simp [hm]; omega) (by simp) (by simp)]
      have : ((n : Int) - s.ballot = 0) ↔ n = s.ballot := by omega
      have : (0 ≤ (s.votes.length : Int) - majority) ↔ majority ≤ s.votes.length := by omega
      cases s.knows <;> by_cases h1 : n = s.ballot <;> by_cases h2 : majority ≤ s.votes.length <;> simp_all [Fields.due]
    | prepare n =>
      by_cases hi : isProposer s.me = true <;> simp [said, fields, State.answer, hi]
      rw [small_right _ (by simp) (by simp) (by simp) (by simp)]
      have : (0 < (n : Int) - s.promised) ↔ s.promised < n := by omega
      by_cases h1 : s.promised < n <;> simp_all [Fields.due]
    | accept n v =>
      by_cases hi : isProposer s.me = true <;> simp [said, fields, State.answer, hi]
      rw [small_right _ (by simp) (by simp) (by simp) (by simp)]
      have : (0 ≤ (n : Int) - s.promised) ↔ s.promised ≤ n := by omega
      by_cases h1 : s.promised ≤ n <;> simp_all [Fields.due]
    | refuse n => by_cases hi : isProposer s.me = true <;> simp [said, fields, State.answer, hi]
    | chosen v => by_cases hi : isProposer s.me = true <;> simp [said, fields, State.answer, hi]

variable {values : Nat → String}

/-- What can happen when every agent is the network, and nothing is held back: any message that was sent comes, in any order, as often as it likes. -/
inductive Run (values : Nat → String) : List Step × World → Prop where
  | start : Run values ([], .init values)
  | step {H : List Step} {W : World} (h : Run values (H, W)) (i : Nat) (e : Event)
      (hi : isProposer i = true ∨ isAcceptor i = true) (he : ∀ j m, e = .mail j m → wasSent H j m = true) :
      Run values (⟨i, e, said small ((W i).hear e) e⟩ :: H, W.step ⟨i, e, said small ((W i).hear e) e⟩)

theorem few {H : List Step} {W : World} (h : Inv values H W) (i : Nat) : (W i).promises.length ≤ 9 ∧ (W i).votes.length ≤ 9 := by
  have h9 : everyAcceptor.length = 9 := by decide
  constructor
  · have := length_le_of_subset (l := (W i).promises.map (·.1)) (m := everyAcceptor) (h.promisesNodup i) fun a ha => by
      obtain ⟨⟨a', had⟩, hm, rfl⟩ := List.mem_map.mp ha
      exact mem_everyAcceptor (h.promised _ _ _ (h.promises i _ _ hm)).1
    simpa [h9] using this
  · cases hk : (W i).asked with
    | none => simp [h.noVotes i hk]
    | some v =>
      have := length_le_of_subset (m := everyAcceptor) (h.votesNodup i) fun a ha => mem_everyAcceptor (h.accepted _ _ _ (h.votes i a v ha hk)).1
      omega

theorem Run.replay {r : List Step × World} (h : Run values r) : replay values r.1 = some r.2 := by
  induction h with
  | start => rfl
  | @step H W h i e hi he ih =>
    have hI := (replay_inv ih).hear i e fun j m hm => he j m hm
    have hf := few hI i
    have hw : (W.set i ((W i).hear e)) i = (W i).hear e := by simp [World.set]
    rw [hw] at hf
    have hs : sound H W ⟨i, e, said small ((W i).hear e) e⟩ = true := by
      simp only [sound, said_right _ _ hf.1 hf.2, code_sound, Bool.and_eq_true, Bool.or_eq_true]
      refine ⟨⟨hi, ?_⟩, rfl⟩
      cases e with
      | mail j m => exact he j m rfl
      | _ => rfl
    simp [PaxosModels.replay, ih, hs]

/-- **Twelve of these networks never choose two values**, and there is no guard. -/
theorem net_agreement {r : List Step × World} (h : Run values r) {v w : String} (hv : Chosen r.1 v) (hw : Chosen r.1 w) : v = w :=
  agreement (values := values) (by simp [h.replay]) hv hw

end PaxosModels.Tiny
