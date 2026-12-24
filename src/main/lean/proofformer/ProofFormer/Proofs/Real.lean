import Mathlib.Analysis.SpecialFunctions.Exp
import ProofFormer.Basic

/-! # The real exponential, for the softmax over `ℝ` -/

namespace ProofFormer

/-- `Real.exp` for the softmax over `ℝ`. -/
noncomputable instance : Exp ℝ := ⟨Real.exp⟩

end ProofFormer
