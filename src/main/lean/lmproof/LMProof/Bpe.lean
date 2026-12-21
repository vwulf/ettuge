import Std.Data.HashMap

/-!
# A byte-level BPE tokenizer (Roadmap 6, pipeline step 1)

Text is UTF-8 bytes. Tokens `0 … 255` are the bytes themselves; merge number `r`
makes token `256 + r` out of two earlier tokens that stood side by side. This is
the scheme GPT-2 and Llama 3 use, without their regex pre-split and byte-to-
character remapping.

* `chunks` cuts the bytes into words (a space or newline starts a new word and a
  change between letters and punctuation ends one), so merges never cross a word
  boundary.
* `train` learns merges from a corpus: count adjacent pairs inside words, merge the
  most frequent (ties go to the smallest pair, so training is deterministic),
  repeat.
* `encode` applies the merges to each word in the order they were learned.
  Applying them in order is the usual "lowest-ranked pair first" rule: a pair of
  rank `q` is made of tokens older than `256 + q`, so once merge `r` has run no
  pair of rank below `r` can appear again.
* `decode` replaces every token by its bytes.

**Proved** (`decode_encode`): for every tokenizer and every byte string,
`decode (encode bs) = bs`. A tokenizer carries the proof that each merge only
refers to tokens that already exist, and `Tokenizer.ofMerges?` checks that when
merges are loaded from a file.

Core Lean only.
-/

namespace LMProof.Bpe

/-! ## Pre-splitting into words -/

/-- 0 = space or newline, 1 = letter, digit or any non-ASCII byte (so UTF-8
sequences, e.g. Kannada, stay inside a word), 2 = punctuation and the rest. -/
def byteClass (b : UInt8) : Nat :=
  if b = 32 || b = 10 || b = 9 || b = 13 then 0
  else if b ≥ 128 || (b ≥ 48 && b ≤ 57) || (b ≥ 65 && b ≤ 90) || (b ≥ 97 && b ≤ 122) then 1
  else 2

/-- Does a new word start at `y`, the byte after `x`? At every space, and where the
class changes, except that a space joins the word after it (`" word"`). -/
def boundary (x y : UInt8) : Bool :=
  byteClass y == 0 || (byteClass x != byteClass y && byteClass x != 0)

/-- Cut bytes into words. -/
def chunks : List UInt8 → List (List UInt8)
  | [] => []
  | x :: xs =>
    match chunks xs with
    | [] => [[x]]
    | c :: cs =>
      match c with
      | [] => [x] :: cs
      | y :: _ => if boundary x y then [x] :: c :: cs else (x :: c) :: cs

theorem flatten_chunks (bs : List UInt8) : (chunks bs).flatten = bs := by
  induction bs with
  | nil => rfl
  | cons x xs ih =>
    unfold chunks
    rcases h : chunks xs with _ | ⟨c, cs⟩
    · rw [h] at ih; simp_all
    · rw [h] at ih
      rcases c with _ | ⟨y, t⟩
      · simp_all
      · simp only; split <;> simp_all

/-! ## One merge -/

/-- Replace every non-overlapping occurrence of `a, b`, left to right, by `c`. -/
def mergePair (a b c : Nat) : List Nat → List Nat
  | [] => []
  | [x] => [x]
  | x :: y :: rest =>
    if x = a ∧ y = b then c :: mergePair a b c rest else x :: mergePair a b c (y :: rest)

/-- The bytes of a list of tokens, given each token's bytes. -/
def flat (tbl : Nat → List UInt8) (xs : List Nat) : List UInt8 := xs.flatMap tbl

