import Ele.Config
import Ele.Live

/-! # Config and Layer examples -/

namespace Ele.ConfigExamples
open Ele

/-- A small service: where to connect and how hard to try. -/
structure Endpoint where
  url : String
  retries : Nat
  deriving Repr, BEq

/-- Built from settings: the URL is required, retries default to 3. -/
def endpoint : Layer [Config, Abort ConfigError] Endpoint :=
  ⟨do
    let url ← Config.require "API_URL"
    let retries ← Config.parse "API_RETRIES" Config.nat
    pure { url, retries := retries.getD 3 }⟩

/-- A program that needs the service. -/
def describe : Pending [Env Endpoint, Config, Abort ConfigError] String := do
  let e : Endpoint ← Env.get
  pure s!"{e.url} ×{e.retries}"

def runWith (kvs : List (String × String)) : String :=
  match endpoint.provide describe |> Config.runWith kvs |> Abort.run ConfigError |> Pending.run with
  | .ok s => s
  | .error e => s!"error: {e.message}"

#guard runWith [("API_URL", "http://x")] == "http://x ×3"
#guard runWith [("API_URL", "http://x"), ("API_RETRIES", "5")] == "http://x ×5"
-- Missing and malformed settings are typed errors; `describe` never runs.
#guard runWith [] == "error: API_URL is not set"
#guard runWith [("API_URL", "")] == "error: API_URL is not set"
#guard runWith [("API_URL", "http://x"), ("API_RETRIES", "many")] ==
  "error: API_RETRIES=many: not a natural number"

-- Earlier sources win; empty values count as unset.
#guard Config.lookup [[("A", "")], [("A", "file")], [("A", "default")]] "A" == some "file"
#guard Config.lookup [[("B", "env")], [("B", "file")]] "B" == some "env"

#guard Config.parseEnvFile "# comment\nA=1\n\nexport B = \"two words\"\nC='x=y'\n" ==
  [("A", "1"), ("B", "two words"), ("C", "x=y")]

-- The real handler: the process environment first, then the given sources.
def realConfig : IO Bool := do
  let r ← Runtime.run (Exec.cons (Config.io [[("ELE_SURELY_UNSET_KEY", "fallback")]]) Exec.nil)
    (do
      let a ← Config.get (es := [Async, Config]) "PATH"
      let b ← Config.get (es := [Async, Config]) "ELE_SURELY_UNSET_KEY"
      pure (a.isSome, b))
  pure (r == some (true, some "fallback"))

/-- info: true -/
#guard_msgs in #eval realConfig

end Ele.ConfigExamples
