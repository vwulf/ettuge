import Lean
import TileProof.IR

/-!
# `tile_kernel`: writing kernels as checked syntax

Building `Kernel` terms by hand means writing names as strings (`.var "acc"`,
`⟨"x", r0, …⟩`) and finding a typo or a shape mismatch only when the kernel
runs. `tile_kernel` is a command in the spirit of MiniLean's `mini_def`: Lean's
parser reads a kernel written much as one writes Triton, this file checks it, and
it defines the `Kernel` (a function of the block sizes, if it has any).

```
tile_kernel linear [BM BN BK] (x : [N, I]) (w : [O, I]) (out : [N, O]) where
  grid (cdiv N BM, cdiv O BN)
  let acc := zeros [BM, BN]
  for k in range(0, I, BK) do
    acc := acc + dotT x[pid 0 * BM +: BM, k +: BK] w[pid 1 * BN +: BN, k +: BK]
  out[pid 0 * BM +: BM, pid 1 * BN +: BN] := acc
```

* `[BM BN BK]` are block sizes: the definition takes them as `Nat`s, and the
  kernel's Triton name records them (`linear_16x16x16`).
* `(x : [N, I])` is a matrix argument; `N` and `I` become size arguments, in the
  order they first appear. `(scale : Float)` is a float argument.
* `m[r +: br, c +: bc]` is the `br × bc` block of `m` at `(r, c)`, masked by
  `m`'s shape: a load in an expression, a store on the left of `:=`.
* `let t := e` binds a tile and `t := e` updates one (inside a loop, a
  loop-carried value). `let r : index := e` names an index expression.
* It also defines `name.source`, the kernel's text as written.

What is checked, with the error at the offending piece of syntax:

* every name: a tile, matrix, size, block size, loop counter or scalar must be
  in scope, and used as what it is (a matrix only through a block, a block size
  only where a size is expected);
* every shape, symbolically in the block sizes: broadcasting, `dot` and `dotT`
  inner widths, a store's tile against its block, and an update against the
  tile's shape when it was bound, so a loop-carried value keeps its shape;
* `t := e` needs a `let t` before it, and `let` doesn't rebind.

Errors that depend on the block sizes' values (Triton wants powers of two) are
left to the emitter's caller.
-/

namespace TileProof.DSL

open Lean Elab Command

/-! ## Syntax -/

declare_syntax_cat tile_idx (behavior := both)
syntax:max num : tile_idx
syntax:max ident : tile_idx
syntax &"pid" num : tile_idx
syntax &"cdiv" tile_idx:max tile_idx:max : tile_idx
syntax:65 tile_idx:65 " + " tile_idx:66 : tile_idx
syntax:70 tile_idx:70 " * " tile_idx:71 : tile_idx
syntax:max "(" tile_idx ")" : tile_idx

declare_syntax_cat tile_float
syntax num : tile_float
syntax "-" num : tile_float
syntax "∞" : tile_float
syntax "-∞" : tile_float

/-- `m[r +: br, c +: bc]`: the block of `m` at `(r, c)`, of `br × bc`. -/
syntax tileBlock := ident noWs "[" tile_idx " +: " tile_idx ", " tile_idx " +: " tile_idx "]"

declare_syntax_cat tile_expr (behavior := both)
syntax:max ident : tile_expr
syntax:max tileBlock : tile_expr
syntax &"zeros" "[" tile_idx ", " tile_idx "]" : tile_expr
syntax &"full" "[" tile_idx ", " tile_idx "]" tile_float : tile_expr
syntax:65 tile_expr:65 " + " tile_expr:66 : tile_expr
syntax:65 tile_expr:65 " - " tile_expr:66 : tile_expr
syntax:70 tile_expr:70 " * " tile_expr:71 : tile_expr
syntax:70 tile_expr:70 " / " tile_expr:71 : tile_expr
syntax:75 &"max" tile_expr:max tile_expr:max : tile_expr
syntax:75 &"exp" tile_expr:max : tile_expr
syntax:75 &"relu" tile_expr:max : tile_expr
syntax:75 &"sqrt" tile_expr:max : tile_expr
syntax:75 &"min" tile_expr:max tile_expr:max : tile_expr
syntax:75 &"trans" tile_expr:max : tile_expr
syntax:75 &"dot" tile_expr:max tile_expr:max : tile_expr
syntax:75 &"dotT" tile_expr:max tile_expr:max : tile_expr
syntax:75 &"rowMax" tile_expr:max : tile_expr
syntax:75 &"rowSum" tile_expr:max : tile_expr
/-- `maskCols c0 lim fill a`: `a`'s entry `(i, j)` where `c0 + j < lim`, else `fill`. -/
syntax:75 &"maskCols" tile_idx:max tile_idx:max tile_float tile_expr:max : tile_expr
syntax:max "(" tile_expr ")" : tile_expr

