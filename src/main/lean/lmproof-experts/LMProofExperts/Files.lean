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
for. In OLMoE's files an expert's three matrices lie next to each other, so that is one read of
12.6 MB; where they do not, it is three.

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
  kind : Kind
  shape : List Nat

def Place.bytes (p : Place) : Nat := Safetensors.numel p.shape * p.kind.dtype.bytes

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
      if let some kind := Kind.of? e.dtype then
        out := out.insert e.name { file, id, start := 8 + n + e.start, kind, shape := e.shape }
  return out

def Files.find (fs : Files) (name : String) (shape : List Nat) : IO Place := do
  let some p := fs[name]? | bad s!"missing {name}"
  if p.shape != shape then bad s!"{name} has shape {p.shape}, expected {shape}"
  return p

def Files.packed (fs : Files) (name : String) (shape : List Nat) : IO Packed := do
  let p ← fs.find name shape
  return { bytes := ← readAll p.file p.start p.bytes, kind := p.kind }

/-! ## Names in the files -/

inductive Arch where
  | mixtral | olmoe
  deriving BEq, Repr

def Arch.router (_ : Arch) : String := "gate.weight"
def Arch.half : Arch → String
  | .mixtral => "block_sparse_moe." | .olmoe => "mlp."
/-- An expert's gate, up and down matrices. -/
def Arch.parts : Arch → String × String × String
  | .mixtral => ("w1", "w3", "w2") | .olmoe => ("gate_proj", "up_proj", "down_proj")

/-- An `OlmoeForCausalLM` or `MixtralForCausalLM` `config.json`. -/
def config (j : Json) : Except String (Arch × Config) := do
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
structure Home where
  gate : Place
  up : Place
  down : Place

def Home.bytes (h : Home) : Nat := h.gate.bytes + h.up.bytes + h.down.bytes

/-- Read an expert: in one go if its matrices lie next to each other. -/
def Home.read (h : Home) : IO Expert := do
  let ps := [h.gate, h.up, h.down]
  let first := ps.foldl (fun n p => min n p.start) h.gate.start
  let stop := ps.foldl (fun n p => max n (p.start + p.bytes)) 0
  if ps.all (·.id == h.gate.id) && stop - first == h.bytes then
    let bytes ← readAll h.gate.file first h.bytes
    let part := fun (p : Place) => ({ bytes, off := p.start - first, kind := p.kind } : Packed)
    return { gate := part h.gate, up := part h.up, down := part h.down }
  else
    let part := fun (p : Place) => do return ({ bytes := ← readAll p.file p.start p.bytes, kind := p.kind } : Packed)
    return { gate := ← part h.gate, up := ← part h.up, down := ← part h.down }

structure Model where
  config : Config
  weights : Weights
  /-- By layer and number. -/
  homes : Array (Array Home)

/-- Read what stays in memory, and find the experts. -/
def Model.open (dir : System.FilePath) (uncached := false) : IO Model := do
  let (arch, c) ← HfJson.load LMProofExperts.config (dir / "config.json")
  let fs ← Files.open dir uncached
  let b := c.base
  let d := b.dModel
  let vec := fun name n => do return (← fs.packed name [n]).floats n
  let mut blocks := #[]
  let mut homes := #[]
  for i in [0:b.nLayers] do
    let p := s!"model.layers.{i}."
    let proj := fun name o i => fs.packed (p ++ s!"self_attn.{name}_proj.weight") [o, i]
    let half := p ++ arch.half
    blocks := blocks.push {
      attnNorm := ← vec (p ++ "input_layernorm.weight") d
      q := ← proj "q" b.qDim d, k := ← proj "k" b.kvDim d, v := ← proj "v" b.kvDim d, o := ← proj "o" d b.qDim
      qNorm := ← if c.qkNorm then vec (p ++ "self_attn.q_norm.weight") b.qDim else pure .empty
      kNorm := ← if c.qkNorm then vec (p ++ "self_attn.k_norm.weight") b.kvDim else pure .empty
      mlpNorm := ← vec (p ++ "post_attention_layernorm.weight") d
      router := ← fs.packed (half ++ arch.router) [c.experts, d] }
    let (gate, up, down) := arch.parts
    homes := homes.push (← (Array.range c.experts).mapM fun e => do
      let q := half ++ s!"experts.{e}."
      return { gate := ← fs.find (q ++ gate ++ ".weight") [b.ffn, d], up := ← fs.find (q ++ up ++ ".weight") [b.ffn, d]
               down := ← fs.find (q ++ down ++ ".weight") [d, b.ffn] })
  let weights := { embed := ← fs.packed "model.embed_tokens.weight" [b.vocab, d], blocks
                   norm := ← vec "model.norm.weight" d, head := ← fs.packed "lm_head.weight" [b.vocab, d] }
  return { config := c, weights, homes }

/-- What the drive was asked for, and how long the model stood still for it. -/
structure Reads where
  experts : Nat := 0
  bytes : Nat := 0
  waitNs : Nat := 0
  deriving Repr, Inhabited

/-- The experts, read when they are asked for, or ahead of that by up to `inflight` threads. -/
def Model.source (M : Model) (inflight : Nat) : IO (Source IO × IO.Ref Reads) := do
  let reads ← IO.mkRef {}
  let ahead ← Ele.Ahead.new inflight fun (i, e) => do
    let some h := M.homes[i]? >>= (·[e]?) | bad s!"there is no expert {e} in layer {i}"
    let E ← h.read
    reads.modify fun r => { r with experts := r.experts + 1, bytes := r.bytes + h.bytes }
    return E
  let get := fun (k : Name) => do
    let t ← IO.monoNanosNow
    let E ← ahead.get k
    let ns := (← IO.monoNanosNow) - t
    reads.modify fun r => { r with waitNs := r.waitNs + ns }
    return E
  return ({ get, hint := fun ks => ahead.hint ks }, reads)

/-- Room for the hints of a `Plan`. A guess that was wrong is dropped when it is the oldest. -/
def Plan.inflight (p : Plan) : Nat := p.window + 2 * p.guess

/-- Every expert, in memory. -/
def Model.load (M : Model) : IO (Nat → Nat → Expert) := do
  let all ← M.homes.mapM (·.mapM Home.read)
  return fun i e => all[i]![e]!

end LMProofExperts
