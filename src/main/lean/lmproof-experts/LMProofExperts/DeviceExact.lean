import LMProofExperts.Device
import LMProofExperts.Exact

/-!
# No device can tell how much memory there is

`Device.forwardM` fetches experts through a pool, `Device.forward` simply has them.

* `Device.generateM_same`: for **any** device, the two are the same program. The device gets the same calls
  with the same arguments in the same order, so whatever it does with them, a GPU's rounding
  included, it does in both. Nothing is assumed of the device: not that it is right, and
  not even that it would do the same twice. The pool has at most `cap` experts.
* `Device.generate_same`: so two runs with different memories are the same program too.
* `cpu_generate`: on lmproof's own arithmetic, the loop writes the text of
  `LMProofExperts.generate`. So the loop is the model, and what a GPU has to get right is only the six
  steps of a `Device`. That it does is tested (`--gpu`), not proved.

Core Lean only.
-/

namespace LMProofExperts

open LMProof LMProof.Model
open Ele (Cache)

variable {m : Type → Type} [Monad m] {X : Type}

/-- With any pool of right experts, at most `cap` of them, `x` is the program `a`, and leaves such a pool
whatever `a` returns. -/
def Same (cap : Nat) (W : Nat → Nat → X) {α : Type} (x : StateT (Pool X) m α) (a : m α) : Prop :=
  ∀ P, Cache.Right cap (fun k : Name => W k.1 k.2) P →
    ∃ y : m { r : α × Pool X // Cache.Right cap (fun k : Name => W k.1 k.2) r.2 },
      x P = Subtype.val <$> y ∧ a = (fun r => r.1.1) <$> y

section
variable [LawfulMonad m] {cap : Nat} {W : Nat → Nat → X}

/-- Steps that only the pool sees. -/
theorem Same.silent {α : Type} {x : StateT (Pool X) m α} {a : α}
    (h : ∀ P, Cache.Right cap (fun k : Name => W k.1 k.2) P →
      ∃ P', x P = pure (a, P') ∧ Cache.Right cap (fun k : Name => W k.1 k.2) P') : Same cap W x (Pure.pure a) := fun P hP => by
  obtain ⟨P', e, h'⟩ := h P hP
  exact ⟨Pure.pure ⟨(a, P'), h'⟩, by simp [e], by simp⟩

theorem Same.pure {α : Type} (a : α) : Same cap W (Pure.pure a : StateT (Pool X) m α) (Pure.pure a) :=
  .silent fun P h => ⟨P, rfl, h⟩

/-- Steps that only the device sees. -/
theorem Same.lift {α : Type} (a : m α) : Same cap W (liftM a : StateT (Pool X) m α) a := fun P h =>
  ⟨(fun r => ⟨(r, P), h⟩) <$> a, by
    show StateT.lift a P = _
    simp [StateT.lift], by simp⟩

theorem Same.bind {α β : Type} {x : StateT (Pool X) m α} {f : α → StateT (Pool X) m β} {a : m α} {g : α → m β}
    (hx : Same cap W x a) (hf : ∀ r, Same cap W (f r) (g r)) : Same cap W (x >>= f) (a >>= g) := fun P h => by
  obtain ⟨y, ex, ea⟩ := hx P h
  refine ⟨y >>= fun r => (hf r.1.1 r.1.2 r.2).choose, ?_, ?_⟩
  · show (x P >>= fun r => f r.1 r.2) = _
    rw [ex, bind_map_left, map_bind]
    exact bind_congr fun r => (hf r.1.1 r.1.2 r.2).choose_spec.1
  · rw [ea, bind_map_left, map_bind]
    exact bind_congr fun r => (hf r.1.1 r.1.2 r.2).choose_spec.2

theorem Same.foldlM {α β : Type} {f : β → α → StateT (Pool X) m β} {g : β → α → m β} :
    ∀ (l : List α), (∀ a ∈ l, ∀ b, Same cap W (f b a) (g b a)) → ∀ b, Same cap W (l.foldlM f b) (l.foldlM g b)
  | [], _, b => .pure b
  | a :: l, h, b => by
    rw [List.foldlM_cons, List.foldlM_cons]
    exact (h a (by simp) b).bind fun _ => Same.foldlM l (fun a' h' => h a' (by simp [h'])) _

