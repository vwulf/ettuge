import TileProof.Bounds

/-!
# The interpreter

Runs a kernel in Lean, one program after another over the launch grid. It is the
IR's meaning: the Triton the emitter prints is checked against it.

**Generic in the scalars.** The interpreter runs over any scalar type with the
operations the IR names (`Scalar`): `+ - * /`, a comparison, `exp`, `sqrt`, a
zero and a way to read the IR's float literals. `Float` is the instance every
check runs; `Mat`, `Tile`, `Env`, `Mem` and `Arg` are the `Float` versions. A
type with exact arithmetic is how `TileProof.Exact` proves what the kernels
compute: a blocked sum adds in another order than a plain one, which only
exact arithmetic forgives.

**Total.** Loops run `cdiv (hi - lo) step` iterations, `j = lo + t * step`,
which is what `while j < hi do …; j := j + step` does, and the statements
recurse structurally, so Lean can reason about a run.

Matrices (`MatOf`) carry the proof that their buffer holds `rows * cols`
entries. `read` and `write` are the only functions that touch a buffer, and
they index it with `offset_lt`, so the type checker has accepted every access
the interpreter can make, at every shape. A lane whose mask is off reads `0`
and writes nothing, as Triton's `tl.load(…, mask, other=0.0)` and
`tl.store(…, mask)` do.

Tiles (`TileOf`) are values in registers, not memory; their shapes are checked
as the kernel runs, and a mismatch is an error, not undefined behaviour.

Core Lean only.
-/

namespace TileProof

/-! ## Scalars -/

/-- What the interpreter needs of a scalar type. -/
class Scalar (α : Type) extends Add α, Sub α, Mul α, Div α where
  zero : α
  /-- `a < b`, for `max`, `min` and `relu`. -/
  lt : α → α → Bool
  exp : α → α
  sqrt : α → α
  /-- The IR's float literals (`full`, the fill of `maskCols`, a row maximum's
  start, `-∞`). -/
  ofFloat : Float → α

instance : Scalar Float where
  zero := 0
  lt a b := a < b
  exp := Float.exp
  sqrt := Float.sqrt
  ofFloat x := x

variable {α : Type} [Scalar α]

instance (priority := low) : Inhabited α := ⟨Scalar.zero⟩

/-! ## Matrices in memory -/

/-- A row-major `rows × cols` matrix. -/
structure MatOf (α : Type) where
  rows : Nat
  cols : Nat
  vals : Array α
  size_eq : vals.size = rows * cols

/-- A matrix of floats, as every check runs. -/
abbrev Mat := MatOf Float

/-- A float matrix's entries, as the FFI and the test cases want them. -/
def MatOf.data (m : Mat) : FloatArray := ⟨m.vals⟩

namespace Mat

/-- A matrix from its row-major entries, if there are `rows * cols` of them. -/
def ofArray? (rows cols : Nat) (data : FloatArray) : Option Mat :=
  if h : data.data.size = rows * cols then some ⟨rows, cols, data.data, h⟩ else none

def zeros (rows cols : Nat) : Mat :=
  ⟨rows, cols, Array.replicate (rows * cols) 0, by simp⟩

end Mat

namespace MatOf

/-- Masked read: entry `(r, c)`, or `0` outside the matrix. The index is proved
in bounds (`offset_lt`). -/
def read (m : MatOf α) (r c : Nat) : α :=
  if h : r < m.rows ∧ c < m.cols then
    m.vals[r * m.cols + c]'(by rw [m.size_eq]; exact offset_lt h.1 h.2)
  else Scalar.zero

/-- Masked write: set entry `(r, c)`, or do nothing outside the matrix. -/
def write (m : MatOf α) (r c : Nat) (v : α) : MatOf α :=
  if h : r < m.rows ∧ c < m.cols then
    have hi : r * m.cols + c < m.vals.size := by rw [m.size_eq]; exact offset_lt h.1 h.2
    { m with vals := m.vals.set (r * m.cols + c) v hi
             size_eq := by rw [Array.size_set]; exact m.size_eq }
  else m

