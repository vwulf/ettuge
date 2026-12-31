/-!
# Compiling Triton IR to a cubin, driven from Lean

`TileProof.TTIR` prints a kernel as Triton IR. Turning that into a cubin is
Triton's NVIDIA back end, which is C++: MLIR pass pipelines from Triton IR to
TritonGPU IR to the LLVM dialect, LLVM's O3 pipeline and NVPTX code generator,
then NVIDIA's `ptxas`. Triton's Python driver (`backends/nvidia/compiler.py`)
only decides which passes run, in what order and with what options, and calls
the C++ through its bindings. This module is that driver, for triton 3.9.0,
written in Lean:

* `ttirPipeline`, `ttgirPipeline`, `llirPipeline`: the pass pipelines of
  `make_ttir`, `make_ttgir` and `make_llir`, as textual MLIR pipelines, exactly
  as Triton's own pass managers print them (`get_pipeline_str`;
  `scripts/compile-compare.py` checks they still agree). Lean runs them with
  `triton-opt`, Triton's own tool, built from source
  (`scripts/build-triton-tools.sh`; the pip wheel leaves it out).
* the LLVM steps of `make_llir` and `make_ptx` (translate to LLVM IR, data
  layout, libdevice, O3, PTX), which Triton implements in C++ behind its
  bindings, run in `tileproof-llvm` (`native/tileproof-llvm.cpp`: those
  functions with the bindings taken off);
* `make_ptx`'s post-processing (PTX version, target, the debug flag) and
  `make_cubin`'s `ptxas` command line are here, in Lean.

