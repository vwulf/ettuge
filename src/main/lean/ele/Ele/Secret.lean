import Ele.Core
import Ele.Row

/-!
# Secret: one key, by name

A program that has to show a key to a server says which one, in its row:

```lean
def ask : Pending [Secret "model-key", Service "model", Console] Unit := do
  match ← Secret.get "model-key" with
  | .error e => Console.println e
  | .ok key =>
    let r ← Service.attempt "model" { url := "/v1/models", headers := [("authorization", "Bearer " ++ key.reveal)] }
    …
```

This program can ask for `model-key`, and has no operation that asks for another. With only
that service in its row and no `Http`, there is only one place that it could send the key to.

- A key is a `Hidden`. Printed, it is `‹hidden›`, so it does not end up in a log by accident.
  `reveal` is the one way to its text, and easy to search for. This is no wall: a program that wants to print a key can.
- `Ele.Perms` reads the names off the row, and on a cluster `Ele.Sealed` has the pod show the
  program those keys and no others, as files under `/secrets` (`Ele.Cluster`).
- What a name stands for, the file named by `ELE_PLACES` says (`Ele.Places`). That file has no key in it.
- A key is read anew each time it is asked for, so one that is changed is noticed without a new start.
-/

namespace Ele

/-- A text that is not shown when it is printed. -/
structure Hidden where
  private mk ::
  private text : String

namespace Hidden
def hide (s : String) : Hidden := ⟨s⟩
def reveal (h : Hidden) : String := h.text
instance : ToString Hidden := ⟨fun _ => "‹hidden›"⟩
instance : Repr Hidden := ⟨fun _ _ => "‹hidden›"⟩

theorem reveal_hide (s : String) : (hide s).reveal = s := rfl
/-- **Printed, any two are the same.** -/
theorem toString_eq (a b : Hidden) : toString a = toString b := rfl

#guard s!"{hide "abc"}" == "‹hidden›" && (repr (some (hide "abc"))).pretty == "some ‹hidden›"
end Hidden

inductive SecretOp (name : String) where
  | get

/-- Asking for the key called `name`. The answer is the key, or why there is none. -/
abbrev Secret (name : String) : Sig := { Op := SecretOp name, Ret := fun _ => Except String Hidden }

namespace Secret
variable {es es' : List Sig} {α : Type}

def get (name : String) [Member (Secret name) es] : Pending es (Except String Hidden) := send (Secret name) .get

/-- Answer with a made-up key: for tests. -/
def runWith {name : String} [Remove (Secret name) es es'] (key : Except String String) (x : Pending es α) : Pending es' α :=
  x.handle (e := Secret name) .pure fun _ k => k (key.map Hidden.hide)

/-- Where a pod shows the keys, each a file under its name. -/
def root : String := "/secrets"

/-- Where a pod shows this one. -/
def inside (name : String) : String := root ++ "/" ++ name

/-- Many tools end a file with a line break that is no part of the key, and that a server would refuse. -/
def clean (s : String) : String := if s.endsWith "\r\n" then (s.dropEnd 2).toString else if s.endsWith "\n" then (s.dropEnd 1).toString else s

#guard clean "k\n" == "k" && clean "k\r\n" == "k" && clean "k \n\n" == "k \n" && clean "k" == "k" && clean "\n" == ""

/-- Read it from its file. No message has any of the key in it. -/
def io {name : String} (file : System.FilePath := inside name) : (o : (Secret name).Op) → IO ((Secret name).Ret o)
  | .get => do
    try
      let some text := String.fromUTF8? (← IO.FS.readBinFile file) | return .error s!"the secret {name} is not text"
      let key := clean text
      return if key.isEmpty then .error s!"the secret {name} is empty" else .ok (.hide key)
    catch _ => return .error s!"the secret {name} cannot be read"

/-! ## Looking before starting -/

/-- What is wrong with what is there, if `names` should be and nothing else. The cluster's own
bookkeeping has names that begin with two dots, which no secret's name does (`nameOk`). -/
def wrong (names there : List String) : Option String :=
  match there.find? fun f => !f.startsWith ".." && !names.contains f with
  | some f => some s!"the secret {f} is there, and the program did not ask for it"
  | none => (names.find? (!there.contains ·)).map (s!"the secret {·} is not there")

/-- **If nothing is wrong, the secrets that are there are those asked for.** -/
theorem wrong_none {names there : List String} (h : wrong names there = none) :
    (∀ f ∈ there, f.startsWith ".." = false → f ∈ names) ∧ ∀ n ∈ names, n ∈ there := by
  unfold wrong at h
  split at h
  · cases h
  · next hf =>
    refine ⟨fun f hm hd => ?_, fun n hn => ?_⟩
    · have := List.find?_eq_none.1 hf f hm
      simpa [hd] using this
    · have := List.find?_eq_none.1 (Option.map_eq_none_iff.1 h) n hn
      simpa using this

#guard wrong ["a"] ["..data", "a"] == none && (wrong ["a"] ["a", "b"]).isSome && (wrong ["a"] ["..data"]).isSome && wrong [] [] == none

/-- With this file a program could speak to the cluster in the name of its pod. Kubernetes puts it into
every pod that does not say otherwise. -/
def clusterToken : String := "/var/run/secrets/kubernetes.io/serviceaccount/token"

/-- Look, and say what is wrong. -/
def check (names : List String) : IO (Option String) := do
  if ← System.FilePath.pathExists clusterToken then
    return some "the pod holds a key to the cluster itself, and the program did not ask for that"
  let there ← if ← System.FilePath.pathExists root then (·.toList.map (·.fileName)) <$> System.FilePath.readDir root else pure []
  if let some w := wrong names there then return some w
  for n in names do
    if let .error e ← io (name := n) (inside n) .get then return some e
  return none

end Secret
end Ele
