import Std.Data.HashMap.Lemmas

/-!
# Prefix: which stored blocks start a text

A server that reads texts from left to right keeps what it worked out in blocks of `B`
tokens. If a new text starts like an old one, those blocks can be used again. `Prefix` finds
them. It has an entry for each stored block: its tokens, and the entry of the block before,
its *parent*. A block is only right after the same beginning, so its tokens alone would not do.

How entries are looked up is a `Rule`:

* `Rule.blocks`: whole blocks, by a hash of the parent and all of the block's tokens. This is
  the idea of vLLM's prefix cache.
* `Rule.tree`: from the parent to the children that start with the same token, and of those
  the one that agrees furthest. So the match may end inside a block. This is the idea of
  SGLang's radix tree, here with one node a block, where SGLang's edges have any length.
* `Rule.off`: nothing is kept.

A hash only narrows the search. The tokens themselves are compared, so two texts with the same
hash are never mixed up.

Nothing here owns a block. `Ele.Blocks` counts who uses which, and asks `oldest` for one that
nobody does when it runs out.

What is proved is in terms of any relation `R b q t`, "block `b` is right as block number `q`
of the text `t`": if every block put in is right, every block found is (`find_spec`,
`add_spec`).
-/

namespace Ele

/-- How to look a block up. -/
structure Prefix.Rule (τ : Type) where
  /-- Of the next tokens of a text, at most a block: what children of the same parent are
  grouped by. -/
  key : List τ → UInt64
  /-- Whether a match may end inside a block. -/
  partly : Bool := false
  /-- Whether anything is kept at all. -/
  on : Bool := true

/-- Whole blocks, by their hash: vLLM's way. -/
def Prefix.Rule.blocks {τ : Type} [Hashable τ] : Prefix.Rule τ := { key := hash }
/-- By the first token, and then as far as the tokens agree: SGLang's way. -/
def Prefix.Rule.tree {τ : Type} [Hashable τ] : Prefix.Rule τ := { key := fun ts => hash ts.head?, partly := true }
/-- Keep nothing. -/
def Prefix.Rule.off {τ : Type} : Prefix.Rule τ := { key := fun _ => 0, on := false }

/-- A stored block. -/
structure Prefix.Entry (τ : Type) where
  /-- Names the text up to the end of this block. Never used twice. -/
  id : Nat
  block : Nat
  /-- At most `B`; only an entry with all `B` has children. -/
  tokens : List τ
  /-- How many blocks come before it. -/
  depth : Nat

/-- The parent's id (0 for a text's first block) and the rule's key. -/
abbrev Prefix.Place := Nat × UInt64

/-- Where a block's entry is, and when it was last used. -/
structure Prefix.Use where
  place : Prefix.Place
  depth : Nat
  used : Nat

structure Prefix (τ : Type) where
  groups : Std.HashMap Prefix.Place (List (Prefix.Entry τ)) := ∅
  /-- By block. -/
  uses : Std.HashMap Nat Prefix.Use := ∅
  next : Nat := 1
  clock : Nat := 0

namespace Prefix
variable {τ : Type}

instance : Inhabited (Prefix τ) := ⟨{}⟩

/-- Whether a block has an entry. -/
def knows (x : Prefix τ) (b : Nat) : Bool := x.uses.contains b

def group (x : Prefix τ) (p : Place) : List (Entry τ) := x.groups[p]?.getD []

/-- How many tokens two texts have in common from the start. -/
def common [DecidableEq τ] : List τ → List τ → Nat
  | a :: as, b :: bs => if a = b then common as bs + 1 else 0
  | _, _ => 0

/-- The entry that agrees with `rest` furthest, and how far. -/
def longest [DecidableEq τ] (rest : List τ) : List (Entry τ) → Option (Entry τ × Nat)
  | [] => none
  | e :: es =>
    let n := common e.tokens rest
    match longest rest es with
    | some (e', n') => if n' < n then some (e, n) else some (e', n')
    | none => if 0 < n then some (e, n) else none

/-- Follow `rest` from the entry `p`: the blocks on the way, and how many tokens they cover.
`fuel` is a bound on their number. -/
def walk [DecidableEq τ] (r : Rule τ) (B : Nat) (x : Prefix τ) : (fuel p : Nat) → List τ → List Nat × Nat
  | 0, _, _ => ([], 0)
  | fuel + 1, p, rest =>
    let ts := rest.take B
    let g := x.group (p, r.key ts)
    match g.find? fun e => e.tokens.length = B ∧ e.tokens = ts with
    | some e =>
      let (bs, n) := walk r B x fuel e.id (rest.drop B)
      (e.block :: bs, B + n)
    | none =>
      if r.partly then match longest rest g with
        | some (e, n) => ([e.block], n)
        | none => ([], 0)
      else ([], 0)