theorem Same.forM {α : Type} {f : α → StateT (Pool X) m Unit} {g : α → m Unit} :
    ∀ (l : List α), (∀ a ∈ l, Same cap W (f a) (g a)) → Same cap W (l.forM f) (l.forM g)
  | [], _ => .pure ()
  | a :: l, h => (h a (by simp)).bind fun _ => Same.forM l fun a' h' => h a' (by simp [h'])

namespace Device
variable (D : Device m X) (c : Config) {S : Source m X} (keep : Cache.Keep X) (plan : Plan)

/-- A step that leaves no trace may stand before any program. -/
theorem before {β : Type} {x : StateT (Pool X) m Unit} {f : StateT (Pool X) m β} {b : m β}
    (hx : Same cap W x (Pure.pure ())) (hf : Same cap W f b) : Same cap W (x >>= fun _ => f) b := by
  have := hx.bind fun _ => hf
  rwa [pure_bind] at this

variable {c}

theorem announced (hS : S.Right c W) (names : List Name) : Same cap W (announce S names) (Pure.pure ()) :=
  .silent fun P h => ⟨P, by simp [announce, hS.hint], h⟩

theorem serve_same (hS : S.Right c W) {i : Nat} (hi : i < c.base.nLayers) (sel : Array (List (Nat × Float))) :
    ∀ (es : List Nat), (∀ e ∈ es, e < c.experts) →
      Same cap W (D.serve S cap keep plan i sel es) (es.forM fun e => D.expert e sel (W i e))
  | [], _ => .pure ()
  | e :: es, h => by
    unfold serve
    show Same cap W _ (D.expert e sel (W i e) >>= fun _ => es.forM fun e => D.expert e sel (W i e))
    have get : Same cap W (Cache.through cap keep S.get (i, e)) (Pure.pure (W i e)) :=
      .silent fun _ h' => Cache.through_eq (W := fun k : Name => W k.1 k.2) (hS.get i e hi (h e (by simp))) keep h'
    have rest := get.bind fun E => (Same.lift (D.expert e sel E)).bind fun _ =>
      serve_same hS hi sel es fun e' h' => h e' (by simp [h'])
    rw [pure_bind] at rest
    split
    · exact before (announced hS _) rest
    · exact rest

theorem turnM_same (hS : S.Right c W) (n : Nat) {i : Nat} (hi : i < c.base.nLayers) :
    Same cap W (D.turnM c S cap keep plan n i) (D.turn c W n i) := by
  unfold turnM turn
  refine (Same.lift _).bind fun (l, next) => ?_
  dsimp only
  have main := (D.serve_same (cap := cap) keep plan hS hi (choices c n l) (needed c (choices c n l))
    (fun e he => by simpa using (List.mem_filter.1 he).1)).bind fun _ => Same.lift D.close
  split
  · refine before (announced hS _) ?_
    split
    · exact before (announced hS _) main
    · exact main
  · exact main

theorem forwardM_same (hS : S.Right c W) (ids : Array Nat) :
    Same cap W (D.forwardM c S cap keep plan ids) (D.forward c W ids) :=
  (Same.lift _).bind fun _ => Same.forM _ fun _ hi => D.turnM_same keep plan hS _ (by simpa using hi)

theorem prefillM_same (hS : S.Right c W) (pieces : List (Array Nat)) :
    Same cap W (D.prefillM c S cap keep plan pieces) (D.prefill c W pieces) :=
  (Same.lift _).bind fun _ => Same.foldlM _ (fun ids _ _ =>
    (D.forwardM_same keep plan hS ids).bind fun _ => Same.lift _) _

theorem writeM_same (hS : S.Right c W) : ∀ (count : Nat) (l : FloatArray),
    Same cap W (D.writeM c S cap keep plan count l) (D.write c W count l)
  | 0, _ => .pure _
  | count + 1, _ => (D.forwardM_same keep plan hS _).bind fun _ => (Same.lift _).bind fun _ =>
      (writeM_same hS count _).bind fun _ => .pure _

