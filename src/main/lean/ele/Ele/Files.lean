import Ele.Abort
import Ele.Runtime

/-!
# Files: the filesystem as an effect, with a jail for agents

Roadmap 3's first interop effect, brought forward because agent tools need it
early. Each operation answers with its outcome as a value; `Files.read` and
the others raise `Abort FilesError` for programs that would rather fail.

| Operation | Answers |
|---|---|
| `read path` | the file's text |
| `write path text` | writes the whole file atomically (a temporary file, then a rename) |
| `list path` | the names in a directory, sorted |
| `stat path` | `none` if nothing is there; else whether it is a directory, and its size |
| `remove path` | removes a file |
| `mkdirs path` | creates a directory and its parents |

## Paths are relative to a root

A path names something under the handler's root, whatever it looks like: a
leading `/` means the root, `.` is dropped, and `..` goes up one level. A
`..` at the root has nowhere to go, so the path is refused (`outside`), not
clamped. `Files.Path.normalize` does this on the text alone, and
`normalize_safe` proves that what it returns has no `..`, `.` or empty
segment, so joining it under the root cannot climb out.

Text is not the whole story: a symbolic link inside the root can point
anywhere. The real handler, `Files.io root`, therefore also resolves the
deepest part of the path that exists (`realPath`) and refuses the operation
if that lands outside the resolved root. This is the jail an agent's file
tools get.

## Handlers

- `Files.runMemory files` keeps the files in a list: the pure model, for
  tests, and the one the laws are about.
- `Files.io root` performs them for real under `root`, jailed as above.
-/

namespace Ele

inductive FilesError where
  /-- Nothing at this path. -/
  | notFound (path : String)
  /-- The path leaves the root, by `..` or through a symbolic link. -/
  | outside (path : String)
  /-- Anything else the system reported. -/
  | io (path : String) (message : String)
  deriving Repr, BEq, Inhabited

namespace Files

structure Stat where
  isDir : Bool
  size  : Nat
  deriving Repr, BEq, Inhabited

end Files

inductive FilesOp where
  | read (path : String)
  | write (path : String) (text : String)
  | list (path : String)
  | stat (path : String)
  | remove (path : String)
  | mkdirs (path : String)

abbrev Files : Sig := { Op := FilesOp, Ret := fun
  | .read _ => Except FilesError String
  | .write _ _ => Except FilesError Unit
  | .list _ => Except FilesError (List String)
  | .stat _ => Except FilesError (Option Files.Stat)
  | .remove _ => Except FilesError Unit
  | .mkdirs _ => Except FilesError Unit }

namespace Files

/-! ## Paths -/

namespace Path

/-- Resolve `.` and `..` in a list of segments, from the root. `none` if a
`..` would climb above the root. -/
def resolve : List String → List String → Option (List String)
  | acc, [] => some acc.reverse
  | acc, s :: rest =>
    if s = "" ∨ s = "." then resolve acc rest
    else if s = ".." then
      match acc with
      | [] => none
      | _ :: up => resolve up rest
    else resolve (s :: acc) rest

/-- The segments a path names under the root, or `none` if it leaves the
root or holds a NUL. -/
def normalize (p : String) : Option (List String) :=
  if p.contains '\x00' then none else resolve [] (p.splitOn "/")

/-- The path as text, relative to the root (`""` is the root itself). -/
def render (segs : List String) : String := "/".intercalate segs

/-- A segment that is safe to join under a root. -/
def Safe (s : String) : Prop := s ≠ "" ∧ s ≠ "." ∧ s ≠ ".."

theorem resolve_safe : ∀ (acc xs : List String) (segs : List String),
    (∀ s ∈ acc, Safe s) → resolve acc xs = some segs → ∀ s ∈ segs, Safe s := by
  intro acc xs
  induction xs generalizing acc with
  | nil =>
    intro segs hacc h s hs
    simp only [resolve, Option.some.injEq] at h
    subst h
    exact hacc s (List.mem_reverse.mp hs)
  | cons x rest ih =>
    intro segs hacc h
    unfold resolve at h
    by_cases h1 : x = "" ∨ x = "."
    · simp only [h1, ite_true] at h; exact ih acc segs hacc h
    · simp only [h1, ite_false] at h
      by_cases h2 : x = ".."
      · simp only [h2, ite_true] at h
        match acc, hacc, h with
        | _ :: up, hacc, h => exact ih up segs (fun s hs => hacc s (List.mem_cons_of_mem _ hs)) h
      · simp only [h2, ite_false] at h
        refine ih (x :: acc) segs ?_ h
        intro s hs
        rcases List.mem_cons.mp hs with rfl | hs
        · exact ⟨fun e => h1 (.inl e), fun e => h1 (.inr e), h2⟩
        · exact hacc s hs

