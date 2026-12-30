import Ele.Vectors

/-!
# Rough: a quarter-size copy of a table, and what it proves about each row

A row `x` of 16-bit numbers is copied as `step · c`, where each `c j` is one of the 16
odd numbers from -15 to 15 and `step` is the row's own. Beside them stands `err`, a whole
number that is at least as long as what the copy misses, `x - step · c`. Then for any
question `q` with a length of at most `len`

    q · x  =  step · (q · c) + q · (x - step · c)  ≤  step · (q · c) + len · err

by Cauchy and Schwarz's inequality. The right side is `upper`. It is computed from the
copy alone, in whole numbers, and `upper_ge` proves that the row's exact score is never
higher. So a row whose `upper` is too low for the answer need not be looked at.

How the steps and the numbers `c` are chosen has no proof and needs none. `Rough.of`
checks the finished copy against the table, row by row, and gives nothing if a row fails
(`of_holds`). A bad choice could only make the bound loose.
-/

namespace Ele
namespace Vectors

/-- For each row: the step in 2 bytes, `err` in 4, and `dim` numbers of 4 bits, two in a
byte. -/
structure Rough where
  dim : Nat
  count : Nat
  bytes : ByteArray
  /-- So that no sum overflows. -/
  dim_lt : dim < 2 ^ 24

/-- How many bytes a row takes. -/
def roughWidth (dim : Nat) : Nat := (dim + 1) / 2 + 6

/-- Number `j` of those that begin at byte `at_`. -/
def nibble (b : ByteArray) (at_ j : Nat) : Nat :=
  let x := (b.get! (at_ + j / 2)).toNat
  if j % 2 = 0 then x % 16 else x / 16

/-- The numbers of `q` from place `p` on times `n` numbers of 4 bits. Compiled code calls
`c/ele_dot.c`, which is tested against this (`ele-props`). -/
@[extern "ele_rough"]
def roughFrom (q c : @& ByteArray) (n p at_ : @& Nat) : Int64 :=
  .ofInt ((List.range n).map fun j => (entry q (p + j)).toInt * nibble c at_ j).sum

namespace Rough

/-- Half the distance between two values that the copy of row `i` can have. -/
def step (r : Rough) (i : Nat) : UInt16 :=
  let a := i * roughWidth r.dim
  (r.bytes.get! a).toUInt16 ||| ((r.bytes.get! (a + 1)).toUInt16 <<< 8)

/-- At least the length of what the copy of row `i` misses. -/
def err (r : Rough) (i : Nat) : UInt32 :=
  let a := i * roughWidth r.dim
  (r.bytes.get! (a + 2)).toUInt32 ||| ((r.bytes.get! (a + 3)).toUInt32 <<< 8) |||
    ((r.bytes.get! (a + 4)).toUInt32 <<< 16) ||| ((r.bytes.get! (a + 5)).toUInt32 <<< 24)

/-- Number `j` of row `i`, from 0 to 15. It stands for `step · (2 · code - 15)`. -/
def code (r : Rough) (i j : Nat) : Nat := nibble r.bytes (i * roughWidth r.dim + 6) j

/-- What the copy misses of number `j` of row `i`. -/
def miss (r : Rough) (v : Vectors) (i j : Nat) : Int := v.at_ i j - (r.step i).toNat * (2 * r.code i j - 15)

/-- **What a copy has to be**: of the same shape, and with no `err` too small. -/
structure Holds (r : Rough) (v : Vectors) : Prop where
  dim : r.dim = v.dim
  count : r.count = v.count
  size : r.bytes.size = v.count * roughWidth v.dim
  err : ∀ i < v.count, ((List.range v.dim).map fun j => r.miss v i j * r.miss v i j).sum ≤
    ((r.err i).toNat : Int) * (r.err i).toNat

/-! ## The question -/

/-- What `upper` needs to know of row `i` of `q`: the sum of its numbers, and a whole
number that is at least its length. -/
structure Asked (q : Vectors) (i : Nat) where
  sum : Int
  len : Int
  sum_eq : sum = ((List.range q.dim).map fun j => q.at_ i j).sum
  len_ok : 0 ≤ len ∧ len < 2 ^ 29 ∧ ((List.range q.dim).map fun j => q.at_ i j * q.at_ i j).sum ≤ len * len

