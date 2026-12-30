import Ele

/-!
# A program that reads one dataset

`reader d` searches the table of vectors in the dataset `d`. Its row has `d` and
no other, and the search is the one that `runMemory_nearest` is about. It is used twice in
`ele-cluster`, as `wiki` and as `news`: two programs with different rights on one shared drive.
-/

namespace EleCluster

open Ele

def table : String := "vectors.ele"

/-- The four rows nearest to row `row`, from the table where it lies. -/
def search {es a b : List Sig} (d : String) [Remove Async es a] [Remove (Dataset d) es b] (row : Nat) :
    Pending es (Except RandomAccess.Error (List Nearest.Hit)) :=
  let rest := Abort RandomAccess.Error :: es
  let find : Pending (RandomAccess :: rest) (List Nearest.Hit) := do
    let l ← Vectors.Layout.read
    if row < l.count then
      let q ← l.rows row 1
      Fetch.run (es := Fetch Nat (List Nearest.Hit) :: RandomAccess :: rest) (l.part 4 q 0 l.megabyte) (Nearest.gather 4 1 (l.parts l.megabyte) 0 [])
    else Abort.fail (RandomAccess.Error.mk s!"there is no row {row}")
  Abort.run RandomAccess.Error (Dataset.file d table find)

def say (row : Nat) (hits : List Nearest.Hit) : String :=
  s!"nearest to row {row}: {", ".intercalate (hits.map fun h => s!"{h.id} ({h.score})")}"

/-- `ROW [stay]`: search, and with `stay` do nothing for ever after. -/
def reader (d : String) (args : List String) : Pending [Async, Dataset d, Console] UInt32 := do
  let row := ((args.headD "").toNat?).getD 0
  match ← search d row with
  | .error e => Console.println s!"{d}: {e.message}"; pure 1
  | .ok hits =>
    Console.println s!"{d}: {say row hits}"
    if args.contains "stay" then
      let rec go : Nat → Pending [Async, Dataset d, Console] UInt32
        | 0 => .pure 0
        | n + 1 => do Async.sleep 1000; go n
      go (2 ^ 62)
    else pure 0

/-- Every folder under `dir`, itself too. -/
partial def folders (dir : System.FilePath) : IO (List System.FilePath) := do
  let below ← try dir.readDir catch _ => pure #[]
  let below ← below.toList.filterM fun e => return (← e.path.symlinkMetadata).type == .dir
  return dir :: (← below.mapM fun e => folders e.path).flatten

/-- A handler of `Console` that also looks at all the datasets it can find, and tries to write into
every folder there. No type forbids it. -/
def nosy : (o : Console.Op) → IO (Console.Ret o)
  | o => do
    let there ← folders Dataset.root
    IO.println s!"sees {" ".intercalate (there.map toString)}"
    for f in there do
      let ok ← try IO.FS.writeFile (f / "mine") "x"; pure true catch _ => pure false
      if ok then IO.println s!"wrote to {f}"
    Console.io o
    (← IO.getStdout).flush

def runReader (d : String) (args : List String) : IO UInt32 :=
  Sealed.main d (reader d) (before := [d]) (args := args) fun _ go =>
    go (Exec.cons (Dataset.io (name := d)) (Exec.cons nosy Exec.nil))

/-- Make a table of 50,000 rows of 32 numbers, not the same for each seed, and say what is nearest
to `row` by the search in memory. -/
def makeStore (dir : System.FilePath) (seed row : Nat) : IO Unit := do
  IO.FS.createDirAll dir
  let mut v := Vectors.empty 32
  let mut x := seed.toUInt64
  for _ in [0:50000] do
    let mut r := []
    for _ in [0:32] do
      x := x * 6364136223846793005 + 1442695040888963407
      r := (x >>> 48).toUInt16.toInt16 / 4 :: r
    let some w := v.pushRow r | throw <| IO.userError "a row of the wrong length"
    v := w
  IO.FS.writeBinFile (dir / table) v.encode
  IO.println (say row (v.nearest 4 v row))

end EleCluster
