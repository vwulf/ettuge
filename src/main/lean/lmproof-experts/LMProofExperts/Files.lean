import LMProofExperts.Model
import LMProof.HfJson
import Ele.Ahead
import Ele.RandomAccess
import Std.Data.HashMap

/-!
# The model's own files as the source

Nothing is converted or copied first: the experts are read from the `safetensors` files that
the model came in. `Files.open` reads only the headers, which say where each tensor is.
`Model.open` then reads what stays in memory, and `Model.source` gets an expert when it is asked
for. What lies next to each other is read in one go: in OLMoE's files that is all of an expert,
12.6 MB.

A matrix of 4-bit weights is three tensors, `weight`, `scales` and `biases`, as MLX writes them.
MLX also joins the same matrix of all of a layer's experts into one tensor; an expert is then a
slice of each, and so nine reads. `Files.quantize` (`Convert.lean`) makes files where it is one.

Reading ahead is Ele's (`Ele.Ahead`), and so are the files (`Ele.RandomAccess`). With `uncached`
the system keeps no copy of its own, so the only memory used is what the pool has, and what is
on its way.

The headers' ranges are checked when the files are opened, and the shapes when a model is.
The format has no checksums, so a changed number is not noticed. A file that was cut short is.
-/

namespace LMProofExperts

open LMProof LMProof.Model
open Ele.RandomAccess (File)
open Lean (Json)

/-- A tensor in one of the files: `start` counts from the beginning of the file. -/
structure Place where
  file : File
  id : Nat
  start : Nat
  dtype : Safetensors.DType
  shape : List Nat

def Place.bytes (p : Place) : Nat := Safetensors.numel p.shape * p.dtype.bytes

/-- Part `e` of a tensor, by its first dimension. -/
def Place.slice (p : Place) (e : Nat) : Place :=
  let q := { p with shape := p.shape.drop 1 }
  { q with start := p.start + e * q.bytes }

/-- The tensors of all files of a model, by name. -/
abbrev Files := Std.HashMap String Place

private def bad {α : Type} (msg : String) : IO α := throw (.userError msg)

private def orFail {α : Type} (what : String) : Except String α → IO α
  | .ok a => pure a
  | .error e => bad s!"{what}: {e}"

/-- Read `len` bytes, all of them. -/
def readAll (f : File) (off len : Nat) : IO ByteArray := do
  let bs ← f.pread off len
  if bs.size != len then bad s!"the file ends after {off + bs.size} bytes, expected {off + len}"
  return bs

/-- The headers of every `.safetensors` file in a directory. -/
def Files.open (dir : System.FilePath) (uncached := false) : IO Files := do
  let paths := (← dir.readDir).map (·.path) |>.filter (·.extension == some "safetensors")
  if paths.isEmpty then bad s!"{dir}: no .safetensors files"
  let mut out : Files := ∅
  for (path, id) in (paths.qsort (·.toString < ·.toString)).zipIdx do
    let file ← File.open path .read uncached
    let what := path.toString
    let n ← orFail what (Safetensors.headerLength (← file.pread 0 8))
    let size ← file.size
    if 8 + n > size then bad s!"{what}: header length {n} runs past the end of the file"
    let (es, _) ← orFail what (Safetensors.entries (← readAll file 8 n) (size - (8 + n)))
    for e in es do
      if out.contains e.name then bad s!"{e.name} is in two files"
      out := out.insert e.name { file, id, start := 8 + n + e.start, dtype := e.dtype, shape := e.shape }
  return out

def Files.find (fs : Files) (name : String) : IO Place := do
  let some p := fs[name]? | bad s!"missing {name}"
  return p

def kindOf (name : String) (p : Place) : IO Kind := do
  let some k := Kind.of? p.dtype | bad s!"{name} is stored as {p.dtype.name}, which is not supported here"
  return k

