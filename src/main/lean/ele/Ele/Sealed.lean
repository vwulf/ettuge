import Ele.Sandbox
import Ele.Cluster

/-!
# Sealed: an Ele program that runs in a container of its own

`Ele.Sandbox` runs other people's code. `Sealed.main` is for our own: a program
that, when started, packs itself into a container image and runs there, with
the permissions its effect row says it needs and no others.

```lean
def report : List String → Pending [Async, Http, Console] UInt32 := …

def main := Sealed.main "report" report fun _ go =>
  Http.withStreams fun s => go (Exec.cons (Http.io s) (Exec.cons Console.io Exec.nil))
```

The row has `Http`, so the container has the network. Take `Http` out of the
row, and the container has none, although nobody edited a setting. That holds
for the whole process: the handlers, the C code they call, and a library that
does something it does not mention.

- **The image** holds the program, the shared libraries it is linked to, and
  nothing else: no shell, no package manager. With the network it also has
  libcurl, which Ele loads by name, and the certificates.
- **Files**: with `Files` in the row, the folder in `ELE_SHARE` is shown at
  `/work`, and is what the handlers get. Without `Files` there is none.
- `prog --permissions` prints what it would run with, and runs nothing.
- `prog --deploy NAME [--replicas N] [--surge N] [-- ARGS…]` runs it on a local
  Kubernetes cluster instead (`Ele.Cluster`), with the network its row says. A
  program with files is refused there, for now.
- **A row with `Sandbox`** compiles, but the program in the container has no
  engine to start others with, so each job is answered with an error.
- Settings from the environment do not go in, nor do keys.

It needs a Linux program, so not one built by a Mac's own `lake build`.
-/

namespace Ele.Sealed

open Sandbox (Host Spec)

/-- Set inside the container. It only says that this is the inside: a program
started with it by hand runs without a container, as any program does. -/
def insideVar : String := Cluster.insideVar

def shareVar : String := "ELE_SHARE"

/-- Where the shared folder is, inside. -/
def work : String := "/work"

/-- The container of a program with permissions `p`. `share` is shown only if
`p` has files. -/
def spec (p : Perms) (h : Host) (name image : String) (share : Option String) (args : List String) : Spec where
  name
  image
  cmd := args
  env := [(insideVar, "1")]
  binds := if p.files = .none then [] else
    share.toList.map fun host => { host, inside := work, write := p.files = .write }
  net := p.net
  -- It is a program and not a job, so it has no clock to beat.
  limits := { cpuSeconds := none, memoryMb := 2048, processes := 512, cpus := 2 }
  user := h.user
  runtime := h.runtime

/-- **A program without the network in its row runs without it.** -/
theorem offline (es : List Sig) [r : RowNeeds es] (hr : r.perms.net = false) (h : Host) (name image : String)
    (share : Option String) (args : List String) :
    ("network", "none") ∈ (spec r.perms h name image share args).options ∧
      ∀ v, ("network", v) ∈ (spec r.perms h name image share args).options → v = "none" :=
  Spec.offline _ hr

/-- **A program without files in its row is shown none**, whatever is asked to
be shared. -/
theorem no_files (es : List Sig) [r : RowNeeds es] (hr : r.perms.files = .none) (h : Host) (name image : String)
    (share : Option String) (args : List String) :
    ∀ v, ("mount", v) ∉ (spec r.perms h name image share args).options := by
  intro v hv
  obtain ⟨b, hb, _⟩ := (Spec.mounts _ v).1 hv
  simp [spec, hr] at hb

/-! ## The image -/

def output (cmd : String) (args : Array String) : IO String := do
  let r ← IO.Process.output { cmd, args }
  if r.exitCode != 0 then throw <| IO.userError s!"{cmd}: {r.stderr.trimAscii}"
  return r.stdout

/-- The files a program loads as it starts, itself left out. -/
def libraries (file : String) : IO (List String) := do
  let out ← output "ldd" #[file]
  -- `libm.so.6 => /lib/libm.so.6 (0x…)`, or `/lib64/ld-linux-x86-64.so.2 (0x…)`.
  return (out.splitOn "\n").filterMap fun l =>
    ((l.splitOn "=> ").getLast!.trimAscii.toString.splitOn " ").head?.filter (·.startsWith "/")

/-- What Ele's `Http` looks for by name when it is first used. -/
def forNetwork : IO (List String) := do
  let cache ← output "/sbin/ldconfig" #["-p"]
  let some curl := (cache.splitOn "\n").findSome? fun l =>
      if (l.splitOn "libcurl.so.4 ").length > 1 || (l.splitOn "libcurl-gnutls.so.4 ").length > 1 then (l.splitOn "=> ")[1]? else none
    | throw <| IO.userError "the program needs the network, and this machine has no libcurl to give it"
  let certs ← ["/etc/ssl/certs/ca-certificates.crt", "/etc/pki/tls/certs/ca-bundle.crt"].filterM fun (f : String) =>
    System.FilePath.pathExists f
  return curl :: (← libraries curl) ++ certs

