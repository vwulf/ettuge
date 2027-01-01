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
- **Datasets**: each `Dataset name` in the row is shown at `/data/<name>`, read
  only. `ELE_PLACES` names a file that says where it is (`Ele.Places`). Before the
  program starts it looks whether that is so, and nothing else is there (`Dataset.check`).
- **Services**: a `Service name` in the row is for a cluster only, so far (`Ele.Cluster`). Here
  the program is refused, rather than given the whole network.
- **Being a service**: so is a `Serve name`. There its pod may be called at one port, and can call nobody for that.
- **Secrets**: a `Secret name` in the row is for a cluster only, too. There is never one in the
  image, the environment or the command line.
- Without `Http` in its row the program also looks whether the network is shut, by sending a
  datagram, and does not start if that works (`Service.check`).
- `prog --permissions` prints what it would run with, and runs nothing.
- `prog --deploy NAME [--replicas N] [--surge N] [--memory MB] [--cpus N] [-- ARGS…]` runs it on a local
  Kubernetes cluster instead (`Ele.Cluster`), with the network, the datasets, the
  services and the secrets its row says. A program with `Files` is refused there, for now.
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
`p` has files, and of the datasets in `here` only those that `p` names. -/
def spec (p : Perms) (h : Host) (name image : String) (share : Option String) (here : List (String × String))
    (args : List String) : Spec where
  name
  image
  cmd := args
  env := [(insideVar, "1")]
  binds := (if p.files = .none then [] else
    share.toList.map fun host => { host, inside := work, write := p.files = .write }) ++
    (here.filter (p.data.contains ·.1)).map fun (n, host) => { host, inside := Dataset.inside n }
  net := p.net
  -- It is a program and not a job, so it has no clock to beat.
  limits := { cpuSeconds := none, memoryMb := 2048, processes := 512, cpus := 2 }
  user := h.user
  runtime := h.runtime

/-- **A program without the network in its row runs without it.** -/
theorem offline (es : List Sig) [r : RowNeeds es] (hr : r.perms.net = false) (h : Host) (name image : String)
    (share : Option String) (here : List (String × String)) (args : List String) :
    ("network", "none") ∈ (spec r.perms h name image share here args).options ∧
      ∀ v, ("network", v) ∈ (spec r.perms h name image share here args).options → v = "none" :=
  Spec.offline _ hr

/-- **A program without files in its row is shown only its datasets**, and those read only,
whatever is asked to be shared and whatever else has a place on this machine. -/
theorem no_files (es : List Sig) [r : RowNeeds es] (hr : r.perms.files = .none) (h : Host) (name image : String)
    (share : Option String) (here : List (String × String)) (args : List String) :
    ∀ v, ("mount", v) ∈ (spec r.perms h name image share here args).options →
      ∃ d ∈ here, d.1 ∈ r.perms.data ∧ v = ({ host := d.2, inside := Dataset.inside d.1 } : Sandbox.Bind).render := by
  intro v hv
  obtain ⟨b, hb, rfl⟩ := (Spec.mounts _ v).1 hv
  simp only [spec, hr, ite_true, List.nil_append, List.mem_map, List.mem_filter, List.contains_iff_mem] at hb
  obtain ⟨d, ⟨hd, hn⟩, rfl⟩ := hb
  exact ⟨d, hd, hn, rfl⟩

/-- **One with neither is shown nothing.** -/
theorem no_data (es : List Sig) [r : RowNeeds es] (hr : r.perms.files = .none) (hd : r.perms.data = []) (h : Host)
    (name image : String) (share : Option String) (here : List (String × String)) (args : List String) :
    ∀ v, ("mount", v) ∉ (spec r.perms h name image share here args).options := by
  intro v hv
  obtain ⟨d, _, hn, _⟩ := no_files es hr h name image share here args v hv
  rw [hd] at hn; cases hn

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

/-- A program with permissions `p`, as an app. Of the datasets, services and secrets that have a place on the
cluster it gets those that `p` names, and of the services in `doors` it is those that `p` says it is. -/
def app (p : Perms) (name image : String) (data : List Shared) (reach : List Cluster.Reached) (keys : List Held) (doors : List Served) (args : List String) (replicas surge : Nat) : Cluster.App where
  name; image; args; replicas; surge
  net := p.net
  data := data.filter (p.data.contains ·.name)
  reach := reach.filter (p.reach.contains ·.name)
  secrets := keys.filter (p.secrets.contains ·.name)
  serves := Cluster.answered (doors.filter (p.serves.contains ·.name))

