import Lake
open Lake DSL System

/-! Coursera coursework (math for ML, NLP) redone on libtorch through
torchproof, as literate pages whose checkpoints compare against the course's own
graders.

Run `../torchproof/scripts/build-shim.sh` from `../torchproof` first; it builds
the shim the library links against. The graders' expected values live in
`fixtures/*.json`, exported once by `fixtures/export.py`; nothing here runs
Python. -/

package «torchproof-course»

require torchproof from ".." / "torchproof"

/-- For the literate pages only (`lake query :literateHtml`); no module imports it. -/
require verso from git "https://github.com/leanprover/verso" @ "v4.36.0"

def shimLinkArgs : Array String :=
  let shim := (__dir__ / ".." / "torchproof" / ".lake" / "shim").toString
  if Platform.isOSX then
    -- The shim's Lean symbols resolve against the executable at load time;
    -- `-u` keeps the one Lean code never calls from being dead-stripped.
    #[s!"-L{shim}", "-ltorchproof", s!"-Wl,-rpath,{shim}", "-Wl,-u,_lean_mk_io_user_error"]
  else
    #[s!"-L{shim}", "-ltorchproof", s!"-Wl,-rpath,{shim}", "-Wl,--allow-shlib-undefined"]

/-- The small numpy-shaped layer the pages use: tensors as values, fixtures,
a CSV frame, numpy's random generator, metrics. Precompiled, so the pages run
it (and libtorch) natively while Lean elaborates them. -/
@[default_target]
lean_lib Course where
  globs := #[.andSubmodules `Course]
  precompileModules := true
  moreLinkArgs := shimLinkArgs

/-- The literate pages (Verso, `lake query :literateHtml`). Their checkpoints
are `#guard`s against the graders' values, computed by libtorch at build time. -/
@[default_target]
lean_lib CoursePages where
  globs := #[.andSubmodules `CoursePages]
