import AtenModel.Reduce

/-!
# Indexing and strided views (tier M2)

Index tensors are `T Int`. Reading operations (`indexSelect`, `gather`, `take`,
`index`, `maskedSelect`) are index rules again, built with `tabulate`. Writing
operations (`scatter*`, `indexAdd`, `indexCopy`, `put`, `indexPut`) start from a
copy of `self` and apply one update per index entry, in row-major order of the
index. When two updates hit the same entry, `scatter`, `indexCopy`, `put` and
`indexPut` without accumulation are nondeterministic in libtorch, so the model
picks the last and the checks only use distinct targets there.

`asStrided` is the general strided view: entry `i` is storage entry
`offset + Σ iₖ·strideₖ`. Every view torch has (`transpose`, `narrow`, `select`,
`expand`, `diagonal`, `unfold`, …) is one, and `unfold` is written that way.
-/

namespace AtenModel

open T Scalar

namespace T

variable {α : Type} [Inhabited α]

/-- Copy `self` and apply updates `(index, value)` with `combine old new`. -/
def update (self : T Float) (ups : List (List Nat × Float)) (combine : Float → Float → Float) : T Float :=
  ⟨self.shape, ups.foldl (fun d (i, v) =>
    let k := ravel self.shape i
    d.modify k (combine · v)) self.data⟩

/-- An index entry `i` for an axis of size `n`, negative counting from the end. -/
def wrapIndex (i : Int) (n : Nat) (d : Nat) : Except String Nat :=
  if -(n : Int) ≤ i ∧ i < n then .ok (if i < 0 then (i + n).toNat else i.toNat)
  else .error s!"index {i} is out of bounds for dimension {d} with size {n}"

def checkIndex (i : Int) (n : Nat) : Except String Nat :=
  if 0 ≤ i ∧ i < n then .ok i.toNat else .error "index out of range in self"

def indexSelect (x : T Float) (dim : Int) (idx : T Int) : Except String (T Float) := do
  if idx.shape.length > 1 then throw "index_select(): Index is supposed to be a vector"
  let d ← wrapDim dim x.shape.length
  let n := x.shape.getD d 1
  if x.shape.isEmpty && numel idx.shape != 1 then
    throw s!"index_select(): Index to scalar can have only 1 value, got {numel idx.shape} value(s)"
  let ks ← idx.data.toList.mapM (checkIndex · n)
  if x.shape.isEmpty then return x
  return tabulate (setAt x.shape d ks.length) fun i => x.get (setAt i d (ks.getD (i.getD d 0) 0))

def gather (x : T Float) (dim : Int) (idx : T Int) : Except String (T Float) := do
  let r := x.shape.length
  let d ← wrapDim dim r
  if idx.shape.length != r && numel idx.shape != 0 then
    throw "Index tensor must have the same number of dimensions as input tensor"
  for a in List.range r do
    if a != d && idx.shape.getD a 0 > x.shape.getD a 0 then
      throw s!"Size does not match at dimension {a} expected index {idx.shape} to be no larger than self {x.shape} apart from dimension {d}"
  let n := x.shape.getD d 1
  for v in idx.data do
    if v < 0 ∨ v ≥ n then throw s!"index {v} is out of bounds for dimension {d} with size {n}"
  return tabulate idx.shape fun i => x.get (setAt i d (idx.get i).toNat)

/-- The shared checks of `scatter`-like operations. -/
def scatterChecks (self : T Float) (d : Nat) (idx : T Int) (srcShape : Option (List Nat)) : Except String Unit := do
  let r := self.shape.length
  if numel idx.shape == 0 then return
  if idx.shape.length != r then throw "Index tensor must have the same number of dimensions as self tensor"
  if let some ss := srcShape then
    if ss.length != r then throw "Index tensor must have the same number of dimensions as src tensor"
    for a in List.range r do
      if idx.shape.getD a 0 > ss.getD a 0 then throw s!"Expected index {idx.shape} to be no larger than src {ss}"
  for a in List.range r do
    if a != d && idx.shape.getD a 0 > self.shape.getD a 0 then
      throw s!"Expected index {idx.shape} to be no larger than self {self.shape} apart from dimension {d}"
  let n := self.shape.getD d 1
  for v in idx.data do
    if v < 0 ∨ v ≥ n then throw s!"index {v} is out of bounds for dimension {d} with size {n}"

