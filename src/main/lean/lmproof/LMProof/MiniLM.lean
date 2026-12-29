import LMProof.BertText
import LMProof.HfJson
import LMProof.Safetensors
import LMProof.Tamev

/-!
# MiniLM for search: an encoder, a re-reader and a reader

Three small BERTs, 384 wide, that together find passages by meaning. The first two have 6
layers and are Apache 2.0, the third has 12 and is CC BY 4.0:

* **The encoder**, [all-MiniLM-L6-v2](https://huggingface.co/sentence-transformers/all-MiniLM-L6-v2),
  turns a text into one vector: the mean of its tokens' last hidden states, made one
  long. Texts with close meanings get close vectors, so a passage is read once, ahead of
  time, and a question is compared with all the vectors.
* **The re-reader**, [ms-marco-MiniLM-L6-v2](https://huggingface.co/cross-encoder/ms-marco-MiniLM-L6-v2),
  reads a question and one passage together and gives one number, higher if the
  passage answers the question. It judges better, but reads each pair anew, so it is
  only given the few passages that a search has found.
* **The reader**, [minilm-uncased-squad2](https://huggingface.co/deepset/minilm-uncased-squad2),
  points at the words of the passage that answer the question, or at the first token if
  none do: it was trained on questions with and without an answer. `margin` is how much
  better its best words are than none.

All are `Bert.encode` on their own weights. `run` is the inner loops to run them with:
lmproof's own, or faster ones that give the same bits.
-/

namespace LMProof.MiniLM

/-- What a net has on top of its last hidden states. -/
inductive Head where
  /-- Nothing: `embed`. -/
  | vector
  /-- One score for the pair: `judge`. -/
  | score
  /-- Where an answer starts and ends: `margin`. -/
  | span
  deriving BEq

/-- A net, loaded. -/
structure Net where
  config : Bert.Config
  weight : String → FloatArray
  vocab : Bert.Vocab
  /-- The most tokens it reads. -/
  max : Nat

def Head.specs (d : Nat) : Head → Array (String × List Nat)
  | .vector => #[]
  | .score => #[("bert.pooler.dense.weight", [d, d]), ("bert.pooler.dense.bias", [d]), ("classifier.weight", [1, d]),
      ("classifier.bias", [1])]
  | .span => #[("qa_outputs.weight", [2, d]), ("qa_outputs.bias", [2])]

/-- Load `config.json`, `model.safetensors`, and `tokenizer.json` or `vocab.txt`, from a
directory. sentence-transformers leaves `bert.` off the names of the weights. -/
def load (dir : System.FilePath) (max : Nat) (head : Head) : IO Net := do
  let config ← Bert.loadConfig (dir / "config.json")
  let specs := config.specs.filter fun (name, _) => name.startsWith "bert."
  let bare (name : String) := if name.startsWith "bert." then (name.drop 5).toString else name
  let weight ← if head != .vector then
      Safetensors.loadWeights (dir / "model.safetensors") (specs ++ head.specs config.dModel)
    else do
      let w ← Safetensors.loadWeights (dir / "model.safetensors") (specs.map fun (name, s) => (bare name, s))
      pure (w ∘ bare)
  let vocab ← if ← (dir / "tokenizer.json").pathExists then Tamev.loadVocab (dir / "tokenizer.json")
    else Bert.Vocab.load (dir / "vocab.txt")
  return { config, weight, vocab, max }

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

/-- The most tokens after its first that an answer can have. -/
def longest : Nat := 20

/-- The best `start[i] + stop[j]` with `lo ≤ i ≤ j < hi` and `j ≤ i + longest`, less
`start[0] + stop[0]`, which stands for "no answer here". -/
def bestSpan (start stop : Nat → Float) (lo hi : Nat) : Float := Id.run do
  let mut best := -1.0 / 0.0
  for i in [lo:hi] do
    for j in [i : min hi (i + longest + 1)] do
      best := max best (start i + stop j)
  return best - (start 0 + stop 0)

/-- How much better the reader likes the passage's best words as an answer than none. -/
def margin (net : Net) (question passage : String) (run : Bert.Kernels := {}) : Float :=
  let (ids, types) := BertText.encodePair net.vocab net.max question passage
  let h := Bert.encode net.config net.weight 1 ids.size ids (types := types) (run := run)
  let s := Bert.dense ids.size 2 net.config.dModel h (net.weight "qa_outputs.weight") (net.weight "qa_outputs.bias") run.mat
  -- the passage is what has type 1, less the `[SEP]` at its end
  bestSpan (fun i => s[2 * i]!) (fun j => s[2 * j + 1]!) (types.size - types.sum) (types.size - 1)

end LMProof.MiniLM
