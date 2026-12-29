import LMProofKv.Decode
import LMProof.Safetensors

/-!
# An index of rounded keys

The second index. For each block it keeps every key row, at 4 bits a number, so that a
picker can look for the block with the best *row*, where a box only says how far the
rows spread. `Policy.rounded` turns it on and `Choice.topRow n` picks from it.

A block's bytes are, for each row and in it for each key head, the step `d` (a 32-bit
float, an eighth of the largest entry's size) and then `hd` codes of 4 bits. Code `c`
stands for `(c - 7.5) · d`, so no entry is off by more than `d / 2`, up to the rounding
of `d` itself. The low halves of the bytes have the first half of the codes and the high
halves the rest, which lets the C code take 16 at a time.

The query is rounded to 16 bits. A row's score is then a sum of whole numbers times `d`,
so that the order in which it is added up does not matter.

Rounding can put the wrong block first, so `topRow` promises nothing about which rows it
finds; `lmproof-kv-recall` measures that. What is proved is what holds for every
`Choice`, and that every stored block has its rounded keys in the index
(`LMProofKv.Net.prefill_index`). Core Lean only.
-/

namespace LMProofKv.Rounded4

/-- Bytes with the codes of one key head's row. -/
def half (hd : Nat) : Nat := (hd + 1) / 2

/-- Bytes for one key head's row. -/
def stride (hd : Nat) : Nat := 4 + half hd

/-- The code of `x` with step `d`. A code is 0 to 15; what is not a number counts as 0. -/
def code (d x : Float) : UInt8 :=
  let u := x.abs / d
  let u : UInt8 := if 7 ≤ u then 7 else if 0 < u then u.toUInt8 else 0
  if x < 0 then 7 - u else 8 + u

/-- `rows` key rows of `nkv` heads, rounded. -/
def encodeSpec (nkv hd rows : Nat) (K : FloatArray) : ByteArray := Id.run do
  let mut out := ByteArray.empty
  for r in [0:rows * nkv] do
    let entry (l : Nat) := if l < hd then ProofFormer.Buffer.at! K (r * hd + l) else 0
    let top := (List.range hd).foldl (fun m l => if m < (entry l).abs then (entry l).abs else m) 0
    let d := top / 8
    out := LMProof.Safetensors.pushLE out d.toFloat32.toBits.toUInt64 4
    for j in [0:half hd] do
      out := out.push (code d (entry j) ||| (code d (entry (half hd + j)) <<< 4))
  return out

@[extern "lmproof_kv_round_keys"]
def encode (nkv hd rows : @& Nat) (K : @& FloatArray) : ByteArray := encodeSpec nkv hd rows K

/-- The step of the row that starts at byte `o`. -/
def stepAt (bs : ByteArray) (o : Nat) : Float32 :=
  .ofBits ((List.range 4).foldl (fun a i => a ||| ((bs.get! (o + i)).toUInt32 <<< (8 * i).toUInt32)) 0)

/-- Code `l` of the row that starts at byte `o`. -/
def codeAt (hd : Nat) (bs : ByteArray) (o l : Nat) : Nat :=
  if l < half hd then (bs.get! (o + 4 + l)).toNat % 16 else (bs.get! (o + 4 + (l - half hd))).toNat / 16

/-- Each query head on a scale of its own, as 16-bit whole numbers. -/
def query (nh hd : Nat) (q : FloatArray) : ByteArray :=
  (List.range nh).foldl (init := .empty) fun out h =>
    let top := (List.range hd).foldl (fun m l => max m (ProofFormer.Buffer.at! q (h * hd + l) : Float).abs) 0
    let scale := if top == 0 then 0 else 32767 / top
    (List.range hd).foldl (init := out) fun out l =>
      let x := (ProofFormer.Buffer.at! q (h * hd + l) * scale : Float).round.toInt16.toUInt16
      (out.push x.toUInt8).push (x >>> 8).toUInt8

def queryAt (q : ByteArray) (i : Nat) : Int :=
  ((q.get! (2 * i)).toUInt16 ||| ((q.get! (2 * i + 1)).toUInt16 <<< 8)).toInt16.toInt

/-- For each query head, the score of a block's best row, on that head's scale. A block
that is not in the index ranks below all others. -/
def bestSpec (nh nkv hd rows : Nat) (q block : ByteArray) : FloatArray :=
  ProofFormer.Buffer.ofFn (A := FloatArray) nh fun h =>
    if q.size < 2 * nh * hd || block.size < rows * nkv * stride hd || nkv == 0 || nh % nkv != 0 then -1.0e300 else
    (List.range rows).foldl (init := -1.0e300) fun m r =>
      let o := (r * nkv + h / (nh / nkv)) * stride hd
      let s : Int := (List.range hd).foldl (fun a l => a + queryAt q (h * hd + l) * (2 * (codeAt hd block o l : Int) - 15)) 0
      let s := Float.ofInt s * (stepAt block o).toFloat
      if m < s then s else m

@[extern "lmproof_kv_best_rows"]
def best (nh nkv hd rows : @& Nat) (q block : @& ByteArray) : FloatArray := bestSpec nh nkv hd rows q block

end LMProofKv.Rounded4

namespace LMProofKv

/-- The same policy, with the rounded keys of every block in the index: `nkv` key heads,
`hd` wide. -/
def Policy.roundedAs (p : Policy) (nkv hd : Nat) : Policy :=
  { p with extra := fun b => Rounded4.encode nkv hd b.rows b.keys }

/-- `roundedAs` for the plain decoder. -/
def Policy.rounded (p : Policy) (c : LMProof.Model.Config) : Policy := p.roundedAs c.nKv c.headDim

/-- For each head, the `n` blocks whose best row scores highest by the rounded keys.
Needs `Policy.rounded`. -/
def Choice.topRow (n : Nat) : Choice FloatArray := fun y ix =>
  let q := Rounded4.query y.nh y.hd y.q
  let best := ix.map fun e => Rounded4.best y.nh y.nkv y.hd e.rows q e.extra
  (List.range y.nh).foldl (init := Array.replicate ix.size false) fun out h =>
    (largest n ix.size fun i _ => best[i]![h]!).foldl (fun out p => out.set! p.1 true) out

end LMProofKv
