import ProofFormer.Proofs.Vjp

/-!
# The gradient that training uses is the derivative of the loss

`ProofFormer.AD.lossAndGrad` records a block and its loss on a tape and walks it
backwards. Here it runs on real numbers, and `lossAndGrad_hasFDerivAt` says that
what it returns is the gradient of the loss, in Mathlib's sense (`HasFDerivAt`):
let the seven parameter tensors depend on anything, differentiably; then the
loss's derivative is the sum, over all entries of all tensors, of the returned
gradient's entry times that entry's derivative. `lossAndGrad_directional` is the
case that training uses: the slope of the loss along any change of the parameters
is the inner product of that change with the returned gradient.

Two facts make it up:

* **each operation** (`ProofFormer.Proofs.Vjp`): its VJP is the transpose of its
  derivative;
* **the wiring** (`ProofFormer.AD.backwardOf_sound`, core Lean): the backward
  pass adds these up correctly over the graph, in which the residual stream and
  the block's input are read more than once.

The one assumption is that no ReLU sits exactly at its kink, where the loss has no
derivative.

These are the definitions that training runs, at another number type: `Array ℝ`
in place of `FloatArray`. What is not covered is rounding, which `proofformer-train`
tests against finite differences.
-/

-- Each lemma would otherwise need its own list of the instances that it does not use.
set_option linter.unusedSectionVars false

noncomputable section

namespace ProofFormer.AD

open ProofFormer ProofFormer.Buffer ProofFormer.Backend Finset

variable {A : Type} [Inhabited A] [Buffer A ℝ] [LawfulBuffer A]
variable {E : Type*} [NormedAddCommGroup E] [NormedSpace ℝ E]

/-! ## A tape that depends on parameters -/

/-- The value of node `i` of a tape that depends on `e`. -/
def nodeValue (T : E → Array (NodeOf A)) (i : ℕ) (e : E) : A := (T e)[i]!.value

/-- The tape `T e` has the same shape for every `e`, its values are differentiable
at `e₀`, its first `L` nodes are the leaves, and every other node's VJP at `e₀` is
the transpose of its derivative, or the node reads nothing and is a constant. -/
structure Tracked (T : E → Array (NodeOf A)) (e₀ : E) (L : ℕ) : Prop where
  size : ∀ e, (T e).size = (T e₀).size
  smooth : ∀ i < (T e₀).size, Smooth (nodeValue T i) e₀ (Buffer.size (nodeValue T i e₀))
  leaves : L ≤ (T e₀).size
  leaf : ∀ i < L, (T e₀)[i]!.parents = #[]
  const : ∀ i < (T e₀).size, L ≤ i → (T e₀)[i]!.parents = #[] →
    ∀ g : A, pair (Buffer.size (nodeValue T i e₀)) g (dd (nodeValue T i) e₀) = 0
  earlier : ∀ i < (T e₀).size, ∀ x ∈ (T e₀)[i]!.parents, x < i
  fits : ∀ i < (T e₀).size, ∀ g, Buffer.size g = Buffer.size (nodeValue T i e₀) →
    ∀ x ∈ (T e₀)[i]!.parents.toList.zip ((T e₀)[i]!.vjp g).toList,
      Buffer.size x.2 = Buffer.size (nodeValue T x.1 e₀)
  adjoint : ∀ i < (T e₀).size, (T e₀)[i]!.parents ≠ #[] →
    ∀ g, Buffer.size g = Buffer.size (nodeValue T i e₀) →
      pair (Buffer.size (nodeValue T i e₀)) g (dd (nodeValue T i) e₀) =
        total (((T e₀)[i]!.parents.toList.zip ((T e₀)[i]!.vjp g).toList).map fun x =>
          pair (Buffer.size (nodeValue T x.1 e₀)) x.2 (dd (nodeValue T x.1) e₀))

