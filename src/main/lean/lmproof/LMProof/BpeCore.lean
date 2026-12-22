import Std.Data.HashMap

/-!
# What both BPE tokenizers share

`LMProof.Bpe` (our own, trained here) and `LMProof.HfTokenizer` (Hugging Face
`tokenizer.json` files) differ in how they cut text into pieces and where their
merges come from. Everything else is here, once:

* `mergePair`: one merge, everywhere it occurs in a list of ids.
* `bpe`: repeatedly make the adjacent pair with the lowest rank, the rule GPT-2
  and the `tokenizers` library use. A merge is made only if the merged token
  spells its two parts (`tbl c = tbl a ++ tbl b`), checked at run time.
* `splitLens` and `catMap`: cut a list into pieces, and concatenate the pieces'
  encodings when each may fail.
* `utf8?`: bytes back to text.

**Proved**: a merge that spells its parts keeps the bytes (`flat_mergePair`), so
`bpe` does (`flat_bpe`) for any rank function and any table; cutting loses and
adds nothing (`flatten_splitLens`); and pieces whose ids spell them concatenate
to ids that spell the whole (`flat_catMap`). Each tokenizer's `decode_encode`
is built from these.

Core Lean only.
-/

namespace LMProof.BpeCore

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

/-! ## Lowest rank first -/

/-- `rank a b` is `(rank, id of the merged token)` when `a, b` merge. -/
abbrev Ranks := Nat → Nat → Option (Nat × Nat)

/-- The adjacent pair with the lowest rank, if any pair has a merge (the first
such pair on ties). -/
def bestPair (rank : Ranks) : List Nat → Option (Nat × Nat × Nat × Nat)
  | a :: b :: rest =>
    let here := (rank a b).map fun (r, c) => (r, a, b, c)
    match here, bestPair rank (b :: rest) with
    | some h, some o => some (if o.1 < h.1 then o else h)
    | some h, none => some h
    | none, o => o
  | _ => none

/-- BPE on a list of ids: merge the lowest-ranked pair everywhere it occurs, and
repeat, for at most `fuel` rounds (each round shortens the list, so its length
is enough). A merge is made only if the merged token spells its parts; if not,
BPE stops there. -/
def bpe (rank : Ranks) (tbl : Nat → List UInt8) : Nat → List Nat → List Nat
  | 0, xs => xs
  | fuel + 1, xs =>
    match bestPair rank xs with
    | some (_, a, b, c) =>
      if tbl c = tbl a ++ tbl b then bpe rank tbl fuel (mergePair a b c xs) else xs
    | none => xs

theorem flat_bpe (rank : Ranks) (tbl : Nat → List UInt8) : ∀ (fuel : Nat) (xs : List Nat),
    flat tbl (bpe rank tbl fuel xs) = flat tbl xs
  | 0, _ => rfl
  | fuel + 1, xs => by
    unfold bpe
    split
    · next a b c _ =>
      split
      · next h => rw [flat_bpe rank tbl fuel, flat_mergePair _ _ _ _ h]
      · rfl
    · rfl

/-! ## Cutting into pieces, and putting them back -/

/-- Cut `xs` into pieces of the given lengths; whatever is left is the last piece. -/
def splitLens {α} : List Nat → List α → List (List α)
  | [], [] => []
  | [], xs => [xs]
  | n :: ns, xs => xs.take n :: splitLens ns (xs.drop n)

theorem flatten_splitLens {α} : ∀ (ns : List Nat) (xs : List α), (splitLens ns xs).flatten = xs
  | [], [] => rfl
  | [], _ :: _ => by simp [splitLens]
  | n :: ns, xs => by
    simp only [splitLens, List.flatten_cons, flatten_splitLens ns]
    exact List.take_append_drop n xs

/-- `f` on every element, concatenated; `none` if any is `none`. -/
def catMap {α} (f : α → Option (List Nat)) : List α → Option (List Nat)
  | [] => some []
  | x :: xs =>
    match f x, catMap f xs with
    | some a, some b => some (a ++ b)
    | _, _ => none

theorem flat_catMap {α} (tbl : Nat → List UInt8) (f : α → Option (List Nat)) (g : α → List UInt8)
    (hf : ∀ x ids, f x = some ids → flat tbl ids = g x) :
    ∀ (xs : List α) (ids : List Nat), catMap f xs = some ids → flat tbl ids = xs.flatMap g
  | [], ids, h => by simp [catMap] at h; subst h; rfl
  | x :: xs, ids, h => by
    simp only [catMap] at h
    split at h
    · next a b ha hb =>
      simp only [Option.some.injEq] at h
      subst h
      have h1 := hf x a ha
      have h2 := flat_catMap tbl f g hf xs b hb
      simp only [flat, List.flatMap_append, List.flatMap_cons] at *
      rw [h1, h2]
    · simp at h

/-- Encoding every piece with an encoder that cannot fail: the ids spell the
whole when each piece's ids spell the piece. -/
theorem flat_flatMap {α} (tbl : Nat → List UInt8) (f : α → List Nat) (g : α → List UInt8)
    (hf : ∀ x, flat tbl (f x) = g x) (xs : List α) : flat tbl (xs.flatMap f) = xs.flatMap g := by
  simp only [flat, List.flatMap_assoc] at *
  simp only [hf]

/-- Bytes as text; `none` if they are not valid UTF-8 (a cut in the middle of a
character). -/
def utf8? (bs : List UInt8) : Option String := String.fromUTF8? ⟨bs.toArray⟩

end LMProof.BpeCore
