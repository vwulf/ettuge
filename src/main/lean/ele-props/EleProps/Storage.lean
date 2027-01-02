import EleProps.Handlers

/-!
# Files at a position, the cache and working ahead, for real

* `FileWork`: random operations on a file on the disk must answer as
  `RandomAccess.step` says, with and without the system's cache in between.
* `CacheWork`: `Cache` against a list that is searched from end to end.
* `AheadWork`: several threads hint and get at once, and some work fails. Every
  answer must be the work's own, no more may be kept than was allowed, and no
  piece of work may be done twice.
* `DiskWork`: tables of vectors made in pieces and searched on the disk by several
  threads at once, against the same rows in memory. One that was cut short must not open.
  The search that skips rows by the rough copy is checked too, with any number wanted.
* `RecordWork`: files of byte strings, written in pieces and read by number.
* `WordWork`: keyword indexes written a document at a time and searched by several threads,
  against the same documents in memory. One that was cut short must not open.
* `DotWork`: the dot product in C against its definition, on any bytes, and the rough one.
-/

namespace EleProps
open Ele

/-! ## A file -/

inductive FileAct where
  | read (off len : Nat)
  | write (off len seed : Nat)
  | size | sync
  | truncate (len : Nat)
  deriving Repr, Inhabited

structure FileWork where
  uncached : Bool
  acts : List FileAct
  deriving Repr, Inhabited

def FileAct.op : FileAct → RandomAccess.Op
  | .read off len => .read off len
  | .write off len seed => .write off ⟨Array.ofFn (n := len) fun i => (seed + 7 * i.1 + i.1 / 256).toUInt8⟩
  | .size => .size
  | .sync => .sync
  | .truncate n => .truncate n

/-- Whether two answers are the same, and what they are. -/
def sameAnswer : (o : RandomAccess.Op) → RandomAccess.Ret o → RandomAccess.Ret o → Option String
  | .read .., (a : Except RandomAccess.Error ByteArray), (b : Except RandomAccess.Error ByteArray) => match a, b with
    | .ok a, .ok b => if a == b then none else some s!"{a.size} bytes, or others than the {b.size} expected"
    | a, _ => some s!"{reprStr (a.map (·.size))}"
  | .size, (a : Except RandomAccess.Error Nat), (b : Except RandomAccess.Error Nat) =>
    if a == b then none else some s!"{reprStr a}, not {reprStr b}"
  | .write .., (a : Except RandomAccess.Error Unit), (b : Except RandomAccess.Error Unit) | .truncate _, a, b | .sync, a, b =>
    if a == b then none else some s!"{reprStr a}, not {reprStr b}"

def FileWork.gen (fibers acts : Nat) : IO FileWork := do
  -- Around the edges of pages, where reads past the system's cache could go wrong.
  let place : IO Nat := do return 4096 * (← IO.rand 0 3) + (← IO.rand 0 20) - min 10 (← IO.rand 0 20)
  let length : IO Nat := do if (← IO.rand 0 1) = 0 then IO.rand 0 20 else return 4096 * (← IO.rand 0 2) + (← IO.rand 0 9)
  let act : IO FileAct := do
    match ← IO.rand 0 11 with
    | 0 | 1 | 2 | 3 | 4 => return .read (← place) (← length)
    | 5 | 6 | 7 | 8 => return .write (← place) (← length) (← IO.rand 0 255)
    | 9 => pure .size
    | 10 => return .truncate (← place)
    | _ => pure .sync
  return { uncached := (← IO.rand 0 1) = 1, acts := ← (List.range (4 * fibers * acts)).mapM fun _ => act }

abbrev FileHandler := RandomAccess.File → (o : RandomAccess.Op) → IO (RandomAccess.Ret o)

