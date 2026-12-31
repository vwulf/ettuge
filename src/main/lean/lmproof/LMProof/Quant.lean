/-!
# Weights of 4 bits

A matrix is cut into groups of neighbours in a row, 64 of them in the models that are
published. Each group has a *scale* and a *bias*, and each weight is a whole number from 0 to 15,
its *code*:

    weight ≈ scale · code + bias

This is the format of MLX, Apple's library for its own GPUs, which writes several codes into a
byte, the first in the lowest bits. `fit` and `code` are its way of choosing the numbers, also
for 2 and 8 bits. They are written once for any kind of number: with `Float32` they are what
the programs compute, and with `Rat`, where nothing is rounded but the codes, this is proved:

* `decode_code`: a weight between the group's ends moves by at most one step (the scale's size), and
  by at most half a step unless its code was cut off at the end of the range;
* `decode_zero`: a zero in a group that reaches both sides of it stays exactly zero;
* `codeAt_pack`: the codes come out of the bytes as they went in. This one is about the bytes
  that the programs use.

Core Lean only.
-/

namespace LMProof.Quant

/-! ## Codes in bytes -/

/-- Code `j` of those that start at byte `off`. -/
def codeAt (bytes : ByteArray) (off bits j : Nat) : Nat :=
  (bytes.get! (off + j * bits / 8)).toNat / 2 ^ (j * bits % 8) % 2 ^ bits

/-- Byte `k` of the codes `q`: `8 / bits` of them, the first in the lowest bits. -/
def packByte (bits : Nat) (q : Nat → Nat) (k : Nat) : Nat :=
  (List.range (8 / bits)).foldl (fun s t => s + q (k * (8 / bits) + t) * 2 ^ (t * bits)) 0

/-- `n` codes as bytes. -/
def pack (bits : Nat) (q : Nat → Nat) (n : Nat) : ByteArray :=
  ⟨Array.ofFn fun k : Fin (n * bits / 8) => UInt8.ofNat (packByte bits q k)⟩

theorem get!_pack (bits : Nat) (q : Nat → Nat) (n : Nat) {k : Nat} (h : k < n * bits / 8) :
    ((pack bits q n).get! k).toNat = packByte bits q k % 256 := by
  simp [pack, ByteArray.get!, h]

/-- **Packing loses nothing**: codes that fit in `bits` bits are read back as they were. -/
theorem codeAt_pack {bits : Nat} (hb : bits = 2 ∨ bits = 4 ∨ bits = 8) (q : Nat → Nat) {n j : Nat} (hj : j < n)
    (hn : n * bits % 8 = 0) (hq : ∀ i, q i < 2 ^ bits) : codeAt (pack bits q n) 0 bits j = q j := by
  unfold codeAt
  rw [Nat.zero_add]
  rcases hb with rfl | rfl | rfl
  · rw [get!_pack _ _ _ (by omega)]
    have h0 := hq (j * 2 / 8 * 4); have h1 := hq (j * 2 / 8 * 4 + 1)
    have h2 := hq (j * 2 / 8 * 4 + 2); have h3 := hq (j * 2 / 8 * 4 + 3)
    simp only [packByte, show 8 / 2 = 4 from rfl, List.range, List.range.loop, List.foldl, Nat.add_zero] at *
    have hd : j = j * 2 / 8 * 4 ∨ j = j * 2 / 8 * 4 + 1 ∨ j = j * 2 / 8 * 4 + 2 ∨ j = j * 2 / 8 * 4 + 3 := by omega
    generalize j * 2 / 8 = k at *
    rcases hd with rfl | rfl | rfl | rfl
    · rw [show k * 4 * 2 % 8 = 0 by omega]; omega
    · rw [show (k * 4 + 1) * 2 % 8 = 2 by omega]; omega
    · rw [show (k * 4 + 2) * 2 % 8 = 4 by omega]; omega
    · rw [show (k * 4 + 3) * 2 % 8 = 6 by omega]; omega
  · rw [get!_pack _ _ _ (by omega)]
    have h0 := hq (j * 4 / 8 * 2); have h1 := hq (j * 4 / 8 * 2 + 1)
    simp only [packByte, show 8 / 4 = 2 from rfl, List.range, List.range.loop, List.foldl, Nat.add_zero] at *
    have hd : j = j * 4 / 8 * 2 ∨ j = j * 4 / 8 * 2 + 1 := by omega
    generalize j * 4 / 8 = k at *
    rcases hd with rfl | rfl
    · rw [show k * 2 * 4 % 8 = 0 by omega]; omega
    · rw [show (k * 2 + 1) * 4 % 8 = 4 by omega]; omega
  · rw [get!_pack _ _ _ (by omega)]
    have h0 := hq j
    simp only [packByte, show 8 / 8 = 1 from rfl, List.range, List.range.loop, List.foldl, Nat.add_zero, Nat.mul_one,
      Nat.zero_add, Nat.zero_mul, Nat.pow_zero, Nat.mul_div_cancel _ (show 0 < 8 by decide)] at *
    rw [show j * 8 % 8 = 0 by omega]; omega