/-- `T'` is `T` with more nodes. -/
def Ext (T T' : E → Array (NodeOf A)) (e₀ : E) : Prop :=
  (T e₀).size ≤ (T' e₀).size ∧ ∀ i < (T e₀).size, nodeValue T' i = nodeValue T i

/-- The variable `v` is on the tape, with value `X e` of `m` entries. -/
structure Reads (T : E → Array (NodeOf A)) (e₀ : E) (v : ℕ) (X : E → A) (m : ℕ) : Prop where
  lt : v < (T e₀).size
  value : nodeValue T v = X
  smooth : Smooth X e₀ m

variable {T T' T'' : E → Array (NodeOf A)} {e₀ : E} {L : ℕ}

theorem Ext.trans (h : Ext T T' e₀) (h' : Ext T' T'' e₀) : Ext T T'' e₀ :=
  ⟨h.1.trans h'.1, fun i hi => (h'.2 i (hi.trans_le h.1)).trans (h.2 i hi)⟩

theorem Reads.ext {v m : ℕ} {X : E → A} (h : Reads T e₀ v X m) (e : Ext T T' e₀) : Reads T' e₀ v X m :=
  ⟨h.lt.trans_le e.1, (e.2 v h.lt).trans h.value, h.smooth⟩

theorem get!_push (t : Array (NodeOf A)) (nd : NodeOf A) {i : ℕ} (h : i ≤ t.size) :
    (t.push nd)[i]! = if i < t.size then t[i]! else nd := by
  rw [getElem!_pos _ i (by simp; omega), Array.getElem_push]
  split
  · rw [getElem!_pos t i (by assumption)]
  · rfl

/-- Recording a node: a leaf while there are only leaves, an operation whose VJP is
the transpose of its derivative, or a constant. -/
theorem Tracked.push (hT : Tracked T e₀ L) (nd : E → NodeOf A) {m L' : ℕ}
    (hs : Smooth (fun e => (nd e).value) e₀ m) (hL : L' ≤ (T e₀).size + 1)
    (hl : ∀ i < (T e₀).size, i < L ↔ i < L') (hl' : (T e₀).size < L' → (nd e₀).parents = #[])
    (hc : L' ≤ (T e₀).size → (nd e₀).parents = #[] → ∀ g : A, pair m g (dd (fun e => (nd e).value) e₀) = 0)
    (hp : ∀ x ∈ (nd e₀).parents, x < (T e₀).size)
    (hv : ∀ g, Buffer.size g = m →
      (∀ x ∈ (nd e₀).parents.toList.zip ((nd e₀).vjp g).toList,
        Buffer.size x.2 = Buffer.size (nodeValue T x.1 e₀)) ∧
      ((nd e₀).parents ≠ #[] → pair m g (dd (fun e => (nd e).value) e₀) =
        total (((nd e₀).parents.toList.zip ((nd e₀).vjp g).toList).map fun x =>
          pair (Buffer.size (nodeValue T x.1 e₀)) x.2 (dd (nodeValue T x.1) e₀)))) :
    Tracked (fun e => (T e).push (nd e)) e₀ L' ∧ Ext T (fun e => (T e).push (nd e)) e₀ ∧
      Reads (fun e => (T e).push (nd e)) e₀ (T e₀).size (fun e => (nd e).value) m := by
  have hold : ∀ i < (T e₀).size, nodeValue (fun e => (T e).push (nd e)) i = nodeValue T i := by
    intro i hi
    funext e
    have := hT.size e
    simp only [nodeValue]
    rw [get!_push _ _ (by omega), ite_eq_left (by omega)]
  have hnew : nodeValue (fun e => (T e).push (nd e)) (T e₀).size = fun e => (nd e).value := by
    funext e
    have := hT.size e
    simp only [nodeValue]
    rw [get!_push _ _ (by omega), ite_eq_right (by omega)]
  have hg : ∀ i < (T e₀).size, ((T e₀).push (nd e₀))[i]! = (T e₀)[i]! := fun i hi => by
    rw [get!_push _ _ hi.le, ite_eq_left hi]
  have hg' : ((T e₀).push (nd e₀))[(T e₀).size]! = nd e₀ := by
    rw [get!_push _ _ le_rfl, ite_eq_right (lt_irrefl _)]
  have hsz : ((T e₀).push (nd e₀)).size = (T e₀).size + 1 := Array.size_push _
  -- a statement about every node of the longer tape: the old ones, and the new one
  have cases : ∀ {p : ℕ → Prop}, (∀ i < (T e₀).size, p i) → p (T e₀).size →
      ∀ i < ((T e₀).push (nd e₀)).size, p i := by
    intro p h1 h2 i hi
    rw [hsz] at hi
    rcases Nat.lt_succ_iff_lt_or_eq.mp hi with h | h
    · exact h1 i h
    · exact h ▸ h2
  have hzip : ∀ {ps : Array ℕ} {gs : Array A}, ∀ x ∈ ps.toList.zip gs.toList, x.1 ∈ ps := fun x hx =>
    Array.mem_toList_iff.mp (List.of_mem_zip hx).1
  refine ⟨⟨fun e => by simp [hT.size e], ?_, by simpa using hL, fun i hi => ?_, ?_, ?_, ?_, ?_⟩,
    ⟨by simp, hold⟩, ⟨by simp, hnew, hs⟩⟩
  · refine cases (fun i hi => ?_) ?_
    · rw [hold i hi]; exact hT.smooth i hi
    · rw [hnew, hs.size]; exact hs
  · by_cases h : i < (T e₀).size
    · rw [hg i h]; exact hT.leaf i ((hl i h).mpr hi)
    · have : i = (T e₀).size := by omega
      subst this
      rw [hg']; exact hl' hi
  · refine cases (fun i hi => ?_) ?_
    · rw [hg i hi, hold i hi]
      exact fun h => hT.const i hi (by have := hl i hi; omega)
    · rw [hg', hnew, hs.size]; exact hc
  · refine cases (fun i hi => ?_) ?_
    · rw [hg i hi]; exact hT.earlier i hi
    · rw [hg']; exact hp
  · refine cases (fun i hi => ?_) ?_
    · rw [hg i hi, hold i hi]
      intro g h x hx
      rw [hold _ ((hT.earlier i hi _ (hzip x hx)).trans hi)]
      exact hT.fits i hi g h x hx
    · rw [hg', hnew, hs.size]
      intro g h x hx
      rw [hold _ (hp _ (hzip x hx))]
      exact (hv g h).1 x hx
  · refine cases (fun i hi => ?_) ?_
    · rw [hg i hi, hold i hi]
      intro h0 g h
      rw [hT.adjoint i hi h0 g h]
      congr 1
      refine List.map_congr_left fun x hx => ?_
      rw [hold _ ((hT.earlier i hi _ (hzip x hx)).trans hi)]
    · rw [hg', hnew, hs.size]
      intro h0 g h
      rw [(hv g h).2 h0]
      congr 1
      refine List.map_congr_left fun x hx => ?_
      rw [hold _ (hp _ (hzip x hx))]

/-! ## Programs that record on it -/

/-- Run on the tape `T e`, the program `m e` adds nodes, keeps the tape tracked, and
returns its last node, with value `Z e` of `k` entries. -/
def Gives {s : List ℕ} (m : E → TapeOf A (Var s)) (T : E → Array (NodeOf A)) (e₀ : E) (L : ℕ)
    (Z : E → A) (k : ℕ) : Prop :=
  ∃ (v : Var s) (T' : E → Array (NodeOf A)), (∀ e, (m e).run (T e) = (v, T' e)) ∧
    Tracked T' e₀ L ∧ Ext T T' e₀ ∧ Reads T' e₀ v.id Z k ∧ v.id + 1 = (T' e₀).size

theorem run_then {V β γ : Type} {m : TapeOf V β} {f : β → TapeOf V γ} {t t' : Array (NodeOf V)} {b : β}
    (h : m.run t = (b, t')) : (m >>= f).run t = (f b).run t' := by
  rw [StateT.run_bind, h]; rfl

theorem Gives.bind {s s' : List ℕ} {m : E → TapeOf A (Var s)} {f : E → Var s → TapeOf A (Var s')}
    {X Z : E → A} {j k : ℕ} (h : Gives m T e₀ L X j)
    (hf : ∀ v T', Tracked T' e₀ L → Ext T T' e₀ → Reads T' e₀ v.id X j → Gives (fun e => f e v) T' e₀ L Z k) :
    Gives (fun e => m e >>= f e) T e₀ L Z k := by
  obtain ⟨v, T', hr, ht, hx, hv, -⟩ := h
  obtain ⟨w, T'', hr', ht', hx', hw, hl⟩ := hf v T' ht hx hv
  refine ⟨w, T'', fun e => ?_, ht', hx.trans hx', hw, hl⟩
  rw [run_then (hr e)]
  exact hr' e

theorem run_val {β : Type} {s : List ℕ} {v : Var s} {X : E → A} {m : ℕ} (hT : Tracked T e₀ L)
    (h : Reads T e₀ v.id X m) (f : A → TapeOf A β) (e : E) :
    (val v >>= f).run (T e) = (f (X e)).run (T e) := by
  have hi : v.id < (T e).size := by rw [hT.size]; exact h.lt
  have : ((T e)[v.id]?.map (·.value)).getD default = X e := by
    rw [← h.value, nodeValue, getElem?_pos (T e) v.id hi, getElem!_pos (T e) v.id hi]; rfl
  rw [← this]; rfl

/-- An operation with two inputs. -/
theorem gives₂ {s : List ℕ} (hT : Tracked T e₀ L) {a b k p q : ℕ} {X Y Z : E → A} (ha : Reads T e₀ a X p)
    (hb : Reads T e₀ b Y q) {m : E → TapeOf A (Var s)} (u v : E → A → A)
    (hm : ∀ e, (m e).run (T e) = (record (Z e) #[a, b] fun g => #[u e g, v e g] : TapeOf A (Var s)).run (T e))
    (hZ : Smooth Z e₀ k) (hu : ∀ g, Buffer.size g = k → Buffer.size (u e₀ g) = p)
    (hv : ∀ g, Buffer.size g = k → Buffer.size (v e₀ g) = q)
    (h : ∀ g, Buffer.size g = k →
      pair k g (dd Z e₀) = pair p (u e₀ g) (dd X e₀) + pair q (v e₀ g) (dd Y e₀)) :
    Gives m T e₀ L Z k := by
  obtain ⟨h1, h2, h3⟩ := hT.push (L' := L) (fun e => ⟨Z e, #[a, b], fun g => #[u e g, v e g]⟩) hZ
    (Nat.le_succ_of_le hT.leaves) (fun _ _ => Iff.rfl)
    (fun h => absurd h (not_lt.mpr hT.leaves)) (by simp)
    (by have := ha.lt; have := hb.lt; simp; omega)
    (fun g hg => ⟨by simp [ha.value, hb.value, ha.smooth.size, hb.smooth.size, hu g hg, hv g hg], fun _ => by
      rw [h g hg]
      simp only [List.zip_cons_cons, List.map_cons, List.zip_nil_right, List.map_nil, total,
        ha.value, hb.value, ha.smooth.size, hb.smooth.size]
      exact congrArg _ (add_zero _).symm⟩)
  exact ⟨⟨(T e₀).size⟩, _, fun e => by rw [hm e, ← hT.size e]; rfl, h1, h2, h3, by simp⟩

/-- An operation with one input. -/
theorem gives₁ {s : List ℕ} (hT : Tracked T e₀ L) {a k p : ℕ} {X Z : E → A} (ha : Reads T e₀ a X p)
    {m : E → TapeOf A (Var s)} (u : E → A → A)
    (hm : ∀ e, (m e).run (T e) = (record (Z e) #[a] fun g => #[u e g] : TapeOf A (Var s)).run (T e))
    (hZ : Smooth Z e₀ k) (hu : ∀ g, Buffer.size g = k → Buffer.size (u e₀ g) = p)
    (h : ∀ g, Buffer.size g = k → pair k g (dd Z e₀) = pair p (u e₀ g) (dd X e₀)) :
    Gives m T e₀ L Z k := by
  obtain ⟨h1, h2, h3⟩ := hT.push (L' := L) (fun e => ⟨Z e, #[a], fun g => #[u e g]⟩) hZ
    (Nat.le_succ_of_le hT.leaves) (fun _ _ => Iff.rfl)
    (fun h => absurd h (not_lt.mpr hT.leaves)) (by simp)
    (by have := ha.lt; simp; omega)
    (fun g hg => ⟨by simp [ha.value, ha.smooth.size, hu g hg], fun _ => by
      rw [h g hg]
      simp only [List.zip_cons_cons, List.map_cons, List.zip_nil_right, List.map_nil, total,
        ha.value, ha.smooth.size]
      exact (add_zero _).symm⟩)
  exact ⟨⟨(T e₀).size⟩, _, fun e => by rw [hm e, ← hT.size e]; rfl, h1, h2, h3, by simp⟩

/-- An operation with three inputs. -/
theorem gives₃ {s : List ℕ} (hT : Tracked T e₀ L) {a b c k p q r : ℕ} {X Y W Z : E → A} (ha : Reads T e₀ a X p)
    (hb : Reads T e₀ b Y q) (hc : Reads T e₀ c W r) {m : E → TapeOf A (Var s)} (u v w : E → A → A)
    (hm : ∀ e, (m e).run (T e) =
      (record (Z e) #[a, b, c] fun g => #[u e g, v e g, w e g] : TapeOf A (Var s)).run (T e))
    (hZ : Smooth Z e₀ k) (hu : ∀ g, Buffer.size g = k → Buffer.size (u e₀ g) = p)
    (hv : ∀ g, Buffer.size g = k → Buffer.size (v e₀ g) = q)
    (hw : ∀ g, Buffer.size g = k → Buffer.size (w e₀ g) = r)
    (h : ∀ g, Buffer.size g = k → pair k g (dd Z e₀) =
      pair p (u e₀ g) (dd X e₀) + (pair q (v e₀ g) (dd Y e₀) + pair r (w e₀ g) (dd W e₀))) :
    Gives m T e₀ L Z k := by
  obtain ⟨h1, h2, h3⟩ := hT.push (L' := L) (fun e => ⟨Z e, #[a, b, c], fun g => #[u e g, v e g, w e g]⟩) hZ
    (Nat.le_succ_of_le hT.leaves) (fun _ _ => Iff.rfl)
    (fun h => absurd h (not_lt.mpr hT.leaves)) (by simp)
    (by have := ha.lt; have := hb.lt; have := hc.lt; simp; omega)
    (fun g hg => ⟨by simp [ha.value, hb.value, hc.value, ha.smooth.size, hb.smooth.size, hc.smooth.size,
      hu g hg, hv g hg, hw g hg], fun _ => by
      rw [h g hg]
      simp only [List.zip_cons_cons, List.map_cons, List.zip_nil_right, List.map_nil, total,
        ha.value, hb.value, hc.value, ha.smooth.size, hb.smooth.size, hc.smooth.size]
      exact congrArg _ (congrArg _ (add_zero _).symm)⟩)
  exact ⟨⟨(T e₀).size⟩, _, fun e => by rw [hm e, ← hT.size e]; rfl, h1, h2, h3, by simp⟩

theorem smooth_const (c : A) : Smooth (fun _ : E => c) e₀ (Buffer.size c) :=
  ⟨fun _ => rfl, fun _ _ => differentiableAt_const _⟩

theorem pair_const (c g : A) (m : ℕ) : pair m g (dd (fun _ : E => c) e₀) = 0 :=
  sum_eq_zero fun j _ => by rw [dd, fderiv_const_apply, smul_zero]

/-- A constant: it reads nothing, and no gradient is asked of it. -/
theorem gives_const {s : List ℕ} (hT : Tracked T e₀ L) (c : A) (f : A → Array A) :
    Gives (fun _ => (record c #[] f : TapeOf A (Var s))) T e₀ L (fun _ => c) (Buffer.size c) := by
  obtain ⟨h1, h2, h3⟩ := hT.push (L' := L) (fun _ => ⟨c, #[], f⟩) (smooth_const c)
    (Nat.le_succ_of_le hT.leaves) (fun _ _ => Iff.rfl)
    (fun _ => rfl) (fun _ _ g => pair_const c g _) (by simp) (fun _ _ => ⟨by simp, by simp⟩)
  exact ⟨⟨(T e₀).size⟩, _, fun e => by rw [← hT.size e]; rfl, h1, h2, h3, by simp⟩

/-! ## The operations of the block -/

section ops
variable {W X Y B : E → A}

theorem gives_linear {n o i : ℕ} {w : Var [o, i]} {x : Var [n, i]} (hT : Tracked T e₀ L)
    (hw : Reads T e₀ w.id W (o * i)) (hx : Reads T e₀ x.id X (n * i)) :
    Gives (fun _ => linear w x) T e₀ L
      (fun e => (Backend.linear (T := Buf A) (o := o) (i := i) (n := n) ⟨W e⟩ ⟨X e⟩).data) (n * o) :=
  have h := linear_adjoint (n := n) (o := o) (i := i) hw.smooth hx.smooth
  gives₂ hT hw hx
    (fun e g => mm o n i (fun c r => at! g (r * o + c)) (fun r l => at! (X e) (r * i + l)))
    (fun e g => mm n o i (fun r c => at! g (r * o + c)) (fun c l => at! (W e) (c * i + l)))
    (fun e => by unfold linear; rw [run_val hT hw, run_val hT hx]; rfl) h.1
    (fun _ _ => size_tabulate _ _ _) (fun _ _ => size_tabulate _ _ _) fun g _ => h.2 g

theorem gives_scores {n m k : ℕ} {q : Var [n, k]} {kk : Var [m, k]} (hT : Tracked T e₀ L)
    (hq : Reads T e₀ q.id X (n * k)) (hk : Reads T e₀ kk.id Y (m * k)) :
    Gives (fun _ => scores q kk) T e₀ L
      (fun e => (Backend.scores (T := Buf A) (n := n) (m := m) (k := k) ⟨X e⟩ ⟨Y e⟩).data) (n * m) :=
  have h := scores_adjoint (n := n) (m := m) (k := k) hq.smooth hk.smooth
  gives₂ hT hq hk
    (fun e g => mm n m k (fun r c => at! g (r * m + c)) (fun c l => at! (Y e) (c * k + l)))
    (fun e g => mm m n k (fun c r => at! g (r * m + c)) (fun r l => at! (X e) (r * k + l)))
    (fun e => by unfold scores; rw [run_val hT hq, run_val hT hk]; rfl) h.1
    (fun _ _ => size_tabulate _ _ _) (fun _ _ => size_tabulate _ _ _) fun g _ => h.2 g

theorem gives_mix {n m d : ℕ} {a : Var [n, m]} {v : Var [m, d]} (hT : Tracked T e₀ L)
    (ha : Reads T e₀ a.id X (n * m)) (hv : Reads T e₀ v.id Y (m * d)) :
    Gives (fun _ => mix a v) T e₀ L
      (fun e => (Backend.mix (T := Buf A) (n := n) (m := m) (d := d) ⟨X e⟩ ⟨Y e⟩).data) (n * d) :=
  have h := mix_adjoint (n := n) (m := m) (d := d) ha.smooth hv.smooth
  gives₂ hT ha hv
    (fun e g => mm n d m (fun r c => at! g (r * d + c)) (fun c l => at! (Y e) (l * d + c)))
    (fun e g => mm m n d (fun l r => at! (X e) (r * m + l)) (fun r c => at! g (r * d + c)))
    (fun e => by unfold mix; rw [run_val hT ha, run_val hT hv]; rfl) h.1
    (fun _ _ => size_tabulate _ _ _) (fun _ _ => size_tabulate _ _ _) fun g _ => h.2 g

theorem gives_softmaxRows {n m : ℕ} {x : Var [n, m]} (s : ℝ) (hT : Tracked T e₀ L)
    (hx : Reads T e₀ x.id X (n * m)) :
    Gives (fun _ => softmaxRows s x) T e₀ L
      (fun e => (Backend.softmaxRows (T := Buf A) (n := n) (m := m) s ⟨X e⟩).data) (n * m) :=
  have h := softmaxRows_adjoint (n := n) (m := m) s hx.smooth
  gives₁ hT hx
    (fun e g =>
      let y := Buf.softmaxRows n m s (X e)
      let dots : A := tabulate n 1 fun r _ => sumTo m fun l => at! g (r * m + l) * at! y (r * m + l)
      tabulate n m fun r c => at! y (r * m + c) * (at! g (r * m + c) - at! dots (r * 1 + 0)) / s)
    (fun e => by unfold softmaxRows; rw [run_val hT hx]; rfl) h.1
    (fun _ _ => size_tabulate _ _ _) fun g _ => h.2 g

theorem gives_add {s : List ℕ} {m : ℕ} {a b : Var s} (hT : Tracked T e₀ L) (ha : Reads T e₀ a.id X m)
    (hb : Reads T e₀ b.id Y m) :
    Gives (fun _ => add a b) T e₀ L
      (fun e => (Backend.add (T := Buf A) (s := s) ⟨X e⟩ ⟨Y e⟩).data) m :=
  have h := add_adjoint ha.smooth hb.smooth
  gives₂ hT ha hb (fun _ g => g) (fun _ g => g)
    (fun e => by unfold add; rw [run_val hT ha, run_val hT hb]; rfl) h.1
    (fun _ h => h) (fun _ h => h) fun g _ => h.2 g

theorem gives_addBias {n o : ℕ} {x : Var [n, o]} {b : Var [o]} (hT : Tracked T e₀ L)
    (hx : Reads T e₀ x.id X (n * o)) (hb : Reads T e₀ b.id B o) :
    Gives (fun _ => addBias x b) T e₀ L
      (fun e => (Backend.addBias (T := Buf A) (n := n) (o := o) ⟨X e⟩ ⟨B e⟩).data) (n * o) :=
  have h := addBias_adjoint (n := n) (o := o) hx.smooth hb.smooth
  gives₂ hT hx hb (fun _ g => g) (fun _ g => ofFn o fun c => sumTo n fun r => at! g (r * o + c))
    (fun e => by unfold addBias; rw [run_val hT hx, run_val hT hb]; rfl) h.1
    (fun _ h => h) (fun _ _ => size_ofFn _ _) fun g _ => h.2 g

theorem gives_relu {s : List ℕ} {m : ℕ} {x : Var s} (hT : Tracked T e₀ L) (hx : Reads T e₀ x.id X m)
    (h0 : ∀ j < m, at! (X e₀) j ≠ 0) :
    Gives (fun _ => relu x) T e₀ L (fun e => (Backend.relu (T := Buf A) (s := s) ⟨X e⟩).data) m :=
  have h := relu_adjoint hx.smooth h0
  gives₁ hT hx (fun e g => zipWith (fun g v => if 0 < v then g else 0) g (X e))
    (fun e => by unfold relu; rw [run_val hT hx]; rfl) h.1
    (fun _ h => (size_zipWith _ _ _).trans h) h.2

theorem gives_mse {s : List ℕ} {m : ℕ} {y : Var s} (target : A) (hT : Tracked T e₀ L)
    (hy : Reads T e₀ y.id Y m) :
    Gives (fun _ => mse y target) T e₀ L (fun e => ofFn 1 fun _ => meanSquare (Y e) target) 1 :=
  have h := mse_adjoint target hy.smooth
  gives₁ hT hy
    (fun e g => map (· * ((2 : ℕ) * at! g 0 / (size (Y e) : ℕ))) (zipWith (· - ·) (Y e) target))
    (fun e => by unfold mse; rw [run_val hT hy]) h.1
    (fun _ _ => by rw [size_map, size_zipWith, hy.smooth.size]) fun g _ => h.2 g

end ops

/-! ## The block -/

section block
variable {d k h n : ℕ}

/-- What the block's ReLU reads. -/
def preRelu (blk : BlockT (Buf A) d k h) (scale : ℝ) (xs : Buf A [n, d]) : Buf A [n, h] :=
  Backend.addBias (Backend.linear blk.w₁ (Backend.add xs (Backend.mix (Backend.softmaxRows scale
    (Backend.scores (Backend.linear blk.wq xs) (Backend.linear blk.wk xs))) (Backend.linear blk.wv xs)))) blk.b₁

/-- The seven parameter tensors have the sizes their shapes say, and depend
differentiably on `e` at `e₀`. -/
structure SmoothBlock (blk : E → BlockT (Buf A) d k h) (e₀ : E) : Prop where
  wq : Smooth (fun e => (blk e).wq.data) e₀ (k * d)
  wk : Smooth (fun e => (blk e).wk.data) e₀ (k * d)
  wv : Smooth (fun e => (blk e).wv.data) e₀ (d * d)
  w₁ : Smooth (fun e => (blk e).w₁.data) e₀ (h * d)
  b₁ : Smooth (fun e => (blk e).b₁.data) e₀ h
  w₂ : Smooth (fun e => (blk e).w₂.data) e₀ (d * h)
  b₂ : Smooth (fun e => (blk e).b₂.data) e₀ d

/-- The block's program records the block: every node it adds is sound. -/
theorem gives_block {blk : E → BlockT (Buf A) d k h} {p : BlockV d k h} {scale : ℝ} {x : Var [n, d]}
    {xs : E → A} (hT : Tracked T e₀ L) (hq : Reads T e₀ p.wq.id (fun e => (blk e).wq.data) (k * d))
    (hk : Reads T e₀ p.wk.id (fun e => (blk e).wk.data) (k * d))
    (hv : Reads T e₀ p.wv.id (fun e => (blk e).wv.data) (d * d))
    (h₁ : Reads T e₀ p.w₁.id (fun e => (blk e).w₁.data) (h * d))
    (hb₁ : Reads T e₀ p.b₁.id (fun e => (blk e).b₁.data) h)
    (h₂ : Reads T e₀ p.w₂.id (fun e => (blk e).w₂.data) (d * h))
    (hb₂ : Reads T e₀ p.b₂.id (fun e => (blk e).b₂.data) d) (hx : Reads T e₀ x.id xs (n * d))
    (h0 : ∀ j < n * h, at! (preRelu (n := n) (blk e₀) scale ⟨xs e₀⟩).data j ≠ 0) :
    Gives (fun _ => p.run scale x) T e₀ L (fun e => ((blk e).run (n := n) scale ⟨xs e⟩).data) (n * d) := by
  unfold BlockV.run
  refine (gives_linear hT hq hx).bind fun qs T₁ t₁ e₁ r₁ => ?_
  refine (gives_linear t₁ (hk.ext e₁) (hx.ext e₁)).bind fun ks T₂ t₂ e₂ r₂ => ?_
  refine (gives_linear t₂ ((hv.ext e₁).ext e₂) ((hx.ext e₁).ext e₂)).bind fun vs T₃ t₃ e₃ r₃ => ?_
  have e₃' := (e₁.trans e₂).trans e₃
  refine (gives_scores t₃ ((r₁.ext e₂).ext e₃) (r₂.ext e₃)).bind fun sc T₄ t₄ e₄ r₄ => ?_
  refine (gives_softmaxRows scale t₄ r₄).bind fun pr T₅ t₅ e₅ r₅ => ?_
  refine (gives_mix t₅ r₅ ((r₃.ext e₄).ext e₅)).bind fun att T₆ t₆ e₆ r₆ => ?_
  have e₆' := ((e₃'.trans e₄).trans e₅).trans e₆
  refine (gives_add t₆ (hx.ext e₆') r₆).bind fun ys T₇ t₇ e₇ r₇ => ?_
  have e₇' := e₆'.trans e₇
  refine (gives_linear t₇ (h₁.ext e₇') r₇).bind fun l₁ T₈ t₈ e₈ r₈ => ?_
  refine (gives_addBias t₈ r₈ ((hb₁.ext e₇').ext e₈)).bind fun a₁ T₉ t₉ e₉ r₉ => ?_
  refine (gives_relu t₉ r₉ h0).bind fun hid U₁ u₁ f₁ s₁ => ?_
  have f₁' := (e₈.trans e₉).trans f₁
  refine (gives_linear u₁ ((h₂.ext e₇').ext f₁') s₁).bind fun l₂ U₂ u₂ f₂ s₂ => ?_
  refine (gives_addBias u₂ s₂ (((hb₂.ext e₇').ext f₁').ext f₂)).bind fun a₂ U₃ u₃ f₃ s₃ => ?_
  exact gives_add u₃ (((r₇.ext f₁').ext f₂).ext f₃) s₃

/-! ## Together -/

theorem total_eq_sum {M : Type*} [AddCommMonoid M] (n : ℕ) (f : ℕ → M) :
    total ((List.range n).map f) = ∑ i ∈ range n, f i := by
  induction n with
  | zero => rfl
  | succ n ih => rw [total_range_succ, ih, sum_range_succ]

/-- On a tracked tape whose last node is one number, `backward` gives the leaves the
gradient of that number. -/
theorem backward_tracked (hT : Tracked T e₀ L) {Z : E → A} {v : ℕ} (hv : Reads T e₀ v Z 1)
    (hl : v + 1 = (T e₀).size) :
    HasFDerivAt (fun e => at! (Z e) 0)
      (∑ i ∈ range L, pair (Buffer.size (nodeValue T i e₀)) (backward (T e₀))[i]! (dd (nodeValue T i) e₀)) e₀ := by
  have hs : Sound (fun v => ofFn (Buffer.size v) fun _ => 0) (zipWith (· + ·)) (T e₀)
      (fun i g => Buffer.size g = Buffer.size (nodeValue T i e₀))
      (fun i g => pair (Buffer.size (nodeValue T i e₀)) g (dd (nodeValue T i) e₀)) := by
    refine ⟨fun i _ => ⟨size_ofFn _ _, sum_eq_zero fun j hj => ?_⟩,
      fun i _ a b ha hb => ⟨(size_zipWith _ _ _).trans ha, ?_⟩, hT.earlier, hT.fits, hT.adjoint⟩
    · have : at! (ofFn (Buffer.size (nodeValue T i e₀)) fun _ => 0 : A) j = 0 := at_ofFn _ _ (mem_range.mp hj)
      exact (congrArg (· • _) this).trans (zero_smul _ _)
    · refine Eq.trans ?_ sum_add_distrib
      refine sum_congr rfl fun j hj => ?_
      rw [at_zipWith _ _ _ (by rw [ha]; exact mem_range.mp hj), add_smul]
  have hlast : (T e₀).size - 1 = v := by omega
  have hsz : ∀ e, Buffer.size (nodeValue T v e) = 1 := by rw [hv.value]; exact hv.smooth.size
  obtain ⟨-, -, he⟩ := backwardOf_sound hs (by omega) (one := ofFn 1 fun _ => 1) (by
    rw [hlast, hsz, size_ofFn])
  have h1 := hv.smooth.has (j := 0) one_pos
  refine h1.congr_fderiv ?_
  rw [hlast, hsz, hv.value] at he
  refine Eq.trans ?_ (he.trans ?_)
  · rw [pair, sum_range_one, at_ofFn _ _ one_pos, one_smul]
  · rw [pairing, total_eq_sum, ← Nat.add_sub_cancel' hT.leaves, sum_range_add]
    rw [sum_eq_zero (s := range ((T e₀).size - L)), add_zero]
    · refine sum_congr rfl fun i hi => ?_
      have hi := mem_range.mp hi
      have : isLeaf (T e₀) i = true := by
        rw [isLeaf, hT.leaf i hi]; rfl
      rw [this]; rfl
    · intro i hi
      have hi := mem_range.mp hi
      split
      · next h => exact hT.const (L + i) (by omega) (by omega) (Array.isEmpty_iff.mp h) _
      · rfl

/-- The empty tape. -/
theorem tracked_empty : Tracked (fun _ : E => (#[] : Array (NodeOf A))) e₀ 0 :=
  ⟨fun _ => rfl, fun i hi => absurd hi (Nat.not_lt_zero i), le_rfl, fun i hi => absurd hi (Nat.not_lt_zero i),
    fun i hi => absurd hi (Nat.not_lt_zero i), fun i hi => absurd hi (Nat.not_lt_zero i),
    fun i hi => absurd hi (Nat.not_lt_zero i), fun i hi => absurd hi (Nat.not_lt_zero i)⟩

/-- Recording one more leaf. -/
theorem Tracked.leaf_step (hT : Tracked T e₀ L) (hL : (T e₀).size = L) {X : E → A} {m : ℕ}
    (hX : Smooth X e₀ m) :
    Tracked (fun e => (T e).push (leafNode (X e))) e₀ (L + 1) ∧ Ext T (fun e => (T e).push (leafNode (X e))) e₀ ∧
      Reads (fun e => (T e).push (leafNode (X e))) e₀ (T e₀).size X m :=
  hT.push (fun e => leafNode (X e)) hX (by omega) (fun i hi => by omega) (fun _ => rfl)
    (fun h => by omega) (by simp [leafNode]) fun g _ => ⟨by simp [leafNode], by simp [leafNode]⟩

/-- **The gradient that training uses is the derivative of the loss.** Let the block's
seven parameter tensors depend differentiably on `e`. Then the loss that
`lossAndGrad` returns is differentiable at `e₀`, and its derivative is the returned
gradient paired with the derivatives of the tensors, entry by entry; provided that
no entry that the ReLU reads is exactly zero. -/
theorem lossAndGrad_hasFDerivAt (blk : E → BlockT (Buf A) d k h) (scale : ℝ) (xs : Buf A [n, d])
    (target : A) (hb : SmoothBlock blk e₀) (hx : Buffer.size xs.data = n * d)
    (h0 : ∀ j < n * h, at! (preRelu (blk e₀) scale xs).data j ≠ 0) :
    let g := (lossAndGrad (blk e₀) scale xs target).2.2
    HasFDerivAt (fun e => (lossAndGrad (blk e) scale xs target).2.1)
      (pair (k * d) g.wq.data (dd (fun e => (blk e).wq.data) e₀) +
        pair (k * d) g.wk.data (dd (fun e => (blk e).wk.data) e₀) +
        pair (d * d) g.wv.data (dd (fun e => (blk e).wv.data) e₀) +
        pair (h * d) g.w₁.data (dd (fun e => (blk e).w₁.data) e₀) +
        pair h g.b₁.data (dd (fun e => (blk e).b₁.data) e₀) +
        pair (d * h) g.w₂.data (dd (fun e => (blk e).w₂.data) e₀) +
        pair d g.b₂.data (dd (fun e => (blk e).b₂.data) e₀)) e₀ := by
  intro g
  -- the eight leaves
  obtain ⟨t₁, x₁, r₁⟩ := tracked_empty.leaf_step rfl hb.wq
  obtain ⟨t₂, x₂, r₂⟩ := t₁.leaf_step rfl hb.wk
  obtain ⟨t₃, x₃, r₃⟩ := t₂.leaf_step rfl hb.wv
  obtain ⟨t₄, x₄, r₄⟩ := t₃.leaf_step rfl hb.w₁
  obtain ⟨t₅, x₅, r₅⟩ := t₄.leaf_step rfl hb.b₁
  obtain ⟨t₆, x₆, r₆⟩ := t₅.leaf_step rfl hb.w₂
  obtain ⟨t₇, x₇, r₇⟩ := t₆.leaf_step rfl hb.b₂
  have hxs : Smooth (fun _ : E => xs.data) e₀ (n * d) :=
    ⟨fun _ => hx, fun j _ => differentiableAt_const _⟩
  obtain ⟨t₈, x₈, r₈⟩ := t₇.leaf_step rfl hxs
  have q₇ := r₇.ext x₈
  have q₆ := (r₆.ext x₇).ext x₈
  have q₅ := ((r₅.ext x₆).ext x₇).ext x₈
  have q₄ := (((r₄.ext x₅).ext x₆).ext x₇).ext x₈
  have q₃ := ((((r₃.ext x₄).ext x₅).ext x₆).ext x₇).ext x₈
  have q₂ := (((((r₂.ext x₃).ext x₄).ext x₅).ext x₆).ext x₇).ext x₈
  have q₁ := ((((((r₁.ext x₂).ext x₃).ext x₄).ext x₅).ext x₆).ext x₇).ext x₈
  -- the block and the loss
  let p : BlockV d k h := ⟨⟨0⟩, ⟨1⟩, ⟨2⟩, ⟨3⟩, ⟨4⟩, ⟨5⟩, ⟨6⟩⟩
  let x : Var [n, d] := ⟨7⟩
  obtain ⟨y, T₁, hy, u₁, f₁, ry, -⟩ := gives_block (p := p) (x := x) (scale := scale) t₈ q₁ q₂ q₃ q₄ q₅ q₆ q₇ r₈ h0
  obtain ⟨l, T₂, hl, u₂, f₂, rl, hlast⟩ := gives_mse target u₁ ry
  have hrun : ∀ e, (lossTape (blk e) scale xs target).run #[] = ((p, y, l), T₂ e) := by
    intro e
    rw [lossTape_run, run_then (hy e), run_then (hl e)]
    rfl
  have hloss : ∀ e, (lossAndGrad (blk e) scale xs target).2.1 =
      at! (ofFn 1 fun _ => meanSquare ((blk e).run scale xs).data target : A) 0 := by
    intro e
    rw [lossAndGrad_loss, at_ofFn _ _ one_pos]
  have hg : g = ⟨⟨(backward (T₂ e₀))[0]!⟩, ⟨(backward (T₂ e₀))[1]!⟩, ⟨(backward (T₂ e₀))[2]!⟩,
      ⟨(backward (T₂ e₀))[3]!⟩, ⟨(backward (T₂ e₀))[4]!⟩, ⟨(backward (T₂ e₀))[5]!⟩, ⟨(backward (T₂ e₀))[6]!⟩⟩ := by
    show (lossAndGrad (blk e₀) scale xs target).2.2 = _
    unfold lossAndGrad
    rw [hrun e₀]
  have hd := backward_tracked u₂ rl hlast
  simp only [hloss]
  refine hd.congr_fderiv ?_
  have f := f₁.trans f₂
  have hval : ∀ {i m : ℕ} {X : E → A}, Reads _ e₀ i X m → nodeValue T₂ i = X ∧ Smooth X e₀ m :=
    fun r => ⟨(r.ext f).value, r.smooth⟩
  rw [hg]
  simp only [sum_range_succ, sum_range_zero, zero_add]
  have v₀ := (hval q₁).1; have v₁ := (hval q₂).1; have v₂ := (hval q₃).1; have v₃ := (hval q₄).1
  have v₄ := (hval q₅).1; have v₅ := (hval q₆).1; have v₆ := (hval q₇).1; have v₇ := (hval r₈).1
  simp only [List.size_toArray, List.length_nil, Array.size_push, Nat.zero_add, Nat.reduceAdd] at v₀ v₁ v₂ v₃ v₄ v₅ v₆ v₇
  rw [v₀, v₁, v₂, v₃, v₄, v₅, v₆, v₇, hb.wq.size, hb.wk.size, hb.wv.size, hb.w₁.size, hb.b₁.size, hb.w₂.size,
    hb.b₂.size, hx, pair_const, add_zero]

/-! ## Along a line -/

/-- `w + t v`, entry by entry. -/
def line (w v : Array ℝ) (t : ℝ) : Array ℝ := zipWith (fun a b => a + t * b) w v

theorem line_zero (w v : Array ℝ) : line w v 0 = w := by
  have hs : (line w v 0).size = w.size := size_zipWith (A := Array ℝ) _ w v
  refine Array.ext hs fun i h1 h2 => ?_
  have := at_zipWith (fun a b => a + (0 : ℝ) * b) w v h2
  rw [zero_mul, add_zero] at this
  change (line w v 0)[i]! = w[i]! at this
  rwa [getElem!_pos _ i h1, getElem!_pos _ i h2] at this

theorem smooth_line (w v : Array ℝ) {m : ℕ} (hw : w.size = m) :
    Smooth (line w v) (0 : ℝ) m ∧ ∀ g : Array ℝ, pair m g (dd (line w v) 0) 1 = ∑ j ∈ range m, g[j]! * v[j]! := by
  have h := Smooth.of_has (Z := line w v) (e₀ := (0 : ℝ)) (m := m)
    (D := fun j => ContinuousLinearMap.toSpanSingleton ℝ v[j]!)
    (fun t => (size_zipWith _ _ _).trans hw) (fun j hj => by
      have : (fun t => at! (line w v t) j) = fun t => w[j]! + t * v[j]! :=
        funext fun t => at_zipWith _ _ _ (by show j < w.size; omega)
      rw [this]
      have hd := ((hasDerivAt_id (0 : ℝ)).mul_const v[j]!).const_add w[j]!
      rw [one_mul] at hd
      exact hd)
  refine ⟨h.1, fun g => ?_⟩
  rw [h.2, pair, _root_.sum_apply]
  refine sum_congr rfl fun j _ => ?_
  rw [_root_.smul_apply, ContinuousLinearMap.toSpanSingleton_apply, one_smul]
  rfl

/-- The block with parameters `blk + t · dir`. -/
def lineBlock (blk dir : BlockT (Buf (Array ℝ)) d k h) (t : ℝ) : BlockT (Buf (Array ℝ)) d k h :=
  ⟨⟨line blk.wq.data dir.wq.data t⟩, ⟨line blk.wk.data dir.wk.data t⟩, ⟨line blk.wv.data dir.wv.data t⟩,
    ⟨line blk.w₁.data dir.w₁.data t⟩, ⟨line blk.b₁.data dir.b₁.data t⟩, ⟨line blk.w₂.data dir.w₂.data t⟩,
    ⟨line blk.b₂.data dir.b₂.data t⟩⟩

/-- `Σ_j g_j v_j` over `m` entries. -/
def inner (m : ℕ) (g v : Array ℝ) : ℝ := ∑ j ∈ range m, g[j]! * v[j]!

/-- **The slope of the loss along any change `dir` of the parameters is the inner
product of the gradient that `lossAndGrad` returns with `dir`.** With `dir` one at a
single entry and zero elsewhere, this is the partial derivative that
`proofformer-train` estimates by a finite difference. -/
theorem lossAndGrad_directional (blk dir : BlockT (Buf (Array ℝ)) d k h) (scale : ℝ)
    (xs : Buf (Array ℝ) [n, d]) (target : Array ℝ) (hx : xs.data.size = n * d)
    (hwq : blk.wq.data.size = k * d) (hwk : blk.wk.data.size = k * d) (hwv : blk.wv.data.size = d * d)
    (hw₁ : blk.w₁.data.size = h * d) (hb₁ : blk.b₁.data.size = h) (hw₂ : blk.w₂.data.size = d * h)
    (hb₂ : blk.b₂.data.size = d) (h0 : ∀ j < n * h, (preRelu blk scale xs).data[j]! ≠ 0) :
    let g := (lossAndGrad blk scale xs target).2.2
    HasDerivAt (fun t => (lossAndGrad (lineBlock blk dir t) scale xs target).2.1)
      (inner (k * d) g.wq.data dir.wq.data + inner (k * d) g.wk.data dir.wk.data +
        inner (d * d) g.wv.data dir.wv.data + inner (h * d) g.w₁.data dir.w₁.data +
        inner h g.b₁.data dir.b₁.data + inner (d * h) g.w₂.data dir.w₂.data +
        inner d g.b₂.data dir.b₂.data) 0 := by
  have hz : lineBlock blk dir 0 = blk := by simp only [lineBlock, line_zero]
  have hsm : SmoothBlock (lineBlock blk dir) (0 : ℝ) :=
    ⟨(smooth_line _ _ hwq).1, (smooth_line _ _ hwk).1, (smooth_line _ _ hwv).1, (smooth_line _ _ hw₁).1,
      (smooth_line _ _ hb₁).1, (smooth_line _ _ hw₂).1, (smooth_line _ _ hb₂).1⟩
  have hd := (lossAndGrad_hasFDerivAt (lineBlock blk dir) scale xs target hsm hx (by rw [hz]; exact h0)).hasDerivAt
  rw [hz] at hd
  intro g
  refine hd.congr_deriv ?_
  simp only [_root_.add_apply]
  exact congr (congrArg _ (congr (congrArg _ (congr (congrArg _ (congr (congrArg _ (congr (congrArg _
    (congr (congrArg _ ((smooth_line _ _ hwq).2 _)) ((smooth_line _ _ hwk).2 _))) ((smooth_line _ _ hwv).2 _)))
    ((smooth_line _ _ hw₁).2 _))) ((smooth_line _ _ hb₁).2 _))) ((smooth_line _ _ hw₂).2 _)))
    ((smooth_line _ _ hb₂).2 _)

end block

end ProofFormer.AD
