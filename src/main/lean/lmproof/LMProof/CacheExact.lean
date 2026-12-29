import LMProof.Decode

/-!
# The KV cache is exact

`Decode.Cache.step` runs one token against the cached keys and values;
`Model.logits` recomputes the whole sequence, on the tape. `prefill_logits` says
that they give the same logits **bit for bit**, for any weights, any tokens and
any sizes with whole groups of heads.

No law of `Float` is used, and there is none to use: core Lean's `Float` is
opaque. The two programs do the same operations on the same numbers in the
same order, and that is what is proved, about the code that runs:

* **Rows** (`matNT_row`, `rmsnorm_row`, `embed_row`, `rotate_row`,
  `attention_row`): what a kernel writes in row `r` of a whole sequence is what
  it writes when it runs on that row alone. For attention, row `r` reads the
  first `r + 1` keys and values and nothing after them.
* **The cache** (`turns`, `step_exact`): after `r` tokens it holds the first `r`
  rows of the keys and values that every layer computes for the whole sequence.
* **The tape** (`gives_forward`, `logits_eq`): recording the operations for the
  gradients does not change their values.

`LMProof.EvalExact` concludes from this that the evals' shortcut is exact. What
is not covered: that the compiled code computes what these definitions say
(Lean's compiler, the C compiler, and `FloatArray`'s native loops), and that the
decoder is the one PyTorch runs, which `lmproof-smol` tests.

Core Lean only.
-/

namespace LMProof.CacheExact

open LMProof.Model LMProof.Decode
open ProofFormer (Buffer)
open ProofFormer.Buffer (tabulate ofFn sumTo at! addAt)

/-! ## Loops -/

