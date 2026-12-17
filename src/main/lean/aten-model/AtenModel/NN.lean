import AtenModel.Index

/-!
# Neural-network operations (tier M3)

Softmax, normalisation, convolution, pooling, padding, resampling and losses,
each as an index rule over the M1/M2 machinery. The layouts are torch's:
`(N, C, *spatial)`, where most operations also accept an unbatched
`(C, *spatial)` input, and convolution weights are `(C_out, C_in / groups, *kernel)`
(`(C_in, C_out / groups, *kernel)` when transposed).

The window arithmetic follows ATen's shape functions:
- an output length is `⌊(S + 2p − d(k − 1) − 1) / s⌋ + 1`;
- in ceil mode, the last window is dropped if it would start in the right
  padding;
- adaptive pooling uses windows `[⌊oS/O⌋, ⌈(o+1)S/O⌉)`;
- linear upsampling uses `align_corners`;
- nearest upsampling computes its scale in *single* precision, as ATen does.

Sums (in convolution, normalisation and losses) are taken left to right. libtorch
sums in other orders, often through a matrix multiply, so the checks scale their
tolerance by the size of the terms.
-/

namespace AtenModel

open T Scalar Reduce

namespace NN

/-- Floor division on integers (`Int./` rounds toward −∞ for a positive divisor). -/
def fdiv (a b : Int) : Int := a / b

/-- `⌈a / b⌉` for `b > 0`. -/
def cdiv (a b : Int) : Int := -((-a) / b)

/-- Index into `x` returning `pad` outside its bounds (along any axis). -/
def getOr (x : T Float) (i : List Int) (pad : Float) : Float :=
  if (i.zip x.shape).all (fun (j, n) => 0 ≤ j ∧ j < n) && i.length == x.shape.length
  then x.get (i.map Int.toNat) else pad

/-- Accept `(C, *S)` or `(N, C, *S)` with `k` spatial axes; return the batched form
and whether a batch axis was added. -/
def batched (name : String) (x : T Float) (k : Nat) (allowUnbatched := true) :
    Except String (T Float × Bool) := do
  if x.shape.length == k + 2 then return (x, false)
  if allowUnbatched && x.shape.length == k + 1 then return (x.withShape (1 :: x.shape), true)
  throw s!"{name}: Expected {k + 1}D (unbatched) or {k + 2}D (batched) input, but got input of size: {x.shape}"

def unbatch (b : Bool) (y : T Float) : T Float := if b then y.withShape (y.shape.drop 1) else y

/-! ## Softmax -/

/-- `softmax` along `dim`: `exp(x − max) / Σ exp(x − max)`. -/
def softmax (x : T Float) (dim : Int) : Except String (T Float) := do
  let d ← wrapDim dim x.shape.length
  if x.shape.isEmpty then return x.map fun v => (v - v).exp / (v - v).exp
  return x.alongAxis d (x.shape.getD d 0) fun xs =>
    let m := maxL xs
    let es := xs.map fun v => (v - m).exp
    let s := sumL es
    es.map (· / s)

/-- `log_softmax` along `dim`: `x − max − log Σ exp(x − max)`. -/
def logSoftmax (x : T Float) (dim : Int) : Except String (T Float) := do
  let d ← wrapDim dim x.shape.length
  if x.shape.isEmpty then return x.map fun v => v - v - ((v - v).exp).log
  return x.alongAxis d (x.shape.getD d 0) fun xs =>
    let m := maxL xs
    let ls := (sumL (xs.map fun v => (v - m).exp)).log
    xs.map fun v => v - m - ls

/-! ## Normalisation -/

def biasedVar (xs : List Float) : Float := varL 0.0 xs

/-- `layer_norm` over the trailing axes `ns`, with optional affine `w`, `b`.
Also returns the mean and `rstd = 1/√(var + eps)` (shape: leading axes, then 1s). -/
def layerNormAll (x : T Float) (ns : List Int) (w b : Option (T Float)) (eps : Float) :
    Except String (T Float × T Float × T Float) := do
  let k := ns.length
  let r := x.shape.length
  let nsN := ns.map Int.toNat
  if k == 0 then throw "Expected normalized_shape to be at least 1-dimensional"
  if r < k || x.shape.drop (r - k) != nsN || ns.any (· < 0) then
    throw s!"Given normalized_shape={ns}, expected input with shape [*, {ns}], but got input of size{x.shape}"
  for t in [w, b] do
    if let some t := t then
      if t.shape != nsN then throw s!"Expected weight to be of same shape as normalized_shape, but got weight of shape {t.shape} and normalized_shape = {ns}"
  let lead := x.shape.take (r - k)
  let red := (List.range k).map (· + (r - k))
  let statShape := lead ++ List.replicate k 1
  -- an empty group has mean 0 and rstd NaN in ATen
  let mean := x.reduceWith red statShape true fun xs => if xs.isEmpty then 0.0 else meanL xs
  let rstd := x.reduceWith red statShape true fun xs => 1.0 / (biasedVar xs + eps).sqrt
  let y := tabulate x.shape fun i =>
    let si := i.take (r - k) ++ List.replicate k 0
    let t := i.drop (r - k)
    let v := (x.get i - mean.get si) * rstd.get si
    let v := match w with | some w => v * w.get t | none => v
    match b with | some b => v + b.get t | none => v
  return (y, mean, rstd)

