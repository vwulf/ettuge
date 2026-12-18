import Mathlib.LinearAlgebra.Matrix.Determinant.Basic
import Mathlib.LinearAlgebra.Matrix.Permutation
import AtenModelProofs.Loops

/-!
# `P·L·U = A`, for every matrix over every field

`luFactor` is the model's `getrf`: Gaussian elimination with partial pivoting,
written over any `Fieldish` scalar so that the same code runs on `Float` (and is
checked against LAPACK) and on `Rat` (where `Exact.lean` checks `P·L·U = A` on
fixed matrices). Here it runs over any field `K`, and the factorisation is
proved for every `m × n` matrix.

The only thing asked of the pivot comparison `absGt` is `PivotOK`: only a
nonzero value can win, and any nonzero value beats zero. `|a| > |b|` has both
properties, and the choice among nonzero candidates does not matter for
`P·L·U = A`.

The proof is the textbook invariant. After `k` steps the working matrix `S`
holds `L`'s first `k` columns below the diagonal, `U`'s first `k` rows on and
above it, and the Schur complement in the lower right; and the rows of `A`,
permuted by the pivots so far, are `L_k · U_k` plus that complement
(`recon`, `inv_step`).
-/

namespace AtenModel.Linalg.Proofs

open Finset

/-- The pivot comparison, for a field that is not one of the model's own scalars. -/
class PivotOrder (K : Type) where
  absGt : K → K → Bool

variable {K : Type} [Field K] [DecidableEq K] [PivotOrder K]

/-- The model's scalar interface, from a field. -/
instance (priority := low) fieldishOfField : Fieldish K where
  add := (· + ·)
  sub := (· - ·)
  mul := (· * ·)
  div := (· / ·)
  neg := (- ·)
  default := 0
  zero := 0
  one := 1
  absGt := PivotOrder.absGt
  isZero x := decide (x = 0)

@[simp] theorem f_zero : (Fieldish.zero : K) = 0 := rfl
@[simp] theorem f_one : (Fieldish.one : K) = 1 := rfl
@[simp] theorem f_isZero (x : K) : Fieldish.isZero x = decide (x = 0) := rfl

/-! ## The invariant -/

/-- `L`'s entry: below the diagonal from `S`, 1 on it. -/
def Lf (S : Mat K) (i t : Nat) : K := if t < i then S.get i t else if t = i then 1 else 0

/-- `U`'s entry: on and above the diagonal from `S`. -/
def Uf (S : Mat K) (t l : Nat) : K := if t ≤ l then S.get t l else 0

/-- The Schur complement after `k` steps: the lower-right block of `S`. -/
def Rf (S : Mat K) (k i l : Nat) : K := if k ≤ i ∧ k ≤ l then S.get i l else 0

/-- What `S` says the permuted `A` is, after `k` steps: `L_k · U_k` plus the complement. -/
def recon (S : Mat K) (k i l : Nat) : K := (∑ t ∈ range k, Lf S i t * Uf S t l) + Rf S k i l

/-- The state after `k` steps is sound for `A`. -/
structure Inv (A : Mat K) (m n k : Nat) (s : Mat K × Array Nat × Nat) : Prop where
  wf : WF s.1 m n
  size : s.2.1.size = k
  piv : ∀ t < k, s.2.1[t]! < m ∧ t ≤ s.2.1[t]!
  eq : ∀ i < m, ∀ l < n, recon s.1 k i l = A.get (pidx s.2.1 i) l

theorem swapIdx_lt {p j i m : Nat} (hp : p < m) (hj : j < m) (hi : i < m) : swapIdx p j i < m := by
  unfold swapIdx; split <;> [omega; split <;> omega]

theorem pidx_push (piv : Array Nat) (p c : Nat) :
    pidx (piv.push p) c = pidx piv (swapIdx p piv.size c) := by
  simp only [pidx, Array.size_push, List.range_succ, List.foldr_append, List.foldr_cons, List.foldr_nil]
  have h : (piv.push p)[piv.size]! = p := by simp
  rw [h]
  have : ∀ (L : List Nat) (c : Nat), (∀ j ∈ L, j < piv.size) →
      L.foldr (fun j c => swapIdx (piv.push p)[j]! j c) c = L.foldr (fun j c => swapIdx piv[j]! j c) c := by
    intro L
    induction L with
    | nil => intro c _; rfl
    | cons x xs ih =>
      intro c hL
      have hx : (piv.push p)[x]! = piv[x]! := by
        have := hL x (by simp)
        simp [Array.getElem!_eq_getD, Array.getD_eq_getD_getElem?, Array.getElem?_push, this, Nat.ne_of_lt this]
      simp only [List.foldr_cons, hx, ih c (fun j h => hL j (by simp [h]))]
  exact this _ _ (fun j h => List.mem_range.1 h)


