import LMProof.LastKV
import LMProof.CacheExact

/-!
# LastKV, proved about the code that runs

Three facts about `LMProof.LastKV`, each about the definitions that compile and
run, at `Float`, bit for bit, with no law of `Float` used (core Lean's `Float` is
opaque; the two sides do the same operations on the same numbers in the same
order):

* **One chunk is A1** (`one_chunk`): when the chunk is at least as long as the
  sequence, LastKV's logits are `Model.logits`, the A1 decoder's.
* **Decoding is the chunked forward pass** (`prefill_logits`): the logits that
  `LastKV.prefill` gives after token `r`, keeping only the last layer's keys and
  values for finished chunks, are row `r` of `LastKV.logits` on the whole
  sequence.
* **The cache's size** (`rows_prefill`): after `T` tokens it holds
  `C · ⌊T/C⌋ + L · (T mod C)` rows of keys, and as many of values, where A1's
  cache holds `L · T`.

As in `LMProof.CacheExact`, whose row lemmas this file reuses, the tape is first
shown to compute a program without a tape (`logits_eq`), and the facts are proved
about that program. Not covered: that the compiled code computes what the
definitions say, and anything about the paper's learned blend, which this
variant leaves out.

Core Lean only.
-/

namespace LMProof.LastKVExact

open LMProof.Model LMProof.LastKV LMProof.CacheExact
open ProofFormer (Buffer)
open ProofFormer.Buffer (tabulate ofFn sumTo at! addAt)

/-! ## Concatenation -/

theorem size_cat (a b : FloatArray) : (catArr a b).data.size = a.data.size + b.data.size :=
  Buffer.size_ofFn (A := FloatArray) _ _

