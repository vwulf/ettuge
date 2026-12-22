import LMProof.Bpe
import LMProof.BpeCore

/-!
`lake exe lmproof-tok [corpus] [merges] [out]`: train the BPE tokenizer and check
it. The round trip is proved (`LMProof.Bpe.decode_encode`); this run checks the
code that the proof is about, on real text, and reports how much it compresses.
-/

open LMProof.Bpe

def defaultCorpus : String := "../../md/pl/lean-stack-why.md"

/-- A seeded byte string, for round trips on input that is not text. -/
def randomBytes (seed len : Nat) : List UInt8 := Id.run do
  let mut s : UInt64 := seed.toUInt64 * 2862933555777941757 + 3037000493
  let mut out := #[]
  for _ in [0:len] do
    s := s * 6364136223846793005 + 1442695040888963407
    out := out.push (s >>> 56).toUInt8
  return out.toList

/-- A second encoder, as a reference: apply the merges to each word in the order
they were learned, each everywhere it occurs. `encode` instead merges the
lowest-ranked pair first; the two must give the same ids. -/
def encodeInOrder (t : Tokenizer) (bs : List UInt8) : List Nat :=
  (chunks bs).flatMap fun w => Id.run do
    let mut xs := w.map (·.toNat)
    for (m, r) in t.merges.zip (List.range t.merges.length) do
      xs := LMProof.BpeCore.mergePair m.a m.b (256 + r) xs
    return xs

def main (args : List String) : IO UInt32 := do
  let path := args.getD 0 defaultCorpus
  let numMerges := (args[1]? >>= String.toNat?).getD 256
  let outDir := args.getD 2 "out"
  let text ← IO.FS.readFile path
  let bytes := text.toUTF8.toList
  let t0 ← IO.monoMsNow
  let tok := train bytes numMerges
  let t1 ← IO.monoMsNow
  let ids := tok.encode bytes
  let t2 ← IO.monoMsNow
  IO.println s!"corpus {path}: {bytes.length} bytes"
  IO.println s!"trained {tok.merges.length} merges in {t1 - t0} ms; vocab {tok.vocabSize}"
  IO.println s!"encoded to {ids.length} tokens in {t2 - t1} ms ({(bytes.length.toFloat / ids.length.toFloat)} bytes per token)"
  let mut failures := 0
  if tok.decode ids != bytes then
    IO.println "FAIL: corpus round trip"; failures := failures + 1
  if tok.decodeString? ids != some text then
    IO.println "FAIL: corpus round trip as a string"; failures := failures + 1
  if ids.any (· ≥ tok.vocabSize) then
    IO.println "FAIL: token out of range"; failures := failures + 1
  if encodeInOrder tok bytes != ids then
    IO.println "FAIL: corpus ids differ from applying the merges in order"; failures := failures + 1
  for seed in [0:200] do
    let bs := randomBytes seed (seed * 7 % 300)
    if tok.decode (tok.encode bs) != bs then
      IO.println s!"FAIL: random bytes, seed {seed}"; failures := failures + 1
    if tok.encode bs != encodeInOrder tok bs then
      IO.println s!"FAIL: random bytes, seed {seed}: ids differ from applying the merges in order"
      failures := failures + 1
  for s in ["ಕನ್ನಡ ನುಡಿ, ಏಕೆ?", "Lean 4: theorem decode_encode …", "", "\n\n  \t", "日本語"] do
    if tok.decodeString? (tok.encodeString s) != some s then
      IO.println s!"FAIL: {s}"; failures := failures + 1
  -- Training is deterministic and the saved merges load back.
  if (train bytes numMerges).merges != tok.merges then
    IO.println "FAIL: training is not deterministic"; failures := failures + 1
  if ((Tokenizer.ofText? tok.toText).map (·.merges)) != some tok.merges then
    IO.println "FAIL: save and load"; failures := failures + 1
  IO.FS.createDirAll outDir
  IO.FS.writeFile (outDir ++ "/merges.txt") tok.toText
  let pieces := (tok.encodeString "The Lean stack: effects to tensors").map fun i =>
    (tok.decodeString? [i]).getD s!"<{i}>"
  IO.println s!"sample: {pieces}"
  if failures == 0 then
    IO.println "all tokenizer checks pass"
    return 0
  else
    IO.println s!"{failures} failures"
    return 1
