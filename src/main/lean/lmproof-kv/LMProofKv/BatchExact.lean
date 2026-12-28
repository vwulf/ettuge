import LMProof.SpeculativeExact
import LMProofKv.Batch

/-!
# A pass over many tokens is one token at a time

`Batch.forward` reads many tokens in one pass, of one text or of several. `forward_exact`
says that it gives, bit for bit, the logits that `LMProof.Decode` gives when it reads each
text alone, one token after the other; and that it leaves every text's cache as that
decoder would, only with the keys stored in panels.

Nothing is assumed about `Float`. A token's row goes through the same operations on the
same numbers in the same order, whatever else is in the pass, and the proof follows it:

* **Panels** (`unpack_get`, `packRows_panels`, `matPacked_eq`): interleaving rows and
  reading them back gives the same numbers.
* **Rows** (`Lane`): row `r` of a part, in the pass, is the row of that token when its whole
  text is computed at once, which `LMProof.CacheExact` ties to the cache.
* **The caches** (`Grown`): each layer adds the part's rows to its own text's cache and
  touches no other.

Not covered: that the C of `c/kv_batch.c`, which runs in place of these definitions, computes
what they say. `lmproof-kv-check` tests that. Core Lean only.
-/

namespace LMProofKv.Batch

open LMProof.Model LMProof.Decode LMProof.CacheExact
open ProofFormer.Buffer (tabulate ofFn sumTo at!)

/-! ## Panels -/

theorem slot_eq (w j l : Nat) : slot w j l = lanes * (j / lanes * w + l) + j % lanes := by
  unfold slot lanes
  rw [Nat.mul_add, Nat.mul_comm (j / 8) 8, Nat.mul_assoc, Nat.mul_comm l 8]

theorem slot_inj {w j j' l l' : Nat} (hl : l < w) (hl' : l' < w) (h : slot w j l = slot w j' l') : j = j' ∧ l = l' := by
  rw [slot_eq, slot_eq] at h
  unfold lanes at h
  have hm : j % 8 = j' % 8 := by omega
  have hd : j / 8 * w + l = j' / 8 * w + l' := by omega
  have h1 : j / 8 = j' / 8 := by
    by_cases e : j / 8 = j' / 8
    · exact e
    · exact absurd hd (idx_ne e hl hl')
  rw [h1] at hd
  omega

/-- Room for `n` rows in whole panels. -/
def room (w n : Nat) : Nat := (n + lanes - 1) / lanes * lanes * w

theorem slot_lt {w n j l : Nat} (hj : j < n) (hl : l < w) : slot w j l < room w n := by
  rw [slot_eq]
  have h1 : j / 8 * w + l < (n + 8 - 1) / 8 * w := idx_lt (by omega) hl
  have e : room w n = 8 * ((n + 8 - 1) / 8 * w) := by
    unfold room lanes; rw [Nat.mul_comm _ 8, Nat.mul_assoc]
  rw [e]; unfold lanes; omega

theorem room_mono {w m n : Nat} (h : m ≤ n) : room w m ≤ room w n := by
  unfold room lanes
  exact Nat.mul_le_mul_right _ (Nat.mul_le_mul_right _ (by omega))

/-- `P` has the first `n` rows of `A`, in panels, and room for no more. -/
def Panels (w n : Nat) (P A : FloatArray) : Prop :=
  P.data.size = room w n ∧ ∀ j < n, ∀ l < w, P[slot w j l]! = A[j * w + l]!

theorem unpack_get {w rows j l : Nat} (P : FloatArray) (hj : j < rows) (hl : l < w) :
    (unpack w rows P)[j * w + l]! = P[slot w j l]! := by
  unfold unpack
  rw [get_fn _ _ (idx_lt hj hl), div_flat hl, mod_flat hl]

theorem getD_eq (x : FloatArray) (i : Nat) : x[i]?.getD 0 = x[i]! := by
  by_cases h : i < x.size
  · rw [getElem?_pos x i h, getElem!_pos x i h]; rfl
  · rw [getElem?_neg x i h, getElem!_neg x i h]; rfl

theorem grow_get (n : Nat) (P : FloatArray) :
    ((List.range n).foldl (fun P _ => P.push 0) P).data.size = P.data.size + n ∧
    ∀ i < P.data.size, ((List.range n).foldl (fun P _ => P.push 0) P)[i]! = P[i]! := by
  rw [push_foldl (fun _ => 0)]
  refine ⟨by simp, fun i hi => ?_⟩
  rw [get!_eq, get!_eq, getElem!_pos _ i (by simp; omega), getElem!_pos P.data i hi, Array.getElem_append_left hi]

/-- Adding `rows` rows to `n`. -/
theorem packRows_panels {w n rows : Nat} {P A x : FloatArray} (h : Panels w n P A)
    (hx : ∀ r < rows, ∀ l < w, x[r * w + l]! = A[(n + r) * w + l]!) : Panels w (n + rows) (packRows w n rows P x) A := by
  unfold packRows; loops
  simp only [getD_eq]
  have hg := grow_get (room w (n + rows) - P.data.size) P
  have hroom : room w n ≤ room w (n + rows) := room_mono (by omega)
  show Panels _ _ ((List.range rows).foldl _ ((List.range (room w (n + rows) - P.data.size)).foldl _ P)) _
  generalize (List.range (room w (n + rows) - P.data.size)).foldl (fun P _ => P.push 0) P = Q at hg ⊢
  have hQ : Q.data.size = room w (n + rows) := by have := h.1; omega
  have old : ∀ j < n, ∀ l < w, Q[slot w j l]! = A[j * w + l]! := fun j hj l hl => by
    rw [hg.2 _ (by rw [h.1]; exact slot_lt hj hl)]; exact h.2 j hj l hl
  -- After `m` of the new rows.
  have go : ∀ m ≤ rows, let R := (List.range m).foldl (fun P r => (List.range w).foldl
      (fun P l => P.set! (slot w (n + r) l) x[r * w + l]!) P) Q
      R.data.size = room w (n + rows) ∧ ∀ j < n + m, ∀ l < w, R[slot w j l]! = A[j * w + l]! := by
    intro m
    induction m with
    | zero => intro _; exact ⟨hQ, old⟩
    | succ m ih =>
      intro hm
      have ⟨s, v⟩ := ih (by omega)
      simp only [List.range_succ, List.foldl_append, List.foldl_cons, List.foldl_nil]
      generalize (List.range m).foldl (fun P r => (List.range w).foldl
        (fun P l => P.set! (slot w (n + r) l) x[r * w + l]!) P) Q = R at s v ⊢
      have in' : ∀ u ≤ w, let S := (List.range u).foldl (fun P l => P.set! (slot w (n + m) l) x[m * w + l]!) R
          S.data.size = room w (n + rows) ∧ (∀ j < n + m, ∀ l < w, S[slot w j l]! = A[j * w + l]!) ∧
          ∀ l < u, S[slot w (n + m) l]! = A[(n + m) * w + l]! := by
        intro u
        induction u with
        | zero => intro _; exact ⟨s, v, fun l hl => by omega⟩
        | succ u ih =>
          intro hu
          have ⟨a, b, e⟩ := ih (by omega)
          simp only [List.range_succ, List.foldl_append, List.foldl_cons, List.foldl_nil]
          generalize (List.range u).foldl (fun P l => P.set! (slot w (n + m) l) x[m * w + l]!) R = S at a b e ⊢
          refine ⟨by rw [size_set!, a], fun j hj l hl => ?_, fun l hl => ?_⟩
          · rw [get!_set! _ _ _ _ (by rw [a]; exact slot_lt (by omega) hl), ite_eq_right_of_eq_false]
            · exact b j hj l hl
            · exact eq_false fun e => by have := (slot_inj (by omega) hl e).1; omega
          · rw [get!_set! _ _ _ _ (by rw [a]; exact slot_lt (by omega) (by omega))]
            by_cases h' : u = l
            · subst h'; simp only [ite_true]; exact hx m (by omega) u (by omega)
            · rw [ite_eq_right_of_eq_false]
              · exact e l (by omega)
              · exact eq_false fun e => h' (slot_inj (by omega) (by omega) e).2
      have ⟨a, b, e⟩ := in' w (Nat.le_refl w)
      refine ⟨a, fun j hj l hl => ?_⟩
      by_cases h' : j < n + m
      · exact b j h' l hl
      · obtain rfl : j = n + m := by omega
        exact e l hl
  exact go rows (Nat.le_refl _)

theorem panels_empty (w : Nat) (A : FloatArray) : Panels w 0 .empty A :=
  ⟨by simp [room, lanes]; rfl, fun j hj => by omega⟩

/-- `matNT` reads each entry of its weights where `unpack` puts it back. -/
theorem matPacked_eq (n o i : Nat) (x w : FloatArray) : matPacked n o i x (packRows i 0 o .empty w) = matNT n o i x w := by
  have h : Panels i (0 + o) (packRows i 0 o .empty w) w :=
    packRows_panels (panels_empty i w) fun r _ l _ => by rw [Nat.zero_add]
  rw [Nat.zero_add] at h
  unfold matPacked
  refine ext' (by rw [size_matNT, size_matNT]) fun k hk => ?_
  rw [size_matNT] at hk
  obtain ⟨hr, hc, e⟩ := split_idx hk
  rw [← e]
  unfold matNT
  rw [get_tab _ _ _ hr hc, get_tab _ _ _ hr hc]
  refine sumTo_congr fun l hl => ?_
  rw [at_eq (unpack _ _ _), at_eq w, unpack_get _ hc hl, h.2 _ hc l hl]

/-! ## The weights -/

/-- The layer of a parameter is one of the model's. -/
def Within (c : Config) : Param → Prop
  | .attnNorm i | .mlpNorm i | .proj i _ => i < c.nLayers
  | _ => True

/-- The nine parameters of a layer. -/
def block (i : Nat) : Array Param := #[.attnNorm i, .proj i .q, .proj i .k, .proj i .v, .proj i .o, .mlpNorm i,
  .proj i .gate, .proj i .up, .proj i .down]

