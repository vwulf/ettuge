import LMProofKv.Disk
import LMProofKv.Exact
import LMProofKv.Rounded
import LMProofKv.Same
import LMProof.MlaExact

/-!
# Latent attention over the store

DeepSeek's multi-head latent attention as a `Net`, so that its compressed cache
(`LMProof.MlaDecode`) goes on the disk. A row of the store is a token's compressed row: the
latent, then the rotated key that all heads share. **There is no value row**: values are
made from the latent of the weighted sum, after attention. So `vwidth` is 0, and a block
is one array of keys on disk too.

To a picker this is multi-query attention: `nHeads` queries, each folded through `W_UK`,
over one key row of `kvLora + rope` numbers. A key's dot product with a query is the score
that attention itself uses, so boxes, rounded keys and `exactTop` work as they are.

* `Latent.prefill_all`: with every block loaded, any lawful store gives `Mla.prefill`'s
  logits bit for bit.
* `Latent.prefill_all_logits`: and so the rows of the whole absorbed forward pass.

`Net.prefill_pooled` and `Net.prefill_index` hold for it as for any `Net`.
-/

namespace LMProofKv.Latent

open LMProof.Mla LMProof.CacheExact
open LMProof.Model (embedRows)

/-- The DeepSeek-style decoder. -/
def net (c : Config) (w : String → FloatArray) : Net where
  layers := c.nLayers
  width := c.keyDim
  vwidth := 0
  start token := embedRows c.dModel #[token] (w "model.embed_tokens.weight")
  enter pos i x := let e := enter c w pos i x; { q := e.1, key := e.2, value := .empty }
  query i q := { layer := i, nh := c.nHeads, nkv := 1, hd := c.keyDim, q }
  leave i len x q K _ := leave c w i len x q K
  logits := finalLogits c w 1

/-- `Policy.rounded` for latent attention: 4-bit copies of the compressed rows, one for all
heads. -/
def rounded (p : Policy) (c : Config) : Policy := p.roundedAs 1 c.keyDim

/-- A fingerprint of a model: its shape and every weight. -/
def fingerprint (c : Config) (w : String → FloatArray) : UInt64 := Id.run do
  let flag := fun (b : Bool) => if b then 1 else 0
  let mut h := [c.vocab, c.dModel, c.nLayers, c.nHeads, c.qLora.elim 0 (· + 1), c.kvLora, c.nope, c.rope, c.vDim, c.ffn,
    flag c.interleave, c.firstDense, c.experts, c.topK, c.nGroup, c.topKGroup, c.moeFfn, c.nShared,
    flag c.normTopK].foldl tagNext tagSeed
  let yarn := match c.yarn with
    | none => []
    | some y => [y.factor, y.betaFast, y.betaSlow, y.mscale, y.mscaleAllDim, y.origMax.toFloat]
  for x in [c.eps, c.ropeTheta, c.routedScale] ++ yarn do h := (h ^^^ x.toBits) * 0x100000001b3
  for (name, _) in c.specs do
    let a := w name
    for i in [0:a.size] do h := (h ^^^ a[i]!.toBits) * 0x100000001b3
  return h

/-- The layout of `p`'s store for a model. -/
def layoutOf (c : Config) (p : Policy) (w : String → FloatArray) : Disk.Layout where
  model := (List.range p.streams).foldl (fun h s => tagNext h (p.source s)) (fingerprint c w)
  width := c.keyDim
  vwidth := 0
  chunk := p.chunk
  block := p.block
  streams := p.streams

/-! ## The proofs -/

variable {c : Config} {w : String → FloatArray}

theorem sized (c : Config) (w : String → FloatArray) : (net c w).Sized := fun _ _ _ =>
  ⟨(size_compress _ _ _ _ _).trans (Nat.one_mul _), rfl⟩

