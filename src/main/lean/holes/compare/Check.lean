import Lean
/-! Checks whole Lean files one after the other, in a process that has read Mathlib once.

`lean --run Check.lean Mathlib Aesop` reads the path of a file on each line of its input, and answers
each with one line of JSON: the errors, and the axioms of the theorem named `NAME` in `PATH NAME`.
The file must not have its own `import` lines. Runs under Lean 4.9 and under 4.36, so it keeps to what
both have. It has no time limit: `check.py` ends a process that takes too long. -/
open Lean Elab

def check (env : Environment) (path name : String) : IO Json := do
  -- Axioms are asked for by a command of our own at the end, whose message is the last.
  let src := (← IO.FS.readFile path) ++ s!"\n\n#print axioms {name}\n"
  let ctx := Parser.mkInputContext src "<answer>"
  let s ← IO.processCommands ctx {} (Command.mkState env {} {})
  let mut errors := #[]
  let mut last := ""
  for m in s.commandState.messages.toList do
    let text ← m.data.toString
    if m.severity matches .error then errors := errors.push s!"{m.pos.line}: {text}"
    last := text
  return Json.mkObj [("errors", toJson errors), ("axioms", toJson last)]

unsafe def main (mods : List String) : IO Unit := do
  initSearchPath (← findSysroot)
  enableInitializersExecution
  let ctx := Parser.mkInputContext ("\n".intercalate (mods.map ("import " ++ ·)) ++ "\n") "<imports>"
  let (header, _, msgs) ← Parser.parseHeader ctx
  let (env, msgs) ← processHeader header {} msgs ctx
  if msgs.hasErrors then throw (.userError s!"the imports failed: {← msgs.toList.mapM (·.data.toString)}")
  let out ← IO.getStdout
  out.putStrLn "ready"; out.flush
  let inp ← IO.getStdin
  repeat
    let l := ((← inp.getLine).splitOn "\n").headD ""
    if l.isEmpty then break
    match l.splitOn " " with
    | [path, name] =>
      let r ← try check env path name catch e => pure (Json.mkObj [("errors", toJson #[toString e]), ("axioms", "")])
      out.putStrLn r.compress; out.flush
    | _ => throw (.userError s!"not PATH NAME: {l}")
