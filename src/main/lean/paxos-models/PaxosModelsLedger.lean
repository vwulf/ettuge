import PaxosModels.Proof
import PaxosModels.Progress
import PaxosModels.Tiny
import PaxosModels.Log
import Ledger

/-! The claims of this package in the stack's ledger, checked as it builds: [`../ledger`](../ledger). -/

area "paxos-models, small models told Paxos in words"

claim "Twelve agents that follow the protocol choose one value, and all name it, in every scene and in each of 300 orders of the messages" tested
    exe "paxos-models/paxos-models"
claim "If answers fail only in ways that the judge calls harmless, never are two values chosen, and nobody names a value that was not" tested
    exe "paxos-models/paxos-models"
claim "An agent that breaks one rule is found out, and nobody else is blamed" tested
    exe "paxos-models/paxos-models"
claim "Two proposers that always interrupt each other get nothing chosen, in 20 rounds without a mistake or a lost message" tested
    exe "paxos-models/paxos-models"
claim "Agents that talk nonsense two times in five, behind the guard, never have two values chosen" tested
    exe "paxos-models/paxos-models"
claim "The notes and the message that a model is shown are enough to answer as the code does" tested
    exe "paxos-models/paxos-models"
claim "Twelve trained networks of 41 numbers each reach consensus in every scene, in 100 orders of the messages each" tested
    exe "paxos-models/paxos-models"
claim "Agents that stop at random and begin again with their notes reach consensus in each of 1,000 runs" tested
    exe "paxos-models/paxos-models"
claim "Twelve processes that are killed at random, and write their notes before they answer, break no rule" tested
    step "paxos-models-check.yml" "Twelve processes, killed at random"
claim "Twelve pods on a cluster reach consensus with a model that follows the text, also when an acceptor's pod is taken away" tested
    step "paxos-models-check.yml" "Twelve pods on a cluster, one of them taken away in the middle"
claim "In a run without a grave fault two values are never chosen, for any numbers of proposers and acceptors, any loss or delay of messages, and agents that stop and begin again" proved
    PaxosModels.agreement PaxosModels.Inv.restart
claim "A value that is chosen is one that a proposer brought" proved PaxosModels.validity
claim "A value that is announced was chosen" proved PaxosModels.news_true
claim "A value that was chosen stays chosen" proved PaxosModels.stays
claim "What the code answers is never a fault, whatever its state" proved PaxosModels.code_sound
claim "Behind a guard that holds back grave faults, two values are never chosen, whatever the agents say" proved PaxosModels.guarded_agreement
claim "A trained network of 41 whole numbers answers as the protocol does, in every state with at most nine promises and nine acceptances" proved
    PaxosModels.Tiny.said_right
claim "Twelve such networks never choose two values, and nothing is held back" proved PaxosModels.Tiny.net_agreement
claim "A proposer whose exchange with a majority is not interrupted gets a value chosen, after any run without a grave fault" proved
    PaxosModels.exchange_chooses
claim "With random waiting, a run that chooses nothing had no round in which one proposer was first by itself" proved
    PaxosModels.lucky_chooses
claim "The share of the picks in which that happens n times is exactly the share for one round to the power n" proved PaxosModels.runs_unlucky
claim "That share is below 1 with two slots or more" proved PaxosModels.unlucky_lt
claim "So it falls below every bound" proved PaxosModels.surely
claim "What a run on a list of values does at one place is a run for one value" proved PaxosModels.Log.replay_on
claim "With one round of promises for the whole list, two values are never chosen for one place, for lists of any length and agents that stop and begin again" proved
    PaxosModels.Log.agreement
claim "A value that is chosen for a place is one that a proposer wanted there" proved PaxosModels.Log.validity
claim "Two agents that know the value of a place know the same" proved PaxosModels.Log.same_list
claim "Behind guards, two values are never chosen for one place of a list, whatever the agents say" proved PaxosModels.Log.guarded_agreement
claim "What the code for a list answers is never a fault, in any run" proved PaxosModels.Log.code_passes
claim "Twelve agents that follow the protocol for a list agree on all three values in every scene, in 100 orders of the messages each" tested
    exe "paxos-models/paxos-models"
claim "The networks of a real cluster deliver in time often enough for a round to be finished" open "an assumption about the network, and not about Paxos"
