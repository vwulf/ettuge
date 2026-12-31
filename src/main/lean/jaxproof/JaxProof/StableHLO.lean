import JaxProof.Hlo
import Std.Data.HashMap

/-!
# Printing StableHLO

`Hlo.print` turns a program into one MLIR `func.func @main` in the StableHLO
dialect, the textual form XLA's PJRT clients compile (format `"mlir"`), and
lists the literals it hoisted out as the function's arguments.

* **Literals become arguments.** Every `lit`, and the scalar of every
  `splat` (broadcast with `broadcast_in_dim`), is a function argument, so a
  program traced again with other weights, inputs or scale prints the same
  text and compiles once. Equal literals (by shape and bits) share one
  argument.
* **Equal operations are printed once.** A program is a tree, and `BlockT.run`
  reuses a value (the input feeds the queries, the keys, the values and the
  residual), so the tree repeats subtrees. Each operation is printed with its
  operands' names; an operation already printed with the same text gets the
  same name, so the module has every value once, as the traced Python would.
* **Exact constants.** The one constant left in the text, the `0` a row sum
  starts from, prints as its 64 bits in hex (`dense<0x0000000000000000>`);
  arguments travel as bits. Nothing is rounded on the way.

Every value is `f64` (`Printed.toF32` makes an `f32` copy for Metal). The
shapes come from the types; nothing is inferred.

Core Lean only.
-/

namespace JaxProof

open ProofFormer

/-- `tensor<2x3xf64>`; `tensor<f64>` for a scalar. -/
def tensorTy (s : List Nat) (elt : String := "f64") : String :=
  "tensor<" ++ String.join (s.map fun n => s!"{n}x") ++ elt ++ ">"

/-- `0x` and sixteen hex digits: a float's bits, as MLIR reads them. -/
def hexBits (x : Float) : String :=
  let digits := Nat.toDigits 16 x.toBits.toNat
  "0x" ++ String.ofList (List.replicate (16 - digits.length) '0' ++ digits.map Char.toUpper)

namespace Printer

structure St where
  lines : Array String := #[]
  /-- Operation text to the name it was printed under. -/
  names : Std.HashMap String String := {}
  /-- Hoisted literals: shape and row-major data, in argument order. -/
  args : Array (List Nat × FloatArray) := #[]
  /-- Arguments by `litHash`, to find an equal literal. -/
  byHash : Std.HashMap UInt64 (Array Nat) := {}
  next : Nat := 0
  /-- For the checks only: print `max` as `stablehlo.minimum`, a wrong printer
  whose output still type checks, to show that the checks notice. -/
  mutant : Bool := false

abbrev M := StateM St

/-- The name of the value `rhs` computes, printing it the first time. -/
def value (rhs : String) : M String := do
  let s ← get
  if let some v := s.names[rhs]? then return v
  let v := s!"%{s.next}"
  set { s with lines := s.lines.push s!"    {v} = {rhs}", names := s.names.insert rhs v,
               next := s.next + 1 }
  return v

/-- A hash of a literal's shape and bits. -/
def litHash (s : List Nat) (data : FloatArray) : UInt64 :=
  data.foldl (fun h x => mixHash h x.toBits) (hash s)

/-- The same shape and the same bits. -/
def sameLit (s : List Nat) (data : FloatArray) (s' : List Nat) (data' : FloatArray) : Bool :=
  s == s' && data.size == data'.size &&
    (List.range data.size).all fun i => data[i]!.toBits == data'[i]!.toBits

/-- An argument for a literal, shared with an equal one. -/
def arg (s : List Nat) (data : List Float) : M String := do
  let fa : FloatArray := ⟨data.toArray⟩
  let h := litHash s fa
  let st ← get
  let seen := st.byHash.getD h #[]
  if let some i := seen.find? fun i => let (s', d') := st.args[i]!; sameLit s fa s' d' then
    return s!"%arg{i}"
  let i := st.args.size
  set { st with args := st.args.push (s, fa), byHash := st.byHash.insert h (seen.push i) }
  return s!"%arg{i}"

def binop (op : String) (s : List Nat) (a b : String) : String :=
  s!"stablehlo.{op} {a}, {b} : {tensorTy s}"

