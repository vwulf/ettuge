import LMProofProofs.Vjp

/-!
# The gradient that training uses is the derivative of the loss

`LMProof.Model.gradOf` records a decoder and its loss on ProofFormer's tape and walks
the tape backwards. Here it runs on real numbers. `gradOf_hasFDerivAt` says that what
it returns is the gradient of the loss, in Mathlib's sense (`HasFDerivAt`): let the
parameters depend on anything, differentiably; then the loss's derivative is the sum,
over all entries of all parameters, of the returned gradient's entry times that
entry's derivative.

Two facts make it up:

* **each operation** (`LMProofProofs.Vjp`): its backward map is the transpose of its
  derivative;
* **the wiring** (`ProofFormer.AD.backwardOf_sound`, core Lean): the backward pass adds
  these up correctly over the graph, in which the residual stream is read twice, a key
  head by several query heads, and a tied embedding table by both ends of the model.

It holds for any way to reach the weights that is `Sound`: `lossAndGradOf`, where every
parameter is trained (`lossAndGrad_hasFDerivAt`), and LoRA, where the base is constant
and the adapters are trained (`LMProofProofs.Lora`).

These are the definitions that training runs, at another number type: `Array ℝ` in
place of `FloatArray`. What is not covered is rounding, which `lmproof-model` tests
against finite differences.
-/

-- Each lemma would otherwise need its own list of the instances that it does not use.
set_option linter.unusedSectionVars false

noncomputable section

namespace LMProof.Model

open ProofFormer hiding pair
open ProofFormer.Buffer ProofFormer.AD Finset

