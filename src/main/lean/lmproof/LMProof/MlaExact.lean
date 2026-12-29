import LMProof.MlaDecode
import LMProof.CacheExact

/-!
# The compressed cache is exact

`Mla.prefill` decodes from latents and shared RoPE keys alone. `prefill_logits` says that
after token `r` it gives row `r` of `Mla.logits` with absorbed attention on the whole
sequence, **bit for bit**: for any weights, any tokens and any configuration, dense and
MoE layers alike. As in `LMProof.CacheExact`, whose lemmas this uses, no law of `Float` is
assumed: both programs do the same operations on the same numbers in the same order.

* `dispatch_eq_routed`: a row of the MoE layer depends on that row alone, even though each
  expert runs once on all the rows routed to it. (`Moe.dispatch_eq_dense` needs
  `0 · v = 0`, which `Float` does not have. This does not.)
* `prefill_size`: the cache has `cachedPerToken` numbers per token in each layer.

So three forms of MLA are tied together: this cache to the absorbed forward pass here, bit
for bit; absorbed to decompressed attention in `headAbsorbed_eq`, in exact arithmetic
(on `Float` they differ in the last digits); and the decompressed pass to PyTorch by test
(`lmproof-mla`).

Core Lean only.
-/

namespace LMProof.Mla

open LMProof.Model LMProof.CacheExact
open LMProof.Decode (appendRow)
open ProofFormer (Buffer)
open ProofFormer.Buffer (tabulate sumTo)

theorem get_rows (n m : Nat) (f : Nat → FloatArray) {r k : Nat} (hr : r < n) (hk : k < m) :
    (ProofFormer.Buffer.rows n m f : FloatArray)[r * m + k]! = (f r)[k]! := by
  rw [Buffer.rows_eq, get_tab n m _ hr hk, at_eq]

theorem get_row1 (m : Nat) (f : Nat → FloatArray) {k : Nat} (hk : k < m) :
    (ProofFormer.Buffer.rows 1 m f : FloatArray)[k]! = (f 0)[k]! := by
  simpa using get_rows 1 m f Nat.zero_lt_one hk

theorem size_rows (n m : Nat) (f : Nat → FloatArray) :
    (ProofFormer.Buffer.rows n m f : FloatArray).data.size = n * m := by
  rw [Buffer.rows_eq]; exact size_tab _ _ _

theorem slot_lt {H w k : Nat} (hk : k < H * w) {l : Nat} (hl : l < w) : k / w * w + l < H * w :=
  idx_lt (split_idx hk).1 hl

/-! ## The kernels, row by row -/

variable {c : Config} {w : String → FloatArray} {n : Nat}

/-- Row `p` of one pair of tables is row `p'` of another. -/
def SameAngles (c : Config) (p p' : Nat) (T T' : FloatArray × FloatArray) : Prop :=
  ∀ j < c.rope / 2, T.1[p * (c.rope / 2) + j]! = T'.1[p' * (c.rope / 2) + j]! ∧
    T.2[p * (c.rope / 2) + j]! = T'.2[p' * (c.rope / 2) + j]!

theorem tables_row {r : Nat} (hr : r < n) : SameAngles c r 0 (c.ropeTables n) (c.ropeTablesFrom r 1) := by
  intro j hj
  unfold Config.ropeTables Config.ropeTablesFrom
  dsimp only
  rw [get_tab _ _ _ hr hj, get_tab _ _ _ hr hj, get_tab _ _ _ Nat.zero_lt_one hj, get_tab _ _ _ Nat.zero_lt_one hj]
  simp only [Nat.zero_add, Nat.add_zero, and_self]

