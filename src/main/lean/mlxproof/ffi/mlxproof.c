/*
 * MLX's C API for Lean. A Lean `Raw` is an mlx_array, or the message of the first thing that went wrong on
 * the way to it. MLX is lazy, so an operation only adds to a graph, and that is a pure function of its
 * arguments: it needs no `IO`, and an error waits in the result until something is read (`mlxp_eval`,
 * `mlxp_floats`, `mlxp_nats`).
 *
 * Every result is compared with the dtype and shape that its Lean type states (`done`).
 */
#include <lean/lean.h>
#include <stdio.h>
#include <string.h>
#pragma GCC diagnostic ignored "-Wunused-variable" /* in array.h */
#include "mlx/c/mlx.h"

typedef struct { mlx_array a; char *err; } raw;

#define MAX_DIMS 16
/* A list of numbers: a shape, axes, or positions. n < 0 if it has too many, or one that is no int. */
typedef struct { int d[MAX_DIMS]; int n; } ints;

/* ---- Errors ---- */

static _Thread_local char last_error[1024];

static void on_error(const char *msg, void *data) {
  (void)data;
  /* Calling back into Lean fails twice: keep the first message, which says why. */
  if (last_error[0] == 0) snprintf(last_error, sizeof last_error, "%s", msg);
}
__attribute__((constructor)) static void setup(void) { mlx_set_error_handler(on_error, NULL, NULL); }

static lean_object *io_error(const char *msg) { return lean_io_result_mk_error(lean_mk_io_user_error(lean_mk_string(msg))); }
static lean_object *io_last(void) {
  lean_object *r = io_error(last_error[0] ? last_error : "MLX failed without a message");
  last_error[0] = 0;
  return r;
}

/* ---- Lean's side of an array ---- */

static void raw_free(void *p) {
  raw *r = p;
  if (r->a.ctx) mlx_array_free(r->a);
  free(r->err);
  free(r);
}
static void raw_each(void *p, b_lean_obj_arg f) { (void)p; (void)f; }
static lean_external_class *raw_class(void) {
  static lean_external_class *volatile c = NULL;
  if (!c) c = lean_register_external_class(raw_free, raw_each); /* twice by two threads does no harm */
  return c;
}
static inline raw *un(b_lean_obj_arg o) { return lean_get_external_data(o); }
static lean_object *box_raw(mlx_array a, const char *err) {
  raw *r = malloc(sizeof *r);
  if (!r) lean_internal_panic_out_of_memory();
  r->a = a;
  r->err = err ? strdup(err) : NULL;
  return lean_alloc_external(raw_class(), r);
}
static lean_object *poison(const char *msg) { return box_raw((mlx_array){0}, msg); }

static ints list(b_lean_obj_arg l) {
  ints r = {.n = 0};
  for (; !lean_is_scalar(l); l = lean_ctor_get(l, 1)) {
    b_lean_obj_arg h = lean_ctor_get(l, 0);
    if (r.n == MAX_DIMS || !lean_is_scalar(h) || lean_unbox(h) > INT32_MAX) { r.n = -1; return r; }
    r.d[r.n++] = (int)lean_unbox(h);
  }
  return r;
}

static void show(char *to, size_t size, int n, const int *d, int dtype) {
  static const char *names[] = {"bool", "u8", "u16", "u32", "u64", "i8", "i16", "i32", "i64", "f16", "f32", "f64", "bf16", "c64"};
  int at = snprintf(to, size, "%s [", names[dtype]);
  for (int i = 0; i < n && at < (int)size; i++) at += snprintf(to + at, size - at, i ? ", %d" : "%d", d[i]);
  if (at < (int)size) snprintf(to + at, size - at, "]");
}

