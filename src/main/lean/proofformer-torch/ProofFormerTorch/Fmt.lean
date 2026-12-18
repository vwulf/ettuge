import ProofFormer.TensorSuite

/-! Formatting for the pages: values that should read the same on every machine. -/

namespace ProofFormer.TorchBackend.Fmt

/-- `x` to `d` significant digits, as text: `0.04103`, `2.222`, `1.5e-7`. -/
def sig (x : Float) (d : Nat := 4) : String := Id.run do
  if x == 0 then return "0"
  if x.isNaN then return "NaN"
  let sign := if x < 0 then "-" else ""
  let ax := Float.abs x
  let mut e := (Float.floor (Float.log10 ax)).toInt64.toInt
  let mut m := (Float.round (ax * Float.pow 10 (Float.ofInt ((d : Int) - 1 - e)))).toUInt64.toNat
  if m ≥ 10 ^ d then
    m := m / 10
    e := e + 1
  let digits := toString m
  if e < -4 || e ≥ (d : Int) + 2 then
    let rest := (digits.drop 1).toString
    return s!"{sign}{digits.take 1}{if rest.isEmpty then "" else "." ++ rest}e{e}"
  if e < 0 then
    return s!"{sign}0.{String.ofList (List.replicate ((-e).toNat - 1) '0')}{digits}"
  let intLen := e.toNat + 1
  if intLen ≥ d then
    return s!"{sign}{digits}{String.ofList (List.replicate (intLen - d) '0')}"
  return s!"{sign}{(digits.take intLen).toString}.{(digits.drop intLen).toString}"

/-- A rounding-level difference, reported by its order of magnitude only
(`"< 1e-14"`), so the text does not change with the machine's BLAS. Zero is
reported as `"0"`. -/
def order (x : Float) : String :=
  if x == 0 then "0" else
  let e := (Float.ceil (Float.log10 (Float.abs x))).toInt64.toInt
  s!"< 1e{e}"

end ProofFormer.TorchBackend.Fmt
