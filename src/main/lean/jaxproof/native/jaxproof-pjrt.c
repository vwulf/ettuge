// jaxproof's PJRT shim: compile a StableHLO module and run it on a PJRT
// plugin's client (XLA's CPU or CUDA client, or Apple's Metal plugin), through the PJRT
// C API, for Lean's FFI (`JaxProof.Xla`).
//
// The plugin (`xla_cpu_pjrt.so`, `pjrt_plugin_metal_14.dylib`) is loaded with dlopen the first time it is
// needed, and stays loaded with one client. Compiled executables are cached by
// their source text, so a program traced again with other literals (which the
// printer hoists to arguments) compiles once.
//
// Lean's side is always Float64: the arguments and results are row-major
// FloatArrays. With `f32` set (Metal has no f64), the program is in f32, and
// the shim rounds each argument to float on the way in and widens each result
// on the way out.

#define _GNU_SOURCE
#include <dlfcn.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include <lean/lean.h>

#include "pjrt_c_api.h"

static const PJRT_Api *api = NULL;
static PJRT_Client *client = NULL;
static PJRT_Device *device = NULL;

// The last error's message, for Lean.
static char err_buf[4096];

static int failed(PJRT_Error *e, const char *what) {
  if (!e) return 0;
  PJRT_Error_Message_Args m = {.struct_size = PJRT_Error_Message_Args_STRUCT_SIZE, .error = e};
  api->PJRT_Error_Message(&m);
  snprintf(err_buf, sizeof err_buf, "%s: %.*s", what, (int)m.message_size, m.message);
  PJRT_Error_Destroy_Args d = {.struct_size = PJRT_Error_Destroy_Args_STRUCT_SIZE, .error = e};
  api->PJRT_Error_Destroy(&d);
  return 1;
}

static lean_obj_res io_error(const char *msg) {
  return lean_io_result_mk_error(lean_mk_io_user_error(lean_mk_string(msg)));
}

static int await_event(PJRT_Event *ev, const char *what) {
  if (!ev) return 0;
  PJRT_Event_Await_Args a = {.struct_size = PJRT_Event_Await_Args_STRUCT_SIZE, .event = ev};
  int bad = failed(api->PJRT_Event_Await(&a), what);
  PJRT_Event_Destroy_Args d = {.struct_size = PJRT_Event_Destroy_Args_STRUCT_SIZE, .event = ev};
  api->PJRT_Event_Destroy(&d);
  return bad;
}

static void destroy_buffer(PJRT_Buffer *b) {
  if (!b) return;
  PJRT_Buffer_Destroy_Args d = {.struct_size = PJRT_Buffer_Destroy_Args_STRUCT_SIZE, .buffer = b};
  api->PJRT_Buffer_Destroy(&d);
}

static int init(const char *plugin) {
  if (client) return 0;
  void *h = dlopen(plugin, RTLD_NOW | RTLD_LOCAL);
  if (!h) {
    snprintf(err_buf, sizeof err_buf, "loading the PJRT plugin: %s", dlerror());
    return 1;
  }
  const PJRT_Api *(*get)(void) = (const PJRT_Api *(*)(void))dlsym(h, "GetPjrtApi");
  if (!get) {
    snprintf(err_buf, sizeof err_buf, "%s has no GetPjrtApi", plugin);
    return 1;
  }
  api = get();
  if (api->pjrt_api_version.major_version != PJRT_API_MAJOR) {
    snprintf(err_buf, sizeof err_buf, "PJRT API %d.%d, shim built for %d.%d",
             api->pjrt_api_version.major_version, api->pjrt_api_version.minor_version,
             PJRT_API_MAJOR, PJRT_API_MINOR);
    return 1;
  }
  // A plugin built against an older API has a shorter function table; only
  // call what it has.
  if (api->struct_size > offsetof(PJRT_Api, PJRT_Plugin_Initialize) &&
      api->PJRT_Plugin_Initialize) {
    PJRT_Plugin_Initialize_Args pi = {.struct_size = PJRT_Plugin_Initialize_Args_STRUCT_SIZE};
    if (failed(api->PJRT_Plugin_Initialize(&pi), "initialising the plugin")) return 1;
  }
  PJRT_Client_Create_Args cc = {.struct_size = PJRT_Client_Create_Args_STRUCT_SIZE};
  if (failed(api->PJRT_Client_Create(&cc), "creating the client")) return 1;
  PJRT_Client_AddressableDevices_Args ad = {
      .struct_size = PJRT_Client_AddressableDevices_Args_STRUCT_SIZE, .client = cc.client};
  if (failed(api->PJRT_Client_AddressableDevices(&ad), "listing devices")) return 1;
  if (ad.num_addressable_devices == 0) {
    snprintf(err_buf, sizeof err_buf, "the PJRT client has no devices");
    return 1;
  }
  client = cc.client;
  device = ad.addressable_devices[0];
  return 0;
}

