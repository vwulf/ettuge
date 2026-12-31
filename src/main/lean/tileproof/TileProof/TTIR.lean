import TileProof.IR

/-!
# Printing Triton IR

`TileProof.Triton` prints a kernel as Triton Python, which Triton's front end
turns into Triton IR (TTIR, an MLIR dialect) before it compiles it. This module
prints that IR directly: each kernel becomes an MLIR module holding one
`tt.func`, which `triton.compile("k.ttir", target=…)` takes from there to PTX
and a cubin. No Python is involved in what the kernel says.

The IR is pinned to **triton 3.9.0**: TTIR is Triton's internal format and its
syntax can change between releases.

Types: tiles are `tensor<R×C×f64>`, sizes and program ids `i32`, matrices
`!tt.ptr<f64>`, float scalars `f64`. A block access prints the address and the
mask of `Mat.read` (`TileProof.Interp`), as the Python printer does:

```
rows r = r0 + make_range(0, br)        tensor<br × 1 × i32> after expand_dims
cols c = c0 + make_range(0, bc)        tensor<1 × bc × i32>
mask   = (r < ROWS) & (c < COLS)       broadcast to br × bc
ptrs   = x_ptr + (r * COLS + c)        tt.addptr
```

so the bounds theorem `offset_lt` is about the printed kernel too.

