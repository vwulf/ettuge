/*
 * kv_batch.c: the loops of LMProofKv/Batch.lean, Paged.lean and Handoff.lean, over many rows at once.
 *
 * Their definitions are in those files, by way of lmproof's own functions. Every sum here
 * adds the same products in the same order, so the results have the same bits. What
 * differs is that eight sums run side by side, which needs the weights and the keys
 * packed: eight rows are stored interleaved, a "panel". Compiled without fused
 * multiply-add (-ffp-contract=off), which would round once where Lean rounds twice.
 */
#include <lean/lean.h>
#include <math.h>
#include <stdlib.h>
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

/* Where a text's rows are. Without a table they stand one after the other; with one, row r is
 * row `t[r / B] * B + r % B`. The two are the same code, compiled twice. */
typedef struct {
  const size_t *t;
  size_t B;
} rows_at;

#define INLINE static inline __attribute__((always_inline))

/* The first row of panel j. */
INLINE size_t panel_row(rows_at at, size_t j) {
  if (!at.t) return j * W;
  size_t r = j * W;
  return at.t[r / at.B] * at.B + r % at.B;
}

/* Rows j to *end, at most to `len`, stand one after the other from this one on. */
INLINE size_t run(rows_at at, size_t j, size_t len, size_t *end) {
  if (!at.t) { *end = len; return j; }
  size_t q = j / at.B, e = (q + 1) * at.B;
  *end = e < len ? e : len;
  return at.t[q] * at.B + j % at.B;
}

/* One query head over the first `len` rows: K points at the head's part of the first
 * panel, V at its part of the first row. s has room for whole panels. */
INLINE void attend_any(rows_at at, size_t len, size_t kw, size_t hd, double scale, const double *q, const double *K,
                       const double *V, double *s, double *z) {
  size_t np = panels(len), j = 0;
  for (; j + 4 <= np; j += 4) {
    const double *b0 = K + panel_row(at, j) * kw, *b1 = K + panel_row(at, j + 1) * kw,
                 *b2 = K + panel_row(at, j + 2) * kw, *b3 = K + panel_row(at, j + 3) * kw;
    v8 s0 = {0}, s1 = {0}, s2 = {0}, s3 = {0};
    for (size_t l = 0; l < hd; l++) {
      s0 += q[l] * *(const v8 *)(b0 + l * W);
      s1 += q[l] * *(const v8 *)(b1 + l * W);
      s2 += q[l] * *(const v8 *)(b2 + l * W);
      s3 += q[l] * *(const v8 *)(b3 + l * W);
    }
    *(v8 *)(s + j * W) = s0 * scale;
    *(v8 *)(s + (j + 1) * W) = s1 * scale;
    *(v8 *)(s + (j + 2) * W) = s2 * scale;
    *(v8 *)(s + (j + 3) * W) = s3 * scale;
  }
  for (; j < np; j++) {
    const double *b = K + panel_row(at, j) * kw;
    v8 t = {0};
    for (size_t l = 0; l < hd; l++) t += q[l] * *(const v8 *)(b + l * W);
    *(v8 *)(s + j * W) = t * scale;
  }
  softmax(len, s);
  size_t l = 0;
  for (; l + 4 * W <= hd; l += 4 * W) {
    v8 z0 = {0}, z1 = {0}, z2 = {0}, z3 = {0};
    for (size_t j = 0, end; j < len; ) {
      const double *b = V + run(at, j, len, &end) * kw + l;
      for (; j < end; j++, b += kw) {
        z0 += s[j] * *(const v8 *)b;
        z1 += s[j] * *(const v8 *)(b + W);
        z2 += s[j] * *(const v8 *)(b + 2 * W);
        z3 += s[j] * *(const v8 *)(b + 3 * W);
      }
    }
    *(v8 *)(z + l) = z0;
    *(v8 *)(z + l + W) = z1;
    *(v8 *)(z + l + 2 * W) = z2;
    *(v8 *)(z + l + 3 * W) = z3;
  }
  for (; l < hd; l++) {
    double t = 0;
    for (size_t j = 0, end; j < len; ) {
      const double *b = V + run(at, j, len, &end) * kw + l;
      for (; j < end; j++, b += kw) t += s[j] * *b;
    }
    z[l] = t;
  }
}

