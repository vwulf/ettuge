import EleAi.Providers

/-!
# Choosing a provider

From command-line flags and the environment, for the command-line tools. The
provider is the flag, else `ELE_AI_PROVIDER`, else the first of
`ANTHROPIC_API_KEY`, `OPENAI_API_KEY`, `GEMINI_API_KEY` that is set, else a
local OpenAI-compatible server at `ELE_AI_BASE_URL` (default
`http://localhost:8080/v1`, llama-server's). The model is the flag, else
`ELE_AI_MODEL`, else the provider's default.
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

/-- The provider and its configuration, from the flags and the environment. -/
def chooseProvider (provider model : Option String) : IO (Except String (Provider × ProviderConfig)) := do
  let provider ← match provider with
    | some p => pure p
    | none => do
      if let some p ← env "ELE_AI_PROVIDER" then pure p
      else if (← env "ANTHROPIC_API_KEY").isSome then pure "anthropic"
      else if (← env "OPENAI_API_KEY").isSome then pure "openai"
      else if (← env "GEMINI_API_KEY").isSome then pure "gemini"
      else pure "local"
  let model := model.orElse fun _ => none
  let model ← match model with
    | some m => pure (some m)
    | none => env "ELE_AI_MODEL"
  let anthropicKey ← env "ANTHROPIC_API_KEY"
  -- A proxy, or a fake server in tests.
  let anthropicBase ← env "ANTHROPIC_BASE_URL"
  let openaiKey ← env "OPENAI_API_KEY"
  let geminiKey ← env "GEMINI_API_KEY"
  let key (k : String) (v : Option String) : Except String String :=
    match v with
    | some v => .ok v
    | none => .error s!"{k} is not set"
  let needModel : Except String String := match model with
    | some m => .ok m
    | none => .error s!"give a model with --model or ELE_AI_MODEL for {provider}"
  match provider with
  | "anthropic" => pure do
      let k ← key "ANTHROPIC_API_KEY" anthropicKey
      let cfg := Anthropic.config k (model.getD "claude-sonnet-5-5")
      pure (Anthropic.provider, match anthropicBase with | some b => { cfg with baseUrl := b } | none => cfg)
  | "openai" => pure do
      let k ← key "OPENAI_API_KEY" openaiKey
      pure (OpenAI.provider, OpenAI.config k (← needModel))
  | "gemini" => pure do
      let k ← key "GEMINI_API_KEY" geminiKey
      pure (Gemini.provider, Gemini.config k (← needModel))
  | "local" =>
    let base := (← env "ELE_AI_BASE_URL").getD "http://localhost:8080/v1"
    pure (.ok (OpenAI.provider, OpenAI.localServer (model.getD "local") base))
  | p => pure (.error s!"unknown provider {p} (anthropic, openai, gemini, local)")

end EleAi.Main
