import LMProofKv.Bound
import Ele.Cache

/-!
# A pool of blocks in memory

`pooled cap keep S` is the store `S` with at most `cap` of its blocks kept in memory.
A block that is there is returned without asking `S`. Otherwise `S` reads it and it
takes a place in the pool. If none is free, the block least worth keeping goes.

The pool is Ele's `Cache`, with blocks named by stream and number. `keep` is an
argument, so rules can be tried: `Keep.lru` keeps what was used last, `Keep.lfu` what
was used most and `Keep.fifo` what was loaded last. A hint is passed on for the blocks
that are not in the pool.

* `pooled_lawful`: a pool over a lawful store is a lawful store, whatever `cap` and
  `keep` are. So what `LMProofKv.Exact` proves of any lawful store holds with a pool.
* `pooled_size`: the pool never has more than `cap` blocks.

Both follow from what `Ele.Cache` proves of any cache.
-/

namespace LMProofKv
open Ele (Cache)

/-- What to keep, whatever a block is made of: the slot with the smallest value goes first. -/
abbrev Keep := {A : Type} → Cache.Keep (Block A)

/-- Keep what was used last. -/
def Keep.lru : Keep := Cache.Keep.lru
/-- Keep what was used most. -/
def Keep.lfu : Keep := Cache.Keep.lfu
/-- Keep what was loaded last. -/
def Keep.fifo : Keep := Cache.Keep.fifo

/-- The inner store's state, and the pool. Blocks are named by stream and number. -/
structure Pool (A σ : Type) where
  inner : σ
  cache : Cache (Nat × Nat) (Block A) := {}

namespace Pool
variable {A σ : Type}

/-- How many blocks are in memory. -/
def size (P : Pool A σ) : Nat := P.cache.size
/-- How many reads the pool answered, and how many it did not. -/
def hits (P : Pool A σ) : Nat := P.cache.hits
def misses (P : Pool A σ) : Nat := P.cache.misses

end Pool

variable {A σ : Type} {m : Type → Type} [Monad m]

/-- `S`, with at most `cap` blocks in memory. -/
def pooled (cap : Nat) (keep : Keep) (S : Store A σ m) : Store A (Pool A σ) m where
  append s b := fun P => do
    let ((), inner) ← S.append s b P.inner
    return ((), { P with inner })
  read s i := fun ⟨inner, cache⟩ =>
    match cache.find? keep (s, i) with
    | (some b, cache) => return (b, { inner, cache })
    | (none, cache) => do
      let (b, inner) ← S.read s i inner
      return (b, { inner, cache := cache.insert cap keep (s, i) b })
  hint s is := fun P => do
    let ((), inner) ← S.hint s (is.filter fun i => !P.cache.slots.contains (s, i)) P.inner
    return ((), { P with inner })
  commit := fun P => do
    let ((), inner) ← S.commit P.inner
    return ((), { P with inner })

/-! ## A pool changes no answer -/

/-- A pool over a store that holds `K` holds `K`: every block in it is the store's. -/
def Pool.Holds (Holds : σ → Contents A → Prop) (P : Pool A σ) (K : Contents A) : Prop :=
  Holds P.inner K ∧ P.cache.Holds fun k b => (K k.1)[k.2]? = some b

/-- **A pool changes no answer.** Over a lawful store, with any capacity and any rule
for what to keep, it is a lawful store. -/
theorem pooled_lawful [LawfulMonad m] {S : Store A σ m} {Holds : σ → Contents A → Prop} (hS : Lawful S Holds)
    (cap : Nat) (keep : Keep) : Lawful (pooled cap keep S) (Pool.Holds Holds) where
  append P K s b h := by
    obtain ⟨t, e, ht⟩ := hS.append P.inner K s b h.1
    refine ⟨{ P with inner := t }, by simp only [pooled, e, pure_bind], ht, fun (s', i) e' h' => ?_⟩
    have := h.2 (s', i) e' h'
    unfold Contents.add
    dsimp only at this ⊢
    split
    · rename_i hs
      subst hs
      obtain ⟨hi, _⟩ := List.getElem?_eq_some_iff.1 this
      rw [List.getElem?_append_left hi]; exact this
    · exact this
  read P K s i hi h := by
    obtain ⟨hfound, hleft⟩ := Cache.find?_holds h.2 keep (s, i)
    unfold Gives pooled
    dsimp only
    cases hc : P.cache.find? keep (s, i) with
    | mk found cache =>
      rw [hc] at hfound hleft
      cases found with
      | some b =>
        have he := hfound b rfl
        dsimp only at he
        rw [List.getElem?_eq_getElem hi] at he
        rw [Option.some.inj he]
        exact ⟨_, rfl, h.1, hleft⟩
      | none =>
        obtain ⟨t, e, ht⟩ := hS.read P.inner K s i hi h.1
        refine ⟨_, by simp only [e, pure_bind]; rfl, ht, ?_⟩
        exact Cache.insert_holds hleft cap keep (List.getElem?_eq_getElem hi)
  hint P K s is h := by
    obtain ⟨t, e, ht⟩ := hS.hint P.inner K s (is.filter fun i => !P.cache.slots.contains (s, i)) h.1
    exact ⟨{ P with inner := t }, by simp only [pooled, e, pure_bind], ht, h.2⟩
  commit P K h := by
    obtain ⟨t, e, ht⟩ := hS.commit P.inner K h.1
    exact ⟨{ P with inner := t }, by simp only [pooled, e, pure_bind], ht, h.2⟩

/-- An empty pool over a store that holds `K` holds `K`. -/
theorem Pool.holds_new {Holds : σ → Contents A → Prop} {s : σ} {K : Contents A} (h : Holds s K) :
    Pool.Holds Holds ({ inner := s } : Pool A σ) K :=
  ⟨h, Cache.holds_empty _⟩

/-- **Memory is bounded**: a read leaves at most `cap` blocks in the pool, for any
store below, lawful or not. The other operations do not touch it. -/
theorem pooled_size {S : Store A σ Id} (cap : Nat) (keep : Keep) {P : Pool A σ} (h : P.size ≤ cap) (s i : Nat) :
    ((pooled cap keep S).read s i P).2.size ≤ cap := by
  have hs := Cache.find?_size P.cache keep (s, i)
  unfold pooled
  dsimp only
  cases hc : P.cache.find? keep (s, i) with
  | mk found cache =>
    rw [hc] at hs
    have h' : cache.slots.size ≤ cap := Nat.le_trans (Nat.le_of_eq hs) h
    cases found with
    | some b => exact h'
    | none => exact Cache.insert_size h' keep (s, i) _

end LMProofKv
