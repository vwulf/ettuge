import ServeSim.Cluster

/-!
# Did the requests get what they were promised?
-/

namespace ServeSim

/-- Seconds to the first token, and milliseconds from each token to the next on average. -/
structure Promise where
  first : Float
  each : Float
  deriving Repr, Inhabited

def Outcome.wait (o : Outcome) : Float := (o.first - o.arrived).toFloat / 1e6

def Outcome.each (o : Outcome) : Float :=
  if o.got ≤ 1 then 0 else (o.last - o.first).toFloat / 1e3 / (o.got - 1).toFloat

def Outcome.keeps (p : Promise) (o : Outcome) : Bool := o.got > 0 && o.wait ≤ p.first && o.each ≤ p.each

/-- The share of requests that got it. The first requests met empty servers: this share of
them is left out. -/
def kept (p : Promise) (os : Array Outcome) (skip : Float := 0.1) : Float :=
  let os := os.extract (skip * os.size.toFloat).toUInt64.toNat os.size
  (os.filter (·.keeps p)).size.toFloat / (max 1 os.size).toFloat

def quantile (q : Float) (xs : Array Float) : Float :=
  let s := xs.qsort (· < ·)
  s[min (s.size - 1) (q * s.size.toFloat).toUInt64.toNat]?.getD 0

end ServeSim
