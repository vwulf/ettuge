import Ele.Abort

/-!
# RandomAccess: one file, read and written at any position

`Files` reads and writes whole texts by name. A database, an index or a cache
keeps one large binary file open instead and reads small parts of it, from many
threads. Lean's file handles have no seek, so `c/ele_file.c` binds the system's
positional calls.

Two layers:

* `RandomAccess.File`: an open file and its operations in `IO`, for code that
  counts microseconds. A read is one system call and moves no shared position,
  so any number of threads may read at once.
* `RandomAccess`: the same as an effect. `runMemory` is its pure model, which
  the laws are about, and `File.io` performs it on an open file. A program has
  no operation that opens a file, so it can reach only the one it was given.

| Operation | Answers |
|---|---|
| `read off len` | the bytes there, fewer only at the end of the file |
| `write off bytes` | overwrites; past the end the file grows, and a gap reads as zeros |
| `size` | in bytes |
| `truncate n` | makes the file `n` bytes long, with zeros if it was shorter |
| `sync` | returns when what was written is on the drive |

`uncached` opens a file whose reads go to the drive and not to the system's copy
in memory. It is for programs that keep their own (`Ele.Cache`), and for timing
the drive.
-/

namespace Ele
namespace RandomAccess

/-! ## Files, in `IO` -/

opaque FilePointed : NonemptyType
/-- An open file; closed when nothing refers to it. -/
def File : Type := FilePointed.type
instance : Nonempty File := FilePointed.property

inductive Mode where
  /-- Only read a file that exists. -/
  | read
  /-- Read and write a file that exists. -/
  | update
  /-- Read and write an empty file, replacing any that is there. -/
  | create
  deriving Repr, BEq

namespace File

@[extern "ele_file_open"] private opaque openRaw (path : @& String) (mode : Mode) (uncached : Bool) : IO File
@[extern "ele_file_pread"] private opaque preadRaw (f : @& File) (off len : UInt64) : IO ByteArray
@[extern "ele_file_pwrite"] private opaque pwriteRaw (f : @& File) (off : UInt64) (bytes : @& ByteArray) : IO Unit
@[extern "ele_file_truncate"] private opaque truncateRaw (f : @& File) (len : UInt64) : IO Unit
@[extern "ele_file_size"] private opaque sizeRaw (f : @& File) : IO UInt64

def «open» (path : System.FilePath) (mode : Mode := .read) (uncached := false) : IO File :=
  openRaw path.toString mode uncached

/-- Positions past this are refused: the system has no larger ones. -/
def limit : Nat := 2 ^ 63

private def within (n : Nat) : IO Unit :=
  unless n < limit do throw (.userError s!"file position {n} is too large")

/-- `len` bytes at `off`, fewer only at the end of the file. -/
def pread (f : File) (off len : Nat) : IO ByteArray := do
  within off
  preadRaw f off.toUInt64 (min len limit).toUInt64

def pwrite (f : File) (off : Nat) (bytes : ByteArray) : IO Unit := do
  within (off + bytes.size)
  pwriteRaw f off.toUInt64 bytes

def truncate (f : File) (len : Nat) : IO Unit := do
  within len
  truncateRaw f len.toUInt64

def size (f : File) : IO Nat := return (← sizeRaw f).toNat

/-- Wait until what was written is on the drive. -/
@[extern "ele_file_sync"] opaque sync (f : @& File) : IO Unit

end File

/-- What went wrong, as the system says it. -/
structure Error where
  message : String
  deriving Repr, BEq, Inhabited

end RandomAccess

/-! ## The effect -/

inductive RandomAccessOp where
  | read (off len : Nat)
  | write (off : Nat) (bytes : ByteArray)
  | size
  | truncate (len : Nat)
  | sync

abbrev RandomAccess : Sig := { Op := RandomAccessOp, Ret := fun
  | .read _ _ => Except RandomAccess.Error ByteArray
  | .write _ _ => Except RandomAccess.Error Unit
  | .size => Except RandomAccess.Error Nat
  | .truncate _ => Except RandomAccess.Error Unit
  | .sync => Except RandomAccess.Error Unit }

