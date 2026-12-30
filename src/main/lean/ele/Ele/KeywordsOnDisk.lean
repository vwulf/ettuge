import Ele.Keywords
import Ele.Records

/-!
# KeywordsOnDisk: the keyword search, from a file

`Ele.Keywords` keeps the words of every document in memory. Here they are in a file, sorted
by word: for each word, the documents that hold it (its postings). A search reads the
postings of the question's words and nothing else.

Documents are cut into parts of `per`. Each part has its own table of words. A part's search
adds up the scores of its documents in one array, and the parts' answers are merged
(`Ele.Parts`), several parts at a time on several cores. A table is cut into about as many
buckets as it has words, and each bucket is a record (`Ele.Records`), so a word is found by
one read. One more table says how many documents hold each word, and the last record says
where the tables begin.

Scores are sums of floats, which depend on the order of adding. Both searches add the
words in the same order, so they agree to the last bit, and `runMemory_search` proves that
the answer is the list that `Keywords.search` gives.

The hash that picks the bucket is Lean's own, which another version of Lean may change. The
file holds the hash of one word, and is refused if it is no longer that.
-/

namespace Ele
namespace Keywords

open Std (HashMap)
open RandomAccess (Bytes.slice)

/-! ## Numbers in 4 bytes -/

def push4 (b : ByteArray) (n : Nat) : ByteArray :=
  (((b.push (n % 256).toUInt8).push (n / 256 % 256).toUInt8).push (n / 65536 % 256).toUInt8).push (n / 16777216 % 256).toUInt8

@[inline] def u32 (b : ByteArray) (at_ : Nat) : Nat :=
  (b.get! at_).toNat + 256 * (b.get! (at_ + 1)).toNat + 65536 * (b.get! (at_ + 2)).toNat +
    16777216 * (b.get! (at_ + 3)).toNat

theorem push4_eq (b : ByteArray) (n : Nat) : push4 b n = b ++ push4 .empty n := by
  obtain ⟨b⟩ := b
  apply ByteArray.ext
  apply Array.ext'
  simp [push4, ByteArray.data_push, ByteArray.data_append]

theorem size_push4 (n : Nat) : (push4 .empty n).size = 4 := rfl

