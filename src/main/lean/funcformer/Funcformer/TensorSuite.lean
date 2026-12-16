import Funcformer.Tensor

/-!
# The backend suite

Checks that any `Backend T Float` must pass, run here on `Dense` and `Flat`
(and, later, on libtorch):

* **round trip**: `toDense (ofDense x) = x`;
* **softmax**: every row of `softmaxRows` sums to one;
* **agreement**: on random weights and inputs, `BlockT.run` matches `Block.run`
  (the proved code) within a tolerance;
* **equivariance**: permuting the input tokens permutes the output tokens.

`lake exe funcformer-tensor-suite` runs it over many seeds and exits non-zero on a
failure. The `#guard`s below run one seed at build time, so `lake build` fails if
the backends drift from the reference.

Core Lean only.
-/

namespace Funcformer.TensorSuite

open Funcformer Funcformer.Backend

/-! ## Seeded random tensors -/

/-- A 64-bit linear congruential generator (Knuth's MMIX constants). -/
structure Rng where
  state : UInt64

def Rng.next (g : Rng) : Float × Rng :=
  let s := g.state * 6364136223846793005 + 1442695040888963407
  -- The top 53 bits, scaled to [-1, 1).
  let u := (s >>> 11).toFloat / 9007199254740992.0
  (2 * u - 1, ⟨s⟩)

def Rng.floats (g : Rng) (k : Nat) : List Float × Rng := Id.run do
  let mut g := g
  let mut out : Array Float := #[]
  for _ in [0:k] do
    let (x, g') := g.next
    out := out.push x
    g := g'
  return (out.toList, g)

def Rng.dense (g : Rng) (s : List Nat) : Dense Float s × Rng :=
  let (xs, g) := g.floats (Dense.numel s)
  (Dense.ofList 0 s xs, g)

/-- Random weights for a block of widths `d`, `k`, `h`, scaled down so the
softmax does not saturate. -/
def Rng.block (g : Rng) (d k h : Nat) : Block (Vec d) (Vec k) (Vec h) Float × Rng :=
  let sc (x : Float) := 0.5 * x
  let (wq, g) := g.dense [k, d]
  let (wk, g) := g.dense [k, d]
  let (wv, g) := g.dense [d, d]
  let (w₁, g) := g.dense [h, d]
  let (b₁, g) := g.dense [h]
  let (w₂, g) := g.dense [d, h]
  let (b₂, g) := g.dense [d]
  let m {r c : Nat} (w : Vec r (Vec c Float)) := (fun row => sc <$> row) <$> w
  ({ wq := m wq, wk := m wk, wv := m wv, l₁ := ⟨m w₁, b₁⟩, l₂ := ⟨m w₂, b₂⟩ }, g)

/-! ## Comparing tensors -/

def maxDiff (s : List Nat) (a b : Dense Float s) : Float :=
  (Dense.toList s a).zip (Dense.toList s b) |>.foldl (fun m p => max m (Float.abs (p.1 - p.2))) 0

/-- Reverse the order of the tokens. -/
def revRows {n d : Nat} (xs : Vec n (Vec d Float)) : Vec n (Vec d Float) :=
  Vec.ofFn fun i => xs.get (Fin.rev i)

/-! ## The checks, for any backend -/

structure Report where
  roundTrip : Float := 0
  softmaxSum : Float := 0
  vsReference : Float := 0
  equivariance : Float := 0
  deriving Repr

def Report.max (a b : Report) : Report where
  roundTrip := Max.max a.roundTrip b.roundTrip
  softmaxSum := Max.max a.softmaxSum b.softmaxSum
  vsReference := Max.max a.vsReference b.vsReference
  equivariance := Max.max a.equivariance b.equivariance

/-- Run every check once, on widths `d = 4`, `k = 3`, `h = 5` and `n = 6` tokens. -/
def check (T : List Nat → Type) [Backend T Float] (seed : Nat) : Report :=
  let g : Rng := ⟨seed.toUInt64 * 2654435761 + 1⟩
  let (blk, g) := g.block 4 3 5
  let (xs, g) := g.dense [6, 4]
  let (sc, _) := g.dense [6, 7]
  let scale := Float.sqrt 3
  let t : BlockT T 4 3 5 := BlockT.ofBlock blk
  let run (x : Vec 6 (Vec 4 Float)) : Vec 6 (Vec 4 Float) :=
    toDense (T := T) (t.run scale (ofDense (T := T) (s := [6, 4]) x))
  let out := run xs
  let ref := blk.run (softmax scale) relu xs
  let sm : Vec 6 (Vec 7 Float) := toDense (T := T) (softmaxRows (T := T) 1 (ofDense (T := T) (s := [6, 7]) sc))
  { roundTrip := maxDiff [6, 4] (toDense (T := T) (ofDense (T := T) (s := [6, 4]) xs)) xs
    softmaxSum := (Vec.toList sm).foldl (fun m row => Max.max m (Float.abs (counit row - 1))) 0
    vsReference := maxDiff [6, 4] out ref
    equivariance := maxDiff [6, 4] (run (revRows xs)) (revRows out) }

/-- Every report over seeds `0 … count - 1`, combined by taking maxima. -/
def checkMany (T : List Nat → Type) [Backend T Float] (count : Nat) : Report :=
  (List.range count).foldl (fun r s => r.max (check T s)) {}

def Report.ok (r : Report) (tol : Float) : Bool :=
  r.roundTrip == 0 && r.softmaxSum ≤ tol && r.vsReference ≤ tol && r.equivariance ≤ tol

-- At build time: one seed on each backend. `Dense` is the reference itself, and
-- `Flat` adds in the same order, so both agree with it exactly.
#guard (check (Dense Float) 1).vsReference == 0
#guard (check Flat 1).vsReference == 0
#guard (check Flat 1).ok 1e-12

/-- `x` in scientific notation with three significant digits, or `0`. -/
def sci (x : Float) : String :=
  if x == 0 then "0" else
  let e := (Float.floor (Float.log10 (Float.abs x))).toInt64.toInt
  let m := x / Float.pow 10 (Float.ofInt e)
  s!"{Float.round (m * 100) / 100}e{e}"

/-! ## A rough timing, reference against flat -/

def timeBlock (T : List Nat → Type) [Backend T Float] (reps : Nat) : IO Nat := do
  let g : Rng := ⟨42⟩
  let (blk, g) := g.block 32 16 64
  let (xs, _) := g.dense [64, 32]
  let t : BlockT T 32 16 64 := BlockT.ofBlock blk
  let x := ofDense (T := T) (s := [64, 32]) xs
  let start ← IO.monoMsNow
  let mut acc : Float := 0
  for r in [0:reps] do
    let y : Vec 64 (Vec 32 Float) := toDense (T := T) (t.run (Float.sqrt 16 + r.toFloat * 1e-9) x)
    acc := acc + (y.get ⟨0, by decide⟩).get ⟨0, by decide⟩
  let stop ← IO.monoMsNow
  if acc.isNaN then IO.println "  (NaN)"
  return stop - start

end Funcformer.TensorSuite

open Funcformer Funcformer.TensorSuite in
def main : IO UInt32 := do
  let seeds := 200
  let tol := 1e-12
  IO.println s!"Funcformer backend suite: {seeds} seeds, tolerance {sci tol}\n"
  let mut failed := false
  for (name, r) in [("Dense (reference)", checkMany (Dense Float) seeds), ("Flat (FloatArray)", checkMany Flat seeds)] do
    let ok := r.ok tol
    failed := failed || !ok
    IO.println s!"{name}: {if ok then "ok" else "FAILED"}"
    IO.println s!"  round trip max diff     {sci r.roundTrip}"
    IO.println s!"  softmax row sum - 1     {sci r.softmaxSum}"
    IO.println s!"  vs Block.run max diff   {sci r.vsReference}"
    IO.println s!"  equivariance max diff   {sci r.equivariance}"
  IO.println "\nOne block, 64 tokens, d = 32, k = 16, h = 64, 5 runs:"
  IO.println s!"  Dense {← timeBlock (Dense Float) 5} ms"
  IO.println s!"  Flat  {← timeBlock Flat 5} ms"
  return if failed then 1 else 0
