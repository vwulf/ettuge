import Mathlib.Analysis.SpecialFunctions.Sqrt
import Mathlib.Analysis.SpecialFunctions.Log.Deriv
import LMProof.Model
import ProofFormer.Proofs.Autodiff

/-!
# Each of the decoder's backward maps is the transpose of its derivative

The operations of `LMProof.Kernels` and their vector–Jacobian products of
`LMProof.Model`, run on real numbers. For each one: if its inputs depend
differentiably on some parameters `e`, so does its output, and for any gradient `g`
of the output, `Σ_j g_j ∂y_j` equals the same sum over the inputs with the gradients
that the VJP returns (`pair` and `dd` are in `ProofFormer.Proofs.Vjp`).

The backward maps add into arrays in place, `out[j] += v`. Nothing needs to be known
about which entry ends up with what: such a step adds `v • D_j` to `Σ_j out_j • D_j`
(`pair_addAt`), so what a whole loop writes pairs to the sum over its steps
(`loop_total`).

The softmax and the loss subtract the largest score before `exp`. Which number they
subtract makes no difference over the reals (`softmax_has`, `logsumexp_eq`), so
nothing is asked of it, and ties need no care.
-/

-- Each lemma would otherwise need its own list of the instances that it does not use.
set_option linter.unusedSectionVars false

noncomputable section

namespace LMProof.Model

/-- The search for a largest entry starts at `-10³⁰⁰` on `Float` too. -/
instance : Roots ℝ := ⟨Real.sqrt, Real.log, -10 ^ 300⟩

open ProofFormer hiding pair
open ProofFormer.Buffer ProofFormer.AD Finset

variable {A : Type} [Inhabited A] [Buffer A ℝ] [LawfulBuffer A]
variable {E : Type*} [NormedAddCommGroup E] [NormedSpace ℝ E] {e₀ : E}

/-! ## Loops that add in place -/

/-- If every turn of a loop adds `inc i` to `μ`, the loop adds their sum. -/
theorem loop_total {S M : Type*} [AddCommMonoid M] (ok : S → Prop) (μ : S → M) (n : ℕ) {step : S → ℕ → S}
    {inc : ℕ → M} (h : ∀ i < n, ∀ s, ok s → ok (step s i) ∧ μ (step s i) = μ s + inc i) {s : S} (hs : ok s) :
    ok ((List.range n).foldl step s) ∧ μ ((List.range n).foldl step s) = μ s + ∑ i ∈ range n, inc i := by
  induction n with
  | zero => exact ⟨hs, by simp⟩
  | succ n ih =>
    obtain ⟨h1, h2⟩ := ih fun i hi => h i (by omega)
    obtain ⟨h3, h4⟩ := h n (by omega) _ h1
    rw [List.range_succ, List.foldl_append]
    exact ⟨h3, by rw [sum_range_succ, ← add_assoc, ← h2]; exact h4⟩

theorem pair_zeros (m : ℕ) (D : ℕ → E →L[ℝ] ℝ) : pair m (Buffer.zeros m : A) D = 0 :=
  sum_eq_zero fun j hj => by rw [at_zeros (mem_range.mp hj), zero_smul]

