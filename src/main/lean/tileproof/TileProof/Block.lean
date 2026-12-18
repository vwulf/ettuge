import TileProof.Interp
import TileProof.Kernels
import ProofFormer.Tensor

/-!
# A ProofFormer block as five kernel launches

`Backend.BlockT.run` (ProofFormer's tensor block) as a program of launches over
named matrices:

1. `qs = x Wqᵀ`, `ks = x Wkᵀ`, `vs = x Wvᵀ` (three `linear`s);
2. `ys = x + softmax(qs ksᵀ / scale) vs` (fused `attention` with the residual);
3. `hid = relu(ys W₁ᵀ + b₁)` (`linear` with bias and relu);
4. `out = ys + (hid W₂ᵀ + b₂)` (`linear` with bias and the residual).

`TileProof.Check` runs it in the interpreter and compares every stage with
ProofFormer's `Flat` backend; the same launches are written out for Triton.

Core Lean only.
-/

namespace TileProof

open ProofFormer ProofFormer.Backend Kernels

/-- An argument of a launch in a program: a matrix by its name in the program,
or a value. -/
inductive PArg where
  | mat (name : String)
  | size (n : Nat)
  | scalar (x : Float)

structure Launch where
  kernel : Kernel
  grid : Nat × Nat
  args : List PArg

/-- Run the launches in order over the program's matrices. A launch's matrix
parameters are bound to the program's matrices by position and written back
afterwards. -/
def runProgram (mem : Mem) (ls : List Launch) : Except String Mem :=
  ls.foldlM (init := mem) fun mem l => do
    let args ← l.args.mapM fun
      | .mat n => return Arg.mat (← lookup "matrix" mem n)
      | .size n => pure (Arg.size n)
      | .scalar x => pure (Arg.scalar x)
    let out ← l.kernel.run l.grid args
    let names := l.args.filterMap fun | .mat n => some n | _ => none
    return (names.zip l.kernel.mats).foldl (init := mem) fun mem (g, p) =>
      match out.lookup p.name with
      | some m => mem.set g m
      | none => mem

/-- `linear` as a launch: `out = [res +] relu?(x wᵀ [+ b])`. -/
def linearLaunch (c : LinearCfg) (x w : String) (b res : Option String) (out : String)
    (n o i : Nat) : Launch :=
  { kernel := linear c, grid := c.grid n o
    args := [.mat x, .mat w] ++ (b.map PArg.mat).toList ++ (res.map PArg.mat).toList ++
      [.mat out, .size n, .size o, .size i] }

/-- The block's launches for `n` tokens of width `d`, key width `k`, hidden
width `h`. -/
def blockProgram (d k h n : Nat) (scale : Float) : List Launch :=
  let plain : LinearCfg := {}
  let attn : AttnCfg := { bk := blockFor k, bd := blockFor d, residual := true }
  [linearLaunch plain "x" "wq" none none "qs" n k d,
   linearLaunch plain "x" "wk" none none "ks" n k d,
   linearLaunch plain "x" "wv" none none "vs" n d d,
   { kernel := attention attn, grid := attn.grid n
     args := [.mat "qs", .mat "ks", .mat "vs", .mat "x", .mat "ys",
       .size n, .size n, .size k, .size d, .scalar scale] },
   linearLaunch { bias := true, relu := true } "ys" "w1" (some "b1") none "hid" n h d,
   linearLaunch { bias := true, residual := true } "hid" "w2" (some "b2") (some "ys") "out" n d h]

def matOf (rows cols : Nat) (a : FloatArray) : Except String Mat :=
  match Mat.ofArray? rows cols a with
  | some m => .ok m
  | none => .error s!"{a.size} floats for a {rows}×{cols} matrix"

/-- The program's matrices for a block's weights and an input: weights and `x`
from `Flat` tensors, the intermediates and the output zero. -/
def blockMem {d k h n : Nat} (t : BlockT Flat d k h) (xs : Flat [n, d]) : Except String Mem := do
  return [("x", ← matOf n d xs.data), ("wq", ← matOf k d t.wq.data), ("wk", ← matOf k d t.wk.data),
    ("wv", ← matOf d d t.wv.data), ("w1", ← matOf h d t.w₁.data), ("b1", ← matOf 1 h t.b₁.data),
    ("w2", ← matOf d h t.w₂.data), ("b2", ← matOf 1 d t.b₂.data),
    ("qs", Mat.zeros n k), ("ks", Mat.zeros n k), ("vs", Mat.zeros n d), ("ys", Mat.zeros n d),
    ("hid", Mat.zeros n h), ("out", Mat.zeros n d)]

/-- The reference for each stage, from ProofFormer's `Flat` backend:
`qs`, `ys = x + attention` and the block's output. -/
def blockReference {d k h n : Nat} (t : BlockT Flat d k h) (scale : Float) (xs : Flat [n, d]) :
    List (String × FloatArray) :=
  let qs := linear t.wq xs
  let ks := linear t.wk xs
  let vs := linear t.wv xs
  let ys := Backend.add xs (mix (softmaxRows scale (scores qs ks)) vs)
  [("qs", qs.data), ("ys", ys.data), ("out", (t.run scale xs).data)]

end TileProof
