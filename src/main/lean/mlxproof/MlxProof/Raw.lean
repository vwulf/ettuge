/-!
# MLX's C API, as `ffi/mlxproof.c` gives it

`MlxProof.Arr` puts types on these, and is what to use. MLX is lazy: an operation only adds to a graph, so
here it is a pure function. Work is done when an array is read or `eval`ed, in `IO`. An operation that MLX
refuses gives an array that holds the message, everything computed from it holds the same message, and
reading it throws.
-/

namespace MlxProof

/-- MLX's kinds of numbers, in the order of its C API. -/
inductive DType where
  | bool | u8 | u16 | u32 | u64 | i8 | i16 | i32 | i64 | f16 | f32 | f64 | bf16
  deriving BEq, Repr, DecidableEq, Inhabited

/-- Bytes of one number. -/
def DType.bytes : DType → Nat
  | .bool | .u8 | .i8 => 1
  | .u16 | .i16 | .f16 | .bf16 => 2
  | .u32 | .i32 | .f32 => 4
  | .u64 | .i64 | .f64 => 8

/-- Where an operation runs. The memory is the same. `f64` works on the CPU only. -/
inductive Dev where
  | cpu | gpu
  deriving BEq, Repr, DecidableEq, Inhabited

namespace Raw

inductive Unary where
  | neg | exp | log | sqrt | square | sigmoid | tanh | abs

inductive Binary where
  | add | sub | mul | div | max | min | floorDiv | matmul

/-- What becomes of an axis. -/
inductive Reduce where
  | sum | mean | max | min | argmax | logsumexp

end Raw

opaque RawPointed : NonemptyType
/-- An `mlx_array`, or why there is none. -/
def Raw : Type := RawPointed.type
instance : Nonempty Raw := RawPointed.property

namespace Raw

/-! Each takes the dtype and the shape that its result has to have. -/

@[extern "mlxp_of_floats"] opaque ofFloats (t : DType) (xs : @& FloatArray) (s : @& List Nat) : Raw
@[extern "mlxp_of_bytes"] opaque ofBytes (t : DType) (xs : @& ByteArray) (off : @& Nat) (s : @& List Nat) : Raw
@[extern "mlxp_of_nats"] opaque ofNats (xs : @& Array Nat) (s : @& List Nat) : Raw
@[extern "mlxp_full"] opaque full (D : Dev) (t : DType) (v : Float) (s : @& List Nat) : Raw

@[extern "mlxp_eval"] opaque eval (xs : @& Array Raw) (later : Bool) : IO Unit
@[extern "mlxp_floats"] opaque floats (x : @& Raw) : IO FloatArray
@[extern "mlxp_nats"] opaque nats (x : @& Raw) : IO (Array Nat)

@[extern "mlxp_check"] opaque check (x : @& Raw) (t : DType) (s : @& List Nat) : Raw
@[extern "mlxp_unary"] opaque unary (D : Dev) (op : Unary) (x : @& Raw) (t : DType) (s : @& List Nat) : Raw
@[extern "mlxp_binary"] opaque binary (D : Dev) (op : Binary) (x y : @& Raw) (t : DType) (s : @& List Nat) : Raw
@[extern "mlxp_reduce"] opaque reduce (D : Dev) (op : Reduce) (x : @& Raw) (axis : @& Nat) (t : DType) (s : @& List Nat) : Raw
@[extern "mlxp_softmax"] opaque softmax (D : Dev) (x : @& Raw) (t : DType) (s : @& List Nat) : Raw
@[extern "mlxp_astype"] opaque astype (D : Dev) (x : @& Raw) (t : DType) (s : @& List Nat) : Raw
@[extern "mlxp_reshape"] opaque reshape (D : Dev) (x : @& Raw) (t : DType) (s : @& List Nat) : Raw
@[extern "mlxp_broadcast"] opaque broadcast (D : Dev) (x : @& Raw) (t : DType) (s : @& List Nat) : Raw
@[extern "mlxp_transpose"] opaque transpose (D : Dev) (x : @& Raw) (perm : @& List Nat) (t : DType) (s : @& List Nat) : Raw
@[extern "mlxp_slice"] opaque slice (D : Dev) (x : @& Raw) (start : @& List Nat) (t : DType) (s : @& List Nat) : Raw
@[extern "mlxp_slice_update"]
opaque sliceUpdate (D : Dev) (x y : @& Raw) (start : @& List Nat) (t : DType) (s : @& List Nat) : Raw
@[extern "mlxp_concat"] opaque concat (D : Dev) (x y : @& Raw) (t : DType) (s : @& List Nat) : Raw
@[extern "mlxp_take"] opaque take (D : Dev) (x idx : @& Raw) (t : DType) (s : @& List Nat) : Raw
@[extern "mlxp_take_along"] opaque takeAlong (D : Dev) (x idx : @& Raw) (t : DType) (s : @& List Nat) : Raw
@[extern "mlxp_argpartition"] opaque argpartition (D : Dev) (x : @& Raw) (k : @& Nat) (t : DType) (s : @& List Nat) : Raw
@[extern "mlxp_argsort"] opaque argsort (D : Dev) (x : @& Raw) (t : DType) (s : @& List Nat) : Raw

@[extern "mlxp_qmatmul"]
opaque qmatmul (D : Dev) (x w sc b : @& Raw) (size bits : @& Nat) (t : DType) (s : @& List Nat) : Raw
@[extern "mlxp_gather_qmm"]
opaque gatherQmm (D : Dev) (x w sc b idx : @& Raw) (sorted : Bool) (size bits : @& Nat) (t : DType) (s : @& List Nat) : Raw
@[extern "mlxp_dequantize"]
opaque dequantize (D : Dev) (w sc b : @& Raw) (size bits : @& Nat) (t : DType) (s : @& List Nat) : Raw

@[extern "mlxp_rms_norm"] opaque rmsNorm (D : Dev) (x w : @& Raw) (eps : Float) (t : DType) (s : @& List Nat) : Raw
@[extern "mlxp_rope"]
opaque rope (D : Dev) (x : @& Raw) (dims : @& Nat) (base : Float) (offset : @& Nat) (t : DType) (s : @& List Nat) : Raw
@[extern "mlxp_attention"]
opaque attention (D : Dev) (q k v : @& Raw) (scale : Float) (causal : Bool) (t : DType) (s : @& List Nat) : Raw

/-- `f xs`, one number, and its gradient by each of `xs`. If something is wrong, only the error. -/
@[extern "mlxp_value_and_grad"] opaque valueAndGrad (D : Dev) (f : @& (Array Raw → Raw)) (xs : @& Array Raw) : Array Raw

end Raw

/-- MLX's version. -/
@[extern "mlxp_version"] opaque version (u : @& Unit) : IO String
/-- Whether MLX has a GPU to run on. -/
@[extern "mlxp_has_gpu"] opaque hasGpu (u : @& Unit) : IO Bool
@[extern "mlxp_peak"] private opaque peakRaw (reset : Bool) : IO Nat
/-- The most memory that arrays took since the start, or since `resetPeak`, in bytes. -/
def peakMemory : IO Nat := peakRaw false
def resetPeak : IO Unit := do discard <| peakRaw true
/-- The most freed memory that MLX keeps for later, in bytes. Without a limit that is nearly all that a Mac has, and other programs are short of it. -/
@[extern "mlxp_cache_limit"] opaque limitCache (bytes : USize) : IO Unit

end MlxProof