/-- `recon` reads `S` only at `(i, t)` and `(t, l)` with `t ≤ k`, and at `(i, l)`. -/
theorem recon_congr {S S' : Mat K} {k i l : Nat}
    (hL : ∀ t ≤ k, t < i → S'.get i t = S.get i t) (hU : ∀ t ≤ k, t ≤ l → S'.get t l = S.get t l)
    (hR : S'.get i l = S.get i l) (k' : Nat) (hk' : k' ≤ k + 1) :
    recon S' k' i l = recon S k' i l := by
  unfold recon Rf
  congr 1
  · apply Finset.sum_congr rfl
    intro t ht
    simp only [Finset.mem_range] at ht
    unfold Lf Uf
    congr 1
    · split
      · exact hL t (by omega) (by assumption)
      · rfl
    · split
      · exact hU t (by omega) (by assumption)
      · rfl
  · rw [hR]

/-- The last term of `recon S (k+1)`, and the complement it replaces. -/
theorem recon_succ (S : Mat K) (k i l : Nat) :
    recon S (k + 1) i l = (∑ t ∈ range k, Lf S i t * Uf S t l) + (Lf S i k * Uf S k l + Rf S (k + 1) i l) := by
  unfold recon; rw [Finset.sum_range_succ, add_assoc]

/-- A zero pivot: the column below the diagonal is already zero, nothing moves,
and the step only records it. -/
theorem inv_step_zero {A : Mat K} {m n k : Nat} (h : PivotOK (α := K)) {s : Mat K × Array Nat × Nat}
    (hs : Inv A m n k s) (hkm : k < m) (hkn : k < n)
    (hz : Fieldish.isZero (s.1.get (pivot s.1 m k) k) = true) : Inv A m n (k + 1) (step m n s k) := by
  obtain ⟨hp, hcol⟩ := pivot_zero h s.1 m k hz
  have hcol' : ∀ i, k ≤ i → i < m → s.1.get i k = 0 := fun i h1 h2 => by simpa using hcol i h1 h2
  have hstep : step m n s k = (elim s.1 m n k, s.2.1.push (pivot s.1 m k), if s.2.2 == 0 then k + 1 else s.2.2) := by
    simp only [step, hz, ite_true]
  have hS : ∀ i < m, ∀ l < n, (elim s.1 m n k).get i l = s.1.get i l := by
    intro i hi l hl
    rw [get_elim s.1 hs.wf i l hi hl]
    split
    · rename_i hh; rw [hcol' i (by omega) hi]; simp
    · rfl
  rw [hstep]
  refine ⟨wf_elim hs.wf k, by simp [hs.size], ?_, ?_⟩
  · intro t ht
    by_cases htk : t < k
    · have := hs.piv t htk
      have e : (s.2.1.push (pivot s.1 m k))[t]! = s.2.1[t]! := by
        simp [Array.getElem!_eq_getD, Array.getD_eq_getD_getElem?, Array.getElem?_push, hs.size, Nat.ne_of_lt htk]
      simpa [e] using this
    · have htk' : t = k := by omega
      subst htk'
      have e : (s.2.1.push (pivot s.1 m t))[t]! = pivot s.1 m t := by
        simp only [Array.getElem!_eq_getD, Array.getD_eq_getD_getElem?, Array.getElem?_push, hs.size]
        simp
      rw [e, hp]; exact ⟨hkm, le_refl _⟩
  · intro i hi l hl
    simp only
    rw [pidx_push, hs.size, hp, swapIdx_self, ← hs.eq i hi l hl]
    rw [recon_congr (S := s.1) (k := k) (fun t ht _ => hS i hi t (by omega)) (fun t ht _ => hS t (by omega) l hl)
      (hS i hi l hl) (k + 1) le_rfl]
    rw [recon_succ]
    unfold recon
    congr 1
    unfold Lf Uf Rf
    by_cases hik : i < k
    · simp [show ¬ k < i by omega, show k ≠ i by omega, show ¬ k ≤ i by omega, show ¬ k + 1 ≤ i by omega]
    · by_cases hik' : i = k
      · subst hik'; simp
      · have hki : k < i := by omega
        rw [hcol' i (by omega) hi]
        by_cases hlk : l = k
        · subst hlk; simp [hki, hcol' i (by omega) hi]
        · simp [hki]; split <;> split <;> first | rfl | omega

theorem swapIdx_low {p k t : Nat} (hp : k ≤ p) (ht : t < k) : swapIdx p k t = t := by
  unfold swapIdx; split <;> [omega; split <;> omega]

theorem swapIdx_ge {p k i : Nat} (hp : k ≤ p) : k ≤ swapIdx p k i ↔ k ≤ i := by
  unfold swapIdx; split <;> [omega; split <;> omega]

/-- A nonzero pivot: swap it into place, scale the column below it, and update
the complement. -/
theorem inv_step_pivot {A : Mat K} {m n k : Nat} {s : Mat K × Array Nat × Nat}
    (hs : Inv A m n k s) (hkm : k < m) (hkn : k < n)
    (hz : Fieldish.isZero (s.1.get (pivot s.1 m k) k) = false) : Inv A m n (k + 1) (step m n s k) := by
  set S := s.1 with hSdef
  set p := pivot S m k with hpdef
  have hpb := pivot_bounds S hkm
  rw [← hpdef] at hpb
  set b := (if (p != k) = true then swapR S p k else S) with hbdef
  have hbw : WF b m n := wf_pivoted hs.wf hpb.2 hkm
  have hb : ∀ i l, b.get i l = S.get (swapIdx p k i) l := get_pivoted hs.wf hpb.2 hkm
  have hbkk : b.get k k ≠ 0 := by
    rw [hb]; unfold swapIdx; simp only [ite_true]; simpa using hz
  set r : K := Fieldish.one / b.get k k
  set c := scaleCol b m k r with hcdef
  have hcw : WF c m n := wf_scaleCol hbw k r
  have hc : ∀ i < m, ∀ l, c.get i l = if k < i ∧ l = k then b.get i l * r else b.get i l :=
    fun i hi l => get_scaleCol hbw hkn r i l hi
  set S' := elim c m n k with hS'def
  have hS' : ∀ i < m, ∀ l < n, S'.get i l = if k < i ∧ k < l then c.get i l - c.get i k * c.get k l else c.get i l :=
    fun i hi l hl => get_elim c hcw i l hi hl
  have hstep : step m n s k = (S', s.2.1.push p, s.2.2) := by
    simp only [step, ← hSdef, ← hpdef, hz, Bool.false_eq_true, if_false]; rfl
  rw [hstep]
  refine ⟨wf_elim hcw k, by simp [hs.size], ?_, ?_⟩
  · intro t ht
    by_cases htk : t < k
    · have := hs.piv t htk
      have e : (s.2.1.push p)[t]! = s.2.1[t]! := by
        simp [Array.getElem!_eq_getD, Array.getD_eq_getD_getElem?, Array.getElem?_push, hs.size, Nat.ne_of_lt htk]
      simpa [e] using this
    · have htk' : t = k := by omega
      subst htk'
      have e : (s.2.1.push p)[t]! = p := by
        simp only [Array.getElem!_eq_getD, Array.getD_eq_getD_getElem?, Array.getElem?_push, hs.size]
        simp
      rw [e]; exact ⟨hpb.2, hpb.1⟩
  · intro i hi l hl
    simp only
    have hσ : swapIdx p k i < m := swapIdx_lt hpb.2 hkm hi
    rw [pidx_push, hs.size, ← hs.eq _ hσ l hl]
    -- (1) the old reconstruction at the swapped row, read through `b`
    have h1 : recon S k (swapIdx p k i) l = (∑ t ∈ range k, Lf b i t * Uf b t l) + Rf b k i l := by
      unfold recon
      congr 1
      · apply Finset.sum_congr rfl
        intro t ht
        simp only [Finset.mem_range] at ht
        unfold Lf Uf
        rw [hb, hb, swapIdx_low hpb.1 ht]
        by_cases hik : i < k
        · rw [swapIdx_low hpb.1 hik]
        · have : k ≤ swapIdx p k i := (swapIdx_ge hpb.1).2 (by omega)
          simp [show t < swapIdx p k i by omega, show t < i by omega]
      · unfold Rf; rw [hb]; simp only [swapIdx_ge hpb.1]
    rw [h1, recon_succ]
    -- (2) the first `k` columns of `L` and rows of `U` are untouched
    congr 1
    · apply Finset.sum_congr rfl
      intro t ht
      simp only [Finset.mem_range] at ht
      unfold Lf Uf
      congr 1
      · split
        · rw [hS' i hi t (by omega), hc i hi t]; simp [show ¬ k < t by omega, show t ≠ k by omega]
        · rfl
      · split
        · rw [hS' t (by omega) l hl, hc t (by omega) l]; simp [show ¬ k < t by omega]
        · rfl
    -- (3) column `k` of `L`, row `k` of `U`, and the new complement
    · unfold Lf Uf Rf
      have hck : c.get k l = b.get k l := by rw [hc k hkm l]; simp
      have hSk : S'.get k l = b.get k l := by rw [hS' k hkm l hl]; simp [hck]
      by_cases hik : i < k
      · simp [show ¬ k < i by omega, show k ≠ i by omega, show ¬ k ≤ i by omega, show ¬ k + 1 ≤ i by omega]
      · by_cases hik' : i = k
        · subst hik'; simp [hSk]
        · have hki : k < i := by omega
          have hSik : S'.get i k = b.get i k * r := by
            rw [hS' i hi k hkn, hc i hi k]; simp [hki]
          simp only [hki, if_true, hSik, show k ≤ i by omega, true_and, show k + 1 ≤ i by omega]
          by_cases hlk : l = k
          · subst hlk
            simp [r, hSk, hbkk]
          · by_cases hkl : k < l
            · rw [if_pos (by omega), if_pos (by omega), if_pos (by omega), hS' i hi l hl, if_pos ⟨hki, hkl⟩,
                hc i hi l, hc i hi k, hck]
              simp [hki, hlk, hSk]
            · rw [if_neg (by omega), if_neg (by omega), if_neg (by omega)]; simp

theorem inv_step {A : Mat K} {m n k : Nat} (h : PivotOK (α := K)) {s : Mat K × Array Nat × Nat}
    (hs : Inv A m n k s) (hkm : k < m) (hkn : k < n) : Inv A m n (k + 1) (step m n s k) := by
  cases hz : Fieldish.isZero (s.1.get (pivot s.1 m k) k)
  · exact inv_step_pivot hs hkm hkn hz
  · exact inv_step_zero h hs hkm hkn hz

theorem steps_succ (A : Mat K) (m n k : Nat) : steps A m n (k + 1) = step m n (steps A m n k) k := by
  simp [steps, List.range'_1_concat, List.foldl_append]

/-- The invariant holds after every step of `luFactor`. -/
theorem inv_steps (h : PivotOK (α := K)) {A : Mat K} {m n : Nat} (hA : WF A m n) :
    ∀ k ≤ min m n, Inv A m n k (steps A m n k) := by
  intro k
  induction k with
  | zero =>
    intro _
    refine ⟨hA, rfl, fun t ht => absurd ht (Nat.not_lt_zero _), fun i _ l _ => ?_⟩
    simp [steps, recon, Rf, pidx]
  | succ k ih =>
    intro hk
    rw [steps_succ]
    exact inv_step h (ih (by omega)) (by omega) (by omega)

/-! ## From the invariant to `P·L·U = A` -/

/-- A model matrix as a Mathlib matrix. -/
def toM (a : Mat K) (m n : Nat) : Matrix (Fin m) (Fin n) K := Matrix.of fun i j => a.get i j

theorem get_build (m n : Nat) (f : Nat → Nat → K) {i j : Nat} (hi : i < m) (hj : j < n) :
    (Mat.build m n f).get i j = f i j := by
  simp [Mat.build, Mat.get, Array.getD_eq_getD_getElem?, hi, hj]

theorem foldl_sum (k : Nat) (f : Nat → K) :
    (List.range k).foldl (fun s l => s + f l) 0 = ∑ l ∈ range k, f l := by
  induction k with
  | zero => simp
  | succ k ih => rw [List.range_succ, List.foldl_append, ih, Finset.sum_range_succ]; rfl

/-- `Mat.mul` is the matrix product. -/
theorem toM_mul (a b : Mat K) (m k n : Nat) : toM (a.mul b m k n) m n = toM a m k * toM b k n := by
  ext i j
  simp only [toM, Mat.mul, Matrix.of_apply, Matrix.mul_apply]
  rw [get_build m n _ i.2 j.2]
  rw [show (List.range k).foldl (fun s l => s + a.get i l * b.get l j) Fieldish.zero =
    (List.range k).foldl (fun s l => s + a.get i l * b.get l j) 0 from rfl, foldl_sum]
  rw [Finset.sum_range (fun l => a.get i l * b.get l j)]

theorem swapIdx_swapIdx (p j i : Nat) : swapIdx p j (swapIdx p j i) = i := by
  unfold swapIdx; split <;> split <;> (try split) <;> (try split) <;> omega

theorem pidx_injective (piv : Array Nat) : Function.Injective (pidx piv) := by
  have : ∀ (L : List Nat), Function.Injective (fun c => L.foldr (fun j c => swapIdx piv[j]! j c) c) := by
    intro L
    induction L with
    | nil => exact fun a b h => h
    | cons x xs ih =>
      intro a b h
      simp only [List.foldr_cons] at h
      have := congrArg (swapIdx piv[x]! x) h
      rw [swapIdx_swapIdx, swapIdx_swapIdx] at this
      exact ih this
  exact this _

theorem pidx_lt {piv : Array Nat} {m : Nat} (hp : ∀ t < piv.size, piv[t]! < m ∧ t < m) {c : Nat} (hc : c < m) :
    pidx piv c < m := by
  have : ∀ (L : List Nat) (c : Nat), (∀ j ∈ L, piv[j]! < m ∧ j < m) → c < m →
      L.foldr (fun j c => swapIdx piv[j]! j c) c < m := by
    intro L
    induction L with
    | nil => intro c _ hc; exact hc
    | cons x xs ih =>
      intro c hL hc
      have hx := hL x (by simp)
      exact swapIdx_lt hx.1 hx.2 (ih c (fun j h => hL j (by simp [h])) hc)
  exact this _ c (fun j h => hp j (List.mem_range.1 h)) hc

/-- The pivots after the factorisation. -/
abbrev pivs (A : Mat K) (m n : Nat) : Array Nat := (steps A m n (min m n)).2.1

theorem pivs_ok (h : PivotOK (α := K)) {A : Mat K} {m n : Nat} (hA : WF A m n) :
    ∀ t < (pivs A m n).size, (pivs A m n)[t]! < m ∧ t < m := by
  have inv := inv_steps h hA (min m n) le_rfl
  intro t ht; rw [inv.size] at ht; have := inv.piv t ht
  exact ⟨this.1, Nat.lt_of_le_of_lt this.2 this.1⟩

/-- `linalg_lu`'s permutation: the row of `A` that row `c` of `L·U` holds. -/
theorem perm_getD (piv : Array Nat) {m : Nat} (hpiv : ∀ t < piv.size, piv[t]! < m ∧ t < m) {c : Nat} (hc : c < m) :
    ((swapRows piv ((List.range m).toArray.map fun i => #[i])).map (·.getD 0 0)).getD c 0 = pidx piv c := by
  rw [swapRows_eq]
  set idx : Array (Array Nat) := (List.range m).toArray.map fun i => #[i]
  have hidx : idx.size = m := by simp [idx]
  have hsw := getD_swapRowsF piv idx (fun j hj => by rw [hidx]; exact hpiv j hj) c
  have hsz : (swapRowsF piv idx).size = m := by
    have : ∀ (L : List Nat) (b : Array (Array Nat)),
        (L.foldl (fun b j => if piv[j]! != j then swapRow b piv[j]! j else b) b).size = b.size := by
      intro L; induction L with
      | nil => intro b; rfl
      | cons x xs ih => intro b; rw [List.foldl_cons, ih]; split <;> simp [size_swapRow]
    simpa [swapRowsF, hidx] using this (List.range piv.size) idx
  have hpc := pidx_lt hpiv hc
  have hc' : c < (swapRowsF piv idx).size := by rw [hsz]; exact hc
  rw [Array.getD_eq_getD_getElem?, Array.getElem?_map, Array.getElem?_eq_getElem hc']
  simp only [Option.map_some, Option.getD_some]
  have e : (swapRowsF piv idx)[c] = (swapRowsF piv idx).getD c default := by
    simp [Array.getD_eq_getD_getElem?, Array.getElem?_eq_getElem hc']
  rw [e, hsw]
  simp [idx, Array.getD_eq_getD_getElem?, hpc]

theorem luPLU_P (h : PivotOK (α := K)) {A : Mat K} {m n : Nat} (hA : WF A m n) (r c : Fin m) :
    toM (luPLU A m n).1 m m r c = if pidx (pivs A m n) c = r then 1 else 0 := by
  simp only [toM, Matrix.of_apply, luPLU, luFactor_eq]
  rw [get_build _ _ _ r.2 c.2, perm_getD _ (pivs_ok h hA) c.2]
  by_cases hh : pidx (pivs A m n) c = r <;> simp [hh]

theorem luPLU_L {A : Mat K} {m n : Nat} (i : Fin m) (t : Fin (min m n)) :
    toM (luPLU A m n).2.1 m (min m n) i t = Lf (steps A m n (min m n)).1 i t := by
  simp only [toM, Matrix.of_apply, luPLU, luFactor_eq]
  rw [get_build _ _ _ i.2 t.2]
  unfold Lf
  by_cases h1 : (i : Nat) = t
  · simp [h1]
  · simp [h1, Ne.symm h1]

theorem luPLU_U {A : Mat K} {m n : Nat} (t : Fin (min m n)) (l : Fin n) :
    toM (luPLU A m n).2.2 (min m n) n t l = Uf (steps A m n (min m n)).1 t l := by
  simp only [toM, Matrix.of_apply, luPLU, luFactor_eq]
  rw [get_build _ _ _ t.2 l.2]
  rfl

/-- **`P·L·U = A`**: the `P`, `L` and `U` that `linalg_lu` returns, from the
model's `getrf`, multiply back to `A` exactly, for every `m × n` matrix over any
field. -/
theorem luPLU_mul (h : PivotOK (α := K)) {A : Mat K} {m n : Nat} (hA : WF A m n) :
    let f := luPLU A m n
    toM f.1 m m * toM f.2.1 m (min m n) * toM f.2.2 (min m n) n = toM A m n := by
  intro f
  have inv := inv_steps h hA (min m n) le_rfl
  have hpiv := pivs_ok h hA
  -- `L·U` is the permuted `A`
  have hLU : ∀ (c : Fin m) (l : Fin n),
      (toM f.2.1 m (min m n) * toM f.2.2 (min m n) n) c l = A.get (pidx (pivs A m n) c) l := by
    intro c l
    rw [← inv.eq c c.2 l l.2, Matrix.mul_apply]
    unfold recon
    rw [show Rf (steps A m n (min m n)).1 (min m n) c l = 0 by unfold Rf; rw [if_neg (by omega)], add_zero,
      Finset.sum_range (fun t => Lf (steps A m n (min m n)).1 c t * Uf (steps A m n (min m n)).1 t l)]
    apply Finset.sum_congr rfl
    intro t _
    rw [luPLU_L, luPLU_U]
  -- `P` undoes the permutation
  ext r l
  rw [Matrix.mul_assoc, Matrix.mul_apply]
  let σ : Fin m → Fin m := fun c => ⟨pidx (pivs A m n) c, pidx_lt hpiv c.2⟩
  have hσ : Function.Injective σ := fun a b hab => Fin.ext (pidx_injective _ (congrArg Fin.val hab))
  obtain ⟨c0, hc0⟩ := (Finite.injective_iff_surjective.1 hσ) r
  have hc0' : pidx (pivs A m n) c0 = r := congrArg Fin.val hc0
  rw [Finset.sum_eq_single c0]
  · rw [luPLU_P h hA, if_pos hc0', one_mul, hLU, hc0']; rfl
  · intro c _ hne
    rw [luPLU_P h hA, if_neg, zero_mul]
    intro hh; exact hne (hσ (Fin.ext (hh.trans hc0'.symm)))
  · intro hh; exact absurd (Finset.mem_univ c0) hh

/-- `P·L·U = A` with `L` and `U` read straight from the factored matrix, for any
`k` equal to `min m n` (so that a square matrix's factors are square). -/
theorem plu_of (h : PivotOK (α := K)) {A : Mat K} {m n : Nat} (hA : WF A m n) (k : Nat) (hk : k = min m n) :
    toM (luPLU A m n).1 m m * Matrix.of (fun (i : Fin m) (t : Fin k) => Lf (steps A m n (min m n)).1 i t) *
      Matrix.of (fun (t : Fin k) (l : Fin n) => Uf (steps A m n (min m n)).1 t l) = toM A m n := by
  subst hk
  rw [← luPLU_mul h hA]
  congr 2
  · ext i t; exact (luPLU_L i t).symm
  · ext t l; exact (luPLU_U t l).symm

end AtenModel.Linalg.Proofs
