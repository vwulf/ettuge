import LMProof.Draws
import LMProof.SpeculativeExact

/-!
# Speculative decoding, sampling

`LMProof.Speculative` writes the model's most likely token each time. Here every token is
drawn at random, and what has to stay the same is how likely each output is. One `round`:

1. the drafter gives a distribution `v` for the next token, a guess is drawn from it, and so
   on for up to `k` guesses;
2. the model reads the last token of the text and the guesses in one pass, which gives its
   own distribution `w` at each place;
3. a guess `x` is kept with probability `min(1, w(x)/v(x))`. The first one refused is replaced
   by a token drawn from what `w` has more of than `v`, and the round ends. If all are kept,
   one more token is drawn from the last `w`;
4. both caches are cut back to the text without its last token.

A distribution is a list of whole numbers (`Draws.Dist`), so the probabilities are exact
fractions. Rounding happens before, where `weights` turns logits into whole numbers, and it
is the same rounding with and without guesses.

What is proved, from the same laws of the model as before:

* `write_mean`: **every output is exactly as likely as when the model draws one token at a
  time**, whatever the drafter does, also with stop tokens. `write_probability` says it for
  one output.
* `round_holds`: whatever is drawn, both caches are right after every round.
* `accepts_all`: a model that drafts for itself has every guess kept, whatever is drawn.

At temperature 0 all weight is on the most likely token, and this is greedy decoding.
Core Lean only.
-/

namespace LMProof.SpeculativeSampling

open LMProof.Draws LMProof.Draws.Rand LMProof.Speculative

variable {σ τ δ L : Type}

/-! ## What decodes -/

/-- Something that says how likely it thinks each next token is. -/
structure Drafter (δ : Type) where
  /-- Its distribution after the text, which ends with the guesses so far. `none`: no more
  guesses in this round. -/
  next : δ → Array Nat → Option Dist × δ
  /-- Called once after each round: of these guesses about this text, so many were kept. -/
  settle : δ → Array Nat → List Nat → Nat → δ

/-- Draw up to `k` guesses, each with the distribution it came from. -/
def propose (D : Drafter δ) : Nat → δ → Array Nat → Rand (List (Nat × Dist) × δ)
  | 0, d, _ => .done ([], d)
  | k + 1, d, text =>
    match D.next d text with
    | (none, d) => .done ([], d)
    | (some v, d) =>
      v.pick.bind fun x => (propose D k d (text.push x)).bind fun (gs, d) => .done ((x, v) :: gs, d)

/-- Go through the guesses with the model's logits at each place: the tokens to write. -/
def check (weights : L → Dist) : List (Nat × Dist) → List L → Rand (List Nat)
  | (x, v) :: gs, l :: ls =>
    replace (weights l) v x (fun _ => (check weights gs ls).bind fun ys => .done (x :: ys)) fun y => .done [y]
  | [], l :: _ => (weights l).pick.bind fun y => .done [y]
  | _, [] => .done []

/-- One round with at most `k` guesses: the tokens to add to the text, how many were
guessed, and how many of those were kept. -/
def round (M : Model σ L) (weights : L → Dist) (D : Drafter δ) (k : Nat) (s : State σ δ) :
    Rand ((List Nat × Nat × Nat) × State σ δ) :=
  let ⟨text, m, d⟩ := s
  (propose D k d text).bind fun (gs, d) =>
    let g := gs.map (·.1)
    let (ls, m) := M.read m (text.back! :: g).toArray
    (check weights gs ls.toList).bind fun new =>
      let a := new.length - 1
      .done ((new, g.length, a),
        { text := text ++ new, model := M.keep m (text.size + a), drafter := D.settle d text g a })

/-- Write `n` tokens after the state's text, or fewer if a stop token comes: see
`Speculative.loop`. -/
def loop (M : Model σ L) (weights : L → Dist) (D : Drafter δ) (k : Nat) (stop : Nat → Bool) :
    (fuel n : Nat) → State σ δ → Array Nat → Array (Nat × Nat) → Rand (Array Nat × Array (Nat × Nat))
  | 0, _, _, out, log => .done (out, log)
  | _, 0, _, out, log => .done (out, log)
  | fuel + 1, n + 1, s, out, log =>
    (round M weights D (min k n) s).bind fun ((new, stats), s) =>
      if new.any stop then .done (out ++ upto stop new, log.push stats)
      else loop M weights D k stop fuel (n + 1 - new.length) s (out ++ new) (log.push stats)

