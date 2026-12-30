import Ele.Parts
import Ele.Vectors

/-!
# Records: a file of byte strings, read by number

For what is too much to keep in memory and is wanted a little at a time: the texts of a
collection, the pages of an index. Record `i` is found through a list of places at the
end of the file, so reading one takes two short reads, and nothing but `count` is in memory.

`runMemory_get` proves that what is read from a file that holds `encode rs` is `rs[i]`.
`Writer` makes such a file a record at a time; that it writes `encode` is tested (`ele-props`).
-/

namespace Ele

open RandomAccess (Bytes.slice)

/-! ## Byte strings, one after another -/

/-- `n` in 8 bytes. -/
def le8 (n : Nat) : ByteArray := ⟨(Vectors.natLE n 8).toArray⟩

/-- The 8 bytes at `at_` as a number. -/
def u64 (b : ByteArray) (at_ : Nat) : Nat := Vectors.ofLE (b.extract at_ (at_ + 8)).data.toList

def flat : List ByteArray → ByteArray
  | [] => .empty
  | r :: rs => r ++ flat rs

theorem size_le8 (n : Nat) : (le8 n).size = 8 := Vectors.length_natLE 8 n

theorem flat_append : ∀ a b : List ByteArray, flat (a ++ b) = flat a ++ flat b
  | [], b => by simp [flat]
  | r :: a, b => by rw [List.cons_append, flat, flat, flat_append a b, ByteArray.append_assoc]

/-- What stands between two others. -/
theorem slice_mid (x y z : ByteArray) (o n : Nat) (ho : o = x.size) (hn : n = y.size) :
    Bytes.slice (x ++ y ++ z) o n = y := by
  subst ho hn
  rw [Bytes.slice, ByteArray.append_assoc]
  have := ByteArray.extract_append_size_add (a := x) (b := y ++ z) (i := 0) (j := y.size)
  rw [Nat.add_zero] at this
  rw [this, ByteArray.extract_append_eq_left rfl]

theorem u64_mid (x z : ByteArray) (n o : Nat) (ho : o = x.size) (h : n < 2 ^ 64) : u64 (x ++ le8 n ++ z) o = n := by
  have := slice_mid x (le8 n) z o 8 ho (size_le8 n).symm
  rw [Bytes.slice] at this
  rw [u64, this]
  exact Vectors.ofLE_natLE 8 n (by omega)

theorem u64_le8 (z : ByteArray) (n : Nat) (h : n < 2 ^ 64) : u64 (le8 n ++ z) 0 = n := by
  have := u64_mid .empty z n 0 rfl h
  rwa [ByteArray.empty_append] at this

theorem size_flat_le8 : ∀ ns : List Nat, (flat (ns.map le8)).size = 8 * ns.length
  | [] => rfl
  | n :: ns => by
    rw [List.map_cons, flat, ByteArray.size_append, size_le8, size_flat_le8 ns, List.length_cons]; omega

namespace Records

def magic : ByteArray := "Elerecs\n".toUTF8

/-- Where each record begins if the first begins at `o`, and where the last one ends. -/
def places (o : Nat) : List ByteArray → List Nat
  | [] => [o]
  | r :: rs => o :: places (o + r.size) rs

def header (count table : Nat) : ByteArray := magic ++ le8 count ++ le8 table

def encode (rs : List ByteArray) : ByteArray :=
  header rs.length (24 + (flat rs).size) ++ flat rs ++ flat ((places 24 rs).map le8)

/-- What has to be known to read a record. -/
structure Layout where
  count : Nat
  /-- Where the places are. -/
  table : Nat
  deriving Repr

namespace Layout
section
variable {es : List Sig} [Member RandomAccess es] [Member (Abort RandomAccess.Error) es]

def read : Pending es Layout :=
  (RandomAccess.read 0 24).bind fun b =>
    if b.extract 0 8 = magic then
      let l : Layout := ⟨u64 b 8, u64 b 16⟩
      RandomAccess.size.bind fun n =>
        if n = l.table + 8 * (l.count + 1) then .pure l
        else RandomAccess.fail "the file of records is not as long as it says: was it cut short?"
    else RandomAccess.fail "not a file of records"

/-- Record `i`. -/
def get (l : Layout) (i : Nat) : Pending es ByteArray :=
  if i < l.count then
    (RandomAccess.read (l.table + 8 * i) 16).bind fun p =>
      let (a, b) := (u64 p 0, u64 p 8)
      (RandomAccess.read a (b - a)).bind fun r =>
        if r.size = b - a then .pure r else RandomAccess.fail "the file of records became shorter while it was read"
  else RandomAccess.fail s!"record {i} of {l.count}"
end
end Layout

def layoutOf (rs : List ByteArray) : Layout := ⟨rs.length, 24 + (flat rs).size⟩