// A serialized xla.CompileOptionsProto: executable_build_options (field 3) with
// num_replicas = 1 (field 4) and num_partitions = 1 (field 5). Empty options
// leave the replica count at 0, which XLA rejects.
static const char compile_options[] = {0x1a, 0x04, 0x20, 0x01, 0x28, 0x01};

#define CACHE_SIZE 64
static struct {
  char *code;
  PJRT_LoadedExecutable *exe;
  size_t num_outputs;
} cache[CACHE_SIZE];
static size_t cache_next = 0;

static int compile(const char *code, size_t len, PJRT_LoadedExecutable **exe, size_t *num_outputs) {
  for (size_t i = 0; i < CACHE_SIZE; i++)
    if (cache[i].code && strcmp(cache[i].code, code) == 0) {
      *exe = cache[i].exe;
      *num_outputs = cache[i].num_outputs;
      return 0;
    }
  PJRT_Program prog = {.struct_size = PJRT_Program_STRUCT_SIZE,
                       .code = (char *)code, .code_size = len,
                       .format = "mlir", .format_size = 4};
  PJRT_Client_Compile_Args ca = {.struct_size = PJRT_Client_Compile_Args_STRUCT_SIZE,
                                 .client = client, .program = &prog,
                                 .compile_options = compile_options,
                                 .compile_options_size = sizeof compile_options};
  if (failed(api->PJRT_Client_Compile(&ca), "compiling")) return 1;
  PJRT_LoadedExecutable_GetExecutable_Args ge = {
      .struct_size = PJRT_LoadedExecutable_GetExecutable_Args_STRUCT_SIZE,
      .loaded_executable = ca.executable};
  if (failed(api->PJRT_LoadedExecutable_GetExecutable(&ge), "reading the executable")) return 1;
  PJRT_Executable_NumOutputs_Args no = {.struct_size = PJRT_Executable_NumOutputs_Args_STRUCT_SIZE,
                                        .executable = ge.executable};
  int bad = failed(api->PJRT_Executable_NumOutputs(&no), "counting outputs");
  PJRT_Executable_Destroy_Args ed = {.struct_size = PJRT_Executable_Destroy_Args_STRUCT_SIZE,
                                     .executable = ge.executable};
  api->PJRT_Executable_Destroy(&ed);
  if (bad) return 1;
  // Evict the oldest entry.
  size_t slot = cache_next++ % CACHE_SIZE;
  if (cache[slot].code) {
    free(cache[slot].code);
    PJRT_LoadedExecutable_Destroy_Args d = {
        .struct_size = PJRT_LoadedExecutable_Destroy_Args_STRUCT_SIZE,
        .executable = cache[slot].exe};
    api->PJRT_LoadedExecutable_Destroy(&d);
  }
  cache[slot].code = strdup(code);
  cache[slot].exe = ca.executable;
  cache[slot].num_outputs = no.num_outputs;
  *exe = ca.executable;
  *num_outputs = no.num_outputs;
  return 0;
}

// How many times to run a program, and the fastest of the last program's runs.
static uint32_t reps = 1;
static double best_seconds = 0;

