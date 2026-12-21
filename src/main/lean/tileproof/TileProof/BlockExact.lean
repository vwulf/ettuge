import TileProof.Block
import TileProof.AttentionHlo
import JaxProof.Faithful

/-!
# The block's six launches are jaxproof's program, and ProofFormer's block

`blockProgram` (`TileProof.Block`) runs ProofFormer's tensor block as six
launches over named matrices: three `linear`s, `attentionRes`,
`linearBiasRelu`, `linearBiasRes`, each reading the matrices the earlier ones
wrote. `block_eq_hlo` follows the program's own `runProgram` (argument
resolution by name, sizes read off shapes, outputs written back) through all
six launches and proves, over any `ExactSoftmax` scalars, that the matrix it
leaves under `out` is `Hlo.eval` of jaxproof's trace of `BlockT.run`.
`block_eq_spec` composes that with jaxproof's `eval_run_block`: the output is
ProofFormer's `Block.run` with softmax and ReLU, the applicative block the
ProofFormer theorems are about.

The hypotheses are the attention kernel's (one block spans the head widths,
at least one token, ordinary inputs and scale) and the matrices' shapes. With
`blockProgram`'s own block sizes (`blockFor`), the head-width condition always
holds (`blockProgram_eq_spec`).

Core Lean only.
-/

namespace TileProof.BlockExact

open TileProof TileProof.KernelsExact
open ProofFormer JaxProof TileProof.AgainstHlo TileProof.AgainstHlo.HloOps TileProof.AttentionHlo
  TileProof.SoftmaxExact TileProof.AttentionExact ExactSoftmax

variable {α : Type} [Scalar α]

/-! ## Following `runProgram`: lookups and one step per kernel -/

omit [Scalar α] in
theorem lookup_set_ne (m : MemOf α) {k j : String} (v : MatOf α) (h : j ≠ k) :
    (m.set k v).lookup j = m.lookup j := by
  induction m with
  | nil => rfl
  | cons p m ih =>
    obtain ⟨a, b⟩ := p
    simp only [MemOf.set, List.map_cons, beq_iff_eq] at ih ⊢
    by_cases hak : a = k
    · subst hak
      have : (j == a) = false := by simpa using h
      simp [List.lookup, this, ih]
    · simp only [hak, ↓reduceIte]; simp only [List.lookup]
      cases j == a <;> simp [ih]

omit [Scalar α] in
theorem lookup_set_self (m : MemOf α) {k : String} {w : MatOf α} (v : MatOf α) (h : m.lookup k = some w) :
    (m.set k v).lookup k = some v := by
  induction m with
  | nil => simp [List.lookup] at h
  | cons p m ih =>
    obtain ⟨a, b⟩ := p
    simp only [MemOf.set, List.map_cons, beq_iff_eq] at ih ⊢
    by_cases hak : a = k
    · subst hak; simp [List.lookup]
    · have : (k == a) = false := beq_eq_false_iff_ne.mpr (Ne.symm hak)
      simp only [List.lookup, this] at h
      simp only [hak, ↓reduceIte]; simp only [List.lookup, this]; exact ih h

omit [Scalar α] in
theorem resolve_linear {BM BN BK N I O : Nat} (mem : MemOf α) (xn wn on : String) {x w o : MatOf α}
    (hx : mem.lookup xn = some x) (hw : mem.lookup wn = some w) (ho : mem.lookup on = some o)
    (hxs : x.rows = N ∧ x.cols = I) (hws : w.rows = O ∧ w.cols = I) (hos : o.rows = N ∧ o.cols = O) :
    ∃ g, ({ kernel := Kernels.linear BM BN BK, mats := [("x", xn), ("w", wn), ("out", on)] } : LaunchOf α).resolve mem
      = .ok ([.mat xn, .mat wn, .mat on, .size N, .size I, .size O], g) := by
  simp [LaunchOf.resolve, Kernels.linear, lookup, hx, hw, ho, bindSize, hxs, hws, hos, Kernel.gridFor, IExpr.eval, List.lookup]

