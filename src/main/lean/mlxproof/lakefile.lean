import Lake
open Lake DSL System

/-! mlxproof: Apple's array library MLX from Lean, through its C API. Run `scripts/build-shim.sh` once first:
it fetches MLX and builds `.lake/shim/libmlxproof`, which every executable links against. Core Lean only. -/

package mlxproof

/-- Link flags for the shim, and where executables find it. It finds MLX itself. -/
def shimLinkArgs : Array String :=
  let shim := (__dir__ / ".lake" / "shim").toString
  if Platform.isOSX then
    -- The shim's Lean symbols come from the executable when it is loaded; `-u` keeps the one that no
    -- Lean code calls.
    #[s!"-L{shim}", "-lmlxproof", s!"-Wl,-rpath,{shim}", "-Wl,-u,_lean_mk_io_user_error"]
  else
    #[s!"-L{shim}", "-lmlxproof", s!"-Wl,-rpath,{shim}", "-Wl,--allow-shlib-undefined"]

@[default_target]
lean_lib MlxProof where
  globs := #[.andSubmodules `MlxProof]

/-- Each operation against its definition on lists, errors, and gradients. -/
@[default_target]
lean_exe «mlxproof-check» where
  root := `Main
  moreLinkArgs := shimLinkArgs
