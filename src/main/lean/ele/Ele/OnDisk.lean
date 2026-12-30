import Ele.Ahead
import Ele.RandomAccess
import Ele.Runtime
import Ele.Vectors

/-!
# OnDisk: a table of vectors searched where it lies

`Vectors.nearest` wants the whole table in memory. `OnDisk.nearest` reads it from its
file in parts, each as many rows as fit in a megabyte, and keeps only the parts it is
working on. The answer is the same list.

Each part is searched by itself for its best `k`, and the parts' answers are merged
(`Nearest.merge_scan`). `Ahead` starts on the next parts early, on other threads, so
the reading and the arithmetic are both spread over the cores. There is nothing to
gain from keeping parts between questions: every question reads all of them.

What is proved is about the program that runs. `runMemory_nearest`: on a file that holds
`encode v` it returns `v.nearest`, for any size of part and any number of them ahead.
Reading a real file as the model does, and `Ahead` giving each part's own answer, are
tested (`ele-props`).

`Writer` makes such a file from rows that come a few at a time, so that a table that
does not fit in memory can be made as well as searched.
-/

namespace Ele
namespace Vectors

/-! ## Where the rows are -/

/-- What a file's first bytes say about the rest. -/
structure Layout where
  dim : Nat
  count : Nat
  dim_lt : dim < 2 ^ 32
  deriving Repr

def layout (v : Vectors) : Layout := ⟨v.dim, v.count, v.dim_lt⟩

namespace Layout

/-- Where row `i` begins, in bytes. -/
def at_ (l : Layout) (i : Nat) : Nat := 24 + 2 * (i * l.dim)

/-- The size of the whole file. -/
def size (l : Layout) : Nat := l.at_ l.count

/-- How many parts of `per` rows there are. The last may be smaller. -/
def parts (l : Layout) (per : Nat) : Nat := (l.count + per - 1) / per

/-- As many rows as fit in a megabyte, and at least one. -/
def megabyte (l : Layout) : Nat := max 1 (2 ^ 19 / max 1 l.dim)

section
variable {es : List Sig} [Member RandomAccess es] [Member (Abort RandomAccess.Error) es]

private def broken {α : Type} (why : String) : Pending es α := Abort.fail (RandomAccess.Error.mk why)

/-- Read the file's layout, and check that the file has the size that it says. -/
def read : Pending es Layout :=
  (RandomAccess.read 0 24).bind fun b => match readHeader b with
    | some (dim, count) =>
      if h : dim < 2 ^ 32 then
        RandomAccess.size.bind fun n =>
          if n = (Layout.mk dim count h).size then .pure ⟨dim, count, h⟩
          else broken "the table of vectors is not as long as it says: was it cut short?"
      else broken "not a table of vectors"
    | none => broken "not a table of vectors"

/-- Rows `lo … lo + n - 1`, as a table of their own. -/
def rows (l : Layout) (lo n : Nat) : Pending es Vectors :=
  (RandomAccess.read (l.at_ lo) (2 * (n * l.dim))).bind fun b =>
    if h : b.size = 2 * (n * l.dim) then .pure ⟨l.dim, n, b, h, l.dim_lt⟩
    else broken "the table of vectors became shorter while it was read"

/-- The best `k` of part `b`, by their numbers in the whole table. -/
def part (l : Layout) (k : Nat) (q : Vectors) (i per b : Nat) : Pending es (List Nearest.Hit) :=
  (l.rows (b * per) (min per (l.count - b * per))).bind fun p =>
    .pure (Nearest.scan k (fun j => q.dot i p (j - b * per)) p.count (b * per) [])
end