/-- `for i in [0:n]` as a fold. -/
macro "loops" : tactic => `(tactic|
  simp only [Std.Legacy.Range.forIn_eq_forIn_range', Std.Legacy.Range.size,
    List.forIn_pure_yield_eq_foldl, pure_bind, Id.run_pure, Nat.sub_zero, Nat.add_sub_cancel,
    Nat.div_one, Id.run_bind, bind_pure, ← List.range_eq_range'])

theorem get!_eq (a : FloatArray) (i : Nat) : a[i]! = a.data[i]! := by
  by_cases h : i < a.size
  · rw [getElem!_pos a i h, getElem!_pos a.data i h]; rfl
  · rw [getElem!_neg a i h, getElem!_neg a.data i h]

theorem get!_set! (a : FloatArray) (i j : Nat) (v : Float) (h : j < a.data.size) :
    (a.set! i v)[j]! = if i = j then v else a[j]! := by
  rw [get!_eq, get!_eq]
  show (a.data.set! i v)[j]! = _
  rw [Array.set!_eq_setIfInBounds, getElem!_pos (a.data.setIfInBounds i v) j (by simpa using h),
    Array.getElem_setIfInBounds (by simpa using h), getElem!_pos a.data j h]

theorem size_set! (a : FloatArray) (i : Nat) (v : Float) : (a.set! i v).data.size = a.data.size := by
  show (a.data.set! i v).size = _; simp

theorem ext' {a b : FloatArray} (hs : a.data.size = b.data.size)
    (h : ∀ i < a.data.size, a[i]! = b[i]!) : a = b := by
  cases a with | mk a => cases b with | mk b =>
  congr 1
  refine Array.ext hs fun i h1 h2 => ?_
  have := h i h1
  rwa [get!_eq, get!_eq, getElem!_pos a i h1, getElem!_pos b i h2] at this

theorem foldl_congr {α β : Type} {l : List α} {f g : β → α → β} {b : β}
    (h : ∀ a ∈ l, ∀ b, f b a = g b a) : l.foldl f b = l.foldl g b := by
  induction l generalizing b with
  | nil => rfl
  | cons x l ih =>
    rw [List.foldl_cons, List.foldl_cons, h x (by simp)]
    exact ih fun a ha => h a (by simp [ha])

/-- The first component of a fold on pairs, if it does not read the second. -/
theorem foldl_fst {α β γ : Type} {l : List α} {f : β × γ → α → β × γ} {g : β → α → β} {b : β × γ}
    (h : ∀ p a, (f p a).1 = g p.1 a) : (l.foldl f b).1 = l.foldl g b.1 := by
  induction l generalizing b with
  | nil => rfl
  | cons x l ih => rw [List.foldl_cons, List.foldl_cons, ih, h]

theorem foldl_snd {α β γ : Type} {l : List α} {f : β × γ → α → β × γ} {g : γ → α → γ} {b : β × γ}
    (h : ∀ p a, (f p a).2 = g p.2 a) : (l.foldl f b).2 = l.foldl g b.2 := by
  induction l generalizing b with
  | nil => rfl
  | cons x l ih => rw [List.foldl_cons, List.foldl_cons, ih, h]

theorem forIn_congr {α β : Type} {l : List α} {b : β} {f g : α → β → Id (ForInStep β)}
    (h : ∀ a ∈ l, ∀ b, f a b = g a b) : forIn (m := Id) l b f = forIn l b g := by
  induction l generalizing b with
  | nil => rfl
  | cons x l ih =>
    rw [List.forIn_cons, List.forIn_cons, h x (by simp)]
    refine bind_congr fun r => ?_
    cases r with
    | done => rfl
    | yield b => exact ih fun a ha => h a (by simp [ha])

/-! ## Tables: what a double loop of pushes writes -/

/-- The kernels read their arrays through `Buffer.at!`. -/
theorem at_eq (a : FloatArray) (i : Nat) : at! a i = a[i]! := (get!_eq a i).symm

theorem push_foldl (g : Nat → Float) (l : List Nat) (a : FloatArray) :
    l.foldl (fun b c => b.push (g c)) a = ⟨a.data ++ (l.map g).toArray⟩ := by
  induction l generalizing a with
  | nil => simp
  | cons x l ih =>
    rw [List.foldl_cons, ih]
    congr 1
    show a.data.push (g x) ++ _ = _
    simp

theorem size_tab (n o : Nat) (f : Nat → Nat → Float) : (tabulate n o f : FloatArray).data.size = n * o :=
  Buffer.size_tabulate (A := FloatArray) n o f

theorem idx_lt {n o r c : Nat} (hr : r < n) (hc : c < o) : r * o + c < n * o :=
  calc r * o + c < r * o + o := by omega
    _ = (r + 1) * o := by rw [Nat.succ_mul]
    _ ≤ n * o := Nat.mul_le_mul_right o hr

theorem get_tab (n o : Nat) (f : Nat → Nat → Float) {r c : Nat} (hr : r < n) (hc : c < o) :
    (tabulate n o f : FloatArray)[r * o + c]! = f r c :=
  (at_eq _ _).symm.trans (Buffer.at_tabulate (A := FloatArray) f hr hc)

/-- A table of one row. -/
theorem get_one (o : Nat) (f : Nat → Nat → Float) {c : Nat} (hc : c < o) :
    (tabulate 1 o f : FloatArray)[c]! = f 0 c := by
  simpa only [Nat.zero_mul, Nat.zero_add] using get_tab 1 o f Nat.zero_lt_one hc

theorem get_fn (n : Nat) (f : Nat → Float) {i : Nat} (h : i < n) : (ofFn n f : FloatArray)[i]! = f i :=
  (at_eq _ _).symm.trans (Buffer.at_ofFn (A := FloatArray) n f h)

theorem sumTo_congr {n : Nat} {f g : Nat → Float} (h : ∀ i < n, f i = g i) : sumTo n f = sumTo n g := by
  induction n with
  | zero => simp
  | succ n ih => rw [Buffer.sumTo_succ, Buffer.sumTo_succ, h n (by omega), ih fun i hi => h i (by omega)]

/-- Every index of an `n × w` array is that of an entry in a row. -/
theorem split_idx {n w i : Nat} (h : i < n * w) : i / w < n ∧ i % w < w ∧ i / w * w + i % w = i := by
  have hw : 0 < w := by rcases Nat.eq_zero_or_pos w with h0 | h0 <;> simp_all
  exact ⟨(Nat.div_lt_iff_lt_mul hw).2 h, Nat.mod_lt _ hw, Nat.div_add_mod' i w⟩

/-! ## A row of the whole against a row on its own

`Row w r X y`: row `r` of `X`, `w` wide, is `y`. -/

def Row (w r : Nat) (X y : FloatArray) : Prop := ∀ c < w, X[r * w + c]! = y[c]!

theorem matNT_row {n o i r : Nat} {X x w : FloatArray} (hr : r < n) (h : Row i r X x) :
    Row o r (matNT n o i X w) (matNT 1 o i x w) := by
  intro c hc
  unfold matNT
  rw [get_tab n o _ hr hc, get_one o _ hc]
  refine sumTo_congr fun l hl => ?_
  rw [at_eq, at_eq x, h l hl, Nat.zero_mul, Nat.zero_add]

theorem rmsnorm_get (eps : Float) (n d : Nat) (X W : FloatArray) {r c : Nat} (hr : r < n) (hc : c < d) :
    (rmsnormRows eps n d X W).1[r * d + c]! =
      X[r * d + c]! * (1 / Float.sqrt (sumTo d (fun c => X[r * d + c]! * X[r * d + c]!) / d.toFloat + eps)) *
        W[c]! := by
  unfold rmsnormRows
  rw [get_tab n d _ hr hc]
  simp only [at_eq]
  rw [get_fn _ _ hr]
  rfl

theorem rmsnorm_row {eps : Float} {n d r : Nat} {X x W : FloatArray} (hr : r < n) (h : Row d r X x) :
    Row d r (rmsnormRows eps n d X W).1 (rmsnormRows eps 1 d x W).1 := by
  intro c hc
  have := rmsnorm_get eps 1 d x W Nat.zero_lt_one hc
  simp only [Nat.zero_mul, Nat.zero_add] at this
  rw [rmsnorm_get eps n d X W hr hc, this, h c hc, sumTo_congr fun l hl => by rw [h l hl]]

theorem embed_row {d r : Nat} {ids : Array Nat} {E : FloatArray} (hr : r < ids.size) :
    Row d r (embedRows d ids E) (embedRows d #[ids[r]!] E) := by
  intro c hc
  unfold embedRows
  rw [get_tab _ d _ hr hc]
  exact (get_one d (fun r' c => at! E ((#[ids[r]!] : Array Nat)[r']! * d + c)) hc).symm

theorem size_matNT (n o i : Nat) (x w : FloatArray) : (matNT n o i x w).data.size = n * o :=
  size_tab _ _ _

theorem size_embed (d : Nat) (ids : Array Nat) (E : FloatArray) :
    (embedRows d ids E).data.size = ids.size * d := size_tab _ _ _

theorem addArr_get (a b : FloatArray) (i : Nat) (h : i < a.data.size) :
    (ProofFormer.AD.addArr a b)[i]! = ProofFormer.Flat.at! a i + ProofFormer.Flat.at! b i :=
  (get!_eq _ i).trans (ProofFormer.Buffer.at_zipWith (A := FloatArray) (· + ·) a b h)

theorem size_addArr (a b : FloatArray) : (ProofFormer.AD.addArr a b).data.size = a.data.size :=
  ProofFormer.Buffer.size_zipWith (A := FloatArray) (· + ·) a b

theorem swiglu_get (a b : FloatArray) (i : Nat) (h : i < a.data.size) :
    (swigluArr a b)[i]! = a[i]! * sigmoid a[i]! * b[i]! := by
  have := Buffer.at_zipWith (A := FloatArray) (fun g u => g * sigmoid g * u) a b h
  rwa [at_eq, at_eq a, at_eq b] at this

theorem size_swiglu (a b : FloatArray) : (swigluArr a b).data.size = a.data.size :=
  Buffer.size_zipWith (A := FloatArray) (fun g u => g * sigmoid g * u) a b

/-! ## Loops that write in place -/

/-- `y` is row `r` of `Y`, which has `n` rows of width `w`. -/
structure Is (n w r : Nat) (Y y : FloatArray) : Prop where
  whole : Y.data.size = n * w
  one : y.data.size = w
  row : Row w r Y y

theorem Is.set {n w r : Nat} {Y y : FloatArray} (h : Is n w r Y y) (hr : r < n) {k : Nat} (_ : k < w)
    (v : Float) : Is n w r (Y.set! (r * w + k) v) (y.set! k v) where
  whole := by rw [size_set!, h.whole]
  one := by rw [size_set!, h.one]
  row c hc := by
    rw [get!_set! _ _ _ _ (by rw [h.whole]; exact idx_lt hr hc), get!_set! _ _ _ _ (by rw [h.one]; exact hc),
      h.row c hc]
    by_cases hkc : k = c
    · simp [hkc]
    · rw [ite_eq_right_of_eq_false _ _ (by simp; omega), ite_eq_right_of_eq_false _ _ (by simp [hkc])]

/-- Entries of two different rows are different. -/
theorem idx_ne {w r r' k c : Nat} (h : r' ≠ r) (hk : k < w) (hc : c < w) : r' * w + k ≠ r * w + c := by
  intro e
  have h1 : (r' * w + k) / w = r' := by
    rw [Nat.mul_comm, Nat.mul_add_div (by omega), Nat.div_eq_of_lt hk]; rfl
  have h2 : (r * w + c) / w = r := by
    rw [Nat.mul_comm, Nat.mul_add_div (by omega), Nat.div_eq_of_lt hc]; rfl
  exact h (by rw [← h1, ← h2, e])

theorem Is.other {n w r r' : Nat} {Y y : FloatArray} (h : Is n w r Y y) (hr : r < n) (hne : r' ≠ r) {k : Nat}
    (hk : k < w) (v : Float) : Is n w r (Y.set! (r' * w + k) v) y where
  whole := by rw [size_set!, h.whole]
  one := h.one
  row c hc := by
    rw [get!_set! _ _ _ _ (by rw [h.whole]; exact idx_lt hr hc),
      ite_eq_right_of_eq_false _ _ (by simpa using idx_ne hne hk hc)]
    exact h.row c hc

theorem size_zeros (n : Nat) : (zeros n).data.size = n :=
  Buffer.size_zeros (A := FloatArray) n

theorem get_zeros (n i : Nat) (h : i < n) : (zeros n)[i]! = 0 := get_fn n _ h

theorem is_zeros {n w r : Nat} (hr : r < n) : Is n w r (zeros (n * w)) (zeros w) where
  whole := size_zeros _
  one := size_zeros _
  row c hc := by rw [get_zeros _ _ (idx_lt hr hc), get_zeros _ _ hc]

/-- A loop over the rows, where only the turn of row `r` touches it. -/
theorem foldl_row {S T : Type} (P : S → T → Prop) {g : S → Nat → S} {n r : Nat} {s : S} {y₀ y₁ : T}
    (hr : r < n) (h0 : P s y₀) (hne : ∀ r' < n, r' ≠ r → ∀ s y, P s y → P (g s r') y)
    (heq : ∀ s, P s y₀ → P (g s r) y₁) : P ((List.range n).foldl g s) y₁ := by
  have : ∀ m ≤ n, (m ≤ r → P ((List.range m).foldl g s) y₀) ∧ (r < m → P ((List.range m).foldl g s) y₁) := by
    intro m
    induction m with
    | zero => exact fun _ => ⟨fun _ => h0, fun h => by omega⟩
    | succ m ih =>
      intro hm
      have ⟨a, b⟩ := ih (by omega)
      rw [List.range_succ, List.foldl_append]
      refine ⟨fun h => hne m (by omega) (by omega) _ _ (a (by omega)), fun h => ?_⟩
      by_cases e : m = r
      · subst e; exact heq _ (a (by omega))
      · exact hne m (by omega) e _ _ (b (by omega))
  exact (this n (Nat.le_refl _)).2 hr

/-- An invariant of a loop. -/
theorem foldl_inv {α S : Type} (P : S → Prop) {l : List α} {g : S → α → S} {s : S} (h0 : P s)
    (h : ∀ a ∈ l, ∀ s, P s → P (g s a)) : P (l.foldl g s) := by
  induction l generalizing s with
  | nil => exact h0
  | cons x l ih => exact ih (h x (by simp) s h0) fun a ha => h a (by simp [ha])

theorem rotate_row {tbl tbl' : FloatArray × FloatArray} {sign : Float} {n heads hd r : Nat} {X x : FloatArray}
    (hr : r < n) (h1 : Row (hd / 2) r tbl.1 tbl'.1) (h2 : Row (hd / 2) r tbl.2 tbl'.2)
    (h : Row (heads * hd) r X x) :
    Is n (heads * hd) r (rotate tbl sign n n heads hd X) (rotate tbl' sign 1 1 heads hd x) := by
  refine ⟨size_tab _ _ _, (size_tab _ _ _).trans (Nat.one_mul _), fun k hk => ?_⟩
  unfold rotate
  rw [get_tab _ _ _ hr hk, get_one _ _ hk]
  have hd0 : 0 < hd := Nat.pos_of_ne_zero fun e => by subst e; simp at hk
  have hi := Nat.mod_lt k hd0
  -- the other entry of the pair is in the same head
  have hw : k - k % hd + hd ≤ heads * hd := by
    have h1 : k - k % hd = k / hd * hd := by have := Nat.div_add_mod' k hd; omega
    have h2 : k / hd < heads := (Nat.div_lt_iff_lt_mul hd0).2 hk
    rw [h1, ← Nat.succ_mul]; exact Nat.mul_le_mul_right hd h2
  have hk' := Nat.mod_le k hd
  simp only [at_eq, Nat.mod_eq_of_lt hr, Nat.zero_mod, Nat.zero_mul, Nat.zero_add]
  split
  · next hlt =>
    rw [h1 _ hlt, h2 _ hlt, h k hk, Nat.add_assoc, h (k + hd / 2) (by omega)]
  · split
    · next hge hlt =>
      rw [h1 _ (by omega), h2 _ (by omega), h k hk, Nat.add_sub_assoc (by omega), h (k - hd / 2) (by omega)]
    · rfl

theorem tables_eq (theta : Float) (p₀ n hd : Nat) :
    (ropeTablesFrom theta p₀ n hd).1 = (tabulate n (hd / 2) fun p i => Float.cos (ropeAngle theta hd (p₀ + p) i)) ∧
    (ropeTablesFrom theta p₀ n hd).2 = (tabulate n (hd / 2) fun p i => Float.sin (ropeAngle theta hd (p₀ + p) i)) := by
  unfold ropeTablesFrom; loops
  rw [Nat.add_sub_cancel_left, List.range'_eq_map_range, List.foldl_map]
  constructor
  · unfold tabulate; loops
    exact foldl_fst (g := fun (b : FloatArray) p => (List.range (hd / 2)).foldl (fun (b : FloatArray) i =>
      b.push (Float.cos (ropeAngle theta hd (p₀ + p) i))) b) fun p a =>
        foldl_fst (g := fun (b : FloatArray) i => b.push (Float.cos (ropeAngle theta hd (p₀ + a) i))) fun _ _ => rfl
  · unfold tabulate; loops
    exact foldl_snd (g := fun (b : FloatArray) p => (List.range (hd / 2)).foldl (fun (b : FloatArray) i =>
      b.push (Float.sin (ropeAngle theta hd (p₀ + p) i))) b) fun p a =>
        foldl_snd (g := fun (b : FloatArray) i => b.push (Float.sin (ropeAngle theta hd (p₀ + a) i))) fun _ _ => rfl

theorem tables_row {theta : Float} {n hd r : Nat} (hr : r < n) :
    Row (hd / 2) r (ropeTables theta n hd).1 (ropeTablesFrom theta r 1 hd).1 ∧
    Row (hd / 2) r (ropeTables theta n hd).2 (ropeTablesFrom theta r 1 hd).2 := by
  unfold ropeTables
  constructor <;> intro c hc
  · have := get_tab 1 (hd / 2) (fun p i => Float.cos (ropeAngle theta hd (r + p) i)) Nat.zero_lt_one hc
    rw [Nat.zero_mul, Nat.zero_add] at this
    rw [(tables_eq _ _ _ _).1, (tables_eq _ _ _ _).1, get_tab _ _ _ hr hc, this, Nat.zero_add, Nat.add_zero]
  · have := get_tab 1 (hd / 2) (fun p i => Float.sin (ropeAngle theta hd (r + p) i)) Nat.zero_lt_one hc
    rw [Nat.zero_mul, Nat.zero_add] at this
    rw [(tables_eq _ _ _ _).2, (tables_eq _ _ _ _).2, get_tab _ _ _ hr hc, this, Nat.zero_add, Nat.add_zero]

/-! ## Attention -/

theorem bind_congr₂ {α β : Type} {x x' : Id α} {f f' : α → Id β} (h : x = x') (hf : ∀ a, f a = f' a) :
    (x >>= f) = (x' >>= f') := by subst h; exact bind_congr hf

theorem maxTo_congr {n : Nat} {f g : Nat → Float} (h : ∀ i < n, f i = g i) : maxTo n f = maxTo n g := by
  unfold maxTo
  simp only [Std.Legacy.Range.forIn_eq_forIn_range', Std.Legacy.Range.size, Nat.sub_zero, Nat.add_sub_cancel,
    Nat.div_one, ← List.range_eq_range']
  exact bind_congr₂ (forIn_congr fun i hi b => by rw [h i (List.mem_range.1 hi)]) fun _ => rfl

theorem ofFn_congr {n : Nat} {f g : Nat → Float} (h : ∀ i < n, f i = g i) :
    (ofFn n f : FloatArray) = ofFn n g :=
  ext' ((Buffer.size_ofFn (A := FloatArray) n f).trans (Buffer.size_ofFn (A := FloatArray) n g).symm)
    fun i hi => by
      have hi : i < n := (Buffer.size_ofFn (A := FloatArray) n f) ▸ hi
      rw [get_fn n f hi, get_fn n g hi, h i hi]

/-- The weights read the query and the `len` key rows, and nothing else. How many
zeros follow them does not change them. -/
theorem attnWeights_congr {Q Q' K K' : FloatArray} {qi qi' kw ko len n n' hd : Nat} {scale : Float}
    (hn : len ≤ n) (hn' : len ≤ n') (hq : ∀ l < hd, Q[qi + l]! = Q'[qi' + l]!)
    (hk : ∀ j < len, ∀ l < hd, K[j * kw + ko + l]! = K'[j * kw + ko + l]!) :
    ∀ j < len, (attnWeights Q qi K 0 kw ko len n hd scale)[j]! =
      (attnWeights Q' qi' K' 0 kw ko len n' hd scale)[j]! := by
  intro j hj
  unfold attnWeights
  rw [get_fn _ _ (Nat.lt_of_lt_of_le hj hn), get_fn _ _ (Nat.lt_of_lt_of_le hj hn')]
  have : ∀ j < len, (sumTo hd fun l => at! Q (qi + l) * at! K ((0 + j) * kw + ko + l)) * scale =
      (sumTo hd fun l => at! Q' (qi' + l) * at! K' ((0 + j) * kw + ko + l)) * scale := fun j hj => by
    congr 1
    exact sumTo_congr fun l hl => by simp only [at_eq, Nat.zero_add]; rw [hq l hl, hk j hj l hl]
  simp only [ofFn_congr this]

/-- The output reads the `len` weights and value rows, and nothing else. -/
theorem attnMix_congr {P P' V V' : FloatArray} {base base' kw ko len hd : Nat}
    (hp : ∀ j < len, P[base + j]! = P'[base' + j]!)
    (hv : ∀ j < len, ∀ l < hd, V[j * kw + ko + l]! = V'[j * kw + ko + l]!) :
    attnMix P base V 0 kw ko len hd = attnMix P' base' V' 0 kw ko len hd := by
  unfold attnMix; loops
  refine foldl_congr fun j hj b => ?_
  have hj := List.mem_range.1 hj
  refine foldl_congr fun l hl b => ?_
  simp only [at_eq, Nat.zero_add]
  rw [hp j hj, hv j hj l (List.mem_range.1 hl)]

theorem size_attnMix (P : FloatArray) (base : Nat) (V : FloatArray) (row₀ kw ko len hd : Nat) :
    (attnMix P base V row₀ kw ko len hd).data.size = hd := by
  unfold attnMix; loops
  refine foldl_inv (fun a : FloatArray => a.data.size = hd) (size_zeros hd) fun j _ a ha => ?_
  exact foldl_inv (fun a : FloatArray => a.data.size = hd) ha fun l _ a ha =>
    (Buffer.size_addAt (A := FloatArray) a l _).trans ha

/-- Row `r` of the output of `heads` heads, one block of `hd` entries each. -/
theorem attendRow_get {nh nkv hd len : Nat} (q K V : FloatArray) {h l : Nat} (hh : h < nh) (hl : l < hd) :
    (attendRow nh nkv hd len q K V)[h * hd + l]! =
      (attendHead q (h * hd) K V 0 (nkv * hd) (h / (nh / nkv) * hd) len hd (1 / Float.sqrt hd.toFloat))[l]! := by
  unfold attendRow; loops
  refine (foldl_row (r := h) (fun (S : FloatArray) (y : Float) => S.data.size = nh * hd ∧ S[h * hd + l]! = y)
    (y₀ := 0) hh ⟨size_zeros _, get_zeros _ _ (idx_lt hh hl)⟩ ?_ ?_).2
  · intro h' _ hne S y hS
    refine foldl_inv (fun S : FloatArray => S.data.size = nh * hd ∧ S[h * hd + l]! = y) hS fun l' hl' S hS => ?_
    refine ⟨by rw [size_set!, hS.1], ?_⟩
    rw [get!_set! _ _ _ _ (by rw [hS.1]; exact idx_lt hh hl),
      ite_eq_right_of_eq_false _ _ (by simpa using idx_ne hne (List.mem_range.1 hl') hl)]
    exact hS.2
  · intro S hS
    refine foldl_row (r := l) (fun (S : FloatArray) (y : Float) => S.data.size = nh * hd ∧ S[h * hd + l]! = y)
      hl hS ?_ ?_
    · intro l' _ hne S y hS
      refine ⟨by rw [size_set!, hS.1], ?_⟩
      rw [get!_set! _ _ _ _ (by rw [hS.1]; exact idx_lt hh hl),
        ite_eq_right_of_eq_false _ _ (by simp; omega)]
      exact hS.2
    · intro S hS
      refine ⟨by rw [size_set!, hS.1], ?_⟩
      rw [get!_set! _ _ _ _ (by rw [hS.1]; exact idx_lt hh hl), ite_eq_left_of_eq_true _ _ (by simp)]

theorem size_attendRow (nh nkv hd len : Nat) (q K V : FloatArray) :
    (attendRow nh nkv hd len q K V).data.size = nh * hd := by
  unfold attendRow; loops
  refine foldl_inv (fun a : FloatArray => a.data.size = nh * hd) (size_zeros _) fun h _ a ha => ?_
  exact foldl_inv (fun a : FloatArray => a.data.size = nh * hd) ha fun l _ a ha => (size_set! _ _ _).trans ha

theorem div_flat {r m c : Nat} (hc : c < m) : (r * m + c) / m = r := by
  rw [Nat.mul_comm, Nat.mul_add_div (by omega), Nat.div_eq_of_lt hc]; rfl

theorem mod_flat {r m c : Nat} (hc : c < m) : (r * m + c) % m = c := by
  rw [Nat.mul_comm, Nat.mul_add_mod, Nat.mod_eq_of_lt hc]

theorem attention_row {n nh nkv hd r : Nat} {Q K V q k v : FloatArray} (hr : r < n) (hdvd : nh % nkv = 0)
    (hq : Row (nh * hd) r Q q)
    (hk : ∀ i < (r + 1) * (nkv * hd), K[i]! = k[i]!) (hv : ∀ i < (r + 1) * (nkv * hd), V[i]! = v[i]!) :
    Is n (nh * hd) r (attentionRows 1 n nh nkv hd Q K V).1 (attendRow nh nkv hd (r + 1) q k v) := by
  refine ⟨?_, size_attendRow _ _ _ _ _ _ _, fun x hx => ?_⟩
  · unfold attentionRows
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
  have inkv : ∀ j < r + 1, ∀ l < hd, j * (nkv * hd) + h / (nh / nkv) * hd + l < (r + 1) * (nkv * hd) := by
    intro j hj l hl
    rw [Nat.add_assoc]; exact idx_lt hj (idx_lt hkh hl)
  rw [attendRow_get _ _ _ hh hl]
  unfold attentionRows attendHead
  simp only [Buffer.rows_eq, Nat.one_mul]
  have hidx : r * (nh * hd) + (h * hd + l) = (r * nh + h) * hd + l := by
    rw [Nat.add_mul, Nat.mul_assoc, Nat.add_assoc]
  rw [hidx, get_tab _ _ _ (idx_lt hr hh) hl]
  simp only [div_flat hh, mod_flat hh, Nat.mod_eq_of_lt hr, Nat.div_eq_of_lt hr, Nat.zero_mul, Nat.zero_add]
  rw [at_eq]
  congr 1
  refine attnMix_congr (fun j hj => ?_) fun j hj l hl => hv _ (inkv j hj l hl)
  rw [get_tab _ _ _ (idx_lt hh hr) (Nat.lt_of_lt_of_le hj hr)]
  simp only [div_flat hr, mod_flat hr, Nat.mod_eq_of_lt hh, Nat.div_eq_of_lt hh, Nat.zero_mul, Nat.zero_add]
  rw [at_eq]
  exact attnWeights_congr hr (Nat.le_refl _)
    (fun l hl => by rw [Nat.add_assoc]; exact hq _ (idx_lt hh hl))
    (fun j hj l hl => hk _ (inkv j hj l hl)) j hj

theorem appendRow_eq (a b : FloatArray) : appendRow a b = ⟨a.data ++ b.data⟩ := by
  unfold appendRow; loops
  rw [push_foldl]
  congr 2
  apply Array.ext
  · simp; rfl
  · intro i h1 h2
    simp only [List.getElem_toArray, List.getElem_map, List.getElem_range]
    rw [get!_eq, getElem!_pos b.data i (by have : i < b.size := by simpa using h1
                                           exact this)]
    rfl

/-! ## The model without its tape -/

section Model
variable (c : Config) (ps : Params) (n : Nat)

/-- The weights by name. -/
def W (p : Param) : FloatArray := ps[c.index p]!

/-- What a layer's attention reads: the normed rows. -/
def attnIn (rows i : Nat) (x : FloatArray) : FloatArray :=
  (rmsnormRows c.eps rows c.dModel x (W c ps (.attnNorm i))).1

/-- The rest of a layer, from its attention's output `a`. -/
def finish (rows i : Nat) (x a : FloatArray) : FloatArray :=
  let x := ProofFormer.AD.addArr x (matNT rows c.dModel c.qDim a (W c ps (.proj i .o)))
  let h := (rmsnormRows c.eps rows c.dModel x (W c ps (.mlpNorm i))).1
  let m := swigluArr (matNT rows c.ffn c.dModel h (W c ps (.proj i .gate)))
    (matNT rows c.ffn c.dModel h (W c ps (.proj i .up)))
  ProofFormer.AD.addArr x (matNT rows c.dModel c.ffn m (W c ps (.proj i .down)))

/-- The head. -/
def finalLogits (rows : Nat) (x : FloatArray) : FloatArray :=
  matNT rows c.vocab c.dModel (rmsnormRows c.eps rows c.dModel x (W c ps .finalNorm)).1 (W c ps .head)

/-- Queries, keys and values of layer `i` for `n` rows. -/
def queries (i : Nat) (x : FloatArray) : FloatArray :=
  rotate (ropeTables c.ropeTheta n c.headDim) 1 n n c.nHeads c.headDim
    (matNT n c.qDim c.dModel (attnIn c ps n i x) (W c ps (.proj i .q)))
def keysOf (i : Nat) (x : FloatArray) : FloatArray :=
  rotate (ropeTables c.ropeTheta n c.headDim) 1 n n c.nKv c.headDim
    (matNT n c.kvDim c.dModel (attnIn c ps n i x) (W c ps (.proj i .k)))
def valuesOf (i : Nat) (x : FloatArray) : FloatArray :=
  matNT n c.kvDim c.dModel (attnIn c ps n i x) (W c ps (.proj i .v))

/-- Layer `i` on all `n` rows. -/
def layerAll (x : FloatArray) (i : Nat) : FloatArray :=
  finish c ps n i x (attentionRows 1 n c.nHeads c.nKv c.headDim (queries c ps n i x) (keysOf c ps n i x)
    (valuesOf c ps n i x)).1

/-- The rows that go into layer `i`. -/
def hidden (ids : Array Nat) (i : Nat) : FloatArray :=
  (List.range i).foldl (layerAll c ps n) (embedRows c.dModel ids (W c ps .embed))

theorem hidden_succ (ids : Array Nat) (i : Nat) :
    hidden c ps n ids (i + 1) = layerAll c ps n (hidden c ps n ids i) i := by
  simp [hidden, List.range_succ]

/-- The logits of the whole sequence. -/
def allLogits (ids : Array Nat) : FloatArray := finalLogits c ps n (hidden c ps n ids c.nLayers)

/-! ## One step of the cache -/

/-- What layer `i` does to the row and the cache, at position `pos`. -/
def turn (pos : Nat) (s : FloatArray × Array FloatArray × Array FloatArray) (i : Nat) :
    FloatArray × Array FloatArray × Array FloatArray :=
  let tbl := ropeTablesFrom c.ropeTheta pos 1 c.headDim
  let h := attnIn c ps 1 i s.1
  let q := rotate tbl 1 1 1 c.nHeads c.headDim (matNT 1 c.qDim c.dModel h (W c ps (.proj i .q)))
  let K := appendRow s.2.1[i]! (rotate tbl 1 1 1 c.nKv c.headDim (matNT 1 c.kvDim c.dModel h (W c ps (.proj i .k))))
  let V := appendRow s.2.2[i]! (matNT 1 c.kvDim c.dModel h (W c ps (.proj i .v)))
  (finish c ps 1 i s.1 (attendRow c.nHeads c.nKv c.headDim (pos + 1) q K V), s.2.1.set! i K, s.2.2.set! i V)

theorem step_eq (cache : Cache) (t : Nat) :
    cache.step c ps t =
      let s := (List.range c.nLayers).foldl (turn c ps cache.len)
        (embedRows c.dModel #[t] (W c ps .embed), cache.keys, cache.values)
      (finalLogits c ps 1 s.1, { keys := s.2.1, values := s.2.2, len := cache.len + 1 }) := by
  unfold Cache.step; loops
  rfl

variable {c ps n}

theorem size_rmsnorm (eps : Float) (n d : Nat) (X W : FloatArray) :
    (rmsnormRows eps n d X W).1.data.size = n * d := size_tab _ _ _

theorem finish_row {i r : Nat} {X x A a : FloatArray} (hr : r < n) (hx : Is n c.dModel r X x)
    (ha : Row c.qDim r A a) : Is n c.dModel r (finish c ps n i X A) (finish c ps 1 i x a) := by
  have add : ∀ {X x Y y : FloatArray}, Is n c.dModel r X x → Row c.dModel r Y y →
      Is n c.dModel r (ProofFormer.AD.addArr X Y) (ProofFormer.AD.addArr x y) := by
    intro X x Y y hx hy
    refine ⟨by rw [size_addArr, hx.whole], by rw [size_addArr, hx.one], fun k hk => ?_⟩
    rw [addArr_get _ _ _ (by rw [hx.whole]; exact idx_lt hr hk), addArr_get _ _ _ (by rw [hx.one]; exact hk)]
    have e1 := hx.row k hk
    have e2 := hy k hk
    rw [get!_eq, get!_eq] at e1 e2
    exact congr (congrArg _ e1) e2
  have h1 := add hx (matNT_row hr ha (w := W c ps (.proj i .o)))
  refine add h1 (matNT_row hr fun k hk => ?_)
  have h2 := rmsnorm_row (eps := c.eps) (W := W c ps (.mlpNorm i)) hr h1.row
  have hg := matNT_row (o := c.ffn) (w := W c ps (.proj i .gate)) hr h2 k hk
  have hu := matNT_row (o := c.ffn) (w := W c ps (.proj i .up)) hr h2 k hk
  rw [swiglu_get _ _ _ (by rw [size_matNT]; exact idx_lt hr hk),
    swiglu_get _ _ _ (by rw [size_matNT]; omega), hg, hu]

/-- `a` holds the first `r` rows of `A`. -/
def Upto (w r : Nat) (a A : FloatArray) : Prop := a.data.size = r * w ∧ ∀ k < r * w, a[k]! = A[k]!

theorem upto_append {w r : Nat} {a A y : FloatArray} (h : Upto w r a A) (hs : y.data.size = w) (hy : Row w r A y) :
    Upto w (r + 1) (appendRow a y) A := by
  rw [appendRow_eq]
  refine ⟨by simp [h.1, hs, Nat.succ_mul], fun k hk => ?_⟩
  rw [Nat.succ_mul] at hk
  rw [get!_eq, getElem!_pos _ _ (by simp only [Array.size_append]; rw [h.1, hs]; exact hk)]
  by_cases hkr : k < r * w
  · rw [Array.getElem_append_left (by rw [h.1]; exact hkr), ← h.2 k hkr, get!_eq,
      getElem!_pos a.data _ (by rw [h.1]; exact hkr)]
  · have := hy (k - r * w) (by omega)
    rw [show r * w + (k - r * w) = k by omega] at this
    rw [Array.getElem_append_right (by rw [h.1]; omega), this, get!_eq, getElem!_pos y.data _ (by rw [hs]; omega)]
    simp only [h.1]

/-- The cache holds the first `r` rows of every layer's keys and values. -/
def Holds (c : Config) (ps : Params) (n : Nat) (ids : Array Nat) (r : Nat → Nat) (keys values : Array FloatArray) : Prop :=
  keys.size = c.nLayers ∧ values.size = c.nLayers ∧ ∀ i < c.nLayers,
    Upto c.kvDim (r i) keys[i]! (keysOf c ps n i (hidden c ps n ids i)) ∧
    Upto c.kvDim (r i) values[i]! (valuesOf c ps n i (hidden c ps n ids i))

theorem get_set (a : Array FloatArray) (i j : Nat) (v : FloatArray) (h : j < a.size) :
    (a.set! i v)[j]! = if i = j then v else a[j]! := by
  rw [Array.set!_eq_setIfInBounds, getElem!_pos (a.setIfInBounds i v) j (by simpa using h),
    Array.getElem_setIfInBounds (by simpa using h), getElem!_pos a j h]

theorem turns {ids : Array Nat} {r : Nat} (hr : r < n) (hdvd : c.nHeads % c.nKv = 0)
    {x : FloatArray} {keys values : Array FloatArray} (hx : Is n c.dModel r (hidden c ps n ids 0) x)
    (hc : Holds c ps n ids (fun _ => r) keys values) :
    ∀ m ≤ c.nLayers,
      let s := (List.range m).foldl (turn c ps r) (x, keys, values)
      Is n c.dModel r (hidden c ps n ids m) s.1 ∧
      Holds c ps n ids (fun i => if i < m then r + 1 else r) s.2.1 s.2.2 := by
  intro m
  induction m with
  | zero => intro _; exact ⟨hx, by simpa using hc⟩
  | succ m ih =>
    intro hm
    obtain ⟨h1, h2, h3, h4⟩ := ih (by omega)
    simp only [List.range_succ, List.foldl_append, List.foldl_cons, List.foldl_nil]
    generalize (List.range m).foldl (turn c ps r) (x, keys, values) = s at h1 h2 h3 h4 ⊢
    obtain ⟨hk, hv⟩ := h4 m (by omega)
    simp only [Nat.lt_irrefl, ite_false] at hk hv
    have hin := rmsnorm_row (eps := c.eps) (W := W c ps (.attnNorm m)) hr h1.row
    have ⟨t1, t2⟩ := tables_row (theta := c.ropeTheta) (hd := c.headDim) hr
    have hq := rotate_row (sign := 1) (heads := c.nHeads) hr t1 t2
      (matNT_row (o := c.qDim) (w := W c ps (.proj m .q)) hr hin)
    have hkr := rotate_row (sign := 1) (heads := c.nKv) hr t1 t2
      (matNT_row (o := c.kvDim) (w := W c ps (.proj m .k)) hr hin)
    have hvr := matNT_row (o := c.kvDim) (w := W c ps (.proj m .v)) hr hin
    have hK := upto_append hk hkr.one hkr.row
    have hV := upto_append hv (by rw [size_matNT, Nat.one_mul]) hvr
    have ha := attention_row (nkv := c.nKv) (hd := c.headDim) hr hdvd hq.row
      (fun i hi => (hK.2 i hi).symm) (fun i hi => (hV.2 i hi).symm)
    rw [hidden_succ]
    refine ⟨finish_row hr h1 ha.row, by simpa [turn] using h2, by simpa [turn] using h3, fun i hi => ?_⟩
    simp only [turn]
    rw [get_set _ _ _ _ (by omega), get_set _ _ _ _ (by omega)]
    by_cases e : m = i
    · subst e; simp only [ite_true, Nat.lt_succ_self]; exact ⟨hK, hV⟩
    · have := h4 i hi
      simp only [e, ite_false]
      by_cases him : i < m
      · simpa only [him, show i < m + 1 by omega, ite_true] using this
      · simpa only [him, show ¬ i < m + 1 by omega, ite_false] using this

/-- **One step**: from a cache of the first `r` tokens, token `r` gives row `r` of
the whole sequence's logits, and a cache of the first `r + 1`. -/
theorem step_exact {ids : Array Nat} (hn : ids.size = n) (hdvd : c.nHeads % c.nKv = 0) {cache : Cache}
    (hr : cache.len < n) (hc : Holds c ps n ids (fun _ => cache.len) cache.keys cache.values) :
    let s := cache.step c ps ids[cache.len]!
    s.1.data.size = c.vocab ∧ Row c.vocab cache.len (allLogits c ps n ids) s.1 ∧
    s.2.len = cache.len + 1 ∧ Holds c ps n ids (fun _ => cache.len + 1) s.2.keys s.2.values := by
  rw [step_eq]
  have hx : Is n c.dModel cache.len (hidden c ps n ids 0) (embedRows c.dModel #[ids[cache.len]!] (W c ps .embed)) :=
    ⟨by simp [hidden, size_embed, hn], by simp [size_embed], embed_row (by omega)⟩
  have ⟨h1, h2, h3, h4⟩ := turns hr hdvd hx hc c.nLayers (Nat.le_refl _)
  refine ⟨by simp [finalLogits, size_matNT], matNT_row hr (rmsnorm_row hr h1.row), rfl, h2, h3, fun i hi => ?_⟩
  have := h4 i hi
  simpa only [hi, ite_true] using this

/-- One token of `prefill`: the cache, and the rows so far. -/
def feed (c : Config) (ps : Params) (s : Cache × Array FloatArray) (t : Nat) : Cache × Array FloatArray :=
  ((s.1.step c ps t).2, s.2.push (s.1.step c ps t).1)

/-- After `m` tokens: the cache holds `m` rows, and the logits so far are right. -/
structure Fed (c : Config) (ps : Params) (ids : Array Nat) (m : Nat) (s : Cache × Array FloatArray) : Prop where
  len : s.1.len = m
  holds : Holds c ps ids.size ids (fun _ => m) s.1.keys s.1.values
  size : s.2.size = m
  rows : ∀ r < m, s.2[r]!.data.size = c.vocab ∧ Row c.vocab r (allLogits c ps ids.size ids) s.2[r]!

theorem Fed.next {ids : Array Nat} (hdvd : c.nHeads % c.nKv = 0) {m : Nat} (hm : m < ids.size)
    {s : Cache × Array FloatArray} (h : Fed c ps ids m s) : Fed c ps ids (m + 1) (feed c ps s ids[m]!) := by
  have hs := step_exact (ps := ps) rfl hdvd (cache := s.1) (by rw [h.len]; exact hm) (by rw [h.len]; exact h.holds)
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

/-- After the first `m` tokens of `ids`, any `m`, the cache and the rows are right. -/
theorem fed {ids : Array Nat} (hdvd : c.nHeads % c.nKv = 0) :
    ∀ m ≤ ids.size, Fed c ps ids m ((ids.toList.take m).foldl (feed c ps) (Cache.empty c, #[])) := by
  intro m
  induction m with
  | zero =>
    intro _
    refine ⟨rfl, ⟨by simp [Cache.empty], by simp [Cache.empty], fun i hi => ?_⟩, rfl, fun r hr => by omega⟩
    simp only [List.take_zero, List.foldl_nil, Cache.empty]
    rw [getElem!_pos _ _ (by simpa using hi), Array.getElem_replicate]
    exact ⟨⟨by simp; rfl, fun k hk => by omega⟩, ⟨by simp; rfl, fun k hk => by omega⟩⟩
  | succ m ih =>
    intro hm
    have hm' : m < ids.toList.length := by simpa using (show m < ids.size by omega)
    have := (ih (by omega)).next hdvd (by omega)
    rw [getElem!_pos ids m (by omega)] at this
    rw [List.take_succ_eq_append_getElem hm', List.foldl_append]
    simpa using this

/-- **Decoding with the cache is the recomputation**, before the tape: the logits
after token `r` are row `r` of the whole sequence's. -/
theorem prefill_exact {ids : Array Nat} (hdvd : c.nHeads % c.nKv = 0) :
    (prefill c ps ids).1.size = ids.size ∧ ∀ r < ids.size,
      (prefill c ps ids).1[r]!.data.size = c.vocab ∧
      Row c.vocab r (allLogits c ps ids.size ids) (prefill c ps ids).1[r]! := by
  have e : (prefill c ps ids).1 = (ids.toList.foldl (feed c ps) (Cache.empty c, #[])).2 := by
    unfold prefill
    simp only [← Array.forIn_toList]; loops
    rfl
  have h := fed (c := c) (ps := ps) hdvd ids.size (Nat.le_refl _)
  rw [show ids.toList.take ids.size = ids.toList by simp [← Array.length_toList]] at h
  rw [e]
  exact ⟨h.size, h.rows⟩

end Model

/-! ## The tape computes the same -/

section OnTape
open ProofFormer.AD

/-- Running `m` from the tape `t` ends in a result and a tape with `Q`. -/
def Runs {α : Type} (m : Tape α) (t : Array Node) (Q : α → Array Node → Prop) : Prop := Q (m t).1 (m t).2

/-- `t'` is `t` with more nodes. -/
def Ext (t t' : Array Node) : Prop := t.size ≤ t'.size ∧ ∀ i < t.size, t'[i]!.value = t[i]!.value

/-- The variable `v` is on the tape, with value `a`. -/
def Reads (t : Array Node) (v : Var []) (a : FloatArray) : Prop := v.id < t.size ∧ t[v.id]!.value = a

theorem Ext.refl (t : Array Node) : Ext t t := ⟨Nat.le_refl _, fun _ _ => rfl⟩

theorem Ext.trans {t t' t'' : Array Node} (h : Ext t t') (h' : Ext t' t'') : Ext t t'' :=
  ⟨Nat.le_trans h.1 h'.1, fun i hi => (h'.2 i (Nat.lt_of_lt_of_le hi h.1)).trans (h.2 i hi)⟩