/-! ## Choosing scale, bias and codes -/

/-- `x` to the nearest whole number; of two, to the even one. -/
def rintBy {α : Type} [Add α] [Sub α] [Mul α] [Div α] [LT α] [DecidableLT α] (floor : α → α) (one x : α) : α :=
  let f := floor x
  let d := x - f
  let two := one + one
  if d < one / two then f
  else if one / two < d then f + one
  else if floor (f / two) * two < f then f + one else f

/-- What the choice needs of its numbers. -/
class Num (α : Type) extends Add α, Sub α, Mul α, Div α, Neg α, LT α where
  ofNat : Nat → α
  /-- The nearest whole number; of two, the even one. -/
  rint : α → α
  decLt : DecidableLT α
  /-- A whole number from 0 up, as one. -/
  toNat : α → Nat

attribute [instance_reducible, instance] Num.decLt

section
variable {α : Type} [Num α]

def size (x : α) : α := if x < Num.ofNat 0 then -x else x

/-- Scale and bias for weights from `lo` to `hi` and codes up to `top`. The end that is farther from
zero is met exactly, and the scale is changed a little so that zero is met as well. `tiny` keeps
the scale of a group of equal weights from being zero. -/
def fit (tiny : α) (top : Nat) (lo hi : α) : α × α :=
  let span := (hi - lo) / Num.ofNat top
  let step := if span < tiny then tiny else span
  let low := size hi < size lo
  let step := if low then step else -step
  let edge := if low then lo else hi
  let q := Num.rint (edge / step)
  if q < Num.ofNat 0 ∨ Num.ofNat 0 < q then (edge / q, edge) else (step, Num.ofNat 0)

/-- The code of a weight. -/
def code (top : Nat) (sb : α × α) (w : α) : Nat :=
  let q := Num.rint ((w - sb.2) / sb.1)
  if q < Num.ofNat 0 then 0 else if Num.ofNat top < q then top else Num.toNat q

def decode (sb : α × α) (c : Nat) : α := sb.1 * Num.ofNat c + sb.2

end

instance : Num Float32 where
  ofNat := Float32.ofNat
  rint := rintBy Float32.floor 1
  decLt := inferInstance
  toNat x := x.toUInt32.toNat

instance : Num Rat where
  ofNat n := (n : Rat)
  rint := rintBy (fun x => (x.floor : Rat)) 1
  decLt := inferInstance
  toNat x := x.floor.toNat

/-! ## How far a weight moves, in exact arithmetic -/

theorem size_eq (x : Rat) : size x = if x < 0 then -x else x := rfl

theorem rint_eq (x : Rat) : Num.rint x = (x.floor : Rat) ∨ Num.rint x = (x.floor : Rat) + 1 := by
  show rintBy (fun x => (x.floor : Rat)) 1 x = _ ∨ rintBy (fun x => (x.floor : Rat)) 1 x = _
  simp only [rintBy]
  grind

