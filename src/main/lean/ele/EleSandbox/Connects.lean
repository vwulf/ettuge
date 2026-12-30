import Std.Async.TCP

namespace EleSandbox

open Std.Net in
/-- Whether a connection to `address` and `port` comes about in three seconds.
It needs nothing that is not in this program, so inside a container only the
network can be missing. -/
def connects (address port : String) : IO Bool := do
  let some addr := IPv4Addr.ofString address | throw <| IO.userError s!"{address} is not an address"
  let c ← Std.Async.TCP.Socket.Client.mk
  let t ← IO.asTask (prio := .dedicated) (c.connect (.v4 { addr, port := (port.toNat?.getD 0).toUInt16 })).block
  for _ in [0:300] do
    if ← IO.hasFinished t then return t.get matches .ok _
    IO.sleep 10
  return false

end EleSandbox
