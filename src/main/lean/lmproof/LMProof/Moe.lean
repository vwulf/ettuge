import LMProof.HfJson
import LMProof.Kernels
import LMProof.Hf
import LMProof.Compose

/-!
# Mixture of experts (Roadmap 6, A3)

A Mixtral-style sparse MoE layer in place of the decoder's MLP: a router
scores each row against `E` experts, the row goes to its `k` best, and the
layer's output is the routing-weighted sum of those experts' SwiGLU MLPs.

* **Routing** (`route`): `softmax` of the router logits over all `E` experts,
  the `k` largest probabilities, divided by their sum (Hugging Face's
  `MixtralTopKRouter`).
* **Dispatch and combine** (`dispatch`): for each expert in turn, gather the
  rows routed to it, run the expert once on all of them, and add each output,
  times its row's weight, back into that row (Hugging Face's
  `MixtralExperts.forward`, which uses `index_add_`).
* **The dense mixture** (`denseRow`): every expert on every row, weighted by
  the routing weight, or `0` for an expert the row was not routed to.

`dispatch_eq_dense` proves the two equal, for any row type with an addition
whose unit is the zero vector and any scalar action that sends weight `0` to
the zero vector, and any expert that works row by row. It is the property
Roadmap 6 names for A3 ("dispatch then combine equals the dense mixture with
zeroed experts"). On `Float`, `0 · y` can be `-0` or `NaN`, so the laws fail
and there the equality is tested instead (`lmproof-moe`, bit for bit on finite
inputs). `dispatch_eq_routed` needs no law, so it holds on `Float`: a row's output depends on
that row alone, which decoding one token at a time relies on (`LMProof.MlaExact`).

`auxLoss` is Switch Transformer's load-balancing loss as Mixtral uses it, and
`logits` the whole decoder: lmproof's attention (`LMProof.Kernels`) with this
layer as the MLP, read from a Hugging Face `MixtralForCausalLM` checkpoint.

Core Lean only.
-/

namespace LMProof.Moe

open LMProof.Model

/-! ## Dispatch and combine, and the dense mixture -/

section Generic

variable {α V : Type}

/-- The weight row `r` gives expert `e`: its routing weight, or `0` when the
row was not routed to `e` (or there is no row `r`). -/
def gate [Zero α] (sel : Array (List (Nat × α))) (r e : Nat) : α :=
  ((sel.getD r []).lookup e).getD 0

/-- The rows routed to expert `e`, in row order. -/
def routedTo (sel : Array (List (Nat × α))) (e : Nat) : List Nat :=
  (List.range sel.size).filter fun r => ((sel.getD r []).lookup e).isSome

/-- Expert `e`'s contribution to each row routed to it: the row's weight times
the expert's output `ys` on it (`ys` in the order of `routedTo`). -/
def contributions [Zero α] (smul : α → V → V) (sel : Array (List (Nat × α))) (e : Nat)
    (ys : List V) : List (Nat × V) :=
  ((routedTo sel e).zip ys).map fun (r, y) => (r, smul (gate sel r e) y)

/-- Add each contribution into its row. -/
def scatter (add : V → V → V) (out : Array V) (cs : List (Nat × V)) : Array V :=
  cs.foldl (fun o (r, c) => o.modify r (add · c)) out

/-- Experts `0 … E - 1` in turn: gather the rows routed to the expert, run it
once on them (`expert e rows`), and add the weighted outputs into `out`. -/
def dispatch [Zero α] (add : V → V → V) (smul : α → V → V) (E : Nat)
    (sel : Array (List (Nat × α))) (expert : Nat → List Nat → List V) (out : Array V) : Array V :=
  (List.range E).foldl (fun o e => scatter add o (contributions smul sel e (expert e (routedTo sel e)))) out

/-- The dense mixture for row `r`, starting from `v`: every expert's output on
the row, `f e r`, weighted by `gate`, `0` for experts the row was not routed to. -/
def denseRow [Zero α] (add : V → V → V) (smul : α → V → V) (E : Nat)
    (sel : Array (List (Nat × α))) (f : Nat → Nat → V) (r : Nat) (v : V) : V :=
  (List.range E).foldl (fun acc e => add acc (smul (gate sel r e) (f e r))) v

theorem lookup_map_self (g : Nat → V) (l : List Nat) (r : Nat) :
    (l.map fun x => (x, g x)).lookup r = if r ∈ l then some (g r) else none := by
  induction l with
  | nil => simp
  | cons x l ih =>
    simp only [List.map_cons, List.lookup_cons, List.mem_cons]
    by_cases h : r = x
    · subst h; simp
    · have : (r == x) = false := by simpa using h
      simp [this, ih, h]

theorem zip_map_self (g : Nat → V) (l : List Nat) :
    l.zip (l.map g) = l.map fun x => (x, g x) := by
  induction l with
  | nil => rfl
  | cons x l ih => simp [ih]

theorem mem_of_lookup (cs : List (Nat × V)) (r : Nat) (c : V) (h : cs.lookup r = some c) :
    r ∈ cs.map Prod.fst := by
  induction cs with
  | nil => simp at h
  | cons p cs ih =>
    obtain ⟨r₀, c₀⟩ := p
    by_cases hr : r = r₀
    · subst hr; simp
    · have hb : (r == r₀) = false := by simpa using hr
      simp only [List.lookup_cons, hb] at h
      simp only [List.map_cons]
      exact List.mem_cons_of_mem _ (ih h)

/-- What `scatter` leaves in row `r`, when no row appears twice. -/
theorem scatter_get (add : V → V → V) (cs : List (Nat × V)) (h : (cs.map Prod.fst).Nodup)
    (out : Array V) (r : Nat) :
    (scatter add out cs)[r]? = match cs.lookup r with
      | some c => out[r]?.map (add · c)
      | none => out[r]? := by
  induction cs generalizing out with
  | nil => rfl
  | cons p cs ih =>
    obtain ⟨r₀, c₀⟩ := p
    simp only [List.map_cons, List.nodup_cons] at h
    simp only [scatter, List.foldl_cons] at ih ⊢
    rw [ih h.2]
    by_cases hr : r = r₀
    · subst hr
      have hn : cs.lookup r = none := by
        cases hl : cs.lookup r with
        | none => rfl
        | some c => exact absurd (mem_of_lookup cs r c hl) h.1
      simp [hn, Array.getElem?_modify]
    · have hb : (r == r₀) = false := by simpa using hr
      simp only [List.lookup_cons, hb]
      cases cs.lookup r <;> simp [Array.getElem?_modify, Ne.symm hr]

theorem routedTo_nodup (sel : Array (List (Nat × α))) (e : Nat) : (routedTo sel e).Nodup :=
  List.Nodup.sublist List.filter_sublist List.nodup_range

theorem gate_of_not_routed [Zero α] (sel : Array (List (Nat × α))) (r e : Nat)
    (h : r ∉ routedTo sel e) : gate sel r e = 0 := by
  unfold gate
  unfold routedTo at h
  simp only [List.mem_filter, List.mem_range, not_and] at h
  by_cases hr : r < sel.size
  · have h2 := h hr
    cases hl : (sel.getD r []).lookup e with
    | none => rfl
    | some w => rw [hl] at h2; simp at h2
  · have : sel.getD r [] = [] := by simp [Array.getD, hr]
    simp [this]

/-- **Dispatch then combine equals the dense mixture with zeroed experts.**
For any addition with unit `z` (`add v z = v`), any scalar action with
`smul 0 v = z`, and any expert that computes each row on its own
(`expert e rows = rows.map (f e)`), row `r` of `dispatch` is row `r` of `out`
plus every expert's output weighted by `gate`, which is `0` for the experts the
row was not routed to. -/
theorem dispatch_eq_dense [Zero α] (add : V → V → V) (smul : α → V → V) (z : V)
    (hadd : ∀ v, add v z = v) (hsmul : ∀ v, smul 0 v = z)
    (E : Nat) (sel : Array (List (Nat × α))) (f : Nat → Nat → V)
    (expert : Nat → List Nat → List V) (hrow : ∀ e rows, expert e rows = rows.map (f e))
    (out : Array V) (r : Nat) :
    (dispatch add smul E sel expert out)[r]? = out[r]?.map (denseRow add smul E sel f r) := by
  unfold dispatch denseRow
  generalize List.range E = es
  induction es generalizing out with
  | nil => simp
  | cons e es ih =>
    simp only [List.foldl_cons]
    rw [ih]
    have step : (scatter add out (contributions smul sel e (expert e (routedTo sel e))))[r]? =
        out[r]?.map fun v => add v (smul (gate sel r e) (f e r)) := by
      have hc : contributions smul sel e (expert e (routedTo sel e)) =
          (routedTo sel e).map fun x => (x, smul (gate sel x e) (f e x)) := by
        simp only [contributions, hrow, zip_map_self, List.map_map]
        rfl
      have hn : (((routedTo sel e).map fun x => (x, smul (gate sel x e) (f e x))).map Prod.fst).Nodup := by
        rw [List.map_map]
        simpa [Function.comp_def] using routedTo_nodup sel e
      rw [hc, scatter_get add _ hn, lookup_map_self]
      by_cases hm : r ∈ routedTo sel e
      · simp [hm]
      · simp only [hm, ite_false, gate_of_not_routed sel r e hm, hsmul, hadd]
        cases out[r]? <;> rfl
    rw [step, Option.map_map]
    rfl

/-- What a row gets from the experts it was routed to, `sel` with their weights: the
others add nothing. -/
def routedRow [Zero α] (add : V → V → V) (smul : α → V → V) (E : Nat) (sel : List (Nat × α)) (f : Nat → V) (v : V) : V :=
  (List.range E).foldl (fun acc e => if (sel.lookup e).isSome then add acc (smul ((sel.lookup e).getD 0) (f e)) else acc) v

/-- **A row of `dispatch` depends on that row alone**, with no law of arithmetic. -/
theorem dispatch_eq_routed [Zero α] (add : V → V → V) (smul : α → V → V) (E : Nat) (sel : Array (List (Nat × α)))
    (f : Nat → Nat → V) (expert : Nat → List Nat → List V) (hrow : ∀ e rows, expert e rows = rows.map (f e))
    (out : Array V) {r : Nat} (hr : r < sel.size) :
    (dispatch add smul E sel expert out)[r]? = out[r]?.map (routedRow add smul E sel[r] fun e => f e r) := by
  unfold dispatch routedRow
  generalize List.range E = es
  induction es generalizing out with
  | nil => simp
  | cons e es ih =>
    simp only [List.foldl_cons]
    rw [ih]
    have hc : contributions smul sel e (expert e (routedTo sel e)) =
        (routedTo sel e).map fun x => (x, smul (gate sel x e) (f e x)) := by
      simp only [contributions, hrow, zip_map_self, List.map_map]
      rfl
    have hn : (((routedTo sel e).map fun x => (x, smul (gate sel x e) (f e x))).map Prod.fst).Nodup := by
      rw [List.map_map]
      simpa [Function.comp_def] using routedTo_nodup sel e
    have hd : sel.getD r [] = sel[r] := by simp [Array.getD, hr]
    have hm : r ∈ routedTo sel e ↔ (sel[r].lookup e).isSome := by
      simp [routedTo, hr]
    rw [hc, scatter_get add _ hn, lookup_map_self]
    by_cases h : (sel[r].lookup e).isSome
    · simp only [hm.2 h, h, ite_true, gate, hd]
      cases out[r]? <;> rfl
    · have h' : r ∉ routedTo sel e := fun x => h (hm.1 x)
      simp only [h', h, ite_false, Bool.false_eq_true]

/-- A sparse layer of a network with state `X`: its routing, what each expert computes
for each row, what the outputs are added to, and what the network does with the result. -/
structure SparseLayer (X α V : Type) where
  sel : X → Array (List (Nat × α))
  expert : X → Nat → Nat → V
  init : X → Array V
  out : X → Array V → X

/-- The layer as it is run: each expert once, on the rows routed to it. -/
def SparseLayer.sparse [Zero α] (add : V → V → V) (smul : α → V → V) (E : Nat) {X : Type}
    (l : SparseLayer X α V) (x : X) : X :=
  l.out x (dispatch add smul E (l.sel x) (fun e rows => rows.map (l.expert x e)) (l.init x))

/-- The layer as it is defined: every expert on every row, most with weight `0`. -/
def SparseLayer.dense [Zero α] (add : V → V → V) (smul : α → V → V) (E : Nat) {X : Type}
    (l : SparseLayer X α V) (x : X) : X :=
  l.out x ((l.init x).mapIdx fun r v => denseRow add smul E (l.sel x) (l.expert x) r v)

/-- **A whole network, of any depth, is the same function with dispatch as with the
dense mixture.** -/
theorem net_dispatch_eq_dense [Zero α] (add : V → V → V) (smul : α → V → V) (z : V)
    (hadd : ∀ v, add v z = v) (hsmul : ∀ v, smul 0 v = z) (E : Nat) {X : Type}
    (layers : List (SparseLayer X α V)) (x : X) :
    Compose.stack (SparseLayer.sparse add smul E) layers x =
      Compose.stack (SparseLayer.dense add smul E) layers x := by
  refine Compose.stack_swap (fun _ => True) _ _ layers (fun l _ x _ => ⟨?_, trivial⟩) x trivial
  unfold SparseLayer.sparse SparseLayer.dense
  congr 1
  apply Array.ext_getElem?
  intro r
  rw [dispatch_eq_dense add smul z hadd hsmul E _ (l.expert x) _ (fun _ _ => rfl), Array.getElem?_mapIdx]

end Generic

-- The theorem uses only Lean's standard axioms (no `sorry`, no `native_decide`).
/-- info: 'LMProof.Moe.dispatch_eq_dense' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms dispatch_eq_dense

/-! ## Routing -/

/-- The softmax of `E` logits starting at `off` (largest first subtracted). -/
def softmaxAt (l : FloatArray) (off E : Nat) : Array Float := Id.run do
  let mut mx := -1.0e300
  for e in [0:E] do
    if l[off + e]! > mx then mx := l[off + e]!
  let mut ex := #[]
  let mut z := 0.0
  for e in [0:E] do
    let v := Float.exp (l[off + e]! - mx)
    ex := ex.push v
    z := z + v
  return ex.map (· / z)

/-- The `k` largest entries of `p`, largest first (the lower index on a tie). -/
def topK (p : Array Float) (k : Nat) : List (Nat × Float) := Id.run do
  let mut taken : Array Bool := Array.replicate p.size false
  let mut out := #[]
  for _ in [0:k] do
    let mut best := p.size
    for e in [0:p.size] do
      if !taken[e]! && (best == p.size || p[e]! > p[best]!) then best := e
    if best < p.size then
      taken := taken.set! best true
      out := out.push (best, p[best]!)
  return out.toList

/-- Row `r`'s experts and weights: the top `k` of the softmax over all `E`,
divided by their sum. -/
def route (E k : Nat) (logits : FloatArray) (r : Nat) : List (Nat × Float) :=
  let top := topK (softmaxAt logits (r * E) E) k
  let s := top.foldl (fun a (_, v) => a + v) 0
  top.map fun (e, v) => (e, v / s)

/-! ## The Float layer -/

/-- One expert's SwiGLU MLP, `(silu(x w₁ᵀ) ⊙ x w₃ᵀ) w₂ᵀ`, on the rows `rs` of `x`
(`d` wide), run once on all of them. -/
def expertRows (d f : Nat) (w1 w3 w2 : FloatArray) (x : Array FloatArray) (rs : List Nat) :
    List FloatArray :=
  let n := rs.length
  let at' := rs.toArray
  let xs := ProofFormer.Buffer.rows n d fun j => x[at'[j]!]!
  let y := matNT n d f (swigluArr (matNT n f d xs w1) (matNT n f d xs w3)) w2
  (List.range n).map fun j => ⟨y.data.extract (j * d) ((j + 1) * d)⟩

def rowsOf (d rows : Nat) (x : FloatArray) : Array FloatArray :=
  (Array.range rows).map fun r => ⟨x.data.extract (r * d) ((r + 1) * d)⟩

def ofRows (rs : Array FloatArray) : FloatArray := Id.run do
  let mut out := FloatArray.emptyWithCapacity (rs.foldl (· + ·.size) 0)
  for r in rs do
    for v in r do out := out.push v
  return out

def addRow (a b : FloatArray) : FloatArray := ProofFormer.AD.addArr a b

def scaleRow (w : Float) (y : FloatArray) : FloatArray := mapArr (· * w) y

/-- An MoE layer's weights: the router (`E × d`) and each expert's `w₁`, `w₃`
(`f × d`) and `w₂` (`d × f`). -/
structure Layer where
  router : FloatArray
  w1 : Array FloatArray
  w3 : Array FloatArray
  w2 : Array FloatArray

/-- The MoE layer on `rows × d` input `h`: the output, and the router logits. -/
def layer (d f E k rows : Nat) (L : Layer) (h : FloatArray) : FloatArray × FloatArray :=
  let logits := matNT rows E d h L.router
  let sel := (Array.range rows).map (route E k logits)
  let x := rowsOf d rows h
  let out := dispatch addRow scaleRow E sel
    (fun e rs => expertRows d f L.w1[e]! L.w3[e]! L.w2[e]! x rs) (Array.replicate rows (zeros d))
  (ofRows out, logits)

/-- The same layer as the dense mixture: every expert on every row, weighted
by `gate` (`0` where a row was not routed). For the check. -/
def layerDense (d f E k rows : Nat) (L : Layer) (h : FloatArray) : FloatArray :=
  let logits := matNT rows E d h L.router
  let sel := (Array.range rows).map (route E k logits)
  let x := rowsOf d rows h
  let all := (Array.range E).map fun e =>
    (expertRows d f L.w1[e]! L.w3[e]! L.w2[e]! x (List.range rows)).toArray
  ofRows <| (Array.range rows).map fun r =>
    denseRow addRow scaleRow E sel (fun e r => all[e]![r]!) r (zeros d)

/-- Switch Transformer's load-balancing loss as Mixtral computes it, over the
router logits of every layer (`rows × E` each): with `count e` the times
expert `e` is among a row's top `k` and `prob e` the sum of its softmax over all
rows of all layers, and `R` the number of rows of all layers,
`E · Σₑ (count e / R) · (prob e / R)`. -/
def auxLoss (E k : Nat) (rows : Nat) (logits : Array FloatArray) : Float := Id.run do
  let mut count := Array.replicate E 0.0
  let mut prob := Array.replicate E 0.0
  for l in logits do
    for r in [0:rows] do
      let p := softmaxAt l (r * E) E
      for (e, _) in topK p k do count := count.modify e (· + 1)
      for e in [0:E] do prob := prob.modify e (· + p[e]!)
  let R := (rows * logits.size).toFloat
  let mut s := 0.0
  for e in [0:E] do s := s + (count[e]! / R) * (prob[e]! / R)
  return E.toFloat * s

/-! ## A Mixtral decoder -/

structure Config where
  /-- Attention, norms, sizes; `ffn` is each expert's width. -/
  base : Model.Config
  experts : Nat
  topK : Nat
  auxCoef : Float

def layerPrefix (i : Nat) : String := s!"model.layers.{i}."

/-- Every weight of a Mixtral model, by Hugging Face name, with its shape. -/
def Config.specs (c : Config) : Array (String × List Nat) := Id.run do
  let b := c.base
  let mut out := #[("model.embed_tokens.weight", [b.vocab, b.dModel])]
  for i in [0:b.nLayers] do
    let p := layerPrefix i
    out := out ++ #[(p ++ "input_layernorm.weight", [b.dModel]),
      (p ++ "self_attn.q_proj.weight", [b.qDim, b.dModel]), (p ++ "self_attn.k_proj.weight", [b.kvDim, b.dModel]),
      (p ++ "self_attn.v_proj.weight", [b.kvDim, b.dModel]), (p ++ "self_attn.o_proj.weight", [b.dModel, b.qDim]),
      (p ++ "post_attention_layernorm.weight", [b.dModel]),
      (p ++ "block_sparse_moe.gate.weight", [c.experts, b.dModel])]
    for e in [0:c.experts] do
      let q := p ++ s!"block_sparse_moe.experts.{e}."
      out := out ++ #[(q ++ "w1.weight", [b.ffn, b.dModel]), (q ++ "w3.weight", [b.ffn, b.dModel]),
        (q ++ "w2.weight", [b.dModel, b.ffn])]
  return out ++ #[("model.norm.weight", [b.dModel]), ("lm_head.weight", [b.vocab, b.dModel])]

/-- Logits for `batch` sequences of `n` tokens, and every layer's router logits.
`w` gives a weight by its Hugging Face name. -/
def logits (c : Config) (w : String → FloatArray) (batch n : Nat) (ids : Array Nat) :
    FloatArray × Array FloatArray := Id.run do
  let b := c.base
  let rows := batch * n
  let d := b.dModel
  let tbl := ropeTables b.ropeTheta n b.headDim
  let mut x := embedRows d ids (w "model.embed_tokens.weight")
  let mut routers := #[]
  for i in [0:b.nLayers] do
    let p := layerPrefix i
    let h := (rmsnormRows b.eps rows d x (w (p ++ "input_layernorm.weight"))).1
    let q := rotate tbl 1 rows n b.nHeads b.headDim (matNT rows b.qDim d h (w (p ++ "self_attn.q_proj.weight")))
    let k := rotate tbl 1 rows n b.nKv b.headDim (matNT rows b.kvDim d h (w (p ++ "self_attn.k_proj.weight")))
    let v := matNT rows b.kvDim d h (w (p ++ "self_attn.v_proj.weight"))
    let a := (attentionRows batch n b.nHeads b.nKv b.headDim q k v).1
    x := ProofFormer.AD.addArr x (matNT rows d b.qDim a (w (p ++ "self_attn.o_proj.weight")))
    let h := (rmsnormRows b.eps rows d x (w (p ++ "post_attention_layernorm.weight"))).1
    let e := p ++ "block_sparse_moe."
    let ex := fun (nm : String) => (Array.range c.experts).map fun j => w (e ++ s!"experts.{j}.{nm}.weight")
    let L : Layer := { router := w (e ++ "gate.weight"), w1 := ex "w1", w3 := ex "w3", w2 := ex "w2" }
    let (m, rl) := layer d b.ffn c.experts c.topK rows L h
    routers := routers.push rl
    x := ProofFormer.AD.addArr x m
  let y := (rmsnormRows b.eps rows d x (w "model.norm.weight")).1
  return (matNT rows b.vocab d y (w "lm_head.weight"), routers)

/-! ## Hugging Face checkpoints -/

open Lean (Json)

/-- A `MixtralForCausalLM` `config.json`. -/
def config (j : Json) : Except String Config := do
  HfJson.expectArch j "MixtralForCausalLM"
  -- The attention and norms read as a Llama config does.
  let llama := j.setObjVal! "architectures" (Json.arr #["LlamaForCausalLM"])
  let base ← Hf.config llama
  let nat := HfJson.nat j
  let coef := HfJson.numD j "router_aux_loss_coef" 0.02
  if let .ok s := j.getObjVal? "sliding_window" then
    if !s.isNull then throw s!"sliding_window {s.compress} is not supported"
  return { base, experts := ← nat "num_local_experts", topK := ← nat "num_experts_per_tok",
           auxCoef := coef }

def loadConfig (path : System.FilePath) : IO Config := HfJson.load config path

end LMProof.Moe