/-- Read these places. Those that lie next to each other in a file are one read. -/
def readPlaces (ps : Array Place) : IO (Array (ByteArray × Nat)) := do
  let sorted := ps.zipIdx.qsort fun (p, _) (q, _) => p.id < q.id || (p.id == q.id && p.start < q.start)
  -- Each run: its first place, where it stops, and whose places are in it.
  let mut runs : Array (Place × Nat × Array (Nat × Nat)) := #[]
  for (p, i) in sorted do
    let stop := p.start + p.bytes
    match runs.back? with
    | some (first, e, mem) =>
      if e == p.start && first.id == p.id then runs := runs.pop.push (first, stop, mem.push (i, p.start - first.start))
      else runs := runs.push (p, stop, #[(i, 0)])
    | none => runs := runs.push (p, stop, #[(i, 0)])
  let mut out := Array.replicate ps.size (ByteArray.empty, 0)
  for (first, stop, mem) in runs do
    let bytes ← readAll first.file first.start (stop - first.start)
    for (i, off) in mem do out := out.set! i (bytes, off)
  return out

/-! ## Matrices, plain or in groups -/

/-- Where a matrix is. -/
inductive Home where
  | plain (kind : Kind) (at' : Place)
  | grouped (bits size : Nat) (codes : Place) (scaleKind : Kind) (scales : Place) (biasKind : Kind) (biases : Place)

def Home.places : Home → Array Place
  | .plain _ p => #[p]
  | .grouped _ _ c _ s _ b => #[c, s, b]

def Home.bytes (h : Home) : Nat := h.places.foldl (fun n p => n + p.bytes) 0

/-- The matrix, from what was read for its `places`. -/
def Home.packed (h : Home) (got : Array (ByteArray × Nat)) : Packed :=
  let at' := fun j => got.getD j (.empty, 0)
  match h with
  | .plain kind _ => .plain ⟨(at' 0).1, (at' 0).2, kind⟩
  | .grouped bits size _ sk _ bk _ =>
    .grouped { bytes := (at' 0).1, off := (at' 0).2, bits, size
               scale := ⟨(at' 1).1, (at' 1).2, sk⟩, bias := ⟨(at' 2).1, (at' 2).2, bk⟩ }

/-- Find the matrix `name` of `o` rows and `i` columns. With `part = (e, E)` it is number `e` of the `E`
that one tensor holds. The number of bits and the groups' size follow from the shapes. -/
def Files.home (fs : Files) (name : String) (o i : Nat) (part : Option (Nat × Nat) := none) : IO Home := do
  -- `rows` of `cols`, whatever `cols` is.
  let get := fun (name : String) => do
    let p ← fs.find name
    let wrong {α : Type} : IO α := bad s!"{name} has shape {p.shape}, expected {(part.map (·.2)).toList ++ [o]} and up to {i} columns"
    match part, p.shape with
    | none, [o', c] => if o' == o then return (p, c) else wrong
    | some (e, E), [E', o', c] => if E' == E && o' == o && e < E then return (p.slice e, c) else wrong
    | _, _ => wrong
  let (w, cols) ← get (name ++ ".weight")
  if w.dtype != .u32 then
    if cols != i then bad s!"{name}.weight has {cols} columns, expected {i}"
    return .plain (← kindOf name w) w
  let (s, g) ← get (name ++ ".scales")
  let (b, g') ← get (name ++ ".biases")
  let bits := cols * 32 / max i 1
  if !([2, 4, 8].contains bits) || bits * i != cols * 32 then bad s!"{name}: {cols} words for {i} numbers"
  let size := i / max g 1
  if g == 0 || g' != g || size * g != i || size * bits % 8 != 0 then
    bad s!"{name}: {g} scales and {g'} biases for {i} numbers of {bits} bits"
  return .grouped bits size w (← kindOf name s) s (← kindOf name b) b

def Files.packed (fs : Files) (name : String) (o i : Nat) : IO Packed := do
  let h ← fs.home name o i
  return h.packed (← readPlaces h.places)

def Files.vector (fs : Files) (name : String) (n : Nat) : IO FloatArray := do
  let p ← fs.find name
  if p.shape != [n] then bad s!"{name} has shape {p.shape}, expected {[n]}"
  let k ← kindOf name p
  return widen k (← readAll p.file p.start p.bytes) 0 n

/-! ## Names in the files -/

inductive Arch where
  | mixtral | olmoe
  deriving BEq, Repr

def Arch.router (_ : Arch) : String := "gate"
def Arch.half : Arch → String
  | .mixtral => "block_sparse_moe." | .olmoe => "mlp."
/-- An expert's gate, up and down matrices. -/
def Arch.parts : Arch → String × String × String
  | .mixtral => ("w1", "w3", "w2") | .olmoe => ("gate_proj", "up_proj", "down_proj")

/-- The same where one tensor holds that matrix of every expert, as in MLX's files. -/
def joined : String × String × String := ("switch_mlp.gate_proj", "switch_mlp.up_proj", "switch_mlp.down_proj")

/-- MLX's groups with a scale and a bias are the only kind of small weights that is read. -/
def checkQuant (j : Json) : Except String Unit := do
  for key in ["quantization", "quantization_config"] do
    if let .ok q := j.getObjVal? key then
      if let .ok m := q.getObjVal? "quant_method" then throw s!"weights made by {m.compress} are not supported"
      if let .ok m := q.getObjVal? "mode" then
        if m != Json.str "affine" then throw s!"quantization mode {m.compress} is not supported"

/-- An `OlmoeForCausalLM` or `MixtralForCausalLM` `config.json`. -/
def config (j : Json) : Except String (Arch × Config) := do
  checkQuant j
  if (HfJson.expectArch j "OlmoeForCausalLM").toBool then
    let base ← Hf.config (j.setObjVal! "architectures" (Json.arr #["LlamaForCausalLM"]))
    if let .ok s := j.getObjVal? "clip_qkv" then
      if !s.isNull then throw s!"clip_qkv {s.compress} is not supported"
    if base.tied then throw "a tied head is not supported"
    return (.olmoe, { base := { base with eps := HfJson.numD j "rms_norm_eps" 1e-5 }
                      experts := ← HfJson.nat j "num_experts", topK := ← HfJson.nat j "num_experts_per_tok"
                      qkNorm := true, normTopK := HfJson.flag j "norm_topk_prob" false })
  else
    let c ← Moe.config j
    return (.mixtral, { base := c.base, experts := c.experts, topK := c.topK })

/-! ## A model whose experts stay in its files -/

/-- Where an expert's three matrices are. -/
structure ExpertHome where
  gate : Home
  up : Home
  down : Home

def ExpertHome.bytes (h : ExpertHome) : Nat := h.gate.bytes + h.up.bytes + h.down.bytes

/-- Read an expert: in one go if all of it lies together. -/
def ExpertHome.read (h : ExpertHome) : IO Expert := do
  let (g, u, d) := (h.gate.places, h.up.places, h.down.places)
  let got ← readPlaces (g ++ u ++ d)
  return { gate := h.gate.packed (got.extract 0 g.size)
           up := h.up.packed (got.extract g.size (g.size + u.size))
           down := h.down.packed (got.extract (g.size + u.size) got.size) }

structure Model where
  config : Config
  weights : Weights
  /-- By layer and number. -/
  homes : Array (Array ExpertHome)

/-- Read what stays in memory, and find the experts. -/
def Model.open (dir : System.FilePath) (uncached := false) : IO Model := do
  let (arch, c) ← HfJson.load LMProofExperts.config (dir / "config.json")
  let fs ← Files.open dir uncached
  let b := c.base
  let d := b.dModel
  let vec := fs.vector
  let mut blocks := #[]
  let mut homes := #[]
  for i in [0:b.nLayers] do
    let p := s!"model.layers.{i}."
    let proj := fun name o i => fs.packed (p ++ s!"self_attn.{name}_proj") o i
    let half := p ++ arch.half
    blocks := blocks.push {
      attnNorm := ← vec (p ++ "input_layernorm.weight") d
      q := ← proj "q" b.qDim d, k := ← proj "k" b.kvDim d, v := ← proj "v" b.kvDim d, o := ← proj "o" d b.qDim
      qNorm := ← if c.qkNorm then vec (p ++ "self_attn.q_norm.weight") b.qDim else pure .empty
      kNorm := ← if c.qkNorm then vec (p ++ "self_attn.k_norm.weight") b.kvDim else pure .empty
      mlpNorm := ← vec (p ++ "post_attention_layernorm.weight") d
      router := ← fs.packed (half ++ arch.router) c.experts d }
    let one := fs.contains (half ++ joined.1 ++ ".weight")
    homes := homes.push (← (Array.range c.experts).mapM fun e => do
      let find := fun name o i =>
        if one then fs.home (half ++ name) o i (some (e, c.experts)) else fs.home (half ++ s!"experts.{e}." ++ name) o i
      let (gate, up, down) := if one then joined else arch.parts
      return { gate := ← find gate b.ffn d, up := ← find up b.ffn d, down := ← find down d b.ffn })
  let weights := { embed := ← fs.packed "model.embed_tokens" b.vocab d, blocks
                   norm := ← vec "model.norm.weight" d, head := ← fs.packed "lm_head" b.vocab d }
  return { config := c, weights, homes }

/-- What the drive was asked for, and how long the model stood still for it. -/
structure Reads where
  experts : Nat := 0
  bytes : Nat := 0
  waitNs : Nat := 0
  deriving Repr, Inhabited

/-- The experts, read when they are asked for, or ahead of that by up to `inflight` threads. The same
thread then turns one into what a device wants (`make`). -/
def Model.sourceFor {X : Type} (M : Model) (inflight : Nat) (make : Expert → IO X) : IO (Source IO X × IO.Ref Reads) := do
  let reads ← IO.mkRef {}
  -- Not all of `M`: its other weights may go when a device has its own.
  let homes := M.homes
  let ahead ← Ele.Ahead.new inflight fun (i, e) => do
    let some h := homes[i]? >>= (·[e]?) | bad s!"there is no expert {e} in layer {i}"
    let E ← h.read
    reads.modify fun r => { r with experts := r.experts + 1, bytes := r.bytes + h.bytes }
    make E
  let get := fun (k : Name) => do
    let t ← IO.monoNanosNow
    let E ← ahead.get k
    let ns := (← IO.monoNanosNow) - t
    reads.modify fun r => { r with waitNs := r.waitNs + ns }
    return E
  return ({ get, hint := fun ks => ahead.hint ks }, reads)

@[inherit_doc Model.sourceFor]
def Model.source (M : Model) (inflight : Nat) : IO (Source IO × IO.Ref Reads) := M.sourceFor inflight pure

/-- Room for the hints of a `Plan`. A guess that was wrong is dropped when it is the oldest. -/
def Plan.inflight (p : Plan) : Nat := p.window + 2 * p.guess

/-- Every expert, in memory. -/
def Model.load (M : Model) : IO (Nat → Nat → Expert) := do
  let all ← M.homes.mapM (·.mapM ExpertHome.read)
  return fun i e => all[i]![e]!

end LMProofExperts
