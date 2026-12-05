import MiniLean
import MiniLean.Math
import LeanTeX.Index

/-! Run after `lake build`, from the package directory:
`lake env lean scripts/math_index.lean`. Writes two files for the module pages:

* `math-index.js`: MiniLean's own Lean code (the checker), each declaration
  as mathematics (see `LeanTeX.Index`);
* `mini-math-index.js`: the declarations MiniLean checked (`mini_def`,
  `mini_theorem`, `mini_inductive`), as `#mini_math` / `#mini_rules` show them. -/

#math_index "MiniLean" ["MiniLean.Checks", "MiniLean.Math", "MiniLean.Walkthrough",
  "MiniLean.StepByStep", "MiniLean.Challenge"] "math-index.js"

#mini_math_index "mini-math-index.js"
