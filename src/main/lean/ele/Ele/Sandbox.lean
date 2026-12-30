import Ele.Perms

/-!
# Sandbox: run code nobody has checked, in a container

An agent writes a script, or a model writes a proof, and it has to be run to
be of use. `Sandbox p` is the effect of running such code in a container that
allows no more than `p`, a `Perms`. `p` is in the type, so it is in the row:
a program with `Sandbox {}` in its row has no way to run code that can reach
the network or a file, whatever a model talks it into.

```lean
def tryIt [Member (Sandbox {}) es] (script : String) :=
  Sandbox.run {} { image := "python:3-slim", cmd := ["python3", "-c", script] }
```

## Two layers

| Layer | What it stops | How sure |
|---|---|---|
| the type | a program that asks for more than its row says | proved below, and in `Ele.Perms` |
| the container | the code inside, which Lean never saw | the container engine's word |

What is proved about the second layer is what it is *told*: from the
permissions to the options on the engine's command line. Without the network
the options say `--network=none` and nothing else about networks
(`offline`). Without files the only folders are the handler's own tools, read
only (`no_files`, `tools_read_only`). No option outside a short list is ever
given, so none that opens the container up (`options_known`), and the code,
its arguments and its input never become options (`argv_split`). A
folder's name cannot smuggle in another setting (`Bind.fields_render`).

That the engine then keeps its word is trusted, and tried by the escape
attempts of `ele-sandbox selftest`.

## How strong the container is

By default the engine shares the host's Linux kernel with the code inside, so
a hole in the kernel is a way out. `runtime := some "runsc"` puts gVisor's
kernel in between, and is the one to use for code that may be hostile. On a
Mac, Docker runs its containers inside a virtual machine already.

If there is no engine, or the image is not there, the answer is an error. The
code is never run without a container instead.
-/

namespace Ele

namespace Sandbox

/-- A folder a job wants to see. -/
structure Mount where
  /-- Which folder, under the handler's root, as in `Ele.Files`. -/
  folder : String
  /-- Where the code finds it. -/
  inside : String := "/work"
  write  : Bool := false
  deriving Repr, BEq, Inhabited

structure Limits where
  /-- From the start of the container to its end, by the clock. -/
  wallMs      : Nat := 10000
  /-- Of processor time, for each process. The kernel counts it, so it holds
  even if the program that started the container is gone. -/
  cpuSeconds  : Option Nat := some 60
  cpus        : Nat := 1
  memoryMb    : Nat := 512
  /-- Of `/tmp`, which is in memory. -/
  tmpMb       : Nat := 64
  processes   : Nat := 64
  /-- Of standard output, and of standard error. -/
  outputBytes : Nat := 1000000
  deriving Repr, BEq, Inhabited

/-- Code to run, and what it is given. -/
structure Job where
  image  : String
  cmd    : List String
  stdin  : String := ""
  env    : List (String × String) := []
  mounts : List Mount := []
  net    : Bool := false
  limits : Limits := {}
  deriving Repr, BEq, Inhabited

/-- What a job asks for. -/
def Job.perms (j : Job) : Perms where
  net := j.net
  files := if j.mounts.any (·.write) then .write else if j.mounts.isEmpty then .none else .read

inductive Ended where
  | exited (code : Nat)
  /-- Over `wallMs`, and killed. -/
  | timedOut
  /-- Over `memoryMb`, and killed. -/
  | outOfMemory
  /-- Over `outputBytes`, and killed. -/
  | tooMuchOutput
  deriving Repr, BEq, Inhabited

structure Outcome where
  ended  : Ended
  stdout : String := ""
  stderr : String := ""
  deriving Repr, BEq, Inhabited

def Outcome.ok (o : Outcome) : Bool := o.ended == .exited 0

/-- Why a job did not run at all. What went wrong inside is an `Outcome`. -/
inductive Refused where
  /-- It asks for more than it is allowed. -/
  | notAllowed (what : String)
  /-- The container engine is missing, or could not start it. -/
  | engine (message : String)
  deriving Repr, BEq, Inhabited

instance : ToString Refused := ⟨fun
  | .notAllowed w => s!"not allowed: {w}"
  | .engine m => s!"the container engine: {m}"⟩

/-- A job that stays within `p`. -/
structure Ask (p : Perms) where
  job    : Job
  within : job.perms ≤ p

end Sandbox

