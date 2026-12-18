/-!
# The tile IR

A kernel in the style of Triton: one program per point of a launch grid, each
working on blocks (tiles) of a few matrices at a time. The IR is deliberately
small, the operations a transformer block's kernels need:

* integer expressions for program ids, sizes passed at launch and loop counters
  (`IExpr`);
* tile expressions (`FExpr`): masked block loads, elementwise arithmetic with
  numpy broadcasting, `exp`, `relu`, `sqrt`, transposes, matrix products (`dot`, and `dotT` for
  `a bᵀ`), row reductions and column masks;
* statements (`Stmt`): assignment, masked block stores and `for` loops over a
  range with a step.

**Memory is touched only through blocks.** A `Block` names a matrix argument,
a top-left corner and a block size, and every load and store through it is
masked by the matrix's own `rows × cols`. No kernel can form a raw address, so
the bounds theorem in `TileProof.Bounds` covers every kernel, at every shape:
see `Mat.read` and `Mat.write` in `TileProof.Interp`, whose array indexing the
type checker accepts only with that proof.

`TileProof.Interp` runs the IR in Lean, `TileProof.Triton` prints it as Triton
Python and `TileProof.Kernels` has the kernels.

Core Lean only.
-/

namespace TileProof

/-- Integer scalars. -/
inductive IExpr where
  /-- A literal. -/
  | lit (n : Nat)
  /-- A size argument passed at launch (`N`, `K`, …). -/
  | size (name : String)
  /-- `tl.program_id(axis)`. -/
  | pid (axis : Nat)
  /-- A loop counter. -/
  | var (name : String)
  | add (a b : IExpr)
  | mul (a b : IExpr)
  /-- `⌈a / b⌉`, for launch grids. -/
  | cdiv (a b : IExpr)
  deriving Repr, Inhabited, BEq

instance : Add IExpr := ⟨IExpr.add⟩
instance : Mul IExpr := ⟨IExpr.mul⟩
instance : OfNat IExpr n := ⟨IExpr.lit n⟩

/-- A matrix argument: `rows × cols`, row-major and contiguous. `rows` and `cols`
are built from literals and size arguments. -/
structure MatArg where
  name : String
  rows : IExpr
  cols : IExpr
  deriving Repr, Inhabited

/-- The block of matrix `mat` with rows `r0 … r0 + br - 1` and columns
`c0 … c0 + bc - 1`. Loads read `0` outside the matrix and stores skip it, which
is Triton's `mask=` with `other=0.0`. -/
structure Block where
  mat : String
  r0 : IExpr
  c0 : IExpr
  br : Nat
  bc : Nat
  deriving Repr, Inhabited

inductive BinOp where
  | add | sub | mul | div | max | min
  deriving Repr, Inhabited, BEq

inductive UnOp where
  | exp | relu | sqrt
  deriving Repr, Inhabited, BEq

/-- Tile expressions. Every tile is two-dimensional; a column of `m` values is
`m × 1`. -/
inductive FExpr where
  /-- A tile bound by `Stmt.set`. -/
  | var (name : String)
  /-- A float argument, as a `1 × 1` tile. -/
  | scalar (name : String)
  /-- `tl.full((r, c), v)`. -/
  | full (r c : Nat) (v : Float)
  /-- A masked block load. -/
  | load (b : Block)
  /-- Elementwise, broadcasting a dimension of size one as numpy does. -/
  | bin (op : BinOp) (a b : FExpr)
  | un (op : UnOp) (a : FExpr)
  /-- `a b` for `a : m × k`, `b : k × n`. -/
  | dot (a b : FExpr)
  /-- `a bᵀ` for `a : m × k`, `b : n × k`. -/
  | dotT (a b : FExpr)
  /-- The transpose: `m × n` to `n × m`. -/
  | trans (a : FExpr)
  /-- The maximum, or the sum, of each row: `m × n` to `m × 1`. -/
  | rowMax (a : FExpr)
  | rowSum (a : FExpr)
  /-- Entry `(i, j)` of `a` where `c0 + j < lim`, and `fill` elsewhere: how a
  softmax ignores the padding past the last key. -/
  | maskCols (c0 lim : IExpr) (fill : Float) (a : FExpr)
  deriving Repr, Inhabited

instance : Add FExpr := ⟨FExpr.bin .add⟩
instance : Sub FExpr := ⟨FExpr.bin .sub⟩
instance : Mul FExpr := ⟨FExpr.bin .mul⟩
instance : Div FExpr := ⟨FExpr.bin .div⟩
instance : Max FExpr := ⟨FExpr.bin .max⟩

inductive Stmt where
  /-- Bind (or rebind, inside a loop) a tile. -/
  | set (x : String) (e : FExpr)
  /-- Masked store of a `b.br × b.bc` tile. -/
  | store (b : Block) (e : FExpr)
  /-- `for i in range(lo, hi, step)`. -/
  | loop (i : String) (lo hi : IExpr) (step : Nat) (body : List Stmt)
  deriving Repr, Inhabited

/-- A kernel. Its parameters, in order: the matrices, then the sizes, then the
float scalars. `grid` is the launch grid, in terms of the sizes. -/
structure Kernel where
  name : String
  mats : List MatArg
  sizes : List String
  scalars : List String
  grid : IExpr × IExpr := (1, 1)
  body : List Stmt
  deriving Repr, Inhabited

/-- `⌈n / b⌉`, Triton's `cdiv`: the number of blocks of `b` that cover `n`. -/
def cdiv (n b : Nat) : Nat := (n + b - 1) / b

end TileProof
