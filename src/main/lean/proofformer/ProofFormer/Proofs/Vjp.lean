import Mathlib.Analysis.Calculus.FDeriv.Mul
import Mathlib.Analysis.Calculus.Deriv.Inv
import Mathlib.Analysis.SpecialFunctions.ExpDeriv
import ProofFormer.Autodiff
import ProofFormer.Proofs.Real

/-!
# Each operation's backward map is the transpose of its derivative

The operations of `ProofFormer.Autodiff`, run on real numbers. For each one: if
its inputs depend differentiably on some parameters `e`, so does its output, and
for any gradient `g` of the output, `Σ_j g_j ∂y_j` equals the same sum over the
inputs with the gradients that the operation's VJP returns. The formulas here are
the ones that the operation records (`ProofFormer.Proofs.Autodiff` puts them
together), at any array type with real entries.

`linear`, `scores` and `mix` are one fact about matrix products
(`product_transpose`). ReLU needs its inputs to be off the kink at zero, where it
has no derivative.
-/

noncomputable section

namespace ProofFormer.AD

open ProofFormer ProofFormer.Buffer Finset

variable {A : Type} [Buffer A ℝ] [LawfulBuffer A]
variable {E : Type*} [NormedAddCommGroup E] [NormedSpace ℝ E]

theorem sumTo_eq (n : ℕ) (f : ℕ → ℝ) : sumTo n f = ∑ l ∈ range n, f l := by
  induction n with
  | zero => rw [sumTo_zero, range_zero, sum_empty]
  | succ n ih => rw [sumTo_succ, ih, sum_range_succ]

/-! ## Arrays that depend on parameters -/

/-- The derivative of entry `j` of `X`, an array that depends on `e : E`. -/
def dd (X : E → A) (e₀ : E) (j : ℕ) : E →L[ℝ] ℝ := fderiv ℝ (fun e => at! (X e) j) e₀

/-- `X` always has `m` entries, and each is differentiable at `e₀`. -/
structure Smooth (X : E → A) (e₀ : E) (m : ℕ) : Prop where
  size : ∀ e, size (X e) = m
  diff : ∀ j < m, DifferentiableAt ℝ (fun e => at! (X e) j) e₀

omit [LawfulBuffer A] in
theorem Smooth.has {X : E → A} {e₀ : E} {m : ℕ} (h : Smooth X e₀ m) {j : ℕ} (hj : j < m) :
    HasFDerivAt (fun e => at! (X e) j) (dd X e₀ j) e₀ := (h.diff j hj).hasFDerivAt

/-- A gradient `g` of an array with entries' derivatives `D`: `Σ_j g_j · D_j`. -/
def pair (m : ℕ) (g : A) (D : ℕ → E →L[ℝ] ℝ) : E →L[ℝ] ℝ := ∑ j ∈ range m, at! g j • D j

omit [LawfulBuffer A] in
theorem Smooth.of_has {Z : E → A} {e₀ : E} {m : ℕ} {D : ℕ → E →L[ℝ] ℝ} (hs : ∀ e, Buffer.size (Z e) = m)
    (h : ∀ j < m, HasFDerivAt (fun e => at! (Z e) j) (D j) e₀) :
    Smooth Z e₀ m ∧ ∀ g : A, pair m g (dd Z e₀) = pair m g D :=
  ⟨⟨hs, fun j hj => (h j hj).differentiableAt⟩, fun g =>
    sum_congr rfl fun j hj => by rw [dd, (h j (mem_range.mp hj)).fderiv]⟩

/-- A sum over a flat index is a sum over rows and columns. -/
theorem sum_flat {M : Type*} [AddCommMonoid M] (n m : ℕ) (f : ℕ → M) :
    ∑ j ∈ range (n * m), f j = ∑ r ∈ range n, ∑ c ∈ range m, f (r * m + c) := by
  induction n with
  | zero => simp
  | succ n ih => rw [Nat.succ_mul, sum_range_add, ih, sum_range_succ]

theorem flat_lt {n m r c : ℕ} (hr : r < n) (hc : c < m) : r * m + c < n * m := calc
  r * m + c < (r + 1) * m := by rw [Nat.succ_mul]; omega
  _ ≤ n * m := Nat.mul_le_mul_right m hr

