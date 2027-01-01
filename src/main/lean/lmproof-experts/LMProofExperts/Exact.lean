import LMProofExperts.Model

/-!
# Memory changes no answer

`forwardM` gets each expert from a source through a pool of bounded size, `forward` simply has
them all. Suppose that the source gives the right expert for each name, and that hints fail at
nothing. Then, for any size of the pool, any rule for what to keep and any `Plan`:

* `forwardM_eq`: the rows and the KV cache are those of `forward`;
* `generateM_eq`: so are the tokens written, and at the end, as after every step, the pool
  has at most `cap` experts;
* `generate_same`: two runs with different memories write the same text.

And `mixture_eq_layer`: with every expert in memory, the experts' half of a layer is lmproof's
`Moe.layer`, of which `Moe.dispatch_eq_dense` and the rest are proved, and which is compared
with PyTorch.

No law of `Float` is used: both sides do the same operations in the same order. That the
files on the drive are such a source is tested (`lmproof-experts-check`), not proved. Core Lean
only.
-/

namespace LMProofExperts

open LMProof LMProof.Model
open Ele (Cache)

variable {m : Type → Type} [Monad m]

/-- A source that has expert `e` of layer `i` for every name the model can ask for, and does
nothing else that can be seen. -/
structure Source.Right {X : Type} (S : Source m X) (c : Config) (W : Nat → Nat → X) : Prop where
  get : ∀ i e, i < c.base.nLayers → e < c.experts → S.get (i, e) = pure (W i e)
  hint : ∀ names, S.hint names = pure ()

/-- From any pool with only right experts, at most `cap` of them, `x` returns `a`, and leaves
such a pool. -/
def Pooled (cap : Nat) (W : Nat → Nat → Expert) {α : Type} (x : StateT Pool m α) (a : α) : Prop :=
  ∀ P, Cache.Right cap (fun k : Name => W k.1 k.2) P →
    ∃ P', x P = pure (a, P') ∧ Cache.Right cap (fun k : Name => W k.1 k.2) P'

section
variable {cap : Nat} {W : Nat → Nat → Expert}

theorem Pooled.pure {α : Type} (a : α) : Pooled cap W (Pure.pure a : StateT Pool m α) a :=
  fun P h => ⟨P, rfl, h⟩

variable [LawfulMonad m]

theorem Pooled.bind {α β : Type} {x : StateT Pool m α} {f : α → StateT Pool m β} {a : α} {b : β}
    (hx : Pooled cap W x a) (hf : Pooled cap W (f a) b) : Pooled cap W (x >>= f) b := fun P h => by
  obtain ⟨P₁, e₁, h₁⟩ := hx P h
  obtain ⟨P₂, e₂, h₂⟩ := hf P₁ h₁
  exact ⟨P₂, by show (x P >>= fun r => f r.1 r.2) = _; rw [e₁, pure_bind]; exact e₂, h₂⟩

theorem Pooled.foldlM {α β : Type} {f : β → α → StateT Pool m β} {g : β → α → β} :
    ∀ (l : List α), (∀ a ∈ l, ∀ b, Pooled cap W (f b a) (g b a)) → ∀ b, Pooled cap W (l.foldlM f b) (l.foldl g b)
  | [], _, b => .pure b
  | a :: l, h, b => by
    rw [List.foldlM_cons, List.foldl_cons]
    exact (h a (by simp) b).bind (Pooled.foldlM l (fun a' h' => h a' (by simp [h'])) _)

variable {S : Source m} {c : Config}

theorem announce_eq (hS : S.Right c W) (names : List Name) : Pooled cap W (announce S names) () :=
  fun P h => ⟨P, by simp [announce, hS.hint], h⟩

theorem through_right (hS : S.Right c W) (keep : Cache.Keep Expert) {i e : Nat} (hi : i < c.base.nLayers)
    (he : e < c.experts) : Pooled cap W (Cache.through cap keep S.get (i, e)) (W i e) :=
  fun _ h => Cache.through_eq (W := fun k : Name => W k.1 k.2) (hS.get i e hi he) keep h

variable (keep : Cache.Keep Expert) (plan : Plan)

