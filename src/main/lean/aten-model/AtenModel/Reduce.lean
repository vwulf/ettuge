import AtenModel.Shape

/-!
# Reductions, scans and sorting (tier M2)

A reduction folds the entries of some axes into one. `reduceAxes` resolves the
`dim` argument the way torch does (none or `[]` means every axis, negative
counts from the end, a repeated axis is an error) and `reduceWith` builds the
result: the entry at output index `o` is the function applied to the *group*
of `o`, the entries whose other coordinates are `o`'s, in row-major order.
`get_reduceWith` states that.

The folds are left to right. libtorch adds in another order (it vectorises and
uses several accumulators), so sums agree to rounding, not bit for bit; the
checks scale their tolerance by the size of the terms. Which entry an `argmax`
picks, what NaN does and what an empty reduction gives are modelled exactly.
-/

namespace AtenModel

open T Scalar

/-- The reduced axes and the result's shape, or torch's error. -/
def reduceAxes (shape : List Nat) (dims : Option (List Int)) (keepdim : Bool) :
    Except String (List Nat × List Nat) := do
  let r := shape.length
  let red ← match dims with
    | none | some [] => pure (List.range r)
    | some ds => do
      let ws ← wrapDims ds r
      for k in ws do
        if ws.count k > 1 then throw s!"dim {k} appears multiple times in the list of dims"
      pure (ws.filter (· < r))
  let out := (List.range r).filterMap fun a =>
    if red.contains a then (if keepdim then some 1 else none) else some (shape.getD a 0)
  return (red, out)

/-- The full index for output index `o` and coordinates `c` along the reduced axes. -/
def mergeIndex (r : Nat) (red : List Nat) (keepdim : Bool) (o c : List Nat) : List Nat :=
  let kept := (List.range r).filter (!red.contains ·)
  (List.range r).map fun a =>
    if red.contains a then c.getD (red.idxOf a) 0
    else if keepdim then o.getD a 0 else o.getD (kept.idxOf a) 0

namespace T

variable {α : Type} [Inhabited α]

/-- The entries reduced into output index `o`, in row-major order. -/
def group (x : T α) (red : List Nat) (keepdim : Bool) (o : List Nat) : List α :=
  let rs := red.map (x.shape.getD · 0)
  (List.range (numel rs)).map fun k => x.get (mergeIndex x.shape.length red keepdim o (unravel rs k))

def reduceWith {β : Type} (x : T α) (red out : List Nat) (keepdim : Bool) (f : List α → β) : T β :=
  tabulate out fun o => f (x.group red keepdim o)

theorem get_reduceWith {β : Type} [Inhabited β] (x : T α) {red out : List Nat} {keepdim : Bool}
    (f : List α → β) {o : List Nat} (h : Valid out o) :
    (x.reduceWith red out keepdim f).get o = f (x.group red keepdim o) := get_tabulate _ h

end T

namespace Reduce

def sumL (xs : List Float) : Float := xs.foldl (· + ·) 0.0
def prodL (xs : List Float) : Float := xs.foldl (· * ·) 1.0
def meanL (xs : List Float) : Float := sumL xs / xs.length.toFloat
def maxL (xs : List Float) : Float := xs.foldl maximum (-inf)
def minL (xs : List Float) : Float := xs.foldl minimum inf

/-- Variance with `correction` (1 = unbiased): two passes, divided by
`max(n - correction, 0)`, so too few entries give ∞ or NaN, as in torch. -/
def varL (correction : Float) (xs : List Float) : Float :=
  let m := meanL xs
  let ss := sumL (xs.map fun x => (x - m) * (x - m))
  let d := xs.length.toFloat - correction
  ss / (if d < 0.0 then 0.0 else d)

/-- `logsumexp`: shift by the max, unless the max is infinite, then shift by 0. -/
def logsumexpL (xs : List Float) : Float :=
  let m := maxL xs
  let m := if m.isInf then 0.0 else m
  (sumL (xs.map fun x => (x - m).exp)).log + m

def normL (p : Float) (xs : List Float) : Float :=
  if p == inf then maxL (xs.map Float.abs)
  else if p == -inf then minL (xs.map Float.abs)
  else if p == 0.0 then sumL (xs.map fun x => bool (x != 0.0))
  else if p == 1.0 then sumL (xs.map Float.abs)
  else if p == 2.0 then (sumL (xs.map fun x => x * x)).sqrt
  else (sumL (xs.map fun x => x.abs ^ p)) ^ (1.0 / p)

/-- The index of the first largest entry; a NaN counts as larger than anything,
so the first NaN wins. -/
def argmaxL (xs : List Float) : Nat :=
  (xs.zipIdx.foldl (fun (best : Option (Float × Nat)) (x, i) =>
    match best with
    | none => some (x, i)
    | some (b, j) => if b.isNaN then some (b, j) else if x.isNaN || x > b then some (x, i) else some (b, j)) none
  |>.map (·.2)).getD 0

