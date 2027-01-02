import LMProofMlx.Llama
import LMProofMlx.Model

/-!
# Qwen3 on MLX, with weights in groups or as published

Qwen3 is Llama with a norm on each head's queries and keys (`Attention.headNorm`). Its files as MLX's community
publishes them hold weights of 4 bits, the embedding's too; each matrix is read as the file has it, in groups or plain.
-/

namespace LMProofMlx

open MlxProof
open LMProof LMProof.Model
open LMProofExperts (Files Home)

private def bad {α : Type} (msg : String) : IO α := throw (.userError msg)

section
variable {D : Dev} {t : DType}

/-- Tensor `name`, in `t`. -/
def tensor (files : Files) (name : String) (s : List Nat) : IO (Arr D t s) := do
  let place ← files.find name
  if place.shape != s then bad s!"{name} has shape {place.shape}, expected {s}"
  let bytes ← LMProofExperts.readAll place.file place.start place.bytes
  let x : Arr D t s := (Arr.ofBytes (D := D) (t := fileDType (← LMProofExperts.kindOf name place)) bytes 0 s).to t
  -- Now, so that the bytes can go.
  x.eval
  return x

/-- Matrix `name`, as the file has it. -/
def matrix (files : Files) (name : String) (o i : Nat) : IO (Mat D t o i) := do
  match ← files.home name o i with
  | .plain .. => .plain <$> tensor files (name ++ ".weight") [o, i]
  | h@(.grouped ..) => .grouped <$> pack name [] o i #[h.packed (← LMProofExperts.readPlaces h.places)]

/-- The model of a folder with a `Qwen3ForCausalLM`. -/
def openQwen3 (D : Dev) (t : DType) (dir : System.FilePath) : IO ((b : Config) × Net D t b) := do
  let b ← Hf.loadConfig (dir / "config.json") "Qwen3ForCausalLM"
  let files ← Files.open dir
  if h : Heads b then
    let embed ← matrix files "model.embed_tokens" b.vocab b.dModel
    let layers ← (Array.range b.nLayers).mapM fun i => do
      let name := fun (s : String) => s!"model.layers.{i}.{s}"
      let proj := fun (p : Proj) (o w : Nat) => (matrix files (name s!"{p.block}.{p.name}") o w : IO (Mat D t o w))
      let S : SwiGlu D t b := {
        norm := ← tensor files (name "post_attention_layernorm.weight") _
        gate := ← proj .gate _ _, up := ← proj .up _ _, down := ← proj .down _ _ }
      return {
        attention := {
          norm := ← tensor files (name "input_layernorm.weight") _
          q := ← proj .q _ _, k := ← proj .k _ _, v := ← proj .v _ _, o := ← proj .o _ _
          headNorm := some (← tensor files (name "self_attn.q_norm.weight") _, ← tensor files (name "self_attn.k_norm.weight") _) }
        half := S.half }
    let net : Net D t b := {
      heads := h, embed, layers, norm := ← tensor files "model.norm.weight" _
      head := ← if b.tied then pure embed else matrix files "lm_head" b.vocab b.dModel }
    return ⟨b, net⟩
  else bad s!"the sizes of this model do not fit together: {repr b}"

/-- The model of a folder, whichever of Llama and Qwen3 its `config.json` names. -/
def openDecoder (D : Dev) (t : DType) (dir : System.FilePath) : IO ((b : Config) × Net D t b) := do
  let j ← HfJson.load pure (dir / "config.json")
  if (HfJson.expectArch j "Qwen3ForCausalLM").isOk then openQwen3 D t dir else openLlama D t dir

end
end LMProofMlx
