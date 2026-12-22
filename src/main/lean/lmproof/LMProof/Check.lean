import LMProof.Bpe
import LMProof.Model

/-!
# Helpers for the check programs

The `lmproof-*` executables each define `main`, so they cannot import one
another; what they share lives here.
-/

namespace LMProof.Check

open LMProof.Model (Rng)

/-- A float to four decimals. -/
def fmt (x : Float) : String :=
  let r := (Float.round (x * 10000)).toUInt64.toNat
  s!"{r / 10000}.{(toString (10000 + r % 10000)).drop 1}"

/-- `count` seeded token ids below `vocab`. -/
def randTokens (seed count vocab : Nat) (salt : Nat := 99) : Array Nat := Id.run do
  let mut g : Rng := ⟨seed.toUInt64 + salt.toUInt64⟩
  let mut out := #[]
  for _ in [0:count] do
    let (x, g') := g.next
    out := out.push (x % vocab.toUInt64).toNat
    g := g'
  return out

def maxAbs (a : FloatArray) : Float := a.foldl (fun m x => max m x.abs) 0

/-- The largest entrywise difference, over the shorter array's length. -/
def maxDiff (a b : FloatArray) : Float :=
  (List.range (min a.size b.size)).foldl (fun m i => max m (a[i]! - b[i]!).abs) 0

/-- Equal bit for bit. -/
def sameArr (a b : FloatArray) : Bool :=
  a.size == b.size && (List.range a.size).all fun i => a[i]!.toBits == b[i]!.toBits

/-- Train a BPE tokenizer on a file and encode it: the tokenizer, the first nine
tenths and the last tenth. -/
def corpus (path : String) (merges : Nat) : IO (Bpe.Tokenizer × Array Nat × Array Nat) := do
  let bytes := (← IO.FS.readFile path).toUTF8.toList
  let tok := Bpe.train bytes merges
  let ids := (tok.encode bytes).toArray
  let cut := ids.size * 9 / 10
  return (tok, ids.extract 0 cut, ids.extract cut ids.size)

end LMProof.Check