/-- **Normalizing never leaves the jail.** Every segment of a normalized
path is a plain name: not empty, not `.`, not `..`. So the path joined under
any root stays under it (symbolic links aside, which the real handler
checks). -/
theorem normalize_safe (p : String) (segs : List String) (h : normalize p = some segs) :
    ∀ s ∈ segs, Safe s := by
  unfold normalize at h
  split at h
  · cases h
  · exact resolve_safe [] _ segs (fun _ h => nomatch h) h

#guard normalize "a/b/../c" == some ["a", "c"]
#guard normalize "/a/./b/" == some ["a", "b"]
#guard normalize "../etc/passwd" == none
#guard normalize "a/../../b" == none
#guard normalize "" == some []
#guard normalize "a\x00b" == none

end Path

/-! ## Operations -/

variable {es es' : List Sig} {α : Type}

def tryRead [Member Files es] (p : String) : Pending es (Except FilesError String) := send Files (.read p)
def tryWrite [Member Files es] (p text : String) : Pending es (Except FilesError Unit) := send Files (.write p text)
def tryList [Member Files es] (p : String) : Pending es (Except FilesError (List String)) := send Files (.list p)
def stat [Member Files es] (p : String) : Pending es (Except FilesError (Option Stat)) := send Files (.stat p)
def tryRemove [Member Files es] (p : String) : Pending es (Except FilesError Unit) := send Files (.remove p)
def tryMkdirs [Member Files es] (p : String) : Pending es (Except FilesError Unit) := send Files (.mkdirs p)

def read [Member Files es] [Member (Abort FilesError) es] (p : String) : Pending es String :=
  (tryRead p).bind Abort.get
def write [Member Files es] [Member (Abort FilesError) es] (p text : String) : Pending es Unit :=
  (tryWrite p text).bind Abort.get
def list [Member Files es] [Member (Abort FilesError) es] (p : String) : Pending es (List String) :=
  (tryList p).bind Abort.get
def remove [Member Files es] [Member (Abort FilesError) es] (p : String) : Pending es Unit :=
  (tryRemove p).bind Abort.get
def mkdirs [Member Files es] [Member (Abort FilesError) es] (p : String) : Pending es Unit :=
  (tryMkdirs p).bind Abort.get

/-! ## The in-memory handler -/

/-- Files in memory: each file's normalized path and its text. Directories
are implicit: a directory exists if a file is under it, or `mkdirs` made it. -/
structure Memory where
  files : List (String × String) := []
  dirs  : List String := []
  deriving Inhabited

namespace Memory

def put (m : Memory) (k v : String) : Memory :=
  { m with files := (k, v) :: m.files.filter (·.1 != k) }

def isDir (m : Memory) (k : String) : Bool :=
  k == "" || m.dirs.contains k || m.files.any (·.1.startsWith (k ++ "/")) ||
    m.dirs.any (·.startsWith (k ++ "/"))

/-- The names directly under `k`. -/
def children (m : Memory) (k : String) : List String :=
  let pre := if k == "" then "" else k ++ "/"
  let names := (m.files.map (·.1) ++ m.dirs).filterMap fun p =>
    if p.startsWith pre && p != k then ((p.drop pre.length).toString.splitOn "/").head? else none
  (names.eraseDups.toArray.qsort (· < ·)).toList

/-- One operation on the files in memory. -/
def step (m : Memory) : (o : Files.Op) → Memory × Files.Ret o
  | .read p => match Path.normalize p with
    | none => (m, .error (.outside p))
    | some segs => match m.files.lookup (Path.render segs) with
      | some t => (m, .ok t)
      | none => (m, .error (.notFound p))
  | .write p t => match Path.normalize p with
    | none => (m, .error (.outside p))
    | some segs => (m.put (Path.render segs) t, .ok ())
  | .list p => match Path.normalize p with
    | none => (m, .error (.outside p))
    | some segs => let k := Path.render segs
      if m.isDir k then (m, .ok (m.children k)) else (m, .error (.notFound p))
  | .stat p => match Path.normalize p with
    | none => (m, .error (.outside p))
    | some segs => let k := Path.render segs
      match m.files.lookup k with
      | some t => (m, .ok (some { isDir := false, size := t.utf8ByteSize }))
      | none => (m, .ok (if m.isDir k then some { isDir := true, size := 0 } else none))
  | .remove p => match Path.normalize p with
    | none => (m, .error (.outside p))
    | some segs => let k := Path.render segs
      if (m.files.lookup k).isSome then ({ m with files := m.files.filter (·.1 != k) }, .ok ())
      else (m, .error (.notFound p))
  | .mkdirs p => match Path.normalize p with
    | none => (m, .error (.outside p))
    | some segs => ({ m with dirs := Path.render segs :: m.dirs }, .ok ())

end Memory

/-- Keep the files in memory, starting from `init`; returns the final
files with the result. -/
def runMemory [Remove Files es es'] (init : Memory) (x : Pending es α) : Pending es' (Memory × α) :=
  Pending.handleS (e := Files) (fun m a => .pure (m, a))
    (fun m o k => let (m', r) := m.step o; k m' r) init x

/-! ## Laws, on the in-memory model -/

theorem runMemory_write_bind [Remove Files es es'] (m : Memory) (p t : String)
    (k : Except FilesError Unit → Pending es α) :
    runMemory m ((tryWrite p t).bind k) = runMemory (m.step (.write p t)).1 (k (m.step (.write p t)).2) :=
  Pending.handleS_send_bind (e := Files) m (.write p t) k _ _

theorem runMemory_read_bind [Remove Files es es'] (m : Memory) (p : String)
    (k : Except FilesError String → Pending es α) :
    runMemory m ((tryRead p).bind k) = runMemory (m.step (.read p)).1 (k (m.step (.read p)).2) :=
  Pending.handleS_send_bind (e := Files) m (.read p) k _ _

/-- The model: reading a path just written gives what was written. -/
theorem step_write_read (m : Memory) (p t : String) (segs : List String)
    (h : Path.normalize p = some segs) :
    (m.step (.write p t)).1.step (.read p) = ((m.step (.write p t)).1, .ok t) := by
  simp [Memory.step, h, Memory.put]

/-- **Read after write**, through the handler: a program that writes `t` to
a path inside the root and then reads it gets `t`. -/
theorem runMemory_write_read [Remove Files es es'] (m : Memory) (p t : String) (segs : List String)
    (h : Path.normalize p = some segs) (k : Except FilesError String → Pending es α) :
    runMemory m ((tryWrite p t).bind fun _ => (tryRead p).bind k) =
      runMemory (m.step (.write p t)).1 (k (.ok t)) := by
  rw [runMemory_write_bind, runMemory_read_bind, step_write_read m p t segs h]

/-- A path that leaves the root is refused, and nothing changes. -/
theorem step_write_outside (m : Memory) (p t : String) (h : Path.normalize p = none) :
    m.step (.write p t) = (m, .error (.outside p)) := by
  simp [Memory.step, h]

/-! ## The real handler, jailed -/

/-- Whether `p` is `root` or under it, as resolved paths. -/
def within (root p : System.FilePath) : Bool :=
  p.toString == root.toString || p.toString.startsWith (root.toString ++ "/")

/-- The deepest part of `p` that exists, resolved through links. -/
partial def realExisting (p : System.FilePath) : IO System.FilePath := do
  try IO.FS.realPath p
  catch _ =>
    match p.parent with
    | some up => if up == p then pure p else realExisting up
    | none => pure p

/-- The real path that `p` names under `rootReal` (already resolved),
checked to be inside it after following links. -/
def resolveIn (rootReal : System.FilePath) (p : String) : IO (Except FilesError System.FilePath) := do
  match Path.normalize p with
  | none => return .error (.outside p)
  | some segs =>
    let full := segs.foldl (· / ·) rootReal
    if within rootReal (← realExisting full) then return .ok full
    else return .error (.outside p)

/-- Run `act` on the real path for `p`, turning exceptions into
`FilesError`s. -/
def guardIn {β : Type} (rootReal : System.FilePath) (p : String) (act : System.FilePath → IO β) :
    IO (Except FilesError β) := do
  match ← resolveIn rootReal p with
  | .error e => return .error e
  | .ok full =>
    try return .ok (← act full)
    catch e => return .error (match e with
      | .noFileOrDirectory .. => .notFound p
      | _ => .io p (toString e))

/-- Write a file atomically: a temporary file beside it, then a rename. -/
def writeAtomic (full : System.FilePath) (t : String) : IO Unit := do
  let n ← IO.rand 0 1000000000
  let tmp : System.FilePath := full.toString ++ s!".tmp{n}"
  IO.FS.writeFile tmp t
  IO.FS.rename tmp full

def listDir (full : System.FilePath) : IO (List String) := do
  let es ← full.readDir
  return ((es.map (·.fileName)).qsort (· < ·)).toList

def statPath (rootReal : System.FilePath) (p : String) : IO (Except FilesError (Option Stat)) := do
  match ← resolveIn rootReal p with
  | .error e => return .error e
  | .ok full =>
    try
      let m ← full.metadata
      return .ok (some { isDir := m.type == .dir, size := m.byteSize.toNat })
    catch _ => return .ok none

/-- Perform file operations for real under `root`. A path that leaves the
root, as text or through a link, is refused with `outside`. -/
def io (root : System.FilePath) : (o : Files.Op) → IO (Files.Ret o)
  | .read p => do guardIn (← IO.FS.realPath root) p IO.FS.readFile
  | .write p t => do guardIn (← IO.FS.realPath root) p (writeAtomic · t)
  | .list p => do guardIn (← IO.FS.realPath root) p listDir
  | .stat p => do statPath (← IO.FS.realPath root) p
  | .remove p => do guardIn (← IO.FS.realPath root) p IO.FS.removeFile
  | .mkdirs p => do guardIn (← IO.FS.realPath root) p IO.FS.createDirAll

end Files
end Ele
