import Ele.Keep
import Ele.Gate
import Ele.Live
import Ele.Places
import Ele.Sandbox

/-!
# Cluster: Ele programs on Kubernetes

`Ele.Keep` decides what to start and stop. This does it, on a real Kubernetes
cluster, through the `kubectl` command.

- An `App` is a sealed program (`Ele.Sealed`) and how many copies should run.
  It is kept in the cluster, as a ConfigMap, so that changing it there is all
  an update takes.
- `io` performs the `Fleet` effect for one app: it reads the app and its pods,
  deletes a pod, creates one.
- `keeper` puts the loop itself in the cluster. A StatefulSet of one restarts
  it there, and never has two at a time.

## A program without the network

Docker can start a container with no network. Kubernetes gives every pod one,
and its own way to forbid its use, a NetworkPolicy, is left to the cluster's
network add-on. One that does not know of policies ignores them without a
word: the pod runs, online.

So nothing is asked of the add-on here. A pod without the network runs `cut`
first: a separate container, from an image that is not the program's, which
takes down every network interface of the pod but the inner one, and fails if
one is left. The program starts only if that succeeded, and has no rights with
which to undo it.

`offline` proves that such a pod has `cut`, `no_rights` that the program is
given none. That the kernel and Kubernetes do as they are told is trusted, and
tried by `EleCluster/check-cluster.sh`.

## Datasets

A `Dataset` in the row is a folder of a volume that the cluster has already, a
persistent volume claim. The pod shows that folder to the program at
`/data/<name>`, and read only. `shows_only` proves that nothing else is shown.

Kubernetes makes this less simple than it sounds. What we saw on a local cluster:

- A read-only mount leaves a drive that is mounted inside the folder writable.
  So `recursiveReadOnly` is asked for, with which a pod does not start where
  that cannot be had.
- A folder that is not there is made, also in a volume that is read only, and the
  program finds it empty.
- A folder that is a link to another one shows that other one.

None of the three is an error to Kubernetes. The program looks for all of them as it starts, and goes
no further (`Dataset.check`).

## Services

A `Service` in the row is a Kubernetes Service that the cluster has already. A pod with
some and without `Http` runs `gate` first, in the place of `cut`. It gives the pod a packet
filter that lets it send to the addresses and ports of those services and drops everything
else, also what comes in from elsewhere (`Ele.Gate`). `gated` proves that the pod has it,
with the ways of its services and no others.

- The address is looked up when the program is deployed, and given to it. A pod that could ask
  the cluster's name server could tell the world things in the names that it asks for.
- So a Service that is made anew, with another address, is reached only after deploying again.
  Until then its old address could come to belong to another Service.
- The rules are set by `nft`, from the cluster's own node, in an image with nothing else.
  A kernel that does not take them stops the pod.
- A Service stands for whatever pods it selects. Two of them may lead to the same one.

## Being a service

An app with `Serve` in its row is a Kubernetes Service itself. Deploying it makes that Service, in front of the
app's pods, and the places file says what it is called, in the same line that tells its callers.

- The pod's filter lets calls in to the app's own ports and answers out. An answer never starts a
  connection, so the app can call nobody, not even from the port that it answers on (`Ele.Gate.starts`).
- A pod counts as ready once its port is listened on. Until then the Service sends it nobody, and an update
  does not stop the pod before it.
- Anybody who can reach the cluster's network can call it. What holds its callers to it does not hold others off.

## Secrets

A `Secret` in the row is one text in a Kubernetes Secret that the cluster has already. The pod
shows it to the program as a file, `/secrets/<name>`, held in memory. It is not in the environment, which
is easily printed and handed on. `holds_only` proves that a pod asks for the secrets of its app and no others.

- The app's record and its pods have a secret's place in them, and never the secret. The
  one who deploys looks only whether it is there: `kubectl` is told to print the names of the keys in it.
- To Kubernetes a missing Secret is no error. The pod waits, for ever if need be. So it is looked for before.
- Kubernetes gives every pod a key to the cluster itself, unless told not to. It is told not to, and the
  program does not start if there is one (`Secret.check`).

## Which cluster

