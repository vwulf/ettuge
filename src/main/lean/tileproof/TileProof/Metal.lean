import TileProof.IR

/-!
# Printing Metal Shading Language

Triton has no Metal backend, so for Apple GPUs (roadmap phase T8) tileproof
prints Metal Shading Language (MSL) itself, from the same tile IR the Triton
and TTIR printers read. The IR stays the shared layer, with one printer per
target.

**One threadgroup per program.** A launch of grid `(g0, g1)` dispatches
`g0 × g1` threadgroups; `pid 0` and `pid 1` are the threadgroup's position in
the grid. Inside a program, the threads of the group share the work of every
tile operation: each operation is one loop over the lanes of its result,
thread `tid` taking lanes `tid, tid + nt, …`, followed by a threadgroup barrier.
So every operation sees all of its operands written, and the result does not
depend on how many threads the group has. With one thread it is the
interpreter's sequential order exactly.

**Tiles live in threadgroup memory**, one array per tile, so any lane can read
any other's entries (a `dot`, a transpose, a row reduction). A tile the kernel
binds gets an array of its own; the temporaries of one statement are numbered
from zero, and the `k`-th temporary of every statement shares one array, sized
for the largest. The printer adds up the arrays and refuses a kernel that needs
more than `maxThreadgroupFloats` (32 KiB, the threadgroup memory of every Apple
GPU from the M1 on).

A block access prints the address and the mask of `Mat.read`
(`TileProof.Interp`), as the other printers do:

```
r = r0 + i; c = c0 + j;
t[e] = (r < ROWS && c < COLS) ? x_ptr[r * COLS + c] : 0.0f;
```

so the bounds theorem `offset_lt` is about the printed kernel too; a store
writes only where the same mask holds, then waits on a device-memory barrier so
a later load in the program sees it.

Every other operation is written as the interpreter evaluates it: sums run from
the first index upwards, `max` is `a < b ? b : a` and `relu` is
`x < 0 ? 0 : x` (so infinities and the masked `-∞` padding behave the same).
Tiles are `float`: Metal has no 64-bit floating point.

Arguments: each matrix `x` is `device float* x_ptr`, at buffer index `i` for
the `i`-th matrix; the sizes are one `constant uint*` buffer after the
matrices, the float scalars one `constant float*` buffer after that. Indices
are `uint`, so matrices are limited to 2³² entries.

Core Lean only. `TileProofMetal.Run` compiles the printed source with Metal's
runtime compiler and launches it from Lean.
-/

namespace TileProof.Metal

open TileProof

/-- Threadgroup memory every Apple GPU from the M1 on has, in floats (32 KiB). -/
def maxThreadgroupFloats : Nat := 8192

/-- Threads per threadgroup the launcher uses. Any number is correct; this one
fills a SIMD group eight times over. -/
def threadsPerGroup : Nat := 256

/-- An MSL float literal, exact: `±INFINITY`, `NAN`, an integer, or else the
float's 32-bit pattern. -/
def floatLit (v : Float) : String :=
  if v.isNaN then "NAN"
  else if v == Float.inf then "INFINITY"
  else if v == -Float.inf then "(-INFINITY)"
  else if v == v.floor && v.abs < 16777216 then
    s!"{if v < 0 then "-" else ""}{v.abs.toUInt64}.0f"
  else
    -- Round to the nearest float the way the host does, then print its bits.
    s!"as_type<float>({v.toFloat32.toBits}u)"

/-- Words a kernel's names must not be printed as. Names starting with `_` are
the printer's own (`_e`, `_i`, `_t3`, …), and the DSL's names never do. -/
def reserved : List String :=
  ["auto", "bool", "break", "case", "char", "class", "const", "constant", "continue",
   "default", "delete", "device", "do", "double", "else", "enum", "extern", "false",
   "float", "for", "fragment", "goto", "half", "if", "int", "kernel", "long", "metal",
   "namespace", "new", "operator", "private", "public", "register", "return", "short",
   "signed", "sizeof", "static", "struct", "switch", "template", "this", "thread",
   "threadgroup", "true", "typedef", "typename", "uint", "union", "unsigned", "using",
   "vertex", "void", "volatile", "while", "exp", "sqrt", "max", "min", "abs", "fma",
   "sz", "sc", "pid", "tid", "nt"]

def ident (s : String) : String := if reserved.contains s then s ++ "_" else s