/-- **On a cluster too, a program with neither the network nor a service in its row, to call or to be, runs without
a network**: its pod's network is cut before it starts, and it has no right to undo that. -/
theorem app_offline (es : List Sig) [r : RowNeeds es] (hr : r.perms.net = false) (hs : r.perms.reach = []) (hv : r.perms.serves = []) (name image : String)
    (data : List Shared) (reach : List Cluster.Reached) (keys : List Held) (doors : List Served) (args : List String) (replicas surge : Nat) :
    (app r.perms name image data reach keys doors args replicas surge).spec.first = [Cluster.cut] ∧
      (app r.perms name image data reach keys doors args replicas surge).spec.main.rights = [] :=
  ⟨Cluster.App.offline _ hr (by simp [app, hs]) (by simp [app, hv, Cluster.answered]), rfl⟩

/-- **Every connection that a program without `Http` can start from its pod goes to a service that its row names**, whatever
other services the cluster has, and also if it is a service itself. `found` says that there is one that it names or is. -/
theorem app_reaches (es : List Sig) [r : RowNeeds es] (hr : r.perms.net = false) (name image : String)
    (data : List Shared) (reach : List Cluster.Reached) (keys : List Held) (doors : List Served) (args : List String) (replicas surge : Nat)
    (found : (∃ w ∈ reach, w.name ∈ r.perms.reach) ∨ ∃ d ∈ doors, d.name ∈ r.perms.serves) :
    ∃ ways ports, (app r.perms name image data reach keys doors args replicas surge).spec.first = [Cluster.gate ways ports] ∧
      (app r.perms name image data reach keys doors args replicas surge).spec.main.rights = [] ∧
      ∀ p : Gate.Packet, p.inner = false → p.starts = true → (Gate.passes (Gate.out ways ports) p = true ↔
        ∃ w ∈ reach, w.name ∈ r.perms.reach ∧ p.tcp = true ∧ p.dest = w.address ∧ p.dport = w.port) := by
  have some : (app r.perms name image data reach keys doors args replicas surge).reach ≠ [] ∨
      (app r.perms name image data reach keys doors args replicas surge).serves ≠ [] := by
    refine found.imp (fun ⟨w, hw, hn⟩ => List.ne_nil_of_mem (a := w) (by simp [app, hw, hn])) fun ⟨d, hd, hn⟩ => ?_
    have : doors.filter (r.perms.serves.contains ·.name) ≠ [] := List.ne_nil_of_mem (a := d) (by simp [hd, hn])
    simpa [app, Cluster.answered] using this
  refine ⟨_, _, Cluster.App.gated _ hr some, rfl, fun p hp hs => ?_⟩
  · rw [Gate.starts _ _ _ hp hs]
    simp only [app, List.mem_map, List.mem_filter, List.contains_iff_mem]
    exact ⟨fun ⟨_, ⟨w, ⟨hw, hn⟩, rfl⟩, h⟩ => ⟨w, hw, hn, h⟩, fun ⟨w, hw, hn, h⟩ => ⟨_, ⟨w, ⟨hw, hn⟩, rfl⟩, h⟩⟩

/-- **If its row is no service either, nothing else leaves at all**, started or not. -/
theorem app_quiet (es : List Sig) [r : RowNeeds es] (hr : r.perms.net = false) (hv : r.perms.serves = []) (name image : String)
    (data : List Shared) (reach : List Cluster.Reached) (keys : List Held) (doors : List Served) (args : List String) (replicas surge : Nat)
    (found : ∃ w ∈ reach, w.name ∈ r.perms.reach) :
    ∃ ways, (app r.perms name image data reach keys doors args replicas surge).spec.first = [Cluster.gate ways []] ∧
      ∀ p : Gate.Packet, p.inner = false → (Gate.passes (Gate.out ways []) p = true ↔
        ∃ w ∈ reach, w.name ∈ r.perms.reach ∧ p.tcp = true ∧ p.dest = w.address ∧ p.dport = w.port) := by
  have none : (app r.perms name image data reach keys doors args replicas surge).serves = [] := by simp [app, hv, Cluster.answered]
  refine ⟨(app r.perms name image data reach keys doors args replicas surge).reach.map Cluster.Reached.way, ?_, fun p hp => ?_⟩
  · have := Cluster.App.gated (app r.perms name image data reach keys doors args replicas surge) hr
      (.inl (by obtain ⟨w, hw, hn⟩ := found; exact List.ne_nil_of_mem (a := w) (by simp [app, hw, hn])))
    rw [none] at this
    exact this
  · rw [Gate.leaves _ _ _ hp]
    simp only [app, List.mem_map, List.mem_filter, List.contains_iff_mem, List.not_mem_nil, false_and, or_false]
    exact ⟨fun ⟨_, ⟨w, ⟨hw, hn⟩, rfl⟩, h⟩ => ⟨w, hw, hn, h⟩, fun ⟨w, hw, hn, h⟩ => ⟨_, ⟨w, ⟨hw, hn⟩, rfl⟩, h⟩⟩

