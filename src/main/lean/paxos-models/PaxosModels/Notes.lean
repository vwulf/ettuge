import Ele.Journal
import Lean.Data.Json
import PaxosModels.Carrier

/-!
# Notes that outlive the program

What an agent must not forget is written to the drive before its answer leaves (`Ele.Journal`), so a program that is stopped at any moment and
started again goes on from there. The last entry is all that is read:

- `State.disk`, what the proof asks for (`Event.restart`);
- the number of the last turn and its answer. Whoever did not get the answer asks again, and gets the same one;
- how often the program has begun. It goes out with each answer, so that the carrier knows between which turns the agent stopped.

An answer that was written down and never left is, to the others, a message that was lost, and `agreement` allows for those. One that left and was
not written down would not be: that is why the order matters. `wrongOrder` is that mistake, for the tests.
-/

namespace PaxosModels

open Lean (Json ToJson FromJson toJson fromJson?)
open Ele (Journal)

instance : ToJson Disk where
  toJson d := .mkObj [("me", d.me), ("value", d.value), ("promised", d.promised), ("had", toJson d.had), ("ballot", d.ballot), ("knows", toJson d.knows)]
instance : FromJson Disk where
  fromJson? j := return { me := ← j.getObjValAs? _ "me", value := ← j.getObjValAs? _ "value", promised := ← j.getObjValAs? _ "promised",
                          had := ← j.getObjValAs? _ "had", ballot := ← j.getObjValAs? _ "ballot", knows := ← j.getObjValAs? _ "knows" }

/-- What is written down. -/
structure Note where
  /-- The run it is about. -/
  run : String
  /-- How often the program has begun since the run did. -/
  begun : Nat := 0
  /-- The last turn's number, and what was answered. -/
  turn : Nat := 0
  /-- `begun` as it was then. -/
  since : Nat := 0
  said : String := ""
  raw : String := ""
  disk : Disk
  deriving ToJson, FromJson, DecidableEq, Repr, Inhabited

def Note.bytes (n : Note) : ByteArray := (toJson n).compress.toUTF8

def Note.read (b : ByteArray) : Option Note := do
  let text ← String.fromUTF8? b
  (Json.parse text >>= fromJson?).toOption

#guard [({ run := "a \"run\"", begun := 2, turn := 7, said := "PROMISE 4 1 FIG", raw := "promise\n4", disk := { me := 5, value := "", promised := 4, had := some (1, "FIG"), ballot := 0, knows := none } } : Note),
  { run := "", disk := { me := 1, value := "MANGO", promised := 0, had := none, ballot := 7, knows := some "FIG" } }].all fun n => Note.read n.bytes == some n

/-- What an agent's program has in memory. -/
structure Mine where
  note : Note
  state : State

def Mine.fresh (run : String) (me : Nat) (value : String) : Mine :=
  let s : State := { me, value }
  { note := { run, disk := s.disk }, state := s }

/-- Go on from a note. It is itself written down, so that it is known how often the program has begun. -/
def Mine.again (n : Note) : Mine :=
  let s := n.disk.state
  { note := { n with begun := n.begun + 1, disk := s.disk }, state := s }

/-- Somebody has answered turn `turn`. -/
def Mine.answered (M : Mine) (turn : Nat) (heard : State) (said : Said) (raw : String) : Mine :=
  let s := heard.sent said
  { note := { M.note with turn, since := M.note.begun, said := if said == .unreadable then "" else said.text, raw, disk := s.disk }, state := s }

/-- The answer on the wire. -/
def Note.reply (n : Note) : Json := .mkObj [("said", n.said), ("raw", n.raw), ("turn", n.turn), ("begun", n.since)]

/-! ## One agent as a process -/

/-- An agent that follows the protocol, as a program of its own: a line `NUMBER EVENT` comes in and a `Note.reply` goes out. -/
def nodeLoop (me : Nat) (value : String) (path : System.FilePath) (wrongOrder : Bool) : IO Unit := do
  let (journal, entries) ← Journal.open path
  let M : Mine := match entries.getLast? >>= Note.read with
    | some n => .again n
    | none => .fresh "" me value
  let say := fun (x : String) => do let out ← IO.getStdout; out.putStrLn x; out.flush
  journal.add M.note.bytes
  say "ready"
  let stdin ← IO.getStdin
  let mut M := M
  repeat
    let line := (← stdin.getLine).trimAsciiEnd.toString
    if line == "" then break
    let number :: rest := line.splitOn " " | break
    let some number := number.toNat? | break
    if number > M.note.turn then
      let e := Event.read (" ".intercalate rest)
      let s := M.state.hear e
      M := M.answered number s (s.answer e) ""
      if wrongOrder then say M.note.reply.compress
      journal.add M.note.bytes
      if wrongOrder then continue
    say M.note.reply.compress

/-- Agent `me` as a process of `program`, which is killed now and then: right after it was asked something, a moment later, or after its answer. It is
started again each time, and asked again if the answer did not come. -/
def Agent.process (program : String) (me : Nat) (path : System.FilePath) (wrongOrder := false) (kills : IO.Ref Nat) (oneIn : Nat := 6) : IO (Agent × IO Unit) := do
  let start := do
    let child ← IO.Process.spawn { cmd := program, args := #["node", toString me, path.toString] ++ (if wrongOrder then #["--wrong-order"] else #[]),
                                   stdin := .piped, stdout := .piped }
    if (← child.stdout.getLine) != "ready\n" then throw (.userError s!"agent {me} has not begun")
    return child
  let child ← IO.mkRef (← start)
  let number ← IO.mkRef 0
  let begun ← IO.mkRef 0
  -- SIGKILL: the program can do nothing about it.
  let kill := do
    let c ← child.get
    c.kill
    discard <| c.wait
    kills.modify (· + 1)
    child.set (← start)
  let ask := fun (k : Nat) (line : String) => do
    let c ← child.get
    c.stdin.putStrLn s!"{k} {line}"
    c.stdin.flush
  let hear := fun (line : String) => do
    let k ← number.modifyGet fun k => (k + 1, k + 1)
    ask k line
    if (← IO.rand 1 oneIn) == 1 then
      IO.sleep (← IO.rand 0 3).toUInt32
      kill
      ask k line
    let c ← child.get
    let j ← IO.ofExcept (Json.parse (← c.stdout.getLine))
    begun.set (← IO.ofExcept (j.getObjValAs? Nat "begun"))
    if (← IO.rand 1 oneIn) == 1 then kill
    IO.ofExcept (j.getObjValAs? String "said")
  return ({ name := "process", hear, begun := some begun.get,
            ask := fun _ => do
              -- What it knows is in its notes.
              let some b := (Ele.Journal.entries (← IO.FS.readBinFile path)).1.getLast? | return ""
              return ((Note.read b).bind (·.disk.knows)).getD "UNKNOWN" },
          do let c ← child.get; c.kill; discard <| c.wait)

end PaxosModels