/-- Inside the matrix, `read` is the buffer's entry at `r * cols + c`. -/
theorem read_of_lt (m : MatOf α) {r c : Nat} (hr : r < m.rows) (hc : c < m.cols) :
    ∃ h, m.read r c = m.vals[r * m.cols + c]'h :=
  ⟨by rw [m.size_eq]; exact offset_lt hr hc, by simp [read, hr, hc]⟩

/-- Outside it, `read` is `0`: the padding of a block. -/
theorem read_of_not_lt (m : MatOf α) {r c : Nat} (h : ¬ (r < m.rows ∧ c < m.cols)) :
    m.read r c = Scalar.zero := by
  simp [read, h]

omit [Scalar α] in
/-- A masked-off write changes nothing. -/
theorem write_of_not_lt (m : MatOf α) {r c : Nat} (v : α) (h : ¬ (r < m.rows ∧ c < m.cols)) :
    m.write r c v = m := by
  simp [write, h]

omit [Scalar α] in
/-- Writes keep the shape. -/
theorem write_rows (m : MatOf α) (r c : Nat) (v : α) : (m.write r c v).rows = m.rows := by
  unfold write; split <;> rfl

omit [Scalar α] in
theorem write_cols (m : MatOf α) (r c : Nat) (v : α) : (m.write r c v).cols = m.cols := by
  unfold write; split <;> rfl

end MatOf

/-! ## Tiles in registers -/

/-- A `rows × cols` tile, row-major. -/
structure TileOf (α : Type) where
  rows : Nat
  cols : Nat
  data : Array α

abbrev Tile := TileOf Float

instance : Inhabited (TileOf α) := ⟨⟨0, 0, #[]⟩⟩

namespace TileOf

def get (t : TileOf α) (i j : Nat) : α := t.data[i * t.cols + j]!

/-- The `rows × cols` tile with entry `(i, j)` equal to `f i j`, row-major. -/
def ofFn (rows cols : Nat) (f : Nat → Nat → α) : TileOf α :=
  ⟨rows, cols, Array.ofFn (n := rows * cols) fun k => f (k.val / cols) (k.val % cols)⟩

/-- One dimension of a numpy broadcast. -/
def bdim (a b : Nat) : Option Nat :=
  if a == b then some a else if a == 1 then some b else if b == 1 then some a else none

/-- Entry `(i, j)` of `t` broadcast to a larger shape. -/
def bget (t : TileOf α) (i j : Nat) : α :=
  t.get (if t.rows == 1 then 0 else i) (if t.cols == 1 then 0 else j)

def zipWith (f : α → α → α) (a b : TileOf α) : Except String (TileOf α) :=
  match bdim a.rows b.rows, bdim a.cols b.cols with
  | some r, some c => .ok (ofFn r c fun i j => f (a.bget i j) (b.bget i j))
  | _, _ => .error s!"cannot broadcast {a.rows}×{a.cols} with {b.rows}×{b.cols}"

def map (f : α → α) (a : TileOf α) : TileOf α := ⟨a.rows, a.cols, a.data.map f⟩

/-- `Σ l < len, f l`, from `l = 0` upwards. -/
def sumTo (len : Nat) (f : Nat → α) : α :=
  (List.range len).foldl (fun acc l => acc + f l) Scalar.zero

def dot (a b : TileOf α) : Except String (TileOf α) :=
  if a.cols != b.rows then .error s!"dot of {a.rows}×{a.cols} and {b.rows}×{b.cols}" else
  .ok (ofFn a.rows b.cols fun i j => sumTo a.cols fun l => a.get i l * b.get l j)

def dotT (a b : TileOf α) : Except String (TileOf α) :=
  if a.cols != b.cols then .error s!"dotT of {a.rows}×{a.cols} and {b.rows}×{b.cols}" else
  .ok (ofFn a.rows b.rows fun i j => sumTo a.cols fun l => a.get i l * b.get j l)