def FileWork.check (w : FileWork) (h : FileHandler := RandomAccess.File.io) : IO Outcome := do
  let base ← IO.FS.createTempDir
  try
    let path := base / "records"
    let file ← RandomAccess.File.open path .create w.uncached
    let mut model := ByteArray.empty
    for a in w.acts do
      let (model', want) := RandomAccess.step model a.op
      if let some why := sameAnswer a.op (← h file a.op) want then return .bad s!"{repr a}: {why}"
      model := model'
    if (← IO.FS.readBinFile path) != model then return .bad "the disk does not hold the model's bytes"
    -- A file that is only read cannot be written, and one that is not there cannot be opened.
    let reader ← RandomAccess.File.open path .read w.uncached
    if (← reader.pread 0 (model.size + 5)) != model || (← reader.pread 0 (2 ^ 70)) != model then return .bad "a second reader sees other bytes"
    if (← RandomAccess.File.io reader (.write 0 ⟨#[1]⟩)) matches .ok _ then return .bad "a file open for reading was written"
    let gone ← try let _ ← RandomAccess.File.open (base / "nothing") .update; pure false
      catch e => pure (e matches .noFileOrDirectory ..)
    if !gone then return .bad "opening a file that is not there did not say so"
    return .good
  finally IO.FS.removeDirAll base

def brokenFiles : List (String × FileHandler) := [
  ("a file whose reads start at whole pages", fun f => fun
    | .read off len => RandomAccess.File.io f (.read (off / 4096 * 4096) len)
    | o => RandomAccess.File.io f o),
  ("a file that ends where the last write did", fun f => fun
    | .write off b => do
      let r ← RandomAccess.File.io f (.write off b)
      f.truncate (off + b.size)
      pure r
    | o => RandomAccess.File.io f o)]

/-! ## The cache -/

inductive CacheAct where
  | use (k : Nat) | put (k v : Nat) | drop (k : Nat)
  deriving Repr, Inhabited

structure CacheWork where
  cap : Nat
  rule : Nat
  acts : List CacheAct
  deriving Repr, Inhabited

def CacheWork.keep (w : CacheWork) : Cache.Keep Nat :=
  match w.rule with
  | 0 => .lru
  | 1 => .lfu
  | 2 => .fifo
  | _ => fun s => s.value

def CacheWork.gen (fibers acts : Nat) : IO CacheWork := do
  let act : IO CacheAct := do
    match ← IO.rand 0 9 with
    | 0 => return .drop (← IO.rand 0 6)
    | 1 => return .put (← IO.rand 0 6) (← IO.rand 0 9)
    | _ => return .use (← IO.rand 0 6)
  return { cap := ← IO.rand 0 5, rule := ← IO.rand 0 3, acts := ← (List.range (4 * fibers * acts)).mapM fun _ => act }

/-- The same cache as a list, each slot with its key, and no other table. -/
structure Plain where
  slots : List (Nat × Cache.Slot Nat) := []
  clock : Nat := 0

def Plain.put (p : Plain) (w : CacheWork) (k v : Nat) : Plain :=
  let rest := p.slots.filter (·.1 != k)
  -- The least worth keeping, and the oldest of those.
  let least := rest.foldl (init := none) fun (m : Option (Nat × Cache.Slot Nat)) s => match m with
    | none => some s
    | some m => if s.2.worth < m.2.worth || s.2.worth == m.2.worth && s.2.loaded < m.2.loaded then some s else some m
  let rest := if rest.length < w.cap then rest else rest.filter fun s => some s.1 != least.map (·.1)
  let e : Cache.Slot Nat := { value := v, loaded := p.clock, used := p.clock, uses := 1 }
  if w.cap = 0 then { p with slots := [] }
  else { slots := (k, { e with worth := w.keep e }) :: rest, clock := p.clock + 1 }

def Plain.use (p : Plain) (w : CacheWork) (k : Nat) : Option Nat × Plain :=
  match p.slots.lookup k with
  | none => (none, p)
  | some e =>
    let e := { e with used := p.clock, uses := e.uses + 1 }
    (some e.value, { slots := (k, { e with worth := w.keep e }) :: p.slots.filter (·.1 != k), clock := p.clock + 1 })

def CacheWork.check (w : CacheWork) : IO Outcome := do
  let mut c : Cache Nat Nat := {}
  let mut p : Plain := {}
  for a in w.acts do
    match a with
    | .use k =>
      let (x, c') := c.find? w.keep k
      let (y, p') := p.use w k
      if x != y then return .bad s!"{repr a}: {repr x}, not {repr y}"
      (c, p) := if x.isSome then (c', p') else (c'.insert w.cap w.keep k (k * k), p'.put w k (k * k))
    | .put k v => (c, p) := (c.insert w.cap w.keep k v, p.put w k v)
    | .drop k => (c, p) := (c.erase k, { p with slots := p.slots.filter (·.1 != k) })
    let left := (c.slots.toList.map fun (k, e) => (k, e.value)).mergeSort fun a b => a.1 ≤ b.1
    let want := (p.slots.map fun (k, e) => (k, e.value)).mergeSort fun a b => a.1 ≤ b.1
    if left != want then return .bad s!"after {repr a} it holds {left}, not {want}"
    if c.order.size != c.slots.size || c.size > w.cap then return .bad s!"after {repr a}: {c.size} slots, {c.order.size} ranks"
  return .good

/-! ## Working ahead -/

/-- Each thread's hints and gets, in order. -/
structure AheadWork where
  cap : Nat
  slow : Nat
  threads : List (List (List Nat × Nat))
  deriving Repr, Inhabited

def AheadWork.gen (fibers acts : Nat) : IO AheadWork := do
  return { cap := ← IO.rand 0 6, slow := ← IO.rand 0 2,
           threads := ← (List.range fibers).mapM fun _ => (List.range (2 * acts)).mapM fun _ => do
             return (← (List.range (← IO.rand 0 3)).mapM fun _ => IO.rand 0 11, ← IO.rand 0 11) }

/-- Keys that divide by 5 fail every second time. -/
def AheadWork.check (w : AheadWork) : IO Outcome := do
  let tries ← IO.mkRef (Array.replicate 12 0)
  let ahead ← Ahead.new w.cap fun k => do
    let n ← tries.modifyGet fun t => (t[k]!, t.modify k (· + 1))
    IO.sleep w.slow.toUInt32
    if k % 5 = 0 && n % 2 = 0 then throw (.userError s!"{k} failed")
    pure (k * k)
  let over ← IO.mkRef false
  let results ← w.threads.mapM fun acts => IO.asTask (prio := .dedicated) do
    let mut why : Option String := none
    for (ks, k) in acts do
      ahead.hint ks
      if (← ahead.size) > w.cap then over.set true
      let r : Except String Nat ← try pure (.ok (← ahead.get k)) catch e => pure (.error (toString e))
      let good := match r with
        | .ok v => v = k * k
        | .error e => k % 5 = 0 && e == s!"{k} failed"
      if !good then why := some s!"get {k} answered {reprStr r}"
    pure why
  for r in results do
    if let some why ← IO.ofExcept (← IO.wait r) then return .bad why
  if ← over.get then return .bad "more is kept than was allowed"
  let c ← ahead.counts
  let asked := (w.threads.map (·.length)).sum
  if c.gets != asked then return .bad s!"{asked} values were asked for, and {c.gets} counted"
  if c.started != c.ready + c.waited + c.taken + c.dropped + (← ahead.size) then return .bad s!"jobs went missing: {repr c}"
  -- A job is done once, by its task or by `get`. `get` goes again only after a failure.
  let failed := ((← tries.get).toList.zipIdx.map fun (n, k) => if k % 5 = 0 then (n + 1) / 2 else 0).sum
  let done := (← tries.get).toList.sum
  if done > c.started + (c.gets - c.ready - c.waited - c.taken) + failed then return .bad s!"{done} pieces of work done: {repr c}"
  return .good

/-! ## Vectors on the disk -/

structure DiskWork where
  dim : Nat
  /-- How many rows are written at a time. -/
  pieces : List Nat
  seed : Nat
  uncached : Bool
  /-- For each thread: how many are wanted, rows in a part, parts ahead. -/
  threads : List (Nat × Nat × Nat)
  deriving Repr, Inhabited

def DiskWork.gen (fibers acts : Nat) : IO DiskWork := do
  -- Now and then rows long enough for a part to go over a page.
  return { dim := ← if (← IO.rand 0 3) = 0 then IO.rand 300 900 else IO.rand 0 5
           pieces := ← (List.range acts).mapM fun _ => do IO.rand 0 (if (← IO.rand 0 4) = 0 then 90 else 9)
           seed := ← IO.rand 0 1000000, uncached := (← IO.rand 0 1) = 1
           threads := ← (List.range fibers).mapM fun _ => return (← IO.rand 0 12, ← IO.rand 1 9, ← IO.rand 0 6) }

/-- `n` rows of small numbers, so that many scores are equal, and a large one at times. -/
def DiskWork.rows (w : DiskWork) (from_ n : Nat) (h : w.dim < 2 ^ 32) : Vectors := Id.run do
  let mut v := Vectors.empty w.dim h
  for i in [from_:from_ + n] do
    let row := (List.range w.dim).map fun j =>
      let x := (w.seed + 7919 * i + 104729 * j + i * j) % 1009
      if x = 0 then (-32768 : Int16) else Int16.ofNat (x % 5) - 2
    v := (v.pushRow row).getD (.empty w.dim h)
  return v

/-- The file that the writer should have made. -/
def tableFile (v : Vectors) : ByteArray :=
  if v.dim = 0 then v.encode else v.encode ++ ((Vectors.Rough.of v).map (·.encode)).getD .empty

abbrev DiskSearch := Vectors.OnDisk → Nat → Vectors → (ahead per : Nat) → IO (List Nearest.Hit)

/-- The search with the copy, however many are wanted. -/
def skipSearch : DiskSearch := fun t k q ahead _ => do
  let some r := t.rough | t.nearest k q 0 ahead
  let some a := Vectors.Rough.ask q 0 | throw (.userError "a question of no length")
  t.nearestBy r a k ahead

def DiskWork.check (w : DiskWork) (search : DiskSearch := fun t k q ahead per => t.nearestOfAll k q 0 ahead per) : IO Outcome := do
  if h : w.dim < 2 ^ 32 then
    let base ← IO.FS.createTempDir
    try
      let path := base / "table"
      let mut out ← Vectors.Writer.new path w.dim h
      for n in w.pieces do out ← out.add (w.rows out.layout.count n h)
      let table ← out.finish w.uncached
      let all := w.rows 0 w.pieces.sum h
      if (← IO.FS.readBinFile path) != tableFile all then return .bad "the file is not the table's"
      let q := w.rows 5000 1 h
      let answers ← w.threads.mapM fun (k, per, ahead) => IO.asTask (prio := .dedicated) do
        return (← search table k q ahead per) == all.nearest k q
      for a in answers do
        if !(← IO.ofExcept (← IO.wait a)) then return .bad "the search on the disk gave another answer"
      if all.bytes.size > 0 then
        let file ← RandomAccess.File.open path .update
        file.truncate ((tableFile all).size - 1)
        if ← try let _ ← Vectors.OnDisk.open path; pure true catch _ => pure false then return .bad "a table with half a copy opened"
        file.truncate (all.encode.size - 1)
        if ← try let _ ← Vectors.OnDisk.open path; pure true catch _ => pure false then return .bad "a table that was cut short opened"
        -- And one that is cut short while it is open.
        if ← try let _ ← table.nearestOfAll 1 q; pure true catch _ => pure false then return .bad "rows that are gone were searched"
      return .good
    finally IO.FS.removeDirAll base
  else return .unknown

def brokenDisk : List (String × DiskSearch) := [
  ("a search on the disk that forgets the last part", fun t k q ahead per =>
    ({ t with layout := { t.layout with count := (t.count - 1) / per * per } } : Vectors.OnDisk).nearestOfAll k q 0 ahead per),
  ("a search on the disk that numbers the rows by part", fun t k q ahead per => do
    return (← t.nearestOfAll k q 0 ahead per).map fun h => { h with id := h.id % per }),
  ("a search that skips rows as if the copy were exact", fun t k q ahead per =>
    -- The copy's errors, four bytes from the third of each row on, are made zero.
    let r := t.rough.map fun r => { r with
      bytes := (List.range r.count).foldl (fun b i => ByteArray.copySlice ⟨#[0, 0, 0, 0]⟩ 0 b (i * Vectors.roughWidth r.dim + 2) 4) r.bytes }
    skipSearch { t with rough := r } k q ahead per)]

/-! ## Records -/

structure RecordWork where
  pieces : List (List (List UInt8))
  uncached : Bool
  deriving Repr, Inhabited

def RecordWork.gen (fibers acts : Nat) : IO RecordWork := do
  let some_ {β : Type} (n : Nat) (x : IO β) : IO (List β) := do (List.range (← IO.rand 0 n)).mapM fun _ => x
  return { pieces := ← some_ fibers (some_ acts (some_ 40 (return (← IO.rand 0 255).toUInt8))), uncached := (← IO.rand 0 1) = 1 }

abbrev ReadRecord := Records → Nat → IO ByteArray

def RecordWork.check (w : RecordWork) (get : ReadRecord := fun r i => r.get i) : IO Outcome := do
  let base ← IO.FS.createTempDir
  try
    let path := base / "records"
    let all : List ByteArray := w.pieces.flatten.map fun r => ⟨r.toArray⟩
    let mut out ← Records.Writer.new path
    for p in w.pieces do
      out ← out.add (p.map fun r => ⟨r.toArray⟩).toArray
      if out.count > 0 then
        if (← out.get (out.count - 1)) != all[out.count - 1]! then return .bad "a record that was just written is another"
    let r ← out.finish w.uncached
    let bytes ← IO.FS.readBinFile path
    if bytes != Records.encode all then return .bad "the file is not the records'"
    if r.count != all.length then return .bad s!"{r.count} records of {all.length}"
    for (a, i) in all.zipIdx do
      if (← get r i) != a then return .bad s!"record {i} is another"
    if ← try let _ ← get r all.length; pure true catch _ => pure false then return .bad "a record past the end was read"
    IO.FS.writeBinFile path (bytes.extract 0 (bytes.size - 1))
    if ← try let _ ← Records.open path; pure true catch _ => pure false then return .bad "a file that was cut short opened"
    return .good
  finally IO.FS.removeDirAll base

def brokenRecords : List (String × ReadRecord) := [
  ("records that are read to the file's end", fun r i => do
    let a := Ele.u64 (← r.file.pread (r.layout.table + 8 * i) 8) 0
    if i < r.count then r.file.pread a (← r.file.size) else r.get i)]

/-! ## A journal -/

/-- Entries, and what happens to the last one: how much of it is missing, or which of its bytes is another. -/
structure JournalWork where
  entries : List (List UInt8)
  hurt : Nat
  cut : Bool
  deriving Repr, Inhabited

def JournalWork.gen (fibers acts : Nat) : IO JournalWork := do
  return { entries := ← (List.range (← IO.rand 0 (fibers * acts))).mapM fun _ => do (List.range (← IO.rand 0 30)).mapM fun _ => return (← IO.rand 0 255).toUInt8,
           hurt := ← IO.rand 0 60, cut := (← IO.rand 0 1) = 1 }

abbrev OpenJournal := System.FilePath → IO (Journal × List ByteArray)

/-- A program that is stopped after each entry, and once within one. -/
def JournalWork.check (w : JournalWork) (open' : OpenJournal := Journal.open) : IO Outcome := do
  let base ← IO.FS.createTempDir
  try
    let path := base / "journal"
    let all : List ByteArray := w.entries.map fun r => ⟨r.toArray⟩
    for (r, i) in all.zipIdx do
      let (j, rs) ← open' path
      if rs != all.take i then return .bad s!"{rs.length} entries after {i}"
      j.add r
    let bytes ← IO.FS.readBinFile path <|> pure .empty
    if bytes != Journal.encode all then return .bad "the file is not the entries'"
    let some last := all.getLast? | return .good
    let size := (Journal.entry last).size
    let k := w.hurt % size
    let at_ := bytes.size - size + k
    IO.FS.writeBinFile path (if w.cut then bytes.extract 0 at_ else bytes.set! at_ (bytes.get! at_ + 1))
    let (j, rs) ← open' path
    if rs != all.dropLast then return .bad s!"{rs.length} entries of {all.length}, the last one being {if w.cut then "cut short" else "damaged"}"
    -- And it goes on from there.
    j.add last
    let j ← (do if w.hurt % 2 == 0 then j.restart last else pure j)
    j.add last
    let (_, rs) ← open' path
    if rs != (if w.hurt % 2 == 0 then [last, last] else all ++ [last]) then return .bad "what was added afterwards is not there"
    return .good
  finally IO.FS.removeDirAll base

def brokenJournals : List (String × OpenJournal) := [
  ("a journal that does not look at the check sums", fun path => do
    let bytes ← (IO.FS.readBinFile path <|> pure .empty)
    let (j, rs) ← Journal.open path
    -- The last entry as its length says.
    let o := (Journal.encode rs).size
    let n := u64 bytes o
    return (j, if o + 16 ≤ bytes.size && o + 16 + n ≤ bytes.size then rs ++ [bytes.extract (o + 16) (o + 16 + n)] else rs)),
  ("a journal that leaves the torn end where it is", fun path => do
    let bytes ← (IO.FS.readBinFile path <|> pure .empty)
    let (j, rs) ← Journal.open path
    if bytes.size > 0 then j.file.pwrite 0 bytes; j.at_.set bytes.size
    return (j, rs))]

/-! ## Words on the disk -/

structure WordWork where
  docs : List (List String)
  per : Nat
  uncached : Bool
  /-- For each thread: the question, how many are wanted, parts ahead. -/
  threads : List (List String × Nat × Nat)
  deriving Repr, Inhabited

def WordWork.gen (fibers acts : Nat) : IO WordWork := do
  -- Few words, so that they meet; some of several bytes, one empty.
  let word : IO String := do
    let all := #["a", "b", "ab", "ba", "", "é", "ಕನ್ನಡ", "日本", "a b", "cat", "cats", "x\u0000", "dog"]
    return all[(← IO.rand 0 (all.size - 1))]!
  let text : IO (List String) := do (List.range (← IO.rand 0 12)).mapM fun _ => word
  return { docs := ← (List.range (← IO.rand 0 (6 * acts))).mapM fun _ => text
           per := ← IO.rand 1 12, uncached := (← IO.rand 0 1) = 1
           threads := ← (List.range fibers).mapM fun _ => return (← text, ← IO.rand 0 12, ← IO.rand 0 5) }

abbrev WordSearch := Keywords.OnDisk → Nat → List String → (ahead : Nat) → IO (List Nearest.Hit)

def WordWork.check (w : WordWork) (search : WordSearch := fun t n q ahead => t.search n q ahead) : IO Outcome := do
  let base ← IO.FS.createTempDir
  try
    let path := base / "words"
    let mut out ← Keywords.OnDisk.Writer.new path w.per
    for d in w.docs do out ← out.add d
    let index ← out.finish w.uncached
    let all := w.docs.foldl Keywords.push {}
    if (← IO.FS.readBinFile path) != Records.encode (Keywords.encode all w.per) then return .bad "the file is not the index's"
    let answers ← w.threads.mapM fun (q, n, ahead) => IO.asTask (prio := .dedicated) do
      return (← search index n q ahead) == all.search n q
    for a in answers do
      if !(← IO.ofExcept (← IO.wait a)) then return .bad "the keyword search on the disk gave another answer"
    let bytes ← IO.FS.readBinFile path
    IO.FS.writeBinFile path (bytes.extract 0 (bytes.size - 1))
    if ← try let _ ← Keywords.OnDisk.open path; pure true catch _ => pure false then return .bad "an index that was cut short opened"
    return .good
  finally IO.FS.removeDirAll base

def brokenWords : List (String × WordSearch) := [
  ("a keyword search on the disk that forgets the last part", fun t n q ahead =>
    ({ t with directory := { t.directory with
        count := (t.directory.parts - 1) * t.directory.per
        starts := t.directory.starts.extract 0 (2 * t.directory.parts - 2) ++ t.directory.starts.extract (2 * t.directory.parts) } }
      : Keywords.OnDisk).search n q ahead),
  ("a keyword search in which every word is worth the same", fun t n q ahead => do
    let d := t.directory
    let ask := (Std.HashSet.ofList q).toList.map ((·, 1.0))
    let parts ← Ahead.new ahead fun s => t.records.file.perform (d.part t.records.layout n ask s)
    (Exec.cons parts.io .nil).run (Nearest.gather n ahead d.parts 0 []))]

/-! ## The dot product in C -/

/-- Two tables as plain bytes, a length and two places. -/
structure DotWork where
  a : List UInt8
  b : List UInt8
  n : Nat
  p : Nat
  q : Nat
  deriving Repr, Inhabited

def DotWork.gen (fibers acts : Nat) : IO DotWork := do
  let least := (← IO.rand 0 5) = 0
  let bytes : IO (List UInt8) := do
    let mut out := []
    for i in [0:← IO.rand 0 (30 * fibers * acts)] do
      -- At times the largest products there are, which are most likely to overflow.
      let byte ← IO.rand 0 255
      out := (if least then (if i % 2 = 0 then 0x80 else 0) else byte.toUInt8) :: out
    return out
  -- Mostly inside both tables, and at times past the end of one.
  let (a, b) := (← bytes, ← bytes)
  let place (l : List UInt8) : IO Nat := do if (← IO.rand 0 9) = 0 then pure (2 ^ 70) else IO.rand 0 (l.length / 4)
  let (p, q) := (← place a, ← place b)
  let inside := min (a.length / 2 - p) (b.length / 2 - q)
  return { a, b, p, q, n := ← if (← IO.rand 0 2) = 0 then IO.rand 0 (2 * inside + 5) else pure inside }

abbrev Dot := ByteArray → ByteArray → (n p q : Nat) → Int64

def DotWork.check (w : DotWork) (dot : Dot := fun a b n p q => Vectors.dotFrom a b n p q) : IO Outcome := do
  let (a, b) : ByteArray × ByteArray := (⟨w.a.toArray⟩, ⟨w.b.toArray⟩)
  let (got, want) := (dot a b w.n w.p w.q, Vectors.dotLoop a b w.n w.p w.q 0)
  return if got == want then .good else .bad s!"{got}, not {want}"

/-- Rows long enough that sums in 32 bits would overflow, with the largest products. -/
def longDots : IO Bool := do
  let mut good := true
  for n in [16383, 16384, 16385, 100000] do
    let fill (hi lo : UInt8) : ByteArray := ⟨Array.ofFn (n := 2 * n) fun i => if i.1 % 2 = 0 then lo else hi⟩
    let tables := [fill 0x80 0, fill 0x7f 0xff, fill 0xff 0xff]
    for a in tables do
      for b in tables do
        if Vectors.dotFrom a b n 0 0 != Vectors.dotLoop a b n 0 0 0 then good := false
  IO.println s!"{if good then "ok    " else "FAILED"} the dot product in C does not overflow in long rows"
  return good

/-- The rough product in C, with the second table as the copy. -/
def DotWork.checkRough (w : DotWork) (dot : Dot := fun a b n p q => Vectors.roughFrom a b n p q) : IO Outcome := do
  let (a, b) : ByteArray × ByteArray := (⟨w.a.toArray⟩, ⟨w.b.toArray⟩)
  let want := (List.range w.n).foldl (fun s j => s + (Vectors.entry a (w.p + j)).toInt * Vectors.nibble b w.q j) 0
  let got := dot a b w.n w.p w.q
  return if got.toInt == want then .good else .bad s!"{got}, not {want}"

def longRough : IO Bool := do
  let mut good := true
  for n in [16383, 16384, 16385, 100000] do
    for (hi, lo) in [((0x80 : UInt8), (0 : UInt8)), (0x7f, 0xff)] do
      let a : ByteArray := ⟨Array.ofFn (n := 2 * n) fun i => if i.1 % 2 = 0 then lo else hi⟩
      let b : ByteArray := ⟨Array.replicate ((n + 1) / 2) 0xff⟩
      if (Vectors.roughFrom a b n 0 0).toInt != n * 15 * (Vectors.entry a 0).toInt then good := false
  IO.println s!"{if good then "ok    " else "FAILED"} the rough product in C does not overflow in long rows"
  return good

def brokenRough : List (String × Dot) := [
  ("a rough product that drops the last of an odd number", fun a b n p q => Vectors.roughFrom a b (n / 2 * 2) p q),
  ("a rough product with the halves of a byte exchanged", fun a b n p q =>
    Vectors.roughFrom a (b.data.foldl (fun out (x : UInt8) => out.push ((x <<< 4) ||| (x >>> 4))) .empty) n p q)]

def brokenDots : List (String × Dot) := [
  ("a dot product that drops what is left over after eights", fun a b n p q => Vectors.dotFrom a b (n / 8 * 8) p q),
  ("a dot product in 32 bits", fun a b n p q => (Vectors.dotFrom a b n p q).toInt32.toInt64)]

end EleProps
