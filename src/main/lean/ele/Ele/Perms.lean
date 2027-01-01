import Ele.Files
import Ele.RandomAccess
import Ele.Dataset
import Ele.Http
import Ele.Service
import Ele.Serve
import Ele.Secret
import Ele.Env
import Ele.Var
import Ele.Emit
import Ele.Scope
import Ele.Chan
import Ele.Config
import Ele.Live

/-!
# Perms: what a program may touch, read off its effect row

A row such as `[Http, Files, Clock]` already says what a program can ask for.
`Perms` is that, cut down to what a container can enforce: the network, the
program's own files, the datasets it reads, the services it speaks to, the
secrets it is given and the services that it is itself, each by its name.

- `Needs e` says what an effect needs outside the program: for the effect as
  a whole (`perms`), for each operation (`opPerms`), and that the first
  covers the second.
- `RowNeeds es` adds these up over a row. Instances are found from the row
  alone, while the program compiles.
- `Pending.uses_le`: every operation that a program in the row `es` performs,
  whatever it is answered, needs no more than `RowNeeds.perms es`.

An effect with no `Needs` instance does not compile here, rather than counting
as harmless. `Sys` has none on purpose: it runs any `IO` action, so its type
says nothing. Nor has `Fetch`, whose values may come from anywhere.

This speaks of the operations in the program. The handlers that perform them
are ordinary `IO` and could do anything, which is why `Ele.Sandbox` and
`Ele.Sealed` have a container enforce the same permissions from outside.
-/

namespace Ele

/-- What may be done with the files outside. -/
inductive Access where
  | none | read | write
  deriving DecidableEq, Repr, Inhabited

namespace Access

def rank : Access → Nat
  | .none => 0 | .read => 1 | .write => 2

instance : LE Access := ⟨fun a b => a.rank ≤ b.rank⟩
instance (a b : Access) : Decidable (a ≤ b) := inferInstanceAs (Decidable (a.rank ≤ b.rank))

def max (a b : Access) : Access := if a ≤ b then b else a

end Access

/-- What a program may touch outside itself. The default is nothing. -/
structure Perms where
  net   : Bool := false
  files : Access := .none
  /-- The datasets it may read (`Ele.Dataset`). -/
  data  : List String := []
  /-- The services it may speak to (`Ele.Service`). With `net` it may speak to anyone. -/
  reach : List String := []
  /-- The secrets it is given (`Ele.Secret`). -/
  secrets : List String := []
  /-- The services that it is itself (`Ele.Serve`): it may be called, which is no right to call. -/
  serves : List String := []
  deriving DecidableEq, Repr, Inhabited

namespace Perms

/-- `p ≤ q`: `q` allows all that `p` does. -/
instance : LE Perms := ⟨fun p q => (p.net = true → q.net = true) ∧ p.files ≤ q.files ∧ (∀ d ∈ p.data, d ∈ q.data) ∧ (∀ s ∈ p.reach, s ∈ q.reach) ∧ (∀ s ∈ p.secrets, s ∈ q.secrets) ∧ ∀ s ∈ p.serves, s ∈ q.serves⟩
instance (p q : Perms) : Decidable (p ≤ q) :=
  inferInstanceAs (Decidable ((p.net = true → q.net = true) ∧ p.files ≤ q.files ∧ (∀ d ∈ p.data, d ∈ q.data) ∧ (∀ s ∈ p.reach, s ∈ q.reach) ∧ (∀ s ∈ p.secrets, s ∈ q.secrets) ∧ ∀ s ∈ p.serves, s ∈ q.serves))

/-- The names in either. -/
def names (p q : List String) : List String := p ++ q.filter fun d => !p.contains d

/-- Both together. -/
def both (p q : Perms) : Perms where
  net := p.net || q.net
  files := p.files.max q.files
  data := names p.data q.data
  reach := names p.reach q.reach
  secrets := names p.secrets q.secrets
  serves := names p.serves q.serves

