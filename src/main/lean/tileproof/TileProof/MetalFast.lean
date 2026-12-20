import TileProof.Metal

/-!
# Printing faster Metal

`TileProof.Metal` prints each tile operation as its own pass over threadgroup
memory, which makes the printed kernel easy to read against the interpreter.
This printer reads the same IR and keeps the same memory model (one threadgroup
per program, tiles in threadgroup memory, block accesses with `Mat.read`'s
address and mask), but does much less work:

* **Elementwise fusion.** Loads, arithmetic, `exp`, `relu`, `sqrt`, `maskCols`,
  transposes, constants and scalars are not materialised: each becomes an
  expression of the lane `(i, j)` it is read at, and a whole tree of them is
  one loop. A store, or a binding, evaluates its tree straight into its block
  or its tile, so `out[…] := exp (x[…] - m) / l` is one pass over device
  memory with no temporary. Broadcasting is an index fixed at `0`, a
  transpose swaps the indices.
* Only **`dot`, `dotT` and row reductions** materialise their result, since a
  lane of theirs reads a whole row or column. Their operands are materialised
  only when a `dot` needs them in memory; a reduction reads its operand's tree
  directly.
* **`simdgroup_matrix` products.** When the three dimensions of a `dot` or
  `dotT` are multiples of 8, each SIMD group of the threadgroup takes 8 × 8
  blocks of the result and accumulates them with
  `simdgroup_multiply_accumulate` (the GPU's matrix hardware); `dotT` loads its
  right operand transposed. `x := x + dot a b` accumulates into `x` itself.
  Other shapes use a scalar loop.
* **Row reductions over SIMD groups**: one SIMD group per row, its 32 lanes
  striding over the columns, then `simd_sum` or `simd_max`.

Updating a tile in place is safe because each lane of the loop reads the tile
only at its own lane: a transpose, the one fused operation that reads another
lane, sends the binding through a temporary instead.

Sums now run in a different order from the interpreter's (blocks of 8 in the
matrix hardware, 32 partial sums before `simd_sum`), so results differ from it
by rounding, which `tileproof-metal` measures. **The threadgroup size must be a
multiple of 32** (whole SIMD groups).

Core Lean only.
-/

namespace TileProof.MetalFast

open TileProof Metal

/-- A tile as the printer can read it: its shape and its entry at a lane, given
the lane's row and column as MSL expressions. -/
structure Elem where
  rows : Nat
  cols : Nat
  get : String → String → String
  /-- Whether reading it reads another lane of some tile (a transpose). -/
  crossLane : Bool := false
  /-- The array that holds it, if it is one. -/
  array? : Option Val := none

/-- A tile in an array. -/
def Elem.ofVal (v : Val) : Elem :=
  if v.isScalar then { rows := 1, cols := 1,  get := fun _ _ => v.name } else
  { rows := v.rows, cols := v.cols, array? := some v
    get := fun i j => if v.cols == 1 then s!"{v.name}[{i}]" else s!"{v.name}[{i} * {v.cols}u + {j}]" }

/-- Entry `(i, j)` of `x` broadcast to a lane of the larger shape: index `0`
along a dimension of size one. -/
def Elem.bat (x : Elem) (i j : String) : String :=
  x.get (if x.rows == 1 then "0u" else i) (if x.cols == 1 then "0u" else j)

def fbin (op : BinOp) (a b : String) : String :=
  match op with
  | .add => s!"({a} + {b})" | .sub => s!"({a} - {b})" | .mul => s!"({a} * {b})"
  | .div => s!"({a} / {b})" | .max => s!"_tp_max({a}, {b})" | .min => s!"_tp_min({a}, {b})"

/-- Helpers the kernels call: `max`, `min` and `relu` as the interpreter writes
them, so an operand is evaluated once. -/
def prelude : String :=
  "static inline float _tp_max(float a, float b) { return a < b ? b : a; }\n" ++
  "static inline float _tp_min(float a, float b) { return b < a ? b : a; }\n" ++
  "static inline float _tp_relu(float x) { return x < 0.0f ? 0.0f : x; }\n\n"

def libHeader : String := Metal.header ++ prelude

/-- What the printer carries down a kernel: the matrices, the SIMD groups per
threadgroup (the kernel is printed for one count, and launched with
`32 * simdGroups` threads), and the tiles a loop keeps in registers. -/
structure Ctx where
  mats : List MatArg
  simdGroups : Nat
  /-- Tiles held as `simdgroup_float8x8` fragments `_ra_x_t` inside a loop. -/
  regs : List String := []

