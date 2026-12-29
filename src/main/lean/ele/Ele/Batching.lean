import Ele.Blocks

/-!
# Batching: many texts written at once, in one bounded memory

A server continues texts with a model. For each text the model keeps some memory, in blocks
of `rows` tokens, and one pass of the model can add tokens to several texts at once. This file
decides, before every pass, which texts take part and which blocks they get.

One `step`:

1. **Requests join** while there is a slot, and blocks for the whole text (`admit`). Which one goes
   first is an `Order`: the one that came first, or the one with the longest known beginning.
2. **A text that is still being read looks for its beginning** in the blocks that are
   already there (`look`), its own earlier ones or another text's.
3. **Blocks are handed out** for the tokens of this pass (`fill`). A text being written gets one
   token. Those being read share `chunk` tokens. If a block to be added to has other users, or
   is kept, a copy is made first. If no block is left, the text that joined last is **paused**: it gives
   back its blocks and waits, with what it has written, to be read again.
4. **The model makes its pass**, over all of them.
5. **Texts that have reached their end get a token**, and those that are done leave at once
   (`settle`). Full blocks go into the index, and so stay there after their text has left, until the
   room is needed.

The model is an argument (`Model`), and so are the lookup (`Prefix.Rule`) and the order. With
`Rule.off` this is the engine of the first vLLM, `Rule.blocks` is vLLM's prefix cache, and
`Rule.tree` with `Order.longestKnown` is the plan of SGLang. The batch changes at every pass in all of them,
which is Orca's idea, and `chunk` is Sarathi-Serve's.

`Ele.BatchingLaws` proves that each text is written as if it were alone, and that all of
them are finished. The state is plain data and `step` is pure, so it runs in an Ele program or
in any loop.
-/

namespace Ele.Batching

/-- One text's share of a pass. -/
structure Piece (τ : Type) where
  /-- Its blocks, in the order of the text. -/
  table : Array Nat
  /-- How many tokens are in them already. -/
  start : Nat
  /-- The next ones. -/
  tokens : Array τ
  /-- Whether the model's answer after the last of them is wanted. -/
  answer : Bool
  deriving Inhabited

/-- A model whose memory `σ` is in blocks. `L` is what it says after a token. -/
structure Model (τ L σ : Type) where
  /-- Read all pieces in one pass. Gives an answer for each, which means nothing where none is wanted. -/
  pass : σ → Array (Piece τ) → Array L × σ
  /-- Copy the first `n` rows of block `src` to block `dst`. -/
  copy : σ → (src dst n : Nat) → σ

/-- A text to be continued. -/
structure Request (τ L : Type) where
  prompt : Array τ
  /-- Write at most this many tokens. -/
  limit : Nat
  /-- The next token, from how many were written so far and the model's answer. -/
  pick : Nat → L → τ
  /-- Tokens to end with. -/
  stop : τ → Bool := fun _ => false

/-- What a request gets if it is alone: `n` more tokens after `out`, one at a time, up to a stop.
`after` is the model's answer after a text. -/
def Request.write {τ L : Type} (r : Request τ L) (after : List τ → L) : (n : Nat) → (out : List τ) → List τ
  | 0, out => out
  | n + 1, out =>
    let x := r.pick out.length (after (r.prompt.toList ++ out))
    if r.stop x then out ++ [x] else r.write after n (out ++ [x])

/-- A request and how far it has got. -/
structure Job (τ L : Type) where
  id : Nat
  ask : Request τ L
  /-- The prompt and what was written. -/
  text : Array τ
  /-- So many of its tokens are in the blocks of `table`. -/
  cached : Nat := 0
  table : Array Nat := #[]

/-- The tokens written so far. -/
def Job.out {τ L : Type} (s : Job τ L) : Array τ := s.text.extract s.ask.prompt.size s.text.size

/-- Which of the waiting requests goes next. It gets a function that finds how many tokens of a
job are known, and returns a place in the list. -/
abbrev Order (τ L : Type) := (Job τ L → Nat) → List (Job τ L) → Nat

/-- First come, first served. -/
def Order.arrival {τ L : Type} : Order τ L := fun _ _ => 0

/-- The place of the largest number, the first of them among equals. -/
def largest : List Nat → Nat
  | [] => 0
  | n :: ns => if ns.any (n < ·) then largest ns + 1 else 0

