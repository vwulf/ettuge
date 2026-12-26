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

/-! ## A row of a chunk's attention -/

open LMProof.Decode (attendRow) in
/-- Row `r` of a chunk's attention reads its query, the `m` earlier rows and the
chunk's first `r + 1`: it is the decoder's `attendRow` over `m + r + 1` rows. -/
theorem attentionPrefix_row {m n nh nkv hd r : Nat} {Q K V q k v : FloatArray} (hr : r < n) (hdvd : nh % nkv = 0)
    (hq : Row (nh * hd) r Q q)
    (hk : ∀ i < (m + r + 1) * (nkv * hd), K[i]! = k[i]!) (hv : ∀ i < (m + r + 1) * (nkv * hd), V[i]! = v[i]!) :
    Is n (nh * hd) r (attentionPrefixRows 1 m n nh nkv hd Q K V).1 (attendRow nh nkv hd (m + r + 1) q k v) := by
  refine ⟨?_, size_attendRow _ _ _ _ _ _ _, fun x hx => ?_⟩
  · unfold attentionPrefixRows
    simp only [Buffer.rows_eq, Nat.one_mul]
    rw [size_tab, Nat.mul_assoc]
  obtain ⟨hh, hl, e⟩ := split_idx hx
  generalize x / hd = h at hh e
  generalize x % hd = l at hl e
  subst e
  have hkh : h / (nh / nkv) < nkv := by
    have hg : nh = nkv * (nh / nkv) := by have := Nat.div_add_mod nh nkv; omega
    have : 0 < nh / nkv := by
      rcases Nat.eq_zero_or_pos (nh / nkv) with e | e
      · rw [e] at hg; omega
      · exact e
    rw [Nat.div_lt_iff_lt_mul this]; omega
  have inkv : ∀ j < m + r + 1, ∀ l < hd, j * (nkv * hd) + h / (nh / nkv) * hd + l < (m + r + 1) * (nkv * hd) := by
    intro j hj l hl
    rw [Nat.add_assoc]; exact idx_lt hj (idx_lt hkh hl)
  rw [attendRow_get _ _ _ hh hl]
  unfold attentionPrefixRows attendHead
  simp only [Buffer.rows_eq, Nat.one_mul]
  have hidx : r * (nh * hd) + (h * hd + l) = (r * nh + h) * hd + l := by
    rw [Nat.add_mul, Nat.mul_assoc, Nat.add_assoc]
  rw [hidx, get_tab _ _ _ (idx_lt hr hh) hl]
  simp only [div_flat hh, mod_flat hh, Nat.mod_eq_of_lt hr, Nat.div_eq_of_lt hr, Nat.zero_mul, Nat.zero_add]
  rw [at_eq]
  congr 1
  refine attnMix_congr (fun j hj => ?_) fun j hj l hl => hv _ (inkv j hj l hl)
  rw [get_tab _ _ _ (idx_lt hh hr) (by omega)]
  simp only [div_flat hr, mod_flat hr, Nat.mod_eq_of_lt hh, Nat.div_eq_of_lt hh, Nat.zero_mul, Nat.zero_add]
  rw [at_eq]
  exact attnWeights_congr (by omega) (Nat.le_refl _)
    (fun l hl => by rw [Nat.add_assoc]; exact hq _ (idx_lt hh hl))
    (fun j hj l hl => hk _ (inkv j hj l hl)) j hj

theorem tables_row' {theta : Float} {s len hd j : Nat} (hj : j < len) :
    Row (hd / 2) j (ropeTablesFrom theta s len hd).1 (ropeTablesFrom theta (s + j) 1 hd).1 ∧
    Row (hd / 2) j (ropeTablesFrom theta s len hd).2 (ropeTablesFrom theta (s + j) 1 hd).2 := by
  constructor <;> intro c hc
  · have := get_tab 1 (hd / 2) (fun p i => Float.cos (ropeAngle theta hd (s + j + p) i)) Nat.zero_lt_one hc
    rw [Nat.zero_mul, Nat.zero_add] at this
    rw [(tables_eq _ _ _ _).1, (tables_eq _ _ _ _).1, get_tab _ _ _ hj hc, this, Nat.add_zero]
  · have := get_tab 1 (hd / 2) (fun p i => Float.sin (ropeAngle theta hd (s + j + p) i)) Nat.zero_lt_one hc
    rw [Nat.zero_mul, Nat.zero_add] at this
    rw [(tables_eq _ _ _ _).2, (tables_eq _ _ _ _).2, get_tab _ _ _ hj hc, this, Nat.add_zero]

