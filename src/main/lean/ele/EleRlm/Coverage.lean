import EleRlm.Rlm

/-!
# Which synthesis may say "the whole document"

A live summarise run said the log held only entries 300–599: a synthesis
below the root, reading half the log, called its half "the full log", and
the root believed it. No theorem can bind what a model writes, but the
prompts are ours, and their scopes can be proved:

* every synthesis below the root is scoped (`Scope.node a b n`) to chunks
  `a`–`b` that lie inside its own subtree, and so is never all `n` chunks
  (`phi_node_scopes_proper`);
* the one root synthesis is the only call scoped to all `n` chunks
  (`phi_scopes`), and `n` is the number of leaves, the chunks the model reads.

`synthScopes` lists the scopes of the synthesis calls Φ may make over the
source, in the order `mapTree` makes them; `mapTree` builds each node's scope
with the same `nodeScope`. `EleRlm.Calls` proves that the walk's synthesis
calls are these, in order (skipping the nodes whose combination does not fit
τ), so the theorems here are about the calls the executor makes.
-/

namespace EleRlm

variable {α : Type}

mutual
/-- The scopes of the syntheses a subtree may make, its leaves numbered from
`start + 1` of `n`: its children's, then its own. -/
def synthScopes (n : Nat) : Nat → Tree α → List Scope
  | _, .leaf _ => []
  | start, .node cs => synthScopesList n start cs ++ [nodeScope n start cs]

/-- The scopes of a list of sibling subtrees, numbered one after another. -/
def synthScopesList (n : Nat) : Nat → List (Tree α) → List Scope
  | _, [] => []
  | start, t :: ts => synthScopes n start t ++ synthScopesList n (start + t.leaves.length) ts
end

/-- The leaves under a list of trees. -/
def leafCount (ts : List (Tree α)) : Nat := (ts.map (·.leaves.length)).sum

/-- Φ over the source, above τ: the syntheses below the root, then the root's,
over `n = leafCount children` chunks. -/
def rootScopes (children : List (Tree α)) : List Scope :=
  synthScopesList (leafCount children) 0 children ++ [.root (leafCount children)]

theorem leaves_length_node (cs : List (Tree α)) : (Tree.node cs).leaves.length = leafCount cs := by
  rw [leaves_node, List.length_flatten, leafCount, List.map_map]; rfl

/-- What a scope below the root looks like: chunks `a`–`b` of `n`, inside
the subtree's own leaves `start + 1` to `start + leaves`. -/
def Within (n lo hi : Nat) (s : Scope) : Prop := ∃ a b, s = .node a b n ∧ lo ≤ a ∧ b ≤ hi

mutual
theorem synthScopes_within (n : Nat) : ∀ (start : Nat) (t : Tree α),
    ∀ s ∈ synthScopes n start t, Within n (start + 1) (start + t.leaves.length) s
  | _, .leaf _ => by simp [synthScopes]
  | start, .node cs => by
    intro s hs
    simp only [synthScopes, List.mem_append, List.mem_singleton] at hs
    rcases hs with hs | rfl
    · obtain ⟨a, b, rfl, ha, hb⟩ := synthScopesList_within n start cs s hs
      exact ⟨a, b, rfl, ha, by rw [leaves_length_node]; exact hb⟩
    · exact ⟨_, _, rfl, Nat.le_refl _, Nat.le_refl _⟩

theorem synthScopesList_within (n : Nat) : ∀ (start : Nat) (ts : List (Tree α)),
    ∀ s ∈ synthScopesList n start ts, Within n (start + 1) (start + leafCount ts) s
  | _, [] => by simp [synthScopesList]
  | start, t :: ts => by
    intro s hs
    simp only [synthScopesList, List.mem_append] at hs
    have hsum : leafCount (t :: ts) = t.leaves.length + leafCount ts := by simp [leafCount]
    rcases hs with hs | hs
    · obtain ⟨a, b, rfl, ha, hb⟩ := synthScopes_within n start t s hs
      exact ⟨a, b, rfl, ha, by omega⟩
    · obtain ⟨a, b, rfl, ha, hb⟩ := synthScopesList_within n (start + t.leaves.length) ts s hs
      exact ⟨a, b, rfl, by omega, by omega⟩
end

/-- Among two or more siblings that each hold a leaf, no synthesis below them
covers them all. -/
theorem synthScopesList_proper (n start : Nat) (ts : List (Tree α)) (h2 : 2 ≤ ts.length)
    (hne : ∀ t ∈ ts, 0 < t.leaves.length) :
    ∀ a b m, Scope.node a b m ∈ synthScopesList n start ts → ¬ (a = start + 1 ∧ b = start + leafCount ts) := by
  match ts, h2 with
  | t :: u :: us, _ =>
    intro a b m hs ⟨ha, hb⟩
    have hu : 0 < leafCount (u :: us) := by
      have := hne u (by simp); simp [leafCount]; omega
    have hsum : leafCount (t :: u :: us) = t.leaves.length + leafCount (u :: us) := by simp [leafCount]
    have ht := hne t (by simp)
    rw [synthScopesList, List.mem_append] at hs
    rcases hs with hs | hs
    · obtain ⟨_, _, he, _, hb'⟩ := synthScopes_within n start t _ hs
      cases he; omega
    · obtain ⟨_, _, he, ha', _⟩ := synthScopesList_within n (start + t.leaves.length) (u :: us) _ hs
      cases he; omega

