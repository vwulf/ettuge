import AtenModel.Pointwise

/-!
# Shape operations and factories

Each operation first checks its arguments the way ATen does, returning torch's
error where torch raises one, and then builds the result with `tabulate` from
an index rule: which input index each output index reads. Negative dimensions
count from the end (`wrapDim`), as in torch.

Operations that only regroup axes (`reshape`, `view`, `flatten`, `unflatten`,
`squeeze`, `unsqueeze`) keep the row-major entries as they are and change only
the shape. That is exactly what torch does for a contiguous tensor, and
`data_reshape` below states it.
-/

namespace AtenModel

open T

/-- A dimension argument, counted from the end when negative, as torch wraps
it (a 0-dimensional tensor accepts 0 and -1). -/
def wrapDim (d : Int) (rank : Nat) : Except String Nat :=
  let r : Int := max rank 1
  if -r ≤ d ∧ d < r then .ok (if d < 0 then (d + r).toNat else d.toNat)
  else .error s!"Dimension out of range (expected to be in range of [{-r}, {r - 1}], but got {d})"

def wrapDims (ds : List Int) (rank : Nat) : Except String (List Nat) := ds.mapM (wrapDim · rank)

def noDups (ds : List Nat) (what : String) : Except String Unit :=
  if ds.eraseDups.length == ds.length then .ok () else .error s!"{what}: dims has duplicates"

/-- `xs` with entry `k` replaced. -/
def setAt (xs : List Nat) (k v : Nat) : List Nat := xs.set k v

/-- `xs` without entry `k`. -/
def dropAt (xs : List Nat) (k : Nat) : List Nat := xs.eraseIdx k

/-- `xs` with `v` inserted before entry `k`. -/
def insertAt (xs : List Nat) (k v : Nat) : List Nat := xs.take k ++ v :: xs.drop k

/-- Resolve a requested shape with at most one `-1` against `n` entries. -/
def inferShape (s : List Int) (n : Nat) : Except String (List Nat) := do
  let holes := s.filter (· == -1)
  if holes.length > 1 then throw "only one dimension can be inferred"
  if s.any (· < -1) then throw s!"invalid shape dimension {s}"
  let known := (s.filter (· ≥ 0)).foldl (fun a d => a * d.toNat) 1
  if holes.length == 0 then
    if known != n then throw s!"shape '{s}' is invalid for input of size {n}"
    return s.map Int.toNat
  if known == 0 then
    throw s!"cannot reshape tensor of 0 elements into shape {s} because the unspecified dimension size -1 can be any value and is ambiguous"
  if n % known != 0 then throw s!"shape '{s}' is invalid for input of size {n}"
  return s.map fun d => if d == -1 then n / known else d.toNat

namespace T

variable {α : Type} [Inhabited α]

/-! ## Regrouping axes: the entries stay, the shape changes -/

/-- The same entries under another shape with the same number of entries. -/
def withShape (x : T α) (s : List Nat) : T α := ⟨s, x.data⟩

omit [Inhabited α] in
theorem data_withShape (x : T α) (s : List Nat) : (x.withShape s).data = x.data := rfl

omit [Inhabited α] in
theorem wf_withShape {x : T α} {s : List Nat} (hx : x.WF) (h : numel s = numel x.shape) :
    (x.withShape s).WF := by simp only [WF, withShape, h]; exact hx

def reshape (x : T α) (s : List Int) : Except String (T α) := do
  return x.withShape (← inferShape s (numel x.shape))

def view := @reshape

def flatten (x : T α) (start stop : Int) : Except String (T α) := do
  let r := x.shape.length
  let a ← wrapDim start r
  let b ← wrapDim stop r
  if x.shape.isEmpty then return x.withShape [1]
  if a > b then throw "flatten() has invalid args: start_dim cannot come after end_dim"
  let s := x.shape
  return x.withShape (s.take a ++ [numel ((s.drop a).take (b - a + 1))] ++ s.drop (b + 1))