The options are Triton's defaults for a CUDA target (`CUDAOptions`): 4 warps,
3 stages, 1 CTA, FP fusion on (Triton 3.9's default), FTZ in libdevice, the PTX
version from the `ptxas` release. Only capability 8.x is written out; others are
refused rather than guessed.

Core Lean only.
-/

namespace TileProof.Compile

/-- The options `make_ttgir`, `make_llir`, `make_ptx` and `make_cubin` read. -/
structure Options where
  capability : Nat := 80
  numWarps : Nat := 4
  numStages : Nat := 3
  numCtas : Nat := 1
  /-- `ptx_get_version` of the `ptxas` release, e.g. `88` for CUDA 12.9. -/
  ptxVersion : Nat
  fpFusion : Bool := true
  reflectFtz : Bool := true

/-- `ptx_get_version` in Triton's NVIDIA back end. -/
def ptxGetVersion (major minor : Nat) : Except String Nat :=
  if major == 12 then .ok (if minor < 6 then 80 + minor else 80 + minor - 1)
  else if major == 11 then .ok (70 + minor)
  else if major == 10 then .ok (63 + minor)
  else if major ≥ 13 then .ok (90 + (major - 13) * 10 + minor)
  else .error s!"cannot get the PTX version for CUDA {major}.{minor}"

/-- The CUDA release in `ptxas --version` output (`… release 12.9, V12.9.86`). -/
def cudaRelease (out : String) : Option (Nat × Nat) := do
  let rest ← (out.splitOn "release ")[1]?
  let ver := String.ofList ((rest.toList.takeWhile (· != ',')).filter (· != ' '))
  match ver.splitOn "." with
  | [a, b] => return (← String.toNat? a, ← String.toNat? b)
  | _ => none

/-- `sm_arch_from_capability`. -/
def smArch (cap : Nat) : String := s!"sm_{cap}{if cap ≥ 90 then "a" else ""}"

/-- `get_features`: LLVM knows PTX versions up to 9.0. -/
def features (o : Options) : String := s!"+ptx{min 90 o.ptxVersion}"

def canonicalize : String :=
  "canonicalize{cse-between-iterations=false    max-iterations=10 max-num-rewrites=-1 " ++
  "region-simplify=normal test-convergence=false top-down=true}"

def joinPasses (ps : List String) : String := "any(" ++ ",".intercalate ps ++ ")"

/-- `make_ttir`. -/
def ttirPipeline : String := joinPasses [
  "inline{default-pipeline=canonicalize inlining-threshold=4294967295 max-iterations=4 }",
  "triton-rewrite-tensor-descriptor-to-pointer",
  canonicalize, "triton-combine", "triton-reorder-broadcast", "cse", "symbol-dce",
  "triton-loop-unroll"]

def remat : String := "tritongpu-remove-layout-conversions{disable-remat-splitting=false}"

/-- `make_ttgir`, for capability 8.x (the branch `capability // 10 in [8, 9]`
and the `prefetch` of `capability // 10 == 8`). -/
def ttgirPipeline (o : Options) : Except String String := do
  if o.capability / 10 != 8 then
    throw s!"only capability 8.x is written out, not {o.capability}"
  let cap := o.capability
  let hoist := if cap ≥ 80 then "true" else "false"
  return joinPasses [
    s!"convert-triton-to-tritongpu\{enable-source-remat=false num-ctas={o.numCtas} " ++
      s!"num-warps={o.numWarps} target=cuda:{cap} threads-per-warp=32}",
    "tritongpu-coalesce",
    s!"tritongpu-F32DotTC\{emu-tf32={if cap / 10 ≥ 8 then "true" else "false"}}",
    "triton-nvidia-gpu-assign-cga-layouts", remat,
    "triton-nvidia-gpu-optimize-cta-locality", remat,
    "tritongpu-optimize-thread-locality", "tritongpu-accelerate-matmul",
    "triton-nvidia-check-matmul-two-cta", remat,
    s!"tritongpu-optimize-dot-operands\{hoist-layout-conversion={hoist}}",
    "triton-nvidia-optimize-descriptor-encoding", "triton-loop-aware-cse",
    -- capability // 10 in [8, 9]
    "tritongpu-fuse-nested-loops", canonicalize, "triton-licm", canonicalize,
    "tritongpu-combine-tensor-select-and-if",
    s!"nvgpu-warp-specialization\{dump-intermediate-steps=false num-stages={o.numStages}}",
    s!"tritongpu-assign-latencies\{num-stages={o.numStages}}",
    "tritongpu-schedule-loops",
    s!"tritongpu-pipeline\{dump-intermediate-steps=false num-stages={o.numStages}}",
    canonicalize, "triton-loop-aware-cse",
    -- capability // 10 == 8
    "tritongpu-prefetch",
    s!"tritongpu-optimize-dot-operands\{hoist-layout-conversion={hoist}}",
    "tritongpu-coalesce-async-copy", "triton-nvidia-optimize-tmem-layouts",
    "triton-nvidia-tmem-load-reduce", remat, "triton-nvidia-interleave-tmem",
    "tritongpu-reduce-data-duplication", "tritongpu-reorder-instructions",
    "triton-loop-aware-cse", "symbol-dce",
    s!"triton-nvidia-gpu-fence-insertion\{compute-capability={cap}}",
    "triton-nvidia-mma-lowering",
    s!"triton-nvidia-gpu-hoist-mbarrier-lifecycle\{compute-capability={cap}}",
    "sccp", "cse", canonicalize]

/-- `make_llir`'s MLIR passes (no sanitizers, line info on). -/
def llirPipeline (o : Options) : String :=
  let cp := s!"compute-capability={o.capability} ptx-version={o.ptxVersion}"
  joinPasses [
    "tritongpu-combine-tensor-select-and-if",
    "tritongpu-allocate-warp-groups{instrumented=false}",
    "convert-scf-to-cf{allow-pattern-rollback=true}", "gluon-inline",
    s!"allocate-shared-memory-nv\{{cp}}", "triton-tensor-memory-allocation",
    s!"triton-nvidia-gpu-proxy-fence-insertion\{compute-capability={o.capability}}",
    "triton-nvidia-gpu-tmem-barrier-insertion",
    s!"triton-nvidia-gpu-membar\{{cp}}",
    "triton-nvidia-gpu-tmem-wait-insertion",
    "triton-nvidia-gpu-cluster-barrier-mbar-allocator",
    "tritongpu-global-scratch-memory-allocation",
    s!"convert-triton-gpu-to-llvm\{{cp}}",
    s!"initialize-ws-cluster-barriers\{{cp}}",
    "llvm.func(canonicalize-llvm-ir)", "cse", "convert-warp-specialize-to-llvm",
    "convert-nv-gpu-to-llvm", canonicalize, "cse", "symbol-dce", "convert-nvvm-to-llvm",
    "enable-line-info"]

/-- `any(p₁,…)` as `triton-opt --pass-pipeline` takes it, on the module. -/
def forTritonOpt (p : String) : String :=
  "builtin.module(" ++ String.ofList ((p.toList.drop 4).dropLast) ++ ")"

/-- Remove `,\s*debug` and `debug,\s*`, as `make_ptx` does. -/
def dropDebugFlag (s : String) : String := Id.run do
  let cs := s.toList.toArray
  let mut out : Array Char := #[]
  let mut i := 0
  let isWs (c : Char) := c == ' ' || c == '\t' || c == '\n' || c == '\r'
  let matchAt (j : Nat) (w : String) : Bool :=
    (w.toList.zipIdx).all fun (c, k) => cs[j + k]? == some c
  while i < cs.size do
    -- `,\s*debug`
    if cs[i]! == ',' then
      let mut j := i + 1
      while j < cs.size && isWs cs[j]! do j := j + 1
      if matchAt j "debug" then
        i := j + 5
        continue
    -- `debug,\s*`
    if matchAt i "debug," then
      let mut j := i + 6
      while j < cs.size && isWs cs[j]! do j := j + 1
      i := j
      continue
    out := out.push cs[i]!
    i := i + 1
  return String.ofList out.toList

/-- `make_ptx`'s post-processing: the PTX version and target ptxas should see,
and no debug flag. -/
def postProcessPtx (o : Options) (ptx : String) : String :=
  let ver := s!"{o.ptxVersion / 10}.{o.ptxVersion % 10}"
  let lines := ptx.splitOn "\n" |>.map fun l =>
    if l.startsWith ".version " then s!".version {ver}"
    else if l.startsWith ".target sm_" then
      -- `.target sm_80` possibly followed by `, debug`
      let rest := String.ofList ((l.toList.drop ".target sm_".length).dropWhile Char.isDigit)
      s!".target sm_{o.capability}{rest}"
    else l
  dropDebugFlag ("\n".intercalate lines)

/-- The kernel's name: the one `.visible .entry`. -/
def entryName (ptx : String) : Except String String :=
  match ptx.splitOn ".visible .entry " with
  | [_, rest] => .ok (String.ofList (rest.toList.takeWhile fun c => c.isAlphanum || c == '_'))
  | parts => .error s!"expected one .visible .entry, found {parts.length - 1}"

/-- An integer module attribute, `ttg.shared = 8192 : i32`, of the LLVM-dialect
module (`src.get_int_attr` in `make_llir`). -/
def intAttr (mlir name : String) : Option Nat := do
  let rest ← (mlir.splitOn s!"{name} = ")[1]?
  String.toNat? (String.ofList (rest.toList.takeWhile Char.isDigit))

/-- Paths of the tools. -/
structure Tools where
  tritonOpt : String
  tileproofLlvm : String
  ptxas : String
  libdevice : String

def run (cmd : String) (args : Array String) : IO Unit := do
  let out ← IO.Process.output { cmd, args }
  if out.exitCode != 0 then
    throw <| IO.userError s!"{cmd} failed ({out.exitCode}):\n{out.stderr}"

/-- The options for the `ptxas` at hand. -/
def optionsFor (t : Tools) (capability : Nat := 80) : IO Options := do
  let out ← IO.Process.output { cmd := t.ptxas, args := #["--version"] }
  let some (maj, min) := cudaRelease out.stdout
    | throw <| IO.userError s!"cannot read the release from {t.ptxas} --version"
  match ptxGetVersion maj min with
  | .ok v => return { capability, ptxVersion := v }
  | .error e => throw <| IO.userError e

/-- What `make_llir` records about the compiled kernel. -/
structure Metadata where
  name : String
  numWarps : Nat
  shared : Nat
  globalScratchSize : Nat
  globalScratchAlign : Nat

def Metadata.json (m : Metadata) : String :=
  s!"\{\"name\": \"{m.name}\", \"num_warps\": {m.numWarps}, \"shared\": {m.shared}, " ++
  s!"\"global_scratch_size\": {m.globalScratchSize}, " ++
  s!"\"global_scratch_align\": {m.globalScratchAlign}}\n"

/-- Compile `src` (a `.ttir` file) to `out/NAME.{ttir,ttgir,llir.mlir,ll,ptx,cubin,json}`:
`make_ttir`, `make_ttgir`, `make_llir`, `make_ptx`, `make_cubin`. `NAME` is
`src`'s, or `stem` when given. -/
def compile (t : Tools) (o : Options) (src : System.FilePath) (out : System.FilePath)
    (stem : Option String := none) : IO Metadata := do
  IO.FS.createDirAll out
  let some stem := stem <|> src.fileStem | throw <| IO.userError s!"no file name in {src}"
  let f (ext : String) := (out / s!"{stem}.{ext}").toString
  let ttgir ← match ttgirPipeline o with
    | .ok p => pure p
    | .error e => throw <| IO.userError e
  -- Locations are printed at every stage, so line info keeps pointing at `src`.
  -- The Triton IR and TritonGPU IR between stages are printed in MLIR's
  -- generic form: the custom form of `scf.for` prints its `iter_args` with no
  -- locations, so parsing it again gives them positions in the printed file,
  -- and a loop-carried value's line info would differ from Triton's in-process
  -- pipeline (it did for `deltaCarry`). The generic form prints every block
  -- argument's location.
  let opt (input output pipeline : String) (generic : Bool) :=
    run t.tritonOpt (#[input, s!"--pass-pipeline={forTritonOpt pipeline}",
      "--mlir-print-debuginfo"] ++ (if generic then #["--mlir-print-op-generic"] else #[]) ++
      #["-o", output])
  opt src.toString (f "ttir") ttirPipeline true
  opt (f "ttir") (f "ttgir") ttgir true
  opt (f "ttgir") (f "llir.mlir") (llirPipeline o) false
  let llvmArgs := #[f "llir.mlir", s!"--proc={smArch o.capability}",
    s!"--features={features o}", s!"--capability={o.capability}",
    s!"--libdevice={t.libdevice}", s!"--llir={f "ll"}", s!"--ptx={f "raw.ptx"}"] ++
    (if o.fpFusion then #["--fp-fusion"] else #[]) ++
    (if o.reflectFtz then #["--reflect-ftz"] else #[])
  run t.tileproofLlvm llvmArgs
  let ptx := postProcessPtx o (← IO.FS.readFile (f "raw.ptx"))
  IO.FS.writeFile (f "ptx") ptx
  IO.FS.removeFile (f "raw.ptx")
  let name ← match entryName ptx with
    | .ok n => pure n
    | .error e => throw <| IO.userError e
  -- make_cubin: line info only, the register-allocation workaround for ptxas 13.
  run t.ptxas (#["-lineinfo"] ++ (if o.fpFusion then #[] else #["--fmad=false"]) ++
    #["-v", "--regAllocOptLevel=2", s!"--gpu-name={smArch o.capability}", f "ptx",
      "-o", f "cubin"])
  let llirMlir ← IO.FS.readFile (f "llir.mlir")
  let md : Metadata := {
    name
    numWarps := (intAttr llirMlir "\"ttg.total-num-warps\"").getD o.numWarps
    shared := (intAttr llirMlir "ttg.shared").getD 0
    globalScratchSize := (intAttr llirMlir "ttg.global_scratch_memory_size").getD 0
    globalScratchAlign := (intAttr llirMlir "ttg.global_scratch_memory_alignment").getD 1 }
  IO.FS.writeFile (f "json") md.json
  return md

end TileProof.Compile
