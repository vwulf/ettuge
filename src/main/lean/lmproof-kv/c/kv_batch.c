/*
 * kv_batch.c: the loops of LMProofKv/Batch.lean and Handoff.lean, over many rows at once.
 *
 * Their definitions are in those files, by way of lmproof's own functions. Every sum here
 * adds the same products in the same order, so the results have the same bits. What
 * differs is that eight sums run side by side, which needs the weights and the keys
 * packed: eight rows are stored interleaved, a "panel". Compiled without fused
 * multiply-add (-ffp-contract=off), which would round once where Lean rounds twice.
 */
#include <lean/lean.h>
#include <math.h>
#include <string.h>

#define W 8 /* rows in a panel; LMProofKv.Batch.lanes */

typedef double v8 __attribute__((vector_size(64), aligned(8), may_alias));

/* A copy of each loop for each width of vector; the machine's own is taken at start-up. */
#if defined(__x86_64__) && defined(__GNUC__) && !defined(__clang__)
#define WIDE __attribute__((target_clones("arch=x86-64-v4", "arch=x86-64-v3", "default")))
#else
#define WIDE
#endif

static lean_object *floats(size_t n) { return lean_alloc_sarray(sizeof(double), n, n); }
static size_t panels(size_t n) { return (n + W - 1) / W; }

/* Row j of `P` is at P[j / W * W * w + l * W + j % W]. */
static void put_rows(double *P, size_t at, size_t rows, size_t w, const double *x) {
  for (size_t r = 0; r < rows; r++) {
    double *b = P + (at + r) / W * W * w + (at + r) % W;
    for (size_t l = 0; l < w; l++) b[l * W] = x[r * w + l];
  }
}

/* `rows` rows of width `w` after the `len` that `P` has. Numbers that `x` lacks count as zero. */
LEAN_EXPORT lean_obj_res lmproof_kv_pack_rows(b_lean_obj_arg w_, b_lean_obj_arg len_, b_lean_obj_arg rows_,
                                              lean_obj_arg P, b_lean_obj_arg x_) {
  size_t w = lean_usize_of_nat(w_), len = lean_usize_of_nat(len_), rows = lean_usize_of_nat(rows_);
  size_t have = lean_sarray_size(P), need = panels(len + rows) * W * w, xs = lean_sarray_size(x_);
  if (!lean_is_exclusive(P) || lean_sarray_capacity(P) < need) {
    size_t cap = lean_sarray_capacity(P) < need && len > 0 && need < 2 * have ? 2 * have : need;
    if (cap < have) cap = have;
    lean_object *out = lean_alloc_sarray(sizeof(double), have, cap);
    memcpy(lean_float_array_cptr(out), lean_float_array_cptr(P), have * sizeof(double));
    lean_dec_ref(P);
    P = out;
  }
  double *p = lean_float_array_cptr(P);
  if (need > have) {
    memset(p + have, 0, (need - have) * sizeof(double));
    lean_sarray_set_size(P, need);
  }
  if (xs >= rows * w) put_rows(p, len, rows, w, lean_float_array_cptr(x_));
  else {
    const double *x = lean_float_array_cptr(x_);
    for (size_t r = 0; r < rows; r++)
      for (size_t l = 0; l < w; l++)
        p[(len + r) / W * W * w + l * W + (len + r) % W] = r * w + l < xs ? x[r * w + l] : 0.0;
  }
  return P;
}

/* Rows `start` to `start + n` of P, one after the other. */
LEAN_EXPORT lean_obj_res lmproof_kv_rows(b_lean_obj_arg w_, b_lean_obj_arg start_, b_lean_obj_arg n_,
                                         b_lean_obj_arg P_) {
  size_t w = lean_usize_of_nat(w_), start = lean_usize_of_nat(start_), n = lean_usize_of_nat(n_);
  if (lean_sarray_size(P_) < panels(start + n) * W * w) lean_internal_panic("lmproof_kv_rows: too few rows");
  lean_object *out = floats(n * w);
  double *y = lean_float_array_cptr(out);
  const double *P = lean_float_array_cptr(P_);
  for (size_t r = 0; r < n; r++) {
    const double *b = P + (start + r) / W * W * w + (start + r) % W;
    for (size_t l = 0; l < w; l++) y[r * w + l] = b[l * W];
  }
  return out;
}

LEAN_EXPORT lean_obj_res lmproof_kv_cut(b_lean_obj_arg x_, b_lean_obj_arg i_, b_lean_obj_arg j_) {
  size_t n = lean_sarray_size(x_), i = lean_usize_of_nat(i_), j = lean_usize_of_nat(j_);
  if (j > n) j = n;
  if (i > j) i = j;
  lean_object *out = floats(j - i);
  memcpy(lean_float_array_cptr(out), lean_float_array_cptr(x_) + i, (j - i) * sizeof(double));
  return out;
}

