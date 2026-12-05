import NoMagic
import NoMagicCompile.Math
import LeanTeX.Index

/-! Run after `lake build`, from the package directory:
`lake env lean scripts/math_index.lean`. Writes `math-index.js` for the
module pages of the `NoMagic` library (see `LeanTeX.Index`). The stage pages
(`NoMagicCompile`) already show `#math` where they want it. -/

#math_index "NoMagic" [] "math-index.js"