theorem rint_int (x : Rat) : ∃ n : Int, Num.rint x = (n : Rat) := by
  rcases rint_eq x with h | h
  · exact ⟨_, h⟩
  · exact ⟨x.floor + 1, by rw [h]; simp⟩

theorem rint_near (x : Rat) : x - 1 / 2 ≤ Num.rint x ∧ Num.rint x ≤ x + 1 / 2 := by
  have h1 : (x.floor : Rat) ≤ x := Rat.floor_le x
  have h2 : x < (x.floor : Rat) + 1 := by have := Rat.lt_floor_add_one x; simpa using this
  show x - 1 / 2 ≤ rintBy (fun x => (x.floor : Rat)) 1 x ∧ rintBy (fun x => (x.floor : Rat)) 1 x ≤ x + 1 / 2
  simp only [rintBy]
  have : (1 : Rat) / (1 + 1) = 1 / 2 := by grind
  rw [this]
  grind

theorem rint_whole (n : Int) : Num.rint (n : Rat) = (n : Rat) := by
  obtain ⟨m, hm⟩ := rint_int (n : Rat)
  have ⟨h1, h2⟩ := rint_near (n : Rat)
  rw [hm] at h1 h2 ⊢
  have a : (n : Rat) < ((m + 1 : Int) : Rat) := by rw [Rat.intCast_add]; grind
  have b : (m : Rat) < ((n + 1 : Int) : Rat) := by rw [Rat.intCast_add]; grind
  rw [Rat.intCast_lt_intCast] at a b
  rw [show m = n by omega]

theorem size_mul (x y : Rat) : size (x * y) = size x * size y := by
  have key : ∀ a b : Rat, 0 ≤ a → 0 ≤ b → 0 ≤ a * b := fun _ _ => Rat.mul_nonneg
  simp only [size_eq]
  by_cases hx : x < 0 <;> by_cases hy : y < 0
  · have := key (-x) (-y) (by grind) (by grind); grind
  · have := key (-x) y (by grind) (by grind); grind
  · have := key x (-y) (by grind) (by grind); grind
  · have := key x y (by grind) (by grind); grind

/-- The code is as near to `t` as codes allow. -/
theorem code_near {top : Nat} {t : Rat} (h0 : -(1 / 2) ≤ t) (h1 : t ≤ top + 1) (sb : Rat × Rat) (w : Rat)
    (ht : (w - sb.2) / sb.1 = t) :
    size ((code top sb w : Rat) - t) ≤ 1 ∧ (Num.rint t ≤ top → size ((code top sb w : Rat) - t) ≤ 1 / 2) := by
  obtain ⟨n, hn⟩ := rint_int t
  have ⟨h2, h3⟩ := rint_near t
  simp only [code, ht, hn, size_eq, show (Num.ofNat 0 : Rat) = 0 from rfl, show (Num.ofNat top : Rat) = top from rfl,
    show (Num.toNat (n : Rat) : Nat) = n.toNat from by show (n : Rat).floor.toNat = _; rw [Rat.floor_intCast]]
  rw [hn] at h2 h3
  by_cases a : (n : Rat) < 0
  · simp only [a, ite_true]; grind
  by_cases b : (top : Rat) < n
  · have : ((top : Int) : Rat) < (n : Rat) := by rw [Rat.intCast_natCast]; exact b
    rw [Rat.intCast_lt_intCast] at this
    have : ((top + 1 : Int) : Rat) ≤ (n : Rat) := Rat.intCast_le_intCast.2 (by omega)
    rw [Rat.intCast_add] at this
    rw [Rat.intCast_natCast, show ((1 : Int) : Rat) = 1 from rfl] at this
    simp only [a, b, ite_true, ite_false]; grind
  · have : ((n.toNat : Nat) : Rat) = (n : Rat) := by
      have : 0 ≤ n := by
        have : ¬ (n < 0) := fun h => a (by simpa using Rat.intCast_lt_intCast.2 h)
        omega
      rw [← Rat.intCast_natCast, Int.toNat_of_nonneg this]
    simp only [a, b, ite_false, this]; grind