theorem Reads.ext {t t' : Array Node} {v : Var []} {a : FloatArray} (h : Reads t v a) (e : Ext t t') :
    Reads t' v a := ⟨Nat.lt_of_lt_of_le h.1 e.1, (e.2 _ h.1).trans h.2⟩

theorem runs_bind {α β : Type} {m : Tape α} {f : α → Tape β} {t : Array Node} {Q : β → Array Node → Prop}
    (h : Runs m t fun a t' => Runs (f a) t' Q) : Runs (m >>= f) t Q := h

theorem runs_mono {α : Type} {m : Tape α} {t : Array Node} {P Q : α → Array Node → Prop} (h : Runs m t P)
    (hPQ : ∀ a t', P a t' → Q a t') : Runs m t Q := hPQ _ _ h

theorem val_eq {t : Array Node} {v : Var []} {a : FloatArray} (h : Reads t v a) : val v t = (a, t) := by
  obtain ⟨h, rfl⟩ := h
  show ((t[v.id]?.map (·.value)).getD .empty, t) = _
  rw [getElem?_pos t v.id h, getElem!_pos t v.id h]; rfl

theorem runs_val {β : Type} {f : FloatArray → Tape β} {t : Array Node} {v : Var []} {a : FloatArray}
    {Q : β → Array Node → Prop} (h : Reads t v a) (hf : Runs (f a) t Q) : Runs (val v >>= f) t Q := by
  show Q (f (val v t).1 (val v t).2).1 (f (val v t).1 (val v t).2).2
  rw [val_eq h]; exact hf

/-- The result is a variable with value `a`, on a longer tape. -/
def Gives (m : Tape (Var [])) (t : Array Node) (a : FloatArray) : Prop :=
  Runs m t fun v t' => Ext t t' ∧ Reads t' v a

theorem gives_record {t : Array Node} (a : FloatArray) (ids : Array Nat) (vjp : FloatArray → Array FloatArray) :
    Gives (record a ids vjp) t a := by
  show Ext t (t.push _) ∧ Reads (t.push _) ⟨t.size⟩ a
  refine ⟨⟨by simp, fun i hi => ?_⟩, by simp, ?_⟩
  · rw [getElem!_pos _ i (by simp; omega), getElem!_pos t i hi, Array.getElem_push_lt hi]
  · rw [getElem!_pos _ _ (by simp)]; simp

theorem gives_pure {t : Array Node} {v : Var []} {a : FloatArray} (h : Reads t v a) : Gives (pure v) t a :=
  ⟨Ext.refl t, h⟩

/-- Use a variable that `m` gives in the rest of a program. -/
theorem gives_bind {m : Tape (Var [])} {f : Var [] → Tape (Var [])} {t : Array Node} {a b : FloatArray}
    (h : Gives m t a) (hf : ∀ v t', Ext t t' → Reads t' v a → Gives (f v) t' b) : Gives (m >>= f) t b :=
  have ⟨e, r⟩ := h
  have ⟨e', r'⟩ := hf _ _ e r
  ⟨e.trans e', r'⟩

theorem gives_linear {t : Array Node} {w x : Var []} {W X : FloatArray} (n o i : Nat) (hw : Reads t w W)
    (hx : Reads t x X) : Gives (linear n o i w x) t (matNT n o i X W) :=
  runs_val hw (runs_val hx (gives_record _ _ _))

theorem gives_embed {t : Array Node} {e : Var []} {E : FloatArray} (d : Nat) (ids : Array Nat) (he : Reads t e E) :
    Gives (embed d ids e) t (embedRows d ids E) := runs_val he (gives_record _ _ _)

theorem gives_rmsnorm {t : Array Node} {w x : Var []} {W X : FloatArray} (eps : Float) (n d : Nat) (hx : Reads t x X)
    (hw : Reads t w W) : Gives (rmsnorm eps n d x w) t (rmsnormRows eps n d X W).1 :=
  runs_val hx (runs_val hw (gives_record _ _ _))

theorem gives_rope {t : Array Node} {x : Var []} {X : FloatArray} (tbl : FloatArray × FloatArray)
    (rows n heads hd : Nat) (hx : Reads t x X) :
    Gives (rope tbl rows n heads hd x) t (rotate tbl 1 rows n heads hd X) := runs_val hx (gives_record _ _ _)

theorem gives_attention {t : Array Node} {q k v : Var []} {Q K V : FloatArray} (b n nh nkv hd : Nat)
    (hq : Reads t q Q) (hk : Reads t k K) (hv : Reads t v V) :
    Gives (attention b n nh nkv hd q k v) t (attentionRows b n nh nkv hd Q K V).1 :=
  runs_val hq (runs_val hk (runs_val hv (gives_record _ _ _)))

theorem gives_swiglu {t : Array Node} {g u : Var []} {G U : FloatArray} (hg : Reads t g G) (hu : Reads t u U) :
    Gives (swiglu g u) t (swigluArr G U) := runs_val hg (runs_val hu (gives_record _ _ _))

theorem gives_add {t : Array Node} {a b : Var []} {A B : FloatArray} (ha : Reads t a A) (hb : Reads t b B) :
    Gives (add a b) t (addArr A B) := runs_val ha (runs_val hb (gives_record _ _ _))

/-- The parameters are on the tape. -/
def Params.On (ps : Params) (vs : Array (Var [])) (t : Array Node) : Prop :=
  ∀ j < ps.size, Reads t vs[j]! ps[j]!

theorem Params.On.ext {ps : Params} {vs : Array (Var [])} {t t' : Array Node} (h : Params.On ps vs t) (e : Ext t t') :
    Params.On ps vs t' := fun j hj => (h j hj).ext e

theorem runs_leaves (ps : Params) (t : Array Node) :
    Runs (leaves ps) t fun vs t' => Ext t t' ∧ Params.On ps vs t' := by
  have go : ∀ (l : List FloatArray) (t : Array Node),
      Runs (l.mapM fun a => record a #[] fun _ => #[]) t fun (vs : List (Var [])) t' =>
        Ext t t' ∧ vs.length = l.length ∧ ∀ j < l.length, Reads t' vs[j]! l[j]! := by
    intro l
    induction l with
    | nil => intro t; exact ⟨Ext.refl t, rfl, fun j hj => absurd hj (Nat.not_lt_zero j)⟩
    | cons a l ih =>
      intro t
      rw [List.mapM_cons]
      have ⟨e, h⟩ := gives_record (t := t) a #[] fun _ => #[]
      have ⟨e', hl, h'⟩ := ih (record (s := []) a #[] (fun _ => #[]) t).2
      refine ⟨e.trans e', congrArg (· + 1) hl, fun j hj => ?_⟩
      cases j with
      | zero => exact h.ext e'
      | succ j => exact h' j (by simpa using hj)
  unfold leaves
  rw [Array.mapM_eq_mapM_toList]
  have ⟨e, hl, h⟩ := go ps.toList t
  refine ⟨e, fun j hj => ?_⟩
  have := h j (by simpa using hj)
  rw [show ps.toList[j]! = ps[j]! by rw [getElem!_pos _ _ (by simpa using hj), getElem!_pos ps j hj]; simp] at this
  have hs : ∀ l : List (Var []), l.toArray[j]! = l[j]! := fun l => by simp
  exact (hs _).symm ▸ this

variable {c : Config} {ps : Params}

/-- A configuration's parameters are all there. -/
def Complete (c : Config) (ps : Params) : Prop := 1 + 9 * c.nLayers < ps.size ∧ c.headIndex < ps.size

/-- One array for each of `Config.params` is enough, as the loaders and
`Config.init` give. -/
theorem complete_of_size (h : ps.size = c.params.size) : Complete c ps := by
  have grow : ∀ (l : List Nat) (a : Array Param), (l.foldl (fun out i => out ++ #[.attnNorm i, .proj i .q, .proj i .k,
      .proj i .v, .proj i .o, .mlpNorm i, .proj i .gate, .proj i .up, .proj i .down]) a).size = a.size + 9 * l.length := by
    intro l
    induction l with
    | nil => intro a; simp
    | cons i l ih => intro a; rw [List.foldl_cons, ih]; simp; omega
  have : c.params.size = 2 + 9 * c.nLayers + if c.tied then 0 else 1 := by
    unfold Config.params; loops
    cases c.tied <;> simp [grow] <;> omega
  refine ⟨by omega, ?_⟩
  unfold Config.headIndex Config.index
  cases ht : c.tied <;> simp [ht] at this ⊢ <;> omega

/-- One layer on the tape. -/
theorem gives_layer (hps : Complete c ps) {n i : Nat} (hi : i < c.nLayers) {vs : Array (Var [])} {t : Array Node}
    {x : Var []} {X : FloatArray} (hvs : Params.On ps vs t) (hx : Reads t x X) :
    Gives (layerOf c c.eps (ropeTables c.ropeTheta n c.headDim) (.ofVars c.dModel vs) 1 n i x) t
      (layerAll c ps n X i) := by
  unfold layerOf
  simp only [Nat.one_mul, WeightsOf.ofVars, pure_bind]
  have h0 := hps.1
  have w : ∀ {t'}, Ext t t' → ∀ p, c.index p < ps.size → Reads t' vs[c.index p]! (W c ps p) :=
    fun e p hp => (hvs _ hp).ext e
  have hn : c.index (.attnNorm i) < ps.size := by simp only [Config.index]; omega
  have hm : c.index (.mlpNorm i) < ps.size := by simp only [Config.index]; omega
  have hp : ∀ p, c.index (.proj i p) < ps.size := by intro p; cases p <;> simp only [Config.index] <;> omega
  refine gives_bind (gives_rmsnorm _ _ _ hx (w (Ext.refl t) _ hn)) fun h t1 e1 hh => ?_
  refine gives_bind (gives_linear _ _ _ (w e1 _ (hp .q)) hh) fun q0 t2 e2 hq0 => ?_
  refine gives_bind (gives_rope _ _ _ _ _ hq0) fun q t3 e3 hq => ?_
  have e13 := e2.trans e3
  have e03 := e1.trans e13
  refine gives_bind (gives_linear _ _ _ (w e03 _ (hp .k)) (hh.ext e13)) fun k0 t4 e4 hk0 => ?_
  refine gives_bind (gives_rope _ _ _ _ _ hk0) fun k t5 e5 hk => ?_
  have e35 := e4.trans e5
  have e05 := e03.trans e35
  refine gives_bind (gives_linear _ _ _ (w e05 _ (hp .v)) (hh.ext (e13.trans e35))) fun v t6 e6 hv => ?_
  refine gives_bind (gives_attention _ _ _ _ _ (hq.ext (e35.trans e6)) (hk.ext e6) hv) fun a t7 e7 ha => ?_
  have e07 := e05.trans (e6.trans e7)
  refine gives_bind (gives_linear _ _ _ (w e07 _ (hp .o)) ha) fun o t8 e8 ho => ?_
  refine gives_bind (gives_add (hx.ext (e07.trans e8)) ho) fun x' t9 e9 hx' => ?_
  have e09 := e07.trans (e8.trans e9)
  refine gives_bind (gives_rmsnorm _ _ _ hx' (w e09 _ hm)) fun h' t10 e10 hh' => ?_
  have e010 := e09.trans e10
  refine gives_bind (gives_linear _ _ _ (w e010 _ (hp .gate)) hh') fun g t11 e11 hg => ?_
  refine gives_bind (gives_linear _ _ _ (w (e010.trans e11) _ (hp .up)) (hh'.ext e11)) fun u t12 e12 hu => ?_
  refine gives_bind (gives_swiglu (hg.ext e12) hu) fun m t13 e13' hm' => ?_
  have e1013 := e11.trans (e12.trans e13')
  refine gives_bind (gives_linear _ _ _ (w (e010.trans e1013) _ (hp .down)) hm') fun dn t14 e14 hd => ?_
  exact gives_add (hx'.ext (e10.trans (e1013.trans e14))) hd

theorem gives_forward (hps : Complete c ps) (ids : Array Nat) {vs : Array (Var [])} {t : Array Node}
    (hvs : Params.On ps vs t) :
    Gives (forward c vs 1 ids.size ids) t (allLogits c ps ids.size ids) := by
  unfold forward forwardWith forwardOf
  simp only [Std.Legacy.Range.forIn_eq_forIn_range', Std.Legacy.Range.size, Nat.sub_zero,
    Nat.add_sub_cancel, Nat.div_one, ← List.range_eq_range', bind_pure_comp, List.forIn_yield_eq_foldlM]
  have h0 := hps.1
  refine gives_bind (gives_embed _ _ (hvs 0 (by omega))) fun x t1 e1 hx => ?_
  have loop : ∀ (l : List Nat) (_ : ∀ i ∈ l, i < c.nLayers) (x : Var []) (X : FloatArray) (t' : Array Node),
      Params.On ps vs t' → Reads t' x X →
      Gives (l.foldlM (fun x i => layerOf c c.eps (ropeTables c.ropeTheta ids.size c.headDim)
        (.ofVars c.dModel vs) 1 ids.size i x) x) t' (l.foldl (layerAll c ps ids.size) X) := by
    intro l
    induction l with
    | nil => intro _ x X t' _ hx; exact gives_pure hx
    | cons i l ih =>
      intro hl x X t' hvs hx
      rw [List.foldlM_cons, List.foldl_cons]
      exact gives_bind (gives_layer hps (hl i (by simp)) hvs hx) fun x' t'' e hx' =>
        ih (fun i hi => hl i (by simp [hi])) x' _ t'' (hvs.ext e) hx'
  refine gives_bind (loop _ (fun i hi => List.mem_range.1 hi) x _ t1 (hvs.ext e1) hx) fun y t2 e2 hy => ?_
  have e02 := e1.trans e2
  simp only [Nat.one_mul, WeightsOf.ofVars, pure_bind]
  refine gives_bind (gives_rmsnorm _ _ _ hy ((hvs _ (by simp only [Config.index]; omega)).ext e02)) fun z t3 e3 hz => ?_
  exact gives_linear _ _ _ ((hvs _ hps.2).ext (e02.trans e3)) hz

/-- The tape's logits are those of the program without a tape. -/
theorem logits_eq (hps : Complete c ps) (ids : Array Nat) :
    logits c ps 1 ids.size ids = allLogits c ps ids.size ids := by
  have ⟨_, h⟩ := runs_leaves ps #[]
  exact (gives_forward hps ids h).2.2

/-- Row `r` of a `w` wide array. -/
def rowOf (w r : Nat) (X : FloatArray) : FloatArray := ⟨(Array.range w).map fun k => X[r * w + k]!⟩

/-- **Decoding with the cache is the recomputation, bit for bit.** For any
weights and tokens, the logits that `prefill` gives after token `r` are row `r` of
`Model.logits` on the whole sequence. Both do the same operations on the same
numbers in the same order, so nothing is assumed about `Float`. -/
theorem prefill_logits (hdvd : c.nHeads % c.nKv = 0) (hps : Complete c ps) (ids : Array Nat) :
    (prefill c ps ids).1 = (Array.range ids.size).map fun r => rowOf c.vocab r (logits c ps 1 ids.size ids) := by
  have ⟨hs, h⟩ := prefill_exact (ps := ps) (ids := ids) hdvd
  refine Array.ext (by simp [hs]) fun r h1 h2 => ?_
  have ⟨hv, hr⟩ := h r (by omega)
  rw [getElem!_pos (prefill c ps ids).1 r h1] at hv hr
  simp only [Array.getElem_map, Array.getElem_range]
  refine ext' (by simp [rowOf, hv]) fun k hk => ?_
  rw [← hr k (by omega), logits_eq hps, get!_eq (rowOf _ _ _), rowOf]
  have hk' : k < ((Array.range c.vocab).map fun k => (allLogits c ps ids.size ids)[r * c.vocab + k]!).size := by
    simp; omega
  rw [getElem!_pos _ k hk']; simp

end OnTape

end LMProof.CacheExact