/* The same for six rows of queries, `qw` apart, the first over `len` rows and each over one
 * more than the last. They go over the keys and values together, so those come from
 * memory once. s has room for six rows of whole panels, `sw` apart. */
INLINE void attend6_any(rows_at at, size_t len, size_t kw, size_t hd, size_t qw, double scale, const double *q,
                        const double *K, const double *V, double *s, size_t sw, double *z) {
  for (size_t j = 0; j < panels(len + 5); j++) {
    const double *b = K + panel_row(at, j) * kw;
    v8 t[6] = {{0}};
    for (size_t l = 0; l < hd; l++) {
      v8 v = *(const v8 *)(b + l * W);
      for (size_t r = 0; r < 6; r++) t[r] += q[r * qw + l] * v;
    }
    for (size_t r = 0; r < 6; r++) *(v8 *)(s + r * sw + j * W) = t[r] * scale;
  }
  for (size_t r = 0; r < 6; r++) softmax(len + r, s + r * sw);
  /* The rows that not all six see. */
  const double *last[5];
  for (size_t j = 0, end; j < 5; j++) last[j] = V + run(at, len + j, len + j + 1, &end) * kw;
  size_t l = 0;
  for (; l + W <= hd; l += W) {
    v8 t[6] = {{0}};
    for (size_t j = 0, end; j < len; ) {
      const double *b = V + run(at, j, len, &end) * kw + l;
      for (; j < end; j++, b += kw) {
        v8 v = *(const v8 *)b;
        for (size_t r = 0; r < 6; r++) t[r] += s[r * sw + j] * v;
      }
    }
    for (size_t r = 0; r < 6; r++) {
      for (size_t j = 0; j < r; j++) t[r] += s[r * sw + len + j] * *(const v8 *)(last[j] + l);
      *(v8 *)(z + r * qw + l) = t[r];
    }
  }
  for (; l < hd; l++)
    for (size_t r = 0; r < 6; r++) {
      double t = 0;
      for (size_t j = 0, end; j < len + r; ) {
        const double *b = V + run(at, j, len + r, &end) * kw + l;
        for (; j < end; j++, b += kw) t += s[r * sw + j] * *b;
      }
      z[r * qw + l] = t;
    }
}