static double now(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return (double)t.tv_sec + 1e-9 * (double)t.tv_nsec;
}

LEAN_EXPORT lean_obj_res jp_set_reps(uint32_t n, lean_obj_arg world) {
  (void)world;
  reps = n ? n : 1;
  return lean_io_result_mk_ok(lean_box(0));
}

LEAN_EXPORT lean_obj_res jp_best_seconds(lean_obj_arg world) {
  (void)world;
  return lean_io_result_mk_ok(lean_box_float(best_seconds));
}

// jp_run (plugin code : @& String) (args : @& Array FloatArray)
//        (dims : @& Array (Array UInt64)) (f32 : UInt8) : IO (Array FloatArray)
LEAN_EXPORT lean_obj_res jp_run(b_lean_obj_arg plugin, b_lean_obj_arg code, b_lean_obj_arg args,
                                b_lean_obj_arg dims, uint8_t f32, lean_obj_arg world) {
  (void)world;
  if (init(lean_string_cstr(plugin))) return io_error(err_buf);
  size_t nargs = lean_array_size(args);
  if (lean_array_size(dims) != nargs) return io_error("jp_run: one shape per argument");

  PJRT_LoadedExecutable *exe;
  size_t nout;
  if (compile(lean_string_cstr(code), lean_string_size(code) - 1, &exe, &nout))
    return io_error(err_buf);

  PJRT_Buffer **in = calloc(nargs ? nargs : 1, sizeof *in);
  float **narrow = calloc(nargs ? nargs : 1, sizeof *narrow);
  PJRT_Buffer **out = calloc(nout ? nout : 1, sizeof *out);
  lean_object *result = NULL;
  int bad = 0;

  for (size_t i = 0; i < nargs && !bad; i++) {
    lean_object *a = lean_array_get_core(args, i);
    lean_object *d = lean_array_get_core(dims, i);
    size_t rank = lean_array_size(d);
    int64_t shape[8];
    if (rank > 8) {
      snprintf(err_buf, sizeof err_buf, "argument %zu has rank %zu > 8", i, rank);
      bad = 1;
      break;
    }
    size_t numel = 1;
    for (size_t r = 0; r < rank; r++) {
      shape[r] = (int64_t)lean_unbox_uint64(lean_array_get_core(d, r));
      numel *= (size_t)shape[r];
    }
    if (numel != lean_sarray_size(a)) {
      snprintf(err_buf, sizeof err_buf, "argument %zu has %zu floats, its shape %zu",
               i, lean_sarray_size(a), numel);
      bad = 1;
      break;
    }
    const void *host = lean_float_array_cptr(a);
    if (f32) {
      const double *src = lean_float_array_cptr(a);
      narrow[i] = malloc((numel ? numel : 1) * sizeof(float));
      for (size_t j = 0; j < numel; j++) narrow[i][j] = (float)src[j];
      host = narrow[i];
    }
    PJRT_Client_BufferFromHostBuffer_Args bh = {
        .struct_size = PJRT_Client_BufferFromHostBuffer_Args_STRUCT_SIZE,
        .client = client, .data = host,
        .type = f32 ? PJRT_Buffer_Type_F32 : PJRT_Buffer_Type_F64, .dims = shape, .num_dims = rank,
        .host_buffer_semantics = PJRT_HostBufferSemantics_kImmutableUntilTransferCompletes,
        .device = device};
    bad = failed(api->PJRT_Client_BufferFromHostBuffer(&bh), "copying an argument in");
    if (!bad) {
      in[i] = bh.buffer;
      bad = await_event(bh.done_with_host_buffer, "copying an argument in");
    }
  }

  if (!bad) {
    PJRT_ExecuteOptions eo = {.struct_size = PJRT_ExecuteOptions_STRUCT_SIZE};
    PJRT_Buffer *const *arg_lists[1] = {in};
    PJRT_Buffer **out_lists[1] = {out};
    PJRT_Event *done[1] = {NULL};
    PJRT_LoadedExecutable_Execute_Args ex = {
        .struct_size = PJRT_LoadedExecutable_Execute_Args_STRUCT_SIZE,
        .executable = exe, .options = &eo, .argument_lists = arg_lists,
        .num_devices = 1, .num_args = nargs, .output_lists = out_lists,
        .device_complete_events = done};
    for (uint32_t r = 0; r < reps && !bad; r++) {
      for (size_t i = 0; i < nout; i++) {  // the last run's results
        destroy_buffer(out[i]);
        out[i] = NULL;
      }
      done[0] = NULL;
      double start = now();
      bad = failed(api->PJRT_LoadedExecutable_Execute(&ex), "running");
      if (!bad) bad = await_event(done[0], "running");
      double took = now() - start;
      if (r == 0 || took < best_seconds) best_seconds = took;
    }
  }

  if (!bad) {
    result = lean_alloc_array(nout, nout);
    for (size_t i = 0; i < nout; i++) lean_array_set_core(result, i, lean_box(0));
    for (size_t i = 0; i < nout && !bad; i++) {
      PJRT_Buffer_ToHostBuffer_Args th = {.struct_size = PJRT_Buffer_ToHostBuffer_Args_STRUCT_SIZE,
                                          .src = out[i]};
      bad = failed(api->PJRT_Buffer_ToHostBuffer(&th), "sizing a result");
      if (bad) break;
      size_t n = th.dst_size / (f32 ? sizeof(float) : sizeof(double));
      lean_object *fa = lean_alloc_sarray(sizeof(double), n, n);
      float *tmp = f32 ? malloc((n ? n : 1) * sizeof(float)) : NULL;
      th.dst = f32 ? (void *)tmp : (void *)lean_float_array_cptr(fa);
      th.event = NULL;
      bad = failed(api->PJRT_Buffer_ToHostBuffer(&th), "copying a result out");
      if (!bad) bad = await_event(th.event, "copying a result out");
      if (f32) {
        double *dst = lean_float_array_cptr(fa);
        for (size_t j = 0; j < n; j++) dst[j] = (double)tmp[j];
        free(tmp);
      }
      lean_array_set_core(result, i, fa);
    }
  }

  for (size_t i = 0; i < nargs; i++) {
    destroy_buffer(in[i]);
    free(narrow[i]);
  }
  free(narrow);
  for (size_t i = 0; i < nout; i++) destroy_buffer(out[i]);
  free(in);
  free(out);
  if (bad) {
    if (result) lean_dec(result);
    return io_error(err_buf);
  }
  return lean_io_result_mk_ok(result);
}

