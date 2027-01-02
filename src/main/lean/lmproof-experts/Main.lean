import LMProofExperts
import LMProof.Check
import LMProof.BackendCheck

/-!
`lmproof-experts-check`: the experts in the model's files, on small random models. No download.

1. **C**: widening and the two products against their Lean definitions, for the four kinds of
   numbers and for groups of 2, 4 and 8 bits; making such groups against its definition, and both
   against MLX's own (`test/mlx.safetensors`, `scripts/make-mlx-fixtures.py`).
2. **The model**: a random Mixtral in two files. With every expert in memory its logits are
   `Moe.logits`' bit for bit, fed whole, in pieces or token by token.
3. **The memory**: pools of 0 to all experts, three rules for what to keep, several plans, from
   the files. The text and the logits are the same bit for bit (proved for a right source:
   `generate_same`; here the files are tested as one), and the pool stays within its size.
   The same for a random OLMoE, and for copies of both with 4-bit weights, one laid out as this
   package writes them and one as MLX does, with the experts joined.
4. **Qwen**: a small random model in the layout of Qwen3.6's own files (`test/qwen-small`, `scripts/make-qwen-fixtures.py`). Its two
   kinds of attention are `Qwen35.deltaMixer` and `Qwen35.attnMixer` bit for bit, a text fed whole or in pieces; its logits
   are PyTorch's; and many memories give the same bits, as above.
5. **Damage**: a file that was cut short, or lacks a tensor, or has one of another shape, is
   refused.

`--olmoe` compares OLMoE-1B-7B (`scripts/fetch-olmoe.sh`) with PyTorch in float64, as recorded
by `scripts/make-olmoe-fixtures.py`. `--olmoe-mlx4` does so for MLX's published copy with 4-bit
weights (`scripts/fetch-olmoe-mlx4.sh`).

`--quantize FROM TO [BITS]` writes a copy of a model with weights of 4 (or 2, or 8) bits.

`--loss DIR IDS` gives the bits per token of the texts in `IDS`, a safetensors file with one tensor of
token numbers for each.

`--run DIR CAP KEEP WINDOW GUESS PROMPT COUNT` runs an OLMoE with a pool of `CAP` experts (`KEEP`: lru,
lfu or fifo) on the first `PROMPT` recorded tokens, in pieces of 128, writes `COUNT` more, and
says what was read. The drive is read past the system's cache.

On a Mac, `--gpu` compares the GPU with the CPU, for products and for small models, with several
memories, and `--gpu-olmoe` compares MLX's OLMoE on it with PyTorch. `--gpu-run` is `--run` on the GPU, where
`REACH` is how many layers it may run at once without asking.
-/

open LMProof LMProof.Check LMProofExperts
open LMProof.Model (sci Rng matNT embedRows zeros mapArr)
open ProofFormer (Buffer.ofFn)
open Ele (Cache)

def keeps : List (String × Cache.Keep Expert) := [("lru", .lru), ("lfu", .lfu), ("fifo", .fifo)]