WIDE static void attend(size_t len, size_t kw, size_t hd, double scale, const double *q, const double *K,
                        const double *V, double *s, double *z) {
  attend_any((rows_at){0, 0}, len, kw, hd, scale, q, K, V, s, z);
}
WIDE static void attend6(size_t len, size_t kw, size_t hd, size_t qw, double scale, const double *q,
                         const double *K, const double *V, double *s, size_t sw, double *z) {
  attend6_any((rows_at){0, 0}, len, kw, hd, qw, scale, q, K, V, s, sw, z);
}
WIDE static void attend_paged(rows_at at, size_t len, size_t kw, size_t hd, double scale, const double *q,
                              const double *K, const double *V, double *s, double *z) {
  if (!at.t) __builtin_unreachable();
  attend_any(at, len, kw, hd, scale, q, K, V, s, z);
}
WIDE static void attend6_paged(rows_at at, size_t len, size_t kw, size_t hd, size_t qw, double scale, const double *q,
                               const double *K, const double *V, double *s, size_t sw, double *z) {
  if (!at.t) __builtin_unreachable();
  attend6_any(at, len, kw, hd, qw, scale, q, K, V, s, sw, z);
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

/* ---- Blocks that texts share: LMProofKv/Paged.lean ---- */

LEAN_EXPORT lean_obj_res lmproof_kv_zeros(b_lean_obj_arg n_) {
  size_t n = lean_usize_of_nat(n_);
  lean_object *out = floats(n);
  memset(lean_float_array_cptr(out), 0, n * sizeof(double));
  return out;
}

/* The same array if nobody else has it, or a copy. */
static lean_object *own(lean_object *x) {
  if (lean_is_exclusive(x)) return x;
  size_t n = lean_sarray_size(x);
  lean_object *out = floats(n);
  memcpy(lean_float_array_cptr(out), lean_float_array_cptr(x), n * sizeof(double));
  lean_dec_ref(x);
  return out;
}

/* The first `rows` rows of a text in blocks of B are in blocks that the memory has: it has
 * room for `have` rows. The blocks' numbers go to `t`, which has room for them. */
static void read_table(b_lean_obj_arg table, size_t B, size_t rows, size_t have, size_t *t, const char *who) {
  size_t n = (rows + B - 1) / B;
  if (B == 0 || B % W != 0 || lean_array_size(table) < n) lean_internal_panic(who);
  for (size_t q = 0; q < n; q++) {
    lean_object *b = lean_array_get_core(table, q);
    if (!lean_is_scalar(b) || (lean_unbox(b) + 1) * B > have) lean_internal_panic(who);
    t[q] = lean_unbox(b);
  }
}

#define FEW 256 /* a table this short needs no memory of its own */

static size_t *table_room(size_t B, size_t rows, size_t *few) {
  size_t n = B ? (rows + B - 1) / B : 0;
  if (n <= FEW) return few;
  size_t *t = malloc(n * sizeof(size_t));
  if (!t) lean_internal_panic_out_of_memory();
  return t;
}

LEAN_EXPORT lean_obj_res lmproof_kv_put_keys(b_lean_obj_arg w_, b_lean_obj_arg B_, b_lean_obj_arg table,
                                             b_lean_obj_arg start_, b_lean_obj_arg rows_, lean_obj_arg K,
                                             b_lean_obj_arg x_) {
  size_t w = lean_usize_of_nat(w_), B = lean_usize_of_nat(B_), start = lean_usize_of_nat(start_),
         rows = lean_usize_of_nat(rows_);
  if (rows == 0 || w == 0) return K;
  if (lean_sarray_size(x_) < rows * w) lean_internal_panic("lmproof_kv_put_keys: too few numbers");
  size_t few[FEW], *t = table_room(B, start + rows, few);
  read_table(table, B, start + rows, lean_sarray_size(K) / w, t, "lmproof_kv_put_keys: a block that is not there");
  K = own(K);
  double *k = lean_float_array_cptr(K);
  const double *x = lean_float_array_cptr(x_);
  for (size_t r = 0; r < rows; r++) put_rows(k, t[(start + r) / B] * B + (start + r) % B, 1, w, x + r * w);
  if (t != few) free(t);
  return K;
}

LEAN_EXPORT lean_obj_res lmproof_kv_put_values(b_lean_obj_arg w_, b_lean_obj_arg B_, b_lean_obj_arg table,
                                               b_lean_obj_arg start_, b_lean_obj_arg rows_, lean_obj_arg V,
                                               b_lean_obj_arg x_) {
  size_t w = lean_usize_of_nat(w_), B = lean_usize_of_nat(B_), start = lean_usize_of_nat(start_),
         rows = lean_usize_of_nat(rows_);
  if (rows == 0 || w == 0) return V;
  if (lean_sarray_size(x_) < rows * w) lean_internal_panic("lmproof_kv_put_values: too few numbers");
  size_t few[FEW], *t = table_room(B, start + rows, few);
  read_table(table, B, start + rows, lean_sarray_size(V) / w, t, "lmproof_kv_put_values: a block that is not there");
  V = own(V);
  double *v = lean_float_array_cptr(V);
  const double *x = lean_float_array_cptr(x_);
  for (size_t r = 0; r < rows; r++)
    memcpy(v + (t[(start + r) / B] * B + (start + r) % B) * w, x + r * w, w * sizeof(double));
  if (t != few) free(t);
  return V;
}

/* The first n rows of block src, to block dst. */
LEAN_EXPORT lean_obj_res lmproof_kv_copy_keys(b_lean_obj_arg w_, b_lean_obj_arg B_, b_lean_obj_arg src_,
                                              b_lean_obj_arg dst_, b_lean_obj_arg n_, lean_obj_arg K) {
  size_t w = lean_usize_of_nat(w_), B = lean_usize_of_nat(B_), src = lean_usize_of_nat(src_),
         dst = lean_usize_of_nat(dst_), n = lean_usize_of_nat(n_);
  if (n == 0 || w == 0 || src == dst) return K;
  size_t have = lean_sarray_size(K) / w;
  if (B % W != 0 || n > B || (src + 1) * B > have || (dst + 1) * B > have)
    lean_internal_panic("lmproof_kv_copy_keys: a block that is not there");
  K = own(K);
  const double *a = lean_float_array_cptr(K) + src * B * w;
  double *b = lean_float_array_cptr(K) + dst * B * w;
  for (size_t r = 0; r < n; r++) {
    size_t at = r / W * W * w + r % W;
    for (size_t l = 0; l < w; l++) b[at + l * W] = a[at + l * W];
  }
  return K;
}

LEAN_EXPORT lean_obj_res lmproof_kv_copy_values(b_lean_obj_arg w_, b_lean_obj_arg B_, b_lean_obj_arg src_,
                                                b_lean_obj_arg dst_, b_lean_obj_arg n_, lean_obj_arg V) {
  size_t w = lean_usize_of_nat(w_), B = lean_usize_of_nat(B_), src = lean_usize_of_nat(src_),
         dst = lean_usize_of_nat(dst_), n = lean_usize_of_nat(n_);
  if (n == 0 || w == 0 || src == dst) return V;
  size_t have = lean_sarray_size(V) / w;
  if (n > B || (src + 1) * B > have || (dst + 1) * B > have)
    lean_internal_panic("lmproof_kv_copy_values: a block that is not there");
  V = own(V);
  double *v = lean_float_array_cptr(V);
  memcpy(v + dst * B * w, v + src * B * w, n * w * sizeof(double));
  return V;
}

/* lmproof_kv_attend_rows, for a text whose rows are where its table says. */
LEAN_EXPORT lean_obj_res lmproof_kv_attend_paged(b_lean_obj_arg nh_, b_lean_obj_arg nkv_, b_lean_obj_arg hd_,
                                                 b_lean_obj_arg B_, b_lean_obj_arg table, b_lean_obj_arg len_,
                                                 b_lean_obj_arg from_, b_lean_obj_arg n_, b_lean_obj_arg q_,
                                                 b_lean_obj_arg k_, b_lean_obj_arg v_) {
  size_t nh = lean_usize_of_nat(nh_), nkv = lean_usize_of_nat(nkv_), hd = lean_usize_of_nat(hd_);
  size_t B = lean_usize_of_nat(B_);
  size_t len = lean_usize_of_nat(len_), from = lean_usize_of_nat(from_), n = lean_usize_of_nat(n_);
  size_t kw = nkv * hd, qw = nh * hd;
  if (n == 0) return floats(0);
  if (kw == 0 || nh % nkv != 0 || lean_sarray_size(q_) < (from + n) * qw)
    lean_internal_panic("lmproof_kv_attend_paged: sizes do not fit");
  size_t few[FEW], *t = table_room(B, len + n, few), have = lean_sarray_size(k_) / kw;
  if (lean_sarray_size(v_) / kw < have) have = lean_sarray_size(v_) / kw;
  read_table(table, B, len + n, have, t, "lmproof_kv_attend_paged: a block that is not there");
  rows_at at = {t, B};
  const double *Q = lean_float_array_cptr(q_) + from * qw, *K = lean_float_array_cptr(k_),
               *V = lean_float_array_cptr(v_);
  double scale = 1 / sqrt((double)hd);
  lean_object *out = floats(n * qw), *tmp = floats(6 * panels(len + n) * W);
  double *y = lean_float_array_cptr(out), *s = lean_float_array_cptr(tmp);
  for (size_t h = 0; h < nh; h++) {
    size_t ko = h / (nh / nkv) * hd, r = 0;
    for (; r + 6 <= n; r += 6)
      attend6_paged(at, len + r + 1, kw, hd, qw, scale, Q + r * qw + h * hd, K + ko * W, V + ko, s,
                    panels(len + n) * W, y + r * qw + h * hd);
    for (; r < n; r++)
      attend_paged(at, len + r + 1, kw, hd, scale, Q + r * qw + h * hd, K + ko * W, V + ko, s, y + r * qw + h * hd);
  }
  lean_dec_ref(tmp);
  if (t != few) free(t);
  return out;
}
