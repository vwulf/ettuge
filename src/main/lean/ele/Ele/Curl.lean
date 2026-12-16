/-!
# Curl: the native HTTP transport

Lean's `Std` has an HTTP server but no HTTP client and no TLS, so Ele's
`Http.io` used to run the `curl` command for every request. This module binds
libcurl itself instead (`c/ele_curl.c`): one request is one `Transfer`, whose
body is read chunk by chunk, as the network delivers it.

libcurl is loaded at run time (`dlopen`), so building Ele needs no curl
headers, and `available` tells whether this machine has it. A transfer is
driven only when it is read: an unread stream is not read from the network
either.

These are `IO` primitives; programs reach them only through the `Http`
effect's real handler.
-/

namespace Ele.Curl

private opaque TransferPointed : NonemptyType

/-- One request in flight. Freed by `close`, or by the garbage collector. -/
def Transfer : Type := TransferPointed.type

instance : Nonempty Transfer := TransferPointed.property

/-- libcurl's version string. Fails when libcurl cannot be loaded. -/
@[extern "ele_curl_version"]
opaque version : IO String

/-- Start a request and wait for the final status and headers (informational
`1xx` answers are skipped). Transport failures (DNS, TLS, refused, timed out)
are raised as `IO` errors. `timeoutMs = 0` means no timeout. -/
@[extern "ele_curl_open"]
opaque start (method url : @& String) (headers : @& Array String) (body : @& ByteArray)
  (timeoutMs : UInt64) : IO Transfer

/-- The status code of the final response. -/
@[extern "ele_curl_status"]
opaque status (t : @& Transfer) : IO UInt32

/-- The response's header lines, `Name: value`, in the order they came. -/
@[extern "ele_curl_headers"]
opaque headerLines (t : @& Transfer) : IO (Array String)

/-- The next chunk of the body, at most `max` bytes (`0`: whatever has
arrived), waiting for the network if nothing has. Empty at the end of the
body. A transfer that fails part way raises an `IO` error. -/
@[extern "ele_curl_read"]
opaque read (t : @& Transfer) (max : USize := 0) : IO ByteArray

/-- Stop the transfer, whether or not its body was read, and free it.
Reading a closed transfer gives the end of the body. -/
@[extern "ele_curl_close"]
opaque close (t : @& Transfer) : IO Unit

/-- Whether libcurl can be loaded on this machine. -/
def available : IO Bool := do
  try let _ ← version; pure true catch _ => pure false

end Ele.Curl