/-- The blocks for the longest known beginning of `t`, and its length. If that is no
multiple of `B`, the last block goes on differently from there. -/
def find [DecidableEq τ] (r : Rule τ) (B : Nat) (x : Prefix τ) (t : List τ) : List Nat × Nat :=
  if r.on then walk r B x t.length 0 t else ([], 0)

/-- These blocks are being used now. -/
def touch (x : Prefix τ) (bs : List Nat) : Prefix τ :=
  { x with
    uses := bs.foldl (fun u b => match u[b]? with
      | some e => u.insert b { e with used := x.clock }
      | none => u) x.uses
    clock := x.clock + 1 }

/-- Put `rest`, which follows the entry `p`, in: `table` has its blocks, and `depth` blocks
come before. Where the same tokens are known already, the known block replaces the one given, so that
of equal blocks one is enough. -/
def insert [DecidableEq τ] (r : Rule τ) (B : Nat) : (table : List Nat) → (x : Prefix τ) → (p depth : Nat) → List τ →
    Prefix τ × List Nat
  | [], x, _, _, _ => (x, [])
  | b :: table, x, p, depth, rest =>
    let ts := rest.take B
    if ts = [] ∨ (ts.length < B ∧ r.partly = false) then (x, b :: table) else
    let pl := (p, r.key ts)
    match (x.group pl).find? fun e => e.tokens = ts with
    | some e =>
      let (x, table) := insert r B table x e.id (depth + 1) (rest.drop B)
      (x, e.block :: table)
    | none =>
      if x.knows b then (x, b :: table) else
      let e : Entry τ := { id := x.next, block := b, tokens := ts, depth }
      let x := { x with
        groups := x.groups.insert pl (e :: x.group pl)
        uses := x.uses.insert b { place := pl, depth, used := x.clock }
        next := x.next + 1 }
      let (x, table) := insert r B table x e.id (depth + 1) (rest.drop B)
      (x, b :: table)

/-- Put a text in, whose blocks are `table`. Returns the blocks to use for it from now on. -/
def add [DecidableEq τ] (r : Rule τ) (B : Nat) (x : Prefix τ) (t : List τ) (table : List Nat) : Prefix τ × List Nat :=
  if r.on then insert r B table x 0 0 t else (x, table)

/-- `a` goes before `b`: used longer ago, or at the same time but further from the start, so
that a block goes before the one it follows. -/
def Use.before (a b : Use) : Bool := a.used < b.used || (a.used == b.used && b.depth < a.depth)

/-- Of the entries that satisfy `idle`, the block to give up first. -/
def oldest (x : Prefix τ) (idle : Nat → Bool) : Option Nat :=
  (x.uses.fold (init := (none : Option (Nat × Use))) fun best b u =>
    if idle b then match best with
      | some (b', u') => if u.before u' then some (b, u) else some (b', u')
      | none => some (b, u)
    else best).map (·.1)

/-- Forget a block. -/
def forget (x : Prefix τ) (b : Nat) : Prefix τ :=
  match x.uses[b]? with
  | some u =>
    let g := (x.group u.place).filter (·.block != b)
    { x with
      groups := if g.isEmpty then x.groups.erase u.place else x.groups.insert u.place g
      uses := x.uses.erase b }
  | none => x

/-! ## What is found is right -/

section Laws
variable {B : Nat} {R : Nat → Nat → List τ → Prop}

/-- A relation that looks at no more than the block: if `b` is right in `t`, it is right in
any `u` that agrees with `t` as far as `u` goes, or to the end of the block. -/
def Local (B : Nat) (R : Nat → Nat → List τ → Prop) : Prop :=
  ∀ ⦃b q : Nat⦄ ⦃t u : List τ⦄, R b q t → u.take ((q + 1) * B) <+: t → R b q u

/-- An entry in its place is right. `T` has the text that each id names. -/
structure Entry.Ok (B : Nat) (R : Nat → Nat → List τ → Prop) (x : Prefix τ) (T : Nat → List τ) (pl : Place) (e : Entry τ) :
    Prop where
  new : e.id < x.next
  parent : pl.1 < x.next
  depth : (T pl.1).length = e.depth * B
  text : T e.id = T pl.1 ++ e.tokens
  short : e.tokens.length ≤ B
  right : R e.block e.depth (T e.id)
  use : ∃ u, x.uses[e.block]? = some u ∧ u.place = pl