/-- One `linear` launch, given its kernel's run. -/
theorem step_linear {BM BN BK N I O : Nat} (mem : MemOf α) (xn wn on : String) {x w o out : MatOf α}
    (ls : List (LaunchOf α))
    (hx : mem.lookup xn = some x) (hw : mem.lookup wn = some w) (ho : mem.lookup on = some o)
    (hxs : x.rows = N ∧ x.cols = I) (hws : w.rows = O ∧ w.cols = I) (hos : o.rows = N ∧ o.cols = O)
    (hrun : (Kernels.linear BM BN BK).run [.mat x, .mat w, .mat o, .size N, .size I, .size O] =
      .ok [("x", x), ("w", w), ("out", out)]) :
    runProgram mem ({ kernel := Kernels.linear BM BN BK, mats := [("x", xn), ("w", wn), ("out", on)] } :: ls) =
      runProgram (((mem.set xn x).set wn w).set on out) ls := by
  obtain ⟨g, hg⟩ := resolve_linear (BM := BM) (BN := BN) (BK := BK) mem xn wn on hx hw ho hxs hws hos
  simp only [runProgram, List.foldlM_cons]
  rw [hg]
  simp [lookup, hx, hw, ho, hrun, List.lookup]

omit [Scalar α] in
theorem resolve_attention {BM BN BK BD N K M D : Nat} (mem : MemOf α) (qn kn vn rn on : String) (scale : α)
    {q k v r o : MatOf α}
    (hq : mem.lookup qn = some q) (hk : mem.lookup kn = some k) (hv : mem.lookup vn = some v)
    (hr : mem.lookup rn = some r) (ho : mem.lookup on = some o)
    (hqs : q.rows = N ∧ q.cols = K) (hks : k.rows = M ∧ k.cols = K) (hvs : v.rows = M ∧ v.cols = D)
    (hrs : r.rows = N ∧ r.cols = D) (hos : o.rows = N ∧ o.cols = D) :
    ∃ g, ({ kernel := Kernels.attentionRes BM BN BK BD, mats := [("q", qn), ("k", kn), ("v", vn), ("res", rn), ("out", on)], scalars := [("scale", scale)] } : LaunchOf α).resolve mem
      = .ok ([.mat qn, .mat kn, .mat vn, .mat rn, .mat on, .size N, .size K, .size M, .size D, .scalar scale], g) := by
  simp [LaunchOf.resolve, Kernels.attentionRes, lookup, hq, hk, hv, hr, ho, bindSize, hqs, hks, hvs, hrs, hos,
    Kernel.gridFor, IExpr.eval, List.lookup]

/-- The `attentionRes` launch. -/
theorem step_attention {BM BN BK BD N K M D : Nat} (mem : MemOf α) (qn kn vn rn on : String) (scale : α)
    {q k v r o out : MatOf α} (ls : List (LaunchOf α))
    (hq : mem.lookup qn = some q) (hk : mem.lookup kn = some k) (hv : mem.lookup vn = some v)
    (hr : mem.lookup rn = some r) (ho : mem.lookup on = some o)
    (hqs : q.rows = N ∧ q.cols = K) (hks : k.rows = M ∧ k.cols = K) (hvs : v.rows = M ∧ v.cols = D)
    (hrs : r.rows = N ∧ r.cols = D) (hos : o.rows = N ∧ o.cols = D)
    (hrun : (Kernels.attentionRes BM BN BK BD).run
      [.mat q, .mat k, .mat v, .mat r, .mat o, .size N, .size K, .size M, .size D, .scalar scale] =
      .ok [("q", q), ("k", k), ("v", v), ("res", r), ("out", out)]) :
    runProgram mem ({ kernel := Kernels.attentionRes BM BN BK BD, mats := [("q", qn), ("k", kn), ("v", vn), ("res", rn), ("out", on)], scalars := [("scale", scale)] } :: ls) =
      runProgram (((((mem.set qn q).set kn k).set vn v).set rn r).set on out) ls := by
  obtain ⟨g, hg⟩ := resolve_attention (BM := BM) (BN := BN) (BK := BK) (BD := BD) mem qn kn vn rn on scale
    hq hk hv hr ho hqs hks hvs hrs hos
  simp only [runProgram, List.foldlM_cons]
  rw [hg]
  simp [lookup, hq, hk, hv, hr, ho, hrun, List.lookup]

