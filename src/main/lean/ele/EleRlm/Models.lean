import EleAi.Providers
import EleRlm.Rlm

/-!
# Models

What kyo-lambda-rlm learned about running λ-RLM on particular models, as
configuration.

**Liquid AI's LFM2.5**, served locally by llama.cpp's `llama-server`, which
speaks OpenAI's chat completions. Its trained context is 32,768 tokens (the
`-c` to start the server with). Under a tool-call grammar a small model can
run a string field on until the timeout (kyo-lambda-rlm measured about 5,850
tokens in two minutes on one leaf), so calls carry an explicit ceiling of 512
tokens; 0.3 is Liquid's recommended temperature. Its finding: llama.cpp's
LFM2.5 grammar for a *forced* tool call still admits free text first, so
leaf-sized prompts got prose instead of the call. Here only typed calls force
a tool (see `subText`), so the tasks that need no typed answer run on it.
-/

namespace EleRlm.Models

open EleAi

/-- The model names `scripts/liquid.sh` serves, as the server reports them. -/
def liquidModels : List String := ["LFM2.5-1.2B-Instruct", "LFM2.5-8B-A1B"]

/-- The model for a short name (`lfm2.5-1.2b`, `lfm2.5-8b-a1b`) or a full one. -/
def liquidModel (name : String) : Option String :=
  let n := name.trimAscii.toString.toLower
  liquidModels.find? fun m => m.toLower == n || (m.toLower.dropSuffix "-instruct").toString == n

/-- A local llama-server; it takes no key. -/
def liquidServer (model : String) (baseUrl : String := "http://127.0.0.1:8080/v1") : ProviderConfig :=
  { OpenAI.localServer model baseUrl with maxTokens := 512 }

/-- λ-RLM's settings for LFM2.5. -/
def liquid : EleRlm.Config :=
  { contextWindow := 32768, gen := { maxTokens := some 512, temperature := some 0.3 } }

end EleRlm.Models
