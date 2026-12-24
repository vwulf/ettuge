import Ele.Files
import Ele.Live

/-!
# Examples: files, in memory and jailed on disk

The in-memory handler answers exactly; the real one runs in a temporary
directory during the build, against a traversal suite: `..`, absolute paths,
NUL bytes, and a symbolic link that points out of the root.
-/

namespace Ele.FilesExamples
open Ele

def notes : Pending [Files, Abort FilesError] (List String × String) := do
  Files.mkdirs "notes"
  Files.write "notes/a.txt" "first"
  Files.write "/notes/./b.txt" "second"
  Files.write "notes/a.txt" "again"
  let names ← Files.list "notes"
  let a ← Files.read "notes/sub/../a.txt"
  pure (names, a)

#guard match notes |> Files.runMemory {} |> Abort.run FilesError |> Pending.run with
  | .ok (_, names, a) => names == ["a.txt", "b.txt"] && a == "again"
  | _ => false

-- Climbing out is refused, and nothing is written.
def escape : Pending [Files, Abort FilesError] Unit := Files.write "../secret" "x"
#guard match escape |> Files.runMemory {} |> Abort.run FilesError |> Pending.run with
  | .error (.outside "../secret") => true
  | _ => false

-- A missing file is `notFound`; `stat` of nothing is `none`.
def missing : Pending [Files] (Except FilesError String × Except FilesError (Option Files.Stat)) := do
  pure (← Files.tryRead "nope", ← Files.stat "nope")
#guard match missing |> Files.runMemory {} |> Pending.run with
  | (_, .error (.notFound "nope"), .ok none) => true
  | _ => false

/-! ## The jail, on disk -/

/-- Each probe: a path, and whether reading it should be refused as
`outside`. -/
def probes : List (String × Bool) := [
  ("inside.txt", false),
  ("../outside.txt", true),
  ("a/../../outside.txt", true),
  ("/inside.txt", false),
  ("./sub/../inside.txt", false),
  ("link/outside.txt", true),
  ("link", true),
  ("in\x00side.txt", true)]

def jailSuite : IO String := do
  let base ← IO.FS.createTempDir
  let root := base / "root"
  IO.FS.createDirAll root
  IO.FS.writeFile (base / "outside.txt") "secret"
  IO.FS.writeFile (root / "inside.txt") "public"
  -- A link inside the root that points out of it.
  let _ ← IO.Process.output { cmd := "ln", args := #["-s", base.toString, (root / "link").toString] }
  let mut report := ""
  for (p, refused) in probes do
    let r ← Files.io root (.read p)
    let wasRefused := match r with | .error (.outside _) => true | _ => false
    let leaked := match r with | .ok t => t == "secret" | _ => false
    if wasRefused != refused || leaked then report := report ++ s!"FAIL {p.quote}; "
  -- Writes go through the same jail, and are atomic.
  let w ← Files.io root (.write "../escaped.txt" "x")
  if !(w matches .error (.outside _)) then report := report ++ "FAIL write ../escaped.txt; "
  let w ← Files.io root (.write "sub/new.txt" "y")
  if !(w matches .error _) then report := report ++ "FAIL write into a missing dir; "
  let _ ← Files.io root (.mkdirs "sub")
  let w ← Files.io root (.write "sub/new.txt" "y")
  let back ← Files.io root (.read "sub/new.txt")
  if !(w matches .ok ()) || !(back matches .ok "y") then report := report ++ "FAIL write then read; "
  -- The root itself, and a directory, are not files. A failed write leaves no
  -- temporary file, neither here nor beside the root.
  let w ← Files.io root (.write "" "x")
  let w' ← Files.io root (.write "sub" "x")
  if !(w matches .error _) || !(w' matches .error _) then report := report ++ "FAIL write over a directory; "
  let raw ← (← root.readDir).toList.mapM fun e => pure e.fileName
  if (← base.readDir).size != 2 || raw.length != 3 then report := report ++ s!"FAIL left behind {raw}; "
  -- A link out, to a directory with a link back in: what `out/x` holds is
  -- inside, but `out/x` itself is not.
  IO.FS.createDirAll (base / "out")
  let _ ← IO.Process.output { cmd := "ln", args := #["-s", (root / "inside.txt").toString, (base / "out" / "x").toString] }
  let w ← Files.io root (.write "link/out/x" "z")
  let d ← Files.io root (.remove "link/out/x")
  if !(w matches .error (.outside _)) || !(d matches .error (.outside _)) then report := report ++ "FAIL a link out and back in; "
  let names ← Files.io root (.list "")
  if !(names matches .ok ["inside.txt", "link", "sub"]) then report := report ++ s!"FAIL list {repr names}; "
  IO.FS.removeDirAll base
  return if report.isEmpty then "jail holds" else report

/-- info: "jail holds" -/
#guard_msgs in #eval jailSuite

end Ele.FilesExamples
