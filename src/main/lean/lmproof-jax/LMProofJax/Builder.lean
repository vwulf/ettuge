import Std.Data.HashMap
/-!
# Building StableHLO programs from Lean

A small tracer: `B` is a state monad that writes one StableHLO function,
`@main`, an operation per line. A `Val` is the name of a value in it and its
shape. Inputs (weights, token ids, RoPE tables) are function arguments, so a
program traced again with other weights or other tokens of the same shapes
prints the same text, and the PJRT shim compiles it once.

jaxproof's `Hlo` is typed by shape and proved to mean ProofFormer's block; the
decoder needs operations it does not have (gathers, reshapes to four
dimensions, batched `dot_general`, slices and concatenations, `log`, masks), so
this tracer is untyped: shapes are checked by XLA's verifier when it compiles,
and the result by the checks against lmproof's kernels.

The tracer also keeps a tape of the decoder's operations (`Rec`), for
`LMProofJax.Ops.grad`: StableHLO has no autodiff, so the backward pass is traced
too, from each operation's vector–Jacobian product.

`run` hands the text and the arguments to the PJRT shim of
[jaxproof](../../jaxproof) (`jp_run`, `native/jaxproof-pjrt.c`), which compiles
it on XLA's CPU client and returns every result. Core Lean only.
-/

namespace LMProof.Jax

/-- A value of the program being traced: its name (`%7`, `%arg2`) and shape. -/
structure Val where
  name : String
  shape : List Nat
  deriving Inhabited

/-- How the decoder made a value, with what its gradient needs. -/
inductive Rec where
  | embed (ids : Val) (vocab : Nat) (E : Val)
  | linear (W x : Val)
  | rmsnorm (x w inv : Val)
  | rope (batch n heads hd : Nat) (cos negSin : Val)
  | attention (batch n nh nkv hd : Nat) (scale : Float) (qt kt vt p : Val)
  | swiglu (g u sig : Val)
  | add (a b : Val)
  | scale (k : Float) (x : Val)
  | crossEntropy (rows : Nat) (probs onehot : Val)
  /-- An operation with no gradient yet (`what`): `grad` through it panics. -/
  | noGrad (what : String)
  deriving Inhabited

/-- A tape entry: the value made, how, and the values it was made from. -/
structure Entry where
  out : Val
  how : Rec
  inputs : List Val

structure St where
  lines : Array String := #[]
  next : Nat := 0
  args : Array (List Nat × FloatArray) := #[]
  tape : Array Entry := #[]

abbrev B := StateM St

def ty (s : List Nat) (elt : String := "f64") : String :=
  "tensor<" ++ String.join (s.map fun n => s!"{n}x") ++ elt ++ ">"

def dimsStr (ds : List Nat) : String := "[" ++ ", ".intercalate (ds.map toString) ++ "]"

def i64s (ds : List Nat) : String := "array<i64: " ++ ", ".intercalate (ds.map toString) ++ ">"

/-- `0x` and sixteen hex digits: a float's bits, as MLIR reads them. -/
def hexBits (x : Float) : String :=
  let digits := Nat.toDigits 16 x.toBits.toNat
  "0x" ++ String.ofList (List.replicate (16 - digits.length) '0' ++ digits.map Char.toUpper)

/-- Print `rhs` as a new value of shape `s`. -/
def emit (s : List Nat) (rhs : String) : B Val := do
  let st ← get
  let v := s!"%{st.next}"
  set { st with lines := st.lines.push s!"    {v} = {rhs}", next := st.next + 1 }
  return ⟨v, s⟩

/-- A new function argument, holding `data` (row-major). -/
def arg (s : List Nat) (data : FloatArray) : B Val := do
  let st ← get
  let i := st.args.size
  set { st with args := st.args.push (s, data) }
  return ⟨s!"%arg{i}", s⟩

def record (out : Val) (how : Rec) (inputs : List Val) : B Unit :=
  modify fun st => { st with tape := st.tape.push ⟨out, how, inputs⟩ }

/-- Record `v` as a result with no gradient rule: `what` runs forward only. -/
def noGradAs (what : String) (v : Val) : B Val := do
  record v (.noGrad what) []
  return v

/-- Every weight as a program argument, in order, looked up by name. -/
def argsOf (ws : Array (String × List Nat × FloatArray)) : B (String → Val) := do
  let mut vs : Std.HashMap String Val := {}
  for (nm, shape, v) in ws do vs := vs.insert nm (← arg shape v)
  return fun nm => vs.getD nm default

/-! ## Operations -/

/-- A constant tensor, every entry `c`. -/
def splat (s : List Nat) (c : Float) : B Val :=
  emit s s!"stablehlo.constant dense<{hexBits c}> : {ty s}"

