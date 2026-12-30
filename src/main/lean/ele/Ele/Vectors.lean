import Ele.Nearest

/-!
# Vectors: rows of numbers, searched by dot product

An encoder turns a text into a row of numbers, so that texts with close meanings get
rows that point the same way. This is the table those rows live in, and the search
that finds the rows closest to a question's.

A row is made one long and stored as 16-bit integers, `32767` standing for `1`
(`push`). That is the only rounding. From there on everything is exact: the dot
product of two rows is a sum of integers that cannot overflow (`dot_exact`), and
`nearest` returns the `k` rows with the largest ones (`nearest_best`). The proofs are
about the code that runs, but for one loop, the sum in `dotFrom`: compiled code does it
in C. Because the sum is exact there is only one right result, which a test can compare.
`Ele.OnDisk` searches a table in its file, with the same answers, on several cores.

`encode` and `decode` are the file format, and `decode_encode` says that a table comes
back as it was. Two bytes a number: 768 bytes for a row of 384.
-/

namespace Ele

/-- `count` rows of `dim` 16-bit integers, one after another, low byte first. -/
structure Vectors where
  dim : Nat
  count : Nat
  bytes : ByteArray
  size_eq : bytes.size = 2 * (count * dim)
  /-- Far more than any encoder has, and few enough that no sum overflows. -/
  dim_lt : dim < 2 ^ 32

namespace Vectors

def empty (dim : Nat) (h : dim < 2 ^ 32 := by decide) : Vectors := ⟨dim, 0, .empty, by simp, h⟩

/-! ## Reading and adding -/

/-- The number at place `p` of the whole table. -/
@[inline] def entry (b : ByteArray) (p : Nat) : Int16 :=
  ((b.get! (2 * p)).toUInt16 ||| ((b.get! (2 * p + 1)).toUInt16 <<< 8)).toInt16

/-- Number `j` of row `i`. -/
def at_ (v : Vectors) (i j : Nat) : Int := (entry v.bytes (i * v.dim + j)).toInt

def pushInt16 (b : ByteArray) (x : Int16) : ByteArray :=
  (b.push x.toUInt16.toUInt8).push (x.toUInt16 >>> 8).toUInt8

def pushAll (b : ByteArray) (row : List Int16) : ByteArray := row.foldl pushInt16 b

theorem size_pushAll : ∀ (row : List Int16) (b : ByteArray), (pushAll b row).size = b.size + 2 * row.length
  | [], b => by simp [pushAll]
  | x :: xs, b => by
    have := size_pushAll xs (pushInt16 b x)
    simp only [pushAll, List.foldl_cons, List.length_cons] at this ⊢
    rw [this]
    simp [pushInt16, ByteArray.size_push]
    omega

/-- Add a row of integers as it is; `none` if it has the wrong length. -/
def pushRow (v : Vectors) (row : List Int16) : Option Vectors :=
  if h : row.length = v.dim then
    some ⟨v.dim, v.count + 1, pushAll v.bytes row, by
      rw [size_pushAll, v.size_eq, h, Nat.add_mul, Nat.one_mul, Nat.mul_add], v.dim_lt⟩
  else none

/-- One long, in 32767ths. `none` for a row that has no direction: all zeros, or
with something that is not a number. -/
def round (x : FloatArray) : Option (List Int16) :=
  let len := (x.foldl (fun s a => s + a * a) 0).sqrt
  if len > 0 && len.isFinite then some (x.toList.map fun a => (a / len * 32767).round.toInt16) else none

/-- Add an encoder's row; `none` if it has no direction or the wrong length. -/
def push (v : Vectors) (x : FloatArray) : Option Vectors := round x >>= v.pushRow

/-! What was added is what is read. -/

