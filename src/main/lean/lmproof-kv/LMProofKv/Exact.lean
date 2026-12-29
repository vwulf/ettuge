import LMProofKv.Decode
import LMProofKv.Bound
import LMProof.LastKVExact

/-!
# Loading every block is decoding in memory

For any lawful store, any chunk and block size, any weights and any tokens:

* `prefill_perLayer`: with `Policy.perLayer` and every block loaded, `prefill` gives
  the logits of `LMProof.Decode.prefill`, and so (`prefill_perLayer_logits`) row
  `r` of `Model.logits` after token `r`.
* `prefill_lastKV`: with `Policy.lastKV` and every block loaded, it gives those of
  `LMProof.LastKV.prefill`, and so (`prefill_lastKV_logits`) those of
  `LastKV.logits`.
* `Net.prefill_all`: the same for any decoder given as a `Net`, against its ordinary cache
  in memory. The first of the two above is this at `plain`.
* `Net.prefill_index`: with *any* policy and *any* picker that only reads, the index is
  the boxes of what the store holds, which `exactTop_sound` asks for. Every `Choice`
  and `exactTop` only read (`choice_reads`, `exactTop_reads`).

The first three are at `Float`, bit for bit, and use no law of `Float`: the same
operations happen in the same order. `memStore_lawful` shows that lawful stores
exist. That the file behaves as one is tested, not proved.

Core Lean only.
-/

namespace LMProofKv

open LMProof.Model LMProof.CacheExact LMProof.LastKVExact
open LMProof.Decode (appendRow attendRow)
open ProofFormer (Buffer)

/-! ## The store in memory is lawful -/

