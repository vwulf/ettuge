import LMProofKv.Store

/-!
# The index, and choosing what to load

The index keeps, in memory, one **box** per block: the smallest and the largest
value of every key column over the block's rows. For a query `q` and a row `k` in
the box, each term `q[l] · k[l]` is at most `q[l] · hi[l]` when `q[l] ≥ 0` and
at most `q[l] · lo[l]` otherwise, so their sum, `bound`, is at least the score of
every row in the block. This is HorizonKV's index (github.com/ashhart/HKV, MIT;
no code copied). HorizonKV sums the positive and the negative parts apart and
subtracts; `bound` adds one term per column in the order in which `score` does. So
the bound survives rounding, with no margin added: see `LMProofKv.Bound`.

A **picker** gets a layer's queries, the index of the stream that it reads and a
way to read a block, and returns the blocks that attention will see, in order of
position. A picker may read before it decides, which `exactTop` needs.

* `Choice`: a picker that decides from the boxes alone. `all`, `recent`, `first`,
  `topBox`, `topMid`, and `or` to combine them. HorizonKV's rule is
  `(topBox n).or (topMid n)`.
* `topRow` (`LMProofKv.Rounded`) decides from rounded keys, if the policy keeps them.
* `exactTop k`: reads blocks in the order of their bounds, and stops when the
  bounds show that no unread row can be among a head's `k` best.

For any array type `A` with entries in any `α`, as lmproof's kernels are, so that
the proofs can use numbers that have laws. Core Lean only.
-/

namespace LMProofKv

open ProofFormer ProofFormer.Buffer

/-- One block in the index: where it is in the sequence, its box, and whatever else a
policy keeps about it (`LMProofKv.Rounded`: its keys, rounded). -/
structure Entry (A : Type) where
  start : Nat
  rows : Nat
  lo : A
  hi : A
  extra : ByteArray := .empty

instance {A : Type} [Inhabited A] : Inhabited (Entry A) := ⟨{ start := 0, rows := 0, lo := default, hi := default }⟩

/-- One token's queries at one layer: `nh` heads of `hd` entries in `q`; the keys
have `nkv` heads. -/
structure Query (A : Type) where
  layer : Nat := 0
  nh : Nat
  nkv : Nat
  hd : Nat
  q : A

/-- The width of a key row. -/
def Query.width {A : Type} (y : Query A) : Nat := y.nkv * y.hd

/-- Where in a key row query head `h` reads. -/
def Query.off {A : Type} (y : Query A) (h : Nat) : Nat := h / (y.nh / y.nkv) * y.hd

section
variable {A α : Type} [Buffer A α] [Add α] [Mul α] [Zero α] [LE α] [DecidableLE α]

/-- The smallest of `f 0 … f n`. -/
def leastOf (f : Nat → α) : Nat → α
  | 0 => f 0
  | n + 1 => let m := leastOf f n; let x := f (n + 1); if x ≤ m then x else m

/-- The largest of `f 0 … f n`. -/
def mostOf (f : Nat → α) : Nat → α
  | 0 => f 0
  | n + 1 => let m := mostOf f n; let x := f (n + 1); if m ≤ x then x else m

/-- A block's entry: the box around its key rows, each `w` wide, and `extra`. -/
@[specialize] def entryOf (extra : Block A → ByteArray) (w : Nat) (b : Block A) : Entry A where
  start := b.start
  rows := b.rows
  lo := ofFn w fun c => leastOf (fun r => at! b.keys (r * w + c)) (b.rows - 1)
  hi := ofFn w fun c => mostOf (fun r => at! b.keys (r * w + c)) (b.rows - 1)
  extra := extra b

/-- Head `h`'s score of row `r`: the sum that `attnWeights` takes the softmax of,
before its scale. -/
@[specialize] def score (y : Query A) (h : Nat) (keys : A) (r : Nat) : α :=
  sumTo y.hd fun l => at! y.q (h * y.hd + l) * at! keys (r * y.width + y.off h + l)

/-- An upper bound on head `h`'s score of any row in the box. -/
@[specialize] def bound (y : Query A) (h : Nat) (e : Entry A) : α :=
  sumTo y.hd fun l =>
    let x := at! y.q (h * y.hd + l)
    x * (if 0 ≤ x then at! e.hi (y.off h + l) else at! e.lo (y.off h + l))

/-- Head `h`'s score of the middle of the box, doubled (only the order matters). -/
@[specialize] def middle (y : Query A) (h : Nat) (e : Entry A) : α :=
  sumTo y.hd fun l => at! y.q (h * y.hd + l) * (at! e.lo (y.off h + l) + at! e.hi (y.off h + l))

/-- Block numbers with `f` of each, largest first. -/
@[specialize] def ranked (f : Entry A → α) (ix : Array (Entry A)) : List (Nat × α) :=
  (ix.toList.zipIdx.map fun (e, i) => (i, f e)).mergeSort fun a b => decide (b.2 ≤ a.2)

