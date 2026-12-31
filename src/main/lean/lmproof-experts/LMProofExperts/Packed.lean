import LMProof.Safetensors
import LMProof.Moe
import LMProofKv.Batch

/-!
# Matrices as the file has them

A weight in OLMoE's files takes 2 bytes, and as a `Float` 8. So the matrices stay in memory
as the bytes that were read, and each product widens what it needs as it goes. Widening is
exact, so nothing is rounded that was not rounded before.

`matPacked` and `embedPacked` *are* lmproof's `matNT` and `embedRows` on the widened matrix;
that is what the proofs see. Compiled code calls `c/experts_math.c`, which does the same
operations in the same order. That the two agree to the bit is tested, not proved. Core Lean
only.
-/

namespace LMProofExperts

open LMProof.Model

/-- How a number is stored. -/
inductive Kind where
  | f64 | f32 | bf16
  deriving BEq, Repr, Inhabited, DecidableEq

def Kind.dtype : Kind → LMProof.Safetensors.DType
  | .f64 => .f64 | .f32 => .f32 | .bf16 => .bf16

def Kind.of? : LMProof.Safetensors.DType → Option Kind
  | .f64 => some .f64 | .f32 => some .f32 | .bf16 => some .bf16 | _ => none

/-- `n` numbers from byte `off`. -/
@[extern "lmproof_experts_widen"]
def widen (kind : Kind) (bytes : @& ByteArray) (off n : @& Nat) : FloatArray :=
  ProofFormer.Buffer.ofFn (A := FloatArray) n fun j =>
    LMProof.Safetensors.decodeValue bytes (off + j * kind.dtype.bytes) kind.dtype

/-- A matrix: where its numbers begin in some bytes that were read. -/
structure Packed where
  bytes : ByteArray
  off : Nat := 0
  kind : Kind
  deriving Inhabited

/-- Its first `n` numbers. -/
def Packed.floats (P : Packed) (n : Nat) : FloatArray := widen P.kind P.bytes P.off n

@[extern "lmproof_experts_matnt"]
def matBytes (n o i : @& Nat) (x : @& FloatArray) (kind : Kind) (bytes : @& ByteArray) (off : @& Nat) : FloatArray :=
  matNT n o i x (widen kind bytes off (o * i))

/-- `matNT` with a packed matrix of `o` rows and `i` columns. -/
def matPacked (n o i : Nat) (x : FloatArray) (P : Packed) : FloatArray := matBytes n o i x P.kind P.bytes P.off

theorem matPacked_eq (n o i : Nat) (x : FloatArray) (P : Packed) :
    matPacked n o i x P = matNT n o i x (P.floats (o * i)) := rfl

@[extern "lmproof_experts_embed"]
def embedBytes (vocab d : @& Nat) (ids : @& Array Nat) (kind : Kind) (bytes : @& ByteArray) (off : @& Nat) : FloatArray :=
  embedRows d ids (widen kind bytes off (vocab * d))

/-- `embedRows` with a packed table of `vocab` rows. -/
def embedPacked (vocab d : Nat) (ids : Array Nat) (P : Packed) : FloatArray := embedBytes vocab d ids P.kind P.bytes P.off

/-- One expert's three matrices, usually parts of one read. -/
structure Expert where
  /-- `f × d` -/
  gate : Packed
  /-- `f × d` -/
  up : Packed
  /-- `d × f` -/
  down : Packed
  deriving Inhabited

/-- `Moe.expertRows` with a packed expert. -/
def Expert.rows (d f : Nat) (e : Expert) (x : Array FloatArray) (rs : List Nat) : List FloatArray :=
  let n := rs.length
  let at' := rs.toArray
  let xs := ProofFormer.Buffer.rows n d fun j => x[at'[j]!]!
  let y := matPacked n d f (swigluArr (matPacked n f d xs e.gate) (matPacked n f d xs e.up)) e.down
  (List.range n).map fun j => LMProofKv.Batch.cut y (j * d) ((j + 1) * d)

/-- It is lmproof's expert. -/
theorem Expert.rows_eq (d f : Nat) (e : Expert) (x : Array FloatArray) (rs : List Nat) :
    e.rows d f x rs =
      LMProof.Moe.expertRows d f (e.gate.floats (f * d)) (e.up.floats (f * d)) (e.down.floats (d * f)) x rs := rfl

end LMProofExperts
