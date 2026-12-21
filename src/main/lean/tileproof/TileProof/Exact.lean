import TileProof.Semantics

/-!
# Exact arithmetic: sums, tiles and one program

The pieces the kernel theorems (`TileProof.KernelsExact`) are built from.

* `Exact`: the laws a scalar type's `+` and `*` must obey for a blocked sum to
  be the plain one (associative and commutative `+` with `0` as unit, `*`
  commutative with `0` absorbing) and the IR's literal `0.0` read as `0`.
  `Float` does not obey them, which is why it is tested rather than proved.
* `sumTo` laws: splitting a sum (`sumTo_add`), cutting it into blocks
  (`sumTo_blocks`) and dropping zero terms (`sumTo_trunc`).
* `Rep t r c f`: tile `t` is `r × c` with entry `(i, j)` equal to `f i j`.
  Each tile operation takes `Rep` to `Rep` (`rep_zipWith`, `rep_dotT`, …).

Core Lean only.
-/

namespace TileProof

variable {α : Type} [Scalar α]

/-- What exact arithmetic means here. -/
class Exact (α : Type) [Scalar α] : Prop where
  add_assoc (a b c : α) : a + b + c = a + (b + c)
  add_comm (a b : α) : a + b = b + a
  zero_add (a : α) : Scalar.zero + a = a
  mul_comm (a b : α) : a * b = b * a
  mul_zero (a : α) : a * Scalar.zero = Scalar.zero
  ofFloat_zero : Scalar.ofFloat (0 : Float) = (Scalar.zero : α)

namespace Exact
variable [Exact α]

theorem add_zero (a : α) : a + Scalar.zero = a := by rw [add_comm, zero_add]

theorem zero_mul (a : α) : Scalar.zero * a = (Scalar.zero : α) := by rw [mul_comm, mul_zero]

end Exact

/-! ## Sums -/

open TileOf (sumTo)

@[simp] theorem sumTo_zero (f : Nat → α) : sumTo 0 f = Scalar.zero := rfl

theorem sumTo_succ (n : Nat) (f : Nat → α) : sumTo (n + 1) f = sumTo n f + f n := by
  simp [sumTo, List.range_succ, List.foldl_append]

theorem sumTo_congr {n : Nat} {f g : Nat → α} (h : ∀ l, l < n → f l = g l) :
    sumTo n f = sumTo n g := by
  induction n with
  | zero => rfl
  | succ n ih =>
    rw [sumTo_succ, sumTo_succ, ih (fun l hl => h l (by omega)), h n (by omega)]

variable [Exact α]

theorem sumTo_add (a b : Nat) (f : Nat → α) :
    sumTo (a + b) f = sumTo a f + sumTo b (fun l => f (a + l)) := by
  induction b with
  | zero => simp [Exact.add_zero]
  | succ b ih => rw [← Nat.add_assoc, sumTo_succ, ih, sumTo_succ, Exact.add_assoc]

/-- A sum over `T * B` terms is the sum over `T` blocks of `B`. -/
theorem sumTo_blocks (T B : Nat) (f : Nat → α) :
    sumTo (T * B) f = sumTo T (fun s => sumTo B (fun l => f (s * B + l))) := by
  induction T with
  | zero => simp
  | succ T ih => rw [Nat.succ_mul, sumTo_add, ih, sumTo_succ]

theorem sumTo_zeros (n : Nat) (f : Nat → α) (h : ∀ l, l < n → f l = Scalar.zero) :
    sumTo n f = Scalar.zero := by
  induction n with
  | zero => rfl
  | succ n ih => rw [sumTo_succ, ih (fun l hl => h l (by omega)), h n (by omega), Exact.zero_add]

/-- Terms past `n` that are zero can be dropped. -/
theorem sumTo_trunc {n m : Nat} (f : Nat → α) (hnm : n ≤ m)
    (h : ∀ l, n ≤ l → l < m → f l = Scalar.zero) : sumTo m f = sumTo n f := by
  obtain ⟨k, rfl⟩ := Nat.exists_eq_add_of_le hnm
  rw [sumTo_add, sumTo_zeros k _ (fun l hl => h (n + l) (by omega) (by omega)), Exact.add_zero]

/-! ## Tiles -/

/-- Tile `t` is `r × c`, with entry `(i, j)` equal to `f i j`. -/
structure Rep (t : TileOf α) (r c : Nat) (f : Nat → Nat → α) : Prop where
  rows : t.rows = r
  cols : t.cols = c
  size : t.data.size = r * c
  get : ∀ i j, i < r → j < c → t.get i j = f i j

omit [Exact α] in
theorem rep_ofFn (r c : Nat) (f : Nat → Nat → α) : Rep (TileOf.ofFn r c f) r c f :=
  ⟨rfl, rfl, by simp [TileOf.ofFn], fun _ _ hi hj => TileOf.get_ofFn f hi hj⟩

omit [Exact α] in
theorem rep_loadFrom (m : MatOf α) (r0 c0 br bc : Nat) :
    Rep (Block.loadFrom m r0 c0 br bc) br bc (fun i j => m.read (r0 + i) (c0 + j)) :=
  rep_ofFn _ _ _