/-- With `D` the range, `x` the farther end's size, `s` the first step and `q` its rounded quotient. -/
theorem reach {D x s q top : Rat} (hs : 0 < s) (hx : 0 < x) (hD : 0 ≤ D) (h1 : D ≤ top * s) (h2 : D ≤ 2 * x)
    (hq : q * s ≤ x + s / 2) : D * q ≤ (top + 1) * x := by
  have a : D * (q * s) ≤ D * (x + s / 2) := Rat.mul_le_mul_of_nonneg_left hq hD
  have b : D * x ≤ top * s * x := Rat.mul_le_mul_of_nonneg_right h1 (by grind)
  have c : D * s ≤ 2 * x * s := Rat.mul_le_mul_of_nonneg_right h2 (by grind)
  have d : (D * q) * s ≤ ((top + 1) * x) * s := by grind
  exact Rat.le_of_mul_le_mul_right d hs

/-- Dividing by the changed scale: `x` is the farther end's size, `Q` the size of its quotient. -/
theorem fit_far {D x s q top t : Rat} (hs : 0 < s) (hx : 0 < x) (hD : 0 ≤ D) (h1 : D ≤ top * s) (h2 : D ≤ 2 * x)
    (hq0 : 0 < q) (hq : q ≤ x / s + 1 / 2) (ht : t * x = D * q) : 0 ≤ t ∧ t ≤ top + 1 := by
  have a : q * s ≤ (x / s + 1 / 2) * s := Rat.mul_le_mul_of_nonneg_right hq (by grind)
  have b : (x / s + 1 / 2) * s = x + s / 2 := by grind
  have r := reach (q := q) hs hx hD h1 h2 (by grind)
  have p : 0 ≤ D * q := Rat.mul_nonneg hD (by grind)
  exact ⟨Rat.le_of_mul_le_mul_right (c := x) (by grind) hx, Rat.le_of_mul_le_mul_right (c := x) (by grind) hx⟩

theorem rint_nonpos {x : Rat} (h : x ≤ 0) : Num.rint x ≤ 0 := by
  obtain ⟨n, hn⟩ := rint_int x
  have := (rint_near x).2
  rw [hn] at this ⊢
  have a : (n : Rat) < ((1 : Int) : Rat) := by rw [show ((1 : Int) : Rat) = 1 from rfl]; grind
  rw [Rat.intCast_lt_intCast] at a
  exact Rat.intCast_le_intCast (b := 0) |>.2 (by omega)

theorem small {e w s : Rat} (hs : 0 < s) (h1 : -(1 / 2) ≤ e / s) (h2 : e / s ≤ 1 / 2) (hw : size w ≤ size e) :
    -(1 / 2) ≤ w / s ∧ w / s ≤ 1 / 2 := by
  have a : -(1 / 2) * s ≤ e / s * s := Rat.mul_le_mul_of_nonneg_right h1 (by grind)
  have b : e / s * s ≤ 1 / 2 * s := Rat.mul_le_mul_of_nonneg_right h2 (by grind)
  have c : e / s * s = e := by grind
  have d : w / s * s = w := by grind
  simp only [size_eq] at hw
  exact ⟨Rat.le_of_mul_le_mul_right (c := s) (by grind) hs, Rat.le_of_mul_le_mul_right (c := s) (by grind) hs⟩

theorem first_step {tiny lo hi top : Rat} (h0 : 0 < tiny) (hn : 0 < top) :
    ∃ σ, σ = (if (hi - lo) / top < tiny then tiny else (hi - lo) / top) ∧ 0 < σ ∧ hi - lo ≤ top * σ := by
  refine ⟨_, rfl, ?_, ?_⟩
  · split <;> grind
  · have : top * ((hi - lo) / top) = hi - lo := by grind
    split
    · next h => have := Rat.mul_le_mul_of_nonneg_left (Rat.le_of_lt h) (Rat.le_of_lt hn); grind
    · grind