def unflatten (x : T α) (dim : Int) (sizes : List Int) : Except String (T α) := do
  if x.shape.isEmpty then throw "unflatten: cannot unflatten a 0-dimensional tensor"
  let d ← wrapDim dim x.shape.length
  if sizes.isEmpty then throw "unflatten: sizes must be non-empty"
  let n := x.shape.getD d 0
  let sz ← inferShape sizes n
  return x.withShape (x.shape.take d ++ sz ++ x.shape.drop (d + 1))

def squeeze (x : T α) : T α := x.withShape (x.shape.filter (· != 1))

def squeezeDims (x : T α) (dims : List Int) : Except String (T α) := do
  let ds ← wrapDims dims x.shape.length
  for k in ds do
    if ds.count k > 1 then throw s!"dim {k} appears multiple times in the list of dims"
  if x.shape.isEmpty then return x
  let keep := (List.range x.shape.length).filter fun k => !(ds.contains k && x.shape.getD k 0 == 1)
  return x.withShape (keep.map (x.shape.getD · 0))

def squeezeDim (x : T α) (dim : Int) : Except String (T α) := x.squeezeDims [dim]

def unsqueeze (x : T α) (dim : Int) : Except String (T α) := do
  let d ← wrapDim dim (x.shape.length + 1)
  return x.withShape (insertAt x.shape d 1)

/-! ## Permuting axes -/

/-- Axis `j` of the result is axis `p[j]` of `x`. -/
def permuteCore (x : T α) (p : List Nat) : T α :=
  tabulate (p.map (x.shape.getD · 0)) fun i =>
    x.get ((List.range x.shape.length).map fun a => i.getD (p.idxOf a) 0)

def permute (x : T α) (dims : List Int) : Except String (T α) := do
  let r := x.shape.length
  if dims.length != r then
    throw s!"permute(sparse_coo): number of dimensions in the tensor input does not match the length of the desired ordering of dimensions i.e. input.dim() = {r} is not equal to len(dims) = {dims.length}"
  let p ← wrapDims dims r
  noDups p "permute"
  return x.permuteCore p

def swapPerm (r a b : Nat) : List Nat :=
  (List.range r).map fun k => if k == a then b else if k == b then a else k

def transpose (x : T α) (d0 d1 : Int) : Except String (T α) := do
  let r := x.shape.length
  let a ← wrapDim d0 r
  let b ← wrapDim d1 r
  if r == 0 then return x
  return x.permuteCore (swapPerm r a b)

def t (x : T α) : Except String (T α) := do
  let r := x.shape.length
  if r > 2 then throw s!"t() expects a tensor with <= 2 dimensions, but self is {r}D"
  if r < 2 then return x
  x.transpose 0 1

def movedim (x : T α) (src dst : List Int) : Except String (T α) := do
  let r := x.shape.length
  if src.length != dst.length then
    throw s!"movedim: Invalid source or destination dims: source ({src} dims) should contain the same number of dims as destination ({dst} dims)"
  let s ← wrapDims src r
  let d ← wrapDims dst r
  noDups s "movedim: repeated dim in `source`"
  noDups d "movedim: repeated dim in `destination`"
  let restSrc := (List.range r).filter (!s.contains ·)
  -- fill destination slots with sources, the rest in order
  let (p, _) := (List.range (max r 1)).take r |>.foldl (fun (acc, rest) k =>
    match d.idxOf? k with
    | some j => (acc ++ [s.getD j 0], rest)
    | none => (acc ++ [rest.headD 0], rest.drop 1)) (([] : List Nat), restSrc)
  return x.permuteCore p

def movedimInt (x : T α) (src dst : Int) : Except String (T α) := x.movedim [src] [dst]

/-! ## Broadcasting to a shape -/