declare_syntax_cat tile_stmt
syntax tileStmtSeq := sepByIndentSemicolon(tile_stmt)
syntax "let " ident " := " tile_expr : tile_stmt
/-- `let r : index := e` names an index expression; uses of `r` expand to `e`. -/
syntax "let " ident " : " &"index" " := " tile_idx : tile_stmt
syntax ident " := " tile_expr : tile_stmt
syntax tileBlock " := " tile_expr : tile_stmt
syntax "for " ident " in " &"range" "(" tile_idx ", " tile_idx ", " tile_idx ")" " do" tileStmtSeq :
  tile_stmt

declare_syntax_cat tile_param
syntax "(" ident " : " "[" tile_idx ", " tile_idx "]" ")" : tile_param
syntax "(" ident " : " &"Float" ")" : tile_param

syntax (name := tileKernel) (docComment)? "tile_kernel " ident ("[" ident+ "]")? tile_param*
  " where" ppLine &"grid" "(" tile_idx ", " tile_idx ")" tileStmtSeq : command

/-! ## Checking and translating -/

/-- A tile dimension, symbolic in the block sizes. -/
inductive Dim where
  | lit (n : Nat)
  | blk (name : String)
  deriving BEq, Inhabited

instance : ToString Dim := ⟨fun | .lit n => toString n | .blk b => b⟩

def bdim (a b : Dim) : Option Dim :=
  if a == b then some a else if a == .lit 1 then some b else if b == .lit 1 then some a else none

abbrev Shape := Dim × Dim

def showShape (s : Shape) : String := s!"{s.1} × {s.2}"

structure Scope where
  blocks : List String := []
  sizes : Array String := #[]
  mats : List String := []
  scalars : List String := []
  counters : List String := []
  /-- Index names bound by `let r : index := …`, with their expansions. -/
  indices : List (String × Term) := []
  tiles : List (String × Shape) := []

abbrev M := StateT Scope CommandElabM

def strLit (s : String) : Term := Syntax.mkStrLit s |> TSyntax.mk