/-- Print a program's operations; returns the name of its value. -/
def go : {s : List Nat} → Hlo Float s → M String
  | s, .lit x => arg s (Dense.toList s x)
  | s, .splat _ c => do
    let x ← arg [] [c]
    value s!"stablehlo.broadcast_in_dim {x}, dims = [] : ({tensorTy []}) -> {tensorTy s}"
  | s, .add a b => do binop "add" s (← go a) (← go b) |> value
  | s, .div a b => do binop "divide" s (← go a) (← go b) |> value
  | s, .max a b => do
    let op := if (← get).mutant then "minimum" else "maximum"
    binop op s (← go a) (← go b) |> value
  | s, .exp a => do value s!"stablehlo.exponential {← go a} : {tensorTy s}"
  | _, .dotNT (n := n) (m := m) (k := k) a b => do
    value s!"stablehlo.dot_general {← go a}, {← go b}, contracting_dims = [1] x [1] : \
      ({tensorTy [n, k]}, {tensorTy [m, k]}) -> {tensorTy [n, m]}"
  | _, .dotNN (n := n) (m := m) (d := d) a b => do
    value s!"stablehlo.dot_general {← go a}, {← go b}, contracting_dims = [1] x [0] : \
      ({tensorTy [n, m]}, {tensorTy [m, d]}) -> {tensorTy [n, d]}"
  | _, .transpose (n := n) (m := m) a => do
    value s!"stablehlo.transpose {← go a}, dims = [1, 0] : ({tensorTy [n, m]}) -> {tensorTy [m, n]}"
  | _, .rowSum (n := n) (m := m) a => do
    let x ← go a
    let zero ← value s!"stablehlo.constant dense<{hexBits 0}> : {tensorTy []}"
    value s!"stablehlo.reduce({x} init: {zero}) applies stablehlo.add across dimensions = [1] : \
      ({tensorTy [n, m]}, {tensorTy []}) -> {tensorTy [n]}"
  | _, .bcastRow (n := n) (o := o) b => do
    value s!"stablehlo.broadcast_in_dim {← go b}, dims = [1] : ({tensorTy [o]}) -> {tensorTy [n, o]}"
  | _, .bcastCol (n := n) (m := m) v => do
    value s!"stablehlo.broadcast_in_dim {← go v}, dims = [0] : ({tensorTy [n]}) -> {tensorTy [n, m]}"
  | s, .mul a b => do binop "multiply" s (← go a) (← go b) |> value
  | s, .sub a b => do binop "subtract" s (← go a) (← go b) |> value
  | s, .sqrt a => do value s!"stablehlo.sqrt {← go a} : {tensorTy s}"
  | s, .selectPos x g => do
    let xv ← go x
    let gv ← go g
    let zero ← value s!"stablehlo.constant dense<{hexBits 0}> : {tensorTy s}"
    let c ← value s!"stablehlo.compare GT, {xv}, {zero}, FLOAT : \
      ({tensorTy s}, {tensorTy s}) -> {tensorTy s "i1"}"
    value s!"stablehlo.select {c}, {gv}, {zero} : \
      ({tensorTy s "i1"}, {tensorTy s}, {tensorTy s}) -> {tensorTy s}"
  | _, .sum0 (n := n) (s := s) a => do
    let x ← go a
    let zero ← value s!"stablehlo.constant dense<{hexBits 0}> : {tensorTy []}"
    value s!"stablehlo.reduce({x} init: {zero}) applies stablehlo.add across dimensions = [0] : \
      ({tensorTy (n :: s)}, {tensorTy []}) -> {tensorTy s}"

end Printer

/-- A printed program: the module's text and its arguments, the hoisted
literals, as shapes and row-major data. -/
structure Printed where
  text : String
  args : Array (List Nat × FloatArray)

/-- A program of any shape, for a function with several results. -/
structure AnyHlo where
  shape : List Nat
  hlo : Hlo Float shape

/-- Print programs as one StableHLO function, `@main`, with one result each,
in order. Values they share are printed once. -/
def printMany (hs : List AnyHlo) (mutant : Bool := false) : Printed :=
  let (rs, st) := (hs.mapM (fun (p : AnyHlo) => Printer.go p.hlo) : Printer.M (List String)).run { mutant }
  let params := st.args.toList.zipIdx.map fun ((sh, _), i) => s!"%arg{i}: {tensorTy sh}"
  let tys := hs.map fun (p : AnyHlo) => tensorTy p.shape
  let resTy := if tys.length == 1 then ", ".intercalate tys else "(" ++ ", ".intercalate tys ++ ")"
  let text :=
    s!"func.func @main({", ".intercalate params}) -> {resTy} \{\n" ++
    String.join (st.lines.toList.map (· ++ "\n")) ++
    s!"    return {", ".intercalate rs} : {", ".intercalate tys}\n}\n"
  { text, args := st.args }

/-- The same program in `f32`, for a device with no `f64` (Metal). Every type
in the text is `tensor<…xf64>` and the only constants are zeros, so this is a
rewrite of the text: element types to `f32`, the zeros' 64 bits to 32. The
arguments stay `Float`; the shim rounds them as it copies them in.