/-! ## The chunked program, chunk by chunk -/

section Chunks
variable (c : Config) (ps : Params) (C : Nat) (ids : Array Nat)

/-- Chunk `k`: where it starts and how long it is. -/
def chunkAt (k : Nat) : Nat × Nat := (k * C, min C (ids.size - k * C))

theorem chunks_eq : chunks C ids.size = (List.range ((ids.size + C - 1) / C)).map (chunkAt C ids) := rfl

/-- The history and logits after the first `k` chunks. -/
def stAt (k : Nat) : FloatArray × FloatArray × FloatArray :=
  (List.range k).foldl (fun st k' => chunkStep c ps ids st (chunkAt C ids k')) (zeros 0, zeros 0, zeros 0)

theorem runC_eq : runC c ps C ids = stAt c ps C ids ((ids.size + C - 1) / C) := by
  unfold runC stAt; rw [chunks_eq, List.foldl_map]

theorem stAt_succ (k : Nat) : stAt c ps C ids (k + 1) = chunkStep c ps ids (stAt c ps C ids k) (chunkAt C ids k) := by
  simp [stAt, List.range_succ]

/-- The first `i` layers of chunk `k`. -/
def lay (k i : Nat) : FloatArray × FloatArray × FloatArray :=
  layersC c ps ids (k * C) (chunkAt C ids k).2 (stAt c ps C ids k).1 (stAt c ps C ids k).2.1 i

theorem lay_succ (k i : Nat) :
    lay c ps C ids k (i + 1) = layerStep c ps (k * C) (chunkAt C ids k).2 (stAt c ps C ids k).1
      (stAt c ps C ids k).2.1 (lay c ps C ids k i) i := by
  simp [lay, layersC, List.range_succ]

/-- Layer `i`'s keys and values for chunk `k`. -/
def keysAt (k i : Nat) : FloatArray := kOf c ps (k * C) (chunkAt C ids k).2 i (lay c ps C ids k i).1
def valuesAt (k i : Nat) : FloatArray := vOf c ps (chunkAt C ids k).2 i (lay c ps C ids k i).1

end Chunks

open LMProof.Decode (appendRow attendRow)

/-- What layer `i` does to the row and the cache, at position `pos`, with history
`hK`, `hV`. -/
def turnL (c : Config) (ps : Params) (pos : Nat) (hK hV : FloatArray)
    (s : FloatArray × Array FloatArray × Array FloatArray) (i : Nat) :
    FloatArray × Array FloatArray × Array FloatArray :=
  let tbl := ropeTablesFrom c.ropeTheta pos 1 c.headDim
  let h := attnIn c ps 1 i s.1
  let q := rotate tbl 1 1 1 c.nHeads c.headDim (matNT 1 c.qDim c.dModel h (W c ps (.proj i .q)))
  let K := appendRow s.2.1[i]! (rotate tbl 1 1 1 c.nKv c.headDim (matNT 1 c.kvDim c.dModel h (W c ps (.proj i .k))))
  let V := appendRow s.2.2[i]! (matNT 1 c.kvDim c.dModel h (W c ps (.proj i .v)))
  (finish c ps 1 i s.1 (attendRow c.nHeads c.nKv c.headDim (pos + 1) q (appendRow hK K) (appendRow hV V)),
    s.2.1.set! i K, s.2.2.set! i V)

