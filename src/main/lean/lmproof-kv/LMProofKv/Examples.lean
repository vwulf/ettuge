import LMProofKv.Same

/-!
# Small cases, checked as this compiles

A store in memory, with exact rationals and with rationals rounded to quarters.
-/

namespace LMProofKv.Examples

abbrev Num (r : Rat → Rat) := Array (Rounded r)

def nums {r : Rat → Rat} (xs : List Rat) : Num r := (xs.map Rounded.mk).toArray

/-- Two streams' worth of nothing but stream 0: block 0 has the rows (3, 0) and
(0, 3), and block 1 has (2, 2) twice. -/
def blocks (r : Rat → Rat) : List (Block (Num r)) :=
  [⟨0, 2, 0, nums [3, 0, 0, 3], nums [1, 1, 1, 1]⟩, ⟨2, 2, 0, nums [2, 2, 2, 2], nums [1, 1, 1, 1]⟩]

/-- One head of width 2, asking for (1, 1). -/
def query (r : Rat → Rat) : Query (Num r) := { nh := 1, nkv := 1, hd := 2, q := nums [1, 1] }

/-- Where the blocks that a picker returns start. -/
def picked {r : Rat → Rat} (pick : Picker (Num r) (StateT (Mem (Num r)) Id)) : List Nat :=
  let ix := ((blocks r).map (entryOf (fun _ => .empty) 2)).toArray
  ((pick (query r) ix ((memStore Id).reader 0)).run #[(blocks r).toArray]).1.map (·.start)

/-- Rounding down to a multiple of 1/4. -/
def quarters (x : Rat) : Rat := (x * 4).floor / 4

-- Block 0's box reaches up to (3, 3), so its bound is 6, but no row in it scores
-- above 3. The best rows, with a score of 4, are in block 1, whose bound is 4. A
-- fixed budget of one block loads the wrong one:
#guard picked (r := id) (Choice.topBox (α := Rounded id) 1).picker == [0]
-- The search reads block 0, sees that 3 does not reach 4, and reads on:
#guard picked (r := id) (exactTop 1) == [0, 2]
#guard picked (r := quarters) (exactTop 1) == [0, 2]
-- HorizonKV's second channel, the middle of the box, finds block 1 here:
#guard picked (r := id) (Choice.topMid (α := Rounded id) 1).picker == [2]
#guard picked (r := id) (Choice.all (A := Num id)).picker == [0, 2]
#guard picked (r := id) ((Choice.recent (A := Num id) 1).or (.first 0)).picker == [2]

/-- `exactTop_sound`'s hypotheses can be met: rationals rounded down are ordered. -/
example : OrderedArith (Rounded id) := Rounded.orderedArith fun _ _ h => h

/-! ## Pools -/

/-- One stream of five empty blocks. -/
def five : Mem FloatArray := #[(Array.range 5).map fun i => { start := i, rows := 1, keys := .empty, values := .empty }]

/-- Read blocks `is` through a pool of `cap`: which blocks come back, which are in the
pool at the end, and how many reads the pool answered. -/
def through (cap : Nat) (keep : Keep) (is : List Nat) : List Nat × List Nat × Nat :=
  let (bs, P) := Id.run ((is.mapM ((pooled cap keep (memStore Id)).read 0)).run { inner := five })
  (bs.map (·.start), (P.slots.toList.map (·.1.2)).mergeSort, if P.order.size == P.slots.size then P.hits else 1000)

-- Each rule drops another block when 2 comes: the one used longest ago, the one
-- used least, the one loaded longest ago.
#guard through 2 Keep.lru [0, 1, 1, 0, 2] == ([0, 1, 1, 0, 2], [0, 2], 2)
#guard through 2 Keep.lfu [0, 1, 1, 0, 1, 2] == ([0, 1, 1, 0, 1, 2], [1, 2], 3)
#guard through 2 Keep.fifo [0, 1, 0, 2] == ([0, 1, 0, 2], [1, 2], 1)
#guard through 0 Keep.lru [0, 0] == ([0, 0], [], 0)

/-- `Net.prefill_pooled`'s hypotheses can be met: a store in memory that starts empty. -/
example (c : LMProof.Model.Config) (ps : LMProof.Model.Params) (ids : Array Nat) :
    ∃ a s P, prefill c ((Policy.lastKV c 32 16).with 0) (memStore Id) (Choice.topMid 1).picker ps ids (Mem.empty 1) = pure (a, s) ∧
      prefill c ((Policy.lastKV c 32 16).with 2) (pooled 8 Keep.lru (memStore Id)) (Choice.topMid 1).picker ps ids
        { inner := Mem.empty 1 } = pure (a, P) :=
  Net.prefill_pooled (N := plain c ps) memStore_lawful _ 8 Keep.lru (fun _ _ => Nat.zero_lt_one) 2 (Mem.view_empty 1) ids

end LMProofKv.Examples