/-- A merge keeps the bytes the same, as long as `c` spells `a` then `b`. -/
theorem flat_mergePair (tbl : Nat → List UInt8) (a b c : Nat) (h : tbl c = tbl a ++ tbl b)
    (xs : List Nat) : flat tbl (mergePair a b c xs) = flat tbl xs := by
  induction xs using mergePair.induct a b with
  | case1 => rfl
  | case2 => rfl
  | case3 x y rest hxy ih =>
    obtain ⟨rfl, rfl⟩ := hxy
    simp_all [mergePair, flat]
  | case4 x y rest hxy ih =>
    simp only [mergePair, hxy, ite_false]
    simp only [flat, List.flatMap_cons] at ih ⊢
    rw [ih]

/-! ## The tokenizer -/

/-- A merge: the tokens `a` and `b`, side by side, become one. -/
structure Merge where
  a : Nat
  b : Nat
  deriving BEq, Repr, Inhabited, Hashable

/-- Every merge `r` refers only to tokens below `256 + r`, i.e. ones that exist. -/
def wf : Nat → List Merge → Bool
  | _, [] => true
  | r, m :: ms => m.a < 256 + r && m.b < 256 + r && wf (r + 1) ms

structure Tokenizer where
  merges : List Merge
  wf_merges : wf 0 merges = true

/-- Load merges, checking that each refers to tokens that exist. -/
def Tokenizer.ofMerges? (ms : List Merge) : Option Tokenizer :=
  if h : wf 0 ms = true then some ⟨ms, h⟩ else none

def Tokenizer.vocabSize (t : Tokenizer) : Nat := 256 + t.merges.length

/-- The bytes of every token: `0 … 255` stand for themselves, merge `r` appends the
bytes of its two parts. Built once; `decode` looks tokens up in it. -/
def table (ms : List Merge) : Array (List UInt8) :=
  ms.foldl (fun acc m => acc.push (acc.getD m.a [] ++ acc.getD m.b []))
    ((List.range 256).map (fun i => [i.toUInt8])).toArray

/-- Apply merges `r, r+1, …` to one word, in order. -/
def applyMerges : Nat → List Merge → List Nat → List Nat
  | _, [], xs => xs
  | r, m :: ms, xs => applyMerges (r + 1) ms (mergePair m.a m.b (256 + r) xs)

def Tokenizer.encodeWord (t : Tokenizer) (w : List UInt8) : List Nat :=
  applyMerges 0 t.merges (w.map (·.toNat))

/-- Bytes to tokens. -/
def Tokenizer.encode (t : Tokenizer) (bs : List UInt8) : List Nat :=
  (chunks bs).flatMap t.encodeWord

/-- Tokens to bytes. -/
def Tokenizer.decode (t : Tokenizer) (xs : List Nat) : List UInt8 :=
  flat (fun i => (table t.merges).getD i []) xs

def Tokenizer.encodeString (t : Tokenizer) (s : String) : List Nat := t.encode s.toUTF8.toList

/-- Tokens to text; bytes that are not valid UTF-8 (a cut in the middle of a
character) come back as `none`. -/
def Tokenizer.decodeString? (t : Tokenizer) (xs : List Nat) : Option String :=
  String.fromUTF8? ⟨(t.decode xs).toArray⟩

/-! ## Round trip -/

/-- What `decode` needs from the table, merge by merge. -/
def Consistent (tbl : Nat → List UInt8) : Nat → List Merge → Prop
  | _, [] => True
  | r, m :: ms => tbl (256 + r) = tbl m.a ++ tbl m.b ∧ Consistent tbl (r + 1) ms

theorem flat_applyMerges (tbl : Nat → List UInt8) :
    ∀ (r : Nat) (ms : List Merge) (xs : List Nat), Consistent tbl r ms →
      flat tbl (applyMerges r ms xs) = flat tbl xs
  | _, [], _, _ => rfl
  | r, m :: ms, xs, ⟨h, hs⟩ => by
    rw [applyMerges, flat_applyMerges tbl (r + 1) ms _ hs, flat_mergePair tbl _ _ _ h]

/-- The bytes table of `table`, as a function. -/
def tableFn (ms : List Merge) (i : Nat) : List UInt8 := (table ms).getD i []

