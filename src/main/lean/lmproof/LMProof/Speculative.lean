/-!
# Speculative decoding, greedy

Writing one token takes one pass of the model over one token, and most of that pass goes
into reading the weights. A pass over a few tokens reads them once too. So a **drafter**,
which is cheap and may be wrong, guesses the next tokens, and the model checks all the
guesses in one pass. One `round`:

1. the drafter guesses `g₁ … gₖ`;
2. the model reads the last token of the text and the guesses, and picks its own next token
   after each;
3. the guesses are kept up to the first that is not the model's pick, and that pick is
   added after them, so a round writes at least one token;
4. both caches are cut back to the text without its last token.

Everything here is for any model that reads tokens onto a cache (`Model`) and any drafter
(`Drafter`): `drafted` guesses with a second model, `lookup` copies from the text itself.

What is proved, from two laws of the model (`Model.Lawful`: a pass over many tokens gives
the logits of the plain model after each of them, and cutting its cache back is
forgetting):

* `write_eq`: the tokens written are the model's own greedy ones, whatever the drafter does.
* `round_holds`, `drafted_lawful`: after every round the model's cache is the one it would
  have after reading the text so far without its last token, and so is the drafting model's.
  The first theorem does not need the second half: with a wrong cache the guesses get worse,
  and nothing else shows it.
* `accepts_all`: a drafting model that would write what the model writes has every guess
  accepted. A drafter with a wrong cache would not.

`LMProof.SpeculativeExact` proves the laws for `LMProof.Decode`'s cache. Core Lean only.
-/

namespace LMProof.Speculative

variable {σ τ δ L : Type}

/-! ## What decodes -/

/-- A model that reads tokens onto a cache `σ`, with logits `L`. -/
structure Model (σ L : Type) where
  /-- Read tokens in one pass: the logits after each of them. -/
  read : σ → Array Nat → Array L × σ
  /-- The same when no logits are wanted. -/
  add : σ → Array Nat → σ
  /-- Forget all but the first `n` tokens. -/
  keep : σ → Nat → σ

/-- Something that guesses how a text goes on. -/
structure Drafter (δ : Type) where
  /-- Up to so many tokens to follow the text. More than that are ignored. -/
  guess : δ → Array Nat → Nat → List Nat × δ
  /-- Called once after each `guess`: of these guesses about this text, so many were right. -/
  settle : δ → Array Nat → List Nat → Nat → δ

/-- How many guesses are right: as far as they agree with the model's picks. -/
def agreed : List Nat → List Nat → Nat
  | g :: gs, w :: ws => if g = w then agreed gs ws + 1 else 0
  | _, _ => 0

/-- A text being written. Its last token is in neither cache yet. -/
structure State (σ δ : Type) where
  text : Array Nat
  model : σ
  drafter : δ

/-- One round with at most `k` guesses: the tokens to add to the text, how many were
guessed, and how many of those were right. The new text is the old one and those tokens. -/
def round (M : Model σ L) (pick : L → Nat) (D : Drafter δ) (k : Nat) (s : State σ δ) :
    (List Nat × Nat × Nat) × State σ δ :=
  let ⟨text, m, d⟩ := s
  let (g, d) := D.guess d text k
  let g := g.take k
  let (ls, m) := M.read m (text.back! :: g).toArray
  let want := ls.toList.map pick
  let a := agreed g want
  let new := g.take a ++ [want[a]!]
  let m := M.keep m (text.size + a)
  let d := D.settle d text g a
  ((new, g.length, a), { text := text ++ new, model := m, drafter := d })

/-- A list up to its first stop token, that one included. -/
def upto (stop : Nat → Bool) : List Nat → List Nat
  | [] => []
  | x :: xs => if stop x then [x] else x :: upto stop xs

/-- Write `n` tokens after the state's text, or fewer if a stop token comes, with at most
`k` guesses a round. Returns them, and each round's number of guesses and of right ones.
`fuel` is a bound on the number of rounds; `n` is enough. -/
def loop (M : Model σ L) (pick : L → Nat) (D : Drafter δ) (k : Nat) (stop : Nat → Bool) :
    (fuel n : Nat) → State σ δ → Array Nat → Array (Nat × Nat) → Array Nat × Array (Nat × Nat)
  | 0, _, _, out, log => (out, log)
  | _, 0, _, out, log => (out, log)
  | fuel + 1, n + 1, s, out, log =>
    -- A round adds one token more than it accepts.
    let ((new, stats), s) := round M pick D (min k n) s
    if new.any stop then (out ++ upto stop new, log.push stats)
    else loop M pick D k stop fuel (n + 1 - new.length) s (out ++ new) (log.push stats)