/-- Merge the answers of `left` parts from `b` on, asking for `ahead` of them early. -/
def gather {es : List Sig} [Member (Fetch Nat (List Nearest.Hit)) es] (k ahead : Nat) :
    (left b : Nat) → List Nearest.Hit → Pending es (List Nearest.Hit)
  | 0, _, best => .pure best
  | left + 1, b, best =>
    (Fetch.hint (List Nearest.Hit) (List.range' b (min ahead (left + 1)))).bind fun _ =>
      (Fetch.get b).bind fun hits => gather k ahead left (b + 1) (Nearest.merge k best hits)

/-! ## The proof -/

theorem scan_congr (k : Nat) {f g : Nat → Int} : ∀ (left i : Nat) (acc : List Nearest.Hit),
    (∀ j, i ≤ j → j < i + left → f j = g j) → Nearest.scan k f left i acc = Nearest.scan k g left i acc
  | 0, _, _, _ => rfl
  | left + 1, i, acc, h => by
    rw [Nearest.scan, Nearest.scan, h i (Nat.le_refl _) (by omega)]
    exact scan_congr k left (i + 1) _ fun j h1 h2 => h j (by omega) (by omega)

/-- Rows `lo … lo + n - 1` of a table in memory. -/
def cut (v : Vectors) (lo n : Nat) (h : lo + n ≤ v.count) : Vectors where
  dim := v.dim
  count := n
  bytes := v.bytes.extract (2 * (lo * v.dim)) (2 * (lo * v.dim) + 2 * (n * v.dim))
  size_eq := by
    have : (lo + n) * v.dim ≤ v.count * v.dim := Nat.mul_le_mul_right _ h
    rw [Nat.add_mul] at this
    rw [ByteArray.size_extract, v.size_eq]
    omega
  dim_lt := v.dim_lt

theorem get!_extract (b : ByteArray) (i j p : Nat) (hj : j ≤ b.size) (h : i + p < j) :
    (b.extract i j).get! p = b.get! (i + p) := by
  obtain ⟨d⟩ := b
  have hd : (ByteArray.mk d).data = d := rfl
  have hj' : j ≤ d.size := hj
  show ((ByteArray.mk d).extract i j).data[p]! = d[i + p]!
  rw [ByteArray.data_extract, Array.getElem!_eq_getD, Array.getElem!_eq_getD, Array.getD_eq_getD_getElem?,
    Array.getD_eq_getD_getElem?, Array.getElem?_extract, hd, ite_eq_left (by omega)]

theorem at_cut (v : Vectors) (lo n : Nat) (h : lo + n ≤ v.count) (j l : Nat) (hj : j < n) (hl : l < v.dim) :
    (cut v lo n h).at_ j l = v.at_ (lo + j) l := by
  have h1 : (lo + n) * v.dim ≤ v.count * v.dim := Nat.mul_le_mul_right _ h
  have h2 : (j + 1) * v.dim ≤ n * v.dim := Nat.mul_le_mul_right _ hj
  have hs := v.size_eq
  rw [Nat.add_mul] at h1 h2
  simp only [Vectors.at_, cut, entry]
  rw [get!_extract _ _ _ _ (by omega) (by omega), get!_extract _ _ _ _ (by omega) (by omega), Nat.add_mul,
    show 2 * (lo * v.dim) + 2 * (j * v.dim + l) = 2 * (lo * v.dim + j * v.dim + l) by omega,
    show 2 * (lo * v.dim) + (2 * (j * v.dim + l) + 1) = 2 * (lo * v.dim + j * v.dim + l) + 1 by omega]

theorem dot_cut (q v : Vectors) (i lo n : Nat) (h : lo + n ≤ v.count) (hd : q.dim = v.dim) (j : Nat) (hj : j < n) :
    q.dot i (cut v lo n h) j = q.dot i v (lo + j) := by
  refine (dot_exact q i (cut v lo n h) j).trans (Eq.trans ?_ (dot_exact q i v (lo + j)).symm)
  refine congrArg List.sum (List.map_congr_left fun l hl => ?_)
  rw [at_cut v lo n h j l hj (hd ▸ List.mem_range.1 hl)]

variable {es es' es'' : List Sig} {α : Type}

theorem runMemory_read [Remove RandomAccess es es'] [Member (Abort RandomAccess.Error) es] (d : ByteArray)
    (off len : Nat) (f : ByteArray → Pending es α) :
    RandomAccess.runMemory d ((RandomAccess.read off len).bind f) =
      RandomAccess.runMemory d (f (RandomAccess.Bytes.slice d off len)) := by
  rw [RandomAccess.read, Pending.bind_assoc]
  exact Pending.handleS_send_bind (e := RandomAccess) d (.read off len) _ _ _

theorem runMemory_size [Remove RandomAccess es es'] [Member (Abort RandomAccess.Error) es] (d : ByteArray)
    (f : Nat → Pending es α) :
    RandomAccess.runMemory d (RandomAccess.size.bind f) = RandomAccess.runMemory d (f d.size) := by
  rw [RandomAccess.size, Pending.bind_assoc]
  exact Pending.handleS_send_bind (e := RandomAccess) d .size _ _ _

/-- **The layout of a written table is the table's own.** -/
theorem runMemory_layout [Remove RandomAccess es es'] [Member (Abort RandomAccess.Error) es] (v : Vectors)
    (h : v.count < 2 ^ 64) (f : Layout → Pending es α) :
    RandomAccess.runMemory (encode v) (read.bind f) = RandomAccess.runMemory (encode v) (f v.layout) := by
  have hd := v.dim_lt
  have e : readHeader (RandomAccess.Bytes.slice (encode v) 0 24) = some (v.dim, v.count) := by
    have := readHeader_append v.dim v.count .empty (by omega) h
    rw [ByteArray.append_empty] at this
    rw [RandomAccess.Bytes.slice, encode, Nat.zero_add, ByteArray.extract_append_eq_left (size_header ..).symm, this]
  rw [read, Pending.bind_assoc, runMemory_read]
  simp only [e, hd, ↓reduceDIte]
  rw [Pending.bind_assoc, runMemory_size]
  simp only [size_encode, size, at_, ↓reduceIte]
  rfl

theorem runMemory_rows [Remove RandomAccess es es'] [Member (Abort RandomAccess.Error) es] (v : Vectors)
    (lo n : Nat) (h : lo + n ≤ v.count) (f : Vectors → Pending es α) :
    RandomAccess.runMemory (encode v) ((v.layout.rows lo n).bind f) =
      RandomAccess.runMemory (encode v) (f (cut v lo n h)) := by
  have e : RandomAccess.Bytes.slice (encode v) (v.layout.at_ lo) (2 * (n * v.layout.dim)) = (cut v lo n h).bytes := by
    have := ByteArray.extract_append_size_add (a := header v.dim v.count) (b := v.bytes) (i := 2 * (lo * v.dim))
      (j := 2 * (lo * v.dim) + 2 * (n * v.dim))
    rw [size_header, ← Nat.add_assoc] at this
    exact this
  rw [rows, Pending.bind_assoc, runMemory_read, e]
  have hs : (cut v lo n h).bytes.size = 2 * (n * v.layout.dim) := (cut v lo n h).size_eq
  simp only [hs, ↓reduceDIte]
  rfl

/-- One part, from the file, is that part of the search in memory. -/
theorem runMemory_part [Remove RandomAccess es es'] [Member (Abort RandomAccess.Error) es] (v q : Vectors)
    (k i per b : Nat) (hq : q.dim = v.dim) (hb : b * per ≤ v.count) (f : List Nearest.Hit → Pending es α) :
    RandomAccess.runMemory (encode v) ((v.layout.part k q i per b).bind f) =
      RandomAccess.runMemory (encode v)
        (f (Nearest.scan k (fun j => q.dot i v j) (min per (v.count - b * per)) (b * per) [])) := by
  rw [part, Pending.bind_assoc]
  refine (runMemory_rows v (b * per) (min per (v.count - b * per)) (by omega) _).trans ?_
  rw [Pending.pure_bind]
  congr 2
  refine scan_congr k _ _ _ fun j h1 h2 => ?_
  have h3 : j < b * per + min per (v.count - b * per) := h2
  rw [dot_cut q v i _ _ _ hq _ (by omega), show b * per + (j - b * per) = j by omega]

theorem gather_from [Remove (Fetch Nat (List Nearest.Hit)) es es'] [Remove RandomAccess es' es'']
    [Member (Abort RandomAccess.Error) es'] (v q : Vectors) (k i per ahead : Nat) (hq : q.dim = v.dim) :
    ∀ left b : Nat, (∀ c, c < left → (b + c) * per < v.count) → v.count ≤ (b + left) * per →
      RandomAccess.runMemory (encode v) (Fetch.run (es := es) (v.layout.part k q i per)
        (gather k ahead left b (Nearest.search k (min v.count (b * per)) fun j => q.dot i v j))) =
      .pure (encode v, v.nearest k q i)
  | 0, b, _, h => by
    rw [Nat.min_eq_left (by simpa using h)]
    rfl
  | left + 1, b, h1, h2 => by
    have hb : b * per < v.count := h1 0 (by omega)
    rw [gather, Fetch.run_hint, Fetch.run_get, runMemory_part v q k i per b hq (by omega),
      Nat.min_eq_right (by omega : b * per ≤ v.count), Nearest.merge_scan]
    have := gather_from v q k i per ahead hq left (b + 1)
      (fun c hc => by have := h1 (c + 1) (by omega); rwa [show b + 1 + c = b + (c + 1) by omega])
      (by rwa [show b + 1 + left = b + (left + 1) by omega])
    rwa [show min v.count ((b + 1) * per) = b * per + min per (v.count - b * per) by
      rw [Nat.add_mul, Nat.one_mul]; omega] at this

/-- **The search on the file is the search in memory**: the best `k` of all rows, by
their exact dot products, however large the parts are and however many are read ahead. -/
theorem runMemory_nearest [Remove (Fetch Nat (List Nearest.Hit)) es es'] [Remove RandomAccess es' es'']
    [Member (Abort RandomAccess.Error) es'] (v q : Vectors) (k i per ahead : Nat) (hq : q.dim = v.dim) (hp : 0 < per) :
    RandomAccess.runMemory (encode v) (Fetch.run (es := es) (v.layout.part k q i per)
      (gather k ahead (v.layout.parts per) 0 [])) = .pure (encode v, v.nearest k q i) := by
  have := gather_from (es := es) (es' := es') (es'' := es'') v q k i per ahead hq (v.layout.parts per) 0
    (fun c hc => by
      have h : (c + 1) * per ≤ v.count + per - 1 := (Nat.le_div_iff_mul_le hp).1 hc
      rw [Nat.add_mul, Nat.one_mul] at h
      rw [Nat.zero_add]; omega)
    (by
      have h := Nat.lt_div_mul_add (a := v.count + per - 1) hp
      show v.count ≤ (0 + (v.count + per - 1) / per) * per
      rw [Nat.zero_add]; omega)
  simpa [Nearest.search, Nearest.scan] using this

end Layout

/-! ## On a real file -/

/-- An open table. Any number of threads may search it at once. -/
structure OnDisk where
  file : RandomAccess.File
  layout : Layout

namespace OnDisk

/-- Perform a program on an open file; its failure is an `IO` error. -/
def perform {α : Type} (f : RandomAccess.File) : Pending [RandomAccess, Abort RandomAccess.Error] α → IO α :=
  (Exec.cons f.io (.cons (e := Abort RandomAccess.Error) (fun (o : AbortOp RandomAccess.Error) => match o with
    | .fail e => throw (.userError e.message)) .nil)).run

/-- Open a table that `Writer` or `encode` made. With `uncached`, each search reads the
drive and leaves the system's memory to others. -/
def «open» (path : System.FilePath) (uncached := false) : IO OnDisk := do
  let file ← RandomAccess.File.open path .read uncached
  return { file, layout := ← perform file Layout.read }

def count (t : OnDisk) : Nat := t.layout.count
def dim (t : OnDisk) : Nat := t.layout.dim

/-- Rows `lo … lo + n - 1`, into memory. -/
def rows (t : OnDisk) (lo n : Nat) : IO Vectors := do
  unless lo + n ≤ t.count do throw (.userError s!"rows {lo} to {lo + n} of a table of {t.count}")
  perform t.file (t.layout.rows lo n)

/-- The `k` rows closest to row `i` of `q`, closest first. At most `ahead + 1` parts of
`per` rows are in memory at a time. `ahead` is also how many threads can be at work. -/
def nearest (t : OnDisk) (k : Nat) (q : Vectors) (i : Nat := 0) (ahead : Nat := 8)
    (per : Nat := t.layout.megabyte) : IO (List Nearest.Hit) := do
  unless q.dim = t.dim do throw (.userError s!"a question of {q.dim} numbers, for rows of {t.dim}")
  unless i < q.count do throw (.userError s!"question {i} of {q.count}")
  let per := max 1 per
  let parts ← Ahead.new ahead fun b => perform t.file (t.layout.part k q i per b)
  (Exec.cons parts.io .nil).run (Layout.gather k ahead (t.layout.parts per) 0 [])

end OnDisk

/-! ## Making the file -/

/-- A table being written, some rows at a time. It gets its name when it is finished,
and its header last, so what was cut short is never taken for a table. -/
structure Writer where
  file : RandomAccess.File
  path : System.FilePath
  layout : Layout

namespace Writer

private def part (path : System.FilePath) : System.FilePath := path.toString ++ ".part"

def new (path : System.FilePath) (dim : Nat) (h : dim < 2 ^ 32 := by decide) : IO Writer :=
  return { file := ← RandomAccess.File.open (part path) .create, path, layout := ⟨dim, 0, h⟩ }

/-- Write the rows of `v` after those that are there. Use only the `Writer` it returns. -/
def add (w : Writer) (v : Vectors) : IO Writer := do
  unless v.dim = w.layout.dim do throw (.userError s!"rows of {v.dim} numbers, for a table of {w.layout.dim}")
  w.file.pwrite w.layout.size v.bytes
  return { w with layout := { w.layout with count := w.layout.count + v.count } }

/-- Put the header on it, wait for the drive, give the file its name, and open it. -/
def finish (w : Writer) (uncached := false) : IO OnDisk := do
  w.file.sync
  w.file.pwrite 0 (header w.layout.dim w.layout.count)
  w.file.sync
  IO.FS.rename (part w.path) w.path
  OnDisk.open w.path uncached

end Writer
end Vectors
end Ele

/-- info: 'Ele.Vectors.Layout.runMemory_nearest' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Ele.Vectors.Layout.runMemory_nearest