/-- Between the group's ends, codes from 0 to `top + 1` would do for every weight. -/
theorem fit_reach {tiny lo hi w : Rat} {top : Nat} (h0 : 0 < tiny) (hn : 0 < top) (hl : lo ≤ w) (hh : w ≤ hi) :
    (fit tiny top lo hi).1 ≠ 0 ∧ -(1 / 2) ≤ (w - (fit tiny top lo hi).2) / (fit tiny top lo hi).1 ∧
      (w - (fit tiny top lo hi).2) / (fit tiny top lo hi).1 ≤ top + 1 := by
  have hn' : (0 : Rat) < top := Rat.natCast_pos.2 hn
  obtain ⟨σ, hσ, hs, hr⟩ := first_step (lo := lo) (hi := hi) h0 hn'
  simp only [fit, size_eq, show (Num.ofNat 0 : Rat) = 0 from rfl, show (Num.ofNat top : Rat) = top from rfl, ← hσ]
  by_cases low : (if hi < 0 then -hi else hi) < (if lo < 0 then -lo else lo)
  · have neg : lo < 0 := by grind
    simp only [low, ite_true]
    have ⟨n1, n2⟩ := rint_near (lo / σ)
    have e1 : lo / σ = -(-lo / σ) := by grind
    have e2 : 0 < -lo / σ := by rw [Rat.lt_div_iff hs]; grind
    have n3 := rint_nonpos (x := lo / σ) (by grind)
    generalize Num.rint (lo / σ) = q at *
    by_cases z : q < 0 ∨ 0 < q
    · have q0 : q < 0 := by grind
      simp only [z, ite_true]
      have r := fit_far (D := w - lo) (x := -lo) (s := σ) (q := -q) (top := top) (t := (w - lo) / (lo / q)) hs (by grind)
        (by grind) (by grind) (by grind) (by grind) (by grind) (by grind)
      exact ⟨by grind, by grind, r.2⟩
    · simp only [z, ite_false]
      have r := small (e := lo) (w := w) hs (by grind) (by grind) (by simp only [size_eq]; grind)
      rw [show w - 0 = w by grind]
      exact ⟨by grind, r.1, by grind⟩
  · simp only [low, ite_false]
    have ⟨n1, n2⟩ := rint_near (hi / -σ)
    have e1 : hi / -σ = -(hi / σ) := by grind
    by_cases pos : 0 < hi
    · have e2 : 0 < hi / σ := by rw [Rat.lt_div_iff hs]; grind
      have n3 := rint_nonpos (x := hi / -σ) (by grind)
      generalize Num.rint (hi / -σ) = q at *
      by_cases z : q < 0 ∨ 0 < q
      · have q0 : q < 0 := by grind
        simp only [z, ite_true]
        have r := fit_far (D := hi - w) (x := hi) (s := σ) (q := -q) (top := top) (t := (w - hi) / (hi / q)) hs pos
          (by grind) (by grind) (by grind) (by grind) (by grind) (by grind)
        exact ⟨by grind, by grind, r.2⟩
      · simp only [z, ite_false]
        have r := small (e := hi) (w := w) hs (by grind) (by grind) (by simp only [size_eq]; grind)
        rw [show (w - 0) / -σ = -(w / σ) by grind]
        exact ⟨by grind, by grind, by grind⟩
    · -- Then all weights are equal, and `edge` is met exactly.
      have hw : w = hi := by grind
      subst hw
      by_cases z : Num.rint (w / -σ) < 0 ∨ 0 < Num.rint (w / -σ)
      · have w0 : w ≠ 0 := by
          intro h
          rw [h, show (0 : Rat) / -σ = ((0 : Int) : Rat) by grind, rint_whole] at z
          grind
        simp only [z, ite_true]
        rw [show w - w = 0 by grind, show (0 : Rat) / (w / Num.rint (w / -σ)) = 0 by grind]
        exact ⟨by grind, by grind, by grind⟩
      · simp only [z, ite_false]
        have r := small (e := w) (w := w) hs (by grind) (by grind) (Rat.le_refl)
        rw [show (w - 0) / -σ = -(w / σ) by grind]
        exact ⟨by grind, by grind, by grind⟩