/-- The net's ordinary cache in memory is `Mla.Cache`. -/
theorem inMemory (ids : Array Nat) : (net c w).inMemory ids = (LMProof.Mla.prefill c w ids).1 := by
  have layers : ∀ (pos : Nat) (l : List Nat) (s : FloatArray × Array FloatArray × Array FloatArray),
      (l.foldl ((net c w).turn pos .empty .empty) s).1 = (l.foldl (turn c w pos) (s.1, s.2.1)).1 ∧
        (l.foldl ((net c w).turn pos .empty .empty) s).2.1 = (l.foldl (turn c w pos) (s.1, s.2.1)).2 := by
    intro pos l
    induction l with
    | nil => intro s; exact ⟨rfl, rfl⟩
    | cons i l ih =>
      intro s
      have e : (((net c w).turn pos .empty .empty s i).1, ((net c w).turn pos .empty .empty s i).2.1) =
          turn c w pos (s.1, s.2.1) i := by
        simp only [Net.turn, empty_append]; rfl
      have := ih ((net c w).turn pos .empty .empty s i)
      rw [e] at this
      exact this
  have go : ∀ (l : List Nat) (k : Net.Cache) (k' : Cache) (out : Array FloatArray), k.keys = k'.rows → k.len = k'.len →
      (l.foldl (Net.Cache.feed (net c w)) (k, out)).2 = (l.foldl (LMProof.Mla.feed c w) (k', out)).2 := by
    intro l
    induction l with
    | nil => intros; rfl
    | cons t l ih =>
      intro k k' out h1 h2
      have ⟨e1, e2⟩ := layers k.len (List.range c.nLayers) ((net c w).start t, k.keys, k.values)
      rw [h1, h2] at e1 e2
      simp only [List.foldl_cons, Net.Cache.feed, LMProof.Mla.feed]
      have el : (Net.Cache.step (net c w) k t).1 = (Cache.step c w k' t).1 := by
        simp only [Net.Cache.step, Cache.step, h1, h2]
        exact congrArg (finalLogits c w 1) e1
      rw [el]
      refine ih _ _ _ ?_ (by simp only [Net.Cache.step, Cache.step, h2])
      simp only [Net.Cache.step, Cache.step, h1, h2]
      exact e2
  exact go _ _ _ _ rfl rfl

variable {σ : Type} {m : Type → Type} [Monad m] [LawfulMonad m]
variable {S : Store FloatArray σ m} {Holds : σ → Contents FloatArray → Prop} {C B ahead : Nat}

/-- **With every block loaded, the compressed cache in a store is the one in memory, bit
for bit.** -/
theorem prefill_all (hS : Lawful S Holds) (hC : 0 < C) (hB : 0 < B) {s : σ} (hv : Holds s fun _ => []) (ids : Array Nat) :
    ∃ a s', (net c w).prefill (.each c.nLayers C B ahead) S Choice.all.picker ids s = pure (a, s') ∧
      a.1 = (LMProof.Mla.prefill c w ids).1 := by
  obtain ⟨a, s', e, h⟩ := Net.prefill_all (N := net c w) (ahead := ahead) hS (sized c w) hC hB hv ids
  exact ⟨a, s', e, h.trans (inMemory ids)⟩

/-- So the logits are the rows of the absorbed forward pass over the whole text. -/
theorem prefill_all_logits (hS : Lawful S Holds) (hC : 0 < C) (hB : 0 < B) {s : σ} (hv : Holds s fun _ => [])
    (ids : Array Nat) :
    ∃ a s', (net c w).prefill (.each c.nLayers C B ahead) S Choice.all.picker ids s = pure (a, s') ∧
      a.1 = (Array.range ids.size).map fun r => rowOf c.vocab r (logits c w 1 ids.size ids (absorbed := true)).1 := by
  obtain ⟨a, s', e, h⟩ := prefill_all (c := c) (w := w) (ahead := ahead) hS hC hB hv ids
  exact ⟨a, s', e, h.trans (prefill_logits ids)⟩

end LMProofKv.Latent
