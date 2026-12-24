import Lean.Data.Json
import LMProof.Decode
import LMProof.HfTokenizer

/-!
# Evals: multiple-choice log-likelihoods and bits per byte (Roadmap 6, pipeline step 4)

The two measurements most language-model benchmarks reduce to, computed as
EleutherAI's lm-evaluation-harness computes them:

* **Multiple choice** (ARC, HellaSwag, PIQA, …): each choice is a continuation
  of a context, scored by the summed log-probability of its tokens given the
  context. `acc` counts the items whose highest-scoring choice is the answer;
  `acc_norm` divides each score by the continuation's length in characters
  first. Tokenized as the harness does: `whole = encode (context ++ choice)`,
  `ctx = encode context`, and the continuation is `whole` after its first
  `|ctx|` tokens.
* **Bits per byte** of a text: the negative log-likelihood of every token after
  the first, in bits, divided by the text's UTF-8 length. Unlike perplexity it
  does not depend on the tokenizer.

The context runs through the model once: `Decode.prefill` leaves a KV cache,
and each choice continues from it (`Cache.step` on the continuation tokens), so
a choice costs only its own tokens. Items are scored in parallel, one task each.

Checked against SmolLM2-135M in PyTorch (`lmproof-eval`). Proved here: the
pick is the highest score, the first on ties, if the scores can be ranked
(`judge_right`), and the accuracies count the items judged right
(`runWith_counts`). In `LMProof.EvalExact`: continuing from the shared cache gives
the scores of running every choice in full, bit for bit (`scoreItem_eq`), and the
order of the choices does not matter unless there is a tie (`scoreItem_shuffle`).
That the model's log-likelihoods are PyTorch's is tested only.

Core Lean only.
-/

namespace LMProof.Eval

open LMProof.Model LMProof.Decode
open Lean (Json)

/-- One multiple-choice question. -/
structure Item where
  id : String
  context : String
  choices : Array String
  /-- The index of the right choice. -/
  answer : Nat
  deriving Repr, Inhabited

def Item.ofJson (j : Json) : Except String Item := do
  let str (k : String) := j.getObjValAs? String k
  return { id := ← str "id", context := ← str "context",
           choices := ← j.getObjValAs? (Array String) "choices",
           answer := ← j.getObjValAs? Nat "answer" }

/-- One item per line of a JSON Lines file. -/
def loadItems (path : System.FilePath) : IO (Array Item) := do
  let lines := (← IO.FS.readFile path).splitOn "\n" |>.filter (· ≠ "")
  lines.toArray.mapM fun l =>
    match Json.parse l >>= Item.ofJson with
    | .ok it => pure it
    | .error e => throw (IO.userError s!"{path}: {e}")

/-- `log softmax(l)[t]`, by a stable log-sum-exp. -/
def logProb (l : FloatArray) (t : Nat) : Float := Id.run do
  let mut mx := -1.0e300
  for x in l do if x > mx then mx := x
  let mut z := 0.0
  for x in l do z := z + Float.exp (x - mx)
  return l[t]! - mx - Float.log z