/* The result of an operation, which has to be what its Lean type says. */
static lean_object *done(int rc, mlx_array a, uint8_t dtype, b_lean_obj_arg shape) {
  if (rc != 0 || !a.ctx) {
    if (a.ctx) mlx_array_free(a);
    lean_object *r = poison(last_error[0] ? last_error : "MLX failed without a message");
    last_error[0] = 0;
    return r;
  }
  ints s = list(shape);
  int n = (int)mlx_array_ndim(a), dt = mlx_array_dtype(a);
  const int *d = mlx_array_shape(a);
  if (s.n != n || dt != dtype || memcmp(s.d, d, sizeof(int) * n) != 0) {
    char msg[512], got[200], want[200];
    show(got, sizeof got, n, d, dt);
    if (s.n < 0) snprintf(want, sizeof want, "a shape that is too large"); else show(want, sizeof want, s.n, s.d, dtype);
    snprintf(msg, sizeof msg, "MLX gave %s where the type says %s", got, want);
    mlx_array_free(a);
    return poison(msg);
  }
  return box_raw(a, NULL);
}

/* An argument that is an error makes the result that error. */
#define ARG(x) if (un(x)->err) return poison(un(x)->err)
#define A(x) (un(x)->a)
#define LIST(v, l) ints v = list(l); if (v.n < 0) return poison("a list of numbers that MLX cannot take")
#define SMALL(v, n) if (!lean_is_scalar(n) || lean_unbox(n) > INT32_MAX) return poison("a number that MLX cannot take"); int v = (int)lean_unbox(n)

/* The device's stream. MLX keeps one for each thread. */
static mlx_stream on(uint8_t dev) {
  static _Thread_local mlx_stream s[2];
  if (!s[dev].ctx) s[dev] = dev ? mlx_default_gpu_stream_new() : mlx_default_cpu_stream_new();
  return s[dev];
}

/* ---- In ---- */

LEAN_EXPORT lean_obj_res mlxp_of_floats(uint8_t dtype, b_lean_obj_arg xs, b_lean_obj_arg shape) {
  LIST(s, shape);
  size_t n = lean_sarray_size(xs), want = 1;
  const double *x = lean_float_array_cptr(xs);
  for (int i = 0; i < s.n; i++) want *= s.d[i];
  if (n != want) return poison("the number of floats is not the shape's");
  if (dtype == MLX_FLOAT64) return done(0, mlx_array_new_data(x, s.d, s.n, MLX_FLOAT64), dtype, shape);
  float *y = malloc(4 * n + 4);
  if (!y) lean_internal_panic_out_of_memory();
  for (size_t i = 0; i < n; i++) y[i] = (float)x[i];
  mlx_array f = mlx_array_new_data(y, s.d, s.n, MLX_FLOAT32);
  free(y);
  if (dtype == MLX_FLOAT32) return done(0, f, dtype, shape);
  mlx_array a = {0};
  int rc = mlx_astype(&a, f, dtype, on(0));
  mlx_array_free(f);
  return done(rc, a, dtype, shape);
}

/* Numbers as a file has them, copied. */
LEAN_EXPORT lean_obj_res mlxp_of_bytes(uint8_t dtype, b_lean_obj_arg bytes, b_lean_obj_arg off, b_lean_obj_arg shape) {
  LIST(s, shape);
  size_t want = mlx_dtype_size(dtype), size = lean_sarray_size(bytes);
  for (int i = 0; i < s.n; i++) want *= s.d[i];
  if (!lean_is_scalar(off) || lean_unbox(off) > size || want > size - lean_unbox(off)) return poison("too few bytes for the shape");
  return done(0, mlx_array_new_data(lean_sarray_cptr(bytes) + lean_unbox(off), s.d, s.n, dtype), dtype, shape);
}

LEAN_EXPORT lean_obj_res mlxp_of_nats(b_lean_obj_arg xs, b_lean_obj_arg shape) {
  LIST(s, shape);
  size_t n = lean_array_size(xs), want = 1;
  for (int i = 0; i < s.n; i++) want *= s.d[i];
  if (n != want) return poison("the number of indices is not the shape's");
  uint32_t *y = malloc(4 * n + 4);
  if (!y) lean_internal_panic_out_of_memory();
  for (size_t i = 0; i < n; i++) {
    b_lean_obj_arg v = lean_array_get_core(xs, i);
    if (!lean_is_scalar(v) || lean_unbox(v) > UINT32_MAX) { free(y); return poison("an index over 32 bits"); }
    y[i] = (uint32_t)lean_unbox(v);
  }
  mlx_array a = mlx_array_new_data(y, s.d, s.n, MLX_UINT32);
  free(y);
  return done(0, a, MLX_UINT32, shape);
}