/-- **Any device is given the same work, whatever the memory**: up to the pool that is left, writing with a pool of
`cap` experts *is* the program that has them all. And the pool never outgrows `cap`. -/
theorem generateM_same (hS : S.Right c W) (pieces : List (Array Nat)) (count : Nat) :
    ∃ y : m { r : List Nat × Pool X // r.2.size ≤ cap },
      D.generateM c S cap keep plan pieces count {} = Subtype.val <$> y ∧
        D.generate c W pieces count = (fun r => r.1.1) <$> y := by
  obtain ⟨y, e, e'⟩ := ((D.prefillM_same (cap := cap) keep plan hS pieces).bind fun l => D.writeM_same keep plan hS count l) {}
    (Cache.right_empty _ _)
  refine ⟨(fun r => ⟨r.1, r.2.2⟩) <$> y, ?_, ?_⟩
  · rw [Functor.map_map]; exact e
  · rw [Functor.map_map]; exact e'

/-- **Two runs with different memories are the same program**: other sources of the same experts, other sizes, other rules
for what to keep, other plans for fetching ahead. -/
theorem generate_same {S' : Source m X} (hS : S.Right c W) (hS' : S'.Right c W) (cap cap' : Nat)
    (keep keep' : Cache.Keep X) (plan plan' : Plan) (pieces : List (Array Nat)) (count : Nat) :
    Prod.fst <$> D.generateM c S cap keep plan pieces count {} =
      Prod.fst <$> D.generateM c S' cap' keep' plan' pieces count {} := by
  obtain ⟨y, e, h⟩ := D.generateM_same (cap := cap) keep plan hS pieces count
  obtain ⟨y', e', h'⟩ := D.generateM_same (cap := cap') keep' plan' hS' pieces count
  rw [e, e', Functor.map_map, Functor.map_map]
  exact h.symm.trans h'

end Device
end

/-! ## On lmproof's arithmetic the loop is the model -/

section
variable (c : Config) (w : Weights) (W : Nat → Nat → Expert)

private theorem forM_modify {σ α : Type} (f : α → σ → σ) : ∀ (l : List α) (s : σ),
    (l.forM fun a => (modify (f a) : StateM σ Unit)) s = ((), l.foldl (fun s a => f a s) s)
  | [], _ => rfl
  | a :: l, s => forM_modify f l (f a s)

private theorem experts_out (sel : Array (List (Nat × Float))) (i : Nat) : ∀ (es : List Nat) (s : Cpu),
    es.foldl (fun s e => { s with out := addExpert c s.rows sel e (W i e) s.out }) s =
      { s with out := es.foldl (fun out e => addExpert c s.rows sel e (W i e) out) s.out }
  | [], _ => rfl
  | e :: es, s => by rw [List.foldl_cons, List.foldl_cons, experts_out sel i es]

theorem cpu_turn (i : Nat) (s : Cpu) (hr : s.rows = #[]) (ho : s.out = #[]) :
    (cpu c w).turn c W s.n i s =
      let t := LMProofExperts.turn c w W s.pos s.n (s.x, s.past.keys, s.past.values) i
      ((), { s with x := t.1, past := { s.past with keys := t.2.1, values := t.2.2 } }) := by
  obtain ⟨x, n, pos, ⟨ks, vs, len⟩, rows, out⟩ := s
  cases hr; cases ho
  have e : ∀ (sel : Array (List (Nat × Float))) (s : Cpu),
      ((needed c sel).forM fun e => (cpu c w).expert e sel (W i e)) s =
        ((), { s with out := (needed c sel).foldl (fun out e => addExpert c s.rows sel e (W i e) out) s.out }) := fun sel s => by
    rw [← experts_out]; exact forM_modify (fun e (s : Cpu) => { s with out := addExpert c s.rows sel e (W i e) s.out }) _ s
  show ((((cpu c w).turn c W n i : StateM Cpu Unit) _)) = _
  unfold Device.turn LMProofExperts.turn mixture
  simp only [bind, StateT.bind, e]
  simp only [cpu, bind, StateT.bind, get, getThe, MonadStateOf.get, StateT.get, set, StateT.set, pure, StateT.pure, modify,
    modifyGet, MonadStateOf.modifyGet, StateT.modifyGet, needed_eq, routed]

theorem cpu_forward (ids : Array Nat) (s : Cpu) :
    (cpu c w).forward c W ids s =
      let r := LMProofExperts.forward c w W s.past ids
      ((), { x := r.1, n := ids.size, pos := s.past.len, past := r.2 }) := by
  have go : ∀ (l : List Nat) (s : Cpu), s.rows = #[] → s.out = #[] →
      (l.forM ((cpu c w).turn c W s.n)) s =
        let t := l.foldl (LMProofExperts.turn c w W s.pos s.n) (s.x, s.past.keys, s.past.values)
        ((), { s with x := t.1, past := { s.past with keys := t.2.1, values := t.2.2 } }) := by
    intro l
    induction l with
    | nil => intros; rfl
    | cons i l ih =>
      intro s hr ho
      rw [List.foldl_cons]
      show (l.forM ((cpu c w).turn c W s.n)) ((cpu c w).turn c W s.n i s).2 = _
      rw [cpu_turn c w W i s hr ho]
      let t := LMProofExperts.turn c w W s.pos s.n (s.x, s.past.keys, s.past.values) i
      exact ih { s with x := t.1, past := { s.past with keys := t.2.1, values := t.2.2 } } hr ho
  exact go _ { x := embedPacked c.base.vocab c.base.dModel ids w.embed, n := ids.size, pos := s.past.len
               past := { s.past with len := s.past.len + ids.size } } rfl rfl

theorem cpu_prefill (pieces : List (Array Nat)) (s : Cpu) :
    ∃ s' : Cpu, (cpu c w).prefill c W pieces s = ((LMProofExperts.prefill c w W pieces).1, s') ∧
      s'.past = (LMProofExperts.prefill c w W pieces).2 := by
  have go : ∀ (l : List (Array Nat)) (a : FloatArray) (s : Cpu),
      let r := l.foldl (fun s ids => let (x, p) := LMProofExperts.forward c w W s.2 ids; (logits c w x (ids.size - 1), p)) (a, s.past)
      ∃ s' : Cpu, (l.foldlM (fun _ ids => do (cpu c w).forward c W ids; (cpu c w).logits (ids.size - 1)) a : StateM Cpu _) s =
        (r.1, s') ∧ s'.past = r.2 := by
    intro l
    induction l with
    | nil => exact fun a s => ⟨s, rfl, rfl⟩
    | cons ids l ih =>
      intro a s
      rw [List.foldlM_cons, List.foldl_cons]
      have h := cpu_forward c w W ids s
      have := ih (logits c w (LMProofExperts.forward c w W s.past ids).1 (ids.size - 1)) ((cpu c w).forward c W ids s).2
      rw [h] at this
      obtain ⟨s', e, e'⟩ := this
      refine ⟨s', ?_, e'⟩
      rw [← e]
      simp only [bind, StateT.bind, h]
      rfl
  exact go pieces .empty { past := .empty c }

theorem cpu_write : ∀ (count : Nat) (l : FloatArray) (s : Cpu),
    ((cpu c w).write c W count l s).1 = LMProofExperts.write c w W count (l, s.past)
  | 0, _, _ => rfl
  | count + 1, l, s => by
    unfold Device.write LMProofExperts.write
    simp only [bind, StateT.bind, cpu_forward]
    exact congrArg (Decode.argmax l :: ·) (cpu_write count _ _)

/-- **On lmproof's arithmetic, the devices' loop writes the model's text.** -/
theorem cpu_generate (pieces : List (Array Nat)) (count : Nat) (s : Cpu) :
    ((cpu c w).generate c W pieces count s).1 = LMProofExperts.generate c w W pieces count := by
  obtain ⟨s', e, e'⟩ := cpu_prefill c w W pieces s
  unfold Device.generate LMProofExperts.generate
  simp only [bind, StateT.bind, e]
  exact (cpu_write c w W count _ s').trans (by rw [e'])

end

end LMProofExperts