theorem rotAt_congr {p p' off off' i : Nat} {T T' : FloatArray × FloatArray} {X x : FloatArray}
    (ht : SameAngles c p p' T T') (hx : ∀ l < c.rope, X[off + l]! = x[off' + l]!) :
    rotAt c T p X off i = rotAt c T' p' x off' i := by
  unfold rotAt
  dsimp only
  split
  · rename_i h
    rw [(ht i h).1, (ht i h).2, hx (2 * i) (by omega), hx i (by omega), hx (2 * i + 1) (by omega),
      hx (c.rope / 2 + i) (by omega)]
  · split
    · rename_i h1 h2
      have h : i - c.rope / 2 < c.rope / 2 := by omega
      rw [(ht _ h).1, (ht _ h).2, hx (2 * (i - c.rope / 2)) (by omega), hx (i - c.rope / 2) (by omega),
        hx (2 * (i - c.rope / 2) + 1) (by omega), hx (c.rope / 2 + (i - c.rope / 2)) (by omega)]
    · rfl

theorem queries_row {A : Attn} {T T' : FloatArray × FloatArray} {r : Nat} {X x : FloatArray} (hr : r < n)
    (ht : SameAngles c r 0 T T') (hx : Row c.dModel r X x) :
    Row (c.nHeads * c.qkDim) r (queries c A T n n X) (queries c A T' 1 1 x) := by
  intro k hk
  unfold queries
  dsimp only
  rw [get_tab _ _ _ hr hk, get_one _ _ hk]
  simp only [Nat.mod_eq_of_lt hr, Nat.zero_mod]
  have hq : ∀ {Y y : FloatArray}, Row (c.nHeads * c.qkDim) r Y y →
      (if k % c.qkDim < c.nope then Y[r * (c.nHeads * c.qkDim) + k]!
        else rotAt c T r Y (r * (c.nHeads * c.qkDim) + (k / c.qkDim * c.qkDim + c.nope)) (k % c.qkDim - c.nope)) =
      (if k % c.qkDim < c.nope then y[0 * (c.nHeads * c.qkDim) + k]!
        else rotAt c T' 0 y (0 * (c.nHeads * c.qkDim) + (k / c.qkDim * c.qkDim + c.nope)) (k % c.qkDim - c.nope)) := by
    intro Y y h
    rw [Nat.zero_mul, Nat.zero_add, Nat.zero_add]
    split
    · exact h k hk
    · refine rotAt_congr ht fun l hl => ?_
      rw [Nat.add_assoc]
      refine h _ ?_
      rw [Nat.add_assoc]
      exact slot_lt hk (by unfold Config.qkDim; omega)
  refine hq ?_
  split
  · exact matNT_row hr (rmsnorm_row hr (matNT_row hr hx))
  · exact matNT_row hr hx

theorem size_compress (A : Attn) (T : FloatArray × FloatArray) (n rows : Nat) (h : FloatArray) :
    (compress c A T n rows h).data.size = rows * c.keyDim := size_tab _ _ _

theorem compress_row {A : Attn} {T T' : FloatArray × FloatArray} {r : Nat} {X x : FloatArray} (hr : r < n)
    (ht : SameAngles c r 0 T T') (hx : Row c.dModel r X x) :
    Row c.keyDim r (compress c A T n n X) (compress c A T' 1 1 x) := by
  intro k hk
  unfold compress
  dsimp only
  have hm := matNT_row (o := c.keyDim) (w := A.kva) hr hx
  rw [get_tab _ _ _ hr hk, get_one _ _ hk]
  simp only [Nat.mod_eq_of_lt hr, Nat.zero_mod, Nat.zero_mul, Nat.zero_add]
  split
  · rename_i h
    refine rmsnorm_row hr (fun l hl => ?_) k h
    rw [get_tab _ _ _ hr hl, get_one _ _ hl]
    rw [Nat.zero_mul, Nat.zero_add]
    exact hm l (by unfold Config.keyDim; omega)
  · refine rotAt_congr ht fun l hl => ?_
    rw [Nat.add_assoc]
    exact hm _ (by unfold Config.keyDim; omega)

theorem absorbQ_row {A : Attn} {r : Nat} {X x : FloatArray} (hr : r < n) (hx : Row (c.nHeads * c.qkDim) r X x) :
    Row (c.nHeads * c.keyDim) r (absorbQ c A n X) (absorbQ c A 1 x) := by
  intro k hk
  unfold absorbQ
  dsimp only
  rw [get_tab _ _ _ hr hk, get_one _ _ hk]
  simp only [Nat.zero_mul, Nat.zero_add]
  have hh := (split_idx hk).1
  have hl := (split_idx hk).2.1
  have hx : ∀ l < c.qkDim, X[r * (c.nHeads * c.qkDim) + (k / c.keyDim * c.qkDim + l)]! = x[k / c.keyDim * c.qkDim + l]! :=
    fun l hl => hx _ (idx_lt hh hl)
  split
  · exact sumTo_congr fun l hl => by rw [hx l (by unfold Config.qkDim; omega)]
  · exact hx _ (by unfold Config.qkDim; simp only [Config.keyDim] at *; omega)

theorem attendLatent_congr {Q q K k : FloatArray} {qi qi' len : Nat} (hq : ∀ l < c.keyDim, Q[qi + l]! = q[qi' + l]!)
    (hk : ∀ i < len * c.keyDim, K[i]! = k[i]!) : attendLatent c Q qi K 0 len = attendLatent c q qi' k 0 len := by
  have hk' : ∀ j < len, ∀ l < c.keyDim, K[j * c.keyDim + 0 + l]! = k[j * c.keyDim + 0 + l]! :=
    fun j hj l hl => hk _ (idx_lt hj hl)
  unfold attendLatent
  refine attnMix_congr (fun j hj => ?_) fun j hj l hl => hk' j hj l (by unfold Config.keyDim; omega)
  rw [Nat.zero_add]
  exact attnWeights_congr (Nat.le_refl _) (Nat.le_refl _) hq hk' j hj

theorem expandV_row {A : Attn} {r : Nat} {X x : FloatArray} (hr : r < n) (hx : Row (c.nHeads * c.kvLora) r X x) :
    Row (c.nHeads * c.vDim) r (expandV c A n X) (expandV c A 1 x) := by
  intro k hk
  unfold expandV
  rw [get_tab _ _ _ hr hk, get_one _ _ hk]
  refine sumTo_congr fun m hm => ?_
  rw [hx _ (idx_lt (split_idx hk).1 hm), Nat.zero_mul, Nat.zero_add]

/-- **Attention**: row `r` of the whole sequence's is the token's own over the first
`r + 1` compressed rows. -/
theorem attend_row {A : Attn} {r : Nat} {Q q K k : FloatArray} (hr : r < n) (hq : Row (c.nHeads * c.qkDim) r Q q)
    (hk : ∀ i < (r + 1) * c.keyDim, K[i]! = k[i]!) :
    Row (c.nHeads * c.vDim) r (attendAbsorbed c A 1 n Q K) (expandV c A 1 (attendRow c (r + 1) (absorbQ c A 1 q) k)) := by
  unfold attendAbsorbed
  simp only [Nat.one_mul]
  refine expandV_row hr fun x hx => ?_
  obtain ⟨hh, hl, e⟩ := split_idx hx
  generalize x / c.kvLora = h at hh e
  generalize x % c.kvLora = l at hl e
  subst e
  have e : r * (c.nHeads * c.kvLora) + (h * c.kvLora + l) = (r * c.nHeads + h) * c.kvLora + l := by
    rw [Nat.add_mul, Nat.mul_assoc, Nat.add_assoc]
  unfold attendRow
  rw [e, get_rows _ _ _ (idx_lt hr hh) hl, get_rows _ _ _ hh hl]
  simp only [div_flat hh, Nat.mod_eq_of_lt hr, Nat.div_eq_of_lt hr, Nat.zero_mul]
  rw [attendLatent_congr (fun l hl => ?_) hk]
  have := absorbQ_row (A := A) hr hq (h * c.keyDim + l) (idx_lt hh hl)
  rw [← this, Nat.add_mul, Nat.mul_assoc, Nat.add_assoc]

/-! ## The MLP and the experts -/

theorem mlp_row {d f r : Nat} {g u dn X x : FloatArray} (hr : r < n) (hx : Row d r X x) :
    Row d r (mlp n d f g u dn X) (mlp 1 d f g u dn x) := by
  refine matNT_row hr fun k hk => ?_
  rw [swiglu_get _ _ _ (by rw [size_matNT]; exact idx_lt hr hk), swiglu_get _ _ _ (by rw [size_matNT]; omega),
    matNT_row hr hx k hk, matNT_row hr hx k hk]

/-- A row on its own, as `Moe.rowsOf` cuts it out. -/
theorem get_extract (Y : FloatArray) (i j k : Nat) (hj : j ≤ Y.data.size) (hk : k < j - i) :
    (⟨Y.data.extract i j⟩ : FloatArray)[k]! = Y[i + k]! := by
  rw [get!_eq, get!_eq, getElem!_pos _ k (by simp; omega), getElem!_pos _ (i + k) (by omega)]
  simp

/-- An expert on the rows `rs` is the expert on each of them. -/
theorem expertRows_map (d f : Nat) (w1 w3 w2 : FloatArray) (x : Array FloatArray) (rs : List Nat) :
    Moe.expertRows d f w1 w3 w2 x rs = rs.map fun r => mlp 1 d f w1 w3 w2 x[r]! := by
  unfold Moe.expertRows
  refine List.ext_getElem (by simp) fun j h1 h2 => ?_
  have hj : j < rs.length := by simpa using h2
  have hs : ((j + 1) * d) ≤ rs.length * d := Nat.mul_le_mul_right d hj
  have hsub : (j + 1) * d - j * d = d := by rw [Nat.succ_mul]; omega
  simp only [List.getElem_map, List.getElem_range]
  refine ext' ?_ fun k hk => ?_
  · simp only [mlp, size_matNT, Array.size_extract, Nat.one_mul]; omega
  · have hk : k < d := by simp only [Array.size_extract, size_matNT] at hk; omega
    rw [get_extract _ _ _ _ (by rw [size_matNT]; exact hs) (by omega)]
    refine mlp_row (n := rs.length) (r := j) hj (fun l hl => ?_) k hk
    rw [get_rows _ _ _ hj hl]
    simp [hj]

theorem routeDs_congr {bias L l : FloatArray} {r : Nat} (h : Row c.experts r L l) :
    routeDs c bias L r = routeDs c bias l 0 := by
  have e : ((Array.range c.experts).map fun e => sigmoid L[r * c.experts + e]!) =
      (Array.range c.experts).map fun e => sigmoid l[0 * c.experts + e]! := by
    refine Array.map_congr_left fun e he => ?_
    rw [h e (by simpa using he), Nat.zero_mul, Nat.zero_add]
  unfold routeDs
  dsimp only
  rw [e]

theorem rowsOf_get {d r : Nat} {X x : FloatArray} (hr : r < n) (hX : X.data.size = n * d) (hx1 : x.data.size = d)
    (hx : Row d r X x) : (Moe.rowsOf d n X)[r]! = (Moe.rowsOf d 1 x)[0]! := by
  unfold Moe.rowsOf
  rw [getElem!_pos _ r (by simpa using hr), getElem!_pos _ 0 (by simp)]
  simp only [Array.getElem_map, Array.getElem_range]
  have hs : (r + 1) * d ≤ n * d := Nat.mul_le_mul_right _ hr
  have hsub : (r + 1) * d - r * d = d := by rw [Nat.succ_mul]; omega
  refine ext' ?_ fun j hj => ?_
  · simp only [Array.size_extract, hX, hx1]; omega
  · have hj : j < d := by simp only [Array.size_extract] at hj; omega
    rw [get_extract _ _ _ _ (by omega) (by omega), get_extract _ _ _ _ (by omega) (by omega), hx j hj]
    simp

theorem routedRows_get {p : String} {rows i : Nat} {Y L : FloatArray} (hi : i < rows) :
    (routedRows c w p rows Y L)[i]! = Moe.routedRow Moe.addRow Moe.scaleRow c.experts
      (routeDs c (w (p ++ "mlp.gate.e_score_correction_bias")) L i)
      (fun j => mlp 1 c.dModel c.moeFfn (expertW w p j "gate") (expertW w p j "up") (expertW w p j "down")
        (Moe.rowsOf c.dModel rows Y)[i]!) (zeros c.dModel) := by
  unfold routedRows
  dsimp only
  rw [getElem!_def, Moe.dispatch_eq_routed _ _ _ _
    (fun j r => mlp 1 c.dModel c.moeFfn (expertW w p j "gate") (expertW w p j "up") (expertW w p j "down")
      (Moe.rowsOf c.dModel rows Y)[r]!) _ (fun _ _ => expertRows_map _ _ _ _ _ _ _) _ (r := i) (by simpa using hi)]
  simp [hi]

/-- Row `r` of an MoE layer is the layer on that row. -/
theorem moe_row {p : String} {r : Nat} {X x : FloatArray} (hr : r < n) (hX : X.data.size = n * c.dModel)
    (hx1 : x.data.size = c.dModel) (hx : Row c.dModel r X x) :
    Row c.dModel r (moe c w p n X).1 (moe c w p 1 x).1 := by
  intro k hk
  unfold moe
  dsimp only
  rw [addArr_get _ _ _ (by rw [size_rows]; exact idx_lt hr hk), addArr_get _ _ _ (by rw [size_rows]; omega)]
  have at' : ∀ (a : FloatArray) i, ProofFormer.Flat.at! a i = a[i]! := fun a i => at_eq a i
  rw [at', at', at', at', mlp_row hr hx k hk, get_rows _ _ _ hr hk, get_row1 _ _ hk, routedRows_get hr,
    routedRows_get Nat.zero_lt_one, rowsOf_get hr hX hx1 hx, routeDs_congr (matNT_row hr hx)]

theorem add_row {d r : Nat} {X x Y y : FloatArray} (hr : r < n) (hx : Is n d r X x) (hy : Row d r Y y) :
    Is n d r (ProofFormer.AD.addArr X Y) (ProofFormer.AD.addArr x y) := by
  refine ⟨by rw [size_addArr, hx.whole], by rw [size_addArr, hx.one], fun k hk => ?_⟩
  rw [addArr_get _ _ _ (by rw [hx.whole]; exact idx_lt hr hk), addArr_get _ _ _ (by rw [hx.one]; exact hk)]
  have e1 := hx.row k hk
  have e2 := hy k hk
  rw [get!_eq, get!_eq] at e1 e2
  exact congr (congrArg _ e1) e2

theorem finish_row {i r : Nat} {X x A a : FloatArray} (hr : r < n) (hx : Is n c.dModel r X x)
    (ha : Row (c.nHeads * c.vDim) r A a) :
    Is n c.dModel r (finish c w n i X A).1 (finish c w 1 i x a).1 := by
  have h1 := add_row hr hx (matNT_row hr ha (w := (attnOf c w (layerPrefix i)).o))
  have h2 := rmsnorm_row (eps := c.eps) (W := w (layerPrefix i ++ "post_attention_layernorm.weight")) hr h1.row
  unfold finish
  dsimp only
  split
  · exact add_row hr h1 (mlp_row hr h2)
  · exact add_row hr h1 (moe_row hr (size_rmsnorm _ _ _ _ _) ((size_rmsnorm _ _ _ _ _).trans (Nat.one_mul _)) h2)

/-! ## The whole sequence, and one step -/

variable (c w n)

/-- Layer `i`'s compressed rows for `n` rows. -/
def rowsAt (i : Nat) (x : FloatArray) : FloatArray :=
  compress c (attnOf c w (layerPrefix i)) (c.ropeTables n) n n (attnIn c w n i x)

/-- Layer `i` on `n` rows. -/
def layerAll (x : FloatArray) (i : Nat) : FloatArray :=
  let A := attnOf c w (layerPrefix i)
  (finish c w n i x (attendAbsorbed c A 1 n (queries c A (c.ropeTables n) n n (attnIn c w n i x)) (rowsAt c w n i x))).1

/-- The rows that go into layer `i`. -/
def hidden (ids : Array Nat) (i : Nat) : FloatArray :=
  (List.range i).foldl (layerAll c w n) (embedRows c.dModel ids (w "model.embed_tokens.weight"))

theorem logits_eq (ids : Array Nat) :
    (logits c w 1 n ids (absorbed := true)).1 = finalLogits c w n (hidden c w n ids c.nLayers) := by
  unfold logits; loops
  simp only [Nat.one_mul, ite_true]
  congr 1
  exact foldl_fst (g := layerAll c w n) fun _ _ => rfl

variable {c w n}

/-- The cache holds the first `r i` compressed rows of layer `i`. -/
def Holds (c : Config) (w : String → FloatArray) (n : Nat) (ids : Array Nat) (r : Nat → Nat) (rows : Array FloatArray) : Prop :=
  rows.size = c.nLayers ∧ ∀ i < c.nLayers, Upto c.keyDim (r i) rows[i]! (rowsAt c w n i (hidden c w n ids i))

theorem turns {ids : Array Nat} {r : Nat} (hr : r < n) {x : FloatArray} {rows : Array FloatArray}
    (hx : Is n c.dModel r (hidden c w n ids 0) x) (hc : Holds c w n ids (fun _ => r) rows) :
    ∀ m ≤ c.nLayers,
      let s := (List.range m).foldl (turn c w r) (x, rows)
      Is n c.dModel r (hidden c w n ids m) s.1 ∧ Holds c w n ids (fun i => if i < m then r + 1 else r) s.2 := by
  intro m
  induction m with
  | zero => intro _; exact ⟨hx, by simpa using hc⟩
  | succ m ih =>
    intro hm
    obtain ⟨h1, h2, h3⟩ := ih (by omega)
    simp only [List.range_succ, List.foldl_append, List.foldl_cons, List.foldl_nil]
    generalize (List.range m).foldl (turn c w r) (x, rows) = s at h1 h2 h3 ⊢
    have hk := h3 m (by omega)
    simp only [Nat.lt_irrefl, ite_false] at hk
    have hin := rmsnorm_row (eps := c.eps) (W := w (layerPrefix m ++ "input_layernorm.weight")) hr h1.row
    have ht := tables_row (c := c) hr
    have hq := queries_row (A := attnOf c w (layerPrefix m)) hr ht hin
    have hK := upto_append hk ((size_compress _ _ _ _ _).trans (Nat.one_mul _))
      (compress_row (A := attnOf c w (layerPrefix m)) hr ht hin)
    have e : hidden c w n ids (m + 1) = layerAll c w n (hidden c w n ids m) m := by simp [hidden, List.range_succ]
    rw [e]
    refine ⟨finish_row hr h1 (attend_row hr hq fun i hi => (hK.2 i hi).symm), by simpa [turn] using h2, fun i hi => ?_⟩
    simp only [turn]
    rw [get_set _ _ _ _ (by omega)]
    by_cases e : m = i
    · subst e; simp only [ite_true, Nat.lt_succ_self]; exact hK
    · have := h3 i hi
      simp only [e, ite_false]
      by_cases him : i < m
      · simpa only [him, show i < m + 1 by omega, ite_true] using this
      · simpa only [him, show ¬ i < m + 1 by omega, ite_false] using this

/-- **One step**: from a cache of the first `r` tokens, token `r` gives row `r` of the
whole sequence's logits, and a cache of the first `r + 1`. -/
theorem step_exact {ids : Array Nat} (hn : ids.size = n) {cache : Cache} (hr : cache.len < n)
    (hc : Holds c w n ids (fun _ => cache.len) cache.rows) :
    let s := cache.step c w ids[cache.len]!
    s.1.data.size = c.vocab ∧ Row c.vocab cache.len (logits c w 1 n ids (absorbed := true)).1 s.1 ∧
    s.2.len = cache.len + 1 ∧ Holds c w n ids (fun _ => cache.len + 1) s.2.rows := by
  have hx : Is n c.dModel cache.len (hidden c w n ids 0)
      (embedRows c.dModel #[ids[cache.len]!] (w "model.embed_tokens.weight")) :=
    ⟨by simp [hidden, size_embed, hn], by simp [size_embed], embed_row (by omega)⟩
  have ⟨h1, h2, h3⟩ := turns hr hx hc c.nLayers (Nat.le_refl _)
  rw [logits_eq]
  refine ⟨by simp [Cache.step, finalLogits, size_matNT], matNT_row hr (rmsnorm_row hr h1.row), rfl, h2, fun i hi => ?_⟩
  have := h3 i hi
  simp only [hi, ite_true] at this
  exact this

/-- After `m` tokens: the cache holds `m` rows, and the logits so far are right. -/
structure Fed (c : Config) (w : String → FloatArray) (ids : Array Nat) (m : Nat) (s : Cache × Array FloatArray) : Prop where
  len : s.1.len = m
  holds : Holds c w ids.size ids (fun _ => m) s.1.rows
  size : s.2.size = m
  rows : ∀ r < m, s.2[r]!.data.size = c.vocab ∧
    Row c.vocab r (logits c w 1 ids.size ids (absorbed := true)).1 s.2[r]!

theorem Fed.next {ids : Array Nat} {m : Nat} (hm : m < ids.size) {s : Cache × Array FloatArray} (h : Fed c w ids m s) :
    Fed c w ids (m + 1) (feed c w s ids[m]!) := by
  have hs := step_exact (w := w) rfl (cache := s.1) (by rw [h.len]; exact hm) (by rw [h.len]; exact h.holds)
  rw [h.len] at hs
  refine ⟨hs.2.2.1, hs.2.2.2, by simp [feed, h.size], fun r hr => ?_⟩
  simp only [feed]
  rw [getElem!_pos (s.2.push _) r (by simp [h.size]; omega), Array.getElem_push]
  by_cases e : r < m
  · have := h.rows r e
    rw [getElem!_pos s.2 r (by rw [h.size]; exact e)] at this
    rwa [dite_eq_left (by rw [h.size]; exact e)]
  · have : r = m := by omega
    subst this
    rw [dite_eq_right (by rw [h.size]; exact e)]
    exact ⟨hs.1, hs.2.1⟩

theorem fed_all (ids : Array Nat) : Fed c w ids ids.size (ids.toList.foldl (feed c w) (Cache.empty c, #[])) := by
  have go : ∀ m ≤ ids.size, Fed c w ids m ((ids.toList.take m).foldl (feed c w) (Cache.empty c, #[])) := by
    intro m
    induction m with
    | zero =>
      intro _
      refine ⟨rfl, ⟨by simp [Cache.empty], fun i hi => ?_⟩, rfl, fun r hr => by omega⟩
      simp only [List.take_zero, List.foldl_nil, Cache.empty]
      rw [getElem!_pos _ _ (by simpa using hi), Array.getElem_replicate]
      exact ⟨by simp; rfl, fun k hk => by omega⟩
    | succ m ih =>
      intro hm
      have hm' : m < ids.toList.length := by simpa using (show m < ids.size by omega)
      have := (ih (by omega)).next (by omega)
      rw [getElem!_pos ids m (by omega)] at this
      rw [List.take_succ_eq_append_getElem hm', List.foldl_append]
      simpa using this
  have h := go ids.size (Nat.le_refl _)
  rwa [show ids.toList.take ids.size = ids.toList by simp [← Array.length_toList]] at h

/-- **Decoding from the compressed cache is the recomputation, bit for bit.** For any
configuration, weights and tokens, the logits that `prefill` gives after token `r` are row
`r` of `Mla.logits` (absorbed) on the whole sequence. -/
theorem prefill_logits (ids : Array Nat) :
    (prefill c w ids).1 =
      (Array.range ids.size).map fun r => rowOf c.vocab r (logits c w 1 ids.size ids (absorbed := true)).1 := by
  have h := fed_all (c := c) (w := w) ids
  unfold prefill
  rw [Prod.fst_swap]
  generalize ids.toList.foldl (feed c w) (Cache.empty c, #[]) = s at h
  refine Array.ext (by simp [h.size]) fun r h1 h2 => ?_
  have ⟨hv, hr⟩ := h.rows r (by rw [← h.size]; exact h1)
  rw [getElem!_pos _ r h1] at hv hr
  simp only [Array.getElem_map, Array.getElem_range]
  refine ext' (by simp [rowOf, hv]) fun k hk => ?_
  rw [← hr k (by omega), get!_eq (rowOf _ _ _), rowOf,
    getElem!_pos _ k (by simp; omega)]
  simp

/-- **The size of the cache**: after a prompt, each layer has `cachedPerToken` numbers for
each token, and no head's key or value. -/
theorem prefill_size (ids : Array Nat) {i : Nat} (hi : i < c.nLayers) :
    (prefill c w ids).2.rows[i]!.data.size = ids.size * c.cachedPerToken :=
  ((fed_all (c := c) (w := w) ids).holds.2 i hi).1

end LMProof.Mla