def layerNorm (x : T Float) (ns : List Int) (w b : Option (T Float)) (eps : Float) :
    Except String (T Float) := do return (← layerNormAll x ns w b eps).1

/-- `rms_norm`: `x / √(mean(x²) + eps) · w`; `eps` defaults to the double epsilon. -/
def rmsNorm (x : T Float) (ns : List Int) (w : Option (T Float)) (eps : Option Float) :
    Except String (T Float) := do
  let eps := eps.getD 2.220446049250313e-16
  let k := ns.length
  if k == 0 then
    throw s!"Expected normalized_shape to be at least 1-dimensional, i.e., containing at least one element, but got normalized_shape = {ns}"
  let r := x.shape.length
  if r < k || x.shape.drop (r - k) != ns.map Int.toNat then
    throw s!"Given normalized_shape={ns}, expected input with shape [*, {ns}], but got input of size{x.shape}"
  let red := (List.range k).map (· + (r - k))
  let statShape := x.shape.take (r - k) ++ List.replicate k 1
  let rr := x.reduceWith red statShape true fun xs => rsqrt (meanL (xs.map fun v => v * v) + eps)
  return tabulate x.shape fun i =>
    let v := x.get i * rr.get (i.take (r - k) ++ List.replicate k 0)
    match w with | some w => v * w.get (i.drop (r - k)) | none => v

/-- Normalise `x` over the groups `key i` names, with per-channel affine. -/
def normalizeBy (x : T Float) (key : List Nat → List Nat) (keys : List (List Nat))
    (stats : List Nat → Float × Float) (w b : Option (T Float)) (eps : Float) : T Float :=
  let _ := keys
  tabulate x.shape fun i =>
    let (m, v) := stats (key i)
    let c := i.getD 1 0
    let y := (x.get i - m) / (v + eps).sqrt
    let y := match w with | some w => y * w.get [c] | none => y
    match b with | some b => y + b.get [c] | none => y

/-- The entries of `x` whose index `i` has `key i = k`. -/
def groupOf (x : T Float) (key : List Nat → List Nat) (k : List Nat) : List Float :=
  (List.range (numel x.shape)).filterMap fun j =>
    let i := unravel x.shape j
    if key i == k then some (x.get i) else none

