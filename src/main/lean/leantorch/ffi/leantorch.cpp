/*
 * Lean glue over tch's torch-sys C shim (torch_api.h, from tch-rs, pinned in
 * scripts/fetch-libtorch.sh). Every libtorch call goes through the shim, which
 * catches C++ exceptions and leaves the message in a thread-local; we turn that
 * into a Lean `IO.userError`. A tensor is a Lean external object whose finalizer
 * calls `at_free`, so Lean's reference counting owns it.
 *
 * Compiled as C++ because the shim's headers are C++; every entry point is
 * `extern "C"` so Lean's generated C calls it by name.
 */
#include <lean/lean.h>
#include <stdlib.h>
#include <string.h>
#include "torch_api.h"
#include "torch_api_generated.h"

extern "C" {

/* tch's codes: kinds follow at::ScalarType, devices are -1 CPU, i CUDA i, -2 MPS. */
#define KIND_DOUBLE 7

static lean_external_class *g_tensor_class = nullptr;

static void lt_finalize(void *p) { at_free((tensor)p); }
static void lt_foreach(void *p, b_lean_obj_arg f) { (void)p; (void)f; }

static lean_external_class *tensor_class(void) {
  if (g_tensor_class == NULL) g_tensor_class = lean_register_external_class(lt_finalize, lt_foreach);
  return g_tensor_class;
}

static inline tensor un(b_lean_obj_arg o) { return (tensor)lean_get_external_data(o); }

/* The pending libtorch error as an IO error, or NULL if there is none. */
static lean_obj_res take_err(void) {
  char *e = get_and_reset_last_err();
  if (e == NULL) return NULL;
  size_t n = strlen(e);
  while (n > 0 && (e[n - 1] == '\n' || e[n - 1] == ' ')) e[--n] = '\0';
  lean_object *r = lean_io_result_mk_error(lean_mk_io_user_error(lean_mk_string(e)));
  free(e);
  return r;
}

/* Wrap `t` as a Lean tensor after a shim call, or report the error. */
static lean_obj_res ok_tensor(tensor t) {
  lean_object *err = take_err();
  if (err != NULL) { if (t != NULL) at_free(t); return err; }
  if (t == NULL) return lean_io_result_mk_error(lean_mk_io_user_error(lean_mk_string("libtorch returned no tensor")));
  return lean_io_result_mk_ok(lean_alloc_external(tensor_class(), t));
}

static lean_obj_res ok_unit(void) {
  lean_object *err = take_err();
  return err != NULL ? err : lean_io_result_mk_ok(lean_box(0));
}

/* ---- construction and read-back ---- */

lean_obj_res lt_manual_seed(uint64_t seed) { at_manual_seed((int64_t)seed); return ok_unit(); }

lean_obj_res lt_of_float_array(b_lean_obj_arg data, b_lean_obj_arg shape) {
  size_t nd = lean_array_size(shape);
  int64_t dims[16];
  if (nd > 16) return lean_io_result_mk_error(lean_mk_io_user_error(lean_mk_string("more than 16 dimensions")));
  size_t numel = 1;
  for (size_t i = 0; i < nd; i++) {
    dims[i] = (int64_t)lean_unbox_uint64(lean_array_get_core(shape, i));
    numel *= (size_t)dims[i];
  }
  if (numel != lean_sarray_size(data))
    return lean_io_result_mk_error(lean_mk_io_user_error(lean_mk_string("data size does not match the shape")));
  return ok_tensor(at_tensor_of_data(lean_float_array_cptr(data), dims, nd, sizeof(double), KIND_DOUBLE));
}

lean_obj_res lt_shape(b_lean_obj_arg t) {
  size_t nd = at_dim(un(t));
  int64_t dims[16];
  if (nd > 16) return lean_io_result_mk_error(lean_mk_io_user_error(lean_mk_string("more than 16 dimensions")));
  at_shape(un(t), dims);
  lean_object *err = take_err();
  if (err != NULL) return err;
  lean_object *arr = lean_alloc_array(nd, nd);
  for (size_t i = 0; i < nd; i++) lean_array_set_core(arr, i, lean_box_uint64((uint64_t)dims[i]));
  return lean_io_result_mk_ok(arr);
}

/* Copy out as Float64, from any device and dtype. */
lean_obj_res lt_to_float_array(b_lean_obj_arg t) {
  tensor out[1] = {NULL};
  atg_to(out, un(t), -1);
  tensor cpu = out[0];
  if (cpu == NULL) { lean_object *e = take_err(); return e ? e : ok_unit(); }
  atg_to_dtype(out, cpu, KIND_DOUBLE, 0, 0);
  at_free(cpu);
  tensor dbl = out[0];
  if (dbl == NULL) { lean_object *e = take_err(); return e ? e : ok_unit(); }
  atg_contiguous(out, dbl);
  at_free(dbl);
  tensor c = out[0];
  if (c == NULL) { lean_object *e = take_err(); return e ? e : ok_unit(); }
  size_t nd = at_dim(c);
  int64_t dims[16];
  at_shape(c, dims);
  size_t numel = 1;
  for (size_t i = 0; i < nd; i++) numel *= (size_t)dims[i];
  lean_object *arr = lean_alloc_sarray(sizeof(double), numel, numel);
  at_copy_data(c, lean_float_array_cptr(arr), numel, sizeof(double));
  at_free(c);
  lean_object *err = take_err();
  if (err != NULL) { lean_dec(arr); return err; }
  return lean_io_result_mk_ok(arr);
}

lean_obj_res lt_to_device(b_lean_obj_arg t, int32_t device) {
  tensor out[1] = {NULL}; atg_to(out, un(t), device); return ok_tensor(out[0]);
}

lean_obj_res lt_to_kind(b_lean_obj_arg t, int32_t kind) {
  tensor out[1] = {NULL}; atg_to_dtype(out, un(t), kind, 0, 0); return ok_tensor(out[0]);
}

/* ---- operations ---- */

#define UNARY(name, call) \
  lean_obj_res name(b_lean_obj_arg a) { tensor out[1] = {NULL}; call(out, un(a)); return ok_tensor(out[0]); }
#define BINARY(name, call) \
  lean_obj_res name(b_lean_obj_arg a, b_lean_obj_arg b) { tensor out[1] = {NULL}; call(out, un(a), un(b)); return ok_tensor(out[0]); }

UNARY(lt_relu, atg_relu)
UNARY(lt_exp, atg_exp)
UNARY(lt_t, atg_t)
UNARY(lt_grad, atg_grad)
UNARY(lt_detach, atg_detach)
BINARY(lt_add, atg_add)
BINARY(lt_sub, atg_sub)
BINARY(lt_mul, atg_mul)
BINARY(lt_div, atg_div)
BINARY(lt_matmul, atg_matmul)

lean_obj_res lt_sum(b_lean_obj_arg a) { tensor out[1] = {NULL}; atg_sum(out, un(a), KIND_DOUBLE); return ok_tensor(out[0]); }

lean_obj_res lt_softmax(b_lean_obj_arg a, int64_t dim) {
  tensor out[1] = {NULL}; atg_softmax(out, un(a), dim, KIND_DOUBLE); return ok_tensor(out[0]);
}

/* `x Wᵀ + b`; pass `hasBias = 0` for no bias. */
lean_obj_res lt_linear(b_lean_obj_arg x, b_lean_obj_arg w, b_lean_obj_arg b, uint8_t hasBias) {
  tensor out[1] = {NULL}; atg_linear(out, un(x), un(w), hasBias ? un(b) : NULL); return ok_tensor(out[0]);
}

lean_obj_res lt_mul_scalar(b_lean_obj_arg a, double s) {
  scalar sc = ats_float(s);
  tensor out[1] = {NULL}; atg_mul_scalar(out, un(a), sc); ats_free(sc); return ok_tensor(out[0]);
}

/* ---- autograd ---- */

lean_obj_res lt_set_requires_grad(b_lean_obj_arg a, uint8_t r) {
  tensor out[1] = {NULL}; atg_set_requires_grad(out, un(a), r); return ok_tensor(out[0]);
}

lean_obj_res lt_backward(b_lean_obj_arg a) { at_backward(un(a), 0, 0); return ok_unit(); }

lean_obj_res lt_has_mps(lean_obj_arg unit) { (void)unit; return lean_io_result_mk_ok(lean_box(at_context_has_mps() ? 1 : 0)); }

}  // extern "C"