LEAN_EXPORT lean_obj_res mlxp_full(uint8_t dev, uint8_t dtype, double v, b_lean_obj_arg shape) {
  LIST(s, shape);
  mlx_array x = dtype == MLX_FLOAT64 ? mlx_array_new_float64(v) : mlx_array_new_float32((float)v), a = {0};
  int rc = mlx_full(&a, s.d, s.n, x, dtype, on(dev));
  mlx_array_free(x);
  return done(rc, a, dtype, shape);
}

/* ---- Out ---- */

static int gather_args(b_lean_obj_arg xs, mlx_vector_array *v, lean_object **err) {
  *v = mlx_vector_array_new();
  for (size_t i = 0; i < lean_array_size(xs); i++) {
    raw *r = un(lean_array_get_core(xs, i));
    if (r->err) { mlx_vector_array_free(*v); *err = io_error(r->err); return 1; }
    mlx_vector_array_append_value(*v, r->a);
  }
  return 0;
}

LEAN_EXPORT lean_obj_res mlxp_eval(b_lean_obj_arg xs, uint8_t later) {
  mlx_vector_array v;
  lean_object *err;
  if (gather_args(xs, &v, &err)) return err;
  int rc = later ? mlx_async_eval(v) : mlx_eval(v);
  mlx_vector_array_free(v);
  return rc ? io_last() : lean_io_result_mk_ok(lean_box(0));
}

/* x as one row-major block of the given dtype, computed. */
static int block(mlx_array x, mlx_dtype to, mlx_array *out) {
  mlx_array y = {0};
  int rc = mlx_astype(&y, x, to, on(0));
  if (!rc) rc = mlx_contiguous(out, y, false, on(0));
  if (y.ctx) mlx_array_free(y);
  return rc ? rc : mlx_array_eval(*out);
}

LEAN_EXPORT lean_obj_res mlxp_floats(b_lean_obj_arg x) {
  if (un(x)->err) return io_error(un(x)->err);
  mlx_array y = {0};
  bool wide = mlx_array_dtype(A(x)) == MLX_FLOAT64;
  if (block(A(x), wide ? MLX_FLOAT64 : MLX_FLOAT32, &y)) { if (y.ctx) mlx_array_free(y); return io_last(); }
  size_t n = mlx_array_size(y);
  lean_object *r = lean_alloc_sarray(8, n, n);
  double *to = lean_float_array_cptr(r);
  if (n && wide) memcpy(to, mlx_array_data_float64(y), 8 * n);
  else if (n) { const float *from = mlx_array_data_float32(y); for (size_t i = 0; i < n; i++) to[i] = from[i]; }
  mlx_array_free(y);
  return lean_io_result_mk_ok(r);
}

LEAN_EXPORT lean_obj_res mlxp_nats(b_lean_obj_arg x) {
  if (un(x)->err) return io_error(un(x)->err);
  mlx_array y = {0};
  if (block(A(x), MLX_UINT32, &y)) { if (y.ctx) mlx_array_free(y); return io_last(); }
  size_t n = mlx_array_size(y);
  lean_object *r = lean_alloc_array(n, n);
  const uint32_t *from = n ? mlx_array_data_uint32(y) : NULL;
  for (size_t i = 0; i < n; i++) lean_array_set_core(r, i, lean_box(from[i]));
  mlx_array_free(y);
  return lean_io_result_mk_ok(r);
}

/* ---- Operations ---- */

LEAN_EXPORT lean_obj_res mlxp_check(b_lean_obj_arg x, uint8_t dtype, b_lean_obj_arg shape) {
  ARG(x);
  mlx_array a = mlx_array_new();
  int rc = mlx_array_set(&a, A(x));
  return done(rc, a, dtype, shape);
}

/* The order is that of `Unary` in Raw.lean. */
LEAN_EXPORT lean_obj_res mlxp_unary(uint8_t dev, uint8_t op, b_lean_obj_arg x, uint8_t dtype, b_lean_obj_arg shape) {
  static int (*const f[])(mlx_array *, const mlx_array, const mlx_stream) = {
      mlx_negative, mlx_exp, mlx_log, mlx_sqrt, mlx_square, mlx_sigmoid, mlx_tanh, mlx_abs};
  ARG(x);
  mlx_array a = {0};
  int rc = f[op](&a, A(x), on(dev));
  return done(rc, a, dtype, shape);
}

