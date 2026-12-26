import LMProofKv.Decode
import LMProof.Safetensors

/-!
# The store on disk

One file: a header, then records of one fixed size, so record `n` is at a known
offset and reading a block is a single positional read (`c/kv_file.c`). Nothing is
rewritten. When a chunk fills, its records are written and then synced.

```
header:  magic, model fingerprint, key width, rows per chunk, rows per block, streams, checksum
record:  stream, start, rows, tag, keys (block × width f64), values (the same), checksum
```

All numbers are little-endian 64-bit words. A block shorter than `Policy.block` is
padded with zeros. The checksum is FNV-1a over the words; each step is a bijection
in the word and in the state so far, so changing any one word changes it. It
guards against damage, not against an adversary.

**Resuming.** `resume` reads the records from the start and keeps the longest run of
whole chunks whose checksums hold, whose place in the sequence is the expected one
and whose `tag` matches the prompt. It cuts the file there and rebuilds the index.
The open chunk is never on disk, so those tokens are fed again. At least the
prompt's last token is, since its logits are wanted. The chunks of the file past
the common prefix are dropped, so a file serves one conversation at a time.

A read that finds a bad checksum fails; it never returns the damaged rows.
-/

namespace LMProofKv.Disk

open LMProof.Model

/-! ## Files with positional access -/

opaque FilePointed : NonemptyType
/-- An open file; closed when nothing refers to it. -/
def File : Type := FilePointed.type
instance : Nonempty File := FilePointed.property

@[extern "lmproof_kv_open"] opaque File.openRaw (path : @& String) (fresh uncached : Bool) : IO File
@[extern "lmproof_kv_pread"] opaque File.pread (f : @& File) (off : UInt64) (len : USize) : IO ByteArray
@[extern "lmproof_kv_pwrite"] opaque File.pwrite (f : @& File) (off : UInt64) (bytes : @& ByteArray) : IO Unit
@[extern "lmproof_kv_sync"] opaque File.sync (f : @& File) : IO Unit
@[extern "lmproof_kv_truncate"] opaque File.truncate (f : @& File) (len : UInt64) : IO Unit
@[extern "lmproof_kv_size"] opaque File.size (f : @& File) : IO UInt64

/-! ## Records -/

/-- What fixes a file's layout, and which model it belongs to. -/
structure Layout where
  model : UInt64
  width : Nat
  chunk : Nat
  block : Nat
  streams : Nat
  deriving BEq, Repr

/-- The word at a byte offset. -/
def wordAt (bs : ByteArray) (o : Nat) : UInt64 :=
  (bs.get! o).toUInt64 ||| (bs.get! (o + 1)).toUInt64 <<< 8 ||| (bs.get! (o + 2)).toUInt64 <<< 16 |||
  (bs.get! (o + 3)).toUInt64 <<< 24 ||| (bs.get! (o + 4)).toUInt64 <<< 32 ||| (bs.get! (o + 5)).toUInt64 <<< 40 |||
  (bs.get! (o + 6)).toUInt64 <<< 48 ||| (bs.get! (o + 7)).toUInt64 <<< 56

/-- FNV-1a over the 64-bit words of the bytes `[start, stop)`. -/
def checksum (bs : ByteArray) (start stop : Nat) : UInt64 := Id.run do
  let mut h := tagSeed
  for i in [0:(stop - start) / 8] do
    h := (h ^^^ wordAt bs (start + 8 * i)) * 0x100000001b3
  return h

def pushWord (out : ByteArray) (x : UInt64) : ByteArray := LMProof.Safetensors.pushLE out x 8

/-- The words, then their checksum. -/
def withSum (body : ByteArray) : ByteArray := pushWord body (checksum body 0 body.size)

def sealed (bs : ByteArray) : Bool := bs.size ≥ 8 && checksum bs 0 (bs.size - 8) == wordAt bs (bs.size - 8)

def magic : UInt64 := 0x31304b56504d4c -- "LMPVK01"

def Layout.header (y : Layout) : ByteArray :=
  withSum ([magic, y.model, y.width.toUInt64, y.chunk.toUInt64, y.block.toUInt64, y.streams.toUInt64].foldl pushWord .empty)

def headerBytes : Nat := 56
/-- Bytes in a record. -/
def Layout.record (y : Layout) : Nat := 8 * (4 + 2 * y.block * y.width + 1)
def Layout.offset (y : Layout) (n : Nat) : UInt64 := (headerBytes + n * y.record).toUInt64

def pushFloats (out : ByteArray) (X : FloatArray) (n : Nat) : ByteArray := Id.run do
  let mut out := out
  for i in [0:n] do out := pushWord out (if h : i < X.size then X[i].toBits else 0)
  return out

def encode (y : Layout) (stream : Nat) (b : Block FloatArray) : ByteArray :=
  let out := [stream.toUInt64, b.start.toUInt64, b.rows.toUInt64, b.tag].foldl pushWord (.emptyWithCapacity y.record)
  withSum (pushFloats (pushFloats out b.keys (y.block * y.width)) b.values (y.block * y.width))