/-- **A weight moves by at most a step**, and by at most half a step unless its code had to be
cut off at `top`. The step is the size of the group's scale. -/
theorem decode_code {tiny lo hi w : Rat} {top : Nat} (h0 : 0 < tiny) (hn : 0 < top) (hl : lo ≤ w) (hh : w ≤ hi) :
    let sb := fit tiny top lo hi
    size (decode sb (code top sb w) - w) ≤ size sb.1 ∧
      (Num.rint ((w - sb.2) / sb.1) ≤ top → size (decode sb (code top sb w) - w) ≤ size sb.1 / 2) := by
  intro sb
  obtain ⟨hs, h1, h2⟩ := fit_reach h0 hn hl hh
  have ⟨a, b⟩ := code_near h1 h2 sb w rfl
  have e : decode sb (code top sb w) - w = sb.1 * ((code top sb w : Rat) - (w - sb.2) / sb.1) := by
    simp only [decode, show (Num.ofNat (code top sb w) : Rat) = (code top sb w : Rat) from rfl]
    have : sb.1 * ((w - sb.2) / sb.1) = w - sb.2 := by have : sb.1 ≠ 0 := hs; grind
    grind
  have p : 0 ≤ size sb.1 := by simp only [size_eq]; grind
  rw [e, size_mul]
  refine ⟨?_, fun h => ?_⟩
  · have := Rat.mul_le_mul_of_nonneg_left a p; grind
  · have := Rat.mul_le_mul_of_nonneg_left (b h) p; grind

theorem code_neg {top : Nat} {e q : Rat} (he : e ≠ 0) {n : Int} (hq : q = (n : Rat)) (h0 : n < 0) (h1 : -n ≤ top) :
    decode (e / q, e) (code top (e / q, e) 0) = 0 := by
  have q0 : q ≠ 0 := by
    rw [hq]; intro h
    exact absurd (Rat.intCast_inj.1 (h.trans (show (0 : Rat) = ((0 : Int) : Rat) from rfl))) (by omega)
  have ht : (0 - e) / (e / q) = ((-n : Int) : Rat) := by rw [Rat.intCast_neg, ← hq]; grind
  have a : ¬ ((-n : Int) : Rat) < 0 := by
    intro h; exact absurd ((Rat.intCast_lt_intCast (b := 0)).1 h) (by omega)
  have b : ¬ (top : Rat) < ((-n : Int) : Rat) := by
    intro h; rw [← Rat.intCast_natCast, Rat.intCast_lt_intCast] at h; omega
  have c : code top (e / q, e) 0 = (-n).toNat := by
    simp only [code, ht, rint_whole, show (Num.ofNat 0 : Rat) = 0 from rfl, show (Num.ofNat top : Rat) = top from rfl, a, b,
      ite_false]
    show ((-n : Int) : Rat).floor.toNat = _
    rw [Rat.floor_intCast]
  have d : (((-n).toNat : Nat) : Rat) = -q := by
    rw [← Rat.intCast_natCast, Int.toNat_of_nonneg (by omega), Rat.intCast_neg, hq]
  rw [c]
  show e / q * (((-n).toNat : Nat) : Rat) + e = 0
  rw [d]; grind

