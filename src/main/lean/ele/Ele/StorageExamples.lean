import Ele.Ahead
import Ele.Cache
import Ele.RandomAccess

/-!
# Examples: a file of records, read ahead and cached

Three parts that know nothing of each other, put together: `RandomAccess` holds
the records, `Fetch` asks for them by number and says which come next, and a
`Cache` keeps the last few. All of it runs here in memory; `ele-props` runs the
same parts on a real file and real threads.
-/

namespace Ele.StorageExamples
open Ele

/-! ## A file -/

def bytes (xs : List UInt8) : ByteArray := ⟨xs.toArray⟩

def onFile {α : Type} (x : Pending [RandomAccess, Abort RandomAccess.Error] α) : Except RandomAccess.Error (List UInt8 × α) :=
  match x |> RandomAccess.runMemory .empty |> Abort.run RandomAccess.Error |> Pending.run with
  | .ok (d, a) => .ok (d.data.toList, a)
  | .error e => .error e

/-- Writing past the end leaves zeros in between; a read stops at the end. -/
def gap : Pending [RandomAccess, Abort RandomAccess.Error] (List UInt8 × Nat) := do
  RandomAccess.write 0 (bytes [1, 2])
  RandomAccess.write 4 (bytes [5, 6])
  RandomAccess.write 1 (bytes [9])
  RandomAccess.write 100 .empty
  RandomAccess.sync
  let end' ← RandomAccess.read 3 10
  pure (end'.data.toList, ← RandomAccess.size)

#guard onFile gap matches .ok ([1, 9, 0, 0, 5, 6], [0, 5, 6], 6)
#guard onFile (do RandomAccess.write 0 (bytes [1, 2, 3]); RandomAccess.truncate 1; RandomAccess.truncate 2)
  matches .ok ([1, 0], ())

/-! ## A cache -/

/-- The keys left after using `ks` in turn, and how many uses were hits. -/
def used (cap : Nat) (keep : Cache.Keep Nat) (ks : List Nat) : List Nat × Nat :=
  let c := ks.foldl (init := ({} : Cache Nat Nat)) fun c k => match c.find? keep k with
    | (some _, c) => c
    | (none, c) => c.insert cap keep k (10 * k)
  (c.slots.keys.mergeSort, c.hits)

#guard used 2 .lru [0, 1, 1, 0, 2] == ([0, 2], 2)
#guard used 2 .lfu [0, 1, 1, 0, 1, 2] == ([1, 2], 3)
#guard used 2 .fifo [0, 1, 0, 2] == ([1, 2], 1)
-- A rule of one's own: keep small values.
#guard used 2 (fun s => 1000 - s.value) [5, 1, 9, 2] == ([1, 2], 0)
-- Reading in a circle that is one too long for the cache never hits.
#guard used 3 .lru [0, 1, 2, 3, 0, 1, 2, 3] == ([1, 2, 3], 0)
#guard used 0 .lru [0, 0] == ([], 0)

/-! ## Together -/

/-- Record `n` of a file of records of two bytes. -/
def record {es : List Sig} [Member RandomAccess es] [Member (Abort RandomAccess.Error) es] (n : Nat) : Pending es (List UInt8) :=
  (RandomAccess.read (2 * n) 2).bind fun b => .pure b.data.toList

/-- Read the records `ns`, saying before each one which comes next. -/
def scan {es : List Sig} [Member (Fetch Nat (List UInt8)) es] [Member (Var (Cache Nat (List UInt8))) es] :
    List Nat → Pending es (List (List UInt8))
  | [] => .pure []
  | n :: rest => do
    Fetch.hint (List UInt8) (rest.take 1)
    let r ← Cache.get 2 .lru n (Fetch.get n)
    pure (r :: (← scan rest))

def scanned (ns : List Nat) : Except RandomAccess.Error (List UInt8 × Nat × Nat × List (List UInt8)) :=
  onFile do
    RandomAccess.write 0 (bytes [0, 1, 2, 3, 4, 5])
    let (c, rs) ← (scan (es := [Fetch Nat (List UInt8), Var (Cache Nat (List UInt8)), RandomAccess, Abort RandomAccess.Error]) ns)
      |> Fetch.run record |> Var.run ({} : Cache Nat (List UInt8))
    pure (c.hits, c.misses, rs)

#guard scanned [0, 1, 0, 2, 1] matches
  .ok (_, 1, 4, [[0, 1], [2, 3], [0, 1], [4, 5], [2, 3]])

end Ele.StorageExamples