def readFloats (bs : ByteArray) (off n : Nat) : FloatArray := Id.run do
  let mut out := FloatArray.emptyWithCapacity n
  for i in [0:n] do out := out.push (Float.ofBits (wordAt bs (off + 8 * i)))
  return out

/-- A record's stream and block, if it is whole and undamaged. -/
def decode (y : Layout) (bs : ByteArray) : Option (Nat × Block FloatArray) := do
  guard (bs.size == y.record && sealed bs)
  let rows := (wordAt bs 16).toNat
  guard (rows ≤ y.block)
  let n := rows * y.width
  return ((wordAt bs 0).toNat,
    { start := (wordAt bs 8).toNat, rows, tag := wordAt bs 24,
      keys := readFloats bs 32 n, values := readFloats bs (32 + 8 * y.block * y.width) n })

/-! ## The store -/

/-- An open store: its file, and which record each stream's blocks are in. -/
structure Handle where
  file : File
  layout : Layout
  table : Array (Array Nat)
  count : Nat := 0
  /-- Records read since opening. -/
  reads : Nat := 0

def bad (msg : String) : IO.Error := .userError s!"kv store: {msg}"

def store : Store FloatArray Handle IO where
  append s b := do
    let h ← get
    h.file.pwrite (h.layout.offset h.count) (encode h.layout s b)
    set { h with table := h.table.modify s (·.push h.count), count := h.count + 1 }
  read s i := do
    let h ← get
    let some n := h.table[s]? >>= (·[i]?) | throw (bad s!"stream {s} has no block {i}")
    let bs ← h.file.pread (h.layout.offset n) h.layout.record.toUSize
    let some (s', b) := decode h.layout bs | throw (bad s!"record {n} is damaged")
    if s' != s then throw (bad s!"record {n} is of stream {s'}, not {s}")
    set { h with reads := h.reads + 1 }
    return b
  commit := do (← get).file.sync

/-- A fingerprint of a model: its shape and every weight. -/
def fingerprint (c : Config) (ps : Params) : UInt64 := Id.run do
  let mut h := [c.vocab, c.dModel, c.nLayers, c.nHeads, c.nKv, c.headDim, c.ffn].foldl tagNext tagSeed
  h := (h ^^^ c.ropeTheta.toBits) * 0x100000001b3
  h := (h ^^^ c.eps.toBits) * 0x100000001b3
  for a in ps do
    for i in [0:a.size] do h := (h ^^^ a[i]!.toBits) * 0x100000001b3
  return h

/-- The layout of `p`'s store for a model. The fingerprint covers which layer writes
each stream; which layer reads it may change between runs. -/
def layoutOf (c : Config) (p : Policy) (ps : Params) : Layout where
  model := (List.range p.streams).foldl (fun h s => tagNext h (p.source s)) (fingerprint c ps)
  width := c.kvDim
  chunk := p.chunk
  block := p.block
  streams := p.streams

/-- An empty store at `path`, replacing any file there. -/
def create (path : System.FilePath) (y : Layout) (uncached := false) : IO Handle := do
  let file ← File.openRaw path.toString true uncached
  file.pwrite 0 y.header
  file.sync
  return { file, layout := y, table := Array.replicate y.streams #[] }

/-- Open the store at `path` for the prompt `ids`: the store cut back to the longest
usable prefix, and the state after it. Feed `ids` from `State.len` on. -/
def resume (path : System.FilePath) (c : Config) (p : Policy) (ps : Params) (ids : Array Nat) (uncached := false) :
    IO (Handle × State) := do
  let y := layoutOf c p ps
  let file ← File.openRaw path.toString false uncached
  if (← file.pread 0 headerBytes.toUSize).data != y.header.data then
    throw (bad "the file is not a store for this model and policy")
  let mut h : Handle := { file, layout := y, table := Array.replicate y.streams #[] }
  let mut st := State.empty c p
  let mut going := true
  while going && st.len + p.chunk < ids.size do
    let tag := (List.range p.chunk).foldl (fun t j => tagNext t ids[st.len + j]!) st.tag
    -- One whole chunk, or nothing of it.
    let mut index := st.index
    let mut table := h.table
    let mut n := h.count
    for s in [0:p.streams] do
      for j in [0:p.cuts] do
        if going then
          match decode y (← file.pread (y.offset n) y.record.toUSize) with
          | some (s', b) =>
            if s' == s && b.start == st.len + j * p.block && b.rows == min p.block (p.chunk - j * p.block) && b.tag == tag then
              index := index.modify s (·.push (entryOf c.kvDim b))
              table := table.modify s (·.push n)
              n := n + 1
            else going := false
          | none => going := false
    if going then
      h := { h with table, count := n }
      st := { st with index, len := st.len + p.chunk, tag }
  file.truncate (y.offset h.count)
  return (h, st)

end LMProofKv.Disk
