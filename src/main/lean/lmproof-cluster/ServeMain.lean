import LMProofCluster.Server

/-!
# `lmproof-serve`

    lmproof-serve model --deploy NAME [--replicas N] [-- half]    SmolLM2 as the service `model`, on the cluster
    lmproof-serve here DIR PORT [half]                             the same on this machine, without a container
-/

open LMProofCluster

def main (args : List String) : IO UInt32 := do
  match args with
  | "model" :: as => runServer as
  | "here" :: dir :: port :: rest =>
    let some port := port.toNat? | IO.eprintln "PORT is a number"; return 2
    serveHere dir port.toUInt16 (rest == ["half"]); return 0
  | _ => IO.eprintln "lmproof-serve model --deploy NAME [--replicas N] [-- half] | here DIR PORT [half]"; return 2
