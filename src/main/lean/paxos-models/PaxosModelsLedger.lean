import Ledger

/-! The claims of this package in the stack's ledger, checked as it builds: [`../ledger`](../ledger). -/

area "paxos-models, small models told Paxos in words"

claim "Twelve agents that follow the protocol choose one value, and all name it, in every scene and in each of 300 orders of the messages" tested
    exe "paxos-models/paxos-models"
claim "If answers fail only in ways that the judge calls harmless, never are two values chosen, and nobody names a value that was not" tested
    exe "paxos-models/paxos-models"
claim "An agent that breaks one rule is found out, and nobody else is blamed" tested
    exe "paxos-models/paxos-models"
claim "Without a grave fault, at most one value is chosen" open "this is Paxos's own theorem; here only random runs were tried"
