import Lake
open Lake DSL System

/-! A Lean model of libtorch's Core ATen operations (roadmap track M), checked
against libtorch through torchproof.

`AtenModel` is the model: core Lean only, no libtorch and no Mathlib. The
`aten-model-check` executable runs every modelled operation and the libtorch
operation side by side on random inputs. Run
`../torchproof/scripts/build-shim.sh` (from `../torchproof`) once first. -/

package «aten-model»

require torchproof from ".." / "torchproof"

@[default_target]
lean_lib AtenModel

def shimLinkArgs : Array String :=
  let shim := (__dir__ / ".." / "torchproof" / ".lake" / "shim").toString
  if Platform.isOSX then
    -- The shim's Lean symbols resolve against the executable at load time;
    -- `-u` keeps the one Lean code never calls from being dead-stripped.
    #[s!"-L{shim}", "-ltorchproof", s!"-Wl,-rpath,{shim}", "-Wl,-u,_lean_mk_io_user_error"]
  else
    #[s!"-L{shim}", "-ltorchproof", s!"-Wl,-rpath,{shim}", "-Wl,--allow-shlib-undefined"]

/-- The differential tests: each modelled operation against libtorch. -/
@[default_target]
lean_exe «aten-model-check» where
  root := `Check
  moreLinkArgs := shimLinkArgs

/-- The commands of the stack's ledger (`../ledger`). -/
lean_lib Ledger where
  srcDir := ".." / "ledger"

/-- This package's claims, each with its proof or its test. -/
@[default_target]
lean_lib AtenModelLedger