variable {A : Type} [Inhabited A] [Buffer A ℝ] [LawfulBuffer A]
variable {E : Type*} [NormedAddCommGroup E] [NormedSpace ℝ E] {e₀ : E}
variable {T T' : E → Array (NodeOf A)} {L : ℕ}

/-! ## The operations on the tape -/

section ops
variable {W X K V : E → A}

theorem gives_linear {n o i : ℕ} {w x : Var []} (hT : Tracked T e₀ L) (hw : Reads T e₀ w.id W (o * i))
    (hx : Reads T e₀ x.id X (n * i)) :
    Gives (fun _ => linear n o i w x) T e₀ L (fun e => matNT n o i (X e) (W e)) (n * o) :=
  have h := matNT_adjoint (n := n) (o := o) (i := i) hw.smooth hx.smooth
  gives₂ hT hw hx (fun e g => matTN n o i g (X e)) (fun e g => matNN n o i g (W e))
    (fun e => by unfold linear; rw [run_val hT hw, run_val hT hx]) h.1
    (fun g _ => (matTN_spec (E := E) n o i g _ 0).1) (fun g _ => (matNN_spec (E := E) n o i g _ 0).1)
    fun g _ => h.2 g

theorem gives_embed {d vocab : ℕ} {ids : Array ℕ} {w : Var []} (hT : Tracked T e₀ L)
    (hw : Reads T e₀ w.id W (vocab * d)) (hi : ∀ r < ids.size, ids[r]! < vocab) :
    Gives (fun _ => embed d ids w) T e₀ L (fun e => embedRows d ids (W e)) (ids.size * d) :=
  have h := embed_adjoint ids hw.smooth hi
  gives₁ hT hw (fun e g => embedVjp d (size (W e)) ids g)
    (fun e => by unfold embed; rw [run_val hT hw]) h.1
    (fun g _ => by rw [hw.smooth.size]; exact h.2.1 g) fun g _ => by rw [hw.smooth.size]; exact h.2.2 g

theorem gives_rmsnorm {eps : ℝ} (he : 0 < eps) {rows d : ℕ} {x w : Var []} (hT : Tracked T e₀ L)
    (hx : Reads T e₀ x.id X (rows * d)) (hw : Reads T e₀ w.id W d) :
    Gives (fun _ => rmsnorm eps rows d x w) T e₀ L (fun e => (rmsnormRows eps rows d (X e) (W e)).1) (rows * d) :=
  have h := rmsnorm_adjoint he (rows := rows) hx.smooth hw.smooth
  gives₂ hT hx hw (fun e g => (rmsnormVjp rows d (X e) (W e) (rmsnormRows eps rows d (X e) (W e)).2 g).1)
    (fun e g => (rmsnormVjp rows d (X e) (W e) (rmsnormRows eps rows d (X e) (W e)).2 g).2)
    (fun e => by unfold rmsnorm; rw [run_val hT hx, run_val hT hw]) h.1
    (fun _ _ => size_tabulate _ _ _) (fun _ _ => size_ofFn _ _) fun g _ => h.2 g

theorem gives_rope (tbl : A × A) {rows n heads hd : ℕ} {x : Var []} (hT : Tracked T e₀ L)
    (hx : Reads T e₀ x.id X (rows * (heads * hd))) :
    Gives (fun _ => rope tbl rows n heads hd x) T e₀ L (fun e => rotate tbl 1 rows n heads hd (X e))
      (rows * (heads * hd)) :=
  have h := rotate_adjoint tbl (n := n) hx.smooth
  gives₁ hT hx (fun _ g => rotate tbl (-1) rows n heads hd g)
    (fun e => by unfold rope; rw [run_val hT hx]) h.1 (fun _ _ => size_tabulate _ _ _) fun g _ => h.2 g

theorem gives_attention {batch n nh nkv hd : ℕ} (hdvd : nh % nkv = 0) {q k v : Var []} (hT : Tracked T e₀ L)
    (hq : Reads T e₀ q.id X (batch * n * (nh * hd))) (hk : Reads T e₀ k.id K (batch * n * (nkv * hd)))
    (hv : Reads T e₀ v.id V (batch * n * (nkv * hd))) :
    Gives (fun _ => attention batch n nh nkv hd q k v) T e₀ L
      (fun e => (attentionRows batch n nh nkv hd (X e) (K e) (V e)).1) (batch * n * (nh * hd)) :=
  have h := attention_adjoint hdvd hq.smooth hk.smooth hv.smooth
  let G := fun e g => attentionVjp batch n nh nkv hd (X e) (K e) (V e)
    (attentionRows batch n nh nkv hd (X e) (K e) (V e)).2 g
  gives₃ hT hq hk hv (fun e g => (G e g).1) (fun e g => (G e g).2.1) (fun e g => (G e g).2.2)
    (fun e => by unfold attention; rw [run_val hT hq, run_val hT hk, run_val hT hv]) h.1
    (fun g _ => (h.2 g).1.1) (fun g _ => (h.2 g).1.2.1) (fun g _ => (h.2 g).1.2.2) fun g _ => (h.2 g).2

theorem gives_swiglu {m : ℕ} {g u : Var []} (hT : Tracked T e₀ L) (hg : Reads T e₀ g.id X m)
    (hu : Reads T e₀ u.id K m) :
    Gives (fun _ => swiglu g u) T e₀ L (fun e => swigluArr (X e) (K e)) m :=
  have h := swiglu_adjoint hg.smooth hu.smooth
  gives₂ hT hg hu (fun e dy => (swigluVjp (X e) (K e) dy).1) (fun e dy => (swigluVjp (X e) (K e) dy).2)
    (fun e => by unfold swiglu; rw [run_val hT hg, run_val hT hu]) h.1
    (fun _ _ => (size_ofFn _ _).trans (hg.smooth.size _)) (fun _ _ => (size_ofFn _ _).trans (hg.smooth.size _))
    fun g _ => h.2 g

theorem gives_plus {m : ℕ} {a b : Var []} (hT : Tracked T e₀ L) (ha : Reads T e₀ a.id X m)
    (hb : Reads T e₀ b.id K m) : Gives (fun _ => add a b) T e₀ L (fun e => zipWith (· + ·) (X e) (K e)) m :=
  have h := add_adjoint ha.smooth hb.smooth
  gives₂ hT ha hb (fun _ g => g) (fun _ g => g)
    (fun e => by unfold add; rw [run_val hT ha, run_val hT hb]) h.1 (fun _ h => h) (fun _ h => h) fun g _ => h.2 g

theorem gives_crossEntropy {rows vocab : ℕ} {targets : Array ℕ} (ht : ∀ r < rows, targets[r]! < vocab) {l : Var []}
    (hT : Tracked T e₀ L) (hl : Reads T e₀ l.id X (rows * vocab)) :
    Gives (fun _ => crossEntropy rows vocab targets l) T e₀ L
      (fun e => ofFn 1 fun _ => (crossEntropyRows rows vocab targets (X e)).1) 1 :=
  have h := crossEntropy_adjoint targets ht hl.smooth
  gives₁ hT hl
    (fun e g => crossEntropyVjp rows vocab targets (crossEntropyRows rows vocab targets (X e)).2 (at! g 0))
    (fun e => by unfold crossEntropy; rw [run_val hT hl]) h.1 (fun _ _ => size_tabulate _ _ _) fun g _ => h.2 g

end ops

/-! ## Programs -/

/-- Run on the tape `T e`, the program `m` adds nodes, keeps the tape tracked, and
returns a variable with `k` entries. -/
def Runs (m : TapeOf A (Var [])) (T : E → Array (NodeOf A)) (e₀ : E) (L k : ℕ) : Prop :=
  ∃ (v : Var []) (T' : E → Array (NodeOf A)) (Z : E → A), (∀ e, m.run (T e) = (v, T' e)) ∧
    Tracked T' e₀ L ∧ Ext T T' e₀ ∧ Reads T' e₀ v.id Z k

