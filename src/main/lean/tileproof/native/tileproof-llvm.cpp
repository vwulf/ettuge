// tileproof-llvm: the LLVM half of Triton's NVIDIA back end, without Python.
//
//   tileproof-llvm IN.mlir --proc sm_80 --features +ptx88 --capability 80
//       [--fp-fusion] [--libdevice PATH] --llir OUT.ll --ptx OUT.ptx
//
// IN.mlir is a kernel after Triton's `make_llir` MLIR pipeline (run by
// triton-opt, driven from Lean: TileProof/Compile.lean). Triton's Python driver
// then calls a handful of C++ functions through its bindings
// (python/src/llvm.cc and third_party/nvidia/triton_nvidia.cc in Triton 3.9.0).
// This file is those functions with the bindings taken off, called in the order
// `make_llir` and `make_ptx` call them:
//
//   to_module, attach_datalayout, set_nvvm_reflect_ftz, has_extern_deps,
//   link_extern_libs, optimize_module (O3, as make_llir calls it), then
//   translate_to_asm on the printed module, as make_ptx does.
//
// The code follows Triton's (MIT licence, Copyright 2018-2020 Philippe Tillet,
// 2020-2022 OpenAI) line for line where it can; options that only matter for
// environment variables Triton reads (DISABLE_LLVM_OPT, LLVM_IR_ENABLE_DUMP,
// pass plugins, ASan, timing) are left out. Built inside Triton's CMake tree,
// next to triton-opt (see scripts/build-triton-tools.sh).

#include "lib/Target/LLVMIR/LLVMPasses.h"
#include "mlir/Dialect/Arith/IR/Arith.h"
#include "mlir/Dialect/ControlFlow/IR/ControlFlow.h"
#include "mlir/Dialect/GPU/IR/GPUDialect.h"
#include "mlir/Dialect/LLVMIR/LLVMDialect.h"
#include "mlir/Dialect/LLVMIR/NVVMDialect.h"
#include "mlir/Dialect/LLVMIR/Transforms/InlinerInterfaceImpl.h"
#include "mlir/Dialect/Math/IR/Math.h"
#include "mlir/Dialect/SCF/IR/SCF.h"
#include "mlir/Dialect/UB/IR/UBOps.h"
#include "mlir/IR/BuiltinOps.h"
#include "mlir/IR/MLIRContext.h"
#include "mlir/Parser/Parser.h"
#include "mlir/Target/LLVMIR/Dialect/Builtin/BuiltinToLLVMIRTranslation.h"
#include "mlir/Target/LLVMIR/Dialect/LLVMIR/LLVMToLLVMIRTranslation.h"
#include "mlir/Target/LLVMIR/Dialect/NVVM/NVVMToLLVMIRTranslation.h"
#include "mlir/Target/LLVMIR/Export.h"
#include "nvidia/include/Dialect/NVGPU/IR/Dialect.h"
#include "nvidia/include/Dialect/NVWS/IR/Dialect.h"
#include "triton/Dialect/Gluon/IR/Dialect.h"
#include "triton/Dialect/Triton/IR/Dialect.h"
#include "triton/Dialect/TritonGPU/IR/Dialect.h"
#include "triton/Dialect/TritonInstrument/IR/Dialect.h"
#include "triton/Dialect/TritonNvidiaGPU/IR/Dialect.h"
#include "triton/Tools/LLVMOptions.h"
#include "llvm/IR/IRBuilder.h"
#include "llvm/InitializePasses.h"
#include "llvm/IR/IntrinsicInst.h"
#include "llvm/IR/LLVMContext.h"
#include "llvm/IR/LegacyPassManager.h"
#include "llvm/IR/Module.h"
#include "llvm/IR/Verifier.h"
#include "llvm/IRReader/IRReader.h"
#include "llvm/Linker/Linker.h"
#include "llvm/MC/TargetRegistry.h"
#include "llvm/Passes/PassBuilder.h"
#include "llvm/Support/CommandLine.h"
#include "llvm/Support/FileSystem.h"
#include "llvm/Support/InitLLVM.h"
#include "llvm/Support/Parallel.h"
#include "llvm/Support/SourceMgr.h"
#include "llvm/Support/TargetSelect.h"
#include "llvm/Support/ToolOutputFile.h"
#include "llvm/Target/TargetMachine.h"
#include "llvm/Transforms/IPO/AlwaysInliner.h"
#include "llvm/Transforms/InstCombine/InstCombine.h"

#include <unordered_set>

extern "C" void LLVMInitializeNVPTXTargetInfo();
extern "C" void LLVMInitializeNVPTXTarget();
extern "C" void LLVMInitializeNVPTXTargetMC();
extern "C" void LLVMInitializeNVPTXAsmPrinter();

using namespace llvm;

