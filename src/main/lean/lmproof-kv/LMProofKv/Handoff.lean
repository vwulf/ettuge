import LMProofKv.Batch
import LMProofKv.Disk

/-!
# Handing a cache to another process

A prompt can be read in one process and continued in another, if its keys and values go
along. `encode` cuts rows `start … start + rows - 1` of every layer out of a cache as
bytes, and `join` puts them after the rows that the receiving cache has. Numbers travel as
their 64 bits, so the text goes on as if it had never moved (`lmproof-kv-check` tests it).
Core Lean only.
-/

namespace LMProofKv.Handoff

open LMProof.Model LMProofKv.Batch

/-- Rows `start` to `start + n` of width `w` from a panel array, as an ordinary array. -/
@[extern "lmproof_kv_rows"]
def rowsOf (w start n : @& Nat) (P : @& FloatArray) : FloatArray :=
  ProofFormer.Buffer.ofFn (A := FloatArray) (n * w) fun k => P[slot w (start + k / w) (k % w)]!

/-- Bytes for each token: keys and values, in every layer. -/
def rowBytes (c : Config) : Nat := 2 * c.nLayers * c.kvDim * 8

/-- Layer by layer, the keys and then the values of these rows. -/
def encode (c : Config) (s : Cache) (start rows : Nat) : ByteArray := Id.run do
  let n := rows * c.kvDim
  let mut out := ByteArray.emptyWithCapacity (rows * rowBytes c)
  for i in [0:c.nLayers] do
    out := Disk.pushFloats out (rowsOf c.kvDim start rows s.keys[i]!) n
    out := Disk.pushFloats out (Batch.cut s.values[i]! (start * c.kvDim) ((start + rows) * c.kvDim)) n
  return out

/-- The cache with `rows` more rows, which `bytes` has as `encode` wrote them. -/
def join (c : Config) (s : Cache) (rows : Nat) (bytes : ByteArray) : Cache := Id.run do
  let n := rows * c.kvDim
  let mut s := s
  for i in [0:c.nLayers] do
    let k := Disk.readFloats bytes (2 * i * n * 8) n
    let v := Disk.readFloats bytes ((2 * i + 1) * n * 8) n
    let len := s.len
    s := { s with keys := s.keys.modify i (packRows c.kvDim len rows · k), values := s.values.modify i (Fast.appendRow · v) }
  return { s with len := s.len + rows }

end LMProofKv.Handoff
