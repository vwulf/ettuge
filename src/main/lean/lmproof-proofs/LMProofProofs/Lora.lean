import LMProof.Lora
import LMProofProofs.Decoder

/-!
# LoRA: the adapters' gradient is the derivative of the loss

`LMProof.Lora` freezes a decoder and trains a low-rank pair `A`, `B` for some of its
projections. The frozen weights are constants on the tape: they are given no gradient.
`lora_hasFDerivAt` says that leaving them out is right. What `gradOf` returns for the
adapters is the derivative of the fine-tuning loss with respect to the adapters.

The proof is `gradOf_hasFDerivAt` with another way to reach the weights: only the
lemmas for the four operations that involve a constant are new.
-/

-- Each lemma would otherwise need its own list of the instances that it does not use.
set_option linter.unusedSectionVars false

noncomputable section

namespace LMProof.Lora

open LMProof.Model
open ProofFormer hiding pair
open ProofFormer.Buffer ProofFormer.AD Finset

variable {A : Type} [Inhabited A] [Buffer A ℝ] [LawfulBuffer A]
variable {E : Type*} [NormedAddCommGroup E] [NormedSpace ℝ E] {e₀ : E}
variable {T : E → Array (NodeOf A)} {L : ℕ} {X : E → A}

/-! ## The operations with a constant -/

theorem gives_linearConst {n o i : ℕ} {W : A} {x : Var []} (hW : size W = o * i) (hT : Tracked T e₀ L)
    (hx : Reads T e₀ x.id X (n * i)) :
    Gives (fun _ => linearConst n o i W x) T e₀ L (fun e => matNT n o i (X e) W) (n * o) :=
  have h := matNT_const_adjoint (n := n) W hW hx.smooth
  gives₁ hT hx (fun _ g => matNN n o i g W) (fun e => by unfold linearConst; rw [run_val hT hx]) h.1
    (fun g _ => (matNN_spec (E := E) n o i g _ 0).1) fun g _ => h.2 g

/-- `k · x`: its transpose is `k · g`. -/
theorem scale_adjoint {m : ℕ} (k : ℝ) (hX : Smooth X e₀ m) :
    Smooth (fun e => Buffer.map (k * ·) (X e)) e₀ m ∧ ∀ g : A, size g = m →
      pair m g (dd (fun e => Buffer.map (k * ·) (X e)) e₀) = pair m (Buffer.map (k * ·) g) (dd X e₀) := by
  have h := Smooth.of_has (Z := fun e => Buffer.map (k * ·) (X e)) (e₀ := e₀) (m := m)
    (D := fun j => k • dd X e₀ j) (fun e => (size_map _ _).trans (hX.size e))
    (fun j hj => by
      have : (fun e => at! (Buffer.map (k * ·) (X e)) j) = fun e => k * at! (X e) j :=
        funext fun e => at_map _ _ (by rw [hX.size]; exact hj)
      rw [this]
      exact (hX.has hj).const_mul k)
  refine ⟨h.1, fun g hg => (h.2 g).trans (sum_congr rfl fun j hj => ?_)⟩
  rw [at_map _ _ (by rw [hg]; exact mem_range.mp hj), smul_smul, mul_comm]

theorem gives_scaleBy {m : ℕ} (k : ℝ) {x : Var []} (hT : Tracked T e₀ L) (hx : Reads T e₀ x.id X m) :
    Gives (fun _ => scaleBy k x) T e₀ L (fun e => Buffer.map (k * ·) (X e)) m :=
  have h := scale_adjoint k hx.smooth
  gives₁ hT hx (fun _ g => Buffer.map (k * ·) g) (fun e => by unfold scaleBy; rw [run_val hT hx]) h.1
    (fun _ hg => (size_map _ _).trans hg) h.2

theorem size_embedRows (d : ℕ) (ids : Array ℕ) (W : A) : size (embedRows d ids W) = ids.size * d :=
  size_tabulate _ _ _

/-! ## The adapted projections -/

variable {c : Config} {eps : ℝ} {tbl : A × A} {batch n : ℕ} {ids : Array ℕ}

/-- What the proof needs of the adapted projections: the sizes noted with each are
those of its weight. -/
def Fits (c : Config) (ts : Array Target) : Prop :=
  ∀ k < ts.size, c.shape c.params[ts[k]!.index]! = [ts[k]!.out, ts[k]!.inp]