def Mem.view {A : Type} (M : Mem A) : Contents A := fun s => (M[s]?.getD #[]).toList

theorem Mem.view_empty {A : Type} (n : Nat) : (Mem.empty n : Mem A).view = fun _ => [] := by
  funext s
  simp only [Mem.view, Mem.empty, Array.getElem?_replicate]
  split <;> rfl

/-- Lawful stores exist. -/
theorem memStore_lawful {A : Type} [Inhabited A] {m : Type → Type} [Monad m] [LawfulMonad m] :
    Lawful (memStore (A := A) m) (fun M K => M.view = K) where
  append M K s b hK := by
    subst hK
    refine ⟨_, rfl, ?_⟩
    funext t
    simp only [Mem.view, Contents.add]
    split
    · rename_i h
      by_cases e : t = s
      · subst e
        rw [Array.getElem?_eq_getElem (by simpa using h), Array.getElem?_eq_getElem h]
        simp only [Option.getD_some, ite_true]
        rw [Array.getElem_modify_self]; simp
      · simp [Array.getElem?_modify, Ne.symm e, e]
    · rename_i h
      by_cases e : t = s
      · subst e
        simp [Array.getElem?_modify, Array.getElem?_append, h, Array.getElem?_replicate]
        rw [ite_eq_left (by omega)]; rfl
      · simp only [Array.getElem?_modify, Ne.symm e, e, ite_false, Array.getElem?_append, Array.getElem?_replicate]
        split
        · rfl
        · rename_i h2
          rw [show M[t]? = none by simp; omega]
          split <;> rfl
  read M K s i h hK := by
    subst hK
    refine ⟨M, ?_, rfl⟩
    simp only [Mem.view] at h ⊢
    have e0 : (memStore (A := A) m).read s i M = pure (M[s]![i]!, M) := by
      show (pure (M, M) >>= fun p => pure (p.1[s]![i]!, p.2) : m _) = _
      rw [pure_bind]
    have e1 : M[s]! = M[s]?.getD #[] := by rw [getElem!_def]; cases M[s]? <;> rfl
    have e2 : (M[s]?.getD #[])[i]! = (M[s]?.getD #[]).toList[i] := by
      rw [getElem!_pos _ i (by simpa using h)]; simp
    rw [e0, e1, e2]
  hint M K _ _ h := ⟨M, rfl, h⟩
  commit M K h := ⟨M, rfl, h⟩

/-! ## Slices -/

theorem appendRow_assoc (a b d : FloatArray) : appendRow (appendRow a b) d = appendRow a (appendRow b d) := by
  simp only [appendRow_eq, Array.append_assoc]

theorem empty_append (a : FloatArray) : appendRow .empty a = a := by
  rw [appendRow_eq]; show FloatArray.mk (#[] ++ a.data) = a; simp

theorem append_empty (a : FloatArray) : appendRow a .empty = a := by
  rw [appendRow_eq]; show FloatArray.mk (a.data ++ #[]) = a; simp

theorem gather_eq (f : Block FloatArray → FloatArray) (bs : List (Block FloatArray)) :
    gather f bs = bs.foldl (fun a b => appendRow a (f b)) .empty := rfl

theorem gather_from (f : Block FloatArray → FloatArray) : ∀ (bs : List (Block FloatArray)) (a : FloatArray),
    bs.foldl (fun a b => appendRow a (f b)) a = appendRow a (gather f bs)
  | [], a => (append_empty a).symm
  | b :: bs, a => by
    simp only [gather_eq]
    rw [List.foldl_cons, List.foldl_cons, gather_from f bs, gather_from f bs, empty_append, appendRow_assoc]

theorem gather_append (f : Block FloatArray → FloatArray) (as bs : List (Block FloatArray)) :
    gather f (as ++ bs) = appendRow (gather f as) (gather f bs) := by
  rw [gather_eq, List.foldl_append, gather_from]; rfl

theorem rowsIn_from : ∀ (bs : List (Block FloatArray)) (n : Nat), bs.foldl (fun n b => n + b.rows) n = n + rowsIn bs
  | [], n => rfl
  | b :: bs, n => by unfold rowsIn; rw [List.foldl_cons, List.foldl_cons, rowsIn_from bs, rowsIn_from bs]; omega

theorem rowsIn_append (as bs : List (Block FloatArray)) : rowsIn (as ++ bs) = rowsIn as + rowsIn bs := by
  rw [rowsIn, List.foldl_append, rowsIn_from]; rfl

/-- Slices at the multiples of `s`, put back together. -/
theorem gather_slices (f : Block FloatArray → FloatArray) (g : Nat → Block FloatArray) (X : FloatArray) (s : Nat)
    (h : ∀ j, f (g j) = slice X (j * s) ((j + 1) * s)) :
    ∀ n, gather f ((List.range n).map g) = slice X 0 (n * s)
  | 0 => by simp [gather, slice]; rfl
  | n + 1 => by
    rw [List.range_succ, List.map_append, gather_append, gather_slices f g X s h n]
    show appendRow _ (appendRow .empty (f (g n))) = _
    rw [empty_append, h, appendRow_eq]
    simp only [slice, Array.extract_append_extract]
    congr 2 <;> (have := Nat.mul_le_mul_right s (Nat.le_succ n); simp only [Nat.succ_eq_add_one] at this; omega)

theorem slice_all (X : FloatArray) {n : Nat} (h : X.data.size ≤ n) : slice X 0 n = X := by
  unfold slice; rw [Array.extract_eq_self_of_le h]

theorem cuts_enough {C B : Nat} (hB : 0 < B) : C ≤ (C + B - 1) / B * B := by
  have h1 := Nat.div_add_mod' (C + B - 1) B
  have h2 := Nat.mod_lt (C + B - 1) hB
  omega

/-- A chunk's blocks hold the chunk's rows. -/
theorem gather_cut {w v C B start : Nat} {tag : UInt64} {K V : FloatArray} (hB : 0 < B) (hK : K.data.size = C * w)
    (hV : V.data.size = C * v) :
    gather (·.keys) (cut w v C B start tag K V) = K ∧ gather (·.values) (cut w v C B start tag K V) = V := by
  have hn : ∀ w, C * w ≤ (C + B - 1) / B * (B * w) := fun w => by
    rw [← Nat.mul_assoc]; exact Nat.mul_le_mul_right w (cuts_enough hB)
  have hnw := hn w
  have hnv := hn v
  constructor
  · rw [cut, gather_slices _ _ K (B * w) (fun j => by simp only [Nat.mul_assoc]), slice_all _ (by omega)]
  · rw [cut, gather_slices _ _ V (B * v) (fun j => by simp only [Nat.mul_assoc]), slice_all _ (by omega)]

theorem rowsIn_cut {w v C B start : Nat} {tag : UInt64} {K V : FloatArray} (hB : 0 < B) :
    rowsIn (cut w v C B start tag K V) = C := by
  have go : ∀ n, rowsIn ((List.range n).map fun j => (⟨start + j * B, min B (C - j * B), tag,
      slice K (j * B * w) ((j + 1) * B * w), slice V (j * B * v) ((j + 1) * B * v)⟩ : Block FloatArray)) =
      min C (n * B) := by
    intro n
    induction n with
    | zero => simp [rowsIn]
    | succ n ih =>
      rw [List.range_succ, List.map_append, rowsIn_append, ih]
      simp only [List.map_cons, List.map_nil, rowsIn, List.foldl_cons, List.foldl_nil, Nat.succ_mul]
      omega
  rw [cut, go]
  have := cuts_enough (C := C) hB
  omega

/-! ## The index follows the store -/

section
variable {σ : Type} {m : Type → Type} [Monad m] [LawfulMonad m]

theorem run_bind {β γ : Type} {x : StateT σ m β} {s s' : σ} {a : β} (h : x s = pure (a, s')) (f : β → StateT σ m γ) :
    (x >>= f) s = f a s' := by
  show (x s >>= fun p => f p.1 p.2) = _
  rw [h, pure_bind]

variable {N : Net} {p : Policy} {S : Store FloatArray σ m} {Holds : σ → Contents FloatArray → Prop}

/-- The index has, for every stream, the entry of each block in the store. -/
structure Boxed (N : Net) (p : Policy) (K : Contents FloatArray) (ix : Array (Array (Entry FloatArray))) : Prop where
  size : ix.size = p.streams
  boxes : ∀ t < p.streams, ix[t]!.toList = (K t).map (entryOf p.extra N.width)

theorem modify_get {α : Type} [Inhabited α] (a : Array α) (i j : Nat) (f : α → α) (hj : j < a.size) :
    (a.modify i f)[j]! = if i = j then f a[j]! else a[j]! := by
  rw [getElem!_pos _ j (by simpa using hj), getElem!_pos _ j hj, Array.getElem_modify]

/-- Appending one block keeps the index in step. -/
theorem push_spec (hS : Lawful S Holds) (t : Nat) (ht : t < p.streams) :
    ∀ (bs : List (Block FloatArray)) (K : Contents FloatArray) (ix : Array (Array (Entry FloatArray))) (s : σ),
      Boxed N p K ix → Holds s K →
      Yields (N.push p S t ix bs) s (fun ix' => Boxed N p (fun t' => if t' = t then K t ++ bs else K t') ix')
        (Holds · fun t' => if t' = t then K t ++ bs else K t')
  | [], K, ix, s, h, hv => by
    have e : (fun t' => if t' = t then K t ++ [] else K t') = K := by
      funext t'; split <;> simp_all
    rw [e]; exact yields_pure h hv
  | b :: bs, K, ix, s, h, hv => by
    unfold Net.push
    rw [List.foldlM_cons]
    refine yields_bind (R := Boxed N p (K.add t b)) (P := (Holds · (K.add t b))) ?_ fun ix' s' h' hv' => ?_
    · refine yields_bind (R := fun _ => True) (P := (Holds · (K.add t b)))
        ⟨(), trivial, hS.append s K t b hv⟩ fun _ s' _ hv' => yields_pure ?_ hv'
      refine ⟨by simp [h.size], fun t' ht' => ?_⟩
      rw [modify_get _ _ _ _ (by rw [h.size]; exact ht')]
      by_cases e : t = t'
      · subst e; simp [Contents.add, h.boxes t ht]
      · simp [Contents.add, e, Ne.symm e, h.boxes t' ht']
    · have := push_spec hS t ht bs (K.add t b) ix' s' h' hv'
      have e : (fun t' => if t' = t then K.add t b t ++ bs else K.add t b t') =
          fun t' => if t' = t then K t ++ b :: bs else K t' := by
        funext t'; by_cases e : t' = t <;> simp [Contents.add, e]
      rw [e] at this
      exact this

/-- Filing a full chunk: each stream gets its blocks, and the index their boxes. -/
theorem flush_spec (hS : Lawful S Holds) (new : Nat → List (Block FloatArray)) {K : Contents FloatArray}
    {ix : Array (Array (Entry FloatArray))} {s : σ} (h : Boxed N p K ix) (hv : Holds s K) :
    ∀ n ≤ p.streams, Yields ((List.range n).foldlM (fun ix t => N.push p S t ix (new t)) ix) s
      (Boxed N p fun t => if t < n then K t ++ new t else K t)
      (Holds · fun t => if t < n then K t ++ new t else K t) := by
  intro n
  induction n with
  | zero => intro _; simpa using yields_pure (m := m) (R := Boxed N p K) (Q := (Holds · K)) h hv
  | succ n ih =>
    intro hn
    rw [List.range_succ, List.foldlM_append]
    refine yields_bind (ih (by omega)) fun ix' s' h' hv' => ?_
    simp only [List.foldlM_cons, List.foldlM_nil, bind_pure]
    have := push_spec hS n (by omega) (new n) _ ix' s' h' hv'
    have e : (fun t' => if t' = n then (if n < n then K n ++ new n else K n) ++ new n
          else if t' < n then K t' ++ new t' else K t') = fun t => if t < n + 1 then K t ++ new t else K t := by
      funext t
      by_cases e : t = n
      · subst e; simp
      · simp only [e, ite_false, show t < n + 1 ↔ t < n by omega]
    rw [e] at this
    exact this

/-- A picker that runs, and changes nothing that a later read can see. -/
def ReadsOnly (Holds : σ → Contents FloatArray → Prop) (S : Store FloatArray σ m)
    (pick : Picker FloatArray (StateT σ m)) : Prop :=
  ∀ y ix t K s, Holds s K → ix.size = (K t).length → Yields (pick y ix (S.reader t)) s (fun _ => True) (Holds · K)

theorem Boxed.length {K : Contents FloatArray} {ix : Array (Array (Entry FloatArray))} (h : Boxed N p K ix) {t : Nat}
    (ht : t < p.streams) : ix[t]!.size = (K t).length := by
  rw [← Array.length_toList, h.boxes t ht, List.length_map]

/-- One token, any picker: the index still has the store's boxes. -/
theorem step_boxed (hS : Lawful S Holds) {pick : Picker FloatArray (StateT σ m)} (hp : ReadsOnly Holds S pick)
    (hr : ∀ i < N.layers, p.reads i < p.streams) {st : State} {K : Contents FloatArray} {s : σ}
    (h : Boxed N p K st.index) (hK : Holds s K) (t : Nat) :
    ∃ a s' K', N.step p S pick st t s = pure (a, s') ∧ Boxed N p K' a.2.index ∧ Holds s' K' := by
  obtain ⟨b, _, s1, e1, hv⟩ : Yields ((List.range N.layers).foldlM (N.layerStep p S pick st.index st.len)
      ((N.start t, st.keys, st.values), st.last)) s (fun _ => True) (Holds · K) := by
    refine yields_foldlM _ (fun i hi b s' _ hv => ?_) _ _ trivial hK
    unfold Net.layerStep
    refine yields_bind (R := fun _ => True) (P := (Holds · K)) ⟨(), trivial, hS.hint _ _ _ _ hv⟩ fun _ s' _ hv => ?_
    refine yields_bind (R := fun _ => True) (P := (Holds · K)) ?_ fun _ s'' _ hv' => yields_pure trivial hv'
    exact hp (N.query i _)
      st.index[p.reads i]! (p.reads i) K s' hv (h.length (hr i (by simpa using hi)))
  unfold Net.step
  rw [run_bind e1]
  dsimp only
  split
  · obtain ⟨ix, hix, s2, e2, hv2⟩ := flush_spec hS (fun t' => cut N.width N.vwidth p.chunk p.block (st.len + 1 - p.chunk)
      (tagNext st.tag t) b.1.2.1[p.source t']! b.1.2.2[p.source t']!) h hv p.streams (Nat.le_refl _)
    obtain ⟨s3, e3, hv3⟩ := hS.commit s2 _ hv2
    refine ⟨(N.logits b.1.1, ⟨ix, Array.replicate N.layers .empty, Array.replicate N.layers .empty,
      st.len + 1, tagNext st.tag t, b.2⟩), s3, _, ?_, hix, hv3⟩
    rw [run_bind e2, run_bind e3]; rfl
  · exact ⟨_, s1, K, rfl, h, hv⟩

theorem empty_boxed : Boxed N p (fun _ => []) (State.start N.layers p).index :=
  ⟨by simp [State.start], fun t ht => by simp [State.start, getElem!_pos, ht]⟩

/-- **The index is the store's, whatever is picked.** After any prompt, with any
policy and any picker that only reads, the index has the box of every stored block. -/
theorem Net.prefill_index (hS : Lawful S Holds) {pick : Picker FloatArray (StateT σ m)} (hp : ReadsOnly Holds S pick)
    (hr : ∀ i < N.layers, p.reads i < p.streams) {s : σ} (hv : Holds s fun _ => []) (ids : Array Nat) :
    ∃ a s' K, N.prefill p S pick ids s = pure (a, s') ∧ Boxed N p K a.2.index ∧ Holds s' K := by
  have go : ∀ (l : List Nat) (r : Array FloatArray × State) (K : Contents FloatArray) (s : σ),
      Boxed N p K r.2.index → Holds s K →
      ∃ a s' K', (l.foldlM (fun (r : Array FloatArray × State) t => do
          let (l, st) ← N.step p S pick r.2 t; return (r.1.push l, st)) r : StateT σ m _) s = pure (a, s') ∧
        Boxed N p K' a.2.index ∧ Holds s' K' := by
    intro l
    induction l with
    | nil => intro r K s h hK; exact ⟨r, s, K, rfl, h, hK⟩
    | cons t l ih =>
      intro r K s h hK
      obtain ⟨a, s1, K1, e, h1, hK1⟩ := step_boxed hS hp hr h hK t
      obtain ⟨a', s2, K2, e', h2⟩ := ih (r.1.push a.1, a.2) K1 s1 h1 hK1
      refine ⟨a', s2, K2, ?_, h2⟩
      rw [List.foldlM_cons]
      rw [run_bind (a := (r.1.push a.1, a.2)) (s' := s1) (by rw [run_bind e]; rfl)]
      exact e'
  exact go ids.toList _ _ s empty_boxed hv

/-- A choice's picker only reads. -/
theorem choice_reads (hS : Lawful S Holds) (ch : Choice FloatArray) : ReadsOnly Holds S ch.picker := by
  intro y ix t K s hK hn
  unfold Choice.picker
  dsimp only
  have go : ∀ (l : List Nat) (s' : σ), (∀ i ∈ l, i < ix.size) → Holds s' K →
      Yields (l.mapM (S.read t)) s' (fun _ => True) (Holds · K) := by
    intro l
    induction l with
    | nil => intro s' _ h; rw [List.mapM_nil]; exact yields_pure trivial h
    | cons i l ih =>
      intro s' h hv
      rw [List.mapM_cons]
      exact yields_bind (R := fun _ => True) (P := (Holds · K))
        ⟨_, trivial, hS.read s' K t i (by rw [← hn]; exact h i (by simp)) hv⟩
        fun _ s2 _ hv2 => yields_bind (ih s2 (fun j hj => h j (by simp [hj])) hv2) fun _ _ _ hv3 => yields_pure trivial hv3
  exact yields_bind (R := fun _ => True) (P := (Holds · K)) ⟨(), trivial, hS.hint _ _ _ _ hK⟩ fun _ s _ hv =>
    go _ s (fun i hi => by simpa using (List.mem_filter.1 hi).1) hv

/-- So does the exact search. -/
theorem exactTop_reads (hS : Lawful S Holds) (k : Nat) (also : Choice FloatArray) : ReadsOnly Holds S (exactTop k also) := by
  intro y ix t K s hK hn
  have rd : ∀ i < ix.size, ∀ s', Holds s' K → Yields (S.read t i) s' (fun _ => True) (Holds · K) :=
    fun i hi s' hv => ⟨_, trivial, hS.read s' K t i (by rw [← hn]; exact hi) hv⟩
  have se : ∀ (h : Nat) (todo : List (Nat × Float)), (∀ q ∈ todo, q.1 < ix.size) → ∀ (seen : List Float)
      (L : Loaded FloatArray) (s' : σ), Holds s' K →
      Yields (search y h k (S.read t) todo seen L) s' (fun _ => True) (Holds · K) := by
    intro h todo
    induction todo with
    | nil => intro _ seen L s' hv; exact yields_pure trivial hv
    | cons q todo ih =>
      intro hq seen L s' hv
      have ih := ih fun q' hq' => hq q' (by simp [hq'])
      unfold search
      split
      · exact yields_pure trivial hv
      · split
        · exact ih _ _ _ hv
        · exact yields_bind (rd _ (hq q (by simp)) s' hv) fun b s1 _ hv1 => ih _ _ _ hv1
  unfold exactTop
  refine yields_bind (R := fun _ => True) (P := (Holds · K)) ⟨(), trivial, hS.hint _ _ _ _ hK⟩ fun _ s _ hv => ?_
  refine yields_bind (R := fun _ => True) (P := (Holds · K))
    (yields_foldlM _ (fun i hi L s' _ hv => yields_bind (rd i (by simpa using (List.mem_filter.1 hi).1) s' hv)
      fun _ _ _ hv' => yields_pure trivial hv') _ _ trivial hv) fun L s' _ hv => ?_
  refine yields_bind (R := fun _ => True) (P := (Holds · K))
    (yields_foldlM _ (fun h _ L s' _ hv => se h _ (fun q hq => ?_) _ _ _ hv) _ _ trivial hv) fun _ _ _ hv' =>
      yields_pure trivial hv'
  rw [ranked, List.mem_mergeSort, List.mem_map] at hq
  obtain ⟨⟨e, i⟩, h, rfl⟩ := hq
  rw [List.mk_mem_zipIdx_iff_getElem?] at h
  obtain ⟨hi, _⟩ := List.getElem?_eq_some_iff.1 h
  simpa using hi

/-! ## Loading everything -/

/-- `Choice.all` returns the stream. -/
theorem all_gives {S : Reader FloatArray (StateT σ m)} {Q : σ → Prop} {bs : List (Block FloatArray)}
    {ix : Array (Entry FloatArray)} (y : Query FloatArray) (hn : ix.size = bs.length)
    (hread : ∀ i (hi : i < bs.length) s, Q s → Gives (S.read i) s bs[i] Q)
    (hhint : ∀ is s, Q s → Gives (S.hint is) s () Q) {s : σ} (hs : Q s) :
    Gives (Choice.all.picker y ix S) s bs Q := by
  have go : ∀ (l : List Nat) (s : σ), (∀ i ∈ l, i < bs.length) → Q s →
      Gives (l.mapM S.read) s (l.map fun i => bs[i]!) Q := by
    intro l
    induction l with
    | nil => intro s _ hs; rw [List.mapM_nil]; exact gives_pure hs
    | cons i l ih =>
      intro s h hs
      rw [List.mapM_cons]
      have hi := h i (by simp)
      refine gives_bind (hread i hi s hs) fun s' hs' => gives_bind (ih s' (fun j hj => h j (by simp [hj])) hs') fun s'' hs'' => ?_
      rw [List.map_cons, getElem!_pos bs i hi]
      exact gives_pure hs''
  have e : ((List.range ix.size).filter fun i => ((Choice.all : Choice FloatArray) y ix)[i]!) = List.range bs.length := by
    rw [hn, List.filter_eq_self]
    intro i hi
    have hi : i < ix.size := by rw [hn]; simpa using hi
    simp [Choice.all, getElem!_pos, hi]
  unfold Choice.picker
  dsimp only
  rw [e]
  refine gives_bind (hhint _ s hs) fun s hs => ?_
  have := go (List.range bs.length) s (fun i hi => by simpa using hi) hs
  rwa [show (List.range bs.length).map (fun i => bs[i]!) = bs from
    List.ext_getElem (by simp) fun i h1 h2 => by simp [h2]] at this

/-- The decoder with its history in memory: `hist` holds each stream's rows. -/
structure Ref where
  hist : Nat → FloatArray × FloatArray
  keys : Array FloatArray
  values : Array FloatArray
  len : Nat

/-- What layer `i` does to the row and the open rows, at position `pos`, behind the stored
rows `hK` and `hV`. -/
def Net.turn (N : Net) (pos : Nat) (hK hV : FloatArray) (s : FloatArray × Array FloatArray × Array FloatArray) (i : Nat) :
    FloatArray × Array FloatArray × Array FloatArray :=
  let e := N.enter pos i s.1
  let K := appendRow s.2.1[i]! e.key
  let V := appendRow s.2.2[i]! e.value
  (N.leave i (pos + 1) s.1 e.q (appendRow hK K) (appendRow hV V), s.2.1.set! i K, s.2.2.set! i V)

/-- A net's rows are as wide as it says. -/
def Net.Sized (N : Net) : Prop :=
  ∀ pos i x, (N.enter pos i x).key.data.size = N.width ∧ (N.enter pos i x).value.data.size = N.vwidth

/-- The layers on one token. -/
def Ref.layers (N : Net) (p : Policy) (r : Ref) (t n : Nat) :
    FloatArray × Array FloatArray × Array FloatArray :=
  (List.range n).foldl (fun s i => N.turn r.len (r.hist (p.reads i)).1 (r.hist (p.reads i)).2 s i)
    (N.start t, r.keys, r.values)

def Ref.step (N : Net) (p : Policy) (r : Ref) (t : Nat) : FloatArray × Ref :=
  let s := r.layers N p t N.layers
  (N.logits s.1,
    if (r.len + 1) % p.chunk = 0 then
      { hist := fun t => (appendRow (r.hist t).1 s.2.1[p.source t]!, appendRow (r.hist t).2 s.2.2[p.source t]!)
        keys := Array.replicate N.layers .empty, values := Array.replicate N.layers .empty, len := r.len + 1 }
    else { r with keys := s.2.1, values := s.2.2, len := r.len + 1 })

def Ref.empty (N : Net) : Ref where
  hist _ := (.empty, .empty)
  keys := Array.replicate N.layers .empty
  values := Array.replicate N.layers .empty
  len := 0

/-- Every layer's open rows: `n` of them. -/
structure Open (N : Net) (n : Nat) (keys values : Array FloatArray) : Prop where
  sizeK : keys.size = N.layers
  sizeV : values.size = N.layers
  rows : ∀ i < N.layers, keys[i]!.data.size = n * N.width ∧ values[i]!.data.size = n * N.vwidth

theorem open_empty (N : Net) : Open N 0 (Array.replicate N.layers .empty) (Array.replicate N.layers .empty) :=
  ⟨by simp, by simp, fun i hi => by
    rw [getElem!_pos _ _ (by simpa using hi), Array.getElem_replicate, Nat.zero_mul, Nat.zero_mul]; exact ⟨rfl, rfl⟩⟩

theorem size_appendRow (a b : FloatArray) : (appendRow a b).data.size = a.data.size + b.data.size := by
  rw [appendRow_eq]; simp

/-- A token adds one row to every layer. -/
theorem open_layers (hs : N.Sized) {r : Ref} {n : Nat} (h : Open N n r.keys r.values) (t : Nat) :
    Open N (n + 1) (r.layers N p t N.layers).2.1 (r.layers N p t N.layers).2.2 := by
  have go : ∀ m ≤ N.layers, (r.layers N p t m).2.1.size = N.layers ∧ (r.layers N p t m).2.2.size = N.layers ∧
      ∀ i < N.layers, (r.layers N p t m).2.1[i]!.data.size = (if i < m then n + 1 else n) * N.width ∧
        (r.layers N p t m).2.2[i]!.data.size = (if i < m then n + 1 else n) * N.vwidth := by
    intro m
    induction m with
    | zero => intro _; exact ⟨h.sizeK, h.sizeV, fun i hi => by simpa [Ref.layers] using h.rows i hi⟩
    | succ m ih =>
      intro hm
      obtain ⟨h1, h2, h3⟩ := ih (by omega)
      have e : r.layers N p t (m + 1) =
          N.turn r.len (r.hist (p.reads m)).1 (r.hist (p.reads m)).2 (r.layers N p t m) m := by
        simp [Ref.layers, List.range_succ]
      rw [e]
      generalize r.layers N p t m = s at h1 h2 h3
      refine ⟨by simp [Net.turn, h1], by simp [Net.turn, h2], fun i hi => ?_⟩
      simp only [Net.turn]
      rw [get_set _ _ _ _ (by omega), get_set _ _ _ _ (by omega)]
      have hi3 := h3 i hi
      by_cases e : m = i
      · subst e
        simp only [Nat.lt_irrefl, ite_false] at hi3
        have hs := hs r.len m s.1
        simp only [ite_true, Nat.lt_succ_self, size_appendRow, hs.1, hs.2, hi3, Nat.succ_mul, and_self]
      · simp only [e, ite_false, show i < m + 1 ↔ i < m by omega]
        exact hi3
  have ⟨h1, h2, h3⟩ := go N.layers (Nat.le_refl _)
  exact ⟨h1, h2, fun i hi => by simpa only [hi, ite_true] using h3 i hi⟩

/-- The state and the store say what `r` says. -/
structure Mirrors (N : Net) (p : Policy) (K : Contents FloatArray) (st : State) (r : Ref) : Prop where
  boxed : Boxed N p K st.index
  keys : st.keys = r.keys
  values : st.values = r.values
  len : st.len = r.len
  hist : ∀ t < p.streams, gather (·.keys) (K t) = (r.hist t).1 ∧ gather (·.values) (K t) = (r.hist t).2 ∧
    rowsIn (K t) = r.len / p.chunk * p.chunk
  opened : Open N (r.len % p.chunk) r.keys r.values

/-- What a policy has to be: chunks and blocks that are not empty, and streams that exist. -/
structure Policy.Ok (p : Policy) (layers : Nat) : Prop where
  chunk : 0 < p.chunk
  block : 0 < p.block
  reads : ∀ i < layers, p.reads i < p.streams
  source : ∀ t < p.streams, p.source t < layers

theorem all_step (hS : Lawful S Holds) (hN : N.Sized) (ok : p.Ok N.layers) {st : State} {r : Ref} {K : Contents FloatArray} {s : σ}
    (h : Mirrors N p K st r) (hK : Holds s K) (t : Nat) :
    ∃ st' s' K', N.step p S Choice.all.picker st t s = pure (((r.step N p t).1, st'), s') ∧
      Mirrors N p K' st' (r.step N p t).2 ∧ Holds s' K' := by
  -- The layers.
  have layers : ∀ n ≤ N.layers, Yields ((List.range n).foldlM (N.layerStep p S Choice.all.picker st.index st.len)
      ((N.start t, st.keys, st.values), st.last)) s
      (fun b => b.1 = r.layers N p t n) (Holds · K) := by
    intro n
    induction n with
    | zero => intro _; rw [h.keys, h.values]; exact yields_pure rfl hK
    | succ n ih =>
      intro hn
      rw [List.range_succ, List.foldlM_append]
      refine yields_bind (ih (by omega)) fun b s' hb hv => ?_
      obtain ⟨b, last⟩ := b
      dsimp only at hb
      subst hb
      simp only [List.foldlM_cons, List.foldlM_nil, bind_pure]
      have hr := ok.reads n (by omega)
      unfold Net.layerStep
      refine yields_bind (R := fun _ => True) (P := (Holds · K)) ⟨(), trivial, hS.hint _ _ _ _ hv⟩ fun _ s' _ hv => ?_
      refine yields_bind (R := (· = K (p.reads n))) (P := (Holds · K))
        ⟨_, rfl, all_gives _ (h.boxed.length hr) (fun i hi s1 hv1 => hS.read s1 K _ i hi hv1)
          (fun is s hs => hS.hint _ _ _ _ hs) hv⟩ fun bs s1 e hv1 => ?_
      subst e
      obtain ⟨hk, hv', hrows⟩ := h.hist _ hr
      have hpos : rowsIn (K (p.reads n)) + (st.len % p.chunk + 1) = r.len + 1 := by
        rw [hrows, h.len]; have := Nat.div_add_mod' r.len p.chunk; omega
      have e : r.layers N p t (n + 1) =
          N.turn r.len (r.hist (p.reads n)).1 (r.hist (p.reads n)).2 (r.layers N p t n) n := by
        simp [Ref.layers, List.range_succ]
      rw [e, hpos, hk, hv', h.len]
      exact yields_pure rfl hv1
  obtain ⟨⟨b, last⟩, hb, s1, e1, hv1⟩ := layers N.layers (Nat.le_refl _)
  dsimp only at hb
  subst hb
  have op := open_layers (p := p) hN h.opened t
  unfold Net.step
  rw [run_bind e1]
  dsimp only
  rw [h.len]
  have hdm := Nat.div_add_mod' r.len p.chunk
  have hlt := Nat.mod_lt r.len ok.chunk
  by_cases full : (r.len + 1) % p.chunk = 0
  · -- The chunk is full: it goes to the store.
    have hC : r.len % p.chunk + 1 = p.chunk ∧ (r.len + 1) / p.chunk * p.chunk = r.len / p.chunk * p.chunk + p.chunk := by
      have h1 := Nat.div_add_mod' (r.len + 1) p.chunk
      rw [full] at h1
      have h2 : (r.len + 1) % p.chunk = (r.len % p.chunk + 1) % p.chunk := (Nat.mod_add_mod _ _ _).symm
      by_cases e : r.len % p.chunk + 1 = p.chunk
      · exact ⟨e, by omega⟩
      · rw [h2, Nat.mod_eq_of_lt (by omega)] at full; omega
    rw [hC.1] at op
    rw [ite_eq_left full]
    obtain ⟨ix, hix, s2, e2, hv2⟩ := flush_spec hS (fun t' => cut N.width N.vwidth p.chunk p.block (r.len + 1 - p.chunk)
      (tagNext st.tag t) (r.layers N p t N.layers).2.1[p.source t']! (r.layers N p t N.layers).2.2[p.source t']!)
      h.boxed hv1 p.streams (Nat.le_refl _)
    obtain ⟨s3, e3, hv3⟩ := hS.commit s2 _ hv2
    refine ⟨{ index := ix, keys := Array.replicate N.layers .empty, values := Array.replicate N.layers .empty,
              len := r.len + 1, tag := tagNext st.tag t, last }, s3, _, ?_, ?_, hv3⟩
    · rw [run_bind e2, run_bind e3]; rfl
    · simp only [Ref.step, full, ite_true]
      refine ⟨hix, rfl, rfl, rfl, fun t' ht' => ?_, by rw [full]; exact open_empty N⟩
      obtain ⟨hk, hv', hrows⟩ := h.hist t' ht'
      obtain ⟨o1, o2⟩ := op.rows _ (ok.source t' ht')
      obtain ⟨g1, g2⟩ := gather_cut (start := r.len + 1 - p.chunk) (tag := tagNext st.tag t) ok.block o1 o2
      simp only [ht', ite_true, gather_append, rowsIn_append, rowsIn_cut ok.block, hk, hv', hrows, g1, g2, hC.2,
        and_self]
  · have hC : (r.len + 1) % p.chunk = r.len % p.chunk + 1 ∧ (r.len + 1) / p.chunk = r.len / p.chunk := by
      have h1 := Nat.div_add_mod' (r.len + 1) p.chunk
      have h2 : (r.len + 1) % p.chunk = (r.len % p.chunk + 1) % p.chunk := (Nat.mod_add_mod _ _ _).symm
      by_cases e : r.len % p.chunk + 1 = p.chunk
      · rw [h2, e, Nat.mod_self] at full; exact absurd rfl full
      · have h3 : (r.len % p.chunk + 1) % p.chunk = r.len % p.chunk + 1 := Nat.mod_eq_of_lt (by omega)
        rw [h3] at h2
        exact ⟨h2, Nat.eq_of_mul_eq_mul_right ok.chunk (by omega)⟩
    rw [ite_eq_right full]
    refine ⟨_, s1, K, rfl, ?_, hv1⟩
    simp only [Ref.step, full, ite_false]
    refine ⟨h.boxed, rfl, rfl, rfl, fun t' ht' => ?_, by rw [hC.1]; exact op⟩
    rw [hC.2]; exact h.hist t' ht'

/-- One token of a prompt. -/
def Ref.feed (N : Net) (p : Policy) (a : Ref × Array FloatArray) (t : Nat) : Ref × Array FloatArray :=
  ((a.1.step N p t).2, a.2.push (a.1.step N p t).1)

/-- A prompt with every block loaded: the logits are those of `Ref`. -/
theorem all_prefill (hS : Lawful S Holds) (hN : N.Sized) (ok : p.Ok N.layers) {s : σ} (hv : Holds s fun _ => []) (ids : Array Nat) :
    ∃ a s', N.prefill p S Choice.all.picker ids s = pure (a, s') ∧
      a.1 = (ids.toList.foldl (Ref.feed N p) (.empty N, #[])).2 := by
  have go : ∀ (l : List Nat) (out : Array FloatArray) (st : State) (r : Ref) (K : Contents FloatArray) (s : σ),
      Mirrors N p K st r → Holds s K →
      ∃ a s', (l.foldlM (fun (r : Array FloatArray × State) t => do
          let (l, st) ← N.step p S Choice.all.picker r.2 t; return (r.1.push l, st)) (out, st) : StateT σ m _) s =
          pure (a, s') ∧ a.1 = (l.foldl (Ref.feed N p) (r, out)).2 := by
    intro l
    induction l with
    | nil => intro out st r K s _ _; exact ⟨_, s, rfl, rfl⟩
    | cons t l ih =>
      intro out st r K s h hK
      obtain ⟨st', s1, K1, e, h1, hK1⟩ := all_step hS hN ok h hK t
      obtain ⟨a, s2, e', h2⟩ := ih (out.push (r.step N p t).1) st' _ K1 s1 h1 hK1
      refine ⟨a, s2, ?_, h2⟩
      rw [List.foldlM_cons]
      rw [run_bind (a := (out.push (r.step N p t).1, st')) (s' := s1) (by rw [run_bind e]; rfl)]
      exact e'
  refine go ids.toList #[] _ _ _ s ⟨empty_boxed, rfl, rfl, rfl, fun t _ => ?_, ?_⟩ hv
  · exact ⟨rfl, rfl, by simp [rowsIn, Ref.empty]⟩
  · rw [show (Ref.empty N).len % p.chunk = 0 from Nat.zero_mod _]; exact open_empty N

end

/-! ## In memory -/

theorem size_rotate (tbl : FloatArray × FloatArray) (sg : Float) (r n h d : Nat) (x : FloatArray) :
    (rotate tbl sg r n h d x).data.size = r * (h * d) := size_tab _ _ _

section Policies
variable {c : Config} {ps : Params} {C B ahead : Nat}

theorem plain_sized (c : Config) (ps : Params) : (plain c ps).Sized := fun _ _ _ =>
  ⟨(size_rotate _ _ _ _ _ _ _).trans (Nat.one_mul _), (size_matNT _ _ _ _ _).trans (Nat.one_mul _)⟩

theorem lastKV_ok (hC : 0 < C) (hB : 0 < B) (hL : 0 < c.nLayers) : (Policy.lastKV c C B ahead).Ok c.nLayers :=
  ⟨hC, hB, fun _ _ => Nat.zero_lt_one, fun _ _ => by simp only [Policy.lastKV]; omega⟩

theorem each_ok {L : Nat} (hC : 0 < C) (hB : 0 < B) : (Policy.each L C B ahead).Ok L := ⟨hC, hB, fun _ h => h, fun _ h => h⟩

/-- `Ref` with LastKV's policy is `LastKV.Cache`. -/
theorem ref_lastKV (ids : Array Nat) :
    (ids.toList.foldl (Ref.feed (plain c ps) (.lastKV c C B ahead)) (.empty (plain c ps), #[])).2 = (LMProof.LastKV.prefill c C ps ids).1 := by
  rw [LMProof.LastKVExact.prefill_eq, Prod.fst_swap]
  have go : ∀ (l : List Nat) (r : Ref) (k : LMProof.LastKV.Cache) (out : Array FloatArray),
      r.hist 0 = (k.histK, k.histV) → r.keys = k.keys → r.values = k.values → r.len = k.len →
      (l.foldl (Ref.feed (plain c ps) (.lastKV c C B ahead)) (r, out)).2 = (l.foldl (feedL c C ps) (k, out)).2 := by
    intro l
    induction l with
    | nil => intros; rfl
    | cons t l ih =>
      intro r k out hh hk hv hl
      have e := LMProof.LastKVExact.step_eq c C ps k t
      have el : r.layers (plain c ps) (.lastKV c C B ahead) t c.nLayers = (List.range c.nLayers).foldl (turnL c ps k.len k.histK k.histV)
          (embedRows c.dModel #[t] (W c ps .embed), k.keys, k.values) := by
        simp only [Ref.layers, Policy.lastKV, hh, hk, hv, hl]; rfl
      simp only [List.foldl_cons, Ref.feed, feedL]
      rw [e]
      simp only [Ref.step, show (plain c ps).layers = c.nLayers from rfl, el, hl]
      by_cases full : (k.len + 1) % C = 0
      · simp only [full, beq_self_eq_true, ite_true, show (Policy.lastKV c C B ahead).chunk = C from rfl]
        exact ih _ _ _ (by simp [hh, Policy.lastKV]) rfl rfl rfl
      · have full' : ((k.len + 1) % C == 0) = false := by simpa using full
        simp only [full, full', Bool.false_eq_true, ite_false, show (Policy.lastKV c C B ahead).chunk = C from rfl]
        exact ih _ _ _ hh rfl rfl rfl
  exact go _ _ _ _ rfl rfl rfl rfl

/-! ### The ordinary cache of any net -/

/-- Every layer's rows, in memory. -/
structure Net.Cache where
  keys : Array FloatArray
  values : Array FloatArray
  len : Nat

def Net.Cache.empty (N : Net) : Net.Cache :=
  { keys := Array.replicate N.layers .empty, values := Array.replicate N.layers .empty, len := 0 }

/-- One token with every layer's rows in memory. -/
def Net.Cache.step (N : Net) (k : Net.Cache) (t : Nat) : FloatArray × Net.Cache :=
  let s := (List.range N.layers).foldl (N.turn k.len .empty .empty) (N.start t, k.keys, k.values)
  (N.logits s.1, { keys := s.2.1, values := s.2.2, len := k.len + 1 })

def Net.Cache.feed (N : Net) (a : Net.Cache × Array FloatArray) (t : Nat) : Net.Cache × Array FloatArray :=
  ((a.1.step N t).2, a.2.push (a.1.step N t).1)

/-- A prompt with every layer's rows in memory: the logits after each token. -/
def Net.inMemory (N : Net) (ids : Array Nat) : Array FloatArray :=
  (ids.toList.foldl (Net.Cache.feed N) (.empty N, #[])).2

/-- The stored rows, then the open ones, are the ordinary cache's rows. -/
def Joined (L : Nat) (hist : Nat → FloatArray × FloatArray) (keys values keys' values' : Array FloatArray) : Prop :=
  keys.size = L ∧ values.size = L ∧ keys'.size = L ∧ values'.size = L ∧
    ∀ i < L, appendRow (hist i).1 keys[i]! = keys'[i]! ∧ appendRow (hist i).2 values[i]! = values'[i]!

variable {N : Net}

theorem joined_turn {hist : Nat → FloatArray × FloatArray} {n pos : Nat} (hn : n < N.layers)
    {s s' : FloatArray × Array FloatArray × Array FloatArray} (hx : s.1 = s'.1)
    (hj : Joined N.layers hist s.2.1 s.2.2 s'.2.1 s'.2.2) :
    (N.turn pos (hist n).1 (hist n).2 s n).1 = (N.turn pos .empty .empty s' n).1 ∧
      Joined N.layers hist (N.turn pos (hist n).1 (hist n).2 s n).2.1 (N.turn pos (hist n).1 (hist n).2 s n).2.2
        (N.turn pos .empty .empty s' n).2.1 (N.turn pos .empty .empty s' n).2.2 := by
  obtain ⟨x, K, V⟩ := s
  obtain ⟨x', K', V'⟩ := s'
  obtain rfl : x = x' := hx
  obtain ⟨h2, h3, h4, h5, h6⟩ := hj
  dsimp only at h2 h3 h4 h5 h6
  obtain ⟨jk, jv⟩ := h6 n hn
  have ek : ∀ X, appendRow (hist n).1 (appendRow K[n]! X) = appendRow K'[n]! X := fun X => by
    rw [← jk, appendRow_assoc]
  have ev : ∀ X, appendRow (hist n).2 (appendRow V[n]! X) = appendRow V'[n]! X := fun X => by
    rw [← jv, appendRow_assoc]
  unfold Net.turn
  dsimp only
  rw [ek, ev, empty_append, empty_append]
  refine ⟨rfl, by simp [h2], by simp [h3], by simp [h4], by simp [h5], fun i hi => ?_⟩
  rw [get_set _ _ _ _ (by omega), get_set _ _ _ _ (by omega), get_set _ _ _ _ (by omega), get_set _ _ _ _ (by omega)]
  by_cases e : n = i
  · subst e
    rw [ite_eq_left rfl, ite_eq_left rfl, ite_eq_left rfl, ite_eq_left rfl]
    exact ⟨ek _, ev _⟩
  · rw [ite_eq_right e, ite_eq_right e, ite_eq_right e, ite_eq_right e]; exact h6 i hi

theorem joined_layers {r : Ref} {k : Net.Cache} (hj : Joined N.layers r.hist r.keys r.values k.keys k.values)
    (hl : r.len = k.len) (t : Nat) : ∀ n ≤ N.layers,
      (r.layers N (.each N.layers C B ahead) t n).1 =
        ((List.range n).foldl (N.turn k.len .empty .empty) (N.start t, k.keys, k.values)).1 ∧
      Joined N.layers r.hist (r.layers N (.each N.layers C B ahead) t n).2.1 (r.layers N (.each N.layers C B ahead) t n).2.2
        ((List.range n).foldl (N.turn k.len .empty .empty) (N.start t, k.keys, k.values)).2.1
        ((List.range n).foldl (N.turn k.len .empty .empty) (N.start t, k.keys, k.values)).2.2 := by
  intro n
  induction n with
  | zero =>
    intro _
    simp only [Ref.layers, List.range_zero, List.foldl_nil]
    exact ⟨trivial, hj⟩
  | succ n ih =>
    intro hn
    have ⟨h1, h2⟩ := ih (by omega)
    have e : r.layers N (.each N.layers C B ahead) t (n + 1) =
        N.turn k.len (r.hist n).1 (r.hist n).2 (r.layers N (.each N.layers C B ahead) t n) n := by
      rw [← hl]; simp [Ref.layers, List.range_succ, Policy.each]
    rw [e, List.range_succ, List.foldl_append, List.foldl_cons, List.foldl_nil]
    exact joined_turn (by omega) h1 h2

/-- `Ref` with a stream per layer is the ordinary cache, wherever the chunks end. -/
theorem ref_each (ids : Array Nat) :
    (ids.toList.foldl (Ref.feed N (.each N.layers C B ahead)) (.empty N, #[])).2 = N.inMemory ids := by
  have go : ∀ (l : List Nat) (r : Ref) (k : Net.Cache) (out : Array FloatArray),
      Joined N.layers r.hist r.keys r.values k.keys k.values → r.len = k.len →
      (l.foldl (Ref.feed N (.each N.layers C B ahead)) (r, out)).2 = (l.foldl (Net.Cache.feed N) (k, out)).2 := by
    intro l
    induction l with
    | nil => intros; rfl
    | cons t l ih =>
      intro r k out hj hl
      obtain ⟨hx, j⟩ := joined_layers (C := C) (B := B) (ahead := ahead) hj hl t N.layers (Nat.le_refl _)
      simp only [List.foldl_cons, Ref.feed, Net.Cache.feed]
      simp only [Ref.step, Net.Cache.step, hx]
      split
      · refine ih _ _ _ ?_ (by simp [hl])
        obtain ⟨j1, j2, j3, j4, j5⟩ := j
        refine ⟨by simp, by simp, j3, j4, fun i hi => ?_⟩
        have hr : (Array.replicate N.layers FloatArray.empty)[i]! = .empty := by
          rw [getElem!_pos _ _ (by simpa using hi), Array.getElem_replicate]
        simp only [hr, append_empty]
        exact j5 i hi
      · exact ih _ _ _ j (by simp [hl])
  refine go _ _ _ _ ⟨by simp [Ref.empty], by simp [Ref.empty], by simp [Net.Cache.empty],
    by simp [Net.Cache.empty], fun i _ => ?_⟩ rfl
  simp only [Ref.empty, Net.Cache.empty, empty_append, and_self]

/-- For the plain decoder that cache is `Decode.Cache`. -/
theorem plain_inMemory (ids : Array Nat) : (plain c ps).inMemory ids = (LMProof.Decode.prefill c ps ids).1 := by
  have e : (LMProof.Decode.prefill c ps ids).1 =
      (ids.toList.foldl (LMProof.CacheExact.feed c ps) (LMProof.Decode.Cache.empty c, #[])).2 := by
    unfold LMProof.Decode.prefill
    simp only [← Array.forIn_toList]; loops
    rfl
  rw [e]
  have ht : ∀ pos, (plain c ps).turn pos .empty .empty = turn c ps pos := by
    intro pos; funext s i
    unfold Net.turn
    simp only [empty_append]
    rfl
  have go : ∀ (l : List Nat) (k : Net.Cache) (k' : LMProof.Decode.Cache) (out : Array FloatArray),
      k.keys = k'.keys → k.values = k'.values → k.len = k'.len →
      (l.foldl (Net.Cache.feed (plain c ps)) (k, out)).2 = (l.foldl (LMProof.CacheExact.feed c ps) (k', out)).2 := by
    intro l
    induction l with
    | nil => intros; rfl
    | cons t l ih =>
      intro k k' out h1 h2 h3
      have e := LMProof.CacheExact.step_eq c ps k' t
      simp only [List.foldl_cons, Net.Cache.feed, LMProof.CacheExact.feed]
      rw [e]
      simp only [Net.Cache.step, ht, h1, h2, h3]
      exact ih _ _ _ rfl rfl rfl
  exact go _ _ _ _ rfl rfl rfl

end Policies

/-! ## The results -/

section Results
variable {σ : Type} {m : Type → Type} [Monad m] [LawfulMonad m]
variable {c : Config} {S : Store FloatArray σ m} {Holds : σ → Contents FloatArray → Prop} {ps : Params} {C B ahead : Nat}

/-- **Loading every block is the ordinary cache in memory, bit for bit**, for any decoder
whose rows have the widths it says. -/
theorem Net.prefill_all {N : Net} (hS : Lawful S Holds) (hN : N.Sized) (hC : 0 < C) (hB : 0 < B) {s : σ}
    (hv : Holds s fun _ => []) (ids : Array Nat) :
    ∃ a s', N.prefill (.each N.layers C B ahead) S Choice.all.picker ids s = pure (a, s') ∧ a.1 = N.inMemory ids := by
  obtain ⟨a, s', e, h⟩ := all_prefill hS hN (each_ok hC hB) hv ids
  exact ⟨a, s', e, h.trans (ref_each ids)⟩

/-- **Loading every block is LastKV in memory, bit for bit**, for any lawful store
that starts empty, any weights, tokens, chunk and block size. -/
theorem prefill_lastKV (hS : Lawful S Holds) (hC : 0 < C) (hB : 0 < B) (hL : 0 < c.nLayers) {s : σ}
    (hv : Holds s fun _ => []) (ids : Array Nat) :
    ∃ a s', prefill c (.lastKV c C B ahead) S Choice.all.picker ps ids s = pure (a, s') ∧
      a.1 = (LMProof.LastKV.prefill c C ps ids).1 := by
  obtain ⟨a, s', e, h⟩ := all_prefill hS (plain_sized c ps) (lastKV_ok hC hB hL) hv ids
  exact ⟨a, s', e, h.trans (ref_lastKV ids)⟩

/-- **Loading every block is the ordinary KV cache in memory, bit for bit.** -/
theorem prefill_perLayer (hS : Lawful S Holds) (hC : 0 < C) (hB : 0 < B) {s : σ}
    (hv : Holds s fun _ => []) (ids : Array Nat) :
    ∃ a s', prefill c (.perLayer c C B ahead) S Choice.all.picker ps ids s = pure (a, s') ∧
      a.1 = (LMProof.Decode.prefill c ps ids).1 := by
  obtain ⟨a, s', e, h⟩ := Net.prefill_all (N := plain c ps) (ahead := ahead) hS (plain_sized c ps) hC hB hv ids
  exact ⟨a, s', e, h.trans (plain_inMemory ids)⟩

/-- So its logits are the chunked forward pass's. -/
theorem prefill_lastKV_logits (hS : Lawful S Holds) (hC : 0 < C) (hB : 0 < B) (hL : 0 < c.nLayers)
    (hdvd : c.nHeads % c.nKv = 0) (hps : Complete c ps) {s : σ} (hv : Holds s fun _ => []) (ids : Array Nat) :
    ∃ a s', prefill c (.lastKV c C B ahead) S Choice.all.picker ps ids s = pure (a, s') ∧
      a.1 = (Array.range ids.size).map fun r => rowOf c.vocab r (LMProof.LastKV.logits c C ps 1 ids.size ids) := by
  obtain ⟨a, s', e, h⟩ := prefill_lastKV (ps := ps) hS hC hB hL hv ids
  exact ⟨a, s', e, h.trans (LMProof.LastKVExact.prefill_logits hC hL hdvd hps ids)⟩

/-- And the ordinary decoder's are the forward pass's. -/
theorem prefill_perLayer_logits (hS : Lawful S Holds) (hC : 0 < C) (hB : 0 < B)
    (hdvd : c.nHeads % c.nKv = 0) (hps : Complete c ps) {s : σ} (hv : Holds s fun _ => []) (ids : Array Nat) :
    ∃ a s', prefill c (.perLayer c C B ahead) S Choice.all.picker ps ids s = pure (a, s') ∧
      a.1 = (Array.range ids.size).map fun r => rowOf c.vocab r (logits c ps 1 ids.size ids) := by
  obtain ⟨a, s', e, h⟩ := prefill_perLayer (ps := ps) hS hC hB hv ids
  exact ⟨a, s', e, h.trans (LMProof.CacheExact.prefill_logits hdvd hps ids)⟩

end Results

end LMProofKv
