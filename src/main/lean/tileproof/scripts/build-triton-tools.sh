#!/usr/bin/env bash
# Build the C++ tools the Lean driver (TileProof/Compile.lean) runs, from
# triton 3.9.0's source: Triton's own `triton-opt`, and `tileproof-llvm`
# (native/tileproof-llvm.cpp), built in Triton's tree next to it.
#
#   scripts/build-triton-tools.sh WORK [LLVM_PREFIX]
#
# WORK gets src/triton (the checkout), build/ and bin/ (the two tools).
# LLVM_PREFIX is an LLVM + MLIR install at the commit Triton pins
# (cmake/llvm-info.json, b010a18d for 3.9.0), with the NVPTX and AMDGPU targets
# and lld. Without it Triton's CMake downloads its prebuilt LLVM
# (oaitriton.blob.core.windows.net), as GitHub's runners can.
#
# Python runs at configure time only (Triton's CMake calls its
# build_helpers.py); the tools themselves have none.
set -euo pipefail

here="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mkdir -p "$1" && cd "$1" && pwd)"
llvm="${2:-}"
tag=v3.9.0
src="$work/src/triton"

if [ ! -d "$src/.git" ]; then
  git clone -q --depth 1 --branch "$tag" https://github.com/triton-lang/triton "$src"
fi

# tileproof-llvm, linked like Triton's own tools.
cp "$here/native/tileproof-llvm.cpp" "$src/bin/tileproof-llvm.cpp"
if ! grep -q tileproof-llvm "$src/bin/CMakeLists.txt"; then
  cat >> "$src/bin/CMakeLists.txt" <<'EOF'

# Added by tileproof (src/main/lean/tileproof/scripts/build-triton-tools.sh).
add_executable(tileproof-llvm tileproof-llvm.cpp)
add_dependencies(tileproof-llvm intrinsics_gen)
target_compile_options(tileproof-llvm PRIVATE ${TRITON_DISABLE_EH_RTTI_FLAGS})
target_link_libraries(tileproof-llvm PRIVATE
  ${triton_libs}
  TritonLLVMIR
  MLIRParser
  MLIRBuiltinToLLVMIRTranslation
  MLIRLLVMToLLVMIRTranslation
  MLIRNVVMToLLVMIRTranslation
  LLVMIRReader
  LLVMLinker
  LLVMPasses
  LLVMipo
  LLVMScalarOpts
  LLVMVectorize
  LLVMInstCombine
  LLVMCodeGen
  LLVMNVPTXCodeGen
  LLVMNVPTXDesc
  LLVMNVPTXInfo
)
EOF
fi

args=(
  -G Ninja -S "$src" -B "$work/build"
  -DCMAKE_BUILD_TYPE=Release
  -DTRITON_CODEGEN_BACKENDS="nvidia;amd"
  -DTRITON_BUILD_PYTHON_MODULE=OFF
  -DTRITON_BUILD_UT=OFF
  -DTRITON_BUILD_NVIDIA_GSAN_RUNTIME=OFF
  -DTRITON_CACHE_PATH="$work/cache"
)
if [ -n "$llvm" ]; then
  args+=(-DLLVM_SYSPATH="$llvm")
fi
if command -v clang++ >/dev/null && command -v ld.lld >/dev/null; then
  args+=(-DCMAKE_C_COMPILER=clang -DCMAKE_CXX_COMPILER=clang++ -DCMAKE_LINKER_TYPE=LLD)
fi
cmake "${args[@]}"
cmake --build "$work/build" --target triton-opt tileproof-llvm

mkdir -p "$work/bin"
cp "$work/build/bin/triton-opt" "$work/build/bin/tileproof-llvm" "$work/bin/"
echo "built $work/bin/triton-opt and $work/bin/tileproof-llvm"
