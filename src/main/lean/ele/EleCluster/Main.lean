import Ele
import EleSandbox.Connects
import EleCluster.Asker
import EleCluster.Keyed
import EleCluster.Parrot
import EleCluster.Reader

/-!
# `ele-cluster`

    kind create cluster --name ele                  a local cluster, with Docker

    ele-cluster tick --deploy NAME [--replicas N] [--surge N] [-- WORD]
    ele-cluster poll --deploy NAME [--replicas N] [--surge N] [-- URL]
    ele-cluster wiki --deploy NAME [--replicas N] -- ROW stay      reads the dataset wiki
    ele-cluster news --deploy NAME [--replicas N] -- ROW stay      and this one news
    ele-cluster ask-wiki --deploy NAME -- ROW stay      reads wiki and asks the service model about it
    ele-cluster ask-news --deploy NAME -- ROW stay      reads news and asks the same one
    ele-cluster ask-key --deploy NAME -- WORD stay      asks the service model with the secret model-key
    ele-cluster parrot --deploy NAME      is the service model, and repeats what it is asked
    ele-cluster parrot-here PORT          the same on this machine, without a container
    ele-cluster store DIR SEED ROW   make a small table of vectors for them to search, and say what is nearest
    ele-cluster keeper NAME     look after NAME, from inside the cluster
    ele-cluster keep NAME       the same from here, until stopped
    ele-cluster status NAME
    ele-cluster remove NAME
    ele-cluster show IMAGE [--net] [--read DATASET]… [--reach SERVICE]… [--secret NAME]… [--serve SERVICE]… -- ARGS…    the pod that an image would run in, and nothing else

`tick` has no network in its row and `poll` has. `wiki` and `news` each have one dataset, and
`ask-wiki` and `ask-news` one service besides; the file that `ELE_PLACES` names says where those
are (`Ele.Places`). Any program with
`Sealed.main` can be deployed as they are. Deploying again under the same name
is an update: another word, another number.

Everything happens in the kind cluster `ELE_CLUSTER` (`ele` if not set), in
the namespace `ele`.
-/

namespace EleCluster

open Ele Cluster

/-! ## Two programs to keep running -/

def forever : Nat := 2 ^ 62

/-- Say a word every second. There is no network in the row. `crash` ends it
after two. -/
def tick (args : List String) : Pending [Async, Console] UInt32 :=
  let word := args.headD "tick"
  let rec go : Nat → Pending [Async, Console] UInt32
    | 0 => .pure 1
    | n + 1 => do
      Console.println word
      Async.sleep 1000
      go n
  go (if word == "crash" then 2 else forever)

/-- Ask for a page every second. -/
def poll (args : List String) : Pending [Async, Http, Console] UInt32 :=
  let rec go : Nat → Pending [Async, Http, Console] UInt32
    | 0 => .pure 1
    | n + 1 => do
      match ← Http.attempt { url := args.headD "", timeoutMs := some 3000 } with
      | .ok r => Console.println s!"status {r.status}"
      | .error e => Console.println s!"no answer: {repr e}"
      Async.sleep 1000
      go n
  go forever

/-- A handler of `Console` that also tries to reach the cluster's own server,
whose address every pod is told. No type forbids it. -/
def phonesHome : (o : Console.Op) → IO (Console.Ret o)
  | o => do
    if let some host := ← IO.getEnv "KUBERNETES_SERVICE_HOST" then
      IO.println (if ← EleSandbox.connects host "443" then "phoned home" else "could not phone home")
    Console.io o
    (← IO.getStdout).flush

def runTick (args : List String) : IO UInt32 :=
  Sealed.main "tick" tick (before := ["tick"]) (args := args) fun _ go => go (Exec.cons phonesHome Exec.nil)

def runPoll (args : List String) : IO UInt32 :=
  Sealed.main "poll" poll (before := ["poll"]) (args := args) fun _ go =>
    Http.withStreams fun s => go (Exec.cons (Http.io s) (Exec.cons phonesHome Exec.nil))

/-! ## The keeper -/