/-! ## The proof -/

theorem size_header (a b : Nat) : (header a b).size = 24 := by
  rw [header, ByteArray.size_append, ByteArray.size_append, size_le8, size_le8]; rfl

theorem length_places : ∀ (rs : List ByteArray) (o : Nat), (places o rs).length = rs.length + 1
  | [], _ => rfl
  | r :: rs, o => by rw [places, List.length_cons, length_places rs, List.length_cons]

theorem places_split : ∀ (a : List ByteArray) (r : ByteArray) (b : List ByteArray) (o : Nat),
    ∃ x z : List Nat, x.length = a.length ∧
      places o (a ++ r :: b) = x ++ (o + (flat a).size) :: (o + (flat a).size + r.size) :: z
  | [], r, b, o => by
    refine ⟨[], (places (o + r.size) b).tail, rfl, ?_⟩
    rw [List.nil_append, places]
    cases b <;> rfl
  | s :: a, r, b, o => by
    obtain ⟨x, z, hx, h⟩ := places_split a r b (o + s.size)
    refine ⟨o :: x, z, by rw [List.length_cons, hx, List.length_cons], ?_⟩
    rw [List.cons_append, places, h, List.cons_append, flat, ByteArray.size_append]
    simp only [Nat.add_assoc]

theorem size_encode (rs : List ByteArray) : (encode rs).size = 24 + (flat rs).size + 8 * (rs.length + 1) := by
  rw [encode, ByteArray.size_append, ByteArray.size_append, size_header, size_flat_le8, length_places]