theorem get!_mid (x y z : ByteArray) (i : Nat) (hi : i < y.size) : (x ++ y ++ z).get! (x.size + i) = y.get! i := by
  obtain ⟨x⟩ := x
  obtain ⟨y⟩ := y
  obtain ⟨z⟩ := z
  have hi' : i < y.size := hi
  show ((ByteArray.mk x ++ ByteArray.mk y ++ ByteArray.mk z).data)[x.size + i]! = y[i]!
  rw [ByteArray.data_append, ByteArray.data_append]
  have h1 : ¬ x.size + i < x.size := by omega
  simp [Array.getElem!_eq_getD, Array.getD_eq_getD_getElem?, Array.getElem?_append, hi', h1]

theorem u32_mid (x z : ByteArray) (n o : Nat) (ho : o = x.size) (h : n < 2 ^ 32) :
    u32 (x ++ push4 .empty n ++ z) o = n := by
  subst ho
  have g (i : Nat) (hi : i < 4) := get!_mid x (push4 .empty n) z i hi
  have g0 := g 0 (by decide)
  rw [Nat.add_zero] at g0
  rw [u32, g0, g 1 (by decide), g 2 (by decide), g 3 (by decide)]
  have e0 : (push4 .empty n).get! 0 = (n % 256).toUInt8 := rfl
  have e1 : (push4 .empty n).get! 1 = (n / 256 % 256).toUInt8 := rfl
  have e2 : (push4 .empty n).get! 2 = (n / 65536 % 256).toUInt8 := rfl
  have e3 : (push4 .empty n).get! 3 = (n / 16777216 % 256).toUInt8 := rfl
  rw [e0, e1, e2, e3]
  simp only [Nat.toUInt8, UInt8.toNat_ofNat']
  omega

/-! ## Postings -/

/-- A document's number in its part, how often it holds the word, and its length. -/
def pushPost (b : ByteArray) (j c length : Nat) : ByteArray := push4 (push4 (push4 b j) c) length

def post (p : Nat × Nat × Nat) : ByteArray := pushPost .empty p.1 p.2.1 p.2.2

theorem pushPost_eq (b : ByteArray) (j c n : Nat) : pushPost b j c n = b ++ post (j, c, n) := by
  simp only [post, pushPost]
  rw [push4_eq, push4_eq (push4 b j), push4_eq b, push4_eq (push4 (push4 .empty j) c), push4_eq (push4 .empty j)]
  simp only [ByteArray.append_assoc]

theorem size_post (p : Nat × Nat × Nat) : (post p).size = 12 := rfl

/-- The table of a part, with one more document. -/
def addDoc (m : HashMap String ByteArray) (j : Nat) (tf : HashMap String Nat) (length : Nat) : HashMap String ByteArray :=
  tf.fold (fun m w c => m.alter w fun b => some (pushPost (b.getD .empty) j c length)) m

/-- The table of a part of `n` documents. -/
def words (tf : Nat → HashMap String Nat) (length : Nat → Nat) : (n : Nat) → HashMap String ByteArray
  | 0 => {}
  | n + 1 => addDoc (words tf length n) n (tf n) (length n)

/-- The postings of `w`, as a list. -/
def posts (tf : Nat → HashMap String Nat) (length : Nat → Nat) (w : String) : (n : Nat) → List (Nat × Nat × Nat)
  | 0 => []
  | n + 1 => posts tf length w n ++ match (tf n)[w]? with
    | none => []
    | some c => [(n, c, length n)]

/-- Add what a word is worth to the scores of the `left` documents whose postings begin at `at_`. -/
def addPosts (count total : Nat) (worth : Float) (b : ByteArray) : (left at_ : Nat) → FloatArray → FloatArray
  | 0, _, acc => acc
  | left + 1, at_, acc =>
    let j := u32 b at_
    addPosts count total worth b left (at_ + 12)
      (acc.set! j (acc.get! j + gain count total worth (u32 b (at_ + 4)) (u32 b (at_ + 8))))

theorem get!_set! (a : FloatArray) (j i : Nat) (x : Float) (hj : j < a.size) :
    (a.set! j x).get! i = if i = j then x else a.get! i := by
  obtain ⟨a⟩ := a
  show (a.set! j x)[i]! = if i = j then x else a[i]!
  have hj' : j < a.size := hj
  simp only [Array.getElem!_eq_getD, Array.getD_eq_getD_getElem?, Array.set!_eq_setIfInBounds,
    Array.getElem?_setIfInBounds]
  by_cases h : i = j
  · subst h; simp [hj']
  · simp [h, Ne.symm h]

theorem size_set! (a : FloatArray) (j : Nat) (x : Float) : (a.set! j x).size = a.size := by
  obtain ⟨a⟩ := a
  show (a.set! j x).size = a.size
  simp

/-- `addPosts` on a list. -/
def addAll (count total : Nat) (worth : Float) (ps : List (Nat × Nat × Nat)) (acc : FloatArray) : FloatArray :=
  ps.foldl (fun acc p => acc.set! p.1 (acc.get! p.1 + gain count total worth p.2.1 p.2.2)) acc

theorem addPosts_eq (count total : Nat) (worth : Float) : ∀ (ps : List (Nat × Nat × Nat)) (x : ByteArray) (acc : FloatArray),
    (∀ p ∈ ps, p.1 < 2 ^ 32 ∧ p.2.1 < 2 ^ 32 ∧ p.2.2 < 2 ^ 32) →
    addPosts count total worth (x ++ flat (ps.map post)) ps.length x.size acc = addAll count total worth ps acc
  | [], _, _, _ => rfl
  | (j, c, n) :: ps, x, acc, h => by
    obtain ⟨h1, h2, h3⟩ := h _ List.mem_cons_self
    have hp : post (j, c, n) = push4 .empty j ++ push4 .empty c ++ push4 .empty n := by
      simp only [post, pushPost]
      rw [push4_eq (push4 (push4 .empty j) c), push4_eq (push4 .empty j)]
    have e1 : u32 (x ++ flat ((j, c, n) :: ps |>.map post)) x.size = j := by
      have := u32_mid x (push4 .empty c ++ push4 .empty n ++ flat (ps.map post)) j _ rfl h1
      rw [List.map_cons, flat, hp]
      simpa only [ByteArray.append_assoc] using this
    have e2 : u32 (x ++ flat ((j, c, n) :: ps |>.map post)) (x.size + 4) = c := by
      have := u32_mid (x ++ push4 .empty j) (push4 .empty n ++ flat (ps.map post)) c (x.size + 4)
        (by rw [ByteArray.size_append, size_push4]) h2
      rw [List.map_cons, flat, hp]
      simpa only [ByteArray.append_assoc] using this
    have e3 : u32 (x ++ flat ((j, c, n) :: ps |>.map post)) (x.size + 8) = n := by
      have := u32_mid (x ++ push4 .empty j ++ push4 .empty c) (flat (ps.map post)) n (x.size + 8)
        (by rw [ByteArray.size_append, ByteArray.size_append, size_push4, size_push4]) h3
      rw [List.map_cons, flat, hp]
      simpa only [ByteArray.append_assoc] using this
    rw [List.length_cons, addPosts]
    simp only [e1, e2, e3]
    have := addPosts_eq count total worth ps (x ++ post (j, c, n)) 
      (acc.set! j (acc.get! j + gain count total worth c n)) fun p hp => h p (List.mem_cons_of_mem _ hp)
    rw [ByteArray.size_append, size_post, ByteArray.append_assoc] at this
    exact this

theorem posts_lt (tf : Nat → HashMap String Nat) (length : Nat → Nat) (w : String) : ∀ n, ∀ p ∈ posts tf length w n,
    p.1 < n ∧ (tf p.1)[w]? = some p.2.1 ∧ p.2.2 = length p.1
  | 0, _, h => by simp [posts] at h
  | n + 1, p, h => by
    rw [posts, List.mem_append] at h
    rcases h with h | h
    · have := posts_lt tf length w n p h
      exact ⟨by omega, this.2⟩
    · split at h
      · simp at h
      · next c hc => simp only [List.mem_singleton] at h; subst h; exact ⟨Nat.lt_succ_self _, hc, rfl⟩

theorem length_posts (tf : Nat → HashMap String Nat) (length : Nat → Nat) (w : String) : ∀ n, (posts tf length w n).length ≤ n
  | 0 => Nat.le_refl _
  | n + 1 => by
    have := length_posts tf length w n
    rw [posts, List.length_append]
    split <;> simp <;> omega

/-- What the postings of one word do to the scores. -/
theorem addAll_posts (count total : Nat) (worth : Float) (tf : Nat → HashMap String Nat) (length : Nat → Nat) (w : String)
    (acc : FloatArray) : ∀ n ≤ acc.size,
    (addAll count total worth (posts tf length w n) acc).size = acc.size ∧
    ∀ i, (addAll count total worth (posts tf length w n) acc).get! i =
      if i < n then (match (tf i)[w]? with
        | none => acc.get! i
        | some c => acc.get! i + gain count total worth c (length i))
      else acc.get! i
  | 0, _ => ⟨rfl, fun i => by simp [posts, addAll]⟩
  | n + 1, hn => by
    obtain ⟨hs, hg⟩ := addAll_posts count total worth tf length w acc n (by omega)
    rw [posts]
    cases hc : (tf n)[w]? with
    | none =>
      simp only [List.append_nil]
      refine ⟨hs, fun i => ?_⟩
      rw [hg]
      by_cases h : i = n
      · subst h; simp [hc]
      · simp only [show (i < n + 1) = (i < n) by apply propext; omega]
    | some c =>
      have e : addAll count total worth (posts tf length w n ++ [(n, c, length n)]) acc =
          (addAll count total worth (posts tf length w n) acc).set! n
            ((addAll count total worth (posts tf length w n) acc).get! n + gain count total worth c (length n)) := by
        simp [addAll, List.foldl_append]
      simp only [e]
      refine ⟨by rw [size_set!, hs], fun i => ?_⟩
      rw [get!_set! _ _ _ _ (by omega)]
      by_cases h : i = n
      · subst h; simp [hc, hg]
      · simp only [h, ↓reduceIte, hg, show (i < n + 1) = (i < n) by apply propext; omega]

/-! ## A table of words, in buckets -/

/-- A word and what belongs to it. -/
def entry (w v : ByteArray) : ByteArray := le8 w.size ++ le8 v.size ++ (w ++ v)

/-- What belongs to `w` in a bucket, from byte `at_` on; nothing if it is not there. -/
def find (b w : ByteArray) : (fuel at_ : Nat) → ByteArray
  | 0, _ => .empty
  | fuel + 1, at_ =>
    if at_ + 16 ≤ b.size then
      let n := u64 b at_
      let m := u64 b (at_ + 8)
      if b.extract (at_ + 16) (at_ + 16 + n) = w then b.extract (at_ + 16 + n) (at_ + 16 + n + m)
      else find b w fuel (at_ + 16 + n + m)
    else .empty

def bucketOf (n : Nat) (w : String) : Nat := (hash w).toNat % n

/-- The buckets of a table. -/
def buckets (n : Nat) (es : List (String × ByteArray)) : Array ByteArray :=
  es.foldl (fun a e => a.modify (bucketOf n e.1) (· ++ entry e.1.toUTF8 e.2)) (Array.replicate n .empty)

/-- About one word in each bucket. -/
def table (m : HashMap String ByteArray) : Array ByteArray := buckets (max 1 m.size) m.toList

theorem size_entry (w v : ByteArray) : (entry w v).size = 16 + w.size + v.size := by
  simp only [entry, ByteArray.size_append, size_le8]; omega

theorem find_eq (w : String) : ∀ (es : List (String × ByteArray)) (x : ByteArray) (fuel : Nat), es.length ≤ fuel →
    (∀ e ∈ es, e.1.toUTF8.size < 2 ^ 64 ∧ e.2.size < 2 ^ 64) →
    find (x ++ flat (es.map fun e => entry e.1.toUTF8 e.2)) w.toUTF8 fuel x.size =
      ((es.find? fun e => e.1 == w).map (·.2)).getD .empty
  | [], x, 0, _, _ => rfl
  | [], x, fuel + 1, _, _ => by
    rw [find, ite_eq_right (by simp [flat]), List.find?_nil]; rfl
  | e :: es, x, fuel + 1, hf, h => by
    obtain ⟨h1, h2⟩ := h e List.mem_cons_self
    rw [List.map_cons, flat]
    generalize hrest : flat (es.map fun e => entry e.1.toUTF8 e.2) = rest
    have e1 : u64 (x ++ (entry e.1.toUTF8 e.2 ++ rest)) x.size = e.1.toUTF8.size := by
      have := u64_mid x (le8 e.2.size ++ (e.1.toUTF8 ++ e.2) ++ rest) e.1.toUTF8.size _ rfl h1
      rw [entry]; simpa only [ByteArray.append_assoc] using this
    have e2 : u64 (x ++ (entry e.1.toUTF8 e.2 ++ rest)) (x.size + 8) = e.2.size := by
      have := u64_mid (x ++ le8 e.1.toUTF8.size) ((e.1.toUTF8 ++ e.2) ++ rest) e.2.size (x.size + 8)
        (by rw [ByteArray.size_append, size_le8]) h2
      rw [entry]; simpa only [ByteArray.append_assoc] using this
    have e3 : (x ++ (entry e.1.toUTF8 e.2 ++ rest)).extract (x.size + 16) (x.size + 16 + e.1.toUTF8.size) = e.1.toUTF8 := by
      have := slice_mid (x ++ le8 e.1.toUTF8.size ++ le8 e.2.size) e.1.toUTF8 (e.2 ++ rest) (x.size + 16) _
        (by rw [ByteArray.size_append, ByteArray.size_append, size_le8, size_le8]) rfl
      rw [entry]; simpa only [Bytes.slice, ByteArray.append_assoc] using this
    have e4 : (x ++ (entry e.1.toUTF8 e.2 ++ rest)).extract (x.size + 16 + e.1.toUTF8.size)
        (x.size + 16 + e.1.toUTF8.size + e.2.size) = e.2 := by
      have := slice_mid (x ++ le8 e.1.toUTF8.size ++ le8 e.2.size ++ e.1.toUTF8) e.2 rest (x.size + 16 + e.1.toUTF8.size) _
        (by simp only [ByteArray.size_append, size_le8]) rfl
      rw [entry]; simpa only [Bytes.slice, ByteArray.append_assoc] using this
    rw [find, ite_eq_left (by simp only [ByteArray.size_append, size_entry]; omega)]
    simp only [e1, e2, e3, e4]
    by_cases hw : e.1 = w
    · rw [ite_eq_left (by rw [hw]), List.find?_cons_of_pos (by simp [hw])]; rfl
    · rw [ite_eq_right (fun h' => hw (String.toByteArray_inj.1 h') : ¬ e.1.toUTF8 = w.toUTF8), List.find?_cons_of_neg (by simp [hw]),
        ← find_eq w es (x ++ entry e.1.toUTF8 e.2) fuel (by simpa using hf) fun e' he => h e' (List.mem_cons_of_mem _ he),
        hrest, ByteArray.append_assoc, ByteArray.size_append, size_entry]
      congr 1; omega

theorem buckets_get (n : Nat) (b : Nat) (hb : b < n) (es : List (String × ByteArray)) :
    (buckets n es)[b]? = some (flat ((es.filter fun e => bucketOf n e.1 == b).map fun e => entry e.1.toUTF8 e.2)) := by
  have key : ∀ (es : List (String × ByteArray)) (a : Array ByteArray) (x : ByteArray), a[b]? = some x →
      (es.foldl (fun a e => a.modify (bucketOf n e.1) (· ++ entry e.1.toUTF8 e.2)) a)[b]? =
        some (x ++ flat ((es.filter fun e => bucketOf n e.1 == b).map fun e => entry e.1.toUTF8 e.2)) := by
    intro es
    induction es with
    | nil => intro a x h; simp [flat, h]
    | cons e es ih =>
      intro a x h
      rw [List.foldl_cons]
      by_cases he : bucketOf n e.1 = b
      · rw [ih _ (x ++ entry e.1.toUTF8 e.2) (by rw [Array.getElem?_modify, h, ite_eq_left he]; rfl),
          List.filter_cons_of_pos (by simp [he]), List.map_cons, flat, ByteArray.append_assoc]
      · rw [ih _ x (by rw [Array.getElem?_modify, ite_eq_right he, h]), List.filter_cons_of_neg (by simp [he])]
  rw [buckets, key es _ .empty (by simp [hb]), ByteArray.empty_append]

theorem size_buckets (n : Nat) (es : List (String × ByteArray)) : (buckets n es).size = n := by
  have key : ∀ (es : List (String × ByteArray)) (a : Array ByteArray),
      (es.foldl (fun a e => a.modify (bucketOf n e.1) (· ++ entry e.1.toUTF8 e.2)) a).size = a.size := by
    intro es
    induction es with
    | nil => intro a; rfl
    | cons e es ih => intro a; rw [List.foldl_cons, ih, Array.size_modify]
  rw [buckets, key, Array.size_replicate]

theorem size_table (m : HashMap String ByteArray) : (table m).size = max 1 m.size := size_buckets _ _

/-- **A word that is looked up in its bucket has what the table gives it.** -/
theorem find_table (m : HashMap String ByteArray) (h : ∀ (w : String) (v : ByteArray), m[w]? = some v → w.toUTF8.size < 2 ^ 64 ∧ v.size < 2 ^ 64)
    (w : String) : ∃ b, (table m)[bucketOf (table m).size w]? = some b ∧ find b w.toUTF8 b.size 0 = m[w]?.getD .empty := by
  rw [size_table]
  have hb : bucketOf (max 1 m.size) w < max 1 m.size := Nat.mod_lt _ (by omega)
  refine ⟨_, buckets_get _ _ hb _, ?_⟩
  generalize hf : (m.toList.filter fun e => bucketOf (max 1 m.size) e.1 == bucketOf (max 1 m.size) w) = es
  have hes : ∀ e ∈ es, m[e.1]? = some e.2 := fun e he => by
    rw [← hf] at he
    exact Std.HashMap.mem_toList_iff_getElem?_eq_some.1 (List.mem_filter.1 he).1
  have hlen : ∀ es : List (String × ByteArray), es.length ≤ (flat (es.map fun e => entry e.1.toUTF8 e.2)).size := by
    intro es
    induction es with
    | nil => exact Nat.zero_le _
    | cons e es ih => rw [List.map_cons, flat, ByteArray.size_append, size_entry, List.length_cons]; omega
  have := find_eq w es .empty _ (hlen es) fun e he => h _ _ (hes e he)
  rw [ByteArray.empty_append] at this
  refine this.trans ?_
  congr 1
  cases hw : m[w]? with
  | none =>
    rw [Option.map_eq_none_iff, List.find?_eq_none]
    intro e he hew
    have := hes e he
    rw [eq_of_beq hew, hw] at this
    cases this
  | some v =>
    cases hs : es.find? fun e => e.1 == w with
    | none =>
      have := List.find?_eq_none.1 hs (w, v) (by
        rw [← hf]
        exact List.mem_filter.2 ⟨Std.HashMap.mem_toList_iff_getElem?_eq_some.2 hw, by simp⟩)
      simp at this
    | some e =>
      have h1 := hes e (List.mem_of_find?_eq_some hs)
      have h2 : (e.1 == w) = true := by simpa using List.find?_some hs
      rw [eq_of_beq h2, hw] at h1
      cases h1
      rfl

/-- The table of a part holds the postings, and only words that have some. -/
theorem words_get (tf : Nat → HashMap String Nat) (length : Nat → Nat) (w : String) : ∀ n,
    (words tf length n)[w]? =
      if posts tf length w n = [] then none else some (flat ((posts tf length w n).map post))
  | 0 => by simp [words, posts]
  | n + 1 => by
    have ih := words_get tf length w n
    have away : ∀ (l : List (String × Nat)) (m : HashMap String ByteArray), (∀ e ∈ l, e.1 ≠ w) →
        (l.foldl (fun m e => m.alter e.1 fun b => some (pushPost (b.getD .empty) n e.2 (length n))) m)[w]? = m[w]? := by
      intro l
      induction l with
      | nil => intro m _; rfl
      | cons e l ihl =>
        intro m h
        rw [List.foldl_cons, ihl _ fun e' he => h e' (List.mem_cons_of_mem _ he), Std.HashMap.getElem?_alter,
          ite_eq_right (by simpa using h e List.mem_cons_self)]
    have once : ∀ (l : List (String × Nat)) (m : HashMap String ByteArray) (c : Nat),
        l.Pairwise (fun a b => (a.1 == b.1) = false) → (w, c) ∈ l →
        (l.foldl (fun m e => m.alter e.1 fun b => some (pushPost (b.getD .empty) n e.2 (length n))) m)[w]? =
          some (pushPost (m[w]?.getD .empty) n c (length n)) := by
      intro l
      induction l with
      | nil => intro m c _ h; cases h
      | cons e l ihl =>
        intro m c hp h
        rw [List.pairwise_cons] at hp
        rw [List.foldl_cons]
        rcases List.mem_cons.1 h with rfl | h
        · rw [away _ _ fun e' he heq => by have := hp.1 e' he; simp [heq] at this, Std.HashMap.getElem?_alter,
            ite_eq_left (by simp)]
        · have hne : e.1 ≠ w := by have := hp.1 _ h; simpa using this
          rw [ihl _ c hp.2 h, Std.HashMap.getElem?_alter, ite_eq_right (by simpa using hne)]
    rw [words, addDoc, Std.HashMap.fold_eq_foldl_toList, posts]
    split
    · next hc =>
      rw [away _ _ (fun e he heq => by
        have := Std.HashMap.mem_toList_iff_getElem?_eq_some.1 he
        rw [heq, hc] at this
        cases this), ih, List.append_nil]
    · next c hc =>
      have hne : posts tf length w n ++ [(n, c, length n)] ≠ [] := List.append_ne_nil_of_right_ne_nil _ (by simp)
      rw [once _ _ c Std.HashMap.distinct_keys_toList (Std.HashMap.mem_toList_iff_getElem?_eq_some.2 hc), ih,
        ite_eq_right hne, pushPost_eq, List.map_append, flat_append]
      have e1 : flat ([(n, c, length n)].map post) = post (n, c, length n) := ByteArray.append_empty
      rw [e1]
      by_cases h : posts tf length w n = []
      · rw [ite_eq_left h, h]; rfl
      · rw [ite_eq_right h]; rfl

/-! ## The file -/

/-- `Ele`'s hash, by which a file of another Lean is known. -/
def probe : Nat := (hash "Ele").toNat

theorem probe_lt : probe < 2 ^ 64 := (hash "Ele").toNat_lt

attribute [irreducible] probe

/-- For each table, its first record and how many it has. -/
def starts (o : Nat) : List (List ByteArray) → List Nat
  | [] => []
  | p :: ps => o :: p.length :: starts (o + p.length) ps

/-- How many documents hold each word, as a table. -/
def spreadTable (spread : HashMap String Nat) : Array ByteArray := table (spread.map fun _ n => le8 n)

def partTable (k : Keywords) (per s : Nat) : Array ByteArray :=
  table (words (fun j => k.counts[s * per + j]!) (fun j => k.lengths[s * per + j]!) (min per (k.count - s * per)))

def tables (k : Keywords) (per : Nat) : List (List ByteArray) :=
  (List.range ((k.count + per - 1) / per)).map (fun s => (partTable k per s).toList) ++ [(spreadTable k.spread).toList]

/-- What the last record says. -/
def directory (count total per : Nat) (starts : List Nat) : ByteArray :=
  flat ((count :: total :: per :: probe :: starts).map le8)

/-- The records of the index. -/
def encode (k : Keywords) (per : Nat) : List ByteArray :=
  (tables k per).flatten ++ [directory k.count k.total per (starts 0 (tables k per))]

/-- The directory, read. -/
structure Directory where
  count : Nat
  total : Nat
  /-- Documents in a part. -/
  per : Nat
  starts : Array Nat
  deriving Repr

namespace Directory

/-- The table of all documents comes after those of the parts. -/
def parts (d : Directory) : Nat := (d.count + d.per - 1) / d.per

def of (b : ByteArray) : Option Directory :=
  if 32 ≤ b.size ∧ u64 b 24 = probe then
    some ⟨u64 b 0, u64 b 8, u64 b 16, ((List.range (b.size / 8 - 4)).map fun i => u64 b (8 * (i + 4))).toArray⟩
  else none

section
variable {es : List Sig} [Member RandomAccess es] [Member (Abort RandomAccess.Error) es]

def read (l : Records.Layout) : Pending es Directory :=
  (l.get (l.count - 1)).bind fun b => match of b with
    | some d => .pure d
    | none => RandomAccess.fail "not an index of words, or one that another version of Lean made: make it again"

/-- What table `t` has for `w`; nothing if it does not have the word. -/
def look (d : Directory) (l : Records.Layout) (t : Nat) (w : String) : Pending es ByteArray :=
  (l.get (d.starts[2 * t]! + bucketOf d.starts[2 * t + 1]! w)).bind fun b => .pure (find b w.toUTF8 b.size 0)

/-- `Keywords.worth` of each word. -/
def ask (d : Directory) (l : Records.Layout) : List String → Pending es (List (String × Float))
  | [] => .pure []
  | w :: ws => (d.look l d.parts w).bind fun b => (ask d l ws).bind fun rest =>
    .pure ((w, worthOf d.count (if b.size = 0 then none else some (u64 b 0))) :: rest)

/-- The scores of the documents of part `s`, before rounding. -/
def scores (d : Directory) (l : Records.Layout) (s : Nat) : List (String × Float) → FloatArray → Pending es FloatArray
  | [], acc => .pure acc
  | (w, worth) :: q, acc => (d.look l s w).bind fun b =>
    scores d l s q (addPosts d.count d.total worth b (b.size / 12) 0 acc)

/-- The best `n` of part `s`. -/
def part (d : Directory) (l : Records.Layout) (n : Nat) (q : List (String × Float)) (s : Nat) :
    Pending es (List Nearest.Hit) :=
  let m := min d.per (d.count - s * d.per)
  (d.scores l s q ⟨Array.replicate m 0.0⟩).bind fun acc =>
    .pure (Nearest.scanNew n (fun j => rounded (acc.get! (j - s * d.per))) m (s * d.per))
end

end Directory

def directoryOf (k : Keywords) (per : Nat) : Directory := ⟨k.count, k.total, per, (starts 0 (tables k per)).toArray⟩

/-- That no number is too large for its place. `Writer` refuses documents that would not fit. -/
structure Fits (k : Keywords) (per : Nat) : Prop where
  part : 0 < per ∧ per ≤ 2 ^ 32
  held : ∀ (i : Nat) (w : String) (c : Nat), (k.counts[i]!)[w]? = some c → w.toUTF8.size < 2 ^ 64 ∧ c < 2 ^ 32
  spread : ∀ (w : String) (n : Nat), k.spread[w]? = some n → w.toUTF8.size < 2 ^ 64 ∧ n < 2 ^ 64
  lengths : ∀ i : Nat, k.lengths[i]! < 2 ^ 32
  count : k.count < 2 ^ 64
  total : k.total < 2 ^ 64
  size : (Records.encode (encode k per)).size < 2 ^ 64

theorem length_starts : ∀ (ps : List (List ByteArray)) (o : Nat), (starts o ps).length = 2 * ps.length
  | [], _ => rfl
  | p :: ps, o => by rw [starts, List.length_cons, List.length_cons, length_starts ps, List.length_cons]; omega

/-- Where a record of a table is among all records. -/
theorem starts_spec : ∀ (ps : List (List ByteArray)) (o t : Nat) (p : List ByteArray), ps[t]? = some p →
    ∃ a, (starts o ps)[2 * t]? = some (o + a) ∧ (starts o ps)[2 * t + 1]? = some p.length ∧
      ∀ b (r : ByteArray), p[b]? = some r → ps.flatten[a + b]? = some r
  | [], _, _, _, h => by simp at h
  | q :: ps, o, 0, p, h => by
    simp only [List.getElem?_cons_zero, Option.some.injEq] at h
    subst h
    refine ⟨0, rfl, rfl, fun b r hr => ?_⟩
    have hb := (List.getElem?_eq_some_iff.1 hr).1
    rw [Nat.zero_add, List.flatten_cons, List.getElem?_append_left hb, hr]
  | q :: ps, o, t + 1, p, h => by
    rw [List.getElem?_cons_succ] at h
    obtain ⟨a, h1, h2, h3⟩ := starts_spec ps (o + q.length) t p h
    refine ⟨q.length + a, ?_, ?_, fun b r hr => ?_⟩
    · rw [starts, show 2 * (t + 1) = 2 * t + 1 + 1 by omega, List.getElem?_cons_succ, List.getElem?_cons_succ, h1,
        Nat.add_assoc]
    · rw [starts, show 2 * (t + 1) + 1 = 2 * t + 1 + 1 + 1 by omega, List.getElem?_cons_succ, List.getElem?_cons_succ, h2]
    · rw [List.flatten_cons, List.getElem?_append_right (by omega), ← h3 b r hr]
      congr 1; omega

theorem starts_le : ∀ (ps : List (List ByteArray)) (o : Nat), ∀ n ∈ starts o ps, n ≤ o + ps.flatten.length
  | [], _, _, h => by simp [starts] at h
  | p :: ps, o, n, h => by
    rw [List.flatten_cons, List.length_append]
    rw [starts, List.mem_cons, List.mem_cons] at h
    rcases h with rfl | rfl | h
    · omega
    · omega
    · have := starts_le ps _ n h; omega

theorem u64_nums : ∀ (ns : List Nat) (x : ByteArray) (i n : Nat), ns[i]? = some n → n < 2 ^ 64 →
    u64 (x ++ flat (ns.map le8)) (x.size + 8 * i) = n
  | [], _, _, _, h, _ => by simp at h
  | m :: ns, x, 0, n, h, hn => by
    simp only [List.getElem?_cons_zero, Option.some.injEq] at h
    subst h
    have := u64_mid x (flat (ns.map le8)) m x.size rfl hn
    rw [List.map_cons, flat, ← ByteArray.append_assoc]; exact this
  | m :: ns, x, i + 1, n, h, hn => by
    rw [List.getElem?_cons_succ] at h
    have := u64_nums ns (x ++ le8 m) i n h hn
    rw [ByteArray.size_append, size_le8] at this
    rw [List.map_cons, flat, ← ByteArray.append_assoc, ← this]
    congr 1; omega

theorem of_directory (count total per : Nat) (ss : List Nat) (h1 : count < 2 ^ 64) (h2 : total < 2 ^ 64)
    (h3 : per < 2 ^ 64) (h : ∀ n ∈ ss, n < 2 ^ 64) :
    Directory.of (directory count total per ss) = some ⟨count, total, per, ss.toArray⟩ := by
  have hp := probe_lt
  have g (i n at_ : Nat) (ha : at_ = 8 * i) (hi : (count :: total :: per :: probe :: ss)[i]? = some n) (hn : n < 2 ^ 64) :
      u64 (directory count total per ss) at_ = n := by
    have := u64_nums _ .empty i n hi hn
    rw [ByteArray.empty_append, show ByteArray.empty.size = 0 from rfl, Nat.zero_add] at this
    rw [directory, ha, this]
  have hs : (directory count total per ss).size = 32 + 8 * ss.length := by
    rw [directory, size_flat_le8]; simp only [List.length_cons]; omega
  have g0 := g 0 count 0 (by omega) (by simp) h1
  have g1 := g 1 total 8 (by omega) (by simp) h2
  have g2 := g 2 per 16 (by omega) (by simp) h3
  have g3 := g 3 probe 24 (by omega) (by simp) hp
  have gs : ∀ i (hi : i < ss.length), u64 (directory count total per ss) (8 * (i + 4)) = ss[i] := fun i hi =>
    g (i + 4) ss[i] _ rfl (by simp [hi]) (h _ (List.getElem_mem hi))
  generalize directory count total per ss = b at *
  have hr : (List.range (b.size / 8 - 4)).map (fun i => u64 b (8 * (i + 4))) = ss := by
    refine List.ext_getElem (by rw [List.length_map, List.length_range]; omega) fun i h4 h5 => ?_
    rw [List.getElem_map, List.getElem_range]
    exact gs i h5
  rw [Directory.of, ite_eq_left (And.intro (by omega) g3), g0, g1, g2, hr]

theorem length_le_encode : ∀ rs : List ByteArray, rs.length < (Records.encode rs).size := fun rs => by
  rw [Records.size_encode]; omega

variable {es es' es'' : List Sig} {α : Type}

theorem runMemory_directory [Remove RandomAccess es es'] [Member (Abort RandomAccess.Error) es] {k : Keywords} {per : Nat}
    (h : Fits k per) (f : Directory → Pending es α) :
    RandomAccess.runMemory (Records.encode (encode k per))
      ((Directory.read (Records.layoutOf (encode k per))).bind f) =
    RandomAccess.runMemory (Records.encode (encode k per)) (f (directoryOf k per)) := by
  have hl : (encode k per).length = (tables k per).flatten.length + 1 := by rw [encode, List.length_append]; rfl
  have hsize := length_le_encode (encode k per)
  have hfile := h.size
  have hd := of_directory k.count k.total per (starts 0 (tables k per)) h.count h.total
    (by have := h.part.2; omega) fun n hn => by have := starts_le _ _ n hn; omega
  rw [Directory.read, Pending.bind_assoc]
  refine (Records.runMemory_get (encode k per) h.size ((encode k per).length - 1) (by omega) _).trans ?_
  have e : (encode k per)[(encode k per).length - 1]'(by omega) = directory k.count k.total per (starts 0 (tables k per)) := by
    have : (encode k per)[(encode k per).length - 1]? = some (directory k.count k.total per (starts 0 (tables k per))) := by
      rw [hl, Nat.add_sub_cancel, encode, List.getElem?_append_right (Nat.le_refl _), Nat.sub_self]; rfl
    exact (List.getElem?_eq_some_iff.1 this).2
  rw [e, hd]
  rfl

theorem runMemory_look [Remove RandomAccess es es'] [Member (Abort RandomAccess.Error) es] {k : Keywords} {per : Nat}
    (h : Fits k per) (t : Nat) (m : HashMap String ByteArray) (ht : (tables k per)[t]? = some (table m).toList)
    (hm : ∀ (w : String) (v : ByteArray), m[w]? = some v → w.toUTF8.size < 2 ^ 64 ∧ v.size < 2 ^ 64) (w : String)
    (f : ByteArray → Pending es α) :
    RandomAccess.runMemory (Records.encode (encode k per))
      (((directoryOf k per).look (Records.layoutOf (encode k per)) t w).bind f) =
    RandomAccess.runMemory (Records.encode (encode k per)) (f (m[w]?.getD .empty)) := by
  obtain ⟨a, h1, h2, h3⟩ := starts_spec _ 0 t _ ht
  obtain ⟨b, hb, hf⟩ := find_table m hm w
  have hb' := h3 _ b (by rw [Array.getElem?_toList]; exact hb)
  have e1 : (directoryOf k per).starts[2 * t]! = a := by
    simp only [directoryOf, Array.getElem!_eq_getD, Array.getD_eq_getD_getElem?, List.getElem?_toArray, h1]
    simp
  have e2 : (directoryOf k per).starts[2 * t + 1]! = (table m).size := by
    simp only [directoryOf, Array.getElem!_eq_getD, Array.getD_eq_getD_getElem?, List.getElem?_toArray, h2]
    simp
  have hx : (encode k per)[a + bucketOf (table m).size w]? = some b := by
    rw [encode, List.getElem?_append_left (List.getElem?_eq_some_iff.1 hb').1, hb']
  obtain ⟨hi, hg⟩ := List.getElem?_eq_some_iff.1 hx
  rw [Directory.look, e1, e2, Pending.bind_assoc]
  refine (Records.runMemory_get (encode k per) h.size _ hi _).trans ?_
  rw [hg, Pending.pure_bind, hf]

theorem runMemory_ask [Remove RandomAccess es es'] [Member (Abort RandomAccess.Error) es] {k : Keywords} {per : Nat}
    (h : Fits k per) : ∀ (ws : List String) (f : List (String × Float) → Pending es α),
    RandomAccess.runMemory (Records.encode (encode k per))
      (((directoryOf k per).ask (Records.layoutOf (encode k per)) ws).bind f) =
    RandomAccess.runMemory (Records.encode (encode k per)) (f (ws.map fun w => (w, k.worth w)))
  | [], _ => rfl
  | w :: ws, f => by
    have ht : (tables k per)[(directoryOf k per).parts]? = some (table (k.spread.map fun _ n => le8 n)).toList := by
      rw [tables, List.getElem?_append_right (by simp [Directory.parts, directoryOf])]
      simp [Directory.parts, directoryOf, spreadTable]
    rw [Directory.ask, Pending.bind_assoc]
    refine (runMemory_look h _ _ ht (fun w v hv => ?_) w _).trans ?_
    · rw [Std.HashMap.getElem?_map] at hv
      cases hs : k.spread[w]? with
      | none => simp [hs] at hv
      | some n =>
        simp only [hs, Option.map_some, Option.some.injEq] at hv
        subst hv
        exact ⟨(h.spread w n hs).1, by rw [size_le8]; omega⟩
    · rw [Pending.bind_assoc]
      refine (runMemory_ask h ws _).trans ?_
      rw [Pending.pure_bind]
      congr 2
      rw [List.map_cons, Std.HashMap.getElem?_map, worth]
      congr 2
      cases hs : k.spread[w]? with
      | none => rfl
      | some n =>
        have := u64_le8 .empty n (h.spread w n hs).2
        rw [ByteArray.append_empty] at this
        simp only [Option.map_some, Option.getD_some, size_le8, this]
        rfl

/-- What a question adds up to for a document. -/
theorem runMemory_scores [Remove RandomAccess es es'] [Member (Abort RandomAccess.Error) es] {k : Keywords} {per : Nat}
    (h : Fits k per) (s : Nat) (hs : s < (k.count + per - 1) / per) (f : FloatArray → Pending es α) :
    ∀ (q : List (String × Float)) (acc : FloatArray), acc.size = min per (k.count - s * per) →
    ∃ out : FloatArray, (∀ j < min per (k.count - s * per), out.get! j = q.foldl (init := acc.get! j) fun x (w, worth) =>
        match k.counts[s * per + j]![w]? with
        | none => x
        | some c => x + gain k.count k.total worth c k.lengths[s * per + j]!) ∧
      RandomAccess.runMemory (Records.encode (encode k per))
        (((directoryOf k per).scores (Records.layoutOf (encode k per)) s q acc).bind f) =
      RandomAccess.runMemory (Records.encode (encode k per)) (f out)
  | [], acc, _ => ⟨acc, fun _ _ => rfl, rfl⟩
  | (w, worth) :: q, acc, hacc => by
    have hper := h.part
    let tf := fun j => k.counts[s * per + j]!
    let ln := fun j => k.lengths[s * per + j]!
    let n := min per (k.count - s * per)
    have ht : (tables k per)[s]? = some (table (words tf ln n)).toList := by
      rw [tables, List.getElem?_append_left (by simpa using hs)]
      simp [hs, partTable, tf, ln, n]
    have hpost : ∀ w, (flat ((posts tf ln w n).map post)).size = 12 * (posts tf ln w n).length := by
      intro w
      generalize posts tf ln w n = ps
      induction ps with
      | nil => rfl
      | cons p ps ih => rw [List.map_cons, flat, ByteArray.size_append, size_post, ih, List.length_cons]; omega
    have hm : ∀ (w : String) (v : ByteArray), (words tf ln n)[w]? = some v → w.toUTF8.size < 2 ^ 64 ∧ v.size < 2 ^ 64 := by
      intro w v hv
      rw [words_get] at hv
      split at hv
      · cases hv
      · next hne =>
        cases hv
        obtain ⟨p, hp⟩ := List.exists_mem_of_ne_nil _ hne
        refine ⟨(h.held _ w _ (posts_lt tf ln w n p hp).2.1).1, ?_⟩
        rw [hpost]
        have := length_posts tf ln w n
        omega
    have hb : (words tf ln n)[w]?.getD .empty = flat ((posts tf ln w n).map post) := by
      rw [words_get]
      split
      · next h => rw [h]; rfl
      · rfl
    have hadd := addPosts_eq k.count k.total worth (posts tf ln w n) .empty acc fun p hp => by
      have := posts_lt tf ln w n p hp
      exact ⟨by omega, (h.held _ w _ this.2.1).2, by rw [this.2.2]; exact h.lengths _⟩
    rw [ByteArray.empty_append] at hadd
    obtain ⟨h1, h2⟩ := addAll_posts k.count k.total worth tf ln w acc n (by omega)
    obtain ⟨out, ho, hr⟩ := runMemory_scores h s hs f q (addAll k.count k.total worth (posts tf ln w n) acc) (by omega)
    refine ⟨out, fun j hj => ?_, ?_⟩
    · rw [ho j hj, h2 j, ite_eq_left (show j < n from hj), List.foldl_cons]
    · rw [Directory.scores, Pending.bind_assoc]
      refine (runMemory_look h s _ ht hm w _).trans ?_
      rw [hb, hpost, Nat.mul_div_cancel_left _ (by decide : 0 < 12)]
      rw [show (directoryOf k per).count = k.count from rfl, show (directoryOf k per).total = k.total from rfl]
      rw [show (0 : Nat) = ByteArray.empty.size from rfl, hadd]
      exact hr

/-- **The search in the file is the search in memory**, to the last bit of every score,
however large the parts are and however many are read ahead. -/
theorem runMemory_search [Remove (Fetch Nat (List Nearest.Hit)) es es'] [Remove RandomAccess es' es'']
    [Member (Abort RandomAccess.Error) es'] {k : Keywords} {per : Nat} (h : Fits k per) (n ahead : Nat) (ws : List String) :
    RandomAccess.runMemory (Records.encode (encode k per))
      (Fetch.run (es := es) ((directoryOf k per).part (Records.layoutOf (encode k per)) n (k.ask ws))
        (Nearest.gather n ahead (directoryOf k per).parts 0 [])) =
    .pure (Records.encode (encode k per), k.search n ws) := by
  refine Nearest.runMemory_gather _ n ahead k.count h.part.1 (k.score (k.ask ws)) _ fun b hb f => ?_
  have hs : b < (k.count + per - 1) / per := (Nat.le_div_iff_mul_le h.part.1).2 (by rw [Nat.succ_mul]; omega)
  rw [Directory.part, Pending.bind_assoc]
  obtain ⟨out, ho, hr⟩ := runMemory_scores h b hs
    (fun acc => (Pending.pure (es := es') (Nearest.scanNew n (fun j => rounded (acc.get! (j - b * per)))
      (min per (k.count - b * per)) (b * per))).bind f) (k.ask ws)
    ⟨Array.replicate (min per (k.count - b * per)) 0.0⟩ (by simp [FloatArray.size])
  refine hr.trans ?_
  rw [Pending.pure_bind, ← Nearest.scan_eq_fast]
  congr 2
  refine Nearest.scan_congr n _ _ _ fun j h1 h2 => ?_
  rw [score, ho (j - b * per) (by omega), show b * per + (j - b * per) = j by omega]
  congr 2
  show (Array.replicate _ (0.0 : Float))[j - b * per]! = 0.0
  rw [Array.getElem!_eq_getD, Array.getD_eq_getD_getElem?, Array.getElem?_replicate, ite_eq_left (by omega)]
  rfl

/-! ## On a real file -/

/-- An open index. Any number of threads may search it at once. -/
structure OnDisk where
  records : Records
  directory : Directory

namespace OnDisk

def «open» (path : System.FilePath) (uncached := false) : IO OnDisk := do
  let records ← Records.open path uncached
  return { records, directory := ← records.file.perform (Directory.read records.layout) }

def count (t : OnDisk) : Nat := t.directory.count

/-- The `n` documents that score highest, best first, as `Keywords.search` gives them. At most
`ahead + 1` parts are in work at a time, each with 8 bytes for each of its documents and the
postings of one word. -/
def search (t : OnDisk) (n : Nat) (words : List String) (ahead : Nat := 3) : IO (List Nearest.Hit) := do
  let { records := r, directory := d } := t
  let q ← r.file.perform (d.ask r.layout (Std.HashSet.ofList words).toList)
  let parts ← Ahead.new ahead fun s => r.file.perform (d.part r.layout n q s)
  (Exec.cons parts.io .nil).run (Nearest.gather n ahead d.parts 0 [])

/-- An index being written, a document at a time. In memory are the table of the part in work
and how many documents hold each word. The file gets its name when it is finished. -/
structure Writer where
  records : Records.Writer
  per : Nat
  /-- The part in work: its table, and how many documents are in it. -/
  table : HashMap String ByteArray := {}
  inPart : Nat := 0
  count : Nat := 0
  total : Nat := 0
  spread : HashMap String Nat := {}
  starts : Array Nat := #[]

namespace Writer

def new (path : System.FilePath) (per : Nat := 65536) : IO Writer := do
  unless 0 < per ∧ per ≤ 2 ^ 32 do throw (.userError s!"{per} documents in a part")
  return { records := ← Records.Writer.new path, per }

private def put (r : Records.Writer) (starts : Array Nat) (t : Array ByteArray) : IO (Records.Writer × Array Nat) :=
  return (← r.add t, (starts.push r.count).push t.size)

/-- Add a document, given as its words. Use only the `Writer` it returns. -/
def add (w : Writer) (words : List String) : IO Writer := do
  let { records, per, table, inPart, count, total, spread, starts } := w
  let length := words.length
  unless length < 2 ^ 32 do throw (.userError s!"a document of {length} words")
  let tf := tally words
  let table := addDoc table inPart tf length
  let spread := addSpread spread tf
  let (count, total) := (count + 1, total + length)
  if inPart + 1 < per then return { records, per, table, inPart := inPart + 1, count, total, spread, starts }
  let (records, starts) ← put records starts (Keywords.table table)
  return { records, per, count, total, spread, starts }

def finish (w : Writer) (uncached := false) : IO OnDisk := do
  let mut (records, starts) := (w.records, w.starts)
  if w.inPart > 0 then (records, starts) ← put records starts (Keywords.table w.table)
  (records, starts) ← put records starts (spreadTable w.spread)
  records ← records.add #[Keywords.directory w.count w.total w.per starts.toList]
  let path := records.path
  let _ ← records.finish uncached
  OnDisk.open path uncached

end Writer
end OnDisk
end Keywords
end Ele

/-- info: 'Ele.Keywords.runMemory_search' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Ele.Keywords.runMemory_search