/-- Folding pushes onto an array keeps the entries already there. -/
theorem getD_foldl_push (ms : List Merge) (acc : Array (List UInt8)) (i : Nat)
    (hi : i < acc.size) :
    (ms.foldl (fun acc m => acc.push (acc.getD m.a [] ++ acc.getD m.b [])) acc).getD i [] =
      acc.getD i [] := by
  induction ms generalizing acc with
  | nil => rfl
  | cons m ms ih =>
    simp only [List.foldl_cons]
    rw [ih _ (by simp; omega)]
    simp [Array.getD, Array.getElem_push, hi] <;> omega

theorem size_foldl_push (ms : List Merge) (acc : Array (List UInt8)) :
    (ms.foldl (fun acc m => acc.push (acc.getD m.a [] ++ acc.getD m.b [])) acc).size =
      acc.size + ms.length := by
  induction ms generalizing acc with
  | nil => rfl
  | cons m ms ih => simp only [List.foldl_cons, ih, Array.size_push, List.length_cons]; omega

/-- The general form: folding the rest of the merges onto a table that already
holds the first `r` merged tokens. -/
theorem consistent_foldl (acc : Array (List UInt8)) :
    ∀ (r : Nat) (ms : List Merge), acc.size = 256 + r → wf r ms = true →
      Consistent
        (fun i => (ms.foldl (fun acc m => acc.push (acc.getD m.a [] ++ acc.getD m.b [])) acc).getD i [])
        r ms
  | _, [], _, _ => trivial
  | r, m :: ms, hs, hw => by
    simp only [wf, Bool.and_eq_true, decide_eq_true_eq] at hw
    obtain ⟨⟨ha, hb⟩, hw⟩ := hw
    let acc' := acc.push (acc.getD m.a [] ++ acc.getD m.b [])
    have hs' : acc'.size = 256 + (r + 1) := by simp [acc', hs]; omega
    refine ⟨?_, ?_⟩
    · simp only [List.foldl_cons]
      have h1 := getD_foldl_push ms acc' (256 + r) (by simp [acc', hs])
      have h2 := getD_foldl_push ms acc' m.a (by simp [acc', hs]; omega)
      have h3 := getD_foldl_push ms acc' m.b (by simp [acc', hs]; omega)
      rw [h1, h2, h3]
      have ha' : m.a < 256 + r + 1 := by omega
      have hb' : m.b < 256 + r + 1 := by omega
      simp [acc', Array.getD, Array.getElem_push, hs, ha, hb, ha', hb']
    · exact consistent_foldl acc' (r + 1) ms hs' hw

theorem consistent_table (t : Tokenizer) : Consistent (tableFn t.merges) 0 t.merges :=
  consistent_foldl _ 0 t.merges (by simp) t.wf_merges

/-- Bytes `0 … 255` decode to themselves. -/
theorem tableFn_byte (ms : List Merge) (b : UInt8) : tableFn ms b.toNat = [b] := by
  unfold tableFn table
  rw [getD_foldl_push _ _ _ (by simp; exact b.toNat_lt)]
  simp [Array.getD, b.toNat_lt]

/-- **Round trip**: decoding what was encoded gives back the same bytes, for any
tokenizer and any input. -/
theorem decode_encode (t : Tokenizer) (bs : List UInt8) : t.decode (t.encode bs) = bs := by
  have hw : ∀ w : List UInt8, flat (tableFn t.merges) (t.encodeWord w) = w := by
    intro w
    rw [Tokenizer.encodeWord, flat_applyMerges _ 0 _ _ (consistent_table t)]
    induction w with
    | nil => rfl
    | cons b w ih => simp_all [flat, tableFn_byte]
  have e : t.decode (t.encode bs) = (chunks bs).flatMap fun w => flat (tableFn t.merges) (t.encodeWord w) := by
    simp only [Tokenizer.decode, Tokenizer.encode, flat, List.flatMap_assoc]; rfl
  rw [e]
  simp only [hw]
  have h := flatten_chunks bs
  rw [List.flatten_eq_flatMap] at h
  exact h

/-! ## Training -/

/-- Count adjacent pairs inside every word, weighted by how often the word occurs. -/
def pairCounts (words : Array (List Nat × Nat)) : Std.HashMap (Nat × Nat) Nat := Id.run do
  let mut m : Std.HashMap (Nat × Nat) Nat := {}
  for (w, n) in words do
    let mut prev : Option Nat := none
    for x in w do
      if let some p := prev then
        m := m.insert (p, x) (m.getD (p, x) 0 + n)
      prev := some x
  return m

/-- The most frequent pair; ties go to the smallest `(a, b)`. -/
def best (m : Std.HashMap (Nat × Nat) Nat) : Option ((Nat × Nat) × Nat) :=
  m.fold (init := none) fun acc p n =>
    match acc with
    | none => some (p, n)
    | some (q, k) =>
      if n > k || (n == k && (p.1 < q.1 || (p.1 == q.1 && p.2 < q.2))) then some (p, n) else acc

/-- Distinct words of a corpus with their counts, as byte tokens, in first-seen
order (so training does not depend on hash order). -/
def wordCounts (bs : List UInt8) : Array (List Nat × Nat) := Id.run do
  let mut idx : Std.HashMap (List UInt8) Nat := {}
  let mut out : Array (List Nat × Nat) := #[]
  for w in chunks bs do
    match idx.get? w with
    | some i => out := out.modify i fun (t, n) => (t, n + 1)
    | none =>
      idx := idx.insert w out.size
      out := out.push (w.map (·.toNat), 1)
  return out

/-- Learn up to `numMerges` merges from a corpus. Stops early when no pair occurs
at least twice. -/
def trainMerges (bs : List UInt8) (numMerges : Nat) : List Merge := Id.run do
  let mut words := wordCounts bs
  let mut merges : Array Merge := #[]
  for r in [0:numMerges] do
    match best (pairCounts words) with
    | some ((a, b), n) =>
      if n < 2 then break
      merges := merges.push ⟨a, b⟩
      words := words.map fun (w, k) => (mergePair a b (256 + r) w, k)
    | none => break
  return merges.toList

/-- Train a tokenizer. Training only ever merges tokens that exist, but the check
is cheap, so it is made rather than proved: a failure would fall back to bytes. -/
def train (bs : List UInt8) (numMerges : Nat) : Tokenizer :=
  (Tokenizer.ofMerges? (trainMerges bs numMerges)).getD ⟨[], rfl⟩

/-! ## Saving -/

/-- One merge per line, `a b`, in order (the shape of GPT-2's `merges.txt`, with
token ids in place of strings). -/
def Tokenizer.toText (t : Tokenizer) : String :=
  String.join (t.merges.map fun m => s!"{m.a} {m.b}\n")

def Tokenizer.ofText? (s : String) : Option Tokenizer := do
  let lines := (s.splitOn "\n").filter (· ≠ "")
  let ms ← lines.mapM fun l =>
    match l.splitOn " " with
    | [a, b] => do pure (Merge.mk (← a.toNat?) (← b.toNat?))
    | _ => none
  Tokenizer.ofMerges? ms

/-! ## Checks that run while this file compiles -/

private def demo : Tokenizer := train "the cat sat on the mat; the cat ate the rat".toUTF8.toList 10

#guard demo.merges.length > 0
#guard demo.decodeString? (demo.encodeString "the cat sat on the mat") == some "the cat sat on the mat"
#guard (demo.encodeString "the cat").length < "the cat".length
#guard ((Tokenizer.ofText? demo.toText).map (·.merges)) == some demo.merges
#guard (Tokenizer.ofMerges? [⟨300, 1⟩]).isNone
#guard chunks "a b, cd".toUTF8.toList == ["a".toUTF8.toList, " b".toUTF8.toList,
  ",".toUTF8.toList, " cd".toUTF8.toList]

end LMProof.Bpe