/-- `none` only if the guess at the square root is too small. -/
def ask (q : Vectors) (i : Nat) : Option (Asked q i) :=
  let square := ((List.range q.dim).map fun j => q.at_ i j * q.at_ i j).sum
  let len := (Float.ofInt square).sqrt.ceil.toInt64.toInt + 1
  if h : 0 ≤ len ∧ len < 2 ^ 29 ∧ ((List.range q.dim).map fun j => q.at_ i j * q.at_ i j).sum ≤ len * len then
    some ⟨_, len, rfl, h⟩
  else none

/-- **The most that row `j` can score**, from its copy, in machine integers. -/
def upper (r : Rough) (q : Vectors) (i : Nat) (a : Asked q i) (j : Nat) : Int :=
  let dot := roughFrom q.bytes r.bytes r.dim (i * q.dim) (j * roughWidth r.dim + 6)
  ((r.step j).toUInt64.toInt64 * (2 * dot - .ofInt (15 * a.sum)) + .ofInt a.len * (r.err j).toUInt64.toInt64).toInt

/-! ## The proof -/

theorem square_nonneg (a : Int) : 0 ≤ a * a := by
  rcases Int.le_total 0 a with h | h
  · exact Int.mul_nonneg h h
  · exact Int.mul_nonneg_of_nonpos_of_nonpos h h

/-- Cauchy and Schwarz's inequality, for sums of whole numbers. -/
theorem sum_mul_le (a b : Nat → Int) (l : List Nat) (A B : Int) (hA : 0 ≤ A) (hB : 0 ≤ B)
    (ha : (l.map fun j => a j * a j).sum ≤ A * A) (hb : (l.map fun j => b j * b j).sum ≤ B * B) :
    (l.map fun j => a j * b j).sum ≤ A * B := by
  have key : 2 * (A * B) * (l.map fun j => a j * b j).sum ≤
      B * B * (l.map fun j => a j * a j).sum + A * A * (l.map fun j => b j * b j).sum := by
    clear ha hb
    induction l with
    | nil => simp
    | cons j l ih =>
      simp only [List.map_cons, List.sum_cons]
      have := square_nonneg (B * a j - A * b j)
      grind
  have zero (f : Nat → Int) (h : (l.map fun j => f j * f j).sum ≤ 0) : ∀ j ∈ l, f j = 0 := by
    have nonneg : ∀ l : List Nat, 0 ≤ (l.map fun j => f j * f j).sum := by
      intro l
      induction l with
      | nil => simp
      | cons j l ih => have := square_nonneg (f j); simp only [List.map_cons, List.sum_cons]; omega
    clear key ha hb
    induction l with
    | nil => simp
    | cons j l ih =>
      have h1 := square_nonneg (f j)
      have h2 := nonneg l
      simp only [List.map_cons, List.sum_cons] at h
      intro i hi
      rcases List.mem_cons.1 hi with rfl | hi
      · exact (Int.mul_eq_zero.1 (by omega : f i * f i = 0)).elim id id
      · exact ih (by omega) i hi
  have none_ (h : ∀ j ∈ l, a j * b j = 0) : (l.map fun j => a j * b j).sum = 0 := by
    clear key ha hb zero
    induction l with
    | nil => simp
    | cons j l ih =>
      rw [List.map_cons, List.sum_cons, h j List.mem_cons_self, ih fun i hi => h i (List.mem_cons_of_mem _ hi)]; rfl
  rcases Int.lt_or_eq_of_le hA with hA | rfl
  · rcases Int.lt_or_eq_of_le hB with hB | rfl
    · have h1 := Int.mul_le_mul_of_nonneg_left ha (square_nonneg B)
      have h2 := Int.mul_le_mul_of_nonneg_left hb (square_nonneg A)
      refine Int.le_of_mul_le_mul_left (a := 2 * (A * B)) ?_ (by have := Int.mul_pos hA hB; omega)
      grind
    · rw [none_ fun j hj => by rw [zero b (by simpa using hb) j hj, Int.mul_zero], Int.mul_zero]; exact Int.le_refl _
  · rw [none_ fun j hj => by rw [zero a (by simpa using ha) j hj, Int.zero_mul], Int.zero_mul]; exact Int.le_refl _

