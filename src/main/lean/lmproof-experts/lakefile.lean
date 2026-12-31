import Lake
open Lake DSL System

/-! lmproof-experts: a mixture-of-experts model whose experts stay on the SSD. They are
read from the model's own files when a token needs them, and as many are kept in memory as
there is room for. The files, the pool and reading ahead are Ele's, the model is lmproof's,
and attention is run by lmproof-kv's C. Core Lean, plus C for the products. -/

package «lmproof-experts»

require «lmproof-kv» from ".." / "lmproof-kv"

/-- Products with weights as the file has them. No fused multiply-add: it would change the
last bit. -/
target experts_math.o pkg : FilePath := do
  let oFile := pkg.buildDir / "c" / "experts_math.o"
  let srcJob ← inputTextFile <| pkg.dir / "c" / "experts_math.c"
  let weakArgs := #["-I", (← getLeanIncludeDir).toString]
  buildO oFile srcJob weakArgs
    #["-std=gnu11", "-O3", "-ffp-contract=off", "-fPIC", "-U_FORTIFY_SOURCE", "-Wall"] "cc"

target libexpertsmath pkg : FilePath := do
  buildStaticLib (pkg.staticLibDir / nameToStaticLib "expertsmath") #[← experts_math.o.fetch]

@[default_target]
lean_lib LMProofExperts where
  globs := #[.andSubmodules `LMProofExperts]
  moreLinkObjs := #[libexpertsmath]

/-- Checks on small random models; `--olmoe` runs OLMoE (fetched by `scripts/fetch-olmoe.sh`). -/
@[default_target]
lean_exe «lmproof-experts-check» where
  root := `Main

/-- This package's claims, each with its proof or its test. The commands come from
lmproof's `Ledger` library. -/
@[default_target]
lean_lib LMProofExpertsLedger
