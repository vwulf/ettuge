import LMProof.BertText
import LMProof.HfJson
import LMProof.Safetensors
import LMProof.Tamev

/-!
# MiniLM for search: an encoder and a re-reader

Two small BERTs (6 layers, 384 wide, 91 MB each, Apache 2.0) that together find
passages by meaning:

* **The encoder**, [all-MiniLM-L6-v2](https://huggingface.co/sentence-transformers/all-MiniLM-L6-v2),
  turns a text into one vector: the mean of its tokens' last hidden states, made one
  long. Texts with close meanings get close vectors, so a passage is read once, ahead of
  time, and a question is compared with all the vectors.
* **The re-reader**, [ms-marco-MiniLM-L6-v2](https://huggingface.co/cross-encoder/ms-marco-MiniLM-L6-v2),
  reads a question and one passage together and gives one number, higher if the
  passage answers the question. It judges better, but reads each pair anew, so it is
  only given the few passages that a search has found.

Both are `Bert.encode` on their own weights. `run` is the inner loops to run them with:
lmproof's own, or faster ones that give the same bits.
-/

namespace LMProof.MiniLM

/-- An encoder or a re-reader, loaded. -/
structure Net where
  config : Bert.Config
  weight : String → FloatArray
  vocab : Bert.Vocab
  /-- The most tokens it reads. -/
  max : Nat

/-- What the re-reader has on top of the encoder. -/
def headSpecs (d : Nat) : Array (String × List Nat) :=
  #[("bert.pooler.dense.weight", [d, d]), ("bert.pooler.dense.bias", [d]), ("classifier.weight", [1, d]),
    ("classifier.bias", [1])]

/-- Load `config.json`, `tokenizer.json` and `model.safetensors` from a directory.
sentence-transformers leaves `bert.` off the names of the weights. -/
def load (dir : System.FilePath) (max : Nat) (reReader : Bool) : IO Net := do
  let config ← Bert.loadConfig (dir / "config.json")
  let specs := config.specs.filter fun (name, _) => name.startsWith "bert."
  let bare (name : String) := if name.startsWith "bert." then (name.drop 5).toString else name
  let weight ← if reReader then Safetensors.loadWeights (dir / "model.safetensors") (specs ++ headSpecs config.dModel)
    else do
      let w ← Safetensors.loadWeights (dir / "model.safetensors") (specs.map fun (name, s) => (bare name, s))
      pure (w ∘ bare)
  return { config, weight, vocab := ← Tamev.loadVocab (dir / "tokenizer.json"), max }

/-- The encoder's vector for a text, one long. -/
def embed (net : Net) (text : String) (run : Bert.Kernels := {}) : FloatArray := Id.run do
  let ids := BertText.encode net.vocab net.max text
  let d := net.config.dModel
  let h := Bert.encode net.config net.weight 1 ids.size ids (run := run)
  let mut out := FloatArray.emptyWithCapacity d
  let mut len := 0.0
  for j in [0:d] do
    let mut s := 0.0
    for r in [0:ids.size] do s := s + h[r * d + j]!
    let mean := s / ids.size.toFloat
    out := out.push mean
    len := len + mean * mean
  return Model.mapArr (· / len.sqrt) out

/-- How well a passage answers a question, by the re-reader: a linear map and `tanh` on
the first token, then one weighted sum. -/
def judge (net : Net) (question passage : String) (run : Bert.Kernels := {}) : Float :=
  let (ids, types) := BertText.encodePair net.vocab net.max question passage
  let d := net.config.dModel
  let h := Bert.encode net.config net.weight 1 ids.size ids (types := types) (run := run)
  let first := Bert.dense 1 d d h (net.weight "bert.pooler.dense.weight") (net.weight "bert.pooler.dense.bias") run.mat
  (Bert.dense 1 1 d (Model.mapArr Float.tanh first) (net.weight "classifier.weight") (net.weight "classifier.bias") run.mat)[0]!

end LMProof.MiniLM
