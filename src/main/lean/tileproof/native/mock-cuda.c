// A stand-in for the NVIDIA driver, to test tileproof-cuda with no GPU.
//
// "Device" memory is host memory. A module is a real cubin, and launching a
// kernel checks the launch against it: the kernel must be in the cubin's symbol
// table, and the arguments are read back at the count and sizes the cubin itself
// records (.nv.info.NAME, EIATTR_KPARAM_INFO). The kernels the benchmark uses
// then run as plain C loops, chosen by name, so a wrong argument order, a wrong
// float width or a wrong grid gives a wrong answer. Any other kernel is refused.
// It says nothing about whether the cubin's code is right, or about speed.

#include <elf.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

enum { OK = 0, INVALID_VALUE = 1, INVALID_IMAGE = 200, NOT_FOUND = 500, NOT_SUPPORTED = 801 };

typedef struct {
  char name[256];
  int nparams;
  int size[64];
} Fn;

int cuInit(unsigned f) { (void)f; return OK; }
int cuDriverGetVersion(int *v) { *v = 12080; return OK; }
int cuDeviceGet(int *d, int i) { *d = 0; return i ? INVALID_VALUE : OK; }
int cuDeviceGetName(char *s, int n, int d) { (void)d; snprintf(s, n, "mock GPU (no hardware)"); return OK; }
int cuDeviceGetAttribute(int *v, int a, int d) {
  (void)d;
  switch (a) {
  case 75: *v = 8; return OK;
  case 76: *v = 0; return OK;
  case 97: *v = 163840; return OK;
  default: return INVALID_VALUE;
  }
}
int cuDevicePrimaryCtxRetain(void **c, int d) { (void)d; *c = (void *)1; return OK; }
int cuCtxSetCurrent(void *c) { (void)c; return OK; }
int cuGetErrorName(int r, const char **s) {
  *s = r == INVALID_IMAGE ? "MOCK_INVALID_IMAGE" : r == NOT_FOUND ? "MOCK_NOT_FOUND"
     : r == NOT_SUPPORTED ? "MOCK_KERNEL_NOT_WRITTEN" : "MOCK_INVALID_VALUE";
  return OK;
}

int cuModuleLoadData(void **m, const void *image) {
  if (memcmp(image, ELFMAG, SELFMAG) != 0) return INVALID_IMAGE;
  *m = (void *)image; // the shim's caller keeps it until the function is found
  return OK;
}

int cuModuleGetFunction(void **f, void *m, const char *name) {
  const char *base = m;
  const Elf64_Ehdr *eh = m;
  const Elf64_Shdr *sh = (const Elf64_Shdr *)(base + eh->e_shoff);
  const char *names = base + sh[eh->e_shstrndx].sh_offset;
  char text[300], info[300];
  snprintf(text, sizeof text, ".text.%s", name);
  snprintf(info, sizeof info, ".nv.info.%s", name);
  int have_text = 0;
  Fn *fn = calloc(1, sizeof *fn);
  snprintf(fn->name, sizeof fn->name, "%s", name);
  for (int i = 0; i < eh->e_shnum; i++) {
    const char *n = names + sh[i].sh_name;
    if (strcmp(n, text) == 0) have_text = 1;
    if (strcmp(n, info) != 0) continue;
    const unsigned char *p = (const unsigned char *)base + sh[i].sh_offset, *end = p + sh[i].sh_size;
    while (p + 4 <= end) {
      int format = p[0], attr = p[1];
      uint16_t len;
      memcpy(&len, p + 2, 2);
      p += 4;
      if (format != 4) continue; // the value is in the header
      if (attr == 0x17) {        // KPARAM_INFO: index, ordinal, offset, flags and size
        uint16_t ordinal;
        uint32_t last;
        memcpy(&ordinal, p + 4, 2);
        memcpy(&last, p + 8, 4);
        if (ordinal < 64) fn->size[ordinal] = (int)(last >> 18);
        if (ordinal + 1 > fn->nparams) fn->nparams = ordinal + 1;
      }
      p += len;
    }
  }
  if (!have_text || fn->nparams < 2) { free(fn); return NOT_FOUND; }
  *f = fn;
  return OK;
}
int cuFuncGetAttribute(int *v, int a, void *f) { (void)f; *v = a == 0 ? 1024 : 0; return OK; }
int cuFuncSetAttribute(void *f, int a, int v) { (void)f; (void)a; (void)v; return OK; }
int cuFuncSetCacheConfig(void *f, int c) { (void)f; (void)c; return OK; }