omit [Scalar α] in
theorem resolve_relu {BM BN BK N I O : Nat} (mem : MemOf α) (xn wn bn on : String) {x w b o : MatOf α}
    (hx : mem.lookup xn = some x) (hw : mem.lookup wn = some w) (hb : mem.lookup bn = some b)
    (ho : mem.lookup on = some o)
    (hxs : x.rows = N ∧ x.cols = I) (hws : w.rows = O ∧ w.cols = I) (hbs : b.rows = 1 ∧ b.cols = O)
    (hos : o.rows = N ∧ o.cols = O) :
    ∃ g, ({ kernel := Kernels.linearBiasRelu BM BN BK, mats := [("x", xn), ("w", wn), ("b", bn), ("out", on)] } : LaunchOf α).resolve mem
      = .ok ([.mat xn, .mat wn, .mat bn, .mat on, .size N, .size I, .size O], g) := by
  simp [LaunchOf.resolve, Kernels.linearBiasRelu, lookup, hx, hw, hb, ho, bindSize, hxs, hws, hbs, hos,
    Kernel.gridFor, IExpr.eval, List.lookup]

/-- The `linearBiasRelu` launch. -/
theorem step_relu {BM BN BK N I O : Nat} (mem : MemOf α) (xn wn bn on : String) {x w b o out : MatOf α}
    (ls : List (LaunchOf α))
    (hx : mem.lookup xn = some x) (hw : mem.lookup wn = some w) (hb : mem.lookup bn = some b)
    (ho : mem.lookup on = some o)
    (hxs : x.rows = N ∧ x.cols = I) (hws : w.rows = O ∧ w.cols = I) (hbs : b.rows = 1 ∧ b.cols = O)
    (hos : o.rows = N ∧ o.cols = O)
    (hrun : (Kernels.linearBiasRelu BM BN BK).run [.mat x, .mat w, .mat b, .mat o, .size N, .size I, .size O] =
      .ok [("x", x), ("w", w), ("b", b), ("out", out)]) :
    runProgram mem ({ kernel := Kernels.linearBiasRelu BM BN BK, mats := [("x", xn), ("w", wn), ("b", bn), ("out", on)] } :: ls) =
      runProgram ((((mem.set xn x).set wn w).set bn b).set on out) ls := by
  obtain ⟨g, hg⟩ := resolve_relu (BM := BM) (BN := BN) (BK := BK) mem xn wn bn on hx hw hb ho hxs hws hbs hos
  simp only [runProgram, List.foldlM_cons]
  rw [hg]
  simp [lookup, hx, hw, hb, ho, hrun, List.lookup]

omit [Scalar α] in
theorem resolve_res {BM BN BK N I O : Nat} (mem : MemOf α) (xn wn bn rn on : String) {x w b r o : MatOf α}
    (hx : mem.lookup xn = some x) (hw : mem.lookup wn = some w) (hb : mem.lookup bn = some b)
    (hr : mem.lookup rn = some r) (ho : mem.lookup on = some o)
    (hxs : x.rows = N ∧ x.cols = I) (hws : w.rows = O ∧ w.cols = I) (hbs : b.rows = 1 ∧ b.cols = O)
    (hrs : r.rows = N ∧ r.cols = O) (hos : o.rows = N ∧ o.cols = O) :
    ∃ g, ({ kernel := Kernels.linearBiasRes BM BN BK, mats := [("x", xn), ("w", wn), ("b", bn), ("res", rn), ("out", on)] } : LaunchOf α).resolve mem
      = .ok ([.mat xn, .mat wn, .mat bn, .mat rn, .mat on, .size N, .size I, .size O], g) := by
  simp [LaunchOf.resolve, Kernels.linearBiasRes, lookup, hx, hw, hb, hr, ho, bindSize, hxs, hws, hbs, hrs, hos,
    Kernel.gridFor, IExpr.eval, List.lookup]

