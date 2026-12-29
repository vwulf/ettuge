import Lake
open Lake DSL

/-! figures: the charts of the packages beside this one, drawn in Lean with LeanPlot.
A package of its own, so that the others do not depend on LeanPlot. -/

package figures

require LeanPlot from git
  "https://github.com/alok/LeanPlot" @ "bdacc90fe0479ed75216d5b18cecdaa2c81d52d8"

lean_lib Figures where
  globs := #[.andSubmodules `Figures]

/-- `figures` draws every chart from `data/` into its package. -/
@[default_target]
lean_exe figures where
  root := `Main
