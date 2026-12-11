import Ele.Abort

/-!
# Resource: release even on failure

Kyo's `Resource.ensure` and `Resource.acquireRelease`, ZIO's `ensuring` and
`acquireRelease`.

## Why release needs care

A failure discards the rest of the computation: `fail e >>= k` is `fail e`,
whatever `k` is (`Abort.fail_bind`). So a finalizer simply sequenced after a
body never runs when the body fails:

    body *> release     -- if body fails, release is discarded with the rest

`ensuring ε fin x` intercepts failures of type `ε` with `tryCatch`, runs
`fin`, and raises the same failure again. The theorems below state exactly
what is guaranteed: `fin` runs once after `x` succeeds, and once before an `ε`
failure propagates.

A failure of some other error type is not intercepted: name each error type
the body can raise (nest `ensuring` for several). Because error types are in
the row, the compiler shows which ones a body can raise.
-/

namespace Ele
namespace Resource
variable {ε ρ α β : Type} {es es' : List Sig}

/-- Run `fin` after `x`, both when `x` succeeds and when it fails with an
error of type `ε`; a failure is raised again after `fin`. -/
def ensuring (ε : Type) [Remove (Abort ε) es es'] (fin : Pending es Unit) (x : Pending es α) :
    Pending es α :=
  (Abort.tryCatch (ε := ε) x (fun e => fin.bind fun _ => Abort.fail e)).bind
    fun a => fin.bind fun _ => .pure a

/-- Acquire a resource, use it, and release it, also when the use fails with
an error of type `ε`. A failure while acquiring means nothing was acquired,
so nothing is released. -/
def acquireRelease (ε : Type) [Remove (Abort ε) es es'] (acquire : Pending es ρ)
    (release : ρ → Pending es Unit) (use : ρ → Pending es α) : Pending es α :=
  acquire.bind fun r => ensuring ε (release r) (use r)

/-! ## Laws, for any row containing `Abort ε` -/

section Laws
variable [Remove (Abort ε) es es']

/-- On success, `fin` runs after the body. -/
theorem ensuring_pure (fin : Pending es Unit) (a : α) :
    ensuring ε fin (.pure a) = fin.bind (fun _ => .pure a) := rfl

/-- On failure, `fin` runs and then the same failure is raised again; the rest
of the body is discarded. -/
theorem ensuring_fail_bind (fin : Pending es Unit) (e : ε) (k : β → Pending es α) :
    ensuring ε fin ((Abort.fail e : Pending es β).bind k) = fin.bind (fun _ => Abort.fail e) := by
  simp only [ensuring, Abort.fail_bind, Abort.tryCatch_fail, Pending.bind_assoc]

/-- A resource is released after a use that fails, and the failure is raised
again. -/
theorem acquireRelease_fail (acquire : Pending es ρ) (release : ρ → Pending es Unit)
    (e : ε) (k : β → Pending es α) :
    acquireRelease ε acquire release (fun _ => (Abort.fail e : Pending es β).bind k) =
      acquire.bind (fun r => (release r).bind fun _ => Abort.fail e) := by
  simp only [acquireRelease, ensuring_fail_bind]

/-- A failure while acquiring releases nothing. -/
theorem acquireRelease_acquire_fail (e : ε) (release : ρ → Pending es Unit)
    (use : ρ → Pending es α) :
    acquireRelease ε (Abort.fail e) release use = Abort.fail e :=
  Abort.fail_bind e _

end Laws
end Resource
end Ele