/-- The `linearBiasRes` launch. -/
theorem step_res {BM BN BK N I O : Nat} (mem : MemOf α) (xn wn bn rn on : String) {x w b r o out : MatOf α}
    (ls : List (LaunchOf α))
    (hx : mem.lookup xn = some x) (hw : mem.lookup wn = some w) (hb : mem.lookup bn = some b)
    (hr : mem.lookup rn = some r) (ho : mem.lookup on = some o)
    (hxs : x.rows = N ∧ x.cols = I) (hws : w.rows = O ∧ w.cols = I) (hbs : b.rows = 1 ∧ b.cols = O)
    (hrs : r.rows = N ∧ r.cols = O) (hos : o.rows = N ∧ o.cols = O)
    (hrun : (Kernels.linearBiasRes BM BN BK).run
      [.mat x, .mat w, .mat b, .mat r, .mat o, .size N, .size I, .size O] =
      .ok [("x", x), ("w", w), ("b", b), ("res", r), ("out", out)]) :
    runProgram mem ({ kernel := Kernels.linearBiasRes BM BN BK, mats := [("x", xn), ("w", wn), ("b", bn), ("res", rn), ("out", on)] } :: ls) =
      runProgram (((((mem.set xn x).set wn w).set bn b).set rn r).set on out) ls := by
  obtain ⟨g, hg⟩ := resolve_res (BM := BM) (BN := BN) (BK := BK) mem xn wn bn rn on hx hw hb hr ho hxs hws hbs hrs hos
  simp only [runProgram, List.foldlM_cons]
  rw [hg]
  simp [lookup, hx, hw, hb, hr, ho, hrun, List.lookup]

/-- The program's matrices: the inputs, then the six it writes, in `blockMem`'s order. -/
def blockMemOf (x wq wk wv w1 b1 w2 b2 qs ks vs ys hid out : MatOf α) : MemOf α :=
  [("x", x), ("wq", wq), ("wk", wk), ("wv", wv), ("w1", w1), ("b1", b1), ("w2", w2), ("b2", b2),
   ("qs", qs), ("ks", ks), ("vs", vs), ("ys", ys), ("hid", hid), ("out", out)]

/-- The block's weights as jaxproof literals. -/
def blockHlo [ExactSoftmax α] {d k h : Nat} (wq wk wv w1 b1 w2 b2 : MatOf α) : Backend.BlockT (Hlo α) d k h where
  wq := .lit (MatOf.dense wq k d)
  wk := .lit (MatOf.dense wk k d)
  wv := .lit (MatOf.dense wv d d)
  w₁ := .lit (MatOf.dense w1 h d)
  b₁ := .lit (MatOf.row b1 h)
  w₂ := .lit (MatOf.dense w2 d h)
  b₂ := .lit (MatOf.row b2 d)

/-- A `linear` output of ordinary inputs is ordinary. -/
theorem fin_linear [ExactSoftmax α] {N I O : Nat} {x w out : MatOf α}
    (hr : ∀ r c, r < N → c < O → out.read r c = linearSpec x w I r c) (hR : out.rows = N) (hC : out.cols = O)
    (hx : ∀ r l, fin (x.read r l)) (hw : ∀ r l, fin (w.read r l)) (r c : Nat) : fin (out.read r c) := by
  by_cases h : r < N ∧ c < O
  · rw [hr r c h.1 h.2]
    exact fin_sumTo _ _ fun l _ => fin_mul (hx _ _) (hw _ _)
  · rw [MatOf.read_of_not_lt _ (by rw [hR, hC]; exact h)]; exact fin_zero

/-! ## The whole block -/