/* The first n numbers, in the same memory if nobody else has it. */
LEAN_EXPORT lean_obj_res lmproof_kv_shrink(lean_obj_arg x, b_lean_obj_arg n_) {
  size_t n = lean_usize_of_nat(n_);
  if (n >= lean_sarray_size(x)) return x;
  if (lean_is_exclusive(x)) { lean_sarray_set_size(x, n); return x; }
  lean_object *out = floats(n);
  memcpy(lean_float_array_cptr(out), lean_float_array_cptr(x), n * sizeof(double));
  lean_dec_ref(x);
  return out;
}

/* R rows of x (each k long) with one panel, and its first `some` sums into y. */
static inline __attribute__((always_inline)) void mat_block(size_t R, size_t k, const double *a, const double *b,
                                                            double *y, size_t o, size_t some) {
  v8 s[6] = {{0}};
  for (size_t l = 0; l < k; l++) {
    v8 v = *(const v8 *)(b + l * W);
    for (size_t r = 0; r < R; r++) s[r] += a[r * k + l] * v;
  }
  for (size_t r = 0; r < R; r++) memcpy(y + r * o, &s[r], some * sizeof(double));
}

/* Rows `lo` to `hi` of x with every panel of p, six at a time: as many sums as fit in
 * registers. */
WIDE static void mat_rows(size_t lo, size_t hi, size_t o, size_t k, const double *x, const double *p, double *y) {
  for (size_t c = 0; c < o; c += W) {
    const double *b = p + c * k;
    size_t some = o - c < W ? o - c : W, r = lo;
    for (; r + 6 <= hi; r += 6) mat_block(6, k, x + r * k, b, y + r * o + c, o, some);
    const double *a = x + r * k;
    double *z = y + r * o + c;
    switch (hi - r) {
      case 1: mat_block(1, k, a, b, z, o, some); break;
      case 2: mat_block(2, k, a, b, z, o, some); break;
      case 3: mat_block(3, k, a, b, z, o, some); break;
      case 4: mat_block(4, k, a, b, z, o, some); break;
      case 5: mat_block(5, k, a, b, z, o, some); break;
    }
  }
}

/* y[r, c] = sum over l of x[r, l] * w[c, l], with w packed. */
LEAN_EXPORT lean_obj_res lmproof_kv_mat_packed(b_lean_obj_arg n_, b_lean_obj_arg o_, b_lean_obj_arg i_,
                                               b_lean_obj_arg x_, b_lean_obj_arg p_) {
  size_t n = lean_usize_of_nat(n_), o = lean_usize_of_nat(o_), k = lean_usize_of_nat(i_);
  if (lean_sarray_size(x_) < n * k || lean_sarray_size(p_) < panels(o) * W * k)
    lean_internal_panic("lmproof_kv_mat_packed: too few numbers");
  lean_object *out = floats(n * o);
  /* 48 rows of x stay in the second cache while all the weights go by. */
  for (size_t r = 0; r < n; r += 48)
    mat_rows(r, r + 48 < n ? r + 48 : n, o, k, lean_float_array_cptr(x_), lean_float_array_cptr(p_),
             lean_float_array_cptr(out));
  return out;
}

static void softmax(size_t len, double *s) {
  double mx = -1.0e300, sum = 0;
  for (size_t j = 0; j < len; j++) if (mx < s[j]) mx = s[j];
  for (size_t j = 0; j < len; j++) { s[j] = exp(s[j] - mx); sum += s[j]; }
  for (size_t j = 0; j < len; j++) s[j] /= sum;
}

/* One query head over the first `len` rows: K points at the head's part of the first
 * panel, V at its part of the first row. s has room for whole panels. */
WIDE static void attend(size_t len, size_t kw, size_t hd, double scale, const double *q, const double *K,
                        const double *V, double *s, double *z) {
  size_t np = panels(len), j = 0;
  for (; j + 4 <= np; j += 4) {
    const double *b = K + j * W * kw;
    v8 s0 = {0}, s1 = {0}, s2 = {0}, s3 = {0};
    for (size_t l = 0; l < hd; l++) {
      s0 += q[l] * *(const v8 *)(b + l * W);
      s1 += q[l] * *(const v8 *)(b + (kw + l) * W);
      s2 += q[l] * *(const v8 *)(b + (2 * kw + l) * W);
      s3 += q[l] * *(const v8 *)(b + (3 * kw + l) * W);
    }
    *(v8 *)(s + j * W) = s0 * scale;
    *(v8 *)(s + (j + 1) * W) = s1 * scale;
    *(v8 *)(s + (j + 2) * W) = s2 * scale;
    *(v8 *)(s + (j + 3) * W) = s3 * scale;
  }
  for (; j < np; j++) {
    const double *b = K + j * W * kw;
    v8 t = {0};
    for (size_t l = 0; l < hd; l++) t += q[l] * *(const v8 *)(b + l * W);
    *(v8 *)(s + j * W) = t * scale;
  }
  softmax(len, s);
  size_t l = 0;
  for (; l + 4 * W <= hd; l += 4 * W) {
    v8 z0 = {0}, z1 = {0}, z2 = {0}, z3 = {0};
    for (j = 0; j < len; j++) {
      const double *b = V + j * kw + l;
      z0 += s[j] * *(const v8 *)b;
      z1 += s[j] * *(const v8 *)(b + W);
      z2 += s[j] * *(const v8 *)(b + 2 * W);
      z3 += s[j] * *(const v8 *)(b + 3 * W);
    }
    *(v8 *)(z + l) = z0;
    *(v8 *)(z + l + W) = z1;
    *(v8 *)(z + l + 2 * W) = z2;
    *(v8 *)(z + l + 3 * W) = z3;
  }
  for (; l < hd; l++) {
    double t = 0;
    for (j = 0; j < len; j++) t += s[j] * V[j * kw + l];
    z[l] = t;
  }
}