theorem nibble_lt (b : ByteArray) (at_ j : Nat) : nibble b at_ j < 16 := by
  unfold nibble
  have := (b.get! (at_ + j / 2)).toNat_lt
  simp only
  split <;> omega

theorem natAbs_sum_le (f : Nat → Int) (c : Nat) : ∀ l : List Nat, (∀ j ∈ l, (f j).natAbs ≤ c) →
    (l.map f).sum.natAbs ≤ c * l.length
  | [], _ => by simp
  | j :: l, h => by
    have h1 := natAbs_sum_le f c l fun i hi => h i (List.mem_cons_of_mem _ hi)
    have h2 := h j List.mem_cons_self
    rw [List.map_cons, List.sum_cons, List.length_cons, Nat.mul_add]
    omega

theorem entry_natAbs (b : ByteArray) (p : Nat) : (entry b p).toInt.natAbs ≤ 2 ^ 15 := by
  have h1 := (entry b p).toInt_lt
  have h2 := (entry b p).le_toInt
  omega

theorem toInt_ofInt_of_lt {x : Int} (h : x.natAbs < 2 ^ 63) : (Int64.ofInt x).toInt = x := by
  rw [Int64.toInt_ofInt]
  exact Int.bmod_eq_of_le (by simp [Int64.size]; omega) (by simp [Int64.size]; omega)

theorem toInt_small (x : UInt64) (h : x.toNat < 2 ^ 63) : x.toInt64.toInt = x.toNat := by
  exact BitVec.toInt_eq_toNat_of_lt (x := x.toBitVec) (by have : x.toBitVec.toNat = x.toNat := rfl; omega)

/-- `upper` is what it looks like: nothing overflows. -/
theorem upper_eq (r : Rough) (q : Vectors) (i : Nat) (a : Asked q i) (j : Nat) (hq : q.dim = r.dim) :
    r.upper q i a j = (r.step j).toNat * (2 * ((List.range r.dim).map fun l => q.at_ i l * r.code j l).sum - 15 * a.sum) +
      a.len * (r.err j).toNat := by
  have hd := r.dim_lt
  have hdot : ((List.range r.dim).map fun l => q.at_ i l * r.code j l).sum.natAbs ≤ 2 ^ 19 * r.dim := by
    have := natAbs_sum_le (fun l => q.at_ i l * r.code j l) (2 ^ 19) (List.range r.dim) fun l _ => by
      rw [Int.natAbs_mul]
      have h1 : (q.at_ i l).natAbs ≤ 2 ^ 15 := entry_natAbs ..
      have h2 : ((r.code j l : Nat) : Int).natAbs ≤ 2 ^ 4 := Nat.le_of_lt (nibble_lt ..)
      exact Nat.le_trans (Nat.mul_le_mul h1 h2) (by decide)
    rwa [List.length_range] at this
  have hsum : a.sum.natAbs ≤ 2 ^ 15 * r.dim := by
    rw [a.sum_eq, hq]
    have := natAbs_sum_le (fun l => q.at_ i l) (2 ^ 15) (List.range r.dim) fun l _ => entry_natAbs ..
    rwa [List.length_range] at this
  have hs := (r.step j).toNat_lt
  have he := (r.err j).toNat_lt
  have hl := a.len_ok
  have e : roughFrom q.bytes r.bytes r.dim (i * q.dim) (j * roughWidth r.dim + 6) =
    .ofInt ((List.range r.dim).map fun l => q.at_ i l * r.code j l).sum := rfl
  unfold upper
  simp only [e]
  generalize ((List.range r.dim).map fun l => q.at_ i l * r.code j l).sum = X at *
  generalize a.sum = S at *
  generalize a.len = L at *
  have t1 : (r.step j).toUInt64.toInt64.toInt = (r.step j).toNat := by
    rw [toInt_small _ (by rw [UInt16.toNat_toUInt64]; omega), UInt16.toNat_toUInt64]
  have t2 : (r.err j).toUInt64.toInt64.toInt = (r.err j).toNat := by
    rw [toInt_small _ (by rw [UInt32.toNat_toUInt64]; omega), UInt32.toNat_toUInt64]
  generalize (r.step j).toNat = s at *
  generalize (r.err j).toNat = E at *
  have m1 : ((s : Int) * (2 * X - 15 * S)).natAbs ≤ 2 ^ 16 * 2 ^ 45 := by
    rw [Int.natAbs_mul]
    exact Nat.mul_le_mul (by omega) (by omega)
  have m2 : (L * (E : Int)).natAbs ≤ 2 ^ 29 * 2 ^ 32 := by
    rw [Int.natAbs_mul]
    exact Nat.mul_le_mul (by omega) (by omega)
  have two : (2 : Int64).toInt = 2 := by decide
  have small {x : Int} (h : x.natAbs < 2 ^ 63) : x.bmod (2 ^ 64) = x := Int.bmod_eq_of_le (by omega) (by omega)
  rw [Int64.toInt_add, Int64.toInt_mul, Int64.toInt_mul, Int64.toInt_sub, Int64.toInt_mul, t1, t2, two,
    toInt_ofInt_of_lt (x := X) (by omega), toInt_ofInt_of_lt (x := 15 * S) (by omega),
    toInt_ofInt_of_lt (x := L) (by omega), small (x := 2 * X) (by omega), small (x := 2 * X - 15 * S) (by omega),
    small (x := (s : Int) * (2 * X - 15 * S)) (by omega), small (x := L * (E : Int)) (by omega), small (by omega)]

