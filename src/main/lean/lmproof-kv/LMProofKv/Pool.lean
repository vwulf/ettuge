import LMProofKv.Bound
import Std.Data.HashMap.Lemmas
import Std.Data.TreeSet.Basic

/-!
# A pool of blocks in memory

`pooled cap keep S` is the store `S` with at most `cap` of its blocks kept in memory.
A block that is there is returned without asking `S`. Otherwise `S` reads it and it
takes a place in the pool. If none is free, the block with the smallest `keep` goes.

`keep` is an argument, so rules can be tried: `Keep.lru` keeps what was used last,
`Keep.lfu` what was used most and `Keep.fifo` what was loaded last. A hint is passed on
for the blocks that are not in the pool.

* `pooled_lawful`: a pool over a lawful store is a lawful store, whatever `cap` and
  `keep` are. So what `LMProofKv.Exact` proves of any lawful store holds with a pool.
* `pooled_size`: the pool never has more than `cap` blocks.

The proofs hold whatever `order` says: which block goes changes the speed only. Core Lean and its standard library only.
-/

namespace LMProofKv

/-- A block in the pool. Times count reads. -/
structure Slot (A : Type) where
  block : Block A
  /-- When it was loaded, and last used. -/
  loaded : Nat
  used : Nat
  /-- How often it was used. -/
  uses : Nat

/-- What to keep: the slot with the smallest value goes first. -/
abbrev Keep := {A : Type} → Slot A → Nat

/-- Keep what was used last. -/
def Keep.lru : Keep := fun s => s.used
/-- Keep what was used most. -/
def Keep.lfu : Keep := fun s => s.uses
/-- Keep what was loaded last. -/
def Keep.fifo : Keep := fun s => s.loaded

/-- The blocks in the pool by how much they are worth keeping, the least first: the
value of `keep`, then stream and number. -/
abbrev Order := Std.TreeSet (Nat × Nat × Nat) fun a b =>
  (compare a.1 b.1).then ((compare a.2.1 b.2.1).then (compare a.2.2 b.2.2))

/-- The inner store's state, and the pool. Blocks are named by stream and number. -/
structure Pool (A σ : Type) where
  inner : σ
  slots : Std.HashMap (Nat × Nat) (Slot A) := ∅
  order : Order := ∅
  clock : Nat := 0
  hits : Nat := 0
  misses : Nat := 0

namespace Pool
variable {A σ : Type}

/-- Put a block in the pool, if there is a place for it or one can be made. -/
def insert (cap : Nat) (keep : Keep) (slots : Std.HashMap (Nat × Nat) (Slot A)) (order : Order) (k : Nat × Nat)
    (e : Slot A) : Std.HashMap (Nat × Nat) (Slot A) × Order :=
  if slots.size < cap then (slots.insert k e, order.insert (keep e, k))
  else match order.min? with
    | some v =>
      let slots := slots.erase v.2
      let order := order.erase v
      if slots.size < cap then (slots.insert k e, order.insert (keep e, k)) else (slots, order)
    | none => (slots, order)

end Pool

variable {A σ : Type} {m : Type → Type} [Monad m]