/* The order is that of `Binary` in Raw.lean. MLX broadcasts. */
LEAN_EXPORT lean_obj_res mlxp_binary(uint8_t dev, uint8_t op, b_lean_obj_arg x, b_lean_obj_arg y, uint8_t dtype, b_lean_obj_arg shape) {
  static int (*const f[])(mlx_array *, const mlx_array, const mlx_array, const mlx_stream) = {
      mlx_add, mlx_subtract, mlx_multiply, mlx_divide, mlx_maximum, mlx_minimum, mlx_floor_divide, mlx_matmul};
  ARG(x); ARG(y);
  mlx_array a = {0};
  int rc = f[op](&a, A(x), A(y), on(dev));
  return done(rc, a, dtype, shape);
}

/* Along one axis, which goes away. The order is that of `Reduce` in Raw.lean. */
LEAN_EXPORT lean_obj_res mlxp_reduce(uint8_t dev, uint8_t op, b_lean_obj_arg x, b_lean_obj_arg axis, uint8_t dtype, b_lean_obj_arg shape) {
  static int (*const f[])(mlx_array *, const mlx_array, int, bool, const mlx_stream) = {
      mlx_sum_axis, mlx_mean_axis, mlx_max_axis, mlx_min_axis, mlx_argmax_axis, mlx_logsumexp_axis};
  ARG(x);
  SMALL(ax, axis);
  mlx_array a = {0};
  int rc = f[op](&a, A(x), ax, false, on(dev));
  return done(rc, a, dtype, shape);
}

LEAN_EXPORT lean_obj_res mlxp_softmax(uint8_t dev, b_lean_obj_arg x, uint8_t dtype, b_lean_obj_arg shape) {
  ARG(x);
  mlx_array a = {0};
  int rc = mlx_softmax_axis(&a, A(x), -1, true, on(dev));
  return done(rc, a, dtype, shape);
}

LEAN_EXPORT lean_obj_res mlxp_astype(uint8_t dev, b_lean_obj_arg x, uint8_t dtype, b_lean_obj_arg shape) {
  ARG(x);
  mlx_array a = {0};
  int rc = mlx_astype(&a, A(x), dtype, on(dev));
  return done(rc, a, dtype, shape);
}

LEAN_EXPORT lean_obj_res mlxp_reshape(uint8_t dev, b_lean_obj_arg x, uint8_t dtype, b_lean_obj_arg shape) {
  ARG(x);
  LIST(s, shape);
  mlx_array a = {0};
  int rc = mlx_reshape(&a, A(x), s.d, s.n, on(dev));
  return done(rc, a, dtype, shape);
}

LEAN_EXPORT lean_obj_res mlxp_broadcast(uint8_t dev, b_lean_obj_arg x, uint8_t dtype, b_lean_obj_arg shape) {
  ARG(x);
  LIST(s, shape);
  mlx_array a = {0};
  int rc = mlx_broadcast_to(&a, A(x), s.d, s.n, on(dev));
  return done(rc, a, dtype, shape);
}

LEAN_EXPORT lean_obj_res mlxp_transpose(uint8_t dev, b_lean_obj_arg x, b_lean_obj_arg perm, uint8_t dtype, b_lean_obj_arg shape) {
  ARG(x);
  LIST(p, perm);
  mlx_array a = {0};
  int rc = mlx_transpose_axes(&a, A(x), p.d, p.n, on(dev));
  return done(rc, a, dtype, shape);
}

/* From `start`, as much as the result's shape says. MLX itself would cut a slice that runs over the end. */
static int box_of(mlx_array x, ints start, ints size, ints *stop, ints *step) {
  int n = (int)mlx_array_ndim(x);
  if (start.n != n || size.n != n) return 1;
  stop->n = step->n = n;
  for (int i = 0; i < n; i++) {
    if ((int64_t)start.d[i] + size.d[i] > mlx_array_dim(x, i)) return 1;
    stop->d[i] = start.d[i] + size.d[i];
    step->d[i] = 1;
  }
  return 0;
}

