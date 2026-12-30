import Ele.Files
import Ele.RandomAccess

/-!
# Dataset: a folder of files with a name, to read and never to change

`Files` is a program's own folder. A dataset is somebody else's: the passages
of an encyclopedia, a store of vectors, a model's weights. It has a name, and
the name is in the type:

```lean
def look : Pending [Dataset "wiki", Console] Unit := do
  match ← Dataset.text "wiki" "about.txt" with
  | .ok t => Console.println t
  | .error e => Console.println (repr e).pretty
```

This program can read `wiki`. It has no operation that reads another dataset,
and none that writes. `Ele.Perms` reads the names off the row, and `Ele.Sealed`
has the container show those folders and no others.

| Operation | Answers |
|---|---|
| `text path` | a file's text |
| `bytes path off len` | the bytes there, fewer only at the end of the file |
| `size path` | in bytes |
| `list path` | the names in a directory, sorted |

`Dataset.file name path` lets a program that reads one file at any position
(`RandomAccess`), such as the search in a table of vectors, read it from a dataset.

What a name stands for on this machine or on a cluster is not the program's
business. A file says it (`Ele.Places`).

## Looking before starting

A container engine is told to show the right folders, read only. `check` looks
whether it did, from inside and before the program starts. It reads the
kernel's own list of what is mounted. It is there for what we saw go wrong
on a cluster without any error: a read-only folder with a writable one mounted in it,
a folder that does not exist and is made on the spot, and a folder that is a
link to somebody else's.
-/

namespace Ele

inductive DatasetOp (name : String) where
  | text (path : String)
  | bytes (path : String) (off len : Nat)
  | size (path : String)
  | list (path : String)

/-- Reading the dataset called `name`. -/
abbrev Dataset (name : String) : Sig := { Op := DatasetOp name, Ret := fun
  | .text _ => Except FilesError String
  | .bytes .. => Except FilesError ByteArray
  | .size _ => Except FilesError Nat
  | .list _ => Except FilesError (List String) }

