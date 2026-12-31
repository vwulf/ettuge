// Launch tileproof's compiled Triton kernels from Lean on an NVIDIA GPU.
//
// The FFI behind `TileProofCuda.Run`: load a cubin with the CUDA driver, copy
// the matrices to the GPU, launch the kernel over its grid with the shared
// memory and warps Triton recorded for it, time it with the GPU's own events
// and copy the matrices back. What Triton's `driver.c` does for its Python
// launcher (`loadBinary`, `_launch`), with no Python and no torch.
//
// The driver library is opened with dlopen, so this builds on a machine with no
// CUDA at all. Built by scripts/build-cuda-shim.sh into
// .lake/cuda/libtileproofcuda.so. $TILEPROOF_CUDA names another driver library
// (native/mock-cuda.c, for testing this file with no GPU).

#include <dlfcn.h>
#include <float.h>
#include <lean/lean.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef int CUresult;
typedef int CUdevice;
typedef unsigned long long CUdeviceptr;
typedef struct CUctx_st *CUcontext;
typedef struct CUmod_st *CUmodule;
typedef struct CUfunc_st *CUfunction;
typedef struct CUstream_st *CUstream;
typedef struct CUevent_st *CUevent;

// Values from cuda.h.
enum {
  DEVICE_CAPABILITY_MAJOR = 75,
  DEVICE_CAPABILITY_MINOR = 76,
  DEVICE_MAX_SHARED_PER_BLOCK_OPTIN = 97,
  FUNC_MAX_THREADS_PER_BLOCK = 0,
  FUNC_SHARED_SIZE_BYTES = 1,
  FUNC_MAX_DYNAMIC_SHARED_SIZE_BYTES = 8,
  FUNC_CACHE_PREFER_SHARED = 1,
};

#define DRIVER(X)                                                                                  \
  X(cuInit, "cuInit", (unsigned))                                                                  \
  X(cuDriverGetVersion, "cuDriverGetVersion", (int *))                                             \
  X(cuDeviceGet, "cuDeviceGet", (CUdevice *, int))                                                 \
  X(cuDeviceGetName, "cuDeviceGetName", (char *, int, CUdevice))                                   \
  X(cuDeviceGetAttribute, "cuDeviceGetAttribute", (int *, int, CUdevice))                          \
  X(cuDevicePrimaryCtxRetain, "cuDevicePrimaryCtxRetain", (CUcontext *, CUdevice))                 \
  X(cuCtxSetCurrent, "cuCtxSetCurrent", (CUcontext))                                               \
  X(cuModuleLoadData, "cuModuleLoadData", (CUmodule *, const void *))                              \
  X(cuModuleGetFunction, "cuModuleGetFunction", (CUfunction *, CUmodule, const char *))            \
  X(cuFuncGetAttribute, "cuFuncGetAttribute", (int *, int, CUfunction))                            \
  X(cuFuncSetAttribute, "cuFuncSetAttribute", (CUfunction, int, int))                              \
  X(cuFuncSetCacheConfig, "cuFuncSetCacheConfig", (CUfunction, int))                               \
  X(cuMemAlloc, "cuMemAlloc_v2", (CUdeviceptr *, size_t))                                          \
  X(cuMemFree, "cuMemFree_v2", (CUdeviceptr))                                                      \
  X(cuMemcpyHtoD, "cuMemcpyHtoD_v2", (CUdeviceptr, const void *, size_t))                          \
  X(cuMemcpyDtoH, "cuMemcpyDtoH_v2", (void *, CUdeviceptr, size_t))                                \
  X(cuEventCreate, "cuEventCreate", (CUevent *, unsigned))                                         \
  X(cuEventDestroy, "cuEventDestroy_v2", (CUevent))                                                \
  X(cuEventRecord, "cuEventRecord", (CUevent, CUstream))                                           \
  X(cuEventSynchronize, "cuEventSynchronize", (CUevent))                                           \
  X(cuEventElapsedTime, "cuEventElapsedTime", (float *, CUevent, CUevent))                         \
  X(cuLaunchKernel, "cuLaunchKernel",                                                              \
    (CUfunction, unsigned, unsigned, unsigned, unsigned, unsigned, unsigned, unsigned, CUstream,   \
     void **, void **))                                                                            \
  X(cuGetErrorName, "cuGetErrorName", (CUresult, const char **))