theorem Ext.refl (T : E → Array (NodeOf A)) : Ext T T e₀ := ⟨le_rfl, fun _ _ => rfl⟩

theorem runs_of_gives {m : TapeOf A (Var [])} {Z : E → A} {k : ℕ} (h : Gives (fun _ => m) T e₀ L Z k) :
    Runs m T e₀ L k :=
  have ⟨v, T', h1, h2, h3, h4, _⟩ := h
  ⟨v, T', Z, h1, h2, h3, h4⟩

theorem runs_pure {v : Var []} {Z : E → A} {k : ℕ} (hT : Tracked T e₀ L) (h : Reads T e₀ v.id Z k) :
    Runs (pure v) T e₀ L k := ⟨v, T, Z, fun _ => rfl, hT, Ext.refl T, h⟩

theorem Runs.bind {m : TapeOf A (Var [])} {f : Var [] → TapeOf A (Var [])} {j k : ℕ} (h : Runs m T e₀ L j)
    (hf : ∀ v T' Z, Tracked T' e₀ L → Ext T T' e₀ → Reads T' e₀ v.id Z j → Runs (f v) T' e₀ L k) :
    Runs (m >>= f) T e₀ L k := by
  obtain ⟨v, T', Z, hr, ht, hx, hv⟩ := h
  obtain ⟨w, T'', Z', hr', ht', hx', hw⟩ := hf v T' Z ht hx hv
  exact ⟨w, T'', Z', fun e => by rw [run_then (hr e)]; exact hr' e, ht', hx.trans hx', hw⟩

/-! ## The parameters by name -/

/-- The parameters of a model of `c.nLayers` layers. A tied model's head is its
embedding table. -/
def Config.Has (c : Config) : Param → Prop
  | .attnNorm i | .mlpNorm i | .proj i _ => i < c.nLayers
  | _ => True

/-- The way `w` to reach the weights is sound after the tape `T`: what it records
keeps the tape tracked and has the shape that `c` says. -/
structure WeightsOf.Sound (c : Config) (w : WeightsOf A) (rows : ℕ) (ids : Array ℕ) (T : E → Array (NodeOf A))
    (e₀ : E) (L : ℕ) : Prop where
  embed : ∀ T', Tracked T' e₀ L → Ext T T' e₀ → Runs (w.embed ids) T' e₀ L (rows * c.dModel)
  norm : ∀ p, c.Has p → p.isNorm → ∀ T', Tracked T' e₀ L → Ext T T' e₀ → Runs (w.norm (c.index p)) T' e₀ L c.dModel
  linear : ∀ p, c.Has p → ∀ o i, c.shape p = [o, i] → ∀ T' x X, Tracked T' e₀ L → Ext T T' e₀ →
    Reads T' e₀ x.id X (rows * i) → Runs (w.linear (c.index p) rows o i x) T' e₀ L (rows * o)

theorem WeightsOf.Sound.ext {c : Config} {w : WeightsOf A} {rows : ℕ} {ids : Array ℕ}
    (h : w.Sound c rows ids T e₀ L) (e : Ext T T' e₀) : w.Sound c rows ids T' e₀ L :=
  ⟨fun T' h1 h2 => h.embed T' h1 (e.trans h2), fun p h0 h1 T' h2 h3 => h.norm p h0 h1 T' h2 (e.trans h3),
    fun p h0 o i h1 T' x X h2 h3 => h.linear p h0 o i h1 T' x X h2 (e.trans h3)⟩

variable {c : Config} {eps : ℝ} {tbl : A × A} {w : WeightsOf A} {batch n : ℕ} {ids : Array ℕ}

/-- Everything that a layer records is sound. -/
theorem runs_layer (he : 0 < eps) (hdvd : c.nHeads % c.nKv = 0) {i : ℕ} (hi : i < c.nLayers) {x : Var []} {X : E → A}
    (hT : Tracked T e₀ L) (hw : w.Sound c (batch * n) ids T e₀ L) (hx : Reads T e₀ x.id X (batch * n * c.dModel)) :
    Runs (layerOf c eps tbl w batch n i x) T e₀ L (batch * n * c.dModel) := by
  unfold layerOf
  refine (hw.norm (.attnNorm i) hi rfl T hT (Ext.refl T)).bind fun g T₁ _ t₁ e₁ r₁ => ?_
  refine (runs_of_gives (gives_rmsnorm he t₁ (hx.ext e₁) r₁)).bind fun h T₂ _ t₂ e₂ r₂ => ?_
  have w₂ := (hw.ext e₁).ext e₂
  refine (w₂.linear (.proj i .q) hi _ _ rfl T₂ h _ t₂ (Ext.refl _) r₂).bind fun q₀ T₃ _ t₃ e₃ r₃ => ?_
  refine (runs_of_gives (gives_rope tbl t₃ r₃)).bind fun q T₄ _ t₄ e₄ r₄ => ?_
  have w₄ := (w₂.ext e₃).ext e₄
  refine (w₄.linear (.proj i .k) hi _ _ rfl T₄ h _ t₄ (Ext.refl _) ((r₂.ext e₃).ext e₄)).bind fun k₀ T₅ _ t₅ e₅ r₅ => ?_
  refine (runs_of_gives (gives_rope tbl t₅ r₅)).bind fun k T₆ _ t₆ e₆ r₆ => ?_
  have w₆ := (w₄.ext e₅).ext e₆
  refine (w₆.linear (.proj i .v) hi _ _ rfl T₆ h _ t₆ (Ext.refl _)
    ((((r₂.ext e₃).ext e₄).ext e₅).ext e₆)).bind fun v T₇ _ t₇ e₇ r₇ => ?_
  refine (runs_of_gives (gives_attention hdvd t₇ (((r₄.ext e₅).ext e₆).ext e₇) (r₆.ext e₇) r₇)).bind
    fun a T₈ _ t₈ e₈ r₈ => ?_
  have w₈ := (w₆.ext e₇).ext e₈
  refine (w₈.linear (.proj i .o) hi _ _ rfl T₈ a _ t₈ (Ext.refl _) r₈).bind fun o T₉ _ t₉ e₉ r₉ => ?_
  have x₉ := ((((((((hx.ext e₁).ext e₂).ext e₃).ext e₄).ext e₅).ext e₆).ext e₇).ext e₈).ext e₉
  refine (runs_of_gives (gives_plus t₉ x₉ r₉)).bind fun y U₀ _ u₀ f₀ s₀ => ?_
  have w₁₀ := (w₈.ext e₉).ext f₀
  refine (w₁₀.norm (.mlpNorm i) hi rfl U₀ u₀ (Ext.refl _)).bind fun g' U₁ _ u₁ f₁ s₁ => ?_
  refine (runs_of_gives (gives_rmsnorm he u₁ (s₀.ext f₁) s₁)).bind fun h' U₂ _ u₂ f₂ s₂ => ?_
  have w₁₂ := (w₁₀.ext f₁).ext f₂
  refine (w₁₂.linear (.proj i .gate) hi _ _ rfl U₂ h' _ u₂ (Ext.refl _) s₂).bind fun gt U₃ _ u₃ f₃ s₃ => ?_
  refine ((w₁₂.ext f₃).linear (.proj i .up) hi _ _ rfl U₃ h' _ u₃ (Ext.refl _) (s₂.ext f₃)).bind
    fun up U₄ _ u₄ f₄ s₄ => ?_
  refine (runs_of_gives (gives_swiglu u₄ (s₃.ext f₄) s₄)).bind fun m U₅ _ u₅ f₅ s₅ => ?_
  refine ((((w₁₂.ext f₃).ext f₄).ext f₅).linear (.proj i .down) hi _ _ rfl U₅ m _ u₅ (Ext.refl _) s₅).bind
    fun dn U₆ _ u₆ f₆ s₆ => ?_
  exact runs_of_gives (gives_plus u₆ (((((s₀.ext f₁).ext f₂).ext f₃).ext f₄).ext f₅ |>.ext f₆) s₆)

/-- Everything that the decoder records is sound. -/
theorem runs_forward (he : 0 < eps) (hdvd : c.nHeads % c.nKv = 0) (hT : Tracked T e₀ L)
    (hw : w.Sound c (batch * n) ids T e₀ L) :
    Runs (forwardOf c eps tbl w batch n ids) T e₀ L (batch * n * c.vocab) := by
  unfold forwardOf
  simp only [Std.Legacy.Range.forIn_eq_forIn_range', Std.Legacy.Range.size, Nat.sub_zero,
    Nat.add_sub_cancel, Nat.div_one, ← List.range_eq_range', bind_pure_comp, List.forIn_yield_eq_foldlM, id_map']
  have loop : ∀ (l : List ℕ) (_ : ∀ i ∈ l, i < c.nLayers) (x : Var []) (T' : E → Array (NodeOf A)) (X : E → A),
      Tracked T' e₀ L → Ext T T' e₀ → Reads T' e₀ x.id X (batch * n * c.dModel) →
      Runs (l.foldlM (fun x i => layerOf c eps tbl w batch n i x) x) T' e₀ L (batch * n * c.dModel) := by
    intro l
    induction l with
    | nil => intro _ x T' X t _ r; exact runs_pure t r
    | cons i l ih =>
      intro hl x T' X t e r
      rw [List.foldlM_cons]
      exact (runs_layer he hdvd (hl i (by simp)) t (hw.ext e) r).bind fun x' T'' _ t' e' r' =>
        ih (fun i hi => hl i (by simp [hi])) x' T'' _ t' (e.trans e') r'
  refine (hw.embed T hT (Ext.refl T)).bind fun x T₁ _ t₁ e₁ r₁ => ?_
  refine (loop _ (fun i hi => List.mem_range.1 hi) x T₁ _ t₁ e₁ r₁).bind fun y T₂ _ t₂ e₂ r₂ => ?_
  have w₂ := (hw.ext e₁).ext e₂
  refine (w₂.norm .finalNorm trivial rfl T₂ t₂ (Ext.refl _)).bind fun g T₃ _ t₃ e₃ r₃ => ?_
  refine (runs_of_gives (gives_rmsnorm he t₃ (r₂.ext e₃) r₃)).bind fun z T₄ _ t₄ e₄ r₄ => ?_
  exact ((w₂.ext e₃).ext e₄).linear .head trivial _ _ rfl T₄ z _ t₄ (Ext.refl _) r₄

/-! ## The leaves -/

theorem run_leaves_list (l : List A) (t : Array (NodeOf A)) :
    (l.mapM fun a => (record a #[] fun _ => #[] : TapeOf A (Var []))).run t =
      ((List.range l.length).map fun j => ⟨t.size + j⟩, t ++ (l.map leafNode).toArray) := by
  induction l generalizing t with
  | nil => simp; rfl
  | cons a l ih =>
    rw [List.mapM_cons]
    have h1 : (record a #[] fun _ => #[] : TapeOf A (Var [])).run t = (⟨t.size⟩, t.push (leafNode a)) := rfl
    rw [run_then h1, run_then (ih _)]
    show (_, _) = _
    refine Prod.ext ?_ (by simp)
    simp only [List.length_cons, List.range_succ_eq_map, List.map_cons, List.map_map, Array.size_push]
    congr 1
    refine List.map_congr_left fun j _ => ?_
    simp only [Function.comp_apply]
    congr 1; omega

theorem run_leaves (ps : Array A) : (leaves ps).run #[] = ((Array.range ps.size).map (⟨·⟩), ps.map leafNode) := by
  unfold leaves
  rw [Array.mapM_eq_mapM_toList, ← bind_pure_comp, run_then (run_leaves_list _ _)]
  show (_, _) = _
  refine Prod.ext ?_ ?_
  · apply Array.ext <;> simp
  · apply Array.ext' ; simp

theorem get_map_leaf (ps : Array A) {j : ℕ} (hj : j < ps.size) : (ps.map leafNode)[j]! = leafNode ps[j]! := by
  rw [getElem!_pos _ j (by simpa using hj), Array.getElem_map, getElem!_pos ps j hj]

/-- The tape of the parameters alone. -/
theorem tracked_leaves {P : E → Array A} {N : ℕ} {sz : ℕ → ℕ} (hN : ∀ e, (P e).size = N)
    (hP : ∀ j < N, Smooth (fun e => (P e)[j]!) e₀ (sz j)) :
    Tracked (fun e => (P e).map leafNode) e₀ N ∧
      ∀ j < N, Reads (fun e => (P e).map leafNode) e₀ j (fun e => (P e)[j]!) (sz j) := by
  have hv : ∀ j < N, nodeValue (fun e => (P e).map leafNode) j = fun e => (P e)[j]! := fun j hj =>
    funext fun e => by rw [nodeValue, get_map_leaf _ (by rw [hN]; exact hj)]; rfl
  have hsz : ((P e₀).map leafNode).size = N := by simp [hN]
  have hp : ∀ i < N, ((P e₀).map leafNode)[i]!.parents = #[] := fun i hi => by
    rw [get_map_leaf _ (by rw [hN]; exact hi)]; rfl
  refine ⟨⟨fun e => by simp [hN], fun i hi => ?_, hsz.ge, hp, fun i hi h => ?_, fun i hi x hx => ?_,
    fun i hi g _ x hx => ?_, fun i hi h => ?_⟩, fun j hj => ⟨by rw [hsz]; exact hj, hv j hj, hP j hj⟩⟩ <;>
    rw [hsz] at hi
  · rw [hv i hi, (hP i hi).size]; exact hP i hi
  · omega
  · rw [hp i hi] at hx; simp at hx
  · rw [hp i hi] at hx; simp at hx
  · exact absurd (hp i hi) h

/-! ## Together -/

/-- **The gradient that `gradOf` returns is the derivative of the loss.** Let the `N`
parameter arrays depend differentiably on `e`. Then the loss is differentiable at
`e₀`, and its derivative is the returned gradient paired with the derivatives of the
parameters, entry by entry. -/
theorem gradOf_hasFDerivAt (he : 0 < eps) (hdvd : c.nHeads % c.nKv = 0) (tbl : A × A)
    (w : Array (Var []) → WeightsOf A) {P : E → Array A} {N : ℕ} {sz : ℕ → ℕ} (hN : ∀ e, (P e).size = N)
    (hP : ∀ j < N, Smooth (fun e => (P e)[j]!) e₀ (sz j)) (targets : Array ℕ)
    (ht : ∀ r < batch * n, targets[r]! < c.vocab)
    (hw : ∀ (vs : Array (Var [])) (T : E → Array (NodeOf A)), Tracked T e₀ N →
      (∀ j < N, Reads T e₀ vs[j]!.id (fun e => (P e)[j]!) (sz j)) → (w vs).Sound c (batch * n) ids T e₀ N) :
    HasFDerivAt (fun e => (gradOf c eps tbl w (P e) batch n ids targets).1)
      (∑ j ∈ range N, pair (sz j) (gradOf c eps tbl w (P e₀) batch n ids targets).2[j]!
        (dd (fun e => (P e)[j]!) e₀)) e₀ := by
  obtain ⟨t₁, r₁⟩ := tracked_leaves hN hP
  let vs : Array (Var []) := (Array.range N).map (⟨·⟩)
  have hvs : ∀ j < N, vs[j]! = ⟨j⟩ := fun j hj => by simp [vs, hj]
  obtain ⟨y, T₂, Y, hy, t₂, e₂, r₂⟩ := runs_forward (tbl := tbl) he hdvd t₁
    (hw vs _ t₁ fun j hj => by rw [hvs j hj]; exact r₁ j hj)
  obtain ⟨l, T₃, hl, t₃, e₃, r₃, hlast⟩ := gives_crossEntropy ht t₂ r₂
  have hrun : ∀ e, gradOf c eps tbl w (P e) batch n ids targets =
      (at! (T₃ e)[l.id]!.value 0, vs.map fun p => (backward (T₃ e))[p.id]!) := by
    intro e
    unfold gradOf
    simp only
    rw [run_then ((run_leaves (P e)).trans (by rw [hN])), run_then (hy e), run_then (hl e)]
    rfl
  have hd := backward_tracked t₃ r₃ hlast
  have h1 : (fun e => (gradOf c eps tbl w (P e) batch n ids targets).1) = fun e =>
      at! (ofFn 1 fun _ => (crossEntropyRows (batch * n) c.vocab targets (Y e)).1 : A) 0 := by
    funext e
    rw [hrun e]
    exact congrArg (at! · 0) (congrFun r₃.value e)
  rw [h1]
  refine hd.congr_fderiv (sum_congr rfl fun j hj => ?_)
  have hj := mem_range.mp hj
  have hr := ((r₁ j hj).ext e₂).ext e₃
  rw [hr.value, hr.smooth.size, hrun e₀]
  congr 1
  simp [vs, hj]

/-! ## Every parameter trained -/

/-- The parameters in order, as a list. -/
theorem params_toList (c : Config) : c.params.toList = .embed :: ((List.range c.nLayers).flatMap fun i =>
    [.attnNorm i, .proj i .q, .proj i .k, .proj i .v, .proj i .o, .mlpNorm i, .proj i .gate, .proj i .up,
      .proj i .down]) ++ .finalNorm :: if c.tied then [] else [.head] := by
  have grow : ∀ (l : List ℕ) (a : Array Param), (l.foldl (fun out i => out ++ #[.attnNorm i, .proj i .q, .proj i .k,
      .proj i .v, .proj i .o, .mlpNorm i, .proj i .gate, .proj i .up, .proj i .down]) a).toList =
      a.toList ++ l.flatMap fun i => [.attnNorm i, .proj i .q, .proj i .k, .proj i .v, .proj i .o, .mlpNorm i,
        .proj i .gate, .proj i .up, .proj i .down] := by
    intro l
    induction l with
    | nil => intro a; simp
    | cons i l ih => intro a; rw [List.foldl_cons, ih]; simp
  unfold Config.params; buffer_loops
  cases c.tied <;> simp [grow]

/-- Entry `i · m + k` of `n` blocks of `m`. -/
theorem flatMap_get {β : Type} (f : ℕ → List β) {m : ℕ} (hf : ∀ i, (f i).length = m) {n i k : ℕ} (hi : i < n)
    (hk : k < m) : ((List.range n).flatMap f)[i * m + k]? = (f i)[k]? := by
  have hlen : ∀ n, ((List.range n).flatMap f).length = n * m := by
    intro n
    induction n with
    | zero => simp
    | succ n ih => rw [List.range_succ, List.flatMap_append, List.length_append, ih]; simp [hf, Nat.succ_mul]
  induction n with
  | zero => omega
  | succ n ih =>
    rw [List.range_succ, List.flatMap_append]
    by_cases h : i < n
    · rw [List.getElem?_append_left (by rw [hlen]; exact flat_lt h hk)]; exact ih h
    · have : i = n := by omega
      subst this
      rw [List.getElem?_append_right (by rw [hlen]; omega), hlen]
      simp

/-- `Config.index` finds the parameter, or for a tied head one of its shape. -/
theorem shape_index {p : Param} (h : c.Has p) :
    c.index p < c.params.size ∧ c.shape c.params[c.index p]! = c.shape p := by
  suffices ∃ q, c.params.toList[c.index p]? = some q ∧ c.shape q = c.shape p by
    obtain ⟨q, h1, h2⟩ := this
    obtain ⟨h3, h4⟩ := List.getElem?_eq_some_iff.mp h1
    have h3 : c.index p < c.params.size := by simpa using h3
    refine ⟨h3, ?_⟩
    rw [getElem!_pos c.params _ h3, ← h2, ← h4]; simp
  have hlen : ((List.range c.nLayers).flatMap fun i => ([.attnNorm i, .proj i .q, .proj i .k, .proj i .v, .proj i .o,
      .mlpNorm i, .proj i .gate, .proj i .up, .proj i .down] : List Param)).length = c.nLayers * 9 := by simp
  have inner : ∀ i < c.nLayers, ∀ k < 9, c.params.toList[1 + 9 * i + k]? = ([.attnNorm i, .proj i .q, .proj i .k,
      .proj i .v, .proj i .o, .mlpNorm i, .proj i .gate, .proj i .up, .proj i .down] : List Param)[k]? := by
    intro i hi k hk
    rw [params_toList, List.cons_append, show 1 + 9 * i + k = (i * 9 + k) + 1 by omega, List.getElem?_cons_succ,
      List.getElem?_append_left (by rw [hlen]; omega)]
    exact flatMap_get (m := 9) (fun i => ([.attnNorm i, .proj i .q, .proj i .k, .proj i .v, .proj i .o, .mlpNorm i,
      .proj i .gate, .proj i .up, .proj i .down] : List Param)) (fun _ => rfl) hi hk
  have last : ∀ k, c.params.toList[1 + 9 * c.nLayers + k]? =
      (.finalNorm :: if c.tied then [] else [.head] : List Param)[k]? := by
    intro k
    rw [params_toList, List.cons_append, show 1 + 9 * c.nLayers + k = (c.nLayers * 9 + k) + 1 by omega,
      List.getElem?_cons_succ, List.getElem?_append_right (by rw [hlen]; omega), hlen, Nat.add_sub_cancel_left]
  cases p with
  | embed => exact ⟨.embed, by rw [params_toList]; rfl, rfl⟩
  | attnNorm i => exact ⟨_, inner i h 0 (by omega), rfl⟩
  | mlpNorm i => exact ⟨_, inner i h 5 (by omega), rfl⟩
  | proj i p => cases p <;> exact ⟨_, inner i h _ (by decide), rfl⟩
  | finalNorm => exact ⟨_, last 0, rfl⟩
  | head =>
    cases ht : c.tied with
    | true => exact ⟨.embed, by rw [params_toList]; simp [Config.index, ht], rfl⟩
    | false =>
      refine ⟨.head, ?_, rfl⟩
      have := last 1
      simp only [ht] at this
      simp only [Config.index, ht]
      rw [show 2 + 9 * c.nLayers = 1 + 9 * c.nLayers + 1 by omega]
      exact this

theorem numel_one (n : ℕ) : numel [n] = n := by simp [numel]
theorem numel_two (o i : ℕ) : numel [o, i] = o * i := by simp [numel]

/-- The parameters have the shapes that `c.specs` lists, and depend differentiably on
`e` at `e₀`. -/
structure SmoothParams (c : Config) (P : E → Array A) (e₀ : E) : Prop where
  size : ∀ e, (P e).size = c.params.size
  smooth : ∀ j < c.params.size, Smooth (fun e => (P e)[j]!) e₀ (numel (c.shape c.params[j]!))

/-- **The gradient that training uses is the derivative of the loss.** Let the
decoder's parameters depend differentiably on `e`. Then the loss that `lossAndGradOf`
returns is differentiable at `e₀`, and its derivative is the returned gradient paired
with the derivatives of the parameters, entry by entry. The tokens and targets are
below `c.vocab`, the query heads come in whole groups, and RMSNorm's `ε` is positive;
the rotation tables can be any. -/
theorem lossAndGrad_hasFDerivAt (he : 0 < eps) (hdvd : c.nHeads % c.nKv = 0) (tbl : A × A) {P : E → Array A}
    (hP : SmoothParams c P e₀) (targets : Array ℕ) (hn : ids.size = batch * n)
    (hi : ∀ r < batch * n, ids[r]! < c.vocab) (ht : ∀ r < batch * n, targets[r]! < c.vocab) :
    HasFDerivAt (fun e => (lossAndGradOf c eps tbl (P e) batch n ids targets).1)
      (∑ j ∈ range c.params.size, pair (numel (c.shape c.params[j]!))
        (lossAndGradOf c eps tbl (P e₀) batch n ids targets).2[j]! (dd (fun e => (P e)[j]!) e₀)) e₀ := by
  refine gradOf_hasFDerivAt (sz := fun j => numel (c.shape c.params[j]!)) he hdvd tbl _ hP.size hP.smooth targets ht
    fun vs T hT hr => ?_
  have read : ∀ p, c.Has p → ∀ T', Ext T T' e₀ →
      Reads T' e₀ vs[c.index p]!.id (fun e => (P e)[c.index p]!) (numel (c.shape p)) := fun p hp T' e => by
    have := shape_index hp
    rw [← this.2]; exact (hr _ this.1).ext e
  refine ⟨fun T' t e => ?_, fun p hp hnorm T' t e => ?_, fun p hp o i hs T' x X t e r => ?_⟩
  · have := read .embed trivial T' e
    rw [show c.shape .embed = [c.vocab, c.dModel] from rfl, numel_two] at this
    rw [← hn]
    exact runs_of_gives (gives_embed t this (by rw [hn]; exact hi))
  · have := read p hp T' e
    rw [show c.shape p = [c.dModel] by cases p <;> simp_all [Param.isNorm, Config.shape], numel_one] at this
    exact runs_pure t this
  · have := read p hp T' e
    rw [hs, numel_two] at this
    exact runs_of_gives (gives_linear t this r)

/-! ## Along a line -/

/-- `ps + t · dir`, entry by entry. -/
def lineParams (ps dir : Array (Array ℝ)) (t : ℝ) : Array (Array ℝ) :=
  (Array.range ps.size).map fun j => line ps[j]! dir[j]! t

theorem size_lineParams (ps dir : Array (Array ℝ)) (t : ℝ) : (lineParams ps dir t).size = ps.size := by
  simp [lineParams]

theorem get_lineParams (ps dir : Array (Array ℝ)) (t : ℝ) {j : ℕ} (hj : j < ps.size) :
    (lineParams ps dir t)[j]! = line ps[j]! dir[j]! t := by
  rw [getElem!_pos _ j (by rw [size_lineParams]; exact hj)]
  simp [lineParams]

theorem lineParams_zero (ps dir : Array (Array ℝ)) : lineParams ps dir 0 = ps := by
  refine Array.ext (size_lineParams _ _ _) fun j h1 h2 => ?_
  have := get_lineParams ps dir 0 h2
  rwa [line_zero, getElem!_pos _ j h1, getElem!_pos ps j h2] at this

/-- **The slope of the loss along any change `dir` of the parameters is the inner
product of the gradient that `lossAndGradOf` returns with `dir`.** With `dir` one at a
single entry and zero elsewhere, this is the partial derivative that `lmproof-model`
estimates by a finite difference. -/
theorem lossAndGrad_directional (he : 0 < eps) (hdvd : c.nHeads % c.nKv = 0) (tbl : Array ℝ × Array ℝ)
    (ps dir : Array (Array ℝ)) (hs : ps.size = c.params.size)
    (hz : ∀ j < c.params.size, ps[j]!.size = numel (c.shape c.params[j]!)) (targets : Array ℕ)
    (hn : ids.size = batch * n) (hi : ∀ r < batch * n, ids[r]! < c.vocab)
    (ht : ∀ r < batch * n, targets[r]! < c.vocab) :
    HasDerivAt (fun t => (lossAndGradOf c eps tbl (lineParams ps dir t) batch n ids targets).1)
      (∑ j ∈ range c.params.size, inner (numel (c.shape c.params[j]!))
        (lossAndGradOf c eps tbl ps batch n ids targets).2[j]! dir[j]!) 0 := by
  have hl : ∀ j < c.params.size, (fun t => (lineParams ps dir t)[j]!) = line ps[j]! dir[j]! := fun j hj =>
    funext fun t => get_lineParams ps dir t (by omega)
  have hP : SmoothParams c (lineParams ps dir) (0 : ℝ) :=
    ⟨fun t => (size_lineParams _ _ _).trans hs, fun j hj => by rw [hl j hj]; exact (smooth_line _ _ (hz j hj)).1⟩
  have h := (lossAndGrad_hasFDerivAt he hdvd tbl hP targets hn hi ht).hasDerivAt
  rw [lineParams_zero] at h
  refine h.congr_deriv ?_
  rw [_root_.sum_apply]
  refine sum_congr rfl fun j hj => ?_
  have hj := mem_range.mp hj
  rw [hl j hj]
  exact (smooth_line _ _ (hz j hj)).2 _

end LMProof.Model