/-- A loop over the lanes of an `r × c` result, `body` given the lane's row and
column. -/
def laneLoop (r c : Nat) (body : String) : M Unit := do
  emit s!"for (uint _e = _tid; _e < {r * c}u; _e += _nt) \{"
  emit s!"    uint _i = _e / {c}u; uint _j = _e % {c}u; (void)_i; (void)_j;"
  emit s!"    {body}"
  emit "}"

/-- Write `x` into a fresh temporary, if it isn't an array already. -/
def materialise (x : Elem) : M Val := do
  if let some v := x.array? then return v
  let t ← temp x.rows x.cols
  laneLoop x.rows x.cols s!"{t.name}[_e] = {x.get "_i" "_j"};"
  barrier
  return t

/-- Where a matrix-hardware operand is read from: its entry `(0, 0)` and its
row stride, in threadgroup memory or straight from a matrix in device memory. -/
structure Src where
  base : String
  stride : String

def Src.ofVal (v : Val) : Src := { base := v.name, stride := s!"{v.cols}u" }

/-- Where a product goes. -/
inductive Dst where
  /-- An array, overwritten, or added to. -/
  | array (v : Val) (accumulate : Bool)
  /-- The register fragments of tile `x`, added to. -/
  | regs (x : String)

/-- The 8 × 8 blocks of an `m × n` result, shared out over the SIMD groups:
block `b` belongs to group `b % groups`, as its fragment `b / groups`. Calls
`f t` inside `{ uint _b = …; if (_b < blocks) { … } }` for each fragment `t`. -/
def eachBlock (groups m n : Nat) (f : Nat → M Unit) : M Unit := do
  let nb := (m / 8) * (n / 8)
  let frags := (nb + groups - 1) / groups
  for t in [0:frags] do
    emit s!"\{ uint _b = _sg + {t * groups}u;"
    if (t + 1) * groups > nb then emit s!"  if (_b < {nb}u) \{"
    else emit "  {"
    emit s!"    uint _bi = (_b / {n / 8}u) * 8u; uint _bj = (_b % {n / 8}u) * 8u;"
    f t
    emit "} }"

/-- `dst (+)= a b` on the matrix hardware, `a : m × k` and `b : k × n` (or
`b : n × k`, loaded transposed, for `dotT`); all three a multiple of 8. -/
def mma (cx : Ctx) (dst : Dst) (a b : Src) (m k n : Nat) (transposed : Bool) : M Unit := do
  eachBlock cx.simdGroups m n fun t => do
    let acc := match dst with
      | .regs x => s!"_ra_{x}_{t}"
      | _ => "_acc"
    match dst with
    | .regs _ => pure ()
    | .array v true => emit s!"    simdgroup_float8x8 _acc; simdgroup_load(_acc, {v.name} + _bi * {n}u + _bj, {n});"
    | .array _ false => emit "    simdgroup_float8x8 _acc = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);"
    emit s!"    for (uint _l = 0; _l < {k}u; _l += 8u) \{"
    emit "        simdgroup_float8x8 _ma, _mb;"
    emit s!"        simdgroup_load(_ma, {a.base} + _bi * {a.stride} + _l, {a.stride});"
    if transposed then
      emit s!"        simdgroup_load(_mb, {b.base} + _bj * {b.stride} + _l, {b.stride}, ulong2(0, 0), true);"
    else
      emit s!"        simdgroup_load(_mb, {b.base} + _l * {b.stride} + _bj, {b.stride});"
    emit s!"        simdgroup_multiply_accumulate({acc}, _ma, _mb, {acc});"
    emit "    }"
    match dst with
    | .array v _ => emit s!"    simdgroup_store(_acc, {v.name} + _bi * {n}u + _bj, {n});"
    | .regs _ => pure ()

/-- The scalar product, for shapes the matrix hardware can't take. -/
def scalarProduct (dst : Val) (accumulate : Bool) (a b : Val) (m k n : Nat) (transposed : Bool) :
    M Unit := do
  let bAt := if transposed then s!"{b.name}[_j * {k}u + _l]" else s!"{b.name}[_l * {n}u + _j]"
  let init := if accumulate then s!"{dst.name}[_e]" else "0.0f"
  emit s!"for (uint _e = _tid; _e < {m * n}u; _e += _nt) \{"
  emit s!"    uint _i = _e / {n}u; uint _j = _e % {n}u;"
  emit s!"    float _acc = {init};"
  emit s!"    for (uint _l = 0; _l < {k}u; _l++) _acc += {a.name}[_i * {k}u + _l] * {bAt};"
  emit s!"    {dst.name}[_e] = _acc;"
  emit "}"
  barrier

