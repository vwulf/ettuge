import Bhaskara
import Bhaskara.Math
import LeanTeX.Index

/-! Run after `lake build`, from the package directory:
`lake env lean scripts/math_index.lean`. Writes `math-index.js` for the
module pages (see `LeanTeX.Index`). -/

#math_index "Bhaskara" ["Bhaskara.Walkthrough", "Bhaskara.Math"] "math-index.js"