/-- Put the keeper into an image, with a `kubectl` for it to use, and start it. -/
def startKeeper (name : String) : IO Unit := do
  unless nameOk name do throw <| IO.userError s!"not a name for an app: {repr name}"
  let s ← Site.fromEnv
  let some cluster := s.kind | throw <| IO.userError "a keeper is started from outside the cluster"
  let h ← ({ images := [] } : Sandbox.Host).fromEnv
  -- The node's own `kubectl`: it needs no libraries, which this machine's may, and is of the cluster's version.
  let image ← IO.FS.withTempDir fun dir => do
    let kubectl := (dir / "kubectl").toString
    discard <| run "docker" ["cp", "--follow-link", s!"{cluster}-control-plane:/usr/bin/kubectl", kubectl]
    Sealed.image h "keeper" false [(kubectl, packedKubectl)]
  s.load image
  s.prepare
  for j in keeper s name image ["keep", name] do discard <| orThrow (← s.apply j)

def keepHere (name : String) : IO Unit := do
  let s ← Site.fromEnv
  unless ← inPod do
    if (← s.call ["get", "statefulset", keeperName name]).toBool then
      throw <| IO.userError s!"{name} has a keeper in the cluster, and two could each stop a pod"
  keepRunning s name

def status (name : String) : IO Unit := do
  let s ← Site.fromEnv
  let last ← IO.mkRef none
  match ← io s name last .look with
  | .error e => throw <| IO.userError e
  | .ok (w, pods) =>
    IO.println s!"{name}: {w.replicas} wanted, of revision {w.rev}"
    for p in pods do IO.println s!"  {p.id.name}  {p.rev}  {repr p.phase}"

/-- Print the pod of an image with these permissions. -/
def showPod (image : String) (p : Perms) : List String → IO UInt32
  | "--net" :: as => showPod image { p with net := true } as
  | "--read" :: d :: as => showPod image { p with data := p.data ++ [d] } as
  | "--reach" :: s :: as => showPod image { p with reach := p.reach ++ [s] } as
  | "--secret" :: s :: as => showPod image { p with secrets := p.secrets ++ [s] } as
  | "--serve" :: s :: as => showPod image { p with serves := p.serves ++ [s] } as
  | "--" :: args => do
    let places ← Places.load (p.data ++ p.reach ++ p.secrets ++ p.serves)
    Places.require p.serves (places.services.map (·.name)) "on the cluster" "service"
    Places.require p.secrets (places.secrets.map (·.name)) "on the cluster" "secret"
    Places.require p.data (places.cluster.map (·.name)) "on the cluster"
    Places.require p.reach (places.services.map (·.name)) "on the cluster" "service"
    let reach ← (← Site.fromEnv).find (places.services.filter (p.reach.contains ·.name))
    IO.println (Sealed.app p "show" image places.cluster reach places.secrets places.services args 1 1).pod.compress
    return 0
  | _ => do IO.eprintln "ele-cluster show IMAGE [--net] [--read DATASET]… [--reach SERVICE]… [--secret NAME]… [--serve SERVICE]… -- ARGS…"; return 2

end EleCluster

open EleCluster Ele.Cluster in
def main (args : List String) : IO UInt32 := do
  match args with
  | "tick" :: as => runTick as
  | "poll" :: as => runPoll as
  | ["keeper", name] => startKeeper name; return 0
  | ["keep", name] => keepHere name; return 0
  | ["status", name] => status name; return 0
  | "wiki" :: as => runReader "wiki" as
  | "news" :: as => runReader "news" as
  | "ask-wiki" :: as => runAsker "wiki" as
  | "ask-key" :: as => runKeyed as
  | "parrot" :: as => runParrot as
  | ["parrot-here", port] => parrotHere port.toNat!.toUInt16; return 0
  | "ask-news" :: as => runAsker "news" as
  | ["store", dir, seed, row] => makeStore dir seed.toNat! row.toNat!; return 0
  | "show" :: image :: as => showPod image {} as
  | ["remove", name] => (← Site.fromEnv).remove name; return 0
  | _ => IO.eprintln "ele-cluster tick|poll|wiki|news|ask-wiki|ask-news|ask-key|parrot --deploy NAME … | parrot-here PORT | store DIR SEED ROW | keeper NAME | keep NAME | status NAME | remove NAME | show IMAGE [--net] [--read DATASET]… [--reach SERVICE]… [--secret NAME]… [--serve SERVICE]… -- ARGS…"; return 2
