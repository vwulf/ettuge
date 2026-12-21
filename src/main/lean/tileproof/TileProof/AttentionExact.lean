import TileProof.KernelsExact

/-!
# The fused attention kernel, run in Lean, is a recurrence

`attentionRes` keeps, per query row, a running maximum `m_i`, a normaliser
`l_i` and an accumulator `acc`, and walks the keys in blocks of `BN`. Here,
over any scalar type, a run of the kernel is shown to succeed and to leave
in every entry of `out` the value of an explicit recurrence (`attentionRes_run`):
`mR`, `lR` and `accR` are lane `i` of the three tiles after `t` blocks, and
`attOut` is `acc / l + res` after the last. The steps are the same as for the
linear kernels (`TileProof.KernelsExact`): a tile predicate carried through
every operation of the loop body (`loop_step`, with lemmas for column and
scalar broadcasts, row folds, `dot` and the column mask), an invariant over
the loop (`loop_inv`), one program (`program`), and the grid
(`runGrid_tiled`).

`TileProof.SoftmaxExact` then shows the recurrence is softmax, and
`TileProof.AttentionHlo` that the result is jaxproof's program.

Core Lean only.
-/

namespace TileProof.AttentionExact

open TileProof TileProof.KernelsExact

variable {α : Type} [Scalar α]

/-! ## More tile lemmas: column and scalar broadcasts, row folds, `dot`, masks -/

/-- Broadcasting an `r × 1` column. -/
theorem _root_.TileProof.Rep.bget_col {t : TileOf α} {r : Nat} {f : Nat → Nat → α} (h : Rep t r 1 f) {i j : Nat}
    (hi : i < r) : t.bget i j = f i 0 := by
  unfold TileOf.bget
  have e1 : (if t.rows == 1 then 0 else i) = i := by
    rw [h.rows]; by_cases h1 : r = 1 <;> simp [h1] <;> omega
  rw [e1, h.cols]; simp only [BEq.rfl, ite_true]; exact h.get i 0 hi (by omega)

/-- Broadcasting a `1 × 1` tile. -/
theorem _root_.TileProof.Rep.bget_one {t : TileOf α} {f : Nat → Nat → α} (h : Rep t 1 1 f) (i j : Nat) :
    t.bget i j = f 0 0 := by
  unfold TileOf.bget
  rw [h.rows, h.cols]; simp only [BEq.rfl, ite_true]; exact h.get 0 0 (by omega) (by omega)

theorem bdim_one (r : Nat) : TileOf.bdim r 1 = some r := by
  unfold TileOf.bdim; split <;> rename_i h1 <;> simp_all

theorem rep_zipWith_col {a b : TileOf α} {r c : Nat} {f g : Nat → Nat → α} (op : α → α → α)
    (ha : Rep a r c f) (hb : Rep b r 1 g) :
    ∃ t, TileOf.zipWith op a b = .ok t ∧ Rep t r c (fun i j => op (f i j) (g i 0)) := by
  refine ⟨TileOf.ofFn r c fun i j => op (a.bget i j) (b.bget i j), ?_, ?_⟩
  · simp only [TileOf.zipWith, ha.rows, hb.rows, ha.cols, hb.cols, bdim_one]
    simp [TileOf.bdim]
  · have h := rep_ofFn r c fun i j => op (a.bget i j) (b.bget i j)
    exact ⟨h.rows, h.cols, h.size, fun i j hi hj => by
      rw [h.get i j hi hj, ha.bget hi hj, hb.bget_col hi]⟩

theorem rep_zipWith_one {a b : TileOf α} {r c : Nat} {f g : Nat → Nat → α} (op : α → α → α)
    (ha : Rep a r c f) (hb : Rep b 1 1 g) :
    ∃ t, TileOf.zipWith op a b = .ok t ∧ Rep t r c (fun i j => op (f i j) (g 0 0)) := by
  refine ⟨TileOf.ofFn r c fun i j => op (a.bget i j) (b.bget i j), ?_, ?_⟩
  · simp only [TileOf.zipWith, ha.rows, hb.rows, ha.cols, hb.cols, bdim_one]
  · have h := rep_ofFn r c fun i j => op (a.bget i j) (b.bget i j)
    exact ⟨h.rows, h.cols, h.size, fun i j hi hj => by
      rw [h.get i j hi hj, ha.bget hi hj, hb.bget_one]⟩

