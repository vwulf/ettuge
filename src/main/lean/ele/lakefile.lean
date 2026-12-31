import Lake
open Lake DSL System

/-! Ele's Lake configuration. It was a `lakefile.toml` until Ele gained a
little C (`c/ele_curl.c`, the native HTTP transport over libcurl), which a
TOML configuration cannot build. -/

package ele where
  version := v!"0.1.0"

/-- The native HTTP transport: a small binding to libcurl, which it loads at
run time with `dlopen`, so no curl headers or link flags are needed. Compiled
with the system C compiler, since the Lean toolchain ships no libc headers. -/
target ele_curl.o pkg : FilePath := do
  let oFile := pkg.buildDir / "c" / "ele_curl.o"
  let srcJob ← inputTextFile <| pkg.dir / "c" / "ele_curl.c"
  let weakArgs := #["-I", (← getLeanIncludeDir).toString]
  buildO oFile srcJob weakArgs #["-std=gnu11", "-O2", "-fPIC", "-U_FORTIFY_SOURCE"] "cc"

/-- Files read and written at a position (`Ele.RandomAccess`), over the system's
own calls. Built as `ele_curl.o` is. -/
target ele_file.o pkg : FilePath := do
  let oFile := pkg.buildDir / "c" / "ele_file.o"
  let srcJob ← inputTextFile <| pkg.dir / "c" / "ele_file.c"
  let weakArgs := #["-I", (← getLeanIncludeDir).toString]
  buildO oFile srcJob weakArgs #["-std=gnu11", "-O2", "-fPIC", "-U_FORTIFY_SOURCE", "-Wall", "-Wextra", "-Wno-unused-parameter"] "cc"

/-- The dot product of 16-bit integers (`Ele.Vectors`). At `-O3` the compiler uses vector
instructions, those that every processor of the kind has. -/
target ele_dot.o pkg : FilePath := do
  let oFile := pkg.buildDir / "c" / "ele_dot.o"
  let srcJob ← inputTextFile <| pkg.dir / "c" / "ele_dot.c"
  let weakArgs := #["-I", (← getLeanIncludeDir).toString]
  buildO oFile srcJob weakArgs #["-std=gnu11", "-O3", "-fPIC", "-U_FORTIFY_SOURCE", "-Wall", "-Wextra", "-Wno-unused-parameter"] "cc"

/-- Metal through the Objective-C runtime's C functions, loaded at run time. -/
target ele_metal.o pkg : FilePath := do
  let oFile := pkg.buildDir / "c" / "ele_metal.o"
  let srcJob ← inputTextFile <| pkg.dir / "c" / "ele_metal.c"
  let weakArgs := #["-I", (← getLeanIncludeDir).toString]
  buildO oFile srcJob weakArgs #["-std=gnu11", "-O2", "-fPIC", "-U_FORTIFY_SOURCE", "-Wall", "-Wextra", "-Wno-unused-parameter"] "cc"

target libeledot pkg : FilePath := do
  let o ← ele_dot.o.fetch
  buildStaticLib (pkg.staticLibDir / nameToStaticLib "eledot") #[o]

target libelefile pkg : FilePath := do
  let o ← ele_file.o.fetch
  buildStaticLib (pkg.staticLibDir / nameToStaticLib "elefile") #[o]

target libelemetal pkg : FilePath := do
  let o ← ele_metal.o.fetch
  buildStaticLib (pkg.staticLibDir / nameToStaticLib "elemetal") #[o]

target libelecurl pkg : FilePath := do
  let o ← ele_curl.o.fetch
  buildStaticLib (pkg.staticLibDir / nameToStaticLib "elecurl") #[o]

-- A Kyo-inspired effect system, stepped through for understanding:
-- a total reference model first, performance later. Core Lean, plus the
-- libcurl binding above for real HTTP, the calls for files and one loop.
@[default_target]
lean_lib Ele where
  globs := #[.andSubmodules `Ele]
  moreLinkObjs := #[libelecurl, libelefile, libeledot, libelemetal]

-- The Gemini TTS tool, built on Ele.
@[default_target]
lean_lib EleTts where
  globs := #[.andSubmodules `EleTts]

-- GEMINI_API_KEY=… lake exe ele-tts script.txt out.wav [Speaker=Voice,Speaker=Voice]
@[default_target]
lean_exe «ele-tts» where
  root := `EleTts.Main

-- LLMs, tools and MCP, built on Ele: the base for ele-λ.
@[default_target]
lean_lib EleAi where
  globs := #[.andSubmodules `EleAi]

-- lake exe ele-ai ask "…" | lake exe ele-ai mcp-serve | lake exe ele-ai mcp-tools -- cmd args…
@[default_target]
lean_exe «ele-ai» where
  root := `EleAi.Main

-- ele-λ: λ-RLM (recursive long-context reasoning) on EleAi, seeded from kyo-lambda-rlm.
@[default_target]
lean_lib EleRlm where
  globs := #[.andSubmodules `EleRlm]

-- lake exe ele-rlm: hide a fact in a long log and find it with λ-RLM.
@[default_target]
lean_exe «ele-rlm» where
  root := `EleRlm.Main

-- YouTube and Spotify over Ele's streaming Http: paged APIs read as streams.
@[default_target]
lean_lib EleMedia where
  globs := #[.andSubmodules `EleMedia]

-- lake exe ele-media youtube … | spotify … | fetch URL | sse URL
@[default_target]
lean_exe «ele-media» where
  root := `EleMedia.Main

-- Code in containers: lake exe ele-sandbox run [--net] [--read DIR | --write DIR] -- cmd args… | selftest | quiet | web URL
@[default_target]
lean_lib EleSandbox where
  globs := #[.submodules `EleSandbox]

@[default_target]
lean_exe «ele-sandbox» where
  root := `EleSandbox.Main

-- Programs kept running on a local Kubernetes cluster: lake exe ele-cluster keep NAME | keeper NAME | status NAME | …
@[default_target]
lean_lib EleCluster where
  globs := #[.submodules `EleCluster]

@[default_target]
lean_exe «ele-cluster» where
  root := `EleCluster.Main

/- The commands of the stack's ledger (`../ledger`). A package that requires Ele and
gets them from elsewhere too leaves these out, with `(∅ : Lean.NameMap String).insert `ledger "off"`
after `with` in its `require`: Lake refuses a module that two packages build. -/
meta if get_config? ledger != some "off" then
lean_lib Ledger where
  srcDir := ".." / "ledger"

/-- This package's claims, each with its proof or its test. -/
@[default_target]
lean_lib EleLedger