/-- **The six launches compute jaxproof's `BlockT.run`.** -/
theorem block_eq_hlo [ExactSoftmax α] {BK BD n d k h : Nat} (hBK : k ≤ BK) (hBD : d ≤ BD) (hd : 0 < d) (hn : 0 < n)
    (x wq wk wv w1 b1 w2 b2 qs0 ks0 vs0 ys0 hid0 out0 : MatOf α) (scale : α)
    (hx : x.rows = n ∧ x.cols = d) (hwq : wq.rows = k ∧ wq.cols = d) (hwk : wk.rows = k ∧ wk.cols = d)
    (hwv : wv.rows = d ∧ wv.cols = d) (hw1 : w1.rows = h ∧ w1.cols = d) (hb1 : b1.rows = 1 ∧ b1.cols = h)
    (hw2 : w2.rows = d ∧ w2.cols = h) (hb2 : b2.rows = 1 ∧ b2.cols = d)
    (hqs0 : qs0.rows = n ∧ qs0.cols = k) (hks0 : ks0.rows = n ∧ ks0.cols = k) (hvs0 : vs0.rows = n ∧ vs0.cols = d)
    (hys0 : ys0.rows = n ∧ ys0.cols = d) (hhid0 : hid0.rows = n ∧ hid0.cols = h)
    (hout0 : out0.rows = n ∧ out0.cols = d)
    (hxf : ∀ r l, fin (x.read r l)) (hwqf : ∀ r l, fin (wq.read r l)) (hwkf : ∀ r l, fin (wk.read r l))
    (hsf : fin scale) :
    ∃ mem out, runProgram (blockMemOf x wq wk wv w1 b1 w2 b2 qs0 ks0 vs0 ys0 hid0 out0)
        (blockProgramWith BK BD scale) = .ok mem ∧ mem.lookup "out" = some out ∧
      MatOf.dense out n d =
        Hlo.eval (Backend.BlockT.run (blockHlo (d := d) (k := k) (h := h) wq wk wv w1 b1 w2 b2) scale
          (.lit (MatOf.dense x n d))) := by
  have h16 : (0 : Nat) < 16 := by decide
  obtain ⟨qs, hq1, hqr, hqR, hqC⟩ := linear_run (BM := 16) (BN := 16) (BK := 16) h16 h16 h16 x wq qs0 hx hwq hqs0
  obtain ⟨qs', hq2, hqe⟩ := linear_eq_hlo (BM := 16) (BN := 16) (BK := 16) h16 h16 h16 x wq qs0 hx hwq hqs0
  obtain rfl : qs = qs' := by have := hq1.symm.trans hq2; simpa using this
  obtain ⟨ks, hk1, hkr, hkR, hkC⟩ := linear_run (BM := 16) (BN := 16) (BK := 16) h16 h16 h16 x wk ks0 hx hwk hks0
  obtain ⟨ks', hk2, hke⟩ := linear_eq_hlo (BM := 16) (BN := 16) (BK := 16) h16 h16 h16 x wk ks0 hx hwk hks0
  obtain rfl : ks = ks' := by have := hk1.symm.trans hk2; simpa using this
  obtain ⟨vs, hv1, -, hvR, hvC⟩ := linear_run (BM := 16) (BN := 16) (BK := 16) h16 h16 h16 x wv vs0 hx hwv hvs0
  obtain ⟨vs', hv2, hve⟩ := linear_eq_hlo (BM := 16) (BN := 16) (BK := 16) h16 h16 h16 x wv vs0 hx hwv hvs0
  obtain rfl : vs = vs' := by have := hv1.symm.trans hv2; simpa using this
  have hqf := fin_linear hqr hqR hqC hxf hwqf
  have hkf := fin_linear hkr hkR hkC hxf hwkf
  obtain ⟨ys, hy1, -, hyR, hyC⟩ := attentionRes_run (BM := 16) (BN := 16) (BK := BK) h16 h16 hd hBD qs ks vs x ys0 scale
    ⟨hqR, hqC⟩ ⟨hkR, hkC⟩ ⟨hvR, hvC⟩ hx hys0
  obtain ⟨ys', hy2, hye⟩ := attentionRes_eq_hlo (BM := 16) (BN := 16) h16 h16 hBK hd hBD hn qs ks vs x ys0 scale
    ⟨hqR, hqC⟩ ⟨hkR, hkC⟩ ⟨hvR, hvC⟩ hx hys0 hqf hkf hsf
  obtain rfl : ys = ys' := by have := hy1.symm.trans hy2; simpa using this
  obtain ⟨hid, hh1, -, hhR, hhC⟩ := linearBiasRelu_run (BM := 16) (BN := 16) (BK := 16) h16 h16 h16 ys w1 b1 hid0
    ⟨hyR, hyC⟩ hw1 hb1 hhid0
  obtain ⟨hid', hh2, hhe⟩ := linearBiasRelu_eq_hlo (BM := 16) (BN := 16) (BK := 16) h16 h16 h16 ys w1 b1 hid0
    ⟨hyR, hyC⟩ hw1 hb1 hhid0
  obtain rfl : hid = hid' := by have := hh1.symm.trans hh2; simpa using this
  obtain ⟨out, ho1, -, hoR, hoC⟩ := linearBiasRes_run (BM := 16) (BN := 16) (BK := 16) h16 h16 h16 hid w2 b2 ys out0
    ⟨hhR, hhC⟩ hw2 hb2 ⟨hyR, hyC⟩ hout0
  obtain ⟨out', ho2, hoe⟩ := linearBiasRes_eq_hlo (BM := 16) (BN := 16) (BK := 16) h16 h16 h16 hid w2 b2 ys out0
    ⟨hhR, hhC⟩ hw2 hb2 ⟨hyR, hyC⟩ hout0
  obtain rfl : out = out' := by have := ho1.symm.trans ho2; simpa using this
  refine ⟨?mem, out, ?prog, ?look, ?eq⟩
  case prog =>
    unfold blockProgramWith
    rw [step_linear _ "x" "wq" "qs" _ (by rfl) (by rfl) (by rfl) hx hwq hqs0 hq1]
    rw [step_linear _ "x" "wk" "ks" _ (by simp [MemOf.set, blockMemOf]) (by simp [MemOf.set, blockMemOf, List.lookup]) (by simp [MemOf.set, blockMemOf, List.lookup]) hx hwk hks0 hk1]
    rw [step_linear _ "x" "wv" "vs" _ (by simp [MemOf.set, blockMemOf]) (by simp [MemOf.set, blockMemOf, List.lookup]) (by simp [MemOf.set, blockMemOf, List.lookup]) hx hwv hvs0 hv1]
    rw [step_attention _ "qs" "ks" "vs" "x" "ys" scale _ (by simp [MemOf.set, blockMemOf, List.lookup]) (by simp [MemOf.set, blockMemOf, List.lookup])
      (by simp [MemOf.set, blockMemOf, List.lookup]) (by simp [MemOf.set, blockMemOf]) (by simp [MemOf.set, blockMemOf, List.lookup]) ⟨hqR, hqC⟩ ⟨hkR, hkC⟩ ⟨hvR, hvC⟩ hx hys0 hy1]
    rw [step_relu _ "ys" "w1" "b1" "hid" _ (by simp [MemOf.set, blockMemOf, List.lookup]) (by simp [MemOf.set, blockMemOf, List.lookup]) (by simp [MemOf.set, blockMemOf, List.lookup])
      (by simp [MemOf.set, blockMemOf, List.lookup]) ⟨hyR, hyC⟩ hw1 hb1 hhid0 hh1]
    rw [step_res _ "hid" "w2" "b2" "ys" "out" _ (by simp [MemOf.set, blockMemOf, List.lookup]) (by simp [MemOf.set, blockMemOf, List.lookup]) (by simp [MemOf.set, blockMemOf, List.lookup])
      (by simp [MemOf.set, blockMemOf, List.lookup]) (by simp [MemOf.set, blockMemOf, List.lookup]) ⟨hhR, hhC⟩ hw2 hb2 ⟨hyR, hyC⟩ hout0 ho1]
    rfl
  case look => simp [MemOf.set, blockMemOf, List.lookup]
  case eq =>
    rw [hoe, hhe, hye, hqe, hke, hve]; rfl

