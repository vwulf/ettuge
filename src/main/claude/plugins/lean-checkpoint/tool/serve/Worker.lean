import Lean

/-!
# The Lean process behind `lean-checkpoint serve`

Run as `lake env lean --run Worker.lean <module>` in the file's workspace, so it is
the workspace's own Lean and sees its built imports. It reads one JSON request per
line and answers each with one line starting `@@LC `.

* `{"op": "seg", "i": n, "text": s}` elaborates `s` from the state after segment
  `n - 1` and keeps the state after it; states after `n` are dropped. Segment 0
  starts with the file's header (its imports).
* `{"op": "try", "i": n, "text": s}` elaborates `s` from the state after segment
  `n` and keeps nothing.
-/

open Lean Elab

def severityName : MessageSeverity → String
  | .information => "information" | .warning => "warning" | .error => "error"

def messagesJson (log : MessageLog) : IO Json := do
  let mut out := #[]
  for m in log.toList do
    if m.isSilent then continue
    out := out.push <| Json.mkObj [
      ("line", toJson m.pos.line),
      ("endLine", toJson (m.endPos.getD m.pos).line),
      ("severity", toJson (severityName m.severity)),
      ("text", toJson (← m.data.toString))]
  return Json.arr out

/-- The state after the imports, with the header's text. Lean runs a process's
imports with their initializers only once, so the first import is kept. -/
abbrev Imported := IO.Ref (Option (String × Command.State))

/-- Elaborate a file from its header. -/
def runHeader (mod : Name) (imported : Imported) (text : String) : IO Command.State := do
  let ctx := Parser.mkInputContext text "<live>"
  let (header, ps, msgs) ← Parser.parseHeader ctx
  let imports := toString (headerToImports header)
  let st ← match ← imported.get with
    | some (h, st) =>
      if h != imports then throw (IO.userError "the imports changed: restart `lean-checkpoint serve`")
      pure { st with messages := msgs }
    | none =>
      let (env, msgs) ← processHeader header {} msgs ctx (mainModule := mod)
      let st := Command.mkState env msgs {}
      if msgs.hasErrors then return st
      imported.set (some (imports, st))
      pure st
  return (← IO.processCommands ctx ps st).commandState

/-- Elaborate commands from a state. -/
def runFrom (st : Command.State) (text : String) : IO Command.State := do
  let ctx := Parser.mkInputContext text "<live>"
  return (← IO.processCommands ctx {} { st with messages := {}, infoState := {} }).commandState

def handle (mod : Name) (imported : Imported) (states : IO.Ref (Array Command.State)) (line : String) : IO Json := do
  let j ← IO.ofExcept (Json.parse line)
  let op ← IO.ofExcept (j.getObjValAs? String "op")
  let i ← IO.ofExcept (j.getObjValAs? Nat "i")
  let text ← IO.ofExcept (j.getObjValAs? String "text")
  let t0 ← IO.monoMsNow
  let ss ← states.get
  let st ← match op with
    | "try" =>
      let some st := ss[i]? | throw (IO.userError s!"segment {i} has not run")
      runFrom st text
    | "seg" =>
      let st ← if i == 0 then runHeader mod imported text else
        let some st := ss[i - 1]? | throw (IO.userError s!"segment {i - 1} has not run")
        runFrom st text
      states.set ((ss.extract 0 i).push st)
      pure st
    | _ => throw (IO.userError s!"unknown op {op}")
  let messages ← messagesJson st.messages
  return Json.mkObj [("ok", true), ("messages", messages), ("ms", toJson ((← IO.monoMsNow) - t0))]

partial def loop (mod : Name) (imported : Imported) (states : IO.Ref (Array Command.State)) : IO Unit := do
  let line ← (← IO.getStdin).getLine
  if line.isEmpty then return
  let r ← try handle mod imported states line catch e =>
    pure (Json.mkObj [("ok", false), ("error", toJson (toString e))])
  let out ← IO.getStdout
  out.putStrLn ("@@LC " ++ r.compress)
  out.flush
  loop mod imported states

unsafe def main (args : List String) : IO Unit := do
  enableInitializersExecution
  initSearchPath (← findSysroot)
  loop (args.headD "Live").toName (← IO.mkRef none) (← IO.mkRef #[])
