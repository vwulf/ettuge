/-!
# Gate: which packets may leave a pod, and which may come in

A pod that may speak to one service has a packet filter in its own network, set
before the program starts and by another container (`Ele.Cluster`). These are its
rules. Everything that no rule takes is dropped.

A pod that answers calls (`Ele.Serve`) may also be called at the ports it answers on, and send back.
That is not the whole of what it may do with such a port: a program can also start a connection *from* it, to anywhere.
So what leaves from there passes only if it does not start a connection, which TCP marks on the first packet.
`starts` proves that what a pod starts goes to its services, whoever may call it.

`leaves` and `enters` say what the rules together let through. They are about `Rule.takes`,
our reading of what each rule means. That `nft` and the kernel read `Rule.text` in the
same way is trusted, and tried by `EleCluster/check-services.sh`.

Taking the routes away instead looks simpler, and does not hold: a program with no rights
can bind a socket to a network interface, and Linux then sends to any address as if it
were next door. On our cluster it reached the node's API server and its kubelet.
-/

namespace Ele.Gate

/-- A service, as packets see it. -/
structure Way where
  address : String
  port    : Nat
  deriving Repr, BEq, DecidableEq

/-- What the rules look at. -/
structure Packet where
  /-- From this pod to itself. -/
  inner    : Bool := false
  tcp      : Bool := false
  source   : String := ""
  sport    : Nat := 0
  dest     : String := ""
  dport    : Nat := 0
  /-- The first packet of a connection: in TCP, SYN without ACK. -/
  starts   : Bool := false
  /-- The news that something could not be delivered, also because it was too long. -/
  undelivered : Bool := false

inductive Rule where
  | inner
  | toward (w : Way)
  | back (w : Way)
  | undelivered
  /-- A call, to a port that this pod answers on. -/
  | call (port : Nat)
  /-- What is sent back from there. -/
  | answer (port : Nat)
  deriving Repr, BEq

def Rule.takes : Rule → Packet → Bool
  | .inner, p => p.inner
  | .toward w, p => p.tcp && p.dest == w.address && p.dport == w.port
  | .back w, p => p.tcp && p.source == w.address && p.sport == w.port
  | .undelivered, p => p.undelivered
  | .call port, p => p.tcp && p.dport == port
  | .answer port, p => p.tcp && p.sport == port && !p.starts

/-- `ways` are the services it may speak to, and `ports` those it answers on. -/
def out (ways : List Way) (ports : List Nat) : List Rule := .inner :: (ways.map .toward ++ ports.map .answer)
def into (ways : List Way) (ports : List Nat) : List Rule := .inner :: .undelivered :: (ways.map .back ++ ports.map .call)

def passes (rules : List Rule) (p : Packet) : Bool := rules.any (·.takes p)

/-- **What leaves the pod is TCP to one of the ways, at its port, or an answer** from one of its own ports. -/
theorem leaves (ways : List Way) (ports : List Nat) (p : Packet) (h : p.inner = false) :
    passes (out ways ports) p = true ↔ (∃ w ∈ ways, p.tcp = true ∧ p.dest = w.address ∧ p.dport = w.port) ∨
      (p.sport ∈ ports ∧ p.tcp = true ∧ p.starts = false) := by
  simp only [passes, out, List.any_cons, List.any_append, List.any_map, Rule.takes, h, Bool.false_or, Bool.or_eq_true, List.any_eq_true,
    Function.comp_apply, Bool.and_eq_true, beq_iff_eq, Bool.not_eq_true', and_assoc]
  refine or_congr Iff.rfl ⟨fun ⟨q, hq, ht, e, hs⟩ => ⟨e ▸ hq, ht, hs⟩, fun ⟨hq, ht, hs⟩ => ⟨_, hq, ht, rfl, hs⟩⟩

/-- **Every connection that the pod starts is to one of the ways**, whichever ports it answers on. -/
theorem starts (ways : List Way) (ports : List Nat) (p : Packet) (h : p.inner = false) (h' : p.starts = true) :
    passes (out ways ports) p = true ↔ ∃ w ∈ ways, p.tcp = true ∧ p.dest = w.address ∧ p.dport = w.port := by
  simp [leaves ways ports p h, h']

/-- **What comes in is from one of the ways, or to a port that the pod answers on**, or the news that something did not arrive. -/
theorem enters (ways : List Way) (ports : List Nat) (p : Packet) (h : p.inner = false) (h' : p.undelivered = false) :
    passes (into ways ports) p = true ↔ (∃ w ∈ ways, p.tcp = true ∧ p.source = w.address ∧ p.sport = w.port) ∨
      (p.dport ∈ ports ∧ p.tcp = true) := by
  simp only [passes, into, List.any_cons, List.any_append, List.any_map, Rule.takes, h, h', Bool.false_or, Bool.or_eq_true, List.any_eq_true,
    Function.comp_apply, Bool.and_eq_true, beq_iff_eq, and_assoc]
  refine or_congr Iff.rfl ⟨fun ⟨q, hq, ht, e⟩ => ⟨e ▸ hq, ht⟩, fun ⟨hq, ht⟩ => ⟨_, hq, ht, rfl⟩⟩

/-- With no way and no port, nothing leaves. -/
theorem leaves_none (p : Packet) (h : p.inner = false) : passes (out [] []) p = false := by
  simp [passes, out, Rule.takes, h]

def Rule.text (chain : String) : Rule → String
  | .inner => (if chain == "out" then "oifname" else "iifname") ++ " \"lo\" accept"
  | .toward w => s!"ip daddr {w.address} tcp dport {w.port} accept"
  | .back w => s!"ip saddr {w.address} tcp sport {w.port} accept"
  | .undelivered => "icmp type destination-unreachable accept"
  | .call port => s!"tcp dport {port} accept"
  | .answer port => s!"tcp sport {port} tcp flags & (syn | ack) != syn accept"

/-- The rules as `nft` takes them, for IPv4 and IPv6 at once. It sets all of them or none, and wants the
line breaks. -/
def text (ways : List Way) (ports : List Nat) : String :=
  let chain (name hook : String) (rules : List Rule) :=
    s!"chain {name} \{ type filter hook {hook} priority 0; policy drop; {String.join (rules.map fun r => r.text name ++ "; ")}}\n"
  "table inet ele {\n" ++ chain "out" "output" (out ways ports) ++ chain "in" "input" (into ways ports) ++ "}"

#guard text [⟨"10.96.1.2", 80⟩] [] ==
  "table inet ele {\nchain out { type filter hook output priority 0; policy drop; oifname \"lo\" accept; ip daddr 10.96.1.2 tcp dport 80 accept; }\n" ++
  "chain in { type filter hook input priority 0; policy drop; iifname \"lo\" accept; icmp type destination-unreachable accept; ip saddr 10.96.1.2 tcp sport 80 accept; }\n}"

#guard text [] [8080] ==
  "table inet ele {\nchain out { type filter hook output priority 0; policy drop; oifname \"lo\" accept; tcp sport 8080 tcp flags & (syn | ack) != syn accept; }\n" ++
  "chain in { type filter hook input priority 0; policy drop; iifname \"lo\" accept; icmp type destination-unreachable accept; tcp dport 8080 accept; }\n}"

end Ele.Gate
