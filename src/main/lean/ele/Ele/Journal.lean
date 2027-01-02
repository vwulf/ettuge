import Ele.Records

/-!
# A journal: what a program must still know after a crash

A program may be stopped at any moment, also in the middle of a write. A journal is a file of entries, one after another, and a new one is
written behind the others: nothing that was written before is touched. `add` returns when the drive has the entry, so what a program says after
`add` it will still know when it is started again. `open` gives the entries back, and cuts off one that is not all there.

`entries_cut` proves that from a journal whose last entry was cut short anywhere all the others are read, and no part of that one;
`entries_whole` that all are read if nothing was cut. So whoever opens the journal finds what it held before `add`, or what it was to hold
after it, and nothing in between (`open_after_crash`).

**What is not proved.** A drive may also keep a later part of an entry and lose an earlier one. For that each entry has a check sum, and one
whose sum is wrong ends the journal too: this finds all but one in 2⁶⁴ of such entries, if they are like random ones. That the drive has what it
says it has is believed.

The journal only grows. `Journal.restart` replaces it by a new one that holds a single entry, for a program that wants the last one only.
-/

namespace Ele
namespace Journal

open RandomAccess (Bytes.slice)

/-- A check sum of 64 bits (FNV-1a). It finds accidents, not forgeries. -/
def sum (b : ByteArray) : Nat := (b.data.foldl (fun (h : UInt64) x => (h ^^^ x.toUInt64) * 1099511628211) 14695981039346656037).toNat

/-- An entry in the file: its length, its check sum, and it. -/
def entry (r : ByteArray) : ByteArray := le8 r.size ++ le8 (sum r) ++ r

def encode (rs : List ByteArray) : ByteArray := flat (rs.map entry)

/-- The entry at `o`, if one is there and whole. -/
def entryAt (b : ByteArray) (o : Nat) : Option ByteArray :=
  if o + 16 ≤ b.size then
    let n := u64 b o
    if o + 16 + n ≤ b.size then
      let r := Bytes.slice b (o + 16) n
      if sum r = u64 b (o + 8) then some r else none
    else none
  else none

/-- The entries from `o` on, and where the last one ends. An entry takes at least 16 bytes, so `n` is enough if it is the file's size. -/
def entriesFrom (b : ByteArray) : Nat → Nat → List ByteArray × Nat
  | 0, o => ([], o)
  | n + 1, o => match entryAt b o with
    | none => ([], o)
    | some r => let (rs, e) := entriesFrom b n (o + 16 + r.size); (r :: rs, e)

def entries (b : ByteArray) : List ByteArray × Nat := entriesFrom b (b.size + 1) 0

theorem size_entry (r : ByteArray) : (entry r).size = 16 + r.size := by simp [entry, size_le8]

theorem sum_lt (r : ByteArray) : sum r < 2 ^ 64 := UInt64.toNat_lt _

/-- An entry with something before it and something behind it is found. -/
theorem entryAt_mid (x r z : ByteArray) (h : r.size < 2 ^ 64) : entryAt (x ++ entry r ++ z) x.size = some r := by
  have h1 : u64 (x ++ entry r ++ z) x.size = r.size := by
    have := u64_mid x (le8 (sum r) ++ r ++ z) r.size x.size rfl h
    simpa [entry, ByteArray.append_assoc] using this
  have h2 : u64 (x ++ entry r ++ z) (x.size + 8) = sum r := by
    have := u64_mid (x ++ le8 r.size) (r ++ z) (sum r) (x.size + 8) (by simp [size_le8]) (sum_lt r)
    simpa [entry, ByteArray.append_assoc] using this
  have h3 : Bytes.slice (x ++ entry r ++ z) (x.size + 16) r.size = r := by
    have := slice_mid (x ++ le8 r.size ++ le8 (sum r)) r z (x.size + 16) r.size (by simp [size_le8, Nat.add_assoc]) rfl
    simpa [entry, ByteArray.append_assoc] using this
  have hs : (x ++ entry r ++ z).size = x.size + 16 + r.size + z.size := by simp [size_entry, Nat.add_assoc]
  simp only [entryAt, h1, h2, h3, hs]
  rw [ite_eq_left (by omega), ite_eq_left (by omega)]; simp

/-- The beginning of an entry, without its end, is not one. -/
theorem entryAt_cut (x r t u : ByteArray) (h : r.size < 2 ^ 64) (ht : t ++ u = entry r) (hu : u.size ≠ 0) : entryAt (x ++ t) x.size = none := by
  have hs := congrArg ByteArray.size ht
  simp only [ByteArray.size_append, size_entry] at hs
  unfold entryAt
  by_cases h16 : x.size + 16 ≤ (x ++ t).size
  · rw [ite_eq_left h16]
    have h8 : u64 (x ++ t) x.size = r.size := by
      have h1 := u64_mid x (le8 (sum r) ++ r) r.size x.size rfl h
      have h2 : x ++ le8 r.size ++ (le8 (sum r) ++ r) = x ++ t ++ u := by
        rw [ByteArray.append_assoc (a := x) (b := t) (c := u), ht]; simp [entry, ByteArray.append_assoc]
      rw [h2] at h1
      have h3 : (x ++ t ++ u).extract x.size (x.size + 8) = (x ++ t).extract x.size (x.size + 8) := by
        rw [ByteArray.extract_append, show x.size - (x ++ t).size = 0 by omega, show x.size + 8 - (x ++ t).size = 0 by omega]
        simp
      rw [← h1, u64, u64, h3]
    simp only [h8]
    rw [ite_eq_right (by simp only [ByteArray.size_append] at h16 ⊢; omega)]
  · rw [ite_eq_right h16]

