import LMProofExperts.Files

/-!
# A copy of a model with 4-bit weights

`quantizeModel` reads a model's files and writes one file with every matrix in groups, as
`LMProof.Quant` and MLX make them. What is not a matrix, or has rows that are no whole number of groups,
is copied. Each matrix is followed by its scales and biases, and all of an expert lies together, so it
is one read. One matrix for each thread is in memory at a time.

The names are those that MLX's own programs read.
-/

namespace LMProofExperts

open LMProof (Safetensors.DType)
open LMProof
open Ele.RandomAccess (File)
open Lean (Json)

/-- A tensor of the new file, or three. -/
structure Item where
  source : Place
  /-- To be cut into groups. -/
  small : Option Kind
  parts : List (String × Safetensors.DType × List Nat)

def Item.bytes (t : Item) : Nat := t.parts.foldl (fun n (_, dt, sh) => n + Safetensors.numel sh * dt.bytes) 0

def Item.make (bits size : Nat) (t : Item) : IO ByteArray := do
  let bs ← readAll t.source.file t.source.start t.source.bytes
  match t.small with
  | some kind => return quantize bits size kind bs 0 (Safetensors.numel t.source.shape)
  | none => return bs

def item (bits size : Nat) (name : String) (p : Place) : Item :=
  match Kind.of? p.dtype, p.shape with
  | some kind, [o, i] =>
    if i % size == 0 && i != 0 && name.endsWith ".weight" then
      let base := (name.dropEnd ".weight".length).toString
      let k := kind.scale.dtype
      { source := p, small := some kind
        parts := [(name, .u32, [o, i * bits / 32]), (base ++ ".scales", k, [o, i / size]), (base ++ ".biases", k, [o, i / size])] }
    else plain
  | _, _ => plain
where
  plain : Item := { source := p, small := none, parts := [(name, p.dtype, p.shape)] }

/-- What the tensors of one expert have in common, and a name of its own for any other. -/
def family (name : String) : String :=
  match name.splitOn ".experts." with
  | [a, b] => a ++ ".experts." ++ (b.splitOn ".").headD ""
  | _ => name

/-- The tensors in the order they had, but each family where its first one was. -/
def ordered (fs : Files) : Array (String × Place) :=
  let sorted := fs.toArray.qsort fun (_, p) (_, q) => p.id < q.id || (p.id == q.id && p.start < q.start)
  let families : Std.HashMap String (Array (String × Place)) := sorted.foldl (fun m t =>
    m.insert (family t.1) ((m.getD (family t.1) #[]).push t)) ∅
  sorted.flatMap fun t =>
    let f := families.getD (family t.1) #[]
    if (f[0]?.map (·.1)) == some t.1 then f else #[]

/-- Write a copy of the model in `src` to `dst`, with weights of `bits` bits in groups of `size`. -/
def quantizeModel (src dst : System.FilePath) (bits : Nat := 4) (size : Nat := 64) (threads : Nat := 4) : IO Unit := do
  unless [2, 4, 8].contains bits && size != 0 && size * bits % 32 == 0 do
    throw (.userError s!"{bits} bits in groups of {size} are not supported")
  let json ← IO.ofExcept (Json.parse (← IO.FS.readFile (src / "config.json")))
  if (json.getObjVal? "quantization").toBool || (json.getObjVal? "quantization_config").toBool then
    throw (.userError s!"{src} has small weights already")
  let fs ← Files.open src
  if ← dst.pathExists then throw (.userError s!"{dst} exists")
  IO.FS.createDirAll dst
  let items := (ordered fs).map fun (name, p) => item bits size name p
  let head := Safetensors.preamble (items.toList.flatMap (·.parts)) [("format", "mlx")]
  let out ← File.open (dst / "model.safetensors") .create
  out.pwrite 0 head
  let mut at' := head.size
  let mut i := 0
  while i < items.size do
    let now := items.extract i (i + max threads 1)
    let tasks ← now.mapM fun t => IO.asTask (t.make bits size)
    for (t, task) in now.zip tasks do
      let bs ← IO.ofExcept task.get
      if bs.size != t.bytes then throw (.userError "a tensor has the wrong size")
      out.pwrite at' bs
      at' := at' + bs.size
    i := i + now.size
  out.sync
  -- Last, so that a copy that was not finished is not taken for a model.
  let q := Json.mkObj [("group_size", size), ("bits", bits)]
  IO.FS.writeFile (dst / "config.json") ((json.setObjVal! "quantization" q).setObjVal! "quantization_config" q).pretty

end LMProofExperts