/-- Packs this program into an image, unless that was done before, and gives
the image's name. The name has a hash of all that is in it. `extra` are more
files to put in, as (here, inside). -/
def image (h : Host) (name : String) (net : Bool) (extra : List (String × String) := []) : IO String := do
  if System.Platform.isOSX || System.Platform.isWindows then
    throw <| IO.userError "only a program built on Linux can be packed into an image"
  let exe := (← IO.appPath).toString
  let more ← if net then forNetwork else pure []
  let files := ((← libraries exe) ++ more).eraseDups
  let sums ← output "sha256sum" (exe :: files ++ extra.map (·.1)).toArray
  let whole ← IO.Process.output { cmd := "sha256sum" } (some sums)
  let tag := s!"ele-sealed/{name}:{whole.stdout.take 16}"
  if (← h.call ["image", "inspect", tag]).exitCode == 0 then return tag
  IO.FS.withTempDir fun dir => do
    let put (src dst : String) : IO Unit := do
      let to : System.FilePath := dir.toString ++ dst
      if let some up := to.parent then IO.FS.createDirAll up
      -- `cp` follows links, so a library is there under the name it is asked for by.
      discard <| output "cp" #["--dereference", src, to.toString]
    put exe "/prog"
    for f in files do put f f
    for (src, dst) in extra do put src dst
    IO.FS.createDirAll (dir / "tmp")
    discard <| output "chmod" #["-R", "a+rX", dir.toString]
    let r ← IO.Process.output { cmd := "sh", args := #["-c",
      "tar -C \"$1\" -cf - . | \"$2\" import --change 'ENTRYPOINT [\"/prog\"]' - \"$3\"", "sh", dir.toString, h.engine, tag] }
    if r.exitCode != 0 then throw <| IO.userError s!"packing the image: {r.stderr.trimAscii}"
  return tag

/-! ## On a cluster -/

/-- A program with permissions `p`, as an app. -/
def app (p : Perms) (name image : String) (args : List String) (replicas surge : Nat) : Cluster.App where
  name; image; args; replicas; surge
  net := p.net

/-- **On a cluster too, a program without the network in its row runs without
it**: its pod's network is cut before it starts, and it has no right to undo that. -/
theorem app_offline (es : List Sig) [r : RowNeeds es] (hr : r.perms.net = false) (name image : String)
    (args : List String) (replicas surge : Nat) :
    (app r.perms name image args replicas surge).spec.first = [Cluster.cut] ∧
      (app r.perms name image args replicas surge).spec.main.rights = [] :=
  ⟨Cluster.App.offline _ hr, rfl⟩

structure Deploy where
  name     : String
  replicas : Nat := 1
  surge    : Nat := 1
  args     : List String := []

def Deploy.parse (d : Deploy) : List String → Option Deploy
  | [] => some d
  | "--replicas" :: n :: as => do parse { d with replicas := ← n.toNat? } as
  | "--surge" :: n :: as => do parse { d with surge := ← n.toNat? } as
  | "--" :: as => some { d with args := as }
  | _ => none

def deploy (p : Perms) (h : Host) (prog : String) (before : List String) (d : Deploy) : IO Unit := do
  if p.files != .none then throw <| IO.userError "this program uses files, and those cannot be had on the cluster yet"
  let site ← Cluster.Site.fromEnv
  site.deploy (app p d.name (← image h prog p.net) (before ++ d.args) d.replicas d.surge)
  IO.println s!"{d.name}: {d.replicas} wanted, {if p.net then "with" else "without"} the network"

/-! ## Running -/

variable {es es' : List Sig}

/-- Run `prog` in a container with the permissions of its row `es`.

`perform folder go` sets the handlers up and calls `go` with them. It runs
inside, and `folder` is what `Files` should be jailed to. `before` are words
that lead a program with several commands to this one. -/
def main (name : String) [r : RowNeeds es] [Remove Async es es'] (prog : List String → Pending es UInt32)
    (perform : System.FilePath → (Exec es' → IO (Option UInt32)) → IO (Option UInt32)) (args : List String)
    (before : List String := []) : IO UInt32 := do
  if (← IO.getEnv insideVar).isSome then
    return (← perform work fun ex => Runtime.run ex (prog args)).getD 1
  let h ← ({ images := [] } : Host).fromEnv
  if let "--deploy" :: app :: rest := args then
    let some d := Deploy.parse { name := app } rest
      | throw <| IO.userError "--deploy NAME [--replicas N] [--surge N] [-- ARGS…]"
    deploy r.perms h name before d
    return 0
  let share ← match (← IO.getEnv shareVar).filter (!·.isEmpty) with
    | some d => if r.perms.files = .none then pure none else do pure (some (← IO.FS.realPath d).toString)
    | none => pure none
  if args == ["--permissions"] then
    let s := spec r.perms h name name share []
    IO.println s!"network: {if r.perms.net then "yes" else "no"}\nfiles: {match r.perms.files with
      | .none => "none" | .read => "read" | .write => "read and write"}"
    IO.println (" ".intercalate s.flags)
    return 0
  if r.perms.files != .none && share.isNone then
    throw <| IO.userError s!"this program uses files: name the folder it may use in {shareVar}"
  if let some d := share then unless Sandbox.plain d do throw <| IO.userError s!"a folder called {repr d} cannot be shared"
  let s := spec r.perms h (← Sandbox.freshName) (← image h name r.perms.net) share (before ++ args)
  let child ← IO.Process.spawn { cmd := h.engine, args := ("run" :: "--rm=true" :: s.argv).toArray }
  try child.wait
  finally h.remove s.name

end Ele.Sealed
