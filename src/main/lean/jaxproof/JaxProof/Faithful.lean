import JaxProof.Hlo

/-!
# The traced block means the proved block

Each `Backend` operation of the StableHLO backend is a small program. Its
meaning, `Hlo.eval`, is the `Dense` operation, which is ProofFormer's generic
code on `Vec`; so the program `BlockT.run` builds on this backend means exactly
what `BlockT.run` computes on `Dense`, and by `BlockT.run_dense` that is
`Block.run`, the applicative block the ProofFormer theorems are about. All for
any scalar type with the operations, by rewriting: no `Float` reasoning.

What is not covered: that XLA computes `eval` (it may sum in another order, and
`Float` is not associative), and that the printer prints each constructor as
its StableHLO operation. Both are what `jaxproof-check` and
`scripts/xla-check.py` test.

Core Lean only.
-/

namespace JaxProof

open ProofFormer ProofFormer.Backend

namespace Hlo
variable {α : Type} [Add α] [Mul α] [Zero α] [Div α] [Max α] [Exp α] [GradOps α]

/-! ## Helper facts about `Vec` -/

omit [Mul α] [Div α] [Max α] [Exp α] [GradOps α] in
private theorem counit_eq {n : Nat} (v : Vec n α) : counit v = Vec.sumFn fun i => v.get i := rfl

omit [Mul α] [Zero α] [Div α] [Max α] [Exp α] [GradOps α] in
/-- Summing then reading entry `j` is reading entry `j` then summing, from any
starting value. -/
private theorem foldl_get {d : Nat} :
    ∀ (n : Nat) (f : Fin n → Vec d α) (init : Vec d α) (j : Fin d),
      (Fin.foldl n (fun acc i => acc + f i) init).get j =
        Fin.foldl n (fun acc i => acc + (f i).get j) (init.get j)
  | 0, _, _, _ => by simp [Fin.foldl_zero]
  | n + 1, f, init, j => by
    rw [Fin.foldl_succ, Fin.foldl_succ]
    rw [foldl_get n (fun i => f i.succ) (init + f 0) j]
    simp

omit [Mul α] [Div α] [Max α] [Exp α] [GradOps α] in
private theorem sumFn_get {n d : Nat} (f : Fin n → Vec d α) (j : Fin d) :
    (Vec.sumFn f).get j = Vec.sumFn fun l => (f l).get j := by
  simp only [Vec.sumFn]
  rw [foldl_get]
  simp

/-! ## Each operation means the `Dense` one -/

theorem eval_linear {o i n : Nat} (w : Hlo α [o, i]) (x : Hlo α [n, i]) :
    eval (Backend.linear (T := Hlo α) w x) = Backend.linear (T := Dense α) (eval w) (eval x) := by
  apply Vec.ext; intro r; apply Vec.ext; intro c
  simp [Backend.linear, eval, mulMV, dot, counit_eq]

theorem eval_scores {n m k : Nat} (q : Hlo α [n, k]) (kk : Hlo α [m, k]) :
    eval (Backend.scores (T := Hlo α) q kk) = Backend.scores (T := Dense α) (eval q) (eval kk) := by
  apply Vec.ext; intro r; apply Vec.ext; intro c
  simp [Backend.scores, eval, mulMMT, dot, counit_eq]

theorem eval_mix {n m d : Nat} (a : Hlo α [n, m]) (v : Hlo α [m, d]) :
    eval (Backend.mix (T := Hlo α) a v) = Backend.mix (T := Dense α) (eval a) (eval v) := by
  apply Vec.ext; intro r; apply Vec.ext; intro c
  simp [Backend.mix, eval, mulMM, counit_eq, sumFn_get, smul]

theorem eval_softmaxRows {n m : Nat} (scale : α) (a : Hlo α [n, m]) :
    eval (Backend.softmaxRows (T := Hlo α) scale a) = Backend.softmaxRows (T := Dense α) scale (eval a) := by
  apply Vec.ext; intro r; apply Vec.ext; intro c
  simp [Backend.softmaxRows, softmaxRowsHlo, eval, DenseOps.map2, DenseOps.map, DenseOps.splat,
    softmax, counit_eq]

omit [Mul α] [Zero α] [Div α] [Max α] [Exp α] [GradOps α] in
private theorem map2_add : ∀ (s : List Nat) (x y : Dense α s),
    DenseOps.map2 (· + ·) s x y = Dense.add s x y
  | [], _, _ => rfl
  | _ :: s, x, y => by
    apply Vec.ext; intro i
    simp [DenseOps.map2, Dense.add, map2_add s]

theorem eval_add {s : List Nat} (a b : Hlo α s) :
    eval (Backend.add (T := Hlo α) a b) = Backend.add (T := Dense α) (eval a) (eval b) :=
  map2_add s (eval a) (eval b)

theorem eval_addBias {n o : Nat} (x : Hlo α [n, o]) (b : Hlo α [o]) :
    eval (Backend.addBias (T := Hlo α) x b) = Backend.addBias (T := Dense α) (eval x) (eval b) := by
  apply Vec.ext; intro r; apply Vec.ext; intro c
  simp [Backend.addBias, eval, DenseOps.map2]

omit [Add α] [Mul α] [Div α] [Exp α] [GradOps α] in
private theorem map2_relu : ∀ (s : List Nat) (x : Dense α s),
    DenseOps.map2 Max.max s x (DenseOps.splat 0 s) = Dense.relu s x
  | [], _ => rfl
  | _ :: s, x => by
    apply Vec.ext; intro i
    simp [DenseOps.map2, DenseOps.splat, Dense.relu, map2_relu s]

theorem eval_relu {s : List Nat} (a : Hlo α s) :
    eval (Backend.relu (T := Hlo α) a) = Backend.relu (T := Dense α) (eval a) :=
  map2_relu s (eval a)

/-! ## The block -/

/-- A block's weights, each through `eval`. -/
def evalBlock {d k h : Nat} (blk : BlockT (Hlo α) d k h) : BlockT (Dense α) d k h where
  wq := eval blk.wq
  wk := eval blk.wk
  wv := eval blk.wv
  w₁ := eval blk.w₁
  b₁ := eval blk.b₁
  w₂ := eval blk.w₂
  b₂ := eval blk.b₂

/-- The program `BlockT.run` builds means `BlockT.run` on `Dense`. -/
theorem eval_run {d k h n : Nat} (blk : BlockT (Hlo α) d k h) (scale : α) (xs : Hlo α [n, d]) :
    eval (blk.run scale xs) = (evalBlock blk).run scale (eval xs) := by
  simp only [BlockT.run, BlockT.mlp, evalBlock, eval_linear, eval_scores, eval_mix,
    eval_softmaxRows, eval_add, eval_addBias, eval_relu]

/-- **The traced block is the proved block.** Load a ProofFormer block and its
input as literals, trace `BlockT.run` to a StableHLO program, and that program
means `Block.run` with softmax and ReLU, for any scalar type. -/
theorem eval_run_block {d k h n : Nat} (blk : Block (Vec d) (Vec k) (Vec h) α) (scale : α)
    (xs : Vec n (Vec d α)) :
    eval ((BlockT.ofBlock (T := Hlo α) blk).run scale (ofDense (T := Hlo α) (s := [n, d]) xs)) =
      blk.run (softmax scale) ProofFormer.relu xs := by
  rw [eval_run]
  exact BlockT.run_dense blk scale xs

end Hlo

end JaxProof
