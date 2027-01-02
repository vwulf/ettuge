import MlxProof
import LMProof.Model

/-!
# What decoders on MLX have in common

A decoder is an embedding, layers and a head. Each layer is attention, which is the same in Llama, Mixtral, OLMoE and Qwen3 but for norms, and a
second half, which is a function here: two matrices and a gate for Llama (`LMProofMlx.Llama`) and Qwen3 (`LMProofMlx.Qwen3`), experts for the
others (`LMProofMlx.Model`). The text so far, and the loop that writes more, are the same for all.

`t` is what the arithmetic is done in: `f32`, or `f16` or `bf16`, in which most files are.
-/

namespace LMProofMlx

open MlxProof
open LMProof.Model (Config Config.qDim Config.kvDim)

private def bad {α : Type} (msg : String) : IO α := throw (.userError msg)

/-- What a configuration has to be for the shapes of attention to fit. -/
structure Heads (b : Config) : Prop where
  heads : b.nKv * (b.nHeads / b.nKv) = b.nHeads
  half : b.headDim % 2 = 0

instance (b : Config) : Decidable (Heads b) :=
  if h : b.nKv * (b.nHeads / b.nKv) = b.nHeads ∧ b.headDim % 2 = 0 then .isTrue ⟨h.1, h.2⟩ else .isFalse fun f => h ⟨f.heads, f.half⟩

/-- A matrix of `o` rows and `i` columns, plain or with weights in groups. -/
inductive Mat (D : Dev) (t : DType) (o i : Nat) where
  | plain (w : Arr D t [o, i])
  | grouped (w : QMat D t [] o i)

section
variable {D : Dev} {t : DType}

/-- `x Wᵀ`: every row through the matrix. -/
def Mat.apply {o i n : Nat} (W : Mat D t o i) (x : Arr D t [n, i]) : Arr D t [n, o] :=
  match W with
  | .plain w => x.matmul w.transpose
  | .grouped w => w.apply x

/-- Rows of the matrix. Every index has to be below `o`. -/
def Mat.rows {o i n : Nat} (W : Mat D t o i) (idx : Arr D .u32 [n]) : Arr D t [n, i] :=
  match W with
  | .plain w => Arr.take (s := [i]) w idx
  | .grouped w => w.rows idx

end

structure Attention (D : Dev) (t : DType) (b : Config) where
  norm : Arr D t [b.dModel]
  q : Mat D t b.qDim b.dModel
  k : Mat D t b.kvDim b.dModel
  v : Mat D t b.kvDim b.dModel
  o : Mat D t b.dModel b.qDim
  /-- OLMoE's norms of queries and keys. -/
  qkNorm : Option (Arr D t [b.qDim] × Arr D t [b.kvDim]) := none
  /-- Qwen3's, which are of one head at a time and the same for all heads. -/
  headNorm : Option (Arr D t [b.headDim] × Arr D t [b.headDim]) := none

structure Layer (D : Dev) (t : DType) (b : Config) where
  attention : Attention D t b
  /-- The second half, on `n` rows, with its norm and with what goes around it. -/
  half : (n : Nat) → Arr D t [n, b.dModel] → Arr D t [n, b.dModel]

/-- A decoder. -/
structure Net (D : Dev) (t : DType) (b : Config) where
  heads : Heads b
  embed : Mat D t b.vocab b.dModel
  layers : Array (Layer D t b)
  norm : Arr D t [b.dModel]
  head : Mat D t b.vocab b.dModel

/-- Keys and values of the tokens so far, a layer after the other, with room for `room` tokens. -/
structure Past (D : Dev) (t : DType) (b : Config) (room : Nat) where
  len : Nat
  kv : Array (Arr D t [b.nKv, room, b.headDim] × Arr D t [b.nKv, room, b.headDim])

section
variable {D : Dev} {t : DType} {b : Config} {room : Nat}

/-- Keys and values of one layer, with room for `room` tokens. -/
abbrev Kv (D : Dev) (t : DType) (b : Config) (room : Nat) := Arr D t [b.nKv, room, b.headDim] × Arr D t [b.nKv, room, b.headDim]

/-- Queries, keys and values of `n` rows. The rows may be of different texts, as each goes through the matrices alone. -/
def project (A : Attention D t b) {n : Nat} (x : Arr D t [n, b.dModel]) : Arr D t [n, b.qDim] × Arr D t [n, b.kvDim] × Arr D t [n, b.kvDim] :=
  let h := x.rmsNorm (s := [n]) A.norm b.eps
  let (q, k) := (A.q.apply h, A.k.apply h)
  let (q, k) := match A.qkNorm with
    | some (qn, kn) => (q.rmsNorm (s := [n]) qn b.eps, k.rmsNorm (s := [n]) kn b.eps)
    | none => (q, k)
  let (q, k) := match A.headNorm with
    | some (qn, kn) =>
      let each := fun (heads : Nat) (x : Arr D t [n, heads * b.headDim]) (by_ : Arr D t [b.headDim]) =>
        (((x.reshape [n, heads, b.headDim]).rmsNorm (s := [n, heads]) by_ b.eps).reshape [n, heads * b.headDim] : Arr D t [n, heads * b.headDim])
      (each b.nHeads q qn, each b.nKv k kn)
    | none => (q, k)
  (q, k, A.v.apply h)

