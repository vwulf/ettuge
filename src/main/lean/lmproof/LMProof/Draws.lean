import LMProof.Model

/-!
# Random draws with exact probabilities

A sampler's output is random, so what can be proved about it is how likely each output is.
Two things make that an exact statement here:

* A program that draws (`Rand`) asks for whole numbers, each equally likely below a bound.
  `Rand.run` answers it from a seeded generator, and `Rand.mean` is the average of any
  function of its result over all the answers, as a fraction. The program is the same.
* A distribution (`Dist`) is a list of whole weights, one for each token. A token's
  probability is its weight over their total, so nothing is rounded once the weights are
  there.

`mean_pick`: drawing from a distribution gives each token with its probability.

`replace_mean` is the rule of speculative sampling. A guess `x` was drawn from `v`, but the
result should be distributed as `w`. Keep `x` with probability `min(1, w(x)/v(x))`, and
otherwise draw from what `w` has more of than `v`. Then the result has `w`'s probabilities,
whatever `v` is.

What stays outside the proofs is the generator: that its numbers behave like equally likely
ones. Core Lean only.
-/

namespace LMProof.Draws

open LMProof.Model (Rng)

/-! ## Programs that draw -/

/-- A program that draws: `draw n k` gets one of `0 … n-1`, each equally likely. -/
inductive Rand (α : Type) where
  | done : α → Rand α
  | draw : (n : Nat) → (Nat → Rand α) → Rand α

namespace Rand
variable {α β : Type}

def bind : Rand α → (α → Rand β) → Rand β
  | done a, f => f a
  | draw n k, f => draw n fun i => (k i).bind f

/-- One of `0 … n-1` from a generator: a random fraction with at least 64 bits more than `n`
has, times `n`, rounded down. None is likelier than another by more than one part in `2^63`. -/
def uniform (n : Nat) (g : Rng) : Nat × Rng :=
  let rec go : Nat → Nat → Rng → Nat × Rng
    | 0, x, g => (x, g)
    | words + 1, x, g => let (y, g) := g.next; go words (x <<< 64 ||| y.toNat) g
  let words := n.log2 / 64 + 2
  let (x, g) := go words 0 g
  ((x * n) >>> (64 * words), g)

/-- Run it with a generator. -/
def run : Rand α → Rng → α × Rng
  | done a, g => (a, g)
  | draw n k, g => let (i, g) := uniform n g; (k i).run g

/-- `f 0 + … + f (n-1)`. -/
def sum : Nat → (Nat → Rat) → Rat
  | 0, _ => 0
  | n + 1, f => sum n f + f n

/-- The average of `f` over all the draws. With `f` 1 on some results and 0 on the others,
it is the probability of those. -/
def mean : Rand α → (α → Rat) → Rat
  | done a, f => f a
  | draw n k, f => sum n (fun i => (k i).mean f) / n

/-- `P` holds whatever is drawn. -/
def Always : Rand α → (α → Prop) → Prop
  | done a, P => P a
  | draw n k, P => ∀ i < n, (k i).Always P

/-- It never draws from nothing. -/
def Fair : Rand α → Prop
  | done _ => True
  | draw n k => 0 < n ∧ ∀ i < n, (k i).Fair

/-! ### Sums -/

theorem sum_congr {n : Nat} {f g : Nat → Rat} (h : ∀ i < n, f i = g i) : sum n f = sum n g := by
  induction n with
  | zero => rfl
  | succ n ih => rw [sum, sum, ih fun i hi => h i (by omega), h n (by omega)]

theorem sum_add (n : Nat) (f g : Nat → Rat) : sum n (fun i => f i + g i) = sum n f + sum n g := by
  induction n with
  | zero => simp [sum, Rat.add_zero]
  | succ n ih => simp only [sum, ih]; grind

theorem sum_mul (n : Nat) (a : Rat) (f : Nat → Rat) : sum n (fun i => a * f i) = a * sum n f := by
  induction n with
  | zero => simp [sum]
  | succ n ih => simp only [sum, ih]; grind

theorem sum_const (n : Nat) (a : Rat) : sum n (fun _ => a) = n * a := by
  induction n with
  | zero => simp [sum]
  | succ n ih => simp only [sum, ih, Rat.natCast_add]; grind

