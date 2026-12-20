/-!
# The libtorch binding: raw operations

Each operation calls one function of tch's torch-sys C shim (`torch_api.h`)
through `ffi/torchproof.cpp`. A `Tensor` is an opaque Lean object that owns one
libtorch tensor; Lean's reference counting frees it. A C++ exception inside
libtorch comes back as an `IO.userError` carrying its message.

These are the hand-bound operations of roadmap phase T4: enough for a
ProofFormer block and its gradients. Every other op is generated, in
`TorchProof.Ops`.
-/

namespace TorchProof

private opaque TensorImpl : NonemptyType

/-- A libtorch tensor. Shapes and dtypes are checked by libtorch at run time. -/
def Tensor : Type := TensorImpl.type

instance : Nonempty Tensor := TensorImpl.property

/-- A device, in tch's numbering. -/
inductive Device where
  | cpu
  | cuda (i : Nat)
  | mps
  deriving Repr, BEq

def Device.code : Device → Int32
  | .cpu => -1
  | .cuda i => i.toInt32
  | .mps => -2

/-- A floating-point dtype, in tch's numbering (that of `at::ScalarType`). Apple's
MPS device has no Float64. -/
inductive Kind where
  | float32
  | float64
  deriving Repr, BEq

def Kind.code : Kind → Int32
  | .float32 => 6
  | .float64 => 7

namespace Tensor

@[extern "lt_manual_seed"] opaque manualSeed (seed : UInt64) : IO Unit

/-- A Float64 tensor of the given shape from row-major data (copied). -/
@[extern "lt_of_float_array"] opaque ofFloatArray (data : @& FloatArray) (shape : @& Array UInt64) : IO Tensor

/-- The entries in row-major order, as Float64, copied back to the CPU. -/
@[extern "lt_to_float_array"] opaque toFloatArray (t : @& Tensor) : IO FloatArray

@[extern "lt_shape"] opaque shape (t : @& Tensor) : IO (Array UInt64)

@[extern "lt_to_device"] private opaque toDeviceCode (t : @& Tensor) (device : Int32) : IO Tensor

def toDevice (t : Tensor) (d : Device) : IO Tensor := toDeviceCode t d.code

/-- Convert to another dtype, by tch's kind number (6 = Float32, 7 = Float64). -/
@[extern "lt_to_kind"] opaque toKind (t : @& Tensor) (kind : Int32) : IO Tensor

@[extern "lt_relu"] opaque relu (a : @& Tensor) : IO Tensor
@[extern "lt_exp"] opaque exp (a : @& Tensor) : IO Tensor
/-- Transpose of a matrix. -/
@[extern "lt_t"] opaque t (a : @& Tensor) : IO Tensor
@[extern "lt_detach"] opaque detach (a : @& Tensor) : IO Tensor
@[extern "lt_add"] opaque add (a b : @& Tensor) : IO Tensor
@[extern "lt_sub"] opaque sub (a b : @& Tensor) : IO Tensor
@[extern "lt_mul"] opaque mul (a b : @& Tensor) : IO Tensor
@[extern "lt_div"] opaque div (a b : @& Tensor) : IO Tensor
@[extern "lt_matmul"] opaque matmul (a b : @& Tensor) : IO Tensor
@[extern "lt_mul_scalar"] opaque mulScalar (a : @& Tensor) (s : Float) : IO Tensor
/-- The sum of every entry, as a 0-dimensional tensor of the same dtype. -/
@[extern "lt_sum"] opaque sum (a : @& Tensor) : IO Tensor
/-- Softmax along dimension `dim` (negative counts from the end), in the input's dtype. -/
@[extern "lt_softmax"] opaque softmax (a : @& Tensor) (dim : Int64) : IO Tensor

@[extern "lt_linear"] private opaque linearRaw (x w b : @& Tensor) (hasBias : Bool) : IO Tensor

/-- `x Wᵀ + b`, torch's `F.linear`. -/
def linear (x w : Tensor) (b : Option Tensor := none) : IO Tensor :=
  match b with
  | some b => linearRaw x w b true
  | none => linearRaw x w w false

/-- A copy that records operations for autograd (`requires_grad = true`). -/
@[extern "lt_set_requires_grad"] opaque setRequiresGrad (a : @& Tensor) (r : Bool) : IO Tensor
/-- Backpropagate from a scalar tensor. -/
@[extern "lt_backward"] opaque backward (a : @& Tensor) : IO Unit
/-- The accumulated gradient of a leaf. -/
@[extern "lt_grad"] opaque grad (a : @& Tensor) : IO Tensor

@[extern "lt_has_mps"] opaque hasMps (u : Unit) : IO Bool

end Tensor

end TorchProof
