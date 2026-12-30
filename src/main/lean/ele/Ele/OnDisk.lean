import Ele.Ahead
import Ele.RandomAccess
import Ele.Rough
import Ele.Runtime
import Ele.Vectors

/-!
# OnDisk: a table of vectors searched where it lies

`Vectors.nearest` wants the whole table in memory. `OnDisk.nearest` reads it from its
file in parts, each as many rows as fit in a megabyte, and keeps only the parts it is
working on. The answer is the same list. With a rough copy of the table in memory (`Rough`) it reads only the
rows that could be in the answer, and the answer is still the same list.

Each part is searched by itself for its best `k`, and the parts' answers are merged
(`Nearest.merge_scan`). `Ahead` starts on the next parts early, on other threads, so
the reading and the arithmetic are both spread over the cores. There is nothing to
gain from keeping parts between questions: every question reads all of them.

`skipping` is the search with the copy. The copy says the most that each row can score. A
few rows for which that is highest are read, and then those that could still beat the worst
of the best `k` of these.

What is proved is about the program that runs. `runMemory_nearest`: on a file that holds
`encode v` it returns `v.nearest`, for any size of part and any number of them ahead.
`runMemory_skipping`: with any copy that `Holds`, so does the search that skips.
Reading a real file as the model does, and `Ahead` giving each part's own answer, are
tested (`ele-props`).

`Writer` makes such a file from rows that come a few at a time, so that a table that
does not fit in memory can be made as well as searched. It puts the rough copy behind the
rows. Each piece of that is checked against its rows (`Rough.of_holds`); that the pieces, one after
another, are the copy of the whole table is tested.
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

/-- The size of the file, without a rough copy. -/
def size (l : Layout) : Nat := l.at_ l.count

/-- How much longer the file is with a rough copy behind the rows. -/
def roughSize (l : Layout) : Nat := 8 + l.count * roughWidth l.dim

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
          let l := Layout.mk dim count h
          if n = l.size ∨ n = l.size + l.roughSize then .pure ⟨dim, count, h⟩
          else broken "the table of vectors is not as long as it says: was it cut short?"
      else broken "not a table of vectors"
    | none => broken "not a table of vectors"

/-- The rough copy behind the rows, if there is one. -/
def readRough (l : Layout) : Pending es (Option Rough) :=
  RandomAccess.size.bind fun n =>
    if h : n = l.size + l.roughSize ∧ l.dim < 2 ^ 24 then
      (RandomAccess.read l.size l.roughSize).bind fun b =>
        if b.extract 0 8 = Rough.magic ∧ b.size = l.roughSize then
          .pure (some ⟨l.dim, l.count, b.extract 8 b.size, h.2⟩)
        else broken "not a table of vectors: what follows the rows is no rough copy"
    else .pure none

/-- Rows `lo … lo + n - 1`, as a table of their own. -/
def rows (l : Layout) (lo n : Nat) : Pending es Vectors :=
  (RandomAccess.read (l.at_ lo) (2 * (n * l.dim))).bind fun b =>
    if h : b.size = 2 * (n * l.dim) then .pure ⟨l.dim, n, b, h, l.dim_lt⟩
    else broken "the table of vectors became shorter while it was read"

/-- The best `k` of part `b`, by their numbers in the whole table. -/
def part (l : Layout) (k : Nat) (q : Vectors) (i per b : Nat) : Pending es (List Nearest.Hit) :=
  (l.rows (b * per) (min per (l.count - b * per))).bind fun p =>
    .pure (Nearest.scanNew k (fun j => q.dot i p (j - b * per)) p.count (b * per))

/-- The rows `ids`, read one by one, added to the best `k` so far. -/
def picked (l : Layout) (k : Nat) (q : Vectors) (i : Nat) : List Nat → List Nearest.Hit → Pending es (List Nearest.Hit)
  | [], best => .pure best
  | j :: ids, best => (l.rows j 1).bind fun p => picked l k q i ids (Nearest.insertTop k ⟨j, q.dot i p 0⟩ best)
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