// jp_api_version (plugin : @& String) : IO String — the plugin's PJRT API version.
LEAN_EXPORT lean_obj_res jp_api_version(b_lean_obj_arg plugin, lean_obj_arg world) {
  (void)world;
  if (init(lean_string_cstr(plugin))) return io_error(err_buf);
  char buf[64];
  snprintf(buf, sizeof buf, "%d.%d", api->pjrt_api_version.major_version,
           api->pjrt_api_version.minor_version);
  return lean_io_result_mk_ok(lean_mk_string(buf));
}

// jp_platform (plugin : @& String) : IO String — the client's platform name
// ("cpu", "METAL", ...).
LEAN_EXPORT lean_obj_res jp_platform(b_lean_obj_arg plugin, lean_obj_arg world) {
  (void)world;
  if (init(lean_string_cstr(plugin))) return io_error(err_buf);
  PJRT_Client_PlatformName_Args pn = {.struct_size = PJRT_Client_PlatformName_Args_STRUCT_SIZE,
                                      .client = client};
  if (failed(api->PJRT_Client_PlatformName(&pn), "reading the platform name")) return io_error(err_buf);
  char buf[128];
  snprintf(buf, sizeof buf, "%.*s", (int)pn.platform_name_size, pn.platform_name);
  return lean_io_result_mk_ok(lean_mk_string(buf));
}
