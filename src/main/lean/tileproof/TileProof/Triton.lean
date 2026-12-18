import TileProof.IR

/-!
# Printing Triton

Each kernel becomes one `@triton.jit` function. Block sizes are literals in the
IR, so they are printed as literals; sizes and scalars are ordinary arguments,
and each matrix `x` is a pointer argument `x_ptr`. Float scalars are annotated
`tl.float64`.

A block access prints as

```
r = r0 + tl.arange(0, br)
c = c0 + tl.arange(0, bc)
tl.load(x_ptr + r[:, None] * COLS + c[None, :],
        mask=(r[:, None] < ROWS) & (c[None, :] < COLS), other=0.0)
```

with `ROWS × COLS` the matrix's declared shape: the address and the mask of
`Mat.read` (`TileProof.Interp`), so the bounds theorem `offset_lt` is about the
printed kernel too. Every other tile expression is bound to a fresh temporary,
one Triton operation per line.

Tiles are `tl.float64`, since the reference runs in Lean's 64-bit `Float`.

Core Lean only.
-/

namespace TileProof.Triton

open TileProof

/-- Python source for a float literal: `±inf`, `nan`, or an integer-valued
float. Lean prints other floats to six places, so they are refused rather than
printed inexactly; a kernel that needs one takes it as a scalar argument. -/
def floatLit (v : Float) : Except String String :=
  if v.isNaN then .ok "float(\"nan\")"
  else if v == Float.inf then .ok "float(\"inf\")"
  else if v == -Float.inf then .ok "float(\"-inf\")"
  else if v == v.floor && v.abs < 9007199254740992 then
    .ok s!"{if v < 0 then "-" else ""}{v.abs.toUInt64}.0"
  else .error s!"the literal {v} is not an integer; pass it as a scalar argument"

def _root_.TileProof.IExpr.py : IExpr → String
  | .lit n => toString n
  | .size n => n
  | .pid a => s!"tl.program_id({a})"
  | .var n => n
  | .add a b => s!"({a.py} + {b.py})"
  | .mul a b => s!"({a.py} * {b.py})"
  | .cdiv a b => s!"tl.cdiv({a.py}, {b.py})"

structure St where
  lines : Array String := #[]
  fresh : Nat := 0
  indent : Nat := 1
  /-- Tile shapes of the variables in scope. -/
  shapes : List (String × (Nat × Nat)) := []

abbrev M := StateT St (Except String)

def emit (line : String) : M Unit :=
  modify fun s => { s with lines := s.lines.push ("".pushn ' ' (4 * s.indent) ++ line) }

def freshName (pfx : String) : M String :=
  modifyGet fun s => (s!"_{pfx}{s.fresh}", { s with fresh := s.fresh + 1 })

/-- Bind `rhs`, of shape `sh`, to a fresh temporary. -/
def bind (rhs : String) (sh : Nat × Nat) : M (String × (Nat × Nat)) := do
  let t ← freshName "t"
  emit s!"{t} = {rhs}"
  return (t, sh)

def bdim (a b : Nat) : Option Nat :=
  if a == b then some a else if a == 1 then some b else if b == 1 then some a else none

/-- The address and mask of a block of matrix `m`, as Python expressions. -/
def blockAddr (mats : List MatArg) (b : Block) : M (String × String) := do
  let some m := mats.find? (·.name == b.mat) | throw s!"unknown matrix {b.mat}"
  let r ← freshName "r"
  let c ← freshName "c"
  emit s!"{r} = {b.r0.py} + tl.arange(0, {b.br})"
  emit s!"{c} = {b.c0.py} + tl.arange(0, {b.bc})"
  let rows := m.rows.py
  let cols := m.cols.py
  return (s!"{m.name}_ptr + {r}[:, None] * {cols} + {c}[None, :]",
    s!"({r}[:, None] < {rows}) & ({c}[None, :] < {cols})")

def binPy (op : BinOp) (a b : String) : String :=
  match op with
  | .add => s!"{a} + {b}" | .sub => s!"{a} - {b}" | .mul => s!"{a} * {b}"
  | .div => s!"{a} / {b}" | .max => s!"tl.maximum({a}, {b})"
  | .min => s!"tl.minimum({a}, {b})"

