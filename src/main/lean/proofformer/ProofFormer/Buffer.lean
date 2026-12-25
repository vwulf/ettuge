/-!
# Flat buffers, for any kind of number

The kernels of the flat backend (`ProofFormer.Tensor`) and of the tape
(`ProofFormer.Autodiff`) read and write row-major arrays. They are written here
once, against a small interface, `Buffer A α`: an array type `A` with entries in
`α`. Two instances matter:

* `FloatArray`, with entries in `Float`: what training runs on, compiled to loops
  over unboxed doubles;
* `Array α`, for any `α`: with `α = ℝ`, what `ProofFormer.Proofs.Autodiff`
  differentiates.

`LawfulBuffer` is what a proof needs to know: pushing adds one entry at the end
and changes no other, and writing at a position changes that entry alone. Both instances satisfy it, so what is proved about sizes and
entries holds of the array of floats too; only laws of arithmetic need `ℝ`.

Core Lean only.
-/

namespace ProofFormer

/-- A growable array type `A` with entries in `α`. -/
class Buffer (A : Type) (α : outParam Type) where
  /-- An empty buffer with room for `n` entries. -/
  empty (n : Nat) : A
  push : A → α → A
  size : A → Nat
  /-- Entry `i`; anything past the end, which the shapes rule out. -/
  at! : A → Nat → α
  /-- Write entry `i`, in place if nothing else holds the buffer. -/
  set! : A → Nat → α → A

instance : Buffer FloatArray Float where
  empty n := FloatArray.emptyWithCapacity n
  push a x := a.push x
  size a := a.size
  at! a i := a.get! i
  set! a i x := a.set! i x

instance (priority := low) {α : Type} [Inhabited α] : Buffer (Array α) α where
  empty n := Array.mkEmpty n
  push a x := a.push x
  size a := a.size
  at! a i := a[i]!
  set! a i x := a.set! i x

/-- Pushing adds one entry at the end and changes no other; writing changes one entry. -/
class LawfulBuffer (A : Type) {α : outParam Type} [Buffer A α] : Prop where
  size_empty (n : Nat) : Buffer.size (Buffer.empty n : A) = 0
  size_push (a : A) (x : α) : Buffer.size (Buffer.push a x) = Buffer.size a + 1
  at_push (a : A) (x : α) (i : Nat) (h : i < Buffer.size a + 1) :
    Buffer.at! (Buffer.push a x) i = if i < Buffer.size a then Buffer.at! a i else x
  size_set (a : A) (i : Nat) (x : α) : Buffer.size (Buffer.set! a i x) = Buffer.size a
  at_set (a : A) (i : Nat) (x : α) (j : Nat) (h : j < Buffer.size a) :
    Buffer.at! (Buffer.set! a i x) j = if i = j then x else Buffer.at! a j

namespace Buffer
variable {A α : Type} [Buffer A α]

/-- `out[i] = f i` for `i < n`. -/
@[inline] def ofFn (n : Nat) (f : Nat → α) : A := Id.run do
  let mut out : A := empty n
  for i in [0:n] do out := push out (f i)
  return out

/-- `out[r, c] = f r c` for an `n × m` result. -/
@[inline] def tabulate (n m : Nat) (f : Nat → Nat → α) : A := Id.run do
  let mut out : A := empty (n * m)
  for r in [0:n] do
    for c in [0:m] do
      out := push out (f r c)
  return out

/-- `∑ l < len, f l`, added from `l = 0` upwards starting at `0`, the order
`Vec.sum` uses, so results match `Dense` exactly. -/
@[inline] def sumTo [Add α] [Zero α] (len : Nat) (f : Nat → α) : α := Id.run do
  let mut acc : α := 0
  for l in [0:len] do
    acc := acc + f l
  return acc

/-- `Σ l, a[ra, l] * b[rb, l]` over rows of width `k`. -/
@[inline] def rowDot [Add α] [Mul α] [Zero α] (a b : A) (k ra rb : Nat) : α :=
  sumTo k fun l => at! a (ra * k + l) * at! b (rb * k + l)

@[inline] def map (f : α → α) (a : A) : A := ofFn (size a) fun i => f (at! a i)

@[inline] def zipWith (f : α → α → α) (a b : A) : A :=
  ofFn (size a) fun i => f (at! a i) (at! b i)

/-- `n` zeros. -/
@[inline] def zeros [Zero α] (n : Nat) : A := ofFn n fun _ => 0