namespace RandomAccess
variable {es es' : List Sig} {α : Type}

def tryRead [Member RandomAccess es] (off len : Nat) : Pending es (Except Error ByteArray) :=
  send RandomAccess (.read off len)
def tryWrite [Member RandomAccess es] (off : Nat) (bytes : ByteArray) : Pending es (Except Error Unit) :=
  send RandomAccess (.write off bytes)
def trySize [Member RandomAccess es] : Pending es (Except Error Nat) := send RandomAccess .size
def tryTruncate [Member RandomAccess es] (len : Nat) : Pending es (Except Error Unit) :=
  send RandomAccess (.truncate len)
def trySync [Member RandomAccess es] : Pending es (Except Error Unit) := send RandomAccess .sync

section
variable [Member RandomAccess es] [Member (Abort Error) es]
def read (off len : Nat) : Pending es ByteArray := (tryRead off len).bind Abort.get
def write (off : Nat) (bytes : ByteArray) : Pending es Unit := (tryWrite off bytes).bind Abort.get
def size : Pending es Nat := trySize.bind Abort.get
def truncate (len : Nat) : Pending es Unit := (tryTruncate len).bind Abort.get
def sync : Pending es Unit := trySync.bind Abort.get
end

/-- Perform the operations on an open file. -/
def File.io (f : File) : (o : RandomAccess.Op) → IO (RandomAccess.Ret o)
  | .read off len => get (f.pread off len)
  | .write off bytes => get (f.pwrite off bytes)
  | .size => get f.size
  | .truncate len => get (f.truncate len)
  | .sync => get f.sync
where
  get {β : Type} (act : IO β) : IO (Except Error β) := do
    try return .ok (← act) catch e => return .error ⟨toString e⟩

/-! ## The model -/

namespace Bytes

/-- `len` bytes at `off`, fewer at the end. -/
def slice (d : ByteArray) (off len : Nat) : ByteArray := d.extract off (off + len)

/-- `b` written over `d` at `off`. Writing nothing changes nothing, wherever it is. -/
def splice (d : ByteArray) (off : Nat) (b : ByteArray) : ByteArray :=
  if b.size = 0 then d
  else
    -- Named here, since `data` copies all of the bytes each time.
    let old := d.data
    let new := b.data
    ⟨Array.ofFn (n := max d.size (off + b.size)) fun i =>
      if off ≤ i.1 ∧ i.1 < off + b.size then new.getD (i.1 - off) 0 else old.getD i.1 0⟩

def resize (d : ByteArray) (n : Nat) : ByteArray :=
  let old := d.data
  ⟨Array.ofFn (n := n) fun i => old.getD i.1 0⟩

/-- **What is written can be read back.** -/
theorem slice_splice (d : ByteArray) (off : Nat) (b : ByteArray) : slice (splice d off b) off b.size = b := by
  unfold slice splice
  apply ByteArray.ext
  split
  · next h =>
    have hb : b.data = #[] := Array.eq_empty_of_size_eq_zero h
    simp [h, hb]
  · apply Array.ext
    · simp [ByteArray.data_extract]; omega
    · intro i h1 h2
      have h4 : i < b.size := h2
      simp [ByteArray.data_extract, h4]

/-- **A write leaves the rest as it was**: reading a part of the file that does
not overlap it gives what it gave before. -/
theorem slice_splice_apart (d : ByteArray) (off : Nat) (b : ByteArray) (o n : Nat) (hd : o + n ≤ d.size)
    (h : o + n ≤ off ∨ off + b.size ≤ o) : slice (splice d off b) o n = slice d o n := by
  unfold slice splice
  split
  · rfl
  · apply ByteArray.ext
    have hd' : o + n ≤ d.data.size := hd
    apply Array.ext
    · simp [ByteArray.data_extract]; omega
    · intro i h1 h2
      have hi : i < n := by simp [ByteArray.data_extract] at h2; omega
      have h5 : ¬ (off ≤ o + i ∧ o + i < off + b.size) := by omega
      have h6 : o + i < d.data.size := by omega
      simp [ByteArray.data_extract, h5, Array.getElem?_eq_getElem h6]

theorem size_splice (d : ByteArray) (off : Nat) (b : ByteArray) (h : b.size ≠ 0) :
    (splice d off b).size = max d.size (off + b.size) := by
  rw [splice, ite_eq_right h]
  exact Array.size_ofFn

end Bytes

/-- One operation on a file held in memory. -/
def step (d : ByteArray) : (o : RandomAccess.Op) → ByteArray × RandomAccess.Ret o
  | .read off len => (d, .ok (Bytes.slice d off len))
  | .write off b => (Bytes.splice d off b, .ok ())
  | .size => (d, .ok d.size)
  | .truncate n => (Bytes.resize d n, .ok ())
  | .sync => (d, .ok ())

/-- Keep the file in memory, starting from `d`; returns it with the result. -/
def runMemory [Remove RandomAccess es es'] (d : ByteArray) (x : Pending es α) : Pending es' (ByteArray × α) :=
  Pending.handleS (e := RandomAccess) (fun d a => .pure (d, a))
    (fun d o k => let (d', r) := step d o; k d' r) d x

/-- **Read after write**, through the handler. -/
theorem runMemory_write_read [Remove RandomAccess es es'] (d : ByteArray) (off : Nat) (b : ByteArray)
    (k : Except Error ByteArray → Pending es α) :
    runMemory d ((tryWrite off b).bind fun _ => (tryRead off b.size).bind k) =
      runMemory (Bytes.splice d off b) (k (.ok b)) := by
  have h1 := Pending.handleS_send_bind (e := RandomAccess) d (.write off b) (fun _ => (tryRead off b.size).bind k)
    (fun d a => .pure (d, a)) (fun d o k => let (d', r) := step d o; k d' r)
  have h2 := Pending.handleS_send_bind (e := RandomAccess) (Bytes.splice d off b) (.read off b.size) k
    (fun d a => .pure (d, a)) (fun d o k => let (d', r) := step d o; k d' r)
  refine h1.trans (h2.trans ?_)
  simp only [step, Bytes.slice_splice]
  rfl

/-- Give up, and say why. -/
def fail [Member (Abort Error) es] (why : String) : Pending es α := Abort.fail (Error.mk why)

theorem runMemory_read [Remove RandomAccess es es'] [Member (Abort Error) es] (d : ByteArray)
    (off len : Nat) (f : ByteArray → Pending es α) :
    runMemory d ((read off len).bind f) =
      runMemory d (f (Bytes.slice d off len)) := by
  rw [read, Pending.bind_assoc]
  exact Pending.handleS_send_bind (e := RandomAccess) d (.read off len) _ _ _

theorem runMemory_size [Remove RandomAccess es es'] [Member (Abort Error) es] (d : ByteArray)
    (f : Nat → Pending es α) :
    runMemory d (size.bind f) = runMemory d (f d.size) := by
  rw [size, Pending.bind_assoc]
  exact Pending.handleS_send_bind (e := RandomAccess) d .size _ _ _

end RandomAccess
end Ele