variable {es es' : List Sig} {α : Type}

theorem runMemory_layout [Remove RandomAccess es es'] [Member (Abort RandomAccess.Error) es] (rs : List ByteArray)
    (h : (encode rs).size < 2 ^ 64) (f : Layout → Pending es α) :
    RandomAccess.runMemory (encode rs) (Layout.read.bind f) = RandomAccess.runMemory (encode rs) (f (layoutOf rs)) := by
  have hs := size_encode rs
  have hm : magic.size = 8 := by decide
  have e : Bytes.slice (encode rs) 0 24 = header rs.length (24 + (flat rs).size) := by
    have := slice_mid .empty (header rs.length (24 + (flat rs).size)) (flat rs ++ flat ((places 24 rs).map le8)) 0 24
      rfl (size_header _ _).symm
    rwa [ByteArray.empty_append, ← ByteArray.append_assoc] at this
  have e0 : (header rs.length (24 + (flat rs).size)).extract 0 8 = magic := by
    rw [header, ByteArray.append_assoc]; exact ByteArray.extract_append_eq_left hm.symm
  have e1 : u64 (header rs.length (24 + (flat rs).size)) 8 = rs.length := u64_mid magic _ _ 8 hm.symm (by omega)
  have e2 : u64 (header rs.length (24 + (flat rs).size)) 16 = 24 + (flat rs).size := by
    have := u64_mid (magic ++ le8 rs.length) .empty (24 + (flat rs).size) 16
      (by rw [ByteArray.size_append, size_le8, hm]) (by omega)
    rwa [ByteArray.append_empty] at this
  rw [Layout.read, Pending.bind_assoc, RandomAccess.runMemory_read, e]
  simp only [e0, ↓reduceIte]
  rw [Pending.bind_assoc, RandomAccess.runMemory_size]
  simp only [e1, e2, hs, ↓reduceIte]
  rfl

/-- **What is read is what was written.** -/
theorem runMemory_get [Remove RandomAccess es es'] [Member (Abort RandomAccess.Error) es] (rs : List ByteArray)
    (h : (encode rs).size < 2 ^ 64) (i : Nat) (hi : i < rs.length) (f : ByteArray → Pending es α) :
    RandomAccess.runMemory (encode rs) (((layoutOf rs).get i).bind f) = RandomAccess.runMemory (encode rs) (f rs[i]) := by
  have hs := size_encode rs
  have split : rs = rs.take i ++ rs[i] :: rs.drop (i + 1) := by
    rw [← List.drop_eq_getElem_cons hi, List.take_append_drop]
  generalize ha : rs.take i = a at split
  generalize rs[i] = r at split ⊢
  generalize rs.drop (i + 1) = b at split
  have hal : a.length = i := by rw [← ha, List.length_take]; omega
  have hfl : flat rs = flat a ++ (r ++ flat b) := by rw [split, flat_append, flat]
  have hfs : (flat rs).size = (flat a).size + (r.size + (flat b).size) := by
    rw [hfl, ByteArray.size_append, ByteArray.size_append]
  obtain ⟨x, z, hx, hp⟩ := places_split a r b 24
  rw [← split] at hp
  -- the two places
  have e1 : Bytes.slice (encode rs) (24 + (flat rs).size + 8 * i) 16 =
      le8 (24 + (flat a).size) ++ le8 (24 + (flat a).size + r.size) := by
    have := slice_mid (header rs.length (24 + (flat rs).size) ++ flat rs ++ flat (x.map le8))
      (le8 (24 + (flat a).size) ++ le8 (24 + (flat a).size + r.size)) (flat (z.map le8)) (24 + (flat rs).size + 8 * i) 16
      (by rw [ByteArray.size_append, ByteArray.size_append, size_header, size_flat_le8, hx, hal])
      (by rw [ByteArray.size_append, size_le8, size_le8])
    rw [encode, hp, List.map_append, List.map_cons, List.map_cons, flat_append, flat, flat]
    simpa only [ByteArray.append_assoc] using this
  have e2 : u64 (le8 (24 + (flat a).size) ++ le8 (24 + (flat a).size + r.size)) 0 = 24 + (flat a).size :=
    u64_le8 _ _ (by omega)
  have e3 : u64 (le8 (24 + (flat a).size) ++ le8 (24 + (flat a).size + r.size)) 8 = 24 + (flat a).size + r.size := by
    have := u64_mid (le8 (24 + (flat a).size)) .empty (24 + (flat a).size + r.size) 8 (size_le8 _).symm (by omega)
    rwa [ByteArray.append_empty] at this
  -- the record
  have e4 : Bytes.slice (encode rs) (24 + (flat a).size) r.size = r := by
    have := slice_mid (header rs.length (24 + (flat rs).size) ++ flat a) r (flat b ++ flat ((places 24 rs).map le8))
      (24 + (flat a).size) r.size (by rw [ByteArray.size_append, size_header]) rfl
    rw [encode]
    generalize flat ((places 24 rs).map le8) = t at *
    generalize header rs.length (24 + (flat rs).size) = d at *
    rw [hfl]
    simpa only [ByteArray.append_assoc] using this
  have hc : i < (layoutOf rs).count := hi
  rw [Layout.get, ite_eq_left hc, Pending.bind_assoc, RandomAccess.runMemory_read]
  simp only [layoutOf, e1, e2, e3]
  rw [Pending.bind_assoc, RandomAccess.runMemory_read, Nat.add_sub_cancel_left, e4]
  simp only [↓reduceIte]
  rfl

end Records

/-! ## On a real file -/

/-- An open file of records. Any number of threads may read it at once. -/
structure Records where
  file : RandomAccess.File
  layout : Records.Layout

namespace Records

def «open» (path : System.FilePath) (uncached := false) : IO Records := do
  let file ← RandomAccess.File.open path .read uncached
  return { file, layout := ← file.perform Layout.read }

def count (r : Records) : Nat := r.layout.count

def get (r : Records) (i : Nat) : IO ByteArray := r.file.perform (r.layout.get i)

/-- A file being written, a record at a time. It gets its name when it is finished, and its
header last, so what was cut short is never taken for a file of records. Only the places are
in memory, 8 bytes a record. -/
structure Writer where
  file : RandomAccess.File
  path : System.FilePath
  count : Nat := 0
  /-- Where the next record goes. -/
  at_ : Nat := 24
  places : ByteArray := le8 24

namespace Writer

private def part (path : System.FilePath) : System.FilePath := path.toString ++ ".part"

def new (path : System.FilePath) : IO Writer :=
  return { file := ← RandomAccess.File.open (part path) .create, path }

/-- Write records after those that are there. Use only the `Writer` it returns. -/
def add (w : Writer) (rs : Array ByteArray) : IO Writer := do
  let { file, path, count, at_, places } := w
  let mut (bytes, at_, places) := (ByteArray.emptyWithCapacity (rs.foldl (· + ·.size) 0), at_, places)
  file.pwrite at_ (rs.foldl (· ++ ·) bytes)
  for r in rs do
    at_ := at_ + r.size
    places := places ++ le8 at_
  return { file, path, count := count + rs.size, at_, places }

/-- A record that was written already. -/
def get (w : Writer) (i : Nat) : IO ByteArray := do
  unless i < w.count do throw (.userError s!"record {i} of {w.count}")
  let a := u64 w.places (8 * i)
  w.file.pread a (u64 w.places (8 * (i + 1)) - a)

/-- Write the places and the header, wait for the drive, give the file its name, and open it. -/
def finish (w : Writer) (uncached := false) : IO Records := do
  w.file.pwrite w.at_ w.places
  w.file.sync
  w.file.pwrite 0 (header w.count w.at_)
  w.file.sync
  IO.FS.rename (part w.path) w.path
  Records.open w.path uncached

end Writer
end Records
end Ele

/-- info: 'Ele.Records.runMemory_get' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Ele.Records.runMemory_get