theorem get!_push (b : ByteArray) (x : UInt8) (i : Nat) :
    (b.push x).get! i = if i < b.size then b.get! i else if i = b.size then x else 0 := by
  obtain ⟨d⟩ := b
  show (d.push x)[i]! = if i < d.size then d[i]! else if i = d.size then x else 0
  have hd : (default : UInt8) = 0 := rfl
  rw [Array.getElem!_eq_getD, Array.getElem!_eq_getD, Array.getD_eq_getD_getElem?, Array.getD_eq_getD_getElem?,
    Array.getElem?_push]
  by_cases h : i = d.size
  · simp [h]
  · by_cases h' : i < d.size
    · simp [h, h']
    · simp [h, h', hd]

theorem join_bytes (x : UInt16) :
    x.toUInt8.toUInt16 ||| ((x >>> 8).toUInt8.toUInt16 <<< 8) = x := by
  apply UInt16.toNat_inj.1
  have hx := x.toNat_lt
  have e : (x.toNat / 256 % 256) * 256 = 2 ^ 8 * (x.toNat / 256 % 256) := by omega
  simp [Nat.shiftRight_eq_div_pow, Nat.shiftLeft_eq]
  rw [Nat.mod_eq_of_lt (a := x.toNat / 256 % 256 * 256) (by omega), e, Nat.or_comm,
    ← Nat.two_pow_add_eq_or_of_lt (by omega)]
  omega

theorem entry_pushInt16 (b : ByteArray) (x : Int16) (n p : Nat) (h : b.size = 2 * n) :
    entry (pushInt16 b x) p = if p < n then entry b p else if p = n then x else 0 := by
  unfold entry pushInt16
  simp only [get!_push, ByteArray.size_push, h]
  by_cases h1 : p < n
  · simp [h1, show 2 * p < 2 * n + 1 by omega, show 2 * p < 2 * n by omega, show 2 * p + 1 < 2 * n + 1 by omega,
      show 2 * p + 1 < 2 * n by omega]
  · by_cases h2 : p = n
    · subst h2
      rw [ite_eq_left (by omega : 2 * p < 2 * p + 1), ite_eq_right (by omega : ¬ 2 * p < 2 * p), ite_eq_left rfl,
        ite_eq_right (by omega : ¬ 2 * p + 1 < 2 * p + 1), ite_eq_left rfl, join_bytes]
      simp
    · rw [ite_eq_right (by omega : ¬ 2 * p < 2 * n + 1), ite_eq_right (by omega : ¬ 2 * p = 2 * n + 1),
        ite_eq_right (by omega : ¬ 2 * p + 1 < 2 * n + 1), ite_eq_right (by omega : ¬ 2 * p + 1 = 2 * n + 1),
        ite_eq_right h1, ite_eq_right h2]
      rfl

theorem entry_pushAll : ∀ (row : List Int16) (b : ByteArray) (n p : Nat), b.size = 2 * n → p < n + row.length →
    entry (pushAll b row) p = if p < n then entry b p else row.getD (p - n) 0
  | [], b, n, p, _, hp => by simp at hp; simp [pushAll, hp]
  | x :: xs, b, n, p, h, hp => by
    have hs : (pushInt16 b x).size = 2 * (n + 1) := by simp [pushInt16, ByteArray.size_push]; omega
    rw [show pushAll b (x :: xs) = pushAll (pushInt16 b x) xs from rfl,
      entry_pushAll xs _ (n + 1) p hs (by simp at hp; omega), entry_pushInt16 b x n p h]
    by_cases h1 : p < n
    · simp [h1, show p < n + 1 by omega]
    · by_cases h2 : p = n
      · simp [h2]
      · rw [show p - n = (p - (n + 1)) + 1 by omega]
        simp [h1, show ¬ p < n + 1 by omega]

/-- **A new row is read back as it was given, and the others stay as they were.** -/
theorem at_pushRow {v w : Vectors} {row : List Int16} (h : v.pushRow row = some w) (i j : Nat) (hj : j < v.dim) :
    w.dim = v.dim ∧ w.count = v.count + 1 ∧ w.at_ v.count j = (row.getD j 0).toInt ∧
      (i < v.count → w.at_ i j = v.at_ i j) := by
  unfold pushRow at h
  split at h
  · next hl =>
    cases h
    refine ⟨rfl, rfl, ?_, fun hi => ?_⟩
    · simp only [at_]
      rw [entry_pushAll row v.bytes _ _ v.size_eq (by omega)]
      simp [show ¬ v.count * v.dim + j < v.count * v.dim by omega]
    · have : (i + 1) * v.dim ≤ v.count * v.dim := Nat.mul_le_mul_right _ hi
      rw [Nat.add_mul, Nat.one_mul] at this
      simp only [at_]
      rw [entry_pushAll row v.bytes _ _ v.size_eq (by omega), ite_eq_left (by omega)]
  · cases h

/-! ## The dot product -/

/-- Row `i` of `a` times row `j` of `b`: what `dot` is to compute. -/
def dotSpec (a : Vectors) (i : Nat) (b : Vectors) (j : Nat) : Int :=
  ((List.range a.dim).map fun l => a.at_ i l * b.at_ j l).sum

/-- `n` products from places `p` and `q` on, added to `acc`, in machine integers. -/
def dotLoop (a b : ByteArray) : (n p q : Nat) → Int64 → Int64
  | 0, _, _, acc => acc
  | n + 1, p, q, acc => dotLoop a b n (p + 1) (q + 1) (acc + (entry a p).toInt64 * (entry b q).toInt64)

/-- `dotLoop` from zero. Compiled code calls `c/ele_dot.c` instead, which adds up the same
whole numbers several at a time, some twenty times as fast. That it gives the same sum is
tested (`ele-props`), not proved. -/
@[extern "ele_dot"]
def dotFrom (a b : @& ByteArray) (n p q : @& Nat) : Int64 := dotLoop a b n p q 0

/-- Row `i` of `a` times row `j` of `b`. Two rows that point the same way give about
`32767²`, and rows at a right angle about `0`. -/
def dot (a : Vectors) (i : Nat) (b : Vectors) (j : Nat) : Int :=
  (dotFrom a.bytes b.bytes a.dim (i * a.dim) (j * b.dim)).toInt

theorem entry_bound (b c : ByteArray) (p q : Nat) :
    -(2 ^ 30) ≤ (entry b p).toInt * (entry c q).toInt ∧ (entry b p).toInt * (entry c q).toInt ≤ 2 ^ 30 := by
  have h1 := (entry b p).toInt_lt
  have h2 := (entry b p).le_toInt
  have h3 := (entry c q).toInt_lt
  have h4 := (entry c q).le_toInt
  generalize (entry b p).toInt = x at *
  generalize (entry c q).toInt = y at *
  have hb : (x * y).natAbs ≤ 2 ^ 15 * 2 ^ 15 := by
    rw [Int.natAbs_mul]
    exact Nat.mul_le_mul (by omega) (by omega)
  omega

theorem dotLoop_exact (a b : ByteArray) : ∀ (n p q : Nat) (acc : Int64),
    -(2 ^ 62) + n * 2 ^ 30 ≤ acc.toInt → acc.toInt ≤ 2 ^ 62 - n * 2 ^ 30 →
    (dotLoop a b n p q acc).toInt =
      acc.toInt + ((List.range n).map fun l => (entry a (p + l)).toInt * (entry b (q + l)).toInt).sum
  | 0, _, _, acc, _, _ => by simp [dotLoop]
  | n + 1, p, q, acc, h1, h2 => by
    have hb := entry_bound a b p q
    have hm : ((entry a p).toInt64 * (entry b q).toInt64).toInt = (entry a p).toInt * (entry b q).toInt := by
      rw [Int64.toInt_mul, Int16.toInt_toInt64, Int16.toInt_toInt64]
      exact Int.bmod_eq_of_le (by omega) (by omega)
    have hs : (acc + (entry a p).toInt64 * (entry b q).toInt64).toInt =
        acc.toInt + (entry a p).toInt * (entry b q).toInt := by
      rw [Int64.toInt_add, hm]
      exact Int.bmod_eq_of_le (by omega) (by omega)
    rw [dotLoop, dotLoop_exact a b n (p + 1) (q + 1) _ (by rw [hs]; omega) (by rw [hs]; omega), hs,
      List.range_succ_eq_map, List.map_cons, List.map_map, List.sum_cons]
    simp only [Function.comp_def, Nat.add_zero, Nat.succ_eq_add_one, Nat.add_assoc, Nat.add_comm 1]
    rw [Int.add_assoc]

/-- **The dot product is exact**: no rounding and no overflow, whatever the rows hold. -/
theorem dot_exact (a : Vectors) (i : Nat) (b : Vectors) (j : Nat) : a.dot i b j = a.dotSpec i b j := by
  have := a.dim_lt
  rw [dot, dotFrom, dotLoop_exact _ _ _ _ _ _ (by simp; omega) (by simp; omega)]
  simp [dotSpec, at_]

/-! ## The search -/

/-- The `k` rows of `v` closest to row `i` of `q`, closest first. -/
def nearest (v : Vectors) (k : Nat) (q : Vectors) (i : Nat := 0) : List Nearest.Hit :=
  Nearest.search k v.count fun j => q.dot i v j

/-- **The search returns the true best `k`** of the stored rows by dot product. -/
theorem nearest_best (v : Vectors) (k : Nat) (q : Vectors) (i : Nat) :
    Nearest.Best k v.count (fun j => q.dotSpec i v j) (v.nearest k q i) := by
  have := Nearest.search_best k v.count fun j => q.dot i v j
  simp only [dot_exact] at this
  simpa only [nearest, dot_exact] using this

/-! ## The file -/

/-- `Ele`, `vec`, format 1. -/
def magic : ByteArray := "Elevec1\n".toUTF8

def natLE (n : Nat) : (width : Nat) → List UInt8
  | 0 => []
  | w + 1 => (n % 256).toUInt8 :: natLE (n / 256) w

def ofLE : List UInt8 → Nat
  | [] => 0
  | b :: bs => b.toNat + 256 * ofLE bs

theorem length_natLE : ∀ (w n : Nat), (natLE n w).length = w
  | 0, _ => rfl
  | w + 1, n => by simp [natLE, length_natLE w]

theorem ofLE_natLE : ∀ (w n : Nat), n < 256 ^ w → ofLE (natLE n w) = n
  | 0, n, h => by simp at h; simp [natLE, ofLE, h]
  | w + 1, n, h => by
    rw [natLE, ofLE, ofLE_natLE w (n / 256) (by rw [Nat.pow_succ] at h; omega)]
    have : (n % 256).toUInt8.toNat = n % 256 := by simp
    omega

/-- What the file begins with: the magic bytes, then `dim` and `count` in 8 bytes each. -/
def header (dim count : Nat) : ByteArray := magic ++ (⟨(natLE dim 8).toArray⟩ ++ ⟨(natLE count 8).toArray⟩)

/-- The header, then the rows. -/
def encode (v : Vectors) : ByteArray := header v.dim v.count ++ v.bytes

/-- `dim` and `count` from the first 24 bytes of a file. -/
def readHeader (b : ByteArray) : Option (Nat × Nat) :=
  if b.extract 0 8 = magic then
    some (ofLE (b.extract 8 16).data.toList, ofLE (b.extract 16 24).data.toList)
  else none

/-- Read a table back. The size must fit exactly, so a file that was cut short is refused. -/
def decode (b : ByteArray) : Option Vectors :=
  match readHeader b with
  | some (dim, count) =>
    let rows := b.extract 24 b.size
    if h : rows.size = 2 * (count * dim) ∧ dim < 2 ^ 32 then some ⟨dim, count, rows, h.1, h.2⟩ else none
  | none => none

theorem size_header (dim count : Nat) : (header dim count).size = 24 := by
  have h (n : Nat) : (⟨(natLE n 8).toArray⟩ : ByteArray).size = 8 := length_natLE 8 n
  rw [header, ByteArray.size_append, ByteArray.size_append, h, h]
  rfl

theorem size_encode (v : Vectors) : (encode v).size = 24 + 2 * (v.count * v.dim) := by
  rw [encode, ByteArray.size_append, size_header, v.size_eq]

theorem readHeader_append (dim count : Nat) (x : ByteArray) (hd : dim < 2 ^ 64) (hc : count < 2 ^ 64) :
    readHeader (header dim count ++ x) = some (dim, count) := by
  have hm : magic.size = 8 := by decide
  have o1 : ofLE (natLE dim 8) = dim := ofLE_natLE _ _ (by omega)
  have o2 : ofLE (natLE count 8) = count := ofLE_natLE _ _ (by omega)
  have s1 : (⟨(natLE dim 8).toArray⟩ : ByteArray).size = 8 := length_natLE 8 dim
  have s2 : (⟨(natLE count 8).toArray⟩ : ByteArray).size = 8 := length_natLE 8 count
  have t1 : (⟨(natLE dim 8).toArray⟩ : ByteArray).data.toList = natLE dim 8 := rfl
  have t2 : (⟨(natLE count 8).toArray⟩ : ByteArray).data.toList = natLE count 8 := rfl
  unfold header
  generalize (⟨(natLE dim 8).toArray⟩ : ByteArray) = a at *
  generalize (⟨(natLE count 8).toArray⟩ : ByteArray) = b at *
  have e0 : (magic ++ (a ++ b) ++ x).extract 0 8 = magic := by
    rw [ByteArray.append_assoc]; exact ByteArray.extract_append_eq_left hm.symm
  have e1 : (magic ++ (a ++ b) ++ x).extract 8 16 = a := by
    rw [ByteArray.append_assoc, ByteArray.append_assoc, show 8 = magic.size + 0 by omega,
      show 16 = magic.size + 8 by omega, ByteArray.extract_append_size_add]
    exact ByteArray.extract_append_eq_left s1.symm
  have e2 : (magic ++ (a ++ b) ++ x).extract 16 24 = b := by
    rw [ByteArray.append_assoc, ByteArray.append_assoc, show 16 = magic.size + 8 by omega,
      show 24 = magic.size + 16 by omega, ByteArray.extract_append_size_add, show 8 = a.size + 0 by omega,
      show 16 = a.size + 8 by omega, ByteArray.extract_append_size_add]
    exact ByteArray.extract_append_eq_left s2.symm
  rw [readHeader, e0, e1, e2, ite_eq_left rfl, t1, t2, o1, o2]

/-- **A table that is written and read back is the same table.** -/
theorem decode_encode (v : Vectors) (h : v.count < 2 ^ 64) : decode (encode v) = some v := by
  have hr : (encode v).extract 24 (encode v).size = v.bytes := by
    rw [encode]
    exact ByteArray.extract_append_eq_right (size_header ..).symm (by rw [ByteArray.size_append])
  have hd := v.dim_lt
  have e : readHeader (encode v) = some (v.dim, v.count) := readHeader_append _ _ _ (by omega) h
  simp only [decode, e, hr, v.size_eq, hd, and_self, ↓reduceDIte]

end Vectors
end Ele

/-- info: 'Ele.Vectors.nearest_best' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Ele.Vectors.nearest_best

/-- info: 'Ele.Vectors.decode_encode' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Ele.Vectors.decode_encode