/-- Both caches get the prompt without its last token. -/
def start (M : Model σ L) (empty : σ) (drafter : Array Nat → δ) (prompt : Array Nat) : State σ δ :=
  { text := prompt, model := M.add empty prompt.pop, drafter := drafter prompt.pop }

/-- Continue `prompt` by `n` tokens. -/
def write (M : Model σ L) (pick : L → Nat) (D : Drafter δ) (empty : σ) (drafter : Array Nat → δ) (k : Nat)
    (prompt : Array Nat) (n : Nat) (stop : Nat → Bool := fun _ => false) : Array Nat × Array (Nat × Nat) :=
  loop M pick D k stop n n (start M empty drafter prompt) #[] #[]

/-! ## Two drafters -/

/-- `k` tokens by reading `last`, then each pick. -/
def chain [Inhabited L] (M : Model σ L) (pick : L → Nat) : Nat → σ → Nat → List Nat × σ
  | 0, d, _ => ([], d)
  | k + 1, d, last =>
    let (l, d) := M.read d #[last]
    let x := pick l[0]!
    let (xs, d) := chain M pick k d x
    (x :: xs, d)

/-- Guess with a model of its own. -/
def drafted [Inhabited L] (M : Model σ L) (pick : L → Nat) : Drafter σ where
  guess d text k := chain M pick k d text.back!
  settle d text g a :=
    -- The last guess has not been read. If all were right, its row belongs in the cache.
    let d := if a = g.length then M.add d #[(text.back! :: g).getLast!] else d
    M.keep d (text.size + a)

/-- Guess with no model: find the last earlier place where the text's final `m` tokens
occur, and copy what follows it ("prompt lookup"). -/
def lookup (m : Nat) : Drafter Unit where
  guess _ text k :=
    let n := text.size
    if n < m then ([], ()) else
    let found := (List.range (n - m)).reverse.find? fun i =>
      (List.range m).all fun j => text[i + j]! == text[n - m + j]!
    match found with
    | some i => ((text.extract (i + m) (i + m + k)).toList, ())
    | none => ([], ())
  settle _ _ _ _ := ()

/-! ## The laws -/

/-- What a model must satisfy. `Holds s t`: `s` is the cache after reading `t`. `after t` is
the plain model's logits after `t`. -/
structure Model.Lawful (M : Model σ L) (Holds : σ → List Nat → Prop) (after : List Nat → L) : Prop where
  logits : ∀ {s t} (ts : Array Nat), Holds s t →
    (M.read s ts).1.toList = (List.range ts.size).map fun i => after (t ++ ts.toList.take (i + 1))
  read : ∀ {s t} (ts : Array Nat), Holds s t → Holds (M.read s ts).2 (t ++ ts.toList)
  add : ∀ {s t} (ts : Array Nat), Holds s t → Holds (M.add s ts) (t ++ ts.toList)
  keep : ∀ {s t n}, Holds s t → n ≤ t.length → Holds (M.keep s n) (t.take n)

/-- What makes a drafter's own cache right: if it is that of the text without its last
token, it is so again after a round, for the text with the right guesses and any token more. -/
def Drafter.Lawful (D : Drafter δ) (Holds : δ → List Nat → Prop) : Prop :=
  ∀ d text k a, text ≠ #[] → Holds d text.toList.dropLast →
    let g := (D.guess d text k).1.take k
    a ≤ g.length → Holds (D.settle (D.guess d text k).2 text g a) (text.toList ++ g.take a)

/-! ## The plain way -/

/-- `n` tokens after `t`, one at a time, up to a stop token. -/
def plain (next : List Nat → Nat) (stop : Nat → Bool) : Nat → List Nat → List Nat
  | 0, _ => []
  | n + 1, t => if stop (next t) then [next t] else next t :: plain next stop n (t ++ [next t])

/-- `ys` is how the plain way goes on after `t`. -/
def Follows (next : List Nat → Nat) (t : List Nat) : List Nat → Prop
  | [] => True
  | y :: ys => y = next t ∧ Follows next (t ++ [y]) ys