theorem sum_split (a b : Nat) (f : Nat → Rat) : sum (a + b) f = sum a f + sum b fun i => f (a + i) := by
  induction b with
  | zero => simp [sum, Rat.add_zero]
  | succ b ih => rw [← Nat.add_assoc, sum, sum, ih]; grind

/-- Terms that are 0 can be left out at the end. -/
theorem sum_more {n m : Nat} {f : Nat → Rat} (h : n ≤ m) (h0 : ∀ i, n ≤ i → f i = 0) : sum m f = sum n f := by
  obtain ⟨d, rfl⟩ := Nat.exists_eq_add_of_le h
  rw [sum_split, sum_congr (g := fun _ => 0) fun i _ => h0 (n + i) (by omega), sum_const]; simp [Rat.add_zero]

/-! ### Averages -/

theorem mean_bind (f : β → Rat) (k : α → Rand β) : ∀ x : Rand α, (x.bind k).mean f = x.mean fun a => (k a).mean f
  | done _ => rfl
  | draw n q => by
    simp only [bind, mean]
    rw [sum_congr fun i _ => mean_bind f k (q i)]

theorem mean_congr {f g : α → Rat} : ∀ {x : Rand α}, x.Always (fun a => f a = g a) → x.mean f = x.mean g
  | done _, h => h
  | draw n q, h => by
    simp only [mean]
    rw [sum_congr fun i hi => mean_congr (h i hi)]

theorem mean_add (f g : α → Rat) : ∀ x : Rand α, x.mean (fun a => f a + g a) = x.mean f + x.mean g
  | done _ => rfl
  | draw n q => by
    simp only [mean]
    rw [sum_congr fun i _ => mean_add f g (q i), sum_add]; grind

theorem mean_mul (c : Rat) (f : α → Rat) : ∀ x : Rand α, x.mean (fun a => c * f a) = c * x.mean f
  | done _ => rfl
  | draw n q => by
    simp only [mean]
    rw [sum_congr fun i _ => mean_mul c f (q i), sum_mul]; grind

theorem cast_ne {n : Nat} (h : 0 < n) : (n : Rat) ≠ 0 := fun e => by
  have := Rat.natCast_inj.1 (show (n : Rat) = (0 : Nat) from e); omega

/-- The probabilities of all results add up to 1. -/
theorem mean_const (c : Rat) : ∀ {x : Rand α}, x.Fair → (x.mean fun _ => c) = c
  | done _, _ => rfl
  | draw n q, h => by
    simp only [mean]
    rw [sum_congr fun i hi => mean_const c (h.2 i hi), sum_const]
    have := cast_ne h.1
    grind

theorem Always.imp {P Q : α → Prop} (h : ∀ a, P a → Q a) : ∀ {x : Rand α}, x.Always P → x.Always Q
  | done _, p => h _ p
  | draw _ _, p => fun i hi => (p i hi).imp h

theorem Always.all {P : α → Prop} (h : ∀ a, P a) : ∀ x : Rand α, x.Always P
  | done a => h a
  | draw _ q => fun i _ => Always.all h (q i)

theorem Always.and {P Q : α → Prop} : ∀ {x : Rand α}, x.Always P → x.Always Q → x.Always fun a => P a ∧ Q a
  | done _, p, q => ⟨p, q⟩
  | draw _ _, p, q => fun i hi => (p i hi).and (q i hi)

theorem always_bind {P : β → Prop} {k : α → Rand β} : ∀ {x : Rand α}, x.Always (fun a => (k a).Always P) → (x.bind k).Always P
  | done _, h => h
  | draw _ _, h => fun i hi => always_bind (h i hi)

theorem fair_bind {k : α → Rand β} : ∀ {x : Rand α}, x.Fair → (∀ a, (k a).Fair) → (x.bind k).Fair
  | done a, _, h => h a
  | draw _ _, h, h' => ⟨h.1, fun i hi => fair_bind (h.2 i hi) h'⟩

/-- A yes or no question: `u < b` for a `u` below `a`. -/
theorem mean_test (a b : Nat) (A B : Rat) :
    sum a (fun u => if u < b then A else B) = (min a b : Nat) * A + (a - min a b : Nat) * B := by
  have e : a = min a b + (a - min a b) := by omega
  conv => lhs; rw [e]
  rw [sum_split, sum_congr (g := fun _ => A) fun i hi => ite_eq_left (by omega),
    sum_congr (g := fun _ => B) fun i hi => ite_eq_right (by omega), sum_const, sum_const]

