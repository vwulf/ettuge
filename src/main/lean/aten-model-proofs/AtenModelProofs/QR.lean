import AtenModelProofs.Chol

/-!
# Householder QR (`geqrf`, `orgqr`)

Over ℝ. Each `larfg` reflector `H = I − τ·v·vᵀ` is symmetric and orthogonal and
maps its column to `(…, β, 0, …, 0)` (`larfg_reflect`, `reflector_mul_self`).
`geqrf` keeps the invariant `H₀⋯Hₜ₋₁ · Tₜ = A`, where `Tₜ` is the working
array with the stored reflectors below the diagonal read as zeros
(`geqrf_inv`); and `orgqr` multiplies the reflectors out (`orgqr_eq`). So
`Q·R = A` with `Qᵀ·Q = I` and `R` upper triangular, in both modes
(`qr_complete`, `qr_reduced`).
-/

namespace AtenModel.Linalg.Proofs

open Finset Matrix

/-! ## One reflector on one column -/

/-- The reflector's vector: 1 at row `i`, `vs` below it, 0 above. -/
def rv (i : Nat) (vs : Array ℝ) (r : Nat) : ℝ :=
  if r = i then 1 else if i < r then vs.getD (r - i - 1) 0 else 0

theorem getElem!_eq_getD {vs : Array ℝ} {q : Nat} (hq : q < vs.size) : vs[q]! = vs.getD q 0 := by
  simp [hq]

/-- The model's left fold for `w = vᵀ·aⱼ` is the sum over all rows. -/
theorem reflect_w (a : Mat ℝ) {m i : Nat} (vs : Array ℝ) (hvs : vs.size = m - i - 1) (hi : i < m) (j : Nat) :
    (List.range vs.size).foldl (fun s r => s + vs[r]! * a.get (i + 1 + r) j) (a.get i j) =
      ∑ s ∈ range m, rv i vs s * a.get s j := by
  have hf : ∀ k, (List.range k).foldl (fun s r => s + vs[r]! * a.get (i + 1 + r) j) (a.get i j) =
      a.get i j + ∑ q ∈ range k, vs[q]! * a.get (i + 1 + q) j := by
    intro k; induction k with
    | zero => simp
    | succ k ih => rw [List.range_succ, List.foldl_append, ih, Finset.sum_range_succ]; simp; ring
  rw [hf, show m = (i + 1) + vs.size by omega, Finset.sum_range_add, Finset.sum_range_succ]
  have h0 : ∑ s ∈ range i, rv i vs s * a.get s j = 0 :=
    Finset.sum_eq_zero (fun s hs => by simp at hs; simp [rv, show s ≠ i by omega, show ¬ i < s by omega])
  rw [h0, zero_add]
  congr 1
  · simp [rv]
  apply Finset.sum_congr rfl; intro q hq; simp at hq
  simp only [rv]
  rw [if_neg (by omega), if_pos (by omega), getElem!_eq_getD hq]
  congr 2; omega