/-- **Zero stays zero** in a group whose weights reach it from both sides. -/
theorem decode_zero {tiny lo hi : Rat} {top : Nat} (h0 : 0 < tiny) (hn : 0 < top) (hl : lo ≤ 0) (hh : 0 ≤ hi) :
    decode (fit tiny top lo hi) (code top (fit tiny top lo hi) 0) = 0 := by
  have hn' : (0 : Rat) < top := Rat.natCast_pos.2 hn
  obtain ⟨σ, hσ, hs, hr⟩ := first_step (lo := lo) (hi := hi) h0 hn'
  have plain : ∀ s : Rat, decode (s, 0) (code top (s, 0) 0) = 0 := by
    intro s
    have : code top ((s, 0) : Rat × Rat) 0 = 0 := by
      simp only [code, show ((0 : Rat) - 0) / s = ((0 : Int) : Rat) by grind, rint_whole]
      show (if ((0 : Int) : Rat) < 0 then 0 else if (top : Rat) < ((0 : Int) : Rat) then top else ((0 : Int) : Rat).floor.toNat) = 0
      rw [Rat.floor_intCast, show ((0 : Int) : Rat) = 0 from rfl]
      split
      · rfl
      · split
        · grind
        · rfl
    rw [this]
    show s * ((0 : Nat) : Rat) + 0 = 0
    rw [show ((0 : Nat) : Rat) = 0 from rfl]; grind
  -- The quotient is a whole number from `-top` to 0.
  have whole : ∀ x : Rat, x ≤ 0 → -(top : Rat) ≤ x → ∃ n : Int, Num.rint x = (n : Rat) ∧ n ≤ 0 ∧ -n ≤ top := by
    intro x h1 h2
    obtain ⟨n, hn⟩ := rint_int x
    have ⟨h3, h4⟩ := rint_near x
    rw [hn] at h3 h4
    have a : (n : Rat) < ((1 : Int) : Rat) := by rw [show ((1 : Int) : Rat) = 1 from rfl]; grind
    have b : ((-(top : Int) - 1 : Int) : Rat) < (n : Rat) := by
      rw [Rat.intCast_sub, Rat.intCast_neg, Rat.intCast_natCast, show ((1 : Int) : Rat) = 1 from rfl]; grind
    rw [Rat.intCast_lt_intCast] at a b
    exact ⟨n, hn, by omega, by omega⟩
  have bound : ∀ e : Rat, 0 ≤ e → e ≤ top * σ → 0 ≤ e / σ ∧ e / σ ≤ top := by
    intro e h1 h2
    have : e / σ * σ = e := by grind
    exact ⟨Rat.le_of_mul_le_mul_right (c := σ) (by grind) hs, Rat.le_of_mul_le_mul_right (c := σ) (by grind) hs⟩
  simp only [fit, size_eq, show (Num.ofNat 0 : Rat) = 0 from rfl, show (Num.ofNat top : Rat) = top from rfl, ← hσ]
  by_cases low : (if hi < 0 then -hi else hi) < (if lo < 0 then -lo else lo)
  · simp only [low, ite_true]
    have ⟨b1, b2⟩ := bound (-lo) (by grind) (by grind)
    obtain ⟨n, h1, h2, h3⟩ := whole (lo / σ) (by grind) (by grind)
    split
    · next z =>
      rw [h1] at z ⊢
      have : n ≠ 0 := by rintro rfl; exact absurd z (by decide)
      exact code_neg (by grind) rfl (by omega) h3
    · exact plain σ
  · simp only [low, ite_false]
    have ⟨b1, b2⟩ := bound hi (by grind) (by grind)
    obtain ⟨n, h1, h2, h3⟩ := whole (hi / -σ) (by grind) (by grind)
    split
    · next z =>
      have hi0 : hi ≠ 0 := by
        intro h
        rw [h, show (0 : Rat) / -σ = ((0 : Int) : Rat) by grind, rint_whole] at z
        exact absurd z (by decide)
      rw [h1] at z ⊢
      have : n ≠ 0 := by rintro rfl; exact absurd z (by decide)
      exact code_neg hi0 rfl (by omega) h3
    · exact plain (-σ)

end LMProof.Quant
