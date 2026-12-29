import Lake
open Lake DSL System

/-! servesim: servers of a language model under traffic, in virtual time, as programs
on Ele. Core Lean. -/

package servesim

require ele from ".." / "ele"

@[default_target]
lean_lib ServeSim where
  globs := #[.andSubmodules `ServeSim]

/-- `check` compares the simulator with queueing theory and with timings of the real
model; `sweep` finds the load that each plan can take. -/
@[default_target]
lean_exe servesim where
  root := `Main

/-- This package's claims, each with its proof or its test. The commands come from
Ele's `Ledger` library. -/
@[default_target]
lean_lib ServeSimLedger