theorem serve_eq (hS : S.Right c W) {i : Nat} (hi : i < c.base.nLayers) (rows : Array FloatArray)
    (sel : Array (List (Nat × Float))) : ∀ (es : List Nat), (∀ e ∈ es, e < c.experts) → ∀ out,
      Pooled cap W (serve S cap keep plan c i rows sel es out)
        (es.foldl (fun out e => addExpert c rows sel e (W i e) out) out)
  | [], _, out => .pure out
  | e :: es, h, out => by
    unfold serve
    have rest := (through_right (cap := cap) hS keep hi (h e (by simp))).bind
      (f := fun E => serve S cap keep plan c i rows sel es (addExpert c rows sel e E out))
      (serve_eq hS hi rows sel es (fun e' h' => h e' (by simp [h'])) _)
    split
    · exact (announce_eq hS _).bind rest
    · exact rest

/-- Skipping the experts that no row goes to leaves `dispatch` as it is. -/
theorem needed_eq (E : Nat → Expert) (rows : Array FloatArray) (sel : Array (List (Nat × Float))) (out : Array FloatArray) :
    (needed c sel).foldl (fun out e => addExpert c rows sel e (E e) out) out =
      Moe.dispatch Moe.addRow Moe.scaleRow c.experts sel (fun e rs => (E e).rows c.base.dModel c.base.ffn rows rs) out := by
  unfold needed Moe.dispatch
  rw [List.foldl_filter]
  congr 1
  funext out e
  split
  · rfl
  · next h =>
    have h : Moe.routedTo sel e = [] := by simpa using h
    simp [Moe.contributions, h, Moe.scatter]

theorem mixtureM_eq (hS : S.Right c W) (w : Weights) {i : Nat} (hi : i < c.base.nLayers) (n : Nat) (x : FloatArray) :
    Pooled cap W (mixtureM S cap keep plan c w i n x) (mixture c (W i) w.blocks[i]! n x) := by
  unfold mixtureM mixture
  dsimp only
  have main := (serve_eq (cap := cap) keep plan hS hi (routed c w.blocks[i]! n x).1 (routed c w.blocks[i]! n x).2
    (needed c (routed c w.blocks[i]! n x).2) (fun e he => by simpa using (List.mem_filter.1 he).1)
    (common c w.blocks[i]! n (routed c w.blocks[i]! n x).1)).bind (f := fun out => (Pure.pure (ProofFormer.AD.addArr x (Moe.ofRows out)) :
      StateT Pool m FloatArray)) (.pure _)
  rw [needed_eq] at main
  split
  · exact (announce_eq hS _).bind ((announce_eq hS _).bind main)
  · exact main

theorem turnM_eq (hS : S.Right c W) (w : Weights) (pos n : Nat) {i : Nat} (hi : i < c.base.nLayers)
    (s : FloatArray × Array FloatArray × Array FloatArray) :
    Pooled cap W (turnM S cap keep plan c w pos n s i) (turn c w W pos n s i) :=
  (mixtureM_eq keep plan hS w hi n _).bind (.pure _)

/-- **The rows and the KV cache do not depend on the memory**, nor on what was guessed. -/
theorem forwardM_eq (hS : S.Right c W) (w : Weights) (p : Past) (ids : Array Nat) :
    Pooled cap W (forwardM S cap keep plan c w p ids) (forward c w W p ids) :=
  (Pooled.foldlM _ (fun i hi s => turnM_eq keep plan hS w _ _ (by simpa using hi) s) _).bind (.pure _)

theorem prefillM_eq (hS : S.Right c W) (w : Weights) (pieces : List (Array Nat)) :
    Pooled cap W (prefillM S cap keep plan c w pieces) (prefill c w W pieces) :=
  Pooled.foldlM _ (fun ids _ s => (forwardM_eq keep plan hS w s.2 ids).bind
    (.pure (logits c w (forward c w W s.2 ids).1 (ids.size - 1), (forward c w W s.2 ids).2))) _