/-- `a[i] += x`. -/
@[inline] def addAt [Add α] (a : A) (i : Nat) (x : α) : A := set! a i (at! a i + x)

/-- `n` rows of `m` entries, where row `r` is computed as a buffer of its own. -/
@[inline] def rows (n m : Nat) (row : Nat → A) : A := Id.run do
  let mut out : A := empty (n * m)
  for r in [0:n] do
    let y := row r
    for c in [0:m] do
      out := push out (at! y c)
  return out

/-! ## What the loops write -/

/-- `for i in [0:n]` as a fold. -/
macro "buffer_loops" : tactic => `(tactic|
  simp only [Std.Legacy.Range.forIn_eq_forIn_range', Std.Legacy.Range.size,
    List.forIn_pure_yield_eq_foldl, pure_bind, Id.run_pure, Nat.sub_zero, Nat.add_sub_cancel,
    Nat.div_one, Id.run_bind, bind_pure, ← List.range_eq_range'])

theorem sumTo_succ [Add α] [Zero α] (n : Nat) (f : Nat → α) : sumTo (n + 1) f = sumTo n f + f n := by
  unfold sumTo; buffer_loops
  rw [List.range_succ, List.foldl_append]; rfl

@[simp] theorem sumTo_zero [Add α] [Zero α] (f : Nat → α) : sumTo 0 f = 0 := by
  unfold sumTo; buffer_loops; rfl

variable [LawfulBuffer A]

/-- `n` pushes onto `a`: the entries of `a`, then the new ones. -/
theorem foldl_push (n : Nat) (f : Nat → α) (a : A) :
    size ((List.range n).foldl (fun b i => push b (f i)) a) = size a + n ∧
      ∀ i < size a + n, at! ((List.range n).foldl (fun b i => push b (f i)) a) i =
        if i < size a then at! a i else f (i - size a) := by
  induction n with
  | zero => exact ⟨rfl, fun i hi => by simp at hi; simp [hi]⟩
  | succ n ih =>
    obtain ⟨hs, he⟩ := ih
    rw [List.range_succ, List.foldl_append]
    simp only [List.foldl_cons, List.foldl_nil]
    refine ⟨by rw [LawfulBuffer.size_push, hs]; rfl, fun i hi => ?_⟩
    rw [LawfulBuffer.at_push _ _ _ (by omega), hs]
    by_cases h : i < size a + n
    · rw [ite_eq_left h, he i h]
    · have : i = size a + n := by omega
      subst this
      simp only [Nat.lt_irrefl, ite_false, Nat.add_sub_cancel_left]
      rw [ite_eq_right (by omega)]

theorem size_ofFn (n : Nat) (f : Nat → α) : size (ofFn n f : A) = n := by
  unfold ofFn; buffer_loops
  rw [(foldl_push n f _).1, LawfulBuffer.size_empty, Nat.zero_add]

theorem at_ofFn (n : Nat) (f : Nat → α) {i : Nat} (h : i < n) : at! (ofFn n f : A) i = f i := by
  unfold ofFn; buffer_loops
  rw [(foldl_push n f _).2 i (by rw [LawfulBuffer.size_empty]; omega), LawfulBuffer.size_empty]
  simp

theorem size_map (f : α → α) (a : A) : size (map f a) = size a := size_ofFn _ _
theorem at_map (f : α → α) (a : A) {i : Nat} (h : i < size a) : at! (map f a) i = f (at! a i) :=
  at_ofFn _ _ h
theorem size_zipWith (f : α → α → α) (a b : A) : size (zipWith f a b) = size a := size_ofFn _ _
theorem at_zipWith (f : α → α → α) (a b : A) {i : Nat} (h : i < size a) :
    at! (zipWith f a b) i = f (at! a i) (at! b i) := at_ofFn _ _ h

/-- A table of `n` rows of `m` entries: its size, and entry `(r, c)`. -/
theorem tabulate_spec (n m : Nat) (f : Nat → Nat → α) :
    size (tabulate n m f : A) = n * m ∧
      ∀ r < n, ∀ c < m, at! (tabulate n m f : A) (r * m + c) = f r c := by
  unfold tabulate; buffer_loops
  generalize he : (empty (n * m) : A) = e
  have hz : size e = 0 := by rw [← he, LawfulBuffer.size_empty]
  clear he
  induction n with
  | zero => exact ⟨by simpa using hz, fun r hr => absurd hr (Nat.not_lt_zero r)⟩
  | succ n ih =>
    obtain ⟨hs, he⟩ := ih
    rw [List.range_succ, List.foldl_append]
    simp only [List.foldl_cons, List.foldl_nil]
    have hp := foldl_push m (f n) ((List.range n).foldl
      (fun b r => (List.range m).foldl (fun b c => push b (f r c)) b) e)
    rw [hs] at hp
    refine ⟨by rw [hp.1, Nat.succ_mul], fun r hr c hc => ?_⟩
    by_cases h : r < n
    · have hlt : r * m + c < n * m := calc
        r * m + c < (r + 1) * m := by rw [Nat.succ_mul]; omega
        _ ≤ n * m := Nat.mul_le_mul_right m h
      rw [hp.2 _ (by omega), ite_eq_left hlt, he r h c hc]
    · have : r = n := by omega
      subst this
      rw [hp.2 _ (by omega), ite_eq_right (by omega)]
      congr 1; omega

theorem size_tabulate (n m : Nat) (f : Nat → Nat → α) : size (tabulate n m f : A) = n * m :=
  (tabulate_spec n m f).1

theorem at_tabulate {n m : Nat} (f : Nat → Nat → α) {r c : Nat} (hr : r < n) (hc : c < m) :
    at! (tabulate n m f : A) (r * m + c) = f r c := (tabulate_spec n m f).2 r hr c hc

omit [LawfulBuffer A] in
theorem rows_eq (n m : Nat) (row : Nat → A) : rows n m row = tabulate n m fun r c => at! (row r) c := by
  unfold rows tabulate; buffer_loops

theorem size_zeros [Zero α] (n : Nat) : size (zeros n : A) = n := size_ofFn _ _
theorem at_zeros [Zero α] {n i : Nat} (h : i < n) : at! (zeros n : A) i = 0 := at_ofFn _ _ h

theorem size_addAt [Add α] (a : A) (i : Nat) (x : α) : size (addAt a i x) = size a :=
  LawfulBuffer.size_set _ _ _
theorem at_addAt [Add α] (a : A) (i : Nat) (x : α) {j : Nat} (h : j < size a) :
    at! (addAt a i x) j = if i = j then at! a i + x else at! a j := LawfulBuffer.at_set _ _ _ _ h

omit [LawfulBuffer A] in
theorem foldl_congr {β γ : Type} {l : List γ} {f g : β → γ → β} (h : ∀ x ∈ l, ∀ b, f b x = g b x) (b : β) :
    l.foldl f b = l.foldl g b := by
  induction l generalizing b with
  | nil => rfl
  | cons x l ih =>
    rw [List.foldl_cons, List.foldl_cons, h x (by simp)]
    exact ih (fun y hy => h y (by simp [hy])) _

omit [LawfulBuffer A] in
theorem tabulate_congr {n m : Nat} {f g : Nat → Nat → α} (h : ∀ r < n, ∀ c < m, f r c = g r c) :
    (tabulate n m f : A) = tabulate n m g := by
  unfold tabulate; buffer_loops
  exact foldl_congr (fun r hr _ => foldl_congr (fun c hc _ => by
    rw [h r (List.mem_range.mp hr) c (List.mem_range.mp hc)]) _) _

end Buffer

/-! ## The two instances are lawful -/

instance {α : Type} [Inhabited α] : LawfulBuffer (Array α) where
  size_empty _ := rfl
  size_push a x := Array.size_push x
  at_push a x i h := by
    show (a.push x)[i]! = if i < a.size then a[i]! else x
    rw [getElem!_pos (a.push x) i (by rw [Array.size_push]; exact h), Array.getElem_push]
    split
    · rw [getElem!_pos a i (by assumption)]
    · rfl
  size_set a i x := by show (a.set! i x).size = a.size; simp
  at_set a i x j h := by
    replace h : j < a.size := h
    show (a.set! i x)[j]! = if i = j then x else a[j]!
    rw [Array.set!_eq_setIfInBounds, getElem!_pos (a.setIfInBounds i x) j (by simpa using h),
      Array.getElem_setIfInBounds (by simpa using h), getElem!_pos a j h]

instance : LawfulBuffer FloatArray where
  size_empty _ := rfl
  size_push _ x := Array.size_push x
  at_push a x i h := LawfulBuffer.at_push (A := Array Float) a.data x i h
  size_set a i x := LawfulBuffer.size_set (A := Array Float) a.data i x
  at_set a i x j h := LawfulBuffer.at_set (A := Array Float) a.data i x j h

end ProofFormer