/-- `batch_norm`: per channel (axis 1). In training it uses the batch's mean and
biased variance; otherwise the running statistics. (The "more than 1 value per
channel" error is Python's `F.batch_norm`, not ATen's.) -/
def batchNorm (x : T Float) (w b rm rv : Option (T Float)) (training : Bool) (eps : Float) :
    Except String (T Float) := do
  if x.shape.length < 2 then throw "batch_norm: input must have at least 2 dimensions"
  let c := x.shape.getD 1 0
  for t in [w, b, rm, rv] do
    if let some t := t then
      if t.shape != [c] then throw s!"running_mean should contain {c} elements not {numel t.shape}"
  let key := fun (i : List Nat) => [i.getD 1 0]
  let stats := fun (k : List Nat) =>
    if training then let g := groupOf x key k; (meanL g, biasedVar g)
    else ((rm.map (·.get k)).getD 0.0, (rv.map (·.get k)).getD 1.0)
  return normalizeBy x key [] stats w b eps

/-- `group_norm`: per sample and group of `C / G` channels. -/
def groupNorm (x : T Float) (g : Int) (w b : Option (T Float)) (eps : Float) : Except String (T Float) := do
  if x.shape.length < 2 then throw "group_norm: input must have at least 2 dimensions"
  let c := x.shape.getD 1 0
  if g ≤ 0 || c % g.toNat != 0 then
    throw s!"Expected number of channels in input to be divisible by num_groups, but got input of shape {x.shape} and num_groups={g}"
  for t in [w, b] do
    if let some t := t then
      if t.shape != [c] then throw s!"Expected weight to be a vector of size equal to the number of channels in input, but got weight of shape {t.shape} and input of shape {x.shape}"
  let per := c / g.toNat
  let key := fun (i : List Nat) => [i.getD 0 0, i.getD 1 0 / per]
  return normalizeBy x key [] (fun k => let gr := groupOf x key k; (meanL gr, biasedVar gr)) w b eps

/-- `instance_norm` with the input's statistics: per sample and channel. -/
def instanceNorm (x : T Float) (w b : Option (T Float)) (eps : Float) : Except String (T Float) := do
  if x.shape.length < 3 then throw "instance_norm: input must have at least 3 dimensions"
  let key := fun (i : List Nat) => [i.getD 0 0, i.getD 1 0]
  return normalizeBy x key [] (fun k => let gr := groupOf x key k; (meanL gr, biasedVar gr)) w b eps

/-! ## Convolution -/

/-- `convolution(x, w, b, stride, padding, dilation, transposed, output_padding, groups)`. -/
def convolution (x0 w : T Float) (bias : Option (T Float)) (stride padding dilation : List Int)
    (transposed : Bool) (outPad : List Int) (groups : Int) (allowUnbatched := true) : Except String (T Float) := do
  let k := w.shape.length - 2
  if w.shape.length < 3 then throw s!"weight should have at least three dimensions"
  if !allowUnbatched && x0.shape.length != w.shape.length then
    throw s!"Expected {w.shape.length}-dimensional input for {w.shape.length}-dimensional weight {w.shape}, but got {x0.shape.length}-dimensional input of size {x0.shape} instead"
  let (x, unb) ← batched "conv" x0 k
  let bad := fun (l : List Int) (lo : Int) => l.length != k || l.any (· < lo)
  if bad stride 1 then throw "non-positive stride is not supported"
  if bad padding 0 then throw "negative padding is not supported"
  if bad dilation 1 then throw "dilation should be greater than zero"
  if groups ≤ 0 then throw "non-positive groups is not supported"
  let g := groups.toNat
  let n := x.shape.getD 0 0
  let cin := x.shape.getD 1 0
  let S := x.shape.drop 2
  let K := w.shape.drop 2
  let (cout, cinG, coutG) ←
    if transposed then do
      if w.shape.getD 0 0 != cin then
        throw s!"Given transposed=1, weight of size {w.shape}, expected input{x.shape} to have {w.shape.getD 0 0} channels, but got {cin} channels instead"
      if cin % g != 0 then throw "Given groups, input channels must be divisible by groups"
      if bad outPad 0 then throw "negative output_padding is not supported"
      for a in List.range k do
        if outPad.getD a 0 ≥ stride.getD a 1 ∧ outPad.getD a 0 ≥ dilation.getD a 1 then
          throw "output padding must be smaller than either stride or dilation"
      pure (w.shape.getD 1 0 * g, cin / g, w.shape.getD 1 0)
    else do
      if w.shape.getD 1 0 * g != cin then
        throw s!"Given groups={g}, weight of size {w.shape}, expected input{x.shape} to have {w.shape.getD 1 0 * g} channels, but got {cin} channels instead"
      if w.shape.getD 0 0 % g != 0 then
        throw s!"Given groups={g}, expected weight to be divisible by {g} at dimension 0, but got weight of size {w.shape} instead"
      pure (w.shape.getD 0 0, cin / g, w.shape.getD 0 0 / g)
  if let some b := bias then
    if b.shape != [cout] then
      throw s!"Given weight of size {w.shape}, expected bias to be 1-dimensional with {cout} elements, but got bias of size {b.shape} instead"
  let outS ← (List.range k).mapM fun a => do
    let (s, p, d) := (stride.getD a 1, padding.getD a 0, dilation.getD a 1)
    let si : Int := S.getD a 0
    let ki : Int := K.getD a 0
    if transposed then
      let o := (si - 1) * s - 2 * p + d * (ki - 1) + outPad.getD a 0 + 1
      if o ≤ 0 then throw s!"Given input size per channel: {S}. Calculated output size per channel: ... Output size is too small"
      pure o.toNat
    else
      if si + 2 * p < d * (ki - 1) + 1 then
        throw s!"Calculated padded input size per channel: {S}. Kernel size: {K}. Kernel size can't be greater than actual input size"
      pure (fdiv (si + 2 * p - d * (ki - 1) - 1) s + 1).toNat
  let kIdx := (List.range (numel K)).map (unravel K)
  let y := tabulate (n :: cout :: outS) fun i =>
    let (bi, co, o) := (i.getD 0 0, i.getD 1 0, i.drop 2)
    let grp := co / coutG
    let acc := (List.range cinG).foldl (fun acc ci =>
      let cIn := grp * cinG + ci
      kIdx.foldl (fun acc kk =>
        if transposed then
          -- input position j contributes to o = j·s − p + kk·d
          let js := (List.range k).map fun a =>
            ((o.getD a 0 : Int) + padding.getD a 0 - (kk.getD a 0 : Int) * dilation.getD a 1)
          if (List.range k).all fun a => js.getD a 0 % stride.getD a 1 == 0 then
            let j := (List.range k).map fun a => js.getD a 0 / stride.getD a 1
            acc + getOr x (bi :: cIn :: j) 0.0 * w.get (cIn :: (co % coutG) :: kk)
          else acc
        else
          let j := (List.range k).map fun a =>
            (o.getD a 0 : Int) * stride.getD a 1 - padding.getD a 0 + (kk.getD a 0 : Int) * dilation.getD a 1
          acc + getOr x (bi :: cIn :: j) 0.0 * w.get (co :: ci :: kk)) acc) 0.0
    match bias with | some b => acc + b.get [co] | none => acc
  return unbatch unb y

/-! ## Pooling -/

/-- The pooled length, with ATen's ceil-mode rule. -/
def poolOut (S k s p d : Int) (ceil : Bool) : Int :=
  let num := S + 2 * p - d * (k - 1) - 1
  let o := (if ceil then cdiv num s else fdiv num s) + 1
  if ceil && (o - 1) * s ≥ S + p then o - 1 else o

def poolChecks (name : String) (S : List Nat) (ks st pd dl : List Int) : Except String (List Nat) := do
  let k := S.length
  if ks.length != k || ks.any (· ≤ 0) then throw s!"{name}: kernel_size must be greater than zero"
  if st.length != k || st.any (· ≤ 0) then throw s!"{name}: stride must be greater than zero"
  if pd.length != k || pd.any (· < 0) then throw s!"{name}: pad must be non-negative"
  if dl.length != k || dl.any (· ≤ 0) then throw s!"{name}: dilation must be greater than zero"
  for a in List.range k do
    if pd.getD a 0 * 2 > ks.getD a 1 then
      throw s!"pad should be at most half of effective kernel size, but got pad={pd.getD a 0}, kernel_size={ks.getD a 1} and dilation={dl.getD a 1}"
  pure []

/-- `max_pool{1,2,3}d`, with the positions (row-major within each input plane).
A NaN in a window wins; among equal maxima the first is kept. -/
def maxPool (x0 : T Float) (k : Nat) (ks st0 pd dl : List Int) (ceil : Bool) :
    Except String (T Float × T Float) := do
  let st := if st0.isEmpty then ks else st0
  let (x, unb) ← batched s!"max_pool{k}d" x0 k
  let S := x.shape.drop 2
  discard <| poolChecks s!"max_pool{k}d" S ks st pd dl
  let outS ← (List.range k).mapM fun a => do
    let o := poolOut (S.getD a 0) (ks.getD a 1) (st.getD a 1) (pd.getD a 0) (dl.getD a 1) ceil
    if o ≤ 0 then throw s!"Given input size: {x.shape}. Calculated output size: ... Output size is too small"
    pure o.toNat
  let K := ks.map Int.toNat
  let kIdx := (List.range (numel K)).map (unravel K)
  let best := fun (i : List Nat) =>
    kIdx.foldl (fun (acc : Option (Float × Nat)) kk =>
      let j := (List.range k).map fun a =>
        ((i.getD (a + 2) 0 : Int) * st.getD a 1 - pd.getD a 0 + (kk.getD a 0 : Int) * dl.getD a 1)
      if (List.range k).all (fun a => 0 ≤ j.getD a 0 ∧ j.getD a 0 < S.getD a 0) then
        let v := x.get (i.take 2 ++ j.map Int.toNat)
        let pos := ravel S (j.map Int.toNat)
        match acc with
        | none => some (v, pos)
        | some (m, p) => if v > m || v.isNaN then some (v, pos) else some (m, p)
      else acc) none
  -- with no cell inside the input, ATen reports the window's first start (each
  -- start moved past the padding in steps of the dilation) and −∞
  let firstStart := fun (i : List Nat) => (List.range k).map fun a =>
    let s0 := (i.getD (a + 2) 0 : Int) * st.getD a 1 - pd.getD a 0
    let d := dl.getD a 1
    if s0 < 0 then s0 + d * cdiv (-s0) d else s0
  let shp := x.shape.take 2 ++ outS
  let vals := tabulate shp fun i => ((best i).map (·.1)).getD (-inf)
  let idx := tabulate shp fun i => ((best i).map fun p => p.2.toFloat).getD
    (Float.ofInt ((firstStart i).zip (S.map Int.ofNat) |>.foldl (fun acc (j, n) => acc * n + j) 0))
  return (unbatch unb vals, unbatch unb idx)