/-- The longest known beginning first. A request with an unusual beginning may wait long. -/
def Order.longestKnown {τ L : Type} : Order τ L := fun known js => largest (js.map known)

structure Config (τ L : Type) where
  /-- Tokens in a block. -/
  rows : Nat := 16
  blocks : Nat
  /-- How many texts may run at once. -/
  slots : Nat
  /-- How many tokens of prompts are read in a pass, all texts together. -/
  chunk : Nat
  rule : Prefix.Rule τ
  order : Order τ L := Order.arrival

/-- What was done so far. It decides nothing. -/
structure Stats where
  passes : Nat := 0
  /-- Tokens that went through the model. -/
  read : Nat := 0
  /-- Tokens that did not, as their blocks were found. -/
  found : Nat := 0
  /-- Times a text was paused. -/
  paused : Nat := 0
  deriving Repr, Inhabited

structure State (τ L σ : Type) where
  store : σ
  pool : Blocks τ
  /-- In the order in which they joined. -/
  running : List (Job τ L) := []
  waiting : List (Job τ L) := []
  /-- The last to finish is last. -/
  done : List (Job τ L) := []
  next : Nat := 0
  stats : Stats := {}

variable {τ L σ : Type}

/-- `n` tokens take so many blocks. -/
def Config.blocksFor (c : Config τ L) (n : Nat) : Nat := (n + c.rows - 1) / c.rows

def State.start (c : Config τ L) (store : σ) : State τ L σ := { store, pool := .start c.blocks }

/-- The most tokens of a request that are ever in blocks: the last one written is not. -/
def Request.most (r : Request τ L) : Nat := r.prompt.size + r.limit - 1

/-- A new request waits behind the others. One that could not be finished even if it were alone
is refused. -/
def submit (c : Config τ L) (st : State τ L σ) (r : Request τ L) : Except String (State τ L σ) :=
  if r.prompt.isEmpty then .error "an empty prompt"
  else if r.limit = 0 then .error "nothing to write"
  else if c.blocks < c.blocksFor r.most then
    .error s!"{r.most} tokens take {c.blocksFor r.most} blocks, and there are {c.blocks}"
  else .ok { st with waiting := st.waiting ++ [{ id := st.next, ask := r, text := r.prompt }], next := st.next + 1 }

/-! ## Joining -/

section
variable [DecidableEq τ]

/-- Give back a job's blocks. Those that the index knows were used until now. -/
def leave (P : Blocks τ) (s : Job τ L) : Blocks τ :=
  { P with index := P.index.touch s.table.toList }.releases s.table.toList

/-- Use known blocks, if they go further than the job's own. The last token is always left to
be read, as the model's answer after it is needed. -/
def look (c : Config τ L) (P : Blocks τ) (s : Job τ L) : Blocks τ × Job τ L :=
  let (bs, n) := P.index.find c.rule c.rows (s.text.toList.take (s.text.size - 1))
  if s.cached < n then
    let P := { P with index := P.index.touch bs }
    ((P.shares bs).releases s.table.toList, { s with cached := n, table := bs.toArray })
  else (P, s)

/-- How many blocks these jobs still need for the texts they have now. -/
def lacking (c : Config τ L) (js : List (Job τ L)) : Nat :=
  (js.map fun s => c.blocksFor s.text.size - s.table.size).sum

/-- Requests join. Returns the pool, who runs and who waits. -/
def admit (c : Config τ L) : (fuel : Nat) → Blocks τ → (running waiting : List (Job τ L)) →
    Blocks τ × List (Job τ L) × List (Job τ L)
  | 0, P, running, waiting => (P, running, waiting)
  | fuel + 1, P, running, waiting =>
    if running.length < max 1 c.slots then
      let known := fun s : Job τ L => (P.index.find c.rule c.rows (s.text.toList.take (s.text.size - 1))).2
      let i := min (c.order known waiting) (waiting.length - 1)
      match waiting[i]? with
      | none => (P, running, waiting)
      | some s =>
        let (P', s') := look c P s
        if lacking c (running ++ [s']) ≤ P'.idle then admit c fuel P' (running ++ [s']) (waiting.eraseIdx i)
        else (leave P' s', running, waiting)
    else (P, running, waiting)

