import Ele.Batching

/-!
# Each text is written as if it were alone, and all are finished

`Ele.Batching` lets many requests share one memory. Two things are proved about it, for
every model that satisfies `Model.Lawful`, every lookup rule and every order.

* **Nobody notices the others** (`Reach.alone`): a request that is done got `Request.alone`,
  what it would get by itself, one token at a time. So it does not matter who else was there,
  whose blocks it used, or how often it was paused.
* **Everybody is served** (`Reach.all_done`): after a number of steps that is known beforehand,
  the prompts' tokens and the limits added up, every request is done. So the first claim
  is not about an engine that never finishes.

The first rests on `Sound`, which holds after every step (`Reach.good`): each running job's blocks
have the rows of its own text, no block that is in use is free, and what the index knows is
right. The pass itself needs more, and `Fits` says what: **a block that is written to stands in one
table only, and once** (`fill_spec` shows that `fill` sees to it), so no pass writes over what
another job reads.

What a model must do is in `Model.Lawful`. `Has s b q t` says that in the memory `s`, block `b` has the
rows that belong into block `q` of the text `t`.
-/

namespace Ele.Batching

variable {τ L σ : Type}

/-- What a request gets if it is alone. -/
def Request.alone (r : Request τ L) (after : List τ → L) : List τ := r.write after r.limit []

/-! ## What the model must do -/

/-- Whether a piece writes into block `q` of its table. -/
def Piece.Writes (B : Nat) (p : Piece τ) (q : Nat) : Prop := p.tokens.size ≠ 0 ∧ p.start / B ≤ q

