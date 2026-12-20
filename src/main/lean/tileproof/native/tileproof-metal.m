// Launch tileproof's printed Metal kernels from Lean (roadmap phase T8).
//
// The FFI behind `TileProofMetal.Run`: compile MSL source with Metal's runtime
// compiler (safe math, so infinities and NaNs behave as IEEE says), make one
// shared buffer per matrix (Lean's 64-bit floats rounded to 32 bits), dispatch
// the kernel over a grid of threadgroups, and copy every matrix back. Built by
// scripts/build-metal-shim.sh into .lake/metal/libtileproofmetal.dylib; Lean's
// runtime symbols resolve against the executable at load time.

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <lean/lean.h>

static id<MTLDevice> device_(void) {
  static id<MTLDevice> dev = nil;
  if (!dev) dev = MTLCreateSystemDefaultDevice();
  return dev;
}

static id<MTLCommandQueue> queue_(void) {
  static id<MTLCommandQueue> q = nil;
  if (!q) q = [device_() newCommandQueue];
  return q;
}

static lean_obj_res io_error(NSString* msg) {
  return lean_io_result_mk_error(lean_mk_io_user_error(lean_mk_string([msg UTF8String])));
}

// Compiled pipelines, by function name and source.
static NSMutableDictionary<NSString*, id<MTLComputePipelineState>>* cache_(void) {
  static NSMutableDictionary* c = nil;
  if (!c) c = [NSMutableDictionary new];
  return c;
}

static id<MTLComputePipelineState> pipeline(NSString* src, NSString* fn, NSString** err) {
  NSString* key = [NSString stringWithFormat:@"%@\n%@", fn, src];
  id<MTLComputePipelineState> p = cache_()[key];
  if (p) return p;
  MTLCompileOptions* opts = [MTLCompileOptions new];
  if (@available(macOS 15.0, *)) {
    opts.mathMode = MTLMathModeSafe;
  } else {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    opts.fastMathEnabled = NO;
#pragma clang diagnostic pop
  }
  NSError* e = nil;
  id<MTLLibrary> lib = [device_() newLibraryWithSource:src options:opts error:&e];
  if (!lib) { *err = [NSString stringWithFormat:@"compiling %@: %@", fn, e]; return nil; }
  id<MTLFunction> f = [lib newFunctionWithName:fn];
  if (!f) { *err = [NSString stringWithFormat:@"no function %@ in the library", fn]; return nil; }
  p = [device_() newComputePipelineStateWithFunction:f error:&e];
  if (!p) { *err = [NSString stringWithFormat:@"pipeline for %@: %@", fn, e]; return nil; }
  cache_()[key] = p;
  return p;
}

// `deviceName : IO String`: the GPU's name, or an error if there is none.
lean_obj_res tp_metal_device_name(lean_obj_arg unit) {
  (void)unit;
  @autoreleasepool {
    id<MTLDevice> d = device_();
    if (!d) return io_error(@"no Metal device");
    return lean_io_result_mk_ok(lean_mk_string([[d name] UTF8String]));
  }
}

// `compile : (src fn : @& String) → IO Unit`: compile and cache, or report the
// compiler's errors.
lean_obj_res tp_metal_compile(b_lean_obj_arg src, b_lean_obj_arg fn, lean_obj_arg unit) {
  (void)unit;
  @autoreleasepool {
    if (!device_()) return io_error(@"no Metal device");
    NSString* err = nil;
    if (!pipeline([NSString stringWithUTF8String:lean_string_cstr(src)],
                  [NSString stringWithUTF8String:lean_string_cstr(fn)], &err))
      return io_error(err);
    return lean_io_result_mk_ok(lean_box(0));
  }
}

