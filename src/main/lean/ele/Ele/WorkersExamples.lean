import Ele.Workers

/-! `Ele.Workers` on small shell scripts, checked as this file compiles. -/

namespace Ele.Workers

/-- Runs a shell script as a worker: how it ended, and the lines it printed. -/
def sh (script input : String) (ms : Nat) : IO (Ended × Array String) := do
  let lines ← IO.mkRef #[]
  let e ← run "sh" #["-c", script] input (pure ms) fun l => lines.modify (·.push l)
  return (e, ← lines.get)

def expect [BEq α] [Repr α] (what : String) (got want : α) : IO Unit :=
  unless got == want do throw <| IO.userError s!"{what}: got {repr got}, wanted {repr want}"

#eval show IO Unit from do expect "a worker echoes its input" (← sh "cat" "a\nb\n" 10000) (.done, #["a", "b"])
#eval show IO Unit from do expect "a silent worker is killed, and its lines are kept" (← sh "echo a; sleep 30" "" 500) (.killed, #["a"])
#eval show IO Unit from do expect "so are its children" (← sh "echo a; (sleep 30; echo b) & wait" "" 500) (.killed, #["a"])
#eval show IO Unit from do expect "a crash gives its code" (← sh "echo a; exit 3" "" 10000) (.crashed 3, #["a"])
#eval show IO Unit from do expect "a worker may leave its input unread" (← sh "exit 0" ("".pushn 'x' 1000000) 10000) (.done, #[])
#eval show IO Unit from do
  -- More than a pipe holds, in both directions at once.
  let (e, ls) ← sh "cat" ("".intercalate ((List.range 40000).map fun i => s!"{i}\n")) 10000
  expect "a large input" (e, ls.size) (.done, 40000)

#eval show IO Unit from do
  let seen ← IO.mkRef (#[] : Array Nat)
  inParallel 3 (Array.range 100) fun i => seen.modify (·.push i)
  expect "every item once" ((← seen.get).qsort (· < ·)) (Array.range 100)

#eval show IO Unit from do
  let r ← (inParallel 3 (Array.range 100) fun i => do if i == 5 then throw <| IO.userError "five").toBaseIO
  expect "an error comes back" (match r with | .error e => toString e | .ok () => "") "five"

end Ele.Workers