/-- Running code in a container that allows no more than `p`. -/
abbrev Sandbox (p : Perms) : Sig :=
  { Op := Sandbox.Ask p, Ret := fun _ => Except Sandbox.Refused Sandbox.Outcome }

/-- What the code may touch, the program that runs it needs. -/
instance {p : Perms} : Needs (Sandbox p) := ⟨p, fun a => a.job.perms, fun a => a.within⟩

namespace Sandbox

variable {es es' : List Sig} {α : Type} {p : Perms}

/-- Run a job whose permissions are known as this compiles, although its command
may not be. One that asks for too much is a type error. -/
def run (p : Perms) [Member (Sandbox p) es] (job : Job) (within : job.perms ≤ p := by exact of_decide_eq_true rfl) :
    Pending es (Except Refused Outcome) := send (Sandbox p) ⟨job, within⟩

/-- Run a job that was put together at run time, by a model say. One that asks
for too much is refused, and nothing is run. -/
def tryRun (p : Perms) [Member (Sandbox p) es] (job : Job) : Pending es (Except Refused Outcome) :=
  if h : job.perms ≤ p then send (Sandbox p) ⟨job, h⟩
  else .pure (.error (.notAllowed (if job.net && !p.net then "the network" else "these files")))

/-- Answer with a function instead of running anything: for tests. -/
def runWith [Remove (Sandbox p) es es'] (f : Job → Except Refused Outcome) (x : Pending es α) : Pending es' α :=
  x.handle (e := Sandbox p) .pure (fun a k => k (f a.job))

theorem runWith_run_bind [Remove (Sandbox p) es es'] (f : Job → Except Refused Outcome) (job : Job)
    (h : job.perms ≤ p) (k : Except Refused Outcome → Pending es α) :
    runWith (p := p) f ((run p job h).bind k) = runWith (p := p) f (k (f job)) :=
  Pending.handle_send_bind (e := Sandbox p) ⟨job, h⟩ k _ _

/-- **A job that asks for too much never reaches the handler.** -/
theorem tryRun_refused [Member (Sandbox p) es] (job : Job) (h : ¬ job.perms ≤ p) :
    ∃ what, (tryRun p job : Pending es _) = .pure (.error (.notAllowed what)) := by
  simp only [tryRun, h, dite_false]; exact ⟨_, rfl⟩

/-! ## From a job to the engine's options -/

/-- A folder of this machine, and where the container shows it. -/
structure Bind where
  host   : String
  inside : String
  write  : Bool := false
  deriving Repr, BEq

/-- A path that can stand in the engine's `--mount`, whose settings are
separated by commas, and quoted. -/
def plain (s : String) : Bool := s.startsWith "/" && s.toList.all fun c => c != ',' && c != '"' && 32 ≤ c.toNat

def Bind.fields (b : Bind) : List String :=
  ["type=bind", "source=" ++ b.host, "target=" ++ b.inside] ++ if b.write then [] else ["readonly"]

def Bind.render (b : Bind) : String := ",".intercalate b.fields

/-- All that decides how a container is started. -/
structure Spec where
  name    : String
  image   : String
  cmd     : List String
  env     : List (String × String) := []
  binds   : List Bind := []
  net     : Bool := false
  limits  : Limits := {}
  user    : String := "65534:65534"
  runtime : Option String := none
  labels  : List String := []

/-- The options that say what the container may do. They are kept as names and
values, so that what is proved is about names, and `argv` writes each as one
argument, `--name=value`: a value can hold anything and is still one value. -/
def Spec.options (s : Spec) : List (String × String) :=
  [("name", s.name),
   ("interactive", "true"),
   ("pull", "never"),
   ("log-driver", "none"),
   ("network", if s.net then "bridge" else "none"),
   ("read-only", "true"),
   ("tmpfs", s!"/tmp:rw,nosuid,nodev,mode=1777,size={s.limits.tmpMb}m"),
   ("cap-drop", "ALL"),
   ("security-opt", "no-new-privileges"),
   ("user", s.user),
   ("pids-limit", toString s.limits.processes),
   ("memory", s!"{s.limits.memoryMb}m"),
   ("memory-swap", s!"{s.limits.memoryMb}m"),
   ("cpus", toString s.limits.cpus),
   ("ulimit", "core=0"),
   ("init", "true")]
  ++ s.limits.cpuSeconds.toList.map (("ulimit", s!"cpu={·}"))
  ++ s.runtime.toList.map ("runtime", ·)
  ++ s.labels.map ("label", ·)
  ++ s.env.map (fun (k, v) => ("env", k ++ "=" ++ v))
  ++ s.binds.map (("mount", ·.render))

/-- The options as arguments. -/
def Spec.flags (s : Spec) : List String := s.options.map fun (k, v) => "--" ++ k ++ "=" ++ v

/-- The arguments of the engine's `create` and `run`: options, then the image,
then the command. The engine reads no options after the image. -/
def Spec.argv (s : Spec) : List String := s.flags ++ s.image :: s.cmd

/-- An image's name that is not an option, nor empty. -/
def imageOk (s : String) : Bool := !s.startsWith "-" && !s.isEmpty

/-! ### What the options say -/

/-- Every option this module can give. `privileged`, `device`, `cap-add`,
`volume`, `pid`, `userns` and the rest are not among them. -/
def known : List String :=
  ["name", "interactive", "pull", "log-driver", "network", "read-only", "tmpfs", "cap-drop", "security-opt", "user",
   "pids-limit", "memory", "memory-swap", "cpus", "ulimit", "init", "runtime", "label", "env", "mount"]

theorem Spec.options_known (s : Spec) : ∀ o ∈ s.options, o.1 ∈ known := by
  intro o ho
  simp only [Spec.options, List.mem_append, List.mem_cons, List.mem_map, List.not_mem_nil, or_false] at ho
  rcases ho with ((((h | ⟨_, _, rfl⟩) | ⟨_, _, rfl⟩) | ⟨_, _, rfl⟩) | ⟨_, _, rfl⟩) | ⟨_, _, rfl⟩
  · rcases h with rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl <;>
      simp [known]
  all_goals simp [known]

/-- **Without the network, the options say so**, and say nothing else about
networks. -/
theorem Spec.offline (s : Spec) (h : s.net = false) :
    ("network", "none") ∈ s.options ∧ ∀ v, ("network", v) ∈ s.options → v = "none" := by
  constructor
  · simp [Spec.options, h]
  · intro v hv
    simpa [Spec.options, h] using hv

/-- **The folders shown are the ones in `binds`**, and there is no other option
that shows one. -/
theorem Spec.mounts (s : Spec) (v : String) : ("mount", v) ∈ s.options ↔ ∃ b ∈ s.binds, b.render = v := by
  simp [Spec.options]

/-- **The code never becomes an option**: the options are the same whatever is
run, and end where the image's name stands. -/
theorem Spec.argv_split (s : Spec) (cmd : List String) :
    ({ s with cmd } : Spec).argv = s.flags ++ s.image :: cmd := rfl

/-! ### A folder's name is only a name -/

theorem splitOn_append (a : Char) (l r : List Char) (h : a ∉ l) :
    (l ++ a :: r).splitOn a = l :: r.splitOn a := by
  induction l with
  | nil => simp [List.splitOn_cons_eq_ite_modifyHead]
  | cons c l ih =>
    have hc : c ≠ a := fun e => h (by simp [e])
    have hl : a ∉ l := fun e => h (by simp [e])
    rw [List.cons_append, List.splitOn_cons_eq_ite_modifyHead, ih hl]
    simp [hc]

theorem splitOn_none (a : Char) (l : List Char) (h : a ∉ l) : l.splitOn a = [l] := by
  induction l with
  | nil => rfl
  | cons c l ih =>
    have hc : c ≠ a := fun e => h (by simp [e])
    have hl : a ∉ l := fun e => h (by simp [e])
    rw [List.splitOn_cons_eq_ite_modifyHead, ih hl]
    simp [hc]

theorem plain_no_comma {s : String} (h : plain s = true) : ',' ∉ s.toList := by
  intro hc
  simp only [plain, Bool.and_eq_true, List.all_eq_true] at h
  exact absurd (h.2 _ hc) (by decide)

/-- **A mount says what its `Bind` says**: read back at the commas, it has the
settings it was written from, so a folder called `x,readonly=false` cannot
exist here, and no other name adds a setting. -/
theorem Bind.fields_render (b : Bind) (hh : plain b.host = true) (hi : plain b.inside = true) :
    b.render.toList.splitOn ',' = b.fields.map String.toList := by
  have h1 : ',' ∉ "type=bind".toList := by decide
  have h2 : ',' ∉ ("source=" ++ b.host).toList := by
    rw [String.toList_append, List.mem_append]
    exact fun h => h.elim (by decide) (plain_no_comma hh)
  have h3 : ',' ∉ ("target=" ++ b.inside).toList := by
    rw [String.toList_append, List.mem_append]
    exact fun h => h.elim (by decide) (plain_no_comma hi)
  have h4 : ',' ∉ "readonly".toList := by decide
  have hc : ",".toList = [','] := rfl
  cases hw : b.write
  · have : b.render.toList = "type=bind".toList ++ ',' :: (("source=" ++ b.host).toList ++ ',' ::
        (("target=" ++ b.inside).toList ++ ',' :: "readonly".toList)) := by
      simp [Bind.render, Bind.fields, hw, String.intercalate_cons_cons, hc]
    rw [this, splitOn_append _ _ _ h1, splitOn_append _ _ _ h2, splitOn_append _ _ _ h3, splitOn_none _ _ h4]
    simp [Bind.fields, hw]
  · have : b.render.toList = "type=bind".toList ++ ',' :: (("source=" ++ b.host).toList ++ ',' ::
        ("target=" ++ b.inside).toList) := by
      simp [Bind.render, Bind.fields, hw, String.intercalate_cons_cons, hc]
    rw [this, splitOn_append _ _ _ h1, splitOn_append _ _ _ h2, splitOn_none _ _ h3]
    simp [Bind.fields, hw]

/-! ## The machine that runs them -/

/-- What the handler is set up with. None of it comes from a job. -/
structure Host where
  /-- `docker`, or another command that takes its options. -/
  engine  : String := "docker"
  /-- The engine's runtime: `runsc` is gVisor. `none` is the engine's own. -/
  runtime : Option String := none
  /-- The images that may be run. They have to be there already: a job cannot
  make this machine fetch one. -/
  images  : List String
  /-- The folder whose subfolders jobs may ask for. -/
  root    : Option System.FilePath := none
  /-- Folders every job sees, read only, as (here, inside): a compiler, say. -/
  tools   : List (String × String) := []
  /-- Who the code runs as. The default is `nobody`, so a folder it is to
  write to has to let others write, or this has to name the folder's owner. -/
  user    : String := "65534:65534"

/-- The container for `job`, once `folders` says where each of its mounts is
on this machine. -/
def Host.spec (h : Host) (name : String) (job : Job) (folders : List String) : Spec where
  name
  image := job.image
  cmd := job.cmd
  env := job.env
  binds := h.tools.map (fun (host, inside) => { host, inside }) ++
    List.zipWith (fun m host => { host, inside := m.inside, write := m.write }) job.mounts folders
  net := job.net
  limits := job.limits
  user := h.user
  runtime := h.runtime

/-- **A program whose row allows its code no network gets a container without
one.** -/
theorem offline (h : Host) (hp : p.net = false) (a : Ask p) (name : String) (folders : List String) :
    ("network", "none") ∈ (h.spec name a.job folders).options ∧
      ∀ v, ("network", v) ∈ (h.spec name a.job folders).options → v = "none" :=
  Spec.offline _ (Perms.net_false a.within hp)

/-- **A program whose row allows its code no files gets a container that shows
none**, but for the handler's own tools. -/
theorem no_files (h : Host) (hp : p.files = .none) (a : Ask p) (name : String) (folders : List String) :
    (h.spec name a.job folders).binds = h.tools.map fun (host, inside) => { host, inside } := by
  have hf : a.job.perms.files = .none := Perms.files_none a.within hp
  have hm : a.job.mounts = [] := by
    simp only [Job.perms] at hf
    split at hf
    · cases hf
    · split at hf
      · next he => simpa using he
      · cases hf
  simp [Host.spec, hm]

/-- **What can be written to was asked for**: a program whose row does not
allow its code to write gets only folders that are read only. -/
theorem read_only (h : Host) (hp : p.files ≠ .write) (a : Ask p) (name : String) (folders : List String) :
    ∀ b ∈ (h.spec name a.job folders).binds, b.write = false := by
  have hf : a.job.mounts.any (·.write) = false := by
    cases hw : a.job.mounts.any (·.write)
    · rfl
    · have h2 : a.job.perms.files = .write := by simp [Job.perms, hw]
      have h3 := a.within.2.1
      rw [h2] at h3
      generalize p.files = q at h3 hp
      cases q
      · exact absurd h3 (by decide)
      · exact absurd h3 (by decide)
      · exact absurd rfl hp
  intro b hb
  simp only [Host.spec, List.mem_append, List.mem_map] at hb
  rcases hb with ⟨_, _, rfl⟩ | hb
  · rfl
  · obtain ⟨i, hi, rfl⟩ := List.mem_iff_getElem.1 hb
    simp only [List.getElem_zipWith]
    have := List.any_eq_false.1 hf _ (List.getElem_mem (l := a.job.mounts) (n := i) (by simp at hi; omega))
    simpa using this

/-! ## Doing it -/

/-- How many containers this process has named. -/
initialize count : IO.Ref Nat ← IO.mkRef 0

/-- A name no other container has. -/
def freshName : IO String := do
  let n ← count.modifyGet fun n => (n, n + 1)
  return s!"ele-{← IO.Process.getPID}-{n}-{← IO.rand 0 1000000000}"

/-- Where a mount is on this machine: under the root, links followed. -/
def Host.folder (h : Host) (m : Mount) : IO (Except Refused String) := do
  let some root := h.root | return .error (.notAllowed "files: this sandbox has no folder to share")
  let root ← IO.FS.realPath root
  match ← Files.resolveIn root m.folder with
  | .error _ => return .error (.notAllowed s!"{m.folder} is outside the shared folder")
  | .ok place =>
    try
      let real ← IO.FS.realPath (place.path root)
      unless Files.within root real && (← real.isDir) do return .error (.notAllowed s!"{m.folder} is not a folder")
      return .ok real.toString
    catch _ => return .error (.notAllowed s!"there is no folder {m.folder}")

/-- The container for a job, or why it may not have one. -/
def Host.prepare (h : Host) (name : String) (job : Job) : IO (Except Refused Spec) := do
  unless h.images.contains job.image && imageOk job.image do return .error (.notAllowed s!"the image {job.image}")
  let mut folders := []
  for m in job.mounts do
    match ← h.folder m with
    | .ok f => folders := folders ++ [f]
    | .error e => return .error e
  let s := h.spec name job folders
  for b in s.binds do
    unless plain b.host && plain b.inside do
      return .error (.notAllowed s!"a folder called {repr b.host} or {repr b.inside}")
  return .ok s

/-- Bytes as text, whatever they are. -/
def text (b : ByteArray) : String :=
  -- The cut at the limit may fall inside a character.
  let whole := (List.range 4).findSome? fun n => String.fromUTF8? (b.extract 0 (b.size - n))
  whole.getD (String.ofList (b.toList.map fun x => if x < 128 then Char.ofNat x.toNat else '\uFFFD'))

/-- Read to the end, but keep no more than `limit` bytes; at the limit, `over`
is run and the rest is thrown away. -/
partial def readUpTo (h : IO.FS.Handle) (limit : Nat) (over : BaseIO Unit) : IO ByteArray := do
  let rec go (acc : ByteArray) : IO ByteArray := do
    let b ← h.read 4096
    if b.isEmpty then return acc
    if acc.size + b.size > limit then
      over
      drain
      return acc ++ b.extract 0 (limit - acc.size)
    go (acc ++ b)
  go .empty
where
  drain : IO Unit := do
    unless (← h.read 65536).isEmpty do drain

def Host.call (h : Host) (args : List String) : IO IO.Process.Output :=
  IO.Process.output { cmd := h.engine, args := args.toArray }

/-- Stop a container and leave nothing of it. -/
def Host.remove (h : Host) (name : String) : IO Unit := do
  try discard <| h.call ["rm", "--force", name] catch _ => pure ()

/-- The label that says when a container should long have been gone, in seconds
since 1970. -/
def untilLabel : String := "ele.sandbox.until"

def nowSeconds : IO Nat := return (← Std.Time.Timestamp.now).toSecondsSinceUnixEpoch.toInt.toNat

/-- Remove containers that outlived the program that started them, which
happens when it is killed. Containers still within their time are left. -/
def Host.sweep (h : Host) : IO Nat := do
  let r ← h.call ["ps", "--all", "--filter", "label=" ++ untilLabel, "--format", "{{.Names}} {{.Label \"" ++ untilLabel ++ "\"}}"]
  let now ← nowSeconds
  let mut n := 0
  for l in r.stdout.splitOn "\n" do
    if let [name, t] := l.trimAscii.toString.splitOn " " then
      if t.toNat?.any (· < now) then h.remove name; n := n + 1
  return n

def firstLine (s : String) : String := ((s.trimAscii.toString.splitOn "\n").headD "")

/-- Run one container to its end, or to a limit, or until the fiber is
interrupted. However it ends, the container is gone afterwards. -/
def Host.perform (h : Host) (job : Job) : IO (Except Refused Outcome) := do
  let name ← freshName
  let spec ← match ← h.prepare name job with
    | .ok s => pure s
    | .error e => return .error e
  let spec := { spec with labels := [s!"{untilLabel}={(← nowSeconds) + job.limits.wallMs / 1000 + 60}"] }
  try
    let made ← try h.call ("create" :: spec.argv) catch e => return .error (.engine (toString e))
    if made.exitCode != 0 then return .error (.engine (firstLine made.stderr))
    let started ← IO.monoMsNow
    let child ← IO.Process.spawn {
      cmd := h.engine, args := #["start", "--attach", "--interactive", name]
      stdin := .piped, stdout := .piped, stderr := .piped }
    let (stdin, child) ← child.takeStdin
    -- Beside the reading, so code that answers as it reads cannot block us.
    let _ ← IO.asTask (prio := .dedicated) do stdin.putStr job.stdin; stdin.flush
    let over ← IO.mkRef false
    let out ← IO.asTask (prio := .dedicated) (readUpTo child.stdout job.limits.outputBytes (over.set true))
    let err ← IO.asTask (prio := .dedicated) (readUpTo child.stderr job.limits.outputBytes (over.set true))
    let stop ← IO.mkRef (none : Option (Ended × Nat))
    let stuck ← IO.mkRef false
    try Interrupt.poll 10 do
      -- One at a time: once it has said that the command ended, `tryWait` may not be asked again.
      if ← IO.hasFinished out then if ← IO.hasFinished err then if (← child.tryWait).isSome then return true
      let now ← IO.monoMsNow
      match ← stop.get with
      | some (_, t) => if now > t + 10000 then stuck.set true
      | none =>
        let why := if ← over.get then some Ended.tooMuchOutput
          else if now > started + job.limits.wallMs then some .timedOut else none
        if let some why := why then
          stop.set (some (why, now))
          discard <| h.call ["kill", name]
      stuck.get
    catch e =>
      -- Interrupted: with the container gone, the command ends too.
      h.remove name
      discard <| child.wait
      throw e
    if ← stuck.get then return .error (.engine "the container could not be stopped")
    let stdout := text (← IO.ofExcept (← IO.wait out))
    let stderr := text (← IO.ofExcept (← IO.wait err))
    if let some (why, _) := ← stop.get then return .ok { ended := why, stdout, stderr }
    -- Ask the engine how it ended: the command's own exit code mixes the
    -- code's with the engine's.
    let r ← h.call ["inspect", "--format", "{{.State.OOMKilled}} {{.State.ExitCode}} {{.State.StartedAt}}", name]
    match r.stdout.trimAscii.toString.splitOn " " with
    | [oom, code, at_] =>
      if at_.startsWith "0001-" then return .error (.engine (firstLine stderr))
      -- The reader may see the end of a flood before it is acted on.
      if ← over.get then return .ok { ended := .tooMuchOutput, stdout, stderr }
      return .ok { ended := if oom == "true" then .outOfMemory else .exited (code.toNat?.getD 255), stdout, stderr }
    | _ => return .error (.engine (firstLine r.stderr))
  finally h.remove name

/-- Perform `Sandbox p` for real. -/
def io (h : Host) : (o : (Sandbox p).Op) → IO ((Sandbox p).Ret o)
  | ⟨job, _⟩ => h.perform job

/-- The host as `ELE_SANDBOX_ENGINE` and `ELE_SANDBOX_RUNTIME` say. -/
def Host.fromEnv (h : Host) : IO Host := do
  let get (k : String) : IO (Option String) := return (← IO.getEnv k).filter (!·.isEmpty)
  return { h with engine := (← get "ELE_SANDBOX_ENGINE").getD h.engine, runtime := (← get "ELE_SANDBOX_RUNTIME").or h.runtime }

end Sandbox
end Ele