def rowFold (f : α → α → α) (init : α) (a : TileOf α) : TileOf α :=
  ofFn a.rows 1 fun i _ => (List.range a.cols).foldl (fun acc j => f acc (a.get i j)) init

end TileOf

def BinOp.eval : BinOp → α → α → α
  | .add => (· + ·) | .sub => (· - ·) | .mul => (· * ·) | .div => (· / ·)
  | .max => fun a b => if Scalar.lt a b then b else a
  | .min => fun a b => if Scalar.lt b a then b else a

def UnOp.eval : UnOp → α → α
  | .exp => Scalar.exp
  | .relu => fun x => if Scalar.lt x Scalar.zero then Scalar.zero else x
  | .sqrt => Scalar.sqrt

/-! ## Running a kernel -/

/-- What a program sees: its ids, the sizes and scalars it was launched with,
its loop counters and its tiles. -/
structure EnvOf (α : Type) where
  pids : List Nat
  sizes : List (String × Nat)
  scalars : List (String × α)
  counters : List (String × Nat) := []
  tiles : List (String × TileOf α) := []

abbrev Env := EnvOf Float

/-- Matrices by parameter name. -/
abbrev MemOf (α : Type) := List (String × MatOf α)
abbrev Mem := MemOf Float

def lookup {β : Type} (what : String) (xs : List (String × β)) (k : String) : Except String β :=
  match xs.lookup k with
  | some v => .ok v
  | none => .error s!"unknown {what} {k}"

def MemOf.set (m : MemOf α) (k : String) (v : MatOf α) : MemOf α :=
  m.map fun p => if p.1 == k then (k, v) else p

def IExpr.eval (env : EnvOf α) : IExpr → Except String Nat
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
def Block.loadFrom (m : MatOf α) (r0 c0 br bc : Nat) : TileOf α :=
  TileOf.ofFn br bc fun i j => m.read (r0 + i) (c0 + j)

/-- The lanes of an `r × c` tile, row by row. -/
def lanes (r c : Nat) : List (Nat × Nat) :=
  (List.range r).flatMap fun i => (List.range c).map fun j => (i, j)

/-- Store a tile into a block, lane by lane in row-major order, masked. -/
def Block.storeInto (m : MatOf α) (r0 c0 : Nat) (t : TileOf α) : MatOf α :=
  (lanes t.rows t.cols).foldl (fun m (i, j) => m.write (r0 + i) (c0 + j) (t.get i j)) m

def FExpr.eval (env : EnvOf α) (mem : MemOf α) : FExpr → Except String (TileOf α)
  | .var x => lookup "tile" env.tiles x
  | .scalar x => return ⟨1, 1, #[← lookup "scalar" env.scalars x]⟩
  | .full r c v => .ok (TileOf.ofFn r c fun _ _ => Scalar.ofFloat v)
  | .load b => do
    let m ← lookup "matrix" mem b.mat
    return Block.loadFrom m (← b.r0.eval env) (← b.c0.eval env) b.br b.bc
  | .bin op a b => do TileOf.zipWith op.eval (← a.eval env mem) (← b.eval env mem)
  | .un op a => return TileOf.map op.eval (← a.eval env mem)
  | .dot a b => do TileOf.dot (← a.eval env mem) (← b.eval env mem)
  | .dotT a b => do TileOf.dotT (← a.eval env mem) (← b.eval env mem)
  | .trans a => do
    let t ← a.eval env mem
    return TileOf.ofFn t.cols t.rows fun i j => t.get j i
  | .rowMax a => return TileOf.rowFold BinOp.max.eval (Scalar.ofFloat (-Float.inf)) (← a.eval env mem)
  | .rowSum a => return TileOf.rowFold (· + ·) Scalar.zero (← a.eval env mem)
  | .maskCols c0 lim fill a => do
    let t ← a.eval env mem
    let c0 ← c0.eval env
    let lim ← lim.eval env
    return TileOf.ofFn t.rows t.cols fun i j => if c0 + j < lim then t.get i j else Scalar.ofFloat fill

