import AtenModel.Linalg
open AtenModel.Linalg
namespace AtenModel.Linalg.Proofs
set_option linter.unusedSectionVars false
variable {α : Type} [Fieldish α]

/-- The pivot search of step `j`. -/
def pivot (a : Mat α) (m j : Nat) : Nat :=
  (List.range' (j + 1) (m - (j + 1))).foldl
    (fun p i => if Fieldish.absGt (a.get i j) (a.get p j) then i else p) j

/-- Swap rows `p` and `j`. -/
def swapR (a : Mat α) (p j : Nat) : Mat α :=
  (a.set! p (a.getD j #[])).set! j (a.getD p #[])

/-- Scale column `j` below the diagonal by `r`. -/
def scaleCol (a : Mat α) (m j : Nat) (r : α) : Mat α :=
  (List.range' (j + 1) (m - (j + 1))).foldl (fun b i => b.set i j (b.get i j * r)) a

/-- The Schur-complement update of step `j`. -/
def elim (a : Mat α) (m n j : Nat) : Mat α :=
  (List.range' (j + 1) (m - (j + 1))).foldl
    (fun b i => (List.range' (j + 1) (n - (j + 1))).foldl
      (fun c l => c.set i l (c.get i l - b.get i j * c.get j l)) b) a

/-- One step of `luFactor`. -/
def step (m n : Nat) (s : Mat α × Array Nat × Nat) (j : Nat) : Mat α × Array Nat × Nat :=
  let p := pivot s.1 m j
  if Fieldish.isZero (s.1.get p j) then
    (elim s.1 m n j, s.2.1.push p, if s.2.2 == 0 then j + 1 else s.2.2)
  else
    let b := if p != j then swapR s.1 p j else s.1
    (elim (scaleCol b m j (Fieldish.one / b.get j j)) m n j, s.2.1.push p, s.2.2)


def steps (a : Mat α) (m n k : Nat) : Mat α × Array Nat × Nat :=
  (List.range' 0 k).foldl (step m n) (a, #[], 0)

theorem ite_yield {β : Type} (c : Prop) [Decidable c] (x y : β) :
    (if c then pure (ForInStep.yield x) else pure (ForInStep.yield y) : Id (ForInStep β)) =
      pure (ForInStep.yield (if c then x else y)) := by split <;> rfl

theorem luFactor_eq (a : Mat α) (m n : Nat) :
    luFactor a m n = let s := steps a m n (min m n); ⟨s.1, s.2.1, s.2.2⟩ := by
  simp only [luFactor, steps, Std.Legacy.Range.forIn_eq_forIn_range', List.forIn_pure_yield_eq_foldl,
    Id.run, bind_pure_comp, map_pure, Std.Legacy.Range.size, ite_yield, Nat.add_sub_cancel, Nat.div_one,
    Nat.sub_zero]

  have hF : ∀ (f g : Mat α × Array Nat × Nat → Nat → Mat α × Array Nat × Nat), (∀ b j, f b j = g b j) →
      ∀ l init, List.foldl f init l = List.foldl g init l := by
    intro f g h l init; rw [show f = g from funext fun b => funext fun j => h b j]
  rw [hF _ (step m n) ?_]
  · rfl
  intro b j
  simp only [step, pivot, swapR, scaleCol, elim]
  split <;> split <;> simp_all

/-- `a` is an `m × n` matrix: `m` rows of `n` entries each. -/
def WF (a : Mat α) (m n : Nat) : Prop := a.size = m ∧ ∀ i (h : i < a.size), a[i].size = n

theorem get_eq (a : Mat α) (i j : Nat) : a.get i j = (a.getD i #[]).getD j default := rfl

theorem get_set (a : Mat α) {m n : Nat} (ha : WF a m n) {i j : Nat} (hi : i < m) (hj : j < n) (v : α) (i' j' : Nat) :
    (a.set i j v).get i' j' = if i' = i ∧ j' = j then v else a.get i' j' := by
  obtain ⟨hs, hr⟩ := ha
  simp only [Mat.set, Mat.get, Array.getD_eq_getD_getElem?, Array.getElem?_modify]
  by_cases h1 : i' = i
  · subst h1
    have : i' < a.size := hs ▸ hi
    simp [Array.getElem?_eq_getElem this, Array.set!_eq_setIfInBounds, Array.getElem?_setIfInBounds]
    by_cases h2 : j' = j
    · subst h2; simp [hr i' this, hj]
    · simp [h2, Ne.symm h2]
  · simp [Ne.symm h1, h1]

theorem wf_set {a : Mat α} {m n : Nat} (ha : WF a m n) (i j : Nat) (v : α) : WF (a.set i j v) m n := by
  obtain ⟨hs, hr⟩ := ha
  refine ⟨by simp [Mat.set, hs], fun k hk => ?_⟩
  have hk' : k < m := by simpa [Mat.set, hs] using hk
  simp only [Mat.set, Array.getElem_modify]
  split <;> simp [Array.set!_eq_setIfInBounds, hr k (hs ▸ hk')]


theorem wf_foldl {β : Type} {m n : Nat} (f : Mat α → β → Mat α) (hf : ∀ b x, WF b m n → WF (f b x) m n) :
    ∀ (L : List β) (b : Mat α), WF b m n → WF (L.foldl f b) m n
  | [], _, h => h
  | x :: xs, b, h => wf_foldl f hf xs (f b x) (hf b x h)

theorem get_scale {m n j : Nat} (hj : j < n) (r : α) :
    ∀ (L : List Nat) (b : Mat α), WF b m n → (∀ i ∈ L, i < m) → L.Nodup → ∀ i l,
      (L.foldl (fun b i => b.set i j (b.get i j * r)) b).get i l =
        if i ∈ L ∧ l = j then b.get i l * r else b.get i l
  | [], _, _, _, _, _, _ => by simp
  | x :: xs, b, hb, hL, hN, i, l => by
    have hx := hL x (by simp)
    have hb' := wf_set hb x j (b.get x j * r)
    rw [List.foldl_cons, get_scale hj r xs _ hb' (fun i h => hL i (by simp [h])) (List.nodup_cons.1 hN).2]
    have hxs := (List.nodup_cons.1 hN).1
    rw [get_set b hb hx hj]
    by_cases h1 : i = x
    · subst h1; by_cases h2 : l = j
      · subst h2; simp [hxs]
      · simp [hxs, h2]
    · by_cases h2 : l = j <;> simp [h1, h2]

theorem get_inner {m n i j : Nat} (hi : i < m) (hij : i ≠ j) (k : α) :
    ∀ (L : List Nat) (c : Mat α), WF c m n → (∀ l ∈ L, l < n) → L.Nodup → ∀ i' l',
      (L.foldl (fun c l => c.set i l (c.get i l - k * c.get j l)) c).get i' l' =
        if i' = i ∧ l' ∈ L then c.get i l' - k * c.get j l' else c.get i' l'
  | [], _, _, _, _, _, _ => by simp
  | x :: xs, c, hc, hL, hN, i', l' => by
    have hx := hL x (by simp)
    have hc' := wf_set hc i x (c.get i x - k * c.get j x)
    rw [List.foldl_cons, get_inner hi hij k xs _ hc' (fun l h => hL l (by simp [h])) (List.nodup_cons.1 hN).2]
    have hxs := (List.nodup_cons.1 hN).1
    simp only [get_set c hc hi hx]
    by_cases h1 : i' = i
    · subst h1
      by_cases h2 : l' = x
      · subst h2; simp [hxs]
      · simp [h2, hij.symm]
    · simp [h1]

theorem get_elim {m n j : Nat} (a : Mat α) (ha : WF a m n) (i l : Nat) (hi : i < m) (hl : l < n) :
    (elim a m n j).get i l = if j < i ∧ j < l then a.get i l - a.get i j * a.get j l else a.get i l := by
  let C := List.range' (j + 1) (n - (j + 1))
  have hC : ∀ l ∈ C, l < n ∧ j < l := by intro l h; simp [C, List.mem_range'_1] at h; omega
  have hCn : C.Nodup := List.nodup_range'
  have hjC : j ∉ C := fun h => by have := hC j h; omega
  have outer : ∀ (R : List Nat) (b : Mat α), WF b m n → (∀ i ∈ R, i < m ∧ j < i) → R.Nodup → ∀ i l,
      (R.foldl (fun b i => C.foldl (fun c l => c.set i l (c.get i l - b.get i j * c.get j l)) b) b).get i l =
        if i ∈ R ∧ l ∈ C then b.get i l - b.get i j * b.get j l else b.get i l := by
    intro R
    induction R with
    | nil => intro b _ _ _ i l; simp
    | cons x xs ih =>
      intro b hb hR hN i l
      have hx := hR x (by simp)
      have hxj : x ≠ j := by omega
      have hb1 := wf_foldl (m := m) (n := n) (fun c l => c.set x l (c.get x l - b.get x j * c.get j l))
        (fun c l h => wf_set h _ _ _) C b hb
      rw [List.foldl_cons, ih _ hb1 (fun i h => hR i (by simp [h])) (List.nodup_cons.1 hN).2]
      have hxs := (List.nodup_cons.1 hN).1
      have g := get_inner (m := m) (n := n) hx.1 hxj (b.get x j) C b hb (fun l h => (hC l h).1) hCn
      simp only [g]
      by_cases h1 : i = x
      · subst h1; simp [hxs]
      · have hij : i ∈ xs → j ≠ i := fun h => by have := hR i (by simp [h]); omega
        by_cases h2 : i ∈ xs
        · simp [h1, h2, hjC, Ne.symm hxj]
        · simp [h1, h2]
  have hR : ∀ i ∈ List.range' (j + 1) (m - (j + 1)), i < m ∧ j < i := by
    intro i h; simp [List.mem_range'_1] at h; omega
  rw [elim, outer _ a ha hR List.nodup_range']
  simp only [C, List.mem_range'_1]
  by_cases h : j < i ∧ j < l
  · simp [h]; omega
  · split
    · exfalso; omega
    · rfl


/-- The row that row `i` of `swapR a p j` came from. -/
def swapIdx (p j i : Nat) : Nat := if i = j then p else if i = p then j else i

theorem get_swapR {a : Mat α} {m n p j : Nat} (ha : WF a m n) (hp : p < m) (hj : j < m) (i l : Nat) :
    (swapR a p j).get i l = a.get (swapIdx p j i) l := by
  obtain ⟨hs, _⟩ := ha
  have hp' : p < a.size := hs ▸ hp
  have hj' : j < a.size := hs ▸ hj
  simp only [swapR, Mat.get, swapIdx, Array.getD_eq_getD_getElem?, Array.set!_eq_setIfInBounds,
    Array.getElem?_setIfInBounds, Array.getElem?_eq_getElem hp', Array.getElem?_eq_getElem hj']
  by_cases h1 : i = j
  · subst h1; simp [hp', hj']
  · by_cases h2 : i = p
    · subst h2; simp [Ne.symm h1, hj', h1, hp']
    · simp [Ne.symm h1, Ne.symm h2, h1, h2]

theorem wf_swapR {a : Mat α} {m n p j : Nat} (ha : WF a m n) (hp : p < m) (hj : j < m) : WF (swapR a p j) m n := by
  obtain ⟨hs, hr⟩ := ha
  refine ⟨by simp [swapR, Array.set!_eq_setIfInBounds, hs], fun k hk => ?_⟩
  have hp' : p < a.size := hs ▸ hp
  have hj' : j < a.size := hs ▸ hj
  simp only [swapR, Array.set!_eq_setIfInBounds, Array.getD_eq_getD_getElem?, Array.getElem?_eq_getElem hp',
    Array.getElem?_eq_getElem hj', Option.getD_some, Array.getElem_setIfInBounds]
  have hk' : k < a.size := by simpa [swapR, Array.set!_eq_setIfInBounds] using hk
  rw [Array.getElem_setIfInBounds (by simpa using hk')]
  split
  · exact hr p hp'
  · rw [Array.getElem_setIfInBounds (by simpa using hk')]
    split
    · exact hr j hj'
    · exact hr k hk'

theorem pivot_bounds (a : Mat α) {m j : Nat} (hj : j < m) : j ≤ pivot a m j ∧ pivot a m j < m := by
  have : ∀ (L : List Nat) (p : Nat), j ≤ p → p < m → (∀ i ∈ L, j ≤ i ∧ i < m) →
      j ≤ L.foldl (fun p i => if Fieldish.absGt (a.get i j) (a.get p j) then i else p) p ∧
      L.foldl (fun p i => if Fieldish.absGt (a.get i j) (a.get p j) then i else p) p < m := by
    intro L
    induction L with
    | nil => intro p h1 h2 _; exact ⟨h1, h2⟩
    | cons x xs ih =>
      intro p h1 h2 hL
      have hx := hL x (by simp)
      simp only [List.foldl_cons]
      split
      · exact ih x hx.1 hx.2 (fun i h => hL i (by simp [h]))
      · exact ih p h1 h2 (fun i h => hL i (by simp [h]))
  exact this _ j (Nat.le_refl _) hj (fun i h => by simp [List.mem_range'_1] at h; omega)


/-- What partial pivoting needs of `absGt`: only a nonzero value beats another,
and every nonzero value beats zero. `|a| > |b|` has both properties. -/
structure PivotOK : Prop where
  nonzero : ∀ x y : α, Fieldish.absGt x y = true → Fieldish.isZero x = false
  beatsZero : ∀ x y : α, Fieldish.isZero y = true → Fieldish.isZero x = false → Fieldish.absGt x y = true

/-- A zero pivot means the search never moved, and the whole column below the
diagonal is zero. -/
theorem pivot_zero (h : PivotOK (α := α)) (a : Mat α) (m j : Nat)
    (hz : Fieldish.isZero (a.get (pivot a m j) j) = true) :
    pivot a m j = j ∧ ∀ i, j ≤ i → i < m → Fieldish.isZero (a.get i j) = true := by
  have key : ∀ (L : List Nat) (p : Nat),
      Fieldish.isZero (a.get (L.foldl (fun p i => if Fieldish.absGt (a.get i j) (a.get p j) then i else p) p) j) = true →
      L.foldl (fun p i => if Fieldish.absGt (a.get i j) (a.get p j) then i else p) p = p ∧
        Fieldish.isZero (a.get p j) = true ∧ ∀ i ∈ L, Fieldish.isZero (a.get i j) = true := by
    intro L
    induction L with
    | nil => intro p hp; exact ⟨rfl, hp, by simp⟩
    | cons x xs ih =>
      intro p hp
      simp only [List.foldl_cons] at hp ⊢
      by_cases hg : Fieldish.absGt (a.get x j) (a.get p j) = true
      · simp only [hg, if_true] at hp ⊢
        have := (ih x hp).2.1
        have := h.nonzero _ _ hg
        simp_all
      · simp only [hg] at hp ⊢
        obtain ⟨h1, h2, h3⟩ := ih p hp
        refine ⟨by simpa using h1, h2, ?_⟩
        intro i hi
        simp only [List.mem_cons] at hi
        rcases hi with rfl | hi
        · cases hx : Fieldish.isZero (a.get i j)
          · exact absurd (h.beatsZero _ _ h2 hx) hg
          · rfl
        · exact h3 i hi
  obtain ⟨h1, h2, h3⟩ := key _ j hz
  refine ⟨h1, fun i hi1 hi2 => ?_⟩
  by_cases hij : i = j
  · subst hij; exact h2
  · exact h3 i (by simp [List.mem_range'_1]; omega)


/-! ## One step -/

theorem swapIdx_self (j i : Nat) : swapIdx j j i = i := by simp only [swapIdx]; split <;> simp_all

theorem wf_scaleCol {a : Mat α} {m n : Nat} (ha : WF a m n) (j : Nat) (r : α) : WF (scaleCol a m j r) m n :=
  wf_foldl _ (fun b i h => wf_set h i j _) _ a ha

theorem wf_elim {a : Mat α} {m n : Nat} (ha : WF a m n) (j : Nat) : WF (elim a m n j) m n :=
  wf_foldl _ (fun b i h => wf_foldl _ (fun c l h' => wf_set h' _ _ _) _ b h) _ a ha

/-- The matrix the step pivots: rows `p` and `k` swapped (nothing, when `p = k`). -/
theorem get_pivoted {a : Mat α} {m n p k : Nat} (ha : WF a m n) (hp : p < m) (hk : k < m) (i l : Nat) :
    (if (p != k) = true then swapR a p k else a).get i l = a.get (swapIdx p k i) l := by
  split
  · exact get_swapR ha hp hk i l
  · rename_i h; simp at h; subst h; rw [swapIdx_self]

theorem wf_pivoted {a : Mat α} {m n p k : Nat} (ha : WF a m n) (hp : p < m) (hk : k < m) :
    WF (if (p != k) = true then swapR a p k else a) m n := by
  split
  · exact wf_swapR ha hp hk
  · exact ha

theorem get_scaleCol {a : Mat α} {m n j : Nat} (ha : WF a m n) (hj : j < n) (r : α) (i l : Nat) (hi : i < m) :
    (scaleCol a m j r).get i l = if j < i ∧ l = j then a.get i l * r else a.get i l := by
  rw [scaleCol, get_scale hj r _ a ha (fun i h => by simp [List.mem_range'_1] at h; omega) List.nodup_range']
  simp only [List.mem_range'_1]
  by_cases h : j < i ∧ l = j
  · rw [if_pos (by omega), if_pos h]
  · split
    · exfalso; omega
    · rfl

theorem step_piv (m n : Nat) (s : Mat α × Array Nat × Nat) (k : Nat) :
    (step m n s k).2.1 = s.2.1.push (pivot s.1 m k) := by
  simp only [step]; split <;> rfl

theorem wf_step {m n k : Nat} (s : Mat α × Array Nat × Nat) (hs : WF s.1 m n) (hk : k < m) :
    WF (step m n s k).1 m n := by
  have hp := (pivot_bounds s.1 hk).2
  simp only [step]
  split
  · exact wf_elim hs k
  · exact wf_elim (wf_scaleCol (wf_pivoted hs hp hk) k _) k

/-! ## Row swaps -/

section Rows
variable {β : Type}

/-- Swap rows `p` and `j` of any array of rows (`swapR` and the body of `swapRows`). -/
def swapRow [Inhabited β] (b : Array β) (p j : Nat) : Array β := (b.set! p (b.getD j default)).set! j (b.getD p default)

theorem getD_swapRow [Inhabited β] (b : Array β) {p j : Nat} (hp : p < b.size) (hj : j < b.size) (i : Nat) :
    (swapRow b p j).getD i default = b.getD (swapIdx p j i) default := by
  simp only [swapRow, swapIdx, Array.getD_eq_getD_getElem?, Array.set!_eq_setIfInBounds,
    Array.getElem?_setIfInBounds, Array.getElem?_eq_getElem hp, Array.getElem?_eq_getElem hj]
  by_cases h1 : i = j
  · subst h1; simp [hp, hj]
  · by_cases h2 : i = p
    · subst h2; simp [Ne.symm h1, hj, h1, hp]
    · simp [Ne.symm h1, Ne.symm h2, h1, h2]

theorem size_swapRow [Inhabited β] (b : Array β) (p j : Nat) : (swapRow b p j).size = b.size := by
  simp [swapRow, Array.set!_eq_setIfInBounds]

/-- `swapRows`, as a fold. -/
def swapRowsF [Inhabited β] (piv : Array Nat) (b : Array β) : Array β :=
  (List.range piv.size).foldl (fun b j => if piv[j]! != j then swapRow b piv[j]! j else b) b

theorem swapRows_eq [Inhabited β] (piv : Array Nat) (b : Array (Array β)) : swapRows piv b = swapRowsF piv b := by
  simp only [swapRows, swapRowsF, swapRow, Id.run, List.forIn_pure_yield_eq_foldl, ite_yield, Bool.false_eq_true,
    if_false]
  rfl

/-- The row of `b` that row `c` of `swapRows piv b` holds. -/
def pidx (piv : Array Nat) (c : Nat) : Nat := (List.range piv.size).foldr (fun j c => swapIdx piv[j]! j c) c

theorem getD_swapRowsF [Inhabited β] (piv : Array Nat) (b : Array β) (hp : ∀ j < piv.size, piv[j]! < b.size ∧ j < b.size)
    (c : Nat) : (swapRowsF piv b).getD c default = b.getD (pidx piv c) default := by
  have : ∀ (L : List Nat) (b : Array β), (∀ j ∈ L, piv[j]! < b.size ∧ j < b.size) → ∀ c,
      (L.foldl (fun b j => if piv[j]! != j then swapRow b piv[j]! j else b) b).getD c default =
        b.getD (L.foldr (fun j c => swapIdx piv[j]! j c) c) default := by
    intro L
    induction L with
    | nil => intro b _ c; rfl
    | cons x xs ih =>
      intro b hb c
      have hx := hb x (by simp)
      rw [List.foldl_cons, ih]
      · rw [List.foldr_cons]
        split
        · exact getD_swapRow b hx.1 hx.2 _
        · rename_i h; simp at h; simp [swapIdx, h]; split <;> simp_all
      · intro j hj; split <;> simp [size_swapRow, hb j (by simp [hj])]
  exact this _ b (fun j h => hp j (List.mem_range.1 h)) c

end Rows

end AtenModel.Linalg.Proofs