/-- A block of a matrix read straight from device memory, and the condition
under which it lies wholly inside the matrix (so no lane needs its mask). -/
def deviceSrc (mats : List MatArg) (b : Block) : Except String (Src × String) := do
  let some m := mats.find? (·.name == b.mat) | throw s!"unknown matrix {b.mat}"
  let cols := m.cols.msl
  return ({ base := s!"({ident m.name}_ptr + {b.r0.msl} * {cols} + {b.c0.msl})", stride := cols },
    s!"{b.r0.msl} + {b.br}u <= {m.rows.msl} && {b.c0.msl} + {b.bc}u <= {cols}")

/-- The shape of an expression, from the shapes of the tiles in scope. -/
def shapeOf (tiles : List (String × Val)) : FExpr → Option (Nat × Nat)
  | .var x => (tiles.lookup x).map fun v => (v.rows, v.cols)
  | .scalar _ => some (1, 1)
  | .full r c _ => some (r, c)
  | .load b => some (b.br, b.bc)
  | .bin _ a b => do
    let (ra, ca) ← shapeOf tiles a
    let (rb, cb) ← shapeOf tiles b
    return (← Metal.bdim ra rb, ← Metal.bdim ca cb)
  | .un _ a | .maskCols _ _ _ a => shapeOf tiles a
  | .trans a => (shapeOf tiles a).map fun (r, c) => (c, r)
  | .dot a b => do return ((← shapeOf tiles a).1, (← shapeOf tiles b).2)
  | .dotT a b => do return ((← shapeOf tiles a).1, (← shapeOf tiles b).1)
  | .rowMax a | .rowSum a => (shapeOf tiles a).map fun (r, _) => (r, 1)

mutual
/-- An expression as an `Elem`, after printing whatever it needs materialised. -/
partial def elem (cx : Ctx) : FExpr → M Elem
  | .var x => do
    let some v := (← get).tiles.lookup x | throw s!"unknown tile {x}"
    if cx.regs.contains x then throw s!"{x} is in registers here"
    return Elem.ofVal v
  | .scalar x => return Elem.ofVal { name := ident x, rows := 1, cols := 1, isScalar := true }
  | .full r c v => return { rows := r, cols := c, get := fun _ _ => floatLit v }
  | .load b => do
    let some m := cx.mats.find? (·.name == b.mat) | throw s!"unknown matrix {b.mat}"
    let rows := m.rows.msl
    let cols := m.cols.msl
    let ptr := s!"{ident m.name}_ptr"
    return { rows := b.br, cols := b.bc, get := fun i j =>
      let r := s!"({b.r0.msl} + {i})"
      let c := s!"({b.c0.msl} + {j})"
      s!"(({r} < {rows} && {c} < {cols}) ? {ptr}[{r} * {cols} + {c}] : 0.0f)" }
  | .bin op a b => do
    let x ← elem cx a
    let y ← elem cx b
    let (some r, some c) := (Metal.bdim x.rows y.rows, Metal.bdim x.cols y.cols)
      | throw s!"cannot broadcast {x.rows}×{x.cols} with {y.rows}×{y.cols}"
    return { rows := r, cols := c, crossLane := x.crossLane || y.crossLane
             get := fun i j => fbin op (x.bat i j) (y.bat i j) }
  | .un op a => do
    let x ← elem cx a
    let f := match op with
      | .exp => fun v => s!"precise::exp({v})"
      | .relu => fun v => s!"_tp_relu({v})"
      | .sqrt => fun v => s!"precise::sqrt({v})"
    return { x with get := fun i j => f (x.get i j), array? := none }
  | .trans a => do
    let x ← elem cx a
    return { rows := x.cols, cols := x.rows, get := fun i j => x.get j i, crossLane := true }
  | .maskCols c0 lim fill a => do
    let x ← elem cx a
    return { x with array? := none, get := fun i j =>
      s!"(({c0.msl} + {j}) < {lim.msl} ? {x.get i j} : {floatLit fill})" }
  | .dot a b => do
    let t ← dotTemp cx a b false
    return Elem.ofVal t
  | .dotT a b => do
    let t ← dotTemp cx a b true
    return Elem.ofVal t
  | .rowMax a => rowReduce cx a "(-INFINITY)" (fun acc v => s!"_tp_max({acc}, {v})") "simd_max"
  | .rowSum a => rowReduce cx a "0.0f" (fun acc v => s!"{acc} + {v}") "simd_sum"

