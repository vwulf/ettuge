import LMProofKv.Decode
import LMProof.Safetensors
import Ele.Ahead
import Ele.RandomAccess

/-!
# The store on disk

One file: a header, then records of one fixed size, so record `n` is at a known
offset and reading a block is a single positional read (`Ele.RandomAccess`). Nothing is
rewritten. When a chunk fills, its records are written and then synced.

```
header:  magic, model fingerprint, key width, value width, rows per chunk, rows per block, streams, checksum
record:  stream, start, rows, tag, keys (block × width f64), values (block × value width), checksum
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

**Reading ahead** is Ele's (`Ele.Ahead`). A hint starts a task for each block it names,
which reads the record, checks it and decodes it, and a later `read` takes its result.
At most `inflight` results are kept. With `inflight = 0` hints do nothing and every read
is done where it is asked for. Records are never rewritten, so a task that started
early reads the same block as a read that starts late.

The checksum and the conversion of numbers are written in Lean here and run as C
(`c/kv_record.c`); `lmproof-kv-check` compares the two.
-/

namespace LMProofKv.Disk

open LMProof.Model
open Ele.RandomAccess (File)

/-! ## Records -/

/-- What fixes a file's layout, and which model it belongs to. -/
structure Layout where
  model : UInt64
  /-- Numbers in a key row, and in a value row (0 where the keys say it all, as in MLA). -/
  width : Nat
  vwidth : Nat := width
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
def checksumSpec (bs : ByteArray) (start stop : Nat) : UInt64 := Id.run do
  let mut h := tagSeed
  for i in [0:(stop - start) / 8] do
    h := (h ^^^ wordAt bs (start + 8 * i)) * 0x100000001b3
  return h

@[extern "lmproof_kv_checksum"]
def checksum (bs : @& ByteArray) (start stop : @& Nat) : UInt64 := checksumSpec bs start stop

def pushWord (out : ByteArray) (x : UInt64) : ByteArray := LMProof.Safetensors.pushLE out x 8

/-- The words, then their checksum. -/
def withSum (body : ByteArray) : ByteArray := pushWord body (checksum body 0 body.size)

def sealed (bs : ByteArray) : Bool := bs.size ≥ 8 && checksum bs 0 (bs.size - 8) == wordAt bs (bs.size - 8)

def magic : UInt64 := 0x32304b56504d4c -- "LMPVK02"

def Layout.header (y : Layout) : ByteArray :=
  withSum ([magic, y.model, y.width.toUInt64, y.vwidth.toUInt64, y.chunk.toUInt64, y.block.toUInt64, y.streams.toUInt64].foldl pushWord .empty)

def headerBytes : Nat := 64
/-- Bytes in a record. -/
def Layout.record (y : Layout) : Nat := 8 * (4 + y.block * (y.width + y.vwidth) + 1)
def Layout.offset (y : Layout) (n : Nat) : Nat := headerBytes + n * y.record

/-- The first `n` floats of `X`, zeros after its end. -/
def pushFloatsSpec (out : ByteArray) (X : FloatArray) (n : Nat) : ByteArray := Id.run do
  let mut out := out
  for i in [0:n] do out := pushWord out (if h : i < X.size then X[i].toBits else 0)
  return out

@[extern "lmproof_kv_push_floats"]
def pushFloats (out : ByteArray) (X : @& FloatArray) (n : @& Nat) : ByteArray := pushFloatsSpec out X n

def encode (y : Layout) (stream : Nat) (b : Block FloatArray) : ByteArray :=
  let out := [stream.toUInt64, b.start.toUInt64, b.rows.toUInt64, b.tag].foldl pushWord (.emptyWithCapacity y.record)
  withSum (pushFloats (pushFloats out b.keys (y.block * y.width)) b.values (y.block * y.vwidth))

def readFloatsSpec (bs : ByteArray) (off n : Nat) : FloatArray := Id.run do
  let mut out := FloatArray.emptyWithCapacity n
  for i in [0:n] do out := out.push (Float.ofBits (wordAt bs (off + 8 * i)))
  return out

@[extern "lmproof_kv_read_floats"]
def readFloats (bs : @& ByteArray) (off n : @& Nat) : FloatArray := readFloatsSpec bs off n

/-- A record's stream and block, if it is whole and undamaged. -/
def decode (y : Layout) (bs : ByteArray) : Option (Nat × Block FloatArray) := do
  guard (bs.size == y.record && sealed bs)
  let rows := (wordAt bs 16).toNat
  guard (rows ≤ y.block)
  return ((wordAt bs 0).toNat,
    { start := (wordAt bs 8).toNat, rows, tag := wordAt bs 24,
      keys := readFloats bs 32 (rows * y.width),
      values := readFloats bs (32 + 8 * y.block * y.width) (rows * y.vwidth) })

/-! ## The store -/

def bad (msg : String) : IO.Error := .userError s!"kv store: {msg}"

/-- Read record `n`, which should be a block of stream `s`. -/
def fetch (file : File) (y : Layout) (s n : Nat) : IO (Block FloatArray) := do
  let bs ← file.pread (y.offset n) y.record
  let some (s', b) := decode y bs | throw (bad s!"record {n} is damaged")
  if s' != s then throw (bad s!"record {n} is of stream {s'}, not {s}")
  return b

/-- What a store has done since it was opened. Times are in nanoseconds, and are those
of the thread that decodes. What became of the hints is in `Handle.counts`. -/
structure Stats where
  /-- Records asked for by `read`. -/
  reads : Nat := 0
  /-- Time spent in `read`: how long decoding stood still for its blocks. -/
  readNs : Nat := 0
  /-- Time spent in `hint`. -/
  hintNs : Nat := 0
  /-- Time spent in `append` and `commit`. -/
  writeNs : Nat := 0

/-- An open store: its file, and which record each stream's blocks are in. -/
structure Handle where
  file : File
  layout : Layout
  table : Array (Array Nat)
  count : Nat := 0
  /-- Blocks, by stream and record, and those that are being read ahead. -/
  blocks : Ele.Ahead (Nat × Nat) (Block FloatArray)
  stats : Stats := {}

/-- A store with no blocks yet, in an open file. -/
def Handle.new (file : File) (y : Layout) (inflight : Nat) : BaseIO Handle :=
  return { file, layout := y, table := Array.replicate y.streams #[],
           blocks := ← Ele.Ahead.new inflight fun (s, n) => fetch file y s n }

/-- What became of the hints. -/
def Handle.counts (h : Handle) : BaseIO Ele.Ahead.Counts := h.blocks.counts

def Handle.record (h : Handle) (s i : Nat) : Option Nat := h.table[s]? >>= (·[i]?)

def store : Store FloatArray Handle IO where
  append s b := do
    let t0 ← IO.monoNanosNow
    let h ← get
    h.file.pwrite (h.layout.offset h.count) (encode h.layout s b)
    let ns := (← IO.monoNanosNow) - t0
    set { h with
      table := h.table.modify s (·.push h.count), count := h.count + 1
      stats := { h.stats with writeNs := h.stats.writeNs + ns } }
  read s i := do
    let t0 ← IO.monoNanosNow
    let h ← get
    let some n := h.record s i | throw (bad s!"stream {s} has no block {i}")
    let b ← h.blocks.get (s, n)
    let ns := (← IO.monoNanosNow) - t0
    set { h with stats := { h.stats with reads := h.stats.reads + 1, readNs := h.stats.readNs + ns } }
    return b
  hint s is := do
    let h ← get
    if h.blocks.cap = 0 then return
    let t0 ← IO.monoNanosNow
    h.blocks.hint (is.filterMap fun i => (h.record s i).map (s, ·))
    let ns := (← IO.monoNanosNow) - t0
    set { h with stats := { h.stats with hintNs := h.stats.hintNs + ns } }
  commit := do
    let t0 ← IO.monoNanosNow
    (← get).file.sync
    let ns := (← IO.monoNanosNow) - t0
    modify fun h => { h with stats := { h.stats with writeNs := h.stats.writeNs + ns } }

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

/-- An empty store at `path`, replacing any file there. `inflight` is how many blocks
may be read ahead. -/
def create (path : System.FilePath) (y : Layout) (uncached := false) (inflight := 0) : IO Handle := do
  let file ← File.open path .create uncached
  file.pwrite 0 y.header
  file.sync
  Handle.new file y inflight

/-- Open the store at `path`, of layout `y` and for a model of `layers` layers, for the
prompt `ids`: the store cut back to the longest usable prefix, and the state after it.
Feed `ids` from `State.len` on. -/
def resumeAs (path : System.FilePath) (y : Layout) (layers : Nat) (p : Policy) (ids : Array Nat) (uncached := false)
    (inflight := 0) : IO (Handle × State) := do
  let file ← File.open path .update uncached
  if (← file.pread 0 headerBytes).data != y.header.data then
    throw (bad "the file is not a store for this model and policy")
  let mut h ← Handle.new file y inflight
  let mut st := State.start layers p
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
          match decode y (← file.pread (y.offset n) y.record) with
          | some (s', b) =>
            if s' == s && b.start == st.len + j * p.block && b.rows == min p.block (p.chunk - j * p.block) && b.tag == tag then
              index := index.modify s (·.push (entryOf p.extra y.width b))
              table := table.modify s (·.push n)
              n := n + 1
            else going := false
          | none => going := false
    if going then
      h := { h with table, count := n }
      st := { st with index, len := st.len + p.chunk, tag }
  file.truncate (y.offset h.count)
  return (h, st)

/-- `resumeAs` for lmproof's decoder. -/
def resume (path : System.FilePath) (c : Config) (p : Policy) (ps : Params) (ids : Array Nat) (uncached := false)
    (inflight := 0) : IO (Handle × State) :=
  resumeAs path (layoutOf c p ps) c.nLayers p ids uncached inflight

end LMProofKv.Disk