LEAN_EXPORT lean_obj_res mlxp_slice(uint8_t dev, b_lean_obj_arg x, b_lean_obj_arg start, uint8_t dtype, b_lean_obj_arg shape) {
  ARG(x);
  LIST(from, start);
  LIST(size, shape);
  ints to, step;
  if (box_of(A(x), from, size, &to, &step)) return poison("a slice runs over the end");
  mlx_array a = {0};
  int rc = mlx_slice(&a, A(x), from.d, from.n, to.d, to.n, step.d, step.n, on(dev));
  return done(rc, a, dtype, shape);
}

LEAN_EXPORT lean_obj_res mlxp_slice_update(uint8_t dev, b_lean_obj_arg x, b_lean_obj_arg y, b_lean_obj_arg start, uint8_t dtype, b_lean_obj_arg shape) {
  ARG(x); ARG(y);
  LIST(from, start);
  ints size = {.n = (int)mlx_array_ndim(A(y))}, to, step;
  if (size.n > MAX_DIMS) return poison("too many dimensions");
  memcpy(size.d, mlx_array_shape(A(y)), sizeof(int) * size.n);
  if (box_of(A(x), from, size, &to, &step)) return poison("an update runs over the end");
  mlx_array a = {0};
  int rc = mlx_slice_update(&a, A(x), A(y), from.d, from.n, to.d, to.n, step.d, step.n, on(dev));
  return done(rc, a, dtype, shape);
}

LEAN_EXPORT lean_obj_res mlxp_concat(uint8_t dev, b_lean_obj_arg x, b_lean_obj_arg y, uint8_t dtype, b_lean_obj_arg shape) {
  ARG(x); ARG(y);
  mlx_vector_array v = mlx_vector_array_new();
  mlx_vector_array_append_value(v, A(x));
  mlx_vector_array_append_value(v, A(y));
  mlx_array a = {0};
  int rc = mlx_concatenate_axis(&a, v, 0, on(dev));
  mlx_vector_array_free(v);
  return done(rc, a, dtype, shape);
}

/* Entries of the first axis. */
LEAN_EXPORT lean_obj_res mlxp_take(uint8_t dev, b_lean_obj_arg x, b_lean_obj_arg idx, uint8_t dtype, b_lean_obj_arg shape) {
  ARG(x); ARG(idx);
  mlx_array a = {0};
  int rc = mlx_take_axis(&a, A(x), A(idx), 0, on(dev));
  return done(rc, a, dtype, shape);
}

/* In each row, the entries that a row of indices names. */
LEAN_EXPORT lean_obj_res mlxp_take_along(uint8_t dev, b_lean_obj_arg x, b_lean_obj_arg idx, uint8_t dtype, b_lean_obj_arg shape) {
  ARG(x); ARG(idx);
  mlx_array a = {0};
  int rc = mlx_take_along_axis(&a, A(x), A(idx), -1, on(dev));
  return done(rc, a, dtype, shape);
}

/* Each row's indices, with those of its k smallest entries first. */
LEAN_EXPORT lean_obj_res mlxp_argpartition(uint8_t dev, b_lean_obj_arg x, b_lean_obj_arg k, uint8_t dtype, b_lean_obj_arg shape) {
  ARG(x);
  SMALL(kth, k);
  mlx_array a = {0};
  int rc = mlx_argpartition_axis(&a, A(x), kth - 1, -1, on(dev));
  return done(rc, a, dtype, shape);
}

LEAN_EXPORT lean_obj_res mlxp_argsort(uint8_t dev, b_lean_obj_arg x, uint8_t dtype, b_lean_obj_arg shape) {
  ARG(x);
  mlx_array a = {0};
  int rc = mlx_argsort_axis(&a, A(x), -1, on(dev));
  return done(rc, a, dtype, shape);
}

/* ---- Weights in groups ---- */

#define SOME(v) ((mlx_optional_int){.value = (v), .has_value = true})