/-- A product into a fresh temporary. -/
partial def dotTemp (cx : Ctx) (a b : FExpr) (transposed : Bool) : M Val := do
  let some (m, _) := shapeOf (← get).tiles a | throw "a product's operand has no shape"
  let some (rb, cb) := shapeOf (← get).tiles b | throw "a product's operand has no shape"
  let t ← temp m (if transposed then rb else cb)
  dotInto cx (.array t false) a b transposed
  return t

/-- `dst (+)= a b` (or `a bᵀ`). Operands that are blocks of a matrix are read
straight from device memory when the block is wholly inside the matrix, and
staged through threadgroup memory, masked, when it isn't. -/
partial def dotInto (cx : Ctx) (dst : Dst) (a b : FExpr) (transposed : Bool) : M Unit := do
  let some (m, k) := shapeOf (← get).tiles a | throw "a product's operand has no shape"
  let some (rb, cb) := shapeOf (← get).tiles b | throw "a product's operand has no shape"
  let (k', n) := if transposed then (cb, rb) else (rb, cb)
  if k != k' then throw s!"product of {m}×{k} and {rb}×{cb}"
  let onHw := m % 8 == 0 && n % 8 == 0 && k % 8 == 0
  if !onHw then
    let dv ← match dst with
      | .array v acc => pure (v, acc)
      | .regs x => throw s!"{x} is in registers but its product can't use the matrix hardware"
    let x ← materialise (← elem cx a)
    let y ← materialise (← elem cx b)
    scalarProduct dv.1 dv.2 x y m k n transposed
    return
  -- Operands that aren't plain blocks go to threadgroup memory first, in both branches.
  let fixed (e : FExpr) : M (Option Val) := match e with
    | .load _ => pure none
    | e => do return some (← materialise (← elem cx e))
  let fa ← fixed a
  let fb ← fixed b
  let devs : List (Src × String) ← [a, b].filterMapM fun e => match e with
    | .load blk => do return some (← liftExcept (deviceSrc cx.mats blk))
    | _ => pure none
  let needBarrier := match dst with | .regs _ => false | .array .. => true
  let staged : M Unit := do
    let x ← match fa with | some v => pure v | none => materialise (← elem cx a)
    let y ← match fb with | some v => pure v | none => materialise (← elem cx b)
    mma cx dst (Src.ofVal x) (Src.ofVal y) m k n transposed
    barrier
  if devs.isEmpty then staged else
    let srcOf (e : FExpr) (f : Option Val) : M Src := match f, e with
      | some v, _ => pure (Src.ofVal v)
      | none, .load blk => do return (← liftExcept (deviceSrc cx.mats blk)).1
      | none, _ => throw "unreachable"
    let sa ← srcOf a fa
    let sb ← srcOf b fb
    emit s!"if ({" && ".intercalate (devs.map (·.2))}) \{"
    mma cx dst sa sb m k n transposed
    if needBarrier then barrier
    emit "} else {"
    staged
    emit "}"
where
  liftExcept {α : Type} (x : Except String α) : M α := match x with
    | .ok v => pure v
    | .error e => throw e

/-- `acc := f acc (a i j)` over each row, one SIMD group per row. -/
partial def rowReduce (cx : Ctx) (a : FExpr) (init : String)
    (f : String → String → String) (simd : String) : M Elem := do
  let x ← elem cx a
  let t ← temp x.rows 1
  emit s!"for (uint _i = _sg; _i < {x.rows}u; _i += {cx.simdGroups}u) \{"
  emit s!"    float _acc = {init};"
  emit s!"    for (uint _j = _tid % 32u; _j < {x.cols}u; _j += 32u) _acc = {f "_acc" (x.get "_i" "_j")};"
  emit s!"    _acc = {simd}(_acc);"
  emit s!"    if (_tid % 32u == 0u) {t.name}[_i] = _acc;"
  emit "}"
  barrier
  return Elem.ofVal t
end

/-- Whether `e` reads the tile `x`. -/
def mentions (x : String) : FExpr → Bool
  | .var y => y == x
  | .scalar _ | .full .. | .load _ => false
  | .bin _ a b | .dot a b | .dotT a b => mentions x a || mentions x b
  | .un _ a | .trans a | .rowMax a | .rowSum a | .maskCols _ _ _ a => mentions x a

/-- `x := x + dot a b` (or `dotT`, or with the sum the other way round), where
`a` and `b` don't read `x`. -/
def accumulateForm (x : String) (e : FExpr) : Option (FExpr × FExpr × Bool) :=
  let ok a b := !mentions x a && !mentions x b
  match e with
  | .bin .add (.var y) (.dot a b) | .bin .add (.dot a b) (.var y) =>
    if y == x && ok a b then some (a, b, false) else none
  | .bin .add (.var y) (.dotT a b) | .bin .add (.dotT a b) (.var y) =>
    if y == x && ok a b then some (a, b, true) else none
  | _ => none

/-- Whether a statement reads or writes the tile `x`. -/
partial def touches (x : String) : Stmt → Bool
  | .set y e => y == x || mentions x e
  | .store _ e => mentions x e
  | .loop _ _ _ _ body => body.any (touches x)

/-- The tiles a loop can keep in registers: bound before it, updated in its body
by exactly one `x := x + dot a b` on the matrix hardware, and touched by nothing
else in the body. -/
def registerTiles (tiles : List (String × Val)) (body : List Stmt) : List String :=
  tiles.filterMap fun (x, v) =>
    let isAcc : Stmt → Bool
      | .set y e => y == x && (accumulateForm x e).isSome
      | _ => false
    let accs := body.filter isAcc
    let others := body.filter fun s => touches x s && !isAcc s
    let onHw := match accs with
      | [.set _ e] => match accumulateForm x e with
        | some (a, _, _) => match shapeOf tiles a with
          | some (_, k) => v.rows % 8 == 0 && v.cols % 8 == 0 && k % 8 == 0
          | none => false
        | none => false
      | _ => false
    if onHw && others.isEmpty then some x else none

mutual
partial def stmt (cx : Ctx) : Stmt → M Unit
  | .set x e => do
    modify fun s => { s with nextTemp := 0 }
    emit s!"// {x} := …"
    let cur := (← get).tiles.lookup x
    match cur, accumulateForm x e with
    | some _, some (a, b, tr) =>
      if cx.regs.contains x then dotInto cx (.regs x) a b tr
      else
        let some d := cur | throw "unreachable"
        dotInto cx (.array d true) a b tr
    | _, _ =>
      let v ← elem cx e
      if let some arr := v.array? then
        -- Already an array: a product's or reduction's temporary, or another tile.
        let dst ← tileArray x v.rows v.cols
        if dst.name != arr.name then
          laneLoop v.rows v.cols s!"{dst.name}[_e] = {arr.name}[_e];"
          barrier
      else
        let reads := cur.isSome
        let dst ← tileArray x v.rows v.cols
        if reads && v.crossLane then
          -- A transpose may read another lane of `x`: go through a temporary.
          let t ← materialise v
          laneLoop v.rows v.cols s!"{dst.name}[_e] = {t.name}[_e];"
        else
          laneLoop v.rows v.cols s!"{dst.name}[_e] = {v.get "_i" "_j"};"
        barrier
  | .store b e => do
    modify fun s => { s with nextTemp := 0 }
    emit s!"// {b.mat}[…] := …"
    let v ← elem cx e
    if v.rows != b.br || v.cols != b.bc then
      throw s!"store of a {v.rows}×{v.cols} tile into a {b.br}×{b.bc} block of {b.mat}"
    let some m := cx.mats.find? (·.name == b.mat) | throw s!"unknown matrix {b.mat}"
    let rows := m.rows.msl
    let cols := m.cols.msl
    laneLoop b.br b.bc (s!"uint _r = {b.r0.msl} + _i; uint _c = {b.c0.msl} + _j; " ++
      s!"if (_r < {rows} && _c < {cols}) {ident m.name}_ptr[_r * {cols} + _c] = {v.get "_i" "_j"};")
    emit "threadgroup_barrier(mem_flags::mem_device | mem_flags::mem_threadgroup);"
  | .loop i lo hi step body => do
    if step == 0 then throw "loop with step 0"
    let tiles := (← get).tiles
    let regs := registerTiles tiles body
    -- Tiles kept in registers through the loop: load their fragments first.
    for x in regs do
      let some v := tiles.lookup x | throw "unreachable"
      let nb := (v.rows / 8) * (v.cols / 8)
      let frags := (nb + cx.simdGroups - 1) / cx.simdGroups
      for t in [0:frags] do emit s!"simdgroup_float8x8 _ra_{x}_{t} = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);"
      eachBlock cx.simdGroups v.rows v.cols fun t =>
        emit s!"    simdgroup_load(_ra_{x}_{t}, {v.name} + _bi * {v.cols}u + _bj, {v.cols});"
    let cx' := { cx with regs := cx.regs ++ regs }
    emit s!"for (uint {ident i} = {lo.msl}; {ident i} < {hi.msl}; {ident i} += {step}u) \{"
    modify fun s => { s with indent := s.indent + 1 }
    stmts cx' body
    modify fun s =>
      { s with indent := s.indent - 1, tiles := s.tiles.filter (fun p => tiles.any (·.1 == p.1)) }
    emit "}"
    -- … and store them back after it.
    for x in regs do
      let some v := tiles.lookup x | throw "unreachable"
      eachBlock cx.simdGroups v.rows v.cols fun t =>
        emit s!"    simdgroup_store(_ra_{x}_{t}, {v.name} + _bi * {v.cols}u + _bj, {v.cols});"
    unless regs.isEmpty do barrier

partial def stmts (cx : Ctx) (ss : List Stmt) : M Unit := ss.forM (stmt cx)
end

/-- The printed function's name. -/
def kernelName (k : Kernel) : String := k.name ++ "_fast"

/-- The kernel as one MSL `kernel` function, for threadgroups of
`32 * simdGroups` threads, and the threadgroup memory it declares, in floats. -/
def kernelWithSize (k : Kernel) (simdGroups : Nat := Metal.threadsPerGroup / 32) :
    Except String (String × Nat) := do
  if simdGroups == 0 then throw "at least one SIMD group"
  let (_, st) ← (stmts { mats := k.mats, simdGroups } k.body).run {}
  if st.floats > maxThreadgroupFloats then
    throw s!"{k.name} needs {st.floats} floats of threadgroup memory; the limit is {maxThreadgroupFloats}"
  let nm := k.mats.length
  let params := (k.mats.zipIdx.map fun (m, i) => s!"device float* {ident m.name}_ptr [[buffer({i})]]") ++
    [s!"constant uint* _sz [[buffer({nm})]]", s!"constant float* _sc [[buffer({nm + 1})]]",
     "uint2 _pid [[threadgroup_position_in_grid]]", "uint _tid [[thread_index_in_threadgroup]]",
     "uint2 _ntg [[threads_per_threadgroup]]"]
  let mut out := s!"// For threadgroups of exactly {32 * simdGroups} threads ({simdGroups} SIMD groups).\n"
  out := out ++ s!"kernel void {kernelName k}(\n    {",\n    ".intercalate params}) \{\n"
  for (n, i) in k.sizes.zipIdx do
    out := out ++ s!"    const uint {ident n} = _sz[{i}];\n"
  for (n, i) in k.scalars.zipIdx do
    out := out ++ s!"    const float {ident n} = _sc[{i}];\n"
  out := out ++ "    const uint _nt = _ntg.x; const uint _sg = _tid / 32u;\n" ++
    "    (void)_sc; (void)_sz; (void)_pid; (void)_sg;\n"
  out := out ++ s!"    // {st.floats} floats ({st.floats * 4} bytes) of threadgroup memory\n"
  for (n, sz) in st.tileArrays do
    out := out ++ s!"    threadgroup float {n}[{sz}];\n"
  for (sz, i) in st.temps.toList.zipIdx do
    out := out ++ s!"    threadgroup float _t{i}[{sz}];\n"
  return (out ++ "\n".intercalate st.lines.toList ++ "\n}\n", st.floats)

def kernel (k : Kernel) (simdGroups : Nat := Metal.threadsPerGroup / 32) : Except String String :=
  return (← kernelWithSize k simdGroups).1

/-- An MSL library with every kernel. -/
def moduleOf (ks : List Kernel) (simdGroups : Nat := Metal.threadsPerGroup / 32) :
    Except String String := do
  let bodies ← ks.mapM (kernel · simdGroups)
  return libHeader ++ "\n".intercalate bodies

end TileProof.MetalFast