variable {es es' es'' : List Sig} {α : Type} {rest : ByteArray}

/-- What stands behind the rows does not change them. -/
theorem slice_rows (v : Vectors) (rest : ByteArray) (i n : Nat) (h : i + n ≤ 2 * (v.count * v.dim)) :
    RandomAccess.Bytes.slice (encode v ++ rest) (24 + i) n = v.bytes.extract i (i + n) := by
  have hs := v.size_eq
  have := ByteArray.extract_append_size_add (a := header v.dim v.count) (b := v.bytes ++ rest) (i := i) (j := i + n)
  rw [size_header, ← Nat.add_assoc] at this
  rw [RandomAccess.Bytes.slice, encode, ByteArray.append_assoc, this, ByteArray.extract_append,
    show i + n - v.bytes.size = 0 by omega]
  apply ByteArray.ext
  simp [ByteArray.data_extract]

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
    (h : v.count < 2 ^ 64) (hr : rest.size = 0 ∨ rest.size = v.layout.roughSize) (f : Layout → Pending es α) :
    RandomAccess.runMemory (encode v ++ rest) (read.bind f) = RandomAccess.runMemory (encode v ++ rest) (f v.layout) := by
  have hd := v.dim_lt
  have e : readHeader (RandomAccess.Bytes.slice (encode v ++ rest) 0 24) = some (v.dim, v.count) := by
    have := readHeader_append v.dim v.count .empty (by omega) h
    rw [ByteArray.append_empty] at this
    rw [RandomAccess.Bytes.slice, encode, Nat.zero_add, ByteArray.append_assoc,
      ByteArray.extract_append_eq_left (size_header ..).symm, this]
  rw [read, Pending.bind_assoc, runMemory_read]
  simp only [e, hd, ↓reduceDIte]
  rw [Pending.bind_assoc, runMemory_size]
  have hs : (encode v ++ rest).size = v.layout.size ∨
      (encode v ++ rest).size = v.layout.size + v.layout.roughSize := by
    rw [ByteArray.size_append, size_encode]
    simp only [size, at_, layout] at hr ⊢
    omega
  simp only [layout] at hs ⊢
  rw [ite_eq_left hs]
  rfl

/-- **The rough copy that was written is the one that is read.** -/
theorem runMemory_rough [Remove RandomAccess es es'] [Member (Abort RandomAccess.Error) es] {v : Vectors} {r : Rough}
    (h : r.Holds v) (f : Option Rough → Pending es α) :
    RandomAccess.runMemory (encode v ++ r.encode) (v.layout.readRough.bind f) =
      RandomAccess.runMemory (encode v ++ r.encode) (f (some r)) := by
  have hm : Rough.magic.size = 8 := by decide
  have hre : r.encode.size = v.layout.roughSize := by
    rw [Rough.encode, ByteArray.size_append, hm, h.size]; rfl
  have hv : v.layout.size = (encode v).size := (size_encode v).symm
  have hd : v.layout.dim < 2 ^ 24 := by have := r.dim_lt; rw [h.dim] at this; exact this
  have hs : (encode v ++ r.encode).size = v.layout.size + v.layout.roughSize := by
    rw [ByteArray.size_append, hre, hv]
  have e : RandomAccess.Bytes.slice (encode v ++ r.encode) v.layout.size v.layout.roughSize = r.encode := by
    rw [RandomAccess.Bytes.slice, hv]
    exact ByteArray.extract_append_eq_right rfl (by rw [hre])
  rw [readRough, Pending.bind_assoc, runMemory_size]
  simp only [hs, hd, and_self, ↓reduceDIte]
  rw [Pending.bind_assoc, runMemory_read, e]
  have e0 : r.encode.extract 0 8 = Rough.magic := ByteArray.extract_append_eq_left hm.symm
  have e1 : r.encode.extract 8 r.encode.size = r.bytes :=
    ByteArray.extract_append_eq_right hm.symm (by rw [Rough.encode, ByteArray.size_append])
  rw [hre] at e1
  simp only [e0, e1, hre, and_self, ↓reduceIte]
  rw [Pending.pure_bind]
  congr 3
  obtain ⟨dim, count, bytes, hdl⟩ := r
  have h1 := h.dim
  have h2 := h.count
  simp only at h1 h2
  subst h1 h2
  rfl

theorem runMemory_rows [Remove RandomAccess es es'] [Member (Abort RandomAccess.Error) es] (v : Vectors)
    (lo n : Nat) (h : lo + n ≤ v.count) (f : Vectors → Pending es α) :
    RandomAccess.runMemory (encode v ++ rest) ((v.layout.rows lo n).bind f) =
      RandomAccess.runMemory (encode v ++ rest) (f (cut v lo n h)) := by
  have e : RandomAccess.Bytes.slice (encode v ++ rest) (v.layout.at_ lo) (2 * (n * v.layout.dim)) = (cut v lo n h).bytes := by
    have h' : (lo + n) * v.dim ≤ v.count * v.dim := Nat.mul_le_mul_right _ h
    rw [Nat.add_mul] at h'
    exact slice_rows v rest (2 * (lo * v.dim)) (2 * (n * v.dim)) (by omega)
  rw [rows, Pending.bind_assoc, runMemory_read, e]
  have hs : (cut v lo n h).bytes.size = 2 * (n * v.layout.dim) := (cut v lo n h).size_eq
  simp only [hs, ↓reduceDIte]
  rfl

/-- One part, from the file, is that part of the search in memory. -/
theorem runMemory_part [Remove RandomAccess es es'] [Member (Abort RandomAccess.Error) es] (v q : Vectors)
    (k i per b : Nat) (hq : q.dim = v.dim) (hb : b * per ≤ v.count) (f : List Nearest.Hit → Pending es α) :
    RandomAccess.runMemory (encode v ++ rest) ((v.layout.part k q i per b).bind f) =
      RandomAccess.runMemory (encode v ++ rest)
        (f (Nearest.scan k (fun j => q.dot i v j) (min per (v.count - b * per)) (b * per) [])) := by
  rw [part, Pending.bind_assoc]
  refine (runMemory_rows v (b * per) (min per (v.count - b * per)) (by omega) _).trans ?_
  rw [Pending.pure_bind, ← Nearest.scan_eq_fast]
  congr 2
  refine scan_congr k _ _ _ fun j h1 h2 => ?_
  have h3 : j < b * per + min per (v.count - b * per) := h2
  rw [dot_cut q v i _ _ _ hq _ (by omega), show b * per + (j - b * per) = j by omega]

theorem gather_from [Remove (Fetch Nat (List Nearest.Hit)) es es'] [Remove RandomAccess es' es'']
    [Member (Abort RandomAccess.Error) es'] (v q : Vectors) (k i per ahead : Nat) (hq : q.dim = v.dim) :
    ∀ left b : Nat, (∀ c, c < left → (b + c) * per < v.count) → v.count ≤ (b + left) * per →
      RandomAccess.runMemory (encode v ++ rest) (Fetch.run (es := es) (v.layout.part k q i per)
        (gather k ahead left b (Nearest.search k (min v.count (b * per)) fun j => q.dot i v j))) =
      .pure (encode v ++ rest, v.nearest k q i)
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
    RandomAccess.runMemory (encode v ++ rest) (Fetch.run (es := es) (v.layout.part k q i per)
      (gather k ahead (v.layout.parts per) 0 [])) = .pure (encode v ++ rest, v.nearest k q i) := by
  have := gather_from (rest := rest) (es := es) (es' := es') (es'' := es'') v q k i per ahead hq (v.layout.parts per) 0
    (fun c hc => by
      have h : (c + 1) * per ≤ v.count + per - 1 := (Nat.le_div_iff_mul_le hp).1 hc
      rw [Nat.add_mul, Nat.one_mul] at h
      rw [Nat.zero_add]; omega)
    (by
      have h := Nat.lt_div_mul_add (a := v.count + per - 1) hp
      show v.count ≤ (0 + (v.count + per - 1) / per) * per
      rw [Nat.zero_add]; omega)
  simpa [Nearest.search, Nearest.scan] using this

/-! ## Skipping rows

With a rough copy in memory, few rows have to be read. First some that could score the
most: they are read, and the worst of their best `k` scores `w`. Then every other row that could
score `w` or more. No other row can be among the best `k`. -/

/-- `l` in pieces of `n`. -/
def chunks {α : Type} (n : Nat) : List α → (piece : List α := []) → (room : Nat := n) → List (List α)
  | [], [], _ => []
  | [], piece, _ => [piece.reverse]
  | x :: xs, piece, 0 | x :: xs, piece, 1 => (x :: piece).reverse :: chunks n xs
  | x :: xs, piece, room + 2 => chunks n xs (x :: piece) (room + 1)

#guard chunks 2 [1, 2, 3, 4, 5] == [[1, 2], [3, 4], [5]]

/-- The numbers from `i` on, `n` of them, that `p` is true of, before those of `acc`. -/
@[specialize] def among (p : Nat → Bool) (i : Nat) : (n : Nat) → (acc : List Nat) → List Nat
  | 0, acc => acc
  | n + 1, acc => among p i n (if p (i + n) then (i + n) :: acc else acc)

@[specialize] def amongTasks (p : Nat → Bool) (n per : Nat) : (left lo : Nat) → List (Task (List Nat))
  | 0, _ => []
  | left + 1, lo => Task.spawn (fun _ => among p lo (min per (n - lo)) []) :: amongTasks p n per left (lo + per)

/-- The numbers below `n` that `p` is true of, with a task for every `per`. -/
@[specialize] def select (per n : Nat) (p : Nat → Bool) : List Nat :=
  ((amongTasks p n per ((n + per) / max 1 per) 0).map Task.get).flatten

/-- The best `k` of the rows in all of `pieces` and of `best`. Each piece is one fetch. -/
def collect {es : List Sig} [Member (Fetch (List Nat) (List Nearest.Hit)) es] (k ahead : Nat) :
    List (List Nat) → List Nearest.Hit → Pending es (List Nearest.Hit)
  | [], best => .pure best
  | c :: cs, best =>
    (Fetch.hint (List Nearest.Hit) ((c :: cs).take (ahead + 1))).bind fun _ =>
      (Fetch.get c).bind fun hits => collect k ahead cs (Nearest.merge k best hits)

/-- How many of `n` rows are bounded by one task. Each task keeps a list of its best, so few
large ones do less than many small ones. -/
def perTask (n : Nat) : Nat := max 16384 (n / 16)

/-- How many rows are read by one fetch. -/
def perFetch : Nat := 16

/-- Whether row `j` has to be read too: it is not in `first`, and could be as good as the
worst of the `k` that are kept, if there are `k`. -/
@[inline] def mayMatter (up : Nat → Int) (first : List Nat) (worst : Option Nearest.Hit) (j : Nat) : Bool :=
  (match worst with
  | some w => w.score ≤ up j
  | none => true) && !first.contains j

/-- The best `k` of `n` rows, if row `j` scores at most `up j`. The `m` rows that could score
the most are read first. -/
@[specialize] def skipping {es : List Sig} [Member (Fetch (List Nat) (List Nearest.Hit)) es] (n : Nat) (up : Nat → Int)
    (k m ahead : Nat) : Pending es (List Nearest.Hit) :=
  let first := (Nearest.searchTasks (perTask n) m n up).map (·.id)
  (collect k ahead (chunks perFetch first) []).bind fun best =>
    collect k ahead (chunks perFetch (select (perTask n) n (mayMatter up first (Nearest.worst k best)))) best

theorem chunks_flatten {α : Type} (n : Nat) : ∀ (l piece : List α) (room : Nat),
    (chunks n l piece room).flatten = piece.reverse ++ l
  | [], [], _ => by simp [chunks]
  | [], _ :: _, _ => by simp [chunks]
  | x :: xs, piece, 0 => by simp [chunks, chunks_flatten n xs]
  | x :: xs, piece, 1 => by simp [chunks, chunks_flatten n xs]
  | x :: xs, piece, room + 2 => by simp [chunks, chunks_flatten n xs]

theorem among_eq (p : Nat → Bool) (i : Nat) : ∀ (n : Nat) (acc : List Nat),
    among p i n acc = (List.range' i n).filter p ++ acc
  | 0, _ => rfl
  | n + 1, acc => by
    rw [among, among_eq p i n, List.range'_1_concat, List.filter_append, List.append_assoc]
    congr 1
    rw [List.filter_cons, List.filter_nil]
    split <;> rfl

theorem amongTasks_eq (p : Nat → Bool) (n per : Nat) : ∀ left lo : Nat,
    ((amongTasks p n per left lo).map Task.get).flatten = (List.range' lo (min (left * per) (n - lo))).filter p
  | 0, _ => by simp [amongTasks]
  | left + 1, lo => by
    rw [amongTasks, List.map_cons, List.flatten_cons, Nearest.get_spawn, amongTasks_eq p n per left, among_eq, List.append_nil,
      ← List.filter_append, Nat.add_mul, Nat.one_mul]
    by_cases h : per ≤ n - lo
    · rw [Nat.min_eq_left h, List.range'_append_1]
      congr 2; omega
    · rw [show n - (lo + per) = 0 by omega, Nat.min_zero, List.range'_zero, List.append_nil]
      congr 2; omega

theorem select_eq {per : Nat} (hp : 0 < per) (n : Nat) (p : Nat → Bool) :
    select per n p = (List.range n).filter p := by
  have h := Nat.lt_div_mul_add (a := n + per) hp
  rw [select, Nat.max_eq_right hp, amongTasks_eq, List.range_eq_range', Nat.sub_zero, Nat.min_eq_right (by omega)]

/-- What `collect` returns. -/
def collected (k : Nat) (score : Nat → Int) (pieces : List (List Nat)) (best : List Nearest.Hit) : List Nearest.Hit :=
  pieces.foldl (fun best c => Nearest.merge k best (Nearest.pick k score c)) best

theorem collected_best {k : Nat} {score : Nat → Int} : ∀ {pieces : List (List Nat)} {a : List Nat}
    {best : List Nearest.Hit}, Nearest.BestOf k a score best → (a ++ pieces.flatten).Nodup →
    Nearest.BestOf k (a ++ pieces.flatten) score (collected k score pieces best)
  | [], a, best, h, _ => by rw [List.flatten_nil, List.append_nil]; exact h
  | c :: cs, a, best, h, hn => by
    rw [List.flatten_cons, ← List.append_assoc] at hn ⊢
    have h1 := List.nodup_append.1 (List.nodup_append.1 hn).1
    exact collected_best (h.merge (Nearest.pick_best k score h1.2.1) fun i hi hi' => h1.2.2 i hi i hi' rfl) hn

theorem mayMatter_iff {up : Nat → Int} {k : Nat} {first : List Nat} {best : List Nearest.Hit} {j : Nat} :
    mayMatter up first (Nearest.worst k best) j = true ↔ j ∉ first ∧ ∀ w, Nearest.worst k best = some w → w.score ≤ up j := by
  unfold mayMatter
  cases Nearest.worst k best <;> simp [and_comm]

theorem perTask_pos (n : Nat) : 0 < perTask n := Nat.lt_of_lt_of_le (Nat.zero_lt_succ 16383) (Nat.le_max_left _ _)

/-- **Only what could matter was read, and nothing is missing.** -/
theorem skipping_right {per few n k m : Nat} (hp : 0 < per) {up score : Nat → Int} (h : ∀ j < n, score j ≤ up j) :
    let first := (Nearest.searchTasks per m n up).map (·.id)
    let best := collected k score (chunks few first) []
    collected k score (chunks few (select per n (mayMatter up first (Nearest.worst k best)))) best =
      Nearest.search k n score := by
  intro first best
  have hf := Nearest.search_best m n up
  have e : first = (Nearest.search m n up).map (·.id) :=
    congrArg (List.map (·.id)) (Nearest.searchTasks_eq hp m n up)
  have hfn : first.Nodup := e ▸ Nearest.nodup_ids hf.sorted fun x hx => (hf.real x hx).2
  have hfl : ∀ j ∈ first, j < n := fun j hj => by
    rw [e] at hj
    obtain ⟨x, hx, rfl⟩ := List.mem_map.1 hj
    exact (hf.real x hx).1
  have hb : Nearest.BestOf k first score best := by
    have := collected_best (k := k) (score := score) (pieces := chunks few first) (a := []) (best := [])
      ⟨by simp, by simp, .nil, by simp⟩ (by simpa [chunks_flatten] using hfn)
    simpa [chunks_flatten] using this
  have hr : select per n (mayMatter up first (Nearest.worst k best)) = (List.range n).filter (mayMatter up first (Nearest.worst k best)) :=
    select_eq hp _ _
  rw [hr]
  have hn : (first ++ (List.range n).filter (mayMatter up first (Nearest.worst k best))).Nodup := by
    refine List.nodup_append.2 ⟨hfn, List.nodup_range.sublist List.filter_sublist, fun a ha b hb e => ?_⟩
    exact (mayMatter_iff.1 (List.mem_filter.1 hb).2).1 (e ▸ ha)
  have hall := collected_best (pieces := chunks few ((List.range n).filter (mayMatter up first (Nearest.worst k best)))) hb
    (by simpa [chunks_flatten] using hn)
  rw [chunks_flatten, List.reverse_nil, List.nil_append] at hall
  refine hall.skip hn (fun i hi => ?_) fun i hi hout => ?_
  · rcases List.mem_append.1 hi with h | h
    · exact hfl i h
    · exact List.mem_range.1 (List.mem_filter.1 h).1
  · rw [List.mem_append, List.mem_filter, not_or, not_and, mayMatter_iff, not_and] at hout
    have hm := hout.2 (List.mem_range.2 hi) hout.1
    rw [Classical.not_forall] at hm
    obtain ⟨w, hm⟩ := hm
    rw [Classical.not_imp] at hm
    obtain ⟨hw, hm⟩ := hm
    unfold Nearest.worst at hw
    split at hw
    · next hk =>
      refine ⟨best, Nearest.nodup_of_sorted hb.sorted, hk, fun s hs => ⟨List.mem_append_left _ (hb.real s hs).1,
        (hb.real s hs).2, ?_⟩⟩
      have h1 := h i hi
      have h2 : w.score ≤ s.score := by
        rcases Nearest.before_last hb.sorted hw hs with e | e
        · rw [e]; exact Int.le_refl _
        · unfold Nearest.Hit.Before at e; omega
      omega
    · cases hw

theorem runMemory_picked [Remove RandomAccess es es'] [Member (Abort RandomAccess.Error) es] (v q : Vectors)
    (k i : Nat) (hq : q.dim = v.dim) (f : List Nearest.Hit → Pending es α) : ∀ (ids : List Nat) (best : List Nearest.Hit),
    (∀ j ∈ ids, j < v.count) →
    RandomAccess.runMemory (encode v ++ rest) ((v.layout.picked k q i ids best).bind f) =
      RandomAccess.runMemory (encode v ++ rest) (f (Nearest.pick k (fun j => q.dot i v j) ids best))
  | [], _, _ => rfl
  | j :: ids, best, h => by
    have hj := h j List.mem_cons_self
    rw [picked, Pending.bind_assoc]
    refine (runMemory_rows v j 1 hj _).trans ?_
    rw [runMemory_picked v q k i hq f ids _ fun j' h' => h j' (List.mem_cons_of_mem _ h'),
      dot_cut q v i j 1 hj hq 0 (by omega)]
    rfl

theorem runMemory_collect [Remove (Fetch (List Nat) (List Nearest.Hit)) es es'] [Remove RandomAccess es' es'']
    [Member (Abort RandomAccess.Error) es'] (v q : Vectors) (k i ahead : Nat) (hq : q.dim = v.dim)
    (f : List Nearest.Hit → Pending es α) : ∀ (pieces : List (List Nat)) (best : List Nearest.Hit),
    (∀ j ∈ pieces.flatten, j < v.count) →
    RandomAccess.runMemory (encode v ++ rest) (Fetch.run (es := es) (fun ids => v.layout.picked k q i ids [])
      ((collect k ahead pieces best).bind f)) =
    RandomAccess.runMemory (encode v ++ rest) (Fetch.run (es := es) (fun ids => v.layout.picked k q i ids [])
      (f (collected k (fun j => q.dot i v j) pieces best)))
  | [], _, _ => rfl
  | c :: cs, best, h => by
    rw [List.flatten_cons] at h
    rw [collect, Pending.bind_assoc, Fetch.run_hint, Pending.bind_assoc, Fetch.run_get,
      runMemory_picked v q k i hq _ c [] fun j hj => h j (List.mem_append_left _ hj),
      runMemory_collect v q k i ahead hq f cs _ fun j hj => h j (List.mem_append_right _ hj)]
    rfl

/-- **Skipping rows changes nothing**: with any copy that `Holds`, the search that reads only
the rows that could matter returns what the search in memory returns. -/
theorem runMemory_skipping [Remove (Fetch (List Nat) (List Nearest.Hit)) es es'] [Remove RandomAccess es' es'']
    [Member (Abort RandomAccess.Error) es'] {v : Vectors} {r : Rough} (h : r.Holds v) (q : Vectors) (k m i ahead : Nat)
    (a : Rough.Asked q i) (hq : q.dim = v.dim) :
    RandomAccess.runMemory (encode v ++ rest) (Fetch.run (es := es) (fun ids => v.layout.picked k q i ids [])
      (skipping v.layout.count (r.upper q i a) k m ahead)) = .pure (encode v ++ rest, v.nearest k q i) := by
  have hl : ∀ j ∈ (chunks perFetch ((Nearest.searchTasks (perTask v.count) m v.count (r.upper q i a)).map (·.id))).flatten,
      j < v.count := fun j hj => by
    rw [chunks_flatten, List.reverse_nil, List.nil_append, Nearest.searchTasks_eq (perTask_pos _)] at hj
    obtain ⟨x, hx, rfl⟩ := List.mem_map.1 hj
    exact ((Nearest.search_best _ _ _).real x hx).1
  rw [show v.layout.count = v.count from rfl, skipping, runMemory_collect v q k i ahead hq _ _ _ hl]
  generalize hb : collected k (fun j => q.dot i v j) _ [] = best
  have := runMemory_collect (rest := rest) (es := es) (es' := es') (es'' := es'') v q k i ahead hq .pure
    (chunks perFetch (select (perTask v.count) v.count (mayMatter (r.upper q i a)
      ((Nearest.searchTasks (perTask v.count) m v.count (r.upper q i a)).map (·.id)) (Nearest.worst k best)))) best fun j hj => by
    rw [chunks_flatten, List.reverse_nil, List.nil_append, select_eq (perTask_pos _)] at hj
    exact List.mem_range.1 (List.mem_filter.1 hj).1
  rw [Pending.bind_pure] at this
  refine this.trans ?_
  subst hb
  have := skipping_right (few := perFetch) (k := k) (m := m) (perTask_pos v.count) fun j hj => Rough.upper_ge h q i a hq j hj
  simp only at this
  rw [this]
  rfl

end Layout

/-! ## On a real file -/

/-- An open table. Any number of threads may search it at once. -/
structure OnDisk where
  file : RandomAccess.File
  layout : Layout
  /-- The rough copy, in memory, if the file has one and it is wanted. -/
  rough : Option Rough := none

namespace OnDisk

/-- Perform a program on an open file; its failure is an `IO` error. -/
def perform {α : Type} (f : RandomAccess.File) : Pending [RandomAccess, Abort RandomAccess.Error] α → IO α :=
  (Exec.cons f.io (.cons (e := Abort RandomAccess.Error) (fun (o : AbortOp RandomAccess.Error) => match o with
    | .fail e => throw (.userError e.message)) .nil)).run

/-- Open a table that `Writer` or `encode` made. With `uncached`, each search reads the
drive and leaves the system's memory to others. With `rough`, the file's rough copy, a
quarter of its size, is kept in memory, and searches read few rows. -/
def «open» (path : System.FilePath) (uncached := false) (rough := true) : IO OnDisk := do
  let file ← RandomAccess.File.open path .read uncached
  let layout ← perform file Layout.read
  return { file, layout, rough := ← if rough then perform file layout.readRough else pure none }

def count (t : OnDisk) : Nat := t.layout.count
def dim (t : OnDisk) : Nat := t.layout.dim

/-- Rows `lo … lo + n - 1`, into memory. -/
def rows (t : OnDisk) (lo n : Nat) : IO Vectors := do
  unless lo + n ≤ t.count do throw (.userError s!"rows {lo} to {lo + n} of a table of {t.count}")
  perform t.file (t.layout.rows lo n)

private def fits (t : OnDisk) (q : Vectors) (i : Nat) : IO Unit := do
  unless q.dim = t.dim do throw (.userError s!"a question of {q.dim} numbers, for rows of {t.dim}")
  unless i < q.count do throw (.userError s!"question {i} of {q.count}")

/-- The `k` rows closest to row `i` of `q`, from reading every row. At most `ahead + 1` parts
of `per` rows are in memory at a time. `ahead` is also how many threads can be at work. -/
def nearestOfAll (t : OnDisk) (k : Nat) (q : Vectors) (i : Nat := 0) (ahead : Nat := 8)
    (per : Nat := t.layout.megabyte) : IO (List Nearest.Hit) := do
  t.fits q i
  let per := max 1 per
  let parts ← Ahead.new ahead fun b => perform t.file (t.layout.part k q i per b)
  (Exec.cons parts.io .nil).run (Layout.gather k ahead (t.layout.parts per) 0 [])

/-- The same answer, from reading only the rows that by the copy `r` could be in it. -/
def nearestBy {q : Vectors} {i : Nat} (t : OnDisk) (r : Rough) (a : Rough.Asked q i) (k : Nat) (ahead : Nat := 8)
    (first : Nat := 2 * k) : IO (List Nearest.Hit) := do
  t.fits q i
  let pieces ← Ahead.new ahead fun ids => perform t.file (t.layout.picked k q i ids [])
  (Exec.cons pieces.io .nil).run (Layout.skipping t.count (r.upper q i a) k first ahead)

/-- The `k` rows closest to row `i` of `q`, closest first. With a rough copy only the rows
that could be among them are read; the answer is the same. If `k` is a large share of the
rows, reading all of them in order is quicker. -/
def nearest (t : OnDisk) (k : Nat) (q : Vectors) (i : Nat := 0) (ahead : Nat := 8) : IO (List Nearest.Hit) := do
  match if 16 * k ≤ t.count then t.rough else none, Rough.ask q i with
  | some r, some a => t.nearestBy r a k ahead
  | _, _ => t.nearestOfAll k q i ahead

end OnDisk

/-! ## Making the file -/

/-- A table being written, some rows at a time. It gets its name when it is finished,
and its header last, so what was cut short is never taken for a table. -/
structure Writer where
  file : RandomAccess.File
  path : System.FilePath
  layout : Layout
  /-- The rough copies of the rows so far, piece by piece, or nothing if none is wanted. -/
  rough : Option (Array (Task (Option Rough)))

namespace Writer

private def part (path : System.FilePath) : System.FilePath := path.toString ++ ".part"

/-- With `rough`, a rough copy goes behind the rows, for searches that skip. -/
def new (path : System.FilePath) (dim : Nat) (h : dim < 2 ^ 32 := by decide) (rough := true) : IO Writer :=
  return { file := ← RandomAccess.File.open (part path) .create, path, layout := ⟨dim, 0, h⟩
           rough := if rough && 0 < dim && dim < 2 ^ 24 then some #[] else none }

/-- How many rows one task copies, and how many tasks may be behind. -/
def perCopy : Nat := 1024
def behind : Nat := 16

/-- Write the rows of `v` after those that are there. Use only the `Writer` it returns. -/
def add (w : Writer) (v : Vectors) : IO Writer := do
  unless v.dim = w.layout.dim do throw (.userError s!"rows of {v.dim} numbers, for a table of {w.layout.dim}")
  w.file.pwrite w.layout.size v.bytes
  let mut rough := w.rough
  if let some all := w.rough then
    let mut all := all
    for b in [0:(v.count + perCopy - 1) / perCopy] do
      let lo := b * perCopy
      let n := min perCopy (v.count - lo)
      if h : lo + n ≤ v.count then all := all.push (Task.spawn fun _ => Rough.of (Layout.cut v lo n h))
      if all.size > behind then discard <| IO.wait all[all.size - 1 - behind]!
    rough := some all
  return { w with layout := { w.layout with count := w.layout.count + v.count }, rough }

/-- Put the header on it, wait for the drive, give the file its name, and open it. -/
def finish (w : Writer) (uncached := false) : IO OnDisk := do
  if let some all := w.rough then
    let copies := all.map Task.get
    if copies.all Option.isSome then
      let mut at_ := w.layout.size
      w.file.pwrite at_ Rough.magic
      at_ := at_ + Rough.magic.size
      for c in copies do
        if let some c := c then
          w.file.pwrite at_ c.bytes
          at_ := at_ + c.bytes.size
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

/-- info: 'Ele.Vectors.Layout.runMemory_skipping' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Ele.Vectors.Layout.runMemory_skipping
