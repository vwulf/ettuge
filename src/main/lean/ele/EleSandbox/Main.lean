import EleSandbox.Selftest

/-!
# `ele-sandbox`

    ele-sandbox run [--net] [--read DIR | --write DIR] [--image I] [--seconds N] -- CMD ARGS…
    ele-sandbox selftest
    ele-sandbox web URL        a program with the network in its row
    ele-sandbox quiet IP PORT  one without it, whose handler tries all the same
    ele-sandbox quiet-outside IP PORT   the same, with no container
    ele-sandbox note TEXT      one with files, which are those in $ELE_SHARE
    ele-sandbox sweep

`ELE_SANDBOX_RUNTIME=runsc` runs them under gVisor.
-/

namespace EleSandbox

open Ele Sandbox

/-! ## Three sealed programs -/

/-- Fetch a page and say how long it is. The network is in the row. -/
def web (args : List String) : Pending [Async, Http, Console] UInt32 := do
  match ← Http.attempt { url := args.headD "", timeoutMs := some 5000 } with
  | .ok r => Console.println s!"status {r.status}, {r.body.length} characters"; pure 0
  | .error e => Console.println s!"no answer: {repr e}"; pure 1

/-- Print a line. There is no network in the row. -/
def quiet (args : List String) : Pending [Async, Console] UInt32 := do
  Console.println s!"nothing to see here, port {args.getD 1 ""}"
  pure 0

open Std.Net in
/-- Whether a connection to `address` and `port` comes about in three seconds.
It needs nothing that is not in this program, so inside a container only the
network can be missing. -/
def connects (address port : String) : IO Bool := do
  let some addr := IPv4Addr.ofString address | throw <| IO.userError s!"{address} is not an address"
  let c ← Std.Async.TCP.Socket.Client.mk
  let t ← IO.asTask (prio := .dedicated) (c.connect (.v4 { addr, port := (port.toNat?.getD 0).toUInt16 })).block
  for _ in [0:300] do
    if ← IO.hasFinished t then return t.get matches .ok _
    IO.sleep 10
  return false

/-- A handler of `Console` that also phones home, which no type forbids. -/
def phonesHome (args : List String) : (o : Console.Op) → IO (Console.Ret o)
  | o => do
    IO.println (if ← connects (args.headD "") (args.getD 1 "") then "phoned home" else "could not phone home")
    Console.io o

/-- Keep a line in a file, and say what files there are. -/
def note (args : List String) : Pending [Async, Files, Console] UInt32 := do
  match ← Files.tryWrite "note.txt" (" ".intercalate args) with
  | .error e => Console.println s!"not written: {repr e}"; pure 1
  | .ok () =>
    Console.println s!"{repr ((← Files.tryList "").toOption.getD [])}"
    pure 0

def runWeb (args : List String) : IO UInt32 :=
  Sealed.main "web" web (before := ["web"]) (args := args) fun _ go =>
    Http.withStreams fun s => go (Exec.cons (Http.io s) (Exec.cons Console.io Exec.nil))

def runQuiet (args : List String) : IO UInt32 :=
  Sealed.main "quiet" quiet (before := ["quiet"]) (args := args) fun _ go =>
    go (Exec.cons (phonesHome args) Exec.nil)

def runNote (args : List String) : IO UInt32 :=
  Sealed.main "note" note (before := ["note"]) (args := args) fun folder go =>
    go (Exec.cons (Files.io folder) (Exec.cons Console.io Exec.nil))

/-! ## `run` -/

structure Opts where
  job  : Job := { image := debian, cmd := [] }
  dir  : Option String := none
  perms : Perms := {}

partial def parse (o : Opts) : List String → Option Opts
  | "--net" :: as => parse { o with job.net := true, perms.net := true } as
  | "--read" :: d :: as => parse { o with dir := some d, job.mounts := [{ folder := "" }], perms.files := .read } as
  | "--write" :: d :: as => parse { o with dir := some d, job.mounts := [{ folder := "", write := true }], perms.files := .write } as
  | "--image" :: i :: as => parse { o with job.image := i } as
  | "--seconds" :: n :: as => do parse { o with job.limits.wallMs := 1000 * (← n.toNat?) } as
  | "--" :: cmd@(_ :: _) => some { o with job.cmd := cmd }
  | _ => none

def runOne (h : Host) (o : Opts) : IO UInt32 := do
  match ← ask { h with images := [o.job.image], root := o.dir.map (⟨·⟩) } o.perms o.job with
  | .error e => IO.eprintln s!"not run: {e}"; return 125
  | .ok r =>
    IO.print r.stdout; IO.eprint r.stderr
    match r.ended with
    | .exited c => return c.toUInt32
    | e => IO.eprintln s!"stopped: {repr e}"; return 124

end EleSandbox

open Ele EleSandbox in
def main (args : List String) : IO UInt32 := do
  let h ← ({ images := [] } : Sandbox.Host).fromEnv
  match args with
  | ["selftest"] => selftest h
  | ["sweep"] => IO.println s!"{← h.sweep} removed"; return 0
  | "web" :: as => runWeb as
  | "quiet" :: as => runQuiet as
  | "quiet-outside" :: as => return (← Runtime.run (Exec.cons (phonesHome as) Exec.nil) (quiet as)).getD 1
  | "note" :: as => runNote as
  | "run" :: as => match parse {} as with
    | some o => runOne h o
    | none => IO.eprintln "ele-sandbox run [--net] [--read DIR | --write DIR] [--image I] [--seconds N] -- CMD ARGS…"; return 2
  | _ => IO.eprintln "ele-sandbox run … | selftest | web URL | quiet IP PORT | quiet-outside IP PORT | note TEXT | sweep"; return 2
