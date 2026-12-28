import Lake
open Lake DSL System

/-! lmproof-kv: a KV cache that lives on an SSD, around lmproof's decoder.
The cache policy, the block picker and the store are each an argument, so ideas
can be tried one at a time. Core Lean, plus a small C file for positional reads
(`pread`), which Lean's file handles do not have. -/

package «lmproof-kv»

require lmproof from ".." / "lmproof"

/-- Positional file access. Compiled with the system C compiler, since the Lean
toolchain ships no libc headers (as `ele_curl` is). -/
target kv_file.o pkg : FilePath := do
  let oFile := pkg.buildDir / "c" / "kv_file.o"
  let srcJob ← inputTextFile <| pkg.dir / "c" / "kv_file.c"
  let weakArgs := #["-I", (← getLeanIncludeDir).toString]
  buildO oFile srcJob weakArgs #["-std=gnu11", "-O2", "-fPIC", "-U_FORTIFY_SOURCE"] "cc"

target libkvfile pkg : FilePath := do
  let o ← kv_file.o.fetch
  buildStaticLib (pkg.staticLibDir / nameToStaticLib "kvfile") #[o]

@[default_target]
lean_lib LMProofKv where
  globs := #[.andSubmodules `LMProofKv]
  moreLinkObjs := #[libkvfile]

/-- The stack on small random models, on disk and in memory; `--smol` runs
SmolLM2-135M (fetched by `../lmproof/scripts/fetch-smollm2.sh`). -/
@[default_target]
lean_exe «lmproof-kv-check» where
  root := `Main

/-- Replays the reads of a recorded run against the disk, and times them. -/
@[default_target]
lean_exe «lmproof-kv-replay» where
  root := `Replay

/-- This package's claims, each with its proof or its test. The commands come from
lmproof's `Ledger` library. -/
@[default_target]
lean_lib LMProofKvLedger