theorem rep_rowFold {a : TileOf α} {r c : Nat} {f : Nat → Nat → α} (op : α → α → α) (init : α)
    (ha : Rep a r c f) :
    Rep (TileOf.rowFold op init a) r 1 (fun i _ => (List.range c).foldl (fun acc j => op acc (f i j)) init) := by
  unfold TileOf.rowFold
  rw [ha.rows]
  have h := rep_ofFn r 1 fun i _ => (List.range a.cols).foldl (fun acc j => op acc (a.get i j)) init
  refine ⟨h.rows, h.cols, h.size, fun i j hi hj => ?_⟩
  rw [h.get i j hi hj, ha.cols]
  exact foldl_congr_mem _ _ _ (fun l hl acc => by rw [ha.get i l hi (List.mem_range.mp hl)]) init

theorem rep_dot {a b : TileOf α} {r c k : Nat} {f g : Nat → Nat → α}
    (ha : Rep a r k f) (hb : Rep b k c g) :
    ∃ t, TileOf.dot a b = .ok t ∧ Rep t r c (fun i j => TileOf.sumTo k fun l => f i l * g l j) := by
  refine ⟨TileOf.ofFn r c fun i j => TileOf.sumTo k fun l => a.get i l * b.get l j, ?_, ?_⟩
  · simp [TileOf.dot, ha.cols, hb.cols, ha.rows, hb.rows]
  · have h := rep_ofFn r c fun i j => TileOf.sumTo k fun l => a.get i l * b.get l j
    exact ⟨h.rows, h.cols, h.size, fun i j hi hj => by
      rw [h.get i j hi hj]
      exact sumTo_congr fun l hl => by rw [ha.get i l hi hl, hb.get l j hl hj]⟩

theorem rep_maskCols {a : TileOf α} {r c : Nat} {f : Nat → Nat → α} (c0 lim : Nat) (fill : Float)
    (ha : Rep a r c f) :
    Rep (TileOf.ofFn a.rows a.cols fun i j => if c0 + j < lim then a.get i j else Scalar.ofFloat fill) r c
      (fun i j => if c0 + j < lim then f i j else Scalar.ofFloat fill) := by
  rw [ha.rows, ha.cols]
  have h := rep_ofFn r c fun i j => if c0 + j < lim then a.get i j else Scalar.ofFloat fill
  exact ⟨h.rows, h.cols, h.size, fun i j hi hj => by rw [h.get i j hi hj, ha.get i j hi hj]⟩

