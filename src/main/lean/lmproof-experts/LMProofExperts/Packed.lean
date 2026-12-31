import LMProof.Safetensors
import LMProof.Quant
import LMProof.Moe
import LMProofKv.Batch

/-!
# Matrices as the file has them

A weight in OLMoE's files takes 2 bytes, or half a byte in a copy with 4-bit weights, and as a
`Float` 8. So the matrices stay in memory as the bytes that were read, and each product widens
what it needs as it goes. A 4-bit weight is `scale · code + bias` (`LMProof.Quant`), with one
scale and one bias for a group of neighbours. Those have at most 24 significant bits, so in float64 the
widened weight is what the file says, but for a rounding in the last bit at most.

`matPacked` and `embedPacked` *are* lmproof's `matNT` and `embedRows` on the widened matrix;
that is what the proofs see. Compiled code calls `c/experts_math.c`, which does the same
operations in the same order. That the two agree to the bit is tested, not proved. Core Lean
only.
-/

namespace LMProofExperts

open LMProof.Model

/-- How a number is stored. -/
inductive Kind where
  | f64 | f32 | bf16 | f16
  deriving BEq, Repr, Inhabited, DecidableEq

def Kind.dtype : Kind → LMProof.Safetensors.DType
  | .f64 => .f64 | .f32 => .f32 | .bf16 => .bf16 | .f16 => .f16

def Kind.of? : LMProof.Safetensors.DType → Option Kind
  | .f64 => some .f64 | .f32 => some .f32 | .bf16 => some .bf16 | .f16 => some .f16 | _ => none

/-- Numbers, from byte `off` of some bytes that were read. -/
structure Numbers where
  bytes : ByteArray
  off : Nat := 0
  kind : Kind
  deriving Inhabited

def Numbers.get (P : Numbers) (j : Nat) : Float :=
  LMProof.Safetensors.decodeValue P.bytes (P.off + j * P.kind.dtype.bytes) P.kind.dtype

/-- Numbers of `bits` bits (2, 4 or 8), a scale and a bias for each `size` of them. -/
structure Groups where
  bytes : ByteArray
  off : Nat := 0
  bits : Nat
  size : Nat
  scale : Numbers
  bias : Numbers
  deriving Inhabited

def Groups.get (P : Groups) (j : Nat) : Float :=
  P.scale.get (j / P.size) * Float.ofNat (LMProof.Quant.codeAt P.bytes P.off P.bits j) + P.bias.get (j / P.size)

/-- A matrix. The rows of a grouped one start with a new group. -/
inductive Packed where
  | plain (P : Numbers)
  | grouped (P : Groups)
  deriving Inhabited

/-! Compiled code takes the fields apart, so that C need not know Lean's structures. -/

@[extern "lmproof_experts_widen"]
def widen (kind : Kind) (bytes : @& ByteArray) (off n : @& Nat) : FloatArray :=
  ProofFormer.Buffer.ofFn (A := FloatArray) n (Numbers.get ⟨bytes, off, kind⟩)

@[extern "lmproof_experts_widen_groups"]
def widenGroups (bits size : @& Nat) (bytes : @& ByteArray) (off : @& Nat) (sk : Kind) (sb : @& ByteArray) (so : @& Nat)
    (bk : Kind) (bb : @& ByteArray) (bo : @& Nat) (n : @& Nat) : FloatArray :=
  ProofFormer.Buffer.ofFn (A := FloatArray) n (Groups.get ⟨bytes, off, bits, size, ⟨sb, so, sk⟩, ⟨bb, bo, bk⟩⟩)

/-- Its first `n` numbers. -/
def Packed.floats (P : Packed) (n : Nat) : FloatArray :=
  match P with
  | .plain P => widen P.kind P.bytes P.off n
  | .grouped P => widenGroups P.bits P.size P.bytes P.off P.scale.kind P.scale.bytes P.scale.off P.bias.kind P.bias.bytes P.bias.off n

@[extern "lmproof_experts_matnt"]
def matBytes (n o i : @& Nat) (x : @& FloatArray) (kind : Kind) (bytes : @& ByteArray) (off : @& Nat) : FloatArray :=
  matNT n o i x (widen kind bytes off (o * i))

@[extern "lmproof_experts_matnt_groups"]
def matGroups (n o i : @& Nat) (x : @& FloatArray) (bits size : @& Nat) (bytes : @& ByteArray) (off : @& Nat) (sk : Kind)
    (sb : @& ByteArray) (so : @& Nat) (bk : Kind) (bb : @& ByteArray) (bo : @& Nat) : FloatArray :=
  matNT n o i x (widenGroups bits size bytes off sk sb so bk bb bo (o * i))