def _root_.TileProof.IExpr.msl : IExpr → String
  | .lit n => s!"{n}u"
  | .size n => ident n
  | .pid a => if a == 0 then "_pid.x" else "_pid.y"
  | .var n => ident n
  | .add a b => s!"({a.msl} + {b.msl})"
  | .mul a b => s!"({a.msl} * {b.msl})"
  | .cdiv a b => s!"(({a.msl} + {b.msl} - 1u) / {b.msl})"

/-- A tile the printer can read: an array in threadgroup memory, or a float
scalar (a `1 × 1` tile). -/
structure Val where
  /-- The array's name, or the scalar's. -/
  name : String
  rows : Nat
  cols : Nat
  isScalar : Bool := false

/-- Entry `(i, j)` of `v` broadcast to the lane `(_i, _j)`: index `0` along a
dimension of size one, as numpy does. -/
def Val.at (v : Val) : String :=
  if v.isScalar then v.name else
  let i := if v.rows == 1 then "0u" else "_i"
  let j := if v.cols == 1 then "0u" else "_j"
  if v.cols == 1 then s!"{v.name}[{i}]" else s!"{v.name}[{i} * {v.cols}u + {j}]"

structure St where
  lines : Array String := #[]
  indent : Nat := 1
  /-- Bound tiles: name, array and shape. -/
  tiles : List (String × Val) := []
  /-- Array sizes, in floats: bound tiles, by array name. -/
  tileArrays : Array (String × Nat) := #[]
  /-- The largest size the `k`-th temporary of a statement has needed. -/
  temps : Array Nat := #[]
  /-- The next temporary of the current statement. -/
  nextTemp : Nat := 0

abbrev M := StateT St (Except String)

def emit (line : String) : M Unit :=
  modify fun s => { s with lines := s.lines.push ("".pushn ' ' (4 * s.indent) ++ line) }

/-- A fresh temporary of `r × c` floats for the current statement. -/
def temp (r c : Nat) : M Val := do
  let s ← get
  let k := s.nextTemp
  let temps := if k < s.temps.size then s.temps.modify k (max (r * c)) else s.temps.push (r * c)
  set { s with temps, nextTemp := k + 1 }
  return { name := s!"_t{k}", rows := r, cols := c }

def barrier : M Unit := emit "threadgroup_barrier(mem_flags::mem_threadgroup);"

/-- `out[e] = rhs` for every lane `e = (_i, _j)` of `out`, shared out over the
threads, then a barrier. -/
def lanes (out : Val) (rhs : String) : M Unit := do
  emit s!"for (uint _e = _tid; _e < {out.rows * out.cols}u; _e += _nt) \{"
  emit s!"    uint _i = _e / {out.cols}u; uint _j = _e % {out.cols}u; (void)_i; (void)_j;"
  emit s!"    {out.name}[_e] = {rhs};"
  emit "}"
  barrier

def bdim (a b : Nat) : Option Nat :=
  if a == b then some a else if a == 1 then some b else if b == 1 then some a else none

def binMsl (op : BinOp) (a b : String) : String :=
  match op with
  | .add => s!"{a} + {b}" | .sub => s!"{a} - {b}" | .mul => s!"{a} * {b}"
  | .div => s!"{a} / {b}"
  | .max => s!"({a} < {b} ? {b} : {a})"
  | .min => s!"({b} < {a} ? {b} : {a})"

/-- The row, column, bounds and address of lane `(_i, _j)` of a block. -/
def blockLane (mats : List MatArg) (b : Block) : Except String (String × String × String) := do
  let some m := mats.find? (·.name == b.mat) | throw s!"unknown matrix {b.mat}"
  let rows := m.rows.msl
  let cols := m.cols.msl
  return (s!"uint _r = {b.r0.msl} + _i; uint _c = {b.c0.msl} + _j;",
    s!"_r < {rows} && _c < {cols}", s!"{ident m.name}_ptr[_r * {cols} + _c]")