theorem blocks_get : ∀ L : Nat,
    let F := (List.range L).foldl (fun out i => out ++ block i) #[Param.embed]
    F.size = 1 + 9 * L ∧ F[0]? = some .embed ∧ ∀ i < L, ∀ j < 9, F[1 + 9 * i + j]? = (block i)[j]? := by
  intro L
  induction L with
  | zero => exact ⟨rfl, rfl, fun i hi => by omega⟩
  | succ L ih =>
    obtain ⟨h1, h2, h3⟩ := ih
    simp only [List.range_succ, List.foldl_append, List.foldl_cons, List.foldl_nil]
    generalize (List.range L).foldl (fun out i => out ++ block i) #[Param.embed] = F at h1 h2 h3 ⊢
    refine ⟨by simp [h1, block]; omega, by rw [Array.getElem?_append_left (by omega)]; exact h2, fun i hi j hj => ?_⟩
    by_cases e : i < L
    · rw [Array.getElem?_append_left (by omega)]; exact h3 i e j hj
    · obtain rfl : i = L := by omega
      rw [Array.getElem?_append_right (by omega), h1]; congr 1; omega

/-- The parameter that stands in for another: the embedding for a tied head. -/
def stored (c : Config) : Param → Param
  | .head => if c.tied then .embed else .head
  | p => p

