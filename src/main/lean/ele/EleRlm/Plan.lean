/-!
# λ-RLM's plan, with Theorem 1 proved

λ-RLM (Roy et al., *The Y-Combinator for LLMs*, arXiv:2603.20105) answers a
question about a text longer than a model's window by a fixed recursion:
split the text into `k` pieces until each fits the leaf threshold `τ`, ask the
model about each leaf, and combine the answers. This file is the symbolic part
of that recursion, on lists, with its laws proved:

- `split` cuts a list into at most `k` contiguous pieces, which concatenate
  back to it (`flatten_split`), and each is strictly shorter when the list has
  two or more elements (`length_lt_of_mem_split`): the rank decreases.
- `build` is the recursion tree, defined by well-founded recursion on the
  length, so Lean checks that it terminates (the paper's Theorem 1, first
  half).
- Its leaves read the text exactly once, in order (`flatten_leaves`), and
  each fits the threshold (`length_le_of_mem_leaves`).
- With `depth n τ k` the least `d` with `n ≤ τ·kᵈ`, which is the paper's
  `⌈log_k(n/τ)⌉`, the tree has at most `kᵈ` leaves (`leaves_le_pow`): the
  paper's call count `N(n) = kᵈ + 1`, as an upper bound (the second half).

`k` below 2 is read as 2, and `τ` below 1 as 1, so every function is total and
every lemma holds without side conditions on them.
-/

namespace EleRlm

/-- `k` as the recursion uses it: at least 2. -/
def branching (k : Nat) : Nat := max k 2

/-- `τ` as the recursion uses it: at least 1. -/
def threshold (τ : Nat) : Nat := max τ 1

/-! ## Splitting -/

/-- Cut `l` into consecutive pieces of `max size 1` elements; the last may be
shorter. -/
def chunksOf {α : Type} (size : Nat) : List α → List (List α)
  | [] => []
  | x :: xs => (x :: xs).take (max size 1) :: chunksOf size ((x :: xs).drop (max size 1))
termination_by l => l.length
decreasing_by simp only [List.length_drop, List.length_cons]; omega

theorem flatten_chunksOf {α : Type} (size : Nat) (l : List α) : (chunksOf size l).flatten = l := by
  induction l using chunksOf.induct (size := size) with
  | case1 => simp [chunksOf]
  | case2 x xs ih => rw [chunksOf, List.flatten_cons, ih, List.take_append_drop]

theorem length_le_of_mem_chunksOf {α : Type} (size : Nat) (l c : List α)
    (h : c ∈ chunksOf size l) : c.length ≤ max size 1 := by
  induction l using chunksOf.induct (size := size) with
  | case1 => simp [chunksOf] at h
  | case2 x xs ih =>
    rw [chunksOf] at h
    rcases List.mem_cons.mp h with h | h
    · subst h; simp only [List.length_take]; omega
    · exact ih h

theorem ne_nil_of_mem_chunksOf {α : Type} (size : Nat) (l c : List α)
    (h : c ∈ chunksOf size l) : c ≠ [] := by
  induction l using chunksOf.induct (size := size) with
  | case1 => simp [chunksOf] at h
  | case2 x xs ih =>
    rw [chunksOf] at h
    rcases List.mem_cons.mp h with h | h
    · subst h; simp
    · exact ih h

/-- A list of at most `m` pieces' worth gives at most `m` pieces. -/
theorem length_chunksOf_le {α : Type} (size : Nat) (l : List α) (m : Nat)
    (h : l.length ≤ m * max size 1) : (chunksOf size l).length ≤ m := by
  induction l using chunksOf.induct (size := size) generalizing m with
  | case1 => simp [chunksOf]
  | case2 x xs ih =>
    rw [chunksOf, List.length_cons]
    cases m with
    | zero => simp at h
    | succ m =>
      have := ih m (by simp only [List.length_drop, List.length_cons] at h ⊢; rw [Nat.succ_mul] at h; omega)
      omega

/-- The size of `split`'s pieces: `⌈n / k⌉`. -/
def pieceSize (n k : Nat) : Nat := (n + branching k - 1) / branching k

/-- SPLIT: at most `k` contiguous pieces of nearly equal size. -/
def split {α : Type} (k : Nat) (l : List α) : List (List α) := chunksOf (pieceSize l.length k) l

theorem flatten_split {α : Type} (k : Nat) (l : List α) : (split k l).flatten = l :=
  flatten_chunksOf _ _

theorem ne_nil_of_mem_split {α : Type} {k : Nat} {l c : List α} (h : c ∈ split k l) : c ≠ [] :=
  ne_nil_of_mem_chunksOf _ _ _ h

theorem two_le_branching (k : Nat) : 2 ≤ branching k := by simp [branching]; omega