#define DECLARE(name, sym, args) static CUresult(*name) args;
DRIVER(DECLARE)

static char err_buf[1024];
static int ready = 0;
static CUdevice device;

static lean_obj_res io_error(void) {
  return lean_io_result_mk_error(lean_mk_io_user_error(lean_mk_string(err_buf)));
}

static int failed(CUresult r, const char *what) {
  if (r == 0) return 0;
  const char *name = NULL;
  if (!cuGetErrorName || cuGetErrorName(r, &name) != 0 || !name) name = "unknown error";
  snprintf(err_buf, sizeof err_buf, "%s: %s (%d)", what, name, r);
  return 1;
}

static int init(void) {
  if (ready) return 0;
  const char *lib = getenv("TILEPROOF_CUDA");
  if (!lib || !*lib) lib = "libcuda.so.1";
  void *h = dlopen(lib, RTLD_NOW | RTLD_LOCAL);
  if (!h) {
    snprintf(err_buf, sizeof err_buf, "no CUDA driver: %s", dlerror());
    return 1;
  }
#define LOAD(name, sym, args)                                                                      \
  *(void **)&name = dlsym(h, sym);                                                                 \
  if (!name) {                                                                                     \
    snprintf(err_buf, sizeof err_buf, "the CUDA driver has no %s", sym);                           \
    return 1;                                                                                      \
  }
  DRIVER(LOAD)
  CUcontext ctx;
  if (failed(cuInit(0), "cuInit") || failed(cuDeviceGet(&device, 0), "cuDeviceGet") ||
      failed(cuDevicePrimaryCtxRetain(&ctx, device), "cuDevicePrimaryCtxRetain") ||
      failed(cuCtxSetCurrent(ctx), "cuCtxSetCurrent"))
    return 1;
  ready = 1;
  return 0;
}

// Loaded kernels, by name and cubin. The cubin is kept and compared whole.
typedef struct Loaded {
  struct Loaded *next;
  char *name;
  void *cubin;
  size_t size;
  CUfunction fn;
} Loaded;
static Loaded *loaded = NULL;

static int load(const char *name, const void *cubin, size_t size, unsigned shared, CUfunction *fn) {
  for (Loaded *l = loaded; l; l = l->next)
    if (l->size == size && strcmp(l->name, name) == 0 && memcmp(l->cubin, cubin, size) == 0) {
      *fn = l->fn;
      return 0;
    }
  CUmodule mod;
  if (failed(cuModuleLoadData(&mod, cubin), "loading the cubin") ||
      failed(cuModuleGetFunction(fn, mod, name), "finding the kernel in its cubin"))
    return 1;
  // More than 48 KiB of shared memory has to be asked for, as Triton's loader does.
  if (shared > 49152) {
    int optin = 0, fixed = 0;
    if (failed(cuDeviceGetAttribute(&optin, DEVICE_MAX_SHARED_PER_BLOCK_OPTIN, device),
               "reading the shared memory limit"))
      return 1;
    if (shared > (unsigned)optin) {
      snprintf(err_buf, sizeof err_buf, "%s needs %u bytes of shared memory, the GPU has %d", name,
               shared, optin);
      return 1;
    }
    if (failed(cuFuncSetCacheConfig(*fn, FUNC_CACHE_PREFER_SHARED), "cuFuncSetCacheConfig") ||
        failed(cuFuncGetAttribute(&fixed, FUNC_SHARED_SIZE_BYTES, *fn), "cuFuncGetAttribute") ||
        failed(cuFuncSetAttribute(*fn, FUNC_MAX_DYNAMIC_SHARED_SIZE_BYTES, optin - fixed),
               "cuFuncSetAttribute"))
      return 1;
  }
  Loaded *l = malloc(sizeof *l);
  l->name = strdup(name);
  l->cubin = malloc(size);
  memcpy(l->cubin, cubin, size);
  l->size = size;
  l->fn = *fn;
  l->next = loaded;
  loaded = l;
  return 0;
}