/-- A loop whose every iteration keeps an invariant `P t` (and the memory). -/
theorem loop_inv (body : List Stmt) (x : String) (lo step : Nat) (mem : MemOf α)
    (P : Nat → EnvOf α → Prop)
    (hstep : ∀ t env, P t env → ∃ env', Stmt.execList body { env with counters := (x, lo + t * step) :: env.counters } mem =
      .ok (env', mem) ∧ P (t + 1) { env' with counters := env.counters })
    (env : EnvOf α) (h0 : P 0 env) (n : Nat) :
    ∃ env', (List.range n).foldlM (fun (p : EnvOf α × MemOf α) (s : Nat) => do
        let (env', mem') ← Stmt.execList body { p.1 with counters := (x, lo + s * step) :: p.1.counters } p.2
        return ({ env' with counters := p.1.counters }, mem')) (env, mem) = .ok (env', mem) ∧ P n env' := by
  induction n with
  | zero => exact ⟨env, rfl, h0⟩
  | succ n ih =>
    obtain ⟨e, h1, hp⟩ := ih
    obtain ⟨e', h2, hp'⟩ := hstep n e hp
    refine ⟨_, ?_, hp'⟩
    rw [List.range_succ, List.foldlM_append, h1]
    simp [h2]

omit [Scalar α] in
theorem lookup_filter_ne {β : Type} (L : List (String × β)) (x y : String) (h : y ≠ x) :
    (L.filter (·.1 != x)).lookup y = L.lookup y := by
  induction L with
  | nil => rfl
  | cons p L ih =>
    obtain ⟨a, b⟩ := p
    by_cases hax : a = x
    · subst hax
      have : (y == a) = false := by simpa using h
      simp [List.lookup, this, ih]
    · have : (a != x) = true := by simpa using hax
      simp only [List.filter_cons, this, ite_true, List.lookup]
      split <;> simp_all

omit [Scalar α] in
@[simp] theorem setTile_lookup_ne (env : EnvOf α) (x y : String) (t : TileOf α) (h : y ≠ x) :
    (setTile env x t).tiles.lookup y = env.tiles.lookup y := by
  have : (y == x) = false := by simpa using h
  simp [setTile, List.lookup, this, lookup_filter_ne _ _ _ h]

omit [Scalar α] in
@[simp] theorem setTile_scalars (env : EnvOf α) (x : String) (t : TileOf α) : (setTile env x t).scalars = env.scalars := rfl

/-! ## What the loop computes, row by row

The kernel's loop, written as a recurrence over the block index `t`, entry
by entry: `mR t i`, `lR t i` and `accR t i d` are lane `i` (and `d`) of
`m_i`, `l_i` and `acc` after `t` iterations. -/

section Recurrence
variable (q k v : MatOf α) (scale : α) (BN BK M : Nat)

/-- `-∞`, as the IR writes it. -/
def ninf : α := Scalar.ofFloat (-Float.inf)

/-- The scores of block `t`, masked past `M`: lane `(i, j)` of `s`. -/
def score (t i j : Nat) : α :=
  if t * BN + j < M then
    (TileOf.sumTo BK fun l => q.read i (0 + l) * k.read (t * BN + j) (0 + l)) / scale
  else Scalar.ofFloat (-Float.inf)

/-- The row maximum of block `t`'s scores. -/
def blockMax (t i : Nat) : α :=
  (List.range BN).foldl (fun a j => BinOp.max.eval a (score q k scale BN BK M t i j)) (Scalar.ofFloat (-Float.inf))

/-- The running maximum after `t` blocks. -/
def mR : Nat → Nat → α
  | 0, _ => Scalar.ofFloat (-Float.inf)
  | t + 1, i => BinOp.max.eval (mR t i) (blockMax q k scale BN BK M t i)

/-- The weights of block `t`, at the new maximum. -/
def pw (t i j : Nat) : α :=
  Scalar.exp (score q k scale BN BK M t i j - mR q k scale BN BK M (t + 1) i)

/-- The rescaling factor at block `t`. -/
def alpha (t i : Nat) : α :=
  Scalar.exp (mR q k scale BN BK M t i - mR q k scale BN BK M (t + 1) i)

def lR : Nat → Nat → α
  | 0, _ => Scalar.ofFloat 0
  | t + 1, i => lR t i * alpha q k scale BN BK M t i +
      (List.range BN).foldl (fun a j => a + pw q k scale BN BK M t i j) Scalar.zero

def accR : Nat → Nat → Nat → α
  | 0, _, _ => Scalar.ofFloat 0
  | t + 1, i, d => accR t i d * alpha q k scale BN BK M t i +
      TileOf.sumTo BN fun l => pw q k scale BN BK M t i l * v.read (t * BN + l) (0 + d)

end Recurrence

theorem _root_.TileProof.Rep.congr {t : TileOf α} {r c : Nat} {f g : Nat → Nat → α} (h : Rep t r c f)
    (e : ∀ i j, i < r → j < c → f i j = g i j) : Rep t r c g :=
  ⟨h.rows, h.cols, h.size, fun i j hi hj => (h.get i j hi hj).trans (e i j hi hj)⟩

theorem rep_scalarTile (x : α) : Rep (⟨1, 1, #[x]⟩ : TileOf α) 1 1 (fun _ _ => x) :=
  ⟨rfl, rfl, rfl, fun i j hi hj => by
    have : i = 0 := by omega
    have : j = 0 := by omega
    subst_vars; rfl⟩

/-- The loop body of `attentionRes`. -/
def loopBody (BN BK BD : Nat) : List Stmt :=
  [ .set "s" (.maskCols (.var "j") (.size "M") (-Float.inf)
      (.bin .div (.dotT (.var "qb") (.load ⟨"k", .var "j", .lit 0, BN, BK⟩)) (.scalar "scale"))),
    .set "m_new" (.bin .max (.var "m_i") (.rowMax (.var "s"))),
    .set "p" (.un .exp (.bin .sub (.var "s") (.var "m_new"))),
    .set "alpha" (.un .exp (.bin .sub (.var "m_i") (.var "m_new"))),
    .set "l_i" (.bin .add (.bin .mul (.var "l_i") (.var "alpha")) (.rowSum (.var "p"))),
    .set "acc" (.bin .add (.bin .mul (.var "acc") (.var "alpha"))
      (.dot (.var "p") (.load ⟨"v", .var "j", .lit 0, BN, BD⟩))),
    .set "m_i" (.var "m_new") ]

/-- What the loop keeps after `t` iterations. -/
structure LoopInv (q k v : MatOf α) (scale : α) (p0 BM BN BK BD M : Nat) (env0 : EnvOf α) (tq : TileOf α)
    (t : Nat) (env : EnvOf α) : Prop where
  pids : env.pids = env0.pids
  sizes : env.sizes = env0.sizes
  scalars : env.scalars = env0.scalars
  counters : env.counters = env0.counters
  qb : env.tiles.lookup "qb" = some tq
  m : ∃ tm, env.tiles.lookup "m_i" = some tm ∧ Rep tm BM 1 (fun i _ => mR q k scale BN BK M t (p0 * BM + i))
  l : ∃ tl, env.tiles.lookup "l_i" = some tl ∧ Rep tl BM 1 (fun i _ => lR q k scale BN BK M t (p0 * BM + i))
  acc : ∃ ta, env.tiles.lookup "acc" = some ta ∧ Rep ta BM BD (fun i d => accR q k v scale BN BK M t (p0 * BM + i) d)

theorem loop_step {q k v : MatOf α} {scale : α} {p0 BM BN BK BD M : Nat} {env0 : EnvOf α} {tq : TileOf α}
    (mem : MemOf α) (hk : mem.lookup "k" = some k) (hv : mem.lookup "v" = some v)
    (hsc : env0.scalars.lookup "scale" = some scale) (hM : env0.sizes.lookup "M" = some M)
    (hq : Rep tq BM BK (fun i l => q.read (p0 * BM + i) (0 + l)))
    (t : Nat) (env : EnvOf α) (hI : LoopInv q k v scale p0 BM BN BK BD M env0 tq t env) :
    ∃ env', Stmt.execList (loopBody BN BK BD) { env with counters := ("j", 0 + t * BN) :: env.counters } mem =
      .ok (env', mem) ∧ LoopInv q k v scale p0 BM BN BK BD M env0 tq (t + 1) { env' with counters := env.counters } := by
  obtain ⟨tm, hmL, hmR⟩ := hI.m
  obtain ⟨tl, hlL, hlR⟩ := hI.l
  obtain ⟨ta, haL, haR⟩ := hI.acc
  -- s
  obtain ⟨d1, hd1, hd1R⟩ := rep_dotT hq (rep_loadFrom k (t * BN) 0 BN BK)
  obtain ⟨s1, hs1, hs1R⟩ := rep_zipWith_one BinOp.div.eval hd1R (rep_scalarTile scale)
  have hsR := rep_maskCols (t * BN) M (-Float.inf) hs1R
  -- m_new
  have hrmR := rep_rowFold BinOp.max.eval (Scalar.ofFloat (-Float.inf)) hsR
  obtain ⟨mn, hmn, hmnR⟩ := rep_zipWith BinOp.max.eval hmR hrmR
  -- p, alpha
  obtain ⟨ps, hps, hpsR⟩ := rep_zipWith_col BinOp.sub.eval hsR hmnR
  have hpR := rep_map UnOp.exp.eval hpsR
  obtain ⟨as, has, hasR⟩ := rep_zipWith BinOp.sub.eval hmR hmnR
  have halR := rep_map UnOp.exp.eval hasR
  -- l_i
  obtain ⟨l1, hl1, hl1R⟩ := rep_zipWith BinOp.mul.eval hlR halR
  have hrsR := rep_rowFold (· + ·) Scalar.zero hpR
  obtain ⟨l2, hl2, hl2R⟩ := rep_zipWith BinOp.add.eval hl1R hrsR
  -- acc
  obtain ⟨a1, ha1, ha1R⟩ := rep_zipWith_col BinOp.mul.eval haR halR
  obtain ⟨dp, hdp, hdpR⟩ := rep_dot hpR (rep_loadFrom v (t * BN) 0 BN BD)
  obtain ⟨a2, ha2, ha2R⟩ := rep_zipWith BinOp.add.eval ha1R hdpR
  have hjc : ({ env with counters := ("j", 0 + t * BN) :: env.counters } : EnvOf α).counters.lookup "j" = some (0 + t * BN) := by
    simp [List.lookup]
  let e0 : EnvOf α := { env with counters := ("j", 0 + t * BN) :: env.counters }
  let S := TileOf.ofFn s1.rows s1.cols fun i j =>
    if t * BN + j < M then s1.get i j else Scalar.ofFloat (-Float.inf)
  let P := TileOf.map UnOp.exp.eval ps
  let AL := TileOf.map UnOp.exp.eval as
  let e1 := setTile e0 "s" S
  let e2 := setTile e1 "m_new" mn
  let e3 := setTile e2 "p" P
  let e4 := setTile e3 "alpha" AL
  let e5 := setTile e4 "l_i" l2
  let e6 := setTile e5 "acc" a2
  let e7 := setTile e6 "m_i" mn
  refine ⟨e7, ?_, ?_⟩
  · rw [loopBody, execList_cons, exec_set _ _ _ _ S (by
      simp [FExpr.eval, lookup, IExpr.eval, hI.qb, hk, hd1, hs1, hI.sizes, hM, hI.scalars, hsc, S])]
    simp only [ok_bind']
    rw [execList_cons, exec_set _ _ _ _ mn (by
      simp [FExpr.eval, lookup, hmL, S, hmn])]
    simp only [ok_bind']
    rw [execList_cons, exec_set _ _ _ _ P (by
      simp [FExpr.eval, lookup, S, hps, P])]
    simp only [ok_bind']
    rw [execList_cons, exec_set _ _ _ _ AL (by
      simp [FExpr.eval, lookup, hmL, has, AL])]
    simp only [ok_bind']
    rw [execList_cons, exec_set _ _ _ _ l2 (by
      simp [FExpr.eval, lookup, hlL, hl1, hl2, AL, P])]
    simp only [ok_bind']
    rw [execList_cons, exec_set _ _ _ _ a2 (by
      simp [FExpr.eval, lookup, haL, ha1, ha2, hdp, hv, IExpr.eval, AL, P])]
    simp only [ok_bind']
    rw [execList_cons, exec_set _ _ _ _ mn (by
      simp [FExpr.eval, lookup])]
    simp only [ok_bind']
    rw [execList_nil]
  · exact ⟨by simp [e7, e6, e5, e4, e3, e2, e1, e0, hI.pids], by simp [e7, e6, e5, e4, e3, e2, e1, e0, hI.sizes],
      by simp [e7, e6, e5, e4, e3, e2, e1, e0, hI.scalars], by simp [hI.counters],
      by simp [e7, e6, e5, e4, e3, e2, e1, e0, hI.qb],
      ⟨mn, by simp [e7], hmnR.congr fun _ _ _ _ => rfl⟩,
      ⟨l2, by simp [e7, e6, e5], hl2R.congr fun _ _ _ _ => rfl⟩,
      ⟨a2, by simp [e7, e6], ha2R.congr fun _ _ _ _ => rfl⟩⟩

/-- The whole body of `attentionRes`, as `tile_kernel` builds it. -/
theorem body_eq (BM BN BK BD : Nat) : (Kernels.attentionRes BM BN BK BD).body =
    [ .set "qb" (.load ⟨"q", .mul (.pid 0) (.lit BM), .lit 0, BM, BK⟩),
      .set "m_i" (.full BM 1 (-Float.inf)),
      .set "l_i" (.full BM 1 0),
      .set "acc" (.full BM BD 0),
      .loop "j" (.lit 0) (.size "M") BN (loopBody BN BK BD),
      .set "o" (.bin .add (.bin .div (.var "acc") (.var "l_i")) (.load ⟨"res", .mul (.pid 0) (.lit BM), .lit 0, BM, BD⟩)),
      .store ⟨"out", .mul (.pid 0) (.lit BM), .lit 0, BM, BD⟩ (.var "o") ] := rfl

/-- What one program of `attentionRes` stores: lane `(i, d)` is
`acc / l + res` after all `cdiv M BN` blocks. -/
def attOut (q k v res : MatOf α) (scale : α) (BN BK M : Nat) (r d : Nat) : α :=
  accR q k v scale BN BK M (cdiv (M - 0) BN) r d / lR q k scale BN BK M (cdiv (M - 0) BN) r +
    res.read r (0 + d)

theorem program {BM BN BK BD N K M D : Nat} (hBN : 0 < BN) (q k v res : MatOf α) (scale : α) (p0 p1 : Nat)
    (o : MatOf α) :
    ∃ T e, Stmt.execList (Kernels.attentionRes BM BN BK BD).body
        { pids := [p0, p1], sizes := [("N", N), ("K", K), ("M", M), ("D", D)], scalars := [("scale", scale)] }
        [("q", q), ("k", k), ("v", v), ("res", res), ("out", o)] =
        .ok (e, [("q", q), ("k", k), ("v", v), ("res", res), ("out", Block.storeInto o (p0 * BM) 0 T)]) ∧
      Rep T BM BD (fun i d => attOut q k v res scale BN BK M (p0 * BM + i) d) := by
  let mem : MemOf α := [("q", q), ("k", k), ("v", v), ("res", res), ("out", o)]
  let env0 : EnvOf α := { pids := [p0, p1], sizes := [("N", N), ("K", K), ("M", M), ("D", D)], scalars := [("scale", scale)] }
  let tq := Block.loadFrom q (p0 * BM) 0 BM BK
  let e1 := setTile env0 "qb" tq
  let e2 := setTile e1 "m_i" (TileOf.ofFn BM 1 fun _ _ => Scalar.ofFloat (-Float.inf))
  let e3 := setTile e2 "l_i" (TileOf.ofFn BM 1 fun _ _ => Scalar.ofFloat 0)
  let e4 := setTile e3 "acc" (TileOf.ofFn BM BD fun _ _ => Scalar.ofFloat 0)
  have h0 : LoopInv q k v scale p0 BM BN BK BD M e4 tq 0 e4 :=
    ⟨rfl, rfl, rfl, rfl, by simp [e4, e3, e2, e1],
      ⟨_, by simp [e4, e3, e2], (rep_ofFn BM 1 fun _ _ => Scalar.ofFloat (-Float.inf)).congr fun _ _ _ _ => rfl⟩,
      ⟨_, by simp [e4, e3], (rep_ofFn BM 1 fun _ _ => Scalar.ofFloat 0).congr fun _ _ _ _ => rfl⟩,
      ⟨_, by simp [e4], (rep_ofFn BM BD fun _ _ => Scalar.ofFloat 0).congr fun _ _ _ _ => rfl⟩⟩
  obtain ⟨e5, h5, hI⟩ := loop_inv (loopBody BN BK BD) "j" 0 BN mem (LoopInv q k v scale p0 BM BN BK BD M e4 tq)
    (loop_step mem rfl rfl rfl rfl (rep_loadFrom q (p0 * BM) 0 BM BK)) e4 h0 (cdiv (M - 0) BN)
  obtain ⟨ta, haL, haR⟩ := hI.acc
  obtain ⟨tl, hlL, hlR⟩ := hI.l
  obtain ⟨o1, ho1, ho1R⟩ := rep_zipWith_col BinOp.div.eval haR hlR
  obtain ⟨o2, ho2, ho2R⟩ := rep_zipWith BinOp.add.eval ho1R (rep_loadFrom res (p0 * BM) 0 BM BD)
  refine ⟨o2, setTile e5 "o" o2, ?_, ho2R.congr fun _ _ _ _ => rfl⟩
  rw [body_eq, execList_cons, exec_set _ _ _ _ tq (by simp [FExpr.eval, lookup, IExpr.eval, List.lookup, tq])]
  simp only [ok_bind']
  rw [execList_cons, exec_set _ _ _ _ _ rfl]; simp only [ok_bind']
  rw [execList_cons, exec_set _ _ _ _ _ rfl]; simp only [ok_bind']
  rw [execList_cons, exec_set _ _ _ _ _ rfl]; simp only [ok_bind']
  rw [execList_cons, exec_loop _ _ _ _ _ _ _ (by omega) rfl (by simp [IExpr.eval, lookup]; rfl)]
  rw [h5]; simp only [ok_bind']
  rw [execList_cons, exec_set _ _ _ _ o2 (by
    simp [FExpr.eval, lookup, IExpr.eval, haL, hlL, ho1, ho2, hI.pids, e4, e3, e2, e1, env0, List.lookup, mem])]
  simp only [ok_bind']
  rw [execList_cons, Stmt.exec]
  simp [FExpr.eval, lookup, IExpr.eval, ho2R.rows, ho2R.cols, hI.pids, e4, e3, e2, e1, env0, List.lookup, mem]
  rw [execList_nil]; simp [MemOf.set]

theorem cdiv_eq_one {D B : Nat} (h1 : 0 < D) (h2 : D ≤ B) : cdiv D B = 1 := by
  unfold cdiv
  apply Nat.div_eq_of_lt_le <;> omega

/-- `attentionRes` runs, and leaves `attOut` in every entry of `out`. -/
theorem attentionRes_run {BM BN BK BD N K M D : Nat} (hBM : 0 < BM) (hBN : 0 < BN)
    (hD : 0 < D) (hDB : D ≤ BD) (q k v res out0 : MatOf α) (scale : α)
    (hq : q.rows = N ∧ q.cols = K) (hk : k.rows = M ∧ k.cols = K) (hv : v.rows = M ∧ v.cols = D)
    (hres : res.rows = N ∧ res.cols = D) (ho : out0.rows = N ∧ out0.cols = D) :
    ∃ out, (Kernels.attentionRes BM BN BK BD).run
        [.mat q, .mat k, .mat v, .mat res, .mat out0, .size N, .size K, .size M, .size D, .scalar scale] =
        .ok [("q", q), ("k", k), ("v", v), ("res", res), ("out", out)] ∧
      (∀ r d, r < N → d < D → out.read r d = attOut q k v res scale BN BK M r d) ∧ out.rows = N ∧ out.cols = D := by
  obtain ⟨out, h, hr, hR, hC⟩ := runGrid_tiled (N := N) (O := D) hBM (by omega : 0 < BD) (Kernels.attentionRes BM BN BK BD).body
    { pids := [0, 0], sizes := [("N", N), ("K", K), ("M", M), ("D", D)], scalars := [("scale", scale)] }
    (fun o => [("q", q), ("k", k), ("v", v), ("res", res), ("out", o)]) (attOut q k v res scale BN BK M)
    (fun p0 p1 o _ hp1 => by
      have : p1 = 0 := by rw [cdiv_eq_one hD hDB] at hp1; omega
      subst this
      obtain ⟨T, e, he, hT⟩ := program (N := N) (K := K) (M := M) (D := D) (BD := BD) hBN q k v res scale p0 0 o
      exact ⟨T, e, by simpa using he, hT.congr fun _ _ _ _ => by simp⟩) out0 ho.1 ho.2
  refine ⟨out, ?_, hr, hR, hC⟩
  have h1 := cdiv_eq_one hD hDB
  simp [Kernel.run, Kernels.attentionRes, Kernel.gridFor, IExpr.eval, lookup, List.lookup, hq, hk, hv, hres, ho]
  rw [h1] at h; exact h

end TileProof.AttentionExact
