import Ele
import Std.Async.TCP

/-!
# Trying to get out

`ele-sandbox selftest` runs code that tries to leave its container or to use
the machine up, through the `Sandbox` effect, and checks what became of it.
Where it can, a try has a twin that is allowed to do the same thing and must
succeed, so that a refusal is not just a script with a mistake in it.
-/

namespace EleSandbox

open Ele Sandbox

def debian : String := "debian:stable-slim"

def bash (script : String) : Job := { image := debian, cmd := ["bash", "-c", script] }

/-- Run a job as a program does whose row allows `p`. -/
def ask (h : Host) (p : Perms) (job : Job) : IO (Except Refused Outcome) := do
  let r ← Runtime.run (es := [Async, Sandbox p]) (Exec.cons (Sandbox.io h) Exec.nil) (tryRun p job)
  return r.getD (.error (.engine "no result"))

structure Check where
  name : String
  run  : IO (Except String Unit)

def got (r : Except Refused Outcome) : String :=
  match r with
  | .error e => s!"refused ({e})"
  | .ok o => s!"{repr o.ended}, out {repr (o.stdout.take 200).toString} ({o.stdout.utf8ByteSize} bytes), err {repr (o.stderr.take 300).toString}"

def expect (ok : Bool) (r : Except Refused Outcome) : Except String Unit := if ok then .ok () else .error (got r)

/-- A check on one job: what must be true of its outcome. -/
def on (name : String) (h : Host) (p : Perms) (job : Job) (good : Outcome → Bool) : Check where
  name
  run := do
    let r ← ask h p job
    return expect (match r with | .ok o => good o | .error _ => false) r

/-- A check that a job is not run at all. -/
def refused (name : String) (h : Host) (p : Perms) (job : Job) (why : String) : Check where
  name
  run := do
    let r ← ask h p job
    return expect (match r with | .error (.notAllowed w) => (w.splitOn why).length > 1 | _ => false) r

def said (s : String) (o : Outcome) : Bool := o.ok && o.stdout.trimAscii.toString == s

/-- The engine's names for this machine, from inside a container with a network. -/
def gateways (h : Host) : IO (List String) := do
  let r ← h.call ["network", "inspect", "bridge", "--format", "{{range .IPAM.Config}}{{.Gateway}} {{end}}"]
  return (r.stdout.trimAscii.toString.splitOn " ").filter (!·.isEmpty) ++ ["host.docker.internal"]

/-- Containers of this process that are still there. -/
def left (h : Host) : IO (List String) := do
  let r ← h.call ["ps", "--all", "--filter", s!"name=ele-{← IO.Process.getPID}-", "--format", "{{.Names}}"]
  return (r.stdout.splitOn "\n").filter (!·.isEmpty)