end Rand

open Rand

/-! ## Distributions -/

/-- Whole weights, not all 0. Token `x` has probability `w[x] / total`. -/
structure Dist where
  w : Array Nat
  total : Nat
  eq : w.sum = total
  pos : 0 < total

namespace Dist

/-- All on one token. -/
def one (x : Nat) : Dist where
  w := (Array.replicate x 0).push 1
  total := 1
  eq := by simp
  pos := by decide

/-- These weights, or all on token 0 if they are all 0. -/
def of (w : Array Nat) : Dist :=
  let t := w.sum
  if h : 0 < t then ⟨w, t, rfl, h⟩ else one 0

instance : Inhabited Dist := ⟨one 0⟩

/-- The weight of a token. -/
def get (d : Dist) (x : Nat) : Nat := d.w.getD x 0

/-- The token whose piece of `0 … total-1` holds `u`, from token `i` on. -/
def walk (w : Array Nat) (i u : Nat) : Nat :=
  if h : i < w.size then if u < w[i] then i else walk w (i + 1) (u - w[i]) else i
termination_by w.size - i

/-- Draw a token. -/
def pick (d : Dist) : Rand Nat := .draw d.total fun u => .done (walk d.w 0 u)

/-- What `d` has more of than `v`, scaled by both totals. -/
def less (d v : Dist) : Dist := .of (d.w.mapIdx fun x a => a * v.total - v.get x * d.total)

theorem walk_sum (w : Array Nat) (h : Nat → Rat) : ∀ (n i : Nat), w.size - i = n →
    Rand.sum (w.toList.drop i).sum (fun u => h (walk w i u)) = Rand.sum n fun j => w.getD (i + j) 0 * h (i + j) := by
  intro n
  induction n with
  | zero => intro i hn; rw [List.drop_of_length_le (by simp; omega)]; rfl
  | succ n ih =>
    intro i hn
    have hi : i < w.size := by omega
    rw [List.drop_eq_getElem_cons (by simpa using hi), List.sum_cons, Rand.sum_split, Nat.add_comm n 1, Rand.sum_split 1 n]
    congr 1
    · rw [Rand.sum_congr (g := fun _ => h i), Rand.sum_const]
      · simp [Rand.sum, hi, Rat.zero_add]
      · intro u hu; unfold walk
        simp only [Array.getElem_toList] at hu
        simp [hi, hu]
    · rw [Rand.sum_congr (g := fun u => h (walk w (i + 1) u)), ih (i + 1) (by omega)]
      · exact Rand.sum_congr fun j _ => by rw [show i + 1 + j = i + (1 + j) by omega]
      · intro u hu; conv => lhs; unfold walk
        simp only [Array.getElem_toList]
        simp [hi, Nat.not_lt.2 (Nat.le_add_right w[i] u)]

theorem get_big (d : Dist) {x : Nat} (h : d.w.size ≤ x) : d.get x = 0 := by
  simp [get, Array.getD, Nat.not_lt.2 h]

/-- **Drawing gives each token with its probability.** -/
theorem mean_pick (d : Dist) (h : Nat → Rat) {n : Nat} (hn : d.w.size ≤ n) :
    d.pick.mean h = Rand.sum n (fun x => d.get x * h x) / d.total := by
  have := walk_sum d.w h d.w.size 0 rfl
  simp only [List.drop_zero, Array.sum_toList, d.eq, Nat.zero_add] at this
  simp only [pick, mean]
  rw [this, Rand.sum_more hn fun i hi => by rw [get_big d hi]; simp]
  rfl

theorem total_eq (d : Dist) {n : Nat} (hn : d.w.size ≤ n) : (d.total : Rat) = Rand.sum n fun x => d.get x := by
  have := walk_sum d.w (fun _ => 1) d.w.size 0 rfl
  simp only [List.drop_zero, Array.sum_toList, d.eq, Nat.zero_add] at this
  rw [Rand.sum_const] at this
  rw [Rand.sum_more hn fun i hi => by rw [get_big d hi]; rfl]
  simpa [get] using this