/-- `(i, u)` in its place in a list that falls, after its equals; the first `n` of that. -/
@[specialize] def insertBest (i : Nat) (u : α) : Nat → List (Nat × α) → List (Nat × α)
  | 0, _ => []
  | _ + 1, [] => [(i, u)]
  | n + 1, p :: l => if u ≤ p.2 then p :: insertBest i u n l else (i, u) :: (p :: l).take n

/-- The `n` of the numbers below `size` with the largest `f`, largest first and the
smaller number first among equals. One pass, which for a few of many is much faster
than sorting. -/
@[specialize] def largest (n size : Nat) (f : (i : Nat) → i < size → α) : List (Nat × α) :=
  size.fold (fun i hi l => insertBest i (f i hi) n l) []

/-! ## Choosing from the index alone -/

/-- Which blocks to load, from the queries and the index: a flag per block. -/
abbrev Choice (A : Type) := Query A → Array (Entry A) → Array Bool

namespace Choice

/-- Everything. -/
def all : Choice A := fun _ ix => Array.replicate ix.size true

/-- Nothing: only the open chunk, which is always in memory. -/
def none : Choice A := fun _ ix => Array.replicate ix.size false

/-- The last `n` blocks. -/
def recent (n : Nat) : Choice A := fun _ ix => (Array.range ix.size).map fun i => decide (ix.size ≤ i + n)

/-- The first `n` blocks. Many models put a large share of attention on the first
tokens whatever they are ("attention sinks"). -/
def first (n : Nat) : Choice A := fun _ ix => (Array.range ix.size).map fun i => decide (i < n)

/-- For each head, the `n` blocks with the largest `f`. -/
@[specialize] def topBy (f : Query A → Nat → Entry A → α) (n : Nat) : Choice A := fun y ix =>
  (List.range y.nh).foldl (fun out h =>
    (largest n ix.size fun i _ => f y h ix[i]).foldl (fun out p => out.set! p.1 true) out) (Array.replicate ix.size false)

/-- For each head, the `n` blocks with the largest bound. A fixed `n` can miss the
best row: a block with a wide box can outrank the block that holds it. -/
@[specialize] def topBox (n : Nat) : Choice A := topBy (α := α) bound n

/-- For each head, the `n` blocks whose box's middle scores highest. -/
@[specialize] def topMid (n : Nat) : Choice A := topBy (α := α) middle n

/-- What either chooses. -/
def or (a b : Choice A) : Choice A := fun y ix => Array.zipWith (· || ·) (a y ix) (b y ix)

end Choice

/-! ## Pickers -/

/-- Chooses and loads: given the queries, the index and a stream to read from, the
blocks that attention will see, in order of position. -/
abbrev Picker (A : Type) (m : Type → Type) := Query A → Array (Entry A) → Reader A m → m (List (Block A))

variable {m : Type → Type} [Monad m]

/-- Load what a choice names. The store hears of all of it before the first read, so
it can load the blocks at the same time. -/
def Choice.picker (c : Choice A) : Picker A m := fun y ix S => do
  let flags := c y ix
  let chosen := (List.range ix.size).filter fun i => flags[i]!
  S.hint chosen
  chosen.mapM S.read

/-- Blocks loaded so far, with their numbers, the last one first. -/
abbrev Loaded (A : Type) := List (Nat × Block A)

/-- Head `h`'s scores of a block's rows. -/
@[specialize] def scoresOf (y : Query A) (h : Nat) (b : Block A) : List α := (List.range b.rows).map (score y h b.keys)

/-- Head `h`'s scores of every loaded row. -/
@[specialize] def allScores (y : Query A) (h : Nat) (L : Loaded A) : List α := L.flatMap fun p => scoresOf y h p.2

/-- One head's search. `todo` has the blocks with their bounds, largest first, and
`seen` the scores of every loaded row. It stops at the first bound that `k` loaded
rows reach: all later bounds are lower, so an unread row is not above those `k`. -/
@[specialize] def search (y : Query A) (h k : Nat) (read : Nat → m (Block A)) :
    List (Nat × α) → List α → Loaded A → m (Loaded A)
  | [], _, L => pure L
  | (i, u) :: todo, seen, L =>
    if k ≤ seen.countP (fun s => decide (u ≤ s)) then pure L
    else if L.any (·.1 == i) then search y h k read todo seen L
    else do
      let b ← read i
      search y h k read todo (scoresOf y h b ++ seen) ((i, b) :: L)

/-- Every block that holds one of a head's `k` best rows, for every head, found
without reading the others: `LMProofKv.Bound.exactTop_sound`. `also` is loaded
first and counts towards the `k`. -/
@[specialize] def exactTop (k : Nat) (also : Choice A := Choice.none) : Picker A m := fun y ix S => do
  let flags := also y ix
  let chosen := (List.range ix.size).filter fun i => flags[i]!
  S.hint chosen
  let L ← chosen.foldlM (fun L i => return (i, ← S.read i) :: L) ([] : Loaded A)
  let L ← (List.range y.nh).foldlM (fun L h => search y h k S.read (ranked (bound y h) ix) (allScores y h L) L) L
  return (L.mergeSort fun a b => decide (a.1 ≤ b.1)).map (·.2)

end

end LMProofKv