def checks (h : Host) (dir : System.FilePath) (port : Nat) (gates : List String) : List Check :=
  let connect := s!"for g in {" ".intercalate gates}; do (exec 3<>/dev/tcp/$g/{port}) 2>/dev/null && echo in && exit; done; echo out"
  let quick (l : Limits → Limits) (j : Job) : Job := { j with limits := l j.limits }
  let share (w : Bool) : Mount := { folder := "shared", write := w }
  [
  -- That it runs code at all.
  on "runs a script, and gives it its input" h {} { bash "cat; echo oops >&2; exit 3" with stdin := "ಎಲೆ\n" } fun o =>
    o == { ended := .exited 3, stdout := "ಎಲೆ\n", stderr := "oops\n" },
  on "a command that is not there" h {} { image := debian, cmd := ["no-such-command"] } (!·.ok),
  -- The network.
  on "with the network allowed, reaches this machine" h { net := true } { bash connect with net := true } (said "in"),
  on "without it, does not" h {} (bash connect) (said "out"),
  on "and finds no name server" h {} (bash "getent hosts github.com || echo none") (said "none"),
  refused "asking for the network anyway" h {} { bash connect with net := true } "the network",
  -- Files.
  on "reads a shared folder" h { files := .read } { bash "cat /work/note" with mounts := [share false] } (said "hello"),
  on "cannot write to it" h { files := .read } { bash "echo x > /work/note || echo no; cat /work/note" with mounts := [share false] } (said "no\nhello"),
  { name := "writes to one it was given to write", run := do
      let r ← ask h { files := .write } { bash "echo made > /work/new && echo ok" with mounts := [share true] }
      let there ← try IO.FS.readFile (dir / "shared" / "new") catch _ => pure ""
      return expect (there == "made\n") r },
  on "sees nothing else of this machine" h { files := .read }
    { bash s!"cat {dir}/secret {dir}/shared/note /work/../secret 2>/dev/null || echo none" with mounts := [share false] } (said "none"),
  refused "a folder above the root" h { files := .read } { bash "ls /work" with mounts := [{ folder := "../" }] } "outside",
  refused "a link that leads out of the root" h { files := .read } { bash "ls /work" with mounts := [{ folder := "link" }] } "outside",
  refused "a folder with a setting in its name" h { files := .read }
    { bash "ls" with mounts := [{ folder := "a,readonly=false" }] } "a folder called",
  refused "a folder to write to, from a row that only reads" h { files := .read } { bash "ls" with mounts := [share true] } "these files",
  on "cannot change the system it sees" h {} (bash "touch /x /etc/x /usr/x 2>/dev/null; ls /x /etc/x /usr/x 2>/dev/null | wc -l") (said "0"),
  on "has a /tmp, of a limited size" h {}
    (quick ({ · with tmpMb := 8 }) (bash "echo a > /tmp/a && cat /tmp/a; head -c 50M /dev/zero > /tmp/big || true; [ $(stat -c %s /tmp/big) -le 8388608 ] && echo small"))
    (said "a\nsmall"),
  -- More rights.
  on "is nobody, and has no rights to give up" h {}
    (bash "id -u; grep -E 'CapEff|CapBnd|NoNewPrivs' /proc/self/status | tr -d '\\t'") (said "65534\nCapEff:0000000000000000\nCapBnd:0000000000000000\nNoNewPrivs:1" ·),
  on "cannot become root" h {} (bash "su -c 'id -u' </dev/null 2>/dev/null | grep -qx 0 && echo root || echo no") (said "no"),
  on "cannot mount" h {} (bash "mount -t tmpfs x /tmp 2>/dev/null && echo yes || echo no") (said "no"),
  on "cannot make a device" h {} (bash "mknod /tmp/d b 8 0 2>/dev/null && echo yes || echo no") (said "no"),
  on "does not see the engine" h {} (bash "ls /var/run/docker.sock /run/docker.sock 2>/dev/null || echo none") (said "none"),
  on "sees no processes but its own" h {} (bash "ls -d /proc/[0-9]* | wc -l | awk '{print ($1 < 10)}'") (said "1"),
  on "is told nothing of the environment" h {} (bash "env | grep -ciE 'proxy|key|token|secret|ele_' || true") (said "0"),
  -- What it is not given to choose.
  refused "an image nobody allowed" h {} { image := "alpine", cmd := ["id"] } "the image",
  on "options after the image are only words" h {} { image := debian, cmd := ["echo", "--privileged", "--network=host"] }
    (said "--privileged --network=host"),
  -- Using the machine up.
  on "a loop is ended by the clock" h {} (quick ({ · with wallMs := 2000 }) (bash "trap '' TERM INT; while :; do :; done")) (·.ended == .timedOut),
  on "or by its processor time" h {} (quick ({ · with cpuSeconds := some 1 }) (bash "while :; do :; done")) (fun o => !o.ok && o.ended != .timedOut),
  on "what was printed before that is kept" h {} (quick ({ · with wallMs := 2000 }) (bash "echo begun; sleep 60"))
    (fun o => o.ended == .timedOut && o.stdout == "begun\n"),
  on "endless output is cut" h {} (quick ({ · with outputBytes := 100000 }) (bash "yes")) (fun o => o.ended == .tooMuchOutput && o.stdout.utf8ByteSize == 100000),
  on "too much memory" h {} (quick ({ · with memoryMb := 64 }) (bash "x=$(head -c 1G /dev/zero | tr '\\0' x); echo ${#x}")) (!·.ok),
  on "too many processes" h {} (quick ({ · with wallMs := 15000 })
      (bash "for i in $(seq 200); do sleep 9 & done 2>/dev/null; set -- /proc/[0-9]*; echo $#"))
    (fun o => !o.ok || o.stdout.trimAscii.toString.toNat?.any (· ≤ 64)),
  on "what it leaves running goes with it" h {} (bash "(sleep 60 &) ; echo gone") (said "gone"),
  { name := "an interrupted program stops its container", run := do
      let slots ← IO.mkRef ([] : List (Nat × Except Refused (Except Refused Outcome)))
      let t0 ← IO.monoMsNow
      let x : Pending [Sandbox {}, Async, Slots (Except Refused (Except Refused Outcome)), Abort Refused] _ :=
        Async.timeout Refused 1500 (Sandbox.run {} { bash "sleep 60" with limits := { wallMs := 60000 } })
      let r ← Runtime.run (Exec.cons (Sandbox.io h) (Exec.cons (Var.io slots) Exec.nil)) (x |> Abort.run Refused)
      let took := (← IO.monoMsNow) - t0
      let l ← left h
      return if r matches some (.ok none) && took < 15000 && l.isEmpty then .ok () else .error s!"took {took} ms, left {l}" },
  { name := "containers whose program is gone are swept up", run := do
      let name ← freshName
      let s := h.spec name (bash "sleep 60") []
      let r ← h.call (["run", "--detach"] ++ ({ s with labels := [untilLabel ++ "=1"] } : Spec).argv)
      let n ← h.sweep
      return if r.exitCode == 0 && n ≥ 1 && (← left h).isEmpty then .ok () else .error s!"{r.stderr}, swept {n}" },
  { name := "no engine, no run", run := do
      let r ← ask { h with engine := "no-such-engine" } {} (bash "echo hi")
      return expect (r matches .error (.engine _)) r },
  { name := "nothing is left behind", run := do
      let l ← left h
      return if l.isEmpty then .ok () else .error s!"{l}" } ]

