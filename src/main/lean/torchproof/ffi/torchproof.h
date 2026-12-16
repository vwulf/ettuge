/*
 * Shared glue for torchproof's C++ files: the Lean tensor object and turning the
 * shim's thread-local error into an `IO.userError`. Included by the hand-bound
 * spike (torchproof.cpp) and the generated ops (ops.cpp).
 */
#pragma once
#include <lean/lean.h>
#include <stdlib.h>
#include <string.h>
#include <vector>
#include "torch_api.h"
#include "torch_api_generated.h"

/* tch's codes: kinds follow at::ScalarType, devices are -1 CPU, i CUDA i, -2 MPS. */
#define KIND_DOUBLE 7

/* The one external class for tensors; its finalizer calls `at_free`. */
extern "C" lean_external_class *tensor_class(void);

static inline tensor un(b_lean_obj_arg o) { return (tensor)lean_get_external_data(o); }

/* An `Option Tensor` as the shim's nullable tensor. */
static inline tensor opt_tensor(b_lean_obj_arg o) { return lean_is_scalar(o) ? nullptr : un(lean_ctor_get(o, 0)); }

static inline int64_t opt_i64_v(b_lean_obj_arg o) { return lean_is_scalar(o) ? 0 : (int64_t)lean_unbox_uint64(lean_ctor_get(o, 0)); }
static inline double opt_f64_v(b_lean_obj_arg o) { return lean_is_scalar(o) ? 0.0 : lean_unbox_float(lean_ctor_get(o, 0)); }

/* The pending libtorch error as an IO error, or NULL if there is none. */
static inline lean_obj_res take_err(void) {
  char *e = get_and_reset_last_err();
  if (e == NULL) return NULL;
  size_t n = strlen(e);
  while (n > 0 && (e[n - 1] == '\n' || e[n - 1] == ' ')) e[--n] = '\0';
  lean_object *r = lean_io_result_mk_error(lean_mk_io_user_error(lean_mk_string(e)));
  free(e);
  return r;
}

static inline lean_obj_res io_error(const char *msg) {
  return lean_io_result_mk_error(lean_mk_io_user_error(lean_mk_string(msg)));
}

static inline lean_object *box_tensor(tensor t) { return lean_alloc_external(tensor_class(), t); }

/* Wrap `t` as a Lean tensor after a shim call, or report the error. */
static inline lean_obj_res ok_tensor(tensor t) {
  lean_object *err = take_err();
  if (err != NULL) { if (t != NULL) at_free(t); return err; }
  if (t == NULL) return io_error("libtorch returned no tensor");
  return lean_io_result_mk_ok(box_tensor(t));
}

/* The first `n` outputs as a right-nested tuple `t0 × (t1 × …)`. */
static inline lean_obj_res ok_tensors(tensor *out, int n) {
  lean_object *err = take_err();
  bool missing = false;
  for (int i = 0; i < n; i++) missing = missing || out[i] == NULL;
  if (err != NULL || missing) {
    for (int i = 0; i < n; i++) if (out[i] != NULL) at_free(out[i]);
    return err != NULL ? err : io_error("libtorch returned no tensor");
  }
  lean_object *r = box_tensor(out[n - 1]);
  for (int i = n - 2; i >= 0; i--) {
    lean_object *p = lean_alloc_ctor(0, 2, 0);
    lean_ctor_set(p, 0, box_tensor(out[i]));
    lean_ctor_set(p, 1, r);
    r = p;
  }
  return lean_io_result_mk_ok(r);
}

/* A null-terminated, malloc'd list of tensors as an `Array Tensor`. */
static inline lean_obj_res ok_list(tensor *ts) {
  lean_object *err = take_err();
  if (err != NULL || ts == NULL) {
    if (ts != NULL) { for (tensor *p = ts; *p != NULL; p++) at_free(*p); free(ts); }
    return err != NULL ? err : io_error("libtorch returned no tensors");
  }
  size_t n = 0;
  while (ts[n] != NULL) n++;
  lean_object *arr = lean_alloc_array(n, n);
  for (size_t i = 0; i < n; i++) lean_array_set_core(arr, i, box_tensor(ts[i]));
  free(ts);
  return lean_io_result_mk_ok(arr);
}

static inline lean_obj_res ok_unit(void) {
  lean_object *err = take_err();
  return err != NULL ? err : lean_io_result_mk_ok(lean_box(0));
}

/* A boxed scalar result, or the pending error. */
static inline lean_obj_res ok_box(lean_object *v) {
  lean_object *err = take_err();
  if (err != NULL) { lean_dec(v); return err; }
  return lean_io_result_mk_ok(v);
}

/* An `Array Int64` (or none, given NULL) as a pointer and length. The vector
 * always has capacity, so an empty but present list is never passed as NULL,
 * which the shim reads as none. */
struct I64s {
  std::vector<int64_t> v;
  bool none;
  explicit I64s(b_lean_obj_arg arr) : none(arr == nullptr) {
    v.reserve(1);
    if (arr != nullptr)
      for (size_t i = 0; i < lean_array_size(arr); i++)
        v.push_back((int64_t)lean_unbox_uint64(lean_array_get_core(arr, i)));
  }
  int64_t *data() { return none ? nullptr : v.data(); }
  int len() { return (int)v.size(); }
};

/* An `Array Tensor`, or with `opt` an `Array (Option Tensor)`, as the shim's list. */
struct Tensors {
  std::vector<tensor> v;
  Tensors(b_lean_obj_arg arr, bool opt) {
    v.reserve(1);
    for (size_t i = 0; i < lean_array_size(arr); i++) {
      lean_object *o = lean_array_get_core(arr, i);
      v.push_back(opt ? opt_tensor(o) : un(o));
    }
  }
  tensor *data() { return v.data(); }
  int len() { return (int)v.size(); }
};