def argminL (xs : List Float) : Nat :=
  (xs.zipIdx.foldl (fun (best : Option (Float × Nat)) (x, i) =>
    match best with
    | none => some (x, i)
    | some (b, j) => if b.isNaN then some (b, j) else if x.isNaN || x < b then some (x, i) else some (b, j)) none
  |>.map (·.2)).getD 0

/-- Sorting order: NaN after every number; stable. -/
def lessNaNLast (a b : Float) : Bool := if a.isNaN then false else b.isNaN || a < b

/-- The positions of `xs` in ascending order (NaN last), stable. -/
def argsortL (xs : List Float) (descending : Bool) : List Nat :=
  let idx := xs.zipIdx
  let lt := fun (p q : Float × Nat) =>
    if descending then lessNaNLast q.1 p.1 || (!lessNaNLast p.1 q.1 && !lessNaNLast q.1 p.1 && p.2 < q.2)
    else lessNaNLast p.1 q.1 || (!lessNaNLast p.1 q.1 && !lessNaNLast q.1 p.1 && p.2 < q.2)
  (idx.mergeSort fun p q => lt p q || !(lt q p)).map (·.2)

end Reduce

namespace T

open Reduce

/-! ## Reductions to values -/

def reduceF (x : T Float) (dims : Option (List Int)) (keepdim : Bool) (f : List Float → Float) :
    Except String (T Float) := do
  let (red, out) ← reduceAxes x.shape dims keepdim
  return x.reduceWith red out keepdim f

/-- `amax`-style reductions refuse an empty axis. -/
def reduceNonEmpty (name : String) (x : T Float) (dims : Option (List Int)) (keepdim : Bool)
    (f : List Float → Float) : Except String (T Float) := do
  let (red, out) ← reduceAxes x.shape dims keepdim
  for a in red do
    if x.shape.getD a 0 == 0 then
      throw s!"{name}(): Expected reduction dim {a} to have non-zero size."
  if x.shape.isEmpty && numel x.shape == 0 then throw s!"{name}(): empty"
  return x.reduceWith red out keepdim f

def sum (x : T Float) (dims : Option (List Int)) (keepdim : Bool) := x.reduceF dims keepdim sumL
def mean (x : T Float) (dims : Option (List Int)) (keepdim : Bool) := x.reduceF dims keepdim meanL
def nansum (x : T Float) (dims : Option (List Int)) (keepdim : Bool) :=
  x.reduceF dims keepdim fun xs => sumL (xs.filter (!·.isNaN))
def prod (x : T Float) (dim : Option Int) (keepdim : Bool) := x.reduceF (dim.map ([·])) keepdim prodL
def amax (x : T Float) (dims : List Int) (keepdim : Bool) := x.reduceNonEmpty "amax" (some dims) keepdim maxL
def amin (x : T Float) (dims : List Int) (keepdim : Bool) := x.reduceNonEmpty "amin" (some dims) keepdim minL
def varC (x : T Float) (dims : Option (List Int)) (c : Float) (keepdim : Bool) := x.reduceF dims keepdim (varL c)
def stdC (x : T Float) (dims : Option (List Int)) (c : Float) (keepdim : Bool) :=
  x.reduceF dims keepdim fun xs => (varL c xs).sqrt
/-- With `dim = []` and `keepdim = false`, libtorch 2.15 fails: it reduces every
axis but adds back a max of shape `[1, …, 1]` in place into a 0-dim result. -/
def logsumexp (x : T Float) (dims : List Int) (keepdim : Bool) : Except String (T Float) := do
  if dims.isEmpty && !keepdim && !x.shape.isEmpty && numel x.shape != 0 then
    throw s!"output with shape [] doesn't match the broadcast shape {x.shape.map fun _ => 1}"
  x.reduceF (some dims) keepdim logsumexpL
/-- The +∞ norm and the negative norms (−∞ included) have no identity, so on an
empty tensor they refuse to reduce every axis, or an empty one. -/
def norm (x : T Float) (p : Float) (dims : List Int) (keepdim : Bool) : Except String (T Float) := do
  if numel x.shape == 0 && (p < 0.0 || p == inf) then
    if dims.isEmpty then
      throw s!"linalg.vector_norm cannot compute the {p} norm on an empty tensor because the operation does not have an identity"
    let (red, _) ← reduceAxes x.shape (some dims) keepdim
    for a in red do
      if x.shape.getD a 1 == 0 then
        throw s!"linalg.vector_norm cannot compute the {p} norm on the dimension {a}because this dimension is empty and the operation does not have an identity"
  x.reduceF (some dims) keepdim (normL p)
