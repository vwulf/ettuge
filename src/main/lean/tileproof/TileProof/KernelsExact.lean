import TileProof.Exact
import TileProof.Kernels

/-!
# The linear kernels, proved

`linear`, `linearBiasRelu` and `linearBiasRes` compute `x wᵀ`,
`relu(x wᵀ + b)` and `res + (x wᵀ + b)` (`linear_run`, `linearBiasRelu_run`,
`linearBiasRes_run`): for every shape `N × I`, `O × I`, every block size
`BM BN BK > 0` and every scalar type with exact arithmetic (`Exact`), the
interpreter's run of the kernel succeeds and leaves, at every entry of `out`,
the plain sum `Σ l < I, x[r, l] * w[c, l]` (`linearSpec`) with the bias,
ReLU or residual on top. Every lane of the padding, every partial block at the
edges and every program of the grid is covered, since nothing is assumed of the
shapes.

The proof runs in four steps, each a theorem here:

1. `loop_fold`, `accLoop_exec`: the inner loop leaves the blocked sum in `acc`.
2. `blocked_eq_flat`: the blocked sum is the plain sum, because the blocks past
   `I` read the masked zeros (`read_of_not_lt`) and `0 * w = 0`.
3. `linear_program` (and the bias versions): one program stores, in its own
   block of `out`, a tile holding the specification there.
4. `runGrid_tiled`: a grid of such programs leaves the specification in all of
   `out` (each entry is written by its owner block, `covered_once`, and every
   write to it carries the same value, `foldl_writes_read`).

`TileProof.AgainstHlo` then says the specifications are jaxproof's `Hlo`
programs for the same operations.

Core Lean only.
-/

namespace TileProof.KernelsExact

open TileProof

variable {α : Type} [Scalar α]

@[simp] theorem ok_bind' {ε β γ : Type} (a : β) (f : β → Except ε γ) : (Except.ok a >>= f) = f a := rfl
@[simp] theorem ok_map' {ε β γ : Type} (a : β) (f : β → γ) : (f <$> (Except.ok a : Except ε β)) = .ok (f a) := rfl

/-- The prefix all three kernels share: `acc := zeros`, then the loop over the
inner dimension. -/
def accLoop (BM BN BK : Nat) : List Stmt :=
  [ .set "acc" (.full BM BN 0),
    .loop "k" (.lit 0) (.size "I") BK
      [ .set "acc" (.bin .add (.var "acc") (.dotT (.load ⟨"x", .mul (.pid 0) (.lit BM), .var "k", BM, BK⟩)
          (.load ⟨"w", .mul (.pid 1) (.lit BN), .var "k", BN, BK⟩))) ] ]


theorem execList_append (A B : List Stmt) (env : EnvOf α) (mem : MemOf α) :
    Stmt.execList (A ++ B) env mem = (do let (e, m) ← Stmt.execList A env mem; Stmt.execList B e m) := by
  induction A generalizing env mem with
  | nil => simp [Stmt.execList]
  | cons s A ih =>
    simp only [List.cons_append, Stmt.execList]
    cases s.exec env mem with
    | error e => rfl
    | ok p => simp [ih]

omit [Scalar α] in
@[simp] theorem setTile_pids (env : EnvOf α) (x : String) (t : TileOf α) : (setTile env x t).pids = env.pids := rfl
omit [Scalar α] in
@[simp] theorem setTile_sizes (env : EnvOf α) (x : String) (t : TileOf α) : (setTile env x t).sizes = env.sizes := rfl
omit [Scalar α] in
@[simp] theorem setTile_counters (env : EnvOf α) (x : String) (t : TileOf α) : (setTile env x t).counters = env.counters := rfl
omit [Scalar α] in
@[simp] theorem setTile_lookup (env : EnvOf α) (x : String) (t : TileOf α) : (setTile env x t).tiles.lookup x = some t := by
  simp [setTile]