/-- Continue `prompt` by `n` tokens: the tokens, and each round's number of guesses and of
kept ones. `Rand.run` draws them with a generator. -/
def write (M : Model σ L) (weights : L → Dist) (D : Drafter δ) (empty : σ) (drafter : Array Nat → δ) (k : Nat)
    (prompt : Array Nat) (n : Nat) (stop : Nat → Bool := fun _ => false) : Rand (Array Nat × Array (Nat × Nat)) :=
  loop M weights D k stop n n (start M empty drafter prompt) #[] #[]

/-! ## Drafters -/

/-- Guess with a model of its own. -/
def drafted [Inhabited L] (M : Model σ L) (weights : L → Dist) : Drafter σ where
  next d text := let (l, d) := M.read d #[text.back!]; (some (weights l[0]!), d)
  settle d text g a := (Speculative.drafted M fun _ => 0).settle d text g a

/-- Any drafter that guesses tokens and not probabilities, such as `Speculative.lookup`: it
is certain of each guess. A guess `x` is then kept with the probability the model gives it. -/
def certain (k : Nat) (D : Speculative.Drafter δ) : Drafter (Option (List Nat) × δ) where
  next s text :=
    let (gs, d) := match s with
      | (some gs, d) => (gs, d)
      | (none, d) => D.guess d text k
    match gs with
    | [] => (none, some [], d)
    | g :: gs => (some (.one g), some gs, d)
  settle s text g a := (none, D.settle s.2 text g a)

/-! ## The plain way -/

/-- `n` tokens after `t`, drawn one at a time, up to a stop token. -/
def plain (next : List Nat → Dist) (stop : Nat → Bool) : Nat → List Nat → Rand (List Nat)
  | 0, _ => .done []
  | n + 1, t => (next t).pick.bind fun x =>
    if stop x then .done [x] else (plain next stop n (t ++ [x])).bind fun ys => .done (x :: ys)

/-- `h` of the tokens written so far does not change on average when one more is drawn, as
long as there are fewer than `n`. -/
def Steady (next : List Nat → Dist) (t : List Nat) (n : Nat) (h : List Nat → Rat) : Prop :=
  ∀ ys : List Nat, ys.length < n → (next (t ++ ys)).pick.mean (fun x => h (ys ++ [x])) = h ys

theorem Steady.after {next : List Nat → Dist} {t : List Nat} {n : Nat} {h : List Nat → Rat}
    (H : Steady next t (n + 1) h) (x : Nat) : Steady next (t ++ [x]) n fun ys => h (x :: ys) := by
  intro ys hy
  have := H (x :: ys) (by simpa using hy)
  simpa using this

theorem propose_fair (D : Drafter δ) : ∀ (k : Nat) (d : δ) (text : Array Nat), (propose D k d text).Fair
  | 0, _, _ => trivial
  | k + 1, d, text => by
    unfold propose
    split
    · trivial
    · exact fair_bind (Dist.pick_fair _) fun _ => fair_bind (propose_fair D k _ _) fun _ => trivial

/-- The model's logits after the text and each number of guesses. -/
def places (after : List Nat → L) (t g : List Nat) : List L :=
  (List.range (g.length + 1)).map fun i => after (t ++ g.take i)

theorem places_cons (after : List Nat → L) (t : List Nat) (g : Nat) (gs : List Nat) :
    places after t (g :: gs) = after t :: places after (t ++ [g]) gs := by
  simp [places, List.range_succ_eq_map (n := gs.length + 1), Function.comp_def]