theorem pair_addAt {m j : ℕ} {a : A} (ha : size a = m) (hj : j < m) (v : ℝ) (D : ℕ → E →L[ℝ] ℝ) :
    pair m (addAt a j v) D = pair m a D + v • D j := by
  have : ∀ i ∈ range m, at! (addAt a j v) i • D i = at! a i • D i + if i = j then v • D j else 0 := by
    intro i hi
    rw [at_addAt _ _ _ (by rw [ha]; exact mem_range.mp hi)]
    by_cases h : i = j
    · subst h; simp [add_smul]
    · simp [h, Ne.symm h]
  rw [pair, sum_congr rfl this, sum_add_distrib, sum_ite_eq' (range m) j, ite_eq_left (mem_range.mpr hj)]
  rfl

/-- What the entries of `a` add up to against `D`, and its size. -/
theorem addAt_step {m j : ℕ} (hj : j < m) (v : ℝ) (D : ℕ → E →L[ℝ] ℝ) (a : A) (ha : size a = m) :
    size (addAt a j v) = m ∧ pair m (addAt a j v) D = pair m a D + v • D j :=
  ⟨(size_addAt _ _ _).trans ha, pair_addAt ha hj v D⟩

/-! ## Linear maps and embeddings -/

theorem matTN_spec (n o i : ℕ) (g X : A) (D : ℕ → E →L[ℝ] ℝ) :
    size (matTN n o i g X) = o * i ∧ pair (o * i) (matTN n o i g X) D =
      ∑ r ∈ range n, ∑ c ∈ range o, ∑ l ∈ range i, (at! g (r * o + c) * at! X (r * i + l)) • D (c * i + l) := by
  unfold matTN; buffer_loops
  have := loop_total (fun a : A => size a = o * i) (fun a => pair (o * i) a D) n (fun r _ a ha =>
    loop_total (fun a : A => size a = o * i) (fun a => pair (o * i) a D) o (fun c hc a ha =>
      loop_total (fun a : A => size a = o * i) (fun a => pair (o * i) a D) i (fun l hl a ha =>
        addAt_step (flat_lt hc hl) (at! g (r * o + c) * at! X (r * i + l)) D a ha) ha) ha)
    (size_zeros (A := A) (o * i))
  rwa [pair_zeros, zero_add] at this

theorem matNN_spec (n o i : ℕ) (g W : A) (D : ℕ → E →L[ℝ] ℝ) :
    size (matNN n o i g W) = n * i ∧ pair (n * i) (matNN n o i g W) D =
      ∑ r ∈ range n, ∑ c ∈ range o, ∑ l ∈ range i, (at! g (r * o + c) * at! W (c * i + l)) • D (r * i + l) := by
  unfold matNN; buffer_loops
  have := loop_total (fun a : A => size a = n * i) (fun a => pair (n * i) a D) n (fun r hr a ha =>
    loop_total (fun a : A => size a = n * i) (fun a => pair (n * i) a D) o (fun c _ a ha =>
      loop_total (fun a : A => size a = n * i) (fun a => pair (n * i) a D) i (fun l hl a ha =>
        addAt_step (flat_lt hr hl) (at! g (r * o + c) * at! W (c * i + l)) D a ha) ha) ha)
    (size_zeros (A := A) (n * i))
  rwa [pair_zeros, zero_add] at this

/-- `y = x Wᵀ`: `matTN` and `matNN`. -/
theorem matNT_adjoint {n o i : ℕ} {W X : E → A} (hW : Smooth W e₀ (o * i)) (hX : Smooth X e₀ (n * i)) :
    Smooth (fun e => matNT n o i (X e) (W e)) e₀ (n * o) ∧ ∀ g : A,
      pair (n * o) g (dd (fun e => matNT n o i (X e) (W e)) e₀) =
        pair (o * i) (matTN n o i g (X e₀)) (dd W e₀) + pair (n * i) (matNN n o i g (W e₀)) (dd X e₀) := by
  have h := Smooth.of_table (A := A) (e₀ := e₀) (n := n) (m := o)
    (f := fun e r c => sumTo i fun l => at! (X e) (r * i + l) * at! (W e) (c * i + l))
    (D := fun r c => ∑ l ∈ range i, (at! (X e₀) (r * i + l) • dd W e₀ (c * i + l) +
      at! (W e₀) (c * i + l) • dd X e₀ (r * i + l)))
    (fun r hr c hc => by
      simp only [sumTo_eq]
      exact HasFDerivAt.fun_sum fun l hl =>
        (hX.has (flat_lt hr (mem_range.mp hl))).mul (hW.has (flat_lt hc (mem_range.mp hl))))
  refine ⟨h.1, fun g => (h.2 g).trans ?_⟩
  rw [(matTN_spec n o i g (X e₀) _).2, (matNN_spec n o i g (W e₀) _).2]
  simp only [smul_sum, smul_add, smul_smul, sum_add_distrib]

/-- Matrix product with a constant. -/
theorem matNT_const_adjoint {n o i : ℕ} (W : A) {X : E → A} (hW : size W = o * i) (hX : Smooth X e₀ (n * i)) :
    Smooth (fun e => matNT n o i (X e) W) e₀ (n * o) ∧ ∀ g : A,
      pair (n * o) g (dd (fun e => matNT n o i (X e) W) e₀) = pair (n * i) (matNN n o i g W) (dd X e₀) := by
  have h := matNT_adjoint (n := n) (o := o) (i := i) (W := fun _ => W) (hW ▸ smooth_const (E := E) (e₀ := e₀) W) hX
  exact ⟨h.1, fun g => by rw [h.2, pair_const, zero_add]⟩

/-- Rows of a table: `embedVjp`. A token that occurs twice collects both gradients. -/
theorem embed_adjoint {d vocab : ℕ} (ids : Array ℕ) {T : E → A} (hT : Smooth T e₀ (vocab * d))
    (hi : ∀ r < ids.size, ids[r]! < vocab) :
    Smooth (fun e => embedRows d ids (T e)) e₀ (ids.size * d) ∧
      (∀ g : A, size (embedVjp d (vocab * d) ids g) = vocab * d) ∧ ∀ g : A,
      pair (ids.size * d) g (dd (fun e => embedRows d ids (T e)) e₀) =
        pair (vocab * d) (embedVjp d (vocab * d) ids g) (dd T e₀) := by
  have h := Smooth.of_table (A := A) (e₀ := e₀) (n := ids.size) (m := d)
    (f := fun e r c => at! (T e) (ids[r]! * d + c)) (D := fun r c => dd T e₀ (ids[r]! * d + c))
    (fun r hr c hc => hT.has (flat_lt (hi r hr) hc))
  have key : ∀ g : A, size (embedVjp d (vocab * d) ids g) = vocab * d ∧
      pair (vocab * d) (embedVjp d (vocab * d) ids g) (dd T e₀) =
        ∑ r ∈ range ids.size, ∑ c ∈ range d, at! g (r * d + c) • dd T e₀ (ids[r]! * d + c) := by
    intro g
    unfold embedVjp; buffer_loops
    have := loop_total (fun a : A => size a = vocab * d) (fun a => pair (vocab * d) a (dd T e₀)) ids.size (fun r hr a ha =>
      loop_total (fun a : A => size a = vocab * d) (fun a => pair (vocab * d) a (dd T e₀)) d (fun c hc a ha =>
        addAt_step (flat_lt (hi r hr) hc) (at! g (r * d + c)) (dd T e₀) a ha) ha)
      (size_zeros (A := A) (vocab * d))
    rwa [pair_zeros, zero_add] at this
  exact ⟨h.1, fun g => (key g).1, fun g => (h.2 g).trans (key g).2.symm⟩

/-! ## RMSNorm -/

/-- `rmsnormVjp`, for `ε > 0`. -/
theorem rmsnorm_adjoint {eps : ℝ} (he : 0 < eps) {rows d : ℕ} {X W : E → A} (hX : Smooth X e₀ (rows * d))
    (hW : Smooth W e₀ d) :
    Smooth (fun e => (rmsnormRows eps rows d (X e) (W e)).1) e₀ (rows * d) ∧ ∀ g : A,
      pair (rows * d) g (dd (fun e => (rmsnormRows eps rows d (X e) (W e)).1) e₀) =
        pair (rows * d) (rmsnormVjp rows d (X e₀) (W e₀) (rmsnormRows eps rows d (X e₀) (W e₀)).2 g).1 (dd X e₀) +
        pair d (rmsnormVjp rows d (X e₀) (W e₀) (rmsnormRows eps rows d (X e₀) (W e₀)).2 g).2 (dd W e₀) := by
  let u : E → ℕ → ℝ := fun e r => (∑ c ∈ range d, at! (X e) (r * d + c) * at! (X e) (r * d + c)) / d + eps
  let k : E → ℕ → ℝ := fun e r => 1 / √(u e r)
  have hinv : ∀ e, ∀ r < rows, at! (rmsnormRows eps rows d (X e) (W e)).2 r = k e r := by
    intro e r hr
    unfold rmsnormRows
    rw [at_ofFn _ _ hr, sumTo_eq]; rfl
  have hval : ∀ e, (rmsnormRows eps rows d (X e) (W e)).1 =
      (tabulate rows d fun r c => at! (X e) (r * d + c) * k e r * at! (W e) c : A) := fun e =>
    tabulate_congr fun r hr c _ => by rw [← hinv e r hr]; rfl
  simp only [hval]
  have hu : ∀ e r, 0 < u e r := fun e r =>
    add_pos_of_nonneg_of_pos (div_nonneg (sum_nonneg fun _ _ => mul_self_nonneg _) d.cast_nonneg) he
  have hk : ∀ r < rows, HasFDerivAt (fun e => k e r)
      (-(k e₀ r * k e₀ r * k e₀ r / d) • ∑ c ∈ range d, at! (X e₀) (r * d + c) • dd X e₀ (r * d + c)) e₀ := by
    intro r hr
    have h1 : HasFDerivAt (fun e => u e r)
        ((2 / d : ℝ) • ∑ c ∈ range d, at! (X e₀) (r * d + c) • dd X e₀ (r * d + c)) e₀ := by
      have := ((HasFDerivAt.fun_sum (u := range d) fun c hc =>
        (hX.has (flat_lt hr (mem_range.mp hc))).mul (hX.has (flat_lt hr (mem_range.mp hc)))).mul_const
          (d : ℝ)⁻¹).add_const eps
      simp only [← div_eq_mul_inv] at this
      refine this.congr_fderiv ?_
      rw [smul_sum, smul_sum]
      exact sum_congr rfl fun c _ => by module
    have h2 := (hasDerivAt_inv (Real.sqrt_ne_zero'.mpr (hu e₀ r))).comp_hasFDerivAt e₀
      (h1.sqrt (hu e₀ r).ne')
    have h3 : (fun e => k e r) = (fun x => x⁻¹) ∘ fun e => √(u e r) := funext fun e => one_div _
    rw [h3]
    refine h2.congr_fderiv ?_
    simp only [smul_smul]
    congr 1
    have : √(u e₀ r) ≠ 0 := Real.sqrt_ne_zero'.mpr (hu e₀ r)
    simp only [k]
    by_cases hd : (d : ℝ) = 0
    · simp [hd]
    · field_simp
  have h := Smooth.of_table (A := A) (e₀ := e₀) (n := rows) (m := d)
    (f := fun e r c => at! (X e) (r * d + c) * k e r * at! (W e) c)
    (D := fun r c => (at! (X e₀) (r * d + c) * k e₀ r) • dd W e₀ c + at! (W e₀) c •
      (at! (X e₀) (r * d + c) • (-(k e₀ r * k e₀ r * k e₀ r / d) •
        ∑ c ∈ range d, at! (X e₀) (r * d + c) • dd X e₀ (r * d + c)) + k e₀ r • dd X e₀ (r * d + c)))
    (fun r hr c hc => ((hX.has (flat_lt hr hc)).mul (hk r hr)).mul (hW.has hc))
  refine ⟨h.1, fun g => (h.2 g).trans ?_⟩
  unfold rmsnormVjp
  rw [pair_table]
  have hdw : pair d (ofFn d fun c => sumTo rows fun r => at! g (r * d + c) * at! (X e₀) (r * d + c) *
      at! (rmsnormRows eps rows d (X e₀) (W e₀)).2 r : A) (dd W e₀) =
      ∑ r ∈ range rows, ∑ c ∈ range d, (at! g (r * d + c) * at! (X e₀) (r * d + c) * k e₀ r) • dd W e₀ c := by
    rw [sum_comm, pair]
    refine sum_congr rfl fun c hc => ?_
    rw [at_ofFn _ _ (mem_range.mp hc), sumTo_eq, sum_smul]
    exact sum_congr rfl fun r hr => by rw [hinv e₀ r (mem_range.mp hr)]
  rw [hdw, ← sum_add_distrib]
  refine sum_congr rfl fun r hr => ?_
  have hr := mem_range.mp hr
  simp only [at_ofFn _ _ hr, hinv e₀ r hr, sumTo_eq]
  generalize k e₀ r = κ
  have hs : ∑ c ∈ range d, at! g (r * d + c) * (at! (W e₀) c * (at! (X e₀) (r * d + c) * -(κ * κ * κ / d))) =
      (∑ c ∈ range d, at! g (r * d + c) * at! (W e₀) c * at! (X e₀) (r * d + c)) * -(κ * κ * κ / d) := by
    rw [sum_mul]; exact sum_congr rfl fun c _ => by ring
  simp only [smul_add, smul_smul, sum_add_distrib]
  rw [← sum_smul, smul_sum, hs]
  simp only [smul_smul]
  generalize ∑ c ∈ range d, at! g (r * d + c) * at! (W e₀) c * at! (X e₀) (r * d + c) = s
  simp only [← sum_add_distrib]
  exact sum_congr rfl fun c _ => by module

/-! ## RoPE -/

/-- One head's entries, in pairs `(i, half + i)`; an odd one out counts for nothing. -/
theorem sum_pairs {M : Type*} [AddCommMonoid M] (hd : ℕ) (f : ℕ → M) (h : ∀ i, hd / 2 + hd / 2 ≤ i → i < hd → f i = 0) :
    ∑ i ∈ range hd, f i = ∑ i ∈ range (hd / 2), (f i + f (hd / 2 + i)) := by
  rw [sum_add_distrib, ← sum_range_add, ← Nat.add_sub_cancel' (show hd / 2 + hd / 2 ≤ hd by omega), sum_range_add,
    Nat.add_sub_cancel' (show hd / 2 + hd / 2 ≤ hd by omega)]
  conv_rhs => rw [← add_zero (∑ _ ∈ _, _)]
  congr 1
  exact sum_eq_zero fun i hi => h _ (by omega) (by have := mem_range.mp hi; omega)

theorem rotate_at (tbl : A × A) (s : ℝ) {rows n heads hd : ℕ} (x : A) {r h i : ℕ} (hr : r < rows) (hh : h < heads)
    (hi : i < hd) : at! (rotate tbl s rows n heads hd x) (r * (heads * hd) + (h * hd + i)) =
      let j := r * (heads * hd) + (h * hd + i)
      if i < hd / 2 then at! x j * at! tbl.1 (r % n * (hd / 2) + i) - at! x (j + hd / 2) * (s * at! tbl.2 (r % n * (hd / 2) + i))
      else if i < hd / 2 + hd / 2 then at! x j * at! tbl.1 (r % n * (hd / 2) + (i - hd / 2)) +
        at! x (j - hd / 2) * (s * at! tbl.2 (r % n * (hd / 2) + (i - hd / 2)))
      else 0 := by
  unfold rotate
  rw [at_tabulate _ hr (flat_lt hh hi)]
  have : (h * hd + i) % hd = i := by rw [mul_comm, Nat.mul_add_mod, Nat.mod_eq_of_lt hi]
  simp only [this]

/-- RoPE: the gradient is rotated back. For any tables, because the transpose of
`(x, y) ↦ (cx - sy, cy + sx)` is the same map with `-s`. -/
theorem rotate_adjoint (tbl : A × A) {rows n heads hd : ℕ} {X : E → A} (hX : Smooth X e₀ (rows * (heads * hd))) :
    Smooth (fun e => rotate tbl 1 rows n heads hd (X e)) e₀ (rows * (heads * hd)) ∧ ∀ g : A,
      pair (rows * (heads * hd)) g (dd (fun e => rotate tbl 1 rows n heads hd (X e)) e₀) =
        pair (rows * (heads * hd)) (rotate tbl (-1) rows n heads hd g) (dd X e₀) := by
  let w := heads * hd
  let C : ℕ → ℕ → ℝ := fun r i => at! tbl.1 (r % n * (hd / 2) + i)
  let S : ℕ → ℕ → ℝ := fun r i => at! tbl.2 (r % n * (hd / 2) + i)
  have h := Smooth.of_table (A := A) (e₀ := e₀) (n := rows) (m := heads * hd)
    (f := fun e r k =>
      if k % hd < hd / 2 then at! (X e) (r * w + k) * C r (k % hd) - at! (X e) (r * w + k + hd / 2) * (1 * S r (k % hd))
      else if k % hd < hd / 2 + hd / 2 then at! (X e) (r * w + k) * C r (k % hd - hd / 2) +
        at! (X e) (r * w + k - hd / 2) * (1 * S r (k % hd - hd / 2))
      else 0)
    (D := fun r k =>
      if k % hd < hd / 2 then C r (k % hd) • dd X e₀ (r * w + k) - S r (k % hd) • dd X e₀ (r * w + k + hd / 2)
      else if k % hd < hd / 2 + hd / 2 then C r (k % hd - hd / 2) • dd X e₀ (r * w + k) +
        S r (k % hd - hd / 2) • dd X e₀ (r * w + k - hd / 2)
      else 0)
    (fun r hr k hk => by
      have hd0 : 0 < hd := Nat.pos_of_ne_zero fun e => by subst e; simp at hk
      have hkh : k / hd < heads := (Nat.div_lt_iff_lt_mul hd0).2 hk
      have hb : k / hd * hd + hd ≤ heads * hd := by rw [← Nat.succ_mul]; exact Nat.mul_le_mul_right hd hkh
      have hdm := Nat.div_add_mod' k hd
      split
      · next h1 =>
        have h1 := (hX.has (flat_lt hr hk)).mul_const (C r (k % hd))
        have h2 := (hX.has (j := r * w + k + hd / 2) (by
          rw [add_assoc]; exact flat_lt hr (by omega))).mul_const (1 * S r (k % hd))
        rw [one_mul] at h2 ⊢
        exact h1.sub h2
      · split
        · next h1 h2 =>
          have h1 := (hX.has (flat_lt hr hk)).mul_const (C r (k % hd - hd / 2))
          have h2 := (hX.has (j := r * w + k - hd / 2) (by
            have : r * w + k < rows * (heads * hd) := flat_lt hr hk
            omega)).mul_const (1 * S r (k % hd - hd / 2))
          rw [one_mul] at h2 ⊢
          exact h1.add h2
        · exact hasFDerivAt_const _ _)
  refine ⟨h.1, fun g => (h.2 g).trans ?_⟩
  rw [pair, sum_flat]
  refine sum_congr rfl fun r hr => ?_
  have hr := mem_range.mp hr
  rw [sum_flat, sum_flat]
  refine sum_congr rfl fun a ha => ?_
  have ha := mem_range.mp ha
  have hmod : ∀ {i}, i < hd → (a * hd + i) % hd = i := fun hi => by
    rw [mul_comm, Nat.mul_add_mod, Nat.mod_eq_of_lt hi]
  rw [sum_pairs hd _ fun i h1 h2 => by simp only [hmod h2]; rw [ite_eq_right (by omega), ite_eq_right (by omega), smul_zero],
    sum_pairs hd _ fun i h1 h2 => by
      rw [rotate_at _ _ _ hr ha h2]; simp only; rw [ite_eq_right (by omega), ite_eq_right (by omega), zero_smul]]
  refine sum_congr rfl fun i hi => ?_
  have hi := mem_range.mp hi
  rw [rotate_at _ _ _ hr ha (show i < hd by omega), rotate_at _ _ _ hr ha (show hd / 2 + i < hd by omega)]
  simp only [hmod (show i < hd by omega), hmod (show hd / 2 + i < hd by omega)]
  rw [ite_eq_left hi, ite_eq_right (by omega), ite_eq_left (by omega), ite_eq_left hi, ite_eq_right (by omega), ite_eq_left (by omega)]
  have e1 : r * (heads * hd) + (a * hd + i) + hd / 2 = r * (heads * hd) + (a * hd + (hd / 2 + i)) := by omega
  have e2 : r * (heads * hd) + (a * hd + (hd / 2 + i)) - hd / 2 = r * (heads * hd) + (a * hd + i) := by omega
  simp only [w, e1, e2, Nat.add_sub_cancel_left, C, S]
  module

/-! ## Attention -/

/-- The softmax of `len` scores, computed after subtracting any `mx` from them. -/
theorem softmax_has {len : ℕ} {s : E → ℕ → ℝ} {ds : ℕ → E →L[ℝ] ℝ} (mx : E → ℝ)
    (hs : ∀ j < len, HasFDerivAt (fun e => s e j) (ds j) e₀) {p : E → ℕ → ℝ}
    (hp : ∀ e, ∀ j < len, p e j = Real.exp (s e j - mx e) / ∑ k ∈ range len, Real.exp (s e k - mx e)) :
    ∀ j < len, HasFDerivAt (fun e => p e j) (p e₀ j • (ds j - ∑ k ∈ range len, p e₀ k • ds k)) e₀ := by
  intro j hj
  let S : E → ℝ := fun e => ∑ k ∈ range len, Real.exp (s e k)
  have hS : ∀ e, 0 < S e := fun e => sum_pos (fun _ _ => Real.exp_pos _) ⟨j, mem_range.mpr hj⟩
  have hp' : ∀ e, ∀ j < len, p e j = Real.exp (s e j) * (S e)⁻¹ := by
    intro e j hj
    rw [hp e j hj]
    simp only [sub_eq_add_neg, Real.exp_add, ← sum_mul]
    rw [mul_div_mul_right _ _ (Real.exp_pos _).ne', div_eq_mul_inv]
  rw [funext fun e => hp' e j hj]
  have h1 : HasFDerivAt S (∑ k ∈ range len, Real.exp (s e₀ k) • ds k) e₀ :=
    HasFDerivAt.fun_sum fun k hk => (hs k (mem_range.mp hk)).exp
  have h2 := (hasDerivAt_inv (hS e₀).ne').comp_hasFDerivAt e₀ h1
  refine ((hs j hj).exp.mul h2).congr_fderiv ?_
  have : ∑ k ∈ range len, p e₀ k • ds k = (S e₀)⁻¹ • ∑ k ∈ range len, Real.exp (s e₀ k) • ds k := by
    rw [smul_sum]
    exact sum_congr rfl fun k hk => by rw [hp' e₀ k (mem_range.mp hk), smul_smul, mul_comm]
  rw [this, hp' e₀ j hj]
  simp only [Function.comp_apply]
  generalize ∑ k ∈ range len, Real.exp (s e₀ k) • ds k = d
  module

/-- The score of the query at `qi` against key row `j`. -/
def score (scale : ℝ) (Q K : A) (qi : ℕ) (kj : ℕ → ℕ) (hd j : ℕ) : ℝ :=
  (∑ l ∈ range hd, at! Q (qi + l) * at! K (kj j + l)) * scale

theorem attnWeights_at (Q : A) (qi : ℕ) (K : A) (row₀ kw ko len hd : ℕ) (scale : ℝ) {n : ℕ} (hn : len ≤ n) :
    let s := score scale Q K qi (fun j => (row₀ + j) * kw + ko) hd
    ∃ mx : ℝ, ∀ j < len, at! (attnWeights Q qi K row₀ kw ko len n hd scale) j =
      Real.exp (s j - mx) / ∑ k ∈ range len, Real.exp (s k - mx) := by
  intro s
  unfold attnWeights
  have hs : ∀ j < len, at! (ofFn len fun j =>
      (sumTo hd fun l => at! Q (qi + l) * at! K ((row₀ + j) * kw + ko + l)) * scale : A) j = s j := by
    intro j hj
    rw [at_ofFn _ _ hj, sumTo_eq]; rfl
  refine ⟨maxTo len fun j => at! (ofFn len fun j =>
      (sumTo hd fun l => at! Q (qi + l) * at! K ((row₀ + j) * kw + ko + l)) * scale : A) j, fun j hj => ?_⟩
  dsimp only
  rw [at_ofFn _ _ (hj.trans_le hn), ite_eq_left hj, at_ofFn _ _ hj, hs j hj, sumTo_eq]
  refine congrArg _ (sum_congr rfl fun k hk => ?_)
  rw [at_ofFn _ _ (mem_range.mp hk), hs k (mem_range.mp hk)]; rfl

theorem attnMix_at (P : A) (base : ℕ) (V : A) (row₀ kw ko len hd : ℕ) {l : ℕ} (hl : l < hd) :
    at! (attnMix P base V row₀ kw ko len hd) l =
      ∑ j ∈ range len, at! P (base + j) * at! V ((row₀ + j) * kw + ko + l) := by
  unfold attnMix; buffer_loops
  have := loop_total (fun a : A => size a = hd) (fun a => at! a l) len
    (inc := fun j => at! P (base + j) * at! V ((row₀ + j) * kw + ko + l)) (fun j _ a ha => by
      have := loop_total (fun a : A => size a = hd) (fun a => at! a l) hd
        (inc := fun i => if i = l then at! P (base + j) * at! V ((row₀ + j) * kw + ko + i) else 0)
        (step := fun a i => addAt a i (at! P (base + j) * at! V ((row₀ + j) * kw + ko + i)))
        (fun i _ a ha => ⟨(size_addAt _ _ _).trans ha, by
          rw [at_addAt _ _ _ (by rw [ha]; exact hl)]
          by_cases h : i = l
          · simp [h]
          · simp [h]⟩) ha
      rwa [sum_ite_eq' (range hd) l, ite_eq_left (mem_range.mpr hl)] at this)
    (size_zeros (A := A) hd)
  rw [this.2, at_zeros hl, zero_add]

/-- The gradient of one query head, as formulas: `dp_j = g · v_j`,
`ds_j = p_j (dp_j - Σ p dp) · scale`. -/
theorem head_transpose {M : Type*} [AddCommGroup M] [Module ℝ M] (hd len : ℕ) (scale : ℝ) (g p q : ℕ → ℝ)
    (k v : ℕ → ℕ → ℝ) (dq : ℕ → M) (dk dv : ℕ → ℕ → M) :
    let ds : ℕ → M := fun j => scale • ∑ l ∈ range hd, (q l • dk j l + k j l • dq l)
    let dp : ℕ → ℝ := fun j => ∑ l ∈ range hd, g l * v j l
    let c : ℕ → ℝ := fun j => p j * (dp j - ∑ j ∈ range len, p j * dp j) * scale
    ∑ l ∈ range hd, g l • ∑ j ∈ range len,
        (p j • dv j l + v j l • (p j • (ds j - ∑ k ∈ range len, p k • ds k))) =
      ∑ j ∈ range len, ∑ l ∈ range hd,
        ((p j * g l) • dv j l + (c j * k j l) • dq l + (c j * q l) • dk j l) := by
  intro ds dp c
  have h1 : ∑ l ∈ range hd, g l • ∑ j ∈ range len,
        (p j • dv j l + v j l • (p j • (ds j - ∑ k ∈ range len, p k • ds k))) =
      ∑ j ∈ range len, ((∑ l ∈ range hd, (p j * g l) • dv j l) +
        (dp j * p j) • (ds j - ∑ k ∈ range len, p k • ds k)) := by
    simp only [smul_sum (r := g _)]
    rw [sum_comm]
    refine sum_congr rfl fun j _ => ?_
    simp only [smul_add, sum_add_distrib, smul_smul, dp, sum_mul, sum_smul]
    congr 1
    · exact sum_congr rfl fun l _ => by rw [mul_comm]
    · exact sum_congr rfl fun l _ => by rw [mul_assoc]
  have h2 : ∑ j ∈ range len, (dp j * p j) • (ds j - ∑ k ∈ range len, p k • ds k) =
      ∑ j ∈ range len, (p j * (dp j - ∑ j ∈ range len, p j * dp j)) • ds j := by
    simp only [smul_sub, sum_sub_distrib, mul_sub, sub_smul]
    congr 1
    · exact sum_congr rfl fun j _ => by rw [mul_comm]
    · rw [← sum_smul, smul_sum]
      refine sum_congr rfl fun j _ => ?_
      rw [smul_smul, mul_comm (p j)]
      congr 2
      exact sum_congr rfl fun j _ => mul_comm _ _
  rw [h1, sum_add_distrib, h2, ← sum_add_distrib]
  refine sum_congr rfl fun j _ => ?_
  simp only [ds, smul_smul, smul_sum, ← sum_add_distrib]
  exact sum_congr rfl fun l _ => by module

theorem add_three {M : Type*} [AddCommMonoid M] (a b c x y z : M) :
    a + x + (b + y + (c + z)) = a + (b + c) + (z + x + y) := by abel

/-- What `attentionVjp` holds while it runs, paired with the three derivatives. -/
def pair₃ (nq nk : ℕ) (DQ DK DV : ℕ → E →L[ℝ] ℝ) (s : A × A × A) : E →L[ℝ] ℝ :=
  pair nq s.1 DQ + (pair nk s.2.1 DK + pair nk s.2.2 DV)

theorem kv_head {nh nkv h : ℕ} (hdvd : nh % nkv = 0) (hh : h < nh) : h / (nh / nkv) < nkv := by
  have hg : nh = nkv * (nh / nkv) := by have := Nat.div_add_mod nh nkv; omega
  have : 0 < nh / nkv := by
    rcases Nat.eq_zero_or_pos (nh / nkv) with e | e
    · rw [e] at hg; omega
    · exact e
  rw [Nat.div_lt_iff_lt_mul this]; omega

/-- What query head `h` at position `i` of sequence `b` adds to the gradients. -/
def attnTerm (n nh nkv hd : ℕ) (Q K V P g : A) (DQ DK DV : ℕ → E →L[ℝ] ℝ) (b h i : ℕ) : E →L[ℝ] ℝ :=
  let qi := (b * n + i) * (nh * hd) + h * hd
  let kj := fun j => (b * n + j) * (nkv * hd) + h / (nh / nkv) * hd
  let p := fun j => at! P (((b * nh + h) * n + i) * n + j)
  let dp := fun j => ∑ l ∈ range hd, at! g (qi + l) * at! V (kj j + l)
  let c := fun j => p j * (dp j - ∑ j ∈ range (i + 1), p j * dp j) * (1 / √(hd : ℝ))
  ∑ j ∈ range (i + 1), ∑ l ∈ range hd, ((p j * at! g (qi + l)) • DV (kj j + l) +
    (c j * at! K (kj j + l)) • DQ (qi + l) + (c j * at! Q (qi + l)) • DK (kj j + l))

/-- What `attentionVjp` returns, paired with derivatives of the three inputs. -/
theorem attentionVjp_spec {batch n nh nkv hd : ℕ} (hdvd : nh % nkv = 0) (Q K V P g : A)
    (hQ : size Q = batch * n * (nh * hd)) (hK : size K = batch * n * (nkv * hd))
    (hV : size V = batch * n * (nkv * hd)) (DQ DK DV : ℕ → E →L[ℝ] ℝ) :
    let G := attentionVjp batch n nh nkv hd Q K V P g
    (size G.1 = batch * n * (nh * hd) ∧ size G.2.1 = batch * n * (nkv * hd) ∧ size G.2.2 = batch * n * (nkv * hd)) ∧
    pair₃ (batch * n * (nh * hd)) (batch * n * (nkv * hd)) DQ DK DV G =
      ∑ b ∈ range batch, ∑ h ∈ range nh, ∑ i ∈ range n, attnTerm n nh nkv hd Q K V P g DQ DK DV b h i := by
  intro G
  let ok : A × A × A → Prop := fun s =>
    size s.1 = batch * n * (nh * hd) ∧ size s.2.1 = batch * n * (nkv * hd) ∧ size s.2.2 = batch * n * (nkv * hd)
  let μ := pair₃ (A := A) (batch * n * (nh * hd)) (batch * n * (nkv * hd)) DQ DK DV
  have h0 : ok (Buffer.zeros (size Q), Buffer.zeros (size K), Buffer.zeros (size V)) :=
    ⟨by rw [hQ]; exact size_zeros _, by rw [hK]; exact size_zeros _, by rw [hV]; exact size_zeros _⟩
  have hz : μ (Buffer.zeros (size Q), Buffer.zeros (size K), Buffer.zeros (size V)) = 0 := by
    simp only [μ, pair₃, hQ, hK, hV, pair_zeros, add_zero]
  suffices ok G ∧ μ G = μ (Buffer.zeros (size Q), Buffer.zeros (size K), Buffer.zeros (size V)) +
      ∑ b ∈ range batch, ∑ h ∈ range nh, ∑ i ∈ range n, attnTerm n nh nkv hd Q K V P g DQ DK DV b h i from
    ⟨this.1, this.2.trans (by rw [hz, zero_add])⟩
  unfold G attentionVjp; buffer_loops
  refine loop_total ok μ batch (fun b hb s hs => ?_) h0
  refine loop_total ok μ nh (fun h hh s hs => ?_) hs
  refine loop_total ok μ n (fun i hi s hs => ?_) hs
  have hr : b * n + i < batch * n := flat_lt hb hi
  let dp : ℕ → ℝ := fun j => ∑ l ∈ range hd, at! g ((b * n + i) * (nh * hd) + h * hd + l) *
    at! V ((b * n + j) * (nkv * hd) + h / (nh / nkv) * hd + l)
  have hdp : ∀ j < i + 1, at! (ofFn (i + 1) fun j => sumTo hd fun l =>
      at! g ((b * n + i) * (nh * hd) + h * hd + l) *
        at! V ((b * n + j) * (nkv * hd) + h / (nh / nkv) * hd + l) : A) j = dp j := fun j hj => by
    rw [at_ofFn _ _ hj, sumTo_eq]
  generalize (ofFn (i + 1) fun j => sumTo hd fun l =>
      at! g ((b * n + i) * (nh * hd) + h * hd + l) *
        at! V ((b * n + j) * (nkv * hd) + h / (nh / nkv) * hd + l) : A) = DP at hdp ⊢
  have hdot : (sumTo (i + 1) fun j => at! P (((b * nh + h) * n + i) * n + j) * at! DP j) =
      ∑ j ∈ range (i + 1), at! P (((b * nh + h) * n + i) * n + j) * dp j := by
    rw [sumTo_eq]; exact sum_congr rfl fun k hk => by rw [hdp k (mem_range.mp hk)]
  rw [hdot]
  refine loop_total ok μ (i + 1) (fun j hj s hs => ?_) hs
  refine loop_total ok μ hd (fun l hl s hs => ?_) hs
  have hq : (b * n + i) * (nh * hd) + h * hd + l < batch * n * (nh * hd) := by
    rw [add_assoc]; exact flat_lt hr (flat_lt hh hl)
  have hk : (b * n + j) * (nkv * hd) + h / (nh / nkv) * hd + l < batch * n * (nkv * hd) := by
    rw [add_assoc]; exact flat_lt (flat_lt hb (by omega)) (flat_lt (kv_head hdvd hh) hl)
  obtain ⟨s1, s2, s3⟩ := hs
  refine ⟨⟨(size_addAt _ _ _).trans s1, (size_addAt _ _ _).trans s2, (size_addAt _ _ _).trans s3⟩, ?_⟩
  simp only [μ, pair₃]
  rw [pair_addAt s1 hq, pair_addAt s2 hk, pair_addAt s3 hk, hdp j hj]
  exact add_three _ _ _ _ _ _

theorem div_flat {r m c : ℕ} (hc : c < m) : (r * m + c) / m = r := by
  rw [mul_comm, Nat.mul_add_div (by omega), Nat.div_eq_of_lt hc]; rfl
theorem mod_flat {r m c : ℕ} (hc : c < m) : (r * m + c) % m = c := by
  rw [mul_comm, Nat.mul_add_mod, Nat.mod_eq_of_lt hc]

/-- Head `h` at position `i` of sequence `b`: its probabilities are a softmax. -/
theorem attention_probs {batch n nh nkv hd : ℕ} (Q K V : A) {b h i : ℕ} (hb : b < batch) (hh : h < nh) (hi : i < n) :
    let s := score (1 / √(hd : ℝ)) Q K ((b * n + i) * (nh * hd) + h * hd)
      (fun j => (b * n + j) * (nkv * hd) + h / (nh / nkv) * hd) hd
    ∃ mx : ℝ, ∀ j < i + 1, at! (attentionRows batch n nh nkv hd Q K V).2 (((b * nh + h) * n + i) * n + j) =
      Real.exp (s j - mx) / ∑ k ∈ range (i + 1), Real.exp (s k - mx) := by
  intro s
  obtain ⟨mx, h1⟩ := attnWeights_at Q ((b * n + i) * (nh * hd) + h * hd) K (b * n) (nkv * hd) (h / (nh / nkv) * hd)
    (i + 1) hd (1 / √(hd : ℝ)) (n := n) hi
  refine ⟨mx, fun j hj => ?_⟩
  rw [← h1 j hj]
  unfold attentionRows
  simp only [rows_eq]
  rw [at_tabulate _ (flat_lt (flat_lt hb hh) hi) (hj.trans_le hi)]
  simp only [div_flat hi, mod_flat hi, div_flat hh, mod_flat hh]
  rfl

/-- Its output is the mean of the values under them. -/
theorem attention_out {batch n nh nkv hd : ℕ} (Q K V : A) {b h i l : ℕ} (hb : b < batch) (hh : h < nh) (hi : i < n)
    (hl : l < hd) :
    at! (attentionRows batch n nh nkv hd Q K V).1 ((b * n + i) * (nh * hd) + (h * hd + l)) =
      ∑ j ∈ range (i + 1), at! (attentionRows batch n nh nkv hd Q K V).2 (((b * nh + h) * n + i) * n + j) *
        at! V ((b * n + j) * (nkv * hd) + h / (nh / nkv) * hd + l) := by
  have e : (b * n + i) * (nh * hd) + (h * hd + l) = ((b * n + i) * nh + h) * hd + l := by ring
  rw [e]
  conv_lhs => unfold attentionRows
  simp only [rows_eq]
  rw [at_tabulate _ (flat_lt (flat_lt hb hi) hh) hl]
  simp only [div_flat hi, mod_flat hi, div_flat hh, mod_flat hh]
  rw [attnMix_at _ _ _ _ _ _ _ _ hl]
  unfold attentionRows
  simp only [rows_eq]

/-- Causal grouped-query attention: `attentionVjp`, given the forward pass's
probabilities. -/
theorem attention_adjoint {batch n nh nkv hd : ℕ} (hdvd : nh % nkv = 0) {Q K V : E → A}
    (hQ : Smooth Q e₀ (batch * n * (nh * hd))) (hK : Smooth K e₀ (batch * n * (nkv * hd)))
    (hV : Smooth V e₀ (batch * n * (nkv * hd))) :
    Smooth (fun e => (attentionRows batch n nh nkv hd (Q e) (K e) (V e)).1) e₀ (batch * n * (nh * hd)) ∧ ∀ g : A,
      let G := attentionVjp batch n nh nkv hd (Q e₀) (K e₀) (V e₀)
        (attentionRows batch n nh nkv hd (Q e₀) (K e₀) (V e₀)).2 g
      (size G.1 = batch * n * (nh * hd) ∧ size G.2.1 = batch * n * (nkv * hd) ∧
        size G.2.2 = batch * n * (nkv * hd)) ∧
      pair (batch * n * (nh * hd)) g (dd (fun e => (attentionRows batch n nh nkv hd (Q e) (K e) (V e)).1) e₀) =
        pair (batch * n * (nh * hd)) G.1 (dd Q e₀) +
          (pair (batch * n * (nkv * hd)) G.2.1 (dd K e₀) + pair (batch * n * (nkv * hd)) G.2.2 (dd V e₀)) := by
  let Z : E → A := fun e => (attentionRows batch n nh nkv hd (Q e) (K e) (V e)).1
  let P : E → A := fun e => (attentionRows batch n nh nkv hd (Q e) (K e) (V e)).2
  let kj : ℕ → ℕ → ℕ → ℕ := fun b h j => (b * n + j) * (nkv * hd) + h / (nh / nkv) * hd
  let qi : ℕ → ℕ → ℕ → ℕ := fun b h i => (b * n + i) * (nh * hd) + h * hd
  let p : ℕ → ℕ → ℕ → ℕ → ℝ := fun b h i j => at! (P e₀) (((b * nh + h) * n + i) * n + j)
  let ds : ℕ → ℕ → ℕ → ℕ → E →L[ℝ] ℝ := fun b h i j => (1 / √(hd : ℝ)) • ∑ l ∈ range hd,
    (at! (Q e₀) (qi b h i + l) • dd K e₀ (kj b h j + l) + at! (K e₀) (kj b h j + l) • dd Q e₀ (qi b h i + l))
  have key : ∀ b < batch, ∀ i < n, ∀ h < nh, ∀ l < hd,
      HasFDerivAt (fun e => at! (Z e) ((b * n + i) * (nh * hd) + (h * hd + l)))
        (∑ j ∈ range (i + 1), (p b h i j • dd V e₀ (kj b h j + l) + at! (V e₀) (kj b h j + l) •
          (p b h i j • (ds b h i j - ∑ k ∈ range (i + 1), p b h i k • ds b h i k)))) e₀ := by
    intro b hb i hi h hh l hl
    simp only [Z, attention_out _ _ _ hb hh hi hl]
    have hq : ∀ l < hd, qi b h i + l < batch * n * (nh * hd) := fun l hl => by
      simp only [qi]; rw [add_assoc]; exact flat_lt (flat_lt hb hi) (flat_lt hh hl)
    have hk : ∀ j < i + 1, ∀ l < hd, kj b h j + l < batch * n * (nkv * hd) := fun j hj l hl => by
      simp only [kj]; rw [add_assoc]; exact flat_lt (flat_lt hb (by omega)) (flat_lt (kv_head hdvd hh) hl)
    have hs : ∀ j < i + 1, HasFDerivAt (fun e => score (1 / √(hd : ℝ)) (Q e) (K e) (qi b h i) (kj b h) hd j)
        (ds b h i j) e₀ := fun j hj =>
      (HasFDerivAt.fun_sum fun l hl => (hQ.has (hq l (mem_range.mp hl))).mul
        (hK.has (hk j hj l (mem_range.mp hl)))).mul_const _
    choose mx hmx using fun e => attention_probs (Q e) (K e) (V e) (nkv := nkv) (hd := hd) hb hh hi
    have hp := softmax_has mx hs (p := fun e j => at! (P e) (((b * nh + h) * n + i) * n + j)) hmx
    exact HasFDerivAt.fun_sum fun j hj =>
      (hp j (mem_range.mp hj)).mul (hV.has (hk j (mem_range.mp hj) l hl))
  refine ⟨⟨fun e => ?_, fun j hj => ?_⟩, fun g => ?_⟩
  · unfold attentionRows
    simp only [rows_eq]
    rw [size_tabulate, mul_assoc]
  · have hw : 0 < nh * hd := Nat.pos_of_ne_zero fun h0 => by rw [h0] at hj; simp at hj
    have hd0 : 0 < hd := Nat.pos_of_mul_pos_left hw
    have h1 : j / (nh * hd) < batch * n := (Nat.div_lt_iff_lt_mul hw).mpr hj
    have hn : 0 < n := Nat.pos_of_ne_zero fun h0 => by rw [h0] at h1; simp at h1
    have := key (j / (nh * hd) / n) ((Nat.div_lt_iff_lt_mul hn).mpr h1) (j / (nh * hd) % n) (Nat.mod_lt _ hn)
      (j % (nh * hd) / hd) ((Nat.div_lt_iff_lt_mul hd0).mpr (Nat.mod_lt _ hw)) (j % (nh * hd) % hd) (Nat.mod_lt _ hd0)
    rw [Nat.div_add_mod' (j / (nh * hd)) n, Nat.div_add_mod' (j % (nh * hd)) hd, Nat.div_add_mod' j (nh * hd)] at this
    exact this.differentiableAt
  · intro G
    have hG := attentionVjp_spec hdvd (Q e₀) (K e₀) (V e₀) (P e₀) g (hQ.size e₀) (hK.size e₀) (hV.size e₀)
      (dd Q e₀) (dd K e₀) (dd V e₀)
    refine ⟨hG.1, Eq.trans ?_ hG.2.symm⟩
    rw [pair, sum_flat, sum_flat]
    refine sum_congr rfl fun b hb => ?_
    rw [sum_comm (s := range nh)]
    refine sum_congr rfl fun i hi => ?_
    rw [sum_flat]
    refine sum_congr rfl fun h hh => ?_
    have := fun l (hl : l ∈ range hd) => (key b (mem_range.mp hb) i (mem_range.mp hi) h (mem_range.mp hh) l
      (mem_range.mp hl)).fderiv
    refine Eq.trans (sum_congr rfl fun l hl => congrArg _ (this l hl)) ?_
    have ht := head_transpose hd (i + 1) (1 / √(hd : ℝ)) (fun l => at! g ((b * n + i) * (nh * hd) + (h * hd + l)))
      (p b h i) (fun l => at! (Q e₀) (qi b h i + l)) (fun j l => at! (K e₀) (kj b h j + l))
      (fun j l => at! (V e₀) (kj b h j + l)) (fun l => dd Q e₀ (qi b h i + l)) (fun j l => dd K e₀ (kj b h j + l))
      (fun j l => dd V e₀ (kj b h j + l))
    refine ht.trans ?_
    simp only [attnTerm, ← add_assoc]
    rfl

/-! ## SwiGLU and the loss -/

theorem sigmoid_has {x : E → ℝ} {dx : E →L[ℝ] ℝ} (hx : HasFDerivAt x dx e₀) :
    HasFDerivAt (fun e => sigmoid (x e)) ((sigmoid (x e₀) * (1 - sigmoid (x e₀))) • dx) e₀ := by
  have h0 : ∀ y : ℝ, 1 + Real.exp (-y) ≠ 0 := fun y => (add_pos one_pos (Real.exp_pos _)).ne'
  have h1 := (hasDerivAt_inv (h0 (x e₀))).comp_hasFDerivAt e₀ (hx.neg.exp.const_add 1)
  have : (fun e => sigmoid (x e)) = (fun y => y⁻¹) ∘ fun e => 1 + Real.exp (-x e) := funext fun e => one_div _
  rw [this]
  refine h1.congr_fderiv ?_
  have h := h0 (x e₀)
  show _ = ((1 / (1 + Real.exp (-x e₀))) * (1 - 1 / (1 + Real.exp (-x e₀)))) • dx
  have hc : 1 / (1 + Real.exp (-x e₀)) * (1 - 1 / (1 + Real.exp (-x e₀))) =
      ((1 + Real.exp (-x e₀)) ^ 2)⁻¹ * Real.exp (-x e₀) := by
    field_simp; ring
  rw [hc]
  simp only [Pi.neg_apply]
  module

/-- `silu(g) ⊙ u`: `swigluVjp`. -/
theorem swiglu_adjoint {m : ℕ} {G U : E → A} (hG : Smooth G e₀ m) (hU : Smooth U e₀ m) :
    Smooth (fun e => swigluArr (G e) (U e)) e₀ m ∧ ∀ g : A,
      pair m g (dd (fun e => swigluArr (G e) (U e)) e₀) =
        pair m (swigluVjp (G e₀) (U e₀) g).1 (dd G e₀) + pair m (swigluVjp (G e₀) (U e₀) g).2 (dd U e₀) := by
  let σ : ℕ → ℝ := fun j => sigmoid (at! (G e₀) j)
  have h := Smooth.of_has (Z := fun e => swigluArr (G e) (U e)) (e₀ := e₀) (m := m)
    (D := fun j => (at! (G e₀) j * σ j) • dd U e₀ j + at! (U e₀) j •
      (at! (G e₀) j • ((σ j * (1 - σ j)) • dd G e₀ j) + σ j • dd G e₀ j))
    (fun e => (size_zipWith _ _ _).trans (hG.size e))
    (fun j hj => by
      have : (fun e => at! (swigluArr (G e) (U e)) j) =
          fun e => at! (G e) j * sigmoid (at! (G e) j) * at! (U e) j :=
        funext fun e => at_zipWith _ _ _ (by rw [hG.size]; exact hj)
      rw [this]
      exact ((hG.has hj).mul (sigmoid_has (hG.has hj))).mul (hU.has hj))
  refine ⟨h.1, fun g => (h.2 g).trans ?_⟩
  simp only [pair, ← sum_add_distrib]
  refine sum_congr rfl fun j hj => ?_
  have hj : j < size (G e₀) := by rw [hG.size]; exact mem_range.mp hj
  unfold swigluVjp
  dsimp only
  rw [at_ofFn _ _ hj, at_ofFn _ _ hj, at_map _ _ hj]
  simp only [σ]
  module

/-- `log Σ exp`, computed after subtracting any `mx`. -/
theorem logsumexp_eq {len : ℕ} (hl : 0 < len) (L : ℕ → ℝ) (mx : ℝ) :
    mx + Real.log (∑ c ∈ range len, Real.exp (L c - mx)) = Real.log (∑ c ∈ range len, Real.exp (L c)) := by
  have h1 : 0 < ∑ c ∈ range len, Real.exp (L c - mx) := sum_pos (fun _ _ => Real.exp_pos _) ⟨0, mem_range.mpr hl⟩
  rw [show ∀ y, mx + y = Real.log (Real.exp mx) + y from fun y => by rw [Real.log_exp], ← Real.log_mul (Real.exp_pos _).ne' h1.ne', mul_sum]
  congr 1
  refine sum_congr rfl fun c _ => ?_
  rw [← Real.exp_add]; congr 1; ring

/-- The mean cross-entropy: `crossEntropyVjp`. Every target is a token. -/
theorem crossEntropy_adjoint {rows vocab : ℕ} (targets : Array ℕ) (ht : ∀ r < rows, targets[r]! < vocab)
    {L : E → A} (hL : Smooth L e₀ (rows * vocab)) :
    Smooth (fun e => (ofFn 1 fun _ => (crossEntropyRows rows vocab targets (L e)).1 : A)) e₀ 1 ∧ ∀ g : A,
      pair 1 g (dd (fun e => (ofFn 1 fun _ => (crossEntropyRows rows vocab targets (L e)).1 : A)) e₀) =
        pair (rows * vocab)
          (crossEntropyVjp rows vocab targets (crossEntropyRows rows vocab targets (L e₀)).2 (at! g 0))
          (dd L e₀) := by
  let S : E → ℕ → ℝ := fun e r => ∑ c ∈ range vocab, Real.exp (at! (L e) (r * vocab + c))
  have hS : ∀ e, ∀ r < rows, 0 < S e r := fun e r hr =>
    sum_pos (fun _ _ => Real.exp_pos _) ⟨_, mem_range.mpr (ht r hr)⟩
  have hval : ∀ e, (crossEntropyRows rows vocab targets (L e)).1 =
      (∑ r ∈ range rows, (Real.log (S e r) - at! (L e) (r * vocab + targets[r]!))) * (rows : ℝ)⁻¹ := by
    intro e
    unfold crossEntropyRows
    dsimp only
    rw [sumTo_eq, div_eq_mul_inv]
    congr 1
    refine sum_congr rfl fun r hr => ?_
    have hr := mem_range.mp hr
    rw [at_ofFn _ _ hr, at_ofFn _ _ hr, at_ofFn _ _ hr, sumTo_eq]
    exact congrArg (· - _) (logsumexp_eq (Nat.zero_lt_of_lt (ht r hr)) _ _)
  have hprob : ∀ r < rows, ∀ c < vocab, at! (crossEntropyRows rows vocab targets (L e₀)).2 (r * vocab + c) =
      Real.exp (at! (L e₀) (r * vocab + c)) * (S e₀ r)⁻¹ := by
    intro r hr c hc
    unfold crossEntropyRows
    dsimp only
    rw [at_tabulate _ hr hc, at_ofFn _ _ hr, at_ofFn _ _ hr, at_ofFn _ _ hr, sumTo_eq]
    show Real.exp (_ - _) / ∑ c ∈ range vocab, Real.exp (_ - _) = _
    simp only [sub_eq_add_neg, Real.exp_add, ← sum_mul]
    rw [mul_div_mul_right _ _ (Real.exp_pos _).ne', div_eq_mul_inv]
  have h := Smooth.of_has (Z := fun e => (ofFn 1 fun _ => (crossEntropyRows rows vocab targets (L e)).1 : A))
    (e₀ := e₀) (m := 1)
    (D := fun _ => (rows : ℝ)⁻¹ • ∑ r ∈ range rows, ((S e₀ r)⁻¹ •
      (∑ c ∈ range vocab, Real.exp (at! (L e₀) (r * vocab + c)) • dd L e₀ (r * vocab + c)) -
        dd L e₀ (r * vocab + targets[r]!)))
    (fun e => size_ofFn _ _)
    (fun j hj => by
      have : (fun e => at! (ofFn 1 fun _ => (crossEntropyRows rows vocab targets (L e)).1 : A) j) = _ :=
        funext fun e => (at_ofFn _ _ hj).trans (hval e)
      rw [this]
      refine (HasFDerivAt.fun_sum fun r hr => ?_).mul_const _
      have hr := mem_range.mp hr
      exact ((HasFDerivAt.fun_sum fun c hc => (hL.has (flat_lt hr (mem_range.mp hc))).exp).log (hS e₀ r hr).ne').sub
        (hL.has (flat_lt hr (ht r hr))))
  refine ⟨h.1, fun g => (h.2 g).trans ?_⟩
  unfold crossEntropyVjp
  dsimp only
  rw [pair_table, pair, sum_range_one, smul_sum, smul_sum]
  refine sum_congr rfl fun r hr => ?_
  have hr := mem_range.mp hr
  have : ∀ c ∈ range vocab, (at! g 0 / (rows : ℝ) * (if c = targets[r]! then
        at! (crossEntropyRows rows vocab targets (L e₀)).2 (r * vocab + c) - 1
        else at! (crossEntropyRows rows vocab targets (L e₀)).2 (r * vocab + c))) • dd L e₀ (r * vocab + c) =
      (at! g 0 * (rows : ℝ)⁻¹) • ((S e₀ r)⁻¹ • Real.exp (at! (L e₀) (r * vocab + c)) • dd L e₀ (r * vocab + c) -
        if c = targets[r]! then dd L e₀ (r * vocab + targets[r]!) else 0) := by
    intro c hc
    rw [hprob r hr c (mem_range.mp hc)]
    split
    · next e => subst e; module
    · module
  rw [sum_congr rfl this, ← smul_sum, sum_sub_distrib, sum_ite_eq' (range vocab), ite_eq_left (mem_range.mpr (ht r hr)),
    ← smul_sum, smul_smul]

end LMProof.Model
