import LMProofKv.Exact
import LMProofKv.Pool

/-!
# Where the blocks come from changes no answer

Two decoders side by side, any `Net`: the same weights, tokens and picker, but two lawful stores,
and any two settings of `Policy.ahead`. `Net.prefill_same`: they return the same logits
and the same state, for any `Choice` and for `exactTop`. So a pool of any size, with
any rule for what to keep, and hints any number of layers ahead, change only how long
decoding takes (`Net.prefill_pooled`). `LMProofKv.Exact` is about loading *every* block;
this is about loading any.

No law of `Float` is used: both sides do the same operations in the same order. Core
Lean only.
-/

namespace LMProofKv

open LMProof.Model LMProof.CacheExact LMProof.LastKVExact

section
variable {σ₁ σ₂ : Type} {m : Type → Type} [Monad m]
variable {H₁ : σ₁ → Contents FloatArray → Prop} {H₂ : σ₂ → Contents FloatArray → Prop}

/-- From states that hold the same blocks `K`, both return the same value and end in
states that hold the same blocks again, with `R` of the two. -/
def Twin (H₁ : σ₁ → Contents FloatArray → Prop) (H₂ : σ₂ → Contents FloatArray → Prop) {β : Type}
    (x₁ : StateT σ₁ m β) (x₂ : StateT σ₂ m β) (K : Contents FloatArray) (R : β → Contents FloatArray → Prop) : Prop :=
  ∀ s₁ s₂, H₁ s₁ K → H₂ s₂ K → ∃ a K' s₁' s₂',
    x₁ s₁ = pure (a, s₁') ∧ x₂ s₂ = pure (a, s₂') ∧ H₁ s₁' K' ∧ H₂ s₂' K' ∧ R a K'

theorem twin_pure {β : Type} {a : β} {K : Contents FloatArray} {R : β → Contents FloatArray → Prop} (h : R a K) :
    Twin (m := m) H₁ H₂ (pure a) (pure a) K R := fun s₁ s₂ h₁ h₂ => ⟨a, K, s₁, s₂, rfl, rfl, h₁, h₂, h⟩