int cuMemAlloc_v2(unsigned long long *p, size_t n) { *p = (uintptr_t)aligned_alloc(256, (n + 255) / 256 * 256); return OK; }
int cuMemFree_v2(unsigned long long p) { free((void *)(uintptr_t)p); return OK; }
int cuMemcpyHtoD_v2(unsigned long long d, const void *s, size_t n) { memcpy((void *)(uintptr_t)d, s, n); return OK; }
int cuMemcpyDtoH_v2(void *d, unsigned long long s, size_t n) { memcpy(d, (void *)(uintptr_t)s, n); return OK; }

int cuEventCreate(double **e, unsigned f) { (void)f; *e = calloc(1, sizeof **e); return OK; }
int cuEventDestroy_v2(double *e) { free(e); return OK; }
int cuEventRecord(double *e, void *s) {
  (void)s;
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  *e = t.tv_sec * 1e3 + t.tv_nsec / 1e6;
  return OK;
}
int cuEventSynchronize(double *e) { (void)e; return OK; }
int cuEventElapsedTime(float *ms, double *a, double *b) { *ms = (float)(*b - *a); return OK; }

// The kernels, for either float width.
static int width;
static double at(void *p, long i) { return width == 4 ? ((float *)p)[i] : ((double *)p)[i]; }
static void put(void *p, long i, double v) {
  if (width == 4) ((float *)p)[i] = (float)v; else ((double *)p)[i] = v;
}
static int starts(const char *s, const char *p) {
  size_t n = strlen(p);
  return strncmp(s, p, n) == 0 && s[n] == '_';
}

// Block sizes in the kernel's name: matmul_64x64x32_f32 has 64, 64, 32.
static int blocks(const char *name, int *b) {
  const char *p = strchr(name, '_');
  int n = 0;
  while (p && n < 4) {
    b[n++] = atoi(p + 1);
    p = strchr(p + 1, 'x');
  }
  return n;
}