/-- **The services that its app is are those that its row says it is.** -/
theorem app_serves (es : List Sig) [r : RowNeeds es] (name image : String) (data : List Shared)
    (reach : List Cluster.Reached) (keys : List Held) (doors : List Served) (args : List String) (replicas surge : Nat) :
    ∀ s ∈ (app r.perms name image data reach keys doors args replicas surge).serves,
      ∃ d ∈ doors, d.name ∈ r.perms.serves ∧ s.name = d.name ∧ s.service = d.service ∧ s.port = d.port := by
  intro s hs
  simp only [app, Cluster.answered, List.mem_map, Prod.exists] at hs
  obtain ⟨d, i, hd, rfl⟩ := hs
  have hd := List.fst_mem_of_mem_zipIdx hd
  simp only [List.mem_filter, List.contains_iff_mem] at hd
  exact ⟨d, hd.1, hd.2, rfl, rfl, rfl⟩

/-- **Its pod shows the program the datasets that its row names, and nothing else**, whatever other
datasets the cluster has. `Places.require` stops the program if one that it names has no place. -/
theorem app_shows (es : List Sig) [r : RowNeeds es] (name image : String) (data : List Shared)
    (reach : List Cluster.Reached) (keys : List Held) (doors : List Served) (args : List String) (replicas surge : Nat) (m : Cluster.Mount) :
    m ∈ (app r.perms name image data reach keys doors args replicas surge).spec.main.mounts ↔
      ∃ d ∈ data, d.name ∈ r.perms.data ∧ m = { claim := d.claim, folder := d.folder, inside := Dataset.inside d.name } := by
  simp [Cluster.App.shows_only, app, and_assoc]

/-- And it asks for no volume but theirs. -/
theorem app_claims (es : List Sig) [r : RowNeeds es] (name image : String) (data : List Shared)
    (reach : List Cluster.Reached) (keys : List Held) (doors : List Served) (args : List String) (replicas surge : Nat) : ∀ c ∈ (app r.perms name image data reach keys doors args replicas surge).spec.claims,
      ∃ d ∈ data, d.name ∈ r.perms.data ∧ d.claim = c := by
  intro c hc
  obtain ⟨d, hd, hc⟩ := Cluster.App.claims_only _ c hc
  simp only [app, List.mem_filter, List.contains_iff_mem] at hd
  exact ⟨d, hd.1, hd.2, hc⟩

/-- **Its pod asks for the secrets that its row names and no others**, whatever others have a place. -/
theorem app_holds (es : List Sig) [r : RowNeeds es] (name image : String) (data : List Shared)
    (reach : List Cluster.Reached) (keys : List Held) (doors : List Served) (args : List String) (replicas surge : Nat) (h : Held) :
    h ∈ (app r.perms name image data reach keys doors args replicas surge).spec.secrets ↔ h ∈ keys ∧ h.name ∈ r.perms.secrets := by
  rw [(Cluster.App.holds_only _).1]
  simp [app]

/-- What `Dataset.check`, `Secret.check` and `Service.check` say, in this order. -/
def check (p : Perms) (folders : List (String × String)) : IO (Option String) := do
  if let some w ← Dataset.check p.data folders then return some w
  if let some w ← Secret.check p.secrets then return some w
  if p.net then return none else Service.check p.reach

structure Deploy where
  name     : String
  replicas : Nat := 1
  surge    : Nat := 1
  memoryMb : Nat := 2048
  cpus     : Nat := 2
  args     : List String := []

def Deploy.parse (d : Deploy) : List String → Option Deploy
  | [] => some d
  | "--replicas" :: n :: as => do parse { d with replicas := ← n.toNat? } as
  | "--surge" :: n :: as => do parse { d with surge := ← n.toNat? } as
  | "--memory" :: n :: as => do parse { d with memoryMb := max 1 (← n.toNat?) } as
  | "--cpus" :: n :: as => do parse { d with cpus := max 1 (← n.toNat?) } as
  | "--" :: as => some { d with args := as }
  | _ => none

