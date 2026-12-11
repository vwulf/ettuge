import Ele.Abort
import Ele.Runtime

/-!
# Http: an HTTP client effect

Kyo's `kyo-http` client, cut down to what a JSON API needs: send a request,
get a response. Failures are typed: `Http.request` raises `Abort HttpError`,
as the README's rule for later layers says.

Two handlers:
- `Http.io` performs requests for real, with `curl` (Lean's `Std.Http` has no
  TLS). Headers go through a private temporary file rather than the command
  line, so secrets such as API keys do not show up in the process list.
- `Http.runWith f` answers requests with a pure function, so programs that use
  HTTP can be tested deterministically, without a network.
-/

namespace Ele
namespace Http

structure Request where
  method  : String := "GET"
  url     : String
  headers : List (String × String) := []
  body    : String := ""

structure Response where
  status : Nat
  body   : String

end Http

/-- What can go wrong with a request. -/
inductive HttpError where
  /-- The request did not complete: no connection, DNS, TLS, … -/
  | transport (message : String)
  /-- The server answered with a status outside 200–299. -/
  | status (code : Nat) (body : String)
  deriving Repr

inductive HttpOp where
  | send : Http.Request → HttpOp

/-- Sending a request answers with a response or a transport failure. -/
abbrev Http : Sig := { Op := HttpOp, Ret := fun _ => Except HttpError Http.Response }

namespace Http
variable {es es' : List Sig} {α : Type}

/-- A response with a status outside 200–299 is an error. -/
def check : Except HttpError Response → Except HttpError Response
  | .ok resp =>
    if 200 ≤ resp.status ∧ resp.status < 300 then .ok resp
    else .error (.status resp.status resp.body)
  | .error e => .error e

/-- Send a request and get the outcome as a value: the response, or why it
failed (transport, or a status outside 200–299). For handlers that turn
`HttpError` into their own error type. -/
def attempt [Member Http es] (req : Request) : Pending es (Except HttpError Response) :=
  (send Http (.send req)).bind fun r => .pure (check r)

/-- Send a request. Transport failures and non-2xx statuses are raised as
typed `HttpError`s. -/
def request [Member Http es] [Member (Abort HttpError) es] (req : Request) : Pending es Response :=
  (attempt req).bind Abort.get

/-- Answer every request with `f`: a pure, deterministic handler for tests. -/
def runWith [Remove Http es es'] (f : Request → Except HttpError Response) (x : Pending es α) :
    Pending es' α :=
  x.handle (e := Http) .pure (fun o k => match o with | .send req => k (f req))

/-! ## The real handler -/

/-- Split `curl`'s output, which ends with a line holding the status code. -/
private def splitStatus (out : String) : Option (String × Nat) :=
  match out.splitOn "\n" |>.reverse with
  | code :: rest => code.trimAscii.toString.toNat?.map fun n => ("\n".intercalate rest.reverse, n)
  | [] => none

/-- Perform a request with `curl`. -/
def perform (req : Request) : IO (Except HttpError Response) := do
  let (h, headerFile) ← IO.FS.createTempFile
  try
    for (k, v) in req.headers do h.putStrLn s!"{k}: {v}"
    h.flush
    let child ← IO.Process.spawn {
      cmd := "curl",
      args := #["-sS", "-X", req.method, req.url, "-H", s!"@{headerFile}",
                "-o", "-", "-w", "\n%{http_code}"] ++
              (if req.body.isEmpty then #[] else #["--data-binary", "@-"]),
      stdin := .piped, stdout := .piped, stderr := .piped }
    let (stdin, child) ← child.takeStdin
    stdin.putStr req.body
    stdin.flush
    let stdout ← IO.asTask child.stdout.readToEnd Task.Priority.dedicated
    let stderr ← child.stderr.readToEnd
    let code ← child.wait
    let out ← IO.ofExcept stdout.get
    if code != 0 then
      return .error (.transport s!"curl exited with {code}: {stderr.trimAscii.toString}")
    match splitStatus out with
    | some (body, status) => return .ok { status, body }
    | none => return .error (.transport "could not read the HTTP status")
  catch e =>
    return .error (.transport (toString e))
  finally
    IO.FS.removeFile headerFile

/-- The `Exec` handler for `Http`: perform requests for real. -/
def io : (o : Http.Op) → IO (Http.Ret o)
  | .send req => perform req

end Http
end Ele