def binop (op : String) (a b : Val) : B Val :=
  emit a.shape s!"stablehlo.{op} {a.name}, {b.name} : {ty a.shape}"

def add := binop "add"
def sub := binop "subtract"
def mul := binop "multiply"
def div := binop "divide"

def unop (op : String) (a : Val) : B Val :=
  emit a.shape s!"stablehlo.{op} {a.name} : {ty a.shape}"

def exp := unop "exponential"
def log := unop "log"
def sqrt := unop "sqrt"
def neg := unop "negate"

/-- `a` broadcast to `s`, its dimension `i` becoming dimension `dims[i]`. -/
def bcast (a : Val) (dims : List Nat) (s : List Nat) : B Val :=
  emit s s!"stablehlo.broadcast_in_dim {a.name}, dims = {dimsStr dims} : ({ty a.shape}) -> {ty s}"

def reshape (a : Val) (s : List Nat) : B Val :=
  emit s s!"stablehlo.reshape {a.name} : ({ty a.shape}) -> {ty s}"

def transpose (a : Val) (perm : List Nat) : B Val :=
  let s := perm.map fun p => a.shape.getD p 0
  emit s s!"stablehlo.transpose {a.name}, dims = {dimsStr perm} : ({ty a.shape}) -> {ty s}"

/-- `dot_general`: batch dimensions first, then `a`'s free dimensions, then `b`'s. -/
def dot (a b : Val) (batchA batchB contrA contrB : List Nat) : B Val :=
  let free (v : Val) (skip : List Nat) := (List.range v.shape.length).filter (· ∉ skip) |>.map (v.shape.getD · 0)
  let s := batchA.map (a.shape.getD · 0) ++ free a (batchA ++ contrA) ++ free b (batchB ++ contrB)
  let bd := if batchA.isEmpty then "" else s!"batching_dims = {dimsStr batchA} x {dimsStr batchB}, "
  emit s s!"stablehlo.dot_general {a.name}, {b.name}, {bd}contracting_dims = {dimsStr contrA} x {dimsStr contrB} : \
    ({ty a.shape}, {ty b.shape}) -> {ty s}"

/-- Reduce dimensions `dims` of `a` with `op` (`add` from 0, `maximum` from -∞). -/
def reduce (op : String) (a : Val) (dims : List Nat) : B Val := do
  let init := if op == "maximum" then -(1.0 / 0.0) else 0.0
  let z ← splat [] init
  let s := (List.range a.shape.length).filter (· ∉ dims) |>.map (a.shape.getD · 0)
  emit s s!"stablehlo.reduce({a.name} init: {z.name}) applies stablehlo.{op} across dimensions = {dimsStr dims} : \
    ({ty a.shape}, {ty []}) -> {ty s}"

def sum (a : Val) (dims : List Nat) : B Val := reduce "add" a dims
def maxOf (a : Val) (dims : List Nat) : B Val := reduce "maximum" a dims

/-- `a[lo:hi]` along dimension `d`. -/
def slice (a : Val) (d lo hi : Nat) : B Val :=
  let s := a.shape.set d (hi - lo)
  let starts := a.shape.mapIdx fun i _ => if i == d then lo else 0
  let limits := a.shape.mapIdx fun i n => if i == d then hi else n
  emit s s!"\"stablehlo.slice\"({a.name}) \{start_indices = {i64s starts}, limit_indices = {i64s limits}, \
    strides = {i64s (a.shape.map fun _ => 1)}} : ({ty a.shape}) -> {ty s}"

/-- `a` and `b` joined along dimension `d`. -/
def concat (a b : Val) (d : Nat) : B Val :=
  let s := a.shape.set d (a.shape.getD d 0 + b.shape.getD d 0)
  emit s s!"\"stablehlo.concatenate\"({a.name}, {b.name}) \{dimension = {d} : i64} : \
    ({ty a.shape}, {ty b.shape}) -> {ty s}"

/-- Float token ids (exact integers) as `i64`. -/
def toInt (a : Val) : B Val :=
  emit a.shape s!"stablehlo.convert {a.name} : ({ty a.shape}) -> {ty a.shape "i64"}"

/-- `1` where dimension `d` of the index equals `ids`, broadcast along `dims`, else `0`:
`onehot ids [rows] 1 [rows, vocab]` is the one-hot matrix of `ids`. -/
def onehot (ids : Val) (d : Nat) (dims : List Nat) (s : List Nat) : B Val := do
  let io ← emit s s!"\"stablehlo.iota\"() \{iota_dimension = {d} : i64} : () -> {ty s "i64"}"
  let ib ← emit s s!"stablehlo.broadcast_in_dim {ids.name}, dims = {dimsStr dims} : ({ty ids.shape "i64"}) -> {ty s "i64"}"
  let c ← emit s s!"stablehlo.compare EQ, {io.name}, {ib.name}, SIGNED : ({ty s "i64"}, {ty s "i64"}) -> {ty s "i1"}"
  emit s s!"stablehlo.convert {c.name} : ({ty s "i1"}) -> {ty s}"