def deploy (p : Perms) (h : Host) (prog : String) (before : List String) (d : Deploy) : IO Unit := do
  if p.files != .none then throw <| IO.userError "this program uses files, and those cannot be had on the cluster yet"
  let places ← Places.load (p.data ++ p.reach ++ p.secrets ++ p.serves)
  Places.require p.data (places.cluster.map (·.name)) "on the cluster"
  Places.require p.reach (places.services.map (·.name)) "on the cluster" "service"
  Places.require p.serves (places.services.map (·.name)) "on the cluster" "service"
  Places.require p.secrets (places.secrets.map (·.name)) "on the cluster" "secret"
  let site ← Cluster.Site.fromEnv
  let reach ← site.find (places.services.filter (p.reach.contains ·.name))
  -- Its limits change nothing of what it may touch (`App.sized_same`).
  site.deploy ((app p d.name (← image h prog (p.net || !p.reach.isEmpty)) places.cluster reach places.secrets places.services (before ++ d.args) d.replicas d.surge).sized d.memoryMb d.cpus)
  IO.println s!"{d.name}: {d.replicas} wanted, {if p.net then "with" else "without"} the network{if p.data.isEmpty then "" else ", reading " ++ ", ".intercalate p.data}{
    if p.reach.isEmpty then "" else ", speaking to " ++ ", ".intercalate p.reach}{
    if p.serves.isEmpty then "" else ", answering as " ++ ", ".intercalate p.serves}{
    if p.secrets.isEmpty then "" else ", with the secrets " ++ ", ".intercalate p.secrets}"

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
    let folders ← match ← IO.getEnv Cluster.foldersVar with
      | some t => Cluster.orThrow (Service.readPairs t)
      | none => pure []
    if let some w ← check r.perms folders then
      IO.eprintln s!"not started: {w}"
      return 3
    return (← perform work fun ex => Runtime.run ex (prog args)).getD 1
  let h ← ({ images := [] } : Host).fromEnv
  if let "--deploy" :: app :: rest := args then
    let some d := Deploy.parse { name := app } rest
      | throw <| IO.userError "--deploy NAME [--replicas N] [--surge N] [--memory MB] [--cpus N] [-- ARGS…]"
    deploy r.perms h name before d
    return 0
  let share ← match (← IO.getEnv shareVar).filter (!·.isEmpty) with
    | some d => if r.perms.files = .none then pure none else do pure (some (← IO.FS.realPath d).toString)
    | none => pure none
  if args == ["--permissions"] then
    let s := spec r.perms h name name share [] []
    IO.println s!"network: {if r.perms.net then "yes" else "no"}\nfiles: {match r.perms.files with
      | .none => "none" | .read => "read" | .write => "read and write"}\ndatasets: {if r.perms.data.isEmpty then "none" else ", ".intercalate r.perms.data}\nservices: {if r.perms.reach.isEmpty then "none" else ", ".intercalate r.perms.reach}\nsecrets: {if r.perms.secrets.isEmpty then "none" else ", ".intercalate r.perms.secrets}\nanswers as: {if r.perms.serves.isEmpty then "nobody" else ", ".intercalate r.perms.serves}"
    IO.println (" ".intercalate s.flags)
    return 0
  unless r.perms.reach.isEmpty do
    throw <| IO.userError s!"this program speaks to {", ".intercalate r.perms.reach}, and it can be held to that only on a cluster: --deploy NAME"
  unless r.perms.serves.isEmpty do
    throw <| IO.userError s!"this program is the service {", ".intercalate r.perms.serves}, and can be that only on a cluster: --deploy NAME"
  unless r.perms.secrets.isEmpty do
    throw <| IO.userError s!"this program needs the secrets {", ".intercalate r.perms.secrets}, and is given them only on a cluster: --deploy NAME"
  if r.perms.files != .none && share.isNone then
    throw <| IO.userError s!"this program uses files: name the folder it may use in {shareVar}"
  if let some d := share then unless Sandbox.plain d do throw <| IO.userError s!"a folder called {repr d} cannot be shared"
  let places ← Places.load r.perms.data
  Places.require r.perms.data (places.here.map (·.1)) "on this machine"
  let here ← (places.here.filter (r.perms.data.contains ·.1)).mapM fun (n, d) => do
    let real ← try IO.FS.realPath d catch e => throw <| IO.userError s!"the dataset {n}: {e}"
    unless ← real.isDir do throw <| IO.userError s!"the dataset {n} is not a folder: {d}"
    unless Sandbox.plain real.toString do throw <| IO.userError s!"a folder called {repr real.toString} cannot be shown"
    return (n, real.toString)
  let s := spec r.perms h (← Sandbox.freshName) (← image h name r.perms.net) share here (before ++ args)
  let child ← IO.Process.spawn { cmd := h.engine, args := ("run" :: "--rm=true" :: s.argv).toArray }
  try child.wait
  finally h.remove s.name

end Ele.Sealed