theorem writeM_eq (hS : S.Right c W) (w : Weights) : ∀ (count : Nat) (s : FloatArray × Past),
    Pooled cap W (writeM S cap keep plan c w count s) (write c w W count s)
  | 0, _ => .pure _
  | count + 1, (l, p) =>
    (forwardM_eq keep plan hS w p #[Decode.argmax l]).bind ((writeM_eq hS w count _).bind (.pure _))

/-- **The text does not depend on the memory**, and the pool never outgrows `cap`. -/
theorem generateM_eq (hS : S.Right c W) (w : Weights) (pieces : List (Array Nat)) (count : Nat) :
    ∃ P : Pool, generateM S cap keep plan c w pieces count {} = pure (generate c w W pieces count, P) ∧ P.size ≤ cap := by
  obtain ⟨P, e, h⟩ := ((prefillM_eq (cap := cap) keep plan hS w pieces).bind (writeM_eq keep plan hS w count _)) {}
    (Cache.right_empty _ _)
  exact ⟨P, e, h.2⟩

/-- **Two runs with different memories write the same text**: other sources of the same
experts, other sizes, other rules for what to keep, other plans for fetching ahead. -/
theorem generate_same {S' : Source m} (hS : S.Right c W) (hS' : S'.Right c W) (w : Weights) (cap cap' : Nat)
    (keep keep' : Cache.Keep Expert) (plan plan' : Plan) (pieces : List (Array Nat)) (count : Nat) :
    Prod.fst <$> generateM S cap keep plan c w pieces count {} =
      Prod.fst <$> generateM S' cap' keep' plan' c w pieces count {} := by
  obtain ⟨_, e, _⟩ := generateM_eq (cap := cap) keep plan hS w pieces count
  obtain ⟨_, e', _⟩ := generateM_eq (cap := cap') keep' plan' hS' w pieces count
  rw [e, e']
  simp

end

/-! ## With every expert in memory -/

/-- A layer's weights as lmproof has them. -/
def asLayer (c : Config) (W : Nat → Expert) (B : Block) : Moe.Layer where
  router := B.router.floats (c.experts * c.base.dModel)
  w1 := (Array.range c.experts).map fun e => (W e).gate.floats (c.base.ffn * c.base.dModel)
  w3 := (Array.range c.experts).map fun e => (W e).up.floats (c.base.ffn * c.base.dModel)
  w2 := (Array.range c.experts).map fun e => (W e).down.floats (c.base.dModel * c.base.ffn)

theorem dispatch_congr {E : Nat} {sel : Array (List (Nat × Float))} {f g : Nat → List Nat → List FloatArray}
    {out : Array FloatArray} (h : ∀ e < E, ∀ rs, f e rs = g e rs) :
    Moe.dispatch Moe.addRow Moe.scaleRow E sel f out = Moe.dispatch Moe.addRow Moe.scaleRow E sel g out := by
  have go : ∀ (es : List Nat), (∀ e ∈ es, e < E) → ∀ out,
      es.foldl (fun o e => Moe.scatter Moe.addRow o (Moe.contributions Moe.scaleRow sel e (f e (Moe.routedTo sel e)))) out =
        es.foldl (fun o e => Moe.scatter Moe.addRow o (Moe.contributions Moe.scaleRow sel e (g e (Moe.routedTo sel e)))) out := by
    intro es
    induction es with
    | nil => intros; rfl
    | cons e es ih =>
      intro he out
      rw [List.foldl_cons, List.foldl_cons, h e (he e (by simp)), ih fun e' h' => he e' (by simp [h'])]
  exact go _ (fun e he => by simpa using he) out

/-- **With every expert in memory it is lmproof's layer**, bit for bit, if there is none that every row goes to. -/
theorem mixture_eq_layer (c : Config) (hc : c.normTopK = true) (W : Nat → Expert) (B : Block) (hs : B.shared = none)
    (n : Nat) (x : FloatArray) : mixture c W B n x = ProofFormer.AD.addArr x (Moe.layer c.base.dModel c.base.ffn c.experts c.topK n (asLayer c W B)
      (rmsnormRows c.base.eps n c.base.dModel x B.mlpNorm).1).1 := by
  have hr : choose c = Moe.route c.experts c.topK := by
    funext l r; simp only [choose, hc, ite_true]
  unfold mixture Moe.layer routed scored choices common
  dsimp only
  rw [hs]
  rw [hr, matPacked_eq]
  refine congrArg (fun o => ProofFormer.AD.addArr x (Moe.ofRows o)) (dispatch_congr fun e he rs => ?_)
  rw [Expert.rows_eq]
  simp only [asLayer, Array.getElem!_eq_getD, Array.getD_eq_getD_getElem?, Array.getElem?_map, Array.getElem?_range, he,
    Option.map_some, Option.getD_some, ite_true]
  rfl

end LMProofExperts