/-- What `n` rows of one text, the first at position `pos`, take from it. -/
def look (F : Heads b) (pos n : Nat) (hn : pos + n ≤ room) (q : Arr D t [n, b.qDim]) (k v : Arr D t [n, b.kvDim])
    (kv : Kv D t b room) : Arr D t [n, b.qDim] × Kv D t b room :=
  -- Heads first: `[1, heads, n, headDim]`.
  let split := fun (heads : Nat) (x : Arr D t [n, heads * b.headDim]) =>
    ((x.reshape [n, heads, b.headDim]).swap.reshape [1, heads, n, b.headDim] : Arr D t [1, heads, n, b.headDim])
  let (q, k) := (split b.nHeads q, split b.nKv k)
  let q := q.rope b.ropeTheta pos
  let k := k.rope b.ropeTheta pos
  let K := kv.1.update₂ (k.reshape [b.nKv, n, b.headDim]) pos hn
  let V := kv.2.update₂ ((split b.nKv v).reshape [b.nKv, n, b.headDim]) pos hn
  let seen := fun (X : Arr D t [b.nKv, room, b.headDim]) =>
    ((X.slice₂ 0 (pos + n) (by omega)).reshape [1, b.nKv, pos + n, b.headDim] : Arr D t [1, b.nKv, pos + n, b.headDim])
  let a := (q.reshape [1, b.nKv * (b.nHeads / b.nKv), n, b.headDim] (by rw [F.heads])).attention (seen K) (seen V)
    (1 / b.headDim.toFloat.sqrt) (causal := n != 1)
  (((a.reshape [b.nHeads, n, b.headDim] (by rw [F.heads]; same_numel)).swap.reshape [n, b.qDim] (by simp [Config.qDim])), K, V)

/-- The attention half on `n` rows, the first at position `pos`. -/
def attend (F : Heads b) (A : Attention D t b) (pos n : Nat) (hn : pos + n ≤ room) (x : Arr D t [n, b.dModel])
    (kv : Kv D t b room) : Arr D t [n, b.dModel] × Kv D t b room :=
  let (q, k, v) := project A x
  let (a, kv) := look F pos n hn q k v kv
  (x + A.o.apply a, kv)

/-! ## The model -/

def Past.empty (b : Config) (room : Nat) : Past D t b room :=
  { len := 0, kv := (Array.range b.nLayers).map fun _ => (.full 0 _, .full 0 _) }

/-- The next `n` tokens of a text: their rows after the last layer, and the past with them. Every id has to be
below `vocab`. Nothing is computed yet. -/
def Net.forward (M : Net D t b) (p : Past D t b room) {n : Nat} (ids : Arr D .u32 [n]) (hn : p.len + n ≤ room) :
    Arr D t [n, b.dModel] × Past D t b room := Id.run do
  let mut x := M.embed.rows ids
  let mut out := Array.emptyWithCapacity p.kv.size
  for (L, A) in M.layers.zip p.kv do
    let (y, A) := attend M.heads L.attention p.len n hn x A
    x := L.half n y
    out := out.push A
  return (x, { len := p.len + n, kv := out })

/-! ## Several texts in one pass -/

/-- One text's share of a pass: its next `n` tokens. -/
structure Part (D : Dev) (t : DType) (b : Config) where
  room : Nat
  past : Past D t b room
  n    : Nat
  ids  : Arr D .u32 [n]
  fits : past.len + n ≤ room

/-- How many rows the pass has. -/
def rows (ps : List (Part D t b)) : Nat := (ps.map (·.n)).sum

/-- A layer's keys and values, of each text its own. -/
def Kvs (D : Dev) (t : DType) (b : Config) : List (Part D t b) → Type
  | [] => Unit
  | p :: ps => Kv D t b p.room × Kvs D t b ps

/-- All their tokens, one text after the other. -/
def joined : (ps : List (Part D t b)) → Arr D .u32 [rows ps]
  | [] => .ofNats #[] _
  | [p] => p.ids.reshape _ (by simp [rows])
  | p :: q :: ps => p.ids.concat (joined (q :: ps))

/-- Each text looks at itself only. -/
def lookEach (F : Heads b) (layer : Nat) : (ps : List (Part D t b)) → (q : Arr D t [rows ps, b.qDim]) → (k v : Arr D t [rows ps, b.kvDim]) →
    Arr D t [rows ps, b.qDim] × Kvs D t b ps
  | [], q, _, _ => (q, ())
  | p :: ps, q, k, v =>
    let part := fun {d : Nat} (x : Arr D t [rows (p :: ps), d]) => (x.slice 0 p.n (by simp [rows]) : Arr D t [p.n, d])
    let (a, kv) := look F p.past.len p.n p.fits (part q) (part k) (part v) (p.past.kv[layer]?.getD (.full 0 _, .full 0 _))
    match ps with
    | [] => (a.reshape _ (by simp [rows]), kv, ())
    | p' :: ps' =>
      let rest := fun {d : Nat} (x : Arr D t [rows (p :: p' :: ps'), d]) => (x.slice p.n (rows (p' :: ps')) (by simp [rows]) : Arr D t [rows (p' :: ps'), d])
      let (as, kvs) := lookEach F layer (p' :: ps') (rest q) (rest k) (rest v)
      (a.concat as, kv, kvs)