def any (x : T Float) (dim : Option Int) (keepdim : Bool) :=
  x.reduceF (dim.map ([·])) keepdim fun xs => bool (xs.any truthy)
def all (x : T Float) (dim : Option Int) (keepdim : Bool) :=
  x.reduceF (dim.map ([·])) keepdim fun xs => bool (xs.all truthy)
def countNonzero (x : T Float) (dim : Option Int) :=
  x.reduceF (dim.map ([·])) false fun xs => (xs.filter truthy).length.toFloat

/-- The whole-tensor `max()`/`min()`. -/
def maxAll (x : T Float) : Except String (T Float) := do
  if numel x.shape == 0 then
    throw "max(): Expected reduction dim to be specified for input.numel() == 0. Specify the reduction dim with the 'dim' argument."
  x.reduceF none false maxL
def minAll (x : T Float) : Except String (T Float) := do
  if numel x.shape == 0 then
    throw "min(): Expected reduction dim to be specified for input.numel() == 0. Specify the reduction dim with the 'dim' argument."
  x.reduceF none false minL

/-! ## Reductions to positions -/

/-- `argmax(dim)`; with no `dim`, the position in the flattened tensor. -/
def argExt (name : String) (pick : List Float → Nat) (x : T Float) (dim : Option Int) (keepdim : Bool) :
    Except String (T Float) := do
  if numel x.shape == 0 then
    match dim with
    | none => throw s!"{name}(): Expected reduction dim to be specified for input.numel() == 0."
    | some d =>
      let a ← wrapDim d x.shape.length
      if x.shape.getD a 1 == 0 || x.shape.isEmpty then
        throw s!"{name}(): Expected reduction dim {a} to have non-zero size."
  match dim with
  | none =>
    let flat := x.withShape [numel x.shape]
    let r ← flat.reduceF none keepdim fun xs => (pick xs).toFloat
    -- with keepdim and no dim, torch keeps the input's rank
    return if keepdim then r.withShape (x.shape.map fun _ => 1) else r
  | some d => x.reduceF (some [d]) keepdim fun xs => (pick xs).toFloat

def argmax := argExt "argmax" argmaxL
def argmin := argExt "argmin" argminL

/-- `max(dim)` / `min(dim)`: the values and their positions. -/
def maxDim (x : T Float) (d : Int) (keepdim : Bool) : Except String (T Float × T Float) := do
  let i ← argExt "max" argmaxL x (some d) keepdim
  let v ← x.reduceNonEmpty "max" (some [d]) keepdim maxL
  return (v, i)

def minDim (x : T Float) (d : Int) (keepdim : Bool) : Except String (T Float × T Float) := do
  let i ← argExt "min" argminL x (some d) keepdim
  let v ← x.reduceNonEmpty "min" (some [d]) keepdim minL
  return (v, i)

/-! ## Along one axis: scans, sorting, differences -/

/-- Apply `f` to each line along axis `d` (the entries that differ only in
coordinate `d`), producing a line of length `len`. -/
def alongAxis (x : T Float) (d : Nat) (len : Nat) (f : List Float → List Float) : T Float :=
  tabulate (setAt x.shape d len) fun i =>
    let n := x.shape.getD d 0
    let line := (List.range n).map fun k => x.get (setAt i d k)
    (f line).getD (i.getD d 0) 0.0

def scan (op : Float → Float → Float) (xs : List Float) : List Float :=
  match xs with
  | [] => []
  | x :: rest => (rest.foldl (fun (acc, s) y => let s := op s y; (acc ++ [s], s)) ([x], x)).1

def scanAxis (x : T Float) (dim : Int) (f : List Float → List Float) : Except String (T Float) := do
  let d ← wrapDim dim x.shape.length
  if x.shape.isEmpty then return x.withShape [] |> fun y => { y with data := (f x.data.toList).toArray }
  return x.alongAxis d (x.shape.getD d 0) f

def cumsum (x : T Float) (dim : Int) := x.scanAxis dim (scan (· + ·))
def cumprod (x : T Float) (dim : Int) := x.scanAxis dim (scan (· * ·))

/-- ATen's `_log_add_exp_helper`. -/
def logAddExp (a b : Float) : Float :=
  let mn := if a.isNaN then a else if b.isNaN then b else if a < b then a else b
  let mx := if a.isNaN then a else if b.isNaN then b else if a < b then b else a
  if mn != mx || mn.isFinite then log1p (mn - mx).exp + mx else a

def logcumsumexp (x : T Float) (dim : Int) := x.scanAxis dim (scan logAddExp)