omit [Exact α] in
theorem Rep.bget {t : TileOf α} {r c : Nat} {f : Nat → Nat → α} (h : Rep t r c f) {i j : Nat}
    (hi : i < r) (hj : j < c) : t.bget i j = f i j := by
  unfold TileOf.bget
  have e1 : (if t.rows == 1 then 0 else i) = i := by
    rw [h.rows]; by_cases h1 : r = 1 <;> simp [h1] <;> omega
  have e2 : (if t.cols == 1 then 0 else j) = j := by
    rw [h.cols]; by_cases h1 : c = 1 <;> simp [h1] <;> omega
  rw [e1, e2, h.get i j hi hj]

omit [Exact α] in
/-- Broadcasting a `1 × c` row: every row reads row 0. -/
theorem Rep.bget_row {t : TileOf α} {c : Nat} {f : Nat → Nat → α} (h : Rep t 1 c f) {i j : Nat}
    (hj : j < c) : t.bget i j = f 0 j := by
  unfold TileOf.bget
  have e2 : (if t.cols == 1 then 0 else j) = j := by
    rw [h.cols]; by_cases h1 : c = 1 <;> simp [h1] <;> omega
  rw [e2, h.rows]; simp only [BEq.rfl, ite_true]; exact h.get 0 j (by omega) hj

omit [Exact α] in
theorem rep_zipWith {a b : TileOf α} {r c : Nat} {f g : Nat → Nat → α} (op : α → α → α)
    (ha : Rep a r c f) (hb : Rep b r c g) :
    ∃ t, TileOf.zipWith op a b = .ok t ∧ Rep t r c (fun i j => op (f i j) (g i j)) := by
  refine ⟨TileOf.ofFn r c fun i j => op (a.bget i j) (b.bget i j), ?_, ?_⟩
  · simp [TileOf.zipWith, TileOf.bdim, ha.rows, hb.rows, ha.cols, hb.cols]
  · have h := rep_ofFn r c fun i j => op (a.bget i j) (b.bget i j)
    exact ⟨h.rows, h.cols, h.size, fun i j hi hj => by rw [h.get i j hi hj, ha.bget hi hj, hb.bget hi hj]⟩

omit [Exact α] in
theorem rep_zipWith_row {a b : TileOf α} {r c : Nat} {f g : Nat → Nat → α} (op : α → α → α)
    (ha : Rep a r c f) (hb : Rep b 1 c g) :
    ∃ t, TileOf.zipWith op a b = .ok t ∧ Rep t r c (fun i j => op (f i j) (g 0 j)) := by
  refine ⟨TileOf.ofFn r c fun i j => op (a.bget i j) (b.bget i j), ?_, ?_⟩
  · have : TileOf.bdim r 1 = some r := by
      unfold TileOf.bdim; split <;> rename_i h1 <;> simp_all
    simp only [TileOf.zipWith, ha.rows, hb.rows, ha.cols, hb.cols, this]
    simp [TileOf.bdim]
  · have h := rep_ofFn r c fun i j => op (a.bget i j) (b.bget i j)
    exact ⟨h.rows, h.cols, h.size, fun i j hi hj => by
      rw [h.get i j hi hj, ha.bget hi hj, hb.bget_row hj]⟩

omit [Exact α] in
theorem rep_dotT {a b : TileOf α} {r c k : Nat} {f g : Nat → Nat → α}
    (ha : Rep a r k f) (hb : Rep b c k g) :
    ∃ t, TileOf.dotT a b = .ok t ∧
      Rep t r c (fun i j => sumTo k fun l => f i l * g j l) := by
  refine ⟨TileOf.ofFn r c fun i j => sumTo k fun l => a.get i l * b.get j l, ?_, ?_⟩
  · simp [TileOf.dotT, ha.cols, hb.cols, ha.rows, hb.rows]
  · have h := rep_ofFn r c fun i j => sumTo k fun l => a.get i l * b.get j l
    exact ⟨h.rows, h.cols, h.size, fun i j hi hj => by
      rw [h.get i j hi hj]
      exact sumTo_congr fun l hl => by rw [ha.get i l hi hl, hb.get j l hj hl]⟩

omit [Exact α] in
theorem rep_map {a : TileOf α} {r c : Nat} {f : Nat → Nat → α} (op : α → α) (ha : Rep a r c f) :
    Rep (TileOf.map op a) r c (fun i j => op (f i j)) := by
  refine ⟨ha.rows, ha.cols, by simp [TileOf.map, ha.size], fun i j hi hj => ?_⟩
  have hk : i * c + j < a.data.size := by rw [ha.size]; exact offset_lt hi hj
  have := ha.get i j hi hj
  simp only [TileOf.get, TileOf.map, ha.cols] at this ⊢
  rw [getElem!_pos _ _ (by simpa using hk), Array.getElem_map, ← getElem!_pos a.data _ hk, this]

end TileProof