def expand (x : T α) (sizes : List Int) : Except String (T α) := do
  let r := x.shape.length
  let n := sizes.length
  if n < r then
    throw s!"expand: the number of sizes provided ({n}) must be greater or equal to the number of dimensions in the tensor ({r})"
  let lead := n - r
  let mut o : List Nat := []
  for k in List.range n do
    let want := sizes.getD k 0
    if k < lead then
      if want < 0 then throw s!"The expanded size of the tensor ({want}) isn't allowed in a leading, non-existing dimension {k}"
      o := o ++ [want.toNat]
    else
      let have_ := x.shape.getD (k - lead) 0
      if want == -1 then o := o ++ [have_]
      else if want < 0 then throw s!"Trying to create tensor with negative dimension {want}"
      else if have_ == want.toNat then o := o ++ [have_]
      else if have_ == 1 then o := o ++ [want.toNat]
      else throw s!"The expanded size of the tensor ({want}) must match the existing size ({have_}) at non-singleton dimension {k}."
  return tabulate o x.bget

def broadcastTo := @expand

/-! ## Joining and splitting along an axis -/

def catCore (xs : List (T α)) (d : Nat) (o : List Nat) : T α :=
  tabulate o fun i =>
    let k := i.getD d 0
    let rec find : List (T α) → Nat → α
      | [], _ => default
      | y :: ys, k =>
        let n := y.shape.getD d 0
        if k < n then y.get (setAt i d k) else find ys (k - n)
    find xs k

def cat (xs : List (T α)) (dim : Int) : Except String (T α) := do
  let some x0 := xs.head? | throw "torch.cat(): expected a non-empty list of Tensors"
  let ys := xs.filter (·.shape != [0])  -- torch skips legacy empty 1-D tensors
  let some y0 := ys.head? | return x0
  let r := y0.shape.length
  if r == 0 then throw "zero-dimensional tensor (at position 0) cannot be concatenated"
  let d ← wrapDim dim r
  for y in ys do
    if y.shape.length != r then
      throw s!"Tensors must have same number of dimensions: got {r} and {y.shape.length}"
    for k in List.range r do
      if k != d && y.shape.getD k 0 != y0.shape.getD k 0 then
        throw s!"Sizes of tensors must match except in dimension {d}"
  let total := (ys.map (·.shape.getD d 0)).foldl (· + ·) 0
  return catCore ys d (setAt y0.shape d total)

def stack (xs : List (T α)) (dim : Int) : Except String (T α) := do
  let some x0 := xs.head? | throw "stack expects a non-empty TensorList"
  for x in xs do
    if x.shape != x0.shape then throw s!"stack expects each tensor to be equal size, but got {x0.shape} and {x.shape}"
  let d ← wrapDim dim (x0.shape.length + 1)
  let us := xs.map fun x => x.withShape (insertAt x.shape d 1)
  if x0.shape.isEmpty then
    return catCore us 0 [xs.length]
  return catCore us d (insertAt x0.shape d xs.length)

/-- Entries `start, start + step, …` (`len` of them) along axis `d`. -/
def sliceCore (x : T α) (d start len step : Nat) : T α :=
  tabulate (setAt x.shape d len) fun i => x.get (setAt i d (start + i.getD d 0 * step))

def narrow (x : T α) (dim start len : Int) : Except String (T α) := do
  if x.shape.isEmpty then throw "narrow() cannot be applied to a 0-dim tensor."
  let d ← wrapDim dim x.shape.length
  let n : Int := x.shape.getD d 0
  if len < 0 then throw "narrow(): length must be non-negative."
  if start < -n ∨ start > n then
    throw s!"start out of range (expected to be in range of [{-n}, {n}], but got {start})"
  let s := if start < 0 then start + n else start
  if s + len > n then throw s!"start ({s}) + length ({len}) exceeds dimension size ({n})."
  return x.sliceCore d s.toNat len.toNat 1

def select (x : T α) (dim idx : Int) : Except String (T α) := do
  if x.shape.isEmpty then throw "select() cannot be applied to a 0-dim tensor."
  let d ← wrapDim dim x.shape.length
  let n : Int := x.shape.getD d 0
  if idx < -n ∨ idx ≥ n then
    throw s!"select(): index {idx} out of range for tensor of size {x.shape} at dimension {d}"
  let k := (if idx < 0 then idx + n else idx).toNat
  return tabulate (dropAt x.shape d) fun i => x.get (insertAt i d k)