/-- What a pass may rely on. `texts j` is what piece `j`'s blocks have so far. -/
structure Fits (B N : Nat) (Has : Nat → Nat → List τ → Prop) (parts : Array (Piece τ)) (texts : Nat → List τ) : Prop where
  start : ∀ (j : Nat) (p : Piece τ), parts[j]? = some p → p.start = (texts j).length
  room : ∀ (j : Nat) (p : Piece τ), parts[j]? = some p → p.start + p.tokens.size ≤ p.table.size * B
  inside : ∀ (j : Nat) (p : Piece τ) (q b : Nat), parts[j]? = some p → p.table[q]? = some b → b < N
  right : ∀ (j : Nat) (p : Piece τ) (q b : Nat), parts[j]? = some p → p.table[q]? = some b → Has b q (texts j)
  /-- A block that is written to stands nowhere else. -/
  own : ∀ (j : Nat) (p : Piece τ) (q b : Nat), parts[j]? = some p → p.table[q]? = some b → p.Writes B q →
    ∀ (j' : Nat) (p' : Piece τ) (q' : Nat), parts[j']? = some p' → p'.table[q']? = some b → j' = j ∧ q' = q

/-- The laws of a model, for blocks of `B` rows, of which there are `N`. `after t` is its
answer after the text `t`, read alone. -/
structure Model.Lawful (M : Model τ L σ) [Inhabited L] (B N : Nat) (Ok : σ → Prop) (Has : σ → Nat → Nat → List τ → Prop)
    (after : List τ → L) : Prop where
  /-- Rows depend on nothing that comes after them. -/
  before : ∀ s, Prefix.Local B (Has s)
  /-- No rows are easily right. -/
  empty : ∀ s b q t, t.length ≤ q * B → Has s b q t
  copy_ok : ∀ s src dst n, Ok s → src < N → dst < N → src ≠ dst → n ≤ B → Ok (M.copy s src dst n)
  copy_has : ∀ s src dst n q t, Ok s → src < N → dst < N → src ≠ dst → n ≤ B → t.length ≤ q * B + n → Has s src q t →
    Has (M.copy s src dst n) dst q t
  copy_other : ∀ s src dst n b q t, Ok s → src < N → dst < N → src ≠ dst → n ≤ B → b ≠ dst → Has s b q t → Has (M.copy s src dst n) b q t
  pass_ok : ∀ s parts texts, Ok s → Fits B N (Has s) parts texts → Ok (M.pass s parts).2
  /-- Each piece gets the answers it would get alone. -/
  pass_answers : ∀ s parts texts, Ok s → Fits B N (Has s) parts texts → ∀ (j : Nat) (p : Piece τ), parts[j]? = some p → p.answer = true →
    p.tokens.size ≠ 0 → (M.pass s parts).1[j]! = after (texts j ++ p.tokens.toList)
  /-- Its blocks have its new rows too. -/
  pass_has : ∀ s parts texts, Ok s → Fits B N (Has s) parts texts → ∀ (j : Nat) (p : Piece τ) (q b : Nat), parts[j]? = some p → p.table[q]? = some b →
    Has (M.pass s parts).2 b q (texts j ++ p.tokens.toList)
  /-- And no other block has changed. -/
  pass_other : ∀ s parts texts, Ok s → Fits B N (Has s) parts texts → ∀ b,
    (∀ (j : Nat) (p : Piece τ) (q : Nat), parts[j]? = some p → p.table[q]? = some b → ¬ p.Writes B q) → ∀ q t, Has s b q t → Has (M.pass s parts).2 b q t

/-! ## What holds of a job -/

/-- What a job keeps from beginning to end. -/
def Job.key (s : Job τ L) : Nat × Request τ L := (s.id, s.ask)

/-- What was written so far is how the request's own text goes on, and it is not finished. -/
structure Job.Fair (c : Config τ L) (after : List τ → L) (s : Job τ L) : Prop where
  text : ∃ out : List τ, s.text.toList = s.ask.prompt.toList ++ out ∧ out.length < s.ask.limit ∧
    s.ask.write after (s.ask.limit - out.length) out = s.ask.alone after
  prompt : 0 < s.ask.prompt.size
  fits : c.blocksFor s.ask.most ≤ c.blocks

/-- A running job: its blocks have the rows of the first `cached` tokens of its text. -/
structure Job.Placed (c : Config τ L) (Has : Nat → Nat → List τ → Prop) (s : Job τ L) : Prop where
  size : s.table.size = c.blocksFor s.cached
  room : s.cached < s.text.size
  right : ∀ q b, s.table[q]? = some b → Has b q (s.text.toList.take s.cached)

/-- A waiting job has no blocks. -/
structure Job.Away (s : Job τ L) : Prop where
  cached : s.cached = 0
  table : s.table = #[]

/-- All tables of these jobs, one after the other. -/
def tables (js : List (Job τ L)) : List Nat := js.flatMap (·.table.toList)

@[simp] theorem tables_nil : tables ([] : List (Job τ L)) = [] := rfl
@[simp] theorem tables_cons (s : Job τ L) (js) : tables (s :: js) = s.table.toList ++ tables js := rfl
@[simp] theorem tables_append (a b : List (Job τ L)) : tables (a ++ b) = tables a ++ tables b := by simp [tables]

/-- The memory and the pool are right, when `U` is all tables, one after the other. -/
structure Sound (c : Config τ L) (Ok : σ → Prop) (Has : σ → Nat → Nat → List τ → Prop) (store : σ) (P : Blocks τ)
    (U : List Nat) : Prop where
  ok : Ok store
  owns : Blocks.Owns c.blocks U P
  index : Prefix.Holds c.rows (Has store) P.index

/-- A block that may be written to: in one table, once, and nobody will look for it. -/
def Mine (P : Blocks τ) (U : List Nat) (b : Nat) : Prop := U.count b = 1 ∧ P.index.knows b = false

variable {c : Config τ L} {Ok : σ → Prop} {Has : σ → Nat → Nat → List τ → Prop} {after : List τ → L}
  {store : σ} {P : Blocks τ} {U V : List Nat}

theorem blocksFor_zero (hB : 0 < c.rows) : c.blocksFor 0 = 0 := Prefix.blocks_zero hB

theorem blocksFor_mono {m n : Nat} (h : m ≤ n) : c.blocksFor m ≤ c.blocksFor n :=
  Nat.div_le_div_right (by omega)

theorem le_blocksFor (hB : 0 < c.rows) (n : Nat) : n ≤ c.blocksFor n * c.rows := by
  have := Nat.div_add_mod (n + c.rows - 1) c.rows
  have := Nat.mod_lt (n + c.rows - 1) hB
  unfold Config.blocksFor
  rw [Nat.mul_comm]; omega

/-- With a last block that is not full, the blocks are one more than the full ones. -/
theorem blocksFor_part (hB : 0 < c.rows) {n : Nat} (h : n % c.rows ≠ 0) : c.blocksFor n = n / c.rows + 1 := by
  unfold Config.blocksFor
  have := Nat.div_add_mod n c.rows
  have := Nat.mod_lt n hB
  rw [show n + c.rows - 1 = (n % c.rows - 1) + c.rows * (n / c.rows + 1) by rw [Nat.mul_succ]; omega,
    Nat.add_mul_div_left _ _ hB, Nat.div_eq_of_lt (by omega), Nat.zero_add]

theorem blocksFor_full (hB : 0 < c.rows) (k : Nat) : c.blocksFor (k * c.rows) = k := by
  unfold Config.blocksFor
  rw [show k * c.rows + c.rows - 1 = (c.rows - 1) + k * c.rows by omega, Nat.add_mul_div_right _ _ hB,
    Nat.div_eq_of_lt (by omega), Nat.zero_add]

theorem blocksFor_whole (hB : 0 < c.rows) {n : Nat} (h : n % c.rows = 0) : c.blocksFor n = n / c.rows := by
  have := Nat.div_add_mod n c.rows
  conv => lhs; rw [show n = n / c.rows * c.rows by rw [Nat.mul_comm]; omega]
  exact blocksFor_full hB _

theorem Job.Fair.size_le {s : Job τ L} (h : s.Fair c after) : s.text.size ≤ s.ask.most := by
  obtain ⟨out, h1, h2, _⟩ := h.text
  have := congrArg List.length h1
  simp at this
  unfold Request.most; omega

theorem Job.Fair.pos {s : Job τ L} (h : s.Fair c after) : 0 < s.text.size := by
  obtain ⟨out, h1, _⟩ := h.text
  have := congrArg List.length h1
  have := h.prompt
  simp at *; omega

/-! ## The pool -/

theorem Sound.congr (h : Sound c Ok Has store P U) (e : ∀ b, U.count b = V.count b) : Sound c Ok Has store P V :=
  ⟨h.ok, h.owns.congr e, h.index⟩

theorem Sound.touch (h : Sound c Ok Has store P U) (bs : List Nat) :
    Sound c Ok Has store { P with index := P.index.touch bs } U :=
  ⟨h.ok, h.owns.reindex (s := P.stats) (fun b hb => .inl (by rwa [Prefix.touch_knows] at hb))
    (fun b hb => .inl (by rwa [Prefix.touch_knows])), h.index.touch bs⟩

theorem Sound.releases {bs : List Nat} (h : Sound c Ok Has store P (bs ++ U)) : Sound c Ok Has store (P.releases bs) U :=
  ⟨h.ok, h.owns.releases, by rw [Blocks.releases_index]; exact h.index⟩

theorem Sound.shares {bs : List Nat} (h : Sound c Ok Has store P U) (hb : ∀ b ∈ bs, b ∈ U ∨ P.index.knows b = true) :
    Sound c Ok Has store (P.shares bs) (bs ++ U) :=
  ⟨h.ok, h.owns.shares hb, by rw [Blocks.shares_index]; exact h.index⟩

theorem Sound.leave {s : Job τ L} (h : Sound c Ok Has store P (s.table.toList ++ U)) :
    Sound c Ok Has store (leave P s) U := (h.touch _).releases

theorem leave_knows (P : Blocks τ) (s : Job τ L) (b : Nat) : (leave P s).index.knows b = P.index.knows b := by
  rw [Batching.leave, Blocks.releases_index]; exact Prefix.touch_knows _ _ _

/-- What was mine is still mine, if the tables only got fewer. -/
theorem Mine.fewer {P' : Blocks τ} {b : Nat} (h : Mine P U b) (hc : V.count b ≤ U.count b) (hb : b ∈ V)
    (hk : P'.index.knows b = true → P.index.knows b = true) : Mine P' V b := by
  have := List.count_pos_iff.2 hb
  refine ⟨by have := h.1; omega, ?_⟩
  cases e : P'.index.knows b
  · rfl
  · have := hk e; rw [h.2] at this; cases this

/-! ## Looking for a known beginning -/

section
variable [DecidableEq τ]

/-- `s'` is `s`, only further. -/
structure Further (s s' : Job τ L) : Prop where
  key : s'.key = s.key
  text : s'.text = s.text
  cached : s.cached ≤ s'.cached

omit [DecidableEq τ] in
theorem Job.Fair.of {s s' : Job τ L} (h : s.Fair c after) (hk : s'.key = s.key) (ht : s'.text = s.text) : s'.Fair c after := by
  have e : s'.ask = s.ask := congrArg Prod.snd hk
  exact ⟨by rw [ht, e]; exact h.text, by rw [e]; exact h.prompt, by rw [e]; exact h.fits⟩

theorem look_spec (hB : 0 < c.rows) (hR : ∀ s, Prefix.Local c.rows (Has s)) {s : Job τ L}
    (h : Sound c Ok Has store P (s.table.toList ++ V)) (hs : s.Placed c (Has store)) :
    let r := look c P s
    Sound c Ok Has store r.1 (r.2.table.toList ++ V) ∧ r.2.Placed c (Has store) ∧ Further s r.2 := by
  have ⟨a, b, d⟩ := Prefix.find_spec hB (hR store) c.rule h.index (s.text.toList.take (s.text.size - 1))
  unfold look
  generalize P.index.find c.rule c.rows (s.text.toList.take (s.text.size - 1)) = w at a b d
  obtain ⟨bs, n⟩ := w
  simp only at a b d ⊢
  have hr := hs.room
  simp only [List.length_take, Array.length_toList] at a
  split
  · next hn =>
    refine ⟨?_, ⟨by simpa [Config.blocksFor] using b, by simp only; omega, fun q b' hb => ?_⟩, rfl, rfl, by simp only; omega⟩
    · refine Sound.releases (((h.touch bs).shares (bs := bs) fun b' hb => .inr ?_).congr fun b' => ?_)
      · obtain ⟨q, hq⟩ := List.getElem?_of_mem hb
        simp only [Prefix.touch_knows]; exact (d q b' hq).1
      · simp only [List.count_append]; omega
    · have := (d q b' (by simpa using hb)).2
      rwa [List.take_take, Nat.min_eq_left (by omega)] at this
  · exact ⟨h, hs, rfl, rfl, Nat.le_refl _⟩

theorem lookAll_spec (hB : 0 < c.rows) (hR : ∀ s, Prefix.Local c.rows (Has s)) : ∀ {js : List (Job τ L)} {P : Blocks τ}
    {V : List Nat}, Sound c Ok Has store P (tables js ++ V) → (∀ s ∈ js, s.Placed c (Has store) ∧ s.Fair c after) →
    let r := lookAll c P js
    Sound c Ok Has store r.1 (tables r.2 ++ V) ∧ (∀ s ∈ r.2, s.Placed c (Has store) ∧ s.Fair c after) ∧
    r.2.map Job.key = js.map Job.key ∧
    ∀ s rest, js = s :: rest → ∃ s' rest', r.2 = s' :: rest' ∧ Further s s'
  | [], P, V, h, _ => ⟨h, by simp [lookAll], rfl, by simp⟩
  | s :: js, P, V, h, hs => by
    have ⟨p, f⟩ := hs s (by simp)
    have one : let r := if s.cached + 1 < s.text.size then look c P s else (P, s)
        Sound c Ok Has store r.1 (r.2.table.toList ++ (tables js ++ V)) ∧ r.2.Placed c (Has store) ∧ Further s r.2 := by
      have h : Sound c Ok Has store P (s.table.toList ++ (tables js ++ V)) := by simpa using h
      simp only
      split
      · exact look_spec hB hR h p
      · exact ⟨h, p, rfl, rfl, Nat.le_refl _⟩
    simp only [lookAll]
    generalize (if s.cached + 1 < s.text.size then look c P s else (P, s)) = r at one
    obtain ⟨P', s'⟩ := r
    obtain ⟨a, b, d⟩ := one
    have ⟨a', b', d', _⟩ := lookAll_spec hB hR (js := js) (P := P') (V := s'.table.toList ++ V)
      (a.congr fun b => by simp only [List.count_append]; omega) fun s hs' => hs s (by simp [hs'])
    refine ⟨a'.congr fun b => ?_, fun x hx => ?_, ?_, fun x rest e => ?_⟩
    · simp only [tables_cons, List.count_append]; omega
    · rcases List.mem_cons.1 hx with rfl | hx
      · exact ⟨b, f.of d.key d.text⟩
      · exact b' x hx
    · simp only [List.map_cons, d', d.key]
    · cases e; exact ⟨s', _, rfl, d⟩

/-! ## Joining -/

omit [DecidableEq τ] in
theorem eraseIdx_perm : ∀ {l : List (Job τ L)} {i : Nat} (h : i < l.length), (l[i] :: l.eraseIdx i).Perm l
  | _ :: _, 0, _ => .refl _
  | a :: l, i + 1, h => (List.Perm.swap a _ _).trans ((eraseIdx_perm (l := l) (by simpa using h)).cons a)

theorem admit_spec (hB : 0 < c.rows) (hR : ∀ s, Prefix.Local c.rows (Has s)) : ∀ (fuel : Nat) {P : Blocks τ}
    {run wait : List (Job τ L)}, Sound c Ok Has store P (tables run) → (∀ s ∈ run, s.Placed c (Has store) ∧ s.Fair c after) →
    (∀ s ∈ wait, s.Away ∧ s.Fair c after) →
    let r := admit c fuel P run wait
    Sound c Ok Has store r.1 (tables r.2.1) ∧ (∀ s ∈ r.2.1, s.Placed c (Has store) ∧ s.Fair c after) ∧
    (∀ s ∈ r.2.2, s.Away ∧ s.Fair c after) ∧ ((r.2.1 ++ r.2.2).map Job.key).Perm ((run ++ wait).map Job.key) ∧
    ∃ more, r.2.1 = run ++ more
  | 0, P, run, wait, h, hr, hw => ⟨h, hr, hw, .refl _, [], by simp [admit]⟩
  | fuel + 1, P, run, wait, h, hr, hw => by
    have same : Sound c Ok Has store P (tables run) ∧ (∀ s ∈ run, s.Placed c (Has store) ∧ s.Fair c after) ∧
        (∀ s ∈ wait, s.Away ∧ s.Fair c after) ∧ ((run ++ wait).map Job.key).Perm ((run ++ wait).map Job.key) ∧
        ∃ more, run = run ++ more := ⟨h, hr, hw, .refl _, [], by simp⟩
    simp only [admit]
    split
    · split
      · exact same
      · next s hs =>
        generalize min (c.order _ wait) (wait.length - 1) = i at hs
        have hm := List.mem_of_getElem? hs
        have ⟨aw, f⟩ := hw s hm
        have pl : s.Placed c (Has store) :=
          ⟨by rw [aw.table, aw.cached, blocksFor_zero hB]; rfl, by rw [aw.cached]; exact f.pos, by simp [aw.table]⟩
        have ⟨a, b, d⟩ := look_spec (Ok := Ok) (P := P) (V := tables run) hB hR (by simpa [aw.table] using h) pl
        generalize look c P s = r at a b d
        obtain ⟨P', s'⟩ := r
        simp only at a b d ⊢
        split
        · have ⟨h1, h2, h3, h4, more, h5⟩ := admit_spec hB hR fuel (P := P') (run := run ++ [s']) (wait := wait.eraseIdx i)
            (a.congr fun b => by simp only [tables_append, tables_cons, tables_nil, List.count_append]; simp; omega)
            (fun x hx => by
              rcases List.mem_append.1 hx with hx | hx
              · exact hr x hx
              · obtain rfl : x = s' := by simpa using hx
                exact ⟨b, f.of d.key d.text⟩)
            (fun x hx => hw x (List.mem_of_mem_eraseIdx hx))
          refine ⟨h1, h2, h3, h4.trans ?_, [s'] ++ more, by rw [h5]; simp⟩
          simp only [List.map_append, List.map_cons, List.map_nil, d.key, List.append_assoc]
          refine List.Perm.append_left _ ?_
          have hi : i < wait.length := (List.getElem?_eq_some_iff.1 hs).1
          have hg : wait[i] = s := (List.getElem?_eq_some_iff.1 hs).2
          have := (eraseIdx_perm hi).map Job.key
          rw [hg] at this
          simpa using this
        · exact ⟨a.leave, hr, hw, .refl _, [], by simp⟩
    · exact same
end

/-! ## Handing out blocks -/

/-- A job that is ready to read `n` tokens. -/
structure Ready (c : Config τ L) (Has : Nat → Nat → List τ → Prop) (after : List τ → L) (P : Blocks τ) (U : List Nat)
    (s : Job τ L) (n : Nat) : Prop where
  size : s.table.size = c.blocksFor (s.cached + n)
  upto : s.cached + n ≤ s.text.size
  room : s.cached < s.text.size
  right : ∀ q b, s.table[q]? = some b → Has b q (s.text.toList.take s.cached)
  /-- **The blocks it writes to are its own.** -/
  own : n ≠ 0 → ∀ q b, s.table[q]? = some b → s.cached / c.rows ≤ q → Mine P U b
  fair : s.Fair c after

/-- The job whose turn it is. With `own`, its last block may still be shared; `k` blocks are missing. -/
structure Half (c : Config τ L) (Has : Nat → Nat → List τ → Prop) (after : List τ → L) (P : Blocks τ) (U : List Nat)
    (s : Job τ L) (n : Nat) (own : Bool) (k : Nat) : Prop where
  size : s.table.size + k = c.blocksFor (s.cached + n)
  base : c.blocksFor s.cached ≤ s.table.size
  last : own = true → s.table.size = c.blocksFor s.cached ∧ s.cached % c.rows ≠ 0
  upto : s.cached + n ≤ s.text.size
  room : s.cached < s.text.size
  right : ∀ q b, s.table[q]? = some b → Has b q (s.text.toList.take s.cached)
  own : n ≠ 0 → ∀ q b, s.table[q]? = some b → (if own then c.blocksFor s.cached else s.cached / c.rows) ≤ q → Mine P U b
  fair : s.Fair c after

theorem share_le {s : Job τ L} (h : s.cached < s.text.size) (left : Nat) : s.cached + share s left ≤ s.text.size := by
  unfold share; split <;> omega

theorem half_start (hB : 0 < c.rows) {Has : Nat → Nat → List τ → Prop} {s : Job τ L} (h : s.Placed c Has) (f : s.Fair c after)
    (left : Nat) :
    let n := share s left
    Half c Has after P U s n (joins c s n) (missing c s n) := by
  intro n
  have hm : c.blocksFor s.cached ≤ c.blocksFor (s.cached + n) := blocksFor_mono (by omega)
  refine ⟨by rw [missing, h.size]; omega, by rw [h.size]; exact Nat.le_refl _, fun hj => ⟨h.size, ?_⟩, share_le h.room left,
    h.room, h.right, fun hn q b hb hq => ?_, f⟩
  · simp only [joins, Bool.and_eq_true, bne_iff_ne] at hj; exact hj.1
  · exfalso
    have hlt := (Array.getElem?_eq_some_iff.1 hb).1
    rw [h.size] at hlt
    split at hq
    · omega
    · next hj =>
      have : s.cached % c.rows = 0 := by
        simp only [joins, Bool.and_eq_true, bne_iff_ne, not_and, Decidable.not_not] at hj
        apply Classical.byContradiction
        intro h0; exact hn (hj h0)
      rw [blocksFor_whole hB this] at hlt; omega

theorem mem_tables {js : List (Job τ L)} {s : Job τ L} {q b : Nat} (hs : s ∈ js) (h : s.table[q]? = some b) : b ∈ tables js :=
  List.mem_flatMap.2 ⟨s, hs, by simpa using Array.mem_of_getElem? h⟩

theorem Ready.mono {Has Has' : Nat → Nat → List τ → Prop} {P P' : Blocks τ} {U U' : List Nat} {s : Job τ L} {n : Nat}
    (h : Ready c Has after P U s n) (h1 : ∀ (q b : Nat) (t : List τ), s.table[q]? = some b → Has b q t → Has' b q t)
    (h2 : ∀ (q b : Nat), s.table[q]? = some b → Mine P U b → Mine P' U' b) : Ready c Has' after P' U' s n :=
  { h with right := fun q b hb => h1 q b _ hb (h.right q b hb), own := fun hn q b hb hq => h2 q b hb (h.own hn q b hb hq) }

/-- What is true while `fill` runs. `f.ready` have their blocks, `s` is getting its, and `rest` have not begun. -/
structure Going (c : Config τ L) (Ok : σ → Prop) (Has : σ → Nat → Nat → List τ → Prop) (after : List τ → L)
    (f : Filling τ L σ) (s : Job τ L) (n : Nat) (own : Bool) (k : Nat) (rest : List (Job τ L)) : Prop where
  sound : Sound c Ok Has f.store f.pool (tables (f.ready.map (·.1)) ++ tables (s :: rest))
  ready : ∀ x ∈ f.ready, Ready c (Has f.store) after f.pool (tables (f.ready.map (·.1)) ++ tables (s :: rest)) x.1 x.2
  half : Half c (Has f.store) after f.pool (tables (f.ready.map (·.1)) ++ tables (s :: rest)) s n own k
  rest : ∀ x ∈ rest, x.Placed c (Has f.store) ∧ x.Fair c after
  waiting : ∀ x ∈ f.waiting, x.Away ∧ x.Fair c after

/-- What `fill` leaves. -/
structure Filled (c : Config τ L) (Ok : σ → Prop) (Has : σ → Nat → Nat → List τ → Prop) (after : List τ → L)
    (f : Filling τ L σ) : Prop where
  sound : Sound c Ok Has f.store f.pool (tables (f.ready.map (·.1)))
  ready : ∀ x ∈ f.ready, Ready c (Has f.store) after f.pool (tables (f.ready.map (·.1))) x.1 x.2
  waiting : ∀ x ∈ f.waiting, x.Away ∧ x.Fair c after

theorem Job.Fair.paused {s : Job τ L} (h : s.Fair c after) : s.paused.Away ∧ s.paused.Fair c after :=
  ⟨⟨rfl, rfl⟩, h.of rfl rfl⟩

/-- One more block, that nobody had. -/
theorem Going.push (hB : 0 < c.rows) {M : Model τ L σ} [Inhabited L] (hM : M.Lawful c.rows c.blocks Ok Has after)
    {f : Filling τ L σ} {s : Job τ L} {n k : Nat} {rest : List (Job τ L)} (h : Going c Ok Has after f s n false (k + 1) rest)
    {b : Nat} {P : Blocks τ} (e : f.pool.take = some (b, P)) :
    Going c Ok Has after { f with pool := P } { s with table := s.table.push b } n false k rest := by
  have ⟨_, hbU, hbk, ho, hi⟩ := h.sound.owns.take e
  have hU : ∀ x, (b :: (tables (f.ready.map (·.1)) ++ tables (s :: rest))).count x =
      (tables (f.ready.map (·.1)) ++ tables ({ s with table := s.table.push b } :: rest)).count x := fun x => by
    simp only [tables_cons, List.count_cons, List.count_append, Array.toList_push, List.count_nil]; omega
  have kn : ∀ x, P.index.knows x = true → f.pool.index.knows x = true := fun x hx => by
    rcases hi with hi | hi
    · rwa [hi] at hx
    · rw [hi, Prefix.forget_knows, Bool.and_eq_true] at hx; exact hx.1
  have mine : ∀ x, x ∈ tables (f.ready.map (·.1)) ++ tables (s :: rest) →
      Mine f.pool (tables (f.ready.map (·.1)) ++ tables (s :: rest)) x →
      Mine P (tables (f.ready.map (·.1)) ++ tables ({ s with table := s.table.push b } :: rest)) x := fun x hx hm => by
    refine ⟨?_, ?_⟩
    · rw [← hU, List.count_cons_of_ne (fun e => hbU (by rw [e]; exact hx))]; exact hm.1
    · cases hk : P.index.knows x
      · rfl
      · have := kn x hk; rw [hm.2] at this; cases this
  refine ⟨⟨h.sound.ok, ho.congr hU, ?_⟩, fun x hx => ?_, ?_, h.rest, h.waiting⟩
  · rcases hi with hi | hi <;> simp only [hi]
    · exact h.sound.index
    · exact h.sound.index.forget b
  · exact (h.ready x hx).mono (fun _ _ _ _ h => h) fun q b' hb' =>
      mine b' (List.mem_append_left _ (mem_tables (List.mem_map.2 ⟨x, hx, rfl⟩) hb'))
  · have hh := h.half
    have hsz := hh.size
    have hbase := hh.base
    refine ⟨by simp only [Array.size_push]; omega, by simp only [Array.size_push]; omega, by simp, hh.upto, hh.room, fun q b' hb' => ?_,
      fun hn q b' hb' hq => ?_, hh.fair.of rfl rfl⟩
    · simp only [Array.getElem?_push] at hb'
      split at hb'
      · next hq =>
        subst hq
        refine hM.empty _ _ _ _ ?_
        have := le_blocksFor hB s.cached
        have := Nat.mul_le_mul_right c.rows hbase
        simp only [List.length_take]; omega
      · exact hh.right q b' hb'
    · simp only [Array.getElem?_push] at hb'
      split at hb'
      · cases hb'
        refine ⟨by rw [← hU, List.count_cons_self, List.count_eq_zero.2 hbU], hbk⟩
      · exact mine b' (List.mem_append_right _ (by simpa using .inl (Array.mem_of_getElem? hb'))) (hh.own hn q b' hb' hq)

/-- The job that joined last goes. -/
theorem Going.drop {f : Filling τ L σ} {s : Job τ L} {n k : Nat} {own : Bool} {rest : List (Job τ L)} {last : Job τ L}
    (h : Going c Ok Has after f s n own k (rest ++ [last])) : Going c Ok Has after (f.pause last) s n own k rest := by
  have hU : ∀ x, (tables (f.ready.map (·.1)) ++ tables (s :: (rest ++ [last]))).count x =
      (last.table.toList ++ (tables (f.ready.map (·.1)) ++ tables (s :: rest))).count x := fun x => by
    simp only [tables_cons, tables_append, tables_nil, List.count_append, List.count_nil]; omega
  have mine : ∀ x, x ∈ tables (f.ready.map (·.1)) ++ tables (s :: rest) →
      Mine f.pool (tables (f.ready.map (·.1)) ++ tables (s :: (rest ++ [last]))) x →
      Mine (f.pause last).pool (tables (f.ready.map (·.1)) ++ tables (s :: rest)) x := fun x hx hm =>
    hm.fewer (by rw [hU]; simp only [List.count_append]; omega) hx (by simp only [Filling.pause]; rw [leave_knows]; exact id)
  refine ⟨(h.sound.congr hU).leave, fun x hx => ?_, ?_, fun x hx => h.rest x (by simp [hx]), fun x hx => ?_⟩
  · exact (h.ready x hx).mono (fun _ _ _ _ h => h) fun q b' hb' =>
      mine b' (List.mem_append_left _ (mem_tables (List.mem_map.2 ⟨x, hx, rfl⟩) hb'))
  · have hh := h.half
    refine { hh with own := fun hn q b hb hq => ?_ }
    exact mine b (List.mem_append_right _ (by simpa using .inl (Array.mem_of_getElem? hb))) (hh.own hn q b hb hq)
  · rcases List.mem_cons.1 hx with rfl | hx
    · exact (h.rest last (by simp)).2.paused
    · exact h.waiting x hx

/-- The job itself goes. -/
theorem Going.stop {f : Filling τ L σ} {s : Job τ L} {n k : Nat} {own : Bool} (h : Going c Ok Has after f s n own k []) :
    Filled c Ok Has after (f.pause s) := by
  have hU : ∀ x, (tables (f.ready.map (·.1)) ++ tables [s]).count x =
      (s.table.toList ++ tables (f.ready.map (·.1))).count x := fun x => by
    simp only [tables_cons, tables_nil, List.count_append, List.count_nil]; omega
  refine ⟨(h.sound.congr hU).leave, fun x hx => ?_, fun x hx => ?_⟩
  · refine (h.ready x hx).mono (fun _ _ _ _ h => h) fun q b hb hm => ?_
    exact hm.fewer (by rw [hU]; simp only [Filling.pause, List.count_append]; omega) (mem_tables (List.mem_map.2 ⟨x, hx, rfl⟩) hb)
      (by simp only [Filling.pause]; rw [leave_knows]; exact id)
  · rcases List.mem_cons.1 hx with rfl | hx
    · exact h.half.fair.paused
    · exact h.waiting x hx

/-- Its last block is its own from now on: it was already, or it gets a copy, or the index forgets it. -/
theorem Going.owned (hB : 0 < c.rows) {M : Model τ L σ} [Inhabited L] (hM : M.Lawful c.rows c.blocks Ok Has after)
    {f : Filling τ L σ} {s : Job τ L} {n k : Nat} {rest : List (Job τ L)} (h : Going c Ok Has after f s n true k rest)
    {copy : Option (Nat × Nat × Nat)} {P : Blocks τ} {s' : Job τ L} (e : ownLast c f.pool s = some (copy, P, s')) :
    Going c Ok Has after { f with store := M.copied f.store copy, pool := P } s' n false k rest ∧
    s'.key = s.key ∧ s'.text = s.text ∧ s'.cached = s.cached := by
  have hh := h.half
  obtain ⟨hsz, hpart⟩ := hh.last rfl
  have hq := blocksFor_part hB hpart
  -- The last block and the others.
  obtain ⟨tb, b, htb⟩ : ∃ (tb : Array Nat) (b : Nat), s.table = tb.push b := by
    have : 0 < s.table.size := by rw [hsz, hq]; exact Nat.succ_pos _
    exact ⟨s.table.pop, s.table.back!, Array.eq_push_pop_back!_of_size_ne_zero (by omega)⟩
  have htq : tb.size = s.cached / c.rows := by rw [htb] at hsz; simp at hsz; omega
  have hlast : ∀ q b', s.table[q]? = some b' → s.cached / c.rows ≤ q → b' = b := fun q b' hb' hq' => by
    have := (Array.getElem?_eq_some_iff.1 hb').1
    rw [htb] at hb' this
    simp only [Array.size_push] at this
    rw [show q = tb.size by omega] at hb'
    simpa using hb'.symm
  have hbU : b ∈ tables (f.ready.map (·.1)) ++ tables (s :: rest) := by simp [htb]
  have hbN := h.sound.owns.used b hbU
  have hcount := h.sound.owns.count b hbN
  have hback : s.table.back! = b := by simp [htb]
  unfold ownLast at e
  simp only [hback] at e
  split at e
  · next hc =>
    cases e
    refine ⟨⟨h.sound, h.ready, ?_, h.rest, h.waiting⟩, rfl, rfl, rfl⟩
    refine { hh with last := by simp, own := fun hn q b' hb' hq' => ?_ }
    simp only [Bool.false_eq_true, ite_false] at hq'
    rw [hlast q b' hb' hq']; exact ⟨hcount ▸ hc.1, hc.2⟩
  · split at e
    · next b' P' ht =>
      cases e
      have ⟨hb'N, hb'U, hb'k, ho, hi⟩ := h.sound.owns.take ht
      have hne : b' ≠ b := fun e => hb'U (e ▸ hbU)
      let s' : Job τ L := { s with table := s.table.pop.push b' }
      have hpop : s.table.pop = tb := by simp [htb]
      have hU : ∀ x, (b' :: (tables (f.ready.map (·.1)) ++ tables (s :: rest))).count x =
          (b :: (tables (f.ready.map (·.1)) ++ tables (s' :: rest))).count x := fun x => by
        simp only [s', tables_cons, htb, Array.pop_push, List.count_cons, List.count_append, Array.toList_push, List.count_nil]; omega
      have kn : ∀ x, P'.index.knows x = true → f.pool.index.knows x = true := fun x hx => by
        rcases hi with hi | hi
        · rwa [hi] at hx
        · rw [hi, Prefix.forget_knows, Bool.and_eq_true] at hx; exact hx.1
      have hix : Prefix.Holds c.rows (Has f.store) P'.index := by
        rcases hi with hi | hi <;> simp only [hi]
        · exact h.sound.index
        · exact h.sound.index.forget b'
      have hn : s.cached % c.rows ≤ c.rows := Nat.le_of_lt (Nat.mod_lt _ hB)
      have other : ∀ x q t, x ≠ b' → Has f.store x q t → Has (M.copy f.store b b' (s.cached % c.rows)) x q t :=
        fun x q t hx => hM.copy_other _ _ _ _ _ _ _ h.sound.ok hbN hb'N (Ne.symm hne) hn hx
      have cnt : ∀ x, x ≠ b' → (tables (f.ready.map (·.1)) ++ tables (s' :: rest)).count x ≤
          (tables (f.ready.map (·.1)) ++ tables (s :: rest)).count x := fun x hx => by
        have := hU x
        simp only [List.count_cons, beq_iff_eq, Ne.symm hx, ite_false] at this
        split at this <;> omega
      have inU : ∀ x ∈ f.ready, ∀ (q b'' : Nat), x.1.table[q]? = some b'' → b'' ∈ tables (f.ready.map (·.1)) := fun x hx q b'' hb'' =>
        mem_tables (List.mem_map.2 ⟨x, hx, rfl⟩) hb''
      refine ⟨⟨⟨hM.copy_ok _ _ _ _ h.sound.ok hbN hb'N (Ne.symm hne) hn, Blocks.Owns.release (((ho.congr hU).reindex (x := P'.index)
          (s := _) (fun _ h => .inl h) (fun _ h => .inl h))), ?_⟩, fun x hx => ?_, ?_, fun x hx => ?_, h.waiting⟩, rfl, rfl, rfl⟩
      · rw [Blocks.release_index]
        exact hix.mono fun x q t hx => other x q t fun e => by rw [e, hb'k] at hx; cases hx
      · refine (h.ready x hx).mono (fun q b'' t hb'' => other b'' q t fun e => ?_) fun q b'' hb'' hm => ?_
        · exact hb'U (e ▸ List.mem_append_left _ (inU x hx q b'' hb''))
        · refine hm.fewer (cnt _ fun e => hb'U (e ▸ List.mem_append_left _ (inU x hx q b'' hb''))) (List.mem_append_left _ (inU x hx q b'' hb'')) ?_
          rw [Blocks.release_index]; exact kn b''
      · refine ⟨by simp only [Array.size_push, Array.size_pop]; have := hh.size; omega,
          by simp only [Array.size_push, Array.size_pop]; omega, by simp, hh.upto, hh.room, fun q x hx => ?_, fun hn' q x hx hq' => ?_,
          hh.fair.of rfl rfl⟩
        · simp only [hpop, Array.getElem?_push] at hx
          split at hx
          · next hqe =>
            cases hx; subst hqe
            have hr := hh.right tb.size b (by simp [htb])
            refine hM.copy_has _ _ _ _ _ _ h.sound.ok hbN hb'N (Ne.symm hne) hn ?_ hr
            have := Nat.div_add_mod s.cached c.rows
            show (s.text.toList.take s.cached).length ≤ _
            rw [htq, List.length_take, Nat.mul_comm (s.cached / c.rows)]; omega
          · next hqe =>
            have hx' : s.table[q]? = some x := by simpa [htb, Array.getElem?_push, hqe] using hx
            refine other x _ _ (fun e => hb'U ?_) (hh.right q x hx')
            rw [← e]; exact List.mem_append_right _ (by simpa using .inl (Array.mem_of_getElem? hx'))
        · simp only [Bool.false_eq_true, ite_false] at hq'
          have hxe : x = b' := by
            have := (Array.getElem?_eq_some_iff.1 hx).1
            simp only [hpop, Array.size_push] at this
            simp only [hpop] at hx
            rw [show q = tb.size by omega] at hx
            simpa using hx.symm
          subst hxe
          refine ⟨?_, by rw [Blocks.release_index]; exact hb'k⟩
          have := hU x
          simp only [List.count_cons, beq_self_eq_true, ite_true, beq_iff_eq, Ne.symm hne, ite_false] at this
          rw [List.count_eq_zero.2 hb'U] at this
          simpa [s'] using this.symm
      · have ⟨a, d⟩ := h.rest x hx
        refine ⟨{ a with right := fun q b'' hb'' => other b'' q _ (fun e => hb'U ?_) (a.right q b'' hb'') }, d⟩
        rw [← e]
        exact List.mem_append_right _ (by rw [tables_cons]; exact List.mem_append_right _ (mem_tables hx hb''))
    · next ht =>
      split at e
      · next hc =>
        cases e
        have mine : ∀ x, Mine f.pool (tables (f.ready.map (·.1)) ++ tables (s :: rest)) x →
            Mine { f.pool with index := f.pool.index.forget b } (tables (f.ready.map (·.1)) ++ tables (s :: rest)) x := fun x hm =>
          ⟨hm.1, by simp only [Prefix.forget_knows, hm.2, Bool.false_and]⟩
        refine ⟨⟨⟨h.sound.ok, h.sound.owns.reindex (s := f.pool.stats) (fun x hx => ?_) (fun x hx => ?_), h.sound.index.forget b⟩, fun x hx =>
          (h.ready x hx).mono (fun _ _ _ _ h => h) fun _ b' _ => mine b', ?_, h.rest, h.waiting⟩, rfl, rfl, rfl⟩
        · rw [Prefix.forget_knows, Bool.and_eq_true] at hx; exact .inl hx.1
        · by_cases hxb : b = x
          · subst hxb; exact .inr hbU
          · exact .inl (by rw [Prefix.forget_knows, hx]; simpa using hxb)
        · refine { hh with last := by simp, own := fun hn q b' hb' hq' => ?_ }
          simp only [Bool.false_eq_true, ite_false] at hq'
          rw [hlast q b' hb' hq']; exact ⟨hcount ▸ hc, by simp [Prefix.forget_knows]⟩
      · cases e

/-- A job that runs alone always gets its blocks: `take` finds one, or the last block is its own already. -/
theorem Going.never {f : Filling τ L σ} {s : Job τ L} {n k : Nat} {own : Bool} (hB : 0 < c.rows)
    (h : Going c Ok Has after f s n own k []) (hr : f.ready = []) :
    (own = false → 0 < k → f.pool.take ≠ none) ∧ (own = true → ownLast c f.pool s ≠ none) := by
  have hU : tables (f.ready.map (·.1)) ++ tables [s] = s.table.toList := by simp [hr]
  have ho := h.sound.owns
  rw [hU] at ho
  have hh := h.half
  have hmost : c.blocksFor (s.cached + n) ≤ c.blocks :=
    Nat.le_trans (blocksFor_mono (Nat.le_trans hh.upto hh.fair.size_le)) hh.fair.fits
  have hsz := hh.size
  refine ⟨fun _ hk e => ?_, fun hown e => ?_⟩
  · obtain ⟨b, P', e'⟩ := ho.takes (by simp; omega)
    rw [e] at e'; cases e'
  · obtain ⟨h1, h2⟩ := hh.last hown
    rw [blocksFor_part hB h2] at h1
    have hb : s.table.back! ∈ s.table.toList := by
      have : 0 < s.table.size := by rw [h1]; exact Nat.succ_pos _
      rw [Array.back!, getElem!_pos _ _ (by omega)]; simp
    unfold ownLast at e
    simp only at e
    split at e
    · cases e
    · split at e
      · cases e
      · next ht => rw [ite_eq_left (ho.full_once ht (by simp; omega) hb)] at e; cases e

/-- **`fill`**: at the end every job that is ready has its blocks, and those it writes to stand
nowhere else. No job is lost. The job that joined first is always among the ready ones, unless
others were ready before. -/
theorem fill_spec (hB : 0 < c.rows) {M : Model τ L σ} [Inhabited L] (hM : M.Lawful c.rows c.blocks Ok Has after)
    (f : Filling τ L σ) (s : Job τ L) (n : Nat) (own : Bool) (k left : Nat) (rest : List (Job τ L))
    (h : Going c Ok Has after f s n own k rest) :
    let f' := fill c M f s n own k left rest
    Filled c Ok Has after f' ∧
    ((f'.ready.map (·.1) ++ f'.waiting).map Job.key).Perm ((f.ready.map (·.1) ++ (s :: rest) ++ f.waiting).map Job.key) ∧
    (∃ l, f'.ready = f.ready ++ l) ∧
    (f.ready = [] → ∃ s' l, f'.ready = (s', n) :: l ∧ s'.key = s.key ∧ s'.text = s.text ∧ s'.cached = s.cached) := by
  have pausedPerm : ∀ (r : List (Job τ L)) (l : Job τ L), ((f.ready.map (·.1) ++ (s :: r) ++ l.paused :: f.waiting).map Job.key).Perm
      ((f.ready.map (·.1) ++ (s :: (r ++ [l])) ++ f.waiting).map Job.key) := fun r l => by
    simp only [List.map_append, List.map_cons, List.append_assoc, List.cons_append, List.nil_append]
    exact .refl _
  have stopPerm : (((f.pause s).ready.map (·.1) ++ (f.pause s).waiting).map Job.key).Perm
      ((f.ready.map (·.1) ++ [s] ++ f.waiting).map Job.key) := by
    simp only [Filling.pause, List.map_append, List.map_cons, List.append_assoc, List.cons_append, List.nil_append]
    exact .refl _
  cases hown : own with
  | false =>
   cases hk : k with
   | zero =>
    rw [hown, hk] at h
    rw [fill.eq_def]; simp only
    have ready : ∀ x ∈ f.ready ++ [(s, n)], Ready c (Has f.store) after f.pool
        (tables (f.ready.map (·.1)) ++ tables (s :: rest)) x.1 x.2 := fun x hx => by
      rcases List.mem_append.1 hx with hx | hx
      · exact h.ready x hx
      · obtain rfl : x = (s, n) := by simpa using hx
        have hh := h.half
        exact ⟨by simpa using hh.size, hh.upto, hh.room, hh.right, fun hn q b hb hq => hh.own hn q b hb (by simpa using hq), hh.fair⟩
    have hU : ∀ rest, tables ((f.ready ++ [(s, n)]).map (·.1)) ++ tables rest = tables (f.ready.map (·.1)) ++ tables (s :: rest) :=
      fun rest => by simp
    cases hrest : rest with
    | nil =>
      rw [hrest] at ready
      refine ⟨⟨?_, fun x hx => ?_, h.waiting⟩, by simp only [List.map_append, List.map_cons, List.map_nil]; exact .refl _, ⟨_, rfl⟩,
        fun hr => ⟨s, [], by simp [hr], rfl, rfl, rfl⟩⟩
      · have := h.sound; rw [hrest, ← hU] at this; simpa using this
      · have := ready x hx; rw [← hU] at this; simpa using this
    | cons s₂ js =>
      have h₂ := h
      rw [hrest] at h₂ ready
      have ⟨p, fr⟩ := h₂.rest s₂ (by simp)
      have ⟨a, b, d, _⟩ := fill_spec hB hM { f with ready := f.ready ++ [(s, n)] } s₂ (share s₂ left) (joins c s₂ (share s₂ left))
        (missing c s₂ (share s₂ left)) (leftAfter s₂ left) js
        ⟨by rw [hU]; exact h₂.sound, by rw [hU]; exact ready, half_start hB p fr left, fun x hx => h₂.rest x (by simp [hx]), h.waiting⟩
      refine ⟨a, b.trans (by simp only [List.map_append, List.map_cons, List.map_nil, List.append_assoc, List.cons_append, List.nil_append]; exact .refl _), ?_, fun hr => ?_⟩
      · obtain ⟨l, hl⟩ := d; exact ⟨_, by rw [hl, List.append_assoc]⟩
      · obtain ⟨l, hl⟩ := d; exact ⟨s, l, by rw [hl]; simp [hr], rfl, rfl, rfl⟩
   | succ k' =>
    rw [hown, hk] at h
    rw [fill.eq_def]; simp only
    split
    · next b P ht =>
      have ⟨a, b, d, e⟩ := fill_spec hB hM _ _ n false k' left rest (h.push hB hM ht)
      exact ⟨a, b.trans (by simp only [List.map_append, List.map_cons]; exact .refl _), d, e⟩
    · next ht =>
      split
      · next hr =>
        subst hr
        exact ⟨h.stop, stopPerm, ⟨[], by simp [Filling.pause]⟩, fun hr => absurd ht ((h.never hB hr).1 rfl (Nat.succ_pos _))⟩
      · next hr =>
        have hl : rest = rest.dropLast ++ [rest.getLast?.getD s] := by
          rw [List.getLast?_eq_some_getLast hr]; exact (List.dropLast_concat_getLast hr).symm
        have h' := h; rw [hl] at h'
        have ⟨a, b, d, e⟩ := fill_spec hB hM _ s n false (k' + 1) left rest.dropLast h'.drop
        refine ⟨a, b.trans ?_, d, e⟩
        have := pausedPerm rest.dropLast (rest.getLast?.getD s)
        rwa [← hl] at this
  | true =>
    rw [hown] at h
    rw [fill.eq_def]; simp only
    obtain ⟨store, pool, ready, waiting⟩ := f
    simp only
    split
    · next copy P s' ht =>
      have ⟨g, e1, e2, e3⟩ := h.owned hB hM ht
      have ⟨a, b, d, e⟩ := fill_spec hB hM _ s' n false k left rest g
      refine ⟨a, b.trans (by simp only [List.map_append, List.map_cons, e1]; exact .refl _), d, fun hr => ?_⟩
      obtain ⟨s₂, l, h1, h2, h3, h4⟩ := e hr
      exact ⟨s₂, l, h1, h2.trans e1, h3.trans e2, h4.trans e3⟩
    · next ht =>
      split
      · next hr =>
        subst hr
        exact ⟨h.stop, stopPerm, ⟨[], by simp [Filling.pause]⟩, fun hr => absurd ht ((h.never hB hr).2 rfl)⟩
      · next hr =>
        have hl : rest = rest.dropLast ++ [rest.getLast?.getD s] := by
          rw [List.getLast?_eq_some_getLast hr]; exact (List.dropLast_concat_getLast hr).symm
        have h' := h; rw [hl] at h'
        have ⟨a, b, d, e⟩ := fill_spec hB hM _ s n true k left rest.dropLast h'.drop
        refine ⟨a, b.trans ?_, d, e⟩
        have := pausedPerm rest.dropLast (rest.getLast?.getD s)
        rwa [← hl] at this
termination_by (rest.length, k + own.toNat)
decreasing_by
  all_goals simp_wf
  all_goals first
    | (rw [hrest]; apply Prod.Lex.left; simp; done)
    | (apply Prod.Lex.left; have : 0 < rest.length := List.length_pos_iff.2 (by assumption); omega)
    | (rw [hown, hk]; apply Prod.Lex.right; simp; done)
    | (rw [hown]; apply Prod.Lex.right; simp)

/-! ## The pass -/

theorem once_list : ∀ {l : List Nat} {q q' b : Nat}, l.count b ≤ 1 → l[q]? = some b → l[q']? = some b → q = q'
  | [], _, _, _, _, h, _ => by simp at h
  | a :: l, q, q', b, hc, h, h' => by
    have pos : ∀ {i : Nat}, l[i]? = some b → 0 < l.count b := fun h => List.count_pos_iff.2 (List.mem_of_getElem? h)
    rw [List.count_cons] at hc
    match q, q' with
    | 0, 0 => rfl
    | 0, q' + 1 =>
      simp at h h'; have := pos h'; simp [h] at hc; omega
    | q + 1, 0 =>
      simp at h h'; have := pos h; simp [h'] at hc; omega
    | q + 1, q' + 1 =>
      simp at h h'
      rw [once_list (by omega) h h']

/-- A block that is counted once is in one table, in one place. -/
theorem once_tables : ∀ {js : List (Job τ L)} {j j' q q' b : Nat} {s s' : Job τ L}, (tables js).count b ≤ 1 →
    js[j]? = some s → s.table[q]? = some b → js[j']? = some s' → s'.table[q']? = some b → j = j' ∧ q = q'
  | [], _, _, _, _, _, _, _, _, h, _, _, _ => by simp at h
  | a :: js, j, j', q, q', b, s, s', hc, h, ht, h', ht' => by
    have pos : ∀ {i q : Nat} {x : Job τ L}, js[i]? = some x → x.table[q]? = some b → 0 < (tables js).count b := fun h h2 =>
      List.count_pos_iff.2 (mem_tables (List.mem_of_getElem? h) h2)
    have mem : ∀ {q : Nat}, a.table[q]? = some b → 0 < a.table.toList.count b := fun h =>
      List.count_pos_iff.2 (by simpa using Array.mem_of_getElem? h)
    simp only [tables_cons, List.count_append] at hc
    match j, j' with
    | 0, 0 =>
      simp at h h'; subst h; subst h'
      exact ⟨rfl, once_list (l := a.table.toList) (b := b) (by omega) (by simpa using ht) (by simpa using ht')⟩
    | 0, j' + 1 =>
      simp at h h'; subst h
      have := pos h' ht'; have := mem ht; omega
    | j + 1, 0 =>
      simp at h h'; subst h'
      have := pos h ht; have := mem ht'; omega
    | j + 1, j' + 1 =>
      simp at h h'
      have := once_tables (by omega) h ht h' ht'
      exact ⟨by rw [this.1], this.2⟩

/-- What the blocks of the ready jobs have before the pass. -/
def textsOf (ready : List (Job τ L × Nat)) (j : Nat) : List τ :=
  (ready[j]?.map fun x => x.1.text.toList.take x.1.cached).getD []

def piecesOf (ready : List (Job τ L × Nat)) : Array (Piece τ) := (ready.map fun (s, n) => pieceOf s n).toArray

theorem piecesOf_get {ready : List (Job τ L × Nat)} {j : Nat} {p : Piece τ} (h : (piecesOf ready)[j]? = some p) :
    ∃ s n, ready[j]? = some (s, n) ∧ p = pieceOf s n ∧ textsOf ready j = s.text.toList.take s.cached := by
  simp only [piecesOf, List.getElem?_toArray, List.getElem?_map, Option.map_eq_some_iff] at h
  obtain ⟨⟨s, n⟩, h1, h2⟩ := h
  exact ⟨s, n, h1, h2.symm, by simp [textsOf, h1]⟩

theorem size_piece {s : Job τ L} {n : Nat} (h : s.cached + n ≤ s.text.size) : (pieceOf s n).tokens.size = n := by
  simp only [pieceOf, Array.size_extract]; omega

theorem piece_text {s : Job τ L} {n : Nat} : s.text.toList.take s.cached ++ (pieceOf s n).tokens.toList =
    s.text.toList.take (s.cached + n) := by
  simp only [pieceOf, Array.toList_extract, List.take_add, List.extract_eq_take_drop, Nat.add_sub_cancel_left]

/-- **What `fill` leaves is what the pass may rely on.** -/
theorem Filled.fits (hB : 0 < c.rows) {f : Filling τ L σ} (h : Filled c Ok Has after f) :
    Fits c.rows c.blocks (Has f.store) (piecesOf f.ready) (textsOf f.ready) := by
  have used : ∀ {j : Nat} {s : Job τ L} {n q b : Nat}, f.ready[j]? = some (s, n) → s.table[q]? = some b →
      b ∈ tables (f.ready.map (·.1)) := fun hj hb => mem_tables (List.mem_map.2 ⟨_, List.mem_of_getElem? hj, rfl⟩) hb
  refine ⟨fun j p hp => ?_, fun j p hp => ?_, fun j p q b hp hb => ?_, fun j p q b hp hb => ?_, fun j p q b hp hb hw j' p' q' hp' hb' => ?_⟩
  all_goals obtain ⟨s, n, hj, rfl, ht⟩ := piecesOf_get hp
  all_goals have r := h.ready _ (List.mem_of_getElem? hj)
  · rw [ht]; have := r.room; simp only at this; simp [pieceOf]; omega
  · rw [size_piece r.upto]; simp only [pieceOf, r.size]; exact le_blocksFor hB _
  · exact h.sound.owns.used b (used hj hb)
  · rw [ht]; exact r.right q b hb
  · obtain ⟨s', n', hj', rfl, _⟩ := piecesOf_get hp'
    have hn : n ≠ 0 := by have := hw.1; rwa [size_piece r.upto] at this
    have hm := (r.own hn q b hb hw.2).1
    have := once_tables (j := j) (j' := j') (b := b) (js := f.ready.map (·.1)) (by omega) (by simp [hj]) hb (by simp [hj']) hb'
    exact ⟨this.1.symm, this.2.symm⟩

/-- A job after the pass. -/
structure Past (c : Config τ L) (Has : Nat → Nat → List τ → Prop) (after : List τ → L) (s : Job τ L) (n : Nat) (l : L) : Prop where
  size : s.table.size = c.blocksFor (s.cached + n)
  upto : s.cached + n ≤ s.text.size
  right : ∀ q b, s.table[q]? = some b → Has b q (s.text.toList.take (s.cached + n))
  answer : s.cached + n = s.text.size → l = after s.text.toList
  fair : s.Fair c after

theorem pass_spec (hB : 0 < c.rows) {M : Model τ L σ} [Inhabited L] (hM : M.Lawful c.rows c.blocks Ok Has after)
    {f : Filling τ L σ} (h : Filled c Ok Has after f) :
    let r := M.pass f.store (piecesOf f.ready)
    Sound c Ok Has r.2 f.pool (tables (f.ready.map (·.1))) ∧
    ∀ (j : Nat) (s : Job τ L) (n : Nat), f.ready[j]? = some (s, n) → Past c (Has r.2) after s n r.1[j]! := by
  have hf := h.fits hB
  have at' : ∀ {j : Nat} {s : Job τ L} {n : Nat}, f.ready[j]? = some (s, n) → (piecesOf f.ready)[j]? = some (pieceOf s n) := fun hj => by
    simp [piecesOf, hj]
  refine ⟨⟨hM.pass_ok _ _ _ h.sound.ok hf, h.sound.owns, h.sound.index.mono fun b q t hb => ?_⟩, fun j s n hj => ?_⟩
  · refine hM.pass_other _ _ _ h.sound.ok hf b (fun j p q' hp hb' hw => ?_) q t
    obtain ⟨s, n, hj, rfl, _⟩ := piecesOf_get hp
    have r := h.ready _ (List.mem_of_getElem? hj)
    have := (r.own (by have := hw.1; rwa [size_piece r.upto] at this) q' b hb' hw.2).2
    rw [hb] at this; cases this
  · have r := h.ready _ (List.mem_of_getElem? hj)
    obtain ⟨_, _, hj', _, ht⟩ := piecesOf_get (at' hj)
    rw [hj] at hj'; cases hj'
    refine ⟨r.size, r.upto, fun q b hb => ?_, fun he => ?_, r.fair⟩
    · have := hM.pass_has _ _ _ h.sound.ok hf j _ q b (at' hj) hb
      rwa [ht, piece_text] at this
    · have := hM.pass_answers _ _ _ h.sound.ok hf j _ (at' hj) (by simp [pieceOf, he])
        (by rw [size_piece r.upto]; have := r.room; simp only at he this ⊢; omega)
      rwa [ht, piece_text, he, List.take_of_length_le (by simp)] at this

/-! ## After the pass -/

section
variable [DecidableEq τ]

theorem publish_spec (hB : 0 < c.rows) (hR : ∀ s, Prefix.Local c.rows (Has s)) {s : Job τ L} {m : Nat}
    (h : Sound c Ok Has store P (s.table.toList ++ V)) (hs : s.table.size = c.blocksFor s.cached)
    (hr : ∀ q b, s.table[q]? = some b → Has store b q (s.text.toList.take s.cached)) (hm : m ≤ s.cached)
    (hw : m = s.cached ∨ m % c.rows = 0) :
    let r := publish c P s m
    Sound c Ok Has store r.1 (r.2.table.toList ++ V) ∧ r.2.table.size = c.blocksFor s.cached ∧
    (∀ q b, r.2.table[q]? = some b → Has store b q (s.text.toList.take s.cached)) ∧
    r.2.key = s.key ∧ r.2.text = s.text ∧ r.2.cached = s.cached := by
  have hk := blocksFor_mono (c := c) hm
  have ⟨a, d⟩ := Prefix.add_spec hB (hR store) c.rule h.index (t := s.text.toList.take m)
    (table := s.table.toList.take (c.blocksFor m)) fun i b hb => by
      rw [List.getElem?_take] at hb
      split at hb
      · refine hR _ (hr i b (by simpa using hb)) ((List.take_prefix _ _).trans ?_)
        exact List.take_prefix_take_left hm
      · cases hb
  unfold publish
  simp only
  generalize P.index.add c.rule c.rows (s.text.toList.take m) (s.table.toList.take (c.blocksFor m)) = w at a d
  obtain ⟨x, known⟩ := w
  simp only at a d ⊢
  have hlen : known.length = c.blocksFor m := by rw [d.size]; simp [hs]; omega
  have hsplit : ∀ b, (s.table.toList.take (c.blocksFor m) ++ (s.table.toList.drop (c.blocksFor m) ++ V)).count b =
      (s.table.toList ++ V).count b := fun b => by rw [← List.append_assoc, List.take_append_drop]
  have mine : ∀ b ∈ known, b ∈ s.table.toList ++ V ∨ P.index.knows b = true := fun b hb =>
    (d.mine b hb).imp (fun h => List.mem_append_left _ (List.mem_of_mem_take h)) id
  refine ⟨?_, by simp [hlen, hs]; omega, fun q b hb => ?_, by trivial, by trivial, by trivial⟩
  · refine Sound.releases (U := _) ((Sound.shares (P := { P with index := x }) ⟨h.ok, h.owns.reindex (s := P.stats)
      (fun b hb => (d.known b hb).elim .inl fun hb => (mine b hb).symm) (fun b hb => .inl (d.keeps b hb)), a⟩ (bs := known) fun b hb =>
        (mine b hb).imp id (d.keeps b)).congr fun b => ?_)
    have := hsplit b
    simp only [List.count_append] at this ⊢
    omega
  · simp only [List.getElem?_toArray, List.getElem?_append, hlen] at hb
    split at hb
    · next hq =>
      have := d.right q b hb
      rw [Nat.zero_add] at this
      refine hR _ this ?_
      rcases hw with rfl | hw
      · exact List.take_prefix _ _
      · have := Nat.mul_le_mul_right c.rows (Nat.succ_le_of_lt hq)
        rw [blocksFor_whole hB hw, Nat.div_mul_cancel (Nat.dvd_of_mod_eq_zero hw)] at this
        rw [List.take_take]
        exact List.take_prefix_take_left (by simp only [Nat.succ_eq_add_one] at this; omega)
    · rw [List.getElem?_drop, show c.blocksFor m + (q - c.blocksFor m) = q by omega] at hb
      exact hr q b (by simpa using hb)

/-- A job that is done has what it would have alone. -/
def Job.Finished (after : List τ → L) (s : Job τ L) : Prop := s.out.toList = s.ask.alone after

omit [DecidableEq τ] in
/-- **One more token**: it is the one that the request would get alone. -/
theorem Job.Fair.next {s : Job τ L} (h : s.Fair c after) {t : Job τ L} (hk : t.key = s.key)
    (ht : t.text = s.text.push (s.ask.pick (s.text.size - s.ask.prompt.size) (after s.text.toList))) :
    let x := s.ask.pick (s.text.size - s.ask.prompt.size) (after s.text.toList)
    if s.ask.stop x ∨ s.ask.limit ≤ s.text.size - s.ask.prompt.size + 1 then t.Finished after else t.Fair c after := by
  have e : t.ask = s.ask := congrArg Prod.snd hk
  obtain ⟨out, h1, h2, h3⟩ := h.text
  have hw : s.text.size - s.ask.prompt.size = out.length := by
    have := congrArg List.length h1; simp at this; omega
  rw [hw] at ht ⊢
  obtain ⟨n, hn⟩ : ∃ n, s.ask.limit - out.length = n + 1 := ⟨s.ask.limit - out.length - 1, by omega⟩
  rw [hn, Request.write] at h3
  rw [h1] at ht ⊢
  simp only at h3 ⊢
  generalize s.ask.pick out.length (after (s.ask.prompt.toList ++ out)) = x at *
  have htl : t.text.toList = s.ask.prompt.toList ++ (out ++ [x]) := by rw [ht]; simp [h1]
  split
  · next hc =>
    have : t.out.toList = out ++ [x] := by
      have hl := congrArg List.length htl
      simp only [Job.out, e, Array.toList_extract, htl, List.extract_eq_take_drop]
      simp at hl
      rw [List.drop_append, List.drop_of_length_le (by simp), List.take_of_length_le (by simp; omega)]
      simp
    rw [Job.Finished, this, e, ← h3]
    split
    · rfl
    · next hs =>
      have : n = 0 := by rcases hc with hc | hc; exact absurd hc hs; omega
      rw [this, Request.write]
  · next hc =>
    simp only [not_or, Nat.not_le] at hc
    rw [ite_eq_right hc.1] at h3
    refine ⟨⟨out ++ [x], by rw [e]; exact htl, by rw [e]; simp; omega, ?_⟩, by rw [e]; exact h.prompt, by rw [e]; exact h.fits⟩
    rw [e, ← h3]; congr 1; simp; omega

theorem advance_spec (hB : 0 < c.rows) (hR : ∀ s, Prefix.Local c.rows (Has s)) {s : Job τ L} {n : Nat} {l : L}
    (h : Sound c Ok Has store P (s.table.toList ++ V)) (hs : Past c (Has store) after s n l) :
    let r := advance c P s n l
    r.2.1.key = s.key ∧ if r.2.2 then Sound c Ok Has store r.1 V ∧ r.2.1.Finished after else
      Sound c Ok Has store r.1 (r.2.1.table.toList ++ V) ∧ r.2.1.Placed c (Has store) ∧ r.2.1.Fair c after ∧ r.2.1.cached = s.cached + n := by
  -- How a job goes on, with or without a new token.
  have goOn : ∀ t : Job τ L, t.key = s.key → t.table = s.table → t.cached = s.cached + n → t.cached < t.text.size →
      t.text.toList.take t.cached = s.text.toList.take t.cached → t.Fair c after →
      let r := if s.cached / c.rows < t.cached / c.rows then
          let (P, s) := publish c P t (t.cached / c.rows * c.rows)
          (P, s, false)
        else (P, t, false)
      r.2.1.key = s.key ∧ if r.2.2 then Sound c Ok Has store r.1 V ∧ r.2.1.Finished after else
        Sound c Ok Has store r.1 (r.2.1.table.toList ++ V) ∧ r.2.1.Placed c (Has store) ∧ r.2.1.Fair c after ∧ r.2.1.cached = s.cached + n := by
    intro t hk htab hc hroom htake hf
    have hsz : t.table.size = c.blocksFor t.cached := by rw [htab, hc]; exact hs.size
    have hr : ∀ q b, t.table[q]? = some b → Has store b q (t.text.toList.take t.cached) := fun q b hb => by
      rw [htake, hc]; exact hs.right q b (by rwa [htab] at hb)
    simp only
    split
    · have ⟨a, b, d, e1, e2, e3⟩ := publish_spec (m := t.cached / c.rows * c.rows) (V := V) (P := P) (Ok := Ok) hB hR (by rw [htab]; exact h) hsz hr
        (Nat.div_mul_le_self _ _) (.inr (Nat.mul_mod_left _ _))
      refine ⟨e1.trans hk, ?_⟩
      simp only [Bool.false_eq_true, ite_false]
      exact ⟨a, ⟨by rw [e3]; exact b, by rw [e2, e3]; exact hroom, by rw [e2, e3]; exact d⟩, hf.of e1 e2, e3.trans hc⟩
    · refine ⟨hk, ?_⟩
      simp only [Bool.false_eq_true, ite_false]
      exact ⟨by rw [htab]; exact h, ⟨hsz, hroom, hr⟩, hf, hc⟩
  unfold advance
  simp only
  split
  · next he =>
    rw [hs.answer he]
    have nx := fun t hk ht => hs.fair.next (t := t) hk ht
    simp only at nx
    split
    · next hc =>
      simp only [hc, ite_true] at nx
      have ⟨a, b, d, e1, e2, e3⟩ := publish_spec (m := s.cached + n) (V := V) (P := P)
        (s := { s with cached := s.cached + n, text := s.text.push (s.ask.pick (s.text.size - s.ask.prompt.size) (after s.text.toList)) })
        hB hR h hs.size (fun q b hb => by
          have := hs.right q b hb
          simp only [Array.toList_push]
          rwa [List.take_append_of_le_length (by simpa using hs.upto)]) (Nat.le_refl _) (.inl rfl)
      exact ⟨rfl, by simp only [ite_true]; exact ⟨a.leave, nx _ rfl rfl⟩⟩
    · next hc =>
      simp only [hc, ite_false] at nx
      refine goOn { s with cached := s.cached + n, text := s.text.push (s.ask.pick (s.text.size - s.ask.prompt.size) (after s.text.toList)) }
        rfl rfl rfl (by simp only [Array.size_push]; have := hs.upto; omega) ?_ (nx _ rfl rfl)
      simp only [Array.toList_push]
      exact List.take_append_of_le_length (by simpa using hs.upto)
  · next he =>
    exact goOn { s with cached := s.cached + n } rfl rfl rfl (by have := hs.upto; simp only at he ⊢; omega) rfl (hs.fair.of rfl rfl)

theorem settle_spec [Inhabited L] (hB : 0 < c.rows) (hR : ∀ s, Prefix.Local c.rows (Has s)) {ls : Array L} :
    ∀ {ready : List (Job τ L × Nat)} {j : Nat} {P : Blocks τ} {V : List Nat},
    Sound c Ok Has store P (tables (ready.map (·.1)) ++ V) →
    (∀ i s n, ready[i]? = some (s, n) → Past c (Has store) after s n ls[j + i]!) →
    let r := settle c ls j P ready
    Sound c Ok Has store r.1 (tables r.2.1 ++ V) ∧ (∀ s ∈ r.2.1, s.Placed c (Has store) ∧ s.Fair c after) ∧
    (∀ s ∈ r.2.2, s.Finished after) ∧ ((r.2.1 ++ r.2.2).map Job.key).Perm ((ready.map (·.1)).map Job.key) ∧
    ∀ s n rest, ready = (s, n) :: rest → (∃ s' l, r.2.1 = s' :: l ∧ s'.key = s.key ∧ s'.cached = s.cached + n) ∨ ∃ s' ∈ r.2.2, s'.key = s.key
  | [], j, P, V, h, _ => ⟨by simpa [settle] using h, by simp [settle], by simp [settle], by simp [settle], by simp⟩
  | (s, n) :: ready, j, P, V, h, hs => by
    have ⟨a, b⟩ := advance_spec (P := P) (Ok := Ok) (V := tables (ready.map (·.1)) ++ V) hB hR (by simpa using h) (hs 0 s n (by simp))
    simp only [Nat.add_zero] at a b
    simp only [settle]
    generalize advance c P s n ls[j]! = r at a b
    obtain ⟨P', s', over⟩ := r
    have hs' : ∀ i s n, ready[i]? = some (s, n) → Past c (Has store) after s n ls[j + 1 + i]! := fun i s n hi => by
      have := hs (i + 1) s n (by simpa using hi)
      rwa [show j + (i + 1) = j + 1 + i by omega] at this
    simp only at a b
    cases over
    · simp only [Bool.false_eq_true, ite_false] at b ⊢
      obtain ⟨b1, b2, b3, b4⟩ := b
      have ⟨d1, d2, d3, d4, _⟩ := settle_spec hB hR (ready := ready) (j := j + 1) (P := P') (V := s'.table.toList ++ V)
        (b1.congr fun b => by simp only [List.count_append]; omega) hs'
      generalize settle c ls (j + 1) P' ready = w at d1 d2 d3 d4 ⊢
      obtain ⟨P2, keep, over⟩ := w
      simp only at d1 d2 d3 d4 ⊢
      refine ⟨d1.congr fun b => ?_, fun x hx => ?_, d3, ?_, fun x m rest e => ?_⟩
      · simp only [tables_cons, List.append_assoc, List.count_append]; omega
      · rcases List.mem_cons.1 hx with rfl | hx
        · exact ⟨b2, b3⟩
        · exact d2 x hx
      · simp only [List.cons_append, List.map_cons, a]; exact d4.cons _
      · cases e; exact .inl ⟨s', _, rfl, a, b4⟩
    · simp only [ite_true] at b ⊢
      have ⟨d1, d2, d3, d4, _⟩ := settle_spec hB hR (ready := ready) (j := j + 1) (P := P') (V := V) b.1 hs'
      refine ⟨d1, d2, fun x hx => ?_, ?_, fun x m rest e => ?_⟩
      · rcases List.mem_cons.1 hx with rfl | hx
        · exact b.2
        · exact d3 x hx
      · simp only [List.map_append, List.map_cons, a]
        refine List.perm_middle.trans ?_
        rw [← List.map_append]; exact d4.cons _
      · cases e; exact .inr ⟨s', by simp, a⟩
end

/-! ## A whole step -/

section
variable [DecidableEq τ]

/-- What is true between steps. -/
structure Good (c : Config τ L) (Ok : σ → Prop) (Has : σ → Nat → Nat → List τ → Prop) (after : List τ → L)
    (st : State τ L σ) : Prop where
  sound : Sound c Ok Has st.store st.pool (tables st.running)
  running : ∀ s ∈ st.running, s.Placed c (Has st.store) ∧ s.Fair c after
  waiting : ∀ s ∈ st.waiting, s.Away ∧ s.Fair c after
  done : ∀ s ∈ st.done, s.Finished after

/-- The requests that are not finished. -/
def State.open (st : State τ L σ) : List (Nat × Request τ L) := (st.running ++ st.waiting).map Job.key

/-- A bound on the tokens still to be read, by the time all are done. -/
def State.work (st : State τ L σ) : Nat :=
  (st.open.map fun k => k.2.most).sum - (st.running.head?.map (·.cached)).getD 0

omit [DecidableEq τ] in
theorem sum_perm {l l' : List Nat} (h : l.Perm l') : l.sum = l'.sum := by
  induction h with
  | nil => rfl
  | cons _ _ ih => simp [ih]
  | swap => simp; omega
  | trans _ _ a b => exact a.trans b

omit [DecidableEq τ] in
theorem le_sum {l : List Nat} {n : Nat} (h : n ∈ l) : n ≤ l.sum := by
  induction l with
  | nil => simp at h
  | cons a l ih =>
    simp only [List.sum_cons]
    rcases List.mem_cons.1 h with rfl | h
    · omega
    · have := ih h; omega

/-- If nothing runs, a request can always join. -/
theorem admit_first (hB : 0 < c.rows) (hR : ∀ s, Prefix.Local c.rows (Has s)) {P : Blocks τ} {wait : List (Job τ L)}
    (h : Sound c Ok Has store P []) (hw : ∀ s ∈ wait, s.Away ∧ s.Fair c after) (hne : wait ≠ []) {fuel : Nat} :
    (admit c (fuel + 1) P [] wait).2.1 ≠ [] := by
  have hl := List.length_pos_iff.2 hne
  simp only [admit]
  rw [ite_eq_left (by simp; omega)]
  split
  · next hs =>
    rw [List.getElem?_eq_none_iff] at hs; omega
  · next s hs =>
    have ⟨aw, f⟩ := hw s (List.mem_of_getElem? hs)
    have pl : s.Placed c (Has store) :=
      ⟨by rw [aw.table, aw.cached, blocksFor_zero hB]; rfl, by rw [aw.cached]; exact f.pos, by simp [aw.table]⟩
    have ⟨a, b, d⟩ := look_spec (Ok := Ok) (P := P) (V := []) hB hR (by simpa [aw.table] using h) pl
    generalize look c P s = r at a b d
    obtain ⟨P', s'⟩ := r
    simp only at a b d ⊢
    have f' := f.of d.key d.text
    have room : lacking c ([] ++ [s']) ≤ P'.idle := by
      have h1 := a.owns.idle_le
      have h2 := blocksFor_mono (c := c) f'.size_le
      have h3 := f'.fits
      simp [lacking] at h1 ⊢; omega
    rw [ite_eq_left room]
    have ⟨_, _, _, _, more, h5⟩ := admit_spec (Ok := Ok) (store := store) (after := after) hB hR fuel (P := P') (run := [] ++ [s'])
      (wait := wait.eraseIdx (min (c.order (fun s => (P.index.find c.rule c.rows (s.text.toList.take (s.text.size - 1))).2) wait) (wait.length - 1)))
      (by simpa using a) (fun x hx => by
        obtain rfl : x = s' := by simpa using hx
        exact ⟨b, f'⟩) (fun x hx => hw x (List.mem_of_mem_eraseIdx hx))
    rw [h5]; simp

/-- **One step**: what was true stays true, no request is lost, and if there is one, less is left to do. -/
theorem step_spec (hB : 0 < c.rows) {M : Model τ L σ} [Inhabited L] (hM : M.Lawful c.rows c.blocks Ok Has after)
    {st : State τ L σ} (h : Good c Ok Has after st) :
    let st' := step c M st
    Good c Ok Has after st' ∧ st'.next = st.next ∧
    (∃ over, st'.done = st.done ++ over ∧ (st'.open ++ over.map Job.key).Perm st.open) ∧
    (st.open ≠ [] → st'.work < st.work) := by
  have hR := hM.before
  obtain ⟨store, pool, running, waiting, done, next, stats⟩ := st
  obtain ⟨pass, copy⟩ := M
  obtain ⟨h1, h2, h3, h4⟩ := h
  simp only at h1 h2 h3 h4
  have ⟨a1, a2, a3, a4, more, a5⟩ := admit_spec hB hR waiting.length h1 h2 h3
  have first : running = [] → waiting ≠ [] → (admit c waiting.length pool running waiting).2.1 ≠ [] := fun e hne => by
    subst e
    have hl := List.length_pos_iff.2 hne
    have := admit_first (fuel := waiting.length - 1) hB hR h1 h3 hne
    rwa [show waiting.length - 1 + 1 = waiting.length by omega] at this
  simp only [step]
  generalize admit c waiting.length pool running waiting = r at a1 a2 a3 a4 a5 first
  obtain ⟨P1, run1, wait1⟩ := r
  simp only at a1 a2 a3 a4 a5 first ⊢
  have ⟨b1, b2, b3, b4⟩ := lookAll_spec (Ok := Ok) (V := []) (P := P1) hB hR (by simpa using a1) a2
  generalize lookAll c P1 run1 = r at b1 b2 b3 b4
  obtain ⟨P2, run2⟩ := r
  simp only [List.append_nil] at b1 b2 b3 b4 ⊢
  cases run2 with
  | nil =>
    obtain rfl : run1 = [] := by simpa using b3.symm
    obtain rfl : running = [] := by simp at a5; exact a5.1
    have hw : waiting = [] := Classical.byContradiction fun hne => first rfl hne rfl
    subst hw
    simp only
    exact ⟨⟨b1, by simp, a3, h4⟩, by trivial, ⟨[], by simp, by simpa [State.open] using a4⟩, by simp [State.open]⟩
  | cons s rest =>
    simp only
    have ⟨ps, fs⟩ := b2 s (by simp)
    -- The first job was the first before, unless none was running.
    have hhead : (running.head?.map (·.cached)).getD 0 ≤ s.cached := by
      cases running with
      | nil => simp
      | cons s0 rs =>
        obtain ⟨s', _, e, fu⟩ := b4 s0 (rs ++ more) (by rw [a5]; simp)
        cases e; simpa using fu.cached
    have hn : 0 < share s (max 1 c.chunk) := by have := ps.room; unfold share; split <;> omega
    have hg : Going c Ok Has after ({ store, pool := P2, waiting := wait1 } : Filling τ L σ) s (share s (max 1 c.chunk))
        (joins c s (share s (max 1 c.chunk))) (missing c s (share s (max 1 c.chunk))) rest :=
      ⟨by simpa using b1, by simp, half_start hB ps fs _, fun x hx => b2 x (by simp [hx]), a3⟩
    have ⟨f1, f2, _, f4⟩ := fill_spec hB hM _ s _ _ _ (leftAfter s (max 1 c.chunk)) rest hg
    generalize share s (max 1 c.chunk) = n at hn f1 f2 f4 ⊢
    generalize fill c _ _ s n _ _ _ rest = f at f1 f2 f4 ⊢
    obtain ⟨store', pool', ready, wait2⟩ := f
    obtain ⟨s', l, e, k1, k2, k3⟩ := f4 rfl
    simp only at e f2 ⊢
    subst e
    have ⟨p1, p2⟩ := pass_spec hB hM f1
    unfold piecesOf at p1 p2
    simp only at p1 p2
    generalize pass store' _ = r at p1 p2 ⊢
    obtain ⟨ls, store2⟩ := r
    simp only at p1 p2 ⊢
    have ⟨g1, g2, g3, g4, g5⟩ := settle_spec (Ok := Ok) (after := after) (store := store2) (ready := (s', n) :: l) (j := 0) (P := pool') (V := [])
      (ls := ls) hB hR (by simpa only [List.append_nil] using p1)
      (fun i s n hi => by rw [Nat.zero_add]; exact p2 i s n hi)
    generalize settle c ls 0 pool' _ = r at g1 g2 g3 g4 g5 ⊢
    obtain ⟨P3, keep, over⟩ := r
    simp only [List.append_nil] at g1 g2 g3 g4 g5 ⊢
    -- No request is lost.
    have perm : ((keep ++ wait2).map Job.key ++ over.map Job.key).Perm ((running ++ waiting).map Job.key) := by
      have e1 : ((keep ++ wait2).map Job.key ++ over.map Job.key).Perm ((keep ++ over).map Job.key ++ wait2.map Job.key) := by
        simp only [List.map_append, List.append_assoc]
        exact List.Perm.append_left _ List.perm_append_comm
      refine e1.trans (((g4.append_right _).trans ?_).trans a4)
      rw [← List.map_append]
      refine f2.trans ?_
      simp only [List.map_append, ← b3]
      simp
    refine ⟨⟨g1, g2, f1.waiting, fun x hx => ?_⟩, by trivial, ⟨over, rfl, perm⟩, fun _ => ?_⟩
    · rcases List.mem_append.1 hx with hx | hx
      · exact h4 x hx
      · exact g3 x hx
    · -- What is left to do.
      have sum := sum_perm (perm.map fun k => k.2.most)
      have big : s.cached < s.key.2.most := Nat.lt_of_lt_of_le ps.room fs.size_le
      simp only [State.work, State.open]
      rw [List.map_append, List.sum_append] at sum
      rcases g5 s' n l rfl with ⟨s2, l2, e, q1, q2⟩ | ⟨s2, hs2, q1⟩
      · subst e
        rw [k3] at q2
        have : s.key.2.most ≤ (((s2 :: l2 ++ wait2).map Job.key).map fun k => k.2.most).sum :=
          le_sum (List.mem_map.2 ⟨s2.key, by simp, by rw [q1, k1]⟩)
        simp only [List.head?_cons, Option.map_some, Option.getD_some, q2]
        omega
      · have : s.key.2.most ≤ ((over.map Job.key).map fun k => k.2.most).sum :=
          le_sum (List.mem_map.2 ⟨s2.key, List.mem_map_of_mem hs2, by rw [q1, k1]⟩)
        omega

omit [DecidableEq τ] in
theorem submit_spec {st st' : State τ L σ} {r : Request τ L} (h : Good c Ok Has after st) (e : submit c st r = .ok st') :
    Good c Ok Has after st' ∧ st'.done = st.done ∧ st'.open = st.open ++ [(st.next, r)] ∧ st'.next = st.next + 1 := by
  unfold submit at e
  split at e
  · cases e
  · next hp =>
    split at e
    · cases e
    · next hl =>
      split at e
      · cases e
      · next hb =>
        cases e
        refine ⟨⟨h.sound, h.running, fun s hs => ?_, h.done⟩, rfl, by simp [State.open, Job.key], rfl⟩
        rcases List.mem_append.1 hs with hs | hs
        · exact h.waiting s hs
        · obtain rfl := List.mem_singleton.1 hs
          refine ⟨⟨rfl, rfl⟩, ⟨[], by simp, by simp only [List.length_nil]; omega, rfl⟩, ?_, by simp only; omega⟩
          simp only [Array.isEmpty_iff_size_eq_zero] at hp ⊢; omega

/-! ## From the beginning -/

/-- The states that the engine can be in after these requests. They may come at any time, also
between two steps. -/
inductive Reach [Inhabited L] (c : Config τ L) (M : Model τ L σ) (store : σ) : List (Request τ L) → State τ L σ → Prop
  | start : Reach c M store [] (.start c store)
  | submit {rs st st' r} : Reach c M store rs st → submit c st r = .ok st' → Reach c M store (rs ++ [r]) st'
  | step {rs st} : Reach c M store rs st → Reach c M store rs (step c M st)

/-- The requests with their numbers. -/
def numbered (rs : List (Request τ L)) : List (Nat × Request τ L) := rs.zipIdx.map fun (r, i) => (i, r)

theorem Reach.good [Inhabited L] {M : Model τ L σ} {rs : List (Request τ L)} {st : State τ L σ} (hB : 0 < c.rows)
    (hM : M.Lawful c.rows c.blocks Ok Has after) (h0 : Ok store) (h : Reach c M store rs st) :
    Good c Ok Has after st ∧ st.next = rs.length ∧ (st.open ++ st.done.map Job.key).Perm (numbered rs) := by
  induction h with
  | start => exact ⟨⟨⟨h0, Blocks.owns_start _, Prefix.holds_empty⟩, by simp [State.start], by simp [State.start],
      by simp [State.start]⟩, rfl, .refl _⟩
  | submit _ e ih =>
    obtain ⟨a, b, d⟩ := ih
    have ⟨a', b', d', e'⟩ := submit_spec a e
    refine ⟨a', by rw [e', b]; simp, ?_⟩
    rw [b', d', b, numbered, List.zipIdx_append, List.map_append]
    refine .trans ?_ (d.append_right _)
    simp only [List.append_assoc, Nat.zero_add]
    exact List.Perm.append_left _ List.perm_append_comm
  | step _ ih =>
    obtain ⟨a, b, d⟩ := ih
    have ⟨a', b', ⟨over, e, p⟩, _⟩ := step_spec hB hM a
    refine ⟨a', b'.trans b, .trans ?_ d⟩
    rw [e, List.map_append]
    refine .trans ?_ (p.append_right _)
    rw [List.append_assoc]
    exact List.Perm.append_left _ List.perm_append_comm

/-- **Every request gets the output it would get alone**: whatever else runs, in whatever order,
with whatever lookup, and also if it was paused. -/
theorem Reach.alone [Inhabited L] {M : Model τ L σ} {rs : List (Request τ L)} {st : State τ L σ} (hB : 0 < c.rows)
    (hM : M.Lawful c.rows c.blocks Ok Has after) (h0 : Ok store) (h : Reach c M store rs st) {s : Job τ L} (hs : s ∈ st.done) :
    rs[s.id]? = some s.ask ∧ s.out.toList = s.ask.alone after := by
  have ⟨a, _, d⟩ := h.good hB hM h0
  refine ⟨?_, a.done s hs⟩
  have := d.mem_iff.1 (List.mem_append_right _ (List.mem_map_of_mem hs))
  obtain ⟨⟨r, i⟩, h1, h2⟩ := List.mem_map.1 this
  cases h2
  exact List.mk_mem_zipIdx_iff_getElem?.1 h1

theorem steps_done [Inhabited L] {M : Model τ L σ} (hB : 0 < c.rows) (hM : M.Lawful c.rows c.blocks Ok Has after) :
    ∀ (n : Nat) {st : State τ L σ}, Good c Ok Has after st → st.work ≤ n → (steps c M (n + 1) st).open = []
  | n, st, h, hn => by
    rw [steps]
    split
    · next he => simp only [Bool.and_eq_true, List.isEmpty_iff] at he; simp [State.open, he.1, he.2]
    · next he =>
      have hne : st.open ≠ [] := by
        simp only [Bool.and_eq_true, List.isEmpty_iff] at he
        simp only [State.open, ne_eq, List.map_eq_nil_iff, List.append_eq_nil_iff]; exact he
      have ⟨g, _, _, w⟩ := step_spec hB hM h
      have := w hne
      match n with
      | 0 => omega
      | n + 1 => exact steps_done hB hM n g (by omega)

theorem Reach.steps [Inhabited L] {M : Model τ L σ} {rs : List (Request τ L)} : ∀ (n : Nat) {st : State τ L σ},
    Reach c M store rs st → Reach c M store rs (steps c M n st)
  | 0, _, h => h
  | n + 1, st, h => by
    rw [Batching.steps]
    split
    · exact h
    · exact Reach.steps n h.step

/-- **Every request is finished**, after at most as many steps as there are tokens to read. Each has
its number once in `done`, so none is lost and none is done twice. -/
theorem Reach.all_done [Inhabited L] {M : Model τ L σ} {rs : List (Request τ L)} {st : State τ L σ} (hB : 0 < c.rows)
    (hM : M.Lawful c.rows c.blocks Ok Has after) (h0 : Ok store) (h : Reach c M store rs st) :
    let st' := Batching.steps c M ((rs.map Request.most).sum + 1) st
    st'.running = [] ∧ st'.waiting = [] ∧ (st'.done.map Job.key).Perm (numbered rs) := by
  have ⟨a, _, d⟩ := h.good hB hM h0
  have bound : st.work ≤ (rs.map Request.most).sum := by
    have := sum_perm (d.map fun k => k.2.most)
    rw [List.map_append, List.sum_append] at this
    have e : (numbered rs).map (fun k => k.2.most) = rs.map Request.most := by
      rw [numbered, List.map_map]
      have := congrArg (List.map Request.most) (List.zipIdx_map_fst 0 rs)
      rw [List.map_map] at this; exact this
    rw [e] at this
    unfold State.work; omega
  have e := steps_done hB hM _ a bound
  have ⟨_, _, d'⟩ := (h.steps ((rs.map Request.most).sum + 1)).good hB hM h0
  rw [e] at d'
  simp only [State.open, List.map_eq_nil_iff, List.append_eq_nil_iff] at e
  exact ⟨e.1, e.2, by simpa using d'⟩
end

end Ele.Batching