theorem get_reflectInner {m N i j : Nat} (hj : j < N) (tau w : ℝ) (vs : Array ℝ) (hvs : vs.size = m - i - 1)
    (hi : i < m) :
    ∀ (L : List Nat) (a : Mat ℝ), WF a m N → (∀ q ∈ L, q < vs.size) → L.Nodup → ∀ r c,
      (L.foldl (fun a q => a.set (i + 1 + q) j (a.get (i + 1 + q) j - tau * vs[q]! * w)) a).get r c =
        if c = j ∧ i < r ∧ r - i - 1 ∈ L then a.get r j - tau * vs[r - i - 1]! * w else a.get r c
  | [], _, _, _, _, _, _ => by simp
  | x :: xs, a, ha, hL, hN, r, c => by
    have hx := hL x (by simp)
    have hxs := (List.nodup_cons.1 hN).1
    rw [List.foldl_cons, get_reflectInner hj tau w vs hvs hi xs _ (wf_set ha _ _ _)
      (fun q h => hL q (by simp [h])) (List.nodup_cons.1 hN).2]
    have hxm : i + 1 + x < m := by omega
    rw [get_set a ha hxm hj, get_set a ha hxm hj]
    have key : (r - i - 1 ∈ x :: xs ∧ i < r) ↔ (r = i + 1 + x ∨ (i < r ∧ r - i - 1 ∈ xs)) := by
      simp only [List.mem_cons]; constructor
      · rintro ⟨h | h, h'⟩
        · left; omega
        · right; exact ⟨h', h⟩
      · rintro (h | ⟨h, h'⟩)
        · subst h; exact ⟨Or.inl (by omega), by omega⟩
        · exact ⟨Or.inr h', h⟩
    have hne : i < r ∧ r - i - 1 ∈ xs → r ≠ i + 1 + x := fun h e => hxs (by rw [show x = r - i - 1 by omega]; exact h.2)
    by_cases hc : c = j
    · subst hc
      by_cases h1 : i < r ∧ r - i - 1 ∈ xs
      · have := hne h1
        simp only [h1, this, and_self, true_and, if_true, false_and, if_false]
        rw [if_pos (by simp [h1.2])]
      · by_cases h2 : r = i + 1 + x
        · subst h2; simp [show i + 1 + x - i - 1 = x by omega, hxs]; intro h; omega
        · simp only [h1, h2, false_and, if_false, and_false, true_and]
          rw [if_neg]; intro h3; rcases (key.1 ⟨h3.2, h3.1⟩) with h4 | h4
          · exact h2 h4
          · exact h1 h4
    · simp [hc]

/-- **One reflector on one column**: column `j` becomes `H·aⱼ`, where
`H = I − τ·v·vᵀ`; every other column is unchanged. -/
theorem get_reflectCol {a : Mat ℝ} {m N i j : Nat} (ha : WF a m N) (hi : i < m) (hj : j < N) (tau : ℝ)
    (vs : Array ℝ) (hvs : vs.size = m - i - 1) {r c : Nat} (hr : r < m) :
    (reflectCol i tau vs a j).get r c =
      if c = j then a.get r j - tau * rv i vs r * ∑ s ∈ range m, rv i vs s * a.get s j else a.get r c := by
  unfold reflectCol
  simp only
  rw [reflect_w a vs hvs hi j]
  set w := ∑ s ∈ range m, rv i vs s * a.get s j
  rw [get_reflectInner hj tau w vs hvs hi _ _ (wf_set ha _ _ _) (fun q h => by simpa using h) List.nodup_range,
    get_set a ha hi hj, get_set a ha hi hj]
  by_cases hc : c = j
  · subst hc
    simp only [List.mem_range, true_and, and_true]
    by_cases hri : i < r
    · rw [if_pos ⟨hri, by omega⟩, if_neg (by omega)]
      simp [rv, show r ≠ i by omega, hri, getElem!_eq_getD (show r - i - 1 < vs.size by omega)]
    · rw [if_neg (by omega)]
      by_cases hr' : r = i
      · subst hr'; simp [rv]
      · simp [rv, hr', show ¬ i < r by omega]
  · simp [hc]

theorem wf_reflectCol {a : Mat ℝ} {m N : Nat} (ha : WF a m N) (i : Nat) (tau : ℝ) (vs : Array ℝ) (j : Nat) :
    WF (reflectCol i tau vs a j) m N := by
  unfold reflectCol
  exact wf_foldl _ (fun b x h => wf_set h _ _ _) _ _ (wf_set ha _ _ _)

/-- **A reflector on a set of columns**: each listed column `c` becomes `H·a_c`. -/
theorem get_applyReflector {m N i : Nat} (hi : i < m) (tau : ℝ) (vs : Array ℝ) (hvs : vs.size = m - i - 1) :
    ∀ (cs : List Nat) (a : Mat ℝ), WF a m N → (∀ c ∈ cs, c < N) → cs.Nodup → ∀ r c, r < m →
      (applyReflector a i tau vs cs).get r c =
        if c ∈ cs then a.get r c - tau * rv i vs r * ∑ s ∈ range m, rv i vs s * a.get s c else a.get r c
  | [], _, _, _, _, _, _, _ => by simp [applyReflector]
  | x :: xs, a, ha, hc, hN, r, c, hr => by
    have hx := hc x (by simp)
    have hxs := (List.nodup_cons.1 hN).1
    unfold applyReflector
    rw [List.foldl_cons]
    have hw := wf_reflectCol ha i tau vs x
    have := get_applyReflector hi tau vs hvs xs _ hw (fun c h => hc c (by simp [h])) (List.nodup_cons.1 hN).2 r c hr
    unfold applyReflector at this
    rw [this]
    -- columns other than `x` are untouched by the first step
    have hcol : ∀ s, s < m → c ≠ x → (reflectCol i tau vs a x).get s c = a.get s c := by
      intro s hs hcx; rw [get_reflectCol ha hi hx tau vs hvs hs, if_neg hcx]
    by_cases h1 : c ∈ xs
    · have hcx : c ≠ x := fun e => hxs (e ▸ h1)
      rw [if_pos h1, if_pos (by simp [h1]), hcol r hr hcx]
      congr 2
      apply Finset.sum_congr rfl; intro s hs; simp at hs; rw [hcol s hs hcx]
    · rw [if_neg h1, get_reflectCol ha hi hx tau vs hvs hr]
      by_cases h2 : c = x
      · subst h2; simp
      · rw [if_neg h2, if_neg (by simp [h1, h2])]

theorem wf_applyReflector {a : Mat ℝ} {m N : Nat} (ha : WF a m N) (i : Nat) (tau : ℝ) (vs : Array ℝ) (cs : List Nat) :
    WF (applyReflector a i tau vs cs) m N :=
  wf_foldl _ (fun b x h => wf_reflectCol h _ _ _ _) _ _ ha

/-- The reflector `I − τ·v·vᵀ` as a matrix. -/
noncomputable def Hm (m i : Nat) (tau : ℝ) (vs : Array ℝ) : Matrix (Fin m) (Fin m) ℝ :=
  1 - tau • Matrix.vecMulVec (fun r : Fin m => rv i vs r) (fun r : Fin m => rv i vs r)

/-- On all columns, a reflector multiplies by `H`. -/
theorem toM_applyReflector {a : Mat ℝ} {m N i : Nat} (ha : WF a m N) (hi : i < m) (tau : ℝ) (vs : Array ℝ)
    (hvs : vs.size = m - i - 1) :
    toM (applyReflector a i tau vs (List.range N)) m N = Hm m i tau vs * toM a m N := by
  ext r c
  simp only [toM, Matrix.of_apply]
  rw [get_applyReflector hi tau vs hvs _ a ha (fun c h => by simpa using h) List.nodup_range r c r.2,
    if_pos (by simpa using c.2)]
  simp only [Hm, Matrix.mul_apply, Matrix.sub_apply, Matrix.one_apply, Matrix.smul_apply, Matrix.vecMulVec_apply,
    smul_eq_mul, sub_mul, Finset.sum_sub_distrib, ite_mul, one_mul, zero_mul, Finset.sum_ite_eq, Finset.mem_univ,
    if_true, Matrix.of_apply]
  rw [Fin.sum_univ_eq_sum_range (fun s => tau * (rv i vs r * rv i vs s) * a.get s c) m, Finset.mul_sum]
  congr 1
  apply Finset.sum_congr rfl; intro s _; ring

/-! ## The reflector matrix -/

theorem Hm_transpose (m i : Nat) (tau : ℝ) (vs : Array ℝ) : (Hm m i tau vs)ᵀ = Hm m i tau vs := by
  simp [Hm, Matrix.transpose_sub, Matrix.transpose_smul, Matrix.transpose_vecMulVec]

/-- `H·H = 1` once `τ²·vᵀv = 2τ`. -/
theorem Hm_mul_self {m i : Nat} {tau : ℝ} {vs : Array ℝ}
    (h : tau * tau * ∑ s ∈ range m, rv i vs s ^ 2 = 2 * tau) : Hm m i tau vs * Hm m i tau vs = 1 := by
  ext a b
  have hs : ∑ c : Fin m, rv i vs a * rv i vs c * (rv i vs c * rv i vs b) =
      rv i vs a * rv i vs b * ∑ s ∈ range m, rv i vs s ^ 2 := by
    rw [Fin.sum_univ_eq_sum_range (fun c => rv i vs a * rv i vs c * (rv i vs c * rv i vs b)) m, Finset.mul_sum]
    apply Finset.sum_congr rfl; intro c _; ring
  simp only [Hm, Matrix.mul_apply, Matrix.sub_apply, Matrix.one_apply, Matrix.smul_apply,
    Matrix.vecMulVec_apply, smul_eq_mul]
  simp only [sub_mul, mul_sub, ite_mul, one_mul, zero_mul, mul_ite, mul_one, mul_zero, Finset.sum_sub_distrib,
    Finset.sum_ite_eq, Finset.sum_ite_eq', Finset.mem_univ, if_true]
  have hs' : ∑ c : Fin m, tau * (rv i vs a * rv i vs c) * (tau * (rv i vs c * rv i vs b)) =
      tau * tau * (rv i vs a * rv i vs b * ∑ s ∈ range m, rv i vs s ^ 2) := by
    rw [← hs, Finset.mul_sum]; apply Finset.sum_congr rfl; intro c _; ring
  rw [hs']
  have : tau * tau * (rv i vs a * rv i vs b * ∑ s ∈ range m, rv i vs s ^ 2) =
      rv i vs a * rv i vs b * (2 * tau) := by rw [← h]; ring
  rw [this]
  by_cases hab : a = b
  · subst hab; simp; ring
  · simp [hab, Ne.symm hab]; ring

/-! ## `larfg` -/

theorem rv_sum (f : Nat → ℝ) {m i : Nat} (vs : Array ℝ) (hvs : vs.size = m - i - 1) (hi : i < m) :
    ∑ s ∈ range m, rv i vs s * f s = f i + ∑ q ∈ range vs.size, vs.getD q 0 * f (i + 1 + q) := by
  rw [show m = (i + 1) + vs.size by omega, Finset.sum_range_add, Finset.sum_range_succ]
  have h0 : ∑ s ∈ range i, rv i vs s * f s = 0 :=
    Finset.sum_eq_zero (fun s hs => by simp at hs; simp [rv, show s ≠ i by omega, show ¬ i < s by omega])
  rw [h0, zero_add]
  congr 1
  · simp [rv]
  apply Finset.sum_congr rfl; intro q hq; simp at hq
  simp only [rv]
  rw [if_neg (by omega), if_pos (by omega)]
  congr 2; omega

theorem foldl_sq_list (l : List ℝ) (c : ℝ) :
    l.foldl (fun s v => s + v * v) c = c + ∑ q ∈ range l.length, l.getD q 0 ^ 2 := by
  induction l generalizing c with
  | nil => simp
  | cons x l ih => rw [List.foldl_cons, ih, List.length_cons, Finset.sum_range_succ']; simp; ring

theorem foldl_sq (xs : Array ℝ) :
    xs.foldl (fun s v => s + v * v) 0 = ∑ q ∈ range xs.size, xs.getD q 0 ^ 2 := by
  rw [← Array.foldl_toList, foldl_sq_list, zero_add, Array.length_toList]
  apply Finset.sum_congr rfl; intro q hq; simp at hq; simp [hq]

/-- The two facts about one `larfg` reflector: `τ²·vᵀv = 2τ` (so `H` is
orthogonal), and `H` sends the column `(…, α, xs)` to `(…, β, 0, …, 0)`. -/
theorem larfg_spec {alpha beta tau : ℝ} {xs vs : Array ℝ} {m i : Nat} (hxs : xs.size = m - i - 1) (hi : i < m)
    (hp : larfg alpha xs = (beta, tau, vs)) :
    vs.size = xs.size ∧ tau * tau * ∑ s ∈ range m, rv i vs s ^ 2 = 2 * tau ∧
      ∀ y : Nat → ℝ, y i = alpha → (∀ q < xs.size, y (i + 1 + q) = xs.getD q 0) → ∀ r < m,
        y r - tau * rv i vs r * ∑ s ∈ range m, rv i vs s * y s =
          if r < i then y r else if r = i then beta else 0 := by
  unfold larfg at hp
  simp only [r_sqrt, r_isZero, r_nonneg, r_zero, r_one, foldl_sq] at hp
  set S := ∑ q ∈ range xs.size, xs.getD q 0 ^ 2 with hSdef
  have hS0 : 0 ≤ S := Finset.sum_nonneg (fun q _ => sq_nonneg _)
  -- rows above `i`: `v` is zero there
  have habove : ∀ (vs : Array ℝ) (r : Nat), r < i → rv i vs r = 0 := by
    intro vs r hr; simp [rv, show r ≠ i by omega, show ¬ i < r by omega]
  by_cases hz : Real.sqrt S = 0
  · rw [if_pos (by simpa using hz)] at hp
    simp only [Prod.mk.injEq] at hp
    obtain ⟨rfl, rfl, rfl⟩ := hp
    have hS : S = 0 := by rwa [Real.sqrt_eq_zero hS0] at hz
    have hx : ∀ q < xs.size, xs.getD q 0 = 0 := by
      intro q hq
      have := (Finset.sum_eq_zero_iff_of_nonneg (fun q _ => sq_nonneg (xs.getD q 0))).1 hS q (by simpa using hq)
      exact pow_eq_zero_iff (n := 2) (by norm_num) |>.1 this
    refine ⟨rfl, by ring, ?_⟩
    intro y hyi hyx r hr
    simp only [zero_mul, sub_zero]
    split_ifs with h1 h2
    · rfl
    · subst h2; exact hyi
    · have := hyx (r - i - 1) (by omega); rw [show i + 1 + (r - i - 1) = r by omega] at this
      rw [this, hx _ (by omega)]
  · rw [if_neg (by simpa using hz)] at hp
    have hSpos : 0 < S := lt_of_le_of_ne hS0 (fun e => hz (by rw [← e, Real.sqrt_zero]))
    rw [Real.mul_self_sqrt hS0] at hp
    set h := Real.sqrt (alpha * alpha + S) with hh
    have hhpos : 0 < h := Real.sqrt_pos.2 (by nlinarith [mul_self_nonneg alpha])
    have hh2 : h * h = alpha * alpha + S := Real.mul_self_sqrt (by nlinarith [mul_self_nonneg alpha])
    set b := (if decide (0 ≤ alpha) = true then -h else h) with hb
    have hb2 : b * b = alpha * alpha + S := by rw [hb]; split_ifs <;> linarith [hh2]
    have hb0 : b ≠ 0 := by rw [hb]; split_ifs <;> linarith
    have hab : alpha - b ≠ 0 := by
      rw [hb]; split_ifs with hc
      · simp at hc; linarith
      · simp at hc; linarith
    simp only [Prod.mk.injEq] at hp
    obtain ⟨rfl, rfl, rfl⟩ := hp
    have hsz : (xs.map (· * (1 / (alpha - b)))).size = xs.size := Array.size_map ..
    have hget : ∀ q < xs.size, (xs.map (· * (1 / (alpha - b)))).getD q 0 = xs.getD q 0 * (1 / (alpha - b)) := by
      intro q hq; simp [hq]
    have hSb : S = b * b - alpha * alpha := by linarith
    refine ⟨hsz, ?_, ?_⟩
    · simp only [sq]
      rw [rv_sum (rv i (xs.map (· * (1 / (alpha - b))))) _ (by rw [hsz, hxs]) hi]
      simp only [rv, if_true, show ∀ q, i + 1 + q ≠ i from fun q => by omega,
        show ∀ q, i < i + 1 + q from fun q => by omega, if_false, show ∀ q, i + 1 + q - i - 1 = q from fun q => by omega]
      rw [hsz]
      have : ∑ q ∈ range xs.size, (xs.map (· * (1 / (alpha - b)))).getD q 0 *
          (xs.map (· * (1 / (alpha - b)))).getD q 0 = S * (1 / (alpha - b)) ^ 2 := by
        rw [hSdef, Finset.sum_mul]; apply Finset.sum_congr rfl; intro q hq; simp at hq; rw [hget q hq]; ring
      rw [this, hSb]
      field_simp
      ring
    · intro y hyi hyx r hr
      rw [rv_sum y _ (by rw [hsz, hxs]) hi, hsz]
      have hw : y i + ∑ q ∈ range xs.size, (xs.map (· * (1 / (alpha - b)))).getD q 0 * y (i + 1 + q) = -b := by
        have : ∑ q ∈ range xs.size, (xs.map (· * (1 / (alpha - b)))).getD q 0 * y (i + 1 + q) =
            S * (1 / (alpha - b)) := by
          rw [hSdef, Finset.sum_mul]; apply Finset.sum_congr rfl; intro q hq; simp at hq
          rw [hget q hq, hyx q hq]; ring
        rw [this, hyi, hSb]; field_simp; ring
      rw [hw]
      split_ifs with h1 h2
      · rw [habove _ r h1]; ring
      · subst h2; simp [rv, hyi]; field_simp; ring
      · have hq : r - i - 1 < xs.size := by omega
        have := hyx (r - i - 1) hq; rw [show i + 1 + (r - i - 1) = r by omega] at this
        simp only [rv, if_neg h2, if_pos (show i < r by omega)]
        rw [hget _ hq, this]; field_simp; ring

/-! ## `geqrf` -/

theorem Hm_mul_of {m N i : Nat} (tau : ℝ) (vs : Array ℝ) (F : Nat → Nat → ℝ) (r : Fin m) (c : Fin N) :
    (Hm m i tau vs * Matrix.of (fun (r : Fin m) (c : Fin N) => F r c)) r c =
      F r c - tau * rv i vs r * ∑ s ∈ range m, rv i vs s * F s c := by
  simp only [Hm, Matrix.mul_apply, Matrix.sub_apply, Matrix.one_apply, Matrix.smul_apply, Matrix.vecMulVec_apply,
    smul_eq_mul, sub_mul, Finset.sum_sub_distrib, ite_mul, one_mul, zero_mul, Finset.sum_ite_eq, Finset.mem_univ,
    if_true, Matrix.of_apply]
  rw [Fin.sum_univ_eq_sum_range (fun s => tau * (rv i vs r * rv i vs s) * F s c) m, Finset.mul_sum]
  congr 1
  apply Finset.sum_congr rfl; intro s _; ring

/-- The working array after `t` columns, with the stored reflectors read as zeros. -/
noncomputable def Tf (a : Mat ℝ) (t r c : Nat) : ℝ := if c < t ∧ c < r then 0 else a.get r c

noncomputable def Tpart (a : Mat ℝ) (m n t : Nat) : Matrix (Fin m) (Fin n) ℝ := Matrix.of fun r c => Tf a t r c

/-- `H₀·H₁·…·Hₖ₋₁` for the stored reflectors. -/
noncomputable def Hprod (hs : Array (ℝ × Array ℝ)) (m : Nat) : Matrix (Fin m) (Fin m) ℝ :=
  ((List.range hs.size).map fun i => Hm m i hs[i]!.1 hs[i]!.2).prod

/-- Each stored reflector has the right length and satisfies `τ²·vᵀv = 2τ`. -/
def RGood (hs : Array (ℝ × Array ℝ)) (m : Nat) : Prop :=
  ∀ i < hs.size, i < m ∧ hs[i]!.2.size = m - i - 1 ∧
    hs[i]!.1 * hs[i]!.1 * ∑ s ∈ range m, rv i hs[i]!.2 s ^ 2 = 2 * hs[i]!.1

theorem push_get_lt (hs : Array (ℝ × Array ℝ)) (x : ℝ × Array ℝ) {i : Nat} (hi : i < hs.size) :
    (hs.push x)[i]! = hs[i]! := by
  simp [hi, Array.getElem_push_lt, show i < hs.size + 1 by omega]

theorem push_get_size (hs : Array (ℝ × Array ℝ)) (x : ℝ × Array ℝ) : (hs.push x)[hs.size]! = x := by
  simp

theorem Hprod_push (hs : Array (ℝ × Array ℝ)) (x : ℝ × Array ℝ) (m : Nat) :
    Hprod (hs.push x) m = Hprod hs m * Hm m hs.size x.1 x.2 := by
  unfold Hprod
  rw [Array.size_push, List.range_succ, List.map_append, List.prod_append]
  simp only [List.map_cons, List.map_nil, List.prod_cons, List.prod_nil, mul_one, push_get_size]
  congr 2
  apply List.map_congr_left; intro i hi; simp at hi; rw [push_get_lt _ _ hi]

structure GInv (A : Mat ℝ) (m n t : Nat) (p : Mat ℝ × Array (ℝ × Array ℝ)) : Prop where
  wf : WF p.1 m n
  size : p.2.size = t
  good : RGood p.2 m
  eq : Hprod p.2 m * Tpart p.1 m n t = toM A m n

theorem get_foldl_setcol {m N i j : Nat} (g : Nat → ℝ) (hj : j < N) :
    ∀ (L : List Nat) (a : Mat ℝ), WF a m N → (∀ q ∈ L, i + 1 + q < m) → ∀ r c, ¬ (c = j ∧ i < r) →
      (L.foldl (fun a q => a.set (i + 1 + q) j (g q)) a).get r c = a.get r c
  | [], _, _, _, _, _, _ => rfl
  | x :: xs, a, ha, hL, r, c, hrc => by
    rw [List.foldl_cons, get_foldl_setcol g hj xs _ (wf_set ha _ _ _) (fun q h => hL q (by simp [h])) r c hrc,
      get_set a ha (hL x (by simp)) hj, if_neg]
    rintro ⟨h1, h2⟩; exact hrc ⟨h2, by omega⟩

theorem geqrfStep_inv {A : Mat ℝ} {m n t : Nat} (htm : t < m) (htn : t < n) (a : Mat ℝ)
    (hs : Array (ℝ × Array ℝ)) (h : GInv A m n t (a, hs)) : GInv A m n (t + 1) (geqrfStep m n (a, hs) t) := by
  obtain ⟨hwf, hsz, hgood, heq⟩ := h
  simp only at hwf hsz hgood heq
  simp only [geqrfStep]
  generalize hxs : (List.range (m - t - 1)).toArray.map (fun r => a.get (t + 1 + r) t) = xs
  have hxsz : xs.size = m - t - 1 := by rw [← hxs]; simp
  have hxget : ∀ q < xs.size, xs.getD q 0 = a.get (t + 1 + q) t := by
    intro q hq; rw [hxsz] at hq; rw [← hxs]; simp [hq]
  rcases hp : larfg (a.get t t) xs with ⟨beta, tau, vs⟩
  obtain ⟨hvs, horth, hmap⟩ := larfg_spec hxsz htm hp
  have hvs' : vs.size = m - t - 1 := hvs.trans hxsz
  simp only
  have ha1 := wf_set hwf t t beta
  have ha2 := wf_foldl (m := m) (n := n) (fun a r => a.set (t + 1 + r) t vs[r]!) (fun b x h => wf_set h _ _ _)
    (List.range vs.size) _ ha1
  have hin : ∀ q ∈ List.range vs.size, t + 1 + q < m := by intro q hq; simp at hq; omega
  have g2 := get_foldl_setcol (m := m) (i := t) (fun r => vs[r]!) htn (List.range vs.size) _ ha1 hin
  have g1 := get_set a hwf htm htn beta
  generalize (List.range vs.size).foldl (fun a r => a.set (t + 1 + r) t vs[r]!) (a.set t t beta) = a2 at ha2 g2
  have hcs : ∀ c ∈ List.range' (t + 1) (n - (t + 1)), c < n := by intro c hc; simp at hc; omega
  have g3 := get_applyReflector htm tau vs hvs' _ a2 ha2 hcs List.nodup_range'
  refine ⟨wf_applyReflector ha2 _ _ _ _, by simp [hsz], ?_, ?_⟩
  · intro i hi
    simp only [Array.size_push] at hi
    by_cases hit : i < hs.size
    · rw [push_get_lt _ _ hit]; exact hgood i hit
    · have : i = hs.size := by omega
      subst this; rw [push_get_size]
      refine ⟨by omega, by simpa [hsz] using hvs', ?_⟩
      simpa [hsz] using horth
  · simp only
    rw [Hprod_push, hsz, Matrix.mul_assoc, ← heq]
    congr 1
    have key : Tpart (applyReflector a2 t tau vs (List.range' (t + 1) (n - (t + 1)))) m n (t + 1) =
        Hm m t tau vs * Tpart a m n t := by
      ext r c
      rw [Tpart, Tpart, Hm_mul_of]
      simp only [Matrix.of_apply, Tf]
      have hr := r.2; have hc := c.2
      rw [g3 r c r.2]
      rcases lt_trichotomy c.1 t with hct | hct | hct
      · have hz : ∑ s ∈ range m, rv t vs s * (if (c : Nat) < t ∧ (c : Nat) < s then 0 else a.get s c) = 0 := by
          apply Finset.sum_eq_zero; intro s _
          by_cases hs : s < t
          · simp [rv, show s ≠ t by omega, show ¬ t < s by omega]
          · rw [if_pos ⟨hct, by omega⟩, mul_zero]
        have hm : (c : Nat) ∉ List.range' (t + 1) (n - (t + 1)) := by simp; omega
        rw [hz, mul_zero, sub_zero, if_neg hm, g2 r c (by omega), g1,
          if_neg (show ¬((r : Nat) = t ∧ (c : Nat) = t) by omega)]
        by_cases hcr : (c : Nat) < r
        · simp [hcr, hct, show (c : Nat) < t + 1 by omega]
        · simp [hcr]
      · have hs : ∀ s, (if (c : Nat) < t ∧ (c : Nat) < s then 0 else a.get s c) = a.get s t := by
          intro s; rw [if_neg (by omega), hct]
        simp only [hs]
        have hy := hmap (fun s => a.get s t) rfl (fun q hq => (hxget q hq).symm) r r.2
        beta_reduce at hy
        rw [hy]
        have hm : (c : Nat) ∉ List.range' (t + 1) (n - (t + 1)) := by simp; omega
        rw [if_neg hm]
        rcases lt_trichotomy r.1 t with hrt | hrt | hrt
        · rw [g2 r c (by omega), g1]
          simp [hct, hrt, show (r : Nat) ≠ t by omega, show ¬ t < (r : Nat) by omega]
        · rw [g2 r c (by omega), g1]
          simp [hct, hrt]
        · simp [hct, hrt, show (r : Nat) ≠ t by omega, show ¬ (r : Nat) < t by omega]
      · have hs : ∀ s, (if (c : Nat) < t ∧ (c : Nat) < s then 0 else a.get s c) = a2.get s c := by
          intro s; rw [if_neg (by omega), g2 s c (by omega), g1, if_neg (by omega)]
        simp only [hs]
        rw [if_neg (show ¬((c : Nat) < t + 1 ∧ (c : Nat) < r) by omega),
          if_pos (show (c : Nat) ∈ List.range' (t + 1) (n - (t + 1)) by simp; omega)]
    rw [key, ← Matrix.mul_assoc, Hm_mul_self horth, Matrix.one_mul]

theorem geqrf_inv {A : Mat ℝ} {m n : Nat} (hA : WF A m n) :
    ∀ t ≤ min m n, GInv A m n t ((List.range t).foldl (geqrfStep m n) (A, #[]))
  | 0, _ => by
    refine ⟨hA, rfl, fun i hi => by simp at hi, ?_⟩
    simp only [List.range_zero, List.foldl_nil]
    rw [show Hprod #[] m = 1 by simp [Hprod], Matrix.one_mul]
    ext r c; simp [Tpart, Tf, toM]
  | t + 1, ht => by
    rw [List.range_succ, List.foldl_append, List.foldl_cons, List.foldl_nil]
    have := geqrf_inv hA t (by omega)
    generalize (List.range t).foldl (geqrfStep m n) (A, #[]) = p at this ⊢
    obtain ⟨a, hs⟩ := p
    exact geqrfStep_inv (by omega) (by omega) a hs this

/-! ## `orgqr` and the theorems -/

theorem orgqr_fold {hs : Array (ℝ × Array ℝ)} {m cols : Nat} (hg : RGood hs m) :
    ∀ (L : List Nat) (q : Mat ℝ), WF q m cols → (∀ i ∈ L, i < hs.size) →
      toM (L.foldl (fun q i => applyReflector q i hs[i]!.1 hs[i]!.2 (List.range cols)) q) m cols =
        (L.reverse.map fun i => Hm m i hs[i]!.1 hs[i]!.2).prod * toM q m cols
  | [], _, _, _ => by simp
  | x :: xs, q, hq, hL => by
    have hx := hg x (hL x (by simp))
    rw [List.foldl_cons, orgqr_fold hg xs _ (wf_applyReflector hq _ _ _ _) (fun i h => hL i (by simp [h])),
      toM_applyReflector hq hx.1 _ _ hx.2.1]
    simp [List.prod_append, Matrix.mul_assoc]

theorem orgqr_eq {hs : Array (ℝ × Array ℝ)} {m cols : Nat} (hg : RGood hs m) :
    toM (orgqr hs m cols) m cols =
      Hprod hs m * toM (Mat.build m cols fun i j => if i = j then (1 : ℝ) else 0) m cols := by
  unfold orgqr
  rw [orgqr_fold hg _ _ (r_wf_build _ _ _) (fun i h => by simpa using h), List.reverse_reverse]
  simp [Hprod]

theorem prod_orth {m : Nat} : ∀ L : List (Matrix (Fin m) (Fin m) ℝ), (∀ M ∈ L, Mᵀ * M = 1) → L.prodᵀ * L.prod = 1
  | [], _ => by simp
  | M :: L, h => by
    rw [List.prod_cons, Matrix.transpose_mul, Matrix.mul_assoc, ← Matrix.mul_assoc Mᵀ, h M (by simp),
      Matrix.one_mul, prod_orth L (fun N hN => h N (by simp [hN]))]

theorem Hprod_orth {hs : Array (ℝ × Array ℝ)} {m : Nat} (hg : RGood hs m) : (Hprod hs m)ᵀ * Hprod hs m = 1 := by
  apply prod_orth
  intro M hM; simp at hM; obtain ⟨i, hi, rfl⟩ := hM
  rw [Hm_transpose]; exact Hm_mul_self (hg i hi).2.2

theorem geqrf_final {A : Mat ℝ} {m n : Nat} (hA : WF A m n) :
    Hprod (geqrf A m n).2 m * toM (Mat.build m n fun i j => if i ≤ j then (geqrf A m n).1.get i j else 0) m n =
      toM A m n ∧ RGood (geqrf A m n).2 m := by
  have h := geqrf_inv hA (min m n) le_rfl
  unfold geqrf
  refine ⟨?_, h.good⟩
  rw [← h.eq]; congr 1
  ext r c; simp only [toM, Tpart, Tf, Matrix.of_apply, r_get_build _ _ _ r.2 c.2]
  have := r.2; have := c.2
  by_cases hcr : (c : Nat) < r
  · rw [if_neg (by omega), if_pos ⟨by omega, hcr⟩]
  · rw [if_pos (by omega), if_neg (by omega)]

/-- **Complete QR** (`mode="complete"`): `Q·R = A` and `Qᵀ·Q = I`, with `Q` the
`m×m` product of the reflectors and `R` the upper triangle of `geqrf`. -/
theorem qr_complete {A : Mat ℝ} {m n : Nat} (hA : WF A m n) :
    toM (orgqr (geqrf A m n).2 m m) m m *
        toM (Mat.build m n fun i j => if i ≤ j then (geqrf A m n).1.get i j else 0) m n = toM A m n ∧
      (toM (orgqr (geqrf A m n).2 m m) m m)ᵀ * toM (orgqr (geqrf A m n).2 m m) m m = 1 := by
  obtain ⟨heq, hg⟩ := geqrf_final hA
  have hI : toM (Mat.build m m fun i j => if i = j then (1 : ℝ) else 0) m m = 1 := by
    ext r c; simp [toM, r_get_build _ _ _ r.2 c.2, Matrix.one_apply, Fin.ext_iff]
  rw [orgqr_eq hg, hI, Matrix.mul_one]
  exact ⟨heq, Hprod_orth hg⟩

/-- **Reduced QR** (`mode="reduced"`): with `k = min m n`, `Q` is `m×k` with
orthonormal columns, `R` is `k×n` upper triangular, and `Q·R = A`. -/
theorem qr_reduced {A : Mat ℝ} {m n : Nat} (hA : WF A m n) :
    toM (orgqr (geqrf A m n).2 m (min m n)) m (min m n) *
        toM (Mat.build (min m n) n fun i j => if i ≤ j then (geqrf A m n).1.get i j else 0) (min m n) n =
          toM A m n ∧
      (toM (orgqr (geqrf A m n).2 m (min m n)) m (min m n))ᵀ * toM (orgqr (geqrf A m n).2 m (min m n)) m (min m n)
        = 1 := by
  obtain ⟨heq, hg⟩ := geqrf_final hA
  rw [orgqr_eq hg]
  set E := toM (Mat.build m (min m n) fun i j => if i = j then (1 : ℝ) else 0) m (min m n)
  constructor
  · rw [Matrix.mul_assoc, ← heq]; congr 1
    ext r c
    simp only [E, toM, Matrix.mul_apply, Matrix.of_apply, r_get_build _ _ _ r.2 c.2]
    have hr := r.2; have hc := c.2
    rw [Fin.sum_univ_eq_sum_range (fun s => (Mat.build m (min m n) fun i j => if i = j then (1 : ℝ) else 0).get r s *
      (Mat.build (min m n) n fun i j => if i ≤ j then (geqrf A m n).1.get i j else 0).get s c) (min m n)]
    rw [Finset.sum_congr rfl (g := fun s => if (r : Nat) = s then
        (if s ≤ (c : Nat) then (geqrf A m n).1.get s c else 0) else 0)]
    · rw [Finset.sum_ite_eq]
      by_cases hk : (r : Nat) < min m n
      · simp [hk]
      · rw [if_neg (by simpa using hk), if_neg (by omega)]
    · intro s hs; simp at hs
      rw [r_get_build _ _ _ r.2 (by omega), r_get_build _ _ _ (lt_min hs.1 hs.2) c.2]
      split_ifs <;> simp
  · rw [Matrix.transpose_mul, Matrix.mul_assoc, ← Matrix.mul_assoc (Hprod _ m)ᵀ, Hprod_orth hg, Matrix.one_mul]
    ext a b
    simp only [E, toM, Matrix.mul_apply, Matrix.transpose_apply, Matrix.of_apply, Matrix.one_apply]
    have ha := a.2; have hb := b.2
    rw [Finset.sum_eq_single ⟨a, by omega⟩]
    · rw [r_get_build _ _ _ (by simp; omega) a.2, r_get_build _ _ _ (by simp; omega) b.2]
      simp [Fin.ext_iff]
    · intro s _ hs
      rw [r_get_build _ _ _ s.2 a.2, if_neg (fun e => hs (Fin.ext e)), zero_mul]
    · simp

end AtenModel.Linalg.Proofs
