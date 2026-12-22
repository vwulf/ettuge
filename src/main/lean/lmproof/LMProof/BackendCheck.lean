import LMProof.Check
import LMProof.Eval
import LMProof.Safetensors
import LMProof.Moe
import Std.Data.HashMap

/-!
# Helpers for checking a backend against lmproof's kernels

Shared by the executables that run `LMProof.Lower` on another framework
(`lmproof-torch-check`, `lmproof-jax-check`): small random models, a relative
difference, and the ARC-Easy eval over any batched forward pass, scored against
PyTorch's recorded log-likelihoods.
-/

namespace LMProof.BackendCheck

open LMProof.Model LMProof.Check

/-- The largest entrywise difference, relative to the largest entry of `b`. -/
def relDiff (a b : FloatArray) : Float := Id.run do
  let mut d : Float := 0
  let mut m : Float := 1e-300
  for i in [0:b.size] do
    d := max d (Float.abs (a[i]! - b[i]!))
    m := max m (Float.abs b[i]!)
  return if a.size == b.size then d / m else 1e300

/-- A small model: `nKv` key/value heads for 4 query heads. -/
def tiny (nKv : Nat) (tied : Bool) : Config :=
  { vocab := 37, dModel := 16, nLayers := 2, nHeads := 4, nKv, headDim := 4, ffn := 24,
    ropeTheta := 10000, eps := 1e-5, tied }

/-- Random parameters, norm weights near 1 so norms matter. -/
def randParams (c : Config) (seed : Nat) : Params := Id.run do
  let mut g : Rng := ⟨seed.toUInt64 * 7919 + 13⟩
  let mut out := #[]
  for (p, (_, shape)) in c.params.zip c.specs do
    let mut a := FloatArray.emptyWithCapacity (numel shape)
    for _ in [0:numel shape] do
      let (u, g') := g.uniform
      g := g'
      a := a.push (if p.isNorm then 0.5 + u else 0.6 * (2 * u - 1))
    out := out.push a
  return out

/-- A small Mixtral: `experts` experts of width 24, top `k`, on `tiny nKv`, with
random weights by Hugging Face name (norms near 1, routers wide enough that
rows prefer different experts). -/
def tinyMoe (nKv experts k seed : Nat) : Moe.Config × Std.HashMap String FloatArray := Id.run do
  let c : Moe.Config := { base := tiny nKv false, experts, topK := k, auxCoef := 0.02 }
  let mut g : Rng := ⟨seed.toUInt64 * 104729 + 7⟩
  let mut w : Std.HashMap String FloatArray := {}
  for (name, shape) in c.specs do
    let norm := name.endsWith "norm.weight"
    let s := if (name.splitOn "gate.weight").length > 1 then 2.0 else 0.6
    let mut a := FloatArray.emptyWithCapacity (numel shape)
    for _ in [0:numel shape] do
      let (u, g') := g.uniform
      g := g'
      a := a.push (if norm then 0.5 + u else s * (2 * u - 1))
    w := w.insert name a
  return (c, w)

structure ArcResult where
  questions : Nat
  acc : Float
  accNorm : Float
  /-- The largest difference from PyTorch's log-likelihoods. -/
  worstLl : Float
  ms : Nat

/-- The ARC-Easy questions in `dir/test/evals`, scored with `fwd batch n ids`
(the `(batch · n) × vocab` logits): a question's choices run as one batch,
each `context ++ choice` padded with token 0 to `pad` of the longest. The
decoder is causal, so padding after a sequence leaves its logits alone. -/
def arcEasy (c : Config) (tok : HfTokenizer.Tokenizer) (dir : String)
    (fwd : Nat → Nat → Array Nat → IO FloatArray) (pad : Nat → Nat := id) : IO ArcResult := do
  let items ← Eval.loadItems s!"{dir}/test/evals/arc-easy-100.jsonl"
  let fx ← Safetensors.load s!"{dir}/test/evals/smollm2-scores.safetensors"
  let some want := (fx.get? "loglik").map (·.data) | throw (IO.userError "no loglik")
  let t0 ← IO.monoMsNow
  let mut off := 0
  let mut worst := 0.0
  let mut acc := 0
  let mut accNorm := 0
  for it in items do
    let some ctx := tok.encode it.context | throw (IO.userError "context does not encode")
    let mut wholes := #[]
    for ch in it.choices do
      let some w := tok.encode (it.context ++ ch) | throw (IO.userError "choice does not encode")
      wholes := wholes.push w.toArray
    let n := pad (wholes.foldl (fun m w => max m w.size) 0)
    let ids := wholes.foldl (fun acc w => acc ++ w ++ Array.replicate (n - w.size) 0) #[]
    let ls ← fwd wholes.size n ids
    let mut lls := #[]
    for (w, j) in wholes.zipIdx do
      let mut ll := 0.0
      for k in [ctx.length:w.size] do
        let r := j * n + k - 1
        ll := ll + Eval.logProb ⟨ls.data.extract (r * c.vocab) ((r + 1) * c.vocab)⟩ w[k]!
      lls := lls.push ll
    for (a, j) in lls.zipIdx do worst := max worst (a - want[off + j]!).abs
    off := off + lls.size
    let (a, b) := Eval.judge it lls
    if a then acc := acc + 1
    if b then accNorm := accNorm + 1
  let t1 ← IO.monoMsNow
  let q := items.size.toFloat
  return { questions := items.size, acc := acc.toFloat / q, accNorm := accNorm.toFloat / q,
           worstLl := worst, ms := t1 - t0 }

def ArcResult.summary (r : ArcResult) (on : String) : String :=
  s!"ARC-Easy, {r.questions} questions on {on}: acc {fmt r.acc}, acc_norm {fmt r.accNorm}, \
    log-likelihoods vs PyTorch {sci r.worstLl}, in {r.ms} ms"

end LMProof.BackendCheck