theorem one_le_threshold (τ : Nat) : 1 ≤ threshold τ := by simp [threshold]; omega

/-- `n ≤ k * ⌈n/k⌉`. -/
theorem le_mul_pieceSize (n k : Nat) : n ≤ branching k * pieceSize n k := by
  have hk := two_le_branching k
  have := Nat.div_add_mod (n + branching k - 1) (branching k)
  have := Nat.mod_lt (n + branching k - 1) (by omega : branching k > 0)
  unfold pieceSize; omega

/-- `⌈n/k⌉ ≤ a` when `n ≤ a * k`. -/
theorem pieceSize_le (n k a : Nat) (h : n ≤ a * branching k) : pieceSize n k ≤ a := by
  have hk := two_le_branching k
  unfold pieceSize
  rw [Nat.div_le_iff_le_mul_add_pred (by omega), Nat.mul_comm]
  omega

theorem length_split_le {α : Type} (k : Nat) (l : List α) : (split k l).length ≤ branching k := by
  apply length_chunksOf_le
  have := le_mul_pieceSize l.length k
  exact Nat.le_trans this (Nat.mul_le_mul_left _ (Nat.le_max_left _ _))

theorem length_le_of_mem_split {α : Type} {k : Nat} {l c : List α} (h : c ∈ split k l) :
    c.length ≤ max (pieceSize l.length k) 1 :=
  length_le_of_mem_chunksOf _ _ _ h

theorem add_lt_mul {n k : Nat} (hn : 2 ≤ n) (hk : 2 ≤ k) : n + k - 1 < n * k := by
  have h1 : n * k = n * (k - 1) + n := by
    cases k with
    | zero => omega
    | succ k => simp [Nat.mul_succ]
  have h2 : 2 * (k - 1) ≤ n * (k - 1) := Nat.mul_le_mul_right _ hn
  omega

/-- The rank decreases: with two or more elements, every piece is shorter. -/
theorem length_lt_of_mem_split {α : Type} {k : Nat} {l c : List α} (h : c ∈ split k l)
    (hl : 2 ≤ l.length) : c.length < l.length := by
  have hc := length_le_of_mem_split h
  have hk := two_le_branching k
  have : pieceSize l.length k < l.length := by
    unfold pieceSize
    rw [Nat.div_lt_iff_lt_mul (by omega)]
    exact add_lt_mul hl hk
  omega

/-! ## The recursion tree -/

/-- The recursion of λ-RLM, as data: a leaf is a piece that fits the
threshold, and a node holds the trees of its pieces. -/
inductive Tree (α : Type) where
  | leaf (piece : List α)
  | node (children : List (Tree α))
  deriving Repr

/-- The pieces the model reads, in order. -/
def Tree.leaves {α : Type} : Tree α → List (List α)
  | .leaf p => [p]
  | .node cs => (cs.attach.map fun ⟨t, _⟩ => t.leaves).flatten

/-- The recursion tree of `l` for branching `k` and threshold `τ`: split until
every piece fits. Well-founded on the length, by `length_lt_of_mem_split`. -/
def build {α : Type} (k τ : Nat) (l : List α) : Tree α :=
  if l.length ≤ threshold τ then .leaf l
  else .node ((split k l).attach.map fun ⟨c, _⟩ => build k τ c)
termination_by l.length
decreasing_by
  have := one_le_threshold τ
  exact length_lt_of_mem_split (by assumption) (by omega)

theorem leaves_node {α : Type} (cs : List (Tree α)) :
    (Tree.node cs).leaves = (cs.map Tree.leaves).flatten := by
  rw [Tree.leaves]
  congr 1
  simp

theorem build_leaf {α : Type} {k τ : Nat} {l : List α} (h : l.length ≤ threshold τ) :
    build k τ l = .leaf l := by
  rw [build]; simp [h]

theorem build_node {α : Type} {k τ : Nat} {l : List α} (h : ¬ l.length ≤ threshold τ) :
    build k τ l = .node ((split k l).map (build k τ)) := by
  rw [build]; simp [h]

/-- Every character is read by exactly one leaf, in order. -/
theorem flatten_leaves {α : Type} (k τ : Nat) (l : List α) : (build k τ l).leaves.flatten = l := by
  induction l using build.induct (k := k) (τ := τ) with
  | case1 l h => rw [build_leaf h]; simp [Tree.leaves]
  | case2 l h ih =>
    rw [build_node h, leaves_node, List.map_map, List.flatten_flatten, List.map_map]
    conv => rhs; rw [← flatten_split k l]
    congr 1
    conv => rhs; rw [← List.map_id (split k l)]
    exact List.map_congr_left fun c hc => ih c hc