/-- Two operations that give the same value and leave the blocks as they are. -/
theorem twin_gives {β : Type} {x₁ : StateT σ₁ m β} {x₂ : StateT σ₂ m β} {a : β} {K K' : Contents FloatArray}
    (h₁ : ∀ s, H₁ s K → Gives x₁ s a (H₁ · K')) (h₂ : ∀ s, H₂ s K → Gives x₂ s a (H₂ · K')) :
    Twin H₁ H₂ x₁ x₂ K fun b L => b = a ∧ L = K' := fun s₁ s₂ k₁ k₂ => by
  obtain ⟨t₁, e₁, g₁⟩ := h₁ s₁ k₁
  obtain ⟨t₂, e₂, g₂⟩ := h₂ s₂ k₂
  exact ⟨a, K', t₁, t₂, e₁, e₂, g₁, g₂, rfl, rfl⟩

variable [LawfulMonad m]

theorem twin_bind {β γ : Type} {x₁ : StateT σ₁ m β} {x₂ : StateT σ₂ m β} {f₁ : β → StateT σ₁ m γ} {f₂ : β → StateT σ₂ m γ}
    {K : Contents FloatArray} {R : β → Contents FloatArray → Prop} {R' : γ → Contents FloatArray → Prop}
    (h : Twin H₁ H₂ x₁ x₂ K R) (hf : ∀ a K', R a K' → Twin H₁ H₂ (f₁ a) (f₂ a) K' R') :
    Twin H₁ H₂ (x₁ >>= f₁) (x₂ >>= f₂) K R' := fun s₁ s₂ k₁ k₂ => by
  obtain ⟨a, K', t₁, t₂, e₁, e₂, g₁, g₂, r⟩ := h s₁ s₂ k₁ k₂
  rw [run_bind e₁, run_bind e₂]
  exact hf a K' r t₁ t₂ g₁ g₂

theorem twin_foldlM {β γ : Type} {f₁ : β → γ → StateT σ₁ m β} {f₂ : β → γ → StateT σ₂ m β}
    {R : β → Contents FloatArray → Prop} : ∀ (l : List γ),
    (∀ g ∈ l, ∀ b K, R b K → Twin H₁ H₂ (f₁ b g) (f₂ b g) K R) → ∀ b K, R b K →
      Twin H₁ H₂ (l.foldlM f₁ b) (l.foldlM f₂ b) K R
  | [], _, _, _, h => twin_pure h
  | g :: l, hf, b, K, h => by
    rw [List.foldlM_cons, List.foldlM_cons]
    exact twin_bind (hf g (by simp) b K h) fun b' K' h' => twin_foldlM l (fun g' hg => hf g' (by simp [hg])) b' K' h'

/-! ## Pickers -/

variable {S₁ : Store FloatArray σ₁ m} {S₂ : Store FloatArray σ₂ m}

/-- A pair of pickers that return the same blocks from two stores that hold the same,
and change neither. -/
def SamePicks (H₁ : σ₁ → Contents FloatArray → Prop) (H₂ : σ₂ → Contents FloatArray → Prop) (S₁ : Store FloatArray σ₁ m)
    (S₂ : Store FloatArray σ₂ m) (pick₁ : Picker FloatArray (StateT σ₁ m)) (pick₂ : Picker FloatArray (StateT σ₂ m)) : Prop :=
  ∀ y ix t K, ix.size = (K t).length →
    Twin H₁ H₂ (pick₁ y ix (S₁.reader t)) (pick₂ y ix (S₂.reader t)) K fun _ K' => K' = K

omit [LawfulMonad m] in
theorem twin_read (h₁ : Lawful S₁ H₁) (h₂ : Lawful S₂ H₂) {K : Contents FloatArray} {t i : Nat} (hi : i < (K t).length) :
    Twin H₁ H₂ (S₁.read t i) (S₂.read t i) K fun _ K' => K' = K := fun s₁ s₂ k₁ k₂ => by
  obtain ⟨a, K', t₁, t₂, e₁, e₂, g₁, g₂, r⟩ :=
    twin_gives (fun s h => h₁.read s K t i hi h) (fun s h => h₂.read s K t i hi h) s₁ s₂ k₁ k₂
  exact ⟨a, K', t₁, t₂, e₁, e₂, g₁, g₂, r.2⟩

omit [LawfulMonad m] in
theorem twin_hint (h₁ : Lawful S₁ H₁) (h₂ : Lawful S₂ H₂) (K : Contents FloatArray) (t u : Nat) (is js : List Nat) :
    Twin H₁ H₂ (S₁.hint t is) (S₂.hint u js) K fun _ K' => K' = K := fun s₁ s₂ k₁ k₂ => by
  obtain ⟨a, K', t₁, t₂, e₁, e₂, g₁, g₂, r⟩ :=
    twin_gives (fun s h => h₁.hint s K t is h) (fun s h => h₂.hint s K u js h) s₁ s₂ k₁ k₂
  exact ⟨a, K', t₁, t₂, e₁, e₂, g₁, g₂, r.2⟩

theorem choice_same (h₁ : Lawful S₁ H₁) (h₂ : Lawful S₂ H₂) (ch : Choice FloatArray) :
    SamePicks H₁ H₂ S₁ S₂ ch.picker ch.picker := by
  intro y ix t K hn
  unfold Choice.picker
  dsimp only
  have go : ∀ (l : List Nat), (∀ i ∈ l, i < ix.size) →
      Twin H₁ H₂ (l.mapM (S₁.read t)) (l.mapM (S₂.read t)) K fun _ K' => K' = K := by
    intro l
    induction l with
    | nil => intro _; rw [List.mapM_nil, List.mapM_nil]; exact twin_pure rfl
    | cons i l ih =>
      intro h
      rw [List.mapM_cons, List.mapM_cons]
      refine twin_bind (twin_read h₁ h₂ (by rw [← hn]; exact h i (by simp))) fun a K' e => ?_
      subst e
      exact twin_bind (ih fun j hj => h j (by simp [hj])) fun _ _ e => twin_pure e
  refine twin_bind (twin_hint h₁ h₂ K t t _ _) fun _ K' e => ?_
  subst e
  exact go _ fun i hi => by simpa using (List.mem_filter.1 hi).1

theorem exactTop_same (h₁ : Lawful S₁ H₁) (h₂ : Lawful S₂ H₂) (k : Nat) (also : Choice FloatArray) :
    SamePicks H₁ H₂ S₁ S₂ (exactTop k also) (exactTop k also) := by
  intro y ix t K hn
  have rd : ∀ i < ix.size, Twin H₁ H₂ (S₁.read t i) (S₂.read t i) K fun _ K' => K' = K :=
    fun i hi => twin_read h₁ h₂ (by rw [← hn]; exact hi)
  have se : ∀ (h : Nat) (todo : List (Nat × Float)), (∀ q ∈ todo, q.1 < ix.size) → ∀ (seen : List Float)
      (L : Loaded FloatArray),
      Twin H₁ H₂ (search y h k (S₁.read t) todo seen L) (search y h k (S₂.read t) todo seen L) K fun _ K' => K' = K := by
    intro h todo
    induction todo with
    | nil => intro _ seen L; exact twin_pure rfl
    | cons q todo ih =>
      intro hq seen L
      have ih := ih fun q' hq' => hq q' (by simp [hq'])
      unfold search
      split
      · exact twin_pure rfl
      · split
        · exact ih _ _
        · exact twin_bind (rd _ (hq q (by simp))) fun b K' e => by subst e; exact ih _ _
  unfold exactTop
  refine twin_bind (twin_hint h₁ h₂ K t t _ _) fun _ K' e => ?_
  subst e
  refine twin_bind (R := fun _ K₂ => K₂ = K') (twin_foldlM _ (fun i hi L K₂ e => ?_) _ _ rfl) fun L K₂ e => ?_
  · subst e
    exact twin_bind (rd i (by simpa using (List.mem_filter.1 hi).1)) fun _ _ e => twin_pure e
  subst e
  refine twin_bind (R := fun _ K₃ => K₃ = K₂) (twin_foldlM _ (fun h _ L K₃ e => ?_) _ _ rfl) fun _ _ e => twin_pure e
  subst e
  refine se h _ (fun q hq => ?_) _ _
  rw [ranked, List.mem_mergeSort, List.mem_map] at hq
  obtain ⟨⟨e, i⟩, h, rfl⟩ := hq
  rw [List.mk_mem_zipIdx_iff_getElem?] at h
  obtain ⟨hi, _⟩ := List.getElem?_eq_some_iff.1 h
  simpa using hi

/-! ## The decoder -/

variable {N : Net} {p : Policy}
  {pick₁ : Picker FloatArray (StateT σ₁ m)} {pick₂ : Picker FloatArray (StateT σ₂ m)}

/-- `p`, with another distance for fetching ahead. -/
def Policy.with (p : Policy) (ahead : Nat) : Policy := { p with ahead }

theorem push_same (h₁ : Lawful S₁ H₁) (h₂ : Lawful S₂ H₂) {t : Nat} (ht : t < p.streams) (bs : List (Block FloatArray))
    (ix : Array (Array (Entry FloatArray))) (K : Contents FloatArray) (h : Boxed N p K ix) :
    Twin H₁ H₂ (N.push p S₁ t ix bs) (N.push p S₂ t ix bs) K fun ix' K' => Boxed N p K' ix' :=
  twin_foldlM bs (R := fun ix K => Boxed N p K ix) (fun b _ ix K h =>
    twin_bind (twin_gives (fun s k => h₁.append s K t b k) (fun s k => h₂.append s K t b k)) fun _ K' e => by
      obtain ⟨_, rfl⟩ := e
      refine twin_pure ⟨by simp [h.size], fun t' ht' => ?_⟩
      rw [modify_get _ _ _ _ (by rw [h.size]; exact ht')]
      by_cases e : t = t'
      · subst e; simp [Contents.add, h.boxes t ht]
      · simp [Contents.add, e, Ne.symm e, h.boxes t' ht']) ix K h

/-- One token. -/
theorem step_same (h₁ : Lawful S₁ H₁) (h₂ : Lawful S₂ H₂) (hp : SamePicks H₁ H₂ S₁ S₂ pick₁ pick₂)
    (hr : ∀ i < N.layers, p.reads i < p.streams) (d₁ d₂ : Nat) (st : State) (K : Contents FloatArray)
    (h : Boxed N p K st.index) (t : Nat) :
    Twin H₁ H₂ (N.step (p.with d₁) S₁ pick₁ st t) (N.step (p.with d₂) S₂ pick₂ st t) K
      fun a K' => Boxed N p K' a.2.index := by
  unfold Net.step
  refine twin_bind (R := fun _ K' => K' = K) (twin_foldlM _ (fun i hi b K' e => ?_) _ _ rfl) fun b K' e => ?_
  · subst e
    unfold Net.layerStep
    refine twin_bind (twin_hint h₁ h₂ _ _ _ _ _) fun _ K₂ e => ?_
    subst e
    exact twin_bind (hp _ _ _ _ (h.length (hr i (by simpa using hi)))) fun _ _ e => twin_pure e
  · subst e
    dsimp only
    show Twin H₁ H₂ (if (st.len + 1) % p.chunk = 0 then _ else _) (if (st.len + 1) % p.chunk = 0 then _ else _) _ _
    split
    · refine twin_bind (R := fun ix K => Boxed N p K ix) (twin_foldlM _ (fun t' ht' ix K h => ?_) _ _ h) fun ix K h => ?_
      · exact push_same h₁ h₂ (List.mem_range.1 ht' : t' < p.streams) _ _ _ h
      · refine twin_bind (twin_gives (fun s k => h₁.commit s K k) (fun s k => h₂.commit s K k)) fun _ K' e => ?_
        obtain ⟨_, rfl⟩ := e
        exact twin_pure h
    · exact twin_pure h

/-- **Where the blocks come from changes no answer.** Two lawful stores that start
empty, two pickers that pick the same (`choice_same`, `exactTop_same`), and any two
distances for fetching ahead: after any prompt, the logits after every token and the
whole state are the same. -/
theorem Net.prefill_same (h₁ : Lawful S₁ H₁) (h₂ : Lawful S₂ H₂) (hp : SamePicks H₁ H₂ S₁ S₂ pick₁ pick₂)
    (hr : ∀ i < N.layers, p.reads i < p.streams) (d₁ d₂ : Nat) {s₁ : σ₁} {s₂ : σ₂} (k₁ : H₁ s₁ fun _ => [])
    (k₂ : H₂ s₂ fun _ => []) (ids : Array Nat) :
    ∃ a s₁' s₂', N.prefill (p.with d₁) S₁ pick₁ ids s₁ = pure (a, s₁') ∧
      N.prefill (p.with d₂) S₂ pick₂ ids s₂ = pure (a, s₂') := by
  obtain ⟨a, _, s₁', s₂', e₁, e₂, _⟩ := twin_foldlM (H₁ := H₁) (H₂ := H₂)
    (f₁ := fun (r : Array FloatArray × State) t => do
      let (l, st) ← N.step (p.with d₁) S₁ pick₁ r.2 t; return (r.1.push l, st))
    (f₂ := fun (r : Array FloatArray × State) t => do
      let (l, st) ← N.step (p.with d₂) S₂ pick₂ r.2 t; return (r.1.push l, st))
    (R := fun r K => Boxed N p K r.2.index) ids.toList
    (fun t _ r K h => twin_bind (step_same h₁ h₂ hp hr d₁ d₂ r.2 K h t) fun _ _ h => twin_pure h)
    (#[], .start N.layers p) (fun _ => []) empty_boxed s₁ s₂ k₁ k₂
  exact ⟨a, s₁', s₂', e₁, e₂⟩

/-- **With a pool, and fetching ahead, decoding returns what it returned without.** -/
theorem Net.prefill_pooled (h₁ : Lawful S₁ H₁) (ch : Choice FloatArray) (cap : Nat) (keep : Keep)
    (hr : ∀ i < N.layers, p.reads i < p.streams) (ahead : Nat) {s : σ₁} (k : H₁ s fun _ => []) (ids : Array Nat) :
    ∃ a s' P, N.prefill (p.with 0) S₁ ch.picker ids s = pure (a, s') ∧
      N.prefill (p.with ahead) (pooled cap keep S₁) ch.picker ids { inner := s } = pure (a, P) :=
  Net.prefill_same h₁ (pooled_lawful h₁ cap keep) (choice_same h₁ (pooled_lawful h₁ cap keep) ch) hr 0 ahead k
    (Pool.holds_new k) ids

end

end LMProofKv