/-- Running max/min with its position: a later entry wins ties, and a NaN always
takes over (so the position is that of the latest NaN). -/
def cumExt (better : Float → Float → Bool) (xs : List Float) : List Float × List Float :=
  let step := fun (acc : List (Float × Nat)) (p : Float × Nat) =>
    match acc.getLast? with
    | none => acc ++ [p]
    | some (b, j) => if p.1.isNaN then acc ++ [p] else if b.isNaN then acc ++ [(b, j)]
      else if better p.1 b then acc ++ [p] else acc ++ [(b, j)]
  let r := xs.zipIdx.foldl step []
  (r.map (·.1), r.map fun p => p.2.toFloat)

def cumExtAxis (better : Float → Float → Bool) (x : T Float) (dim : Int) : Except String (T Float × T Float) := do
  let v ← x.scanAxis dim fun xs => (cumExt better xs).1
  let i ← x.scanAxis dim fun xs => (cumExt better xs).2
  return (v, i)

def cummax := cumExtAxis (fun a b => a ≥ b)
def cummin := cumExtAxis (fun a b => a ≤ b)

def sort (x : T Float) (dim : Int) (descending : Bool) : Except String (T Float × T Float) := do
  let v ← x.scanAxis dim fun xs => (argsortL xs descending).map (xs.getD · 0.0)
  let i ← x.scanAxis dim fun xs => (argsortL xs descending).map (·.toFloat)
  return (v, i)

def topk (x : T Float) (k : Int) (dim : Int) (largest : Bool) : Except String (T Float × T Float) := do
  let d ← wrapDim dim x.shape.length
  let n : Int := if x.shape.isEmpty then 1 else x.shape.getD d 0
  if k < 0 ∨ k > n then throw "selected index k out of range"
  let pick := fun (xs : List Float) => (argsortL xs largest).take k.toNat
  if x.shape.isEmpty then return (x, ⟨[], #[0.0]⟩)  -- a 0-dim tensor is its own top-1
  let v := x.alongAxis d k.toNat fun xs => (pick xs).map (xs.getD · 0.0)
  let i := x.alongAxis d k.toNat fun xs => (pick xs).map (·.toFloat)
  return (v, i)

/-- `kthvalue`: the k-th smallest (from 1) along `dim`, NaN largest. -/
def kthvalue (x : T Float) (k dim : Int) (keepdim : Bool) : Except String (T Float × T Float) := do
  let d ← wrapDim dim x.shape.length
  let n : Int := if x.shape.isEmpty then 1 else x.shape.getD d 0
  if k < 1 ∨ k > n then throw s!"kthvalue(): selected number k out of range for dimension {d}"
  let (red, out) ← reduceAxes x.shape (some [dim]) keepdim
  let v := x.reduceWith red out keepdim fun xs => xs.getD ((argsortL xs false).getD (k.toNat - 1) 0) 0.0
  let i := x.reduceWith red out keepdim fun xs => ((argsortL xs false).getD (k.toNat - 1) 0).toFloat
  return (v, i)

/-- `median(dim)`: the lower median, or the first NaN if there is one. -/
def medianDim (x : T Float) (dim : Int) (keepdim : Bool) : Except String (T Float × T Float) := do
  let d ← wrapDim dim x.shape.length
  if !x.shape.isEmpty && x.shape.getD d 0 == 0 then
    throw s!"median(): Expected reduction dim {d} to have non-zero size."
  let (red, out) ← reduceAxes x.shape (some [dim]) keepdim
  let pos := fun (xs : List Float) =>
    match xs.findIdx? (·.isNaN) with
    | some j => j
    | none => (argsortL xs false).getD ((xs.length - 1) / 2) 0
  return (x.reduceWith red out keepdim fun xs => xs.getD (pos xs) 0.0,
          x.reduceWith red out keepdim fun xs => (pos xs).toFloat)

def medianAll (x : T Float) : Except String (T Float) := do
  let xs := x.data.toList
  if xs.isEmpty then return ⟨[], #[nan]⟩
  if xs.any (·.isNaN) then return ⟨[], #[nan]⟩
  return ⟨[], #[xs.getD ((argsortL xs false).getD ((xs.length - 1) / 2) 0) 0.0]⟩

/-- `diff(n, dim)`: `n` rounds of differences of neighbours along `dim`. -/
def diff (x : T Float) (n : Int) (dim : Int) : Except String (T Float) := do
  if x.shape.isEmpty then throw "diff expects input to be at least one-dimensional"
  if n < 0 then throw s!"order must be non-negative but got {n}"
  if n == 0 then return x  -- before the dimension is checked
  let d ← wrapDim dim x.shape.length
  let len := x.shape.getD d 0
  let once := fun (xs : List Float) => (xs.zip (xs.drop 1)).map fun (a, b) => b - a
  let rounds := fun (xs : List Float) => (List.range n.toNat).foldl (fun ys _ => once ys) xs
  return x.alongAxis d (len - n.toNat) rounds

end T

end AtenModel
