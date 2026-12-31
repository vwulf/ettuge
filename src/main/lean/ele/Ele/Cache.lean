import Ele.Var
import Std.Data.HashMap.Lemmas
import Std.Data.TreeMap.Lemmas

/-!
# Cache: a bounded pool of values in memory

`Cache κ α` keeps values that are slow to get, by key, and never more than a
number you choose. When there is no room, the one least worth keeping goes.

What is worth keeping is an argument, `keep`, so rules can be tried: `Keep.lru`
keeps what was used last, `Keep.lfu` what was used most, `Keep.fifo` what was
loaded last, and any other function of a `Slot` will do, the value included.

The cache is plain data with pure operations, so it fits in any state:

* in an Ele program, in a `Var` that its fibers share: `Cache.get cap keep k load`;
* in any other monad: `Cache.through cap keep load`, which is `load` with a cache in
  front of it;
* elsewhere, `find?`, and `insert` after a miss.

Proved, for any `cap` and `keep`:

* `find?_holds`, `insert_holds`: if every value put in is right for its key, so is
  every value found. So a cache in front of a load changes no answer.
* `insert_size`: there are never more than `cap` values.
* `insert_finds`: a value just put in is there, if `cap` is not 0.
* `evict_least`: the one that goes is one with the smallest `keep`.
* `through_eq`: a load with a cache in front gives what the load gives.

`insert_finds` and `evict_least` need the cache to be `Synced` (its two tables tell the same story).
Every cache that these operations make is: `synced_empty` and the lemmas after it.
-/

namespace Ele

/-- A value in the cache. Times count uses of the whole cache. -/
structure Cache.Slot (α : Type) where
  value : α
  /-- When it was loaded, and last used. -/
  loaded : Nat
  used : Nat
  /-- How often it was used. -/
  uses : Nat
  /-- What it was worth keeping when it was last used: the slot with the least goes first. -/
  worth : Nat := 0

/-- What to keep: the slot with the smallest number goes first. -/
abbrev Cache.Keep (α : Type) := Cache.Slot α → Nat

/-- Keep what was used last. -/
def Cache.Keep.lru {α : Type} : Cache.Keep α := fun s => s.used
/-- Keep what was used most, and of those the last loaded. -/
def Cache.Keep.lfu {α : Type} : Cache.Keep α := fun s => s.uses
/-- Keep what was loaded last. -/
def Cache.Keep.fifo {α : Type} : Cache.Keep α := fun s => s.loaded

/-- The order in which slots go: by worth, and the oldest first among equals. No
two slots were loaded at the same time, so no two have the same rank. -/
abbrev Cache.Rank := Nat × Nat
abbrev Cache.Slot.rank {α : Type} (e : Cache.Slot α) : Cache.Rank := (e.worth, e.loaded)
abbrev Cache.compareRank : Cache.Rank → Cache.Rank → Ordering := (compareLex (compareOn (·.1)) (compareOn (·.2)))

/-- Values by key. How many there may be, and what to keep, are arguments of the operations. -/
structure Cache (κ α : Type) [BEq κ] [Hashable κ] where
  slots : Std.HashMap κ (Cache.Slot α) := ∅
  order : Std.TreeMap Cache.Rank κ Cache.compareRank := ∅
  clock : Nat := 0
  hits : Nat := 0
  misses : Nat := 0

namespace Cache
variable {κ α : Type} [BEq κ] [Hashable κ]

instance : Inhabited (Cache κ α) := ⟨{}⟩

/-- How many values there are. -/
def size (c : Cache κ α) : Nat := c.slots.size

/-- The value for a key, without counting it as a use. -/
def peek? (c : Cache κ α) (k : κ) : Option α := c.slots[k]?.map (·.value)

/-- Store a slot, ranked by what `keep` says of it. -/
def put (keep : Keep α) (c : Cache κ α) (k : κ) (e : Slot α) : Cache κ α :=
  let e := { e with worth := keep e }
  { c with slots := c.slots.insert k e, order := c.order.insert e.rank k }

