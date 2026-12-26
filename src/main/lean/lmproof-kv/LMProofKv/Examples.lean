import LMProofKv.Bound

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
  let ix := ((blocks r).map (entryOf 2)).toArray
  ((pick (query r) ix ((memStore Id).read 0)).run #[(blocks r).toArray]).1.map (·.start)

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

end LMProofKv.Examples
