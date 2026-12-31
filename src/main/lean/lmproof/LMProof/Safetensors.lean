import Lean.Data.Json

/-!
# safetensors read and write (Roadmap 6, pipeline step 1)

[safetensors](https://github.com/huggingface/safetensors) is the checkpoint format
of Hugging Face models: an 8-byte little-endian header length `N`, then `N` bytes
of JSON, then the raw tensor data.

```
{"__metadata__": {"step": "120"},
 "model.norm.weight": {"dtype": "F32", "shape": [64], "data_offsets": [0, 256]}, …}
```

`data_offsets` are byte ranges into the data that follows the header. Values are
little-endian. This module reads `F64`, `F32`, `BF16`, `F16`, `I64` and `U32` into `Float`
(Float64) arrays and writes `F64`, `F32` and `BF16`. It checks what the format's
own reader checks: the header length, that every tensor's byte range matches its
shape and dtype, and that the ranges tile the data with no gaps or overlaps.

Tested rather than proved: the work is byte shuffling and IEEE conversions, which
core Lean treats as opaque. `lmproof-st` round-trips seeded tensors and reads a
fixture written by the Python `safetensors` package (`test/fixture.safetensors`,
made by `scripts/make-fixture.py`).

Core Lean only.
-/

namespace LMProof.Safetensors

open Lean (Json)

inductive DType where
  | f64 | f32 | bf16 | f16 | i64 | u32
  deriving BEq, Repr, Inhabited

def DType.name : DType → String
  | .f64 => "F64" | .f32 => "F32" | .bf16 => "BF16" | .f16 => "F16" | .i64 => "I64"
  | .u32 => "U32"

def DType.ofName? : String → Option DType
  | "F64" => some .f64 | "F32" => some .f32 | "BF16" => some .bf16 | "F16" => some .f16
  | "I64" => some .i64 | "U32" => some .u32
  | _ => none

def DType.bytes : DType → Nat
  | .f64 => 8 | .f32 => 4 | .bf16 => 2 | .f16 => 2 | .i64 => 8 | .u32 => 4

/-- A tensor: a dtype it is stored as, a shape, and its values in row-major
order, held as Float64 whatever the dtype. -/
structure Tensor where
  dtype : DType
  shape : List Nat
  data : FloatArray

instance : Inhabited Tensor := ⟨⟨.f64, [], .empty⟩⟩

def numel (shape : List Nat) : Nat := shape.foldr (· * ·) 1

/-! ## Scalars to and from bytes -/

def pushLE (out : ByteArray) (x : UInt64) (k : Nat) : ByteArray := Id.run do
  let mut out := out
  for i in [0:k] do
    out := out.push (x >>> (8 * i).toUInt64).toUInt8
  return out

def readLE (bs : ByteArray) (off k : Nat) : UInt64 := Id.run do
  let mut x : UInt64 := 0
  for i in [0:k] do
    x := x ||| ((bs.get! (off + i)).toUInt64 <<< (8 * i).toUInt64)
  return x

/-- Float32 bits to bfloat16 bits, rounding to nearest even (what torch does). -/
def bf16OfF32Bits (b : UInt32) : UInt16 :=
  if (b &&& 0x7fffffff) > 0x7f800000 then 0x7fc0  -- NaN stays a quiet NaN
  else ((b + (0x7fff : UInt32) + ((b >>> 16) &&& (1 : UInt32))) >>> 16).toUInt16

/-- IEEE half precision bits to a Float. -/
def f16ToFloat (h : UInt16) : Float :=
  let sign : Float := if h &&& 0x8000 != 0 then -1 else 1
  let e := ((h >>> 10) &&& 0x1f).toNat
  let m := (h &&& 0x3ff).toNat.toFloat
  if e == 0 then sign * m * Float.ofScientific 1 true 0 / 16777216  -- m · 2⁻²⁴
  else if e == 31 then (if m == 0 then sign / 0 else (0 : Float) / 0)
  else sign * (1 + m / 1024) * Float.pow 2 (e.toFloat - 15)

def encodeValue (out : ByteArray) : DType → Float → ByteArray
  | .f64, x => pushLE out x.toBits 8
  | .f32, x => pushLE out x.toFloat32.toBits.toUInt64 4
  | .bf16, x => pushLE out (bf16OfF32Bits x.toFloat32.toBits).toUInt64 2
  | .f16, _ => out  -- not written; `save` refuses F16
  | .i64, _ => out  -- not written; `save` refuses I64
  | .u32, _ => out  -- not written; `save` refuses U32

def decodeValue (bs : ByteArray) (off : Nat) : DType → Float
  | .f64 => Float.ofBits (readLE bs off 8)
  | .f32 => (Float32.ofBits (readLE bs off 4).toUInt32).toFloat
  | .bf16 => (Float32.ofBits ((readLE bs off 2).toUInt32 <<< 16)).toFloat
  | .f16 => f16ToFloat (readLE bs off 2).toUInt16
  | .i64 => Float.ofInt (readLE bs off 8).toInt64.toInt  -- exact below 2⁵³ (position ids)
  | .u32 => Float.ofNat (readLE bs off 4).toNat

/-- The value as it will be read back after a round trip through `dtype`. -/
def roundTo (dtype : DType) (x : Float) : Float :=
  decodeValue (encodeValue .empty dtype x) 0 dtype

/-! ## Writing -/

/-- The beginning of a file, up to the data: the header's length and the header. The
tensors' data must follow in the order given, each `bytes` long. The header is padded with spaces
to a multiple of 8 bytes, as the Python writer does, so the data is aligned. -/
def preamble (tensors : List (String × DType × List Nat)) (metadata : List (String × String) := []) : ByteArray := Id.run do
  let mut entries : Array (String × Json) := #[]
  unless metadata.isEmpty do
    entries := entries.push ("__metadata__", Json.mkObj (metadata.map fun (k, v) => (k, Json.str v)))
  let mut start := 0
  for (name, dtype, shape) in tensors do
    let stop := start + numel shape * dtype.bytes
    entries := entries.push (name, Json.mkObj [
      ("dtype", Json.str dtype.name),
      ("shape", Json.arr (shape.map (fun n : Nat => (n : Json))).toArray),
      ("data_offsets", Json.arr #[(start : Json), (stop : Json)])])
    start := stop
  let hb := (Json.mkObj entries.toList).compress.toUTF8
  let pad := (8 - hb.size % 8) % 8
  let hb := (List.replicate pad (32 : UInt8)).foldl ByteArray.push hb
  return pushLE .empty hb.size.toUInt64 8 ++ hb

/-- Serialize tensors (stored in the order given) and string metadata. -/
def serialize (tensors : List (String × Tensor)) (metadata : List (String × String) := []) :
    Except String ByteArray := do
  let mut data := ByteArray.empty
  for (name, t) in tensors do
    if t.dtype == .f16 then throw s!"{name}: writing F16 is not supported"
    if t.dtype == .i64 then throw s!"{name}: writing I64 is not supported"
    if t.dtype == .u32 then throw s!"{name}: writing U32 is not supported"
    if t.data.size != numel t.shape then
      throw s!"{name}: {t.data.size} values for shape {t.shape}"
    for x in t.data do
      data := encodeValue data t.dtype x
  return preamble (tensors.map fun (name, t) => (name, t.dtype, t.shape)) metadata ++ data

def save (path : System.FilePath) (tensors : List (String × Tensor))
    (metadata : List (String × String) := []) : IO Unit := do
  match serialize tensors metadata with
  | .ok bs => IO.FS.writeBinFile path bs
  | .error e => throw (IO.userError e)

/-! ## Reading -/

structure File where
  /-- Tensors in the order of their data, which is the order they were written. -/
  tensors : Array (String × Tensor)
  metadata : List (String × String)

def File.get? (f : File) (name : String) : Option Tensor :=
  (f.tensors.find? (·.1 == name)).map (·.2)

def File.meta? (f : File) (key : String) : Option String :=
  (f.metadata.find? (·.1 == key)).map (·.2)

private def natOf (j : Json) : Except String Nat := do
  match j.getNat? with
  | .ok n => pure n
  | .error _ => throw s!"expected a natural number, got {j.compress}"

/-- Where a tensor is in a file: the bytes `[start, stop)` of the data, which begins
after the header. -/
structure Entry where
  name : String
  dtype : DType
  shape : List Nat
  start : Nat
  stop : Nat
  deriving Repr, Inhabited

/-- What a header says of the `dataLen` bytes that follow it: the tensors in the order
of their data, and the metadata. -/
def entries (headerBytes : ByteArray) (dataLen : Nat) : Except String (Array Entry × List (String × String)) := do
  let some header := String.fromUTF8? headerBytes | throw "header is not UTF-8"
  let json ← Json.parse header
  let .ok fields := json.getObj? | throw "header is not a JSON object"
  let mut metadata := []
  let mut found : Array Entry := #[]
  for ⟨key, v⟩ in fields.toArray do
    if key == "__metadata__" then
      let .ok m := v.getObj? | throw "__metadata__ is not an object"
      for ⟨k, s⟩ in m.toArray do
        let .ok s := s.getStr? | throw s!"metadata {k} is not a string"
        metadata := metadata ++ [(k, s)]
      continue
    let .ok dn := (v.getObjVal? "dtype" >>= Json.getStr?) | throw s!"{key}: no dtype"
    let some dt := DType.ofName? dn | throw s!"{key}: unsupported dtype {dn}"
    let .ok shapeJ := (v.getObjVal? "shape" >>= Json.getArr?) | throw s!"{key}: no shape"
    let shape ← shapeJ.toList.mapM natOf
    let .ok offs := (v.getObjVal? "data_offsets" >>= Json.getArr?) | throw s!"{key}: no data_offsets"
    let #[b, e] := offs | throw s!"{key}: data_offsets is not a pair"
    let b ← natOf b
    let e ← natOf e
    if e < b || e > dataLen then throw s!"{key}: data_offsets [{b}, {e}] out of range"
    if e - b != numel shape * dt.bytes then
      throw s!"{key}: {e - b} bytes for shape {shape} in {dn}"
    found := found.push { name := key, dtype := dt, shape, start := b, stop := e }
  let sorted := found.qsort (fun x y => x.start < y.start || (x.start == y.start && x.stop < y.stop))
  let mut pos := 0
  for t in sorted do
    if t.start != pos then throw s!"{t.name}: data starts at {t.start}, expected {pos} (gap or overlap)"
    pos := t.stop
  if pos != dataLen then throw s!"{dataLen - pos} bytes of data belong to no tensor"
  return (sorted, metadata)

/-- The header's length, from the file's first 8 bytes. -/
def headerLength (bs : ByteArray) : Except String Nat := do
  if bs.size < 8 then throw "file shorter than its 8-byte header length"
  let n := (readLE bs 0 8).toNat
  if n > 100000000 then throw s!"header length {n} is over 100 MB"
  return n

/-- The file's tensors; with `keep`, only those it names are decoded and kept
(the layout of every tensor is still checked). -/
def parse (bs : ByteArray) (keep : String → Bool := fun _ => true) : Except String File := do
  let n ← headerLength bs
  if 8 + n > bs.size then throw s!"header length {n} runs past the end of the file"
  let dataStart := 8 + n
  let (found, metadata) ← entries (bs.extract 8 dataStart) (bs.size - dataStart)
  let mut tensors := #[]
  for t in found do
    if !keep t.name then continue
    let mut data := FloatArray.emptyWithCapacity (numel t.shape)
    for i in [0:numel t.shape] do
      data := data.push (decodeValue bs (dataStart + t.start + i * t.dtype.bytes) t.dtype)
    tensors := tensors.push (t.name, ⟨t.dtype, t.shape, data⟩)
  return { tensors, metadata }

def load (path : System.FilePath) (keep : String → Bool := fun _ => true) : IO File := do
  match parse (← IO.FS.readBinFile path) keep with
  | .ok f => return f
  | .error e => throw (IO.userError s!"{path}: {e}")

/-! ## Checks that run while this file compiles -/

#guard roundTo .f32 0.1 == (0.1 : Float).toFloat32.toFloat
#guard roundTo .bf16 1.0 == 1.0 && roundTo .bf16 (-2.5) == -2.5
#guard roundTo .bf16 1.00390625 == 1.0      -- 1 + 2⁻⁸ is a tie: rounds to even
#guard roundTo .bf16 1.01171875 == 1.015625 -- 1 + 3·2⁻⁸ is a tie: rounds to even
#guard f16ToFloat 0x3c00 == 1.0 && f16ToFloat 0xc000 == -2.0 && f16ToFloat 0x0001 == 5.960464477539063e-8
#guard f16ToFloat 0x7bff == 65504.0
#guard decodeValue (pushLE .empty 0xFFFFFFFFFFFFFFFE 8) 0 .i64 == -2.0 && decodeValue (pushLE .empty 196 8) 0 .i64 == 196

private def tiny : List (String × Tensor) :=
  [("a", ⟨.f64, [2, 2], ⟨#[1, -2, 3.25, 1e-300]⟩⟩), ("b", ⟨.f32, [3], ⟨#[0.5, 2, -8]⟩⟩),
   ("c", ⟨.bf16, [], ⟨#[3]⟩⟩)]

#guard match serialize tiny [("k", "v")] >>= parse with
  | .ok f => f.tensors.map (fun (n, t) => (n, t.shape, t.data.toList)) ==
      #[("a", [2, 2], [1, -2, 3.25, 1e-300]), ("b", [3], [0.5, 2, -8]), ("c", [], [3])] &&
      f.meta? "k" == some "v"
  | .error _ => false
#guard match serialize tiny with | .ok bs => (readLE bs 0 8).toNat % 8 == 0 | .error _ => false
#guard (serialize [("x", ⟨.f32, [2], ⟨#[1]⟩⟩)]).toOption.isNone

/-- The data of the tensor named `name`, or an empty array. -/
def File.data (f : File) (name : String) : FloatArray := ((f.get? name).map (·.data)).getD .empty

/-- Check that `f` has every tensor of `specs` (named with `pre` in front)
with its shape, and look tensors up by their name in `specs`. -/
def File.weights (f : File) (specs : Array (String × List Nat)) (what : String) (pre : String := "") :
    Except String (String → FloatArray) := do
  for (nm, shape) in specs do
    match f.get? (pre ++ nm) with
    | some t => if t.shape != shape then throw s!"{nm}: shape {t.shape}, expected {shape}"
    | none => throw s!"{what}: missing {pre ++ nm}"
  return fun nm => f.data (pre ++ nm)

/-- `load path`, then `File.weights`: a checkpoint's tensors, checked against `specs`. -/
def loadWeights (path : System.FilePath) (specs : Array (String × List Nat)) (pre : String := "")
    (keep : String → Bool := fun _ => true) : IO (String → FloatArray) := do
  match (← load path keep).weights specs path.toString pre with
  | .ok w => return w
  | .error e => throw (IO.userError e)

end LMProof.Safetensors