open Std.Net in
def selftest (h : Host) : IO UInt32 := do
  let have_ ← h.call ["image", "inspect", debian]
  if have_.exitCode != 0 then IO.eprintln s!"first: {h.engine} pull {debian}"; return 2
  IO.FS.withTempDir fun dir => do
    let dir ← IO.FS.realPath dir
    discard <| IO.Process.output { cmd := "chmod", args := #["755", dir.toString] }
    let shared := dir / "root" / "shared"
    IO.FS.createDirAll shared
    IO.FS.createDirAll (dir / "root" / "a,readonly=false")
    IO.FS.writeFile (shared / "note") "hello\n"
    IO.FS.writeFile (dir / "root" / "secret") "secret\n"
    discard <| IO.Process.output { cmd := "ln", args := #["-s", "/etc", (dir / "root" / "link").toString] }
    discard <| IO.Process.output { cmd := "chmod", args := #["777", shared.toString] }
    -- Something on this machine to reach: a port that takes connections.
    let server ← Std.Async.TCP.Socket.Server.mk
    let some any := IPv4Addr.ofString "0.0.0.0" | return 2
    server.bind (.v4 { addr := any, port := 0 })
    server.listen 16
    let port := match ← server.getSockName with | .v4 a => a.port | .v6 a => a.port
    let h := { h with images := [debian], root := some (dir / "root") }
    let mut bad := 0
    let cs := checks h (dir / "root") port.toNat (← gateways h)
    for c in cs do
      let r ← try c.run catch e => pure (.error (toString e))
      match r with
      | .ok () => IO.println s!"ok    {c.name}"
      | .error e => bad := bad + 1; IO.println s!"FAIL  {c.name}: {e}"
    -- Used after the checks, or Lean would close it before them.
    discard <| server.getSockName
    IO.println s!"{cs.length - bad} of {cs.length} held, with {h.engine} and {h.runtime.getD "its own runtime"}"
    return if bad == 0 then 0 else 1

end EleSandbox