/-- `avg_pool{1,2,3}d`: the window is clipped to the padded input for
`count_include_pad`, then to the input itself for the sum and the divisor. -/
def avgPool (x0 : T Float) (k : Nat) (ks st0 pd : List Int) (ceil countPad : Bool) (divisor : Option Int) :
    Except String (T Float) := do
  let st := if st0.isEmpty then ks else st0
  let (x, unb) ← batched s!"avg_pool{k}d" x0 k
  let S := x.shape.drop 2
  discard <| poolChecks s!"avg_pool{k}d" S ks st pd (List.replicate k 1)
  -- avg_pool3d (only) also requires the unpadded input to hold a kernel
  if k == 3 && (List.range 3).any (fun a => (S.getD a 0 : Int) < ks.getD a 1) then
    throw s!"input image (T: {S.getD 0 0} H: {S.getD 1 0} W: {S.getD 2 0}) smaller than kernel size {ks}"
  if divisor == some 0 then throw "divisor must be not zero"
  let outS ← (List.range k).mapM fun a => do
    let o := poolOut (S.getD a 0) (ks.getD a 1) (st.getD a 1) (pd.getD a 0) 1 ceil
    if o ≤ 0 then throw s!"Given input size: {x.shape}. Calculated output size: ... Output size is too small"
    pure o.toNat
  return unbatch unb <| tabulate (x.shape.take 2 ++ outS) fun i =>
    let bounds := (List.range k).map fun a =>
      let s0 := (i.getD (a + 2) 0 : Int) * st.getD a 1 - pd.getD a 0
      let e0 := min (s0 + ks.getD a 1) ((S.getD a 0 : Int) + pd.getD a 0)
      (s0, e0, max s0 0, min e0 (S.getD a 0))
    let poolSize := (bounds.map fun (s0, e0, _, _) => e0 - s0).foldl (· * ·) 1
    let inner := bounds.map fun (_, _, s, e) => (s, e)
    let lens := inner.map fun (s, e) => (e - s).toNat
    let total := sumL ((List.range (numel lens)).map fun m =>
      let off := unravel lens m
      x.get (i.take 2 ++ (List.range k).map fun a => ((inner.getD a (0, 0)).1 + off.getD a 0).toNat))
    let div : Int := match divisor with
      | some d => d
      | none => if countPad then poolSize else (lens.map Int.ofNat).foldl (· * ·) 1
    total / Float.ofInt div