/-- `S`, with at most `cap` blocks in memory. -/
def pooled (cap : Nat) (keep : Keep) (S : Store A σ m) : Store A (Pool A σ) m where
  append s b := fun P => do
    let ((), inner) ← S.append s b P.inner
    return ((), { P with inner })
  read s i := fun P =>
    match P.slots[(s, i)]? with
    | some e =>
      let e' := { e with used := P.clock, uses := e.uses + 1 }
      return (e.block, { P with
        slots := P.slots.insert (s, i) e'
        order := (P.order.erase (keep e, s, i)).insert (keep e', s, i)
        clock := P.clock + 1, hits := P.hits + 1 })
    | none => do
      let (b, inner) ← S.read s i P.inner
      let (slots, order) := Pool.insert cap keep P.slots P.order (s, i)
        { block := b, loaded := P.clock, used := P.clock, uses := 1 }
      return (b, { P with
        inner, slots, order
        clock := P.clock + 1, misses := P.misses + 1 })
  hint s is := fun P => do
    let ((), inner) ← S.hint s (is.filter fun i => !P.slots.contains (s, i)) P.inner
    return ((), { P with inner })
  commit := fun P => do
    let ((), inner) ← S.commit P.inner
    return ((), { P with inner })

/-! ## A pool changes no answer -/

/-- Every block in the pool is the store's. -/
def Pool.Same (slots : Std.HashMap (Nat × Nat) (Slot A)) (K : Contents A) : Prop :=
  ∀ (s i : Nat) (e : Slot A), slots[(s, i)]? = some e → (K s)[i]? = some e.block

/-- A pool over a store that holds `K` holds `K`. -/
def Pool.Holds (Holds : σ → Contents A → Prop) (P : Pool A σ) (K : Contents A) : Prop :=
  Holds P.inner K ∧ Pool.Same P.slots K

theorem Pool.same_insert {slots : Std.HashMap (Nat × Nat) (Slot A)} {K : Contents A} (h : Pool.Same slots K)
    {s i : Nat} {e : Slot A} (he : (K s)[i]? = some e.block) : Pool.Same (slots.insert (s, i) e) K := by
  intro s' i' e' h'
  rw [Std.HashMap.getElem?_insert] at h'
  split at h'
  · rename_i hk
    obtain ⟨rfl, rfl⟩ : s = s' ∧ i = i' := by simpa using hk
    obtain rfl := Option.some.inj h'
    exact he
  · exact h _ _ _ h'

theorem Pool.same_erase {slots : Std.HashMap (Nat × Nat) (Slot A)} {K : Contents A} (h : Pool.Same slots K)
    (k : Nat × Nat) : Pool.Same (slots.erase k) K := by
  intro s' i' e' h'
  rw [Std.HashMap.getElem?_erase] at h'
  split at h'
  · cases h'
  · exact h _ _ _ h'

theorem Pool.same_room {slots : Std.HashMap (Nat × Nat) (Slot A)} {K : Contents A} (h : Pool.Same slots K)
    (cap : Nat) (keep : Keep) (order : Order) {s i : Nat} {e : Slot A} (he : (K s)[i]? = some e.block) :
    Pool.Same (Pool.insert cap keep slots order (s, i) e).1 K := by
  unfold Pool.insert
  split
  · exact same_insert h he
  · split
    · dsimp only
      split
      · exact same_insert (same_erase h _) he
      · exact same_erase h _
    · exact h

/-- **A pool changes no answer.** Over a lawful store, with any capacity and any rule
for what to keep, it is a lawful store. -/
theorem pooled_lawful [LawfulMonad m] {S : Store A σ m} {Holds : σ → Contents A → Prop} (hS : Lawful S Holds)
    (cap : Nat) (keep : Keep) : Lawful (pooled cap keep S) (Pool.Holds Holds) where
  append P K s b h := by
    obtain ⟨t, e, ht⟩ := hS.append P.inner K s b h.1
    refine ⟨{ P with inner := t }, by simp only [pooled, e, pure_bind], ht, fun s' i e' h' => ?_⟩
    have := h.2 s' i e' h'
    unfold Contents.add
    split
    · rename_i hs
      subst hs
      obtain ⟨hi, _⟩ := List.getElem?_eq_some_iff.1 this
      rw [List.getElem?_append_left hi]; exact this
    · exact this
  read P K s i hi h := by
    unfold Gives pooled
    dsimp only
    cases hc : P.slots[(s, i)]? with
    | some e =>
      have he := h.2 s i e hc
      rw [List.getElem?_eq_getElem hi] at he
      rw [Option.some.inj he]
      exact ⟨_, rfl, h.1, Pool.same_insert (e := { e with used := P.clock, uses := e.uses + 1 }) h.2 (h.2 s i e hc)⟩
    | none =>
      obtain ⟨t, e, ht⟩ := hS.read P.inner K s i hi h.1
      refine ⟨_, by simp only [e, pure_bind]; rfl, ht, ?_⟩
      exact Pool.same_room h.2 cap keep _ (List.getElem?_eq_getElem hi)
  hint P K s is h := by
    obtain ⟨t, e, ht⟩ := hS.hint P.inner K s (is.filter fun i => !P.slots.contains (s, i)) h.1
    exact ⟨{ P with inner := t }, by simp only [pooled, e, pure_bind], ht, h.2⟩
  commit P K h := by
    obtain ⟨t, e, ht⟩ := hS.commit P.inner K h.1
    exact ⟨{ P with inner := t }, by simp only [pooled, e, pure_bind], ht, h.2⟩

/-- An empty pool over a store that holds `K` holds `K`. -/
theorem Pool.holds_new {Holds : σ → Contents A → Prop} {s : σ} {K : Contents A} (h : Holds s K) :
    Pool.Holds Holds ({ inner := s } : Pool A σ) K :=
  ⟨h, fun _ _ _ h' => by simp at h'⟩

theorem Pool.insert_size (cap : Nat) (keep : Keep) {slots : Std.HashMap (Nat × Nat) (Slot A)} (h : slots.size ≤ cap)
    (order : Order) (k : Nat × Nat) (e : Slot A) : (Pool.insert cap keep slots order k e).1.size ≤ cap := by
  have ins : ∀ slots : Std.HashMap (Nat × Nat) (Slot A), slots.size < cap → (slots.insert k e).size ≤ cap := by
    intro slots h
    have := Std.HashMap.size_insert_le (m := slots) (k := k) (v := e)
    omega
  unfold Pool.insert
  split
  · exact ins _ ‹_›
  · split
    · dsimp only
      split
      · exact ins _ ‹_›
      · exact Nat.le_trans Std.HashMap.size_erase_le h
    · exact h

/-- **Memory is bounded**: a read leaves at most `cap` blocks in the pool, for any
store below, lawful or not. The other operations do not touch it. -/
theorem pooled_size {S : Store A σ Id} (cap : Nat) (keep : Keep) {P : Pool A σ} (h : P.slots.size ≤ cap) (s i : Nat) :
    ((pooled cap keep S).read s i P).2.slots.size ≤ cap := by
  unfold pooled
  dsimp only
  cases hc : P.slots[(s, i)]? with
  | some e =>
    show (P.slots.insert (s, i) _).size ≤ cap
    have hm : (s, i) ∈ P.slots := by
      rw [← Std.HashMap.isSome_getElem?_iff_mem, hc]; rfl
    rw [Std.HashMap.size_insert, ite_eq_left (by simpa using hm)]; exact h
  | none => exact Pool.insert_size cap keep h _ _ _

end LMProofKv