theorem step_eq (c : Config) (C : Nat) (ps : Params) (cache : LastKV.Cache) (t : Nat) :
    cache.step c C ps t =
      let s := (List.range c.nLayers).foldl (turnL c ps cache.len cache.histK cache.histV)
        (embedRows c.dModel #[t] (W c ps .embed), cache.keys, cache.values)
      let l := finalLogits c ps 1 s.1
      if (cache.len + 1) % C == 0 then
        (l, { histK := appendRow cache.histK s.2.1[c.nLayers - 1]!,
              histV := appendRow cache.histV s.2.2[c.nLayers - 1]!,
              keys := Array.replicate c.nLayers .empty, values := Array.replicate c.nLayers .empty,
              len := cache.len + 1 })
      else (l, { cache with keys := s.2.1, values := s.2.2, len := cache.len + 1 }) := by
  unfold LastKV.Cache.step; loops
  rfl

/-! ## Decoding with the cache is the chunked forward pass -/

section Decode
variable {c : Config} {ps : Params} {C : Nat} {ids : Array Nat}

theorem size_keysAt (k i : Nat) : (keysAt c ps C ids k i).data.size = (chunkAt C ids k).2 * c.kvDim := by
  unfold keysAt kOf rotate; exact size_tab _ _ _

theorem size_valuesAt (k i : Nat) : (valuesAt c ps C ids k i).data.size = (chunkAt C ids k).2 * c.kvDim := by
  unfold valuesAt vOf; exact size_matNT _ _ _ _ _

variable (c ps C ids) in
/-- The cache's rows for layer `i` hold the first `j i` rows of chunk `k`'s keys and
values. -/
def HoldsL (k : Nat) (j : Nat → Nat) (keys values : Array FloatArray) : Prop :=
  keys.size = c.nLayers ∧ values.size = c.nLayers ∧ ∀ i < c.nLayers,
    Upto c.kvDim (j i) keys[i]! (keysAt c ps C ids k i) ∧ Upto c.kvDim (j i) values[i]! (valuesAt c ps C ids k i)

/-- The history and the layer's own rows, as attention reads them. -/
theorem hist_cat {H K a : FloatArray} {s j len w : Nat} (hH : H.data.size = s * w) (hK : K.data.size = len * w)
    (hj : j < len) (ha : Upto w (j + 1) a K) :
    ∀ i < (s + j + 1) * w, (catArr H K)[i]! = (appendRow H a)[i]! := by
  intro i hi
  rw [appendRow_cat]
  by_cases h : i < H.data.size
  · rw [get_cat_left _ _ h, get_cat_left _ _ h]
  · have hi' : i - H.data.size < (j + 1) * w := by
      rw [hH] at h ⊢; rw [Nat.add_assoc, Nat.add_mul] at hi; omega
    have e : i = H.data.size + (i - H.data.size) := by omega
    rw [e, get_cat_right _ _ (by rw [hK]; exact Nat.lt_of_lt_of_le hi' (Nat.mul_le_mul_right w hj)),
      get_cat_right _ _ (by rw [ha.1]; exact hi'), ha.2 _ hi']

theorem turnsL {k j : Nat} (hj : j < (chunkAt C ids k).2) (hdvd : c.nHeads % c.nKv = 0)
    (hH : (stAt c ps C ids k).1.data.size = k * C * c.kvDim) (hV : (stAt c ps C ids k).2.1.data.size = k * C * c.kvDim)
    {x : FloatArray} {keys values : Array FloatArray}
    (hx : Is (chunkAt C ids k).2 c.dModel j (lay c ps C ids k 0).1 x)
    (hc : HoldsL c ps C ids k (fun _ => j) keys values) :
    ∀ m ≤ c.nLayers,
      let s := (List.range m).foldl (turnL c ps (k * C + j) (stAt c ps C ids k).1 (stAt c ps C ids k).2.1)
        (x, keys, values)
      Is (chunkAt C ids k).2 c.dModel j (lay c ps C ids k m).1 s.1 ∧
      HoldsL c ps C ids k (fun i => if i < m then j + 1 else j) s.2.1 s.2.2 := by
  intro m
  induction m with
  | zero => intro _; exact ⟨hx, by simpa using hc⟩
  | succ m ih =>
    intro hm
    obtain ⟨h1, h2, h3, h4⟩ := ih (by omega)
    simp only [List.range_succ, List.foldl_append, List.foldl_cons, List.foldl_nil]
    generalize (List.range m).foldl (turnL c ps (k * C + j) (stAt c ps C ids k).1 (stAt c ps C ids k).2.1)
      (x, keys, values) = s at h1 h2 h3 h4 ⊢
    obtain ⟨hk, hv⟩ := h4 m (by omega)
    simp only [Nat.lt_irrefl, ite_false] at hk hv
    have hin := rmsnorm_row (eps := c.eps) (W := W c ps (.attnNorm m)) hj h1.row
    have ⟨t1, t2⟩ := tables_row' (theta := c.ropeTheta) (s := k * C) (hd := c.headDim) hj
    have hq := rotate_row (sign := 1) (heads := c.nHeads) hj t1 t2
      (matNT_row (o := c.qDim) (w := W c ps (.proj m .q)) hj hin)
    have hkr := rotate_row (sign := 1) (heads := c.nKv) hj t1 t2
      (matNT_row (o := c.kvDim) (w := W c ps (.proj m .k)) hj hin)
    have hvr := matNT_row (o := c.kvDim) (w := W c ps (.proj m .v)) hj hin
    have hK := upto_append hk hkr.one hkr.row
    have hV' := upto_append hv (by rw [size_matNT, Nat.one_mul]) hvr
    have ha := attentionPrefix_row (m := k * C) (nkv := c.nKv) (hd := c.headDim) hj hdvd hq.row
      (hist_cat hH (size_keysAt k m) hj hK) (hist_cat hV (size_valuesAt k m) hj hV')
    rw [lay_succ]
    refine ⟨finish_row hj h1 ha.row, by simpa [turnL] using h2, by simpa [turnL] using h3, fun i hi => ?_⟩
    simp only [turnL]
    rw [get_set _ _ _ _ (by omega), get_set _ _ _ _ (by omega)]
    by_cases e : m = i
    · subst e; simp only [ite_true, Nat.lt_succ_self]; exact ⟨hK, hV'⟩
    · have := h4 i hi
      simp only [e, ite_false]
      by_cases him : i < m
      · simpa only [him, show i < m + 1 by omega, ite_true] using this
      · simpa only [him, show ¬ i < m + 1 by omega, ite_false] using this

end Decode

section Prefill
variable {c : Config} {ps : Params} {C : Nat} {ids : Array Nat}

theorem chunk_full {k : Nat} (h : (k + 1) * C ≤ ids.size) : (chunkAt C ids k).2 = C := by
  unfold chunkAt; rw [Nat.succ_mul] at h; simp only; omega

theorem lay_last (hL : 0 < c.nLayers) (k : Nat) :
    (lay c ps C ids k c.nLayers).2.1 = keysAt c ps C ids k (c.nLayers - 1) ∧
    (lay c ps C ids k c.nLayers).2.2 = valuesAt c ps C ids k (c.nLayers - 1) := by
  obtain ⟨L, hL'⟩ : ∃ L, c.nLayers = L + 1 := ⟨c.nLayers - 1, by omega⟩
  rw [hL', lay_succ, Nat.add_sub_cancel]
  exact ⟨rfl, rfl⟩

theorem size_finalLogits (rows : Nat) (x : FloatArray) : (finalLogits c ps rows x).data.size = rows * c.vocab :=
  size_matNT _ _ _ _ _

/-- Every chunk before `k` is full, so the history holds `k · C` rows. -/
theorem stAt_size (hL : 0 < c.nLayers) : ∀ k, k * C ≤ ids.size →
    (stAt c ps C ids k).1.data.size = k * C * c.kvDim ∧ (stAt c ps C ids k).2.1.data.size = k * C * c.kvDim ∧
    (stAt c ps C ids k).2.2.data.size = k * C * c.vocab := by
  intro k
  induction k with
  | zero => intro _; simp [stAt, size_zeros]
  | succ k ih =>
    intro hk
    have ⟨h1, h2, h3⟩ := ih (by rw [Nat.succ_mul] at hk; omega)
    have hf := chunk_full hk
    rw [stAt_succ]
    simp only [chunkStep, show (chunkAt C ids k).1 = k * C from rfl]
    have ⟨lk, lv⟩ := lay_last (ps := ps) (C := C) (ids := ids) hL k
    unfold lay at lk lv
    rw [size_cat, size_cat, size_cat, h1, h2, h3, lk, lv, size_keysAt, size_valuesAt, size_finalLogits, hf]
    refine ⟨?_, ?_, ?_⟩ <;> rw [Nat.succ_mul, Nat.add_mul]

/-- Later chunks keep the logits of earlier ones. -/
theorem stAt_keeps (k : Nat) : ∀ d, (stAt c ps C ids k).2.2.data.size ≤ (stAt c ps C ids (k + d)).2.2.data.size ∧
    ∀ i < (stAt c ps C ids k).2.2.data.size, (stAt c ps C ids (k + d)).2.2[i]! = (stAt c ps C ids k).2.2[i]! := by
  intro d
  induction d with
  | zero => exact ⟨Nat.le_refl _, fun _ _ => rfl⟩
  | succ d ih =>
    rw [← Nat.add_assoc, stAt_succ]
    simp only [chunkStep]
    refine ⟨by rw [size_cat]; exact Nat.le_trans ih.1 (Nat.le_add_right _ _), fun i hi => ?_⟩
    rw [get_cat_left _ _ (Nat.lt_of_lt_of_le hi ih.1), ih.2 i hi]

theorem succ_divmod {m : Nat} (hC : 0 < C) :
    ((m + 1) % C = 0 → m % C + 1 = C ∧ (m + 1) / C = m / C + 1) ∧
    ((m + 1) % C ≠ 0 → (m + 1) % C = m % C + 1 ∧ (m + 1) / C = m / C) := by
  have hm := Nat.div_add_mod' m C
  have hl := Nat.mod_lt m hC
  by_cases e : m % C + 1 < C
  · have h1 : (m + 1) % C = m % C + 1 := by
      rw [show m + 1 = (m % C + 1) + m / C * C by omega, Nat.add_mul_mod_self_right, Nat.mod_eq_of_lt e]
    have h2 : (m + 1) / C = m / C := by
      rw [show m + 1 = (m % C + 1) + m / C * C by omega, Nat.add_mul_div_right _ _ hC, Nat.div_eq_of_lt e,
        Nat.zero_add]
    exact ⟨fun h => by omega, fun _ => ⟨h1, h2⟩⟩
  · have e' : m % C + 1 = C := by omega
    have h1 : m + 1 = (m / C + 1) * C := by rw [Nat.succ_mul]; omega
    refine ⟨fun _ => ⟨e', by rw [h1, Nat.mul_div_cancel _ hC]⟩, fun h => absurd (by rw [h1, Nat.mul_mod_left]) h⟩

variable (c ps C ids) in
/-- After `m` tokens: the cache holds the history of the finished chunks and the
first rows of the current one, and the logits so far are right. -/
structure FedL (m : Nat) (s : LastKV.Cache × Array FloatArray) : Prop where
  len : s.1.len = m
  histK : s.1.histK = (stAt c ps C ids (m / C)).1
  histV : s.1.histV = (stAt c ps C ids (m / C)).2.1
  holds : HoldsL c ps C ids (m / C) (fun _ => m % C) s.1.keys s.1.values
  size : s.2.size = m
  rows : ∀ r < m, s.2[r]!.data.size = c.vocab ∧ Row c.vocab r (runC c ps C ids).2.2 s.2[r]!

/-- One token of `prefill`. -/
def feedL (c : Config) (C : Nat) (ps : Params) (s : LastKV.Cache × Array FloatArray) (t : Nat) :
    LastKV.Cache × Array FloatArray :=
  ((s.1.step c C ps t).2, s.2.push (s.1.step c C ps t).1)

theorem upto_zero {w : Nat} (X : FloatArray) : Upto w 0 (FloatArray.empty) X :=
  ⟨by simp; rfl, fun k hk => by omega⟩

theorem holds_empty (k : Nat) :
    HoldsL c ps C ids k (fun _ => 0) (Array.replicate c.nLayers .empty) (Array.replicate c.nLayers .empty) := by
  refine ⟨by simp, by simp, fun i hi => ?_⟩
  rw [getElem!_pos _ _ (by simpa using hi), Array.getElem_replicate]
  exact ⟨upto_zero _, upto_zero _⟩

theorem FedL.next (hC : 0 < C) (hL : 0 < c.nLayers) (hdvd : c.nHeads % c.nKv = 0) {m : Nat} (hm : m < ids.size)
    {s : LastKV.Cache × Array FloatArray} (h : FedL c ps C ids m s) :
    FedL c ps C ids (m + 1) (feedL c C ps s ids[m]!) := by
  have hmd := Nat.div_add_mod' m C
  have hK0 := h.histK
  have hV0 := h.histV
  have hH0 := h.holds
  generalize hk : m / C = k at hmd hK0 hV0 hH0
  generalize hj : m % C = j at hmd hH0
  have hjC : j < C := hj ▸ Nat.mod_lt m hC
  have hlen : (chunkAt C ids k).2 = min C (ids.size - k * C) := rfl
  have hjl : j < (chunkAt C ids k).2 := by rw [hlen]; omega
  have ⟨sK, sV, sL⟩ := stAt_size (ps := ps) (C := C) (ids := ids) hL k (by omega)
  -- The row that goes in.
  have hx : Is (chunkAt C ids k).2 c.dModel j (lay c ps C ids k 0).1 (embedRows c.dModel #[ids[m]!] (W c ps .embed)) := by
    have hext : j < (ids.extract (k * C) (k * C + (chunkAt C ids k).2)).size := by simp; omega
    have er := embed_row (d := c.dModel) (E := W c ps .embed) hext
    have e : (ids.extract (k * C) (k * C + (chunkAt C ids k).2))[j]! = ids[m]! := by
      rw [getElem!_pos (ids.extract (k * C) (k * C + (chunkAt C ids k).2)) j hext, Array.getElem_extract,
        getElem!_pos ids m hm]; congr 1
    rw [e] at er
    refine ⟨?_, by simp [size_embed], er⟩
    show (embedRows c.dModel (ids.extract (k * C) (k * C + (chunkAt C ids k).2)) (W c ps .embed)).data.size = _
    rw [size_embed, Array.size_extract,
      show min (k * C + (chunkAt C ids k).2) ids.size - k * C = (chunkAt C ids k).2 by rw [hlen]; omega]
  have ⟨h1, h2, h3, h4⟩ := turnsL (C := C) hjl hdvd sK sV hx hH0 c.nLayers (Nat.le_refl _)
  -- The logits.
  have hlog := matNT_row (o := c.vocab) (w := W c ps .head) hjl (rmsnorm_row (eps := c.eps) (W := W c ps .finalNorm) hjl h1.row)
  have pos : s.1.len = k * C + j := by rw [h.len]; omega
  have hrow : ∀ (l : FloatArray), l = finalLogits c ps 1
      ((List.range c.nLayers).foldl (turnL c ps (k * C + j) (stAt c ps C ids k).1 (stAt c ps C ids k).2.1)
        (embedRows c.dModel #[ids[m]!] (W c ps .embed), s.1.keys, s.1.values)).1 →
      l.data.size = c.vocab ∧ Row c.vocab m (runC c ps C ids).2.2 l := by
    intro l hl
    subst hl
    refine ⟨by rw [size_finalLogits, Nat.one_mul], fun v hv => ?_⟩
    have hN : k + 1 ≤ (ids.size + C - 1) / C := by
      rw [Nat.le_div_iff_mul_le hC]; rw [Nat.succ_mul]; omega
    rw [runC_eq, show (ids.size + C - 1) / C = (k + 1) + ((ids.size + C - 1) / C - (k + 1)) by omega]
    have hs1 : (stAt c ps C ids (k + 1)).2.2 = catArr (stAt c ps C ids k).2.2
        (finalLogits c ps (chunkAt C ids k).2 (lay c ps C ids k c.nLayers).1) := by rw [stAt_succ]; rfl
    have hin : m * c.vocab + v < (stAt c ps C ids (k + 1)).2.2.data.size := by
      rw [hs1, size_cat, sL, size_finalLogits]
      have := idx_lt hjl hv
      rw [show m = k * C + j by omega, Nat.add_mul]; omega
    rw [(stAt_keeps (k + 1) _).2 _ hin, hs1, show m * c.vocab + v = (stAt c ps C ids k).2.2.data.size + (j * c.vocab + v) by
      rw [sL, show m = k * C + j by omega, Nat.add_mul, Nat.add_assoc],
      get_cat_right _ _ (by rw [size_finalLogits]; exact idx_lt hjl hv)]
    exact hlog v hv
  have hst := step_eq c C ps s.1 ids[m]!
  rw [hK0, hV0, pos] at hst
  simp only at hst
  have ⟨hd, hn⟩ := succ_divmod (m := m) hC
  rw [hk, hj] at hd hn
  by_cases e : (k * C + j + 1) % C = 0
  · obtain ⟨ej, ek⟩ := hd (by rw [← hmd]; exact e)
    have hfull : (chunkAt C ids k).2 = C := by rw [hlen]; omega
    have hlast : ∀ {X A : FloatArray}, Upto c.kvDim (j + 1) A X → X.data.size = (chunkAt C ids k).2 * c.kvDim → A = X :=
      fun {X A} hA hX => ext' (by rw [hA.1, hX, hfull, ej]) fun i hi => hA.2 i (by rw [hA.1] at hi; exact hi)
    have ⟨lk, lv⟩ := lay_last (ps := ps) (C := C) (ids := ids) hL k
    have u := h4 (c.nLayers - 1) (by omega)
    simp only [show c.nLayers - 1 < c.nLayers by omega, ite_true] at u
    refine ⟨?_, ?_, ?_, ?_, ?_, ?_⟩
    · simp only [feedL, hst, e, beq_self_eq_true, ite_true]; omega
    · simp only [feedL, hst, e, beq_self_eq_true, ite_true]
      rw [ek, stAt_succ, appendRow_cat, hlast u.1 (size_keysAt _ _)]
      simp only [chunkStep, show (chunkAt C ids k).1 = k * C from rfl]; rw [← lk]; rfl
    · simp only [feedL, hst, e, beq_self_eq_true, ite_true]
      rw [ek, stAt_succ, appendRow_cat, hlast u.2 (size_valuesAt _ _)]
      simp only [chunkStep, show (chunkAt C ids k).1 = k * C from rfl]; rw [← lv]; rfl
    · simp only [feedL, hst, e, beq_self_eq_true, ite_true]
      rw [ek, show (m + 1) % C = 0 by rw [← hmd]; exact e]; exact holds_empty (k + 1)
    · simp [feedL, h.size]
    · intro r hr
      simp only [feedL]
      rw [getElem!_pos (s.2.push _) r (by simp [h.size]; omega), Array.getElem_push]
      by_cases e' : r < m
      · have := h.rows r e'
        rw [getElem!_pos s.2 r (by rw [h.size]; exact e')] at this
        rwa [dite_eq_left (by rw [h.size]; exact e')]
      · have : r = m := by omega
        subst this
        rw [dite_eq_right (by rw [h.size]; exact e')]
        exact hrow _ (by rw [hst]; split <;> rfl)
  · obtain ⟨ej, ek⟩ := hn (by rw [← hmd]; exact e)
    have e2 : ((k * C + j + 1) % C == 0) = false := by simpa using e
    refine ⟨?_, ?_, ?_, ?_, ?_, ?_⟩
    · simp only [feedL, hst, e2, Bool.false_eq_true, ↓reduceIte]; omega
    · simp only [feedL, hst, e2, Bool.false_eq_true, ↓reduceIte]; rw [ek]
    · simp only [feedL, hst, e2, Bool.false_eq_true, ↓reduceIte]; rw [ek]
    · simp only [feedL, hst, e2, Bool.false_eq_true, ↓reduceIte]
      rw [ek, ej]
      refine ⟨h2, h3, fun i hi => ?_⟩
      have := h4 i hi
      simpa only [hi, ite_true] using this
    · simp [feedL, h.size]
    · intro r hr
      simp only [feedL]
      rw [getElem!_pos (s.2.push _) r (by simp [h.size]; omega), Array.getElem_push]
      by_cases e' : r < m
      · have := h.rows r e'
        rw [getElem!_pos s.2 r (by rw [h.size]; exact e')] at this
        rwa [dite_eq_left (by rw [h.size]; exact e')]
      · have : r = m := by omega
        subst this
        rw [dite_eq_right (by rw [h.size]; exact e')]
        exact hrow _ (by rw [hst]; split <;> rfl)

end Prefill

section Final
variable {c : Config} {ps : Params} {C : Nat}

theorem empty_eq : (FloatArray.empty : FloatArray) = zeros 0 :=
  ext' (by rw [size_zeros]; rfl) fun i hi => absurd hi (Nat.not_lt_zero i)

theorem prefill_eq (ids : Array Nat) :
    LastKV.prefill c C ps ids = (ids.toList.foldl (feedL c C ps) (LastKV.Cache.empty c, #[])).swap := by
  unfold LastKV.prefill
  dsimp only
  simp only [← Array.forIn_toList]
  loops
  rfl

/-- After all the tokens of `ids`. -/
theorem fed_all (hC : 0 < C) (hL : 0 < c.nLayers) (hdvd : c.nHeads % c.nKv = 0) (ids : Array Nat) :
    FedL c ps C ids ids.size (ids.toList.foldl (feedL c C ps) (LastKV.Cache.empty c, #[])) := by
  have go : ∀ m ≤ ids.size, FedL c ps C ids m ((ids.toList.take m).foldl (feedL c C ps) (LastKV.Cache.empty c, #[])) := by
    intro m
    induction m with
    | zero =>
      intro _
      simp only [List.take_zero, List.foldl_nil]
      refine ⟨rfl, ?_, ?_, ?_, rfl, fun r hr => by simp at hr⟩
      · show FloatArray.empty = (stAt c ps C ids (0 / C)).1; rw [Nat.zero_div]; exact empty_eq
      · show FloatArray.empty = (stAt c ps C ids (0 / C)).2.1; rw [Nat.zero_div]; exact empty_eq
      · show HoldsL c ps C ids (0 / C) (fun _ => 0 % C) _ _; rw [Nat.zero_div, Nat.zero_mod]; exact holds_empty 0
    | succ m ih =>
      intro hm
      have hm' : m < ids.toList.length := by simpa using (show m < ids.size by omega)
      have := (ih (by omega)).next hC hL hdvd (by omega)
      rw [getElem!_pos ids m (by omega)] at this
      rw [List.take_succ_eq_append_getElem hm', List.foldl_append]
      simpa using this
  have h := go ids.size (Nat.le_refl _)
  rwa [show ids.toList.take ids.size = ids.toList by simp [← Array.length_toList]] at h

/-- **Decoding with the cache is the chunked forward pass, bit for bit.** For any
weights, tokens and chunk size, the logits that `LastKV.prefill` gives after token
`r`, keeping only the last layer's keys and values for finished chunks, are row
`r` of `LastKV.logits` on the whole sequence. -/
theorem prefill_logits (hC : 0 < C) (hL : 0 < c.nLayers) (hdvd : c.nHeads % c.nKv = 0) (hps : Complete c ps)
    (ids : Array Nat) :
    (LastKV.prefill c C ps ids).1 =
      (Array.range ids.size).map fun r => rowOf c.vocab r (LastKV.logits c C ps 1 ids.size ids) := by
  have h := fed_all (ps := ps) hC hL hdvd ids
  rw [prefill_eq]
  refine Array.ext (by rw [Array.size_map, Array.size_range]; exact h.size) fun r h1 h2 => ?_
  simp only [Prod.fst_swap] at h1 ⊢
  have ⟨hv, hr⟩ := h.rows r (by simpa using h2)
  rw [getElem!_pos _ r h1] at hv hr
  simp only [Array.getElem_map, Array.getElem_range]
  refine ext' (by rw [hv]; simp [rowOf]) fun k hk => ?_
  rw [← hr k (by omega), logits_eq hps, get!_eq (rowOf _ _ _), rowOf]
  have hk' : k < ((Array.range c.vocab).map fun k => (runC c ps C ids).2.2[r * c.vocab + k]!).size := by
    simp; omega
  rw [getElem!_pos _ k hk']; simp

theorem sum_sizes {w : Nat} : ∀ (l : List FloatArray) (acc : Nat), (∀ a ∈ l, a.data.size = w) →
    l.foldl (fun n a => n + a.size) acc = acc + l.length * w := by
  intro l
  induction l with
  | nil => intro acc _; simp
  | cons a l ih =>
    intro acc h
    rw [List.foldl_cons, ih _ fun b hb => h b (by simp [hb])]
    have : a.size = w := h a (by simp)
    rw [this, List.length_cons, Nat.succ_mul]; omega

/-- **The cache's size.** After the `T` tokens of `ids`, LastKV's cache holds
`C · ⌊T/C⌋ + L · (T mod C)` rows of keys (and as many of values): one layer's for
the finished chunks, every layer's for the current one. A1's holds `L · T`. -/
theorem rows_prefill (hC : 0 < C) (hL : 0 < c.nLayers) (hdvd : c.nHeads % c.nKv = 0) (hkv : 0 < c.kvDim)
    (ids : Array Nat) :
    (LastKV.prefill c C ps ids).2.rows c = C * (ids.size / C) + c.nLayers * (ids.size % C) := by
  have h := fed_all (ps := ps) hC hL hdvd ids
  rw [prefill_eq]
  simp only [Prod.snd_swap, LastKV.Cache.rows]
  have ⟨sK, _, _⟩ := stAt_size (ps := ps) (C := C) (ids := ids) hL (ids.size / C) (Nat.div_mul_le_self _ _)
  have hk : (ids.toList.foldl (feedL c C ps) (LastKV.Cache.empty c, #[])).1.histK.size =
      ids.size / C * C * c.kvDim := by rw [h.histK]; exact sK
  have ⟨hs, _, hu⟩ := h.holds
  rw [← Array.foldl_toList, sum_sizes (w := ids.size % C * c.kvDim) _ _ fun a ha => ?_, hk, Array.length_toList, hs]
  · rw [Nat.zero_add, ← Nat.mul_assoc, ← Nat.add_mul, Nat.mul_div_cancel _ hkv, Nat.mul_comm C]
  · obtain ⟨i, hi, rfl⟩ := List.getElem_of_mem ha
    have hi' : i < c.nLayers := by rw [← hs]; simpa using hi
    have := (hu i hi').1.1
    rw [getElem!_pos _ i (by rw [hs]; exact hi')] at this
    simpa using this

end Final

end LMProof.LastKVExact