/-- The block's weights as a ProofFormer `Block`. -/
def blockOf {d k h : Nat} (wq wk wv w1 b1 w2 b2 : MatOf α) : ProofFormer.Block (Vec d) (Vec k) (Vec h) α where
  wq := MatOf.dense wq k d
  wk := MatOf.dense wk k d
  wv := MatOf.dense wv d d
  l₁ := ⟨MatOf.dense w1 h d, MatOf.row b1 h⟩
  l₂ := ⟨MatOf.dense w2 d h, MatOf.row b2 d⟩

/-- **The six launches compute ProofFormer's `Block.run`**, with softmax and
ReLU, over any `ExactSoftmax` scalars. -/
theorem block_eq_spec [ExactSoftmax α] {BK BD n d k h : Nat} (hBK : k ≤ BK) (hBD : d ≤ BD) (hd : 0 < d)
    (hn : 0 < n) (x wq wk wv w1 b1 w2 b2 qs0 ks0 vs0 ys0 hid0 out0 : MatOf α) (scale : α)
    (hx : x.rows = n ∧ x.cols = d) (hwq : wq.rows = k ∧ wq.cols = d) (hwk : wk.rows = k ∧ wk.cols = d)
    (hwv : wv.rows = d ∧ wv.cols = d) (hw1 : w1.rows = h ∧ w1.cols = d) (hb1 : b1.rows = 1 ∧ b1.cols = h)
    (hw2 : w2.rows = d ∧ w2.cols = h) (hb2 : b2.rows = 1 ∧ b2.cols = d)
    (hqs0 : qs0.rows = n ∧ qs0.cols = k) (hks0 : ks0.rows = n ∧ ks0.cols = k) (hvs0 : vs0.rows = n ∧ vs0.cols = d)
    (hys0 : ys0.rows = n ∧ ys0.cols = d) (hhid0 : hid0.rows = n ∧ hid0.cols = h)
    (hout0 : out0.rows = n ∧ out0.cols = d)
    (hxf : ∀ r l, fin (x.read r l)) (hwqf : ∀ r l, fin (wq.read r l)) (hwkf : ∀ r l, fin (wk.read r l))
    (hsf : fin scale) :
    ∃ mem out, runProgram (blockMemOf x wq wk wv w1 b1 w2 b2 qs0 ks0 vs0 ys0 hid0 out0)
        (blockProgramWith BK BD scale) = .ok mem ∧ mem.lookup "out" = some out ∧
      MatOf.dense out n d =
        (blockOf (d := d) (k := k) (h := h) wq wk wv w1 b1 w2 b2).run (softmax scale) ProofFormer.relu
          (MatOf.dense x n d) := by
  obtain ⟨mem, out, h1, h2, h3⟩ := block_eq_hlo hBK hBD hd hn x wq wk wv w1 b1 w2 b2 qs0 ks0 vs0 ys0 hid0 out0
    scale hx hwq hwk hwv hw1 hb1 hw2 hb2 hqs0 hks0 hvs0 hys0 hhid0 hout0 hxf hwqf hwkf hsf
  have hb : blockHlo (d := d) (k := k) (h := h) wq wk wv w1 b1 w2 b2 =
      Backend.BlockT.ofBlock (T := Hlo α) (blockOf wq wk wv w1 b1 w2 b2) := rfl
  rw [hb] at h3
  exact ⟨mem, out, h1, h2, h3.trans (Hlo.eval_run_block (blockOf wq wk wv w1 b1 w2 b2) scale (MatOf.dense x n d))⟩