namespace Dataset
variable {es es' : List Sig} {α : Type}

def text (name : String) [Member (Dataset name) es] (path : String) : Pending es (Except FilesError String) :=
  send (Dataset name) (.text path)
def bytes (name : String) [Member (Dataset name) es] (path : String) (off len : Nat) : Pending es (Except FilesError ByteArray) :=
  send (Dataset name) (.bytes path off len)
def size (name : String) [Member (Dataset name) es] (path : String) : Pending es (Except FilesError Nat) :=
  send (Dataset name) (.size path)
def list (name : String) [Member (Dataset name) es] (path : String := "") : Pending es (Except FilesError (List String)) :=
  send (Dataset name) (.list path)

def asFile : FilesError → RandomAccess.Error
  | .notFound p => ⟨s!"there is no {p}"⟩
  | .outside p => ⟨s!"{p} is outside the dataset"⟩
  | .io p m => ⟨s!"{p}: {m}"⟩

/-- Let `x` read one file of a dataset at any position. What it tries to change is refused. -/
def file (name path : String) [Remove RandomAccess es es'] [Member (Dataset name) es'] (x : Pending es α) : Pending es' α :=
  x.handle (e := RandomAccess) .pure fun o k => match o with
    | .read off len => (bytes name path off len).bind fun r => k (r.mapError asFile)
    | .size => (size name path).bind fun r => k (r.mapError asFile)
    | .write .. | .truncate _ | .sync => k (.error ⟨"a dataset is only read"⟩)

/-! ## Handlers -/

/-- Answer from files in memory: for tests. -/
def step (files : List (String × ByteArray)) : (o : (Dataset name).Op) → (Dataset name).Ret o
  | .text p => (get p).bind fun b => match String.fromUTF8? b with
    | some t => .ok t
    | none => .error (.io p "is not text")
  | .bytes p off len => (get p).map (RandomAccess.Bytes.slice · off len)
  | .size p => (get p).map (·.size)
  | .list _ => .ok (files.map (·.1))
where
  get (p : String) : Except FilesError ByteArray := match files.lookup p with
    | some b => .ok b
    | none => .error (.notFound p)

def runMemory {name : String} [Remove (Dataset name) es es'] (files : List (String × ByteArray)) (x : Pending es α) : Pending es' α :=
  x.handle (e := Dataset name) .pure fun o k => k (step files o)

/-- Where a container shows the datasets, each under its name. -/
def root : String := "/data"

/-- Where a container shows this one. -/
def inside (name : String) : String := root ++ "/" ++ name

/-- Read for real, under `folder`. As with `Files`, a path or a link that leaves it is refused. -/
def io {name : String} (folder : System.FilePath := inside name) : (o : (Dataset name).Op) → IO ((Dataset name).Ret o)
  | .text p => at_ p fun f => IO.FS.readFile f
  | .bytes p off len => at_ p fun f => do (← RandomAccess.File.open f).pread off len
  | .size p => at_ p fun f => do (← RandomAccess.File.open f).size
  | .list p => at_ p Files.listDir
where
  at_ {β : Type} (p : String) (act : System.FilePath → IO β) : IO (Except FilesError β) := do
    try Files.guardIn (← IO.FS.realPath folder) p act catch e => return .error (.io p (toString e))

/-! ## What is mounted -/

/-- One line of the kernel's list of mounts, `/proc/self/mountinfo`. -/
structure Mounted where
  /-- Which folder of the drive it shows. -/
  source   : String
  /-- Where it shows it. -/
  at_      : String
  readOnly : Bool
  deriving Repr, BEq

/-- The kernel writes a space in a path as `\040`, and three more characters in the same way. -/
def unescape (s : String) : String :=
  s.replace "\\040" " " |>.replace "\\011" "\t" |>.replace "\\012" "\n" |>.replace "\\134" "\\"

/-- `36 35 98:0 /from /to ro,noatime shared:1 - ext3 /dev/root rw`. The last word speaks of the
whole drive and the sixth of this mount. Either makes it read only. -/
def Mounted.parse (line : String) : Option Mounted :=
  match line.splitOn " " with
  | _ :: _ :: _ :: source :: at_ :: options :: rest =>
    let ro (w : String) := (w.splitOn ",").contains "ro"
    match rest.dropWhile (· != "-") with
    | _ :: _ :: _ :: whole :: _ => some { source := unescape source, at_ := unescape at_, readOnly := ro options || ro whole }
    | _ => none
  | _ => none

/-- Whether this mount can change what is under `root`. -/
def Mounted.here (m : Mounted) : Bool := m.at_ == root || m.at_.startsWith (root ++ "/")

/-- The dataset it belongs to. -/
def Mounted.name (m : Mounted) : String := (((m.at_.drop (root.length + 1)).toString.splitOn "/").headD "")

/-- What is wrong with what is mounted, if `names` are to be there and nothing else. `folders` says for
some of them which folder of the drive it should be. -/
def wrong (names : List String) (folders : List (String × String)) (ms : List Mounted) : Option String :=
  match ms.find? fun m => m.here && !(names.contains m.name && m.readOnly) with
  | some m => some <| if names.contains m.name then s!"{m.at_} can be written to" else s!"{m.at_} is there, and the program did not ask for it"
  | none => names.findSome? fun n =>
    -- Of two mounts in one place the later one is seen.
    match ms.reverse.find? (·.at_ == inside n) with
    | none => some s!"the dataset {n} is not there"
    | some m => match folders.lookup n with
      | some f => if f.isEmpty || m.source == "/" ++ f || m.source.endsWith ("/" ++ f) then none
          else some s!"the dataset {n} should be the folder {f}, and is {m.source}: is there a link in its place?"
      | none => none

/-- **If nothing is wrong, all that is mounted among the datasets is read only and was asked for.** -/
theorem wrong_none {names : List String} {folders : List (String × String)} {ms : List Mounted}
    (h : wrong names folders ms = none) : ∀ m ∈ ms, m.here = true → m.readOnly = true ∧ m.name ∈ names := by
  intro m hm hh
  unfold wrong at h
  split at h
  · cases h
  · next hf =>
    have := List.find?_eq_none.1 hf m hm
    simp only [hh, Bool.true_and, Bool.not_eq_true, Bool.not_eq_false', Bool.and_eq_true, List.contains_iff_mem] at this
    exact ⟨this.2, this.1⟩

/-- **And each one asked for is there.** -/
theorem wrong_none_all {names : List String} {folders : List (String × String)} {ms : List Mounted}
    (h : wrong names folders ms = none) : ∀ n ∈ names, ∃ m ∈ ms, m.at_ = inside n := by
  intro n hn
  unfold wrong at h
  split at h
  · cases h
  · have h := List.findSome?_eq_none_iff.1 h n hn
    split at h
    · cases h
    · next m hf => exact ⟨m, List.mem_reverse.1 (List.mem_of_find?_eq_some hf), by simpa using List.find?_some hf⟩

/-- Look, and say what is wrong. A dataset with nothing in it is taken for a mistake: Kubernetes makes a
folder that is not there. -/
def check (names : List String) (folders : List (String × String)) : IO (Option String) := do
  let lines := (← IO.FS.readFile "/proc/self/mountinfo").splitOn "\n" |>.filter (!·.isEmpty)
  let some ms := lines.mapM Mounted.parse | return some "the list of mounts cannot be read"
  if let some w := wrong names folders ms then return some w
  for n in names do
    try
      if (← System.FilePath.readDir (inside n)).isEmpty then return some s!"the dataset {n} is empty: is its folder the right one?"
    catch e => return some s!"the dataset {n} cannot be read: {e}"
  return none

section Examples
private def ms (l : List String) : List Mounted := l.filterMap Mounted.parse
private def wiki := "1 2 0:43 /shared/wiki /data/wiki ro,relatime - overlay overlay rw,lowerdir=/x"
#guard ms [wiki] == [{ source := "/shared/wiki", at_ := "/data/wiki", readOnly := true }]
#guard (ms ["1 2 0:43 / /a\\040b rw shared:1 master:2 - nfs s:/x ro"]) == [{ source := "/", at_ := "/a b", readOnly := true }]
#guard wrong ["wiki"] [("wiki", "wiki")] (ms [wiki]) == none
-- Seen on a cluster: a drive mounted inside the folder, which `readOnly` leaves as it was.
#guard (wrong ["wiki"] [] (ms [wiki, "3 1 0:180 / /data/wiki/inner rw,relatime - tmpfs tmpfs rw"])) == some "/data/wiki/inner can be written to"
#guard (wrong ["wiki"] [("wiki", "wiki")] (ms ["1 2 0:43 /shared/secret /data/wiki ro - overlay overlay rw"])).isSome
#guard (wrong [] [] (ms [wiki])).isSome && (wrong ["news"] [] (ms [wiki])).isSome && (wrong ["wiki", "news"] [] (ms [wiki])).isSome
#guard wrong [] [] (ms ["1 2 0:43 / /database rw - ext4 d rw"]) == none
end Examples

end Dataset
end Ele