/-- Adaptive pooling: window `o` along an axis of size `S` into `O` outputs is
`[⌊oS/O⌋, ⌈(o+1)S/O⌉)`. Returns the values and (for max) the positions. -/
def adaptivePool (isMax : Bool) (x0 : T Float) (k : Nat) (out : List Int) :
    Except String (T Float × T Float) := do
  let (x, unb) ← batched s!"adaptive_pool{k}d" x0 k
  let S := x.shape.drop 2
  if out.length != k || out.any (· < 0) then throw "adaptive pool: output_size must be non-negative"
  for a in List.range k do
    if S.getD a 0 == 0 then throw "adaptive pool: input has a zero-size spatial dimension"
  let O := out.map Int.toNat
  let win := fun (i : List Nat) => (List.range k).map fun a =>
    let (o, s, n) := ((i.getD (a + 2) 0 : Int), (S.getD a 0 : Int), (O.getD a 1 : Int))
    (fdiv (o * s) n, cdiv ((o + 1) * s) n)
  let cells := fun (i : List Nat) =>
    let w := win i
    let lens := w.map fun (s, e) => (e - s).toNat
    (List.range (numel lens)).map fun m =>
      let off := unravel lens m
      (List.range k).map fun a => ((w.getD a (0, 0)).1 + off.getD a 0).toNat
  let shp := x.shape.take 2 ++ O
  if isMax then
    let best := fun (i : List Nat) => (cells i).foldl (fun (acc : Option (Float × Nat)) j =>
      let v := x.get (i.take 2 ++ j)
      match acc with
      | none => some (v, ravel S j)
      | some (m, p) => if v > m || v.isNaN then some (v, ravel S j) else some (m, p)) none
    return (unbatch unb (tabulate shp fun i => ((best i).map (·.1)).getD 0.0),
            unbatch unb (tabulate shp fun i => ((best i).map fun p => p.2.toFloat).getD 0.0))
  let v := tabulate shp fun i => meanL ((cells i).map fun j => x.get (i.take 2 ++ j))
  return (unbatch unb v, unbatch unb v)

/-! ## Padding and resampling -/

/-- `reflection_pad` / `replication_pad` over the last `k` axes; `pad` lists
(left, right) from the last axis backwards. -/
def padMode (reflect : Bool) (x : T Float) (k : Nat) (pad : List Int) : Except String (T Float) := do
  let r := x.shape.length
  if r != k + 1 && r != k + 2 then throw s!"Expected {k + 1}D or {k + 2}D tensor with possibly 0 batch size"
  if pad.length != 2 * k then throw s!"padding size is expected to be {2 * k}"
  let ax := fun (a : Nat) => r - k + a  -- spatial axis a
  let lr := fun (a : Nat) => (pad.getD (2 * (k - 1 - a)) 0, pad.getD (2 * (k - 1 - a) + 1) 0)
  for a in List.range k do
    let n : Int := x.shape.getD (ax a) 0
    let (l, rr) := lr a
    if reflect then
      if l ≥ n ∨ rr ≥ n then
        throw s!"Argument #4: Padding size should be less than the corresponding input dimension, but got: padding ({l}, {rr}) at dimension {ax a} of input {x.shape}"
    else if n == 0 then throw "input tensor must have non-zero spatial size"
    if n + l + rr < 1 then throw s!"input (H: {n}) is too small. Calculated output H: {n + l + rr}"
  let outShape := (List.range r).map fun j =>
    if j < r - k then x.shape.getD j 0
    else let a := j - (r - k); let (l, rr) := lr a; ((x.shape.getD j 0 : Int) + l + rr).toNat
  return tabulate outShape fun i =>
    x.get ((List.range r).map fun j =>
      if j < r - k then i.getD j 0
      else
        let a := j - (r - k)
        let n : Int := x.shape.getD j 0
        let p : Int := (i.getD j 0 : Int) - (lr a).1
        let q := if reflect then (if p < 0 then -p else if p ≥ n then 2 * (n - 1) - p else p)
                 else (if p < 0 then 0 else if p ≥ n then n - 1 else p)
        q.toNat)