theorem mem_names (p q : List String) (d : String) : d ∈ names p q ↔ d ∈ p ∨ d ∈ q := by
  simp only [names, List.mem_append, List.mem_filter, Bool.not_eq_true', List.contains_eq_mem, decide_eq_false_iff_not]
  by_cases h : d ∈ p <;> simp [h]

theorem le_refl (p : Perms) : p ≤ p := ⟨id, Nat.le_refl _, fun _ => id, fun _ => id, fun _ => id, fun _ => id⟩

theorem le_trans {p q r : Perms} (h : p ≤ q) (h' : q ≤ r) : p ≤ r :=
  ⟨h'.1 ∘ h.1, Nat.le_trans h.2.1 h'.2.1, fun d hd => h'.2.2.1 d (h.2.2.1 d hd), fun s hs => h'.2.2.2.1 s (h.2.2.2.1 s hs),
    fun s hs => h'.2.2.2.2.1 s (h.2.2.2.2.1 s hs), fun s hs => h'.2.2.2.2.2 s (h.2.2.2.2.2 s hs)⟩

theorem none_le (p : Perms) : ({} : Perms) ≤ p := ⟨nofun, Nat.zero_le _, nofun, nofun, nofun, nofun⟩

theorem le_both_left (p q : Perms) : p ≤ p.both q := by
  refine ⟨fun h => by simp [both, h], ?_, fun d hd => (mem_names _ _ d).2 (.inl hd), fun d hd => (mem_names _ _ d).2 (.inl hd),
    fun d hd => (mem_names _ _ d).2 (.inl hd), fun d hd => (mem_names _ _ d).2 (.inl hd)⟩
  show p.files ≤ p.files.max q.files
  cases p.files <;> cases q.files <;> decide

theorem le_both_right (p q : Perms) : q ≤ p.both q := by
  refine ⟨fun h => by simp [both, h], ?_, fun d hd => (mem_names _ _ d).2 (.inr hd), fun d hd => (mem_names _ _ d).2 (.inr hd),
    fun d hd => (mem_names _ _ d).2 (.inr hd), fun d hd => (mem_names _ _ d).2 (.inr hd)⟩
  show q.files ≤ p.files.max q.files
  cases p.files <;> cases q.files <;> decide

/-- `both` allows no more than it must. -/
theorem both_le {p q r : Perms} (h : p ≤ r) (h' : q ≤ r) : p.both q ≤ r := by
  refine ⟨fun hn => ?_, ?_, fun d hd => ((mem_names _ _ d).1 hd).elim (h.2.2.1 d) (h'.2.2.1 d),
    fun d hd => ((mem_names _ _ d).1 hd).elim (h.2.2.2.1 d) (h'.2.2.2.1 d),
    fun d hd => ((mem_names _ _ d).1 hd).elim (h.2.2.2.2.1 d) (h'.2.2.2.2.1 d),
    fun d hd => ((mem_names _ _ d).1 hd).elim (h.2.2.2.2.2 d) (h'.2.2.2.2.2 d)⟩
  · simp only [both, Bool.or_eq_true] at hn
    exact hn.elim h.1 h'.1
  · simp only [both, Access.max]
    split
    · exact h'.2.1
    · exact h.2.1

theorem read_le_write : ({ files := .read } : Perms) ≤ { files := .write } := by decide

/-- Allowed no network, a thing uses none. -/
theorem net_false {p q : Perms} (h : p ≤ q) (hq : q.net = false) : p.net = false := by
  cases hp : p.net
  · rfl
  · rw [h.1 hp] at hq; cases hq

/-- Allowed no files, a thing uses none. -/
theorem files_none {p q : Perms} (h : p ≤ q) (hq : q.files = .none) : p.files = .none := by
  have h := h.2.1
  rw [hq] at h
  generalize p.files = a at h ⊢
  cases a
  · rfl
  · exact absurd h (by decide)
  · exact absurd h (by decide)

end Perms

/-- What an effect needs outside the program. -/
class Needs (e : Sig) where
  perms : Perms
  /-- What one operation needs. -/
  opPerms : e.Op → Perms
  within : ∀ o, opPerms o ≤ perms

/-- An effect that stays inside the program, or needs only the clock, random
numbers or the standard streams, which every container has. -/
@[instance_reducible] def Needs.nothing (e : Sig) : Needs e := ⟨{}, fun _ => {}, fun _ => Perms.le_refl _⟩

/-- What a row needs: all that its effects need. -/
class RowNeeds (es : List Sig) where
  perms : Perms
  opPerms : Union es → Perms
  within : ∀ u, opPerms u ≤ perms

instance : RowNeeds [] := ⟨{}, nofun, nofun⟩

instance {e : Sig} {es : List Sig} [n : Needs e] [r : RowNeeds es] : RowNeeds (e :: es) where
  perms := n.perms.both r.perms
  opPerms
    | .inl o => n.opPerms o
    | .inr u => r.opPerms u
  within
    | .inl o => Perms.le_trans (n.within o) (Perms.le_both_left ..)
    | .inr u => Perms.le_trans (r.within u) (Perms.le_both_right ..)

/-! ## Ele's effects -/

instance {ε : Type} : Needs (Abort ε) := .nothing _
instance {ρ : Type} : Needs (Env ρ) := .nothing _
instance {σ : Type} : Needs (Var σ) := .nothing _
instance {ω : Type} : Needs (Emit ω) := .nothing _
instance {τ : Type} : Needs (Chan τ) := .nothing _
instance : Needs Async := .nothing _
instance : Needs Clock := .nothing _
instance : Needs Random := .nothing _
instance : Needs Log := .nothing _
instance : Needs Console := .nothing _
/-- Settings are read from the environment, and a container is given only the
variables that are named for it. -/
instance : Needs Config := .nothing _

instance : Needs Http where
  perms := { net := true }
  opPerms _ := { net := true }
  within _ := Perms.le_refl _

instance : Needs Files where
  perms := { files := .write }
  opPerms
    | .read _ | .list _ | .stat _ => { files := .read }
    | .write .. | .remove _ | .mkdirs _ => { files := .write }
  within o := by cases o <;> first | exact Perms.le_refl _ | exact Perms.read_le_write

instance : Needs RandomAccess where
  perms := { files := .write }
  opPerms
    | .read .. | .size => { files := .read }
    | .write .. | .truncate _ | .sync => { files := .write }
  within o := by cases o <;> first | exact Perms.le_refl _ | exact Perms.read_le_write

/-- Reading a dataset needs that one, by name. There is no way to need all of them. -/
instance {name : String} : Needs (Dataset name) :=
  ⟨{ data := [name] }, fun _ => { data := [name] }, fun _ => Perms.le_refl _⟩

/-- Speaking to a service needs that one, and not the network. -/
instance {name : String} : Needs (Service name) :=
  ⟨{ reach := [name] }, fun _ => { reach := [name] }, fun _ => Perms.le_refl _⟩

/-- Being a service needs to be called, and not the network. -/
instance {name : String} : Needs (Serve name) :=
  ⟨{ serves := [name] }, fun _ => { serves := [name] }, fun _ => Perms.le_refl _⟩

/-- Asking for a secret needs that one. -/
instance {name : String} : Needs (Secret name) :=
  ⟨{ secrets := [name] }, fun _ => { secrets := [name] }, fun _ => Perms.le_refl _⟩

/-- A scope's finalizers are programs in a row of their own. -/
instance {fs : List Sig} [r : RowNeeds fs] : Needs (Scope fs) :=
  ⟨r.perms, fun _ => r.perms, fun _ => Perms.le_refl _⟩

/-! ## What a program uses -/

/-- `Uses P x`: every operation that `x` performs, whatever its operations
answer, satisfies `P`. -/
inductive Pending.Uses {es : List Sig} {α : Type} (P : Union es → Prop) : Pending es α → Prop where
  | pure {a : α} : Pending.Uses P (.pure a)
  | suspend {u : Union es} {k : Union.Ret es u → Pending es α} :
      P u → (∀ r, Pending.Uses P (k r)) → Pending.Uses P (.suspend u k)

/-- **A program uses no more than its row says**, on every branch. -/
theorem Pending.uses_le {es : List Sig} [r : RowNeeds es] {α : Type} (x : Pending es α) :
    x.Uses fun u => r.opPerms u ≤ r.perms := by
  induction x with
  | pure a => exact .pure
  | suspend u k ih => exact .suspend (r.within u) ih

/-- **A row without the network is a program without it.** -/
theorem Pending.uses_offline {es : List Sig} [r : RowNeeds es] {α : Type} (x : Pending es α)
    (h : r.perms.net = false) : x.Uses fun u => (r.opPerms u).net = false := by
  induction x with
  | pure a => exact .pure
  | suspend u k ih => exact .suspend (Perms.net_false (r.within u) h) ih

/-- The same for files. -/
theorem Pending.uses_no_files {es : List Sig} [r : RowNeeds es] {α : Type} (x : Pending es α)
    (h : r.perms.files = .none) : x.Uses fun u => (r.opPerms u).files = .none := by
  induction x with
  | pure a => exact .pure
  | suspend u k ih => exact .suspend (Perms.files_none (r.within u) h) ih

/-- **A program reads no dataset that its row does not name.** -/
theorem Pending.uses_named {es : List Sig} [r : RowNeeds es] {α : Type} (x : Pending es α) (d : String)
    (h : d ∉ r.perms.data) : x.Uses fun u => d ∉ (r.opPerms u).data := by
  induction x with
  | pure a => exact .pure
  | suspend u k ih => exact .suspend (fun hd => h ((r.within u).2.2.1 d hd)) ih

/-- **Nor does it speak to a service that its row does not name.** -/
theorem Pending.uses_reach {es : List Sig} [r : RowNeeds es] {α : Type} (x : Pending es α) (s : String)
    (h : s ∉ r.perms.reach) : x.Uses fun u => s ∉ (r.opPerms u).reach := by
  induction x with
  | pure a => exact .pure
  | suspend u k ih => exact .suspend (fun hs => h ((r.within u).2.2.2.1 s hs)) ih

/-- **Nor does it ask for a secret that its row does not name.** -/
theorem Pending.uses_secrets {es : List Sig} [r : RowNeeds es] {α : Type} (x : Pending es α) (s : String)
    (h : s ∉ r.perms.secrets) : x.Uses fun u => s ∉ (r.opPerms u).secrets := by
  induction x with
  | pure a => exact .pure
  | suspend u k ih => exact .suspend (fun hs => h ((r.within u).2.2.2.2.1 s hs)) ih

/-- **Nor is it a service that its row does not name.** -/
theorem Pending.uses_serves {es : List Sig} [r : RowNeeds es] {α : Type} (x : Pending es α) (s : String)
    (h : s ∉ r.perms.serves) : x.Uses fun u => s ∉ (r.opPerms u).serves := by
  induction x with
  | pure a => exact .pure
  | suspend u k ih => exact .suspend (fun hs => h ((r.within u).2.2.2.2.2 s hs)) ih

/-- What a row needs, as a function of the row. -/
abbrev permsOf (es : List Sig) [r : RowNeeds es] : Perms := r.perms

#guard permsOf [Clock, Console, Abort String] == {}
#guard permsOf [Clock, Http, Var Nat] == { net := true }
#guard permsOf [Files, Abort FilesError] == { files := .write }
#guard permsOf [RandomAccess, Clock] == { files := .write }
#guard permsOf [Scope [Http], Files] == { net := true, files := .write }
#guard permsOf [Dataset "wiki", Clock, Dataset "news", Dataset "wiki"] == { data := ["wiki", "news"] }
#guard permsOf [Service "model", Dataset "wiki", Service "model"] == { data := ["wiki"], reach := ["model"] }
#guard permsOf [Secret "key", Service "model"] == { reach := ["model"], secrets := ["key"] }
#guard permsOf [Serve "model", Dataset "weights"] == { data := ["weights"], serves := ["model"] }

end Ele
