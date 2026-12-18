import TileProof.Interp

/-!
# What loads and stores mean

`TileProof.Bounds` says every access is in bounds. This file says what the
accesses do, for every shape:

* `Tile.get_ofFn`: a tile built by `Tile.ofFn` has the entries it was built from.
* `loadFrom_get`: lane `(i, j)` of a loaded block is the matrix's entry at
  `(r0 + i, c0 + j)` when that is inside the matrix (`read_of_lt`), and `0`
  when it is not (`read_of_not_lt`): Triton's `tl.load(…, mask, other=0.0)`.
* `write_read_self`, `write_read_other`: a masked write changes exactly its own
  entry.
* `storeInto_read_mem`, `storeInto_read_not_mem`: a store writes lane `(i, j)`
  of the tile to `(r0 + i, c0 + j)`, if that is inside the matrix, and changes
  nothing else.
* `range_covers`: `for j in range(lo, hi, step)` reaches every `c` with
  `lo ≤ c < hi` in exactly one iteration, as `covered_once` does for the grid.

With `covered_once`, these give the property a blocked kernel is written for:
every entry of the output is written by exactly one program, in exactly one
lane, with the value that lane computed.

Core Lean only.
-/

namespace TileProof

/-! ## Tiles -/

theorem Tile.get_ofFn {rows cols i j : Nat} (f : Nat → Nat → Float)
    (hi : i < rows) (hj : j < cols) : (Tile.ofFn rows cols f).get i j = f i j := by
  have hc : 0 < cols := by omega
  have hk : i * cols + j < rows * cols := offset_lt hi hj
  have hdiv : (i * cols + j) / cols = i := by
    rw [Nat.add_comm, Nat.add_mul_div_right _ _ hc, Nat.div_eq_of_lt hj, Nat.zero_add]
  have hmod : (i * cols + j) % cols = j := by
    rw [Nat.add_comm, Nat.add_mul_mod_self_right, Nat.mod_eq_of_lt hj]
  simp [Tile.get, Tile.ofFn, hk, hdiv, hmod]

/-- Lane `(i, j)` of a loaded block is the masked read at `(r0 + i, c0 + j)`. -/
theorem loadFrom_get (m : Mat) {r0 c0 br bc i j : Nat} (hi : i < br) (hj : j < bc) :
    (Block.loadFrom m r0 c0 br bc).get i j = m.read (r0 + i) (c0 + j) := by
  simp [Block.loadFrom, Tile.get_ofFn _ hi hj]

/-! ## Writes -/

theorem FloatArray.getElem_mk (d : Array Float) (i : Nat) (h : i < ({ data := d } : FloatArray).size) :
    ({ data := d } : FloatArray)[i]'h = d[i]'h := rfl

theorem FloatArray.getElem_set_self' (a : FloatArray) (i : Nat) (v : Float) (h : i < a.size)
    (h2 : i < (a.set i v h).size) : (a.set i v h)[i] = v := by
  simp only [FloatArray.set]; rw [FloatArray.getElem_mk]; exact Array.getElem_set_self _

theorem FloatArray.getElem_set_ne' (a : FloatArray) (i j : Nat) (v : Float) (h : i < a.size)
    (hne : i ≠ j) (h2 : j < (a.set i v h).size) (h3 : j < a.size) : (a.set i v h)[j] = a[j] := by
  simp only [FloatArray.set]; rw [FloatArray.getElem_mk]; exact Array.getElem_set_ne _ _ hne

/-- Reading back an in-bounds write gives the value written. -/
theorem Mat.write_read_self (m : Mat) {r c : Nat} (v : Float) (hr : r < m.rows) (hc : c < m.cols) :
    (m.write r c v).read r c = v := by
  unfold Mat.write
  rw [dite_eq_left ⟨hr, hc⟩]
  unfold Mat.read
  rw [dite_eq_left ⟨hr, hc⟩]
  exact FloatArray.getElem_set_self' _ _ _ _ _