def slice (x : T α) (dim : Int) (start stop : Option Int) (step : Int) : Except String (T α) := do
  if x.shape.isEmpty then throw "slice() cannot be applied to a 0-dim tensor."
  let d ← wrapDim dim x.shape.length
  if step ≤ 0 then throw "slice step must be positive"
  let n : Int := x.shape.getD d 0
  let s := start.getD 0
  let e := stop.getD n
  let s := if s < 0 then s + n else s
  let e := if e < 0 then e + n else e
  let s := if s < 0 then 0 else if s > n then n else s
  let e := if e < s then s else if e > n then n else e
  let len := (e - s + step - 1) / step
  return x.sliceCore d s.toNat len.toNat step.toNat

def splitWithSizes (x : T α) (sizes : List Int) (dim : Int) : Except String (List (T α)) := do
  if x.shape.isEmpty then throw "split expects at least a 1-dimensional tensor"
  let d ← wrapDim dim x.shape.length
  let n : Int := x.shape.getD d 0
  if sizes.any (· < 0) then throw "split_with_sizes expects split_sizes have only non-negative entries"
  if sizes.foldl (· + ·) 0 != n then
    throw s!"split_with_sizes expects split_sizes to sum exactly to {n} (input tensor's size at dimension {d}), but got split_sizes={sizes}"
  let (out, _) := sizes.foldl (fun (acc, off) sz => (acc ++ [x.sliceCore d off sz.toNat 1], off + sz.toNat)) (([] : List (T α)), 0)
  return out

def split (x : T α) (size : Int) (dim : Int) : Except String (List (T α)) := do
  if x.shape.isEmpty then throw "split expects at least a 1-dimensional tensor"
  let d ← wrapDim dim x.shape.length
  let n : Int := x.shape.getD d 0
  if size < 0 then throw s!"split expects split_size be non-negative, but got split_size={size}"
  if size == 0 && n != 0 then throw s!"split_size can only be 0 if dimension size is 0, but got dimension size of {n}"
  let k := if size == 0 then 1 else max ((n + size - 1) / size) 1
  let sizes := (List.range k.toNat).map fun (j : Nat) => min size (n - (j : Int) * size)
  x.splitWithSizes sizes dim

def chunk (x : T α) (chunks : Int) (dim : Int) : Except String (List (T α)) := do
  if x.shape.isEmpty then throw "chunk expects at least a 1-dimensional tensor"
  if chunks ≤ 0 then throw s!"chunk expects `chunks` to be greater than 0, got: {chunks}"
  let d ← wrapDim dim x.shape.length
  let n : Int := x.shape.getD d 0
  let sz := (n + chunks - 1) / chunks
  if sz == 0 && n == 0 then
    return (List.range chunks.toNat).map fun _ => x
  x.split sz dim

def unbind (x : T α) (dim : Int) : Except String (List (T α)) := do
  if x.shape.isEmpty then throw "Dimension specified as 0 but tensor has no dimensions"
  let d ← wrapDim dim x.shape.length
  (List.range (x.shape.getD d 0)).mapM fun (k : Nat) => x.select d (k : Int)

/-! ## Reordering and repeating entries -/

def flip (x : T α) (dims : List Int) : Except String (T α) := do
  let ds ← wrapDims dims x.shape.length
  noDups ds "flip"
  if x.shape.isEmpty then return x
  return tabulate x.shape fun i =>
    x.get ((List.range i.length).map fun k =>
      let j := i.getD k 0
      if ds.contains k then x.shape.getD k 0 - 1 - j else j)