// tc_device : IO (String × UInt32), the GPU with its driver, and its capability
// (80 for an A100).
LEAN_EXPORT lean_obj_res tc_device(lean_obj_arg world) {
  (void)world;
  char name[256] = "", text[400];
  int major = 0, minor = 0, version = 0;
  if (init() || failed(cuDeviceGetName(name, sizeof name, device), "cuDeviceGetName") ||
      failed(cuDeviceGetAttribute(&major, DEVICE_CAPABILITY_MAJOR, device), "capability") ||
      failed(cuDeviceGetAttribute(&minor, DEVICE_CAPABILITY_MINOR, device), "capability") ||
      failed(cuDriverGetVersion(&version), "cuDriverGetVersion"))
    return io_error();
  snprintf(text, sizeof text, "%s (sm_%d%d, CUDA %d.%d driver)", name, major, minor, version / 1000,
           version % 1000 / 10);
  lean_object *pair = lean_alloc_ctor(0, 2, 0);
  lean_ctor_set(pair, 0, lean_mk_string(text));
  lean_ctor_set(pair, 1, lean_box_uint32((uint32_t)(major * 10 + minor)));
  return lean_io_result_mk_ok(pair);
}

// tc_launch (name : @& String) (cubin : @& ByteArray) (warps shared : UInt32)
//   (mats : @& Array FloatArray) (sizes : @& Array UInt64) (scalars : @& FloatArray)
//   (f32 : UInt8) (gx gy warmup reps rounds : UInt32) : IO (Array FloatArray × Float)
//
// Launches the kernel `warmup` times, then `rounds` rounds of `reps` times, and
// returns every matrix with the time of one launch in the fastest round, in
// seconds, by the GPU's events. The kernels are idempotent: none reads what it
// writes. With `f32` the matrices and scalars are rounded on the way in and
// widened on the way out.
LEAN_EXPORT lean_obj_res tc_launch(b_lean_obj_arg name_, b_lean_obj_arg cubin, uint32_t warps,
                                   uint32_t shared, b_lean_obj_arg mats, b_lean_obj_arg sizes,
                                   b_lean_obj_arg scalars, uint8_t f32, uint32_t gx, uint32_t gy,
                                   uint32_t warmup, uint32_t reps, uint32_t rounds,
                                   lean_obj_arg world) {
  (void)world;
  const char *name = lean_string_cstr(name_);
  if (init()) return io_error();
  CUfunction fn;
  if (load(name, lean_sarray_cptr(cubin), lean_sarray_size(cubin), shared, &fn)) return io_error();
  int max_threads = 0;
  if (failed(cuFuncGetAttribute(&max_threads, FUNC_MAX_THREADS_PER_BLOCK, fn), "cuFuncGetAttribute"))
    return io_error();
  if (32 * warps > (uint32_t)max_threads) {
    snprintf(err_buf, sizeof err_buf, "%s: %u threads a program, the GPU allows %d", name,
             32 * warps, max_threads);
    return io_error();
  }

  size_t nm = lean_array_size(mats), ns = lean_array_size(sizes), nc = lean_sarray_size(scalars);
  size_t width = f32 ? sizeof(float) : sizeof(double);
  size_t np = nm + ns + nc + 2;
  if (reps == 0) reps = 1;
  if (rounds == 0) rounds = 1;
  CUdeviceptr *bufs = calloc(nm + 1, sizeof *bufs);
  int32_t *size_args = calloc(ns + 1, sizeof *size_args);
  float *f = calloc(nc + 1, sizeof *f);
  double *d = calloc(nc + 1, sizeof *d);
  void **params = calloc(np, sizeof *params);
  // Triton's two hidden parameters, global scratch and profiler scratch. No
  // kernel here uses either (`TileProofCuda.launch` checks the first).
  CUdeviceptr none[2] = {0, 0};
  CUevent start = NULL, stop = NULL;
  lean_object *out = NULL;
  double best = 0;
  int bad = 0;

  for (size_t i = 0; i < nm && !bad; i++) {
    b_lean_obj_arg a = lean_array_get_core(mats, i);
    size_t n = lean_sarray_size(a);
    const double *src = lean_float_array_cptr(a);
    bad = failed(cuMemAlloc(&bufs[i], (n ? n : 1) * width), "allocating a matrix");
    if (bad || n == 0) continue;
    if (f32) {
      float *tmp = malloc(n * sizeof *tmp);
      for (size_t k = 0; k < n; k++) tmp[k] = (float)src[k];
      bad = failed(cuMemcpyHtoD(bufs[i], tmp, n * width), "copying a matrix in");
      free(tmp);
    } else {
      bad = failed(cuMemcpyHtoD(bufs[i], src, n * width), "copying a matrix in");
    }
  }
  for (size_t i = 0; i < ns && !bad; i++) {
    uint64_t v = lean_unbox_uint64(lean_array_get_core(sizes, i));
    if (v > INT32_MAX) {
      snprintf(err_buf, sizeof err_buf, "%s: the size %llu does not fit in 32 bits", name,
               (unsigned long long)v);
      bad = 1;
    }
    size_args[i] = (int32_t)v;
  }
  for (size_t i = 0; i < nc; i++) {
    d[i] = lean_float_array_cptr(scalars)[i];
    // `gelu` and `softplus` make 0/1 masks as min(1, relu(t) * 1e300). As an
    // f32 that is infinity, and 0 * infinity is no number, so a finite float
    // stays finite.
    f[i] = isfinite(d[i]) ? (float)fmax(-FLT_MAX, fmin(FLT_MAX, d[i])) : (float)d[i];
  }
  for (size_t i = 0; i < nm; i++) params[i] = &bufs[i];
  for (size_t i = 0; i < ns; i++) params[nm + i] = &size_args[i];
  for (size_t i = 0; i < nc; i++) params[nm + ns + i] = f32 ? (void *)&f[i] : (void *)&d[i];
  params[np - 2] = &none[0];
  params[np - 1] = &none[1];

  if (!bad)
    bad = failed(cuEventCreate(&start, 0), "cuEventCreate") ||
          failed(cuEventCreate(&stop, 0), "cuEventCreate");
  if (!bad && gx > 0 && gy > 0) {
#define LAUNCH()                                                                                   \
  failed(cuLaunchKernel(fn, gx, gy, 1, 32 * warps, 1, 1, shared, NULL, params, NULL),              \
         "launching the kernel")
    for (uint32_t r = 0; r < warmup && !bad; r++) bad = LAUNCH();
    for (uint32_t q = 0; q < rounds && !bad; q++) {
      float ms = 0;
      bad = failed(cuEventRecord(start, NULL), "cuEventRecord");
      for (uint32_t r = 0; r < reps && !bad; r++) bad = LAUNCH();
      bad = bad || failed(cuEventRecord(stop, NULL), "cuEventRecord") ||
            failed(cuEventSynchronize(stop), "running the kernel") ||
            failed(cuEventElapsedTime(&ms, start, stop), "cuEventElapsedTime");
      double secs = (double)ms / 1e3 / reps;
      if (q == 0 || secs < best) best = secs;
    }
  }

  if (!bad) {
    out = lean_alloc_array(nm, nm);
    for (size_t i = 0; i < nm; i++) lean_array_set_core(out, i, lean_box(0));
  }
  for (size_t i = 0; i < nm && !bad; i++) {
    size_t n = lean_sarray_size(lean_array_get_core(mats, i));
    lean_object *a = lean_alloc_sarray(sizeof(double), n, n);
    lean_array_set_core(out, i, a);
    if (n == 0) continue;
    double *dst = lean_float_array_cptr(a);
    if (f32) {
      float *tmp = malloc(n * sizeof *tmp);
      bad = failed(cuMemcpyDtoH(tmp, bufs[i], n * width), "copying a matrix out");
      for (size_t k = 0; k < n && !bad; k++) dst[k] = (double)tmp[k];
      free(tmp);
    } else {
      bad = failed(cuMemcpyDtoH(dst, bufs[i], n * width), "copying a matrix out");
    }
  }

  for (size_t i = 0; i < nm; i++)
    if (bufs[i]) cuMemFree(bufs[i]);
  if (start) cuEventDestroy(start);
  if (stop) cuEventDestroy(stop);
  free(bufs);
  free(size_args);
  free(f);
  free(d);
  free(params);
  if (bad) {
    if (out) lean_dec(out);
    return io_error();
  }
  lean_object *pair = lean_alloc_ctor(0, 2, 0);
  lean_ctor_set(pair, 0, out);
  lean_ctor_set(pair, 1, lean_box_float(best));
  return lean_io_result_mk_ok(pair);
}
