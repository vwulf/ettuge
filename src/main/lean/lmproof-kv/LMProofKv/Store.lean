import LMProof.LastKV

/-!
# Blocks, and where they are kept

A **block** is a run of consecutive key and value rows of one **stream**. A
stream is a sequence of rows that some layer computed and one or more layers
read: an ordinary decoder has one stream per layer, LastKV has one in all
(`LMProofKv.Decode.Policy` says which).

`Store` is the interface that the decoder writes to and reads from. A store
appends blocks to streams and reads a block back by its number. It runs in
`StateT σ m`, so that a store can carry state that changes when it is *read* too.
There are three:

* `memStore`: arrays, in any monad. What the proofs run on.
* `Disk.store`: a file of fixed-size records, read ahead by background tasks.
* `pooled`: some blocks of another store kept in memory.

`Lawful` is what the proofs ask of a store. Core Lean only.
-/

namespace LMProofKv

open ProofFormer (Buffer)

/-- `rows` consecutive rows of a stream, from position `start`. Keys are stored
as attention reads them (rotated), so a row carries its position with it.
`tag` is a hash of every token up to the end of the block's chunk; resuming
compares it with the prompt's. -/
structure Block (A : Type) where
  start : Nat
  rows : Nat
  tag : UInt64 := 0
  keys : A
  values : A

instance {A : Type} [Inhabited A] : Inhabited (Block A) := ⟨⟨0, 0, 0, default, default⟩⟩
instance : Inhabited FloatArray := ⟨.empty⟩

/-- Where finished blocks go. -/
structure Store (A σ : Type) (m : Type → Type) where
  /-- Add a block at the end of a stream. -/
  append : (stream : Nat) → Block A → StateT σ m Unit
  /-- Block number `i` of a stream. -/
  read : (stream i : Nat) → StateT σ m (Block A)
  /-- These blocks of a stream will probably be read soon. A store may start loading
  them, and may ignore this. -/
  hint : (stream : Nat) → List Nat → StateT σ m Unit
  /-- A chunk is complete: make everything appended so far durable. -/
  commit : StateT σ m Unit

/-- One stream of a store, as a picker sees it. -/
structure Reader (A : Type) (m : Type → Type) where
  read : Nat → m (Block A)
  hint : List Nat → m Unit

def Store.reader {A σ : Type} {m : Type → Type} (S : Store A σ m) (stream : Nat) : Reader A (StateT σ m) :=
  ⟨S.read stream, S.hint stream⟩

/-- What a store holds, as lists: stream, then block. -/
abbrev Contents (A : Type) := Nat → List (Block A)

/-- `K` with `b` added to stream `s`. -/
def Contents.add {A : Type} (K : Contents A) (s : Nat) (b : Block A) : Contents A :=
  fun s' => if s' = s then K s ++ [b] else K s'

/-- Run from `s`, `x` returns `a`, fails at nothing, and ends in a state that
satisfies `Q`. -/
def Gives {σ α : Type} {m : Type → Type} [Monad m] (x : StateT σ m α) (s : σ) (a : α) (Q : σ → Prop) : Prop :=
  ∃ s', x s = pure (a, s') ∧ Q s'

/-- What a store has to do. `Holds st K` says that the state `st` holds the blocks
`K`. Then `append` adds the block, `read` returns what was appended, `read`, `hint`
and `commit` change nothing that a later read can see, and none of them fails. `memStore` is lawful (`memStore_lawful`). For a file it is a
specification, which `lmproof-kv-check` tests. -/
structure Lawful {A σ : Type} {m : Type → Type} [Monad m] (S : Store A σ m) (Holds : σ → Contents A → Prop) : Prop where
  append : ∀ st K s b, Holds st K → Gives (S.append s b) st () (Holds · (K.add s b))
  read : ∀ st K s i (h : i < (K s).length), Holds st K → Gives (S.read s i) st (K s)[i] (Holds · K)
  hint : ∀ st K s is, Holds st K → Gives (S.hint s is) st () (Holds · K)
  commit : ∀ st K, Holds st K → Gives S.commit st () (Holds · K)

/-! ## The store in memory -/

/-- Streams of blocks, in arrays. -/
abbrev Mem (A : Type) := Array (Array (Block A))

def Mem.empty {A : Type} (streams : Nat) : Mem A := Array.replicate streams #[]

def memStore {A : Type} [Inhabited A] (m : Type → Type) [Monad m] : Store A (Mem A) m where
  append s b := modify fun M => (if s < M.size then M else M ++ Array.replicate (s + 1 - M.size) #[]).modify s (·.push b)
  read s i := do return (← get)[s]![i]!
  hint _ _ := pure ()
  commit := pure ()

end LMProofKv