def roll (x : T α) (shifts dims : List Int) : Except String (T α) := do
  if dims.isEmpty then
    if shifts.length != 1 then throw "shifts and dimensions must align. shifts: {shifts.length}, dims:0"
    let n : Int := numel x.shape
    let flat := x.withShape [numel x.shape]
    let sh := shifts.headD 0
    let r := tabulate [numel x.shape] fun i =>
      let j : Int := i.headD 0
      flat.get [(if n == 0 then 0 else (j - sh) % n).toNat]
    return r.withShape x.shape
  if shifts.length != dims.length then
    throw s!"shifts and dimensions must align. shifts: {shifts.length}, dims:{dims.length}"
  if numel x.shape == 0 then return x  -- torch returns an empty tensor before checking dims
  if x.shape.isEmpty then throw s!"Dimension specified as {dims.headD 0} but tensor has no dimensions"
  let ds ← wrapDims dims x.shape.length
  return tabulate x.shape fun i =>
    x.get ((List.range i.length).map fun k =>
      let n : Int := x.shape.getD k 0
      let total := ((ds.zip shifts).filter (·.1 == k)).foldl (fun a p => a + p.2) 0
      let j : Int := i.getD k 0
      (if n == 0 then j else (j - total) % n).toNat)

def «repeat» (x : T α) (reps : List Int) : Except String (T α) := do
  let r := x.shape.length
  if reps.length < r then
    throw "Number of dimensions of repeat dims can not be smaller than number of dimensions of tensor"
  if reps.any (· < 0) then throw s!"Trying to create tensor with negative dimension"
  let s := List.replicate (reps.length - r) 1 ++ x.shape
  let o := (s.zip reps).map fun (d, k) => d * k.toNat
  let x' := x.withShape s
  return tabulate o fun i => x'.get ((s.zip i).map fun (d, j) => j % d)

def tile (x : T α) (reps : List Int) : Except String (T α) :=
  let r := x.shape.length
  x.repeat (List.replicate (r - reps.length) 1 ++ reps)

def constantPadNd (x : T α) (pad : List Int) (value : α) : Except String (T α) := do
  let r := x.shape.length
  if pad.length % 2 != 0 then throw "Length of pad must be even but instead it equals {pad.length}"
  if pad.length / 2 > r then
    throw s!"Length of pad should be no more than twice the number of dimensions of the input. Pad length is {pad.length} while the input has {r} dimensions."
  -- pad[2k], pad[2k+1] are the (before, after) padding of axis r-1-k
  let before (a : Nat) : Int := if r - 1 - a < pad.length / 2 then pad.getD (2 * (r - 1 - a)) 0 else 0
  let after (a : Nat) : Int := if r - 1 - a < pad.length / 2 then pad.getD (2 * (r - 1 - a) + 1) 0 else 0
  let o ← (List.range r).mapM fun a => do
    -- torch first narrows away negative padding, one side at a time
    let n0 : Int := x.shape.getD a 0
    if n0 + min (before a) 0 < 0 ∨ n0 + min (before a) 0 + min (after a) 0 < 0 then
      throw "narrow(): length must be non-negative."
    let n : Int := n0 + before a + after a
    if n < 0 then
      throw s!"The input size {x.shape.getD a 0}, plus negative padding {before a} and {after a} resulted in a negative output size, which is invalid. Check dimension {a} of your input."
    pure n.toNat
  return tabulate o fun i =>
    let src := (List.range r).map fun a => (i.getD a 0 : Int) - before a
    if (List.range r).all fun a => 0 ≤ src.getD a 0 ∧ src.getD a 0 < x.shape.getD a 0 then
      x.get (src.map Int.toNat)
    else value

/-- Keep entries on or below (`tril`) / on or above (`triu`) diagonal `k` of the
last two axes; the rest become `zero`. -/
def triangle (lower : Bool) (x : T α) (k : Int) (zero : α) : Except String (T α) := do
  let r := x.shape.length
  if r < 2 then throw s!"{if lower then "tril" else "triu"}: input tensor must have at least 2 dimensions"
  return tabulate x.shape fun i =>
    let row : Int := i.getD (r - 2) 0
    let col : Int := i.getD (r - 1) 0
    if (if lower then col - row ≤ k else col - row ≥ k) then x.get i else zero

