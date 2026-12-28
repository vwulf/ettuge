import Ele.Sandbox

/-! `Ele.Sandbox` without a container: the types, the options, and a program
run against a function. The real thing is tried by `ele-sandbox selftest`. -/

namespace Ele.SandboxExamples

open Sandbox

def script : Job := { image := "debian:stable-slim", cmd := ["sh", "-c", "echo hi"] }

/-- An agent's step: try the model's script, and say how it went. -/
def attempt (code : String) : Pending [Sandbox {}, Console] Bool := do
  match ← run {} { script with cmd := ["sh", "-c", code] } with
  | .ok o => Console.println o.stdout; pure o.ok
  | .error e => Console.println (toString e); pure false

def fake (j : Job) : Except Refused Outcome :=
  .ok { ended := .exited 0, stdout := s!"ran {j.cmd.getLastD ""}" }

#guard (attempt "ls" |> runWith (p := {}) fake |> Console.run |> Pending.run) == (["ran ls"], true)

-- The row says what the code may do, and the program that starts it needs as much.
#guard permsOf [Sandbox {}, Console] == {}
#guard permsOf [Sandbox { net := true }, Console] == { net := true }

example : Pending [Sandbox { net := true }] (Except Refused Outcome) := run { net := true } { script with net := true }

-- With a sealed sandbox in the row, code with the network does not compile …
#guard_msgs (drop error) in
example : Pending [Sandbox {}] (Except Refused Outcome) := run {} { script with net := true }

-- … and a job made at run time is refused before the handler sees it.
def refusedFor (what : String) : Except Refused Outcome → Bool
  | .error (.notAllowed w) => w == what
  | _ => false

#guard refusedFor "the network" (tryRun (es := [Sandbox {}]) {} { script with net := true } |> runWith (p := {}) fake |> Pending.run)
#guard refusedFor "these files" (tryRun (es := [Sandbox { files := .read }]) { files := .read } { script with mounts := [{ folder := "", write := true }] }
    |> runWith (p := { files := .read }) fake |> Pending.run)

-- An effect whose type says nothing about what it does cannot be counted.
/-- error: failed to synthesize instance of type class
  RowNeeds [Sys Unit]

Hint: Type class instance resolution failures can be inspected with the `set_option trace.Meta.synthInstance true` command. -/
#guard_msgs in
example : Perms := permsOf [Sys Unit]

/-! ## The options -/

def host : Host := { images := ["debian:stable-slim"], tools := [("/opt/lean", "/opt/lean")] }

#guard (host.spec "x" script []).flags.contains "--network=none"
#guard (host.spec "x" { script with net := true } []).flags.contains "--network=bridge"
#guard (host.spec "x" { script with cmd := ["--privileged"] } []).argv.getLast? == some "--privileged"
#guard (host.spec "x" { script with mounts := [{ folder := "a" }, { folder := "b", inside := "/out", write := true }] }
    ["/srv/a", "/srv/b"]).flags.filter (·.startsWith "--mount")
  == ["--mount=type=bind,source=/opt/lean,target=/opt/lean,readonly", "--mount=type=bind,source=/srv/a,target=/work,readonly",
      "--mount=type=bind,source=/srv/b,target=/out"]

#guard plain "/srv/a b"
#guard !plain "/srv/a,readonly=false"
#guard !plain "/srv/a\"b"
#guard !plain "/srv/a\nb"
#guard !plain "srv"
#guard !imageOk "--privileged"

#guard text "ಎಲೆ".toUTF8 == "ಎಲೆ"
#guard text ("ಎಲೆ".toUTF8.extract 0 5) == "ಎ"

end Ele.SandboxExamples
