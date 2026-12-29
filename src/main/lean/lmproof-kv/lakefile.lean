import Lake
open Lake DSL System

/-! lmproof-kv: a KV cache that lives on an SSD, around lmproof's decoder.
The cache policy, the block picker and the store are each an argument, so ideas
can be tried one at a time. The file, reading ahead and the pool in memory are
Ele's. Core Lean, plus C for the inner loops. -/

package «lmproof-kv»

require lmproof from ".." / "lmproof"

-- Ele without its copy of the ledger's commands: lmproof has them.
require ele from ".." / "ele" with (∅ : Lean.NameMap String).insert `ledger "off"

/-- The bytes of a record. Where its two loops land in memory changes a read by a tenth,
hence the alignment. Compiled with the system C compiler, since the Lean
toolchain ships no libc headers (as `ele_curl` is). -/
target kv_record.o pkg : FilePath := do
  let oFile := pkg.buildDir / "c" / "kv_record.o"
  let srcJob ← inputTextFile <| pkg.dir / "c" / "kv_record.c"
  let weakArgs := #["-I", (← getLeanIncludeDir).toString]
  buildO oFile srcJob weakArgs #["-std=gnu11", "-O2", "-falign-loops=64", "-fPIC", "-U_FORTIFY_SOURCE"] "cc"

/-- The decoder's inner loops. No fused multiply-add: it would change the last bit. -/
target kv_math.o pkg : FilePath := do
  let oFile := pkg.buildDir / "c" / "kv_math.o"
  let srcJob ← inputTextFile <| pkg.dir / "c" / "kv_math.c"
  let weakArgs := #["-I", (← getLeanIncludeDir).toString]
  buildO oFile srcJob weakArgs
    #["-std=gnu11", "-O3", "-ffp-contract=off", "-fPIC", "-U_FORTIFY_SOURCE"] "cc"

/-- The loops over many tokens at once. No fused multiply-add here either. -/
target kv_batch.o pkg : FilePath := do
  let oFile := pkg.buildDir / "c" / "kv_batch.o"
  let srcJob ← inputTextFile <| pkg.dir / "c" / "kv_batch.c"
  let weakArgs := #["-I", (← getLeanIncludeDir).toString]
  buildO oFile srcJob weakArgs
    #["-std=gnu11", "-O3", "-ffp-contract=off", "-fPIC", "-U_FORTIFY_SOURCE"] "cc"

target libkvmath pkg : FilePath := do
  buildStaticLib (pkg.staticLibDir / nameToStaticLib "kvmath") #[← kv_record.o.fetch, ← kv_math.o.fetch, ← kv_batch.o.fetch]

@[default_target]
lean_lib LMProofKv where
  globs := #[.andSubmodules `LMProofKv]
  moreLinkObjs := #[libkvmath]

/-- The stack on small random models, on disk and in memory; `--smol` runs
SmolLM2-135M (fetched by `../lmproof/scripts/fetch-smollm2.sh`). -/
@[default_target]
lean_exe «lmproof-kv-check» where
  root := `Main

/-- Replays the reads of a recorded run against the disk, and times them. -/
@[default_target]
lean_exe «lmproof-kv-replay» where
  root := `Replay

/-- Which pickers find a fact hidden in a long text (needs SmolLM2). -/
@[default_target]
lean_exe «lmproof-kv-recall» where
  root := `Recall

/-- A long prompt arriving while other texts are being written: how long they wait,
with the prompt read whole or in chunks (needs SmolLM2). -/
@[default_target]
lean_exe «lmproof-kv-serve» where
  root := `Serve

/-- SmolLM2-360M writes with guesses from SmolLM2-135M, checked several in a pass
(needs both). -/
@[default_target]
lean_exe «lmproof-kv-speculate» where
  root := `Speculate

/-- Several requests at once in one bounded memory, with shared beginnings (needs SmolLM2). -/
@[default_target]
lean_exe «lmproof-kv-engine» where
  root := `Engine

/-- This package's claims, each with its proof or its test. The commands come from
lmproof's `Ledger` library. -/
@[default_target]
lean_lib LMProofKvLedger