/-- A write leaves every other entry alone. -/
theorem Mat.write_read_other (m : Mat) {r c r' c' : Nat} (v : Float) (h : (r, c) ≠ (r', c')) :
    (m.write r c v).read r' c' = m.read r' c' := by
  unfold Mat.write
  split
  · rename_i hin
    unfold Mat.read
    by_cases hin' : r' < m.rows ∧ c' < m.cols
    · rw [dite_eq_left hin', dite_eq_left hin']
      have hne : r * m.cols + c ≠ r' * m.cols + c' := by
        intro e
        have := offset_inj hin.2 hin'.2 e
        exact h (by rw [this.1, this.2])
      exact FloatArray.getElem_set_ne' _ _ _ _ _ hne _ _
    · rw [dite_eq_right hin', dite_eq_right hin']
  · rfl

/-- A sequence of writes: the entry at `p` ends as the value written there, if
`p` is written and every write to `p` carries the same value `v`; otherwise it
keeps its old value. -/
theorem foldl_writes_read (L : List ((Nat × Nat) × Float)) (p : Nat × Nat) (v : Float)
    (hv : ∀ w, (p, w) ∈ L → w = v) :
    ∀ m : Mat, p.1 < m.rows → p.2 < m.cols →
      (L.foldl (fun m (q, w) => m.write q.1 q.2 w) m).read p.1 p.2 =
        if p ∈ L.map Prod.fst then v else m.read p.1 p.2 := by
  induction L with
  | nil => intro m _ _; simp
  | cons hd L ih =>
    intro m hr hc
    obtain ⟨q, w⟩ := hd
    rw [List.foldl_cons]
    have hv' : ∀ w, (p, w) ∈ L → w = v := fun w h => hv w (List.mem_cons_of_mem _ h)
    rw [ih hv' _ (by rw [Mat.write_rows]; exact hr) (by rw [Mat.write_cols]; exact hc)]
    by_cases hq : q = p
    · subst hq
      have : w = v := hv w (by simp)
      subst this
      rw [Mat.write_read_self _ _ hr hc]
      simp
    · have hne : (q.1, q.2) ≠ (p.1, p.2) := by
        intro e; exact hq (Prod.ext (congrArg Prod.fst e) (congrArg Prod.snd e))
      rw [Mat.write_read_other _ _ hne]
      have : (p ∈ List.map Prod.fst ((q, w) :: L)) ↔ p ∈ List.map Prod.fst L := by
        rw [List.map_cons, List.mem_cons]
        exact ⟨fun h => h.resolve_left (Ne.symm hq), Or.inr⟩
      simp only [this]

/-- Writes keep a matrix's shape. -/
theorem foldl_writes_shape (L : List ((Nat × Nat) × Float)) :
    ∀ m : Mat, (L.foldl (fun m (q, w) => m.write q.1 q.2 w) m).rows = m.rows ∧
      (L.foldl (fun m (q, w) => m.write q.1 q.2 w) m).cols = m.cols := by
  induction L with
  | nil => intro m; exact ⟨rfl, rfl⟩
  | cons hd L ih =>
    intro m
    rw [List.foldl_cons]
    obtain ⟨h1, h2⟩ := ih (m.write hd.1.1 hd.1.2 hd.2)
    exact ⟨h1.trans (Mat.write_rows _ _ _ _), h2.trans (Mat.write_cols _ _ _ _)⟩

/-! ## Stores -/

theorem mem_lanes {r c i j : Nat} : (i, j) ∈ lanes r c ↔ i < r ∧ j < c := by
  simp [lanes]

/-- The writes a store makes. -/
def storeWrites (r0 c0 : Nat) (t : Tile) : List ((Nat × Nat) × Float) :=
  (lanes t.rows t.cols).map fun (i, j) => ((r0 + i, c0 + j), t.get i j)

theorem storeInto_eq (m : Mat) (r0 c0 : Nat) (t : Tile) :
    Block.storeInto m r0 c0 t = (storeWrites r0 c0 t).foldl (fun m (q, w) => m.write q.1 q.2 w) m := by
  simp [Block.storeInto, storeWrites, List.foldl_map]

/-- A store writes lane `(i, j)` to `(r0 + i, c0 + j)` when that entry is inside
the matrix. -/
theorem storeInto_read_mem (m : Mat) (r0 c0 : Nat) (t : Tile) {i j : Nat}
    (hi : i < t.rows) (hj : j < t.cols) (hr : r0 + i < m.rows) (hc : c0 + j < m.cols) :
    (Block.storeInto m r0 c0 t).read (r0 + i) (c0 + j) = t.get i j := by
  rw [storeInto_eq]
  have hv : ∀ w, ((r0 + i, c0 + j), w) ∈ storeWrites r0 c0 t → w = t.get i j := by
    intro w h
    simp only [storeWrites, List.mem_map, Prod.mk.injEq] at h
    obtain ⟨⟨i', j'⟩, _, ⟨h1, h2⟩, h3⟩ := h
    have : i' = i := by omega
    have : j' = j := by omega
    subst_vars; rfl
  rw [foldl_writes_read _ (r0 + i, c0 + j) _ hv m hr hc]
  have : (r0 + i, c0 + j) ∈ (storeWrites r0 c0 t).map Prod.fst := by
    simp only [storeWrites, List.map_map, List.mem_map]
    exact ⟨(i, j), mem_lanes.mpr ⟨hi, hj⟩, rfl⟩
  simp [this]

/-- …and changes no entry outside its block. -/
theorem storeInto_read_not_mem (m : Mat) (r0 c0 : Nat) (t : Tile) {r c : Nat}
    (h : ¬ (r0 ≤ r ∧ r < r0 + t.rows ∧ c0 ≤ c ∧ c < c0 + t.cols)) :
    (Block.storeInto m r0 c0 t).read r c = m.read r c := by
  by_cases hin : r < m.rows ∧ c < m.cols
  · rw [storeInto_eq]
    have hnm : (r, c) ∉ (storeWrites r0 c0 t).map Prod.fst := by
      simp only [storeWrites, List.map_map, List.mem_map, not_exists, not_and]
      intro ⟨i, j⟩ hl e
      have := mem_lanes.mp hl
      simp only [Function.comp, Prod.mk.injEq] at e
      omega
    have hv : ∀ w, ((r, c), w) ∈ storeWrites r0 c0 t → w = 0 := by
      intro w hw
      exact absurd (List.mem_map_of_mem (f := Prod.fst) hw) hnm
    rw [foldl_writes_read _ (r, c) 0 hv m hin.1 hin.2]
    simp [hnm]
  · -- Outside the matrix both sides read 0; a store keeps the shape.
    have hsh := foldl_writes_shape (storeWrites r0 c0 t) m
    rw [storeInto_eq, Mat.read_of_not_lt _ (by rw [hsh.1, hsh.2]; exact hin),
      Mat.read_of_not_lt _ hin]

/-! ## Loops -/

/-- `for j in range(lo, hi, step)` takes `j = lo + k * step` for `k < cdiv (hi - lo) step`,
and every `c` with `lo ≤ c < hi` falls in exactly one of those steps. -/
theorem range_covers {lo hi step c : Nat} (hs : 0 < step) (h1 : lo ≤ c) (h2 : c < hi) :
    ∃ k, k < cdiv (hi - lo) step ∧ lo + k * step ≤ c ∧ c < lo + k * step + step ∧
      ∀ k', lo + k' * step ≤ c → c < lo + k' * step + step → k' = k := by
  obtain ⟨k, hk, a, b, u⟩ := covered_once (r := c - lo) (R := hi - lo) hs (by omega)
  exact ⟨k, hk, by omega, by omega, fun k' h1' h2' => u k' (by omega) (by omega)⟩

end TileProof
