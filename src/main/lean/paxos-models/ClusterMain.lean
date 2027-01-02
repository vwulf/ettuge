import PaxosCluster.Network
import PaxosCluster.Pretend

/-!
# `paxos-cluster`

    paxos-cluster agent I --deploy agent-I                  agent I of the twelve, on the cluster
    paxos-cluster carrier --deploy carrier -- SCENES SEEDS [PAUSE]    who brings their messages, and plays the scenes
    paxos-cluster pretend --deploy model                    a model that is a program, to check the rest with

The first two ask for their services by name, so the file that `ELE_PLACES` names has to say where `model` and the agents are. `check-cluster.sh` does
all of it.
-/

open PaxosCluster

def main (args : List String) : IO UInt32 := do
  match args with
  | "agent" :: i :: rest => match i.toNat? with
    | some i => runNode i rest
    | none => IO.eprintln "I is a number"; return 2
  | "carrier" :: rest => runCarrier rest
  | "pretend" :: rest => runPretend rest
  | _ => IO.eprintln "paxos-cluster agent I --deploy agent-I | carrier --deploy carrier -- SCENES SEEDS [PAUSE] | pretend --deploy model"; return 2
