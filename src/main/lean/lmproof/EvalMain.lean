import LMProof.Eval
import LMProof.Hf
import LMProof.Check

/-!
`lake exe lmproof-eval [items]`: score SmolLM2-135M (from
`scripts/fetch-smollm2.sh`, in `.lake/smollm2`) on the first `items` questions
of ARC-Easy (`test/evals/arc-easy-100.jsonl`, default all 100), and its bits per
byte on a short text, and compare with PyTorch as recorded in
`test/evals/smollm2-scores.safetensors` by `scripts/make-eval-fixtures.py`.

The gate: every choice's log-likelihood within 1e-9 of PyTorch's, the same
items right and wrong as PyTorch's scores give (for `acc` and `acc_norm`), and
the text's negative log-likelihood within 1e-9. Every item's scores must also
be ranked by `<` (no NaN), which is what the proof that the pick is right
assumes (`Eval.judge_right`), and the model must have the sizes that the proof
of the shared cache assumes (`Eval.scoreItem_eq`).
-/

open LMProof LMProof.Model LMProof.Eval LMProof.Check

def main (args : List String) : IO UInt32 := do
  let dir := ".lake/smollm2"
  let c ← Hf.loadConfig s!"{dir}/config.json"
  let tok ← HfTokenizer.load s!"{dir}/tokenizer.json"
  let ps ← Hf.loadWeights c s!"{dir}/model.safetensors"
  let all ← loadItems "test/evals/arc-easy-100.jsonl"
  let n := min all.size ((args.head? >>= String.toNat?).getD all.size)
  let items := all.extract 0 n
  let fx ← Safetensors.load "test/evals/smollm2-scores.safetensors"
  let get (k : String) : IO FloatArray := do
    match fx.get? k with
    | some t => pure t.data
    | none => throw (IO.userError s!"fixture has no {k}")
  let want ← get "loglik"
  let mut failures := 0
  let t0 ← IO.monoMsNow
  let r ← Eval.run c ps tok items
  let t1 ← IO.monoMsNow
  -- Compare item by item; the fixture's scores give PyTorch's decisions.
  let mut off := 0
  let mut worst := 0.0
  let mut torchAcc := 0
  let mut torchNorm := 0
  let mut differ := 0
  for (it, ll) in items.zip r.loglik do
    let ref := (List.range it.choices.size).toArray.map fun j => want[off + j]!
    off := off + it.choices.size
    for (a, b) in ll.zip ref do worst := max worst (a - b).abs
    let (a, b) := judge it ll
    let (a', b') := judge it ref
    if a' then torchAcc := torchAcc + 1
    if b' then torchNorm := torchNorm + 1
    if a != a' || b != b' then differ := differ + 1
  -- What `judge_right` assumes, decided for these scores.
  let unranked := (items.zip r.loglik).countP fun (it, ll) =>
    ll.size != it.choices.size || ll.isEmpty || !decide (Ranked ll) || !decide (Ranked (normalised it ll))
  -- What `scoreItem_eq` assumes: whole groups of heads, and a weight for each parameter.
  if c.nHeads % c.nKv != 0 || ps.size != c.params.size then
    IO.println "FAIL: sizes that the proof of the shared cache does not cover"; failures := failures + 1
  let choices := items.foldl (fun s it => s + it.choices.size) 0
  IO.println s!"ARC-Easy, first {n} questions ({choices} choices) in {t1 - t0} ms: acc {fmt r.acc}, acc_norm {fmt r.accNorm} (PyTorch: {fmt (torchAcc.toFloat / n.toFloat)}, {fmt (torchNorm.toFloat / n.toFloat)})"
  IO.println s!"  log-likelihoods vs PyTorch float64: worst difference {sci worst}; items judged differently: {differ}"
  if !(worst < 1e-9) then IO.println "FAIL: log-likelihoods differ from PyTorch"; failures := failures + 1
  if differ != 0 then IO.println "FAIL: items judged differently from PyTorch"; failures := failures + 1
  IO.println s!"  right: {r.right} raw, {r.rightNorm} normalised; items whose scores cannot be ranked: {unranked}"
  if unranked != 0 then IO.println "FAIL: scores that cannot be ranked, so the pick is not proved right"; failures := failures + 1
  let some text := fx.meta? "bpb_text" | throw (IO.userError "fixture has no bpb_text")
  match bitsPerByte c ps tok text with
  | .ok (nl, bpb) =>
    let ref := (← get "bpb_nll")[0]!
    IO.println s!"bits per byte of a {text.utf8ByteSize}-byte text: {fmt bpb} (nll {fmt nl} nats; vs PyTorch {sci (nl - ref).abs})"
    if !((nl - ref).abs < 1e-9) then IO.println "FAIL: text log-likelihood differs from PyTorch"; failures := failures + 1
  | .error e => IO.println s!"FAIL: {e}"; failures := failures + 1
  if failures == 0 then IO.println "all eval checks pass" else IO.println s!"{failures} failures"
  return if failures == 0 then 0 else 1