/-- What every step of a loop keeps holds after it. -/
theorem forIn_keeps {β γ : Type} {Q : γ → Prop} (l : List β) (f : β → γ → Id (ForInStep γ)) (b : γ) (h : Q b)
    (hf : ∀ a ∈ l, ∀ b, Q b → Q (f a b).run.value) : Q (forIn (m := Id) l b f).run := by
  induction l generalizing b with
  | nil => exact h
  | cons a l ih =>
    rw [List.forIn_cons]
    have h1 := hf a (by simp) b h
    show Q (Id.run (match (f a b).run with | .done b => pure b | .yield b => forIn l b f))
    cases hs : (f a b).run with
    | done b' => rw [hs] at h1; exact h1
    | yield b' => rw [hs] at h1; exact ih b' h1 fun a ha => hf a (by simp [ha])

/-- `targets` picks projections with their sizes. -/
theorem targets_fits (c : Config) (l : LoraConfig) : Fits c (targets c l) := by
  have has : ∀ p ∈ c.params.toList, c.Has p := by
    intro p hp
    rw [params_toList] at hp
    simp only [List.cons_append, List.mem_cons, List.mem_append, List.mem_flatMap, List.mem_range,
      List.not_mem_nil, or_false] at hp
    rcases hp with rfl | ⟨i, hi, h⟩ | rfl | h
    · trivial
    · rcases h with rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl <;> exact hi
    · trivial
    · split at h <;> simp at h; subst h; trivial
  suffices ∀ t ∈ targets c l, c.shape c.params[t.index]! = [t.out, t.inp] by
    intro k hk
    rw [getElem!_pos _ k hk]
    exact this _ (Array.getElem_mem hk)
  unfold targets
  simp only [← Array.forIn_toList, bind_pure]
  refine forIn_keeps (Q := fun out : Array Target => ∀ t ∈ out, c.shape c.params[t.index]! = [t.out, t.inp]) _ _ _ (by simp)
    fun p hp out h => ?_
  split
  · split
    · split
      · rename_i o i hs
        intro t ht
        rcases Array.mem_push.mp ht with ht | rfl
        · exact h t ht
        · exact (shape_index (has _ hp)).2.trans hs
      · exact h
    · exact h
  · exact h

/-- The adapters `P e` in `specs` order, `A` then `B` for each target, depending
differentiably on `e` at `e₀`. -/
structure SmoothAdapters (rank : ℕ) (ts : Array Target) (P : E → Array A) (e₀ : E) : Prop where
  size : ∀ e, (P e).size = 2 * ts.size
  down : ∀ k < ts.size, Smooth (fun e => (P e)[2 * k]!) e₀ (rank * ts[k]!.inp)
  up : ∀ k < ts.size, Smooth (fun e => (P e)[2 * k + 1]!) e₀ (ts[k]!.out * rank)

/-- How many numbers adapter tensor `j` has. -/
def adapterSize (rank : ℕ) (ts : Array Target) (j : ℕ) : ℕ :=
  if j % 2 = 0 then rank * ts[j / 2]!.inp else ts[j / 2]!.out * rank

/-- These are the shapes under which `LMProof.Lora` names, initialises and saves the
adapters. -/
theorem adapterSize_eq (c : Config) (l : LoraConfig) :
    (specs c l).toList.map (fun s => numel s.2) =
      (List.range (2 * (targets c l).size)).map (adapterSize l.rank (targets c l)) := by
  have key : ∀ (ts : List Target) (f : Target → List (String × List ℕ)),
      (∀ t, (f t).map (fun s => numel s.2) = [l.rank * t.inp, t.out * l.rank]) →
      (ts.flatMap f).map (fun s => numel s.2) = (List.range (2 * ts.length)).map (adapterSize l.rank ts.toArray) := by
    intro ts f hf
    induction ts with
    | nil => simp
    | cons t ts ih =>
      rw [List.flatMap_cons, List.map_append, hf, ih, List.length_cons,
        show 2 * (ts.length + 1) = 2 * ts.length + 1 + 1 by ring, List.range_succ_eq_map, List.range_succ_eq_map]
      simp only [List.map_cons, List.map_map, List.cons_append, List.nil_append]
      congr 1
      congr 1
      refine List.map_congr_left fun j _ => ?_
      simp [adapterSize, show (j + 1 + 1) / 2 = j / 2 + 1 by omega, show (j + 1 + 1) % 2 = j % 2 by omega]
  have := key (targets c l).toList (fun t => [(s!"base_model.model.{t.module}.lora_A.weight", [l.rank, t.inp]),
    (s!"base_model.model.{t.module}.lora_B.weight", [t.out, l.rank])]) (fun t => by simp [numel_two])
  simpa [specs, Array.toList_flatMap] using this