/-- Every job that is still being read looks again: a text that joined at the same time may have
read their common beginning meanwhile. -/
def lookAll (c : Config τ L) (P : Blocks τ) : List (Job τ L) → Blocks τ × List (Job τ L)
  | [] => (P, [])
  | s :: js =>
    let (P, s) := if s.cached + 1 < s.text.size then look c P s else (P, s)
    let (P, js) := lookAll c P js
    (P, s :: js)
end

/-! ## Handing out blocks -/

/-- Take a job out of the run. It keeps what it has written. -/
def Job.paused (s : Job τ L) : Job τ L := { s with cached := 0, table := #[] }

/-- How many tokens a job gets in this pass, of `left` for all that are being read. -/
def share (s : Job τ L) (left : Nat) : Nat :=
  if s.cached + 1 = s.text.size then 1 else min left (s.text.size - s.cached)

def leftAfter (s : Job τ L) (left : Nat) : Nat :=
  if s.cached + 1 = s.text.size then left else left - min left (s.text.size - s.cached)

/-- Whether the pass writes behind other rows in the job's last block. -/
def joins (c : Config τ L) (s : Job τ L) (n : Nat) : Bool := s.cached % c.rows != 0 && n != 0

def missing (c : Config τ L) (s : Job τ L) (n : Nat) : Nat := c.blocksFor (s.cached + n) - s.table.size

/-- The blocks and the jobs, while blocks are handed out. -/
structure Filling (τ L σ : Type) where
  store : σ
  pool : Blocks τ
  /-- Those with all their blocks, and how many tokens each reads. -/
  ready : List (Job τ L × Nat) := []
  waiting : List (Job τ L)

/-- Make sure that the last block of `s` is its own, so that rows can be added to it. If there is
no block for a copy, but nobody else uses it, the index forgets it instead. Also returns what
to copy: from where, to where, and how many rows. -/
def ownLast (c : Config τ L) (P : Blocks τ) (s : Job τ L) : Option (Option (Nat × Nat × Nat) × Blocks τ × Job τ L) :=
  let b := s.table.back!
  if P.refs[b]! = 1 ∧ P.index.knows b = false then some (none, P, s) else
  match P.take with
  | some (b', P) =>
    let P := { P with stats := { P.stats with copied := P.stats.copied + 1 } }
    some (some (b, b', s.cached % c.rows), P.release b, { s with table := s.table.pop.push b' })
  | none => if P.refs[b]! = 1 then some (none, { P with index := P.index.forget b }, s) else none

def Model.copied (M : Model τ L σ) (store : σ) : Option (Nat × Nat × Nat) → σ
  | some (src, dst, n) => M.copy store src dst n
  | none => store

/-- `s` gives everything back and waits, before all others. -/
def Filling.pause (f : Filling τ L σ) (s : Job τ L) : Filling τ L σ :=
  { f with pool := leave f.pool s, waiting := s.paused :: f.waiting }

/-- Blocks for `s`, which reads `n` tokens, and then for the `rest`, which joined later. `own` is
whether its last block may still be shared, `k` how many more it needs, and `left` how many
tokens the others may read of their prompts. -/
def fill (c : Config τ L) (M : Model τ L σ) (f : Filling τ L σ) (s : Job τ L) (n : Nat) (own : Bool)
    (k left : Nat) (rest : List (Job τ L)) : Filling τ L σ :=
  let last := rest.getLast?.getD s
  match own, k with
  | false, 0 =>
    let f := { f with ready := f.ready ++ [(s, n)] }
    match rest with
    | [] => f
    | s :: rest =>
      let n := share s left
      fill c M f s n (joins c s n) (missing c s n) (leftAfter s left) rest
  | false, k + 1 =>
    match f.pool.take with
    | some (b, P) => fill c M { f with pool := P } { s with table := s.table.push b } n false k left rest
    | none => if _h : rest = [] then f.pause s else fill c M (f.pause last) s n false (k + 1) left rest.dropLast
  | true, k =>
    -- Taken apart, so that nothing else holds the memory while a block is copied in it.
    let ⟨store, pool, ready, waiting⟩ := f
    match ownLast c pool s with
    | some (copy, pool, s) => fill c M { store := M.copied store copy, pool, ready, waiting } s n false k left rest
    | none =>
      let f : Filling τ L σ := { store, pool, ready, waiting }
      if _h : rest = [] then f.pause s else fill c M (f.pause last) s n true k left rest.dropLast
termination_by (rest.length, k + own.toNat)
decreasing_by
  all_goals simp_wf
  all_goals first
    | (apply Prod.Lex.left; simp; done)
    | (apply Prod.Lex.left; have := List.length_pos_iff.2 _h; simp; omega)
    | (apply Prod.Lex.right; simp)

/-- What `s` reads in the pass. -/
def pieceOf (s : Job τ L) (n : Nat) : Piece τ :=
  { table := s.table, start := s.cached, tokens := s.text.extract s.cached (s.cached + n)
    answer := s.cached + n == s.text.size }

/-! ## After the pass -/

section
variable [DecidableEq τ]

/-- Put the first `m` tokens of a job into the index. If another block has the same tokens after the
same beginning, the job uses that one from now on. -/
def publish (c : Config τ L) (P : Blocks τ) (s : Job τ L) (m : Nat) : Blocks τ × Job τ L :=
  let mine := s.table.toList.take (c.blocksFor m)
  let (x, known) := P.index.add c.rule c.rows (s.text.toList.take m) mine
  (({ P with index := x }.shares known).releases mine, { s with table := (known ++ s.table.toList.drop (c.blocksFor m)).toArray })

/-- `s` has read `n` tokens, and the model answers `l`. Also returns whether it is done. -/
def advance (c : Config τ L) (P : Blocks τ) (s : Job τ L) (n : Nat) (l : L) : Blocks τ × Job τ L × Bool :=
  let was := s.cached / c.rows
  let s := { s with cached := s.cached + n }
  -- Only full blocks while the job goes on, as rows will be added to the last.
  let goOn (s : Job τ L) : Blocks τ × Job τ L × Bool :=
    if was < s.cached / c.rows then
      let (P, s) := publish c P s (s.cached / c.rows * c.rows)
      (P, s, false)
    else (P, s, false)
  if s.cached = s.text.size then
    let wrote := s.text.size - s.ask.prompt.size
    let x := s.ask.pick wrote l
    let s := { s with text := s.text.push x }
    if s.ask.stop x ∨ s.ask.limit ≤ wrote + 1 then
      let (P, s) := publish c P s s.cached
      (leave P s, s.paused, true)
    else goOn s
  else goOn s

/-- Every job of the pass moves on. `j` is the number of the first. Returns who goes on and who
is done. -/
def settle [Inhabited L] (c : Config τ L) (ls : Array L) : (j : Nat) → Blocks τ → List (Job τ L × Nat) →
    Blocks τ × List (Job τ L) × List (Job τ L)
  | _, P, [] => (P, [], [])
  | j, P, (s, n) :: ready =>
    let (P, s, over) := advance c P s n ls[j]!
    let (P, keep, done) := settle c ls (j + 1) P ready
    if over then (P, keep, s :: done) else (P, s :: keep, done)

/-- One pass of the model, with everything before and after it. -/
def step [Inhabited L] (c : Config τ L) (M : Model τ L σ) (st : State τ L σ) : State τ L σ :=
  let ⟨store, pool, running, waiting, done, next, stats⟩ := st
  let cached := fun js : List (Job τ L) => (js.map (·.cached)).sum
  let before := cached running
  let (P, run, waiting) := admit c waiting.length pool running waiting
  let (P, run) := lookAll c P run
  match run with
  | [] => { store, pool := P, running := [], waiting, done, next, stats }
  | s :: rest =>
    let found := cached (s :: rest) - before
    let waited := waiting.length
    let left := max 1 c.chunk
    let n := share s left
    let ⟨store, pool, ready, waiting⟩ :=
      fill c M { store, pool := P, waiting } s n (joins c s n) (missing c s n) (leftAfter s left) rest
    let (ls, store) := M.pass store (ready.map fun (s, n) => pieceOf s n).toArray
    let (P, running, over) := settle c ls 0 pool ready
    { store, pool := P, running, waiting, done := done ++ over, next
      stats := {
        passes := stats.passes + 1
        read := stats.read + (ready.map (·.2)).sum
        found := stats.found + found
        paused := stats.paused + (waiting.length - waited) } }

/-- `n` steps, or fewer if there is nothing left to do. -/
def steps [Inhabited L] (c : Config τ L) (M : Model τ L σ) : Nat → State τ L σ → State τ L σ
  | 0, st => st
  | n + 1, st => if st.running.isEmpty && st.waiting.isEmpty then st else steps c M n (step c M st)
end

end Ele.Batching