/-- `1` where `cmp` (`GT`, `EQ`, `LT`, …) holds of `a` and `b`, else `0`. -/
def compareF (cmp : String) (a b : Val) : B Val := do
  let s := a.shape
  let c ← emit s s!"stablehlo.compare {cmp}, {a.name}, {b.name}, FLOAT : ({ty s}, {ty s}) -> {ty s "i1"}"
  emit s s!"stablehlo.convert {c.name} : ({ty s "i1"}) -> {ty s}"

/-- `1` where index `i` along `di` is less than index `j` along `dj`, else `0`, in shape `s`. -/
def indexLess (s : List Nat) (di dj : Nat) : B Val := do
  let i ← emit s s!"\"stablehlo.iota\"() \{iota_dimension = {di} : i64} : () -> {ty s "i64"}"
  let j ← emit s s!"\"stablehlo.iota\"() \{iota_dimension = {dj} : i64} : () -> {ty s "i64"}"
  let c ← emit s s!"stablehlo.compare LT, {i.name}, {j.name}, SIGNED : ({ty s "i64"}, {ty s "i64"}) -> {ty s "i1"}"
  emit s s!"stablehlo.convert {c.name} : ({ty s "i1"}) -> {ty s}"

/-- `a` where index `i` along `di` is at least index `j` along `dj` (causal), else `-∞`. -/
def causal (a : Val) (di dj : Nat) : B Val := do
  let s := a.shape
  let i ← emit s s!"\"stablehlo.iota\"() \{iota_dimension = {di} : i64} : () -> {ty s "i64"}"
  let j ← emit s s!"\"stablehlo.iota\"() \{iota_dimension = {dj} : i64} : () -> {ty s "i64"}"
  let c ← emit s s!"stablehlo.compare GE, {i.name}, {j.name}, SIGNED : ({ty s "i64"}, {ty s "i64"}) -> {ty s "i1"}"
  let ninf ← splat s (-(1.0 / 0.0))
  emit s s!"stablehlo.select {c.name}, {a.name}, {ninf.name} : ({ty s "i1"}, {ty s}, {ty s}) -> {ty s}"

/-- Rows `ids` of the table `E` (`vocab × d`); `ids` is `rows × 1`, `i64`. -/
def gather (E : Val) (ids : Val) : B Val :=
  let d := E.shape.getD 1 0
  let s := [ids.shape.getD 0 0, d]
  emit s s!"\"stablehlo.gather\"({E.name}, {ids.name}) \{dimension_numbers = #stablehlo.gather<offset_dims = [1], \
    collapsed_slice_dims = [0], start_index_map = [0], index_vector_dim = 1>, slice_sizes = {i64s [1, d]}, \
    indices_are_sorted = false} : ({ty E.shape}, {ty ids.shape "i64"}) -> {ty s}"

/-! ## Printing and running -/

/-- The traced function, returning `outs`. -/
def St.text (st : St) (outs : List Val) : String :=
  let params := st.args.toList.zipIdx.map fun ((sh, _), i) => s!"%arg{i}: {ty sh}"
  let tys := outs.map (ty ·.shape)
  let resTy := if tys.length == 1 then ", ".intercalate tys else "(" ++ ", ".intercalate tys ++ ")"
  s!"func.func @main({", ".intercalate params}) -> {resTy} \{\n" ++
    String.join (st.lines.toList.map (· ++ "\n")) ++
    s!"    return {", ".intercalate (outs.map (·.name))} : {", ".intercalate tys}\n}\n"

@[extern "jp_run"]
opaque runRaw (plugin code : @& String) (args : @& Array FloatArray)
  (dims : @& Array (Array UInt64)) (f32 : UInt8) : IO (Array FloatArray)

/-- `$JAXPROOF_PJRT`, or the CPU plugin `../jaxproof/scripts/fetch-pjrt.sh` fetches. -/
def pluginPath : IO String := do
  return (← IO.getEnv "JAXPROOF_PJRT").getD "../jaxproof/.lake/pjrt/xla_cpu_pjrt.so"

/-- Trace `prog` and run it on XLA: every result, row-major. -/
def run (prog : B (List Val)) : IO (Array FloatArray) := do
  let (outs, st) := prog.run {}
  let dims := st.args.map fun (s, _) => s.toArray.map (·.toUInt64)
  runRaw (← pluginPath) (st.text outs) (st.args.map (·.2)) dims 0

/-- The text `prog` traces to, for printing. -/
def text (prog : B (List Val)) : String :=
  let (outs, st) := prog.run {}
  st.text outs

end LMProof.Jax