/-- The summed log-probability of `cont`, continuing from `cache`, whose last
step gave the logits `last`. -/
def continuation (c : Config) (ps : Params) (cache : Cache) (last : FloatArray)
    (cont : Array Nat) : Float := Id.run do
  let mut ll := 0.0
  let mut cache := cache
  let mut last := last
  for k in [0:cont.size] do
    ll := ll + logProb last cont[k]!
    if k + 1 < cont.size then
      let (l, cache') := cache.step c ps cont[k]!
      last := l
      cache := cache'
  return ll

/-- The cache and last logits after `ids` (which must not be empty). -/
def afterIds (c : Config) (ps : Params) (ids : Array Nat) : Cache × FloatArray :=
  let (rows, cache) := prefill c ps ids
  (cache, rows.back?.getD .empty)

/-- Each choice's summed log-probability given the context. -/
def scoreItem (c : Config) (ps : Params) (tok : HfTokenizer.Tokenizer) (it : Item) :
    Except String (Array Float) := do
  let some ctx := tok.encode it.context | throw s!"{it.id}: context does not encode"
  if ctx.isEmpty then throw s!"{it.id}: empty context"
  let ctx := ctx.toArray
  let shared := afterIds c ps ctx
  it.choices.mapM fun ch => do
    let some whole := tok.encode (it.context ++ ch) | throw s!"{it.id}: choice does not encode"
    let whole := whole.toArray
    let head := whole.extract 0 ctx.size
    -- Usually the context's tokens start the whole; if a merge crosses the
    -- boundary they do not, and the head is run on its own.
    let (cache, last) := if head == ctx then shared else afterIds c ps head
    return continuation c ps cache last (whole.extract ctx.size whole.size)

/-- The index of the largest entry, the first on ties (as `numpy.argmax`).
`argmax_largest` and `argmax_first` prove both. -/
def argmax {α : Type} [Inhabited α] [LT α] [DecidableLT α] (xs : Array α) : Nat := Id.run do
  let mut best := 0
  for i in [1:xs.size] do
    if xs[best]! < xs[i]! then best := i
  return best

/-- The scores, each divided by its choice's length in characters. -/
def normalised (it : Item) (ll : Array Float) : Array Float :=
  (ll.zip it.choices).map fun (s, ch) => s / ch.length.toFloat

/-- Whether an item is answered right, by raw and by length-normalised score. -/
def judge (it : Item) (ll : Array Float) : Bool × Bool :=
  (argmax ll == it.answer, argmax (normalised it ll) == it.answer)

structure Result where
  /-- Every choice's log-likelihood, item by item. -/
  loglik : Array (Array Float)
  /-- How many items are answered right, by raw and by normalised score. -/
  right : Nat
  rightNorm : Nat
  acc : Float
  accNorm : Float

/-- Score every item with `score`, one task per item, and count the right
answers. The first item that cannot be scored is an error. -/
def runWith (score : Item → Except String (Array Float)) (items : Array Item) : Except String Result := do
  let tasks := items.map fun it => (it, Task.spawn fun _ => score it)
  let mut lls := #[]
  let mut right := 0
  let mut rightNorm := 0
  for (it, t) in tasks do
    let ll ← t.get
    lls := lls.push ll
    let (a, b) := judge it ll
    if a then right := right + 1
    if b then rightNorm := rightNorm + 1
  let n := (max 1 items.size).toFloat
  return { loglik := lls, right, rightNorm, acc := right.toFloat / n, accNorm := rightNorm.toFloat / n }

/-- Score every item with the model. -/
def run (c : Config) (ps : Params) (tok : HfTokenizer.Tokenizer) (items : Array Item) : IO Result :=
  IO.ofExcept ((runWith (scoreItem c ps tok) items).mapError IO.userError)

/-! ## The pick is right, and so is the count

`argmax` is proved for any `<` that ranks the entries, as `Ranked` says. It is
a statement about the entries at hand, not an axiom about `Float`: Lean's
`Float` comparison has no laws to prove it from, and with a NaN among the
entries it is false. But it can be decided for given scores, and `lmproof-eval`
does so for every question it scores. -/

section Pick
variable {α : Type} [Inhabited α] [LT α] [DecidableLT α]

/-- `<` ranks the entries of `xs`: it never holds both ways, and "not less" is
transitive. True of numbers, and of floats if none is NaN. -/
def Ranked (xs : Array α) : Prop :=
  (∀ i < xs.size, ∀ j < xs.size, xs[i]! < xs[j]! → ¬ xs[j]! < xs[i]!) ∧
  (∀ i < xs.size, ∀ j < xs.size, ∀ k < xs.size, ¬ xs[i]! < xs[j]! → ¬ xs[j]! < xs[k]! → ¬ xs[i]! < xs[k]!)

instance (xs : Array α) : Decidable (Ranked xs) :=
  have : ∀ i j k : Nat, Decidable (¬ xs[i]! < xs[j]! → ¬ xs[j]! < xs[k]! → ¬ xs[i]! < xs[k]!) := fun _ _ _ => inferInstance
  have : ∀ i j : Nat, Decidable (xs[i]! < xs[j]! → ¬ xs[j]! < xs[i]!) := fun _ _ => inferInstance
  have : ∀ i : Nat, Decidable (∀ j < xs.size, xs[i]! < xs[j]! → ¬ xs[j]! < xs[i]!) := fun _ => Nat.decidableBallLT _ _
  have : ∀ i j : Nat, Decidable (∀ k < xs.size, ¬ xs[i]! < xs[j]! → ¬ xs[j]! < xs[k]! → ¬ xs[i]! < xs[k]!) :=
    fun _ _ => Nat.decidableBallLT _ _
  have : ∀ i : Nat, Decidable (∀ j < xs.size, ∀ k < xs.size, ¬ xs[i]! < xs[j]! → ¬ xs[j]! < xs[k]! → ¬ xs[i]! < xs[k]!) :=
    fun _ => Nat.decidableBallLT _ _
  @instDecidableAnd _ _ (Nat.decidableBallLT _ _) (Nat.decidableBallLT _ _)

/-- `b` is the pick among the first `n` entries: none is larger, and those
before it are smaller. -/
def Picks (xs : Array α) (n b : Nat) : Prop :=
  b < n ∧ (∀ j < n, ¬ xs[b]! < xs[j]!) ∧ (∀ j < b, xs[j]! < xs[b]!)

theorem picks_step {xs : Array α} (h : Ranked xs) {n b : Nat} (hn : n < xs.size) (hb : Picks xs n b) :
    Picks xs (n + 1) (if xs[b]! < xs[n]! then n else b) := by
  obtain ⟨hbn, hmax, hfirst⟩ := hb
  split
  · next hlt =>
    have below : ∀ j < n, xs[j]! < xs[n]! := fun j hj =>
      Decidable.byContradiction fun hc => h.2 b (by omega) j (by omega) n hn (hmax j hj) hc hlt
    refine ⟨by omega, fun j hj => ?_, below⟩
    by_cases hjn : j = n
    · subst hjn; exact fun hc => h.1 j hn j hn hc hc
    · exact h.1 j (by omega) n hn (below j (by omega))
  · next hlt =>
    refine ⟨by omega, fun j hj => ?_, hfirst⟩
    by_cases hjn : j = n
    · subst hjn; exact hlt
    · exact hmax j (by omega)

theorem argmax_eq (xs : Array α) :
    argmax xs = (List.range' 1 (xs.size - 1)).foldl (fun b i => if xs[b]! < xs[i]! then i else b) 0 := by
  have : ∀ (l : List Nat) (b : Nat),
      (forIn (m := Id) l b fun i r => if xs[r]! < xs[i]! then pure (ForInStep.yield i) else pure (ForInStep.yield r)) =
        l.foldl (fun b i => if xs[b]! < xs[i]! then i else b) b := by
    intro l
    induction l with
    | nil => intro b; rfl
    | cons i l ih =>
      intro b
      simp only [List.forIn_cons, List.foldl_cons]
      split <;> exact ih _
  unfold argmax
  simp only [Std.Legacy.Range.forIn_eq_forIn_range', Std.Legacy.Range.size]
  have h := congrArg Id.run (this (List.range' 1 (xs.size - 1)) 0)
  simp only [Id.run] at h ⊢
  simpa using h

/-- `argmax` picks, if the entries are ranked and there is one. -/
theorem argmax_picks (xs : Array α) (h : Ranked xs) (h0 : 0 < xs.size) : Picks xs xs.size (argmax xs) := by
  rw [argmax_eq]
  have go : ∀ m n b, n + m = xs.size → Picks xs n b →
      Picks xs xs.size ((List.range' n m).foldl (fun b i => if xs[b]! < xs[i]! then i else b) b) := by
    intro m
    induction m with
    | zero => intro n b hm hb; simp only [Nat.add_zero] at hm; subst hm; simpa using hb
    | succ m ih =>
      intro n b hm hb
      simp only [List.range'_succ, List.foldl_cons]
      exact ih (n + 1) _ (by omega) (picks_step h (by omega) hb)
  refine go (xs.size - 1) 1 0 (by omega) ⟨by omega, fun j hj => ?_, fun j hj => by omega⟩
  have : j = 0 := by omega
  subst this
  exact fun hc => h.1 0 h0 0 h0 hc hc

/-- **The pick has the highest score**: no entry is larger. -/
theorem argmax_largest (xs : Array α) (h : Ranked xs) (h0 : 0 < xs.size) :
    argmax xs < xs.size ∧ ∀ j < xs.size, ¬ xs[argmax xs]! < xs[j]! :=
  let p := argmax_picks xs h h0; ⟨p.1, p.2.1⟩

/-- **Ties go to the first**: every entry before the pick is smaller. -/
theorem argmax_first (xs : Array α) (h : Ranked xs) (h0 : 0 < xs.size) :
    ∀ j < argmax xs, xs[j]! < xs[argmax xs]! := (argmax_picks xs h h0).2.2

/-- The two properties leave one answer, so `argmax xs` is `a` exactly when
`a` has them. -/
theorem argmax_iff (xs : Array α) (h : Ranked xs) (h0 : 0 < xs.size) (a : Nat) :
    argmax xs = a ↔ Picks xs xs.size a := by
  have p := argmax_picks xs h h0
  refine ⟨fun e => e ▸ p, fun q => ?_⟩
  rcases Nat.lt_trichotomy (argmax xs) a with hl | he | hl
  · exact absurd (q.2.2 _ hl) (p.2.1 a q.1)
  · exact he
  · exact absurd (p.2.2 _ hl) (q.2.1 _ p.1)

/-- Integers are always ranked, so there the pick needs no assumption. -/
theorem ranked_int (xs : Array Int) : Ranked xs :=
  ⟨fun _ _ _ _ _ => by omega, fun _ _ _ _ _ _ _ _ => by omega⟩

end Pick

-- On ties the first, and the largest wherever it is.
#guard argmax #[-3.5, -1.25, -1.25, -2.0] == 1
#guard argmax (#[2, 9, 4] : Array Int) == 1
#guard decide (Ranked #[-3.5, -1.25, -1.25, -2.0])
-- A NaN is neither larger nor smaller, so it can hide the largest: the
-- assumption is needed, and is refused here.
#guard argmax #[0.0 / 0.0, 1.0] == 0
#guard !decide (Ranked #[1.0, 0.0 / 0.0, 2.0])

/-- **An item counts as right exactly when its answer is the pick**: no choice
scores higher, and every choice before it scores lower. The same holds for the
normalised scores, with their own `Ranked`. -/
theorem judge_right (it : Item) (ll : Array Float) (h0 : 0 < ll.size) (h : Ranked ll) :
    (judge it ll).1 = true ↔ Picks ll ll.size it.answer := by
  simp only [judge, beq_iff_eq]; exact argmax_iff ll h h0 _

theorem judge_right_norm (it : Item) (ll : Array Float) (h0 : 0 < (normalised it ll).size)
    (h : Ranked (normalised it ll)) :
    (judge it ll).2 = true ↔ Picks (normalised it ll) (normalised it ll).size it.answer := by
  simp only [judge, beq_iff_eq]; exact argmax_iff _ h h0 _

/-- One turn of `runWith`'s loop. -/
def tally (score : Item → Except String (Array Float)) (s : Array (Array Float) × Nat × Nat) (it : Item) :
    Except String (Array (Array Float) × Nat × Nat) :=
  (score it).map fun ll =>
    (s.1.push ll, s.2.1 + (if (judge it ll).1 then 1 else 0), s.2.2 + (if (judge it ll).2 then 1 else 0))

theorem tally_counts (score : Item → Except String (Array Float)) (items : List Item) :
    ∀ s v, items.foldlM (tally score) s = .ok v → ∃ lls : List (Array Float),
      items.map score = lls.map .ok ∧ v.1 = s.1 ++ lls ∧
      v.2.1 = s.2.1 + (items.zip lls).countP (fun p => (judge p.1 p.2).1) ∧
      v.2.2 = s.2.2 + (items.zip lls).countP (fun p => (judge p.1 p.2).2) := by
  induction items with
  | nil => intro s v h; cases h; exact ⟨[], by simp⟩
  | cons it items ih =>
    intro s v h
    simp only [List.foldlM_cons, tally] at h
    cases hs : score it with
    | error e => rw [hs] at h; cases h
    | ok ll =>
      rw [hs] at h
      obtain ⟨lls, h1, h2, h3, h4⟩ := ih _ _ h
      refine ⟨ll :: lls, by simp [hs, h1], by simp [h2], ?_, ?_⟩
      · rw [h3, List.zip_cons_cons, List.countP_cons]; simp only; omega
      · rw [h4, List.zip_cons_cons, List.countP_cons]; simp only; omega

/-- **The accuracy count is right.** If a run gives a result, then every item
was scored, `loglik` holds the scores in the order of the items, and `right`
and `rightNorm` are the numbers of items that `judge` finds right. The items
are scored in tasks; a task's value is the value of its function, so the order
in which they finish does not matter. The accuracies are those counts, as
floats, over the number of items. -/
theorem runWith_counts (score : Item → Except String (Array Float)) (items : Array Item) (r : Result)
    (h : runWith score items = .ok r) :
    items.toList.map score = r.loglik.toList.map .ok ∧
    r.right = (items.toList.zip r.loglik.toList).countP (fun p => (judge p.1 p.2).1) ∧
    r.rightNorm = (items.toList.zip r.loglik.toList).countP (fun p => (judge p.1 p.2).2) ∧
    r.acc = r.right.toFloat / (max 1 items.size).toFloat ∧
    r.accNorm = r.rightNorm.toFloat / (max 1 items.size).toFloat := by
  have loop : ∀ (l : List Item) s,
      (forIn (l.map fun it => (it, Task.spawn fun _ => score it)) s fun x s => do
        let ll ← x.2.get
        if (judge x.1 ll).1 then
          if (judge x.1 ll).2 then pure (ForInStep.yield (s.1.push ll, s.2.1 + 1, s.2.2 + 1))
          else pure (ForInStep.yield (s.1.push ll, s.2.1 + 1, s.2.2))
        else if (judge x.1 ll).2 then pure (ForInStep.yield (s.1.push ll, s.2.1, s.2.2 + 1))
        else pure (ForInStep.yield (s.1.push ll, s.2.1, s.2.2)) :
          Except String (Array (Array Float) × Nat × Nat)) = l.foldlM (tally score) s := by
    intro l
    induction l with
    | nil => intro s; rfl
    | cons it l ih =>
      intro s
      simp only [List.map_cons, List.forIn_cons, List.foldlM_cons, tally, Task.spawn]
      cases hs : score it with
      | error e => rfl
      | ok ll =>
        cases ha : (judge it ll).1 <;> cases hb : (judge it ll).2 <;>
          simp only [ha, hb, bind, Except.bind, pure, Except.pure, Except.map, ite_true, ite_false,
            Bool.false_eq_true, Nat.add_zero] <;> exact ih _
  unfold runWith at h
  simp only [← Array.forIn_toList, Array.toList_map] at h
  erw [loop] at h
  cases hv : items.toList.foldlM (tally score) (#[], 0, 0) with
  | error e => rw [hv] at h; cases h
  | ok v =>
    rw [hv] at h
    cases h
    obtain ⟨lls, h1, h2, h3, h4⟩ := tally_counts score _ _ _ hv
    have h2 : v.1.toList = lls := by simp [h2]
    refine ⟨by rw [h2]; exact h1, ?_, ?_, rfl, rfl⟩
    · rw [h2]; simpa using h3
    · rw [h2]; simpa using h4

/-- The negative log-likelihood, in nats, of every token of `ids` after the
first. -/
def nll (c : Config) (ps : Params) (ids : Array Nat) : Float := Id.run do
  let (rows, _) := prefill c ps ids
  let mut s := 0.0
  for k in [1:ids.size] do
    s := s - logProb rows[k - 1]! ids[k]!
  return s

/-- Bits per byte of a text: `nll / (ln 2 · bytes)`. -/
def bitsPerByte (c : Config) (ps : Params) (tok : HfTokenizer.Tokenizer) (text : String) :
    Except String (Float × Float) := do
  let some ids := tok.encode text | throw "text does not encode"
  let n := nll c ps ids.toArray
  return (n, n / (Float.log 2 * text.utf8ByteSize.toFloat))

end LMProof.Eval
