import LMProof.Hf
import LMProofExperts.Files
import LMProofMlx.Net

/-!
# Llama on MLX, with the weights as published

`LMProof.Model`'s decoder, which is that of SmolLM2, as one graph of MLX's operations. The weights are not in groups:
they stay in the numbers that the file has, or are turned into `t`. They go from the file to MLX one matrix at a time,
so a model takes no more memory than it has to.
-/

namespace LMProofMlx

open MlxProof
open LMProof LMProof.Model
open LMProofExperts (Files Kind)

section
variable {D : Dev} {t : DType} {b : Config}

/-- The second half of a layer. -/
structure SwiGlu (D : Dev) (t : DType) (b : Config) where
  norm : Arr D t [b.dModel]
  gate : Mat D t b.ffn b.dModel
  up : Mat D t b.ffn b.dModel
  down : Mat D t b.dModel b.ffn

def SwiGlu.half (S : SwiGlu D t b) (n : Nat) (x : Arr D t [n, b.dModel]) : Arr D t [n, b.dModel] :=
  let h := x.rmsNorm (s := [n]) S.norm b.eps
  x + S.down.apply ((S.gate.apply h).silu * S.up.apply h)

/-- A Llama whose tensors `read` gets by name. The shapes are checked by MLX's side as they come. -/
def loadLlama (D : Dev) (t : DType) (b : Config) (read : Param → (s : List Nat) → IO (Arr D t s)) : IO (Net D t b) := do
  if h : Heads b then
    let proj := fun (i : Nat) (p : Proj) (o w : Nat) => (Mat.plain <$> read (.proj i p) [o, w] : IO (Mat D t o w))
    let embed := Mat.plain (← read .embed [b.vocab, b.dModel])
    let layers ← (Array.range b.nLayers).mapM fun i => do
      let S : SwiGlu D t b := { norm := ← read (.mlpNorm i) _, gate := ← proj i .gate _ _, up := ← proj i .up _ _, down := ← proj i .down _ _ }
      return { attention := { norm := ← read (.attnNorm i) _, q := ← proj i .q _ _, k := ← proj i .k _ _, v := ← proj i .v _ _, o := ← proj i .o _ _ }
               half := S.half }
    return { heads := h, embed, layers, norm := ← read .finalNorm _
             head := ← if b.tied then pure embed else Mat.plain <$> read .head _ }
  else throw (.userError s!"the sizes of this model do not fit together: {repr b}")

/-- The same from `LMProof.Model`'s own parameters. -/
def ofParams (D : Dev) (t : DType) (b : Config) (ps : Params) : IO (Net D t b) :=
  loadLlama D t b fun p s => return .ofFloats ps[b.index p]! s

/-- What a file's numbers are to MLX. -/
def fileDType : Kind → DType
  | .f64 => .f64 | .f32 => .f32 | .bf16 => .bf16 | .f16 => .f16

/-- The model of a folder with a `LlamaForCausalLM`. -/
def openLlama (D : Dev) (t : DType) (dir : System.FilePath) : IO ((b : Config) × Net D t b) := do
  let b ← Hf.loadConfig (dir / "config.json")
  let files ← Files.open dir
  let M ← loadLlama D t b fun p s => do
    let place ← files.find p.name
    if place.shape != s then throw (.userError s!"{p.name} has shape {place.shape}, expected {s}")
    let bytes ← LMProofExperts.readAll place.file place.start place.bytes
    let x : Arr D t s := (Arr.ofBytes (D := D) (t := fileDType (← LMProofExperts.kindOf p.name place)) bytes 0 s).to t
    -- Now, so that the bytes can go.
    x.eval
    return x
  return ⟨b, M⟩

end

end LMProofMlx
