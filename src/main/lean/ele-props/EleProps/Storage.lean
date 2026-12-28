import EleProps.Handlers

/-!
# Files at a position, the cache and working ahead, for real

* `FileWork`: random operations on a file on the disk must answer as
  `RandomAccess.step` says, with and without the system's cache in between.
* `CacheWork`: `Cache` against a list that is searched from end to end.
* `AheadWork`: several threads hint and get at once, and some work fails. Every
  answer must be the work's own, no more may be kept than was allowed, and no
  piece of work may be done twice.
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

end EleProps