/-- Print an expression's operations; returns the name holding its value and its
shape. -/
def _root_.TileProof.FExpr.py (mats : List MatArg) : FExpr → M (String × (Nat × Nat))
  | .var x => do
    let some sh := (← get).shapes.lookup x | throw s!"unknown tile {x}"
    return (x, sh)
  | .scalar x => return (x, (1, 1))
  | .full r c v => do bind s!"tl.full(({r}, {c}), {← floatLit v}, tl.float64)" (r, c)
  | .load b => do
    let (addr, mask) ← blockAddr mats b
    bind s!"tl.load({addr}, mask={mask}, other=0.0)" (b.br, b.bc)
  | .bin op a b => do
    let (x, (ra, ca)) ← a.py mats
    let (y, (rb, cb)) ← b.py mats
    let (some r, some c) := (bdim ra rb, bdim ca cb)
      | throw s!"cannot broadcast {ra}×{ca} with {rb}×{cb}"
    bind (binPy op x y) (r, c)
  | .un op a => do
    let (x, sh) ← a.py mats
    match op with
    | .exp => bind s!"tl.exp({x})" sh
    | .relu => bind s!"tl.maximum({x}, 0.0)" sh
    | .sqrt => bind s!"tl.sqrt({x})" sh
  | .dot a b => do
    let (x, (m, k)) ← a.py mats
    let (y, (k', n)) ← b.py mats
    if k != k' then throw s!"dot of {m}×{k} and {k'}×{n}"
    bind s!"tl.dot({x}, {y})" (m, n)
  | .dotT a b => do
    let (x, (m, k)) ← a.py mats
    let (y, (n, k')) ← b.py mats
    if k != k' then throw s!"dotT of {m}×{k} and {n}×{k'}"
    bind s!"tl.dot({x}, tl.trans({y}))" (m, n)
  | .trans a => do
    let (x, (m, n)) ← a.py mats
    bind s!"tl.trans({x})" (n, m)
  | .rowMax a => do
    let (x, (m, _)) ← a.py mats
    bind s!"tl.max({x}, axis=1)[:, None]" (m, 1)
  | .rowSum a => do
    let (x, (m, _)) ← a.py mats
    bind s!"tl.sum({x}, axis=1)[:, None]" (m, 1)
  | .maskCols c0 lim fill a => do
    let (x, (m, n)) ← a.py mats
    bind s!"tl.where(({c0.py} + tl.arange(0, {n}))[None, :] < {lim.py}, {x}, {← floatLit fill})" (m, n)

mutual
partial def _root_.TileProof.Stmt.py (mats : List MatArg) : Stmt → M Unit
  | .set x e => do
    let (v, sh) ← e.py mats
    emit s!"{x} = {v}"
    modify fun s => { s with shapes := (x, sh) :: s.shapes.filter (·.1 != x) }
  | .store b e => do
    let (v, (r, c)) ← e.py mats
    if r != b.br || c != b.bc then
      throw s!"store of a {r}×{c} tile into a {b.br}×{b.bc} block of {b.mat}"
    let (addr, mask) ← blockAddr mats b
    emit s!"tl.store({addr}, {v}, mask={mask})"
  | .loop i lo hi step body => do
    emit s!"for {i} in range({lo.py}, {hi.py}, {step}):"
    modify fun s => { s with indent := s.indent + 1 }
    Stmt.pyList mats body
    modify fun s => { s with indent := s.indent - 1 }

partial def _root_.TileProof.Stmt.pyList (mats : List MatArg) (ss : List Stmt) : M Unit :=
  ss.forM (Stmt.py mats)
end

/-- The kernel as a `@triton.jit` function. -/
def _root_.TileProof.Kernel.py (k : Kernel) : Except String String := do
  -- Scalars are annotated, or Triton would pass a Python float as `fp32`.
  let params := k.mats.map (·.name ++ "_ptr") ++ k.sizes ++ k.scalars.map (· ++ ": tl.float64")
  let (_, st) ← (Stmt.pyList k.mats k.body).run {}
  let header := s!"@triton.jit\ndef {k.name}({", ".intercalate params}):\n"
  return header ++ "\n".intercalate st.lines.toList ++ "\n"

/-- A Python module with every kernel. -/
def moduleOf (ks : List Kernel) : Except String String := do
  let bodies ← ks.mapM Kernel.py
  return "# Generated by tileproof (src/main/lean/tileproof). Do not edit.\n" ++
    "import triton\nimport triton.language as tl\n\n\n" ++ "\n\n".intercalate bodies

end TileProof.Triton
