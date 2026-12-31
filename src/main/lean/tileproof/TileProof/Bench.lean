import TileProof.Farm
import TileProof.Check

/-!
# What the GPU programs share

`tileproof-metal` and `tileproof-cuda` run the same suites on a GPU and time
kernels against the same references. The suites, the comparison and the
references as tight loops are here.

Core Lean only.
-/

namespace TileProof.Bench

open TileProof TileProof.Check TileProof.Farm

/-- `max |a - b| / max(1, |b|)`; `∞` for different lengths or a NaN. -/
def scaledDiff (a b : FloatArray) : Float := Id.run do
  if a.size != b.size then return Float.inf
  let mut m : Float := 0
  for i in [0:a.size] do
    let x := a.get! i
    let y := b.get! i
    -- Equal infinities (a row of all-masked values) agree.
    let e := if x == y then 0 else Float.abs (x - y) / max 1 (Float.abs y)
    m := if e.isNaN then Float.inf else max m e
  return m

structure Suite where
  name : String
  gen : Nat → Except String Case

def suites : List Suite :=
  ⟨"ProofFormer block", caseForSeed⟩ :: examples.map fun e => ⟨e.name, e.gen⟩

/-- Every kernel the suites launch, from each suite's seed-1 case. -/
def allKernels : List Kernel :=
  kernelsOf (suites.filterMap fun s => (s.gen 1).toOption)

@[noinline] def force {α : Type} (f : Unit → α) : IO α := pure (f ())

def secondsSince (t0 : Nat) : IO Float := do
  return ((← IO.monoNanosNow) - t0).toFloat / 1e9

def fmt (secs : Float) : String :=
  if secs < 1e-3 then s!"{sci (secs * 1e6)} µs"
  else if secs < 1 then s!"{sci (secs * 1e3)} ms"
  else s!"{sci secs} s"

/-- One timing: a launch over `mem`, its output, and the reference for it. -/
structure Bench where
  name : String
  shape : String
  mem : Mem
  launch : Launch
  out : String
  ref : Unit → FloatArray

/-! The timing references: the farm's references, written as tight loops over
`FloatArray` (each softmax denominator computed once), so the CPU side is plain
Lean at its fastest on one core, not the farm's checking code. -/

def vaddRef (x y : FloatArray) : FloatArray := Id.run do
  let mut o := FloatArray.emptyWithCapacity x.size
  for i in [0:x.size] do o := o.push (x.get! i + y.get! i)
  return o

/-- `a b` for `a : n × k`, `b : k × m`. -/
def matmulRef (n k m : Nat) (a b : FloatArray) : FloatArray := Id.run do
  let mut o := FloatArray.emptyWithCapacity (n * m)
  for i in [0:n] do
    for j in [0:m] do
      let mut acc : Float := 0
      for l in [0:k] do acc := acc + a.get! (i * k + l) * b.get! (l * m + j)
      o := o.push acc
  return o

/-- `exp xᵢⱼ / Σₖ exp xᵢₖ` for `x : n × m`. -/
def softmaxRows (n m : Nat) (x : FloatArray) : FloatArray := Id.run do
  let mut o := FloatArray.emptyWithCapacity (n * m)
  for i in [0:n] do
    let mut den : Float := 0
    for j in [0:m] do den := den + Float.exp (x.get! (i * m + j))
    for j in [0:m] do o := o.push (Float.exp (x.get! (i * m + j)) / den)
  return o

/-- `res + softmax(q kᵀ / scale) v`, for `q : n × d`, `k : m × d`, `v : m × d`. -/
def attentionRef (n m d : Nat) (scale : Float) (q k v res : FloatArray) : FloatArray := Id.run do
  let mut o := FloatArray.emptyWithCapacity (n * d)
  for i in [0:n] do
    let mut s := FloatArray.emptyWithCapacity m
    for j in [0:m] do
      let mut acc : Float := 0
      for l in [0:d] do acc := acc + q.get! (i * d + l) * k.get! (j * d + l)
      s := s.push (acc / scale)
    let p := softmaxRows 1 m s
    for c in [0:d] do
      let mut acc : Float := 0
      for j in [0:m] do acc := acc + p.get! j * v.get! (j * d + c)
      o := o.push (res.get! (i * d + c) + acc)
  return o

/-- A launch binding the kernel's parameters to matrices of the same names. -/
def one (k : Kernel) (scalars : List (String × Float) := []) : Launch :=
  { kernel := k, mats := k.mats.map fun p => (p.name, p.name), scalars }

/-- A ratio to two significant figures, in plain digits. -/
def ratio (x : Float) : String :=
  if x ≥ 100 then s!"{(Float.round x).toUInt64}" else
  let t := (Float.round (x * 10)).toUInt64
  s!"{t / 10}.{t % 10}"

end TileProof.Bench