/* x Wᵀ */
LEAN_EXPORT lean_obj_res mlxp_qmatmul(uint8_t dev, b_lean_obj_arg x, b_lean_obj_arg w, b_lean_obj_arg s, b_lean_obj_arg b,
                                      b_lean_obj_arg size, b_lean_obj_arg bits, uint8_t dtype, b_lean_obj_arg shape) {
  ARG(x); ARG(w); ARG(s); ARG(b);
  SMALL(g, size); SMALL(k, bits);
  mlx_array a = {0};
  int rc = mlx_quantized_matmul(&a, A(x), A(w), A(s), A(b), true, SOME(g), SOME(k), "affine", on(dev));
  return done(rc, a, dtype, shape);
}

/* x Wᵢᵀ, where idx says which W */
LEAN_EXPORT lean_obj_res mlxp_gather_qmm(uint8_t dev, b_lean_obj_arg x, b_lean_obj_arg w, b_lean_obj_arg s, b_lean_obj_arg b,
                                         b_lean_obj_arg idx, uint8_t sorted, b_lean_obj_arg size, b_lean_obj_arg bits, uint8_t dtype,
                                         b_lean_obj_arg shape) {
  ARG(x); ARG(w); ARG(s); ARG(b); ARG(idx);
  SMALL(g, size); SMALL(k, bits);
  mlx_array a = {0};
  int rc = mlx_gather_qmm(&a, A(x), A(w), A(s), A(b), (mlx_array){0}, A(idx), true, SOME(g), SOME(k), "affine", (mlx_array){0},
                          sorted, on(dev));
  return done(rc, a, dtype, shape);
}

LEAN_EXPORT lean_obj_res mlxp_dequantize(uint8_t dev, b_lean_obj_arg w, b_lean_obj_arg s, b_lean_obj_arg b, b_lean_obj_arg size,
                                         b_lean_obj_arg bits, uint8_t dtype, b_lean_obj_arg shape) {
  ARG(w); ARG(s); ARG(b);
  SMALL(g, size); SMALL(k, bits);
  mlx_array a = {0};
  int rc = mlx_dequantize(&a, A(w), A(s), A(b), SOME(g), SOME(k), "affine", (mlx_array){0}, (mlx_optional_dtype){.has_value = false}, on(dev));
  return done(rc, a, dtype, shape);
}

/* ---- MLX's own kernels for transformers ---- */

LEAN_EXPORT lean_obj_res mlxp_rms_norm(uint8_t dev, b_lean_obj_arg x, b_lean_obj_arg w, double eps, uint8_t dtype, b_lean_obj_arg shape) {
  ARG(x); ARG(w);
  mlx_array a = {0};
  int rc = mlx_fast_rms_norm(&a, A(x), A(w), (float)eps, on(dev));
  return done(rc, a, dtype, shape);
}

LEAN_EXPORT lean_obj_res mlxp_rope(uint8_t dev, b_lean_obj_arg x, b_lean_obj_arg dims, double base, b_lean_obj_arg offset, uint8_t dtype,
                                   b_lean_obj_arg shape) {
  ARG(x);
  SMALL(d, dims); SMALL(off, offset);
  mlx_array a = {0};
  int rc = mlx_fast_rope(&a, A(x), d, false, (mlx_optional_float){.value = (float)base, .has_value = true}, 1.0f, off, (mlx_array){0}, on(dev));
  return done(rc, a, dtype, shape);
}

/* With `causal`, the last query sees every key, the one before it all but the last, and so on. */
LEAN_EXPORT lean_obj_res mlxp_attention(uint8_t dev, b_lean_obj_arg q, b_lean_obj_arg k, b_lean_obj_arg v, double scale, uint8_t causal,
                                        uint8_t dtype, b_lean_obj_arg shape) {
  ARG(q); ARG(k); ARG(v);
  mlx_array a = {0};
  int rc = mlx_fast_scaled_dot_product_attention(&a, A(q), A(k), A(v), (float)scale, causal ? "causal" : "", (mlx_array){0},
                                                 (mlx_array){0}, false, on(dev));
  return done(rc, a, dtype, shape);
}

/* ---- Gradients ---- */

