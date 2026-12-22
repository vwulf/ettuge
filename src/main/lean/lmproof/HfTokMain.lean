import LMProof.HfTokenizer

/-!
`lake exe lmproof-hf-tok [tokenizer.json] [ids.json …]`: load a Hugging Face
tokenizer and compare its ids with ids recorded from the `tokenizers` library.

Each `ids.json` is a list of `{"text", "ids"}`; the default is
`test/smollm2-tokens.json` (made by `scripts/make-hf-fixtures.py tokens`). For
every text: the ids must be identical, they must decode back to the text, and
the byte string the round-trip theorem talks about must be `String.toUTF8`.
-/

open LMProof.HfTokenizer
open Lean (Json)

def main (args : List String) : IO UInt32 := do
  let tokPath := args.getD 0 ".lake/smollm2/tokenizer.json"
  let fixtures := if args.length > 1 then args.drop 1 else ["test/smollm2-tokens.json"]
  let t0 ← IO.monoMsNow
  let tok ← load tokPath
  let t1 ← IO.monoMsNow
  IO.println s!"loaded {tokPath}: {tok.vocabSize} tokens ({(tok.byteId.filter Option.isSome).size} of 256 bytes), {tok.merges.size} merges, {tok.specials.size} special tokens, digits split {tok.digits} ({t1 - t0} ms)"
  let mut failures := 0
  let mut texts := 0
  let mut total := 0
  let mut ms := 0
  for fx in fixtures do
    let .ok j := Json.parse (← IO.FS.readFile fx) | throw (IO.userError s!"{fx}: not JSON")
    let .ok arr := j.getArr? | throw (IO.userError s!"{fx}: not a list")
    for e in arr do
      let .ok text := (e.getObjVal? "text" >>= Json.getStr?) | throw (IO.userError "text")
      let .ok want := e.getObjValAs? (List Nat) "ids" | throw (IO.userError "ids")
      let name := ((e.getObjVal? "name" >>= Json.getStr?).toOption).getD (repr (String.ofList (text.toList.take 40))).pretty
      let a ← IO.monoMsNow
      let got := tok.encode text
      let b ← IO.monoMsNow
      ms := ms + (b - a)
      texts := texts + 1
      total := total + want.length
      match got with
      | none => IO.println s!"FAIL: {name}: did not encode"; failures := failures + 1
      | some ids =>
        if ids != want then
          let i := ((ids.zip want).findIdx? fun (x, y) => x != y).getD (min ids.length want.length)
          IO.println s!"FAIL: {name}: ids differ at {i}: lean {ids.drop i |>.take 6} hf {want.drop i |>.take 6}"
          failures := failures + 1
        if tok.decodeString? ids != some text then
          IO.println s!"FAIL: {name}: does not decode back"; failures := failures + 1
        if bytesOf text.toList != text.toUTF8.toList then
          IO.println s!"FAIL: {name}: bytesOf is not toUTF8"; failures := failures + 1
  IO.println s!"{texts} texts, {total} tokens: ids identical to tokenizers' and decode back ({ms} ms to encode)"
  if failures == 0 then IO.println "all tokenizer.json checks pass"; return 0
  else IO.println s!"{failures} failures"; return 1