theorem entriesFrom_flat (t : ByteArray) : ∀ (rs : List ByteArray) (x : ByteArray) (n : Nat), (∀ r ∈ rs, r.size < 2 ^ 64) → rs.length < n →
    entryAt (x ++ encode rs ++ t) (x ++ encode rs).size = none → entriesFrom (x ++ encode rs ++ t) n x.size = (rs, (x ++ encode rs).size) := by
  intro rs
  induction rs with
  | nil =>
    intro x n _ hn h
    obtain ⟨n, rfl⟩ : ∃ k, n = k + 1 := ⟨n - 1, by simp at hn; omega⟩
    simp only [encode, List.map_nil, flat, ByteArray.append_empty] at h ⊢
    simp [entriesFrom, h]
  | cons r rs ih =>
    intro x n hr hn h
    obtain ⟨n, rfl⟩ : ∃ k, n = k + 1 := ⟨n - 1, by simp at hn; omega⟩
    have e : x ++ encode (r :: rs) = (x ++ entry r) ++ encode rs := by simp [encode, flat, ByteArray.append_assoc]
    rw [e] at h ⊢
    have h1 := entryAt_mid x r (encode rs ++ t) (hr r (by simp))
    rw [← ByteArray.append_assoc] at h1
    have h2 := ih (x ++ entry r) n (fun q hq => hr q (by simp [hq])) (by simpa using hn) h
    have h3 : x.size + 16 + r.size = (x ++ entry r).size := by simp [size_entry, Nat.add_assoc]
    simp only [entriesFrom, h1, h3, h2]

theorem length_le_size : ∀ rs : List ByteArray, rs.length ≤ (encode rs).size
  | [] => by simp
  | r :: rs => by
    have := length_le_size rs
    simp only [encode, List.map_cons, flat, ByteArray.size_append, size_entry, List.length_cons] at this ⊢; omega

/-- **A journal that was not cut gives back its entries.** -/
theorem entries_whole (rs : List ByteArray) (h : ∀ r ∈ rs, r.size < 2 ^ 64) : entries (encode rs) = (rs, (encode rs).size) := by
  have := entriesFrom_flat .empty rs .empty ((encode rs).size + 1) h (by have := length_le_size rs; omega)
    (by simp only [entryAt, ByteArray.empty_append, ByteArray.append_empty]; rw [ite_eq_right (by omega)])
  simpa [entries] using this

/-- **An entry that was cut short anywhere is as if it had never been begun**: `t` is what there is of it, and `u`, which is not nothing, what
is missing. The others are all read. -/
theorem entries_cut (rs : List ByteArray) (r t u : ByteArray) (h : ∀ q ∈ rs, q.size < 2 ^ 64) (hr : r.size < 2 ^ 64)
    (ht : t ++ u = entry r) (hu : u.size ≠ 0) : entries (encode rs ++ t) = (rs, (encode rs).size) := by
  have := entriesFrom_flat t rs .empty ((encode rs ++ t).size + 1) h (by have := length_le_size rs; simp; omega)
    (by simpa using entryAt_cut (encode rs) r t u hr ht hu)
  simpa [entries] using this

/-- **Before or after, and nothing in between**: a program that was stopped while it added `r`, with any part `t` of it written, finds the journal
without `r` or with it. -/
theorem open_after_crash (rs : List ByteArray) (r t u : ByteArray) (h : ∀ q ∈ rs, q.size < 2 ^ 64) (hr : r.size < 2 ^ 64) (ht : t ++ u = entry r) :
    (entries (encode rs ++ t)).1 = rs ∨ (entries (encode rs ++ t)).1 = rs ++ [r] := by
  by_cases hu : u.size = 0
  · have hu : u = .empty := ByteArray.size_eq_zero_iff.mp hu
    subst hu
    have e : encode rs ++ t = encode (rs ++ [r]) := by
      rw [ByteArray.append_empty] at ht
      subst ht
      simp [encode, flat_append, flat]
    rw [e, entries_whole _ (by simpa [or_imp, forall_and] using ⟨h, hr⟩)]; exact .inr rfl
  · rw [entries_cut rs r t u h hr ht hu]; exact .inl rfl

/-! ## On a real file -/

end Journal

/-- An open journal. One program at a time may have it open. -/
structure Journal where
  file : RandomAccess.File
  path : System.FilePath
  /-- Where the next entry goes. -/
  at_ : IO.Ref Nat

namespace Journal

/-- Open the journal, or begin one. Also its entries, the oldest first. -/
def «open» (path : System.FilePath) : IO (Journal × List ByteArray) := do
  let file ← RandomAccess.File.open path (if ← path.pathExists then .update else .create)
  let bytes ← file.pread 0 (← file.size)
  let (rs, e) := entries bytes
  if e != bytes.size then file.truncate e
  file.sync
  return ({ file, path, at_ := ← IO.mkRef e }, rs)

/-- Add an entry, and wait for the drive. -/
def add (j : Journal) (r : ByteArray) : IO Unit := do
  let o ← j.at_.get
  j.file.pwrite o (entry r)
  j.file.sync
  j.at_.set (o + 16 + r.size)

/-- How many bytes the journal takes. -/
def size (j : Journal) : IO Nat := j.at_.get

/-- A journal that holds `r` alone, in the place of this one, which is not to be used any more. If the program is stopped meanwhile, the old one is there
as it was. -/
def restart (j : Journal) (r : ByteArray) : IO Journal := do
  let part : System.FilePath := j.path.toString ++ ".part"
  let file ← RandomAccess.File.open part .create
  file.pwrite 0 (entry r)
  file.sync
  IO.FS.rename part j.path
  return { file, path := j.path, at_ := ← IO.mkRef (entry r).size }

end Journal
end Ele

/-- info: 'Ele.Journal.open_after_crash' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Ele.Journal.open_after_crash
