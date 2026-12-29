import LMProofKv

/-!
`lake exe lmproof-kv-replay TRACE [option=value …]`: how long decoding stands still
for the disk.

A trace has the blocks that each layer picked for each token of a real run
(`lmproof-kv-check --smol PICKER TOKENS BLOCK TRACE` writes one). The replay makes the
store calls of that run, in the same order and with records of the same size, but
with random numbers in them and a wait of `compute` microseconds per layer in place
of the model's arithmetic. So the same picks can be timed for a model of any speed,
with and without a pool and reading ahead.

| Option | Meaning | Default |
|---|---|---|
| `from`, `count` | first token timed, and how many | the last 256 |
| `compute` | microseconds per layer | 500 |
| `inflight` | blocks that may be read ahead; 0 reads one at a time | 0 |
| `ahead` | layers ahead to hint, from the last token's picks | 0 |
| `cap`, `keep` | blocks in the pool; `lru`, `lfu` or `fifo` | 0, `lru` |
| `all` | 1 loads every stored block, whatever the trace says | 0 |
| `cached` | 1 lets the system keep the file in memory | 0 |

The number of threads that read is Lean's (`LEAN_NUM_THREADS`, by default one per core).
-/

open LMProofKv

/-- Wait without giving up the core; sleeping is only exact to a millisecond or so. -/
def spin (ns : Nat) : IO Unit := do
  let stop := (← IO.monoNanosNow) + ns
  while (← IO.monoNanosNow) < stop do pure ()

/-- `n` floats that do not compress. -/
def noise (n : Nat) (seed : UInt64) : FloatArray := Id.run do
  let mut x := seed ||| 1
  let mut out := FloatArray.emptyWithCapacity n
  for _ in [0:n] do
    x := x ^^^ (x <<< 13); x := x ^^^ (x >>> 7); x := x ^^^ (x <<< 17)
    out := out.push (x >>> 11).toFloat
  return out

/-- Bytes that the drive has given this process (Linux; 0 elsewhere). -/
def driveBytes : IO Nat := do
  try
    let s ← IO.FS.readFile "/proc/self/io"
    return ((s.splitOn "\nread_bytes: ")[1]?.bind fun r => ((r.splitOn "\n")[0]?).bind (·.toNat?)).getD 0
  catch _ => return 0

/-- Two decimals. -/
def dec (x : Float) : String :=
  let n := (x * 100 + 0.5).floor.toUInt64.toNat
  s!"{n / 100}.{if n % 100 < 10 then "0" else ""}{n % 100}"

def main (args : List String) : IO UInt32 := do
  let path :: opts := args | throw (IO.userError "usage: lmproof-kv-replay TRACE [option=value …]")
  let opt (k : String) : Option String := opts.findSome? fun o => match o.splitOn "=" with
    | [a, v] => if a == k then some v else none
    | _ => none
  let num (k : String) (d : Nat) : Nat := (opt k >>= String.toNat?).getD d
  let head :: lines := ((← IO.FS.readFile path).splitOn "\n").filter (· != "") | throw (IO.userError "empty trace")
  let [layers, width, chunk, block] := (head.splitOn " ").filterMap String.toNat? | throw (IO.userError "bad trace")
  let picks : Array (Array (List Nat)) := (lines.map fun l =>
    ((l.splitOn ";").map fun p => (p.splitOn " ").filterMap String.toNat?).toArray).toArray
  let picks := if num "all" 0 == 0 then picks else
    (Array.range picks.size).map fun t => Array.replicate layers (List.range (t / chunk * ((chunk + block - 1) / block)))
  let count := num "count" 256
  let start := num "from" (picks.size - count)
  let (compute, inflight, ahead, cap) := (num "compute" 500 * 1000, num "inflight" 0, num "ahead" 0, num "cap" 0)
  let keep : Keep := match opt "keep" with
    | some "lfu" => Keep.lfu
    | some "fifo" => Keep.fifo
    | _ => Keep.lru
  let y : Disk.Layout := { model := 1, width, chunk, block, streams := layers }
  IO.FS.createDirAll ".lake/kv"
  let h ← Disk.create ".lake/kv/replay.kv" y (num "cached" 0 == 0) inflight
  let S := pooled cap keep Disk.store
  let mut P : Pool FloatArray Disk.Handle := { inner := h }
  -- The rows do not matter, only that no two records are equal.
  let (K, V) := (noise (block * width) 3, noise (block * width) 5)
  let file (P : Pool FloatArray Disk.Handle) (t : Nat) : IO (Pool FloatArray Disk.Handle) := do
    if (t + 1) % chunk != 0 then return P
    let mut P := P
    for s in [0:layers] do
      for j in [0:(chunk + block - 1) / block] do
        let b : Block FloatArray := {
          start := t + 1 - chunk + j * block, rows := min block (chunk - j * block)
          tag := (t * layers + s).toUInt64, keys := K, values := V }
        P := (← (S.append s b).run P).2
    return (← S.commit.run P).2
  -- The chunks before the part that is timed, and 32 tokens to fill the pool.
  let warm := start - 32
  for t in [0:warm] do P ← file P t
  let mut last : Array (List Nat) := picks[warm - 1]!
  let mut before := P
  let mut hints ← P.inner.counts
  let mut t0 := 0
  let mut bytes := 0
  let mut same := 0
  let mut asked := 0
  for t in [warm:start + count] do
    if t == start then
      before := P; hints ← P.inner.counts; t0 ← IO.monoNanosNow; bytes ← driveBytes; same := 0; asked := 0
    for i in [0:layers] do
      let mine := picks[t]![i]!
      let next := (i + ahead) % layers
      P := (← (S.hint next (if ahead = 0 then [] else last[next]!)).run P).2
      P := (← (S.hint i mine).run P).2
      let (_, P') ← (mine.mapM (S.read i)).run P
      P := P'
      same := same + (mine.filter (last[i]!.contains ·)).length
      asked := asked + mine.length
      last := last.set! i mine
      spin compute
    P ← file P t
  let total := (← IO.monoNanosNow) - t0
  let fromDrive := (← driveBytes) - bytes
  let (a, b) := (before.inner.stats, P.inner.stats)
  let hinted ← P.inner.counts
  let per (n : Nat) : String := dec (n.toFloat / count.toFloat)
  let ms (n : Nat) : String := dec (n.toFloat / count.toFloat / 1e6)
  let pct (n d : Nat) : String := dec (100 * n.toFloat / (max d 1).toFloat)
  let own := layers * compute * count
  IO.println s!"compute {ms own} ms/token, inflight {inflight}, ahead {ahead}, pool {cap}: {ms total} ms/token (+{pct (total - own) own}%); reading {ms (b.readNs - a.readNs)}, hinting {ms (b.hintNs - a.hintNs)}, writing {ms (b.writeNs - a.writeNs)}"
  IO.println s!"  blocks/token {per asked}, picked last time too {pct same asked}%, from the pool {pct (P.hits - before.hits) asked}%, from the disk {per (b.reads - a.reads)} (ready {pct (hinted.ready - hints.ready) (b.reads - a.reads)}%, waited for {pct (hinted.waited - hints.waited) (b.reads - a.reads)}%, taken over {pct (hinted.taken - hints.taken) (b.reads - a.reads)}%), read ahead for nothing {per (hinted.dropped - hints.dropped)}; drive {dec (fromDrive.toFloat / count.toFloat / 1e6)} MB/token; pool {P.size} blocks of {y.record / 1000} kB"
  return 0