def diagonal (x : T α) (offset dim1 dim2 : Int) : Except String (T α) := do
  let r := x.shape.length
  let a ← wrapDim dim1 r
  let b ← wrapDim dim2 r
  if a == b then throw s!"diagonal dimensions cannot be identical {dim1}, {dim2}"
  let na : Int := x.shape.getD a 0
  let nb : Int := x.shape.getD b 0
  let len := if offset ≥ 0 then max (min na (nb - offset)) 0 else max (min (na + offset) nb) 0
  let rest := (List.range r).filter fun k => k != a && k != b
  return tabulate (rest.map (x.shape.getD · 0) ++ [len.toNat]) fun i =>
    let j : Int := i.getD rest.length 0
    let ia := j + (if offset < 0 then -offset else 0)
    let ib := j + (if offset ≥ 0 then offset else 0)
    x.get ((List.range r).map fun k =>
      if k == a then ia.toNat else if k == b then ib.toNat else i.getD (rest.idxOf k) 0)

end T

/-! ## Factories -/

namespace Factory

def full (s : List Int) (v : Float) : Except String (T Float) := do
  if s.any (· < 0) then throw s!"Trying to create tensor with negative dimension"
  return T.tabulate (s.map Int.toNat) fun _ => v

def eye (n m : Int) : Except String (T Float) := do
  if n < 0 then throw s!"n must be greater or equal to 0, got {n}"
  if m < 0 then throw s!"m must be greater or equal to 0, got {m}"
  return T.tabulate [n.toNat, m.toNat] fun i => Scalar.bool (i.getD 0 0 == i.getD 1 0)

/-- `torch.arange(start, end, step)`: `⌈(end - start) / step⌉` entries, entry
`k` being `start + k · step`. -/
def arange (start stop step : Float) : Except String (T Float) := do
  if step == 0.0 then throw "step must be nonzero"
  if start.isNaN || stop.isNaN || start.isInf || stop.isInf then
    throw s!"unsupported range: {start} -> {stop}"
  if (step > 0.0 && stop < start) || (step < 0.0 && stop > start) then
    throw "upper bound and larger bound inconsistent with step sign"
  let n := ((stop - start) / step).ceil
  return T.tabulate [n.toUInt64.toNat] fun i => start + (i.getD 0 0).toFloat * step

/-- `torch.linspace`: the first half counts up from `start` and the second half
counts down from `end`, so both ends are exact. -/
def linspace (start stop : Float) (steps : Int) : Except String (T Float) := do
  if steps < 0 then throw "number of steps must be non-negative"
  let n := steps.toNat
  if n == 1 then return T.tabulate [1] fun _ => start
  let step := (stop - start) / (n - 1).toFloat
  let half := n / 2
  return T.tabulate [n] fun i =>
    let k := i.getD 0 0
    if k < half then start + step * k.toFloat else stop - step * (n - k - 1).toFloat

end Factory

/-! ## Facts -/

/-- Regrouping axes moves no entry: the row-major data is unchanged. -/
theorem data_reshape {α : Type} [Inhabited α] {x y : T α} {s : List Int}
    (h : x.reshape s = .ok y) : y.data = x.data := by
  simp only [T.reshape, bind, Except.bind, pure, Except.pure] at h
  split at h <;> simp_all [T.withShape]
  cases h; rfl

/-- The index rule of `permute`: entry `i` of the result is the entry of `x`
whose coordinate along axis `a` is `i`'s coordinate along the axis `a` moved to. -/
theorem get_permuteCore {α : Type} [Inhabited α] (x : T α) (p : List Nat) {i : List Nat}
    (h : Valid (p.map (x.shape.getD · 0)) i) :
    (x.permuteCore p).get i = x.get ((List.range x.shape.length).map fun a => i.getD (p.idxOf a) 0) :=
  T.get_tabulate _ h

end AtenModel
