import TileProof.Bounds

/-!
# The interpreter

Runs a kernel in Lean, one program after another over the launch grid. It is the
IR's meaning: the Triton the emitter prints is checked against it.

Matrices (`Mat`) carry the proof that their buffer holds `rows * cols` floats.
`Mat.read` and `Mat.write` are the only functions that touch a buffer, and they
index it with `offset_lt`, so the type checker has accepted every access the
interpreter can make, at every shape. A lane whose mask is off reads `0` and
writes nothing, as Triton's `tl.load(…, mask, other=0.0)` and
`tl.store(…, mask)` do.

Tiles (`Tile`) are values in registers, not memory; their shapes are checked as
the kernel runs, and a mismatch is an error, not undefined behaviour.

Core Lean only.
-/

namespace TileProof

/-! ## Matrices in memory -/

/-- A row-major `rows × cols` matrix of floats. -/
structure Mat where
  rows : Nat
  cols : Nat
  data : FloatArray
  size_eq : data.size = rows * cols

theorem FloatArray.size_set' (a : FloatArray) (i : Nat) (v : Float) (h : i < a.size) :
    (a.set i v h).size = a.size := by
  cases a; simp only [FloatArray.set, FloatArray.size]; exact Array.size_set ..

namespace Mat

/-- A matrix from its row-major entries, if there are `rows * cols` of them. -/
def ofArray? (rows cols : Nat) (data : FloatArray) : Option Mat :=
  if h : data.size = rows * cols then some ⟨rows, cols, data, h⟩ else none

def zeros (rows cols : Nat) : Mat :=
  ⟨rows, cols, ⟨Array.replicate (rows * cols) 0⟩, by simp [FloatArray.size]⟩

/-- Masked read: entry `(r, c)`, or `0` outside the matrix. The index is proved
in bounds (`offset_lt`). -/
def read (m : Mat) (r c : Nat) : Float :=
  if h : r < m.rows ∧ c < m.cols then
    m.data[r * m.cols + c]'(by rw [m.size_eq]; exact offset_lt h.1 h.2)
  else 0

