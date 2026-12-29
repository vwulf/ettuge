/-!
# Worker processes with a time limit

For work that can hang, crash or eat memory, and that no fiber can stop from
inside: run it in another process that reads its jobs and prints a line per
event, and kill it when it stays silent too long. The caller decides what a
killed worker's unfinished jobs mean, and starts another for the rest.

Plain `IO`, with nothing proved: this is the boundary, not the model.
-/

namespace Ele.Workers

/-- How a worker ended. -/
inductive Ended where
  /-- It exited with code 0. -/
  | done
  /-- It was silent past its limit and was killed. -/
  | killed
  /-- It exited by itself with another code, or on a signal. -/
  | crashed (code : UInt32)
  deriving BEq, Repr

/-- Starts `cmd`, writes `input` to it and closes its input, and passes each line
it prints to `line`. `limit` is asked, while it runs, how many milliseconds it
may be silent, so a caller can allow more for a slow start than for a job.
Killing takes the worker's whole process group, so its own children go too.
`onKill` is run as well, for a worker that is not in the group: one in a container
(`Ele.Sandbox`), where `cmd` only passes the lines on. -/
def run (cmd : String) (args : Array String) (input : String) (limit : IO Nat) (line : String → IO Unit)
    (env : Array (String × Option String) := #[]) (cwd : Option System.FilePath := none)
    (onKill : IO Unit := pure ()) : IO Ended := do
  let child ← IO.Process.spawn {
    cmd, args, env, cwd, stdin := .piped, stdout := .piped, stderr := .inherit, setsid := true }
  let (stdin, child) ← child.takeStdin
  let last ← IO.mkRef (← IO.monoMsNow)
  let over ← IO.mkRef false
  let killed ← IO.mkRef false
  -- `Child.kill` should take the whole group, but in Lean 4.36 it takes only the
  -- child itself after `takeStdin`, so the group is also signalled by its number.
  let kill : BaseIO Unit := do
    let _ ← onKill.toBaseIO
    let _ ← (IO.Process.output { cmd := "sh", args := #["-c", s!"kill -TERM -{child.pid}"] }).toBaseIO
    let _ ← child.kill.toBaseIO
  let watch ← IO.asTask (prio := .dedicated) do
    while !(← over.get) do
      if (← IO.monoMsNow) > (← last.get) + (← limit) then
        killed.set true
        kill
        break
      IO.sleep 20
  -- Written beside the reading, so a worker that answers as it reads cannot block us.
  -- The handle closes when this task drops it. A worker may exit without reading it all.
  let _ ← IO.asTask (prio := .dedicated) do stdin.putStr input; stdin.flush
  try
    repeat
      let l ← child.stdout.getLine
      if l.isEmpty then break
      last.set (← IO.monoMsNow)
      line l.trimAsciiEnd.toString
  catch e => over.set true; kill; let _ ← child.wait; throw e
  let code ← child.wait
  over.set true
  let _ ← IO.wait watch
  if ← killed.get then return .killed
  return if code == 0 then .done else .crashed code

/-- Runs `f` on every item, `n` at a time, in the order given. If one throws, the
others finish what they are on and that error is thrown. -/
def inParallel (n : Nat) (items : Array α) (f : α → IO Unit) : IO Unit := do
  let next ← IO.mkRef 0
  let failed ← IO.mkRef false
  let worker : IO Unit := do
    repeat
      if ← failed.get then break
      let i ← next.modifyGet fun i => (i, i + 1)
      let some x := items[i]? | break
      try f x catch e => failed.set true; throw e
  let ts ← (List.range (max n 1)).mapM fun _ => IO.asTask (prio := .dedicated) worker
  let rs ← ts.mapM fun t => IO.wait t
  for r in rs do IO.ofExcept r

end Ele.Workers