/-- An index expression. Names are block sizes (`.lit`), sizes or loop counters.
With `allowPid := false` (launch grids) program ids are refused. -/
partial def idx (allowPid : Bool) (stx : TSyntax `tile_idx) : M Term := do
  let s ← get
  match stx with
  | `(tile_idx| $n:num) => `(IExpr.lit $n)
  | `(tile_idx| $x:ident) =>
    let n := x.getId.toString
    if let some t := s.indices.lookup n then pure t
    else if s.blocks.contains n then `(IExpr.lit $x)
    else if s.counters.contains n then `(IExpr.var $(strLit n))
    else if s.sizes.contains n then `(IExpr.size $(strLit n))
    else if s.mats.contains n then throwErrorAt x "{n} is a matrix; an index needs a size"
    else throwErrorAt x "unknown index name {n}: not a size, block size or loop counter"
  | `(tile_idx| pid $a:num) =>
    if !allowPid then throwErrorAt stx "a launch grid can't use program ids"
    if a.getNat > 1 then throwErrorAt a "the grid has two axes, 0 and 1"
    `(IExpr.pid $a)
  | `(tile_idx| cdiv $a $b) => do `(IExpr.cdiv $(← idx allowPid a) $(← idx allowPid b))
  | `(tile_idx| $a + $b) => do `(IExpr.add $(← idx allowPid a) $(← idx allowPid b))
  | `(tile_idx| $a * $b) => do `(IExpr.mul $(← idx allowPid a) $(← idx allowPid b))
  | `(tile_idx| ($a)) => idx allowPid a
  | _ => throwErrorAt stx "unsupported index expression"

/-- A block or tile dimension: a literal or a block size. -/
def dim (stx : TSyntax `tile_idx) : M (Dim × Term) := do
  match stx with
  | `(tile_idx| $n:num) => return (.lit n.getNat, n)
  | `(tile_idx| $x:ident) =>
    let n := x.getId.toString
    if (← get).blocks.contains n then return (.blk n, x)
    throwErrorAt x "a tile dimension must be a number or a block size, and {n} is not a block size"
  | _ => throwErrorAt stx "a tile dimension must be a number or a block size"

/-- A dimension in a matrix parameter's shape: a literal or a size (declared on
first use). -/
def matDim (stx : TSyntax `tile_idx) : M Term := do
  match stx with
  | `(tile_idx| $n:num) => `(IExpr.lit $n)
  | `(tile_idx| $x:ident) =>
    let n := x.getId.toString
    if (← get).blocks.contains n then
      throwErrorAt x "{n} is a block size; a matrix's shape is made of sizes"
    unless (← get).sizes.contains n do modify fun s => { s with sizes := s.sizes.push n }
    `(IExpr.size $(strLit n))
  | _ => throwErrorAt stx "a matrix's shape is made of numbers and size names"

def float (stx : TSyntax `tile_float) : M Term := do
  match stx with
  | `(tile_float| $n:num) => `((Float.ofNat $n))
  | `(tile_float| - $n:num) => `((-Float.ofNat $n))
  | `(tile_float| ∞) => `(Float.inf)
  | `(tile_float| -∞) => `((-Float.inf))
  | _ => throwErrorAt stx "unsupported float literal"

/-- A block `m[r +: br, c +: bc]`: the matrix must be a parameter. -/
def block (stx : TSyntax ``tileBlock) : M (Term × Shape) := do
  match stx with
  | `(tileBlock| $m:ident[$r +: $br, $c +: $bc]) =>
    let n := m.getId.toString
    unless (← get).mats.contains n do
      throwErrorAt m "{n} is not a matrix argument of this kernel"
    let r ← idx true r
    let c ← idx true c
    let (dr, br) ← dim br
    let (dc, bc) ← dim bc
    return (← `(Block.mk $(strLit n) $r $c $br $bc), (dr, dc))
  | _ => throwErrorAt stx "unsupported block"

def needShape (stx : Syntax) (what : String) (want got : Shape) : M Unit :=
  unless want == got do
    throwErrorAt stx "{what}: expected {showShape want}, got {showShape got}"

partial def expr (stx : TSyntax `tile_expr) : M (Term × Shape) := do
  let bin (op : Term) (a b : TSyntax `tile_expr) : M (Term × Shape) := do
    let (x, (ra, ca)) ← expr a
    let (y, (rb, cb)) ← expr b
    let (some r, some c) := (bdim ra rb, bdim ca cb)
      | throwErrorAt stx "cannot broadcast {showShape (ra, ca)} with {showShape (rb, cb)}"
    return (← `(FExpr.bin $op $x $y), (r, c))
  match stx with
  | `(tile_expr| $x:ident) =>
    let n := x.getId.toString
    let s ← get
    if let some sh := s.tiles.lookup n then return (← `(FExpr.var $(strLit n)), sh)
    if s.scalars.contains n then return (← `(FExpr.scalar $(strLit n)), (.lit 1, .lit 1))
    if s.mats.contains n then throwErrorAt x "{n} is a matrix; load a block of it, {n}[r +: br, c +: bc]"
    throwErrorAt x "unknown tile {n}"
  | `(tile_expr| $b:tileBlock) => do
    let (b, sh) ← block b
    return (← `(FExpr.load $b), sh)
  | `(tile_expr| zeros [$r, $c]) => do
    let (dr, r) ← dim r
    let (dc, c) ← dim c
    return (← `(FExpr.full $r $c 0), (dr, dc))
  | `(tile_expr| full [$r, $c] $v) => do
    let (dr, r) ← dim r
    let (dc, c) ← dim c
    return (← `(FExpr.full $r $c $(← float v)), (dr, dc))
  | `(tile_expr| $a + $b) => bin (← `(BinOp.add)) a b
  | `(tile_expr| $a - $b) => bin (← `(BinOp.sub)) a b
  | `(tile_expr| $a * $b) => bin (← `(BinOp.mul)) a b
  | `(tile_expr| $a / $b) => bin (← `(BinOp.div)) a b
  | `(tile_expr| max $a $b) => bin (← `(BinOp.max)) a b
  | `(tile_expr| min $a $b) => bin (← `(BinOp.min)) a b
  | `(tile_expr| sqrt $a) => do
    let (x, sh) ← expr a
    return (← `(FExpr.un UnOp.sqrt $x), sh)
  | `(tile_expr| trans $a) => do
    let (x, (m, n)) ← expr a
    return (← `(FExpr.trans $x), (n, m))
  | `(tile_expr| exp $a) => do
    let (x, sh) ← expr a
    return (← `(FExpr.un UnOp.exp $x), sh)
  | `(tile_expr| relu $a) => do
    let (x, sh) ← expr a
    return (← `(FExpr.un UnOp.relu $x), sh)
  | `(tile_expr| dot $a $b) => do
    let (x, (m, k)) ← expr a
    let (y, (k', n)) ← expr b
    unless k == k' do throwErrorAt stx "dot of {showShape (m, k)} and {showShape (k', n)}"
    return (← `(FExpr.dot $x $y), (m, n))
  | `(tile_expr| dotT $a $b) => do
    let (x, (m, k)) ← expr a
    let (y, (n, k')) ← expr b
    unless k == k' do throwErrorAt stx "dotT of {showShape (m, k)} and {showShape (n, k')}"
    return (← `(FExpr.dotT $x $y), (m, n))
  | `(tile_expr| rowMax $a) => do
    let (x, (m, _)) ← expr a
    return (← `(FExpr.rowMax $x), (m, .lit 1))
  | `(tile_expr| rowSum $a) => do
    let (x, (m, _)) ← expr a
    return (← `(FExpr.rowSum $x), (m, .lit 1))
  | `(tile_expr| maskCols $c0 $lim $fill $a) => do
    let (x, sh) ← expr a
    return (← `(FExpr.maskCols $(← idx true c0) $(← idx true lim) $(← float fill) $x), sh)
  | `(tile_expr| ($a)) => expr a
  | _ => throwErrorAt stx "unsupported tile expression"

mutual
partial def stmt (stx : TSyntax `tile_stmt) : M (Option Term) := do
  match stx with
  | `(tile_stmt| let $x:ident : index := $e) => do
    let n := x.getId.toString
    let s ← get
    if (s.indices.lookup n).isSome || s.counters.contains n || s.sizes.contains n ||
        s.blocks.contains n || (s.tiles.lookup n).isSome then
      throwErrorAt x "{n} is already a name in this kernel"
    let t ← idx true e
    modify fun s => { s with indices := (n, t) :: s.indices }
    return none
  | `(tile_stmt| let $x:ident := $e) => do
    let n := x.getId.toString
    if ((← get).tiles.lookup n).isSome then
      throwErrorAt x "{n} is already bound; to update it write {n} := …"
    if (← get).mats.contains n || (← get).scalars.contains n then
      throwErrorAt x "{n} is a kernel argument"
    let (e, sh) ← expr e
    modify fun s => { s with tiles := (n, sh) :: s.tiles }
    some <$> `(Stmt.set $(strLit n) $e)
  | `(tile_stmt| $x:ident := $e) => do
    let n := x.getId.toString
    let some sh := (← get).tiles.lookup n
      | throwErrorAt x "{n} isn't bound; write let {n} := … first"
    let (e', sh') ← expr e
    needShape e s!"updating {n}" sh sh'
    some <$> `(Stmt.set $(strLit n) $e')
  | `(tile_stmt| $b:tileBlock := $e) => do
    let (b', sh) ← block b
    let (e', sh') ← expr e
    needShape e "store into the block" sh sh'
    some <$> `(Stmt.store $b' $e')
  | `(tile_stmt| for $i:ident in range($lo, $hi, $step) do $body:tileStmtSeq) => do
    let n := i.getId.toString
    let lo ← idx true lo
    let hi ← idx true hi
    let step ← match step with
      | `(tile_idx| $s:num) => pure (s : Term)
      | `(tile_idx| $s:ident) =>
        if (← get).blocks.contains s.getId.toString then pure (s : Term)
        else throwErrorAt s "a loop step must be a number or a block size"
      | s => throwErrorAt s "a loop step must be a number or a block size"
    let outer ← get
    modify fun s => { s with counters := n :: s.counters }
    let body ← stmts body
    -- Tiles bound inside the loop go out of scope; updates to outer ones stay.
    modify fun s => { s with counters := outer.counters, tiles := outer.tiles, indices := outer.indices }
    some <$> `(Stmt.loop $(strLit n) $lo $hi $step $body)
  | _ => throwErrorAt stx "unsupported statement"

partial def stmts (seq : TSyntax ``tileStmtSeq) : M Term := do
  let ss ← seq.raw[0]!.getSepArgs.toList.filterMapM fun s => stmt ⟨s⟩
  `([$(ss.toArray),*])
end

def param (p : TSyntax `tile_param) : M (Option Term) := do
  match p with
  | `(tile_param| ($x:ident : [$r, $c])) => do
    let n := x.getId.toString
    let r ← matDim r
    let c ← matDim c
    modify fun s => { s with mats := s.mats ++ [n] }
    return some (← `(MatArg.mk $(strLit n) $r $c))
  | `(tile_param| ($x:ident : Float)) => do
    modify fun s => { s with scalars := s.scalars ++ [x.getId.toString] }
    return none
  | _ => throwErrorAt p "unsupported parameter"

@[command_elab tileKernel] def elabTileKernel : CommandElab := fun stx => do
  match stx with
  | `($[$doc?:docComment]? tile_kernel $name:ident $[[$blocks*]]? $params* where
        grid ($g0, $g1) $body:tileStmtSeq) =>
    let blocks := blocks.getD #[]
    let run : M Command := do
      modify fun s => { s with blocks := blocks.toList.map (·.getId.toString) }
      let mats ← params.toList.filterMapM param
      let g0 ← idx false g0
      let g1 ← idx false g1
      let body ← stmts body
      let s ← get
      let sizes := s.sizes.toList.map strLit
      let scalars := s.scalars.map strLit
      let base := name.getId.toString
      let kname : Term ← if blocks.isEmpty then pure (strLit base) else
        let parts : Array Term ← blocks.mapM fun b => `(toString $b)
        `($(strLit (base ++ "_")) ++ "x".intercalate [$parts,*])
      let k : Term ← `(Kernel.mk $kname [$(mats.toArray),*] [$(sizes.toArray),*]
          [$(scalars.toArray),*] ($g0, $g1) $body)
      match doc? with
      | some doc => `($doc:docComment def $name $[($blocks : Nat)]* : Kernel := $k)
      | none => `(def $name $[($blocks : Nat)]* : Kernel := $k)
    let (cmd, _) ← run.run {}
    elabCommand cmd
    -- The kernel's own text, for galleries: `name.source`.
    let text := (stx.reprint.getD "").trimAsciiEnd.toString
    let text := match text.splitOn "tile_kernel " with
      | _ :: rest@(_ :: _) => "tile_kernel " ++ "tile_kernel ".intercalate rest
      | _ => text
    let srcName := mkIdent (name.getId ++ `source)
    elabCommand (← `(/-- The source of the kernel, as written. -/ def $srcName : String := $(strLit text)))
  | _ => throwUnsupportedSyntax

end TileProof.DSL