theorem pick_fair (d : Dist) : d.pick.Fair := ⟨d.pos, fun _ _ => trivial⟩

theorem get_one (x y : Nat) : (one x).get y = if y = x then 1 else 0 := by
  simp only [get, one, Array.getD_eq_getD_getElem?, Array.getElem?_push, Array.getElem?_replicate, Array.size_replicate]
  by_cases h : y = x
  · simp [h]
  · by_cases h' : y < x <;> simp [h, h']

/-- Drawing from `one x` gives `x`. -/
theorem one_pick (x : Nat) : (one x).pick.Always (· = x) := by
  intro u hu
  obtain rfl : u = 0 := by simp [one] at hu; exact hu
  show walk (one x).w 0 0 = x
  have : ∀ n i, x - i = n → i ≤ x → walk (one x).w i 0 = x := by
    intro n
    induction n with
    | zero => intro i h h'; obtain rfl : i = x := by omega
              unfold walk; simp [one, Array.getElem_push]
    | succ n ih =>
      intro i h h'; unfold walk
      have : (one x).w[i]? = some 0 := by simp [one, Array.getElem?_push, show i ≠ x by omega, show i < x by omega]
      have hs : i < (one x).w.size := by simp [one]; omega
      rw [Array.getElem?_eq_getElem hs] at this
      simp only [Option.some.injEq] at this
      simp only [hs, this, dite_true, Nat.lt_irrefl, ite_false, Nat.sub_zero]
      exact ih _ (by omega) (by omega)
  exact this _ 0 rfl (Nat.zero_le _)

end Dist

/-! ## The rule -/

/-- Keep the guess `x`, drawn from `v`, with probability `min(1, w(x)/v(x))`, and go on with
`keep`. Otherwise go on with a token drawn from what is left of `w`. -/
def replace {α : Type} (w v : Dist) (x : Nat) (keep : Unit → Rand α) (new : Nat → Rand α) : Rand α :=
  .draw (v.get x * w.total) fun u =>
    if u < w.get x * v.total then keep () else (w.less v).pick.bind new

