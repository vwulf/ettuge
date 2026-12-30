import Ele.Ahead
import Ele.Nearest
import Ele.RandomAccess
import Ele.Runtime

/-!
# Parts: a search in a file, part by part

What `Ele.OnDisk` (vectors) and `Ele.KeywordsOnDisk` (words) have in common. The candidates
are cut into parts, each part's program returns its own best `k`, and `gather` merges them.
`runMemory_gather` proves that this is the search over all candidates.
-/

namespace Ele

/-- Perform a program on an open file; its failure is an `IO` error. -/
def RandomAccess.File.perform {α : Type} (f : RandomAccess.File)
    (x : Pending [RandomAccess, Abort RandomAccess.Error] α) : IO α :=
  (Exec.cons f.io (.cons (e := Abort RandomAccess.Error) (fun (o : AbortOp RandomAccess.Error) => match o with
    | .fail e => throw (.userError e.message)) .nil)).run x

namespace Nearest

/-- Merge the answers of `left` parts from `b` on, asking for `ahead` of them early. -/
def gather {es : List Sig} [Member (Fetch Nat (List Hit)) es] (k ahead : Nat) :
    (left b : Nat) → List Hit → Pending es (List Hit)
  | 0, _, best => .pure best
  | left + 1, b, best =>
    (Fetch.hint (List Hit) (List.range' b (min ahead (left + 1)))).bind fun _ =>
      (Fetch.get b).bind fun hits => gather k ahead left (b + 1) (merge k best hits)

theorem scan_congr (k : Nat) {f g : Nat → Int} : ∀ (left i : Nat) (acc : List Hit),
    (∀ j, i ≤ j → j < i + left → f j = g j) → scan k f left i acc = scan k g left i acc
  | 0, _, _, _ => rfl
  | left + 1, i, acc, h => by
    rw [scan, scan, h i (Nat.le_refl _) (by omega)]
    exact scan_congr k left (i + 1) _ fun j h1 h2 => h j (by omega) (by omega)

variable {es es' es'' : List Sig}

/-- The answers of parts, merged, are the search over all of `n` candidates, if each part's
program answers for its own `per` of them. -/
theorem gather_from [Remove (Fetch Nat (List Hit)) es es'] [Remove RandomAccess es' es''] (d : ByteArray)
    (k ahead n per : Nat) (score : Nat → Int) (part : Nat → Pending es' (List Hit))
    (hpart : ∀ b, b * per < n → ∀ f : List Hit → Pending es' (List Hit), RandomAccess.runMemory d ((part b).bind f) =
      RandomAccess.runMemory d (f (scan k score (min per (n - b * per)) (b * per) []))) :
    ∀ left b : Nat, (∀ c, c < left → (b + c) * per < n) → n ≤ (b + left) * per →
      RandomAccess.runMemory d (Fetch.run (es := es) part (gather k ahead left b (search k (min n (b * per)) score))) =
      .pure (d, search k n score)
  | 0, b, _, h => by
    rw [Nat.min_eq_left (by simpa using h)]
    rfl
  | left + 1, b, h1, h2 => by
    have hb : b * per < n := h1 0 (by omega)
    rw [gather, Fetch.run_hint, Fetch.run_get, hpart b hb,
      Nat.min_eq_right (by omega : b * per ≤ n), merge_scan]
    have := gather_from d k ahead n per score part hpart left (b + 1)
      (fun c hc => by have := h1 (c + 1) (by omega); rwa [show b + 1 + c = b + (c + 1) by omega])
      (by rwa [show b + 1 + left = b + (left + 1) by omega])
    rwa [show min n ((b + 1) * per) = b * per + min per (n - b * per) by
      rw [Nat.add_mul, Nat.one_mul]; omega] at this

theorem runMemory_gather [Remove (Fetch Nat (List Hit)) es es'] [Remove RandomAccess es' es''] (d : ByteArray)
    (k ahead n : Nat) {per : Nat} (hp : 0 < per) (score : Nat → Int) (part : Nat → Pending es' (List Hit))
    (hpart : ∀ b, b * per < n → ∀ f : List Hit → Pending es' (List Hit), RandomAccess.runMemory d ((part b).bind f) =
      RandomAccess.runMemory d (f (scan k score (min per (n - b * per)) (b * per) []))) :
    RandomAccess.runMemory d (Fetch.run (es := es) part (gather k ahead ((n + per - 1) / per) 0 [])) =
      .pure (d, search k n score) := by
  have := gather_from (es := es) d k ahead n per score part hpart ((n + per - 1) / per) 0
    (fun c hc => by
      have h : (c + 1) * per ≤ n + per - 1 := (Nat.le_div_iff_mul_le hp).1 hc
      rw [Nat.add_mul, Nat.one_mul] at h
      rw [Nat.zero_add]; omega)
    (by
      have h := Nat.lt_div_mul_add (a := n + per - 1) hp
      rw [Nat.zero_add]; omega)
  simpa [search, scan] using this

end Nearest
end Ele