/-- Masked write: set entry `(r, c)`, or do nothing outside the matrix. -/
def write (m : Mat) (r c : Nat) (v : Float) : Mat :=
  if h : r < m.rows ∧ c < m.cols then
    have hi : r * m.cols + c < m.data.size := by rw [m.size_eq]; exact offset_lt h.1 h.2
    { m with data := m.data.set (r * m.cols + c) v hi
             size_eq := by rw [FloatArray.size_set']; exact m.size_eq }
  else m

/-- Inside the matrix, `read` is the buffer's entry at `r * cols + c`. -/
theorem read_of_lt (m : Mat) {r c : Nat} (hr : r < m.rows) (hc : c < m.cols) :
    ∃ h, m.read r c = m.data[r * m.cols + c]'h :=
  ⟨by rw [m.size_eq]; exact offset_lt hr hc, by simp [read, hr, hc]⟩

/-- Outside it, `read` is `0`: the padding of a block. -/
theorem read_of_not_lt (m : Mat) {r c : Nat} (h : ¬ (r < m.rows ∧ c < m.cols)) :
    m.read r c = 0 := by
  simp [read, h]

/-- A masked-off write changes nothing. -/
theorem write_of_not_lt (m : Mat) {r c : Nat} (v : Float) (h : ¬ (r < m.rows ∧ c < m.cols)) :
    m.write r c v = m := by
  simp [write, h]

/-- Writes keep the shape. -/
theorem write_rows (m : Mat) (r c : Nat) (v : Float) : (m.write r c v).rows = m.rows := by
  unfold write; split <;> rfl

theorem write_cols (m : Mat) (r c : Nat) (v : Float) : (m.write r c v).cols = m.cols := by
  unfold write; split <;> rfl

end Mat

/-! ## Tiles in registers -/

/-- A `rows × cols` tile, row-major. -/
structure Tile where
  rows : Nat
  cols : Nat
  data : Array Float
  deriving Inhabited

namespace Tile

def get (t : Tile) (i j : Nat) : Float := t.data[i * t.cols + j]!

/-- The `rows × cols` tile with entry `(i, j)` equal to `f i j`, row-major. -/
def ofFn (rows cols : Nat) (f : Nat → Nat → Float) : Tile :=
  ⟨rows, cols, Array.ofFn (n := rows * cols) fun k => f (k.val / cols) (k.val % cols)⟩

/-- One dimension of a numpy broadcast. -/
def bdim (a b : Nat) : Option Nat :=
  if a == b then some a else if a == 1 then some b else if b == 1 then some a else none

/-- Entry `(i, j)` of `t` broadcast to a larger shape. -/
def bget (t : Tile) (i j : Nat) : Float :=
  t.get (if t.rows == 1 then 0 else i) (if t.cols == 1 then 0 else j)

def zipWith (f : Float → Float → Float) (a b : Tile) : Except String Tile :=
  match bdim a.rows b.rows, bdim a.cols b.cols with
  | some r, some c => .ok (ofFn r c fun i j => f (a.bget i j) (b.bget i j))
  | _, _ => .error s!"cannot broadcast {a.rows}×{a.cols} with {b.rows}×{b.cols}"

def map (f : Float → Float) (a : Tile) : Tile := ⟨a.rows, a.cols, a.data.map f⟩

/-- `Σ l < len, f l`, from `l = 0` upwards. -/
def sumTo (len : Nat) (f : Nat → Float) : Float := Id.run do
  let mut acc : Float := 0
  for l in [0:len] do acc := acc + f l
  return acc

def dot (a b : Tile) : Except String Tile :=
  if a.cols != b.rows then .error s!"dot of {a.rows}×{a.cols} and {b.rows}×{b.cols}" else
  .ok (ofFn a.rows b.cols fun i j => sumTo a.cols fun l => a.get i l * b.get l j)

def dotT (a b : Tile) : Except String Tile :=
  if a.cols != b.cols then .error s!"dotT of {a.rows}×{a.cols} and {b.rows}×{b.cols}" else
  .ok (ofFn a.rows b.rows fun i j => sumTo a.cols fun l => a.get i l * b.get j l)

def rowFold (f : Float → Float → Float) (init : Float) (a : Tile) : Tile :=
  ofFn a.rows 1 fun i _ => Id.run do
    let mut acc := init
    for j in [0:a.cols] do acc := f acc (a.get i j)
    return acc

end Tile

def BinOp.eval : BinOp → Float → Float → Float
  | .add => (· + ·) | .sub => (· - ·) | .mul => (· * ·) | .div => (· / ·)
  | .max => fun a b => if a < b then b else a
  | .min => fun a b => if b < a then b else a

def UnOp.eval : UnOp → Float → Float
  | .exp => Float.exp
  | .relu => fun x => if x < 0 then 0 else x
  | .sqrt => Float.sqrt

/-! ## Running a kernel -/

/-- What a program sees: its ids, the sizes and scalars it was launched with,
its loop counters and its tiles. -/
structure Env where
  pids : List Nat
  sizes : List (String × Nat)
  scalars : List (String × Float)
  counters : List (String × Nat) := []
  tiles : List (String × Tile) := []

/-- Matrices by parameter name. -/
abbrev Mem := List (String × Mat)

def lookup {β : Type} (what : String) (xs : List (String × β)) (k : String) : Except String β :=
  match xs.lookup k with
  | some v => .ok v
  | none => .error s!"unknown {what} {k}"

def Mem.set (m : Mem) (k : String) (v : Mat) : Mem :=
  m.map fun p => if p.1 == k then (k, v) else p

def IExpr.eval (env : Env) : IExpr → Except String Nat
  | .lit n => .ok n
  | .size n => lookup "size" env.sizes n
  | .pid a => match env.pids[a]? with
    | some p => .ok p
    | none => .error s!"no program id on axis {a}"
  | .var n => lookup "loop counter" env.counters n
  | .add a b => return (← a.eval env) + (← b.eval env)
  | .mul a b => return (← a.eval env) * (← b.eval env)
  | .cdiv a b => return TileProof.cdiv (← a.eval env) (← b.eval env)

/-- Load a block: entry `(i, j)` is the matrix's `(r0 + i, c0 + j)`, masked. -/
def Block.loadFrom (m : Mat) (r0 c0 br bc : Nat) : Tile :=
  Tile.ofFn br bc fun i j => m.read (r0 + i) (c0 + j)

/-- The lanes of an `r × c` tile, row by row. -/
def lanes (r c : Nat) : List (Nat × Nat) :=
  (List.range r).flatMap fun i => (List.range c).map fun j => (i, j)

/-- Store a tile into a block, lane by lane in row-major order, masked. -/
def Block.storeInto (m : Mat) (r0 c0 : Nat) (t : Tile) : Mat :=
  (lanes t.rows t.cols).foldl (fun m (i, j) => m.write (r0 + i) (c0 + j) (t.get i j)) m

def FExpr.eval (env : Env) (mem : Mem) : FExpr → Except String Tile
  | .var x => lookup "tile" env.tiles x
  | .scalar x => return ⟨1, 1, #[← lookup "scalar" env.scalars x]⟩
  | .full r c v => .ok (Tile.ofFn r c fun _ _ => v)
  | .load b => do
    let m ← lookup "matrix" mem b.mat
    return Block.loadFrom m (← b.r0.eval env) (← b.c0.eval env) b.br b.bc
  | .bin op a b => do Tile.zipWith op.eval (← a.eval env mem) (← b.eval env mem)
  | .un op a => return Tile.map op.eval (← a.eval env mem)
  | .dot a b => do Tile.dot (← a.eval env mem) (← b.eval env mem)
  | .dotT a b => do Tile.dotT (← a.eval env mem) (← b.eval env mem)
  | .trans a => do
    let t ← a.eval env mem
    return Tile.ofFn t.cols t.rows fun i j => t.get j i
  | .rowMax a => return Tile.rowFold BinOp.max.eval (-Float.inf) (← a.eval env mem)
  | .rowSum a => return Tile.rowFold (· + ·) 0 (← a.eval env mem)
  | .maskCols c0 lim fill a => do
    let t ← a.eval env mem
    let c0 ← c0.eval env
    let lim ← lim.eval env
    return Tile.ofFn t.rows t.cols fun i j => if c0 + j < lim then t.get i j else fill

def setTile (env : Env) (x : String) (t : Tile) : Env :=
  { env with tiles := (x, t) :: env.tiles.filter (·.1 != x) }

mutual
partial def Stmt.exec (s : Stmt) (env : Env) (mem : Mem) : Except String (Env × Mem) :=
  match s with
  | .set x e => do return (setTile env x (← e.eval env mem), mem)
  | .store b e => do
    let t ← e.eval env mem
    if t.rows != b.br || t.cols != b.bc then
      throw s!"store of a {t.rows}×{t.cols} tile into a {b.br}×{b.bc} block of {b.mat}"
    let m ← lookup "matrix" mem b.mat
    return (env, mem.set b.mat (Block.storeInto m (← b.r0.eval env) (← b.c0.eval env) t))
  | .loop i lo hi step body => do
    if step == 0 then throw "loop with step 0"
    let lo ← lo.eval env
    let hi ← hi.eval env
    let mut env := env
    let mut mem := mem
    let mut j := lo
    while j < hi do
      let saved := env.counters
      let (env', mem') ← Stmt.execList body { env with counters := (i, j) :: env.counters } mem
      env := { env' with counters := saved }
      mem := mem'
      j := j + step
    return (env, mem)

partial def Stmt.execList (ss : List Stmt) (env : Env) (mem : Mem) : Except String (Env × Mem) :=
  ss.foldlM (fun (env, mem) s => s.exec env mem) (env, mem)
end

/-- An argument at launch. -/
inductive Arg where
  | mat (m : Mat)
  | size (n : Nat)
  | scalar (x : Float)

/-- The launch grid for the given sizes. -/
def Kernel.gridFor (k : Kernel) (sizes : List (String × Nat)) : Except String (Nat × Nat) := do
  let env : Env := { pids := [], sizes, scalars := [] }
  return (← k.grid.1.eval env, ← k.grid.2.eval env)

/-- Run every program of the kernel's grid, in order. Checks the arguments
against the kernel's parameters and each matrix's shape against the sizes it
declares. Returns the matrices afterwards, by parameter name. -/
def Kernel.run (k : Kernel) (args : List Arg) : Except String Mem := do
  let nm := k.mats.length
  let ns := k.sizes.length
  if args.length != nm + k.sizes.length + k.scalars.length then
    throw s!"{k.name}: expected {nm + ns + k.scalars.length} arguments, got {args.length}"
  let sizes ← (k.sizes.zip (args.drop nm |>.take ns)).mapM fun
    | (n, .size v) => pure (n, v)
    | (n, _) => throw s!"{k.name}: argument {n} should be a size"
  let scalars ← (k.scalars.zip (args.drop (nm + ns))).mapM fun
    | (n, .scalar v) => pure (n, v)
    | (n, _) => throw s!"{k.name}: argument {n} should be a float"
  let env0 : Env := { pids := [0, 0], sizes, scalars }
  let grid ← k.gridFor sizes
  let mut mem : Mem ← (k.mats.zip (args.take nm)).mapM fun
    | (p, .mat m) => do
      let r ← p.rows.eval env0
      let c ← p.cols.eval env0
      if m.rows != r || m.cols != c then
        throw s!"{k.name}: {p.name} is {m.rows}×{m.cols}, the kernel expects {r}×{c}"
      pure (p.name, m)
    | (p, _) => throw s!"{k.name}: argument {p.name} should be a matrix"
  for p0 in [0:grid.1] do
    for p1 in [0:grid.2] do
      let (_, mem') ← Stmt.execList k.body { env0 with pids := [p0, p1] } mem
      mem := mem'
  return mem

end TileProof