/-- **The rule gives `w`'s probabilities.** `h` is any function of the token, `K x` the
average after keeping the guess `x`. -/
theorem replace_mean {α : Type} (w v : Dist) (keep : Nat → Unit → Rand α) (new : Nat → Rand α) (f : α → Rat) (h : Nat → Rat)
    (hk : ∀ x, (keep x ()).mean f = h x) (hn : ∀ x, (new x).mean f = h x) :
    v.pick.mean (fun x => (replace w v x (keep x) new).mean f) = w.pick.mean h := by
  -- `N` tokens; `m x` is what is kept of the guess `x`, `r x` what `w` has more.
  let N := max w.w.size v.w.size
  have hwN : w.w.size ≤ N := Nat.le_max_left ..
  have hvN : v.w.size ≤ N := Nat.le_max_right ..
  let m x := min (v.get x * w.total) (w.get x * v.total)
  let r x := w.get x * v.total - v.get x * w.total
  let Q := (w.less v).pick.mean h
  have hW := cast_ne w.pos
  have hV := cast_ne v.pos
  -- One guess.
  have one x : (v.get x : Rat) * (replace w v x (keep x) new).mean f =
      (m x * h x + (v.get x * w.total - m x : Nat) * Q) / w.total := by
    have e : (replace w v x (keep x) new).mean f = (m x * h x + (v.get x * w.total - m x : Nat) * Q) / (v.get x * w.total : Nat) := by
      simp only [replace, mean]
      rw [Rand.sum_congr (g := fun u => if u < w.get x * v.total then h x else Q), mean_test]
      intro u _
      split
      · exact hk x
      · rw [mean_bind]; exact congrArg _ (funext hn)
    rw [e]
    by_cases h0 : v.get x = 0
    · simp [m, h0, Rat.add_zero, Rat.div_def]
    · have := cast_ne (Nat.pos_of_ne_zero h0)
      rw [Rat.natCast_mul]; grind
  rw [Dist.mean_pick v _ hvN, Dist.mean_pick w _ hwN, Rand.sum_congr fun x _ => one x]
  -- What is refused of all guesses is what `w` has more in all.
  have hm x : ((v.get x * w.total - m x : Nat) : Rat) = v.get x * w.total - m x := by
    have : v.get x * w.total = (v.get x * w.total - m x) + m x := by simp only [m]; omega
    have := congrArg (Nat.cast (R := Rat)) this
    rw [Rat.natCast_add, Rat.natCast_mul] at this; grind
  have hr x : (r x : Rat) = w.get x * v.total - m x := by
    have : w.get x * v.total = r x + m x := by simp only [m, r]; omega
    have := congrArg (Nat.cast (R := Rat)) this
    rw [Rat.natCast_add, Rat.natCast_mul] at this; grind
  have hR : Rand.sum N (fun x => ((v.get x * w.total - m x : Nat) : Rat)) = Rand.sum N fun x => (r x : Rat) := by
    have a := Rand.sum_mul N (w.total : Rat) fun x => (v.get x : Rat)
    have b := Rand.sum_mul N (v.total : Rat) fun x => (w.get x : Rat)
    rw [← Dist.total_eq v hvN] at a
    rw [← Dist.total_eq w hwN] at b
    have a' := Rand.sum_add N (fun x => ((v.get x * w.total - m x : Nat) : Rat)) fun x => (m x : Rat)
    have b' := Rand.sum_add N (fun x => (r x : Rat)) fun x => (m x : Rat)
    rw [Rand.sum_congr (g := fun x => (w.total : Rat) * v.get x) fun x _ => by rw [hm]; grind, a] at a'
    rw [Rand.sum_congr (g := fun x => (v.total : Rat) * w.get x) fun x _ => by rw [hr]; grind, b] at b'
    grind
  have hQ : Rand.sum N (fun x => (r x : Rat)) * Q = Rand.sum N fun x => r x * h x := by
    let ws := w.w.mapIdx fun x a => a * v.total - v.get x * w.total
    have hg x : ws.getD x 0 = r x := by
      by_cases hx : x < w.w.size
      · simp [ws, r, Array.getD, hx, Dist.get]
      · simp [ws, r, Array.getD, hx, Dist.get]
    by_cases hp : 0 < ws.sum
    · have hd : w.less v = ⟨ws, ws.sum, rfl, hp⟩ := by simp only [Dist.less, Dist.of]; exact dite_eq_left hp
      have ht := Dist.total_eq ⟨ws, ws.sum, rfl, hp⟩ (n := N) (by simpa [ws] using hwN)
      simp only [Dist.get, hg] at ht
      simp only [Q, hd]
      rw [Dist.mean_pick _ _ (n := N) (by simpa [ws] using hwN)]
      simp only [Dist.get, hg]
      rw [← ht]
      have := cast_ne hp
      grind
    · have hz x : r x = 0 := by
        rw [← hg]
        simp only [Array.getD]
        split
        · next hx =>
          have : ws.toList.sum = 0 := by rw [Array.sum_toList]; omega
          exact List.sum_eq_zero_iff_forall_eq_nat.1 this _ (by simp)
        · rfl
      simp only [hz]
      rw [Rand.sum_congr (g := fun _ => 0) fun _ _ => by simp, Rand.sum_const,
        Rand.sum_congr (g := fun _ => 0) fun _ _ => by simp, Rand.sum_const]
      simp
  -- Together.
  have e1 : Rand.sum N (fun x => (m x * h x + (v.get x * w.total - m x : Nat) * Q) / w.total) =
      (Rand.sum N (fun x => (m x : Rat) * h x) + Rand.sum N (fun x => (r x : Rat)) * Q) / w.total := by
    rw [Rand.sum_congr (g := fun x => (w.total : Rat)⁻¹ * (m x * h x + Q * (v.get x * w.total - m x : Nat))) fun x _ => by grind,
      Rand.sum_mul, Rand.sum_add, Rand.sum_mul, hR]
    grind
  have e2 : Rand.sum N (fun x => (m x : Rat) * h x) + Rand.sum N (fun x => r x * h x) =
      v.total * Rand.sum N fun x => (w.get x : Rat) * h x := by
    rw [← Rand.sum_add, ← Rand.sum_mul]
    exact Rand.sum_congr fun x _ => by rw [hr]; grind
  rw [e1, hQ, e2]
  grind

end LMProof.Draws
