/-!
# Gate: which packets may leave a pod, and which may come in

A pod that may speak to one service has a packet filter in its own network, set
before the program starts and by another container (`Ele.Cluster`). These are its
rules. Everything that no rule takes is dropped.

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
  /-- The news that something could not be delivered, also because it was too long. -/
  undelivered : Bool := false

inductive Rule where
  | inner
  | toward (w : Way)
  | back (w : Way)
  | undelivered
  deriving Repr, BEq

def Rule.takes : Rule → Packet → Bool
  | .inner, p => p.inner
  | .toward w, p => p.tcp && p.dest == w.address && p.dport == w.port
  | .back w, p => p.tcp && p.source == w.address && p.sport == w.port
  | .undelivered, p => p.undelivered

def out (ways : List Way) : List Rule := .inner :: ways.map .toward
def into (ways : List Way) : List Rule := .inner :: .undelivered :: ways.map .back

def passes (rules : List Rule) (p : Packet) : Bool := rules.any (·.takes p)

/-- **What leaves the pod is TCP to one of the ways, at its port, and nothing else.** -/
theorem leaves (ways : List Way) (p : Packet) (h : p.inner = false) :
    passes (out ways) p = true ↔ ∃ w ∈ ways, p.tcp = true ∧ p.dest = w.address ∧ p.dport = w.port := by
  simp [passes, out, Rule.takes, h, and_assoc]

/-- **What comes in is from one of the ways**, or the news that something did not arrive. -/
theorem enters (ways : List Way) (p : Packet) (h : p.inner = false) (h' : p.undelivered = false) :
    passes (into ways) p = true ↔ ∃ w ∈ ways, p.tcp = true ∧ p.source = w.address ∧ p.sport = w.port := by
  simp [passes, into, Rule.takes, h, h', and_assoc]

/-- With no way, nothing leaves. -/
theorem leaves_none (p : Packet) (h : p.inner = false) : passes (out []) p = false := by
  simp [passes, out, Rule.takes, h]

def Rule.text (chain : String) : Rule → String
  | .inner => (if chain == "out" then "oifname" else "iifname") ++ " \"lo\" accept"
  | .toward w => s!"ip daddr {w.address} tcp dport {w.port} accept"
  | .back w => s!"ip saddr {w.address} tcp sport {w.port} accept"
  | .undelivered => "icmp type destination-unreachable accept"

/-- The rules as `nft` takes them, for IPv4 and IPv6 at once. It sets all of them or none, and wants the
line breaks. -/
def text (ways : List Way) : String :=
  let chain (name hook : String) (rules : List Rule) :=
    s!"chain {name} \{ type filter hook {hook} priority 0; policy drop; {String.join (rules.map fun r => r.text name ++ "; ")}}\n"
  "table inet ele {\n" ++ chain "out" "output" (out ways) ++ chain "in" "input" (into ways) ++ "}"

#guard text [⟨"10.96.1.2", 80⟩] ==
  "table inet ele {\nchain out { type filter hook output priority 0; policy drop; oifname \"lo\" accept; ip daddr 10.96.1.2 tcp dport 80 accept; }\n" ++
  "chain in { type filter hook input priority 0; policy drop; iifname \"lo\" accept; icmp type destination-unreachable accept; ip saddr 10.96.1.2 tcp sport 80 accept; }\n}"

end Ele.Gate