Float constants are printed as their 64 bits (`0x3FF0000000000000`), which
MLIR reads back exactly, so unlike the Python printer this one takes any float
literal. A `for` loop is an `scf.for` over `i32`; the tiles a loop body updates
that were bound before the loop are its `iter_args`, and tiles bound inside the
body stay inside it (the DSL already checks that they don't escape).

Every value gets a numbered name (`%12`); arguments keep the kernel's names
(`%x_ptr`, `%N`, `%scale`), so the two never collide.

Core Lean only.
-/

namespace TileProof.TTIR

open TileProof

/-- 64 bits as 16 hexadecimal digits. -/
def hex64 (b : UInt64) : String :=
  let digits := "0123456789ABCDEF".toList
  String.ofList <| (List.range 16).reverse.map fun i =>
    digits[((b >>> (4 * i).toUInt64) &&& 15).toNat]!

/-- A float as an MLIR literal: its bits, read back exactly. -/
def floatLit (v : Float) : String := "0x" ++ hex64 v.toBits

/-- Kernel, matrix, size and scalar names become MLIR names: letters, digits and
`_`, not starting with a digit. -/
def validName (s : String) : Bool :=
  match s.toList with
  | [] => false
  | c :: cs => (c.isAlpha || c == '_') && cs.all fun c => c.isAlphanum || c == '_'

def checkName (what s : String) : Except String Unit :=
  if validName s then .ok () else .error s!"the {what} name {s} is not a valid MLIR name"

/-- `tensor<2x3xf64>`, `tensor<16xi32>`. -/
def tensorTy (dims : List Nat) (elt : String) : String :=
  s!"tensor<{"x".intercalate (dims.map toString ++ [elt])}>"

def f64T (r c : Nat) : String := tensorTy [r, c] "f64"

def ptrT (r c : Nat) : String := tensorTy [r, c] "!tt.ptr<f64>"

/-- A tile in scope: the value holding it and its shape. -/
structure TileV where
  v : String
  rows : Nat
  cols : Nat

structure St where
  lines : Array String := #[]
  fresh : Nat := 0
  indent : Nat := 2
  /-- Loop counters in scope, as `i32` values. -/
  counters : List (String × String) := []
  /-- Tiles in scope. -/
  tiles : List (String × TileV) := []

abbrev M := StateT St (Except String)

def emit (line : String) : M Unit :=
  modify fun s => { s with lines := s.lines.push ("".pushn ' ' (2 * s.indent) ++ line) }

def fresh : M String :=
  modifyGet fun s => (s!"%{s.fresh}", { s with fresh := s.fresh + 1 })

/-- Emit `%n = rhs` for a fresh `%n`. -/
def op (rhs : String) : M String := do
  let v ← fresh
  emit s!"{v} = {rhs}"
  return v

def constI32 (n : Nat) : M String := do
  if n ≥ 2 ^ 31 then throw s!"the literal {n} does not fit in i32"
  op s!"arith.constant {n} : i32"

/-- An integer expression as an `i32` value. -/
def iexpr : IExpr → M String
  | .lit n => constI32 n
  | .size n => return s!"%{n}"
  | .pid a => do
    let axis ← match a with
      | 0 => pure "x" | 1 => pure "y" | 2 => pure "z"
      | _ => throw s!"no program id on axis {a}"
    op s!"tt.get_program_id {axis} : i32"
  | .var n => do
    let some v := (← get).counters.lookup n | throw s!"unknown loop counter {n}"
    return v
  | .add a b => do
    let x ← iexpr a
    let y ← iexpr b
    op s!"arith.addi {x}, {y} : i32"
  | .mul a b => do
    let x ← iexpr a
    let y ← iexpr b
    op s!"arith.muli {x}, {y} : i32"
  | .cdiv a b => do
    let x ← iexpr a
    let y ← iexpr b
    let one ← constI32 1
    let s ← op s!"arith.addi {x}, {y} : i32"
    let s ← op s!"arith.subi {s}, {one} : i32"
    op s!"arith.divsi {s}, {y} : i32"

/-- `v`, of shape `from`, broadcast to `to` (dimensions of size one stretch). -/
def bcast (v : String) (elt : String) (fr to : Nat × Nat) : M String :=
  if fr == to then return v
  else op s!"tt.broadcast {v} : {tensorTy [fr.1, fr.2] elt} -> {tensorTy [to.1, to.2] elt}"

def splat (v : String) (scalarTy : String) (dims : List Nat) (elt : String) : M String :=
  op s!"tt.splat {v} : {scalarTy} -> {tensorTy dims elt}"

/-- `s + [0, 1, …, n - 1]` as `tensor<n×i32>`. -/
def range (s : String) (n : Nat) : M String := do
  let r ← op s!"tt.make_range \{end = {n} : i32, start = 0 : i32} : {tensorTy [n] "i32"}"
  let s ← splat s "i32" [n] "i32"
  op s!"arith.addi {s}, {r} : {tensorTy [n] "i32"}"

/-- The pointers and the mask of a block of a matrix: what `Mat.read` and
`Mat.write` compute, lane by lane. -/
def blockAddr (mats : List MatArg) (b : Block) : M (String × String) := do
  let some m := mats.find? (·.name == b.mat) | throw s!"unknown matrix {b.mat}"
  let (br, bc) := (b.br, b.bc)
  if br == 0 || bc == 0 then throw s!"an empty block of {b.mat}"
  let r ← range (← iexpr b.r0) br
  let r ← op s!"tt.expand_dims {r} \{axis = 1 : i32} : {tensorTy [br] "i32"} -> {tensorTy [br, 1] "i32"}"
  let c ← range (← iexpr b.c0) bc
  let c ← op s!"tt.expand_dims {c} \{axis = 0 : i32} : {tensorTy [bc] "i32"} -> {tensorTy [1, bc] "i32"}"
  let rows ← iexpr m.rows
  let cols ← iexpr m.cols
  -- mask = (r < rows) & (c < cols)
  let rowsS ← splat rows "i32" [br, 1] "i32"
  let rm ← op s!"arith.cmpi slt, {r}, {rowsS} : {tensorTy [br, 1] "i32"}"
  let colsS ← splat cols "i32" [1, bc] "i32"
  let cm ← op s!"arith.cmpi slt, {c}, {colsS} : {tensorTy [1, bc] "i32"}"
  let rm ← bcast rm "i1" (br, 1) (br, bc)
  let cm ← bcast cm "i1" (1, bc) (br, bc)
  let mask ← op s!"arith.andi {rm}, {cm} : {tensorTy [br, bc] "i1"}"
  -- ptrs = x_ptr + (r * cols + c)
  let colsR ← splat cols "i32" [br, 1] "i32"
  let ro ← op s!"arith.muli {r}, {colsR} : {tensorTy [br, 1] "i32"}"
  let ro ← bcast ro "i32" (br, 1) (br, bc)
  let co ← bcast c "i32" (1, bc) (br, bc)
  let off ← op s!"arith.addi {ro}, {co} : {tensorTy [br, bc] "i32"}"
  let base ← splat s!"%{m.name}_ptr" "!tt.ptr<f64>" [br, bc] "!tt.ptr<f64>"
  let ptrs ← op s!"tt.addptr {base}, {off} : {ptrT br bc}, {tensorTy [br, bc] "i32"}"
  return (ptrs, mask)

/-- An `r × c` tile of one float. -/
def full (r c : Nat) (v : Float) : M String :=
  op s!"arith.constant dense<{floatLit v}> : {f64T r c}"

def bdim (a b : Nat) : Option Nat :=
  if a == b then some a else if a == 1 then some b else if b == 1 then some a else none

def binOp : BinOp → String
  | .add => "arith.addf" | .sub => "arith.subf" | .mul => "arith.mulf"
  | .div => "arith.divf" | .max => "arith.maxnumf" | .min => "arith.minnumf"

/-- `a b` for `a : m × k`, `b : k × n`, accumulating into zeros. -/
def dot (a b : String) (m k n : Nat) : M String := do
  let z ← full m n 0
  op s!"tt.dot {a}, {b}, {z} : {f64T m k} * {f64T k n} -> {f64T m n}"

/-- Reduce each row of an `m × n` tile with `combine` (`arith.addf`,
`arith.maxnumf`), giving `m × 1`. -/
def rowReduce (combine : String) (x : String) (m n : Nat) : M String := do
  let r ← fresh
  let a ← fresh
  let b ← fresh
  let c ← fresh
  emit s!"{r} = \"tt.reduce\"({x}) <\{axis = 1 : i32}> (\{"
  emit s!"^bb0({a}: f64, {b}: f64):"
  emit s!"  {c} = {combine} {a}, {b} : f64"
  emit s!"  tt.reduce.return {c} : f64"
  emit s!"}) : ({f64T m n}) -> {tensorTy [m] "f64"}"
  op s!"tt.expand_dims {r} \{axis = 1 : i32} : {tensorTy [m] "f64"} -> {f64T m 1}"

/-- Print an expression's operations; returns the value holding it and its
shape. -/
def fexpr (mats : List MatArg) : FExpr → M TileV
  | .var x => do
    let some t := (← get).tiles.lookup x | throw s!"unknown tile {x}"
    return t
  | .scalar x => return ⟨← splat s!"%{x}" "f64" [1, 1] "f64", 1, 1⟩
  | .full r c v => return ⟨← full r c v, r, c⟩
  | .load b => do
    let (ptrs, mask) ← blockAddr mats b
    let other ← full b.br b.bc 0
    let v ← op s!"tt.load {ptrs}, {mask}, {other} : {ptrT b.br b.bc}"
    return ⟨v, b.br, b.bc⟩
  | .bin o a b => do
    let x ← fexpr mats a
    let y ← fexpr mats b
    let (some r, some c) := (bdim x.rows y.rows, bdim x.cols y.cols)
      | throw s!"cannot broadcast {x.rows}×{x.cols} with {y.rows}×{y.cols}"
    let xv ← bcast x.v "f64" (x.rows, x.cols) (r, c)
    let yv ← bcast y.v "f64" (y.rows, y.cols) (r, c)
    return ⟨← op s!"{binOp o} {xv}, {yv} : {f64T r c}", r, c⟩
  | .un o a => do
    let x ← fexpr mats a
    let ty := f64T x.rows x.cols
    let v ← match o with
      | .exp => op s!"math.exp {x.v} : {ty}"
      | .sqrt => op s!"math.sqrt {x.v} : {ty}"
      | .relu => do
        let z ← full x.rows x.cols 0
        op s!"arith.maxnumf {x.v}, {z} : {ty}"
    return { x with v }
  | .dot a b => do
    let x ← fexpr mats a
    let y ← fexpr mats b
    if x.cols != y.rows then throw s!"dot of {x.rows}×{x.cols} and {y.rows}×{y.cols}"
    return ⟨← dot x.v y.v x.rows x.cols y.cols, x.rows, y.cols⟩
  | .dotT a b => do
    let x ← fexpr mats a
    let y ← fexpr mats b
    if x.cols != y.cols then throw s!"dotT of {x.rows}×{x.cols} and {y.rows}×{y.cols}"
    let yt ← op s!"tt.trans {y.v} \{order = array<i32: 1, 0>} : {f64T y.rows y.cols} -> {f64T y.cols y.rows}"
    return ⟨← dot x.v yt x.rows x.cols y.rows, x.rows, y.rows⟩
  | .trans a => do
    let x ← fexpr mats a
    let v ← op s!"tt.trans {x.v} \{order = array<i32: 1, 0>} : {f64T x.rows x.cols} -> {f64T x.cols x.rows}"
    return ⟨v, x.cols, x.rows⟩
  | .rowMax a => do
    let x ← fexpr mats a
    return ⟨← rowReduce "arith.maxnumf" x.v x.rows x.cols, x.rows, 1⟩
  | .rowSum a => do
    let x ← fexpr mats a
    return ⟨← rowReduce "arith.addf" x.v x.rows x.cols, x.rows, 1⟩
  | .maskCols c0 lim fill a => do
    let x ← fexpr mats a
    let (m, n) := (x.rows, x.cols)
    let c ← range (← iexpr c0) n
    let c ← op s!"tt.expand_dims {c} \{axis = 0 : i32} : {tensorTy [n] "i32"} -> {tensorTy [1, n] "i32"}"
    let limS ← splat (← iexpr lim) "i32" [1, n] "i32"
    let keep ← op s!"arith.cmpi slt, {c}, {limS} : {tensorTy [1, n] "i32"}"
    let keep ← bcast keep "i1" (1, n) (m, n)
    let f ← full m n fill
    let v ← op s!"arith.select {keep}, {x.v}, {f} : {tensorTy [m, n] "i1"}, {f64T m n}"
    return ⟨v, m, n⟩

/-- The tiles a statement list assigns with `t := e` or `let t := e`, nested
loops included, in order of first assignment. -/
partial def assigned : List Stmt → List String
  | [] => []
  | s :: ss =>
    let here := match s with
      | .set x _ => [x]
      | .store .. => []
      | .loop _ _ _ _ body => assigned body
    let rest := assigned ss
    here ++ rest.filter (!here.contains ·)

mutual
partial def stmt (mats : List MatArg) : Stmt → M Unit
  | .set x e => do
    let t ← fexpr mats e
    modify fun s => { s with tiles := (x, t) :: s.tiles.filter (·.1 != x) }
  | .store b e => do
    let t ← fexpr mats e
    if t.rows != b.br || t.cols != b.bc then
      throw s!"store of a {t.rows}×{t.cols} tile into a {b.br}×{b.bc} block of {b.mat}"
    let (ptrs, mask) ← blockAddr mats b
    emit s!"tt.store {ptrs}, {t.v}, {mask} : {ptrT b.br b.bc}"
  | .loop i lo hi step body => do
    if step == 0 then throw "loop with step 0"
    let lo ← iexpr lo
    let hi ← iexpr hi
    let st ← constI32 step
    let outer ← get
    -- Loop-carried: tiles in scope before the loop that the body updates.
    let carried := (assigned body).filterMap fun x => (outer.tiles.lookup x).map (x, ·)
    let res ← fresh
    let iv ← fresh
    let args ← carried.mapM fun _ => fresh
    let tys := carried.map fun (_, t) => f64T t.rows t.cols
    let inits := (args.zip carried).map fun (a, (_, t)) => s!"{a} = {t.v}"
    let resPart := match carried.length with
      | 0 => "" | 1 => s!"{res} = " | n => s!"{res}:{n} = "
    let iterPart := if carried.isEmpty then ""
      else s!" iter_args({", ".intercalate inits}) -> ({", ".intercalate tys})"
    emit s!"{resPart}scf.for {iv} = {lo} to {hi} step {st}{iterPart} : i32 \{"
    modify fun s => { s with
      indent := s.indent + 1
      counters := (i, iv) :: s.counters
      tiles := (args.zip carried).map (fun (a, (x, t)) => (x, { t with v := a })) ++ s.tiles }
    stmts mats body
    let inner ← get
    let yields ← carried.mapM fun (x, t) => do
      let some t' := inner.tiles.lookup x | throw s!"unknown tile {x}"
      if t'.rows != t.rows || t'.cols != t.cols then
        throw s!"the loop changes the shape of {x} from {t.rows}×{t.cols} to {t'.rows}×{t'.cols}"
      return t'.v
    emit (if carried.isEmpty then "scf.yield"
      else s!"scf.yield {", ".intercalate yields} : {", ".intercalate tys}")
    let results := match carried.length with
      | 1 => [res]
      | _ => (List.range carried.length).map fun k => s!"{res}#{k}"
    let updated : List (String × String) := (carried.map (·.1)).zip results
    -- After the loop: the outer scope, with the carried tiles updated.
    modify fun inner => { inner with
      indent := outer.indent
      counters := outer.counters
      tiles := outer.tiles.map fun (p : String × TileV) =>
        match updated.lookup p.1 with
        | some r => (p.1, { p.2 with v := r })
        | none => p }
    emit "}"

partial def stmts (mats : List MatArg) (ss : List Stmt) : M Unit :=
  ss.forM (stmt mats)
end

/-- The kernel as an MLIR module with one `tt.func`, for triton 3.9.0. With
`aligned`, pointers and sizes carry the promise of `Variant.aligned`. -/
def _root_.TileProof.Kernel.ttir (k : Kernel) (aligned : Bool := false) : Except String String := do
  checkName "kernel" k.name
  for m in k.mats do checkName "matrix" m.name
  for s in k.sizes do checkName "size" s
  for s in k.scalars do checkName "scalar" s
  let hint := if aligned then " {tt.divisibility = 16 : i32}" else ""
  let params := k.mats.map (fun m : MatArg => s!"%{m.name}_ptr: !tt.ptr<f64>{hint}") ++
    k.sizes.map (fun s => s!"%{s}: i32{hint}") ++ k.scalars.map (fun s => s!"%{s}: f64")
  let (_, st) ← (stmts k.mats k.body).run {}
  return s!"// Generated by tileproof (src/main/lean/tileproof) for triton 3.9.0. Do not edit.\n" ++
    "module {\n" ++
    s!"  tt.func public @{k.name}({", ".intercalate params}) attributes \{noinline = false} \{\n" ++
    "\n".intercalate st.lines.toList ++ "\n    tt.return\n  }\n}\n"

/-! ## The same kernel in 32-bit floats

The kernels are printed and checked in `f64`. Speed on a GPU is mostly a matter
of `f32`, so each kernel also has an `f32` version: the same operations at the
narrower type, with each constant rounded to the nearest `f32`. Only the types
and constants change, and Triton's verifier refuses a module that mixes the two.
-/

/-- 32 bits as 8 hexadecimal digits. -/
def hex32 (b : UInt32) : String := String.ofList ((hex64 b.toUInt64).toList.drop 8)

/-- 16 hexadecimal digits as 64 bits. -/
def unhex64 (cs : List Char) : Option UInt64 :=
  if cs.length != 16 then none else
  cs.foldlM (init := (0 : UInt64)) fun acc c =>
    if c.isDigit then some (acc * 16 + (c.toNat - '0'.toNat).toUInt64)
    else if 'A' ≤ c && c ≤ 'F' then some (acc * 16 + (c.toNat - 'A'.toNat + 10).toUInt64)
    else none

/-- Each `f64` constant as the nearest `f32`. A constant is always printed by
`full`, as `dense<0x` and 16 digits. -/
def narrowLits (s : String) : Except String String := do
  match s.splitOn "dense<0x" with
  | [] => return s
  | first :: rest =>
    let parts ← rest.mapM fun p => do
      let cs := p.toList
      let some bits := unhex64 (cs.take 16) | throw "a constant is not 16 hexadecimal digits"
      return "dense<0x" ++ hex32 (Float.ofBits bits).toFloat32.toBits ++ String.ofList (cs.drop 16)
    return first ++ String.join parts

/-- How to print a kernel for speed. -/
structure Variant where
  /-- In `f32`, not `f64`. -/
  f32 : Bool := false
  /-- Let `f32` matrix products round their inputs to TF32 (10 bits of mantissa,
  not 23), which is all an A100's matrix hardware takes. It is `tl.dot`'s default
  in Python (`allow_tf32=True`); without it `f32` products run on the ordinary
  arithmetic units, exactly rounded and much slower. -/
  tf32 : Bool := false
  /-- With the promise that every pointer is 16-byte aligned and every size a
  multiple of 16. Triton's own launcher makes a version of a kernel for this case
  (its loads and stores can then be wide), so a kernel printed without it is
  slower than the same kernel written in Python. The promise is the caller's:
  `TileProofCuda.launch` refuses sizes that break it. -/
  aligned : Bool := false
  deriving BEq, Repr, Inhabited

/-- What a variant adds to a kernel's name. -/
def Variant.suffix (v : Variant) : String :=
  (if v.f32 then "_f32" else "") ++ (if v.tf32 then "_tf32" else "") ++ (if v.aligned then "_a16" else "")

/-- The kernel's module as `v`, under the name `k.name ++ v.suffix`. -/
def _root_.TileProof.Kernel.ttirAs (k : Kernel) (v : Variant) : Except String String := do
  for n in k.name :: (k.mats.map (·.name) ++ k.sizes ++ k.scalars) do
    if (n.splitOn "f64").length > 1 then throw s!"the name {n} contains f64"
  let s ← ({ k with name := k.name ++ v.suffix } : Kernel).ttir v.aligned
  if !v.f32 then
    if v.tf32 then throw "TF32 products are for f32"
    return s
  let s := "f32".intercalate ((← narrowLits s).splitOn "f64")
  if !v.tf32 then return s
  -- `dot` is the one place a product is printed.
  let lines := (s.splitOn "\n").map fun l =>
    if (l.splitOn "= tt.dot ").length == 2 then ", inputPrecision = tf32 :".intercalate (l.splitOn " :") else l
  return "\n".intercalate lines

#guard hex32 (-Float.inf).toFloat32.toBits == "FF800000"
#guard (narrowLits "dense<0x3FF0000000000000> : x").toOption == some "dense<0x3F800000> : x"

end TileProof.TTIR