/-- The same for a table. -/
theorem Smooth.of_table {f : E → ℕ → ℕ → ℝ} {e₀ : E} {n m : ℕ} {D : ℕ → ℕ → E →L[ℝ] ℝ}
    (h : ∀ r < n, ∀ c < m, HasFDerivAt (fun e => f e r c) (D r c) e₀) :
    Smooth (fun e => (tabulate n m (f e) : A)) e₀ (n * m) ∧ ∀ g : A,
      pair (n * m) g (dd (fun e => (tabulate n m (f e) : A)) e₀) =
        ∑ r ∈ range n, ∑ c ∈ range m, at! g (r * m + c) • D r c := by
  have key : ∀ r < n, ∀ c < m,
      HasFDerivAt (fun e => at! (tabulate n m (f e) : A) (r * m + c)) (D r c) e₀ := by
    intro r hr c hc
    simpa only [at_tabulate (A := A) _ hr hc] using h r hr c hc
  constructor
  · refine ⟨fun e => size_tabulate _ _ _, fun j hj => ?_⟩
    have hm : 0 < m := Nat.pos_of_ne_zero fun h0 => by subst h0; simp at hj
    have := key (j / m) ((Nat.div_lt_iff_lt_mul hm).mpr hj) (j % m) (Nat.mod_lt _ hm)
    rw [Nat.div_add_mod' j m] at this
    exact this.differentiableAt
  · intro g
    rw [pair, sum_flat]
    refine sum_congr rfl fun r hr => sum_congr rfl fun c hc => ?_
    rw [dd, (key r (mem_range.mp hr) c (mem_range.mp hc)).fderiv]

theorem pair_table (n m : ℕ) (f : ℕ → ℕ → ℝ) (D : ℕ → E →L[ℝ] ℝ) :
    pair (n * m) (tabulate n m f : A) D = ∑ r ∈ range n, ∑ c ∈ range m, f r c • D (r * m + c) := by
  rw [pair, sum_flat]
  refine sum_congr rfl fun r hr => sum_congr rfl fun c hc => ?_
  rw [at_tabulate _ (mem_range.mp hr) (mem_range.mp hc)]

/-! ## Each operation's VJP is the transpose of its derivative -/

section ops
variable {e₀ : E}

/-- A matrix product, of matrices read through index functions: `linear`, `scores`
and `mix` are three layouts of it. -/
theorem product_transpose {M : Type*} [AddCommMonoid M] [Module ℝ M] (n k m : ℕ) (g a b : ℕ → ℕ → ℝ)
    (da db : ℕ → ℕ → M) :
    ∑ r ∈ range n, ∑ c ∈ range m, g r c • ∑ l ∈ range k, (a r l • db l c + b l c • da r l) =
      (∑ r ∈ range n, ∑ l ∈ range k, (∑ c ∈ range m, g r c * b l c) • da r l) +
        ∑ l ∈ range k, ∑ c ∈ range m, (∑ r ∈ range n, a r l * g r c) • db l c := by
  simp only [smul_add, smul_sum, sum_add_distrib, smul_smul, sum_smul]
  rw [add_comm]
  congr 1
  · exact sum_congr rfl fun r _ => sum_comm
  · rw [sum_comm' (t' := range m) (s' := fun _ => range n) (by simp)]
    rw [sum_comm (s := range k)]
    refine sum_congr rfl fun c _ => ?_
    rw [sum_comm]
    exact sum_congr rfl fun l _ => sum_congr rfl fun r _ => by rw [mul_comm]

/-- `y = x Wᵀ`. -/
theorem linear_adjoint {n o i : ℕ} {W X : E → A} (hW : Smooth W e₀ (o * i)) (hX : Smooth X e₀ (n * i)) :
    Smooth (fun e => (tabulate n o fun r c => rowDot (W e) (X e) i c r : A)) e₀ (n * o) ∧ ∀ g : A,
      pair (n * o) g (dd (fun e => (tabulate n o fun r c => rowDot (W e) (X e) i c r : A)) e₀) =
        pair (o * i) (mm o n i (fun c r => at! g (r * o + c)) (fun r l => at! (X e₀) (r * i + l)) : A) (dd W e₀) +
        pair (n * i) (mm n o i (fun r c => at! g (r * o + c)) (fun c l => at! (W e₀) (c * i + l)) : A) (dd X e₀) := by
  have h := Smooth.of_table (A := A) (e₀ := e₀) (n := n) (m := o)
    (f := fun e r c => rowDot (W e) (X e) i c r)
    (D := fun r c => ∑ l ∈ range i, (at! (X e₀) (r * i + l) • dd W e₀ (c * i + l) +
      at! (W e₀) (c * i + l) • dd X e₀ (r * i + l)))
    (fun r hr c hc => by
      simp only [rowDot, sumTo_eq]
      refine HasFDerivAt.fun_sum fun l hl => ?_
      exact ((hW.has (flat_lt hc (mem_range.mp hl))).mul (hX.has (flat_lt hr (mem_range.mp hl)))).congr_fderiv
        (add_comm _ _))
  refine ⟨h.1, fun g => ?_⟩
  rw [h.2, product_transpose, mm, mm, pair_table, pair_table, add_comm]
  simp only [sumTo_eq]
  congr 1
  rw [sum_comm]
  exact sum_congr rfl fun c _ => sum_congr rfl fun l _ => by
    congr 1; exact sum_congr rfl fun r _ => mul_comm _ _

/-- `s = q kᵀ`. -/
theorem scores_adjoint {n m k : ℕ} {Q K : E → A} (hQ : Smooth Q e₀ (n * k)) (hK : Smooth K e₀ (m * k)) :
    Smooth (fun e => (tabulate n m fun r c => rowDot (Q e) (K e) k r c : A)) e₀ (n * m) ∧ ∀ g : A,
      pair (n * m) g (dd (fun e => (tabulate n m fun r c => rowDot (Q e) (K e) k r c : A)) e₀) =
        pair (n * k) (mm n m k (fun r c => at! g (r * m + c)) (fun c l => at! (K e₀) (c * k + l)) : A) (dd Q e₀) +
        pair (m * k) (mm m n k (fun c r => at! g (r * m + c)) (fun r l => at! (Q e₀) (r * k + l)) : A) (dd K e₀) := by
  have h := Smooth.of_table (A := A) (e₀ := e₀) (n := n) (m := m)
    (f := fun e r c => rowDot (Q e) (K e) k r c)
    (D := fun r c => ∑ l ∈ range k, (at! (Q e₀) (r * k + l) • dd K e₀ (c * k + l) +
      at! (K e₀) (c * k + l) • dd Q e₀ (r * k + l)))
    (fun r hr c hc => by
      simp only [rowDot, sumTo_eq]
      exact HasFDerivAt.fun_sum fun l hl =>
        (hQ.has (flat_lt hr (mem_range.mp hl))).mul (hK.has (flat_lt hc (mem_range.mp hl))))
  refine ⟨h.1, fun g => ?_⟩
  rw [h.2, product_transpose, mm, mm, pair_table, pair_table]
  simp only [sumTo_eq]
  congr 1
  rw [sum_comm]
  exact sum_congr rfl fun c _ => sum_congr rfl fun l _ => by
    congr 1; exact sum_congr rfl fun r _ => mul_comm _ _

/-- `y = a v`. -/
theorem mix_adjoint {n m d : ℕ} {W V : E → A} (hW : Smooth W e₀ (n * m)) (hV : Smooth V e₀ (m * d)) :
    Smooth (fun e => (mm n m d (fun r l => at! (W e) (r * m + l)) (fun l c => at! (V e) (l * d + c)) : A))
        e₀ (n * d) ∧ ∀ g : A,
      pair (n * d) g (dd (fun e =>
          (mm n m d (fun r l => at! (W e) (r * m + l)) (fun l c => at! (V e) (l * d + c)) : A)) e₀) =
        pair (n * m) (mm n d m (fun r c => at! g (r * d + c)) (fun c l => at! (V e₀) (l * d + c)) : A) (dd W e₀) +
        pair (m * d) (mm m n d (fun l r => at! (W e₀) (r * m + l)) (fun r c => at! g (r * d + c)) : A) (dd V e₀) := by
  have h := Smooth.of_table (A := A) (e₀ := e₀) (n := n) (m := d)
    (f := fun e r c => sumTo m fun l => at! (W e) (r * m + l) * at! (V e) (l * d + c))
    (D := fun r c => ∑ l ∈ range m, (at! (W e₀) (r * m + l) • dd V e₀ (l * d + c) +
      at! (V e₀) (l * d + c) • dd W e₀ (r * m + l)))
    (fun r hr c hc => by
      simp only [sumTo_eq]
      exact HasFDerivAt.fun_sum fun l hl =>
        (hW.has (flat_lt hr (mem_range.mp hl))).mul (hV.has (flat_lt (mem_range.mp hl) hc)))
  refine ⟨h.1, fun g => (h.2 g).trans ?_⟩
  rw [product_transpose, mm, mm, pair_table, pair_table]
  simp only [sumTo_eq]

/-- Entrywise sum. -/
theorem add_adjoint {m : ℕ} {X Y : E → A} (hX : Smooth X e₀ m) (hY : Smooth Y e₀ m) :
    Smooth (fun e => (zipWith (· + ·) (X e) (Y e) : A)) e₀ m ∧ ∀ g : A,
      pair m g (dd (fun e => (zipWith (· + ·) (X e) (Y e) : A)) e₀) =
        pair m g (dd X e₀) + pair m g (dd Y e₀) := by
  have h := Smooth.of_has (Z := fun e => (zipWith (· + ·) (X e) (Y e) : A)) (e₀ := e₀) (m := m)
    (D := fun j => dd X e₀ j + dd Y e₀ j) (fun e => (size_zipWith _ _ _).trans (hX.size e))
    (fun j hj => by
      have : (fun e => at! (zipWith (· + ·) (X e) (Y e) : A) j) = fun e => at! (X e) j + at! (Y e) j :=
        funext fun e => at_zipWith _ _ _ (by rw [hX.size]; exact hj)
      rw [this]
      exact (hX.has hj).add (hY.has hj))
  refine ⟨h.1, fun g => (h.2 g).trans ?_⟩
  simp only [pair, smul_add, sum_add_distrib]

/-- `y[r, c] = x[r, c] + b[c]`. -/
theorem addBias_adjoint {n o : ℕ} {X B : E → A} (hX : Smooth X e₀ (n * o)) (hB : Smooth B e₀ o) :
    Smooth (fun e => (tabulate n o fun r c => at! (X e) (r * o + c) + at! (B e) c : A)) e₀ (n * o) ∧ ∀ g : A,
      pair (n * o) g (dd (fun e => (tabulate n o fun r c => at! (X e) (r * o + c) + at! (B e) c : A)) e₀) =
        pair (n * o) g (dd X e₀) +
        pair o (ofFn o fun c => sumTo n fun r => at! g (r * o + c) : A) (dd B e₀) := by
  have h := Smooth.of_table (A := A) (e₀ := e₀) (n := n) (m := o)
    (f := fun e r c => at! (X e) (r * o + c) + at! (B e) c)
    (D := fun r c => dd X e₀ (r * o + c) + dd B e₀ c)
    (fun r hr c hc => (hX.has (flat_lt hr hc)).add (hB.has hc))
  refine ⟨h.1, fun g => (h.2 g).trans ?_⟩
  simp only [smul_add, sum_add_distrib]
  congr 1
  · rw [pair, sum_flat]
  · rw [pair, sum_comm]
    refine sum_congr rfl fun c hc => ?_
    rw [at_ofFn _ _ (mem_range.mp hc), sumTo_eq, sum_smul]

/-- ReLU, away from its kink. -/
theorem relu_adjoint {m : ℕ} {X : E → A} (hX : Smooth X e₀ m) (h0 : ∀ j < m, at! (X e₀) j ≠ 0) :
    Smooth (fun e => (map ProofFormer.relu (X e) : A)) e₀ m ∧ ∀ g : A, size g = m →
      pair m g (dd (fun e => (map ProofFormer.relu (X e) : A)) e₀) =
        pair m (zipWith (fun g v => if 0 < v then g else 0) g (X e₀) : A) (dd X e₀) := by
  have h := Smooth.of_has (Z := fun e => (map ProofFormer.relu (X e) : A)) (e₀ := e₀) (m := m)
    (D := fun j => if 0 < at! (X e₀) j then dd X e₀ j else 0)
    (fun e => (size_map _ _).trans (hX.size e))
    (fun j hj => by
      have : (fun e => at! (map ProofFormer.relu (X e) : A) j) = fun e => max (at! (X e) j) 0 :=
        funext fun e => at_map _ _ (by rw [hX.size]; exact hj)
      rw [this]
      have hc := (hX.has hj).continuousAt
      split
      · next hp =>
        refine (hX.has hj).congr_of_eventuallyEq ?_
        filter_upwards [hc.eventually (lt_mem_nhds hp)] with e he using max_eq_left he.le
      · next hp =>
        have hn : at! (X e₀) j < 0 := lt_of_le_of_ne (not_lt.mp hp) (h0 j hj)
        refine (hasFDerivAt_const (0 : ℝ) e₀).congr_of_eventuallyEq ?_
        filter_upwards [hc.eventually (gt_mem_nhds hn)] with e he using max_eq_right he.le)
  refine ⟨h.1, fun g hg => (h.2 g).trans ?_⟩
  refine sum_congr rfl fun j hj => ?_
  rw [at_zipWith _ _ _ (by rw [hg]; exact mem_range.mp hj)]
  by_cases hp : 0 < at! (X e₀) j <;> simp [hp]

/-- Softmax of `x / scale` in every row. -/
theorem softmaxRows_adjoint {n m : ℕ} (s : ℝ) {X : E → A} (hX : Smooth X e₀ (n * m)) :
    Smooth (fun e => Buf.softmaxRows n m s (X e)) e₀ (n * m) ∧ ∀ g : A,
      pair (n * m) g (dd (fun e => Buf.softmaxRows n m s (X e)) e₀) =
        pair (n * m) (
          let y := Buf.softmaxRows n m s (X e₀)
          let dots : A := tabulate n 1 fun r _ => sumTo m fun l => at! g (r * m + l) * at! y (r * m + l)
          tabulate n m fun r c => at! y (r * m + c) * (at! g (r * m + c) - at! dots (r * 1 + 0)) / s : A)
          (dd X e₀) := by
  -- entry `(r, c)` of the softmax
  let S : E → ℕ → ℝ := fun e r => ∑ l ∈ range m, Real.exp (at! (X e) (r * m + l) / s)
  let y : E → ℕ → ℕ → ℝ := fun e r c => Real.exp (at! (X e) (r * m + c) / s) / S e r
  have hval : ∀ e, Buf.softmaxRows n m s (X e) = (tabulate n m (y e) : A) := by
    intro e
    refine tabulate_congr fun r hr c hc => ?_
    have he : ∀ l < m, at! (map (fun x => Exp.exp (x / s)) (X e) : A) (r * m + l) =
        Real.exp (at! (X e) (r * m + l) / s) :=
      fun l hl => at_map _ _ (by rw [hX.size]; exact flat_lt hr hl)
    rw [he c hc, sumTo_eq]
    exact congrArg _ (sum_congr rfl fun l hl => he l (mem_range.mp hl))
  have hent : ∀ r < n, ∀ c < m, at! (Buf.softmaxRows n m s (X e₀)) (r * m + c) = y e₀ r c := by
    intro r hr c hc
    rw [hval, at_tabulate _ hr hc]
  simp only [funext hval]
  have h := Smooth.of_table (A := A) (e₀ := e₀) (n := n) (m := m) (f := y)
    (D := fun r c => (y e₀ r c / s) • (dd X e₀ (r * m + c) - ∑ l ∈ range m, y e₀ r l • dd X e₀ (r * m + l)))
    (fun r hr c hc => by
      have hS : S e₀ r ≠ 0 :=
        (sum_pos (fun l _ => Real.exp_pos _) ⟨c, mem_range.mpr hc⟩).ne'
      have hexp : ∀ l < m, HasFDerivAt (fun e => Real.exp (at! (X e) (r * m + l) / s))
          ((Real.exp (at! (X e₀) (r * m + l) / s) / s) • dd X e₀ (r * m + l)) e₀ := by
        intro l hl
        have := ((hX.has (flat_lt hr hl)).mul_const s⁻¹).exp
        simp only [← div_eq_mul_inv, smul_smul] at this
        exact this
      have hsum : HasFDerivAt (fun e => S e r)
          (∑ l ∈ range m, (Real.exp (at! (X e₀) (r * m + l) / s) / s) • dd X e₀ (r * m + l)) e₀ :=
        HasFDerivAt.fun_sum fun l hl => hexp l (mem_range.mp hl)
      have hinv := (hasDerivAt_inv hS).comp_hasFDerivAt e₀ hsum
      have hmul := (hexp c hc).mul hinv
      refine (hmul.congr_fderiv ?_)
      ext v
      simp only [y, _root_.add_apply, _root_.smul_apply, _root_.sub_apply,
        _root_.sum_apply, smul_eq_mul, Function.comp_apply, mul_sum, mul_sub]
      have : ∀ l, Real.exp (at! (X e₀) (r * m + c) / s) / S e₀ r / s *
          (Real.exp (at! (X e₀) (r * m + l) / s) / S e₀ r * (dd X e₀ (r * m + l)) v) =
          -(Real.exp (at! (X e₀) (r * m + c) / s) * (-(S e₀ r ^ 2)⁻¹ *
            (Real.exp (at! (X e₀) (r * m + l) / s) / s * (dd X e₀ (r * m + l)) v))) := by
        intro l; field_simp
      simp only [this, sum_neg_distrib]
      ring)
  refine ⟨h.1, fun g => (h.2 g).trans ?_⟩
  rw [pair_table]
  refine sum_congr rfl fun r hr => ?_
  have hr' := mem_range.mp hr
  have hd : sumTo m (fun l => at! g (r * m + l) * at! (Buf.softmaxRows n m s (X e₀)) (r * m + l)) =
      ∑ l ∈ range m, at! g (r * m + l) * y e₀ r l := by
    rw [sumTo_eq]
    exact sum_congr rfl fun l hl => by rw [hent r hr' l (mem_range.mp hl)]
  have hsw : ∑ c ∈ range m, (at! g (r * m + c) * (y e₀ r c / s)) •
        ∑ l ∈ range m, y e₀ r l • dd X e₀ (r * m + l) =
      ∑ c ∈ range m, (y e₀ r c * (∑ l ∈ range m, at! g (r * m + l) * y e₀ r l) / s) •
        dd X e₀ (r * m + c) := by
    rw [← sum_smul, smul_sum]
    refine sum_congr rfl fun c _ => ?_
    rw [smul_smul]
    congr 1
    simp only [div_eq_mul_inv, ← mul_assoc, ← sum_mul]
    ring
  simp only [smul_smul, smul_sub, sum_sub_distrib]
  rw [hsw, ← sum_sub_distrib]
  refine sum_congr rfl fun c hc => ?_
  rw [at_tabulate _ hr' Nat.one_pos, hd, hent r hr' c (mem_range.mp hc)]
  refine (sub_smul _ _ _).symm.trans (congrArg (· • _) ?_)
  ring

/-- The mean squared error. -/
theorem mse_adjoint {m : ℕ} {Y : E → A} (target : A) (hY : Smooth Y e₀ m) :
    Smooth (fun e => (ofFn 1 fun _ => meanSquare (Y e) target : A)) e₀ 1 ∧ ∀ g : A,
      pair 1 g (dd (fun e => (ofFn 1 fun _ => meanSquare (Y e) target : A)) e₀) =
        pair m (map (· * ((2 : ℕ) * at! g 0 / (size (Y e₀) : ℕ))) (zipWith (· - ·) (Y e₀) target) : A)
          (dd Y e₀) := by
  have h := Smooth.of_has (Z := fun e => (ofFn 1 fun _ => meanSquare (Y e) target : A)) (e₀ := e₀) (m := 1)
    (D := fun _ => ∑ i ∈ range m, (2 * (at! (Y e₀) i - at! target i) / m) • dd Y e₀ i)
    (fun e => size_ofFn _ _)
    (fun j hj => by
      have : (fun e => at! (ofFn 1 fun _ => meanSquare (Y e) target : A) j) =
          fun e => (∑ i ∈ range m, (at! (Y e) i - at! target i) * (at! (Y e) i - at! target i)) * (m : ℝ)⁻¹ :=
        funext fun e => by rw [at_ofFn _ _ hj, meanSquare, sumTo_eq, hY.size, div_eq_mul_inv]
      rw [this]
      have hs := (HasFDerivAt.fun_sum (u := range m) fun i hi =>
        ((hY.has (mem_range.mp hi)).sub_const (at! target i)).mul
          ((hY.has (mem_range.mp hi)).sub_const (at! target i))).mul_const (m : ℝ)⁻¹
      refine hs.congr_fderiv ?_
      rw [smul_sum]
      refine sum_congr rfl fun i _ => ?_
      rw [← add_smul, smul_smul]
      congr 1
      ring)
  refine ⟨h.1, fun g => (h.2 g).trans ?_⟩
  simp only [pair, sum_range_one, smul_sum, smul_smul]
  refine sum_congr rfl fun i hi => ?_
  have hi' : i < size (Y e₀) := by rw [hY.size]; exact mem_range.mp hi
  rw [at_map _ _ (by rw [size_zipWith]; exact hi'), at_zipWith _ _ _ hi', hY.size]
  congr 1
  push_cast
  ring

end ops

end ProofFormer.AD