// `launch (src fn) (mats : @& Array FloatArray) (sizes : @& Array UInt64)
//   (scalars : @& FloatArray) (gx gy threads reps : UInt32) :
//   IO (Array FloatArray × Float)`
//
// Runs the kernel `reps` times in one command buffer (the kernels are
// idempotent: none reads what it writes) and returns every matrix afterwards,
// rounded back up to 64 bits, with the GPU time of one run in seconds.
lean_obj_res tp_metal_launch(b_lean_obj_arg src, b_lean_obj_arg fn, b_lean_obj_arg mats,
                             b_lean_obj_arg sizes, b_lean_obj_arg scalars, uint32_t gx,
                             uint32_t gy, uint32_t threads, uint32_t reps, lean_obj_arg unit) {
  (void)unit;
  @autoreleasepool {
    id<MTLDevice> dev = device_();
    if (!dev) return io_error(@"no Metal device");
    NSString* err = nil;
    id<MTLComputePipelineState> p = pipeline([NSString stringWithUTF8String:lean_string_cstr(src)],
                                             [NSString stringWithUTF8String:lean_string_cstr(fn)],
                                             &err);
    if (!p) return io_error(err);
    if (threads > p.maxTotalThreadsPerThreadgroup) threads = (uint32_t)p.maxTotalThreadsPerThreadgroup;
    if (threads == 0) threads = 1;
    if (reps == 0) reps = 1;

    size_t nm = lean_array_size(mats);
    NSMutableArray<id<MTLBuffer>>* bufs = [NSMutableArray arrayWithCapacity:nm + 2];
    for (size_t i = 0; i < nm; i++) {
      b_lean_obj_arg a = lean_array_get_core(mats, i);
      size_t n = lean_sarray_size(a);
      const double* d = lean_float_array_cptr(a);
      id<MTLBuffer> b = [dev newBufferWithLength:(n ? n : 1) * sizeof(float)
                                         options:MTLResourceStorageModeShared];
      float* f = (float*)[b contents];
      for (size_t k = 0; k < n; k++) f[k] = (float)d[k];
      [bufs addObject:b];
    }
    size_t ns = lean_array_size(sizes);
    id<MTLBuffer> sz = [dev newBufferWithLength:(ns ? ns : 1) * sizeof(uint32_t)
                                        options:MTLResourceStorageModeShared];
    uint32_t* szp = (uint32_t*)[sz contents];
    for (size_t k = 0; k < ns; k++) {
      uint64_t v = lean_unbox_uint64(lean_array_get_core(sizes, k));
      if (v > UINT32_MAX) return io_error(@"a size does not fit in 32 bits");
      szp[k] = (uint32_t)v;
    }
    size_t nc = lean_sarray_size(scalars);
    id<MTLBuffer> sc = [dev newBufferWithLength:(nc ? nc : 1) * sizeof(float)
                                        options:MTLResourceStorageModeShared];
    float* scp = (float*)[sc contents];
    const double* scd = lean_float_array_cptr(scalars);
    for (size_t k = 0; k < nc; k++) scp[k] = (float)scd[k];

    id<MTLCommandBuffer> cb = [queue_() commandBuffer];
    id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
    [enc setComputePipelineState:p];
    for (size_t i = 0; i < nm; i++) [enc setBuffer:bufs[i] offset:0 atIndex:i];
    [enc setBuffer:sz offset:0 atIndex:nm];
    [enc setBuffer:sc offset:0 atIndex:nm + 1];
    for (uint32_t r = 0; r < reps; r++) {
      if (gx > 0 && gy > 0)
        [enc dispatchThreadgroups:MTLSizeMake(gx, gy, 1)
            threadsPerThreadgroup:MTLSizeMake(threads, 1, 1)];
    }
    [enc endEncoding];
    [cb commit];
    [cb waitUntilCompleted];
    if (cb.status != MTLCommandBufferStatusCompleted)
      return io_error([NSString stringWithFormat:@"%@ failed: %@", [NSString stringWithUTF8String:lean_string_cstr(fn)], cb.error]);
    double secs = (cb.GPUEndTime - cb.GPUStartTime) / reps;

    lean_object* out = lean_alloc_array(nm, nm);
    for (size_t i = 0; i < nm; i++) {
      size_t n = lean_sarray_size(lean_array_get_core(mats, i));
      lean_object* a = lean_alloc_sarray(sizeof(double), n, n);
      double* d = lean_float_array_cptr(a);
      const float* f = (const float*)[bufs[i] contents];
      for (size_t k = 0; k < n; k++) d[k] = (double)f[k];
      lean_array_set_core(out, i, a);
    }
    lean_object* pair = lean_alloc_ctor(0, 2, 0);
    lean_ctor_set(pair, 0, out);
    lean_ctor_set(pair, 1, lean_box_float(secs));
    return lean_io_result_mk_ok(pair);
  }
}