/-- A sum over the copy and what it misses. -/
theorem sum_split (a x : Nat → Int) (c : Nat → Nat) (s : Int) : ∀ l : List Nat,
    (l.map fun j => a j * x j).sum = s * (2 * (l.map fun j => a j * (c j : Int)).sum - 15 * (l.map a).sum) +
      (l.map fun j => a j * (x j - s * (2 * c j - 15))).sum
  | [] => by simp
  | j :: l => by
    have := sum_split a x c s l
    simp only [List.map_cons, List.sum_cons]
    grind

/-- **No row scores more than its `upper`.** -/
theorem upper_ge {r : Rough} {v : Vectors} (h : r.Holds v) (q : Vectors) (i : Nat) (a : Asked q i)
    (hq : q.dim = v.dim) (j : Nat) (hj : j < v.count) : q.dot i v j ≤ r.upper q i a j := by
  rw [dot_exact, upper_eq r q i a j (hq.trans h.dim.symm), dotSpec, a.sum_eq, hq, h.dim,
    sum_split (q.at_ i) (v.at_ j) (r.code j) (r.step j).toNat]
  have := sum_mul_le (q.at_ i) (r.miss v j) (List.range v.dim) a.len (r.err j).toNat a.len_ok.1 (by omega)
    (hq ▸ a.len_ok.2.2) (h.err j hj)
  exact Int.add_le_add_left this _

/-! ## Making a copy -/

/-- The numbers of a row of `x`, copied with half-step `s`, and the square of what that misses. -/
def tryStep (v : Vectors) (i : Nat) (s : Int) : Int :=
  go v.dim 0
where
  go : Nat → Int → Int
    | 0, acc => acc
    | j + 1, acc =>
      let x := v.at_ i j
      let d := x - s * (2 * (max 0 (min 15 (x.fdiv (2 * s) + 8))) - 15)
      go j (acc + d * d)

/-- The largest number of row `i`, without its sign. -/
def largest (v : Vectors) (i : Nat) : Nat → Nat → Nat
  | 0, m => m
  | j + 1, m => largest v i j (max m (v.at_ i j).natAbs)