/-- The updates of a scatter: for each index position `p`, the target is `p`
with coordinate `d` replaced by `idx[p]`. -/
def scatterUpdates (d : Nat) (idx : T Int) (val : List Nat → Float) : List (List Nat × Float) :=
  (List.range (numel idx.shape)).map fun k =>
    let p := unravel idx.shape k
    (setAt p d (idx.get p).toNat, val p)

def scatterWith (self : T Float) (dim : Int) (idx : T Int) (src : Option (T Float)) (value : Float)
    (combine : Float → Float → Float) : Except String (T Float) := do
  let d ← wrapDim dim self.shape.length
  scatterChecks self d idx (src.map (·.shape))
  let val := fun p => match src with | some s => s.get p | none => value
  return self.update (scatterUpdates d idx val) combine

def scatter (self : T Float) (dim : Int) (idx : T Int) (src : T Float) :=
  self.scatterWith dim idx (some src) 0.0 fun _ v => v
def scatterValue (self : T Float) (dim : Int) (idx : T Int) (value : Float) :=
  self.scatterWith dim idx none value fun _ v => v
def scatterAdd (self : T Float) (dim : Int) (idx : T Int) (src : T Float) :=
  self.scatterWith dim idx (some src) 0.0 (· + ·)

/-- `scatter_reduce(…, include_self)`: each target is reduced over the values
sent to it, and over its own value too if `includeSelf`. A target nothing is
sent to keeps its value. -/
def scatterReduce (self : T Float) (dim : Int) (idx : T Int) (src : T Float) (reduce : String)
    (includeSelf : Bool) : Except String (T Float) := do
  let d ← wrapDim dim self.shape.length
  scatterChecks self d idx (some src.shape)
  let ups := scatterUpdates d idx src.get
  let op ← match reduce with
    | "sum" | "mean" => pure (fun (a b : Float) => a + b)
    | "prod" => pure (· * ·)
    | "amax" => pure maximum
    | "amin" => pure minimum
    | r => throw s!"reduce argument must be either sum, prod, mean, amax or amin, got {r}"
  -- per target: the reduction of what was sent, and how many values were sent
  let n := numel self.shape
  let init : Array (Option Float × Nat) := Array.replicate n (none, 0)
  let acc := ups.foldl (fun a (i, v) =>
    let k := ravel self.shape i
    a.modify k fun (r, c) => (some (match r with | none => v | some r => op r v), c + 1)) init
  return ⟨self.shape, (self.data.zip acc).map fun (x, (r, c)) =>
    match r with
    | none => x
    | some r =>
      let t := if includeSelf then op x r else r
      if reduce == "mean" then t / (c + (if includeSelf then 1 else 0)).toFloat else t⟩

/-- The older `scatter(…, reduce)`: `add` or `multiply` into `self`. -/
def scatterReduceLegacy (self : T Float) (dim : Int) (idx : T Int) (src : T Float) (reduce : String) :
    Except String (T Float) := do
  match reduce with
  | "add" => self.scatterWith dim idx (some src) 0.0 (· + ·)
  | "multiply" => self.scatterWith dim idx (some src) 0.0 (· * ·)
  | _ => throw "reduce argument must be either add or multiply."

/-- The checks of `index_add` / `index_copy`. -/
def indexWriteChecks (self : T Float) (d : Nat) (idx : T Int) (src : T Float) : Except String Unit := do
  if idx.shape.length > 1 then throw "Index is supposed to be a vector"
  if src.shape.length != self.shape.length then
    throw "source tensor shape must match self tensor shape, excluding the specified dimension"
  for a in List.range self.shape.length do
    if a != d && src.shape.getD a 0 != self.shape.getD a 0 then
      throw "source tensor shape must match self tensor shape, excluding the specified dimension"
  if src.shape.getD d 1 != numel idx.shape then
    throw "Number of indices should be equal to source.size(dim)"
  let n := self.shape.getD d 1
  -- ATen's loop for rank > 1 returns early on an empty `self`, before reading the
  -- index values; the rank-1 loop checks them
  if numel self.shape == 0 && self.shape.length > 1 then return
  for v in idx.data do
    if v < 0 ∨ v ≥ n then throw "index out of range in self"

