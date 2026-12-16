import TorchProof.FFI

/-! `torchproof-smoke`: the spike's checks. Each line prints `ok` or the reason it failed. -/

open TorchProof

def close (a b : FloatArray) (tol : Float := 1e-12) : Bool :=
  a.size == b.size && (List.range a.size).all fun i => Float.abs (a[i]! - b[i]!) ≤ tol

def check (name : String) (ok : Bool) : IO Bool := do
  IO.println s!"{if ok then "ok  " else "FAIL"} {name}"
  return ok

/-- Resident memory in kB from `/proc/self/status` (Linux), or `none`. -/
def rssKb : IO (Option Nat) := do
  try
    let txt ← IO.FS.readFile "/proc/self/status"
    let line := (txt.splitOn "\n").find? (·.startsWith "VmRSS:")
    return line.bind fun l => ((l.drop 6).trimAscii.toString.takeWhile Char.isDigit).toNat?
  catch _ => return none

def main : IO UInt32 := do
  let mut good := true
  -- Round trip and shape.
  let a ← Tensor.ofFloatArray ⟨#[1, 2, 3, 4, 5, 6]⟩ #[2, 3]
  good := (← check "round trip" (close (← a.toFloatArray) ⟨#[1, 2, 3, 4, 5, 6]⟩)) && good
  good := (← check "shape" ((← a.shape) == #[2, 3])) && good
  -- matmul: [[1,2,3],[4,5,6]] · [[1,0],[0,1],[1,1]] = [[4,5],[10,11]].
  let b ← Tensor.ofFloatArray ⟨#[1, 0, 0, 1, 1, 1]⟩ #[3, 2]
  good := (← check "matmul" (close (← (← a.matmul b).toFloatArray) ⟨#[4, 5, 10, 11]⟩)) && good
  -- linear: x Wᵀ + bias.
  let w ← Tensor.ofFloatArray ⟨#[1, 0, 1, 0, 1, 0]⟩ #[2, 3]
  let bias ← Tensor.ofFloatArray ⟨#[10, 20]⟩ #[2]
  good := (← check "linear" (close (← (← a.linear w (some bias)).toFloatArray) ⟨#[14, 22, 20, 25]⟩)) && good
  -- softmax rows sum to one.
  let s ← (← a.softmax (-1)).toFloatArray
  good := (← check "softmax" (Float.abs (s[0]! + s[1]! + s[2]! - 1) < 1e-12)) && good
  -- A shape error in libtorch comes back as an IO error, not a crash.
  let err ← try (do let _ ← a.matmul a; pure "no error") catch e => pure (toString e)
  good := (← check s!"C++ exception as IO error ({err.take 60}…)" (err != "no error")) && good
  -- Autograd: d/dx Σ (x ⊙ x) = 2x.
  let x ← (← Tensor.ofFloatArray ⟨#[1, -2, 3]⟩ #[3]).setRequiresGrad true
  let l ← (← x.mul x).sum
  l.backward
  good := (← check "backward" (close (← (← x.grad).toFloatArray) ⟨#[2, -4, 6]⟩)) && good
  -- Many short-lived tensors: Lean's reference counting frees each one.
  let mut acc : Float := 0
  for i in [0:20000] do
    let t ← Tensor.ofFloatArray ⟨#[i.toFloat, 1]⟩ #[2]
    acc := acc + (← (← t.sum).toFloatArray)[0]!
  good := (← check "20000 tensors allocated and freed" (acc == 200010000)) && good
  -- 2000 tensors of 100,000 Float64s each would hold 1.6 GB if none were freed.
  let big : FloatArray := ⟨Array.replicate 100000 1.0⟩
  let before ← rssKb
  for _ in [0:2000] do
    let t ← Tensor.ofFloatArray big #[100000]
    let _ ← (← t.mul t).sum
  let after ← rssKb
  match before, after with
  | some b, some a =>
    good := (← check s!"no leak: RSS grew {(a - b) / 1024} MB over 2000 × 800 kB tensors" (a < b + 200 * 1024)) && good
  | _, _ => IO.println "skip leak check (no /proc/self/status)"
  IO.println s!"MPS available: {← Tensor.hasMps ()}"
  return if good then 0 else 1