/-- Every leaf fits the threshold. -/
theorem length_le_of_mem_leaves {α : Type} (k τ : Nat) (l c : List α)
    (h : c ∈ (build k τ l).leaves) : c.length ≤ threshold τ := by
  induction l using build.induct (k := k) (τ := τ) with
  | case1 l hl => rw [build_leaf hl] at h; simp [Tree.leaves] at h; subst h; exact hl
  | case2 l hl ih =>
    rw [build_node hl, leaves_node] at h
    simp only [List.mem_flatten, List.mem_map] at h
    obtain ⟨_, ⟨t, ⟨c', hc', rfl⟩, rfl⟩, hc⟩ := h
    exact ih c' hc' hc

theorem sum_le_length_mul {α : Type} (xs : List α) (f : α → Nat) (b : Nat)
    (h : ∀ x ∈ xs, f x ≤ b) : (xs.map f).sum ≤ xs.length * b := by
  induction xs with
  | nil => simp
  | cons x xs ih =>
    simp only [List.map_cons, List.sum_cons, List.length_cons, Nat.succ_mul]
    have := h x (List.mem_cons_self ..)
    have := ih fun y hy => h y (List.mem_cons_of_mem _ hy)
    omega

/-- The paper's call count, as a bound: a text of length at most `τ·kᵈ` has
at most `kᵈ` leaves. -/
theorem leaves_le_pow {α : Type} (k τ d : Nat) (l : List α)
    (h : l.length ≤ threshold τ * branching k ^ d) : (build k τ l).leaves.length ≤ branching k ^ d := by
  induction d generalizing l with
  | zero => rw [build_leaf (by simpa using h)]; simp [Tree.leaves]
  | succ d ih =>
    by_cases hl : l.length ≤ threshold τ
    · rw [build_leaf hl]; simp [Tree.leaves]; exact Nat.one_le_pow _ _ (by have := two_le_branching k; omega)
    · rw [build_node hl, leaves_node, List.length_flatten, Nat.pow_succ, Nat.mul_comm]
      simp only [List.map_map]
      have hpos : 1 ≤ threshold τ * branching k ^ d :=
        Nat.mul_le_mul (one_le_threshold τ) (Nat.one_le_pow _ _ (by have := two_le_branching k; omega))
      refine Nat.le_trans (sum_le_length_mul _ _ (branching k ^ d) fun c hc => ih c ?_) ?_
      · have hc := length_le_of_mem_split hc
        have hp : pieceSize l.length k ≤ threshold τ * branching k ^ d := by
          apply pieceSize_le
          rw [Nat.pow_succ, ← Nat.mul_assoc] at h; exact h
        omega
      · exact Nat.mul_le_mul_right _ (length_split_le k l)

/-! ## Depth -/

/-- Try depths `d, d+1, …` (at most `fuel` of them) for the first with
`n ≤ τ·kᵈ`. -/
def depthFrom (n τ k : Nat) : Nat → Nat → Nat
  | 0, d => d
  | fuel + 1, d => if n ≤ threshold τ * branching k ^ d then d else depthFrom n τ k fuel (d + 1)

/-- The depth: the least `d` with `n ≤ τ·kᵈ`, that is `⌈log_k(n/τ)⌉`. -/
def depth (n τ k : Nat) : Nat := depthFrom n τ k n 0

theorem le_pow_self (n k : Nat) : n ≤ threshold τ * branching k ^ n := by
  have h1 : n < 2 ^ n := Nat.lt_two_pow_self
  have h2 : 2 ^ n ≤ branching k ^ n := Nat.pow_le_pow_left (two_le_branching k) n
  have h3 : branching k ^ n ≤ threshold τ * branching k ^ n :=
    Nat.le_mul_of_pos_left _ (by have := one_le_threshold τ; omega)
  omega

theorem depthFrom_spec (n τ k : Nat) : ∀ fuel d, d + fuel = n →
    n ≤ threshold τ * branching k ^ depthFrom n τ k fuel d
  | 0, d, h => by simp [depthFrom]; subst h; simpa using le_pow_self (τ := τ) d k
  | fuel + 1, d, h => by
    simp only [depthFrom]
    split
    · assumption
    · exact depthFrom_spec n τ k fuel (d + 1) (by omega)

theorem le_depth (n τ k : Nat) : n ≤ threshold τ * branching k ^ depth n τ k :=
  depthFrom_spec n τ k n 0 (by omega)

/-- **Theorem 1.** The recursion tree of `l` has at most `kᵈ` leaves, for the
planned depth `d`. -/
theorem leaves_le (k τ : Nat) (l : List α) :
    (build k τ l).leaves.length ≤ branching k ^ depth l.length τ k :=
  leaves_le_pow k τ _ l (le_depth _ _ _)

end EleRlm