static cl::opt<std::string> Input(cl::Positional, cl::desc("<kernel.llir.mlir>"),
                                  cl::Required);
static cl::opt<std::string> Proc("proc", cl::desc("sm_80"), cl::Required);
static cl::opt<std::string> Features("features", cl::desc("+ptx88"), cl::Required);
static cl::opt<int> Capability("capability", cl::desc("80"), cl::Required);
static cl::opt<bool> FpFusion("fp-fusion", cl::desc("enable_fp_fusion"),
                              cl::init(false));
static cl::opt<bool> ReflectFtz("reflect-ftz", cl::desc("enable_reflect_ftz"),
                                cl::init(false));
static cl::opt<std::string> Libdevice("libdevice", cl::desc("libdevice.10.bc"),
                                      cl::init(""));
static cl::opt<std::string> LlirOut("llir", cl::desc("LLVM IR output"),
                                    cl::Required);
static cl::opt<std::string> PtxOut("ptx", cl::desc("PTX output"), cl::Required);

namespace {

const char *kTriple = "nvptx64-nvidia-cuda";

// get_llvm_flags() in the NVIDIA back end.
std::vector<mlir::triton::tools::ScopedLLVMOptions::Setting> llvmFlags() {
  return {{"nvptx-mad-wide-opt", "true"}, {"nvptx-short-ptr", "true"}};
}

[[noreturn]] void fail(const Twine &msg) {
  errs() << "tileproof-llvm: " << msg << "\n";
  exit(1);
}

// From python/src/llvm.cc.
struct ExpandMaskedDivRemPass : RequiredPassInfoMixin<ExpandMaskedDivRemPass> {
  PreservedAnalyses run(Module &module, ModuleAnalysisManager &) {
    SmallVector<std::pair<IntrinsicInst *, Instruction::BinaryOps>> intrinsics;
    for (Function &function : module)
      for (BasicBlock &block : function)
        for (Instruction &instruction : block) {
          auto *intrinsic = dyn_cast<IntrinsicInst>(&instruction);
          if (!intrinsic)
            continue;
          switch (intrinsic->getIntrinsicID()) {
          case Intrinsic::masked_sdiv:
            intrinsics.emplace_back(intrinsic, Instruction::SDiv);
            break;
          case Intrinsic::masked_udiv:
            intrinsics.emplace_back(intrinsic, Instruction::UDiv);
            break;
          case Intrinsic::masked_srem:
            intrinsics.emplace_back(intrinsic, Instruction::SRem);
            break;
          case Intrinsic::masked_urem:
            intrinsics.emplace_back(intrinsic, Instruction::URem);
            break;
          default:
            break;
          }
        }
    for (auto [intrinsic, opcode] : intrinsics) {
      IRBuilder<> builder(intrinsic);
      Value *dividend = intrinsic->getArgOperand(0);
      Value *divisor = intrinsic->getArgOperand(1);
      Value *mask = intrinsic->getArgOperand(2);
      Value *safeDivisor = builder.CreateSelect(
          mask, divisor, ConstantInt::get(divisor->getType(), 1));
      intrinsic->replaceAllUsesWith(
          builder.CreateBinOp(opcode, dividend, safeDivisor));
      intrinsic->eraseFromParent();
    }
    return intrinsics.empty() ? PreservedAnalyses::all()
                              : PreservedAnalyses::none();
  }
};

// createTargetMachine in python/src/llvm.cc.
std::unique_ptr<TargetMachine> createTargetMachine(Module *module,
                                                   std::string proc,
                                                   bool enableFpFusion,
                                                   const std::string &features) {
  std::string error;
  auto target = TargetRegistry::lookupTarget(module->getTargetTriple(), error);
  if (!target)
    fail("target lookup: " + error);
  TargetOptions opt;
  if (enableFpFusion)
    opt.AllowFPOpFusion = FPOpFusion::Fast;
  opt.TrapUnreachable = true;
  opt.MCOptions.AsmVerbose = true;
  opt.MCOptions.PreserveAsmComments = true;
  return std::unique_ptr<TargetMachine>{target->createTargetMachine(
      module->getTargetTriple(), proc, features, opt, Reloc::PIC_, std::nullopt,
      CodeGenOptLevel::Aggressive)};
}

// llvm.to_module: ir.load_dialects and nvidia.load_dialects, then
// translateModuleToLLVMIR.
std::unique_ptr<Module> toModule(const std::string &path, LLVMContext &ctx) {
  mlir::DialectRegistry registry;
  registry.insert<
      mlir::triton::TritonDialect, mlir::triton::gpu::TritonGPUDialect,
      mlir::triton::instrument::TritonInstrumentDialect,
      mlir::triton::nvidia_gpu::TritonNvidiaGPUDialect, mlir::math::MathDialect,
      mlir::arith::ArithDialect, mlir::scf::SCFDialect, mlir::gpu::GPUDialect,
      mlir::cf::ControlFlowDialect, mlir::LLVM::LLVMDialect, mlir::ub::UBDialect,
      mlir::triton::gluon::GluonDialect, mlir::triton::nvgpu::NVGPUDialect,
      mlir::triton::nvws::NVWSDialect>();
  mlir::LLVM::registerInlinerInterface(registry);
  mlir::registerBuiltinDialectTranslation(registry);
  mlir::registerLLVMDialectTranslation(registry);
  mlir::registerNVVMDialectTranslation(registry);
  static mlir::MLIRContext context(mlir::MLIRContext::Threading::DISABLED);
  context.appendDialectRegistry(registry);
  context.loadAllAvailableDialects();
  auto mod = mlir::parseSourceFile<mlir::ModuleOp>(path, &context);
  if (!mod)
    fail("cannot parse " + path);
  auto llvmMod = mlir::translateModuleToLLVMIR(*mod, ctx);
  if (!llvmMod)
    fail("failed to translate module to LLVM IR");
  return llvmMod;
}

// llvm.attach_datalayout.
void attachDatalayout(Module *mod, const std::string &proc,
                      const std::string &features) {
  mlir::triton::tools::ScopedLLVMOptions scope(llvmFlags());
  std::string error;
  Triple triple(kTriple);
  auto target = TargetRegistry::lookupTarget(triple, error);
  if (!target)
    fail("target lookup error: " + error);
  TargetOptions opt;
  std::unique_ptr<TargetMachine> machine{target->createTargetMachine(
      triple, proc, features, opt, Reloc::PIC_, std::nullopt,
      CodeGenOptLevel::None)};
  mod->setDataLayout(machine->createDataLayout());
}

// nvidia.set_nvvm_reflect_ftz.
void setNvvmReflectFtz(Module *mod) {
  auto &ctx = mod->getContext();
  Type *i32 = Type::getInt32Ty(ctx);
  auto *mdFour = ConstantAsMetadata::get(ConstantInt::getSigned(i32, 4));
  auto *mdName = MDString::get(ctx, "nvvm-reflect-ftz");
  auto *mdOne = ConstantAsMetadata::get(ConstantInt::getSigned(i32, 1));
  mod->addModuleFlag(MDNode::get(ctx, {mdFour, mdName, mdOne}));
}

// nvidia.has_extern_deps.
bool hasExternDeps(Module *dstMod) {
  for (const auto &g : dstMod->globals())
    if (g.hasExternalLinkage() && g.getName() != "global_smem")
      return true;
  for (const auto &f : *dstMod)
    if (f.hasExternalLinkage() && !f.hasExactDefinition() && !f.isIntrinsic())
      return true;
  return false;
}

// llvm.link_extern_libs.
void linkExternLibs(Module *dstMod, const std::vector<std::string> &paths) {
  LLVMContext &ctx = dstMod->getContext();
  Linker linker(*dstMod);
  for (const std::string &path : paths) {
    SMDiagnostic err;
    std::unique_ptr<Module> libMod = parseIRFile(path, err, ctx);
    if (!libMod)
      fail("Failed to parse library at " + path);
    libMod->setTargetTriple(Triple(dstMod->getTargetTriple()));
    libMod->setDataLayout(dstMod->getDataLayout());
    std::unordered_set<std::string> externalFns;
    for (Function &fn : libMod->functions())
      if (!fn.isDeclaration())
        externalFns.insert(fn.getName().str());
    if (linker.linkInModule(std::move(libMod), Linker::Flags::LinkOnlyNeeded))
      fail("Failed to link library at " + path);
    for (Function &fn : dstMod->functions())
      if (externalFns.contains(fn.getName().str()))
        fn.setLinkage(GlobalValue::InternalLinkage);
  }
}

// llvm.optimize_module(mod, OPTIMIZE_O3, flags=..., disable_slp_vectorizer=...,
// expand_masked_div_rem=True), as make_llir calls it: no arch, so no target
// machine and no library calls.
void optimizeModule(Module *mod, bool disableSlpVectorizer,
                    bool expandMaskedDivRem) {
  mlir::triton::tools::ScopedLLVMOptions scope(llvmFlags());
  LoopAnalysisManager lam;
  FunctionAnalysisManager fam;
  CGSCCAnalysisManager cgam;
  ModuleAnalysisManager mam;

  TargetLibraryInfoImpl TLII(mod->getTargetTriple());
  TLII.disableAllFunctions();
  fam.registerPass([TLII = std::move(TLII)] { return TargetLibraryAnalysis(TLII); });

  PipelineTuningOptions tuningOptions;
  tuningOptions.LoopUnrolling = true;
  tuningOptions.LoopInterleaving = true;
  tuningOptions.LoopVectorization = true;
  tuningOptions.SLPVectorization = !disableSlpVectorizer;

  PassBuilder pb(/*targetMachine=*/nullptr, tuningOptions, std::nullopt, nullptr);
  pb.registerModuleAnalyses(mam);
  pb.registerCGSCCAnalyses(cgam);
  pb.registerFunctionAnalyses(fam);
  pb.registerLoopAnalyses(lam);
  pb.crossRegisterProxies(lam, fam, cgam, mam);

  ModulePassManager mpm;
  pb.registerVectorizerStartEPCallback(
      [&](FunctionPassManager &fpm, OptimizationLevel level) {
        fpm.addPass(BreakStructPhiNodesPass());
        fpm.addPass(InstCombinePass());
      });
  mpm.addPass(pb.buildPerModuleDefaultPipeline(OptimizationLevel::O3));
  if (expandMaskedDivRem)
    mpm.addPass(ExpandMaskedDivRemPass());
  mpm.run(*mod, mam);
}

// llvm.translate_to_asm(src, triple, proc, features, flags, enable_fp_fusion,
// False, False): translateLLVMIRToASM on a fresh parse of the printed IR.
std::string translateToAsm(const std::string &llvmIR, const std::string &proc,
                           const std::string &features, bool enableFpFusion) {
  LLVMContext context;
  auto buffer = MemoryBuffer::getMemBuffer(llvmIR.c_str());
  SMDiagnostic error;
  std::unique_ptr<Module> module = parseIR(buffer->getMemBufferRef(), error, context);
  if (!module)
    fail("failed to parse IR: " + error.getMessage() +
         " lineno: " + std::to_string(error.getLineNo()));

  mlir::triton::tools::ScopedLLVMOptions scope(llvmFlags());
  module->setTargetTriple(Triple(kTriple));
  auto machine = createTargetMachine(module.get(), proc, enableFpFusion, features);
  module->setDataLayout(machine->createDataLayout());
  for (Function &f : module->functions())
    if (!f.hasFnAttribute(Attribute::NoInline))
      f.addFnAttr(Attribute::AlwaysInline);
  legacy::PassManager pm;
  pm.add(createTargetTransformInfoWrapperPass(machine->getTargetIRAnalysis()));
  pm.add(createAlwaysInlinerLegacyPass());
  pm.add(createVerifierPass());
  pm.run(*module);

  std::string result;
  {
    raw_string_ostream stream(result);
    buffer_ostream pstream(stream);
    legacy::PassManager pass;
    machine->addPassesToEmitFile(pass, pstream, nullptr, CodeGenFileType::AssemblyFile);
    pass.run(*module);
  }
  return result;
}

void writeFile(const std::string &path, const std::string &text) {
  std::error_code ec;
  ToolOutputFile out(path, ec, sys::fs::OF_None);
  if (ec)
    fail("cannot write " + path + ": " + ec.message());
  out.os() << text;
  out.keep();
}

} // namespace