Outside the cluster every command names the context `kind-<name>`, `<name>`
being `ELE_CLUSTER` or `ele`. So it speaks to a local cluster made by
[kind](https://kind.sigs.k8s.io), and never to whichever one `kubectl` happens
to be set to.
-/

namespace Ele.Cluster

open Lean (Json ToJson FromJson toJson)
open Keep (Want Pod Phase Fleet FleetOp)

/-! ## Apps -/

/-- A service of the cluster, found. -/
structure Reached where
  name    : String
  address : String
  port    : Nat
  deriving Repr, BEq, Inhabited, ToJson, FromJson

def Reached.way (r : Reached) : Gate.Way := { address := r.address, port := r.port }

/-- A service that an app is. -/
structure Answered where
  name    : String
  /-- The Kubernetes Service, and the port at which it is called. -/
  service : String
  port    : Nat
  /-- The port in the pod. -/
  inner   : Nat
  deriving Repr, BEq, Inhabited, ToJson, FromJson

/-- Each gets a port of its own in the pod. -/
def answered (l : List Served) : List Answered :=
  l.zipIdx.map fun (s, i) => { name := s.name, service := s.service, port := s.port, inner := 8080 + i }

/-- A sealed program that should be running. -/
structure App where
  name     : String
  image    : String
  args     : List String := []
  /-- Whether its row has the network. -/
  net      : Bool := false
  /-- The datasets of its row, and where they are. -/
  data     : List Shared := []
  /-- The services of its row, and where they are. -/
  reach    : List Reached := []
  /-- The secrets of its row, and where they are. -/
  secrets  : List Held := []
  /-- The services that its row says it is. -/
  serves   : List Answered := []
  replicas : Nat := 1
  surge    : Nat := 1
  /-- For how many seconds a pod has to have been up before it counts as
  serving. A program that ends right after its start then does not push out
  the revision before it. -/
  steady   : Nat := 5
  /-- How much memory a copy may use. With more it is killed, and another takes its place. -/
  memoryMb : Nat := 2048
  /-- And how many processors' time. -/
  cpus     : Nat := 2
  deriving Repr, BEq, Inhabited, ToJson, FromJson

/-- The FNV-1a hash, which is easy to keep the same for good. -/
def fnv (s : String) : UInt64 :=
  s.toUTF8.foldl (fun h b => (h ^^^ b.toUInt64) * 1099511628211) 14695981039346656037

def hex (n : UInt64) : String := String.ofList ((List.range 16).reverse.map fun i => Nat.digitChar ((n.toNat >>> (4 * i)) % 16))

/-- Two apps with the same revision run the same thing. How many run is not
part of it, so a change of that starts nothing anew. -/
def App.rev (a : App) : String :=
  hex (fnv (Json.arr (#[.str a.image, toJson a.args, .bool a.net] ++ (if a.data.isEmpty then #[] else #[toJson a.data]) ++
    (if a.reach.isEmpty then #[] else #[.str "reach", toJson a.reach]) ++
    (if a.secrets.isEmpty then #[] else #[.str "secrets", toJson a.secrets]) ++
    (if a.serves.isEmpty then #[] else #[.str "serves", toJson a.serves]) ++
    if (a.memoryMb, a.cpus) == (2048, 2) then #[] else #[.str "size", toJson a.memoryMb, toJson a.cpus])).compress)

/-- The same app with other limits. -/
def App.sized (a : App) (memoryMb cpus : Nat) : App := { a with memoryMb, cpus }

def App.want (a : App) : Want := { rev := a.rev, replicas := a.replicas, surge := a.surge }

#guard fnv "a" == 0xaf63dc4c8601ec8c
deriving instance Inhabited for Shared, Held
-- Each part of an app counts, also if the others are not there.
#guard let a : App := { name := "a", image := "i" }
  ([a, { a with data := [default] }, { a with reach := [default] }, { a with secrets := [default] }, { a with serves := [default] }, a.sized 4096 2, a.sized 2048 4].map
    App.rev).eraseDups.length == 7

/-! ## The pod of an app -/

/-- What decides how a container starts. All else is the same for every one,
and in `Container.json`. -/
structure Container where
  name     : String
  image    : String
  /-- Replaces the image's own command. -/
  command  : List String := []
  args     : List String := []
  env      : List (String × String) := []
  /-- Who it runs as. The default is `nobody`. -/
  user     : Nat := 65534
  /-- Rights beyond an ordinary user's. -/
  rights   : List String := []
  memoryMb : Nat := 2048
  cpus     : Nat := 2
  /-- The datasets it is shown. There is no way to say that one can be written to. -/
  data     : List Shared := []
  /-- The secrets it is given. -/
  secrets  : List Held := []
  /-- The ports that it answers on. It is ready when the first one is listened on. -/
  ports    : List Nat := []
  deriving Repr, BEq

/-- Set inside, as when `Ele.Sealed` starts a container itself. -/
def insideVar : String := "ELE_SEALED"

/-- Tells a program which folder each of its datasets should be, for `Dataset.check`. -/
def foldersVar : String := "ELE_FOLDERS"

def foldersJson (data : List Shared) : String := Service.pairsJson (data.map fun d => (d.name, d.folder))
def servicesJson (reach : List Reached) : String := Service.pairsJson (reach.map fun r => (r.name, s!"{r.address}:{r.port}"))

def servesJson (serves : List Answered) : String := Service.pairsJson (serves.map fun s => (s.name, toString s.inner))

/-- The image that `cut` runs from. -/
def cutImage : String := "busybox:1.37"

/-- Take down every interface but the inner one, and look whether it is so. Not all that is listed there is an
interface: where the kernel can bond network cards, as in Docker on a Mac, there is a file `bonding_masters` too. -/
def cutScript : String :=
  "set -e; for i in $(ls /sys/class/net); do [ $i = lo ] || [ ! -d /sys/class/net/$i ] || ip link set $i down; done; " ++
  "up=$(ip -o link show up); [ $(echo \"$up\" | grep -vc ': lo:') = 0 ]"

/-- Takes the network of its pod away. It is root, but with no right except to
change the network. -/
def cut : Container where
  name := "cut"
  image := cutImage
  command := ["sh", "-c", cutScript]
  user := 0
  rights := ["NET_ADMIN"]
  memoryMb := 32

/-- The image that `gate` runs from: `nft` and nothing else (`Site.gateImage`). -/
def gateImage : String := "ele-gate:1"

/-- Gives its pod the filter that leaves only these ways open, and these ports to be called. As `cut`, it may change the network and nothing else. -/
def gate (ways : List Gate.Way) (ports : List Nat) : Container where
  name := "gate"
  image := gateImage
  args := [Gate.text ways ports]
  user := 0
  rights := ["NET_ADMIN"]
  memoryMb := 32

/-- The containers of a pod: `first` run to their end, one after the other, and
`main` starts only if they all succeeded. -/
structure Spec where
  first : List Container := []
  main  : Container

def App.spec (a : App) : Spec where
  first := if a.net then [] else if a.reach.isEmpty && a.serves.isEmpty then [cut] else
    [gate (a.reach.map Reached.way) (a.serves.map (·.inner))]
  main := { name := "main", image := a.image, args := a.args, data := a.data, secrets := a.secrets, memoryMb := a.memoryMb, cpus := a.cpus, ports := a.serves.map (·.inner)
            env := (insideVar, "1") :: ((if a.data.isEmpty then [] else [(foldersVar, foldersJson a.data)]) ++
              (if a.reach.isEmpty then [] else [(Service.envVar, servicesJson a.reach)]) ++
              if a.serves.isEmpty then [] else [(Serve.envVar, servesJson a.serves)]) }

/-- **Without the network or a service in the row, the pod's network is cut** before the program starts. -/
theorem App.offline (a : App) (h : a.net = false) (h' : a.reach = []) (h'' : a.serves = []) : a.spec.first = [cut] := by
  simp [App.spec, h, h', h'']

/-- **With services and without the network, it has a filter** with the ways to those services,
and the ports of those that it is itself. -/
theorem App.gated (a : App) (h : a.net = false) (h' : a.reach ≠ [] ∨ a.serves ≠ []) :
    a.spec.first = [gate (a.reach.map Reached.way) (a.serves.map (·.inner))] := by
  have : ¬(a.reach = [] ∧ a.serves = []) := fun ⟨x, y⟩ => h'.elim (· x) (· y)
  simp [App.spec, h, this]

/-- **The program is an ordinary user with no rights**, so it cannot undo that. -/
theorem App.no_rights (a : App) : a.spec.main.rights = [] ∧ a.spec.main.user = 65534 := ⟨rfl, rfl⟩

/-- Its limits change nothing of what it may touch. -/
theorem App.sized_same (a : App) (memoryMb cpus : Nat) : (a.sized memoryMb cpus).spec.first = a.spec.first ∧
    (a.sized memoryMb cpus).spec.main = { a.spec.main with memoryMb, cpus } := ⟨rfl, rfl⟩

/-- Nor does it get to say what comes first. -/
theorem App.first_eq (a : App) (args : List String) : ({ a with args } : App).spec.first = a.spec.first := rfl

/-- A folder that a container is shown, besides its own `/tmp`. -/
structure Mount where
  claim  : String
  folder : String
  inside : String
  deriving Repr, BEq

def Container.mounts (c : Container) : List Mount :=
  c.data.map fun d => { claim := d.claim, folder := d.folder, inside := Dataset.inside d.name }

/-- The claims that a pod's containers use, each once. -/
def Spec.claims (s : Spec) : List String := ((s.first ++ [s.main]).flatMap fun c => c.mounts.map (·.claim)).eraseDups

/-- **The program is shown the app's datasets and nothing else**, each in the place that is its name's. -/
theorem App.shows_only (a : App) (m : Mount) :
    m ∈ a.spec.main.mounts ↔ ∃ d ∈ a.data, m = { claim := d.claim, folder := d.folder, inside := Dataset.inside d.name } := by
  show m ∈ a.data.map _ ↔ _
  rw [List.mem_map]
  exact ⟨fun ⟨d, hd, e⟩ => ⟨d, hd, e.symm⟩, fun ⟨d, hd, e⟩ => ⟨d, hd, e.symm⟩⟩

/-- What runs before it is shown none. -/
theorem App.first_shows_none (a : App) : ∀ c ∈ a.spec.first, c.mounts = [] := by
  intro c hc
  simp only [App.spec] at hc
  split at hc
  · cases hc
  · split at hc <;> simp only [List.mem_singleton] at hc <;> subst hc <;> rfl

/-- **The pod asks for no volume but those its datasets are in.** -/
theorem App.claims_only (a : App) : ∀ c ∈ a.spec.claims, ∃ d ∈ a.data, d.claim = c := by
  intro c hc
  simp only [Spec.claims, List.mem_eraseDups, List.mem_flatMap, List.mem_append, List.mem_singleton, List.mem_map] at hc
  obtain ⟨k, hk | rfl, m, hm, rfl⟩ := hc
  · rw [a.first_shows_none k hk] at hm; cases hm
  · obtain ⟨d, hd, rfl⟩ := (a.shows_only m).1 hm
    exact ⟨d, hd, rfl⟩

/-- The secrets that a pod asks for. -/
def Spec.secrets (s : Spec) : List Held := (s.first ++ [s.main]).flatMap (·.secrets)

/-- What runs before the program is given none. -/
theorem App.first_holds_none (a : App) : ∀ c ∈ a.spec.first, c.secrets = [] := by
  intro c hc
  simp only [App.spec] at hc
  split at hc
  · cases hc
  · split at hc <;> simp only [List.mem_singleton] at hc <;> subst hc <;> rfl

/-- **The pod asks for the app's secrets and no others**, and its program is given them. -/
theorem App.holds_only (a : App) : a.spec.secrets = a.secrets ∧ a.spec.main.secrets = a.secrets := by
  refine ⟨?_, rfl⟩
  rw [Spec.secrets, List.flatMap_append, List.flatMap_eq_nil_iff.2 a.first_holds_none]
  simp [App.spec]

def secretsVolume : String := "secrets"

/-- All of them in one volume, each under its name. One that is not there keeps the pod from starting. -/
def secretsJson (l : List Held) : Json := Json.mkObj [("name", .str secretsVolume), ("projected", Json.mkObj [
  -- Only this pod's program sees the files, and it is neither their owner nor of their group.
  ("defaultMode", toJson 0o444),
  ("sources", .arr (l.map fun h => Json.mkObj [("secret", Json.mkObj [("name", .str h.secret), ("optional", .bool false),
    ("items", .arr #[Json.mkObj [("key", .str h.key), ("path", .str h.name)]])])]).toArray)])]

def volumeOf (claim : String) : String := "claim-" ++ claim

/-- Read only, whatever it is of. -/
def Mount.json (m : Mount) : Json := Json.mkObj <|
  [("name", .str (volumeOf m.claim)), ("mountPath", .str m.inside),
   ("readOnly", .bool true), ("recursiveReadOnly", .str "Enabled")]
  ++ if m.folder.isEmpty then [] else [("subPath", .str m.folder)]

/-- Libraries of linear algebra start a thread for every processor of the machine, not for those that they may use, and then
wait for each other. This tells them. -/
def threads (cpus : Nat) : String × String := ("OMP_NUM_THREADS", toString cpus)

def Container.json (c : Container) : Json := Json.mkObj <|
  [("name", .str c.name), ("image", .str c.image),
   -- The images are put there beforehand. The cluster fetches none.
   ("imagePullPolicy", .str "Never"),
   ("args", toJson c.args),
   ("env", .arr ((threads c.cpus :: c.env).map fun (k, v) => Json.mkObj [("name", .str k), ("value", .str v)]).toArray),
   ("securityContext", Json.mkObj [
     ("runAsUser", toJson c.user), ("runAsGroup", toJson c.user), ("runAsNonRoot", .bool (c.user != 0)),
     ("privileged", .bool false),
     ("allowPrivilegeEscalation", .bool false),
     ("readOnlyRootFilesystem", .bool true),
     ("capabilities", Json.mkObj [("drop", toJson ["ALL"]), ("add", toJson c.rights)]),
     ("seccompProfile", Json.mkObj [("type", .str "RuntimeDefault")])]),
   ("resources", Json.mkObj [
     ("requests", Json.mkObj [("cpu", .str "10m"), ("memory", .str "16Mi")]),
     ("limits", Json.mkObj [("cpu", toJson (toString c.cpus)), ("memory", .str s!"{c.memoryMb}Mi")])]),
   ("volumeMounts", .arr (Json.mkObj [("name", .str "tmp"), ("mountPath", .str "/tmp")] :: (c.mounts.map Mount.json ++
     if c.secrets.isEmpty then [] else [Json.mkObj [("name", .str secretsVolume), ("mountPath", .str Secret.root), ("readOnly", .bool true)]])).toArray)]
  ++ (if c.command.isEmpty then [] else [("command", toJson c.command)])
  ++ c.ports.head?.toList.map fun p => ("readinessProbe", Json.mkObj [("tcpSocket", Json.mkObj [("port", toJson p)]), ("periodSeconds", toJson 1)])

/-- The rest of a pod. Only the keeper has an `account`, with which to speak to
the cluster. -/
def Spec.json (s : Spec) (restart : String := "Never") (account : Option String := none) : Json := Json.mkObj <|
  [("initContainers", .arr (s.first.map Container.json).toArray),
   ("containers", .arr #[s.main.json]),
   -- A pod that ended is replaced by the keeper.
   ("restartPolicy", .str restart),
   ("automountServiceAccountToken", .bool account.isSome),
   ("enableServiceLinks", .bool false),
   ("hostNetwork", .bool false), ("hostPID", .bool false), ("hostIPC", .bool false),
   -- With this the program is not process 1, which would not hear that it should stop.
   ("shareProcessNamespace", .bool true),
   ("terminationGracePeriodSeconds", toJson 5),
   ("volumes", .arr (Json.mkObj [("name", .str "tmp"),
     ("emptyDir", Json.mkObj [("medium", .str "Memory"), ("sizeLimit", .str "64Mi")])] ::
     (if s.secrets.isEmpty then [] else [secretsJson s.secrets]) ++ s.claims.map fun c => Json.mkObj [("name", .str (volumeOf c)),
       ("persistentVolumeClaim", Json.mkObj [("claimName", .str c), ("readOnly", .bool true)])]).toArray)]
  ++ account.toList.map (("serviceAccountName", .str ·))

def appLabel : String := "ele.app"
def revLabel : String := "ele.rev"

def object (api kind : String) (name : String × String) (labels : List (String × String)) (rest : List (String × Json)) : Json :=
  Json.mkObj <| [("apiVersion", .str api), ("kind", .str kind),
    ("metadata", Json.mkObj [(name.1, .str name.2), ("labels", Json.mkObj (labels.map fun (k, v) => (k, .str v)))])] ++ rest

def App.pod (a : App) : Json :=
  object "v1" "Pod" ("generateName", a.name ++ "-") [(appLabel, a.name), (revLabel, a.rev)] [("spec", a.spec.json)]

/-- The app itself, as the cluster keeps it. -/
def App.record (a : App) : Json :=
  object "v1" "ConfigMap" ("name", a.name) [(appLabel, a.name)] [("data", Json.mkObj [("app", .str (toJson a).compress)])]

/-- The Services in front of it. One that is called at several ports is one Service. -/
def App.services (a : App) : List Json := (a.serves.map (·.service)).eraseDups.map fun service =>
  object "v1" "Service" ("name", service) [(appLabel, a.name)] [("spec", Json.mkObj [
    ("selector", Json.mkObj [(appLabel, .str a.name)]),
    ("ports", .arr ((a.serves.filter (·.service == service)).map fun s => Json.mkObj [
      ("name", .str s!"p{s.port}"), ("port", toJson s.port), ("targetPort", toJson s.inner)]).toArray)])]

/-! ## Reading the cluster -/

/-- A pod's name, for asking, and its uid, which no other pod ever has. -/
structure Ref where
  name : String
  uid  : String
  deriving Repr, BEq, DecidableEq, Inhabited

def path (j : Json) : List String → Except String Json
  | [] => .ok j
  | k :: ks => do path (← j.getObjVal? k) ks

def str? (j : Json) (p : List String) : Option String := ((path j p).bind Json.getStr?).toOption

/-- `2026-12-30T02:14:30Z` in seconds since 1970. -/
def seconds? (s : String) : Option Int :=
  (Std.Time.PlainDateTime.parse (s.dropEnd 1).toString).toOption.map fun t => t.toWallTime.toSeconds.toInt

/-- `now` is in seconds since 1970, by this machine's clock. A pod serves once
it has been ready for `steady` seconds. -/
def phaseOf (now : Int) (steady : Nat) (j : Json) : Phase :=
  let conditions := (((path j ["status", "conditions"]).bind Json.getArr?).toOption.getD #[]).toList
  match str? j ["status", "phase"] with
  | some "Succeeded" | some "Failed" => .over
  | _ =>
    if conditions.any fun c => str? c ["type"] == some "Ready" && str? c ["status"] == some "True" &&
        ((str? c ["lastTransitionTime"]).bind seconds?).any (· + steady ≤ now) then .ready else .starting

/-- A pod, unless it has been told to stop: then it no longer counts. -/
def readPod (now : Int) (steady : Nat) (j : Json) : Except String (Option (Pod Ref)) := do
  if (path j ["metadata", "deletionTimestamp"]).toOption.isSome then return none
  let some name := str? j ["metadata", "name"] | throw "a pod with no name"
  let some uid := str? j ["metadata", "uid"] | throw "a pod with no uid"
  return some { id := { name, uid }, rev := (str? j ["metadata", "labels", revLabel]).getD "", phase := phaseOf now steady j }

/-- The app called `name` and its pods, from the list that `kubectl` prints. -/
def readList (now : Int) (name : String) (j : Json) : Except String (App × List (Pod Ref)) := do
  let items := (← (← j.getObjVal? "items").getArr?).toList
  let ofKind k := items.filter fun i => str? i ["kind"] == some k
  let some record := (ofKind "ConfigMap").find? fun c => str? c ["metadata", "name"] == some name
    | throw s!"no app called {name}"
  let some text := str? record ["data", "app"] | throw s!"the record of {name} has no app"
  let app : App ← Lean.fromJson? (← Json.parse text)
  unless app.name == name do throw s!"the record of {name} is of {app.name}"
  return (app, (← (ofKind "Pod").mapM (readPod now app.steady)).filterMap id)

section Examples
private def pod (uid status more : String) : String :=
  "{\"kind\":\"Pod\",\"metadata\":{\"name\":\"p" ++ uid ++ "\",\"uid\":\"" ++ uid ++ "\",\"labels\":{\"ele.rev\":\"r\"}" ++ more ++
    "},\"status\":" ++ status ++ "}"
private def ready (since : String) : String :=
  "{\"phase\":\"Running\",\"conditions\":[{\"type\":\"Ready\",\"status\":\"True\",\"lastTransitionTime\":\"" ++ since ++ "\"}]}"
private def seen (items : List String) : Except String (List (String × Phase)) := do
  let app : App := { name := "a", image := "i", replicas := 2 }
  let (a, pods) ← readList 100 "a" (← Json.parse ("{\"items\":[" ++ ",".intercalate ((app.record.setObjVal! "kind" (.str "ConfigMap")).compress :: items) ++ "]}"))
  unless a == app do throw "another app"
  return pods.map fun p => (p.id.uid, p.phase)

#guard seconds? "2026-12-30T02:14:30Z" == some 1798596870
-- It is second 100.
#guard (seen [pod "1" (ready "1970-01-01T00:01:35Z") "", pod "0" (ready "1970-01-01T00:01:36Z") "", pod "2" "{\"phase\":\"Pending\"}" "", pod "3" "{\"phase\":\"Failed\"}" "",
  pod "4" (ready "1970-01-01T00:00:01Z") ",\"deletionTimestamp\":\"2026-12-30T00:00:00Z\""]).toOption == some [("1", .ready), ("0", .starting), ("2", .starting), ("3", .over)]
#guard !(readList 100 "b" (Json.mkObj [("items", .arr #[])])).toBool
end Examples

/-! ## Speaking to it -/

/-- Where the cluster is. -/
structure Site where
  kubectl   : String := "kubectl"
  /-- The kind cluster's name, or `none` inside of it. -/
  kind      : Option String := some "ele"
  /-- All that is made here is in this namespace. -/
  namespace_ : String := "ele"

def inPod : IO Bool := return (← IO.getEnv "KUBERNETES_SERVICE_HOST").isSome

/-- The keeper's own `kubectl`, in its image. -/
def packedKubectl : String := "/kubectl"

/-- Where a pod's own settings for `kubectl` are written: only `/tmp` can be. -/
def podConfig : String := "/tmp/kubeconfig"

/-- How a pod with an account speaks to its cluster. The token is read from
its file each time, since the cluster changes it now and then. -/
def writePodConfig : IO Unit := do
  let get (k : String) : IO String := do
    let some v := ← IO.getEnv k | throw <| IO.userError s!"{k} is not set"
    return v
  let there := "/var/run/secrets/kubernetes.io/serviceaccount/"
  let named (name kind : String) (j : Json) := (kind ++ "s", Json.arr #[Json.mkObj [("name", .str name), (kind, j)]])
  let host ← get "KUBERNETES_SERVICE_HOST"
  let host := if host.contains ':' then s!"[{host}]" else host
  IO.FS.writeFile podConfig <| Json.compress <| Json.mkObj [("apiVersion", .str "v1"), ("kind", .str "Config"),
    named "here" "cluster" (Json.mkObj [("server", .str s!"https://{host}:{← get "KUBERNETES_SERVICE_PORT"}"),
      ("certificate-authority", .str (there ++ "ca.crt"))]),
    named "me" "user" (Json.mkObj [("tokenFile", .str (there ++ "token"))]),
    named "here" "context" (Json.mkObj [("cluster", .str "here"), ("user", .str "me")]),
    ("current-context", .str "here")]

def Site.fromEnv : IO Site := do
  if ← inPod then
    writePodConfig
    return { kubectl := packedKubectl, kind := none }
  return { kubectl := (← IO.getEnv "ELE_KUBECTL").getD "kubectl", kind := some ((← IO.getEnv "ELE_CLUSTER").getD "ele") }

def Site.args (s : Site) (args : List String) : List String :=
  (s.kind.toList.map fun k => "--context=kind-" ++ k) ++
    ["--namespace=" ++ s.namespace_, "--request-timeout=5s"] ++
    (if s.kind.isNone then ["--kubeconfig=" ++ podConfig, "--cache-dir=/tmp/kubectl"] else []) ++ args

/-- Outside a pod, every command names the local cluster. -/
theorem Site.args_local (s : Site) (k : String) (h : s.kind = some k) (args : List String) :
    (s.args args).head? = some ("--context=kind-" ++ k) := by simp [Site.args, h]

def Site.call (s : Site) (args : List String) (input : Option String := none) : IO (Except String String) := do
  try
    let r ← IO.Process.output { cmd := s.kubectl, args := (s.args args).toArray } input
    if r.exitCode == 0 then return .ok r.stdout
    -- The last line says what went wrong, unless `kubectl` itself broke down.
    let lines := r.stderr.trimAscii.toString.splitOn "\n"
    let line := (lines.find? (·.startsWith "panic:")).getD lines.getLast!
    return .error (if line.isEmpty then s!"kubectl: exit code {r.exitCode}" else (line.take 300).toString)
  catch e => return .error (toString e)

def Site.apply (s : Site) (j : Json) : IO (Except String String) := s.call ["apply", "-f", "-"] (some j.compress)

def has (s part : String) : Bool := (s.splitOn part).length > 1

/-- Delete this very pod: if the name has passed to another, that one stays.
A pod that is gone already is as good as deleted. -/
def Site.deletePod (s : Site) (r : Ref) : IO (Except String Unit) := do
  let how := Json.mkObj [("apiVersion", .str "v1"), ("kind", .str "DeleteOptions"),
    ("preconditions", Json.mkObj [("uid", .str r.uid)])]
  match ← s.call ["delete", "--raw", s!"/api/v1/namespaces/{s.namespace_}/pods/{r.name}", "-f", "-"] (some how.compress) with
  | .ok _ => return .ok ()
  | .error e => return if has e "NotFound" || has e "not found" || has e "Conflict" then .ok () else .error e

/-- Perform `Fleet` for the app called `name`. `last` is the app as it was at
the last look, and is what `create` starts. -/
def io (s : Site) (name : String) (last : IO.Ref (Option App)) : (o : (Fleet Ref).Op) → IO ((Fleet Ref).Ret o)
  | .look => do
    let text ← s.call ["get", "configmaps,pods", "-l", s!"{appLabel}={name}", "-o", "json"]
    match text.bind Json.parse |>.bind (readList (← Sandbox.nowSeconds) name) with
    | .error e => return .error e
    | .ok (app, pods) => last.set (some app); return .ok (app.want, pods)
  | .delete r => s.deletePod r
  | .create rev => do
    let some app := ← last.get | return .error "nothing was looked at yet"
    unless app.rev == rev do return .error s!"revision {rev} is not the one last seen"
    return (← s.call ["create", "-f", "-"] (some app.pod.compress)).map fun _ => ()

/-- Look after the app called `name`, for as long as this runs. -/
def keepRunning (s : Site) (name : String) (beat : Nat := 1000) : IO Unit := do
  let ex := Exec.cons (io s name (← IO.mkRef none)) (Exec.cons Clock.io (Exec.cons Log.io Exec.nil))
  -- `keep` counts its rounds down, as a total function has to: these last for ever.
  discard <| Runtime.run (es := [Async, Fleet Ref, Clock, Log]) ex (Keep.keep beat (2 ^ 62)).lift

/-! ## Putting things there -/

def run (cmd : String) (args : List String) : IO String := do
  let r ← IO.Process.output { cmd, args := args.toArray }
  if r.exitCode != 0 then throw <| IO.userError s!"{cmd} {args.headD ""}: {(r.stderr.trimAscii.take 500).toString}"
  return r.stdout

def orThrow {α : Type} (r : Except String α) : IO α := match r with
  | .ok a => pure a
  | .error e => throw <| IO.userError e

/-- Copy an image from this machine's Docker to the cluster's nodes, unless
they have it. -/
def Site.load (s : Site) (image : String) : IO Unit := do
  let some cluster := s.kind | throw <| IO.userError "images are loaded from outside the cluster"
  let nodes := ((← run "kind" ["get", "nodes", "--name", cluster]).splitOn "\n").filter (!·.isEmpty)
  if nodes.isEmpty then throw <| IO.userError s!"there is no kind cluster called {cluster}: kind create cluster --name {cluster}"
  let there ← nodes.allM fun n =>
    return (← IO.Process.output { cmd := "docker", args := #["exec", n, "crictl", "inspecti", "-q", image] }).exitCode == 0
  if there then return
  IO.FS.withTempDir fun dir => do
    let file := (dir / "image.tar").toString
    -- Of an image for several kinds of machine only this one's is here, and `kind` would miss the others.
    let platform := (← run "docker" ["version", "--format", "{{.Server.Os}}/{{.Server.Arch}}"]).trimAscii.toString
    let one ← IO.Process.output { cmd := "docker", args := #["save", "--platform", platform, "-o", file, image] }
    if one.exitCode != 0 then discard <| run "docker" ["save", "-o", file, image]
    discard <| run "kind" ["load", "image-archive", file, "--name", cluster]

/-- The image of `gate`, made from the node's own `nft` and the libraries it needs. -/
def Site.makeGate (s : Site) : IO Unit := do
  let some cluster := s.kind | throw <| IO.userError "images are made outside the cluster"
  if (← IO.Process.output { cmd := "docker", args := #["image", "inspect", gateImage] }).exitCode == 0 then return
  let r ← IO.Process.output { cmd := "bash", args := #["-c", "set -o pipefail
    docker exec \"$1\" sh -c 'set -e; l=$(ldd /usr/sbin/nft); tar -chf - /usr/sbin/nft $(echo \"$l\" | grep -o \"/[^ ]*\")' |
      docker import --change 'ENTRYPOINT [\"/usr/sbin/nft\"]' - \"$2\"", "bash", cluster ++ "-control-plane", gateImage] }
  if r.exitCode != 0 then throw <| IO.userError s!"packing nft: {r.stderr.trimAscii}"

/-- Where these services are. An address that is not a single IPv4 one is refused: `gate` could not let it through. -/
def Site.find (s : Site) (services : List Served) : IO (List Reached) := services.mapM fun w => do
  let not {α : Type} (why : String) : IO α := throw <| IO.userError s!"the service {w.service}, in the namespace {s.namespace_}: {why}"
  let j ← match (← s.call ["get", "service", w.service, "-o", "json"]).bind Json.parse with
    | .ok j => pure j
    | .error e => not e
  let some address := str? j ["spec", "clusterIP"] | not "has no address"
  if (Std.Net.IPv4Addr.ofString address).isNone then not s!"has no IPv4 address of its own: {address}"
  let ports := (((path j ["spec", "ports"]).bind Json.getArr?).toOption.getD #[]).toList
  unless ports.any fun p => ((p.getObjVal? "port").bind Json.getNat?).toOption == some w.port &&
      (str? p ["protocol"]).getD "TCP" == "TCP" do not s!"has no TCP port {w.port}"
  return { name := w.name, address, port := w.port }

/-- Stop if one of these is not there. The secrets themselves are not printed, so this program does not have them. -/
def Site.lookFor (s : Site) (secrets : List Held) : IO Unit := do
  for h in secrets do
    let not {α : Type} (why : String) : IO α := throw <| IO.userError s!"the Secret {h.secret}, in the namespace {s.namespace_}: {why}"
    match ← s.call ["get", "secret", h.secret, "-o", "go-template={{range $k, $v := .data}}{{if $v}}{{$k}}{{\"\\n\"}}{{end}}{{end}}"] with
    | .ok keys => unless (keys.splitOn "\n").contains h.key do not s!"has no key {h.key}, or nothing under it"
    | .error e => not e

/-- Put the Services of an app there. One of that name that is not its own is left alone, and stops this: its callers
would be sent to this app. -/
def Site.front (s : Site) (app : App) : IO Unit := do
  for service in (app.serves.map (·.service)).eraseDups do
    let there ← orThrow (← s.call ["get", "service", service, "--ignore-not-found", "-o", "json"])
    unless there.trimAscii.isEmpty do
      let j ← orThrow (Json.parse there)
      unless str? j ["metadata", "labels", appLabel] == some app.name do
        throw <| IO.userError s!"the service {service}, in the namespace {s.namespace_}, is there already and is not {app.name}'s"
  for j in app.services do discard <| orThrow (← s.apply j)

def Site.prepare (s : Site) : IO Unit := do
  discard <| orThrow (← s.apply (object "v1" "Namespace" ("name", s.namespace_) [] []))

/-- Ask for `app`. Its image is on this machine. If nothing keeps it yet, that
is still to be started. -/
def Site.deploy (s : Site) (app : App) : IO Unit := do
  unless nameOk app.name do throw <| IO.userError s!"not a name for an app: {repr app.name}"
  s.load app.image
  if app.spec.first.any (·.image == gateImage) then
    s.makeGate
    s.load gateImage
  if app.spec.first.any (·.image == cutImage) then
    if (← IO.Process.output { cmd := "docker", args := #["image", "inspect", cutImage] }).exitCode != 0 then
      discard <| run "docker" ["pull", "--quiet", cutImage]
    s.load cutImage
  s.prepare
  for c in app.spec.claims do
    if let .error e ← s.call ["get", "persistentvolumeclaim", c] then
      throw <| IO.userError s!"the claim {c}, in the namespace {s.namespace_}: {e}"
  s.lookFor app.secrets
  s.front app
  discard <| orThrow (← s.apply app.record)

def keeperName (name : String) : String := "keep-" ++ name

/-- The keeper of one app, in the cluster: a StatefulSet of one, with an
account that may read this app's record, and read, make and delete pods in
this namespace. -/
def keeper (s : Site) (name image : String) (args : List String) : List Json :=
  let me := keeperName name
  let labels := [("ele.keeper", name)]
  let rule (what : String) (verbs : List String) (names : List String) := Json.mkObj <|
    [("apiGroups", toJson [""]), ("resources", toJson [what]), ("verbs", toJson verbs)] ++
      if names.isEmpty then [] else [("resourceNames", toJson names)]
  let spec : Spec := { main := { name := "keeper", image, args, env := [(insideVar, "1")], memoryMb := 512 } }
  [object "v1" "ServiceAccount" ("name", me) labels [],
   object "rbac.authorization.k8s.io/v1" "Role" ("name", me) labels
    [("rules", .arr #[rule "pods" ["get", "list", "create", "delete"] [], rule "configmaps" ["list"] []])],
   object "rbac.authorization.k8s.io/v1" "RoleBinding" ("name", me) labels
    [("roleRef", Json.mkObj [("apiGroup", .str "rbac.authorization.k8s.io"), ("kind", .str "Role"), ("name", .str me)]),
     ("subjects", .arr #[Json.mkObj [("kind", .str "ServiceAccount"), ("name", .str me), ("namespace", .str s.namespace_)]])],
   object "apps/v1" "StatefulSet" ("name", me) labels
    [("spec", Json.mkObj [
      ("replicas", toJson 1), ("serviceName", .str me),
      ("selector", Json.mkObj [("matchLabels", Json.mkObj (labels.map fun (k, v) => (k, .str v)))]),
      ("template", Json.mkObj [
        ("metadata", Json.mkObj [("labels", Json.mkObj (labels.map fun (k, v) => (k, .str v)))]),
        ("spec", spec.json (restart := "Always") (account := some me))])])]]

/-- Take an app away, its keeper first so that it does not bring the pods back. -/
def Site.remove (s : Site) (name : String) : IO Unit := do
  unless nameOk name do throw <| IO.userError s!"not a name for an app: {repr name}"
  discard <| orThrow (← s.call ["delete", "statefulsets,pods", "-l", s!"ele.keeper={name}", "--wait=true", "--timeout=30s"])
  discard <| orThrow (← s.call ["delete", "rolebindings,roles,serviceaccounts", "-l", s!"ele.keeper={name}"])
  discard <| orThrow (← s.call ["delete", "configmaps,pods,services", "-l", s!"{appLabel}={name}", "--wait=false"])

end Ele.Cluster