/-- Print an expression's operations; returns where its value is. -/
def _root_.TileProof.FExpr.msl (mats : List MatArg) : FExpr → M Val
  | .var x => do
    let some v := (← get).tiles.lookup x | throw s!"unknown tile {x}"
    return v
  | .scalar x => return { name := ident x, rows := 1, cols := 1, isScalar := true }
  | .full r c v => do
    let t ← temp r c
    lanes t (floatLit v)
    return t
  | .load b => do
    let t ← temp b.br b.bc
    let (rc, mask, addr) ← blockLane mats b
    emit s!"for (uint _e = _tid; _e < {b.br * b.bc}u; _e += _nt) \{"
    emit s!"    uint _i = _e / {b.bc}u; uint _j = _e % {b.bc}u;"
    emit s!"    {rc}"
    emit s!"    {t.name}[_e] = ({mask}) ? {addr} : 0.0f;"
    emit "}"
    barrier
    return t
  | .bin op a b => do
    let x ← a.msl mats
    let y ← b.msl mats
    let (some r, some c) := (bdim x.rows y.rows, bdim x.cols y.cols)
      | throw s!"cannot broadcast {x.rows}×{x.cols} with {y.rows}×{y.cols}"
    let t ← temp r c
    lanes t (binMsl op x.at y.at)
    return t
  | .un op a => do
    let x ← a.msl mats
    let t ← temp x.rows x.cols
    let v := x.at
    lanes t <| match op with
      | .exp => s!"precise::exp({v})"
      | .relu => s!"({v} < 0.0f ? 0.0f : {v})"
      | .sqrt => s!"precise::sqrt({v})"
    return t
  | .dot a b => do
    let x ← a.msl mats
    let y ← b.msl mats
    if x.cols != y.rows then throw s!"dot of {x.rows}×{x.cols} and {y.rows}×{y.cols}"
    let t ← temp x.rows y.cols
    emit s!"for (uint _e = _tid; _e < {x.rows * y.cols}u; _e += _nt) \{"
    emit s!"    uint _i = _e / {y.cols}u; uint _j = _e % {y.cols}u;"
    emit "    float _acc = 0.0f;"
    emit s!"    for (uint _l = 0; _l < {x.cols}u; _l++) _acc += {x.name}[_i * {x.cols}u + _l] * {y.name}[_l * {y.cols}u + _j];"
    emit s!"    {t.name}[_e] = _acc;"
    emit "}"
    barrier
    return t
  | .dotT a b => do
    let x ← a.msl mats
    let y ← b.msl mats
    if x.cols != y.cols then throw s!"dotT of {x.rows}×{x.cols} and {y.rows}×{y.cols}"
    let t ← temp x.rows y.rows
    emit s!"for (uint _e = _tid; _e < {x.rows * y.rows}u; _e += _nt) \{"
    emit s!"    uint _i = _e / {y.rows}u; uint _j = _e % {y.rows}u;"
    emit "    float _acc = 0.0f;"
    emit s!"    for (uint _l = 0; _l < {x.cols}u; _l++) _acc += {x.name}[_i * {x.cols}u + _l] * {y.name}[_j * {y.cols}u + _l];"
    emit s!"    {t.name}[_e] = _acc;"
    emit "}"
    barrier
    return t
  | .trans a => do
    let x ← a.msl mats
    let t ← temp x.cols x.rows
    lanes t s!"{x.name}[_j * {x.cols}u + _i]"
    return t
  | .rowMax a => rowFold mats a "(-INFINITY)" fun acc v => s!"({acc} < {v} ? {v} : {acc})"
  | .rowSum a => rowFold mats a "0.0f" fun acc v => s!"{acc} + {v}"
  | .maskCols c0 lim fill a => do
    let x ← a.msl mats
    let t ← temp x.rows x.cols
    lanes t s!"({c0.msl} + _j < {lim.msl}) ? {x.at} : {floatLit fill}"
    return t
where
  /-- One thread per row: `acc := f acc (a i j)` from `j = 0` upwards. -/
  rowFold (mats : List MatArg) (a : FExpr) (init : String) (f : String → String → String) :
      M Val := do
    let x ← a.msl mats
    let t ← temp x.rows 1
    emit s!"for (uint _i = _tid; _i < {x.rows}u; _i += _nt) \{"
    emit s!"    float _acc = {init};"
    emit s!"    for (uint _j = 0; _j < {x.cols}u; _j++) _acc = {f "_acc" s!"{x.name}[_i * {x.cols}u + _j]"};"
    emit s!"    {t.name}[_i] = _acc;"
    emit "}"
    barrier
    return t

/-- The array a bound tile lives in: its own, made the first time it is bound. -/
def tileArray (x : String) (r c : Nat) : M Val := do
  let s ← get
  if let some v := s.tiles.lookup x then
    if v.rows == r && v.cols == c then return v
  -- A new binding, or one with another shape: a fresh array.
  let name := s!"{ident x}_{s.tileArrays.size}"
  let v : Val := { name, rows := r, cols := c }
  set { s with tiles := (x, v) :: s.tiles.filter (·.1 != x),
               tileArrays := s.tileArrays.push (name, r * c) }
  return v