/-- The same for `blockProgram` itself, whose attention blocks (`blockFor`)
always span the head widths. -/
theorem blockProgram_eq_spec [ExactSoftmax α] {n d k h : Nat} (hd : 0 < d) (hn : 0 < n)
    (x wq wk wv w1 b1 w2 b2 qs0 ks0 vs0 ys0 hid0 out0 : MatOf α) (scale : α)
    (hx : x.rows = n ∧ x.cols = d) (hwq : wq.rows = k ∧ wq.cols = d) (hwk : wk.rows = k ∧ wk.cols = d)
    (hwv : wv.rows = d ∧ wv.cols = d) (hw1 : w1.rows = h ∧ w1.cols = d) (hb1 : b1.rows = 1 ∧ b1.cols = h)
    (hw2 : w2.rows = d ∧ w2.cols = h) (hb2 : b2.rows = 1 ∧ b2.cols = d)
    (hqs0 : qs0.rows = n ∧ qs0.cols = k) (hks0 : ks0.rows = n ∧ ks0.cols = k) (hvs0 : vs0.rows = n ∧ vs0.cols = d)
    (hys0 : ys0.rows = n ∧ ys0.cols = d) (hhid0 : hid0.rows = n ∧ hid0.cols = h)
    (hout0 : out0.rows = n ∧ out0.cols = d)
    (hxf : ∀ r l, fin (x.read r l)) (hwqf : ∀ r l, fin (wq.read r l)) (hwkf : ∀ r l, fin (wk.read r l))
    (hsf : fin scale) :
    ∃ mem out, runProgram (blockMemOf x wq wk wv w1 b1 w2 b2 qs0 ks0 vs0 ys0 hid0 out0)
        (blockProgram d k scale) = .ok mem ∧ mem.lookup "out" = some out ∧
      MatOf.dense out n d =
        (blockOf (d := d) (k := k) (h := h) wq wk wv w1 b1 w2 b2).run (softmax scale) ProofFormer.relu
          (MatOf.dense x n d) :=
  block_eq_spec (Kernels.le_blockFor k) (Kernels.le_blockFor d) hd hn x wq wk wv w1 b1 w2 b2 qs0 ks0 vs0 ys0
    hid0 out0 scale hx hwq hwk hwv hw1 hb1 hw2 hb2 hqs0 hks0 hvs0 hys0 hhid0 hout0 hxf hwqf hwkf hsf

end TileProof.BlockExact

/-! Standard axioms only. -/

/--
info: 'TileProof.BlockExact.blockProgram_eq_spec' depends on axioms: [propext, Classical.choice, Quot.sound]
-/
#guard_msgs in #print axioms TileProof.BlockExact.blockProgram_eq_spec