/-- Look a key up. A hit counts as a use, and both outcomes are counted. -/
def find? (keep : Keep α) (c : Cache κ α) (k : κ) : Option α × Cache κ α :=
  match c.slots[k]? with
  | some e =>
    let c := { c with order := c.order.erase e.rank }
    let c := put keep c k { e with used := c.clock, uses := e.uses + 1 }
    (some e.value, { c with clock := c.clock + 1, hits := c.hits + 1 })
  | none => (none, { c with misses := c.misses + 1 })

/-- Forget a key, because its value has changed, say. -/
def erase (c : Cache κ α) (k : κ) : Cache κ α :=
  match c.slots[k]? with
  | some e => { c with slots := c.slots.erase k, order := c.order.erase e.rank }
  | none => c

/-- The value least worth keeping: its rank and its key. -/
def least? (c : Cache κ α) : Option (Rank × κ) := c.order.minKey?.bind fun r => c.order[r]?.map (r, ·)

/-- Drop the value least worth keeping. -/
def evict (c : Cache κ α) : Cache κ α :=
  match c.least? with
  | some (r, k) => { c with slots := c.slots.erase k, order := c.order.erase r }
  | none => c

/-- Make room for one more value, if there is none. -/
def room (cap : Nat) (c : Cache κ α) : Cache κ α := if c.slots.size < cap then c else c.evict

/-- Put a loaded value in, dropping another if there is no room. With `cap = 0`
nothing is kept. -/
def insert (cap : Nat) (keep : Keep α) (c : Cache κ α) (k : κ) (v : α) : Cache κ α :=
  let c := (c.erase k).room cap
  if c.slots.size < cap then
    { put keep c k { value := v, loaded := c.clock, used := c.clock, uses := 1 } with clock := c.clock + 1 }
  else c

/-! ## In an Ele program -/

/-- `find?` as one step on a shared cache: what the look-up leaves behind. -/
def touch (keep : Keep α) (k : κ) (c : Cache κ α) : Cache κ α := (c.find? keep k).2

/-- The value for `k`: from the cache in the program's `Var`, or by `load`, and then
it is kept. Fibers may share the cache. Two that miss the same key at once both load it. -/
def get {es : List Sig} [Member (Var (Cache κ α)) es] (cap : Nat) (keep : Keep α) (k : κ) (load : Pending es α) :
    Pending es α :=
  (Var.updateGet (touch keep k)).bind fun c => match c.peek? k with
    | some v => .pure v
    | none => load.bind fun v => (Var.update fun c : Cache κ α => c.insert cap keep k v).bind fun _ => .pure v

/-! ## In any monad -/

/-- `load`, with up to `cap` of its values kept. -/
def through {m : Type → Type} [Monad m] (cap : Nat) (keep : Keep α) (load : κ → m α) (k : κ) :
    StateT (Cache κ α) m α := fun c =>
  match c.find? keep k with
  | (some v, c) => pure (v, c)
  | (none, c) => do
    let v ← load k
    pure (v, c.insert cap keep k v)

/-! ## What is found is right -/

section Laws
variable [LawfulBEq κ] [LawfulHashable κ]

/-- Every value in the cache is right for its key, whatever `R` means by that. -/
def Holds (R : κ → α → Prop) (c : Cache κ α) : Prop := ∀ (k : κ) (e : Slot α), c.slots[k]? = some e → R k e.value

theorem holds_empty (R : κ → α → Prop) : Holds R ({} : Cache κ α) := by
  intro k e h; simp at h

theorem put_holds {R : κ → α → Prop} {c : Cache κ α} (h : Holds R c) (keep : Keep α) {k : κ} {e : Slot α}
    (he : R k e.value) : Holds R (put keep c k e) := by
  intro k' e' h'
  simp only [put, Std.HashMap.getElem?_insert] at h'
  split at h'
  · next hk =>
    have hk := eq_of_beq hk
    subst hk
    have h' := Option.some.inj h'
    subst h'
    exact he
  · exact h _ _ h'

