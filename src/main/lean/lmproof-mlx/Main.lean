import LMProofMlx
import LMProof.BackendCheck

/-!
`lmproof-mlx-check`: lmproof's Llama and its 4-bit mixture-of-experts models on MLX. Exits non-zero on a failure.

* With no arguments: small random Mixtrals and OLMoEs with weights of 4 and 8 bits, on the CPU and on the GPU if there is one. The logits
  after every token, with the text fed whole, in pieces and token by token, against `lmproof-experts` in float64
  (whose loop is proved to be lmproof's model), and the text that they write. Then the same for small random Llamas with
  plain weights, against `LMProof.Decode` in float64.
* `--smollm`: SmolLM2-135M (`../lmproof/scripts/fetch-smollm2.sh`) against PyTorch in float64, from
  `../lmproof/test/smollm2-logits.safetensors`, and the text that both write.
* `--qwen3`: 4-bit Qwen3-0.6B (`scripts/fetch-qwen3.sh 0.6B`) against MLX's own in float32, from `test/qwen3-logits.safetensors`:
  the tokens of a text, the logits after each, and the text that both write.
* `--olmoe [f32|f16]`: MLX's published 4-bit OLMoE (`../lmproof-experts/scripts/fetch-olmoe-mlx4.sh`) against
  PyTorch in float64, from `../lmproof-experts/test/olmoe-mlx4.safetensors`.
* `--run f32|f16 PROMPT COUNT [wait|layers]`: the same model, timed as one times MLX from
  Python. With `wait`, each token is waited for before the next one's graph is built, as there. With `layers`, the CPU also
  waits in each layer before the experts run, as a program must that chooses which experts to keep in memory.
-/

open LMProof LMProofMlx MlxProof
open LMProofExperts (Config Packed Kind Expert Weights)
open LMProof.Model (sci)

/-- The largest difference, relative to the largest number. -/
def apart (a b : FloatArray) : Float :=
  if a.size != b.size then 1e300 else
  let m := b.foldl (fun m v => max m v.abs) 1e-300
  (List.range a.size).foldl (fun w j => let d := (a[j]! - b[j]!).abs / m; if d ≤ w then w else d) 0

def pieces (n : Nat) (ids : Array Nat) : List (Array Nat) :=
  (List.range ((ids.size + n - 1) / n)).map fun j => ids.extract (j * n) ((j + 1) * n)

/-! ## Small random models -/

/-- A random model whose rows are whole groups, with weights of `bits` bits. -/
def small (seed bits size nKv experts topK : Nat) (olmoe : Bool) : Config × Weights × (Nat → Nat → Expert) :=
  let b : Model.Config := { vocab := 37, dModel := 2 * size, nLayers := 2, nHeads := 4, nKv, headDim := size / 4 * (1 + seed % 2), ffn := 3 * size }
  let c : Config := { base := b, experts, topK, qkNorm := olmoe, normTopK := !olmoe }
  let mc : Moe.Config := { base := b, experts, topK, auxCoef := 0 }
  let more := (List.range b.nLayers).flatMap fun i =>
    [(s!"q_norm.{i}", [b.qDim]), (s!"k_norm.{i}", [b.kvDim])]
  let w := BackendCheck.randWeights (mc.specs ++ more.toArray) ⟨seed.toUInt64 * 104729 + 7⟩ fun name u =>
    if (name.splitOn "norm").length > 1 then 0.5 + u else (if (name.splitOn "gate.weight").length > 1 then 1.0 else 0.15) * (2 * u - 1)
  let vec := fun name => w.getD name .empty
  let mat := fun name =>
    let x := vec name
    let bytes := x.foldl (fun out v => Safetensors.encodeValue out .f32 v) .empty
    LMProofExperts.groupsOf bits size .f32 (LMProofExperts.quantize bits size .f32 bytes 0 x.size) x.size
  let blocks := (Array.range b.nLayers).map fun i =>
    let p := s!"model.layers.{i}."
    let q := p ++ "self_attn."
    ({ attnNorm := vec (p ++ "input_layernorm.weight")
       mixer := .attention (mat (q ++ "q_proj.weight")) (mat (q ++ "k_proj.weight")) (mat (q ++ "v_proj.weight"))
         (mat (q ++ "o_proj.weight")) (vec s!"q_norm.{i}") (vec s!"k_norm.{i}")
       mlpNorm := vec (p ++ "post_attention_layernorm.weight"), router := mat (p ++ "block_sparse_moe.gate.weight") } : LMProofExperts.Block)
  let es := (Array.range b.nLayers).map fun i => (Array.range experts).map fun e =>
    let q := s!"model.layers.{i}.block_sparse_moe.experts.{e}."
    ({ gate := mat (q ++ "w1.weight"), up := mat (q ++ "w3.weight"), down := mat (q ++ "w2.weight") } : Expert)
  (c, { embed := mat "model.embed_tokens.weight", blocks, norm := vec "model.norm.weight", head := mat "lm_head.weight" },
    fun i e => es[i]![e]!)

/-- The logits after each token, and the text that is written after them, by `lmproof-experts`. -/
def reference (c : Config) (w : Weights) (W : Nat → Nat → Expert) (ids : Array Nat) (count : Nat) : FloatArray × Array Nat := Id.run do
  let (x, past) := LMProofExperts.forward c w W (.empty c) ids
  let mut out := FloatArray.empty
  for r in [0:ids.size] do out := Decode.appendRow out (LMProofExperts.logits c w x r)
  let mut l := LMProofExperts.logits c w x (ids.size - 1)
  let mut past := past
  let mut text := #[]
  for _ in [0:count] do
    let t := Decode.argmax l
    text := text.push t
    let (x, p) := LMProofExperts.forward c w W past #[t]
    past := p
    l := LMProofExperts.logits c w x 0
  return (out, text)

/-- The logits after each token, on MLX. -/
def allLogits {D : Dev} {t : DType} {b : LMProof.Model.Config} (M : Net D t b) (parts : List (Array Nat)) : IO FloatArray := do
  let mut p : Past D t b (parts.map (·.size)).sum := .empty b _
  let mut out := FloatArray.empty
  for ids in parts do
    let (x, p') ← M.feed p ids
    p := p'
    out := Decode.appendRow out (← (M.logits x).floats)
  return out

/-- Write `count` tokens after each prompt, all in the same passes. The texts join one pass after the other, and read their prompts `piece`
tokens at a time, so that a pass has whole pieces of some and single tokens of others. -/
def writeTogether {D : Dev} {t : DType} {b : LMProof.Model.Config} (M : Net D t b) (prompts : List (Array Nat)) (piece count : Nat) : IO (List (Array Nat)) := do
  let _ : Inhabited (((room : Nat) × Past D t b room) × Array Nat × Array Nat) := ⟨⟨0, .empty b 0⟩, #[], #[]⟩
  let mut texts : Array (((room : Nat) × Past D t b room) × Array Nat × Array Nat) :=
    prompts.toArray.map fun p => (⟨p.size + count, .empty b _⟩, p, #[])
  for pass in [0 : prompts.length + (prompts.map (·.size)).sum + count] do
    let on := (List.range texts.size).filter fun i => i ≤ pass && texts[i]!.2.2.size < count
    let parts ← on.mapM fun i => do
      let (⟨room, past⟩, ids, _) := texts[i]!
      let ids := ids.extract 0 piece
      if h : past.len + ids.size ≤ room then return ({ room, past, n := ids.size, ids := .ofNats ids _, fits := h } : Part D t b) else throw (.userError "no room")
    if parts.isEmpty then break
    for (i, ⟨room, past, last⟩) in on.zip (M.together parts) do
      let (_, ids, out) := texts[i]!
      let left := ids.extract piece ids.size
      if left.isEmpty then
        let next ← (Arr.argmax (s := [1]) (M.logits last)).nats
        texts := texts.set! i (⟨room, past⟩, next, out ++ next)
      else texts := texts.set! i (⟨room, past⟩, left, out)
  return texts.toList.map (·.2.2)

/-- Three texts written in the same passes are those written alone. -/
def checkTogether {D : Dev} {t : DType} {b : LMProof.Model.Config} (M : Net D t b) (ids : Array Nat) : IO Bool := do
  let prompts := [ids, ids.extract 0 5, ids.extract 9 30]
  return (← writeTogether M prompts 7 8) == (← prompts.mapM fun p => M.generate [p] 8)

def smallModels : IO Bool := do
  let gpu ← hasGpu ()
  IO.println s!"MLX {← version ()}, {if gpu then "with a GPU" else "no GPU"}"
  let mut ok := true
  for (olmoe, bits, size, nKv, E, k, seed) in [(false, 4, 32, 4, 4, 2, 0), (true, 8, 32, 2, 8, 3, 1), (true, 4, 64, 1, 6, 2, 2), (false, 8, 64, 2, 5, 5, 3)] do
    let (c, w, W) := small seed bits size nKv E k olmoe
    let ids := Check.randTokens seed 40 c.base.vocab
    let (want, text) := reference c w W ids 8
    IO.println s!"{if olmoe then "OLMoE" else "Mixtral"}, {E} experts, top {k}, {bits} bits, {nKv} of 4 key heads:"
    for (name, D, t, tol) in [("CPU, float32", Dev.cpu, DType.f32, 1e-5), ("CPU, float16", .cpu, .f16, 0.1)]
        ++ (if gpu then [("GPU, float32", Dev.gpu, DType.f32, 1e-5), ("GPU, float16", .gpu, .f16, 0.1)] else []) do
      let M ← load D t c w fun i e => pure (W i e)
      let mut far := 0.0
      let mut same := true
      for n in [40, 7, 1] do
        let d := apart (← allLogits M (pieces n ids)) want
        far := if d ≤ far then far else d
        -- In float16 two near logits may change places.
        if t == .f32 then same := same && (← M.generate (pieces n ids) 8) == text
      if t == .f32 then same := same && (← checkTogether M ids)
      let good := far ≤ tol && same
      ok := ok && good
      IO.println s!"  {name}: logits at most {sci far} from lmproof-experts' (relative){if t == .f32 then s!", the same text, also beside two others: {same}" else ""}: {good}"
  return ok

def smallLlamas : IO Bool := do
  let gpu ← hasGpu ()
  let mut ok := true
  for (nKv, tied, seed) in [(4, false, 0), (2, true, 1), (1, true, 2)] do
    let b := { BackendCheck.tiny nKv tied with headDim := 4 + 4 * (seed % 2) }
    let ps := BackendCheck.randParams b seed
    let ids := Check.randTokens seed 40 b.vocab
    let want := (Decode.prefill b ps ids).1.foldl (fun all row => Decode.appendRow all row) .empty
    let text := Decode.generate b ps ids 8
    IO.println s!"Llama, {nKv} of 4 key heads, {if tied then "tied" else "its own"} head:"
    for (name, D, t, tol) in [("CPU, float32", Dev.cpu, DType.f32, 1e-5), ("CPU, bfloat16", .cpu, .bf16, 0.2)]
        ++ (if gpu then [("GPU, float32", Dev.gpu, DType.f32, 1e-5), ("GPU, bfloat16", .gpu, .bf16, 0.2)] else []) do
      let M ← ofParams D t b ps
      let mut far := 0.0
      let mut same := true
      for n in [40, 7, 1] do
        let d := apart (← allLogits M (pieces n ids)) want
        far := if d ≤ far then far else d
        if t == .f32 then
          same := same && (← M.generate (pieces n ids) 8) == text
          -- Stopping at a token gives the text before it.
          let last := text.back!
          same := same && (← M.generate (pieces n ids) 8 (· == last)) == text.takeWhile (· != last)
      if t == .f32 then same := same && (← checkTogether M ids)
      let good := far ≤ tol && same
      ok := ok && good
      IO.println s!"  {name}: logits at most {sci far} from lmproof's (relative){if t == .f32 then s!", the same text, also beside two others: {same}" else ""}: {good}"
  return ok

/-! ## OLMoE and SmolLM2 -/

def folder : System.FilePath := "../lmproof-experts/.lake/olmoe-mlx4"
def nats (a : FloatArray) : Array Nat := a.data.map (·.toUInt64.toNat)
def fixture (name : String) : IO (String → FloatArray) := return (← Safetensors.load s!"../lmproof-experts/test/{name}.safetensors").data

def show' : Dev → String | .cpu => "CPU" | .gpu => "GPU"
def name (t : DType) : String := if t == .f32 then "float32" else if t == .f16 then "float16" else "bfloat16"

/-- The GPU if there is one. -/
def best : IO Dev := return if ← hasGpu () then .gpu else .cpu

def olmoe (t : DType) (tol : Float) : IO Bool := do
  let D ← best
  let fx ← fixture "olmoe-mlx4"
  let ⟨c, M⟩ ← openExperts D t folder
  let n := (fx "lse").size
  let ids := (nats (fx "ids")).extract 0 n
  let (cols, argmax, want) := (nats (fx "cols"), nats (fx "argmax"), fx "logits")
  let mut ok := true
  -- All at once, and half of it token by token.
  for parts in [[ids], ids.extract 0 (n / 2) :: pieces 1 (ids.extract (n / 2) n)] do
    let l ← allLogits M parts
    let v := c.base.vocab
    let got : FloatArray := ⟨(Array.range (n * cols.size)).map fun j => l[j / cols.size * v + cols[j % cols.size]!]!⟩
    let same := (List.range n).filter fun r => Decode.argmax ⟨l.data.extract (r * v) ((r + 1) * v)⟩ == argmax[r]!
    let far := apart got want
    ok := ok && far ≤ tol && (t != .f32 || same.length == n)
    IO.println s!"OLMoE on the {show' D} in {name t}, {n} tokens in {parts.length} pieces, against PyTorch in float64: logits {sci far} (relative), the same likeliest token {same.length} times"
  IO.println (if ok then "agrees" else "FAIL")
  return ok

def smollm : IO Bool := do
  let D ← best
  let ⟨b, M⟩ ← openLlama D .f32 "../lmproof/.lake/smollm2"
  let fx := (← Safetensors.load "../lmproof/test/smollm2-logits.safetensors").data
  let mut ok := true
  for k in [0, 1] do
    let get := fun (name : String) => fx s!"p{k}.{name}"
    let (ids, cols) := (nats (get "ids"), nats (get "cols"))
    let (text, want) := (nats (get "f64.greedy"), get "f64.logits")
    let l ← allLogits M [ids]
    let got : FloatArray := ⟨(Array.range (ids.size * cols.size)).map fun j => l[j / cols.size * b.vocab + cols[j % cols.size]!]!⟩
    let far := apart got want
    let same := ids ++ (← M.generate [ids] (text.size - ids.size)) == text
    ok := ok && want.size > 0 && far ≤ 1e-4 && same
    IO.println s!"SmolLM2-135M on the {show' D} in float32, prompt {k}, against PyTorch in float64: logits {sci far} (relative), the same {text.size - ids.size} tokens written: {same}"
  IO.println (if ok then "agrees" else "FAIL")
  return ok

def qwen3 : IO Bool := do
  let D ← best
  let dir : System.FilePath := ".lake/qwen3/0.6B"
  let ⟨b, M⟩ ← openDecoder D .f32 dir
  let tok ← HfTokenizer.load (dir / "tokenizer.json")
  let fx := (← Safetensors.load "test/qwen3-logits.safetensors").data
  let (ids, cols, text, want) := (nats (fx "ids"), nats (fx "cols"), nats (fx "greedy"), fx "logits")
  let words := (String.fromUTF8? ⟨(nats (fx "text")).map (·.toUInt8)⟩).getD ""
  let tokens := tok.encode words == some ids.toList
  let mut ok := tokens && want.size > 0
  IO.println s!"Qwen3's tokens of a text, against Hugging Face's: {tokens}"
  for parts in [[ids], pieces 7 ids] do
    let l ← allLogits M parts
    let got : FloatArray := ⟨(Array.range (ids.size * cols.size)).map fun j => l[j / cols.size * b.vocab + cols[j % cols.size]!]!⟩
    let far := apart got want
    let same := ids ++ (← M.generate parts (text.size - ids.size)) == text
    ok := ok && far ≤ 1e-4 && same
    IO.println s!"4-bit Qwen3-0.6B on the {show' D} in float32, {ids.size} tokens in {parts.length} pieces, against MLX's own: logits {sci far} (relative), the same {text.size - ids.size} tokens written: {same}"
  IO.println (if ok then "agrees" else "FAIL")
  return ok

/-- `Net.write`, but waiting for each layer's attention, and with it for what its router sees. -/
def writeLayers {D : Dev} {t : DType} {b : LMProof.Model.Config} {room : Nat} (M : Net D t b) (count : Nat)
    (l : Arr D t [1, b.vocab]) (p : Past D t b room) (seen : Nat → IO Unit) : IO (Array Nat) := do
  let mut p := p
  let mut l := l
  let mut out := #[]
  for _ in [0:count] do
    let token := Arr.argmax (s := [1]) l
    for id in ← token.nats do
      out := out.push id
      seen id
    let some h := (if h : p.len + 1 ≤ room then some (PLift.up h) else none) | throw (.userError "no room")
    let mut x := M.embed.rows token
    let mut kv := Array.emptyWithCapacity p.kv.size
    for (L, A) in M.layers.zip p.kv do
      let (y, A) := attend M.heads L.attention p.len 1 h.down x A
      y.eval
      x := L.half 1 y
      kv := kv.push A
    p := { len := p.len + 1, kv }
    l := M.logits x
  return out

inductive Wait where
  | none | token | layer

def time (t : DType) (prompt count : Nat) (how : Wait) : IO Unit := do
  let D ← best
  let ⟨_, M⟩ ← openExperts D t folder
  let ids := (nats ((← fixture "olmoe") "ids")).extract 0 prompt
  resetPeak
  let t0 ← IO.monoMsNow
  let (l, p) ← M.prefill (prompt + count) (pieces 128 ids)
  l.eval
  let t1 ← IO.monoMsNow
  -- The first tokens after a prompt are slower: when the tenth was there.
  let at' ← IO.mkRef (0, t1)
  let seen := fun _ => do
    let (n, _) ← at'.get
    if n < 10 then at'.set (n + 1, ← IO.monoMsNow)
  let text ← match how with
    | .layer => writeLayers M count l p seen
    | .token => M.write count l p (ahead := false) (seen := seen)
    | .none => M.write count l p (seen := seen)
  let t2 ← IO.monoMsNow
  let tenths := fun (x : Float) => let n := (x * 10).round.toUInt64.toNat; s!"{n / 10}.{n % 10}"
  let rate := tenths (count.toFloat * 1000 / (t2 - t1).toFloat)
  let (n, tn) ← at'.get
  let later := tenths ((count - n).toFloat * 1000 / (t2 - tn).toFloat)
  IO.println s!"mlxproof on the {show' D} in {name t}{match how with | .none => "" | .token => ", waiting for each token" | .layer => ", waiting in each layer"}: prompt {prompt} tokens {t1 - t0} ms; {count} tokens {t2 - t1} ms ({rate} a second, {later} after the first {n}), peak {tenths ((← peakMemory).toFloat / 1e9)} GB; text starts {text.extract 0 8}"

def kind : String → DType
  | "f16" => .f16 | "bf16" => .bf16 | _ => .f32

def main (args : List String) : IO UInt32 := do
  match args with
  | [] =>
    let ok := (← smallModels) && (← smallLlamas)
    IO.println (if ok then "all checks pass" else "FAIL")
    return if ok then 0 else 1
  | ["--smollm"] => return if ← smollm then 0 else 1
  | ["--qwen3"] => return if ← qwen3 then 0 else 1
  | ["--olmoe"] => return if ← olmoe .f32 1e-5 then 0 else 1
  | ["--olmoe", t] => return if ← olmoe (kind t) (if kind t == .f32 then 1e-5 else 1e-1) then 0 else 1
  | "--run" :: t :: prompt :: count :: rest =>
    let (some prompt, some count) := (prompt.toNat?, count.toNat?) | IO.eprintln "PROMPT and COUNT are numbers"; return 2
    time (kind t) prompt count (match rest with | ["wait"] => .token | ["layers"] => .layer | _ => .none)
    return 0
  | _ => IO.eprintln "usage: lmproof-mlx-check [--smollm | --qwen3 | --olmoe [f32|f16] | --run f32|f16 PROMPT COUNT [wait|layers]]"; return 2