int main(int argc, char **argv) {
  InitLLVM X(argc, argv);
  cl::ParseCommandLineOptions(argc, argv, "Triton's LLVM steps for one kernel\n");

  // The legacy pass registry, as llc's main does. Triton's Python module gets
  // these as a side effect of other libraries it loads; they change no output.
  PassRegistry &registry = *PassRegistry::getPassRegistry();
  initializeCore(registry);
  initializeScalarOpts(registry);
  initializeVectorization(registry);
  initializeIPO(registry);
  initializeAnalysis(registry);
  initializeTransformUtils(registry);
  initializeInstCombine(registry);
  initializeTarget(registry);
  initializeCodeGen(registry);

  // llvm.init_targets.
  LLVMInitializeNVPTXTargetInfo();
  LLVMInitializeNVPTXTarget();
  LLVMInitializeNVPTXTargetMC();
  LLVMInitializeNVPTXAsmPrinter();
  parallel::strategy = hardware_concurrency(1);

  // make_llir, after its MLIR passes.
  LLVMContext ctx;
  std::unique_ptr<Module> mod = toModule(Input, ctx);
  attachDatalayout(mod.get(), Proc, Features);
  if (ReflectFtz)
    setNvvmReflectFtz(mod.get());
  if (!Libdevice.empty() && hasExternDeps(mod.get()))
    linkExternLibs(mod.get(), {Libdevice});
  optimizeModule(mod.get(), /*disableSlpVectorizer=*/Capability == 80,
                 /*expandMaskedDivRem=*/true);
  std::string llir;
  {
    raw_string_ostream os(llir);
    os << *mod;
  }
  writeFile(LlirOut, llir);

  // make_ptx, before its regex post-processing (done in Lean).
  writeFile(PtxOut, translateToAsm(llir, Proc, Features, FpFusion));
  return 0;
}