With `highest`, each matrix product asks for `HIGHEST` precision. Left at the
default, XLA on an NVIDIA GPU rounds the inputs of an `f32` product to TF32
(10 bits of mantissa, not 23) to run it on the matrix hardware, so its error is
about `1e-3` and not `1e-7`. On the CPU the two are the same. -/
def Printed.toF32 (p : Printed) (highest : Bool := false) : Printed :=
  let text := (p.text.replace "f64>" "f32>").replace s!"dense<{hexBits 0}>" "dense<0x00000000>"
  -- `dot_general` is the one operation with `contracting_dims`, printed two ways.
  let text := if !highest then text else
    ["[1] x [1]", "[1] x [0]"].foldl (init := text) fun t dims =>
      t.replace s!"contracting_dims = {dims} :" s!"contracting_dims = {dims}, precision = [HIGHEST, HIGHEST] :"
  { p with text }

/-- Print a program as a StableHLO module with one function, `@main`. -/
def Hlo.print {s : List Nat} (h : Hlo Float s) (mutant : Bool := false) : Printed :=
  printMany [⟨s, h⟩] mutant

-- The printer on a small program: a row softmax of a 2 × 3 literal.
#guard (softmaxRowsHlo (2 : Float) (.lit (s := [2, 3]) (Dense.ofList 0 [2, 3] [1, 2, 3, 4, 5, 6]))).print.text ==
  "func.func @main(%arg0: tensor<2x3xf64>, %arg1: tensor<f64>) -> tensor<2x3xf64> {\n" ++
  "    %0 = stablehlo.broadcast_in_dim %arg1, dims = [] : (tensor<f64>) -> tensor<2x3xf64>\n" ++
  "    %1 = stablehlo.divide %arg0, %0 : tensor<2x3xf64>\n" ++
  "    %2 = stablehlo.exponential %1 : tensor<2x3xf64>\n" ++
  "    %3 = stablehlo.constant dense<0x0000000000000000> : tensor<f64>\n" ++
  "    %4 = stablehlo.reduce(%2 init: %3) applies stablehlo.add across dimensions = [1] : (tensor<2x3xf64>, tensor<f64>) -> tensor<2xf64>\n" ++
  "    %5 = stablehlo.broadcast_in_dim %4, dims = [0] : (tensor<2xf64>) -> tensor<2x3xf64>\n" ++
  "    %6 = stablehlo.divide %2, %5 : tensor<2x3xf64>\n" ++
  "    return %6 : tensor<2x3xf64>\n}\n"

-- Its f32 copy, for Metal: the same operations, every type f32, the zero in 32 bits.
#guard (softmaxRowsHlo (2 : Float) (.lit (s := [2, 3]) (Dense.ofList 0 [2, 3] [1, 2, 3, 4, 5, 6]))).print.toF32.text ==
  "func.func @main(%arg0: tensor<2x3xf32>, %arg1: tensor<f32>) -> tensor<2x3xf32> {\n" ++
  "    %0 = stablehlo.broadcast_in_dim %arg1, dims = [] : (tensor<f32>) -> tensor<2x3xf32>\n" ++
  "    %1 = stablehlo.divide %arg0, %0 : tensor<2x3xf32>\n" ++
  "    %2 = stablehlo.exponential %1 : tensor<2x3xf32>\n" ++
  "    %3 = stablehlo.constant dense<0x00000000> : tensor<f32>\n" ++
  "    %4 = stablehlo.reduce(%2 init: %3) applies stablehlo.add across dimensions = [1] : (tensor<2x3xf32>, tensor<f32>) -> tensor<2xf32>\n" ++
  "    %5 = stablehlo.broadcast_in_dim %4, dims = [0] : (tensor<2xf32>) -> tensor<2x3xf32>\n" ++
  "    %6 = stablehlo.divide %2, %5 : tensor<2x3xf32>\n" ++
  "    return %6 : tensor<2x3xf32>\n}\n"

-- Every product of a block asks for `HIGHEST` when told to, and none otherwise.
#guard
  let a : Hlo Float [2, 3] := .lit (Dense.ofList 0 [2, 3] [1, 2, 3, 4, 5, 6])
  let p := (Hlo.dotNN (.dotNT a a) a).print
  let count (t : String) (w : String) := (t.splitOn w).length - 1
  count p.text "dot_general" == 2 && count (p.toF32 true).text "[HIGHEST, HIGHEST] : " == 2 &&
    count p.toF32.text "HIGHEST" == 0

end JaxProof