int cuLaunchKernel(void *f, unsigned gx, unsigned gy, unsigned gz, unsigned bx, unsigned by,
                   unsigned bz, unsigned shared, void *stream, void **params, void **extra) {
  (void)shared; (void)stream; (void)extra;
  Fn *fn = f;
  if (gz != 1 || by != 1 || bz != 1 || bx % 32 || bx == 0) return INVALID_VALUE;
  void *mat[8];
  int32_t size[8];
  int nm = 0, ns = 0, np = fn->nparams - 2, b[4] = {0};
  double scalar = 0;
  int has_scalar = 0;
  blocks(fn->name, b);
  width = strstr(fn->name, "_f32") ? 4 : 8;
  // Matrices, then 32-bit sizes, then at most one float; then Triton's scratch.
  int want_scalar = starts(fn->name, "attentionRes");
  for (int i = 0; i < np; i++) {
    if (want_scalar && i == np - 1) {
      if (fn->size[i] != width) return INVALID_VALUE;
      scalar = width == 4 ? *(float *)params[i] : *(double *)params[i];
      has_scalar = 1;
    } else if (fn->size[i] == 8 && ns == 0) {
      mat[nm++] = *(void **)params[i];
    } else if (fn->size[i] == 4) {
      size[ns++] = *(int32_t *)params[i];
    } else {
      return INVALID_VALUE;
    }
  }
  if (*(uint64_t *)params[np] != 0 || *(uint64_t *)params[np + 1] != 0) return INVALID_VALUE;
#define GRID(n, m) if (gx != (unsigned)(n) || gy != (unsigned)(m)) return INVALID_VALUE
#define CDIV(n, m) (((n) + (m) - 1) / (m))
  const char *k = fn->name;
  if (starts(k, "vadd") && nm == 3 && ns == 1) {
    GRID(CDIV(size[0], b[0]), 1);
    for (long i = 0; i < size[0]; i++) put(mat[2], i, at(mat[0], i) + at(mat[1], i));
    return OK;
  }
  if (starts(k, "matmul") && nm == 3 && ns == 3) { // a : N×K, b : K×M
    long N = size[0], K = size[1], M = size[2];
    GRID(CDIV(N, b[0]), CDIV(M, b[1]));
    double *row = malloc(M * sizeof *row);
    for (long i = 0; i < N; i++) {
      for (long j = 0; j < M; j++) row[j] = 0;
      for (long l = 0; l < K; l++) {
        double x = at(mat[0], i * K + l);
        for (long j = 0; j < M; j++) row[j] += x * at(mat[1], l * M + j);
      }
      for (long j = 0; j < M; j++) put(mat[2], i * M + j, row[j]);
    }
    free(row);
    return OK;
  }
  int relu = starts(k, "linearBiasRelu"), res = starts(k, "linearBiasRes");
  if ((starts(k, "linear") || relu || res) && ns == 3) { // x : N×I, w : O×I [, b] [, res], out
    long N = size[0], I = size[1], O = size[2];
    GRID(CDIV(N, b[0]), CDIV(O, b[1]));
    if (nm != (res ? 5 : relu ? 4 : 3)) return INVALID_VALUE;
    for (long i = 0; i < N; i++)
      for (long j = 0; j < O; j++) {
        double s = 0;
        for (long l = 0; l < I; l++) s += at(mat[0], i * I + l) * at(mat[1], j * I + l);
        if (relu || res) s += at(mat[2], j);
        if (relu && s < 0) s = 0;
        if (res) s += at(mat[3], i * O + j);
        put(mat[nm - 1], i * O + j, s);
      }
    return OK;
  }
  if (starts(k, "softmaxLoop") && nm == 2 && ns == 2) {
    long N = size[0], M = size[1];
    GRID(CDIV(N, b[0]), 1);
    for (long i = 0; i < N; i++) {
      double top = -INFINITY, sum = 0;
      for (long j = 0; j < M; j++) top = fmax(top, at(mat[0], i * M + j));
      for (long j = 0; j < M; j++) sum += exp(at(mat[0], i * M + j) - top);
      for (long j = 0; j < M; j++) put(mat[1], i * M + j, exp(at(mat[0], i * M + j) - top) / sum);
    }
    return OK;
  }
  if (starts(k, "attentionRes") && nm == 5 && ns == 4 && has_scalar) { // q k v res out, N K M D
    long N = size[0], K = size[1], M = size[2], D = size[3];
    GRID(CDIV(N, b[0]), 1);
    double *s = malloc(M * sizeof *s);
    for (long i = 0; i < N; i++) {
      double top = -INFINITY, sum = 0;
      for (long j = 0; j < M; j++) {
        s[j] = 0;
        for (long l = 0; l < K; l++) s[j] += at(mat[0], i * K + l) * at(mat[1], j * K + l);
        s[j] /= scalar;
        top = fmax(top, s[j]);
      }
      for (long j = 0; j < M; j++) sum += s[j] = exp(s[j] - top);
      for (long c = 0; c < D; c++) {
        double acc = 0;
        for (long j = 0; j < M; j++) acc += s[j] * at(mat[2], j * D + c);
        put(mat[4], i * D + c, acc / sum + at(mat[3], i * D + c));
      }
    }
    free(s);
    return OK;
  }
  return NOT_SUPPORTED;
}
