import Lean.Data.Json
import LMProof.Model
import LMProof.Safetensors

/-!
# Hugging Face Llama checkpoints (Roadmap 6, pipeline step 2)

`config` reads a `LlamaForCausalLM` `config.json` into a `Config`, and `weights`
reads the matching `model.safetensors` (any dtype `LMProof.Safetensors` reads;
SmolLM2 ships BF16) into `Params`, by the names in `Config.specs`. Biases, RoPE
scaling and other Llama variants are refused rather than ignored.

Core Lean only.
-/

namespace LMProof.Hf

open LMProof.Model
open Lean (Json)

def config (j : Json) : Except String Config := do
  let arch ← (j.getObjVal? "architectures" >>= Json.getArr?)
  if arch.toList.map (·.getStr?.toOption) != [some "LlamaForCausalLM"] then
    throw s!"architectures {j.getObjVal? "architectures" |>.toOption |>.map (·.compress)}, expected LlamaForCausalLM"
  let nat (k : String) : Except String Nat := (j.getObjVal? k >>= Json.getNat?).mapError (s!"{k}: " ++ ·)
  let num (k : String) : Except String Float := do
    let n ← (j.getObjVal? k >>= Json.getNum?).mapError (s!"{k}: " ++ ·)
    return n.toFloat
  let flag (k : String) (dflt : Bool) : Bool := ((j.getObjVal? k >>= Json.getBool?).toOption).getD dflt
  if flag "attention_bias" false || flag "mlp_bias" false then throw "biases are not supported"
  if let .ok s := j.getObjVal? "rope_scaling" then
    if !s.isNull then throw s!"rope_scaling {s.compress} is not supported"
  if let .ok act := (j.getObjVal? "hidden_act" >>= Json.getStr?) then
    if act != "silu" then throw s!"hidden_act {act} is not supported"
  let d ← nat "hidden_size"
  let nh ← nat "num_attention_heads"
  let hd := ((nat "head_dim").toOption).getD (d / nh)
  let c : Config := {
    vocab := ← nat "vocab_size", dModel := d, nLayers := ← nat "num_hidden_layers",
    nHeads := nh, nKv := ((nat "num_key_value_heads").toOption).getD nh, headDim := hd,
    ffn := ← nat "intermediate_size", ropeTheta := ((num "rope_theta").toOption).getD 10000,
    eps := ((num "rms_norm_eps").toOption).getD 1e-6, tied := flag "tie_word_embeddings" false }
  if !c.ok then throw s!"inconsistent sizes {repr c}"
  return c

def loadConfig (path : System.FilePath) : IO Config := do
  match Json.parse (← IO.FS.readFile path) >>= config with
  | .ok c => return c
  | .error e => throw (IO.userError s!"{path}: {e}")

/-- The weights of `c`, by name and shape, from a safetensors file. -/
def weights (c : Config) (f : Safetensors.File) : Except String Params :=
  c.specs.mapM fun (name, shape) => do
    let some t := f.get? name | throw s!"missing {name}"
    if t.shape != shape then throw s!"{name} has shape {t.shape}, expected {shape}"
    return t.data

def loadWeights (c : Config) (path : System.FilePath) : IO Params := do
  match weights c (← Safetensors.load path) with
  | .ok p => return p
  | .error e => throw (IO.userError s!"{path}: {e}")

end LMProof.Hf