def indexWrite (self : T Float) (dim : Int) (idx : T Int) (src : T Float) (combine : Float → Float → Float) :
    Except String (T Float) := do
  let d ← wrapDim dim self.shape.length
  indexWriteChecks self d idx src
  let ups := (List.range (numel src.shape)).map fun k =>
    let p := unravel src.shape k
    (setAt p d (idx.data[p.getD d 0]!).toNat, src.get p)
  return self.update ups combine

def indexAdd (self : T Float) (dim : Int) (idx : T Int) (src : T Float) := self.indexWrite dim idx src (· + ·)
def indexCopy (self : T Float) (dim : Int) (idx : T Int) (src : T Float) := self.indexWrite dim idx src fun _ v => v

def indexFill (self : T Float) (dim : Int) (idx : T Int) (value : Float) : Except String (T Float) := do
  if idx.shape.length > 1 then throw "Index has to be a vector/scalar"
  let d ← wrapDim dim self.shape.length
  let n := if self.shape.isEmpty then 1 else self.shape.getD d 0
  -- An empty `self` is returned without looking at the index values. But first
  -- libtorch views the index with `self`'s shape, `d` resized to the index
  -- count, over `self`'s (empty) storage; if that view isn't empty it fails.
  if numel self.shape == 0 then
    if !self.shape.isEmpty && numel (setAt self.shape d (numel idx.shape)) != 0 then
      throw s!"setStorage: sizes {setAt self.shape d (numel idx.shape)} are out of bounds for storage of size 0"
    return self
  let ks ← idx.data.toList.mapM fun v => do
    if v < -(n : Int) ∨ v ≥ n then throw s!"index {v} is out of bounds for dimension {d} with size {n}"
    pure (if v < 0 then (v + n).toNat else v.toNat)
  return tabulate self.shape fun i => if ks.contains (i.getD d 0) then value else self.get i

/-- The mask read at `self`'s index `i`, broadcast; the mask may not have more axes. -/
def maskedFill (self : T Float) (mask : T Float) (value : Float) : Except String (T Float) := do
  let o ← broadcastShapes self.shape mask.shape
  return tabulate o fun i => if truthy (mask.bget i) then value else self.bget i

def maskedSelect (self : T Float) (mask : T Float) : Except String (T Float) := do
  let o ← broadcastShapes self.shape mask.shape
  let picked := (List.range (numel o)).filterMap fun k =>
    let i := unravel o k
    if truthy (mask.bget i) then some (self.bget i) else none
  return ⟨[picked.length], picked.toArray⟩

def take (self : T Float) (idx : T Int) : Except String (T Float) := do
  let n := numel self.shape
  let ks ← idx.data.toList.mapM fun v => do
    if v < -(n : Int) ∨ v ≥ n then
      throw s!"out of range: tried to access index {v} on a tensor of {n} elements."
    pure (if v < 0 then (v + n).toNat else v.toNat)
  return ⟨idx.shape, (ks.map (self.data[·]!)).toArray⟩

def put (self : T Float) (idx : T Int) (src : T Float) (accumulate : Bool) : Except String (T Float) := do
  let n := numel self.shape
  if numel idx.shape != numel src.shape then
    throw s!"put_(): Expected source and index to have the same number of elements, but got source.numel() = {numel src.shape}, index.numel() = {numel idx.shape}"
  let ks ← idx.data.toList.mapM fun v => do
    if v < -(n : Int) ∨ v ≥ n then
      throw s!"out of range: tried to access index {v} on a tensor of {n} elements."
    pure (if v < 0 then (v + n).toNat else v.toNat)
  let d := (ks.zip src.data.toList).foldl (fun d (k, v) => d.modify k fun o => if accumulate then o + v else v) self.data
  return ⟨self.shape, d⟩

/-! ## Advanced indexing: `x[i₀, :, i₂]` -/