/-- **LoRA's gradient is the derivative of the fine-tuning loss.** The base model is
fixed; let the adapters depend differentiably on `e`. Then the loss of the adapted
model is differentiable at `e₀`, and its derivative is the gradient that `gradOf`
returns for the adapters paired with their derivatives, entry by entry.
`targets_fits` gives `hts` for the projections that a `LoraConfig` names. -/
theorem lora_hasFDerivAt (he : 0 < eps) (hdvd : c.nHeads % c.nKv = 0) (tbl : A × A) (rank : ℕ) (scale : ℝ)
    {ts : Array Target} (hts : Fits c ts) {base : Array A}
    (hb : ∀ j < c.params.size, Buffer.size base[j]! = numel (c.shape c.params[j]!))
    {P : E → Array A} (hP : SmoothAdapters rank ts P e₀) (targets : Array ℕ) (hn : ids.size = batch * n)
    (ht : ∀ r < batch * n, targets[r]! < c.vocab) :
    HasFDerivAt (fun e => (gradOf c eps tbl (weightsOf c.dModel rank scale ts base) (P e) batch n ids targets).1)
      (∑ j ∈ range (2 * ts.size), pair (adapterSize rank ts j)
        (gradOf c eps tbl (weightsOf c.dModel rank scale ts base) (P e₀) batch n ids targets).2[j]!
        (dd (fun e => (P e)[j]!) e₀)) e₀ := by
  refine gradOf_hasFDerivAt (sz := adapterSize rank ts) he hdvd tbl _ hP.size (fun j hj => ?_) targets ht
    fun vs T hT hr => ?_
  · unfold adapterSize
    split
    · have := hP.down (j / 2) (by omega)
      rwa [show 2 * (j / 2) = j by omega] at this
    · have := hP.up (j / 2) (by omega)
      rwa [show 2 * (j / 2) + 1 = j by omega] at this
  have szb : ∀ p, c.Has p → Buffer.size base[c.index p]! = numel (c.shape p) := fun p hp => by
    have := shape_index hp
    rw [← this.2]; exact hb _ this.1
  refine ⟨fun T' t e => ?_, fun p hp hnorm T' t e => ?_, fun p hp o i hs T' x X t e r => ?_⟩
  · have := runs_of_gives (gives_const (s := []) t (embedRows c.dModel ids base[0]!) fun _ => #[])
    rw [size_embedRows, hn] at this
    exact this
  · have := runs_of_gives (gives_const (s := []) t base[c.index p]! fun _ => #[])
    rw [szb p hp, show c.shape p = [c.dModel] by cases p <;> simp_all [Param.isNorm, Config.shape], numel_one] at this
    exact this
  · have hW := szb p hp
    rw [hs, numel_two] at hW
    refine (runs_of_gives (gives_linearConst hW t r)).bind fun y T₁ _ t₁ e₁ r₁ => ?_
    split
    · exact runs_pure t₁ r₁
    · rename_i k hk
      obtain ⟨hk, hkj⟩ : ∃ h : k < ts.size, ts[k].index = c.index p := by
        rw [Array.findIdx?_eq_some_iff_getElem] at hk
        exact ⟨hk.1, by simpa using hk.2.1⟩
      have hfit := hts k hk
      rw [getElem!_pos ts k hk, hkj, (shape_index hp).2, hs] at hfit
      obtain ⟨ho, hi⟩ : o = ts[k]!.out ∧ i = ts[k]!.inp := by
        rw [getElem!_pos ts k hk]; simpa using hfit
      have ra := hr (2 * k) (by omega)
      have rb := hr (2 * k + 1) (by omega)
      rw [show adapterSize rank ts (2 * k) = rank * i by
        simp [adapterSize, hi]] at ra
      rw [show adapterSize rank ts (2 * k + 1) = o * rank by
        simp [adapterSize, ho, show (2 * k + 1) / 2 = k by omega, show (2 * k + 1) % 2 = 1 by omega]] at rb
      refine (runs_of_gives (gives_linear t₁ ((ra.ext e).ext e₁) (r.ext e₁))).bind fun xa T₂ _ t₂ e₂ r₂ => ?_
      refine (runs_of_gives (gives_linear t₂ (((rb.ext e).ext e₁).ext e₂) r₂)).bind fun xb T₃ _ t₃ e₃ r₃ => ?_
      refine (runs_of_gives (gives_scaleBy scale t₃ r₃)).bind fun s T₄ _ t₄ e₄ r₄ => ?_
      exact runs_of_gives (gives_plus t₄ (((r₁.ext e₂).ext e₃).ext e₄) r₄)

end LMProof.Lora