theorem plain_follows {next : List Nat → Nat} {stop : Nat → Bool} : ∀ {ys t n}, Follows next t ys → ys.length ≤ n →
    plain next stop n t =
      if ys.any stop then upto stop ys else ys ++ plain next stop (n - ys.length) (t ++ ys) := by
  intro ys
  induction ys with
  | nil => intro t n _ _; simp
  | cons y ys ih =>
    intro t n ⟨h, h'⟩ hn
    obtain ⟨n, rfl⟩ : ∃ m, n = m + 1 := ⟨n - 1, by simp at hn; omega⟩
    subst h
    have hn : ys.length ≤ n := by simpa using hn
    simp only [plain, upto, List.any_cons]
    by_cases hs : stop (next t)
    · simp [hs]
    · simp only [hs, Bool.false_eq_true, ite_false, Bool.false_or, ih h' hn]
      split <;> simp

theorem agreed_le : ∀ g w : List Nat, agreed g w ≤ g.length
  | [], _ => by simp [agreed]
  | _ :: _, [] => by simp [agreed]
  | g :: gs, w :: ws => by
    have := agreed_le gs ws
    simp only [agreed]; split <;> simp <;> omega

/-- The model's picks after the text and each number of guesses. -/
def picks (next : List Nat → Nat) (t g : List Nat) : List Nat :=
  (List.range (g.length + 1)).map fun i => next (t ++ g.take i)

theorem picks_cons (next : List Nat → Nat) (t : List Nat) (g : Nat) (gs : List Nat) :
    picks next t (g :: gs) = next t :: picks next (t ++ [g]) gs := by
  simp [picks, List.range_succ_eq_map (n := gs.length + 1), Function.comp_def]

/-- The right guesses and the pick after them are what the plain way writes. -/
theorem accepted_follows (next : List Nat → Nat) : ∀ (g t : List Nat),
    Follows next t (g.take (agreed g (picks next t g)) ++ [(picks next t g)[agreed g (picks next t g)]!])
  | [], t => by simp [agreed, picks, Follows]
  | g :: gs, t => by
    rw [picks_cons]
    simp only [agreed]
    by_cases h : g = next t
    · simp only [h, ite_true, List.take_succ_cons, List.cons_append, Follows, true_and]
      simpa using accepted_follows next gs (t ++ [next t])
    · simp [h, Follows]

/-- If the guesses are what the plain way writes, all are right. -/
theorem agreed_all (next : List Nat → Nat) : ∀ (g t : List Nat), Follows next t g → agreed g (picks next t g) = g.length
  | [], _, _ => by simp [agreed]
  | g :: gs, t, ⟨h, h'⟩ => by
    rw [picks_cons, agreed, ite_eq_left h, agreed_all next gs _ h']; rfl

/-! ## A round -/

section Round
variable {M : Model σ L} {Holds : σ → List Nat → Prop} {after : List Nat → L}
  {pick : L → Nat} {D : Drafter δ}

theorem back_eq {text : Array Nat} (h : text ≠ #[]) : text.toList.dropLast ++ [text.back!] = text.toList := by
  have hl : text.toList ≠ [] := by simpa using h
  have : text.back! = text.toList.getLast hl := by
    have hs : 0 < text.size := Array.size_pos_iff.2 h
    rw [Array.back!, getElem!_pos text _ (by omega), List.getLast_eq_getElem]
    simp
  rw [this, List.dropLast_concat_getLast]

/-- The model's picks in the checking pass are the plain model's. -/
theorem want_eq (hM : M.Lawful Holds after) {s : State σ δ} (h0 : s.text ≠ #[])
    (h : Holds s.model s.text.toList.dropLast) (g : List Nat) :
    (M.read s.model (s.text.back! :: g).toArray).1.toList.map pick =
      picks (fun t => pick (after t)) s.text.toList g := by
  rw [hM.logits _ h]
  simp only [picks, List.map_map, List.size_toArray, List.length_cons]
  refine List.map_congr_left fun i _ => ?_
  simp only [Function.comp, List.take_succ_cons]
  rw [List.append_cons, back_eq h0]

/-- What a round's guesses are. -/
def guesses (D : Drafter δ) (k : Nat) (s : State σ δ) : List Nat := (D.guess s.drafter s.text k).1.take k

/-- **What a round writes**: a piece of what the plain way writes, whatever was guessed. -/
theorem round_eq (hM : M.Lawful Holds after) (k : Nat) {s : State σ δ} (h0 : s.text ≠ #[])
    (h : Holds s.model s.text.toList.dropLast) :
    let r := round M pick D k s
    let g := guesses D k s
    let a := agreed g (picks (fun t => pick (after t)) s.text.toList g)
    r.1 = (g.take a ++ [(picks (fun t => pick (after t)) s.text.toList g)[a]!], g.length, a) ∧
    r.2.text = s.text ++ r.1.1 ∧
    r.2.model = M.keep (M.read s.model (s.text.back! :: g).toArray).2 (s.text.size + a) ∧
    r.2.drafter = D.settle (D.guess s.drafter s.text k).2 s.text g a := by
  have w := want_eq (pick := pick) hM h0 h (guesses D k s)
  simp only [guesses] at w ⊢
  simp only [round, w, and_self]

theorem round_follows (hM : M.Lawful Holds after) (k : Nat) {s : State σ δ} (h0 : s.text ≠ #[])
    (h : Holds s.model s.text.toList.dropLast) :
    Follows (fun t => pick (after t)) s.text.toList (round M pick D k s).1.1 := by
  rw [(round_eq hM k h0 h).1]; exact accepted_follows _ _ _

theorem round_length (hM : M.Lawful Holds after) (k : Nat) {s : State σ δ} (h0 : s.text ≠ #[])
    (h : Holds s.model s.text.toList.dropLast) :
    0 < (round M pick D k s).1.1.length ∧ (round M pick D k s).1.1.length ≤ k + 1 := by
  rw [(round_eq hM k h0 h).1]
  have := agreed_le (guesses D k s) (picks (fun t => pick (after t)) s.text.toList (guesses D k s))
  have hk : (guesses D k s).length ≤ k := by simp [guesses]; omega
  simp; omega

/-- The new text without its last token. -/
theorem round_text (hM : M.Lawful Holds after) (k : Nat) {s : State σ δ} (h0 : s.text ≠ #[])
    (h : Holds s.model s.text.toList.dropLast) :
    (round M pick D k s).2.text ≠ #[] ∧
    (round M pick D k s).2.text.toList.dropLast = s.text.toList ++ (guesses D k s).take (round M pick D k s).1.2.2 := by
  have ⟨h1, h2, _⟩ := round_eq (pick := pick) (D := D) hM k h0 h
  rw [h2]
  constructor
  · intro e
    have := congrArg Array.toList e
    simp only [Array.toList_appendList, List.append_eq_nil_iff] at this
    exact h0 (by simpa using this.1)
  · rw [h1]; simp [← List.append_assoc]

/-- **The caches after a round.** If the model's cache is that of the text without its last
token, it is so again after the round, for the new text. The same for a lawful drafter's. -/
theorem round_holds (hM : M.Lawful Holds after) (k : Nat) {s : State σ δ} (h0 : s.text ≠ #[])
    (h : Holds s.model s.text.toList.dropLast) :
    let s' := (round M pick D k s).2
    Holds s'.model s'.text.toList.dropLast ∧
    ∀ {DHolds : δ → List Nat → Prop}, D.Lawful DHolds → DHolds s.drafter s.text.toList.dropLast →
      DHolds s'.drafter s'.text.toList.dropLast := by
  have ⟨h1, _, h3, h4⟩ := round_eq (pick := pick) (D := D) hM k h0 h
  have ht := (round_text (pick := pick) (D := D) hM k h0 h).2
  have ha := agreed_le (guesses D k s) (picks (fun t => pick (after t)) s.text.toList (guesses D k s))
  simp only
  rw [ht, h3, h4, h1]
  refine ⟨?_, fun hD hd => hD _ _ _ _ h0 hd ha⟩
  have hr := hM.read (s.text.back! :: guesses D k s).toArray h
  rw [List.append_cons, back_eq h0] at hr
  have := hM.keep (n := s.text.size + agreed (guesses D k s)
    (picks (fun t => pick (after t)) s.text.toList (guesses D k s))) hr (by simp; omega)
  rwa [List.take_append, Array.length_toList, Nat.add_sub_cancel_left,
    List.take_of_length_le (by simp)] at this

/-! ## The whole run -/

theorem loop_eq (hM : M.Lawful Holds after) (k : Nat) (stop : Nat → Bool) : ∀ (fuel n : Nat) (s : State σ δ)
    (out : Array Nat) (log : Array (Nat × Nat)), n ≤ fuel → s.text ≠ #[] → Holds s.model s.text.toList.dropLast →
    (loop M pick D k stop fuel n s out log).1 =
      out ++ plain (fun t => pick (after t)) stop n s.text.toList := by
  intro fuel
  induction fuel with
  | zero => intro n s out log hn _ _; obtain rfl : n = 0 := by omega
            simp [loop, plain]
  | succ fuel ih =>
    intro n s out log hn h0 h
    cases n with
    | zero => simp [loop, plain]
    | succ n =>
      have hf := round_follows (pick := pick) (D := D) hM (min k n) h0 h
      have ⟨hl, hl'⟩ := round_length (pick := pick) (D := D) hM (min k n) h0 h
      have ht := (round_eq (pick := pick) (D := D) hM (min k n) h0 h).2.1
      have h0' := (round_text (pick := pick) (D := D) hM (min k n) h0 h).1
      have h' := (round_holds (pick := pick) (D := D) hM (min k n) h0 h).1
      rw [plain_follows hf (by omega)]
      simp only [loop]
      generalize round M pick D (min k n) s = r at *
      obtain ⟨⟨new, stats⟩, s'⟩ := r
      simp only at *
      split
      · rfl
      · rw [ih _ _ _ _ (by omega) h0' h', ht]
        apply Array.ext'; simp

/-- **The output is the model's own.** Whatever the drafter guesses, `write` gives the
tokens of plain greedy decoding, also with stop tokens. -/
theorem write_eq (hM : M.Lawful Holds after) {empty : σ} (h : Holds empty []) (drafter : Array Nat → δ) (k : Nat)
    {prompt : Array Nat} (h0 : prompt ≠ #[]) (n : Nat) (stop : Nat → Bool) :
    (write M pick D empty drafter k prompt n stop).1 =
      (plain (fun t => pick (after t)) stop n prompt.toList).toArray := by
  unfold write
  rw [loop_eq hM k stop n n _ _ _ (Nat.le_refl n) h0 (by simpa [start] using hM.add prompt.pop h)]
  simp [start]

/-- The caches at the start are those of the prompt without its last token. -/
theorem start_holds (hM : M.Lawful Holds after) {empty : σ} (h : Holds empty []) (drafter : Array Nat → δ)
    (prompt : Array Nat) :
    let s := start M empty drafter prompt
    Holds s.model s.text.toList.dropLast := by
  simpa [start] using hM.add prompt.pop h

/-- After any number of rounds, with any numbers of guesses. -/
def rounds (M : Model σ L) (pick : L → Nat) (D : Drafter δ) (s : State σ δ) (ks : List Nat) : State σ δ :=
  ks.foldl (fun s k => (round M pick D k s).2) s

/-- **Both caches are right after every round.** -/
theorem rounds_hold (hM : M.Lawful Holds after) {DHolds : δ → List Nat → Prop} (hD : D.Lawful DHolds) :
    ∀ (ks : List Nat) {s : State σ δ}, s.text ≠ #[] → Holds s.model s.text.toList.dropLast →
    DHolds s.drafter s.text.toList.dropLast →
    let s' := rounds M pick D s ks
    Holds s'.model s'.text.toList.dropLast ∧ DHolds s'.drafter s'.text.toList.dropLast
  | [], _, _, h, h' => ⟨h, h'⟩
  | k :: ks, _, h0, h, h' =>
    have r := round_holds (pick := pick) (D := D) hM k h0 h
    rounds_hold hM hD ks (round_text hM k h0 h).1 r.1 (r.2 hD h')

/-- The text is never empty. -/
theorem rounds_text (hM : M.Lawful Holds after) : ∀ (ks : List Nat) {s : State σ δ}, s.text ≠ #[] →
    Holds s.model s.text.toList.dropLast → (rounds M pick D s ks).text ≠ #[]
  | [], _, h0, _ => h0
  | k :: ks, _, h0, h => rounds_text hM ks (round_text hM k h0 h).1 (round_holds (pick := pick) (D := D) hM k h0 h).1

end Round

/-! ## The drafting model -/

section Drafted
variable [Inhabited L] {M : Model σ L} {Holds : σ → List Nat → Prop} {after : List Nat → L} {pick : L → Nat}

theorem read_one (hM : M.Lawful Holds after) {d : σ} {t : List Nat} (h : Holds d t) (x : Nat) :
    (M.read d #[x]).1[0]! = after (t ++ [x]) := by
  have := hM.logits #[x] h
  rw [← Array.getElem!_toList, this]; simp

/-- `chain` writes the plain way's `k` tokens, and has read all but the last of them. -/
theorem chain_spec (hM : M.Lawful Holds after) : ∀ (k : Nat) {d : σ} {t : List Nat} (last : Nat), Holds d t →
    let r := chain M pick k d last
    r.1.length = k ∧ Follows (fun t => pick (after t)) (t ++ [last]) r.1 ∧
    Holds r.2 (t ++ (last :: r.1).dropLast)
  | 0, _, _, _, h => ⟨rfl, trivial, by simpa [chain] using h⟩
  | k + 1, d, t, last, h => by
    have ih := chain_spec hM k (pick (after (t ++ [last]))) (hM.read #[last] h)
    simp only [chain, read_one hM h]
    refine ⟨by simp [ih.1], ⟨rfl, ih.2.1⟩, ?_⟩
    simpa [List.dropLast_cons_cons] using ih.2.2

/-- If the drafting model has read all but its last guess, `settle` leaves the cache of the
text and the right guesses. -/
theorem settled (hM : M.Lawful Holds after) (pick : L → Nat) {d : σ} {text : Array Nat} {g : List Nat} {a : Nat}
    (h0 : text ≠ #[]) (hc : Holds d (text.toList.dropLast ++ (text.back! :: g).dropLast)) (ha : a ≤ g.length) :
    Holds ((drafted M pick).settle d text g a) (text.toList ++ g.take a) := by
  simp only [drafted]
  have hb := back_eq h0
  have fin : ∀ {d'' : σ} {u : List Nat}, Holds d'' u → text.size + a ≤ u.length →
      u.take (text.size + a) = text.toList ++ g.take a →
      Holds (M.keep d'' (text.size + a)) (text.toList ++ g.take a) :=
    fun h hu e => e ▸ hM.keep h hu
  split
  · next e =>
    have hr := hM.add #[(text.back! :: g).getLast!] hc
    have hu : text.toList.dropLast ++ (text.back! :: g).dropLast ++ [(text.back! :: g).getLast!] =
        text.toList ++ g := by
      rw [List.append_assoc, List.getLast!_cons_eq_getLastD, ← List.getLast_eq_getLastD (by simp),
        List.dropLast_concat_getLast, List.append_cons, hb]
    simp only at hr
    rw [hu] at hr
    refine fin hr (by simp [e]) ?_
    rw [List.take_append, List.take_of_length_le (by simp)]; simp [e]
  · next e =>
    have hlt : a < g.length := by omega
    have hu : text.toList.dropLast ++ (text.back! :: g).dropLast = text.toList ++ g.dropLast := by
      obtain ⟨x, xs, e'⟩ := List.exists_cons_of_length_pos (l := g) (by omega)
      rw [e', List.dropLast_cons_cons, List.append_cons, hb]
    rw [hu] at hc
    refine fin hc (by simp; omega) ?_
    rw [List.take_append, List.take_of_length_le (by simp)]
    rw [Array.length_toList, Nat.add_sub_cancel_left, List.dropLast_eq_take, List.take_take,
      Nat.min_eq_left (by omega)]

/-- The drafting model's cache is right after a round, also when all its guesses were. -/
theorem drafted_lawful (hM : M.Lawful Holds after) : (drafted M pick).Lawful Holds := by
  intro d text k a h0 h g ha
  have ⟨hl, _, hc⟩ := chain_spec (pick := pick) hM k text.back! h
  have hg : g = (chain M pick k d text.back!).1 := by
    show List.take k _ = _
    exact List.take_of_length_le (by simp only [drafted]; omega)
  rw [← hg] at hc
  exact settled hM pick h0 hc ha

/-- **A drafter that agrees is never refused.** If the drafting model writes what the model
writes, every guess of every round is right. -/
theorem accepts_all {σ' : Type} {T : Model σ' L} {THolds : σ' → List Nat → Prop} {after' : List Nat → L}
    (hT : T.Lawful THolds after') (hM : M.Lawful Holds after) (same : ∀ t, pick (after t) = pick (after' t))
    (k : Nat) {s : State σ' σ} (h0 : s.text ≠ #[]) (h : THolds s.model s.text.toList.dropLast)
    (hd : Holds s.drafter s.text.toList.dropLast) :
    (round T pick (drafted M pick) k s).1.2 = (k, k) := by
  have ⟨hl, hf, _⟩ := chain_spec (pick := pick) hM k s.text.back! hd
  have hg : guesses (drafted M pick) k s = (chain M pick k s.drafter s.text.back!).1 := by
    show List.take k _ = _
    exact List.take_of_length_le (by simp only [drafted]; omega)
  rw [(round_eq hT k h0 h).1, hg]
  rw [back_eq h0, show (fun t => pick (after t)) = fun t => pick (after' t) from funext same] at hf
  simp only [agreed_all _ _ _ hf, hl]

end Drafted

end LMProof.Speculative
