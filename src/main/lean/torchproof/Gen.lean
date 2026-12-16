/-!
# `torchproof-gen`: bindings for every op in tch's shim

tch-rs generates `torch_api_generated.cpp` from PyTorch's op declarations: one
`atg_<op>` C function per ATen op, about 2,600 of them. This program reads that
file and writes the Lean side (`TorchProof/Ops.lean`, one `@[extern]`
declaration per op) and the C++ glue (`ffi/ops.cpp`, which unpacks Lean values,
calls the shim and turns its error into an `IO.userError`).

    lake exe torchproof-gen .lake/tch/torch_api_generated.cpp

How C parameters become Lean arguments (the shim's own conventions):

| C parameters | Lean |
| --- | --- |
| `tensor x` | `@& Tensor`, or `@& Option Tensor` when the op takes `x ? … : nullopt` |
| `int64_t *x_data, int x_len` | `@& Array Int64`, or `@& Option (Array Int64)` when null means none |
| `double *x_data, int x_len` | `@& FloatArray` |
| `tensor *x_data, int x_len` | `@& Array Tensor`, or `@& Array (Option Tensor)` for index lists |
| `char *x_ptr, int x_len` | `@& String` |
| `int64_t x_v, uint8_t x_null` | `@& Option Int64` (and the same for `double`) |
| `scalar x` | `Float` |
| `int x`, read as `(bool)x` | `Bool` |
| `int x` otherwise (a dtype or device code) | `Int32`; for an optional dtype, negative means none |
| `int64_t`, `double`, `int8_t` | `Int64`, `Float`, `Int8` |

An op that fills `n` output tensors returns `IO (Tensor × … × Tensor)`; one that
returns a list returns `IO (Array Tensor)`. An op with any other parameter shape
is skipped and listed in a comment at the end of `Ops.lean`.
-/

/-- One Lean argument, built from one or two C parameters. -/
inductive Arg where
  | tensor | optTensor | i64s | optI64s | f64s | tensors | optTensors | str
  | optI64 | optF64 | scalar | bool | i32 | i64 | f64 | i8
  deriving BEq, Inhabited

def Arg.lean : Arg → String
  | .tensor => "@& Tensor" | .optTensor => "@& Option Tensor"
  | .i64s => "@& Array Int64" | .optI64s => "@& Option (Array Int64)"
  | .f64s => "@& FloatArray" | .tensors => "@& Array Tensor"
  | .optTensors => "@& Array (Option Tensor)" | .str => "@& String"
  | .optI64 => "@& Option Int64" | .optF64 => "@& Option Float"
  | .scalar => "Float" | .bool => "Bool" | .i32 => "Int32" | .i64 => "Int64"
  | .f64 => "Float" | .i8 => "Int8"

/-- The C type of the argument as Lean passes it. -/
def Arg.cParam : Arg → String
  | .scalar | .f64 => "double" | .bool | .i8 => "uint8_t" | .i32 => "uint32_t"
  | .i64 => "uint64_t" | _ => "b_lean_obj_arg"

inductive Ret where
  | tensors (n : Nat) | list | unit | i64 | i32 | f64

def Ret.lean : Ret → String
  | .tensors 0 => "Unit"
  | .tensors n => " × ".intercalate (List.replicate n "Tensor")
  | .list => "Array Tensor" | .unit => "Unit" | .i64 => "Int64" | .i32 => "Int32"
  | .f64 => "Float"

structure Op where
  cname : String
  ret : Ret
  args : Array (String × Arg)
  sig : String

def contains (s pat : String) : Bool := (s.splitOn pat).length > 1

def strip (s : String) : String := s.trimAscii.toString

/-- `int64_t *size_data` ↦ (`int64_t *`, `size_data`). -/
def splitParam (p : String) : String × String :=
  let p := strip p
  let ws := p.splitOn " "
  let name := ws.getLast!
  let ty := " ".intercalate ws.dropLast
  if name.startsWith "*" then (ty ++ " *", name.drop 1 |>.toString) else (ty, name)

def stripSuffix (s suf : String) : String := (s.dropEnd suf.length).toString

/-- Group the C parameters into Lean arguments, or fail on a shape we don't bind. -/
partial def groupParams (ps : Array (String × String)) (body : String) :
    Except String (Bool × Array (String × Arg)) := go 0 false #[]
where
  go (i : Nat) (out : Bool) (acc : Array (String × Arg)) :
      Except String (Bool × Array (String × Arg)) := do
    if h : i < ps.size then
      let (ty, n) := ps[i]
      let next := ps[i+1]?
      let pairedLen (suf : String) : Bool :=
        n.endsWith suf && next.any fun (t, m) => t == "int" && m == stripSuffix n suf ++ "_len"
      if ty == "tensor *" && n == "out__" then go (i+1) true acc
      else if ty == "int64_t *" && pairedLen "_data" then
        let a := if contains body s!"{n} == nullptr" then Arg.optI64s else .i64s
        go (i+2) out (acc.push (stripSuffix n "_data", a))
      else if ty == "double *" && pairedLen "_data" then
        if contains body s!"{n} == nullptr" then throw s!"optional double list {n}"
        go (i+2) out (acc.push (stripSuffix n "_data", .f64s))
      else if ty == "tensor *" && pairedLen "_data" then
        let a := if contains body s!"of_carray_tensor_opt({n}" then Arg.optTensors else .tensors
        go (i+2) out (acc.push (stripSuffix n "_data", a))
      else if ty == "char* *" || ty == "char *" || ty == "char*" then
        if pairedLen "_ptr" then go (i+2) out (acc.push (stripSuffix n "_ptr", .str))
        else throw s!"char parameter {n}"
      else if n.endsWith "_v" && next.any (fun (t, m) => t == "uint8_t" && m == stripSuffix n "_v" ++ "_null") then
        let base := stripSuffix n "_v"
        match ty with
        | "int64_t" => go (i+2) out (acc.push (base, .optI64))
        | "double" => go (i+2) out (acc.push (base, .optF64))
        | _ => throw s!"optional {ty} {n}"
      else match ty with
        | "tensor" =>
          let a := if contains body s!"({n} ? " then Arg.optTensor else .tensor
          go (i+1) out (acc.push (n, a))
        | "scalar" =>
          if contains body s!"({n} ? " then throw s!"optional scalar {n}"
          go (i+1) out (acc.push (n, .scalar))
        | "int" => go (i+1) out (acc.push (n, if contains body s!"(bool){n}" then .bool else .i32))
        | "int64_t" => go (i+1) out (acc.push (n, .i64))
        | "double" => go (i+1) out (acc.push (n, .f64))
        | "int8_t" => go (i+1) out (acc.push (n, .i8))
        | _ => throw s!"parameter {ty} {n}"
    else return (out, acc)

/-- How many `out__[k] = new` slots the body fills. -/
def outArity (body : String) : Nat :=
  (List.range 16).foldl (fun n k => if contains body s!"out__[{k}] = new" then k + 1 else n) 0

def parseOp (header body : String) : Except String Op := do
  -- `RET atg_name(PARAMS) {`
  let some (pre, rest) := (match header.splitOn "atg_" with
    | pre :: rest => some (pre, "atg_".intercalate rest) | _ => none) | throw "no name"
  let cname := "atg_" ++ (rest.splitOn "(").head!
  let params := ((rest.splitOn "(").drop 1 |> "(".intercalate)
  let params := stripSuffix (strip params) ") {"
  let ps := if strip params == "" then #[] else (params.splitOn ", ").toArray.map splitParam
  let (hasOut, args) ← groupParams ps body
  let ret ← match strip pre, hasOut with
    | "void", true => pure (Ret.tensors (outArity body))
    | "void", false => pure .unit
    | "tensor *", false => pure .list
    | "int64_t", false => pure .i64
    | "int", false => pure .i32
    | "double", false => pure .f64
    | r, _ => throw s!"return type {r}"
  return { cname, ret, args, sig := stripSuffix (strip header) " {" }

/-- Lean's keywords and other words that can't be bare argument or op names. -/
def reserved : List String :=
  ["at", "by", "do", "else", "end", "for", "from", "fun", "have", "if", "import", "in",
   "let", "match", "open", "return", "show", "then", "to", "where", "with", "mut",
   "unless", "try", "catch", "finally", "break", "continue", "local", "scoped",
   "namespace", "section", "variable", "def", "theorem", "instance", "class",
   "structure", "inductive", "abbrev", "opaque", "axiom", "example", "deriving",
   "extends", "calc", "nomatch", "nofun", "partial", "private", "protected",
   "unsafe", "noncomputable", "macro", "syntax", "notation", "infix", "prefix",
   "postfix", "export", "attribute", "universe", "mutual", "set_option", "Type",
   "Sort", "Prop", "forall", "exists", "lemma", "omit", "include", "rec", "meta",
   "repeat", "while", "public", "module", "coinductive", "initialize", "sorry",
   "suffices", "obtain", "using", "hiding", "renaming", "termination_by",
   "decreasing_by", "nonrec", "builtin_initialize", "show_term", "deriving", "assert"]

def ident (s : String) : String :=
  if s.startsWith "_" || reserved.contains s || (s.toList.head?.any Char.isDigit) then s!"«{s}»" else s

/-! ## The Lean side -/

def leanDecl (op : Op) : String :=
  let name := ident (op.cname.drop 4).toString
  let args := op.args.toList.map fun (n, a) => s!"({ident n} : {a.lean})"
  let argStr := if args.isEmpty then "(u : Unit)" else " ".intercalate args
  s!"/-- `{op.sig}` -/\n@[extern \"tp_{op.cname.drop 4}\"] opaque {name} {argStr} : IO ({op.ret.lean})\n"

/-! ## The C++ side -/

def cDecl (op : Op) : String := Id.run do
  let fname := s!"tp_{op.cname.drop 4}"
  let mut params : Array String := #[]
  let mut pre : Array String := #[]
  let mut call : Array String := #[]
  let mut post : Array String := #[]
  if let .tensors _ := op.ret then call := call.push "out__"
  for (n, a) in op.args do
    let v := s!"a_{n}"
    params := params.push s!"{a.cParam} {v}"
    match a with
    | .tensor => call := call.push s!"un({v})"
    | .optTensor => call := call.push s!"opt_tensor({v})"
    | .i64s =>
      pre := pre.push s!"  I64s {v}_(({v}));"
      call := call.push s!"{v}_.data(), {v}_.len()"
    | .optI64s =>
      pre := pre.push s!"  I64s {v}_(lean_is_scalar({v}) ? nullptr : lean_ctor_get({v}, 0));"
      call := call.push s!"{v}_.data(), {v}_.len()"
    | .f64s => call := call.push s!"lean_float_array_cptr({v}), (int)lean_sarray_size({v})"
    | .tensors =>
      pre := pre.push s!"  Tensors {v}_({v}, false);"
      call := call.push s!"{v}_.data(), {v}_.len()"
    | .optTensors =>
      pre := pre.push s!"  Tensors {v}_({v}, true);"
      call := call.push s!"{v}_.data(), {v}_.len()"
    | .str => call := call.push s!"(char *)lean_string_cstr({v}), (int)(lean_string_size({v}) - 1)"
    | .optI64 => call := call.push s!"opt_i64_v({v}), (uint8_t)lean_is_scalar({v})"
    | .optF64 => call := call.push s!"opt_f64_v({v}), (uint8_t)lean_is_scalar({v})"
    | .scalar =>
      pre := pre.push s!"  scalar {v}_ = ats_float({v});"
      call := call.push s!"{v}_"
      post := post.push s!"  ats_free({v}_);"
    | .bool => call := call.push s!"(int){v}"
    | .i32 => call := call.push s!"(int)(int32_t){v}"
    | .i64 => call := call.push s!"(int64_t){v}"
    | .f64 => call := call.push v
    | .i8 => call := call.push s!"(int8_t){v}"
  if params.isEmpty then params := #["lean_obj_arg unit_"]
  let c := s!"{op.cname}({", ".intercalate call.toList})"
  let (body, result) := match op.ret with
    | .tensors 0 => ("  tensor out__[1] = {nullptr};\n" ++ s!"  {c};", "ok_unit()")
    | .tensors n => ("  tensor out__[16] = {nullptr};\n" ++ s!"  {c};", s!"ok_tensors(out__, {n})")
    | .unit => (s!"  {c};", "ok_unit()")
    | .list => (s!"  tensor *r_ = {c};", "ok_list(r_)")
    | .i64 => (s!"  int64_t r_ = {c};", "ok_box(lean_box_uint64((uint64_t)r_))")
    | .i32 => (s!"  int r_ = {c};", "ok_box(lean_box_uint32((uint32_t)(int32_t)r_))")
    | .f64 => (s!"  double r_ = {c};", "ok_box(lean_box_float(r_))")
  let lines := #[s!"lean_obj_res {fname}({", ".intercalate params.toList}) \{"] ++ pre ++ #[body]
    ++ #[s!"  lean_obj_res res_ = {result};"] ++ post ++ #["  return res_;", "}", ""]
  "\n".intercalate lines.toList

/-! ## Reading the shim -/

/-- Each `atg_` definition as (header line, body). -/
def definitions (src : String) : Array (String × String) := Id.run do
  let mut out := #[]
  let mut cur : Option (String × Array String) := none
  for line in src.splitOn "\n" do
    match cur with
    | some (h, b) =>
      if line == "}" then out := out.push (h, "\n".intercalate b.toList); cur := none
      else cur := some (h, b.push line)
    | none =>
      if contains line "atg_" && line.endsWith ") {" && !line.startsWith " " then cur := some (line, #[])
  return out

def main (argv : List String) : IO UInt32 := do
  let some path := argv.head? | IO.eprintln "usage: torchproof-gen torch_api_generated.cpp"; return 2
  let leanOut := argv[1]?.getD "TorchProof/Ops.lean"
  let cOut := argv[2]?.getD "ffi/ops.cpp"
  let src ← IO.FS.readFile path
  let defs := definitions src
  let mut ops : Array Op := #[]
  let mut skipped : Array String := #[]
  for (h, b) in defs do
    match parseOp h b with
    | .ok op => ops := ops.push op
    | .error e => skipped := skipped.push s!"{(h.splitOn "(").head!.splitOn " " |>.getLast!}: {e}"
  let leanSrc := String.join <|
    ["import TorchProof.FFI\n\n",
     "/-! Generated by `lake exe torchproof-gen` from tch's `torch_api_generated.cpp`; do not edit.\n",
     s!"{ops.size} ops. Argument conventions: see `Gen.lean`. An op whose name ends in `_` works\n",
     "in place: it changes its first tensor argument, which other Lean values may share. -/\n\n",
     "namespace TorchProof.Ops\n\nopen TorchProof\n\n"]
    ++ (ops.toList.map fun op => leanDecl op ++ "\n")
    ++ ["end TorchProof.Ops\n"]
    ++ (if skipped.isEmpty then [] else
        ["\n/-! Skipped:\n"] ++ skipped.toList.map (s!"* {·}\n") ++ ["-/\n"])
  let cSrc := String.join <|
    ["// Generated by `lake exe torchproof-gen` from tch's torch_api_generated.cpp; do not edit.\n",
     "#include \"torchproof.h\"\n\nextern \"C\" {\n\n"]
    ++ ops.toList.map cDecl ++ ["}  // extern \"C\"\n"]
  IO.FS.writeFile leanOut leanSrc
  IO.FS.writeFile cOut cSrc
  IO.println s!"{ops.size} ops written to {leanOut} and {cOut}; {skipped.size} skipped"
  for s in skipped do IO.println s!"  skipped {s}"
  return 0