/-- Each text with its past after the pass, and the last of its rows. -/
def parted : (ps : List (Part D t b)) → Arr D t [rows ps, b.dModel] → Array (Kvs D t b ps) → List ((room : Nat) × Past D t b room × Arr D t [1, b.dModel])
  | [], _, _ => []
  | p :: ps, x, kvs =>
    let last := if h : p.n - 1 + 1 ≤ rows (p :: ps) then x.slice (p.n - 1) 1 h else .full 0 _
    ⟨p.room, { len := p.past.len + p.n, kv := kvs.map (·.1) }, last⟩ ::
      parted ps (x.slice p.n (rows ps) (by simp [rows])) (kvs.map (·.2))

/-- **One pass over the next tokens of several texts**, of each as many as it likes. The matrices are read from memory once for all of
them, and that is most of the time it takes. No text is filled up to the length of another, and none sees another. -/
def Net.together (M : Net D t b) (ps : List (Part D t b)) : List ((room : Nat) × Past D t b room × Arr D t [1, b.dModel]) := Id.run do
  let mut x := M.embed.rows (joined ps)
  let mut out := Array.emptyWithCapacity M.layers.size
  for L in M.layers do
    let (q, k, v) := project L.attention x
    let (a, kvs) := lookEach M.heads out.size ps q k v
    x := L.half _ (x + L.attention.o.apply a)
    out := out.push kvs
  return parted ps x out

/-- The logits after `n` rows. -/
def Net.logits (M : Net D t b) {n : Nat} (x : Arr D t [n, b.dModel]) : Arr D t [n, b.vocab] :=
  M.head.apply (x.rmsNorm (s := [n]) M.norm b.eps)

/-- `forward` for ids that were not checked. -/
def Net.feed (M : Net D t b) (p : Past D t b room) (ids : Array Nat) :
    IO (Arr D t [ids.size, b.dModel] × Past D t b room) := do
  if let some i := ids.find? (· ≥ b.vocab) then bad s!"there is no token {i}"
  if h : p.len + ids.size ≤ room then return M.forward p (.ofNats ids _) h
  else bad s!"the text has {p.len + ids.size} tokens, and there is room for {room}"

/-- Feed a prompt in pieces: the logits after its last token. -/
def Net.prefill (M : Net D t b) (room : Nat) (pieces : List (Array Nat)) : IO (Arr D t [1, b.vocab] × Past D t b room) := do
  let mut p : Past D t b room := .empty b room
  let mut l : Arr D t [1, b.vocab] := .full 0 _
  for ids in pieces do
    let (x, p') ← M.feed p ids
    p := p'
    if h : ids.size - 1 + 1 ≤ ids.size then l := M.logits (x.slice (ids.size - 1) 1 h)
    -- What each piece needs besides the past can go before the next.
    Raw.eval (p.kv.flatMap fun (K, V) => #[K.raw, V.raw]) false
  return (l, p)

/-- Write `count` tokens, the likeliest each time; `l` are the logits so far. With `ahead`, the next token's graph is built
and sent while this one is being computed, since it needs only the place where the token will be. `seen` gets each token
as soon as it is known. The text ends before a token for which `stop` holds. -/
def Net.write (M : Net D t b) (count : Nat) (l : Arr D t [1, b.vocab]) (p : Past D t b room) (ahead := true)
    (seen : Nat → IO Unit := fun _ => pure ()) (stop : Nat → Bool := fun _ => false) : IO (Array Nat) := do
  let mut p := p
  let mut token := Arr.argmax (s := [1]) l
  let mut out := #[]
  evalLater #[token.raw]
  for i in [0:count] do
    if !ahead then token.eval
    let now := token
    if i + 1 < count then
      if h : p.len + 1 ≤ room then
        let (x, p') := M.forward p token h
        p := p'
        token := Arr.argmax (s := [1]) (M.logits x)
        evalLater #[token.raw]
      else bad s!"there is room for only {room} tokens"
    for id in ← now.nats do
      if stop id then return out
      out := out.push id
      seen id
  return out

/-- Continue a prompt, fed in pieces, by `count` tokens. -/
def Net.generate (M : Net D t b) (pieces : List (Array Nat)) (count : Nat) (stop : Nat → Bool := fun _ => false) : IO (Array Nat) := do
  let room := (pieces.map (·.size)).sum + count
  let (l, p) ← M.prefill room pieces
  M.write count l p (stop := stop)

end

end LMProofMlx