/-- `upsample_nearest`: source `min(⌊dst · (in/out)⌋, in − 1)` with the scale in
single precision (ATen's `nearest_idx`), exact when `out` is `in` or `2·in`. -/
def nearestIdx (dst inSize outSize : Nat) : Nat :=
  if outSize == inSize then dst
  else if outSize == 2 * inSize then dst / 2
  else
    let scale : Float32 := inSize.toFloat32 / outSize.toFloat32
    min (dst.toFloat32 * scale).floor.toUInt64.toNat (inSize - 1)

def upsampleNearest (x : T Float) (k : Nat) (out : List Int) : Except String (T Float) := do
  let r := x.shape.length
  if r != k + 2 then throw s!"Expected {k + 2}D input"
  if out.length != k || out.any (· ≤ 0) then throw "Input and output sizes should be greater than 0"
  let S := x.shape.drop 2
  if S.any (· == 0) then throw "Input and output sizes should be greater than 0"
  let O := out.map Int.toNat
  return tabulate (x.shape.take 2 ++ O) fun i =>
    x.get (i.take 2 ++ (List.range k).map fun a => nearestIdx (i.getD (a + 2) 0) (S.getD a 1) (O.getD a 1))

/-- The source coordinate of output `dst` for linear interpolation. -/
def linearSource (dst inSize outSize : Nat) (alignCorners : Bool) : Float :=
  if alignCorners then
    if outSize > 1 then dst.toFloat * ((inSize - 1).toFloat / (outSize - 1).toFloat) else 0.0
  else
    let s := (dst.toFloat + 0.5) * (inSize.toFloat / outSize.toFloat) - 0.5
    if s < 0.0 then 0.0 else s

/-- `upsample_linear1d` / `upsample_bilinear2d`: separable linear interpolation. -/
def upsampleLinear (x : T Float) (k : Nat) (out : List Int) (alignCorners : Bool) : Except String (T Float) := do
  if x.shape.length != k + 2 then throw s!"Expected {k + 2}D input"
  if out.length != k || out.any (· ≤ 0) then throw "Input and output sizes should be greater than 0"
  let S := x.shape.drop 2
  if S.any (· == 0) then throw "Input and output sizes should be greater than 0"
  let O := out.map Int.toNat
  return tabulate (x.shape.take 2 ++ O) fun i =>
    let taps := (List.range k).map fun a =>
      let n := S.getD a 1
      let src := linearSource (i.getD (a + 2) 0) n (O.getD a 1) alignCorners
      let i0 := src.floor.toUInt64.toNat
      let i0 := min i0 (n - 1)
      let i1 := if i0 < n - 1 then i0 + 1 else i0
      let l1 := src - i0.toFloat
      [(i0, 1.0 - l1), (i1, l1)]
    -- ATen weights in the order (h0w0, h0w1, h1w0, h1w1)
    let combos := taps.foldr (fun t acc => t.flatMap fun p => acc.map (p :: ·)) [[]]
    combos.foldl (fun s c => s + (c.foldl (fun w p => w * p.2) 1.0) * x.get (i.take 2 ++ c.map (·.1))) 0.0

def pixelShuffle (x : T Float) (r : Int) : Except String (T Float) := do
  let n := x.shape.length
  if n < 3 then throw s!"pixel_shuffle expects input to have at least 3 dimensions, but got input with {n} dimension(s)"
  if r ≤ 0 then throw s!"pixel_shuffle expects a positive upscale_factor, but got {r}"
  let r := r.toNat
  let (c, h, w) := (x.shape.getD (n - 3) 0, x.shape.getD (n - 2) 0, x.shape.getD (n - 1) 0)
  if c % (r * r) != 0 then
    throw s!"pixel_shuffle expects its input's 'channel' dimension to be divisible by the square of upscale_factor, but input.size(-3)={c} is not divisible by {r * r}"
  return tabulate (x.shape.take (n - 3) ++ [c / (r * r), h * r, w * r]) fun i =>
    let (oc, oh, ow) := (i.getD (n - 3) 0, i.getD (n - 2) 0, i.getD (n - 1) 0)
    x.get (i.take (n - 3) ++ [oc * r * r + (oh % r) * r + ow % r, oh / r, ow / r])

def pixelUnshuffle (x : T Float) (r : Int) : Except String (T Float) := do
  let n := x.shape.length
  if n < 3 then throw s!"pixel_unshuffle expects input to have at least 3 dimensions, but got input with {n} dimension(s)"
  if r ≤ 0 then throw s!"pixel_unshuffle expects a positive downscale_factor, but got {r}"
  let r := r.toNat
  let (c, h, w) := (x.shape.getD (n - 3) 0, x.shape.getD (n - 2) 0, x.shape.getD (n - 1) 0)
  if h % r != 0 || w % r != 0 then
    throw s!"pixel_unshuffle expects height and width to be divisible by downscale_factor"
  if numel x.shape == 0 then return x  -- ATen returns an empty input as it is
  return tabulate (x.shape.take (n - 3) ++ [c * r * r, h / r, w / r]) fun i =>
    let (oc, oh, ow) := (i.getD (n - 3) 0, i.getD (n - 2) 0, i.getD (n - 1) 0)
    let (ch, off) := (oc / (r * r), oc % (r * r))
    x.get (i.take (n - 3) ++ [ch, oh * r + off / r, ow * r + off % r])

/-- `im2col`: each output column is one window position; row
`c·kh·kw + i·kw + j` holds the input at kernel offset `(i, j)`. -/
def im2col (x0 : T Float) (ks dl pd st : List Int) : Except String (T Float) := do
  let (x, unb) ← batched "im2col" x0 2
  if [ks, dl, pd, st].any (·.length != 2) then throw "im2col: arguments must have 2 elements"
  if ks.any (· ≤ 0) || st.any (· ≤ 0) || dl.any (· ≤ 0) || pd.any (· < 0) then
    throw "im2col: kernel size, stride and dilation must be positive and padding non-negative"
  let (c, h, w) := (x.shape.getD 1 0, x.shape.getD 2 0, x.shape.getD 3 0)
  let oh := fdiv ((h : Int) + 2 * pd.getD 0 0 - dl.getD 0 1 * (ks.getD 0 1 - 1) - 1) (st.getD 0 1) + 1
  let ow := fdiv ((w : Int) + 2 * pd.getD 1 0 - dl.getD 1 1 * (ks.getD 1 1 - 1) - 1) (st.getD 1 1) + 1
  if oh < 1 || ow < 1 then
    throw s!"Given input with spatial size ({h}, {w}), kernel_size={ks}, dilation={dl}, padding={pd}, calculated shape of the array of sliding blocks as ({oh}, {ow}), but its components must be at least one."
  let (kh, kw) := ((ks.getD 0 1).toNat, (ks.getD 1 1).toNat)
  return unbatch unb <| tabulate [x.shape.getD 0 0, c * kh * kw, (oh * ow).toNat] fun i =>
    let (b, row, col) := (i.getD 0 0, i.getD 1 0, i.getD 2 0)
    let (ch, ki, kj) := (row / (kh * kw), (row / kw) % kh, row % kw)
    let (pi, pj) := (col / ow.toNat, col % ow.toNat)
    getOr x [b, ch, (pi : Int) * st.getD 0 1 - pd.getD 0 0 + (ki : Int) * dl.getD 0 1,
                    (pj : Int) * st.getD 1 1 - pd.getD 1 0 + (kj : Int) * dl.getD 1 1] 0.0

/-! ## Other layers -/

def glu (x : T Float) (dim : Int) : Except String (T Float) := do
  if x.shape.isEmpty then throw "glu does not support scalars because halving size must be even"
  let d ← wrapDim dim x.shape.length
  let n := x.shape.getD d 0
  if n % 2 != 0 then throw s!"Halving dimension must be even, but dimension {d} is size {n}"
  return tabulate (setAt x.shape d (n / 2)) fun i =>
    x.get i * sigmoid (x.get (setAt i d (i.getD d 0 + n / 2)))

/-- `cosine_similarity`: each input is divided by its norm (at least `eps`) first. -/
def cosineSimilarity (a b : T Float) (dim : Int) (eps : Float) : Except String (T Float) := do
  let o ← broadcastShapes a.shape b.shape
  let a' := tabulate o a.bget
  let b' := tabulate o b.bget
  let d ← wrapDim dim o.length
  let (red, out) ← reduceAxes o (some [d]) false
  let na := a'.reduceWith red (setAt o d 1) true fun xs => max (normL 2.0 xs) eps
  let nb := b'.reduceWith red (setAt o d 1) true fun xs => max (normL 2.0 xs) eps
  let prod := tabulate o fun i => (a'.get i / na.get (setAt i d 0)) * (b'.get i / nb.get (setAt i d 0))
  return prod.reduceWith red out false sumL

def pdist (x : T Float) (p : Float) : Except String (T Float) := do
  if x.shape.length != 2 then throw s!"pdist only supports 2D tensors, got: {x.shape.length}D"
  if p < 0.0 then throw "pdist only supports non-negative p values"
  let n := x.shape.getD 0 0
  let m := x.shape.getD 1 0
  let pairs := (List.range n).flatMap fun i => ((List.range n).filter (· > i)).map (i, ·)
  return ⟨[pairs.length], (pairs.map fun (i, j) =>
    normL p ((List.range m).map fun c => x.get [i, c] - x.get [j, c])).toArray⟩

def cdist (a b : T Float) (p : Float) : Except String (T Float) := do
  if a.shape.length != 2 || b.shape.length != 2 then throw "cdist only supports at least 2D tensors"
  if a.shape.getD 1 0 != b.shape.getD 1 0 then
    throw s!"X1 and X2 must have the same number of columns. X1: {a.shape.getD 1 0} X2: {b.shape.getD 1 0}"
  if p < 0.0 then throw "cdist only supports non-negative p values"
  let m := a.shape.getD 1 0
  return tabulate [a.shape.getD 0 0, b.shape.getD 0 0] fun i =>
    normL p ((List.range m).map fun c => a.get [i.getD 0 0, c] - b.get [i.getD 1 0, c])

def embedding (w : T Float) (idx : T Int) : Except String (T Float) := do
  if w.shape.length != 2 then throw "'weight' must be 2-D"
  let n := w.shape.getD 0 0
  for v in idx.data do
    if v < 0 ∨ v ≥ n then throw "index out of range in self"
  return tabulate (idx.shape ++ [w.shape.getD 1 0]) fun i =>
    w.get [(idx.get (i.take idx.shape.length)).toNat, i.getD idx.shape.length 0]

def oneHot (idx : T Int) (classes : Int) : Except String (T Float) := do
  if idx.data.any (· < 0) then throw "Class values must be non-negative."
  let c : Int ← if classes == -1 then
      if idx.data.isEmpty then throw "Can not infer total number of classes from empty tensor." else
      pure (idx.data.foldl max 0 + 1)
    else pure classes
  if idx.data.any (· ≥ c) then throw "Class values must be smaller than num_classes."
  return tabulate (idx.shape ++ [c.toNat]) fun i =>
    bool (idx.get (i.take idx.shape.length) == (i.getD idx.shape.length 0 : Int))

/-! ## Losses (`reduction`: 0 none, 1 mean, 2 sum) -/

def reduceLoss (l : T Float) (reduction : Int) : T Float :=
  match reduction with
  | 0 => l
  | 1 => ⟨[], #[meanL l.data.toList]⟩
  | _ => ⟨[], #[sumL l.data.toList]⟩

def pointLoss (f : Float → Float → Float) (x y : T Float) (reduction : Int) : Except String (T Float) := do
  return reduceLoss (← x.zipWith f y) reduction

def mse := pointLoss fun a b => (a - b) * (a - b)
def l1 := pointLoss fun a b => (a - b).abs
def smoothL1 (beta : Float) := pointLoss fun a b =>
  let z := (a - b).abs
  if z < beta then 0.5 * z * z / beta else z - 0.5 * beta
def huber (delta : Float) := pointLoss fun a b =>
  let z := (a - b).abs
  if z < delta then 0.5 * z * z else delta * (z - 0.5 * delta)

/-- `binary_cross_entropy`: logs are clamped at −100, and inputs must lie in [0, 1]. -/
def bce (x y : T Float) (w : Option (T Float)) (reduction : Int) : Except String (T Float) := do
  if x.shape != y.shape then
    throw s!"Using a target size ({y.shape}) that is different to the input size ({x.shape}) is deprecated. Please ensure they have the same size."
  if x.data.any fun v => v < 0.0 || v > 1.0 then throw "all elements of input should be between 0 and 1"
  let l := tabulate x.shape fun i =>
    let (a, t) := (x.get i, y.get i)
    let v := (t - 1.0) * max (log1p (-a)) (-100.0) - t * max a.log (-100.0)
    match w with | some w => v * w.bget i | none => v
  return reduceLoss l reduction

/-- `binary_cross_entropy_with_logits`, as ATen writes it:
`(1 − y)·x − lw·log_sigmoid x` with `lw = (pw − 1)·y + 1`, and log_sigmoid by its CPU
kernel `min(x, 0) − log1p(e^(−|x|))`. (The max-val form gives NaN at `x = −∞`.) -/
def bceLogits (x y : T Float) (w pw : Option (T Float)) (reduction : Int) : Except String (T Float) := do
  if x.shape != y.shape then throw s!"Target size ({y.shape}) must be the same as input size ({x.shape})"
  let l := tabulate x.shape fun i =>
    let (a, t) := (x.get i, y.get i)
    let ls := (if a.isNaN then a else min a 0.0) - Scalar.log1p (Float.exp (-a.abs))
    let v := match pw with
      | some pw => (1.0 - t) * a - ls * ((pw.bget i - 1.0) * t + 1.0)
      | none => (1.0 - t) * a - ls
    match w with | some w => v * w.bget i | none => v
  return reduceLoss l reduction

def klDiv (x y : T Float) (reduction : Int) (logTarget : Bool) : Except String (T Float) := do
  let l ← x.zipWith (fun a t => if logTarget then t.exp * (t - a) else xlogy t t - t * a) y
  return reduceLoss l reduction

/-- `nll_loss` on `(N, C)` or `(C)` log-probabilities: `−w[t]·x[n, t]`; the mean
divides by the total weight of the targets that aren't ignored. -/
def nllLoss (x : T Float) (t : T Int) (w : Option (T Float)) (reduction ignore : Int) : Except String (T Float) := do
  let unb := x.shape.length == 1
  let (x, t) := if unb then (x.withShape (1 :: x.shape), (⟨[1], t.data⟩ : T Int)) else (x, t)
  if x.shape.length != 2 then throw s!"input tensor should be 1D or 2D but got {x.shape.length}D"
  let (n, c) := (x.shape.getD 0 0, x.shape.getD 1 0)
  if t.shape != [n] then throw s!"Expected input batch_size ({n}) to match target batch_size ({numel t.shape})."
  if let some w := w then
    if w.shape != [c] then throw s!"weight tensor should be defined either for all {c} classes or no classes but got weight tensor of shape: {w.shape}"
  for v in t.data do
    if v != ignore && (v < 0 ∨ v ≥ c) then throw s!"Target {v} is out of bounds."
  let wt := fun (k : Int) => if k == ignore then 0.0 else match w with | some w => w.get [k.toNat] | none => 1.0
  let losses := (List.range n).map fun i => let k := t.data[i]!; if k == ignore then 0.0 else -(wt k) * x.get [i, k.toNat]
  match reduction with
  | 0 => return ⟨if unb then [] else [n], losses.toArray⟩
  | 1 => return ⟨[], #[sumL losses / sumL (t.data.toList.map wt)]⟩
  | _ => return ⟨[], #[sumL losses]⟩

/-- `cross_entropy` with class-index targets: `log_softmax` then `nll_loss`,
blended with the uniform target by `label_smoothing` the way ATen does. -/
def crossEntropy (x : T Float) (t : T Int) (w : Option (T Float)) (reduction ignore : Int) (ls : Float) :
    Except String (T Float) := do
  let lp ← logSoftmax x (if x.shape.length == 1 then 0 else 1)
  let nll ← nllLoss lp t w reduction ignore
  if ls == 0.0 then return nll
  let lp2 := if lp.shape.length == 1 then lp.withShape (1 :: lp.shape) else lp
  let (n, c) := (lp2.shape.getD 0 0, lp2.shape.getD 1 0)
  let wc := fun (k : Nat) => match w with | some w => w.get [k] | none => 1.0
  let smooth := (List.range n).map fun i =>
    if t.data[i]! == ignore then 0.0 else -(sumL ((List.range c).map fun k => lp2.get [i, k] * wc k))
  let ret := match reduction with
    | 0 => (⟨[n], smooth.toArray⟩ : T Float)
    | 1 =>
      let denom := match w with
        | some w => sumL ((t.data.toList.filter (· != ignore)).map fun k => w.get [k.toNat])
        | none => (t.data.toList.filter (· != ignore)).length.toFloat
      ⟨[], #[sumL smooth / denom]⟩
    | _ => ⟨[], #[sumL smooth]⟩
  let ret := if x.shape.length == 1 && reduction == 0 then ret.withShape [] else ret
  nll.zipWith (fun a b => (1.0 - ls) * a + b * (ls / c.toFloat)) ret

end NN

end AtenModel
