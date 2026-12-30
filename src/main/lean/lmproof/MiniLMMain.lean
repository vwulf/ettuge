import LMProof.Check
import LMProof.MiniLM

/-!
`lmproof-minilm`: the encoder, the re-reader and the reader against PyTorch, when
`scripts/fetch-minilm.sh` has fetched them. Token ids must be `tokenizers`' own, on
texts in several scripts; the vectors and scores must be PyTorch's float64. Exits
non-zero on a failure.
-/

open LMProof LMProof.MiniLM

/-- `x` to one digit, as a power of ten. -/
def sci (x : Float) : String := Id.run do
  if x == 0 then return "0"
  let mut y := x
  let mut e := 0
  while y < 1 do y := y * 10; e := e + 1
  return s!"{y.round.toUInt64}e-{e}"

def main : IO UInt32 := do
  let dir : System.FilePath := ".lake/minilm"
  let dir' : System.FilePath := ".lake/minilm-rerank"
  let dir'' : System.FilePath := ".lake/minilm-squad2"
  unless ← [dir, dir', dir''].allM fun d => (d / "model.safetensors").pathExists do
    IO.println "MiniLM: skipped (run scripts/fetch-minilm.sh to fetch it)"
    return 0
  let j ← IO.ofExcept (Lean.Json.parse (← IO.FS.readFile "test/minilm-texts.json"))
  let texts ← IO.ofExcept (j.getObjValAs? (Array String) "texts")
  let pairs ← IO.ofExcept (j.getObjValAs? (Array (Nat × Nat)) "pairs" <|>
    (j.getObjValAs? (Array (Array Nat)) "pairs").map (·.map fun p => (p[0]!, p[1]!)))
  let fx ← Safetensors.load "test/minilm.safetensors"
  let nats (name : String) := (fx.data name).data.map (·.toUInt64.toNat)
  let encoder ← load dir 256 .vector
  let reReader ← load dir' 512 .score
  let reader ← load dir'' 512 .span
  let mut idsSame := true
  let mut worstVec := 0.0
  for (t, i) in texts.zipIdx do
    if BertText.encode encoder.vocab encoder.max t != nats s!"ids{i}" then
      IO.println s!"FAIL: ids of text {i}: {BertText.encode encoder.vocab encoder.max t} for {nats s!"ids{i}"}"
      idsSame := false
    worstVec := max worstVec (Check.maxDiff (embed encoder t) (fx.data s!"vec{i}"))
  let mut worstScore := 0.0
  let mut worstMargin := 0.0
  for ((q, p), i) in pairs.zipIdx do
    let (ids, types) := BertText.encodePair reReader.vocab reReader.max texts[q]! texts[p]!
    if ids ++ types != nats s!"pair{i}" then
      IO.println s!"FAIL: ids of pair {i}"
      idsSame := false
    worstScore := max worstScore (judge reReader texts[q]! texts[p]! - (fx.data s!"score{i}")[0]!).abs
    worstMargin := max worstMargin (margin reader texts[q]! texts[p]! - (fx.data s!"margin{i}")[0]!).abs
  IO.println s!"MiniLM vs PyTorch float64: ids of {texts.size} texts and {pairs.size} pairs same: {idsSame}; largest difference in a vector's entry {sci worstVec}, in a score {sci worstScore}, in a margin {sci worstMargin}"
  let ok := idsSame && worstVec < 1e-13 && worstScore < 1e-11 && worstMargin < 1e-11
  IO.println (if ok then "all MiniLM checks pass" else "FAIL")
  return if ok then 0 else 1