/-- The plan of `index(indices)`: the broadcast shape `B` of the index tensors,
the result shape, and for each result index the index of `x` it reads. -/
def advancedPlan (x : T Float) (indices : List (Option (T Int))) :
    Except String (List Nat × (List Nat → Except String (List Nat))) := do
  let r := x.shape.length
  if indices.length > r then
    throw s!"too many indices for tensor of dimension {r} (got {indices.length})"
  let ix := indices ++ List.replicate (r - indices.length) none
  let pos := (List.range r).filter fun a => (ix.getD a none).isSome
  let ts := pos.filterMap (ix.getD · none)
  let some t0 := ts.head? | throw "at least one index tensor is needed"
  let b ← ts.foldlM (fun s t => broadcastShapes s t.shape) t0.shape
  -- every index is checked, even when the result is empty
  for a in pos do
    let t := (ix.getD a none).getD default
    for v in t.data do
      discard <| wrapIndex v (x.shape.getD a 0) a
  let rest := (List.range r).filter (!pos.contains ·)
  let first := pos.headD 0
  let adjacent := pos == (List.range pos.length).map (· + first)
  let before := if adjacent then rest.filter (· < first) else []
  let after := if adjacent then rest.filter (· > first) else rest
  let out := before.map (x.shape.getD · 0) ++ b ++ after.map (x.shape.getD · 0)
  let src := fun (o : List Nat) => do
    let bi := (o.drop before.length).take b.length
    let ai := o.drop (before.length + b.length)
    (List.range r).mapM fun a =>
      if let some k := before.idxOf? a then pure (o.getD k 0)
      else if let some k := after.idxOf? a then pure (ai.getD k 0)
      else
        let t := (ix.getD a none).getD default
        wrapIndex (t.bget bi) (x.shape.getD a 0) a
  return (out, src)

def index (x : T Float) (indices : List (Option (T Int))) : Except String (T Float) := do
  let (out, src) ← x.advancedPlan indices
  let entries ← (List.range (numel out)).mapM fun k => do pure (x.get (← src (unravel out k)))
  return ⟨out, entries.toArray⟩

def indexPut (x : T Float) (indices : List (Option (T Int))) (values : T Float) (accumulate : Bool) :
    Except String (T Float) := do
  let (out, src) ← x.advancedPlan indices
  let o ← broadcastShapes out values.shape
  if o != out then
    throw s!"shape mismatch: value tensor of shape {values.shape} cannot be broadcast to indexing result of shape {out}"
  let ups ← (List.range (numel out)).mapM fun k => do
    let i := unravel out k
    pure (← src i, values.bget i)
  return x.update ups fun old v => if accumulate then old + v else v

/-! ## Strided views -/

/-- The strided view: entry `i` is storage entry `offset + Σ iₖ·strideₖ`. -/
def asStrided (x : T Float) (size stride : List Int) (offset : Int) : Except String (T Float) := do
  if size.length != stride.length then
    throw s!"mismatch in length of strides and shape"
  if size.any (· < 0) then throw "Trying to create tensor with negative dimension"
  if stride.any (· < 0) then throw "as_strided: Negative strides are not supported at the moment"
  if offset < 0 then throw "Tensor: invalid storage offset"
  let size := size.map Int.toNat
  let needed : Int := if numel size == 0 then 0
    else offset + 1 + ((size.zip stride).map fun (n, s) => ((n : Int) - 1) * s).foldl (· + ·) 0
  if needed > numel x.shape then
    throw s!"setStorage: sizes {size}, strides {stride}, storage offset {offset} requiring a storage size of {needed * 8} are out of bounds for storage of size {numel x.shape * 8}"
  return tabulate size fun i =>
    x.data[(offset + ((i.zip stride).map fun (j, s) => (j : Int) * s).foldl (· + ·) 0).toNat]!

/-- `unfold(d, size, step)`: windows of `size` entries along `d`, `step` apart,
as a new last axis. -/
def unfold (x : T Float) (dim size step : Int) : Except String (T Float) := do
  let r := x.shape.length
  let d ← wrapDim dim r
  let n : Int := if x.shape.isEmpty then 1 else x.shape.getD d 0
  if size > n then throw s!"maximum size for tensor at dimension {d} is {n} but size is {size}"
  if size < 0 then throw s!"size is {size} but must be >= 0"
  if step ≤ 0 then throw s!"step is {step} but must be > 0"
  let windows := ((n - size) / step + 1).toNat
  if x.shape.isEmpty then return ⟨[size.toNat], if size == 1 then x.data else #[]⟩
  return tabulate (setAt x.shape d windows ++ [size.toNat]) fun i =>
    let w := i.getD d 0
    let j := i.getD r 0
    x.get (setAt (i.take r) d (w * step.toNat + j))

end T

end AtenModel