theorem params_index (c : Config) (p : Param) (h : Within c p) : c.params[c.index p]? = some (stored c p) := by
  have ⟨h1, h2, h3⟩ := blocks_get c.nLayers
  have e : c.params = (((List.range c.nLayers).foldl (fun out i => out ++ block i) #[Param.embed]).push .finalNorm) ++
      if c.tied then #[] else #[Param.head] := by
    unfold Config.params; loops
    cases c.tied <;> simp [block] <;> rfl
  rw [e]
  generalize (List.range c.nLayers).foldl (fun out i => out ++ block i) #[Param.embed] = F at h1 h2 h3 ⊢
  have low : ∀ k < 1 + 9 * c.nLayers, ∀ R : Array Param, (F.push .finalNorm ++ R)[k]? = F[k]? := by
    intro k hk R
    rw [Array.getElem?_append_left (by simp; omega), Array.getElem?_push_lt (by omega), getElem?_pos F k (by omega)]
  cases p with
  | embed => rw [Config.index, low _ (by omega), h2]; simp [stored]
  | attnNorm i =>
    have h : i < c.nLayers := h
    rw [Config.index, low _ (by omega)]
    have := h3 i h 0 (by omega); simpa [block, stored] using this
  | mlpNorm i =>
    have h : i < c.nLayers := h
    rw [Config.index, low _ (by omega), h3 i h 5 (by omega)]; simp [block, stored]
  | proj i p =>
    have h : i < c.nLayers := h
    cases p <;> (simp only [Config.index]; rw [low _ (by omega), h3 i h _ (by omega)]; simp [block, stored])
  | finalNorm =>
    rw [Config.index, Array.getElem?_append_left (by simp; omega), ← h1]; simp [stored]
  | head =>
    cases ht : c.tied
    · simp only [Config.index, ht, Bool.false_eq_true, ite_false]
      rw [Array.getElem?_append_right (by simp; omega),
        show 2 + 9 * c.nLayers - (F.push Param.finalNorm).size = 0 by simp; omega]
      simp [stored, ht]
    · simp only [Config.index, ht, ite_true]
      rw [low _ (by omega), h2]; simp [stored, ht]

theorem packed_get (c : Config) (ps : Params) (p : Param) (h : Within c p) :
    (Weights.of c ps).packed[c.index p]! = match c.shape p with
      | [o, i] => packRows i 0 o .empty (W c ps p)
      | _ => W c ps p := by
  have hp := params_index c p h
  have ⟨hl, hp⟩ := Array.getElem?_eq_some_iff.1 hp
  simp only [Weights.of]
  rw [getElem!_pos _ _ (by simpa using hl), Array.getElem_map]
  rw [hp]
  cases p with
  | head => cases ht : c.tied <;> simp [stored, ht, Config.shape, W, Config.index]
  | _ => rfl

/-- A pass with a model's packed matrix is one with the matrix. -/
theorem mat_proj (c : Config) (ps : Params) {i : Nat} (hi : i < c.nLayers) (p : Proj) {o inp : Nat}
    (h : c.shape (.proj i p) = [o, inp]) (n : Nat) (x : FloatArray) :
    matPacked n o inp x (Weights.of c ps).packed[c.index (.proj i p)]! = matNT n o inp x (W c ps (.proj i p)) := by
  rw [packed_get c ps (.proj i p) hi, h]; exact matPacked_eq _ _ _ _ _


/-! ## Rows one after the other -/

/-- `X` has `f 0`, `f 1`, … below `J` one after the other, `f j` with `m j` rows of width `w`. -/
def Stack (w : Nat) (m : Nat → Nat) (f : Nat → FloatArray) (J : Nat) (X : FloatArray) : Prop :=
  X.data.size = total m J * w ∧
  ∀ j < J, ∀ r < m j, ∀ l < w, X[(total m j + r) * w + l]! = (f j)[r * w + l]!

theorem append_get (a b : FloatArray) (i : Nat) :
    (appendRow a b)[i]! = if i < a.data.size then a[i]! else b[i - a.data.size]! := by
  rw [appendRow_eq, get!_eq, get!_eq, get!_eq]
  simp only [getElem!_def]
  rw [Array.getElem?_append]
  by_cases h : i < a.data.size <;> simp only [h, ite_true, ite_false]

theorem Stack.push {w J : Nat} {m : Nat → Nat} {f : Nat → FloatArray} {X y : FloatArray} (h : Stack w m f J X)
    (hs : y.data.size = m J * w) (hy : ∀ i < m J * w, y[i]! = (f J)[i]!) : Stack w m f (J + 1) (appendRow X y) := by
  refine ⟨by rw [appendRow_eq]; simp [h.1, hs, total, Nat.add_mul], fun j hj r hr l hl => ?_⟩
  rw [append_get, h.1]
  by_cases e : j < J
  · have : total m j + m j ≤ total m J := by
      clear hs hy h hj
      induction J with
      | zero => omega
      | succ J ih =>
        simp only [total]
        by_cases e' : j < J
        · have := ih e'; omega
        · obtain rfl : j = J := by omega
          omega
    rw [ite_eq_left (idx_lt (by omega) hl)]
    exact h.2 j e r hr l hl
  · obtain rfl : j = J := by omega
    have e1 : (total m j + r) * w + l = total m j * w + (r * w + l) := by rw [Nat.add_mul, Nat.add_assoc]
    rw [e1, ite_eq_right (by omega), Nat.add_sub_cancel_left]
    exact hy _ (idx_lt hr hl)

theorem stack_empty (w : Nat) (m : Nat → Nat) (f : Nat → FloatArray) : Stack w m f 0 .empty :=
  ⟨by simp [total]; rfl, fun j hj => by omega⟩

theorem stack_all (w : Nat) (m : Nat → Nat) (f : Nat → FloatArray) : ∀ J, (∀ j < J, (f j).data.size = m j * w) →
    Stack w m f J ((List.range J).foldl (fun a j => appendRow a (f j)) .empty)
  | 0, _ => stack_empty w m f
  | J + 1, h => by
    rw [List.range_succ, List.foldl_append]
    exact (stack_all w m f J fun j hj => h j (by omega)).push (h J (by omega)) fun _ _ => rfl

theorem row_lt (m : Nat → Nat) : ∀ {J j r : Nat}, j < J → r < m j → total m j + r < total m J
  | J + 1, j, r, hj, hr => by
    simp only [total]
    by_cases e : j < J
    · have := row_lt m e hr; omega
    · obtain rfl : j = J := by omega
      omega

theorem ids_spec (t : Nat → Array Nat) : ∀ J,
    let X := (List.range J).foldl (fun a j => a ++ t j) #[]
    X.size = total (fun j => (t j).size) J ∧
    ∀ j < J, ∀ r < (t j).size, X[total (fun j => (t j).size) j + r]! = (t j)[r]!
  | 0 => ⟨rfl, fun j hj => by omega⟩
  | J + 1 => by
    have ⟨h1, h2⟩ := ids_spec t J
    simp only [List.range_succ, List.foldl_append, List.foldl_cons, List.foldl_nil]
    refine ⟨by simp [h1, total], fun j hj r hr => ?_⟩
    simp only [getElem!_def, Array.getElem?_append, h1]
    by_cases e : j < J
    · rw [ite_eq_left (row_lt (fun j => (t j).size) e hr)]
      simpa only [getElem!_def] using h2 j e r hr
    · obtain rfl : j = J := by omega
      rw [ite_eq_right (by omega), Nat.add_sub_cancel_left]

/-- An entry of a cut. -/
theorem cut_get (x : FloatArray) {i j k : Nat} (h : i + k < j) : (cut x i j)[k]! = x[i + k]! := by
  rw [get!_eq, get!_eq]
  simp only [cut, slice, getElem!_def, Array.getElem?_extract]
  by_cases e : i + k < x.data.size
  · rw [ite_eq_left (by omega)]
  · rw [ite_eq_right (by omega), Array.getElem?_eq_none (by omega)]

theorem size_cut (x : FloatArray) {i j : Nat} (h : j ≤ x.data.size) : (cut x i j).data.size = j - i := by
  simp only [cut, slice, Array.size_extract]; omega

/-! ## One part of a pass -/

section Pass
variable {c : Config} {ps : Params}

/-- Row `R` of `X`, a pass of `N` rows, is row `r` of `A`, which has the `n` rows of a whole
text; and both are `y` when computed alone. -/
def Lane (w N R n r : Nat) (X A : FloatArray) : Prop := ∃ y, Is N w R X y ∧ Is n w r A y

/-- After `attend`'s part of layer `i`, or before: the cache of a text `ids` that had `p`
tokens and gets `m` more has the new rows in the layers below `i`. -/
structure Grown (c : Config) (ps : Params) (ids : Array Nat) (p m i : Nat) (s : Cache) : Prop where
  len : s.len = p
  keys : s.keys.size = c.nLayers
  values : s.values.size = c.nLayers
  rows : ∀ i' < c.nLayers, let n := if i' < i then p + m else p
    Panels c.kvDim n s.keys[i']! (keysOf c ps ids.size i' (hidden c ps ids.size ids i')) ∧
    Upto c.kvDim n s.values[i']! (valuesOf c ps ids.size i' (hidden c ps ids.size ids i'))

theorem upto_rows {w p m : Nat} {a A y : FloatArray} (h : Upto w p a A) (hs : y.data.size = m * w)
    (hy : ∀ r < m, ∀ l < w, y[r * w + l]! = A[(p + r) * w + l]!) : Upto w (p + m) (appendRow a y) A := by
  refine ⟨by rw [appendRow_eq]; simp [h.1, hs, Nat.add_mul], fun k hk => ?_⟩
  rw [append_get, h.1]
  split
  · next e => exact h.2 k e
  · next e =>
    rw [Nat.add_mul] at hk
    obtain ⟨a, b, e'⟩ := split_idx (n := m) (w := w) (i := k - p * w) (by omega)
    rw [← e', hy _ a _ b, Nat.add_mul, Nat.add_assoc, e']
    congr 1; omega

theorem modify_get {α : Type} [Inhabited α] (a : Array α) (i j : Nat) (f : α → α) (hj : j < a.size) :
    (a.modify i f)[j]! = if i = j then f a[j]! else a[j]! := by
  rw [getElem!_pos _ j (by simpa using hj), Array.getElem_modify, getElem!_pos a j hj]

/-- One text's cache gets its rows of layer `i`. -/
theorem Grown.add {ids : Array Nat} {p m i : Nat} {s : Cache} (h : Grown c ps ids p m i s)
    {k v : FloatArray} (hv : v.data.size = m * c.kvDim)
    (hk' : ∀ r < m, ∀ l < c.kvDim, k[r * c.kvDim + l]! =
      (keysOf c ps ids.size i (hidden c ps ids.size ids i))[(p + r) * c.kvDim + l]!)
    (hv' : ∀ r < m, ∀ l < c.kvDim, v[r * c.kvDim + l]! =
      (valuesOf c ps ids.size i (hidden c ps ids.size ids i))[(p + r) * c.kvDim + l]!) :
    Grown c ps ids p m (i + 1) { s with
      keys := s.keys.modify i (packRows c.kvDim p m · k), values := s.values.modify i (Fast.appendRow · v) } := by
  refine ⟨h.len, by simpa using h.keys, by simpa using h.values, fun i' hi' => ?_⟩
  have ⟨a, b⟩ := h.rows i' hi'
  simp only
  rw [modify_get _ _ _ _ (by rw [h.keys]; exact hi'), modify_get _ _ _ _ (by rw [h.values]; exact hi')]
  by_cases e : i = i'
  · subst e
    simp only [Nat.lt_irrefl, ite_false] at a b
    simp only [ite_true, Nat.lt_succ_self]
    exact ⟨packRows_panels a hk', upto_rows b hv hv'⟩
  · simp only [e, ite_false, show (i' < i + 1) = (i' < i) from propext ⟨fun _ => by omega, fun _ => by omega⟩]
    exact ⟨a, b⟩

/-- Attention for one part: each of its rows is that of the whole text. -/
theorem attendRows_get {nh nkv hd len start m n : Nat} {Q K V Q' K' V' : FloatArray} (hdvd : nh % nkv = 0)
    (hn : len + m ≤ n)
    (hq : ∀ r < m, ∀ l < nh * hd, Q[(start + r) * (nh * hd) + l]! = Q'[(len + r) * (nh * hd) + l]!)
    (hk : Panels (nkv * hd) (len + m) K K') (hv : Upto (nkv * hd) (len + m) V V') :
    (attendRows nh nkv hd len start m Q K V).data.size = m * (nh * hd) ∧
    ∀ r < m, ∀ l < nh * hd, (attendRows nh nkv hd len start m Q K V)[r * (nh * hd) + l]! =
      (attentionRows 1 n nh nkv hd Q' K' V').1[(len + r) * (nh * hd) + l]! := by
  let f := fun r => attendRow nh nkv hd (len + r + 1)
    (cut Q ((start + r) * (nh * hd)) ((start + r + 1) * (nh * hd))) (unpack (nkv * hd) (len + m) K) V
  have e : attendRows nh nkv hd len start m Q K V = (List.range m).foldl (fun a r => appendRow a (f r)) .empty := by
    unfold attendRows; loops; rfl
  have h := stack_all (nh * hd) (fun _ => 1) f m fun r _ => by rw [Nat.one_mul]; exact size_attendRow _ _ _ _ _ _ _
  have ht : ∀ r, total (fun _ => 1) r = r := by
    intro r; induction r with
    | zero => rfl
    | succ r ih => simp only [total, ih]
  rw [e]
  refine ⟨by rw [h.1, ht], fun r hr l hl => ?_⟩
  have := h.2 r hr 0 Nat.zero_lt_one l hl
  rw [ht, Nat.add_zero, Nat.zero_mul, Nat.zero_add] at this
  rw [this]
  have hle : len + r + 1 ≤ len + m := by omega
  refine ((attention_row (r := len + r) (by omega) hdvd (fun l hl => ?_) (fun i hi => ?_) (fun i hi => ?_)).row l hl).symm
  · have : (start + r + 1) * (nh * hd) = (start + r) * (nh * hd) + nh * hd := by rw [Nat.succ_mul]
    rw [cut_get _ (by omega), hq r hr l hl]
  · obtain ⟨a, b, e⟩ := split_idx hi
    rw [← e, unpack_get _ (by omega) b, hk.2 _ (by omega) _ b]
  · exact (hv.2 i (Nat.lt_of_lt_of_le hi (Nat.mul_le_mul_right _ hle))).symm

/-! ## All parts of a pass -/

/-- What `forward` needs of its input. Part `j` adds `m j` tokens to a text that had `p j`;
`ids j` is the whole of it, and its cache has what those `p j` tokens leave. -/
structure Fits (c : Config) (ps : Params) (caches : Array Cache) (parts : Array Part) (ids : Nat → Array Nat)
    (p m : Nat → Nat) : Prop where
  size : ∀ j < parts.size, parts[j]!.tokens.size = m j
  whole : ∀ j < parts.size, (ids j).size = p j + m j
  tokens : ∀ j < parts.size, ∀ r < m j, parts[j]!.tokens[r]! = (ids j)[p j + r]!
  /-- No two parts are for the same text. -/
  apart : ∀ j < parts.size, ∀ j' < parts.size, parts[j]!.text = parts[j']!.text → j = j'
  within : ∀ j < parts.size, parts[j]!.text < caches.size
  cache : ∀ j < parts.size, Grown c ps (ids j) (p j) (m j) 0 caches[parts[j]!.text]!

variable {caches : Array Cache} {parts : Array Part} {ids : Nat → Array Nat} {p m : Nat → Nat}

/-- The caches between two layers, or two parts of one: `i j` layers have part `j`'s rows,
and no other text has changed. -/
structure Mid (c : Config) (ps : Params) (caches : Array Cache) (parts : Array Part) (ids : Nat → Array Nat)
    (p m : Nat → Nat) (i : Nat → Nat) (now : Array Cache) : Prop where
  size : now.size = caches.size
  grown : ∀ j < parts.size, Grown c ps (ids j) (p j) (m j) (i j) now[parts[j]!.text]!
  other : ∀ t, (∀ j < parts.size, parts[j]!.text ≠ t) → now[t]! = caches[t]!

/-- The first rows of the pass's parts, and its size. -/
def At (parts : Array Part) (p m : Nat → Nat) (P : Layout) : Prop :=
  P.parts = parts ∧ P.n = total m parts.size ∧ ∀ j < parts.size, P.row[j]! = total m j ∧ P.pos[j]! = p j ∧ P.size j = m j

/-- Row `(j, r)` of a pass is the row of that token in its whole text's `A j`. -/
def Rows (parts : Array Part) (p m : Nat → Nat) (w : Nat) (X : FloatArray) (A : Nat → FloatArray) : Prop :=
  ∀ j < parts.size, ∀ r < m j, ∀ l < w, X[(total m j + r) * w + l]! = (A j)[(p j + r) * w + l]!

theorem modify_other {α : Type} [Inhabited α] (a : Array α) {i j : Nat} (f : α → α) (h : i ≠ j) :
    (a.modify i f)[j]! = a[j]! := by
  simp only [getElem!_def, Array.getElem?_modify, h, ite_false]

/-- The attention of a layer, over all parts. -/
theorem attend_spec (hf : Fits c ps caches parts ids p m) {P : Layout} (hP : At parts p m P) (hdvd : c.nHeads % c.nKv = 0)
    {i : Nat} (hi : i < c.nLayers) {now : Array Cache} (h : Mid c ps caches parts ids p m (fun _ => i) now)
    {q k v : FloatArray} (hvs : v.data.size = P.n * c.kvDim)
    (hq : Rows parts p m c.qDim q fun j => queries c ps (ids j).size i (hidden c ps (ids j).size (ids j) i))
    (hk : Rows parts p m c.kvDim k fun j => keysOf c ps (ids j).size i (hidden c ps (ids j).size (ids j) i))
    (hv : Rows parts p m c.kvDim v fun j => valuesOf c ps (ids j).size i (hidden c ps (ids j).size (ids j) i)) :
    let r := attend c P i q k v now
    Mid c ps caches parts ids p m (fun _ => i + 1) r.1 ∧
    Rows parts p m c.qDim r.2 fun j =>
      let x := hidden c ps (ids j).size (ids j) i
      (attentionRows 1 (ids j).size c.nHeads c.nKv c.headDim (queries c ps (ids j).size i x)
        (keysOf c ps (ids j).size i x) (valuesOf c ps (ids j).size i x)).1 := by
  obtain ⟨rfl, hn, hP⟩ := hP
  let A := fun j =>
    let x := hidden c ps (ids j).size (ids j) i
    (attentionRows 1 (ids j).size c.nHeads c.nKv c.headDim (queries c ps (ids j).size i x)
      (keysOf c ps (ids j).size i x) (valuesOf c ps (ids j).size i x)).1
  let f := fun j => cut (A j) (p j * c.qDim) ((p j + m j) * c.qDim)
  have fget : ∀ j, ∀ r < m j, ∀ l < c.qDim, (f j)[r * c.qDim + l]! = (A j)[(p j + r) * c.qDim + l]! := by
    intro j r hr l hl
    have := idx_lt hr hl
    simp only [f]
    rw [cut_get _ (by rw [Nat.add_mul]; omega), Nat.add_mul, Nat.add_assoc]
  have go : ∀ J ≤ P.parts.size, let r := (List.range J).foldl (fun (s : Array Cache × FloatArray) j =>
      let now := addRows c P i k v s.1 j
      (now, Fast.appendRow s.2 (attendRows c.nHeads c.nKv c.headDim P.pos[j]! P.row[j]! (P.size j) q
        now[P.parts[j]!.text]!.keys[i]! now[P.parts[j]!.text]!.values[i]!))) (now, .empty)
      Mid c ps caches P.parts ids p m (fun j => if j < J then i + 1 else i) r.1 ∧ Stack c.qDim m f J r.2 := by
    intro J
    induction J with
    | zero => intro _; exact ⟨by simpa using h, stack_empty _ _ _⟩
    | succ J ih =>
      intro hJ
      have ⟨a, b⟩ := ih (by omega)
      simp only [List.range_succ, List.foldl_append, List.foldl_cons, List.foldl_nil]
      generalize (List.range J).foldl (fun (s : Array Cache × FloatArray) j =>
        let now := addRows c P i k v s.1 j
        (now, Fast.appendRow s.2 (attendRows c.nHeads c.nKv c.headDim P.pos[j]! P.row[j]! (P.size j) q
          now[P.parts[j]!.text]!.keys[i]! now[P.parts[j]!.text]!.values[i]!))) (now, .empty) = s at a b ⊢
      obtain ⟨e1, e2, e3⟩ := hP J (by omega)
      have hJn : total m J + m J ≤ P.n := by
        rw [hn]
        have : ∀ K, J < K → total m J + m J ≤ total m K := by
          intro K
          induction K with
          | zero => intro h; omega
          | succ K ih => intro h; simp only [total]
                         by_cases e : J < K
                         · have := ih e; omega
                         · obtain rfl : J = K := by omega
                           omega
        exact this _ (by omega)
      have hJk := Nat.mul_le_mul_right c.kvDim hJn
      have mine : ∀ {y : FloatArray} {B : Nat → FloatArray}, Rows P.parts p m c.kvDim y B → ∀ r < m J, ∀ l < c.kvDim,
          (cut y (total m J * c.kvDim) ((total m J + m J) * c.kvDim))[r * c.kvDim + l]! =
            (B J)[(p J + r) * c.kvDim + l]! := by
        intro y B hy r hr l hl
        have := idx_lt hr hl
        rw [cut_get _ (by rw [Nat.add_mul]; omega), ← hy J (by omega) r hr l hl, Nat.add_mul (total m J) r,
          Nat.add_assoc]
      have g := a.grown J (by omega)
      simp only [Nat.lt_irrefl, ite_false] at g
      have g' := g.add (k := cut k (total m J * c.kvDim) ((total m J + m J) * c.kvDim))
        (v := cut v (total m J * c.kvDim) ((total m J + m J) * c.kvDim))
        (by rw [size_cut _ (by omega), ← Nat.sub_mul, Nat.add_sub_cancel_left]) (mine hk) (mine hv)
      have hmid : Mid c ps caches P.parts ids p m (fun j => if j < J + 1 then i + 1 else i) (addRows c P i k v s.1 J) := by
        refine ⟨by simp [addRows, a.size], fun j hj => ?_, fun t ht => ?_⟩
        · by_cases e : j = J
          · subst e
            simp only [addRows, e1, e2, e3, Nat.lt_succ_self, ite_true]
            rw [modify_get _ _ _ _ (by rw [a.size]; exact hf.within _ hj), ite_eq_left rfl]
            exact g'
          · rw [addRows, modify_other _ _ fun h' => e (hf.apart _ hj _ (by omega) h'.symm)]
            have := a.grown j hj
            simpa only [show (j < J + 1) = (j < J) from propext ⟨fun _ => by omega, fun _ => by omega⟩] using this
        · rw [addRows, modify_other _ _ (ht J (by omega))]; exact a.other t ht
      refine ⟨hmid, ?_⟩
      have gJ := hmid.grown J (by omega)
      simp only [Nat.lt_succ_self, ite_true] at gJ
      have ⟨kk, vv⟩ := gJ.rows i hi
      simp only [Nat.lt_succ_self, ite_true] at kk vv
      have ⟨s1, s2⟩ := attendRows_get (nh := c.nHeads) (nkv := c.nKv) (hd := c.headDim) (len := p J) (start := total m J)
        (m := m J) (n := (ids J).size) (Q := q) hdvd (by rw [hf.whole J (by omega)]; exact Nat.le_refl _)
        (hq J (by omega)) kk vv
      rw [e1, e2, e3]
      refine b.push s1 fun x hx => ?_
      obtain ⟨u, w, e⟩ := split_idx hx
      rw [← e, fget _ _ u _ w]
      exact s2 _ u _ w
  have ⟨a, b⟩ := go P.parts.size (Nat.le_refl _)
  have a' : ∀ j < P.parts.size, _ := fun j hj => a.grown j hj
  refine ⟨⟨a.size, fun j hj => by have := a' j hj; simp only [hj, ite_true] at this; exact this, a.other⟩, fun j hj r hr l hl => ?_⟩
  exact (b.2 j hj r hr l hl).trans (fget j r hr l hl)

/-- A layer, with the weights as they were. -/
theorem layer_eq (P : Layout) (now : Array Cache) (x : FloatArray) {i : Nat} (hi : i < c.nLayers) :
    layer c (Weights.of c ps) P (now, x) i =
      let h := attnIn c ps P.n i x
      let r := attend c P i
        (rotate (P.cos, P.sin) 1 P.n P.n c.nHeads c.headDim (matNT P.n c.qDim c.dModel h (W c ps (.proj i .q))))
        (rotate (P.cos, P.sin) 1 P.n P.n c.nKv c.headDim (matNT P.n c.kvDim c.dModel h (W c ps (.proj i .k))))
        (matNT P.n c.kvDim c.dModel h (W c ps (.proj i .v))) now
      (r.1, finish c ps P.n i x r.2) := by
  have h1 : (Weights.of c ps).packed[c.index (.attnNorm i)]! = W c ps (.attnNorm i) := packed_get c ps (.attnNorm i) hi
  have h2 : (Weights.of c ps).packed[c.index (.mlpNorm i)]! = W c ps (.mlpNorm i) := packed_get c ps (.mlpNorm i) hi
  simp only [layer, layerWith, h1, h2, mat_proj c ps hi .q rfl, mat_proj c ps hi .k rfl, mat_proj c ps hi .v rfl,
    mat_proj c ps hi .o rfl, mat_proj c ps hi .gate rfl, mat_proj c ps hi .up rfl, mat_proj c ps hi .down rfl]
  rfl

/-- Every row of `x` is a row of its whole text's `A j`. -/
def Lanes (parts : Array Part) (ids : Nat → Array Nat) (p m : Nat → Nat) (w : Nat) (X : FloatArray)
    (A : Nat → FloatArray) : Prop :=
  ∀ j < parts.size, ∀ r < m j, Lane w (total m parts.size) (total m j + r) (ids j).size (p j + r) X (A j)

theorem layout_at (hf : Fits c ps caches parts ids p m) : At parts p m (layout c caches parts) := by
  have tot : ∀ J ≤ parts.size, total (fun j => parts[j]!.tokens.size) J = total m J := by
    intro J
    induction J with
    | zero => intro _; rfl
    | succ J ih => intro h; simp only [total]; rw [ih (by omega), hf.size J (by omega)]
  refine ⟨rfl, tot _ (Nat.le_refl _), fun j hj => ⟨?_, ?_, hf.size j hj⟩⟩
  · simp only [layout]
    rw [getElem!_pos _ j (by simpa using hj)]; simp [tot j (by omega)]
  · simp only [layout]
    rw [getElem!_pos _ j (by simpa using hj), Array.getElem_map, ← getElem!_pos parts j hj]
    exact (hf.cache j hj).len

theorem layout_tables (hf : Fits c ps caches parts ids p m) {j r : Nat} (hj : j < parts.size) (hr : r < m j) :
    let P := layout c caches parts
    Row (c.headDim / 2) (total m j + r) P.cos (ropeTablesFrom c.ropeTheta (p j + r) 1 c.headDim).1 ∧
    Row (c.headDim / 2) (total m j + r) P.sin (ropeTablesFrom c.ropeTheta (p j + r) 1 c.headDim).2 := by
  have hP := layout_at hf
  have hpos : ∀ j < parts.size, (parts.map fun p => caches[p.text]!.len)[j]! = p j := fun j hj => (hP.2.2 j hj).2.1
  have key : ∀ {T : Nat → Nat → FloatArray} {g : Nat → Nat → Float},
      (∀ a n, T a n = tabulate n (c.headDim / 2) fun q l => g (a + q) l) →
      Row (c.headDim / 2) (total m j + r) ((List.range parts.size).foldl (fun a j => Fast.appendRow a
        (T (parts.map fun p => caches[p.text]!.len)[j]! parts[j]!.tokens.size)) .empty) (T (p j + r) 1) := by
    intro T g hT l hl
    have s := stack_all (c.headDim / 2) m (fun j => T (parts.map fun p => caches[p.text]!.len)[j]! parts[j]!.tokens.size)
      parts.size fun j hj => by rw [hT, size_tab, hf.size j hj]
    refine (s.2 j hj r hr l hl).trans ?_
    simp only
    rw [hT, hT, hf.size j hj, hpos j hj, get_tab _ _ _ hr hl, get_one _ _ hl, Nat.add_zero]
  exact ⟨key (T := fun a n => (ropeTablesFrom c.ropeTheta a n c.headDim).1)
      (g := fun q l => Float.cos (ropeAngle c.ropeTheta c.headDim q l)) fun a n => (tables_eq _ _ _ _).1,
    key (T := fun a n => (ropeTablesFrom c.ropeTheta a n c.headDim).2)
      (g := fun q l => Float.sin (ropeAngle c.ropeTheta c.headDim q l)) fun a n => (tables_eq _ _ _ _).2⟩

/-- **The layers**: after `i` of them, every row is that of its token in its whole text, and
the caches have the new rows in `i` layers. -/
theorem layers_spec (hf : Fits c ps caches parts ids p m) (hdvd : c.nHeads % c.nKv = 0) :
    ∀ i ≤ c.nLayers, let P := layout c caches parts
      let r := (List.range i).foldl (layer c (Weights.of c ps) P) (caches, embedRows c.dModel P.ids (Weights.of c ps).embed)
      Mid c ps caches parts ids p m (fun _ => i) r.1 ∧
      Lanes parts ids p m c.dModel r.2 fun j => hidden c ps (ids j).size (ids j) i := by
  have hP := layout_at hf
  have in1 : ∀ {j r : Nat}, j < parts.size → r < m j → p j + r < (ids j).size := fun hj hr => by
    rw [hf.whole _ hj]; omega
  intro i
  induction i with
  | zero =>
    intro _
    refine ⟨⟨rfl, hf.cache, fun _ _ => rfl⟩, fun j hj r hr => ?_⟩
    have ⟨h1, h2⟩ := ids_spec (fun j => parts[j]!.tokens) parts.size
    have hn : (layout c caches parts).ids.size = total m parts.size := h1.trans hP.2.1
    have hrow : (layout c caches parts).ids[total m j + r]! = (ids j)[p j + r]! := by
      rw [← hf.tokens j hj r hr, ← h2 j hj r (by rw [hf.size j hj]; exact hr)]
      have : total (fun j => parts[j]!.tokens.size) j = total m j := by
        have := (hP.2.2 j hj).1
        simp only [layout] at this
        rw [getElem!_pos _ j (by simpa using hj)] at this; simpa using this
      rw [this]; rfl
    refine ⟨embedRows c.dModel #[(ids j)[p j + r]!] (W c ps .embed),
      ⟨by simp only [List.range_zero, List.foldl_nil]; rw [size_embed, hn], by simp [size_embed], ?_⟩,
      ⟨by simp [hidden, size_embed], by simp [size_embed], embed_row (in1 hj hr)⟩⟩
    have := embed_row (d := c.dModel) (E := W c ps .embed) (ids := (layout c caches parts).ids) (r := total m j + r)
      (by rw [hn]; exact row_lt m hj hr)
    rw [hrow] at this
    exact this
  | succ i ih =>
    intro hi
    have ⟨a, b⟩ := ih (by omega)
    simp only [List.range_succ, List.foldl_append, List.foldl_cons, List.foldl_nil]
    generalize (List.range i).foldl (layer c (Weights.of c ps) (layout c caches parts))
      (caches, embedRows c.dModel (layout c caches parts).ids (Weights.of c ps).embed) = s at a b ⊢
    obtain ⟨now, x⟩ := s
    rw [layer_eq _ _ _ (by omega)]
    have hN : (layout c caches parts).n = total m parts.size := hP.2.1
    -- What attention reads.
    have hin : ∀ {o : Nat} (w : FloatArray), ∀ j < parts.size, ∀ r < m j, ∃ y,
        Row o (total m j + r) (matNT (total m parts.size) o c.dModel (attnIn c ps (total m parts.size) i x) w) y ∧
        Row o (p j + r) (matNT (ids j).size o c.dModel
          (attnIn c ps (ids j).size i (hidden c ps (ids j).size (ids j) i)) w) y := by
      intro o w j hj r hr
      obtain ⟨y, h1, h2⟩ := b j hj r hr
      exact ⟨_, matNT_row (row_lt m hj hr) (rmsnorm_row (row_lt m hj hr) h1.row),
        matNT_row (in1 hj hr) (rmsnorm_row (in1 hj hr) h2.row)⟩
    have turned : ∀ (nh : Nat) (w : FloatArray), Rows parts p m (nh * c.headDim)
        (rotate ((layout c caches parts).cos, (layout c caches parts).sin) 1 (total m parts.size) (total m parts.size) nh
          c.headDim (matNT (total m parts.size) (nh * c.headDim) c.dModel (attnIn c ps (total m parts.size) i x) w))
        fun j => rotate (ropeTables c.ropeTheta (ids j).size c.headDim) 1 (ids j).size (ids j).size nh c.headDim
          (matNT (ids j).size (nh * c.headDim) c.dModel
            (attnIn c ps (ids j).size i (hidden c ps (ids j).size (ids j) i)) w) := by
      intro nh w j hj r hr l hl
      obtain ⟨y, h1, h2⟩ := hin w j hj r hr
      have ⟨t1, t2⟩ := layout_tables hf hj hr
      have ⟨u1, u2⟩ := tables_row (theta := c.ropeTheta) (hd := c.headDim) (in1 hj hr)
      rw [(rotate_row (tbl := ((layout c caches parts).cos, (layout c caches parts).sin)) (sign := 1)
          (row_lt m hj hr) t1 t2 h1).row l hl, (rotate_row (sign := 1) (in1 hj hr) u1 u2 h2).row l hl]
    have hvr : Rows parts p m c.kvDim (matNT (total m parts.size) c.kvDim c.dModel
        (attnIn c ps (total m parts.size) i x) (W c ps (.proj i .v))) fun j =>
          valuesOf c ps (ids j).size i (hidden c ps (ids j).size (ids j) i) := by
      intro j hj r hr l hl
      obtain ⟨y, h1, h2⟩ := hin (W c ps (.proj i .v)) j hj r hr
      rw [h1 l hl]; exact (h2 l hl).symm
    have ⟨s1, s2⟩ := attend_spec hf hP hdvd (by omega) a (q := rotate _ 1 _ _ _ _ _) (k := rotate _ 1 _ _ _ _ _)
      (v := matNT _ _ _ _ _) (by rw [hN]; exact size_matNT _ _ _ _ _)
      (turned c.nHeads (W c ps (.proj i .q))) (turned c.nKv (W c ps (.proj i .k))) hvr
    simp only [hN]
    refine ⟨s1, fun j hj r hr => ?_⟩
    obtain ⟨y, h1, h2⟩ := b j hj r hr
    let X := hidden c ps (ids j).size (ids j) i
    have key : ∀ a' : FloatArray, (∀ l < c.qDim, a'[(total m j + r) * c.qDim + l]! =
        (attentionRows 1 (ids j).size c.nHeads c.nKv c.headDim (queries c ps (ids j).size i X)
          (keysOf c ps (ids j).size i X) (valuesOf c ps (ids j).size i X)).1[(p j + r) * c.qDim + l]!) →
        Lane c.dModel (total m parts.size) (total m j + r) (ids j).size (p j + r)
          (finish c ps (total m parts.size) i x a') (layerAll c ps (ids j).size (hidden c ps (ids j).size (ids j) i) i) := by
      intro a' s2
      let row := cut a' ((total m j + r) * c.qDim) ((total m j + r + 1) * c.qDim)
      have hrow : ∀ l < c.qDim, row[l]! = a'[(total m j + r) * c.qDim + l]! := fun l hl =>
        cut_get _ (by rw [Nat.succ_mul]; omega)
      exact ⟨finish c ps 1 i y row, finish_row (row_lt m hj hr) h1 fun l hl => (hrow l hl).symm,
        finish_row (in1 hj hr) h2 fun l hl => ((hrow l hl).trans (s2 l hl)).symm⟩
    simp only [hidden_succ]
    exact key _ (s2 j hj r hr)

theorem layers_size (m' : Weights) (P : Layout) : ∀ (l : List Nat) (s : Array Cache × FloatArray),
    (l.foldl (layer c m' P) s).2.data.size = s.2.data.size
  | [], _ => rfl
  | i :: l, s => by
    rw [List.foldl_cons, layers_size m' P l]
    obtain ⟨a, x⟩ := s
    simp only [layer, layerWith, size_addArr]

theorem total_congr {f g : Nat → Nat} : ∀ J, (∀ j < J, f j = g j) → total f J = total g J
  | 0, _ => rfl
  | J + 1, h => by simp only [total]; rw [total_congr J fun j hj => h j (by omega), h J (by omega)]

theorem total_mono (m : Nat → Nat) : ∀ {J j : Nat}, j < J → total m j + m j ≤ total m J
  | J + 1, j, h => by
    simp only [total]
    by_cases e : j < J
    · have := total_mono m e; omega
    · obtain rfl : j = J := by omega
      omega

theorem wanted_le (p : Part) : p.wanted ≤ p.tokens.size := by
  unfold Part.wanted; split
  · split <;> omega
  · omega

/-- **The head**: each part's logits are the last of its whole text's. -/
theorem heads_spec (hf : Fits c ps caches parts ids p m) {P : Layout} (hP : At parts p m P) {x : FloatArray}
    (hs : x.data.size = total m parts.size * c.dModel)
    (hx : Lanes parts ids p m c.dModel x fun j => hidden c ps (ids j).size (ids j) c.nLayers) :
    let r := heads c (Weights.of c ps) P x
    r.size = parts.size ∧ ∀ j < parts.size, r[j]!.data.size = parts[j]!.wanted * c.vocab ∧
      ∀ i < parts[j]!.wanted, ∀ l < c.vocab, r[j]![i * c.vocab + l]! =
        (allLogits c ps (ids j).size (ids j))[(p j + (m j - parts[j]!.wanted + i)) * c.vocab + l]! := by
  obtain ⟨rfl, _, hP⟩ := hP
  let want := fun (j : Nat) => P.parts[j]!.wanted
  have hw : ∀ j < P.parts.size, want j ≤ m j := fun j hj => by rw [← hf.size j hj]; exact wanted_le _
  let f := fun (j : Nat) => cut x ((P.row[j]! + (P.size j - want j)) * c.dModel) ((P.row[j]! + P.size j) * c.dModel)
  have st := stack_all c.dModel want f P.parts.size fun j hj => by
    obtain ⟨e1, _, e3⟩ := hP j hj
    have := hw j hj
    have h1 := Nat.mul_le_mul_right c.dModel (total_mono m hj)
    simp only [f]
    rw [e1, e3, size_cut _ (by omega), ← Nat.sub_mul]; congr 1; omega
  have hN : (Weights.of c ps).packed[c.index .finalNorm]! = W c ps .finalNorm := packed_get c ps .finalNorm trivial
  have hH : ∀ n y, matPacked n c.vocab c.dModel y (Weights.of c ps).packed[c.index .head]! =
      matNT n c.vocab c.dModel y (W c ps .head) := fun n y => by
    rw [packed_get c ps .head trivial]; exact matPacked_eq _ _ _ _ _
  refine ⟨by simp [heads], fun j hj => ?_⟩
  simp only [heads, hN, hH]
  rw [getElem!_pos _ j (by simpa using hj), Array.getElem_map, Array.getElem_range]
  suffices key : ∀ last, Stack c.dModel want f P.parts.size last →
      let y := (rmsnormRows c.eps (total want P.parts.size) c.dModel last (W c ps .finalNorm)).1
      let L := matNT (total want P.parts.size) c.vocab c.dModel y (W c ps .head)
      let out := cut L (total want j * c.vocab) ((total want j + want j) * c.vocab)
      out.data.size = want j * c.vocab ∧ ∀ i < want j, ∀ l < c.vocab, out[i * c.vocab + l]! =
        (allLogits c ps (ids j).size (ids j))[(p j + (m j - want j + i)) * c.vocab + l]! from key _ st
  intro last st
  have hv := Nat.mul_le_mul_right c.vocab (total_mono want hj)
  refine ⟨by rw [size_cut _ (by rw [size_matNT]; exact hv), ← Nat.sub_mul, Nat.add_sub_cancel_left], fun i hi l hl => ?_⟩
  have hij := idx_lt hi hl
  obtain ⟨e1, _, e3⟩ := hP j hj
  have hwj := hw j hj
  obtain ⟨y, h1, h2⟩ := hx j hj (m j - want j + i) (by omega)
  have hlast : Row c.dModel (total want j + i) last y := by
    intro l hl
    have := idx_lt hi hl
    rw [st.2 j hj i hi l hl, ← h1.row l hl]
    simp only [f]
    have e : (P.row[j]! + P.size j) * c.dModel = (P.row[j]! + (P.size j - want j)) * c.dModel + want j * c.dModel := by
      rw [← Nat.add_mul]; congr 1; rw [e3]; omega
    rw [cut_get _ (by omega), e1, e3, ← Nat.add_assoc, ← Nat.add_assoc, Nat.add_mul (_ + _) i, Nat.add_assoc (_ * _)]
  have hR : p j + (m j - want j + i) < (ids j).size := by rw [hf.whole j hj]; omega
  have a := matNT_row (o := c.vocab) (w := W c ps .head) (row_lt want hj hi)
    (rmsnorm_row (eps := c.eps) (W := W c ps .finalNorm) (row_lt want hj hi) hlast) l hl
  have b := matNT_row (o := c.vocab) (w := W c ps .head) hR
    (rmsnorm_row (eps := c.eps) (W := W c ps .finalNorm) hR h2.row) l hl
  rw [cut_get _ (by rw [Nat.add_mul]; omega), ← Nat.add_assoc, ← Nat.add_mul, a]
  exact b.symm

/-! ## Against one token at a time -/

open LMProof.Speculative (cacheOf logitsAfter prefill_foldl)

/-- `s` is the cache that `LMProof.Decode` has after reading `t`, with its keys in panels. -/
structure Same (c : Config) (ps : Params) (s : Cache) (t : List Nat) : Prop where
  len : s.len = t.length
  keys : s.keys.size = c.nLayers
  values : s.values.size = c.nLayers
  rows : ∀ i < c.nLayers, Panels c.kvDim t.length s.keys[i]! (cacheOf c ps t).keys[i]! ∧
    s.values[i]! = (cacheOf c ps t).values[i]!

/-- The one-token decoder's cache after part of a text has the first rows of the whole. -/
theorem whole_cache (hdvd : c.nHeads % c.nKv = 0) (t : List Nat) {r : Nat} (hr : r ≤ t.length) :
    LMProof.CacheExact.Holds c ps t.length t.toArray (fun _ => r) (cacheOf c ps (t.take r)).keys (cacheOf c ps (t.take r)).values := by
  have := (fed (c := c) (ps := ps) (ids := t.toArray) hdvd r (by simpa using hr)).holds
  simpa [cacheOf, prefill_foldl] using this

theorem whole_logits (hdvd : c.nHeads % c.nKv = 0) (t : List Nat) {r : Nat} (hr : r < t.length) :
    (logitsAfter c ps (t.take (r + 1))).data.size = c.vocab ∧
    Row c.vocab r (allLogits c ps t.length t.toArray) (logitsAfter c ps (t.take (r + 1))) := by
  have h := fed (c := c) (ps := ps) (ids := t.toArray) hdvd (r + 1) (by simp; omega)
  have := h.rows r (by omega)
  have hs := h.size
  simp only [List.size_toArray] at this hs
  simp only [logitsAfter, prefill_foldl, Array.back?_eq_getElem?, hs, Nat.add_sub_cancel]
  rw [getElem?_pos _ r (by omega)]
  rwa [getElem!_pos _ r (by omega)] at this

theorem Panels.of {w n : Nat} {P A B : FloatArray} (h : Panels w n P A) (hAB : ∀ k < n * w, A[k]! = B[k]!) :
    Panels w n P B := ⟨h.1, fun j hj l hl => (h.2 j hj l hl).trans (hAB _ (idx_lt hj hl))⟩

theorem Same.grown (hdvd : c.nHeads % c.nKv = 0) {s : Cache} {t : List Nat} (h : Same c ps s t) (new : List Nat) (m : Nat) :
    Grown c ps (t ++ new).toArray t.length m 0 s := by
  have ⟨_, _, w⟩ := whole_cache (ps := ps) hdvd (t ++ new) (r := t.length) (by simp)
  rw [List.take_left] at w
  refine ⟨h.len, h.keys, h.values, fun i hi => ?_⟩
  simp only [Nat.not_lt_zero, ite_false, List.size_toArray]
  exact ⟨(h.rows i hi).1.of (w i hi).1.2, (h.rows i hi).2 ▸ (w i hi).2⟩

theorem Grown.same (hdvd : c.nHeads % c.nKv = 0) {s : Cache} {t new : List Nat}
    (h : Grown c ps (t ++ new).toArray t.length new.length c.nLayers s) :
    Same c ps { s with len := s.len + new.length } (t ++ new) := by
  have ⟨_, _, w⟩ := whole_cache (ps := ps) hdvd (t ++ new) (r := (t ++ new).length) (Nat.le_refl _)
  rw [List.take_length] at w
  refine ⟨by simp [h.len], h.keys, h.values, fun i hi => ?_⟩
  have ⟨a, b⟩ := h.rows i hi
  have ⟨a', b'⟩ := w i hi
  simp only [hi, ite_true, List.size_toArray, ← List.length_append] at a b
  exact ⟨a.of fun k hk => (a'.2 k hk).symm, ext' (b.1.trans b'.1.symm) fun k hk => by
    rw [b.1] at hk; rw [b.2 k hk, b'.2 k hk]⟩

/-- **One pass over many tokens is one token at a time.** `parts` add tokens to different
texts, whose caches are those of the one-token decoder. After the pass

* every part has, for as many of its last tokens as it wants logits after, the logits that
  the one-token decoder has there, bit for bit;
* its text's cache is again the one-token decoder's, now with the part's tokens;
* no other cache has changed. -/
theorem forward_exact (hdvd : c.nHeads % c.nKv = 0) (texts : Nat → List Nat)
    (within : ∀ j < parts.size, parts[j]!.text < caches.size)
    (apart : ∀ j < parts.size, ∀ j' < parts.size, parts[j]!.text = parts[j']!.text → j = j')
    (h : ∀ j < parts.size, Same c ps caches[parts[j]!.text]! (texts parts[j]!.text)) :
    let r := forward c (Weights.of c ps) caches parts
    r.1.size = parts.size ∧ r.2.size = caches.size ∧
    (∀ j < parts.size, let q := parts[j]!
      (r.1[j]!.data.size = q.wanted * c.vocab ∧ ∀ i < q.wanted, Row c.vocab i r.1[j]!
        (logitsAfter c ps (texts q.text ++ q.tokens.toList.take (q.tokens.size - q.wanted + i + 1)))) ∧
      Same c ps r.2[q.text]! (texts q.text ++ q.tokens.toList)) ∧
    ∀ t, (∀ j < parts.size, parts[j]!.text ≠ t) → r.2[t]! = caches[t]! := by
  let T := fun (j : Nat) => texts parts[j]!.text ++ parts[j]!.tokens.toList
  let p := fun (j : Nat) => (texts parts[j]!.text).length
  let m := fun (j : Nat) => parts[j]!.tokens.size
  have hf : Fits c ps caches parts (fun j => (T j).toArray) p m := by
    refine ⟨fun _ _ => rfl, fun j _ => by simp [T, p, m], fun j _ r hr => ?_, apart, within, fun j hj =>
      (h j hj).grown hdvd _ _⟩
    simp only [T, p, getElem!_def, List.getElem?_toArray]
    rw [List.getElem?_append_right (by omega), Nat.add_sub_cancel_left, Array.getElem?_toList]
  have hP := layout_at hf
  have ⟨a, b⟩ := layers_spec hf hdvd c.nLayers (Nat.le_refl _)
  have hs := layers_size (c := c) (Weights.of c ps) (layout c caches parts) (List.range c.nLayers)
    (caches, embedRows c.dModel (layout c caches parts).ids (Weights.of c ps).embed)
  have hids : (layout c caches parts).ids.size = total m parts.size := (ids_spec (fun j => parts[j]!.tokens) parts.size).1
  simp only [size_embed, hids] at hs
  simp only [forward]
  generalize (List.range c.nLayers).foldl (layer c (Weights.of c ps) (layout c caches parts))
    (caches, embedRows c.dModel (layout c caches parts).ids (Weights.of c ps).embed) = s at a b hs ⊢
  obtain ⟨now, x⟩ := s
  have ⟨r1, r2⟩ := heads_spec hf hP hs b
  -- The lengths, last.
  have lens : ∀ J ≤ parts.size, let z := (List.range J).foldl (fun (a : Array Cache) j =>
      a.modify parts[j]!.text fun s => { s with len := s.len + parts[j]!.tokens.size }) now
      z.size = caches.size ∧
      (∀ j < parts.size, z[parts[j]!.text]! = if j < J then
        { now[parts[j]!.text]! with len := now[parts[j]!.text]!.len + m j } else now[parts[j]!.text]!) ∧
      ∀ t, (∀ j < parts.size, parts[j]!.text ≠ t) → z[t]! = now[t]! := by
    intro J
    induction J with
    | zero => intro _; exact ⟨a.size, fun j _ => by simp, fun _ _ => rfl⟩
    | succ J ih =>
      intro hJ
      have ⟨z1, z2, z3⟩ := ih (by omega)
      simp only [List.range_succ, List.foldl_append, List.foldl_cons, List.foldl_nil]
      generalize (List.range J).foldl (fun (a : Array Cache) j =>
        a.modify parts[j]!.text fun s => { s with len := s.len + parts[j]!.tokens.size }) now = z at z1 z2 z3 ⊢
      refine ⟨by simp [z1], fun j hj => ?_, fun t ht => by rw [modify_other _ _ (ht J (by omega))]; exact z3 t ht⟩
      by_cases e : j = J
      · subst e
        rw [modify_get _ _ _ _ (by rw [z1]; exact within _ hj), ite_eq_left rfl, z2 j hj]
        simp [m]
      · rw [modify_other _ _ fun h' => e (apart _ hj _ (by omega) h'.symm), z2 j hj]
        simp only [show (j < J + 1) = (j < J) from propext ⟨fun _ => by omega, fun _ => by omega⟩]
  have ⟨z1, z2, z3⟩ := lens parts.size (Nat.le_refl _)
  refine ⟨r1, z1, fun j hj => ⟨⟨(r2 j hj).1, fun i hi l hl => ?_⟩, ?_⟩, fun t ht => (z3 t ht).trans (a.other t ht)⟩
  · have hw := wanted_le parts[j]!
    have hw' : m j - parts[j]!.wanted + i < m j := by simp only [m]; omega
    have hlen : (T j).length = p j + m j := by simp [T, p, m]
    rw [(r2 j hj).2 i hi l hl]
    have := (whole_logits (ps := ps) hdvd (T j) (r := p j + (m j - parts[j]!.wanted + i)) (by omega)).2 l hl
    simp only [List.size_toArray]
    rw [this]
    congr 2
    simp only [T, p, m]
    rw [Nat.add_assoc, List.take_append, List.take_of_length_le (by omega), Nat.add_sub_cancel_left]
  · have g := a.grown j hj
    rw [z2 j hj, ite_eq_left hj]
    have e : m j = parts[j]!.tokens.toList.length := by simp [m]
    rw [e] at g ⊢
    exact Grown.same hdvd g

end Pass

end LMProofKv.Batch
