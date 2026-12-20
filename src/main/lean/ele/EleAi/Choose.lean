import Ele.Config
import EleAi.Providers

/-!
# Choosing a provider

From command-line flags and settings (`Config`: the process environment for
the command-line tools, a fixed list in the tests below). The
provider is the flag, else `ELE_AI_PROVIDER`, else the first of
`ANTHROPIC_API_KEY`, `OPENAI_API_KEY`, `GEMINI_API_KEY` that is set, else a
local OpenAI-compatible server at `ELE_AI_BASE_URL` (default
`http://localhost:8080/v1`, llama-server's). The model is the flag, else
`ELE_AI_MODEL`, else the provider's default (Anthropic `claude-sonnet-5-5`,
Gemini `gemini-3.5-flash-lite`; OpenAI has none).
-/

namespace EleAi.Main

open Lean Ele EleAi

def env (k : String) : IO (Option String) := do
  match ← IO.getEnv k with
  | some v => pure (if v.isEmpty then none else some v)
  | none => pure none

/-- The least level of log entry to write, from `ELE_LOG` (`debug`, `info`,
`warn`, `error`); `warn` by default, so retries and failures show and a
normal run stays quiet. Entries are JSON lines on standard error. -/
def logLevel : IO Ele.Log.Level := do
  pure <| match (← env "ELE_LOG").map (·.toLower) with
    | some "debug" => .debug
    | some "info" => .info
    | some "error" => .error
    | _ => .warn

/-- The provider and its configuration, from the flags and the settings.
Settings come from `Config`, so this is the same program in production
(`chooseProvider`, the process environment) and in tests (`Config.runWith`). -/
def chooseFrom [Member Config es] (provider model : Option String) :
    Pending es (Except String (Provider × ProviderConfig)) := do
  let provider ← match provider with
    | some p => pure p
    | none => do
      if let some p ← Config.get "ELE_AI_PROVIDER" then pure p
      else if (← Config.get "ANTHROPIC_API_KEY").isSome then pure "anthropic"
      else if (← Config.get "OPENAI_API_KEY").isSome then pure "openai"
      else if (← Config.get "GEMINI_API_KEY").isSome then pure "gemini"
      else pure "local"
  let model ← match model with
    | some m => pure (some m)
    | none => Config.get "ELE_AI_MODEL"
  let anthropicKey ← Config.get "ANTHROPIC_API_KEY"
  -- A proxy, or a fake server in tests.
  let anthropicBase ← Config.get "ANTHROPIC_BASE_URL"
  let openaiKey ← Config.get "OPENAI_API_KEY"
  let geminiKey ← Config.get "GEMINI_API_KEY"
  let localBase ← Config.getD "ELE_AI_BASE_URL" "http://localhost:8080/v1"
  let key (k : String) (v : Option String) : Except String String :=
    match v with
    | some v => .ok v
    | none => .error (ConfigError.missing k).message
  let needModel : Except String String := match model with
    | some m => .ok m
    | none => .error s!"give a model with --model or ELE_AI_MODEL for {provider}"
  pure <| match provider with
  | "anthropic" => do
      let k ← key "ANTHROPIC_API_KEY" anthropicKey
      let cfg := Anthropic.config k (model.getD "claude-sonnet-5-5")
      pure (Anthropic.provider, match anthropicBase with | some b => { cfg with baseUrl := b } | none => cfg)
  | "openai" => do
      let k ← key "OPENAI_API_KEY" openaiKey
      pure (OpenAI.provider, OpenAI.config k (← needModel))
  | "gemini" => do
      let k ← key "GEMINI_API_KEY" geminiKey
      -- gemini-2.5-flash is closed to new users (404, Dec 2026); Google
      -- names gemini-3.5-flash-lite as its replacement.
      pure (Gemini.provider, Gemini.config k (model.getD "gemini-3.5-flash-lite"))
  | "local" => .ok (OpenAI.provider, OpenAI.localServer (model.getD "local") localBase)
  | p => .error s!"unknown provider {p} (anthropic, openai, gemini, local)"

/-- `chooseFrom` over the process environment. -/
def chooseProvider (provider model : Option String) : IO (Except String (Provider × ProviderConfig)) := do
  let r ← Runtime.run (Exec.cons (Config.io [← Config.keyFiles]) Exec.nil) (chooseFrom (es := [Async, Config]) provider model)
  pure (r.getD (.error "could not read the settings"))

/-- `chooseFrom` over a fixed list of settings, for tests: the provider's
name, base URL and model, or the error. -/
def chooseWith (kvs : List (String × String)) (provider model : Option String := none) : String :=
  match chooseFrom (es := [Config]) provider model |> Config.runWith kvs |> Pending.run with
  | .ok (p, c) => s!"{p.name} {c.baseUrl} {c.model}"
  | .error e => s!"error: {e}"

-- The choice, checked over fixed settings.
#guard chooseWith [] == "openai http://localhost:8080/v1 local"
#guard chooseWith [("ANTHROPIC_API_KEY", "k")] == "anthropic https://api.anthropic.com/v1 claude-sonnet-5-5"
#guard chooseWith [("OPENAI_API_KEY", "k")] == "error: give a model with --model or ELE_AI_MODEL for openai"
#guard chooseWith [("OPENAI_API_KEY", "k"), ("ELE_AI_MODEL", "m")] == "openai https://api.openai.com/v1 m"
#guard chooseWith [("ELE_AI_PROVIDER", "gemini")] (model := some "g") == "error: GEMINI_API_KEY is not set"
#guard (chooseWith [("GEMINI_API_KEY", "k")]).endsWith " gemini-3.5-flash-lite"
#guard (chooseWith [("GEMINI_API_KEY", "k"), ("ELE_AI_MODEL", "m")]).endsWith " m"
#guard chooseWith [("ANTHROPIC_API_KEY", "k"), ("ANTHROPIC_BASE_URL", "http://127.0.0.1:3913")]
    (provider := some "anthropic") == "anthropic http://127.0.0.1:3913 claude-sonnet-5-5"
-- An empty key counts as unset, so it does not pick its provider.
#guard chooseWith [("ANTHROPIC_API_KEY", ""), ("ELE_AI_BASE_URL", "http://h/v1")] == "openai http://h/v1 local"
#guard chooseWith [] (provider := some "x") == "error: unknown provider x (anthropic, openai, gemini, local)"

end EleAi.Main