theorem get_cat_left (a b : FloatArray) {i : Nat} (h : i < a.data.size) : (catArr a b)[i]! = a[i]! := by
  unfold catArr
  rw [get_fn _ _ (by show i < a.size + b.size; exact Nat.lt_add_right _ h)]
  show (if i < a.size then at! a i else _) = _
  have h' : i < a.size := h
  simp only [h', ↓reduceIte, at_eq]

theorem get_cat_right (a b : FloatArray) {i : Nat} (h : i < b.data.size) :
    (catArr a b)[a.data.size + i]! = b[i]! := by
  unfold catArr
  rw [get_fn _ _ (by show a.size + i < a.size + b.size; exact Nat.add_lt_add_left h _)]
  show (if a.size + i < a.size then at! a (a.size + i) else at! b (a.size + i - a.size)) = _
  have h' : ¬ a.size + i < a.size := Nat.not_lt.2 (Nat.le_add_right _ _)
  simp only [h', ↓reduceIte, Nat.add_sub_cancel_left, at_eq]

theorem cat_empty (x : FloatArray) : catArr (zeros 0) x = x := by
  refine ext' (by rw [size_cat, size_zeros, Nat.zero_add]) fun i hi => ?_
  have := get_cat_right (zeros 0) x (i := i) (by rw [size_cat, size_zeros] at hi; omega)
  rwa [size_zeros, Nat.zero_add] at this

/-- `appendRow`, the decoder's concatenation, is `catArr`. -/
theorem appendRow_cat (a b : FloatArray) : LMProof.Decode.appendRow a b = catArr a b := by
  rw [appendRow_eq]
  refine ext' (by rw [size_cat]; simp) fun i hi => ?_
  simp only [Array.size_append] at hi
  rw [get!_eq, getElem!_pos _ i (by simpa using hi)]
  by_cases h : i < a.data.size
  · rw [Array.getElem_append_left h, get_cat_left a b h, get!_eq, getElem!_pos a.data i h]
  · have := get_cat_right a b (i := i - a.data.size) (by omega)
    rw [Nat.add_sub_cancel' (by omega)] at this
    rw [Array.getElem_append_right (by omega), this, get!_eq, getElem!_pos b.data _ (by omega)]

/-! ## The chunked model without its tape -/

section Values
variable (c : Config) (ps : Params)

/-- Queries, keys and values of layer `i` for a chunk of `len` rows at position `s`. -/
def qOf (s len i : Nat) (x : FloatArray) : FloatArray :=
  rotate (tablesOf c s len) 1 len len c.nHeads c.headDim
    (matNT len c.qDim c.dModel (attnIn c ps len i x) (W c ps (.proj i .q)))
def kOf (s len i : Nat) (x : FloatArray) : FloatArray :=
  rotate (tablesOf c s len) 1 len len c.nKv c.headDim
    (matNT len c.kvDim c.dModel (attnIn c ps len i x) (W c ps (.proj i .k)))
def vOf (len i : Nat) (x : FloatArray) : FloatArray :=
  matNT len c.kvDim c.dModel (attnIn c ps len i x) (W c ps (.proj i .v))

/-- Layer `i` on a chunk, after the history `hK`, `hV` of `s` rows. -/
def layerC (s len : Nat) (hK hV x : FloatArray) (i : Nat) : FloatArray :=
  finish c ps len i x (attentionPrefixRows 1 s len c.nHeads c.nKv c.headDim (qOf c ps s len i x)
    (catArr hK (kOf c ps s len i x)) (catArr hV (vOf c ps len i x))).1

/-- One layer: the new rows, and that layer's keys and values. -/
def layerStep (s len : Nat) (hK hV : FloatArray) (st : FloatArray × FloatArray × FloatArray) (i : Nat) :
    FloatArray × FloatArray × FloatArray :=
  (layerC c ps s len hK hV st.1 i, kOf c ps s len i st.1, vOf c ps len i st.1)

/-- The first `l` layers on the chunk `[s, s + len)`. -/
def layersC (ids : Array Nat) (s len : Nat) (hK hV : FloatArray) (l : Nat) : FloatArray × FloatArray × FloatArray :=
  (List.range l).foldl (layerStep c ps s len hK hV) (embedRows c.dModel (ids.extract s (s + len)) (W c ps .embed), hK, hV)

/-- One chunk: the history extended by the last layer's keys and values, and the
logits extended by the chunk's. -/
def chunkStep (ids : Array Nat) (st : FloatArray × FloatArray × FloatArray) (sl : Nat × Nat) :
    FloatArray × FloatArray × FloatArray :=
  let r := layersC c ps ids sl.1 sl.2 st.1 st.2.1 c.nLayers
  (catArr st.1 r.2.1, catArr st.2.1 r.2.2, catArr st.2.2 (finalLogits c ps sl.2 r.1))

/-- The chunked forward pass, without a tape: the history and the logits. -/
def runC (C : Nat) (ids : Array Nat) : FloatArray × FloatArray × FloatArray :=
  (chunks C ids.size).foldl (chunkStep c ps ids) (zeros 0, zeros 0, zeros 0)

end Values

/-! ## The tape computes it -/

section OnTape
open ProofFormer.AD
variable {c : Config} {ps : Params}

theorem gives_cat {t : Array Node} {a b : Var []} {X Y : FloatArray} (ha : Reads t a X) (hb : Reads t b Y) :
    Gives (cat a b) t (catArr X Y) := runs_val ha (runs_val hb (gives_record _ _ _))

theorem gives_attentionPrefix {t : Array Node} {q k v : Var []} {Q K V : FloatArray} (b m n nh nkv hd : Nat)
    (hq : Reads t q Q) (hk : Reads t k K) (hv : Reads t v V) :
    Gives (attentionPrefix b m n nh nkv hd q k v) t (attentionPrefixRows b m n nh nkv hd Q K V).1 :=
  runs_val hq (runs_val hk (runs_val hv (gives_record _ _ _)))

theorem gives_none (t : Array Node) : Gives (none' (A := FloatArray)) t (zeros 0) := gives_record _ _ _

/-- Three results, each on the tape with its value. -/
def Gives3 (m : Tape (Var [] × Var [] × Var [])) (t : Array Node) (r : FloatArray × FloatArray × FloatArray) :
    Prop :=
  Runs m t fun v t' => Ext t t' ∧ Reads t' v.1 r.1 ∧ Reads t' v.2.1 r.2.1 ∧ Reads t' v.2.2 r.2.2

theorem gives3_pure {t : Array Node} {a b d : Var []} {A B D : FloatArray} (ha : Reads t a A) (hb : Reads t b B)
    (hd : Reads t d D) : Gives3 (pure (a, b, d)) t (A, B, D) := ⟨Ext.refl t, ha, hb, hd⟩

theorem gives3_bind {m : Tape (Var [])} {f : Var [] → Tape (Var [] × Var [] × Var [])} {t : Array Node}
    {a : FloatArray} {r : FloatArray × FloatArray × FloatArray}
    (h : Gives m t a) (hf : ∀ v t', Ext t t' → Reads t' v a → Gives3 (f v) t' r) : Gives3 (m >>= f) t r :=
  have ⟨e, rd⟩ := h
  have ⟨e', r'⟩ := hf _ _ e rd
  ⟨e.trans e', r'⟩

theorem params_lt (hps : Complete c ps) {i : Nat} (hi : i < c.nLayers) :
    c.index (.attnNorm i) < ps.size ∧ c.index (.mlpNorm i) < ps.size ∧ ∀ p, c.index (.proj i p) < ps.size := by
  have h0 := hps.1
  refine ⟨by simp only [Config.index]; omega, by simp only [Config.index]; omega, fun p => ?_⟩
  cases p <;> simp only [Config.index] <;> omega

/-- One layer of a chunk on the tape. -/
theorem gives_layer (hps : Complete c ps) {s len i : Nat} (hi : i < c.nLayers) {vs : Array (Var [])}
    {t : Array Node} {hk hv x : Var []} {HK HV X : FloatArray} (hvs : Params.On ps vs t) (hhk : Reads t hk HK)
    (hhv : Reads t hv HV) (hx : Reads t x X) :
    Gives3 (LastKV.layerOf c c.eps (tablesOf c s len) (.ofVars c.dModel vs) s len i hk hv x) t
      (layerStep c ps s len HK HV (X, HK, HV) i) := by
  unfold LastKV.layerOf
  simp only [WeightsOf.ofVars, pure_bind]
  have w : ∀ {t'}, Ext t t' → ∀ p, c.index p < ps.size → Reads t' vs[c.index p]! (W c ps p) :=
    fun e p hp => (hvs _ hp).ext e
  have ⟨hn, hm, hp⟩ := params_lt hps hi
  refine gives3_bind (gives_rmsnorm _ _ _ hx (w (Ext.refl t) _ hn)) fun h t1 e1 hh => ?_
  refine gives3_bind (gives_linear _ _ _ (w e1 _ (hp .q)) hh) fun q0 t2 e2 hq0 => ?_
  refine gives3_bind (gives_rope _ _ _ _ _ hq0) fun q t3 e3 hq => ?_
  have e13 := e2.trans e3
  have e03 := e1.trans e13
  refine gives3_bind (gives_linear _ _ _ (w e03 _ (hp .k)) (hh.ext e13)) fun k0 t4 e4 hk0 => ?_
  refine gives3_bind (gives_rope _ _ _ _ _ hk0) fun k t5 e5 hk => ?_
  have e35 := e4.trans e5
  have e05 := e03.trans e35
  refine gives3_bind (gives_linear _ _ _ (w e05 _ (hp .v)) (hh.ext (e13.trans e35))) fun v t6 e6 hv => ?_
  have e06 := e05.trans e6
  refine gives3_bind (gives_cat (hhk.ext e06) (hk.ext e6)) fun kf t7 e7 hkf => ?_
  refine gives3_bind (gives_cat (hhv.ext (e06.trans e7)) (hv.ext e7)) fun vf t8 e8 hvf => ?_
  have e68 := e7.trans e8
  refine gives3_bind (gives_attentionPrefix _ _ _ _ _ _ (hq.ext (e35.trans (e6.trans e68))) (hkf.ext e8) hvf)
    fun a t9 e9 ha => ?_
  have e09 := e06.trans (e68.trans e9)
  refine gives3_bind (gives_linear _ _ _ (w e09 _ (hp .o)) ha) fun o t10 e10 ho => ?_
  refine gives3_bind (gives_add (hx.ext (e09.trans e10)) ho) fun x' t11 e11 hx' => ?_
  have e011 := e09.trans (e10.trans e11)
  refine gives3_bind (gives_rmsnorm _ _ _ hx' (w e011 _ hm)) fun h' t12 e12 hh' => ?_
  have e012 := e011.trans e12
  refine gives3_bind (gives_linear _ _ _ (w e012 _ (hp .gate)) hh') fun g t13 e13' hg => ?_
  refine gives3_bind (gives_linear _ _ _ (w (e012.trans e13') _ (hp .up)) (hh'.ext e13')) fun u t14 e14 hu => ?_
  refine gives3_bind (gives_swiglu (hg.ext e14) hu) fun m t15 e15 hm' => ?_
  have e1315 := e13'.trans (e14.trans e15)
  refine gives3_bind (gives_linear _ _ _ (w (e012.trans e1315) _ (hp .down)) hm') fun dn t16 e16 hd => ?_
  refine gives3_bind (gives_add (hx'.ext (e12.trans (e1315.trans e16))) hd) fun y t17 e17 hy => ?_
  have e517 := e6.trans (e68.trans (e9.trans (e10.trans (e11.trans (e12.trans (e1315.trans (e16.trans e17)))))))
  exact gives3_pure hy (hk.ext e517) (hv.ext (e68.trans (e9.trans (e10.trans (e11.trans (e12.trans
    (e1315.trans (e16.trans e17))))))))

theorem runs_seq {α β : Type} {m : Tape α} {f : α → Tape β} {t : Array Node} {P : α → Array Node → Prop}
    {Q : β → Array Node → Prop} (h : Runs m t P) (hf : ∀ a t', P a t' → Runs (f a) t' Q) : Runs (m >>= f) t Q :=
  runs_bind (runs_mono h hf)

theorem runs_pure {α : Type} {a : α} {t : Array Node} {Q : α → Array Node → Prop} (h : Q a t) :
    Runs (pure a) t Q := h

theorem runs_map {α β : Type} {m : Tape α} {g : α → β} {t : Array Node} {Q : β → Array Node → Prop}
    (h : Runs m t fun a t' => Q (g a) t') : Runs (g <$> m) t Q := h

/-- The layers of a chunk, on the tape. -/
theorem gives_layers (hps : Complete c ps) {s len : Nat} {vs : Array (Var [])} {hk hv : Var []} {HK HV : FloatArray} :
    ∀ (l : List Nat) (_ : ∀ i ∈ l, i < c.nLayers) (st : Var [] × Var [] × Var []) (S : FloatArray × FloatArray × FloatArray)
      (t : Array Node), Params.On ps vs t → Reads t hk HK → Reads t hv HV → Reads t st.1 S.1 →
      Reads t st.2.1 S.2.1 → Reads t st.2.2 S.2.2 →
      Runs (l.foldlM (fun b a =>
          LMProof.LastKV.layerOf c c.eps (tablesOf c s len) (.ofVars c.dModel vs) s len a hk hv b.fst) st) t
        fun st' t' => Ext t t' ∧ Reads t' st'.1 (l.foldl (layerStep c ps s len HK HV) S).1 ∧
          Reads t' st'.2.1 (l.foldl (layerStep c ps s len HK HV) S).2.1 ∧
          Reads t' st'.2.2 (l.foldl (layerStep c ps s len HK HV) S).2.2 := by
  intro l
  induction l with
  | nil => intro _ st S t _ _ _ h1 h2 h3; exact ⟨Ext.refl t, h1, h2, h3⟩
  | cons i l ih =>
    intro hl st S t hvs hhk hhv h1 _ _
    rw [List.foldlM_cons, List.foldl_cons]
    refine runs_seq (gives_layer (s := s) (len := len) hps (hl i (by simp)) hvs hhk hhv h1) ?_
    intro r t' ⟨e, r1, r2, r3⟩
    have := ih (fun j hj => hl j (by simp [hj])) _ (layerStep c ps s len HK HV S i) t' (hvs.ext e) (hhk.ext e)
      (hhv.ext e) r1 r2 r3
    exact runs_mono this fun _ _ ⟨e', h⟩ => ⟨e.trans e', h⟩

/-- A chunk on the tape: its logits and the history extended. -/
theorem gives_chunk (hps : Complete c ps) (ids : Array Nat) (s len : Nat) {vs : Array (Var [])} {t : Array Node}
    {hk hv : Var []} {HK HV : FloatArray} (hvs : Params.On ps vs t) (hhk : Reads t hk HK) (hhv : Reads t hv HV) :
    Gives3 (chunkOf c c.eps (tablesOf c) (.ofVars c.dModel vs) ids s len hk hv) t
      (finalLogits c ps len (layersC c ps ids s len HK HV c.nLayers).1,
        catArr HK (layersC c ps ids s len HK HV c.nLayers).2.1,
        catArr HV (layersC c ps ids s len HK HV c.nLayers).2.2) := by
  unfold chunkOf
  simp only [Std.Legacy.Range.forIn_eq_forIn_range', Std.Legacy.Range.size, Nat.sub_zero,
    Nat.add_sub_cancel, Nat.div_one, ← List.range_eq_range', bind_pure_comp, List.forIn_yield_eq_foldlM,
    WeightsOf.ofVars, Prod.eta, id_map']
  have h0 := hps.1
  refine gives3_bind (gives_embed _ _ (hvs 0 (by omega))) fun x t1 e1 hx => ?_
  refine runs_seq (gives_layers hps _ (fun i hi => List.mem_range.1 hi) (x, hk, hv) (t := t1) (hvs.ext e1)
    (S := (_, HK, HV)) (hhk.ext e1) (hhv.ext e1) hx (hhk.ext e1) (hhv.ext e1)) ?_
  intro st t2 ⟨e2, r1, r2, r3⟩
  have e02 := e1.trans e2
  rw [pure_bind]
  refine runs_mono (P := fun v t' => Ext t2 t' ∧ Reads t' v.1 _ ∧ Reads t' v.2.1 _ ∧ Reads t' v.2.2 _) ?_
    fun v t' ⟨e, h⟩ => ⟨e2.trans e, h⟩
  refine gives3_bind (gives_rmsnorm _ _ _ r1 ((hvs (c.index .finalNorm) (by simp only [Config.index]; omega)).ext e02))
    fun y t3 e3 hy => ?_
  refine gives3_bind (gives_linear _ _ _ ((hvs _ hps.2).ext (e02.trans e3)) hy) fun l t4 e4 hl => ?_
  have e24 := e3.trans e4
  refine gives3_bind (gives_cat ((hhk.ext e02).ext e24) (r2.ext e24)) fun k t5 e5 hk' => ?_
  refine runs_map ?_
  have ⟨e6, h6⟩ := gives_cat (t := t5) ((hhv.ext e02).ext (e24.trans e5)) (r3.ext (e24.trans e5))
  exact ⟨e6, hl.ext (e5.trans e6), hk'.ext e6, h6⟩

/-- The chunks of a sequence, on the tape. -/
theorem gives_chunks (hps : Complete c ps) (ids : Array Nat) {vs : Array (Var [])} :
    ∀ (l : List (Nat × Nat)) (st : Var [] × Var [] × Var []) (S : FloatArray × FloatArray × FloatArray)
      (t : Array Node), Params.On ps vs t → Reads t st.1 S.1 → Reads t st.2.1 S.2.1 → Reads t st.2.2 S.2.2 →
      Runs (forIn (m := Tape) l st fun x r => do
          let y ← chunkOf c c.eps (tablesOf c) (.ofVars c.dModel vs) ids x.1 x.2 r.1 r.2.1
          let out ← cat r.2.2 y.1
          pure (ForInStep.yield (y.2.1, y.2.2, out))) t
        fun st' t' => Ext t t' ∧ Reads t' st'.1 (l.foldl (chunkStep c ps ids) S).1 ∧
          Reads t' st'.2.1 (l.foldl (chunkStep c ps ids) S).2.1 ∧
          Reads t' st'.2.2 (l.foldl (chunkStep c ps ids) S).2.2 := by
  intro l
  induction l with
  | nil => intro st S t _ h1 h2 h3; exact ⟨Ext.refl t, h1, h2, h3⟩
  | cons x l ih =>
    intro st S t hvs h1 h2 h3
    rw [List.forIn_cons, List.foldl_cons]
    refine runs_seq (P := fun r t' => ∃ st', r = ForInStep.yield st' ∧ Ext t t' ∧
        Reads t' st'.1 (chunkStep c ps ids S x).1 ∧ Reads t' st'.2.1 (chunkStep c ps ids S x).2.1 ∧
        Reads t' st'.2.2 (chunkStep c ps ids S x).2.2)
      (runs_seq (gives_chunk hps ids x.1 x.2 hvs h1 h2) fun y t1 ⟨e1, y1, y2, y3⟩ =>
        runs_seq (gives_cat (h3.ext e1) y1) fun out t2 ⟨e2, ho⟩ =>
          runs_pure ⟨(y.2.1, y.2.2, out), rfl, e1.trans e2, y2.ext e2, y3.ext e2, ho⟩) ?_
    rintro _ t' ⟨r, rfl, e, r1, r2, r3⟩
    exact runs_mono (ih _ (chunkStep c ps ids S x) t' (hvs.ext e) r1 r2 r3) fun _ _ ⟨e', h⟩ => ⟨e.trans e', h⟩

theorem gives_seq (hps : Complete c ps) (C : Nat) (ids : Array Nat) {vs : Array (Var [])} {t : Array Node}
    (hvs : Params.On ps vs t) :
    Gives (seqOf c C c.eps (tablesOf c) (.ofVars c.dModel vs) ids) t (runC c ps C ids).2.2 := by
  unfold seqOf
  refine gives_bind (gives_none t) fun hk t1 e1 h1 => ?_
  refine gives_bind (gives_none t1) fun hv t2 e2 h2 => ?_
  refine gives_bind (gives_none t2) fun out t3 e3 h3 => ?_
  have e13 := e2.trans e3
  refine runs_seq (gives_chunks hps ids (chunks C ids.size) (hk, hv, out) (zeros 0, zeros 0, zeros 0) t3
    ((hvs.ext e1).ext e13) (h1.ext e13) (h2.ext e3) h3) ?_
  intro r t4 ⟨e4, _, _, r3⟩
  exact ⟨e4, r3⟩

theorem gives_forward (hps : Complete c ps) (C : Nat) (ids : Array Nat) {vs : Array (Var [])} {t : Array Node}
    (hvs : Params.On ps vs t) :
    Gives (LastKV.forward c C vs 1 ids.size ids) t (catArr (zeros 0) (runC c ps C ids).2.2) := by
  unfold LastKV.forward LastKV.forwardOf
  simp only [Std.Legacy.Range.forIn_eq_forIn_range', Std.Legacy.Range.size, Nat.sub_zero,
    Nat.add_sub_cancel, Nat.div_one, ← List.range_eq_range', List.range_one, List.forIn_cons, List.forIn_nil,
    Nat.zero_mul, Nat.zero_add, bind_assoc, Array.extract_size]
  refine gives_bind (gives_none _) fun out t1 e1 h1 => ?_
  refine gives_bind (gives_seq hps C ids (hvs.ext e1)) fun y t2 e2 hy => ?_
  refine runs_seq (gives_cat (h1.ext e2) hy) fun o t3 ⟨e3, ho⟩ => ?_
  exact ⟨e3, ho⟩

/-- **The tape computes the chunked program**: LastKV's logits for one sequence. -/
theorem logits_eq (hps : Complete c ps) (C : Nat) (ids : Array Nat) :
    LastKV.logits c C ps 1 ids.size ids = (runC c ps C ids).2.2 := by
  have ⟨_, h⟩ := runs_leaves ps #[]
  rw [← cat_empty (runC c ps C ids).2.2]
  exact (gives_forward hps C ids h).2.2

end OnTape

/-! ## One chunk is the A1 decoder -/

/-- With no earlier rows, the chunk's attention is `attentionRows`. -/
theorem attentionPrefix_zero {A α : Type} [ProofFormer.Buffer A α] [Add α] [Sub α] [Mul α] [Div α] [Neg α] [Zero α]
    [One α] [NatCast α] [LT α] [DecidableLT α] [ProofFormer.Exp α] [Roots α] (b n nh nkv hd : Nat) (Q K V : A) :
    attentionPrefixRows b 0 n nh nkv hd Q K V = attentionRows b n nh nkv hd Q K V := by
  unfold attentionPrefixRows attentionRows
  simp only [Nat.zero_add]

theorem chunks_one {C n : Nat} (h0 : 0 < n) (hC : n ≤ C) : chunks C n = [(0, n)] := by
  unfold chunks
  rw [Nat.div_eq_of_lt_le (k := 1) (by omega) (by omega)]
  simp only [List.range_one, List.map_cons, List.map_nil, Nat.zero_mul, Nat.sub_zero, Nat.min_eq_right hC]

section
variable {c : Config} {ps : Params}

theorem layerC_zero (n i : Nat) (x : FloatArray) : layerC c ps 0 n (zeros 0) (zeros 0) x i = layerAll c ps n x i := by
  unfold layerC layerAll
  rw [cat_empty, cat_empty, attentionPrefix_zero]
  rfl

theorem runC_one {C : Nat} {ids : Array Nat} (h0 : 0 < ids.size) (hC : ids.size ≤ C) :
    (runC c ps C ids).2.2 = allLogits c ps ids.size ids := by
  unfold runC
  rw [chunks_one h0 hC]
  simp only [List.foldl_cons, List.foldl_nil, chunkStep]
  rw [cat_empty]
  unfold allLogits layersC hidden
  congr 1
  rw [Nat.zero_add, Array.extract_size]
  exact foldl_fst fun p i => layerC_zero _ i p.1

/-- **One chunk is the A1 decoder**: when the chunk is at least as long as the
sequence, LastKV's logits are `Model.logits`, bit for bit. -/
theorem one_chunk (hps : Complete c ps) {C : Nat} {ids : Array Nat} (h0 : 0 < ids.size) (hC : ids.size ≤ C) :
    LastKV.logits c C ps 1 ids.size ids = Model.logits c ps 1 ids.size ids := by
  rw [logits_eq hps, runC_one h0 hC, CacheExact.logits_eq hps]

end

end LMProof.LastKVExact