def setTile (env : EnvOf α) (x : String) (t : TileOf α) : EnvOf α :=
  { env with tiles := (x, t) :: env.tiles.filter (·.1 != x) }

mutual
/-- One statement. A loop `for i in range(lo, hi, step)` runs its body for
`i = lo + t * step`, `t < cdiv (hi - lo) step`: every `i` with `lo ≤ i < hi`
on the step, as `while i < hi` would. -/
def Stmt.exec : Stmt → EnvOf α → MemOf α → Except String (EnvOf α × MemOf α)
  | .set x e, env, mem => do return (setTile env x (← e.eval env mem), mem)
  | .store b e, env, mem => do
    let t ← e.eval env mem
    if t.rows != b.br || t.cols != b.bc then
      throw s!"store of a {t.rows}×{t.cols} tile into a {b.br}×{b.bc} block of {b.mat}"
    let m ← lookup "matrix" mem b.mat
    return (env, mem.set b.mat (Block.storeInto m (← b.r0.eval env) (← b.c0.eval env) t))
  | .loop i lo hi step body, env, mem => do
    if step == 0 then throw "loop with step 0"
    let lo ← lo.eval env
    let hi ← hi.eval env
    (List.range (TileProof.cdiv (hi - lo) step)).foldlM (fun (env, mem) t => do
      let (env', mem') ← Stmt.execList body { env with counters := (i, lo + t * step) :: env.counters } mem
      return ({ env' with counters := env.counters }, mem')) (env, mem)

def Stmt.execList : List Stmt → EnvOf α → MemOf α → Except String (EnvOf α × MemOf α)
  | [], env, mem => pure (env, mem)
  | s :: ss, env, mem => do
    let (env, mem) ← s.exec env mem
    Stmt.execList ss env mem
end

/-- An argument at launch. -/
inductive ArgOf (α : Type) where
  | mat (m : MatOf α)
  | size (n : Nat)
  | scalar (x : α)

abbrev Arg := ArgOf Float

def Arg.mat (m : Mat) : Arg := ArgOf.mat m
def Arg.size (n : Nat) : Arg := ArgOf.size n
def Arg.scalar (x : Float) : Arg := ArgOf.scalar x

/-- The launch grid for the given sizes. -/
def Kernel.gridFor (k : Kernel) (sizes : List (String × Nat)) : Except String (Nat × Nat) := do
  let env : Env := { pids := [], sizes, scalars := [] }
  return (← k.grid.1.eval env, ← k.grid.2.eval env)

/-- Every program of a `g0 × g1` grid, in order. -/
def runGrid (body : List Stmt) (env0 : EnvOf α) (g0 g1 : Nat) (mem : MemOf α) :
    Except String (MemOf α) :=
  (List.range g0).foldlM (fun mem p0 =>
    (List.range g1).foldlM (fun mem p1 => do
      let (_, mem') ← Stmt.execList body { env0 with pids := [p0, p1] } mem
      return mem') mem) mem

/-- Run every program of the kernel's grid, in order. Checks the arguments
against the kernel's parameters and each matrix's shape against the sizes it
declares. Returns the matrices afterwards, by parameter name. -/
def Kernel.run (k : Kernel) (args : List (ArgOf α)) : Except String (MemOf α) := do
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
  let env0 : EnvOf α := { pids := [0, 0], sizes, scalars }
  let grid ← k.gridFor sizes
  let mem : MemOf α ← (k.mats.zip (args.take nm)).mapM fun
    | (p, .mat m) => do
      let r ← p.rows.eval env0
      let c ← p.cols.eval env0
      if m.rows != r || m.cols != c then
        throw s!"{k.name}: {p.name} is {m.rows}×{m.cols}, the kernel expects {r}×{c}"
      pure (p.name, m)
    | (p, _) => throw s!"{k.name}: argument {p.name} should be a matrix"
  runGrid k.body env0 grid.1 grid.2 mem

end TileProof