/-- Random bytes that are numbers of a kind, none of them infinite. -/
def randBytes (kind : Kind) (n seed : Nat) : ByteArray := Id.run do
  let mut g : Rng := ⟨seed.toUInt64 * 6364136223846793005 + 11⟩
  let mut out := ByteArray.empty
  for _ in [0:n] do
    let (u, g') := g.uniform
    g := g'
    out := Safetensors.encodeValue out kind.dtype (3 * (2 * u - 1))
  return out

def randFloats (n seed : Nat) : FloatArray := widen .f64 (randBytes .f64 n seed) 0 n

def checkC : IO Bool := do
  let mut ok := true
  for kind in [Kind.f64, .f32, .bf16] do  -- float16 is not written by `encodeValue`: see `checkGroups`
    for (n, o, i, off) in [(1, 1, 1, 0), (3, 8, 5, 16), (2, 19, 300, 8), (5, 7, 513, 0), (1, 24, 256, 24)] do
      let bs := randBytes kind (o * i + 40) (n + o)
      let k := kind.dtype.bytes
      let w : FloatArray := ProofFormer.Buffer.ofFn (A := FloatArray) (o * i) fun j =>
        Safetensors.decodeValue bs (off + j * k) kind.dtype
      let x := randFloats (n * i) (7 * i)
      let P : Packed := .plain { bytes := bs, off, kind }
      let ids := #[0, o - 1, o / 2, o + 3]
      ok := ok && sameArr (P.floats (o * i)) w && sameArr (matPacked n o i x P) (matNT n o i x w)
        && sameArr (embedPacked o i ids P) (embedRows i ids w)
  return ok

/-- Bytes of any value, but no infinities among the float16 numbers that they are. -/
def randHalves (n seed : Nat) : ByteArray := Id.run do
  let mut g : Rng := ⟨seed.toUInt64 * 2862933555777941757 + 5⟩
  let mut out := ByteArray.empty
  for j in [0:2 * n] do
    let (u, g') := g.uniform
    g := g'
    let b := (u * 256).toUInt8
    out := out.push (if j % 2 == 1 then b &&& 0xbf else b)
  return out

/-- Products with groups against the definitions, and float16. -/
def checkGroups : IO Bool := do
  let mut ok := true
  let halves : Numbers := { bytes := randHalves 3000 3, off := 2, kind := .f16 }
  ok := ok && sameArr (Packed.floats (.plain halves) 2999) (Buffer.ofFn 2999 halves.get)
  for bits in [2, 4, 8] do
    for (n, o, i, size, off) in [(1, 1, 8, 8, 0), (3, 9, 40, 8, 5), (2, 17, 320, 64, 1), (1, 8, 192, 32, 0), (2, 3, 300, 100, 2)] do
      for sk in [Kind.f16, .bf16, .f32] do
        let g := o * i / size
        let nums := fun seed => (if sk == .f16 then { bytes := randHalves (g + 1) seed, off := 2, kind := sk }
          else { bytes := randBytes sk (g + 1) seed, off := sk.dtype.bytes, kind := sk } : Numbers)
        let G : Groups := { bytes := randHalves (o * i) (bits + o), off, bits, size, scale := nums 1, bias := nums 2 }
        let w : FloatArray := Buffer.ofFn (o * i) G.get
        let x := randFloats (n * i) (7 * i)
        let ids := #[0, o - 1, o / 2, o + 3]
        ok := ok && sameArr (Packed.floats (.grouped G) (o * i)) w && sameArr (matPacked n o i x (.grouped G)) (matNT n o i x w)
          && sameArr (embedPacked o i ids (.grouped G)) (embedRows i ids w)
  return ok

/-- Making groups: C against the definition. -/
def checkMaking : IO Bool := do
  let mut ok := true
  for kind in [Kind.f64, .f32, .bf16, .f16] do
    for bits in [2, 4, 8] do
      for (n, size) in [(64, 64), (320, 32), (48, 8)] do
        let bs := if kind == .f16 then randHalves n bits else randBytes kind n (n + bits)
        -- With a group of zeros, and one of equal numbers.
        let w := kind.dtype.bytes
        let bs := (List.range (size * w)).foldl (fun (b : ByteArray) j => b.set! j 0) bs
        let bs := if n == size then bs else (List.range (size * w)).foldl (fun (b : ByteArray) j =>
          b.set! (size * w + j) (b.get! (size * w + j % w))) bs
        ok := ok && (quantize bits size kind bs 0 n).data == (makeGroups bits size kind bs 0 n).data
  return ok

/-- The groups that MLX made of the same numbers. -/
def checkMlx : IO (Nat × Bool) := do
  let fx := (← Safetensors.load "test/mlx.safetensors").data
  let mut ok := true
  let mut runs := 0
  for (name, kind) in [("f32", Kind.f32), ("bf16", .bf16)] do
    let x := fx s!"{name}.input"
    let bs := x.foldl (fun out v => Safetensors.encodeValue out kind.dtype v) ByteArray.empty
    for bits in [2, 4, 8] do
      for size in [32, 64] do
        let q := quantize bits size kind bs 0 x.size
        let want := fun part => fx s!"{name}.{bits}.{size}.{part}"
        let codes := x.size * bits / 8
        let g := x.size / size
        let words : FloatArray := Buffer.ofFn (codes / 4) fun j => (Safetensors.readLE q (4 * j) 4).toFloat
        let scales := widen kind q codes g
        let biases := widen kind q (codes + g * kind.dtype.bytes) g
        ok := ok && x.size == 768 && sameArr words (want "weight") && sameArr scales (want "scales") && sameArr biases (want "biases")
        runs := runs + 1
  return (runs, ok)

/-- Write tensors into two files, every third one in the second. -/
def writeModel (dir : System.FilePath) (kind : Kind) (config : String) (specs : Array (String × List Nat))
    (w : String → FloatArray) : IO Unit := do
  if ← dir.pathExists then IO.FS.removeDirAll dir
  IO.FS.createDirAll dir
  IO.FS.writeFile (dir / "config.json") config
  let ts := specs.toList.map fun (name, shape) => (name, ({ dtype := kind.dtype, shape, data := w name } : Safetensors.Tensor))
  let parts := ts.zipIdx.partition fun (_, i) => i % 3 != 0
  Safetensors.save (dir / "a.safetensors") (parts.1.map (·.1))
  Safetensors.save (dir / "b.safetensors") (parts.2.map (·.1))

def configJson (olmoe : Bool) (c : Moe.Config) : String :=
  let b := c.base
  let arch := if olmoe then "OlmoeForCausalLM" else "MixtralForCausalLM"
  let experts := if olmoe then "num_experts" else "num_local_experts"
  s!"\{\"architectures\": [\"{arch}\"], \"vocab_size\": {b.vocab}, \"hidden_size\": {b.dModel}, \"num_hidden_layers\": {b.nLayers}, \"num_attention_heads\": {b.nHeads}, \"num_key_value_heads\": {b.nKv}, \"head_dim\": {b.headDim}, \"intermediate_size\": {b.ffn}, \"rope_theta\": {b.ropeTheta}, \"rms_norm_eps\": {b.eps}, \"{experts}\": {c.experts}, \"num_experts_per_tok\": {c.topK}}"

/-- The names of an OLMoE for a Mixtral's tensors, and the norms that it has besides. -/
def olmoeName (s : String) : String :=
  [("block_sparse_moe.", "mlp."), (".w1.", ".gate_proj."), (".w3.", ".up_proj."), (".w2.", ".down_proj.")].foldl
    (fun s (a, b) => s.replace a b) s

/-- A copy with each matrix of a layer's experts joined into one tensor, as MLX's files have them. -/
def joinExperts (src dst : System.FilePath) (arch : Arch) (layers experts : Nat) : IO Unit := do
  let root := if arch == .qwen then "model.language_model." else "model."
  let fs ← Files.open src
  let (g, u, d) := arch.parts
  let (g', u', d') := joined
  let mut specs : List (String × Safetensors.DType × List Nat) := []
  let mut data := ByteArray.empty
  let mut rest := fs
  for l in [0:layers] do
    for (name, name') in [(d, d'), (g, g'), (u, u')] do
      for part in [".scales", ".weight", ".biases"] do
        let half := root ++ s!"layers.{l}." ++ arch.half
        let mut shape := []
        let mut dtype := .u32
        for e in [0:experts] do
          let old := half ++ s!"experts.{e}." ++ name ++ part
          let p ← fs.find old
          shape := experts :: p.shape
          dtype := p.dtype
          data := data ++ (← readAll p.file p.start p.bytes)
          rest := rest.erase old
        specs := specs ++ [(half ++ name' ++ part, dtype, shape)]
  for (name, p) in rest do
    specs := specs ++ [(name, p.dtype, p.shape)]
    data := data ++ (← readAll p.file p.start p.bytes)
  if ← dst.pathExists then IO.FS.removeDirAll dst
  IO.FS.createDirAll dst
  IO.FS.writeBinFile (dst / "model.safetensors") (Safetensors.preamble specs ++ data)
  IO.FS.writeFile (dst / "config.json") (← IO.FS.readFile (src / "config.json"))

/-- A small random model as a Mixtral, or as an OLMoE, which has other names, two more norms, and weights that do
not sum to 1. -/
def writeSmall (dir : System.FilePath) (kind : Kind) (olmoe : Bool) (mc : Moe.Config) (w : Std.HashMap String FloatArray) : IO Unit := do
  let b := mc.base
  if !olmoe then writeModel dir kind (configJson false mc) mc.specs (w.getD · .empty)
  else
    let extra := (Array.range b.nLayers).flatMap fun i =>
      #[(s!"model.layers.{i}.self_attn.q_norm.weight", [b.qDim]), (s!"model.layers.{i}.self_attn.k_norm.weight", [b.kvDim])]
    let back : Std.HashMap String FloatArray := mc.specs.foldl (fun m (s, _) => m.insert (olmoeName s) (w.getD s .empty)) ∅
    writeModel dir kind (configJson true mc) (mc.specs.map (fun (s, sh) => (olmoeName s, sh)) ++ extra) fun s =>
      back.getD s (randFloats (((extra.find? (·.1 == s)).map (·.2.foldl (· * ·) 1)).getD 0) s.length)

def pieces (n : Nat) (ids : Array Nat) : List (Array Nat) :=
  (List.range ((ids.size + n - 1) / n)).map fun j => ids.extract (j * n) ((j + 1) * n)

/-- All rows' logits, the prompt fed in pieces of `n`. -/
def allLogits (c : Config) (w : Weights) (W : Nat → Nat → Expert) (n : Nat) (ids : Array Nat) : FloatArray := Id.run do
  let mut p := Past.empty c
  let mut out := FloatArray.empty
  for part in pieces n ids do
    let (x, p') := forward c w W p part
    p := p'
    for r in [0:part.size] do out := Decode.appendRow out (logits c w x r)
  return out

def logitsM (S : Source IO) (cap : Nat) (keep : Cache.Keep Expert) (plan : Plan) (c : Config) (w : Weights) (n : Nat)
    (ids : Array Nat) : StateT Pool IO FloatArray := do
  let mut p := Past.empty c
  let mut out := FloatArray.empty
  for part in pieces n ids do
    let (x, p') ← forwardM S cap keep plan c w p part
    p := p'
    for r in [0:part.size] do out := Decode.appendRow out (logits c w x r)
  return out

def plans : List Plan := [{}, { window := 1 }, { window := 3 }, { window := 2, guess := 2 }, { guess := 4 }]

/-- One model from its files with many memories: how many runs, and whether all were right. -/
def checkMemory (dir : System.FilePath) (ids : Array Nat) : IO (Nat × Bool × Config × Weights × (Nat → Nat → Expert)) := do
  let M ← Model.open dir (uncached := true)
  let W ← M.load
  let c := M.config
  let all := c.base.nLayers * c.experts
  let want := allLogits c M.weights W 5 ids
  let text := generate c M.weights W (pieces 5 ids) 8
  let mut ok := text.length == 8
  let mut runs := 0
  for cap in [0, 1, 3, all / 2, all] do
    for (_, keep) in keeps do
      for plan in plans do
        let (S, reads) ← M.source plan.inflight
        let (l, P) ← logitsM S cap keep plan c M.weights 5 ids {}
        let (t, P') ← generateM S cap keep plan c M.weights (pieces 7 ids) 8 P
        ok := ok && sameArr l want && t == text && P.size ≤ cap && P'.size ≤ cap
        -- With room for all of them and no guesses, each is read at most once.
        if cap == all && plan.guess == 0 then ok := ok && (← reads.get).experts ≤ all
        runs := runs + 1
  return (runs, ok, c, M.weights, W)

/-- The same model with 4-bit weights in both layouts: how many runs, and whether all were right. -/
def checkSmall (dir : System.FilePath) (arch : Arch) (ids : Array Nat) : IO (Nat × Bool) := do
  let small : System.FilePath := dir.toString ++ "-4bit"
  let mlx : System.FilePath := dir.toString ++ "-mlx"
  if ← small.pathExists then IO.FS.removeDirAll small
  quantizeModel dir small 4 8
  let (runs, ok, c, ws, W) ← checkMemory small ids
  joinExperts small mlx arch c.base.nLayers c.experts
  let (runs', ok', c', ws', W') ← checkMemory mlx ids
  let l := allLogits c ws W 5 ids
  -- The weights are those of the large files, put into groups.
  let L ← Model.open dir
  let S ← Model.open small
  let same : Packed → Packed → Bool := fun a b => match a, b with
    | .plain P, .grouped _ =>
      let n := c.base.vocab * c.base.dModel
      sameArr (b.floats n) ((groupsOf 4 8 P.kind (makeGroups 4 8 P.kind P.bytes P.off n) n).floats n)
    | _, _ => false
  -- Each expert lies together, so it is one read.
  let one := (S.homes.flatten.map fun h =>
    let ps := (h.gate.places ++ h.up.places ++ h.down.places).qsort (·.start < ·.start)
    (ps.zip (ps.extract 1 ps.size)).all fun (p, q) => p.start + p.bytes == q.start).all id
  return (runs + runs', ok && ok' && one && sameArr l (allLogits c' ws' W' 5 ids) && same L.weights.embed ws.embed
    && same L.weights.head ws.head)

/-- The largest difference, relative to the largest number. -/
def apart (a b : FloatArray) : Float :=
  if a.size != b.size then 1e300 else
  let m := b.foldl (fun m v => max m v.abs) 1e-300
  (List.range a.size).foldl (fun w j => let d := (a[j]! - b[j]!).abs / m; if d ≤ w then w else d) 0

/-- Qwen's two kinds of attention, on a text in pieces, against lmproof's for a whole text. -/
def checkMixers (M : Model) : IO Bool := do
  let some y := M.config.hybrid | return false
  let n := 11
  let x := randFloats (n * y.dModel) 5
  let mut ok := true
  for B in M.weights.blocks do
    let want ← match B.mixer with
      | .delta D => do
        let w : String → FloatArray := fun name => match name with
          | "in_proj_qkv.weight" => D.qkv.floats (y.convDim * y.dModel)
          | "in_proj_z.weight" => D.z.floats (y.valueDim * y.dModel)
          | "in_proj_b.weight" => D.b.floats (y.vHeads * y.dModel)
          | "in_proj_a.weight" => D.a.floats (y.vHeads * y.dModel)
          | "out_proj.weight" => D.o.floats (y.dModel * y.valueDim)
          | "conv1d.weight" => D.conv | "A_log" => D.aLog | "dt_bias" => D.dtBias | _ => D.norm
        pure (Qwen35.deltaMixer y w "" n x .seq)
      | .gated q k v o _ _ => do
        let w : String → FloatArray := fun name => match name with
          | "q_proj.weight" => q.floats (y.nHeads * 2 * y.headDim * y.dModel)
          | "k_proj.weight" => k.floats (y.nKv * y.headDim * y.dModel)
          | "v_proj.weight" => v.floats (y.nKv * y.headDim * y.dModel)
          | "o_proj.weight" => o.floats (y.dModel * (y.nHeads * y.headDim))
          | _ => zeros y.headDim
        pure (Qwen35.attnMixer y w "" n x)
      | .attention .. => return false
    -- The norms of gated attention are kept whole here and less 1 there. To compare bits, all are 1. PyTorch is the test of the others.
    let ones := mapArr (1 + ·) (zeros y.headDim)
    let mixer := match B.mixer with
      | .gated q k v o _ _ => .gated q k v o ones ones
      | M => M
    for cuts in [[11], [1, 10], [2, 1, 1, 7], List.replicate 11 1] do
      let mut out := FloatArray.empty
      let mut K := FloatArray.empty
      let mut V := FloatArray.empty
      let mut pos := 0
      for m in cuts do
        let (o, K', V') := mix M.config mixer pos m (LMProofKv.Batch.cut x (pos * y.dModel) ((pos + m) * y.dModel)) K V
        out := Decode.appendRow out o
        (K, V, pos) := (K', V', pos + m)
      ok := ok && sameArr out want
  return ok

def refused (act : IO α) : IO Bool := do
  try discard act; return false catch _ => return true

def small : IO UInt32 := do
  let mut failures := 0
  let say := fun (what : String) (ok : Bool) => do
    IO.println s!"{what}: {ok}"
    return if ok then 0 else 1
  failures := failures + (← say "C against the definitions, float64, float32 and bfloat16" (← checkC))
  failures := failures + (← say "  and with groups of 2, 4 and 8 bits, their scales in float16, bfloat16 and float32" (← checkGroups))
  failures := failures + (← say "Making groups in C against the definition" (← checkMaking))
  let (runs, ok) ← checkMlx
  failures := failures + (← say s!"  and against MLX's own, {runs} ways: the same codes, scales and biases" ok)
  let root : System.FilePath := ".lake" / "small"
  for (nKv, E, k, seed, kind) in [(4, 4, 2, 0, Kind.f64), (2, 8, 3, 1, .f32), (1, 6, 2, 2, .bf16)] do
    let (mc, w) := BackendCheck.tinyMoe nKv E k seed
    let ids := randTokens seed 17 mc.base.vocab
    let dir := root / s!"mixtral-{seed}"
    writeSmall dir kind false mc w
    let (runs, ok, c, ws, W) ← checkMemory dir ids
    let rounded := fun name => ((w.getD name .empty).data.map (Safetensors.roundTo kind.dtype ·) : Array Float)
    let (l, _) := Moe.logits mc (fun name => ⟨rounded name⟩) 1 ids.size ids
    let same := [1, 4, 17].all fun n => sameArr (allLogits c ws W n ids) l
    failures := failures + (← say s!"Mixtral, {E} experts, top {k}, {kind.dtype.name}: whole, in pieces and token by token = Moe.logits, bit for bit" same)
    failures := failures + (← say s!"  {runs} memories, the same logits and text, bit for bit, and no pool too large" ok)
    let (runs, ok) ← checkSmall dir .mixtral ids
    failures := failures + (← say s!"  with 4-bit weights, in two layouts: {runs} memories, the same logits and text, bit for bit" ok)
    -- As an OLMoE: other names, two more norms, weights that do not sum to 1.
    let dir' := root / s!"olmoe-{seed}"
    writeSmall dir' kind true mc w
    let (runs, ok, _) ← checkMemory dir' ids
    failures := failures + (← say s!"OLMoE of the same size: {runs} memories, the same logits and text, bit for bit" ok)
    let (runs, ok) ← checkSmall dir' .olmoe ids
    failures := failures + (← say s!"  with 4-bit weights, in two layouts: {runs} memories, the same logits and text, bit for bit" ok)
  -- Qwen.
  let dir : System.FilePath := "test" / "qwen-small"
  let fx := (← Safetensors.load "test/qwen-small.safetensors").data
  let ids := (fx "ids").data.map (·.toUInt64.toNat)
  failures := failures + (← say "Qwen's two kinds of attention, whole and in pieces = lmproof's for a whole text, bit for bit" (← checkMixers (← Model.open dir)))
  let (runs, ok, c, ws, W) ← checkMemory dir ids
  let far := apart (allLogits c ws W 5 ids) (fx "logits")
  failures := failures + (← say s!"A small Qwen mixture, {c.experts} experts, top {c.topK}: logits {sci far} from PyTorch's in float64 (relative)" (far < 1e-12))
  failures := failures + (← say s!"  {runs} memories, the same logits and text, bit for bit, and no pool too large" ok)
  let copy := root / "qwen"
  if ← copy.pathExists then IO.FS.removeDirAll copy
  IO.FS.createDirAll copy
  for f in ["config.json", "model.safetensors"] do IO.FS.writeBinFile (copy / f) (← IO.FS.readBinFile (dir / f))
  let (runs, ok) ← checkSmall copy .qwen ids
  failures := failures + (← say s!"  with 4-bit weights, in two layouts: {runs} memories, the same logits and text, bit for bit" ok)
  -- Damage.
  let dir := root / "mixtral-0"
  let a := dir / "a.safetensors"
  let bytes ← IO.FS.readBinFile a
  let (mc, w) := BackendCheck.tinyMoe 4 4 2 0
  IO.FS.writeBinFile a (bytes.extract 0 (bytes.size - 8))
  let cutEarly ← refused (Model.open dir)
  IO.FS.writeBinFile a bytes
  let M ← Model.open dir
  let whole ← refused M.load
  -- Cut after it was opened: the read has to notice.
  let f ← Ele.RandomAccess.File.open a .update
  f.truncate (bytes.size / 2)
  let cutLate ← refused M.load
  let lacking := mc.specs.filter (·.1 != "model.layers.1.block_sparse_moe.experts.2.w2.weight")
  writeModel dir .f64 (configJson false mc) lacking (w.getD · .empty)
  let missing ← refused (Model.open dir)
  writeModel dir .f64 (configJson false { mc with experts := 3 }) mc.specs (w.getD · .empty)
  let shape ← refused (Model.open dir)
  failures := failures + (← say "a file cut before or after it was opened, a missing tensor and a wrong shape are refused, and the whole one is not"
    (cutEarly && !whole && cutLate && missing && shape))
  if failures == 0 then IO.println "all checks pass" else IO.println s!"{failures} failures"
  return if failures == 0 then 0 else 1

/-! ## OLMoE -/

def fixture (name : String := "olmoe") : IO (String → FloatArray) := do return (← Safetensors.load s!"test/{name}.safetensors").data
def nats (a : FloatArray) : Array Nat := a.data.map (·.toUInt64.toNat)

def gb (n : Nat) : String := fmt (n.toFloat / 1e9) ++ " GB"

/-- Logits, a row of them after each of the first tokens, against PyTorch's. -/
def compare (fx : String → FloatArray) (out : Array FloatArray) : Float × Float × Bool := Id.run do
  let want := fx "logits"
  let cols := nats (fx "cols")
  let mut worst := 0.0
  let mut scale := 1e-300
  let mut lse := 0.0
  let mut top := true
  for (l, r) in out.zipIdx do
    for (col, j) in cols.zipIdx do
      worst := max worst (l[col]! - want[r * cols.size + j]!).abs
      scale := max scale want[r * cols.size + j]!.abs
    let mx := l.foldl max (-1e300)
    lse := max lse ((mx + Float.log (l.foldl (fun z v => z + Float.exp (v - mx)) 0)) - (fx "lse")[r]!).abs
    top := top && Decode.argmax l == (nats (fx "argmax"))[r]!
  return (worst / scale, lse, top)

def real (name : String) : IO UInt32 := do
  let fx ← fixture name
  let M ← Model.open (".lake" / name)
  let c := M.config
  let n := (fx "lse").size
  let ids := (nats (fx "ids")).extract 0 n
  let (S, _) ← M.source 4
  let step := forwardM S 64 .lru { window := 4 } c M.weights
  let t ← IO.monoMsNow
  -- Half of it at once, the rest token by token.
  let ((x, p), P) ← step (.empty c) (ids.extract 0 (n / 2)) {}
  let mut out := #[]
  for r in [0:n / 2] do out := out.push (logits c M.weights x r)
  let mut p := p
  let mut P := P
  for j in [n / 2:n] do
    let ((x, p'), P') ← step p #[ids[j]!] P
    p := p'
    P := P'
    out := out.push (logits c M.weights x 0)
  let (worst, lse, top) := compare fx out
  IO.println s!"{name}, {n} tokens, a pool of 64 of its {c.base.nLayers * c.experts} experts, against PyTorch in float64:"
  IO.println s!"  logits at {(fx "cols").size} entries {sci worst} (relative), log-sum-exp {sci lse}, same likeliest tokens: {top}; {(← IO.monoMsNow) - t} ms"
  -- The first layer's choices, which need no expert.
  let x := embedPacked c.base.vocab c.base.dModel ids M.weights.embed
  let B := M.weights.blocks[0]!
  let sel := (routed c B n (attend c B 0 n x .empty .empty).1).2
  let mut same := true
  let mut wrong := 0.0
  for r in [0:n] do
    for ((e, w), j) in sel[r]!.zipIdx do
      same := same && (nats (fx "experts"))[r * c.topK + j]! == e
      wrong := max wrong (w - (fx "weights")[r * c.topK + j]!).abs
  IO.println s!"  the first layer's experts: {same}, their weights {sci wrong}"
  let ok := worst < 1e-11 && lse < 1e-10 && top && same && wrong < 1e-12
  IO.println (if ok then s!"{name} agrees with PyTorch" else s!"FAIL: {name}")
  return if ok then 0 else 1

/-- Bits per token of some texts, and how often the likeliest token is the right one. -/
def loss (dir ids : System.FilePath) : IO UInt32 := do
  let M ← Model.open dir
  let c := M.config
  let mut total := (0.0, 0, 0)
  for (name, t) in (← Safetensors.load ids).tensors do
    let ids := nats t.data
    let (S, _) ← M.source 4
    let (x, _) ← forwardM S 64 .lru { window := 4 } c M.weights (.empty c) ids {}
    let mut bits := 0.0
    let mut right := 0
    for r in [0:ids.size - 1] do
      let l := logits c M.weights x.1 r
      let mx := l.foldl max (-1e300)
      bits := bits + (mx + Float.log (l.foldl (fun z v => z + Float.exp (v - mx)) 0) - l[ids[r + 1]!]!) / Float.log 2
      if Decode.argmax l == ids[r + 1]! then right := right + 1
    let n := ids.size - 1
    IO.println s!"{name}: {n} tokens, {fmt (bits / n.toFloat)} bits each, {right} guessed right"
    (← IO.getStdout).flush
    total := (total.1 + bits, total.2.1 + n, total.2.2 + right)
  IO.println s!"all: {total.2.1} tokens, {fmt (total.1 / total.2.1.toFloat)} bits each, {total.2.2} guessed right"
  return 0

/-- The recorded tokens for a model: those of its own tokenizer, if there are any. -/
def idsFor (dir : System.FilePath) (n : Nat) : IO (Array Nat) := do
  let name := dir.fileName.getD ""
  let fx ← fixture (if (name.splitOn "qwen36").length > 1 then "qwen36-mlx4" else "olmoe")
  let ids := nats (fx "ids")
  if n > ids.size then throw (.userError s!"only {ids.size} tokens are recorded")
  return ids.extract 0 n

def run (dir : System.FilePath) (cap : Nat) (keep : Cache.Keep Expert) (plan : Plan) (prompt count : Nat) : IO UInt32 := do
  let M ← Model.open dir (uncached := true)
  let c := M.config
  let one := ((M.homes[0]? >>= (·[0]?)).map (·.bytes)).getD 0
  let ids ← idsFor dir prompt
  let (S, reads) ← M.source plan.inflight
  let t0 ← IO.monoMsNow
  let (s, P) ← prefillM S cap keep plan c M.weights (pieces 128 ids) {}
  let t1 ← IO.monoMsNow
  let r1 ← reads.get
  let (hits, misses) := (P.hits, P.misses)
  let (text, P) ← writeM S cap keep plan c M.weights count s P
  let t2 ← IO.monoMsNow
  let r2 ← reads.get
  let hash := text.foldl (fun h t => LMProofKv.tagNext h t) LMProofKv.tagSeed
  let asked := (P.hits - hits) + (P.misses - misses)
  IO.println s!"pool {cap} ({gb (cap * one)}), window {plan.window}, guess {plan.guess}: prompt {prompt} tokens {t1 - t0} ms, {gb r1.bytes} read"
  IO.println s!"  {count} tokens {t2 - t1} ms, waited {(r2.waitNs - r1.waitNs) / 1000000} ms; {(P.hits - hits) * 1000 / max asked 1}/1000 of experts in the pool, {gb ((r2.bytes - r1.bytes) / max count 1)} read per token; text {hash}"
  return 0

/-! ## The Mac's GPU -/

/-- Products on the GPU against the CPU's: the largest difference. -/
def checkProducts (g : Gpu.Gpu) : IO Float := do
  let mut worst := 0.0
  for bits in [4, 8] do
    for (n, o, i, size) in [(1, 1, 8, 8), (3, 9, 40, 8), (2, 17, 320, 64), (5, 64, 2048, 64), (2, 7, 96, 32)] do
      for sk in [Kind.f16, .bf16, .f32] do
        let k := o * i / size
        -- Scales of ordinary size, at an odd place.
        let nums := fun seed => (if sk == .f16 then { bytes := randHalves (k + 1) seed, off := 2, kind := sk }
          else { bytes := randBytes sk (k + 1) seed, off := sk.dtype.bytes, kind := sk } : Numbers)
        let P : Packed := .grouped { bytes := randHalves (o * i) (bits + o), off := 5, bits, size, scale := nums 1, bias := nums 2 }
        let x := randFloats (n * i) (7 * i)
        let [A] ← g.upload [(o, i, P)] | return 1e300
        let y ← g.floats (n * o)
        g.product A n (← g.vector x, 0) (y, 0)
        g.dev.wait
        let got ← y.readFloats 0 (n * o).toUInt64
        worst := max worst (apart got (matPacked n o i x P))
  return worst

/-- All rows' logits on a device, the prompt fed in pieces of `n`. -/
def logitsD {X : Type} (D : Device IO X) (S : Source IO X) (cap : Nat) (keep : Cache.Keep X) (plan : Plan) (c : Config)
    (n : Nat) (ids : Array Nat) : StateT (Pool X) IO (Array FloatArray) := do
  D.reset
  let mut out := #[]
  for part in pieces n ids do
    D.forwardM c S cap keep plan part
    for r in [0:part.size] do out := out.push (← D.logits r)
  return out

/-- One small model on the GPU: how far from the CPU, how many memories, and whether all gave the same bits. -/
def checkGpuModel (dir : System.FilePath) (ids : Array Nat) : IO (Float × Nat × Bool) := do
  let M ← Model.open dir
  let c := M.config
  let all := c.base.nLayers * c.experts
  let g ← Gpu.Gpu.open c (all / 2)
  let D ← g.device c M.weights 64
  let want := allLogits c M.weights (← M.load) 5 ids
  let mut first := none
  let mut ok := true
  let mut runs := 0
  let mut far := 0.0
  for n in [5, 1, 17] do
    let mut same := none
    for (cap, plan) in [(all, ({} : Plan)), (0, {}), (3, { window := 3 }), (all / 2, { window := 2, guess := 2 }), (all, { guess := 4 }),
        (all, { reach := 9 }), (0, { reach := 9 }), (3, { window := 3, reach := 1 }), (all / 2, { window := 2, reach := 2 })] do
      let (S, _) ← M.sourceFor plan.inflight (g.expert c)
      let (l, P) ← logitsD D S cap .lru plan c n ids {}
      let (t, P') ← D.generateM c S cap .lru plan (pieces 7 ids) 8 P
      let l := Moe.ofRows l
      far := max far (apart l want)
      ok := ok && P.size ≤ cap && P'.size ≤ cap && sameArr l (same.getD l) && t == first.getD t && t.length == 8
      same := some l
      first := some t
      runs := runs + 1
  return (far, runs, ok)

def gpu : IO UInt32 := do
  let mut failures := 0
  let say := fun (what : String) (ok : Bool) => do
    IO.println s!"{what}: {ok}"
    return if ok then 0 else 1
  let (mc, _) := BackendCheck.tinyMoe 4 4 2 0
  let g ← Gpu.Gpu.open { base := mc.base, experts := mc.experts, topK := mc.topK }
  IO.println s!"{← g.dev.name}, room for {gb (← g.dev.room).toNat}"
  let w ← checkProducts g
  failures := failures + (← say s!"Products with 4 and 8 bits, scales in float16, bfloat16 and float32: at most {sci w} from the CPU's (relative)" (w < 2e-6))
  let root : System.FilePath := ".lake" / "small"
  for (olmoe, nKv, E, k, seed, kind, bits) in [(false, 4, 4, 2, 0, Kind.f64, 4), (true, 2, 8, 3, 1, .f32, 8), (true, 1, 6, 2, 2, .bf16, 4)] do
    let (mc, w) := BackendCheck.tinyMoe nKv E k seed
    let ids := randTokens seed 17 mc.base.vocab
    let dir := root / s!"gpu-{seed}"
    writeSmall dir kind olmoe mc w
    let small := root / s!"gpu-{seed}-packed"
    if ← small.pathExists then IO.FS.removeDirAll small
    quantizeModel dir small bits 8
    let (far, runs, ok) ← checkGpuModel small ids
    let what := s!"{if olmoe then "OLMoE" else "Mixtral"}, {E} experts, top {k}, {bits} bits"
    failures := failures + (← say s!"{what}: logits at most {sci far} from the CPU's (relative)" (far < 1e-4))
    failures := failures + (← say s!"  {runs} memories, the same logits and text, bit for bit, and no pool too large" ok)
  let fx := (← Safetensors.load "test/qwen-small.safetensors").data
  for bits in [4, 8] do
    let small := root / s!"gpu-qwen-{bits}"
    if ← small.pathExists then IO.FS.removeDirAll small
    quantizeModel ("test" / "qwen-small") small bits 8
    let (far, runs, ok) ← checkGpuModel small ((fx "ids").data.map (·.toUInt64.toNat))
    failures := failures + (← say s!"Qwen, {bits} bits: logits at most {sci far} from the CPU's (relative)" (far < 1e-4))
    failures := failures + (← say s!"  {runs} memories, the same logits and text, bit for bit, and no pool too large" ok)
  if failures == 0 then IO.println "all checks pass" else IO.println s!"{failures} failures"
  return if failures == 0 then 0 else 1

/-- A 4-bit model on the GPU against PyTorch. -/
def gpuReal (name : String) : IO UInt32 := do
  let fx ← fixture name
  let M ← Model.open (".lake" / name)
  let c := M.config
  let n := (fx "lse").size
  let ids := (nats (fx "ids")).extract 0 n
  let g ← Gpu.Gpu.open c 300
  let D ← g.device c M.weights n
  let (S, _) ← M.sourceFor 4 (g.expert c)
  let step := fun plan => logitsD D S 256 .lru plan c
  let (all, _) ← step { window := 4 } n ids {}
  let (one, _) ← step { window := 4 } 1 ids {}
  let (swept, _) ← step { window := 4, reach := 16 } 1 ids {}
  let mut ok := sameArr (Moe.ofRows one) (Moe.ofRows swept)
  for (out, how) in [(all, "at once"), (one, "token by token"), (swept, "token by token, many layers at a time")] do
    let (worst, lse, top) := compare fx out
    IO.println s!"{name} on {← g.dev.name}, {n} tokens {how}, against PyTorch in float64: logits {sci worst} (relative), log-sum-exp {sci lse}, same likeliest tokens: {top}"
    ok := ok && worst < 1e-4 && lse < 1e-3 && top
  IO.println (if ok then "agrees" else "FAIL")
  return if ok then 0 else 1

/-- `run` on the GPU. -/
def gpuRun (dir : System.FilePath) (cap : Nat) (keep : Cache.Keep Gpu.Expert) (plan : Plan) (prompt count : Nat) : IO UInt32 := do
  let M ← Model.open dir (uncached := true)
  let c := M.config
  let one := ((M.homes[0]? >>= (·[0]?)).map (·.bytes)).getD 0
  let ids ← idsFor dir prompt
  let g ← Gpu.Gpu.open c (min cap (c.base.nLayers * c.experts) + c.experts)
  let D ← g.device c M.weights (prompt + count)
  let (S, reads) ← M.sourceFor plan.inflight (g.expert c)
  let t0 ← IO.monoMsNow
  let (l, P) ← D.prefillM c S cap keep plan (pieces 128 ids) {}
  let t1 ← IO.monoMsNow
  let b1 ← g.dev.busy
  let r1 ← reads.get
  let (hits, misses) := (P.hits, P.misses)
  -- The first token after a prompt can take seconds, since the GPU has not had all experts at once before.
  let first := min 10 count
  let (text, P) ← D.writeM c S cap keep plan first l P
  let tFirst ← IO.monoMsNow
  let (more, P) ← D.writeM c S cap keep plan (count - first) (← D.logits 0) P
  let text := text ++ more
  let t2 ← IO.monoMsNow
  let b2 ← g.dev.busy
  let r2 ← reads.get
  let hash := text.foldl (fun h t => LMProofKv.tagNext h t) LMProofKv.tagSeed
  let asked := (P.hits - hits) + (P.misses - misses)
  IO.println s!"{← g.dev.name}, pool {cap} ({gb (cap * one)}), window {plan.window}, guess {plan.guess}, reach {plan.reach}: prompt {prompt} tokens {t1 - t0} ms (GPU {b1.toNat / 1000000} ms), {gb r1.bytes} read"
  IO.println s!"  {count} tokens {t2 - t1} ms ({fmt (count.toFloat * 1000 / (t2 - t1).toFloat)} a second, {fmt ((count - first).toFloat * 1000 / (max 1 (t2 - tFirst)).toFloat)} after the first 10), GPU {(b2 - b1).toNat / 1000000} ms, waited for experts {(r2.waitNs - r1.waitNs) / 1000000} ms; {(P.hits - hits) * 1000 / max asked 1}/1000 of experts in the pool, {gb ((r2.bytes - r1.bytes) / max count 1)} read per token; text {hash}"
  return 0

def main (args : List String) : IO UInt32 := do
  match args with
  | [] => small
  | ["--olmoe"] => real "olmoe"
  | ["--olmoe-mlx4"] => real "olmoe-mlx4"
  | ["--qwen36"] => real "qwen36-mlx4"
  | ["--quantize", src, dst] => quantizeModel src dst; return 0
  | ["--quantize", src, dst, bits] => quantizeModel src dst (bits.toNat?.getD 0); return 0
  | ["--loss", dir, ids] => loss dir ids
  | ["--gpu"] => gpu
  | ["--gpu-olmoe"] => gpuReal "olmoe-mlx4"
  | ["--gpu-qwen36"] => gpuReal "qwen36-mlx4"
  | ["--gpu-run", dir, cap, keep, window, guess, reach, prompt, count] =>
    match cap.toNat?, ([("lru", .lru), ("lfu", .lfu), ("fifo", .fifo)] : List (String × Cache.Keep Gpu.Expert)).lookup keep,
      window.toNat?, guess.toNat?, reach.toNat?, prompt.toNat?, count.toNat? with
    | some cap, some keep, some window, some guess, some reach, some prompt, some count => gpuRun dir cap keep { window, guess, reach } prompt count
    | _, _, _, _, _, _, _ => IO.eprintln "--gpu-run DIR CAP lru|lfu|fifo WINDOW GUESS REACH PROMPT COUNT"; return 2
  | ["--run", dir, cap, keep, window, guess, prompt, count] =>
    match cap.toNat?, keeps.lookup keep, window.toNat?, guess.toNat?, prompt.toNat?, count.toNat? with
    | some cap, some keep, some window, some guess, some prompt, some count => run dir cap keep { window, guess } prompt count
    | _, _, _, _, _, _ => IO.eprintln "--run DIR CAP lru|lfu|fifo WINDOW GUESS PROMPT COUNT"; return 2
  | _ => IO.eprintln "usage: lmproof-experts-check [--olmoe | --olmoe-mlx4 | --qwen36 | --quantize FROM TO [BITS] | --loss DIR IDS | --run DIR CAP KEEP WINDOW GUESS PROMPT COUNT | --gpu | --gpu-olmoe | --gpu-qwen36 | --gpu-run DIR CAP KEEP WINDOW GUESS REACH PROMPT COUNT]"; return 2
