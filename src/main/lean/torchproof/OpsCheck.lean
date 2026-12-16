import TorchProof

/-! `torchproof-ops`: checks a sample of the generated bindings, one per kind of
argument or result the generator handles (see `Gen.lean`). Each line prints `ok`
or the reason it failed. -/

open TorchProof

def close (a b : FloatArray) (tol : Float := 1e-12) : Bool :=
  a.size == b.size && (List.range a.size).all fun i => Float.abs (a[i]! - b[i]!) ≤ tol

def check (name : String) (ok : Bool) : IO Bool := do
  IO.println s!"{if ok then "ok  " else "FAIL"} {name}"
  return ok

def vals (t : Tensor) : IO FloatArray := t.toFloatArray

def fa (xs : List Float) : FloatArray := ⟨xs.toArray⟩

/-- tch's codes: Float64 is kind 7, the CPU is device -1. -/
def f64 : Int32 := 7
def cpu : Int32 := -1

def main : IO UInt32 := do
  let mut good := true
  let a ← Tensor.ofFloatArray (fa [1, 2, 3, 4, 5, 6]) #[2, 3]
  -- Int64 arguments, and a list of tensors back.
  let parts ← Ops.split a 1 1
  let third ← match parts[2]? with
    | some p => vals p
    | none => pure (fa [])
  good := (← check s!"split: {parts.size} columns"
    (parts.size == 3 && close third (fa [3, 6]))) && good
  -- A list of tensors in.
  let c ← Ops.cat parts 1
  good := (← check "cat undoes split" (close (← vals c) (← vals a))) && good
  -- An optional list of ints: `some` sums the rows, `none` sums everything.
  -- A negative dtype code means none.
  let rows ← Ops.sum_dim_intlist a (some #[1]) false (-1)
  let all ← Ops.sum_dim_intlist a none false (-1)
  good := (← check "sum over an optional dim list"
    (close (← vals rows) (fa [6, 15]) && close (← vals all) (fa [21]))) && good
  -- An empty but present list reaches torch as an empty list, not as none; for
  -- `sum` torch reads an empty dim list as every dim, so this sums everything too.
  let none' ← Ops.sum_dim_intlist a (some #[]) false (-1)
  good := (← check "empty dim list" (close (← vals none') (fa [21]))) && good
  -- Two outputs as a pair.
  let (mx, idx) ← Ops.max_dim a 1 false
  good := (← check "max_dim gives values and indices"
    (close (← vals mx) (fa [3, 6]) && close (← vals idx) (fa [2, 2]))) && good
  -- A string argument.
  let num ← Tensor.ofFloatArray (fa [7, -7]) #[2]
  let den ← Tensor.ofFloatArray (fa [2, 2]) #[2]
  good := (← check "div with rounding_mode floor"
    (close (← vals (← Ops.div_tensor_mode num den "floor")) (fa [3, -4]))) && good
  good := (← check "div with rounding_mode trunc"
    (close (← vals (← Ops.div_tensor_mode num den "trunc")) (fa [3, -3]))) && good
  -- Scalars and dtype/device codes.
  let full ← Ops.full #[2, 2] 2.5 f64 cpu
  good := (← check "full" (close (← vals full) (fa [2.5, 2.5, 2.5, 2.5]))) && good
  good := (← check "clamp with scalar bounds"
    (close (← vals (← Ops.clamp a 2 5)) (fa [2, 2, 3, 4, 5, 5]))) && good
  -- Int64 lists for a pooling window.
  let img ← Tensor.ofFloatArray ⟨(Array.range 16).map (·.toFloat)⟩ #[1, 1, 4, 4]
  let pooled ← Ops.max_pool2d img #[2, 2] #[2, 2] #[0, 0] #[1, 1] false
  good := (← check "max_pool2d" (close (← vals pooled) (fa [5, 7, 13, 15]))) && good
  -- A list of optional tensors (advanced indexing).
  let ix ← Ops.to_dtype (← Tensor.ofFloatArray (fa [1, 0]) #[2]) 4 false false
  good := (← check "index with an Option Tensor list"
    (close (← vals (← Ops.index a #[some ix])) (fa [4, 5, 6, 1, 2, 3]))) && good
  -- Optional tensors and an optional Float: attention with an explicit scale
  -- against softmax(q kᵀ · s) v written out by hand.
  let q ← Tensor.ofFloatArray (fa [1, 0, 0, 1, 1, 1]) #[3, 2]
  let k ← Tensor.ofFloatArray (fa [1, 2, 0, 1]) #[2, 2]
  let v ← Tensor.ofFloatArray (fa [1, 10, 100, 1000]) #[2, 2]
  let sdpa ← Ops.scaled_dot_product_attention q k v none 0 false (some 0.5) false
  let byHand ← (← (← (← q.matmul (← k.t)).mulScalar 0.5).softmax (-1)).matmul v
  good := (← check "scaled_dot_product_attention with scale = some 0.5"
    (close (← vals sdpa) (← vals byHand))) && good
  let sdpaDefault ← Ops.scaled_dot_product_attention q k v none 0 false none false
  let byHand' ← (← (← (← q.matmul (← k.t)).mulScalar (1 / Float.sqrt 2)).softmax (-1)).matmul v
  good := (← check "scaled_dot_product_attention with scale = none (1/√d)"
    (close (← vals sdpaDefault) (← vals byHand'))) && good
  -- Optional tensors left out: batch norm without affine weights.
  let bn ← Ops.batch_norm a none none none none true 0.1 0 false
  let bnv ← vals bn
  good := (← check "batch_norm with no weights centres each column"
    (close (fa [bnv[0]! + bnv[3]!, bnv[1]! + bnv[4]!, bnv[2]! + bnv[5]!]) (fa [0, 0, 0]) 1e-9)) && good
  -- An Int32 result.
  let one ← Tensor.ofFloatArray (fa [3]) #[1]
  good := (← check "is_nonzero" ((← Ops.is_nonzero one) == 1)) && good
  -- Errors from generated ops come back as IO errors.
  let err ← try (do let _ ← Ops.from_file "/nonexistent/torchproof" false (some 4) f64 cpu; pure "no error")
    catch e => pure (toString e)
  good := (← check s!"from_file error as IO error ({err.take 50}…)" (err != "no error")) && good
  let err2 ← try (do let _ ← Ops.cat #[a, q] 1; pure "no error") catch e => pure (toString e)
  good := (← check s!"cat shape error as IO error ({err2.take 50}…)" (err2 != "no error")) && good
  -- In place: `add_` changes its first argument.
  let z ← Ops.zeros #[2] f64 cpu
  let _ ← Ops.add_ z den
  good := (← check "add_ works in place" (close (← vals z) (fa [2, 2]))) && good
  -- Autograd through generated ops.
  let x ← (← Tensor.ofFloatArray (fa [1, -2, 3]) #[3]).setRequiresGrad true
  let l ← Ops.sum (← Ops.pow_tensor_scalar x 3) (-1)
  l.backward
  good := (← check "backward through pow and sum: d/dx Σ x³ = 3x²"
    (close (← vals (← x.grad)) (fa [3, 12, 27]))) && good
  return if good then 0 else 1