theorem holds_of_erase {R : κ → α → Prop} {c c' : Cache κ α} (h : Holds R c) (k : κ)
    (hc : c'.slots = c.slots.erase k) : Holds R c' := by
  intro k' e' h'
  rw [hc, Std.HashMap.getElem?_erase] at h'
  split at h'
  · cases h'
  · exact h _ _ h'

theorem erase_holds {R : κ → α → Prop} {c : Cache κ α} (h : Holds R c) (k : κ) : Holds R (c.erase k) := by
  unfold erase; split
  · exact holds_of_erase h k rfl
  · exact h

theorem evict_holds {R : κ → α → Prop} {c : Cache κ α} (h : Holds R c) : Holds R c.evict := by
  unfold evict; split
  · next k _ => exact holds_of_erase h k rfl
  · exact h

/-- **What is found is right**, and looking changes nothing about that. -/
theorem find?_holds {R : κ → α → Prop} {c : Cache κ α} (h : Holds R c) (keep : Keep α) (k : κ) :
    (∀ v : α, (c.find? keep k).1 = some v → R k v) ∧ Holds R (c.find? keep k).2 := by
  unfold find?
  cases hc : c.slots[k]? with
  | some e =>
    refine ⟨fun v hv => (by cases hv; exact h k e hc), ?_⟩
    exact put_holds (c := { c with order := c.order.erase e.rank }) h keep
      (e := { e with used := c.clock, uses := e.uses + 1 }) (h k e hc)
  | none => exact ⟨fun v hv => (by cases hv), h⟩

/-- Putting a right value in keeps every value right. -/
theorem insert_holds {R : κ → α → Prop} {c : Cache κ α} (h : Holds R c) (cap : Nat) (keep : Keep α) {k : κ} {v : α}
    (hv : R k v) : Holds R (c.insert cap keep k v) := by
  have h2 : Holds R ((c.erase k).room cap) := by
    unfold room; split
    · exact erase_holds h k
    · exact evict_holds (erase_holds h k)
  unfold insert
  dsimp only
  split
  · exact put_holds h2 keep (e := { value := v, loaded := _, used := _, uses := 1 }) hv
  · exact h2

/-! ## It stays small -/

omit [LawfulBEq κ] in
theorem erase_size [EquivBEq κ] (c : Cache κ α) (k : κ) : (c.erase k).slots.size ≤ c.slots.size := by
  unfold erase; split
  · exact Std.HashMap.size_erase_le
  · exact Nat.le_refl _

omit [LawfulBEq κ] in
theorem evict_size [EquivBEq κ] (c : Cache κ α) : c.evict.slots.size ≤ c.slots.size := by
  unfold evict; split
  · exact Std.HashMap.size_erase_le
  · exact Nat.le_refl _

/-- Looking adds nothing. -/
theorem find?_size (c : Cache κ α) (keep : Keep α) (k : κ) : (c.find? keep k).2.slots.size = c.slots.size := by
  unfold find?
  cases hc : c.slots[k]? with
  | some e =>
    have hm : k ∈ c.slots := by rw [← Std.HashMap.isSome_getElem?_iff_mem, hc]; rfl
    simp [put, Std.HashMap.size_insert, hm]
  | none => rfl

/-- **Memory is bounded**: a cache of at most `cap` values still has at most `cap`. -/
theorem insert_size {c : Cache κ α} {cap : Nat} (h : c.slots.size ≤ cap) (keep : Keep α) (k : κ) (v : α) :
    (c.insert cap keep k v).slots.size ≤ cap := by
  have h1 : ((c.erase k).room cap).slots.size ≤ cap := by
    have h1 := erase_size c k
    have h2 := evict_size (c.erase k)
    unfold room; split <;> omega
  unfold insert
  dsimp only
  split
  · next hr => exact Nat.le_trans Std.HashMap.size_insert_le hr
  · exact h1

/-- What `through` leaves behind: only values that `load` gives, and at most `cap`. -/
def Right (cap : Nat) (W : κ → α) (c : Cache κ α) : Prop := c.Holds (fun k v => v = W k) ∧ c.size ≤ cap

theorem right_empty (cap : Nat) (W : κ → α) : Right cap W ({} : Cache κ α) :=
  ⟨holds_empty _, by simp [size]⟩

/-- **A cache in front of a load changes no answer**, whatever its size and whatever it
keeps, and it never has more than `cap` values. -/
theorem through_eq {m : Type → Type} [Monad m] [LawfulMonad m] {cap : Nat} {W : κ → α} {load : κ → m α}
    {k : κ} (hk : load k = pure (W k)) (keep : Keep α) {c : Cache κ α} (h : Right cap W c) :
    ∃ c', through cap keep load k c = pure (W k, c') ∧ Right cap W c' := by
  obtain ⟨hv, hh⟩ := find?_holds h.1 keep k
  have hs : (c.find? keep k).2.slots.size ≤ cap := by rw [find?_size]; exact h.2
  unfold through
  cases hf : c.find? keep k with
  | mk found c' =>
    rw [hf] at hv hh hs
    cases found with
    | some v =>
      have := hv v rfl
      subst this
      exact ⟨c', rfl, hh, hs⟩
    | none => exact ⟨c'.insert cap keep k (W k), by simp [hk], insert_holds hh cap keep rfl, insert_size hs keep k _⟩

/-! ## The right one goes -/

/-- The two tables agree: each slot is in `order` under its rank, and `order` names
nothing else. Slots were loaded in the past, no two at the same time. -/
structure Synced (c : Cache κ α) : Prop where
  there : ∀ (k : κ) (e : Slot α), c.slots[k]? = some e → c.order[e.rank]? = some k
  only : ∀ (r : Rank) (k : κ), c.order[r]? = some k → ∃ e : Slot α, c.slots[k]? = some e ∧ e.rank = r
  past : ∀ (k : κ) (e : Slot α), c.slots[k]? = some e → e.loaded < c.clock
  once : ∀ (k k' : κ) (e e' : Slot α), c.slots[k]? = some e → c.slots[k']? = some e' → e.loaded = e'.loaded → k = k'

theorem synced_empty : Synced ({} : Cache κ α) := by
  constructor <;> intros <;> simp_all

theorem compareRank_eq {a b : Rank} : compareRank a b = .eq ↔ a = b := by
  obtain ⟨a1, a2⟩ := a; obtain ⟨b1, b2⟩ := b
  simp [compareRank, compareLex, compareOn, Ordering.then_eq_eq]

theorem worth_le {a b : Rank} (h : (compareRank a b).isLE) : a.1 ≤ b.1 := by
  obtain ⟨a1, a2⟩ := a; obtain ⟨b1, b2⟩ := b
  show a1 ≤ b1
  apply Classical.byContradiction
  intro hlt
  have : compare a1 b1 = .gt := Nat.compare_eq_gt.2 (by omega)
  simp [compareRank, compareLex, compareOn, this] at h

/-- Taking out a slot and its rank keeps the tables in step. -/
theorem synced_out {c c' : Cache κ α} (h : Synced c) {k : κ} {e : Slot α} (he : c.slots[k]? = some e)
    (hs : c'.slots = c.slots.erase k) (ho : c'.order = c.order.erase e.rank) (ht : c.clock ≤ c'.clock) :
    Synced c' := by
  have back : ∀ (k' : κ) (e' : Slot α), c'.slots[k']? = some e' → k ≠ k' ∧ c.slots[k']? = some e' := by
    intro k' e' h'
    rw [hs, Std.HashMap.getElem?_erase] at h'
    split at h'
    · cases h'
    · next hk => exact ⟨fun hk' => hk (by simp [hk']), h'⟩
  constructor
  · intro k' e' h'
    obtain ⟨hk, h'⟩ := back k' e' h'
    rw [ho, Std.TreeMap.getElem?_erase, ite_eq_right]
    · exact h.there _ _ h'
    · rw [compareRank_eq]
      intro hr
      have := h.there _ _ h'
      rw [← hr, h.there _ _ he] at this
      exact hk (Option.some.inj this)
  · intro r k' h'
    rw [ho, Std.TreeMap.getElem?_erase] at h'
    split at h'
    · cases h'
    · next hr =>
      obtain ⟨e', h1, h2⟩ := h.only _ _ h'
      refine ⟨e', ?_, h2⟩
      rw [hs, Std.HashMap.getElem?_erase, ite_eq_right]
      · exact h1
      · intro hk
        have hk := eq_of_beq hk
        subst hk
        rw [he] at h1
        have h1 := Option.some.inj h1
        subst h1
        exact hr (compareRank_eq.2 h2)
  · intro k' e' h'
    exact Nat.lt_of_lt_of_le (h.past _ _ (back k' e' h').2) ht
  · intro k1 k2 e1 e2 h1 h2
    exact h.once _ _ _ _ (back _ _ h1).2 (back _ _ h2).2

omit [LawfulHashable κ] in
/-- Putting in a slot with a loading time of its own keeps them in step. -/
theorem synced_in {c c' : Cache κ α} (h : Synced c) {k : κ} {e : Slot α} (hk : c.slots[k]? = none)
    (hl : ∀ (k' : κ) (e' : Slot α), c.slots[k']? = some e' → e'.loaded ≠ e.loaded) (hp : e.loaded < c'.clock)
    (hs : ∀ k' : κ, c'.slots[k']? = if k == k' then some e else c.slots[k']?)
    (ho : c'.order = c.order.insert e.rank k) (ht : c.clock ≤ c'.clock) : Synced c' := by
  have free : ∀ (r : Rank) (k' : κ), c.order[r]? = some k' → e.rank ≠ r := by
    intro r k' h' hr
    obtain ⟨e', h1, h2⟩ := h.only _ _ h'
    exact hl _ _ h1 (congrArg Prod.snd (h2.trans hr.symm))
  constructor
  · intro k' e' h'
    rw [hs] at h'
    rw [ho, Std.TreeMap.getElem?_insert]
    split at h'
    · next hk' =>
      have h' := Option.some.inj h'
      subst h'
      rw [ite_eq_left (compareRank_eq.2 rfl), eq_of_beq hk']
    · have := h.there _ _ h'
      rw [ite_eq_right (fun hr => free _ _ this (compareRank_eq.1 hr))]; exact this
  · intro r k' h'
    rw [ho, Std.TreeMap.getElem?_insert] at h'
    split at h'
    · next hr =>
      have h' := Option.some.inj h'
      subst h'
      exact ⟨e, by simp [hs], compareRank_eq.1 hr⟩
    · obtain ⟨e', h1, h2⟩ := h.only _ _ h'
      refine ⟨e', ?_, h2⟩
      rw [hs, ite_eq_right]
      · exact h1
      · intro hk'
        rw [← eq_of_beq hk', hk] at h1
        cases h1
  · intro k' e' h'
    rw [hs] at h'
    split at h'
    · cases h'; exact hp
    · exact Nat.lt_of_lt_of_le (h.past _ _ h') ht
  · intro k1 k2 e1 e2 h1 h2 hl'
    rw [hs] at h1 h2
    split at h1 <;> split at h2
    · next a b => exact (eq_of_beq a).symm.trans (eq_of_beq b)
    · cases h1; exact absurd hl'.symm (hl _ _ h2)
    · cases h2; exact absurd hl' (hl _ _ h1)
    · exact h.once _ _ _ _ h1 h2 hl'

theorem erase_synced {c : Cache κ α} (h : Synced c) (k : κ) : Synced (c.erase k) := by
  unfold erase
  cases hc : c.slots[k]? with
  | some e => exact synced_out h hc rfl rfl (Nat.le_refl _)
  | none => exact h

theorem erase_gone (c : Cache κ α) (k : κ) : (c.erase k).slots[k]? = none := by
  unfold erase
  cases hc : c.slots[k]? with
  | some e => simp
  | none => exact hc

/-- **The one least worth keeping goes**: if there is a value at all, `evict` takes
out one slot, and no slot has a smaller worth. -/
theorem evict_least {c : Cache κ α} (h : Synced c) (hn : 0 < c.slots.size) :
    ∃ (k : κ) (e : Slot α), c.slots[k]? = some e ∧ c.evict.slots = c.slots.erase k ∧
      c.evict.order = c.order.erase e.rank ∧ c.evict.clock = c.clock ∧
      ∀ (k' : κ) (e' : Slot α), c.slots[k']? = some e' → e.worth ≤ e'.worth := by
  cases hm : c.order.minKey? with
  | none =>
    exfalso
    rw [Std.TreeMap.minKey?_eq_none_iff] at hm
    obtain ⟨k, hk⟩ : ∃ k, k ∈ c.slots := by
      apply Classical.byContradiction
      intro hno
      have := Std.HashMap.isEmpty_iff_forall_not_mem.2 (fun k hk => hno ⟨k, hk⟩)
      rw [Std.HashMap.isEmpty_eq_size_eq_zero] at this
      simp at this; omega
    have := h.there k _ (Std.HashMap.getElem?_eq_some_getElem hk)
    rw [Std.TreeMap.getElem?_of_isEmpty hm] at this
    cases this
  | some r =>
    have hr : r ∈ c.order := Std.TreeMap.mem_iff_contains.2 (Std.TreeMap.contains_minKey? hm)
    obtain ⟨k, hr⟩ : ∃ k, c.order[r]? = some k := ⟨_, Std.TreeMap.getElem?_eq_some_getElem hr⟩
    have hle : c.least? = some (r, k) := by simp [least?, hm, hr]
    obtain ⟨e, he, hrank⟩ := h.only _ _ hr
    subst hrank
    refine ⟨k, e, he, ?_, ?_, ?_, ?_⟩
    · simp [evict, hle]
    · simp [evict, hle]
    · simp [evict, hle]
    · intro k' e' h'
      have hin := h.there _ _ h'
      have := Std.TreeMap.minKey?_le_of_mem (Std.TreeMap.mem_iff_isSome_getElem?.2 (by rw [hin]; rfl))
        (Option.get_of_eq_some _ hm)
      exact worth_le this

theorem evict_synced {c : Cache κ α} (h : Synced c) : Synced c.evict := by
  by_cases hn : 0 < c.slots.size
  · obtain ⟨k, e, he, h1, h2, h3, _⟩ := evict_least h hn
    exact synced_out h he h1 h2 (Nat.le_of_eq h3.symm)
  · unfold evict; split
    · next r k hm =>
      have hr : c.order[r]? = some k := by
        simp only [least?, Option.bind_eq_some_iff, Option.map_eq_some_iff, Prod.mk.injEq] at hm
        obtain ⟨_, _, _, h1, rfl, rfl⟩ := hm
        exact h1
      obtain ⟨e, he, _⟩ := h.only r k hr
      have hin : k ∈ c.slots := Std.HashMap.isSome_getElem?_iff_mem.1 (by rw [he]; rfl)
      have h0 : c.slots.isEmpty := by rw [Std.HashMap.isEmpty_eq_size_eq_zero]; simp; omega
      exact absurd hin (Std.HashMap.isEmpty_iff_forall_not_mem.1 h0 k)
    · exact h

theorem room_synced {c : Cache κ α} (h : Synced c) (cap : Nat) : Synced (c.room cap) := by
  unfold room; split
  · exact h
  · exact evict_synced h

theorem room_gone {c : Cache κ α} {k : κ} (h : c.slots[k]? = none) (cap : Nat) : (c.room cap).slots[k]? = none := by
  unfold room; split
  · exact h
  · unfold evict; split
    · simp only [Std.HashMap.getElem?_erase, h, ite_self]
    · exact h

theorem insert_synced {c : Cache κ α} (h : Synced c) (cap : Nat) (keep : Keep α) (k : κ) (v : α) :
    Synced (c.insert cap keep k v) := by
  have h1 := room_synced (erase_synced h k) cap
  unfold insert
  dsimp only
  split
  · refine synced_in h1 (k := k) (e := { value := v, loaded := _, used := _, uses := 1, worth := _ })
      (room_gone (erase_gone c k) cap) ?_ ?_ (fun k' => Std.HashMap.getElem?_insert) rfl (Nat.le_succ _)
    · exact fun k' e' h' => Nat.ne_of_lt (h1.past _ _ h')
    · exact Nat.lt_succ_self _
  · exact h1

theorem find?_synced {c : Cache κ α} (h : Synced c) (keep : Keep α) (k : κ) : Synced (c.find? keep k).2 := by
  unfold find?
  cases hc : c.slots[k]? with
  | none => exact ⟨h.there, h.only, h.past, h.once⟩
  | some e =>
    have h1 : Synced (c.erase k) := erase_synced h k
    have hs : (c.erase k).slots = c.slots.erase k := by simp [erase, hc]
    have ho : (c.erase k).order = c.order.erase e.rank := by simp [erase, hc]
    have ht : (c.erase k).clock = c.clock := by simp [erase, hc]
    let e' : Slot α := { e with used := c.clock, uses := e.uses + 1 }
    refine synced_in h1 (k := k) (e := { e' with worth := keep e' })
      (erase_gone c k) ?_ ?_ (fun k' => ?_) ?_ ?_
    · intro k' e' h' hl
      rw [hs, Std.HashMap.getElem?_erase] at h'
      split at h'
      · cases h'
      · next hk => exact hk (by simp [h.once _ _ _ _ hc h' hl.symm])
    · have := h.past _ _ hc
      exact Nat.lt_succ_of_lt this
    · simp only [put, Std.HashMap.getElem?_insert, hs, Std.HashMap.getElem?_erase]
      split <;> rfl
    · rw [ho]; rfl
    · rw [ht]; exact Nat.le_succ _

/-- **A value just put in is there**, unless nothing may be kept. -/
theorem insert_finds {c : Cache κ α} (h : Synced c) {cap : Nat} (hc : c.slots.size ≤ cap) (h0 : 0 < cap)
    (keep : Keep α) (k : κ) (v : α) : (c.insert cap keep k v).peek? k = some v := by
  have h1 : ((c.erase k).room cap).slots.size < cap := by
    unfold room; split
    · assumption
    · have h2 := erase_size c k
      obtain ⟨k', e, he, hs, _⟩ := evict_least (erase_synced h k) (by omega)
      rw [hs, Std.HashMap.size_erase, ite_eq_left (Std.HashMap.isSome_getElem?_iff_mem.1 (by rw [he]; rfl))]
      omega
  unfold insert
  dsimp only
  rw [ite_eq_left h1]
  simp [peek?, put]

end Laws

/-! ## In a program -/

section Programs
variable {es es' : List Sig} {β : Type} [Remove (Var (Cache κ α)) es es']

/-- After `touch` a key has the value it had. -/
theorem touch_peek? [LawfulBEq κ] [LawfulHashable κ] (keep : Keep α) (k : κ) (c : Cache κ α) :
    (c.touch keep k).peek? k = c.peek? k := by
  unfold touch find? peek?
  cases hc : c.slots[k]? with
  | some e => simp [put]
  | none => simp [hc]

/-- **A hit loads nothing**: the program goes on with the value in the cache. -/
theorem run_get_hit [LawfulBEq κ] [LawfulHashable κ] {c : Cache κ α} {k : κ} {v : α} (h : c.peek? k = some v)
    (cap : Nat) (keep : Keep α) (load : Pending es α) (f : α → Pending es β) :
    Var.run c ((get cap keep k load).bind f) = Var.run (c.touch keep k) (f v) := by
  unfold get
  rw [Pending.bind_assoc]
  refine (Pending.handleS_send_bind (e := Var (Cache κ α)) c (.updateGet (touch keep k)) _ _ _).trans ?_
  simp only [touch_peek?, h, Pending.pure_bind]
  rfl

end Programs
end Cache
end Ele