/-- **The root alone speaks for the whole document.** Over two or more
children that each hold a leaf, Φ's synthesis scopes are: below the root,
chunks `a`–`b` of `n` with `1 ≤ a`, `b ≤ n` and never `a = 1 ∧ b = n`; and,
last, the one root scope, over all `n`. -/
theorem phi_scopes (children : List (Tree α)) (h2 : 2 ≤ children.length)
    (hne : ∀ t ∈ children, 0 < t.leaves.length) :
    let n := leafCount children
    (∀ s ∈ synthScopesList n 0 children, ∃ a b, s = .node a b n ∧ 1 ≤ a ∧ b ≤ n ∧ ¬ (a = 1 ∧ b = n)) ∧
    (rootScopes children).getLast? = some (.root n) ∧
    (∀ s ∈ (rootScopes children), ∀ m, s = .root m → s = .root n) ∧
    ((rootScopes children).filter (· matches .root _)).length = 1 := by
  dsimp only
  refine ⟨?_, ?_, ?_, ?_⟩
  · intro s hs
    obtain ⟨a, b, rfl, ha, hb⟩ := synthScopesList_within _ 0 children s hs
    refine ⟨a, b, rfl, by omega, by omega, ?_⟩
    have := synthScopesList_proper _ 0 children h2 hne a b _ hs
    simpa using this
  · simp [rootScopes]
  · intro s hs m hm
    simp only [rootScopes, List.mem_append, List.mem_singleton] at hs
    rcases hs with hs | hs
    · obtain ⟨_, _, he, _, _⟩ := synthScopesList_within _ 0 children s hs
      subst hm; cases he
    · exact hs
  · have : (synthScopesList (leafCount children) 0 children).filter (· matches .root _) = [] := by
      rw [List.filter_eq_nil_iff]
      intro s hs
      obtain ⟨_, _, rfl, _, _⟩ := synthScopesList_within _ 0 children s hs
      simp
    rw [rootScopes, List.filter_append, this]; rfl

/-! ## Φ's own tree satisfies the hypotheses

Above τ, SPLIT gives two or more pieces, and every piece's tree holds a leaf,
so `phi_scopes` applies to the tree Φ builds. -/

theorem leaves_ne_nil_of_ne_nil (k τ : Nat) (l : List α) (h : l ≠ []) : 0 < (build k τ l).leaves.length := by
  have := flatten_leaves k τ l
  cases hl : (build k τ l).leaves with
  | nil => rw [hl] at this; simp at this; exact absurd this h
  | cons _ _ => simp

theorem two_le_length_split (k : Nat) (l : List α) (h : 2 ≤ l.length) : 2 ≤ (split k l).length := by
  have hf := flatten_split k l
  match hs : split k l with
  | [] => rw [hs] at hf; simp at hf; subst hf; simp at h
  | [c] =>
    rw [hs] at hf; simp at hf
    have := length_lt_of_mem_split (k := k) (l := l) (c := c) (by rw [hs]; simp) h
    rw [hf] at this; omega
  | _ :: _ :: _ => simp

/-- **Φ's summaries are scoped.** For a document of `l` above the threshold,
every synthesis below the root of the tree Φ builds covers a proper part of
the `n` chunks, and only the root's covers all of them. -/
theorem phi_node_scopes_proper (k τ : Nat) (l : List α) (h : threshold τ < l.length) :
    let children := (split k l).map (build k τ)
    let n := leafCount children
    (∀ s ∈ synthScopesList n 0 children, ∃ a b, s = .node a b n ∧ 1 ≤ a ∧ b ≤ n ∧ ¬ (a = 1 ∧ b = n)) ∧
    (rootScopes children).getLast? = some (.root n) ∧
    ((rootScopes children).filter (· matches .root _)).length = 1 := by
  intro children n
  have := one_le_threshold τ
  have h2 : 2 ≤ children.length := by simpa [children] using two_le_length_split k l (by omega)
  have hne : ∀ t ∈ children, 0 < t.leaves.length := by
    intro t ht
    simp only [children, List.mem_map] at ht
    obtain ⟨c, hc, rfl⟩ := ht
    exact leaves_ne_nil_of_ne_nil k τ c (ne_nil_of_mem_split hc)
  obtain ⟨h1, h2', _, h4⟩ := phi_scopes children h2 hne
  exact ⟨h1, h2', h4⟩

-- The demo's tree: four chunks; syntheses over chunks 1–2 and 3–4, then the root over all four.
#guard rootScopes ((split 2 (List.replicate 100 'x')).map (build 2 30))
  == [.node 1 2 4, .node 3 4 4, .root 4]

end EleRlm