/* The same for six rows of queries, `qw` apart, the first over `len` rows and each over one
 * more than the last. They go over the keys and values together, so those come from
 * memory once. s has room for six rows of whole panels, `sw` apart. */
WIDE static void attend6(size_t len, size_t kw, size_t hd, size_t qw, double scale, const double *q,
                         const double *K, const double *V, double *s, size_t sw, double *z) {
  for (size_t j = 0; j < panels(len + 5); j++) {
    const double *b = K + j * W * kw;
    v8 t[6] = {{0}};
    for (size_t l = 0; l < hd; l++) {
      v8 v = *(const v8 *)(b + l * W);
      for (size_t r = 0; r < 6; r++) t[r] += q[r * qw + l] * v;
    }
    for (size_t r = 0; r < 6; r++) *(v8 *)(s + r * sw + j * W) = t[r] * scale;
  }
  for (size_t r = 0; r < 6; r++) softmax(len + r, s + r * sw);
  size_t l = 0;
  for (; l + W <= hd; l += W) {
    v8 t[6] = {{0}};
    for (size_t j = 0; j < len; j++) {
      v8 v = *(const v8 *)(V + j * kw + l);
      for (size_t r = 0; r < 6; r++) t[r] += s[r * sw + j] * v;
    }
    for (size_t r = 0; r < 6; r++) {
      for (size_t j = len; j < len + r; j++) t[r] += s[r * sw + j] * *(const v8 *)(V + j * kw + l);
      *(v8 *)(z + r * qw + l) = t[r];
    }
  }
  for (; l < hd; l++)
    for (size_t r = 0; r < 6; r++) {
      double t = 0;
      for (size_t j = 0; j < len + r; j++) t += s[r * sw + j] * V[j * kw + l];
      z[r * qw + l] = t;
    }
}

/* Rows `from` to `from + n` of the queries, the first over `len + 1` keys and values,
 * the next over one more, and so on. */
LEAN_EXPORT lean_obj_res lmproof_kv_attend_rows(b_lean_obj_arg nh_, b_lean_obj_arg nkv_, b_lean_obj_arg hd_,
                                                b_lean_obj_arg len_, b_lean_obj_arg from_, b_lean_obj_arg n_,
                                                b_lean_obj_arg q_, b_lean_obj_arg k_, b_lean_obj_arg v_) {
  size_t nh = lean_usize_of_nat(nh_), nkv = lean_usize_of_nat(nkv_), hd = lean_usize_of_nat(hd_);
  size_t len = lean_usize_of_nat(len_), from = lean_usize_of_nat(from_), n = lean_usize_of_nat(n_);
  size_t kw = nkv * hd, qw = nh * hd;
  if (nkv == 0 || nh % nkv != 0 || lean_sarray_size(q_) < (from + n) * qw ||
      lean_sarray_size(k_) < panels(len + n) * W * kw || lean_sarray_size(v_) < (len + n) * kw)
    lean_internal_panic("lmproof_kv_attend_rows: sizes do not fit");
  const double *Q = lean_float_array_cptr(q_) + from * qw, *K = lean_float_array_cptr(k_),
               *V = lean_float_array_cptr(v_);
  double scale = 1 / sqrt((double)hd);
  lean_object *out = floats(n * qw), *tmp = floats(6 * panels(len + n) * W);
  double *y = lean_float_array_cptr(out), *s = lean_float_array_cptr(tmp);
  /* Head by head, so that one head's keys and values stay near. */
  for (size_t h = 0; h < nh; h++) {
    size_t ko = h / (nh / nkv) * hd, r = 0;
    for (; r + 6 <= n; r += 6)
      attend6(len + r + 1, kw, hd, qw, scale, Q + r * qw + h * hd, K + ko * W, V + ko, s, panels(len + n) * W,
              y + r * qw + h * hd);
    for (; r < n; r++)
      attend(len + r + 1, kw, hd, scale, Q + r * qw + h * hd, K + ko * W, V + ko, s, y + r * qw + h * hd);
  }
  lean_dec_ref(tmp);
  return out;
}