/-- **Guessing and checking is drawing**: on average over the guesses and the checks, a round
changes no steady `h`. -/
theorem guess_check (after : List Nat → L) (weights : L → Dist) (D : Drafter δ) : ∀ (k : Nat) (d : δ) (text : Array Nat)
    (h : List Nat → Rat), Steady (fun t => weights (after t)) text.toList (k + 1) h →
    (propose D k d text).mean (fun (gs, _) => (check weights gs (places after text.toList (gs.map (·.1)))).mean h) = h [] := by
  have last : ∀ (text : Array Nat) (h : List Nat → Rat) (k : Nat),
      Steady (fun t => weights (after t)) text.toList (k + 1) h →
      (check weights [] (places after text.toList [])).mean h = h [] := by
    intro text h k H
    have := H [] (by simp)
    simp only [List.append_nil, List.nil_append] at this
    simpa [places, check, mean_bind, mean] using this
  intro k
  induction k with
  | zero => intro d text h H; exact last text h 0 H
  | succ k ih =>
    intro d text h H
    unfold propose
    split
    · exact last text h (k + 1) H
    · next v d' _ =>
      have one := H [] (by simp)
      simp only [List.append_nil, List.nil_append] at one
      rw [mean_bind, ← one]
      -- Average over the later guesses first: only a kept guess looks at them.
      have swap (x : Nat) : ((propose D k d' (text.push x)).bind fun (gs, d) => .done ((x, v) :: gs, d)).mean
          (fun (gs, _) => (check weights gs (places after text.toList (gs.map (·.1)))).mean h) =
          (replace (weights (after text.toList)) v x (fun _ => (.done [x] : Rand (List Nat))) fun y => .done [y]).mean h := by
        rw [mean_bind]
        have ih := ih d' (text.push x) (fun ys => h (x :: ys)) (by simpa using H.after x)
        simp only [mean, List.map_cons, places_cons, check]
        let q : Rat := ((min (v.get x * (weights (after text.toList)).total) ((weights (after text.toList)).get x * v.total) : Nat) : Rat)
        let a : Rat := ((v.get x * (weights (after text.toList)).total : Nat) : Rat)
        let b : Rat := ((v.get x * (weights (after text.toList)).total -
          min (v.get x * (weights (after text.toList)).total) ((weights (after text.toList)).get x * v.total) : Nat) : Rat)
        let R := ((weights (after text.toList)).less v).pick.mean fun y => h [y]
        have rule (keep : Unit → Rand (List Nat)) : (replace (weights (after text.toList)) v x keep fun y => .done [y]).mean h =
            q / a * (keep ()).mean h + b * R / a := by
          simp only [replace, mean]
          rw [Rand.sum_congr (g := fun u => if u < (weights (after text.toList)).get x * v.total then (keep ()).mean h else R), mean_test]
          · simp only [q, a, b]; grind
          · intro u _; split
            · rfl
            · rw [mean_bind]; rfl
        simp only [rule, mean_bind, mean]
        rw [mean_add, mean_mul, mean_const _ (propose_fair D k _ _)]
        simp only [Array.toList_push] at ih
        rw [ih]
      rw [mean_congr (Always.all swap _)]
      exact replace_mean _ v (fun x _ => .done [x]) (fun y => .done [y]) h (fun x => h [x]) (fun _ => rfl) fun _ => rfl

/-! ## A round -/

theorem check_length (weights : L → Dist) : ∀ (gs : List (Nat × Dist)) (ls : List L), ls.length = gs.length + 1 →
    (check weights gs ls).Always fun ys => 0 < ys.length ∧ ys.length ≤ gs.length + 1 ∧
      ys.dropLast = (gs.map (·.1)).take (ys.length - 1)
  | _, [], h => by simp at h
  | [], l :: ls, _ => by
    unfold check
    exact always_bind (Always.all (fun _ => ⟨by simp, by simp, by simp⟩) _)
  | (x, v) :: gs, l :: ls, h => by
    have ih := check_length weights gs ls (by simpa using h)
    unfold check replace
    intro u _
    simp only
    split
    · refine always_bind (ih.imp fun ys ⟨a, b, c⟩ => ⟨by simp, by simpa using b, ?_⟩)
      obtain ⟨y, ys, rfl⟩ := List.exists_cons_of_length_pos a
      simpa using c
    · exact always_bind (Always.all (fun _ => ⟨by simp, by simp, by simp⟩) _)

section Round
variable {M : Model σ L} {Holds : σ → List Nat → Prop} {after : List Nat → L}
  {weights : L → Dist} {D : Drafter δ}

/-- The model's logits in the checking pass are the plain model's. -/
theorem read_eq (hM : M.Lawful Holds after) {text : Array Nat} {m : σ} (h0 : text ≠ #[])
    (h : Holds m text.toList.dropLast) (g : List Nat) :
    (M.read m (text.back! :: g).toArray).1.toList = places after text.toList g := by
  rw [hM.logits _ h]
  simp only [places, List.size_toArray, List.length_cons]
  refine List.map_congr_left fun i _ => ?_
  simp only [List.take_succ_cons]
  rw [List.append_cons, back_eq h0]

/-- What makes a drafter's own cache right: if it is that of the text without its last
token, it is so again after a round, whatever was drawn, for the text and the kept guesses. -/
def Drafter.Lawful (D : Drafter δ) (DHolds : δ → List Nat → Prop) : Prop :=
  ∀ d text k, text ≠ #[] → DHolds d text.toList.dropLast →
    (propose D k d text).Always fun (gs, d) => ∀ a ≤ gs.length,
      DHolds (D.settle d text (gs.map (·.1)) a) (text.toList ++ (gs.map (·.1)).take a)

/-- **After a round**, whatever was drawn: the text has grown by at least one token and at
most one more than there were guesses, and the model's cache is that of the new text without
its last token. The same for a lawful drafter's. -/
theorem round_holds (hM : M.Lawful Holds after) (k : Nat) {s : State σ δ} (h0 : s.text ≠ #[])
    (h : Holds s.model s.text.toList.dropLast) :
    (round M weights D k s).Always fun ((new, _), s') =>
      0 < new.length ∧ s'.text = s.text ++ new ∧ s'.text ≠ #[] ∧ Holds s'.model s'.text.toList.dropLast := by
  unfold round
  refine always_bind (Always.all (fun (gs, d) => ?_) _)
  simp only
  refine always_bind ((check_length weights gs _ ?_).imp fun new ⟨a, b, c⟩ => ?_)
  · rw [read_eq hM h0 h]; simp [places]
  have hn : new ≠ [] := by intro e; simp [e] at a
  refine ⟨a, rfl, fun e => ?_, ?_⟩
  · have := congrArg Array.toList e
    simp only [Array.toList_appendList, List.append_eq_nil_iff] at this
    exact hn this.2
  · simp only [Array.toList_appendList]
    rw [List.dropLast_append_of_ne_nil hn, c]
    have hr := hM.read (s.text.back! :: gs.map (·.1)).toArray h
    rw [List.append_cons, back_eq h0] at hr
    have := hM.keep (n := s.text.size + (new.length - 1)) hr (by simp; omega)
    rwa [List.take_append, Array.length_toList (xs := s.text), Nat.add_sub_cancel_left, List.take_of_length_le (by simp)] at this

theorem round_drafter (hM : M.Lawful Holds after) {DHolds : δ → List Nat → Prop} (hD : D.Lawful DHolds) (k : Nat)
    {s : State σ δ} (h0 : s.text ≠ #[]) (h : Holds s.model s.text.toList.dropLast)
    (hd : DHolds s.drafter s.text.toList.dropLast) :
    (round M weights D k s).Always fun (_, s') => DHolds s'.drafter s'.text.toList.dropLast := by
  unfold round
  refine always_bind ((hD _ _ k h0 hd).imp fun (gs, d) hs => ?_)
  simp only at hs ⊢
  refine always_bind ((check_length weights gs _ ?_).imp fun new ⟨a, b, c⟩ => ?_)
  · rw [read_eq hM h0 h]; simp [places]
  have hn : new ≠ [] := by intro e; simp [e] at a
  simp only [Rand.Always, Array.toList_appendList]
  rw [List.dropLast_append_of_ne_nil hn, c]
  exact hs _ (by omega)

/-- A round changes no steady `h` on average. -/
theorem round_mean (hM : M.Lawful Holds after) (k : Nat) {s : State σ δ} (h0 : s.text ≠ #[])
    (h : Holds s.model s.text.toList.dropLast) (f : List Nat → Rat)
    (H : Steady (fun t => weights (after t)) s.text.toList (k + 1) f) :
    (round M weights D k s).mean (fun ((new, _), _) => f new) = f [] := by
  unfold round
  rw [mean_bind, ← guess_check after weights D k s.drafter s.text f H]
  simp only [mean_bind, mean, read_eq hM h0 h]

/-! ## The whole run -/

theorem any_append_stop {stop : Nat → Bool} : ∀ {ys : List Nat} (zs : List Nat), ys.any stop → upto stop (ys ++ zs) = upto stop ys
  | y :: ys, zs, h => by
    simp only [List.cons_append, upto]
    split
    · rfl
    · next hs => rw [any_append_stop zs (by simpa [hs] using h)]

theorem upto_snoc {stop : Nat → Bool} : ∀ {ys : List Nat} (x : Nat), ys.any stop = false → upto stop (ys ++ [x]) = ys ++ [x]
  | [], x, _ => by simp [upto]
  | y :: ys, x, h => by
    simp only [List.any_cons, Bool.or_eq_false_iff] at h
    simp [upto, h.1, upto_snoc x h.2]

/-- What is expected of the plain way after `ys` of its tokens is steady. -/
theorem plain_steady (next : List Nat → Dist) (stop : Nat → Bool) (t : List Nat) (n : Nat) (f : List Nat → Rat) :
    Steady next t n fun ys =>
      if ys.any stop then f (upto stop ys) else (plain next stop (n - ys.length) (t ++ ys)).mean fun zs => f (ys ++ zs) := by
  intro ys hy
  by_cases hs : ys.any stop = true
  · simp only [List.any_append, hs, Bool.true_or, ite_true, any_append_stop _ hs]
    exact mean_const _ (Dist.pick_fair _)
  · have hs : ys.any stop = false := by simpa using hs
    obtain ⟨m, hm⟩ : ∃ m, n - ys.length = m + 1 := ⟨n - ys.length - 1, by omega⟩
    simp only [hs, hm, plain, Bool.false_eq_true, ite_false, List.any_append, Bool.false_or, mean_bind, List.any_cons,
      List.any_nil, Bool.or_false, List.length_append, List.length_cons, List.length_nil]
    refine mean_congr (Always.all (fun x => ?_) _)
    by_cases hx : stop x = true
    · simp [hx, mean, upto_snoc x hs]
    · simp only [hx, Bool.false_eq_true, ite_false, mean_bind, mean]
      rw [show n - (ys.length + (0 + 1)) = m by omega]
      simp

theorem loop_mean (hM : M.Lawful Holds after) (k : Nat) (stop : Nat → Bool) (f : Array Nat → Rat) : ∀ (fuel n : Nat)
    (s : State σ δ) (out : Array Nat) (log : Array (Nat × Nat)), n ≤ fuel → s.text ≠ #[] →
    Holds s.model s.text.toList.dropLast →
    (loop M weights D k stop fuel n s out log).mean (fun r => f r.1) =
      (plain (fun t => weights (after t)) stop n s.text.toList).mean fun ys => f (out ++ ys) := by
  intro fuel
  induction fuel with
  | zero => intro n s out log hn _ _; obtain rfl : n = 0 := by omega
            simp [loop, plain, mean]
  | succ fuel ih =>
    intro n s out log hn h0 h
    cases n with
    | zero => simp [loop, plain, mean]
    | succ n =>
      have H := plain_steady (fun t => weights (after t)) stop s.text.toList (n + 1) fun ys => f (out ++ ys)
      have r := round_mean (weights := weights) (D := D) hM (min k n) h0 h
        (fun ys => if ys.any stop then f (out ++ upto stop ys) else
          (plain (fun t => weights (after t)) stop (n + 1 - ys.length) (s.text.toList ++ ys)).mean fun zs => f (out ++ (ys ++ zs)))
        fun ys hy => H ys (by omega)
      simp only [List.any_nil, Bool.false_eq_true, ite_false, List.append_nil, List.nil_append, List.length_nil,
        Nat.sub_zero] at r
      rw [← r]
      simp only [loop, mean_bind]
      refine mean_congr ((round_holds hM (min k n) h0 h).imp fun ((new, stats), s') ⟨a, b, c, d⟩ => ?_)
      simp only at a b c d ⊢
      split
      · rfl
      · rw [ih _ _ _ _ (by omega) c d, b]
        have e (ys : List Nat) : out ++ new ++ ys = out ++ (new ++ ys) := by apply Array.ext'; simp
        simp only [Array.toList_appendList, e]

/-- **Every output is as likely as without guesses.** `f` is any function of the tokens
written, so in particular the probability of each output is the one it has when the model
draws one token at a time. For any drafter, any number of guesses and any stop tokens. -/
theorem write_mean (hM : M.Lawful Holds after) {empty : σ} (h : Holds empty []) (drafter : Array Nat → δ) (k : Nat)
    {prompt : Array Nat} (h0 : prompt ≠ #[]) (n : Nat) (stop : Nat → Bool) (f : Array Nat → Rat) :
    (write M weights D empty drafter k prompt n stop).mean (fun r => f r.1) =
      (plain (fun t => weights (after t)) stop n prompt.toList).mean fun ys => f ys.toArray := by
  unfold write
  rw [loop_mean hM k stop f n n _ _ _ (Nat.le_refl n) h0 (start_holds hM h drafter prompt)]
  simp [start]

theorem plain_fair (next : List Nat → Dist) (stop : Nat → Bool) : ∀ (n : Nat) (t : List Nat), (plain next stop n t).Fair
  | 0, _ => trivial
  | n + 1, t => fair_bind (Dist.pick_fair _) fun x => by
    split
    · trivial
    · exact fair_bind (plain_fair next stop n _) fun _ => trivial

/-- The probability that the result satisfies `p`. -/
def probability {α : Type} (x : Rand α) (p : α → Bool) : Rat := x.mean fun a => if p a then 1 else 0

/-- `write_mean` for one output. -/
theorem write_probability (hM : M.Lawful Holds after) {empty : σ} (h : Holds empty []) (drafter : Array Nat → δ) (k : Nat)
    {prompt : Array Nat} (h0 : prompt ≠ #[]) (n : Nat) (stop : Nat → Bool) (out : List Nat) :
    probability (write M weights D empty drafter k prompt n stop) (fun r => r.1 == out.toArray) =
      probability (plain (fun t => weights (after t)) stop n prompt.toList) (· == out) := by
  unfold probability
  rw [write_mean hM h drafter k h0 n stop fun a => if a == out.toArray then 1 else 0]
  simp

/-- The probabilities of all outputs add up to 1. -/
theorem write_total (hM : M.Lawful Holds after) {empty : σ} (h : Holds empty []) (drafter : Array Nat → δ) (k : Nat)
    {prompt : Array Nat} (h0 : prompt ≠ #[]) (n : Nat) (stop : Nat → Bool) :
    probability (write M weights D empty drafter k prompt n stop) (fun _ => true) = 1 := by
  unfold probability
  rw [write_mean hM h drafter k h0 n stop fun _ => if true then 1 else 0]
  exact mean_const _ (plain_fair _ _ _ _)

/-- After any number of rounds, with any numbers of guesses. -/
def rounds (M : Model σ L) (weights : L → Dist) (D : Drafter δ) (s : State σ δ) : List Nat → Rand (State σ δ)
  | [] => .done s
  | k :: ks => (round M weights D k s).bind fun (_, s) => rounds M weights D s ks

/-- **Both caches are right after every round**, whatever is drawn. -/
theorem rounds_hold (hM : M.Lawful Holds after) {DHolds : δ → List Nat → Prop} (hD : D.Lawful DHolds) :
    ∀ (ks : List Nat) {s : State σ δ}, s.text ≠ #[] → Holds s.model s.text.toList.dropLast →
    DHolds s.drafter s.text.toList.dropLast →
    (rounds M weights D s ks).Always fun s' =>
      s'.text ≠ #[] ∧ Holds s'.model s'.text.toList.dropLast ∧ DHolds s'.drafter s'.text.toList.dropLast
  | [], _, h0, h, h' => ⟨h0, h, h'⟩
  | k :: ks, _, h0, h, h' => always_bind
    ((Always.and (round_holds hM k h0 h) (round_drafter hM hD k h0 h h')).imp
      fun _ ⟨⟨_, _, a, b⟩, c⟩ => rounds_hold hM hD ks a b c)

end Round

/-! ## The drafting model -/

section Drafted
variable [Inhabited L] {M : Model σ L} {Holds : σ → List Nat → Prop} {after : List Nat → L} {weights : L → Dist}

/-- The drafting model draws `k` guesses from its own distributions, and has read all but the
last of them. -/
theorem propose_spec (hM : M.Lawful Holds after) : ∀ (k : Nat) {d : σ} {text : Array Nat}, text ≠ #[] →
    Holds d text.toList.dropLast →
    (propose (drafted M weights) k d text).Always fun (gs, d) =>
      gs.length = k ∧ Holds d (text.toList ++ gs.map (·.1)).dropLast ∧
      ∀ i (hi : i < gs.length), gs[i].2 = weights (after (text.toList ++ (gs.map (·.1)).take i))
  | 0, _, _, _, h => ⟨rfl, by simpa using h, by simp⟩
  | k + 1, d, text, h0, h => by
    have hr := hM.read #[text.back!] h
    rw [back_eq h0] at hr
    unfold propose
    simp only [drafted, read_one hM h, back_eq h0]
    refine always_bind (Always.all (fun x => ?_) _)
    have ih := propose_spec hM k (d := (M.read d #[text.back!]).2) (text := text.push x) (by simp) (by simpa using hr)
    refine always_bind (ih.imp fun (gs, d) ⟨a, b, c⟩ => ⟨by simp [a], by simpa using b, fun i hi => ?_⟩)
    cases i with
    | zero => simp
    | succ i => simpa using c i (by simpa using hi)

/-- The drafting model's cache is right after a round, also when all its guesses were kept. -/
theorem drafted_lawful (hM : M.Lawful Holds after) : (drafted M weights).Lawful Holds := by
  intro d text k h0 h
  refine (propose_spec hM k h0 h).imp fun (gs, d) ⟨_, b, _⟩ a ha => ?_
  refine settled hM (fun _ => 0) h0 ?_ (by simpa using ha)
  rwa [← List.dropLast_append_of_ne_nil (by simp), List.append_cons, back_eq h0]

/-- **A drafter that agrees is never refused**: with the model's own distributions every guess
of every round is kept, whatever is drawn. -/
theorem accepts_all {σ' : Type} {T : Model σ' L} {THolds : σ' → List Nat → Prop} {after' : List Nat → L}
    (hT : T.Lawful THolds after') (hM : M.Lawful Holds after)
    (same : ∀ t, weights (after t) = weights (after' t)) (k : Nat) {s : State σ' σ} (h0 : s.text ≠ #[])
    (h : THolds s.model s.text.toList.dropLast) (hd : Holds s.drafter s.text.toList.dropLast) :
    (round T weights (drafted M weights) k s).Always fun ((_, stats), _) => stats = (k, k) := by
  have all : ∀ (gs : List (Nat × Dist)) (t : List Nat),
      (∀ i (hi : i < gs.length), gs[i].2 = weights (after (t ++ (gs.map (·.1)).take i))) →
      (check weights gs (places after' t (gs.map (·.1)))).Always fun ys => ys.length = gs.length + 1 := by
    intro gs
    induction gs with
    | nil => intro t _; simp only [List.map_nil, places]
             exact always_bind (Always.all (fun _ => rfl) _)
    | cons g gs ih =>
      obtain ⟨x, v⟩ := g
      intro t hg
      have hv : v = weights (after' t) := by
        have := hg 0 (by simp)
        rwa [List.take_zero, List.append_nil, same] at this
      rw [List.map_cons, places_cons]
      unfold check replace
      intro u hu
      rw [hv] at hu ⊢
      simp only [hu, ite_true]
      refine always_bind ((ih (t ++ [x]) fun i hi => ?_).imp fun ys e => by simpa [Rand.Always] using e)
      have := hg (i + 1) (by simpa using hi)
      rw [List.getElem_cons_succ] at this
      simpa using this
  unfold round
  refine always_bind ((propose_spec hM k h0 hd).imp fun (gs, d) ⟨a, _, c⟩ => ?_)
  simp only [read_eq hT h0 h]
  exact always_bind ((all gs _ c).imp fun ys e => by simp [Rand.Always, e, a])

end Drafted

/-! ## The decoder -/

section Decoder
open LMProof.Model LMProof.Decode LMProof.CacheExact

/-- `Decode.sample`'s probabilities as whole numbers, the largest near `2^40`: softmax at the
temperature, then top-k and top-p. All on the most likely token at temperature 0. -/
def weights (s : Sampling) (l : FloatArray) : Dist :=
  if s.temperature ≤ 0 then .one (argmax l) else
  if s.topK == 0 && s.topP ≥ 1 then
    let top := l[argmax l]!
    .of ((Array.range l.size).map fun i => (Float.exp ((l[i]! - top) / s.temperature) * 1099511627776).toUInt64.toNat)
  else
    let cs := candidates s l
    let top := (cs[0]?.map (·.2)).getD 1
    .of (cs.foldl (fun w (i, p) => w.set! i (p / top * 1099511627776).toUInt64.toNat) (Array.replicate l.size 0))

variable {c : Config} {ps : Params}

/-- With all weight on `pick`'s token, drawing is greedy decoding. -/
theorem plain_one (pick : List Nat → Nat) (stop : Nat → Bool) : ∀ (n : Nat) (t : List Nat),
    (plain (fun t => .one (pick t)) stop n t).Always (· = Speculative.plain pick stop n t)
  | 0, _ => rfl
  | n + 1, t => always_bind ((Dist.one_pick _).imp fun x hx => by
      subst hx
      simp only [Speculative.plain]
      split
      · rfl
      · exact always_bind ((plain_one pick stop n _).imp fun ys e => by simp [Rand.Always, e]))

/-- At temperature 0 the output is certain: it is `Decode.generate`'s. -/
theorem greedy_mean {M : Model σ FloatArray} {Holds : σ → List Nat → Prop} (hM : M.Lawful Holds (logitsAfter c ps))
    {empty : σ} (h : Holds empty []) {D : Drafter δ} (drafter : Array Nat → δ) (k : Nat) {prompt : Array Nat}
    (h0 : prompt ≠ #[]) (n : Nat) {s : Sampling} (hs : s.temperature ≤ 0) (seed : Nat) (stop : List Nat) (f : Array Nat → Rat) :
    (write M (weights s) D empty drafter k prompt n stop.contains).mean (fun r => f r.1) =
      f (Decode.generate c ps prompt n s seed stop) := by
  have e : (fun t => weights s (logitsAfter c ps t)) = fun t => .one (argmax (logitsAfter c ps t)) := by
    funext t; simp only [weights, hs, ite_true]
  rw [write_mean hM h drafter k h0, generate_plain hs, e]
  rw [mean_congr ((plain_one _ _ n prompt.toList).imp (Q := fun ys =>
    f ys.toArray = f (Speculative.plain (fun t => argmax (logitsAfter c ps t)) stop.contains n prompt.toList).toArray)
    fun ys e => by rw [e])]
  exact mean_const _ (plain_fair _ _ _ _)

/-- `write_mean` for the decoder that reads one token at a time. -/
theorem generate_mean (s : Sampling) {D : Drafter δ} (drafter : Array Nat → δ) (k : Nat) {prompt : Array Nat}
    (h0 : prompt ≠ #[]) (n : Nat) (stop : Nat → Bool) (f : Array Nat → Rat) :
    (write (cached c ps) (weights s) D (Cache.empty c) drafter k prompt n stop).mean (fun r => f r.1) =
      (plain (fun t => weights s (logitsAfter c ps t)) stop n prompt.toList).mean fun ys => f ys.toArray :=
  write_mean (cached_lawful c ps) cacheOf_nil.symm drafter k h0 n stop f

end Decoder

end LMProof.SpeculativeSampling