/-- One step of the inner loop. -/
theorem step_exec {BM BN BK p0 p1 kv : Nat} {x w : MatOf α} {t : TileOf α} {f : Nat → Nat → α}
    (env : EnvOf α) (mem : MemOf α) (hp : env.pids = [p0, p1]) (hk : env.counters.lookup "k" = some kv)
    (ht : env.tiles.lookup "acc" = some t) (hx : mem.lookup "x" = some x) (hw : mem.lookup "w" = some w)
    (hf : Rep t BM BN f) :
    ∃ t', Stmt.execList [ .set "acc" (.bin .add (.var "acc") (.dotT (.load ⟨"x", .mul (.pid 0) (.lit BM), .var "k", BM, BK⟩)
          (.load ⟨"w", .mul (.pid 1) (.lit BN), .var "k", BN, BK⟩))) ] env mem = .ok (setTile env "acc" t', mem) ∧
      Rep t' BM BN (fun i j => f i j + TileOf.sumTo BK fun l => x.read (p0 * BM + i) (kv + l) * w.read (p1 * BN + j) (kv + l)) := by
  obtain ⟨d, hd, hdr⟩ := rep_dotT (rep_loadFrom x (p0 * BM) kv BM BK) (rep_loadFrom w (p1 * BN) kv BN BK)
  obtain ⟨t', ht', htr⟩ := rep_zipWith (BinOp.add.eval) hf hdr
  refine ⟨t', ?_, htr⟩
  simp [Stmt.execList, Stmt.exec, FExpr.eval, lookup, IExpr.eval, ht, hx, hw, hk, hp, hd, ht']

def stepBody (BM BN BK : Nat) : List Stmt :=
  [ .set "acc" (.bin .add (.var "acc") (.dotT (.load ⟨"x", .mul (.pid 0) (.lit BM), .var "k", BM, BK⟩)
          (.load ⟨"w", .mul (.pid 1) (.lit BN), .var "k", BN, BK⟩))) ]

/-- The term the loop adds at step `s`. -/
def blockTerm (x w : MatOf α) (p0 p1 BM BN BK : Nat) (i j s : Nat) : α :=
  TileOf.sumTo BK fun l => x.read (p0 * BM + i) (0 + s * BK + l) * w.read (p1 * BN + j) (0 + s * BK + l)

theorem loop_fold {BM BN BK p0 p1 : Nat} {x w : MatOf α} {t : TileOf α} {f : Nat → Nat → α}
    (env : EnvOf α) (mem : MemOf α) (hp : env.pids = [p0, p1])
    (ht : env.tiles.lookup "acc" = some t) (hx : mem.lookup "x" = some x) (hw : mem.lookup "w" = some w)
    (hf : Rep t BM BN f) (n : Nat) :
    ∃ env' t', (List.range n).foldlM (fun (p : EnvOf α × MemOf α) (s : Nat) => do
        let (env', mem') ← Stmt.execList (stepBody BM BN BK) { p.1 with counters := ("k", 0 + s * BK) :: p.1.counters } p.2
        return ({ env' with counters := p.1.counters }, mem')) (env, mem) = .ok (env', mem) ∧
      env'.pids = env.pids ∧ env'.sizes = env.sizes ∧ env'.counters = env.counters ∧
      env'.tiles.lookup "acc" = some t' ∧
      Rep t' BM BN (fun i j => (List.range n).foldl (fun a s => a + blockTerm x w p0 p1 BM BN BK i j s) (f i j)) := by
  induction n with
  | zero => exact ⟨env, t, rfl, rfl, rfl, rfl, ht, by simpa using hf⟩
  | succ n ih =>
    obtain ⟨e, t1, h1, hp1, hs1, hc1, ht1, hr1⟩ := ih
    obtain ⟨t2, h2, hr2⟩ := step_exec (BK := BK) (kv := 0 + n * BK)
      { e with counters := ("k", 0 + n * BK) :: e.counters } mem (by simpa [hp1] using hp) (by simp) ht1 hx hw hr1
    refine ⟨{ setTile { e with counters := ("k", 0 + n * BK) :: e.counters } "acc" t2 with counters := e.counters },
      t2, ?_, by simp [hp1], by simp [hs1], by simp [hc1], by simp [setTile], ?_⟩
    · rw [List.range_succ, List.foldlM_append, h1]
      simp [stepBody] at h2 ⊢
      rw [h2]; rfl
    · simpa [List.range_succ, List.foldl_append, blockTerm] using hr2

theorem le_cdiv_mul {R b : Nat} (hb : 0 < b) : R ≤ cdiv R b * b := by
  rcases Nat.eq_zero_or_pos R with h | h
  · omega
  · have := grid_rows_lt (owner_lt hb (show R - 1 < R by omega)) (Nat.mod_lt (R - 1) hb)
    have e := Nat.div_add_mod' (R - 1) b
    omega

theorem execList_cons (s : Stmt) (ss : List Stmt) (env : EnvOf α) (mem : MemOf α) :
    Stmt.execList (s :: ss) env mem = (do let (e, m) ← s.exec env mem; Stmt.execList ss e m) := by
  rw [Stmt.execList]

theorem execList_nil (env : EnvOf α) (mem : MemOf α) : Stmt.execList [] env mem = .ok (env, mem) := by
  rw [Stmt.execList]; rfl

theorem exec_set (x : String) (e : FExpr) (env : EnvOf α) (mem : MemOf α) (t : TileOf α)
    (h : e.eval env mem = .ok t) : Stmt.exec (.set x e) env mem = .ok (setTile env x t, mem) := by
  rw [Stmt.exec, h]; rfl

theorem exec_loop (i : String) (lo hi : IExpr) (step : Nat) (body : List Stmt) (env : EnvOf α) (mem : MemOf α)
    {l h : Nat} (hs : step ≠ 0) (hlo : lo.eval env = .ok l) (hhi : hi.eval env = .ok h) :
    Stmt.exec (.loop i lo hi step body) env mem =
      (List.range (cdiv (h - l) step)).foldlM (fun (p : EnvOf α × MemOf α) (s : Nat) => do
        let (env', mem') ← Stmt.execList body { p.1 with counters := (i, l + s * step) :: p.1.counters } p.2
        return ({ env' with counters := p.1.counters }, mem')) (env, mem) := by
  have hne : (step == 0) = false := by simpa using hs
  rw [Stmt.exec, hlo, hhi]
  simp only [hne]; rfl

/-- The accumulation loop, from `zeros` to the end: entry `(i, j)` is the
blocked sum. -/
theorem accLoop_exec [Exact α] {BM BN BK p0 p1 I : Nat} {x w : MatOf α} (hBK : 0 < BK)
    (env : EnvOf α) (mem : MemOf α) (hp : env.pids = [p0, p1]) (hI : env.sizes.lookup "I" = some I)
    (hx : mem.lookup "x" = some x) (hw : mem.lookup "w" = some w) :
    ∃ env' t, Stmt.execList (accLoop BM BN BK) env mem = .ok (env', mem) ∧
      env'.pids = env.pids ∧ env'.sizes = env.sizes ∧ env'.counters = env.counters ∧
      env'.tiles.lookup "acc" = some t ∧
      Rep t BM BN (fun i j => TileOf.sumTo (cdiv I BK) (blockTerm x w p0 p1 BM BN BK i j)) := by
  have h0 := rep_ofFn (α := α) BM BN fun _ _ => Scalar.ofFloat 0
  obtain ⟨e, t, h1, hp1, hs1, hc1, ht1, hr1⟩ := loop_fold (BK := BK) (setTile env "acc" (TileOf.ofFn BM BN fun _ _ => Scalar.ofFloat 0)) mem
    (by simpa using hp) (setTile_lookup _ _ _) hx hw h0 (cdiv (I - 0) BK)
  refine ⟨e, t, ?_, by simpa using hp1, by simpa using hs1, by simpa using hc1, ht1, ?_⟩
  · simp only [stepBody] at h1
    rw [accLoop, execList_cons, exec_set _ _ _ _ _ rfl]
    simp only [ok_bind']
    rw [execList_cons, exec_loop _ _ _ _ _ _ _ (by omega) rfl (by simp [IExpr.eval, lookup, hI]; rfl), h1]
    simp only [ok_bind']; rw [execList_nil]
  · rw [Nat.sub_zero] at hr1
    exact ⟨hr1.rows, hr1.cols, hr1.size, fun i j hi hj => by
      rw [hr1.get i j hi hj, Exact.ofFloat_zero]; rfl⟩

/-- The blocked sum is the plain one: blocks past the inner dimension read the
zero padding. -/
theorem blocked_eq_flat [Exact α] {BM BN BK p0 p1 I : Nat} {x w : MatOf α} (hBK : 0 < BK)
    (hx : x.cols = I) (i j : Nat) :
    TileOf.sumTo (cdiv I BK) (blockTerm x w p0 p1 BM BN BK i j) =
      TileOf.sumTo I (fun l => x.read (p0 * BM + i) l * w.read (p1 * BN + j) l) := by
  unfold blockTerm; simp only [Nat.zero_add]
  rw [← sumTo_blocks (cdiv I BK) BK (fun l => x.read (p0 * BM + i) l * w.read (p1 * BN + j) l)]
  exact sumTo_trunc _ (le_cdiv_mul hBK) fun l hl _ => by
    rw [MatOf.read_of_not_lt _ (by omega), Exact.zero_mul]

theorem exec_store_out {BM BN p0 p1 : Nat} {o : MatOf α} {t : TileOf α} {f : Nat → Nat → α}
    (env : EnvOf α) (mem : MemOf α) (hp : env.pids = [p0, p1])
    (ht : env.tiles.lookup "acc" = some t) (ho : mem.lookup "out" = some o) (hf : Rep t BM BN f) :
    Stmt.execList [.store ⟨"out", .mul (.pid 0) (.lit BM), .mul (.pid 1) (.lit BN), BM, BN⟩ (.var "acc")] env mem =
      .ok (env, mem.set "out" (Block.storeInto o (p0 * BM) (p1 * BN) t)) := by
  rw [execList_cons, Stmt.exec]
  simp [FExpr.eval, lookup, ht, ho, hf.rows, hf.cols, IExpr.eval, hp]
  rw [execList_nil]

omit [Scalar α] in
theorem foldlM_ok {β γ : Type} (L : List β) (f : MemOf α → β → Except String (MemOf α))
    (step : γ → β → γ) (memOf : γ → MemOf α) (h : ∀ b ∈ L, ∀ o, f (memOf o) b = .ok (memOf (step o b))) (o : γ) :
    L.foldlM f (memOf o) = .ok (memOf (L.foldl step o)) := by
  induction L generalizing o with
  | nil => rfl
  | cons b L ih =>
    simp only [List.foldlM_cons, h b (by simp), ok_bind']
    exact ih (fun b hb => h b (List.mem_cons_of_mem _ hb)) _

/-- A grid whose every program replaces one matrix by `blk p0 p1` of it. -/
theorem runGrid_eq (body : List Stmt) (env0 : EnvOf α) (g0 g1 : Nat) (memOf : MatOf α → MemOf α)
    (blk : Nat → Nat → MatOf α → MatOf α)
    (h : ∀ p0 p1 o, p0 < g0 → p1 < g1 →
      ∃ e, Stmt.execList body { env0 with pids := [p0, p1] } (memOf o) = .ok (e, memOf (blk p0 p1 o)))
    (o : MatOf α) :
    runGrid body env0 g0 g1 (memOf o) =
      .ok (memOf ((List.range g0).foldl (fun o p0 => (List.range g1).foldl (fun o p1 => blk p0 p1 o) o) o)) := by
  unfold runGrid
  refine foldlM_ok _ _ _ memOf (fun p0 hp0 o => ?_) o
  refine foldlM_ok _ _ (fun o p1 => blk p0 p1 o) memOf (fun p1 hp1 o => ?_) o
  obtain ⟨e, he⟩ := h p0 p1 o (List.mem_range.mp hp0) (List.mem_range.mp hp1)
  simp [he]

omit [Scalar α] in
theorem foldl_flatMap' {β γ δ : Type} (L : List β) (G : β → List γ) (wr : δ → γ → δ) (o : δ) :
    L.foldl (fun o b => (G b).foldl wr o) o = (L.flatMap G).foldl wr o := by
  induction L generalizing o with
  | nil => rfl
  | cons b L ih => simp [List.flatMap_cons, List.foldl_append, ih]

/-- What a tiled store grid leaves in its output: entry `(r, c)` is `F r c`,
when every program's tile holds `F` at the entries of its block. -/
theorem grid_read {BM BN N O : Nat} (hBM : 0 < BM) (hBN : 0 < BN) (T : Nat → Nat → TileOf α)
    (F : Nat → Nat → α) (hT : ∀ p0 p1, Rep (T p0 p1) BM BN (fun i j => F (p0 * BM + i) (p1 * BN + j)))
    (o : MatOf α) {r c : Nat} (hr : r < N) (hc : c < O) (hro : r < o.rows) (hco : c < o.cols) :
    ((List.range (cdiv N BM)).foldl (fun o p0 => (List.range (cdiv O BN)).foldl
      (fun o p1 => Block.storeInto o (p0 * BM) (p1 * BN) (T p0 p1)) o) o).read r c = F r c := by
  simp only [storeInto_eq]
  rw [show ((List.range (cdiv N BM)).foldl (fun o p0 => (List.range (cdiv O BN)).foldl
      (fun o p1 => (storeWrites (p0 * BM) (p1 * BN) (T p0 p1)).foldl (fun m (q, w) => m.write q.1 q.2 w) o) o) o) =
      ((List.range (cdiv N BM)).flatMap fun p0 => (List.range (cdiv O BN)).flatMap fun p1 =>
        storeWrites (p0 * BM) (p1 * BN) (T p0 p1)).foldl (fun m (q, w) => m.write q.1 q.2 w) o by
    rw [← foldl_flatMap']; congr; funext o p0; rw [← foldl_flatMap']]
  have hv : ∀ v, ((r, c), v) ∈ ((List.range (cdiv N BM)).flatMap fun p0 => (List.range (cdiv O BN)).flatMap fun p1 =>
        storeWrites (p0 * BM) (p1 * BN) (T p0 p1)) → v = F r c := by
    intro v hm
    simp only [List.mem_flatMap, storeWrites, List.mem_map, Prod.mk.injEq] at hm
    obtain ⟨p0, _, p1, _, ⟨i, j⟩, hl, ⟨h1, h2⟩, h3⟩ := hm
    have hl := mem_lanes.mp hl
    rw [(hT p0 p1).rows, (hT p0 p1).cols] at hl
    rw [← h3, (hT p0 p1).get i j hl.1 hl.2, h1, h2]
  rw [foldl_writes_read _ (r, c) _ hv o hro hco]
  have hmem : (r, c) ∈ (((List.range (cdiv N BM)).flatMap fun p0 => (List.range (cdiv O BN)).flatMap fun p1 =>
        storeWrites (p0 * BM) (p1 * BN) (T p0 p1)).map Prod.fst) := by
    simp only [List.mem_map, List.mem_flatMap, storeWrites, List.mem_range]
    refine ⟨((r, c), F r c), ⟨r / BM, owner_lt hBM hr, c / BN, owner_lt hBN hc,
      ((r % BM, c % BN)), mem_lanes.mpr ?_, ?_⟩, rfl⟩
    · rw [(hT _ _).rows, (hT _ _).cols]; exact ⟨Nat.mod_lt _ hBM, Nat.mod_lt _ hBN⟩
    · rw [(hT _ _).get _ _ (Nat.mod_lt _ hBM) (Nat.mod_lt _ hBN), Nat.div_add_mod', Nat.div_add_mod']
  simp [hmem]

omit [Scalar α] in
theorem foldl_congr_mem {β γ : Type} (L : List β) (f g : γ → β → γ) (h : ∀ b ∈ L, ∀ o, f o b = g o b) (o : γ) :
    L.foldl f o = L.foldl g o := by
  induction L generalizing o with
  | nil => rfl
  | cons b L ih =>
    simp only [List.foldl_cons]
    rw [h b (by simp) o]
    exact ih (fun b hb => h b (List.mem_cons_of_mem _ hb)) _

/-- A store depends only on what `Rep` pins down. -/
theorem storeInto_congr {t t' : TileOf α} {r c : Nat} {f : Nat → Nat → α} (ht : Rep t r c f) (ht' : Rep t' r c f)
    (o : MatOf α) (r0 c0 : Nat) : Block.storeInto o r0 c0 t = Block.storeInto o r0 c0 t' := by
  unfold Block.storeInto
  rw [ht.rows, ht.cols, ht'.rows, ht'.cols]
  refine foldl_congr_mem _ _ _ (fun ⟨i, j⟩ hm o => ?_) o
  have := mem_lanes.mp hm
  simp only [ht.get i j this.1 this.2, ht'.get i j this.1 this.2]

omit [Scalar α] in
@[simp] theorem write_rows (m : MatOf α) (r c : Nat) (v : α) : (m.write r c v).rows = m.rows := by
  unfold MatOf.write; split <;> rfl

omit [Scalar α] in
@[simp] theorem write_cols (m : MatOf α) (r c : Nat) (v : α) : (m.write r c v).cols = m.cols := by
  unfold MatOf.write; split <;> rfl

theorem storeInto_shape (m : MatOf α) (r0 c0 : Nat) (t : TileOf α) :
    (Block.storeInto m r0 c0 t).rows = m.rows ∧ (Block.storeInto m r0 c0 t).cols = m.cols := by
  unfold Block.storeInto
  generalize lanes t.rows t.cols = L
  induction L generalizing m with
  | nil => exact ⟨rfl, rfl⟩
  | cons p L ih => obtain ⟨h1, h2⟩ := ih (m.write (r0 + p.1) (c0 + p.2) (t.get p.1 p.2)); simp_all

/-- A grid of stores keeps the output's shape. -/
theorem grid_shape (g0 g1 : List Nat) (blk : Nat → Nat → TileOf α) (o : MatOf α) {BM BN : Nat} :
    (g0.foldl (fun o p0 => g1.foldl (fun o p1 => Block.storeInto o (p0 * BM) (p1 * BN) (blk p0 p1)) o) o).rows = o.rows ∧
    (g0.foldl (fun o p0 => g1.foldl (fun o p1 => Block.storeInto o (p0 * BM) (p1 * BN) (blk p0 p1)) o) o).cols = o.cols := by
  have inner : ∀ (p0 : Nat) (L : List Nat) (o : MatOf α),
      (L.foldl (fun o p1 => Block.storeInto o (p0 * BM) (p1 * BN) (blk p0 p1)) o).rows = o.rows ∧
      (L.foldl (fun o p1 => Block.storeInto o (p0 * BM) (p1 * BN) (blk p0 p1)) o).cols = o.cols := by
    intro p0 L
    induction L with
    | nil => intro o; exact ⟨rfl, rfl⟩
    | cons p1 L ih =>
      intro o
      obtain ⟨h1, h2⟩ := ih (Block.storeInto o (p0 * BM) (p1 * BN) (blk p0 p1))
      obtain ⟨h3, h4⟩ := storeInto_shape o (p0 * BM) (p1 * BN) (blk p0 p1)
      exact ⟨by simp only [List.foldl_cons]; rw [h1, h3], by simp only [List.foldl_cons]; rw [h2, h4]⟩
  induction g0 generalizing o with
  | nil => exact ⟨rfl, rfl⟩
  | cons p0 L ih =>
    obtain ⟨h1, h2⟩ := ih (g1.foldl (fun o p1 => Block.storeInto o (p0 * BM) (p1 * BN) (blk p0 p1)) o)
    obtain ⟨h3, h4⟩ := inner p0 g1 o
    exact ⟨by simp only [List.foldl_cons]; rw [h1, h3], by simp only [List.foldl_cons]; rw [h2, h4]⟩

/-- A grid of programs, each storing into its own block of one matrix a tile
that holds `F` there, leaves `F` in that matrix. -/
theorem runGrid_tiled {BM BN N O : Nat} (hBM : 0 < BM) (hBN : 0 < BN) (body : List Stmt) (env0 : EnvOf α)
    (memOf : MatOf α → MemOf α) (F : Nat → Nat → α)
    (h : ∀ p0 p1 o, p0 < cdiv N BM → p1 < cdiv O BN → ∃ t e, Stmt.execList body { env0 with pids := [p0, p1] } (memOf o) =
        .ok (e, memOf (Block.storeInto o (p0 * BM) (p1 * BN) t)) ∧
      Rep t BM BN (fun i j => F (p0 * BM + i) (p1 * BN + j)))
    (o : MatOf α) (hro : o.rows = N) (hco : o.cols = O) :
    ∃ out, runGrid body env0 (cdiv N BM) (cdiv O BN) (memOf o) = .ok (memOf out) ∧
      (∀ r c, r < N → c < O → out.read r c = F r c) ∧ out.rows = N ∧ out.cols = O := by
  let T : Nat → Nat → TileOf α := fun p0 p1 => TileOf.ofFn BM BN fun i j => F (p0 * BM + i) (p1 * BN + j)
  have hT : ∀ p0 p1, Rep (T p0 p1) BM BN (fun i j => F (p0 * BM + i) (p1 * BN + j)) := fun _ _ => rep_ofFn _ _ _
  refine ⟨_, runGrid_eq body env0 _ _ memOf (fun p0 p1 o => Block.storeInto o (p0 * BM) (p1 * BN) (T p0 p1))
    (fun p0 p1 o hp0 hp1 => ?_) o, fun r c hr hc => grid_read hBM hBN T F hT o hr hc (by omega) (by omega),
    ?_⟩
  rotate_left
  · rw [← hro, ← hco]; exact grid_shape _ _ _ o
  obtain ⟨t, e, he, ht⟩ := h p0 p1 o hp0 hp1
  exact ⟨e, by rw [he, storeInto_congr ht (hT p0 p1)]⟩

/-- `x wᵀ`, entry by entry. -/
def linearSpec (x w : MatOf α) (I : Nat) (r c : Nat) : α :=
  TileOf.sumTo I fun l => x.read r l * w.read c l

theorem accLoop_rep [Exact α] {BM BN BK p0 p1 I : Nat} {x w : MatOf α} {t : TileOf α} (hBK : 0 < BK) (hx : x.cols = I)
    (h : Rep t BM BN (fun i j => TileOf.sumTo (cdiv I BK) (blockTerm x w p0 p1 BM BN BK i j))) :
    Rep t BM BN (fun i j => linearSpec x w I (p0 * BM + i) (p1 * BN + j)) :=
  ⟨h.rows, h.cols, h.size, fun i j hi hj => by rw [h.get i j hi hj, blocked_eq_flat hBK hx]; rfl⟩

theorem linear_program [Exact α] {BM BN BK N I O : Nat} (hBK : 0 < BK) {x w : MatOf α} (hx : x.cols = I)
    (p0 p1 : Nat) (o : MatOf α) :
    ∃ t e, Stmt.execList (Kernels.linear BM BN BK).body
        { pids := [p0, p1], sizes := [("N", N), ("I", I), ("O", O)], scalars := [] }
        [("x", x), ("w", w), ("out", o)] =
        .ok (e, [("x", x), ("w", w), ("out", Block.storeInto o (p0 * BM) (p1 * BN) t)]) ∧
      Rep t BM BN (fun i j => linearSpec x w I (p0 * BM + i) (p1 * BN + j)) := by
  obtain ⟨e, t, h1, hp1, _, _, ht1, hr1⟩ := accLoop_exec (BM := BM) (BN := BN) (I := I) (x := x) (w := w) hBK
    { pids := [p0, p1], sizes := [("N", N), ("I", I), ("O", O)], scalars := [] }
    [("x", x), ("w", w), ("out", o)] rfl rfl rfl rfl
  refine ⟨t, e, ?_, accLoop_rep hBK hx hr1⟩
  rw [show (Kernels.linear BM BN BK).body = accLoop BM BN BK ++
    [.store ⟨"out", .mul (.pid 0) (.lit BM), .mul (.pid 1) (.lit BN), BM, BN⟩ (.var "acc")] from rfl,
    execList_append, h1]
  simp only [ok_bind']
  rw [exec_store_out (o := o) e _ hp1 ht1 rfl hr1]
  simp [MemOf.set]

/-- **`linear` computes `x wᵀ`**, for every shape and every block size, over
any scalar type with exact arithmetic. -/
theorem linear_run [Exact α] {BM BN BK N I O : Nat} (hBM : 0 < BM) (hBN : 0 < BN) (hBK : 0 < BK)
    (x w out0 : MatOf α) (hx : x.rows = N ∧ x.cols = I) (hw : w.rows = O ∧ w.cols = I)
    (ho : out0.rows = N ∧ out0.cols = O) :
    ∃ out, (Kernels.linear BM BN BK).run
        [.mat x, .mat w, .mat out0, .size N, .size I, .size O] = .ok [("x", x), ("w", w), ("out", out)] ∧
      (∀ r c, r < N → c < O → out.read r c = linearSpec x w I r c) ∧ out.rows = N ∧ out.cols = O := by
  obtain ⟨out, h, hr, hR, hC⟩ := runGrid_tiled (N := N) (O := O) hBM hBN (Kernels.linear BM BN BK).body
    { pids := [0, 0], sizes := [("N", N), ("I", I), ("O", O)], scalars := [] }
    (fun o => [("x", x), ("w", w), ("out", o)]) (linearSpec x w I)
    (fun p0 p1 o _ _ => linear_program hBK hx.2 p0 p1 o) out0 ho.1 ho.2
  refine ⟨out, ?_, hr, hR, hC⟩
  simp [Kernel.run, Kernels.linear, Kernel.gridFor, IExpr.eval, lookup, List.lookup, hx, hw, ho]
  exact h

/-- `relu(x wᵀ + b)`, entry by entry. -/
def linearBiasReluSpec (x w b : MatOf α) (I : Nat) (r c : Nat) : α :=
  UnOp.relu.eval (linearSpec x w I r c + b.read 0 c)

/-- `res + (x wᵀ + b)` as the kernel adds it, entry by entry. -/
def linearBiasResSpec (x w b res : MatOf α) (I : Nat) (r c : Nat) : α :=
  linearSpec x w I r c + b.read 0 c + res.read r c

theorem linearBiasRelu_program [Exact α] {BM BN BK N I O : Nat} (hBK : 0 < BK) {x w b : MatOf α} (hx : x.cols = I)
    (p0 p1 : Nat) (o : MatOf α) :
    ∃ t e, Stmt.execList (Kernels.linearBiasRelu BM BN BK).body
        { pids := [p0, p1], sizes := [("N", N), ("I", I), ("O", O)], scalars := [] }
        [("x", x), ("w", w), ("b", b), ("out", o)] =
        .ok (e, [("x", x), ("w", w), ("b", b), ("out", Block.storeInto o (p0 * BM) (p1 * BN) t)]) ∧
      Rep t BM BN (fun i j => linearBiasReluSpec x w b I (p0 * BM + i) (p1 * BN + j)) := by
  obtain ⟨e, t, h1, hp1, _, _, ht1, hr1⟩ := accLoop_exec (BM := BM) (BN := BN) (I := I) (x := x) (w := w) hBK
    { pids := [p0, p1], sizes := [("N", N), ("I", I), ("O", O)], scalars := [] }
    [("x", x), ("w", w), ("b", b), ("out", o)] rfl rfl rfl rfl
  have hr := accLoop_rep hBK hx hr1
  obtain ⟨t2, h2, hr2⟩ := rep_zipWith_row BinOp.add.eval hr (rep_loadFrom b 0 (p1 * BN) 1 BN)
  have hr3 := rep_map UnOp.relu.eval hr2
  refine ⟨_, setTile e "acc" (TileOf.map UnOp.relu.eval t2), ?_, ⟨hr3.rows, hr3.cols, hr3.size, fun i j hi hj => by rw [hr3.get i j hi hj]; rfl⟩⟩
  rw [show (Kernels.linearBiasRelu BM BN BK).body = accLoop BM BN BK ++
    [.set "acc" (.un .relu (.bin .add (.var "acc") (.load ⟨"b", .lit 0, .mul (.pid 1) (.lit BN), 1, BN⟩))),
    .store ⟨"out", .mul (.pid 0) (.lit BM), .mul (.pid 1) (.lit BN), BM, BN⟩ (.var "acc")] from rfl,
    execList_append, h1]
  simp only [ok_bind']
  rw [execList_cons, exec_set _ _ _ _ (TileOf.map UnOp.relu.eval t2) (by simp [FExpr.eval, lookup, List.lookup, ht1, IExpr.eval, hp1, h2])]
  simp only [ok_bind']
  rw [exec_store_out (o := o) _ _ (by simpa using hp1) (setTile_lookup _ _ _) rfl hr3]
  simp [MemOf.set]

theorem linearBiasRes_program [Exact α] {BM BN BK N I O : Nat} (hBK : 0 < BK) {x w b res : MatOf α} (hx : x.cols = I)
    (p0 p1 : Nat) (o : MatOf α) :
    ∃ t e, Stmt.execList (Kernels.linearBiasRes BM BN BK).body
        { pids := [p0, p1], sizes := [("N", N), ("I", I), ("O", O)], scalars := [] }
        [("x", x), ("w", w), ("b", b), ("res", res), ("out", o)] =
        .ok (e, [("x", x), ("w", w), ("b", b), ("res", res), ("out", Block.storeInto o (p0 * BM) (p1 * BN) t)]) ∧
      Rep t BM BN (fun i j => linearBiasResSpec x w b res I (p0 * BM + i) (p1 * BN + j)) := by
  obtain ⟨e, t, h1, hp1, _, _, ht1, hr1⟩ := accLoop_exec (BM := BM) (BN := BN) (I := I) (x := x) (w := w) hBK
    { pids := [p0, p1], sizes := [("N", N), ("I", I), ("O", O)], scalars := [] }
    [("x", x), ("w", w), ("b", b), ("res", res), ("out", o)] rfl rfl rfl rfl
  have hr := accLoop_rep hBK hx hr1
  obtain ⟨t2, h2, hr2⟩ := rep_zipWith_row BinOp.add.eval hr (rep_loadFrom b 0 (p1 * BN) 1 BN)
  obtain ⟨t3, h3, hr3⟩ := rep_zipWith BinOp.add.eval hr2 (rep_loadFrom res (p0 * BM) (p1 * BN) BM BN)
  refine ⟨_, setTile (setTile e "acc" t2) "acc" t3, ?_, ⟨hr3.rows, hr3.cols, hr3.size, fun i j hi hj => by rw [hr3.get i j hi hj]; rfl⟩⟩
  rw [show (Kernels.linearBiasRes BM BN BK).body = accLoop BM BN BK ++
   [.set "acc" (.bin .add (.var "acc") (.load ⟨"b", .lit 0, .mul (.pid 1) (.lit BN), 1, BN⟩)),
    .set "acc" (.bin .add (.var "acc") (.load ⟨"res", .mul (.pid 0) (.lit BM), .mul (.pid 1) (.lit BN), BM, BN⟩)),
    .store ⟨"out", .mul (.pid 0) (.lit BM), .mul (.pid 1) (.lit BN), BM, BN⟩ (.var "acc")] from rfl,
    execList_append, h1]
  simp only [ok_bind']
  rw [execList_cons, exec_set _ _ _ _ t2 (by simp [FExpr.eval, lookup, List.lookup, ht1, IExpr.eval, hp1, h2])]
  simp only [ok_bind']
  rw [execList_cons, exec_set _ _ _ _ t3 (by simp [FExpr.eval, lookup, List.lookup, IExpr.eval, hp1, h3])]
  simp only [ok_bind']
  rw [exec_store_out (o := o) _ _ (by simpa using hp1) (setTile_lookup _ _ _) rfl hr3]
  simp [MemOf.set]

/-- **`linearBiasRelu` computes `relu(x wᵀ + b)`.** -/
theorem linearBiasRelu_run [Exact α] {BM BN BK N I O : Nat} (hBM : 0 < BM) (hBN : 0 < BN) (hBK : 0 < BK)
    (x w b out0 : MatOf α) (hx : x.rows = N ∧ x.cols = I) (hw : w.rows = O ∧ w.cols = I)
    (hb : b.rows = 1 ∧ b.cols = O) (ho : out0.rows = N ∧ out0.cols = O) :
    ∃ out, (Kernels.linearBiasRelu BM BN BK).run
        [.mat x, .mat w, .mat b, .mat out0, .size N, .size I, .size O] =
        .ok [("x", x), ("w", w), ("b", b), ("out", out)] ∧
      (∀ r c, r < N → c < O → out.read r c = linearBiasReluSpec x w b I r c) ∧ out.rows = N ∧ out.cols = O := by
  obtain ⟨out, h, hr, hR, hC⟩ := runGrid_tiled (N := N) (O := O) hBM hBN (Kernels.linearBiasRelu BM BN BK).body
    { pids := [0, 0], sizes := [("N", N), ("I", I), ("O", O)], scalars := [] }
    (fun o => [("x", x), ("w", w), ("b", b), ("out", o)]) (linearBiasReluSpec x w b I)
    (fun p0 p1 o _ _ => linearBiasRelu_program hBK hx.2 p0 p1 o) out0 ho.1 ho.2
  refine ⟨out, ?_, hr, hR, hC⟩
  simp [Kernel.run, Kernels.linearBiasRelu, Kernel.gridFor, IExpr.eval, lookup, List.lookup, hx, hw, hb, ho]
  exact h

/-- **`linearBiasRes` computes `res + (x wᵀ + b)`.** -/
theorem linearBiasRes_run [Exact α] {BM BN BK N I O : Nat} (hBM : 0 < BM) (hBN : 0 < BN) (hBK : 0 < BK)
    (x w b res out0 : MatOf α) (hx : x.rows = N ∧ x.cols = I) (hw : w.rows = O ∧ w.cols = I)
    (hb : b.rows = 1 ∧ b.cols = O) (hres : res.rows = N ∧ res.cols = O) (ho : out0.rows = N ∧ out0.cols = O) :
    ∃ out, (Kernels.linearBiasRes BM BN BK).run
        [.mat x, .mat w, .mat b, .mat res, .mat out0, .size N, .size I, .size O] =
        .ok [("x", x), ("w", w), ("b", b), ("res", res), ("out", out)] ∧
      (∀ r c, r < N → c < O → out.read r c = linearBiasResSpec x w b res I r c) ∧ out.rows = N ∧ out.cols = O := by
  obtain ⟨out, h, hr, hR, hC⟩ := runGrid_tiled (N := N) (O := O) hBM hBN (Kernels.linearBiasRes BM BN BK).body
    { pids := [0, 0], sizes := [("N", N), ("I", I), ("O", O)], scalars := [] }
    (fun o => [("x", x), ("w", w), ("b", b), ("res", res), ("out", o)]) (linearBiasResSpec x w b res I)
    (fun p0 p1 o _ _ => linearBiasRes_program hBK hx.2 p0 p1 o) out0 ho.1 ho.2
  refine ⟨out, ?_, hr, hR, hC⟩
  simp [Kernel.run, Kernels.linearBiasRes, Kernel.gridFor, IExpr.eval, lookup, List.lookup, hx, hw, hb, hres, ho]
  exact h

end TileProof.KernelsExact