mutual
partial def _root_.TileProof.Stmt.msl (mats : List MatArg) : Stmt → M Unit
  | .set x e => do
    modify fun s => { s with nextTemp := 0 }
    emit s!"// {x} := …"
    let v ← e.msl mats
    let dst ← tileArray x v.rows v.cols
    if v.isScalar then lanes dst v.name
    else lanes dst s!"{v.name}[_e]"
  | .store b e => do
    modify fun s => { s with nextTemp := 0 }
    emit s!"// {b.mat}[…] := …"
    let v ← e.msl mats
    if v.rows != b.br || v.cols != b.bc then
      throw s!"store of a {v.rows}×{v.cols} tile into a {b.br}×{b.bc} block of {b.mat}"
    let (rc, mask, addr) ← blockLane mats b
    emit s!"for (uint _e = _tid; _e < {b.br * b.bc}u; _e += _nt) \{"
    emit s!"    uint _i = _e / {b.bc}u; uint _j = _e % {b.bc}u;"
    emit s!"    {rc}"
    emit s!"    if ({mask}) {addr} = {v.at};"
    emit "}"
    emit "threadgroup_barrier(mem_flags::mem_device | mem_flags::mem_threadgroup);"
  | .loop i lo hi step body => do
    if step == 0 then throw "loop with step 0"
    emit s!"for (uint {ident i} = {lo.msl}; {ident i} < {hi.msl}; {ident i} += {step}u) \{"
    modify fun s => { s with indent := s.indent + 1 }
    let saved := (← get).tiles
    Stmt.mslList mats body
    -- Tiles bound in the body don't escape it (the DSL checks); updated ones keep their arrays.
    modify fun s =>
      { s with indent := s.indent - 1, tiles := s.tiles.filter (fun p => saved.any (·.1 == p.1)) }
    emit "}"

partial def _root_.TileProof.Stmt.mslList (mats : List MatArg) (ss : List Stmt) : M Unit :=
  ss.forM (Stmt.msl mats)
end

/-- Floats of threadgroup memory the printed kernel declares. -/
def St.floats (s : St) : Nat :=
  s.tileArrays.foldl (fun n (_, k) => n + k) 0 + s.temps.foldl (· + ·) 0

/-- The kernel as one MSL `kernel` function, and the threadgroup memory it
declares, in floats. -/
def _root_.TileProof.Kernel.mslWithSize (k : Kernel) : Except String (String × Nat) := do
  let (_, st) ← (Stmt.mslList k.mats k.body).run {}
  if st.floats > maxThreadgroupFloats then
    throw s!"{k.name} needs {st.floats} floats of threadgroup memory; the limit is {maxThreadgroupFloats}"
  let nm := k.mats.length
  let params := (k.mats.zipIdx.map fun (m, i) => s!"device float* {ident m.name}_ptr [[buffer({i})]]") ++
    [s!"constant uint* _sz [[buffer({nm})]]", s!"constant float* _sc [[buffer({nm + 1})]]",
     "uint2 _pid [[threadgroup_position_in_grid]]", "uint _tid [[thread_index_in_threadgroup]]",
     "uint2 _ntg [[threads_per_threadgroup]]"]
  let mut out := s!"kernel void {k.name}(\n    {",\n    ".intercalate params}) \{\n"
  for (n, i) in k.sizes.zipIdx do
    out := out ++ s!"    const uint {ident n} = _sz[{i}];\n"
  for (n, i) in k.scalars.zipIdx do
    out := out ++ s!"    const float {ident n} = _sc[{i}];\n"
  out := out ++ "    const uint _nt = _ntg.x;\n    (void)_sc; (void)_sz; (void)_pid;\n"
  out := out ++ s!"    // {st.floats} floats ({st.floats * 4} bytes) of threadgroup memory\n"
  for (n, sz) in st.tileArrays do
    out := out ++ s!"    threadgroup float {n}[{sz}];\n"
  for (sz, i) in st.temps.toList.zipIdx do
    out := out ++ s!"    threadgroup float _t{i}[{sz}];\n"
  return (out ++ "\n".intercalate st.lines.toList ++ "\n}\n", st.floats)

def _root_.TileProof.Kernel.msl (k : Kernel) : Except String String :=
  return (← k.mslWithSize).1

def header : String :=
  "// Generated by tileproof (src/main/lean/tileproof). Do not edit.\n" ++
  "#include <metal_stdlib>\nusing namespace metal;\n\n"

/-- An MSL library with every kernel. -/
def moduleOf (ks : List Kernel) : Except String String := do
  let bodies ← ks.mapM Kernel.msl
  return header ++ "\n".intercalate bodies

end TileProof.Metal
