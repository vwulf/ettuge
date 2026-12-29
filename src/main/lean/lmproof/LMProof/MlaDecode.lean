import LMProof.Mla
import LMProof.Decode

/-!
# Decoding MLA from its compressed cache (Roadmap 6, A4)

`Mla.logits` recomputes the whole sequence for every new token. Decoding keeps, for each
past token and layer, one **compressed row**: the normed latent `cⱼ` (`kvLora` numbers)
and the rotated key `krⱼ` that all heads share (`rope` numbers). The keys and values of
the heads are never formed, neither for the cache nor for a step: each head's query is
folded through `W_UK` (`absorbQ`), attends over the compressed rows themselves, and its
weighted latent goes through `W_UV` once (`expandV`).

`Cache.step` runs one row through the functions of which `Mla.logits` is made, so its
logits are those of the whole sequence **bit for bit**: `LMProof.MlaExact` proves it.

`Config.cachedPerToken` and `Config.expandedPerToken` count the numbers per token and
layer here and in a cache of every head's keys and values, which is what Hugging Face's
`DeepseekV3ForCausalLM` keeps. For DeepSeek-V3's shape they are 576 and 40,960.

Core Lean only.
-/

namespace LMProof.Mla

open LMProof.Model
open LMProof.Decode (appendRow)

/-- Numbers that this cache keeps per token and layer. -/
def Config.cachedPerToken (c : Config) : Nat := c.keyDim

/-- Numbers that a cache of every head's key (`nope + rope`) and value would keep. -/
def Config.expandedPerToken (c : Config) : Nat := c.nHeads * (c.qkDim + c.vDim)

-- DeepSeek-V3's published shape: 71 times fewer.
#guard
  let c : Config := { vocab := 129280, dModel := 7168, nLayers := 61, nHeads := 128, qLora := some 1536, kvLora := 512,
                      nope := 128, rope := 64, vDim := 128, ffn := 18432, eps := 1e-6, ropeTheta := 10000, yarn := none,
                      interleave := true, firstDense := 3, experts := 256, topK := 8, nGroup := 8, topKGroup := 4,
                      moeFfn := 2048, nShared := 1, routedScale := 2.5, normTopK := true }
  (c.cachedPerToken, c.expandedPerToken) == (576, 40960)

/-- The compressed rows, per layer, of the positions seen so far. -/
structure Cache where
  rows : Array FloatArray
  len : Nat

def Cache.empty (c : Config) : Cache := { rows := Array.replicate c.nLayers .empty, len := 0 }

/-- Before attention, layer `i` on the row `x` at position `pos`: each head's query on
compressed rows, and the row's own compressed row. -/
def enter (c : Config) (w : String → FloatArray) (pos i : Nat) (x : FloatArray) : FloatArray × FloatArray :=
  let A := attnOf c w (layerPrefix i)
  let tbl := c.ropeTablesFrom pos 1
  let h := attnIn c w 1 i x
  (absorbQ c A 1 (queries c A tbl 1 1 h), compress c A tbl 1 1 h)

/-- One token's heads over `len` compressed rows. -/
def attendRow (c : Config) (len : Nat) (Q K : FloatArray) : FloatArray :=
  ProofFormer.Buffer.rows c.nHeads c.kvLora fun h => attendLatent c Q (h * c.keyDim) K 0 len

/-- The rest of layer `i`: attention of the queries `Q` over the `len` rows `K`, and what
follows it. -/
def leave (c : Config) (w : String → FloatArray) (i len : Nat) (x Q K : FloatArray) : FloatArray :=
  (finish c w 1 i x (expandV c (attnOf c w (layerPrefix i)) 1 (attendRow c len Q K))).1

/-- Layer `i` on one token's row `s.1`, extending the layer's compressed rows. -/
def turn (c : Config) (w : String → FloatArray) (pos : Nat) (s : FloatArray × Array FloatArray) (i : Nat) :
    FloatArray × Array FloatArray :=
  let e := enter c w pos i s.1
  let K := appendRow s.2[i]! e.2
  (leave c w i (pos + 1) s.1 e.1 K, s.2.set! i K)

/-- Feed one token: the logits for the next one, and the cache with one more row. -/
def Cache.step (c : Config) (w : String → FloatArray) (cache : Cache) (token : Nat) : FloatArray × Cache :=
  let s := (List.range c.nLayers).foldl (turn c w cache.len)
    (embedRows c.dModel #[token] (w "model.embed_tokens.weight"), cache.rows)
  (finalLogits c w 1 s.1, { rows := s.2, len := cache.len + 1 })

/-- One token of `prefill`: the cache, and the logits so far. -/
def feed (c : Config) (w : String → FloatArray) (s : Cache × Array FloatArray) (t : Nat) : Cache × Array FloatArray :=
  let r := s.1.step c w t
  (r.2, s.2.push r.1)

/-- Feed a prompt; the logits after each of its tokens, and the cache. -/
def prefill (c : Config) (w : String → FloatArray) (tokens : Array Nat) : Array FloatArray × Cache :=
  (tokens.toList.foldl (feed c w) (Cache.empty c, #[])).swap

end LMProof.Mla