/-- Every entry is right. -/
def Holds (B : Nat) (R : Nat → Nat → List τ → Prop) (x : Prefix τ) : Prop :=
  0 < x.next ∧ ∃ T : Nat → List τ, T 0 = [] ∧ ∀ pl, ∀ e ∈ x.group pl, e.Ok B R x T pl

theorem holds_empty : Holds B R ({} : Prefix τ) := by
  refine ⟨Nat.zero_lt_one, fun _ => [], rfl, fun pl e h => ?_⟩
  simp [group] at h

theorem knows_of {x : Prefix τ} {b : Nat} {u : Use} (h : x.uses[b]? = some u) : x.knows b = true := by
  rw [knows, Std.HashMap.contains_eq_isSome_getElem?, h]; rfl

/-- What is right may change, if known blocks stay right. -/
theorem Holds.mono {R' : Nat → Nat → List τ → Prop} {x : Prefix τ} (h : Holds B R x)
    (hr : ∀ b q t, x.knows b = true → R b q t → R' b q t) : Holds B R' x := by
  obtain ⟨h0, T, hT, h⟩ := h
  refine ⟨h0, T, hT, fun pl e he => ?_⟩
  have o := h pl e he
  obtain ⟨u, hu, _⟩ := o.use
  exact { o with right := hr _ _ _ (knows_of hu) o.right }

section
variable [DecidableEq τ]

theorem common_spec : ∀ a b : List τ, common a b ≤ b.length ∧ b.take (common a b) <+: a
  | [], b => by simp [common]
  | a :: as, [] => by simp [common]
  | a :: as, b :: bs => by
    have ⟨h1, h2⟩ := common_spec as bs
    simp only [common]
    split
    · next h => subst h; exact ⟨by simpa using h1, by simpa using h2⟩
    · simp

theorem longest_spec {rest : List τ} : ∀ {es : List (Entry τ)} {e n}, longest rest es = some (e, n) →
    e ∈ es ∧ n = common e.tokens rest ∧ 0 < n
  | [], _, _, h => by simp [longest] at h
  | e' :: es, e, n, h => by
    simp only [longest] at h
    split at h
    · next e₂ n₂ h₂ =>
      have ⟨a, b, c⟩ := longest_spec h₂
      split at h
      · cases h; exact ⟨by simp, rfl, by omega⟩
      · cases h; exact ⟨by simp [a], b, c⟩
    · split at h
      · cases h; exact ⟨by simp, rfl, by assumption⟩
      · cases h

theorem blocks_zero (hB : 0 < B) : (0 + B - 1) / B = 0 := Nat.div_eq_of_lt (by omega)

theorem blocks_succ (hB : 0 < B) (n : Nat) : (B + n + B - 1) / B = (n + B - 1) / B + 1 := by
  rw [show B + n + B - 1 = n + B - 1 + B by omega, Nat.add_div_right _ hB]

theorem walk_spec (hB : 0 < B) (hR : Local B R) {r : Rule τ} {x : Prefix τ} {T : Nat → List τ}
    (h : ∀ pl, ∀ e ∈ x.group pl, e.Ok B R x T pl) : ∀ (fuel p q : Nat) (rest : List τ), (T p).length = q * B →
    let w := walk r B x fuel p rest
    w.2 ≤ rest.length ∧ w.1.length = (w.2 + B - 1) / B ∧
    ∀ i b, w.1[i]? = some b → x.knows b = true ∧ R b (q + i) (T p ++ rest.take w.2)
  | 0, p, q, rest, _ => by
    simp only [walk]
    exact ⟨by omega, (blocks_zero hB).symm, fun i b h => by simp at h⟩
  | fuel + 1, p, q, rest, hp => by
    have nothing : (0 : Nat) ≤ rest.length ∧ ([] : List Nat).length = (0 + B - 1) / B ∧
        ∀ (i b : Nat), ([] : List Nat)[i]? = some b → x.knows b = true ∧ R b (q + i) (T p ++ rest.take 0) :=
      ⟨by omega, (blocks_zero hB).symm, fun i b h => by simp at h⟩
    have depth : ∀ {k}, ∀ e ∈ x.group (p, k), e.depth = q := fun e he => by
      have := (h _ e he).depth
      simp only at this
      exact Nat.eq_of_mul_eq_mul_right hB (this.symm.trans hp)
    simp only [walk]
    split
    · next e he =>
      have hm := List.mem_of_find?_eq_some he
      have ⟨hl, ht⟩ : e.tokens.length = B ∧ e.tokens = rest.take B := by simpa using List.find?_some he
      have o := h _ e hm
      have hd := depth e hm
      have hrest : B ≤ rest.length := by
        rw [ht, List.length_take] at hl; omega
      have ⟨a, b, c⟩ := walk_spec hB hR (r := r) h fuel e.id (q + 1) (rest.drop B) (by
        rw [o.text]; simp only [List.length_append, hp, hl, Nat.succ_mul])
      refine ⟨by simp at a; omega, by simp only [List.length_cons, b]; exact (blocks_succ hB _).symm, fun i b' hi => ?_⟩
      have e1 : T p ++ rest.take (B + (walk r B x fuel e.id (rest.drop B)).2) =
          T e.id ++ (rest.drop B).take (walk r B x fuel e.id (rest.drop B)).2 := by
        rw [o.text, ht, List.append_assoc, List.take_add]
      rw [e1]
      match i with
      | 0 =>
        obtain rfl : e.block = b' := by simpa using hi
        obtain ⟨u, hu, _⟩ := o.use
        refine ⟨knows_of hu, hR (hd ▸ o.right) ?_⟩
        have : (T e.id).length = (q + 1) * B := by rw [o.text]; simp [hp, hl, Nat.succ_mul]
        rw [Nat.add_zero, List.take_append, List.take_of_length_le (by omega), this, Nat.sub_self]
        simp
      | i + 1 =>
        have := c i b' (by simpa using hi)
        rwa [show q + 1 + i = q + (i + 1) by omega] at this
    · split
      · split
        · next e n he =>
          have ⟨hm, hn, h0⟩ := longest_spec he
          have o := h _ e hm
          have ⟨c1, c2⟩ := common_spec e.tokens rest
          rw [← hn] at c1 c2
          have hnB : n ≤ B := by
            have := c2.length_le
            have := o.short
            simp at *; omega
          refine ⟨c1, ?_, fun i b hi => ?_⟩
          · simp only [List.length_singleton]
            rw [show n + B - 1 = (n - 1) + B by omega, Nat.add_div_right _ hB, Nat.div_eq_of_lt (by omega)]
          · match i with
            | 0 =>
              obtain rfl : e.block = b := by simpa using hi
              obtain ⟨u, hu, _⟩ := o.use
              refine ⟨knows_of hu, hR (depth e hm ▸ o.right) ((List.take_prefix _ _).trans ?_)⟩
              rw [o.text]
              exact (List.prefix_append_right_inj _).2 c2
            | i + 1 => simp at hi
        · exact nothing
      · exact nothing

/-- **What is found is right**: `w.2` tokens of `t` are covered by the blocks `w.1`, each of
them known, and right for the text up to there. -/
theorem find_spec (hB : 0 < B) (hR : Local B R) (r : Rule τ) {x : Prefix τ} (h : Holds B R x) (t : List τ) :
    let w := x.find r B t
    w.2 ≤ t.length ∧ w.1.length = (w.2 + B - 1) / B ∧
    ∀ i b, w.1[i]? = some b → x.knows b = true ∧ R b i (t.take w.2) := by
  obtain ⟨_, T, hT, h⟩ := h
  unfold find
  split
  · simpa only [hT, List.nil_append, Nat.zero_add] using walk_spec hB hR (r := r) h t.length 0 0 t (by simp [hT])
  · exact ⟨by omega, (blocks_zero hB).symm, fun i b h => by simp at h⟩
end

/-! ## What changes -/

theorem touch_uses (now : Nat) : ∀ (bs : List Nat) (u : Std.HashMap Nat Use) (b : Nat),
    ((bs.foldl (fun u b => match u[b]? with
      | some e => u.insert b { e with used := now }
      | none => u) u)[b]?).map (·.place) = u[b]?.map (·.place)
  | [], _, _ => rfl
  | a :: bs, u, b => by
    rw [List.foldl_cons, touch_uses now bs]
    split
    · next e he =>
      rw [Std.HashMap.getElem?_insert]
      split
      · next h => simp at h; subst h; simp [he]
      · rfl
    · rfl

theorem touch_knows (x : Prefix τ) (bs : List Nat) (b : Nat) : (x.touch bs).knows b = x.knows b := by
  have := touch_uses x.clock bs x.uses b
  have := congrArg Option.isSome this
  simp only [Option.isSome_map] at this
  simpa only [knows, touch, Std.HashMap.contains_eq_isSome_getElem?] using this

theorem Holds.touch {x : Prefix τ} (h : Holds B R x) (bs : List Nat) : Holds B R (x.touch bs) := by
  obtain ⟨h0, T, hT, h⟩ := h
  refine ⟨h0, T, hT, fun pl e he => ?_⟩
  have o := h pl e he
  obtain ⟨u, hu, hp⟩ := o.use
  have := touch_uses x.clock bs x.uses e.block
  rw [hu] at this
  obtain ⟨u', h1, h2⟩ := Option.map_eq_some_iff.1 this
  exact ⟨o.new, o.parent, o.depth, o.text, o.short, o.right, u', h1, h2.trans hp⟩

theorem forget_knows (x : Prefix τ) (b b' : Nat) : (x.forget b).knows b' = (x.knows b' && b != b') := by
  unfold forget
  split
  · next u hu => simp [knows, Bool.and_comm, bne]
  · next hu =>
    by_cases h : b = b'
    · subst h; simp [knows, hu, Std.HashMap.contains_eq_isSome_getElem?]
    · simp [h]

theorem forget_group {x : Prefix τ} {b : Nat} {pl : Place} {e : Entry τ} (h : e ∈ (x.forget b).group pl) :
    e ∈ x.group pl ∧ (∀ u, x.uses[b]? = some u → u.place = pl → e.block ≠ b) := by
  unfold forget at h
  split at h
  · next u hu =>
    simp only [group] at h
    by_cases hp : u.place = pl
    · subst hp
      by_cases hg : ((x.groups[u.place]?.getD []).filter (·.block != b)).isEmpty
      all_goals simp only [hg, ite_true, Bool.false_eq_true, ite_false] at h
      · simp at h
      · have h : e ∈ (x.group u.place).filter (·.block != b) := by simpa [group] using h
        exact ⟨(List.mem_filter.1 h).1, fun _ _ _ => by simpa using (List.mem_filter.1 h).2⟩
    · refine ⟨?_, fun u' h' hp' => ?_⟩
      · by_cases hg : ((x.groups[u.place]?.getD []).filter (·.block != b)).isEmpty
        all_goals simp only [hg, ite_true, Bool.false_eq_true, ite_false] at h
        · simpa [group, Std.HashMap.getElem?_erase, hp] using h
        · simpa [group, Std.HashMap.getElem?_insert, hp] using h
      · rw [hu] at h'; cases h'; exact absurd hp' hp
  · next hu => exact ⟨h, fun u h' => by rw [hu] at h'; cases h'⟩

theorem Holds.forget {x : Prefix τ} (h : Holds B R x) (b : Nat) : Holds B R (x.forget b) := by
  obtain ⟨h0, T, hT, h⟩ := h
  have hn : (x.forget b).next = x.next := by unfold Prefix.forget; split <;> rfl
  refine ⟨by omega, T, hT, fun pl e he => ?_⟩
  have ⟨hm, hb⟩ := forget_group he
  have o := h pl e hm
  obtain ⟨u, hu, hp⟩ := o.use
  have hne : e.block ≠ b := fun e' => hb u (e' ▸ hu) hp e'
  refine ⟨by rw [hn]; exact o.new, by rw [hn]; exact o.parent, o.depth, o.text, o.short, o.right, u, ?_, hp⟩
  unfold Prefix.forget
  split
  · simp only [Std.HashMap.getElem?_erase]
    simpa [Ne.symm hne] using hu
  · exact hu

/-- What `oldest` gives is known and idle, and it gives something if there is something. -/
theorem oldest_spec (x : Prefix τ) (idle : Nat → Bool) :
    (∀ b, x.oldest idle = some b → x.knows b = true ∧ idle b = true) ∧
    (x.oldest idle = none → ∀ b, x.knows b = true → idle b = false) := by
  unfold oldest
  rw [Std.HashMap.fold_eq_foldl_toList]
  have mem : ∀ b u, (b, u) ∈ x.uses.toList → x.knows b = true := fun b u h =>
    knows_of (Std.HashMap.mem_toList_iff_getElem?_eq_some.1 h)
  have back : ∀ b, x.knows b = true → ∃ u, (b, u) ∈ x.uses.toList := fun b h => by
    rw [knows, Std.HashMap.contains_eq_isSome_getElem?, Option.isSome_iff_exists] at h
    exact h.imp fun u hu => Std.HashMap.mem_toList_iff_getElem?_eq_some.2 hu
  generalize x.uses.toList = l at mem back
  have go : ∀ (l : List (Nat × Use)) (s : Option (Nat × Use)),
      let r := l.foldl (fun (best : Option (Nat × Use)) (p : Nat × Use) => if idle p.1 then match best with
        | some (b', u') => if p.2.before u' then some (p.1, p.2) else some (b', u')
        | none => some (p.1, p.2)
      else best) s
      (∀ b u, r = some (b, u) → s = some (b, u) ∨ ((b, u) ∈ l ∧ idle b = true)) ∧
      (r = none → s = none ∧ ∀ p ∈ l, idle p.1 = false) := by
    intro l
    induction l with
    | nil => intro s; exact ⟨fun b u h => .inl h, fun h => ⟨h, fun p hp => by simp at hp⟩⟩
    | cons p l ih =>
      intro s
      simp only [List.foldl_cons]
      have ⟨h1, h2⟩ := ih (if idle p.1 then match s with
        | some (b', u') => if p.2.before u' then some (p.1, p.2) else some (b', u')
        | none => some (p.1, p.2)
      else s)
      refine ⟨fun b u h => ?_, fun h => ?_⟩
      · rcases h1 b u h with h | ⟨h, hi⟩
        · split at h
          · next hi =>
            split at h
            · split at h
              · cases h; exact .inr ⟨by simp, hi⟩
              · exact .inl h
            · cases h; exact .inr ⟨by simp, hi⟩
          · exact .inl h
        · exact .inr ⟨by simp [h], hi⟩
      · have ⟨a, b⟩ := h2 h
        split at a
        · split at a
          · split at a <;> cases a
          · cases a
        · next hi => exact ⟨a, fun p' hp => by
            rcases List.mem_cons.1 hp with rfl | hp
            · simpa using hi
            · exact b _ hp⟩
  have ⟨h1, h2⟩ := go l none
  refine ⟨fun b h => ?_, fun h b hb => ?_⟩
  · obtain ⟨⟨b', u⟩, h', rfl⟩ := Option.map_eq_some_iff.1 h
    rcases h1 b' u h' with h | ⟨h, hi⟩
    · cases h
    · exact ⟨mem _ _ h, hi⟩
  · obtain ⟨u, hu⟩ := back b hb
    exact (h2 (Option.map_eq_none_iff.1 h)).2 _ hu

section
variable [DecidableEq τ]

omit [DecidableEq τ] in
/-- One new entry. -/
theorem holds_new {x : Prefix τ} {T : Nat → List τ} (h0 : 0 < x.next) (hT : T 0 = [])
    (h : ∀ pl, ∀ e ∈ x.group pl, e.Ok B R x T pl) {p depth b : Nat} {k : UInt64} {ts : List τ} (hp : p < x.next)
    (hd : (T p).length = depth * B) (hs : ts.length ≤ B) (hb : x.knows b = false) (hr : R b depth (T p ++ ts)) :
    let e : Entry τ := { id := x.next, block := b, tokens := ts, depth }
    let x' : Prefix τ := { x with
      groups := x.groups.insert (p, k) (e :: x.group (p, k))
      uses := x.uses.insert b { place := (p, k), depth, used := x.clock }
      next := x.next + 1 }
    let T' := fun i => if i = x.next then T p ++ ts else T i
    T' 0 = [] ∧ ∀ pl, ∀ e ∈ x'.group pl, e.Ok B R x' T' pl := by
  intro e x' T'
  have old : ∀ i < x.next, T' i = T i := fun i hi => by simp only [T']; rw [ite_eq_right (by omega)]
  refine ⟨by rw [old 0 h0, hT], fun pl e' he => ?_⟩
  have he : (pl = (p, k) ∧ e' = e) ∨ e' ∈ x.group pl := by
    simp only [x', group, Std.HashMap.getElem?_insert] at he
    split at he
    · next hq =>
      simp only [beq_iff_eq] at hq
      subst hq
      rcases List.mem_cons.1 (by simpa using he) with h | h
      · exact .inl ⟨rfl, h⟩
      · exact .inr (by simpa [group] using h)
    · exact .inr he
  rcases he with ⟨rfl, rfl⟩ | he
  · refine ⟨Nat.lt_succ_self _, Nat.lt_succ_of_lt hp, by rw [old _ hp]; exact hd, ?_, hs, ?_, _, by simp [x', e]; rfl, rfl⟩
    · show T' x.next = T' p ++ ts
      rw [old _ hp]; simp [T']
    · show R b depth (T' x.next)
      simpa [T'] using hr
  · have o := h pl e' he
    obtain ⟨u, hu, hpl⟩ := o.use
    have hne : b ≠ e'.block := fun h' => by rw [h', knows_of hu] at hb; cases hb
    refine ⟨Nat.lt_succ_of_lt o.new, Nat.lt_succ_of_lt o.parent, by rw [old _ o.parent]; exact o.depth,
      by rw [old _ o.new, old _ o.parent]; exact o.text, o.short, by rw [old _ o.new]; exact o.right, u, ?_, hpl⟩
    simp only [x', Std.HashMap.getElem?_insert]
    simpa [hne] using hu

/-- `insert_spec`'s claim about the tables: the new one is as long, its blocks are right, and
each was given or already known; the known blocks are the old ones and some of these. -/
structure Added (R : Nat → Nat → List τ → Prop) (x x' : Prefix τ) (table table' : List Nat) (depth : Nat) (t : List τ) :
    Prop where
  size : table'.length = table.length
  right : ∀ i b, table'[i]? = some b → R b (depth + i) t
  mine : ∀ b ∈ table', b ∈ table ∨ x.knows b = true
  known : ∀ b, x'.knows b = true → x.knows b = true ∨ b ∈ table'
  keeps : ∀ b, x.knows b = true → x'.knows b = true

theorem insert_spec (hB : 0 < B) (hR : Local B R) {r : Rule τ} {t : List τ} : ∀ (table : List Nat) (x : Prefix τ)
    (T : Nat → List τ) (p depth : Nat) (rest : List τ), 0 < x.next → T 0 = [] → (∀ pl, ∀ e ∈ x.group pl, e.Ok B R x T pl) →
    p < x.next → (T p).length = depth * B → t = T p ++ rest → (∀ i b, table[i]? = some b → R b (depth + i) t) →
    let w := insert r B table x p depth rest
    Holds B R w.1 ∧ Added R x w.1 table w.2 depth t
  | [], x, T, p, depth, rest, h0, hT, h, _, _, _, ht => by
    simp only [insert]
    exact ⟨⟨h0, T, hT, h⟩, rfl, ht, fun b hb => .inl hb, fun b hb => .inl hb, fun b hb => hb⟩
  | b :: table, x, T, p, depth, rest, h0, hT, h, hp, hd, e, ht => by
    have same : Holds B R x ∧ Added R x x (b :: table) (b :: table) depth t :=
      ⟨⟨h0, T, hT, h⟩, rfl, ht, fun b hb => .inl hb, fun b hb => .inl hb, fun b hb => hb⟩
    have next : ∀ {i b'}, table[i]? = some b' → R b' (depth + 1 + i) t := fun {i b'} hi => by
      have := ht (i + 1) b' (by simpa using hi)
      rwa [show depth + (i + 1) = depth + 1 + i by omega] at this
    simp only [insert]
    split
    · exact same
    next hts =>
    -- Unless this is the last block, it is a whole one.
    have cont : ∀ (x' : Prefix τ) (T' : Nat → List τ) (id : Nat), 0 < x'.next → T' 0 = [] →
        (∀ pl, ∀ e ∈ x'.group pl, e.Ok B R x' T' pl) → id < x'.next → T' id = T p ++ rest.take B →
        let w := insert r B table x' id (depth + 1) (rest.drop B)
        Holds B R w.1 ∧ Added R x' w.1 table w.2 (depth + 1) t := by
      intro x' T' id a1 a2 a3 a4 a5
      have ht' : t = T' id ++ rest.drop B := by rw [a5, List.append_assoc, List.take_append_drop, e]
      by_cases hl : B ≤ rest.length
      · exact insert_spec hB hR table x' T' id (depth + 1) (rest.drop B) a1 a2 a3 a4
          (by rw [a5]; simp [hd, Nat.succ_mul]; omega) ht' fun i b' hi => next hi
      · have hdrop : rest.drop B = [] := List.drop_eq_nil_of_le (by omega)
        have : insert r B table x' id (depth + 1) (rest.drop B) = (x', table) := by
          rw [hdrop]; cases table <;> simp [insert]
        rw [this]
        exact ⟨⟨a1, T', a2, a3⟩, rfl, fun i b' hi => next hi, fun b hb => .inl hb, fun b hb => .inl hb, fun b hb => hb⟩
    have hcut : ∀ {b'}, R b' depth (T p ++ rest.take B) → R b' depth t := fun hb => hR hb (by
      rw [e, Nat.succ_mul, ← hd, List.take_length_add_append]
      exact List.prefix_refl _)
    split
    · next e' he =>
      have hm := List.mem_of_find?_eq_some he
      have htok : e'.tokens = rest.take B := by simpa using List.find?_some he
      have o := h _ e' hm
      obtain ⟨u, hu, _⟩ := o.use
      have hdep : e'.depth = depth := Nat.eq_of_mul_eq_mul_right hB (o.depth.symm.trans hd)
      have ⟨a, c⟩ := cont x T e'.id h0 hT h o.new (by rw [o.text, htok])
      refine ⟨a, by simp [c.size], fun i b' hi => ?_, fun b' hb => ?_, fun b' hb => ?_, c.keeps⟩
      · match i with
        | 0 =>
          obtain rfl : e'.block = b' := by simpa using hi
          exact hcut (by have := o.right; rwa [o.text, htok, hdep] at this)
        | i + 1 =>
          have := c.right i b' (by simpa using hi)
          rwa [show depth + 1 + i = depth + (i + 1) by omega] at this
      · rcases List.mem_cons.1 hb with rfl | hb
        · exact .inr (knows_of hu)
        · exact (c.mine _ hb).imp (by simp +contextual) id
      · exact (c.known _ hb).imp id (by simp +contextual)
    · split
      · exact same
      next hk =>
      have hk : x.knows b = false := by simpa using hk
      have hb := ht 0 b (by simp)
      have ⟨n1, n2⟩ := holds_new h0 hT h (k := r.key (rest.take B)) (ts := rest.take B) hp hd (by simp; omega) hk
        (hR hb (by rw [e]; exact (List.take_prefix _ _).trans ((List.prefix_append_right_inj _).2 (List.take_prefix _ _))))
      have ⟨a, c⟩ := cont _ _ x.next (Nat.succ_pos _) n1 n2 (Nat.lt_succ_self _) (by simp)
      have kn : ∀ b', ({ x with
          groups := x.groups.insert (p, r.key (rest.take B)) ({ id := x.next, block := b, tokens := rest.take B, depth } :: x.group (p, r.key (rest.take B)))
          uses := x.uses.insert b { place := (p, r.key (rest.take B)), depth, used := x.clock }
          next := x.next + 1 } : Prefix τ).knows b' = (b == b' || x.knows b') := fun b' => by simp [knows]
      refine ⟨a, by simp [c.size], fun i b' hi => ?_, fun b' hb => ?_, fun b' hb => ?_, fun b' hb => c.keeps _ (by simp [kn, hb])⟩
      · match i with
        | 0 =>
          obtain rfl : b = b' := by simpa using hi
          exact hb
        | i + 1 =>
          have := c.right i b' (by simpa using hi)
          rwa [show depth + 1 + i = depth + (i + 1) by omega] at this
      · rcases List.mem_cons.1 hb with rfl | hb
        · exact .inl (by simp)
        · rcases c.mine _ hb with h | h
          · exact .inl (by simp [h])
          · simp only [kn, Bool.or_eq_true, beq_iff_eq] at h
            rcases h with rfl | h
            · exact .inl (by simp)
            · exact .inr h
      · rcases c.known _ hb with h | h
        · simp only [kn, Bool.or_eq_true, beq_iff_eq] at h
          rcases h with rfl | h
          · exact .inr (by simp)
          · exact .inl h
        · exact .inr (by simp [h])

/-- **What is put in stays right**: if the blocks of `table` are right for `t`, so is every
entry afterwards, and so are the blocks to use from now on. -/
theorem add_spec (hB : 0 < B) (hR : Local B R) (r : Rule τ) {x : Prefix τ} (h : Holds B R x) {t : List τ}
    {table : List Nat} (ht : ∀ i b, table[i]? = some b → R b i t) :
    let w := x.add r B t table
    Holds B R w.1 ∧ Added R x w.1 table w.2 0 t := by
  unfold add
  split
  · obtain ⟨h0, T, hT, h⟩ := h
    exact insert_spec (t := t) hB hR table x T 0 0 t h0 hT h h0 (by simp [hT]) (by simp [hT]) (by simpa using ht)
  · exact ⟨h, rfl, by simpa using ht, fun b hb => .inl hb, fun b hb => .inl hb, fun b hb => hb⟩
end

end Laws

/-! ## The two rules side by side -/

section Examples

/-- Texts of two blocks of 4 stored in blocks 7, 3; then one that leaves them after 6. -/
private def kept (r : Rule Nat) : Prefix Nat := (({} : Prefix Nat).add r 4 [1, 2, 3, 4, 5, 6, 7, 8] [7, 3]).1

#guard (kept .blocks).find .blocks 4 [1, 2, 3, 4, 5, 6, 9, 9] == ([7], 4)
#guard (kept .tree).find .tree 4 [1, 2, 3, 4, 5, 6, 9, 9] == ([7, 3], 6)
#guard (kept .off).find .off 4 [1, 2, 3, 4, 5, 6, 9, 9] == ([], 0)
-- The same tokens after another beginning are another block.
#guard (kept .tree).find .tree 4 [5, 6, 7, 8] == ([], 0)
-- Equal blocks: the known ones are used from now on.
#guard ((kept .blocks).add .blocks 4 [1, 2, 3, 4, 9, 9, 9, 9] [0, 5]).2 == [7, 5]
-- The later block goes first.
#guard (kept .blocks).oldest (fun _ => true) == some 3

end Examples

end Prefix
end Ele