/* Call a Lean function of an array of arrays, which gives one. */
static int call_lean(mlx_vector_array *res, const mlx_vector_array in, void *f) {
  size_t n = mlx_vector_array_size(in);
  lean_object *xs = lean_alloc_array(n, n);
  for (size_t i = 0; i < n; i++) {
    mlx_array a = mlx_array_new();
    mlx_vector_array_get(&a, in, i);
    lean_array_set_core(xs, i, box_raw(a, NULL));
  }
  lean_inc((lean_object *)f);
  lean_object *y = lean_apply_1((lean_object *)f, xs);
  int rc = un(y)->err != NULL;
  if (rc) on_error(un(y)->err, NULL); else rc = mlx_vector_array_set_value(res, A(y));
  lean_dec(y);
  return rc;
}

/* f(xs), a scalar, and its gradient by each of xs; or one error. MLX starts the backward pass on its default device,
   which on a Mac is the GPU: a gradient on the CPU has to say otherwise, or float64 is refused. */
LEAN_EXPORT lean_obj_res mlxp_value_and_grad(uint8_t dev, b_lean_obj_arg f, b_lean_obj_arg xs) {
  size_t n = lean_array_size(xs);
  lean_object *out = lean_alloc_array(0, n + 1);
  mlx_vector_array in = mlx_vector_array_new(), val = mlx_vector_array_new(), grads = mlx_vector_array_new();
  int *which = malloc(sizeof(int) * (n + 1)), rc = 0;
  if (!which) lean_internal_panic_out_of_memory();
  for (size_t i = 0; i < n && !rc; i++) {
    raw *r = un(lean_array_get_core(xs, i));
    which[i] = (int)i;
    if (r->err) { on_error(r->err, NULL); rc = 1; } else rc = mlx_vector_array_append_value(in, r->a);
  }
  if (!rc) {
    mlx_closure fun = mlx_closure_new_func_payload(call_lean, (void *)f, NULL);
    mlx_closure_value_and_grad both = mlx_closure_value_and_grad_new();
    rc = mlx_value_and_grad(&both, fun, which, n);
    mlx_device was = mlx_device_new(), here = mlx_device_new_type(dev ? MLX_GPU : MLX_CPU, 0);
    if (!rc) rc = mlx_get_default_device(&was) || mlx_set_default_device(here);
    if (!rc) {
      rc = mlx_closure_value_and_grad_apply(&val, &grads, both, in);
      mlx_set_default_device(was);
    }
    mlx_device_free(was); mlx_device_free(here);
    mlx_closure_value_and_grad_free(both);
    mlx_closure_free(fun);
  }
  if (!rc && (mlx_vector_array_size(val) != 1 || mlx_vector_array_size(grads) != n)) { on_error("MLX gave other than one gradient for each argument", NULL); rc = 1; }
  if (rc) {
    out = lean_array_push(out, poison(last_error[0] ? last_error : "MLX failed without a message"));
  } else {
    for (size_t i = 0; i <= n; i++) {
      mlx_array a = mlx_array_new();
      mlx_vector_array_get(&a, i ? grads : val, i ? i - 1 : 0);
      out = lean_array_push(out, box_raw(a, NULL));
    }
  }
  last_error[0] = 0;
  free(which);
  mlx_vector_array_free(in); mlx_vector_array_free(val); mlx_vector_array_free(grads);
  return out;
}

/* ---- The library ---- */

LEAN_EXPORT lean_obj_res mlxp_version(b_lean_obj_arg u) {
  mlx_string s = mlx_string_new();
  mlx_version(&s);
  lean_object *r = lean_mk_string(mlx_string_data(s));
  mlx_string_free(s);
  return lean_io_result_mk_ok(r);
}
LEAN_EXPORT lean_obj_res mlxp_has_gpu(b_lean_obj_arg u) {
  bool b = false;
  if (mlx_metal_is_available(&b)) return io_last();
  return lean_io_result_mk_ok(lean_box(b));
}
// What MLX keeps of freed memory, to use again. By default that is nearly all of a Mac's.
LEAN_EXPORT lean_obj_res mlxp_cache_limit(size_t bytes) {
  size_t before;
  if (mlx_set_cache_limit(&before, bytes)) return io_last();
  return lean_io_result_mk_ok(lean_box(0));
}

LEAN_EXPORT lean_obj_res mlxp_peak(uint8_t reset) {
  size_t n = 0;
  if (reset ? mlx_reset_peak_memory() : mlx_get_peak_memory(&n)) return io_last();
  return lean_io_result_mk_ok(lean_usize_to_nat(n));
}