/-- `matNT` with a packed matrix of `o` rows and `i` columns. -/
def matPacked (n o i : Nat) (x : FloatArray) (P : Packed) : FloatArray :=
  match P with
  | .plain P => matBytes n o i x P.kind P.bytes P.off
  | .grouped P => matGroups n o i x P.bits P.size P.bytes P.off P.scale.kind P.scale.bytes P.scale.off P.bias.kind P.bias.bytes P.bias.off

theorem matPacked_eq (n o i : Nat) (x : FloatArray) (P : Packed) :
    matPacked n o i x P = matNT n o i x (P.floats (o * i)) := by cases P <;> rfl

@[extern "lmproof_experts_embed"]
def embedBytes (vocab d : @& Nat) (ids : @& Array Nat) (kind : Kind) (bytes : @& ByteArray) (off : @& Nat) : FloatArray :=
  embedRows d ids (widen kind bytes off (vocab * d))

@[extern "lmproof_experts_embed_groups"]
def embedGroups (vocab d : @& Nat) (ids : @& Array Nat) (bits size : @& Nat) (bytes : @& ByteArray) (off : @& Nat) (sk : Kind)
    (sb : @& ByteArray) (so : @& Nat) (bk : Kind) (bb : @& ByteArray) (bo : @& Nat) : FloatArray :=
  embedRows d ids (widenGroups bits size bytes off sk sb so bk bb bo (vocab * d))

/-- `embedRows` with a packed table of `vocab` rows. -/
def embedPacked (vocab d : Nat) (ids : Array Nat) (P : Packed) : FloatArray :=
  match P with
  | .plain P => embedBytes vocab d ids P.kind P.bytes P.off
  | .grouped P => embedGroups vocab d ids P.bits P.size P.bytes P.off P.scale.kind P.scale.bytes P.scale.off P.bias.kind P.bias.bytes P.bias.off

theorem embedPacked_eq (vocab d : Nat) (ids : Array Nat) (P : Packed) :
    embedPacked vocab d ids P = embedRows d ids (P.floats (vocab * d)) := by cases P <;> rfl

/-! ## Making 4-bit weights -/

/-- What `encodeValue` can write of what a scale is stored as. -/
def Kind.scale : Kind → Kind
  | .f64 | .f32 => .f32 | .bf16 | .f16 => .bf16

/-- `n` numbers in groups of `size`, as bytes: all codes, then all scales, then all biases. The
arithmetic is in float32, as MLX's is. -/
def makeGroups (bits size : Nat) (kind : Kind) (bytes : ByteArray) (off n : Nat) : ByteArray :=
  let top := 2 ^ bits - 1
  let w := fun j => ((Numbers.mk bytes off kind).get j).toFloat32
  let fits := (Array.range (n / size)).map fun g =>
    let ws := (List.range size).map fun t => w (g * size + t)
    LMProof.Quant.fit (1e-7 : Float32) top (ws.foldl (fun m x => if x < m then x else m) (w (g * size)))
      (ws.foldl (fun m x => if m < x then x else m) (w (g * size)))
  let codes := LMProof.Quant.pack bits (fun j => LMProof.Quant.code top (fits[j / size]!) (w j)) n
  let put := fun (out : ByteArray) (x : Float32) => LMProof.Safetensors.encodeValue out kind.scale.dtype x.toFloat
  fits.foldl (fun out f => put out f.2) (fits.foldl (fun out f => put out f.1) codes)

@[extern "lmproof_experts_quantize", inherit_doc makeGroups]
def quantize (bits size : @& Nat) (kind : Kind) (bytes : @& ByteArray) (off n : @& Nat) : ByteArray :=
  makeGroups bits size kind bytes off n

/-- What `quantize` returned, as a matrix. -/
def groupsOf (bits size : Nat) (kind : Kind) (bytes : ByteArray) (n : Nat) : Packed :=
  let codes := n * bits / 8
  .grouped { bytes, bits, size, scale := ⟨bytes, codes, kind.scale⟩
             bias := ⟨bytes, codes + n / size * kind.scale.dtype.bytes, kind.scale⟩ }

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
      LMProof.Moe.expertRows d f (e.gate.floats (f * d)) (e.up.floats (f * d)) (e.down.floats (d * f)) x rs := by
  simp only [Expert.rows, matPacked_eq]; rfl

end LMProofExperts
