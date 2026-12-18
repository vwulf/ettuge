import TileProof.IR

/-!
# Bounds and coverage, for every shape

Two facts make a blocked kernel safe and complete, and both are about natural
numbers alone, so they hold for every matrix size, block size and grid:

* **In bounds.** A masked access to entry `(r, c)` of a `R × C` row-major
  matrix reads or writes position `r * C + c`, and the mask is `r < R ∧ c < C`.
  `offset_lt` shows that position is below `R * C`, the buffer's length. The
  interpreter's `Mat.read` and `Mat.write` index the buffer with exactly this
  proof, and the emitter prints exactly this mask, so no kernel in the IR can
  touch memory outside its matrices, whatever its shapes.
* **Covered once.** A grid of `cdiv R b` programs, program `p` owning rows
  `p * b … p * b + b - 1`, gives every row `r < R` to exactly one program,
  `r / b` (`owner_lt`, `mem_owner`, `owner_unique`). The same lemmas cover a loop
  `for j in range(0, M, b)`. So each output entry is written once, and the
  programs' stores never overlap, which is what lets Triton run them in any
  order.

Core Lean only.
-/

namespace TileProof

/-- The position of entry `(r, c)` of a row-major `R × C` matrix is inside its
buffer whenever the mask holds. -/
theorem offset_lt {r c R C : Nat} (hr : r < R) (hc : c < C) : r * C + c < R * C := by
  have h1 : r * C + c < r * C + C := Nat.add_lt_add_left hc _
  have h2 : r * C + C = (r + 1) * C := (Nat.succ_mul r C).symm
  have h3 : (r + 1) * C ≤ R * C := Nat.mul_le_mul_right C hr
  omega

/-- The same for a block: entry `(i, j)` of the block at `(r0, c0)`. -/
theorem block_offset_lt {r0 c0 i j R C : Nat} (hr : r0 + i < R) (hc : c0 + j < C) :
    (r0 + i) * C + (c0 + j) < R * C :=
  offset_lt hr hc

/-- Distinct in-bounds entries have distinct positions: two lanes of one store
never write the same place unless they are the same entry. -/
theorem offset_inj {r c r' c' C : Nat} (hc : c < C) (hc' : c' < C)
    (h : r * C + c = r' * C + c') : r = r' ∧ c = c' := by
  have hpos : 0 < C := by omega
  have e1 : (r * C + c) / C = r := by
    rw [Nat.add_comm, Nat.add_mul_div_right _ _ hpos, Nat.div_eq_of_lt hc, Nat.zero_add]
  have e2 : (r' * C + c') / C = r' := by
    rw [Nat.add_comm, Nat.add_mul_div_right _ _ hpos, Nat.div_eq_of_lt hc', Nat.zero_add]
  have hr : r = r' := by rw [← e1, ← e2, h]
  subst hr
  exact ⟨rfl, by omega⟩

/-! ## The grid covers every row exactly once -/

/-- Row `r` belongs to program `r / b`, and that program is in the grid. -/
theorem owner_lt {r R b : Nat} (hb : 0 < b) (hr : r < R) : r / b < cdiv R b := by
  unfold cdiv
  apply (Nat.le_div_iff_mul_le hb).mpr
  have := Nat.div_mul_le_self r b
  rw [Nat.succ_mul]
  omega

/-- Program `r / b` owns row `r`. -/
theorem mem_owner (r : Nat) {b : Nat} (hb : 0 < b) : r / b * b ≤ r ∧ r < r / b * b + b :=
  ⟨Nat.div_mul_le_self r b, Nat.lt_div_mul_add hb⟩

/-- No other program owns it. -/
theorem owner_unique {p r b : Nat} (h1 : p * b ≤ r) (h2 : r < p * b + b) : p = r / b := by
  have e : r / b = p := by
    apply Nat.div_eq_of_lt_le
    · exact h1
    · rw [Nat.succ_mul]; exact h2
  exact e.symm

/-- Together: for `0 < b`, each row `r < R` lies in the block of exactly one
program `p < cdiv R b`. -/
theorem covered_once {r R b : Nat} (hb : 0 < b) (hr : r < R) :
    ∃ p, p < cdiv R b ∧ p * b ≤ r ∧ r < p * b + b ∧
      ∀ q, q * b ≤ r → r < q * b + b → q = p :=
  ⟨r / b, owner_lt hb hr, (mem_owner r hb).1, (mem_owner r hb).2,
    fun _ h1 h2 => owner_unique h1 h2⟩

/-- The programs of the grid own nothing past the end beyond their last block:
every row a program in the grid owns is below `cdiv R b * b`, so the masked
lanes are exactly the padding. -/
theorem grid_rows_lt {p i R b : Nat} (hp : p < cdiv R b) (hi : i < b) :
    p * b + i < cdiv R b * b := by
  have : (p + 1) * b ≤ cdiv R b * b := Nat.mul_le_mul_right b hp
  rw [Nat.succ_mul] at this
  omega

end TileProof