/-- Row `i`'s copy. The step is the best of a few: a small one is finer, and cuts off the
largest numbers. -/
def pushCopy (v : Vectors) (i : Nat) (out : ByteArray) : ByteArray := Id.run do
  let top := largest v i v.dim 0
  let mut s : Int := max 1 ((top + 14) / 15 : Nat)
  let mut miss := tryStep v i s
  for share in [9, 8, 7, 6] do
    let s' : Int := max 1 ((top * share + 149) / 150 : Nat)
    let miss' := tryStep v i s'
    if miss' < miss then (s, miss) := (s', miss')
  let e := (Float.ofInt miss).sqrt.ceil.toUInt32 + 1
  let mut out := out
  for b in natLE s.toNat 2 ++ natLE e.toNat 4 do out := out.push b
  let c (j : Nat) : UInt8 := if j < v.dim then (max 0 (min 15 ((v.at_ i j).fdiv (2 * s) + 8))).toNat.toUInt8 else 0
  for j in [0:(v.dim + 1) / 2] do out := out.push (c (2 * j) ||| (c (2 * j + 1) <<< 4))
  return out

/-- `miss` squared and summed, for `n` numbers. -/
def missed (r : Rough) (v : Vectors) (i : Nat) (s : Int) (at_ : Nat) : (n : Nat) → Int → Int
  | 0, acc => acc
  | n + 1, acc =>
    let d := v.at_ i n - s * (2 * nibble r.bytes at_ n - 15)
    missed r v i s at_ n (acc + d * d)

theorem missed_eq (r : Rough) (v : Vectors) (i : Nat) : ∀ (n : Nat) (acc : Int),
    missed r v i (r.step i).toNat (i * roughWidth r.dim + 6) n acc =
      ((List.range n).map fun j => r.miss v i j * r.miss v i j).sum + acc
  | 0, acc => by simp [missed]
  | n + 1, acc => by
    rw [missed, missed_eq r v i n, List.range_succ, List.map_append, List.sum_append]
    have e : miss r v i n = v.at_ i n - (r.step i).toNat * (2 * (nibble r.bytes (i * roughWidth r.dim + 6) n : Int) - 15) := rfl
    rw [← e, List.map_cons, List.map_nil, List.sum_cons, List.sum_nil]
    omega

/-- Whether the first `n` rows' errors are large enough. -/
def checked (r : Rough) (v : Vectors) : (n : Nat) → Bool
  | 0 => true
  | n + 1 =>
    let e : Int := (r.err n).toNat
    if missed r v n (r.step n).toNat (n * roughWidth r.dim + 6) v.dim 0 ≤ e * e then checked r v n else false

theorem checked_err {r : Rough} {v : Vectors} : ∀ n : Nat, checked r v n = true → ∀ i < n,
    ((List.range v.dim).map fun j => r.miss v i j * r.miss v i j).sum ≤ ((r.err i).toNat : Int) * (r.err i).toNat
  | 0, _, _, h => absurd h (Nat.not_lt_zero _)
  | n + 1, h, i, hi => by
    rw [checked] at h
    split at h
    · next hn =>
      rw [missed_eq, Int.add_zero] at hn
      rcases Nat.lt_succ_iff_lt_or_eq.1 hi with hi | rfl
      · exact checked_err n h i hi
      · exact hn
    · cases h

/-- A copy of `v`, checked against it. -/
def of (v : Vectors) : Option Rough :=
  if hd : v.dim < 2 ^ 24 then
    let r : Rough := ⟨v.dim, v.count,
      v.count.fold (fun i _ out => pushCopy v i out) (ByteArray.emptyWithCapacity (v.count * roughWidth v.dim)), hd⟩
    if r.bytes.size = v.count * roughWidth v.dim ∧ checked r v v.count then some r else none
  else none

/-- **A copy that was made is one that may be trusted.** -/
theorem of_holds {v : Vectors} {r : Rough} (h : of v = some r) : r.Holds v := by
  unfold of at h
  split at h
  · simp only at h
    split at h
    · next hc => cases h; exact ⟨rfl, rfl, hc.1, checked_err _ hc.2⟩
    · cases h
  · cases h

/-! ## In a file

A copy stands behind the rows of its table, so that the two cannot be mixed up. -/

def magic : ByteArray := "Elerough".toUTF8

def encode (r : Rough) : ByteArray := magic ++ r.bytes

end Rough
end Vectors
end Ele

/-- info: 'Ele.Vectors.Rough.upper_ge' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Ele.Vectors.Rough.upper_ge
