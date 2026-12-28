/*
 * kv_math.c: the three loops that take most of the decoder's time.
 *
 * Their definitions are in LMProofKv/Fast.lean and are lmproof's own functions.
 * These do the same operations on the same numbers, each sum in the same order, so
 * the results have the same bits. What differs is that several sums run side by
 * side. It has to be compiled without fused multiply-add (-ffp-contract=off), which
 * would round once where the definitions round twice.
 */
#include <lean/lean.h>
#include <math.h>
#include <stdint.h>
#include <string.h>

/* An entry past the end counts as zero, as in the definitions. */
static inline double at(const double *x, size_t size, size_t i) { return i < size ? x[i] : 0.0; }

static lean_object *floats(size_t n) { return lean_alloc_sarray(sizeof(double), n, n); }

/* y[r, c] = sum over l of x[r, l] * w[c, l], x of n rows and w of o rows. */
LEAN_EXPORT lean_obj_res lmproof_kv_matnt(b_lean_obj_arg n_, b_lean_obj_arg o_, b_lean_obj_arg i_, b_lean_obj_arg x_,
                                          b_lean_obj_arg w_) {
  size_t n = lean_usize_of_nat(n_), o = lean_usize_of_nat(o_), k = lean_usize_of_nat(i_);
  const double *x = lean_float_array_cptr(x_), *w = lean_float_array_cptr(w_);
  size_t xs = lean_sarray_size(x_), ws = lean_sarray_size(w_);
  lean_object *out = floats(n * o);
  double *y = lean_float_array_cptr(out);
  if (xs < n * k || ws < o * k) {
    for (size_t r = 0; r < n; r++)
      for (size_t c = 0; c < o; c++) {
        double s = 0;
        for (size_t l = 0; l < k; l++) s += at(x, xs, r * k + l) * at(w, ws, c * k + l);
        y[r * o + c] = s;
      }
    return out;
  }
  for (size_t r = 0; r < n; r++) {
    const double *a = x + r * k;
    size_t c = 0;
    for (; c + 8 <= o; c += 8) {
      const double *b = w + c * k;
      double s0 = 0, s1 = 0, s2 = 0, s3 = 0, s4 = 0, s5 = 0, s6 = 0, s7 = 0;
      for (size_t l = 0; l < k; l++) {
        double v = a[l];
        s0 += v * b[l];
        s1 += v * b[k + l];
        s2 += v * b[2 * k + l];
        s3 += v * b[3 * k + l];
        s4 += v * b[4 * k + l];
        s5 += v * b[5 * k + l];
        s6 += v * b[6 * k + l];
        s7 += v * b[7 * k + l];
      }
      double *z = y + r * o + c;
      z[0] = s0; z[1] = s1; z[2] = s2; z[3] = s3; z[4] = s4; z[5] = s5; z[6] = s6; z[7] = s7;
    }
    for (; c < o; c++) {
      double s = 0;
      for (size_t l = 0; l < k; l++) s += a[l] * w[c * k + l];
      y[r * o + c] = s;
    }
  }
  return out;
}

/* One token's query heads over `len` key and value rows. */
LEAN_EXPORT lean_obj_res lmproof_kv_attend_row(b_lean_obj_arg nh_, b_lean_obj_arg nkv_, b_lean_obj_arg hd_,
                                               b_lean_obj_arg len_, b_lean_obj_arg q_, b_lean_obj_arg k_,
                                               b_lean_obj_arg v_) {
  size_t nh = lean_usize_of_nat(nh_), nkv = lean_usize_of_nat(nkv_), hd = lean_usize_of_nat(hd_);
  size_t len = lean_usize_of_nat(len_), kw = nkv * hd, group = nkv == 0 ? 0 : nh / nkv;
  const double *q = lean_float_array_cptr(q_), *K = lean_float_array_cptr(k_), *V = lean_float_array_cptr(v_);
  size_t qs = lean_sarray_size(q_), ks = lean_sarray_size(k_), vs = lean_sarray_size(v_);
  double scale = 1 / sqrt((double)hd);
  lean_object *out = floats(nh * hd), *tmp = floats(len);
  double *y = lean_float_array_cptr(out), *s = lean_float_array_cptr(tmp);
  int whole = qs >= nh * hd && ks >= len * kw && vs >= len * kw && nkv > 0 && nh % nkv == 0;
  memset(y, 0, nh * hd * sizeof(double));
  for (size_t h = 0; h < nh; h++) {
    /* Lean divides by zero to zero. */
    size_t ko = (group == 0 ? 0 : h / group) * hd, j = 0;
    const double *a = q + h * hd;
    double *z = y + h * hd;
    if (whole)
      for (; j + 4 <= len; j += 4) {
        const double *b = K + j * kw + ko;
        double s0 = 0, s1 = 0, s2 = 0, s3 = 0;
        for (size_t l = 0; l < hd; l++) {
          double v = a[l];
          s0 += v * b[l];
          s1 += v * b[kw + l];
          s2 += v * b[2 * kw + l];
          s3 += v * b[3 * kw + l];
        }
        s[j] = s0 * scale; s[j + 1] = s1 * scale; s[j + 2] = s2 * scale; s[j + 3] = s3 * scale;
      }
    for (; j < len; j++) {
      double t = 0;
      for (size_t l = 0; l < hd; l++) t += at(q, qs, h * hd + l) * at(K, ks, j * kw + ko + l);
      s[j] = t * scale;
    }
    double mx = -1.0e300, sum = 0;
    for (j = 0; j < len; j++) if (mx < s[j]) mx = s[j];
    for (j = 0; j < len; j++) { s[j] = exp(s[j] - mx); sum += s[j]; }
    for (j = 0; j < len; j++) {
      double p = s[j] / sum;
      if (whole) {
        const double *b = V + j * kw + ko;
        for (size_t l = 0; l < hd; l++) z[l] += p * b[l];
      } else
        for (size_t l = 0; l < hd; l++) z[l] += p * at(V, vs, j * kw + ko + l);
    }
  }
  lean_dec_ref(tmp);
  return out;
}

/* `b` after `a`. */
LEAN_EXPORT lean_obj_res lmproof_kv_append_row(lean_obj_arg a, b_lean_obj_arg b) {
  size_t n = lean_sarray_size(a), k = lean_sarray_size(b);
  if (!lean_is_exclusive(a) || lean_sarray_capacity(a) < n + k) {
    lean_object *out = lean_alloc_sarray(sizeof(double), n, n + k > 2 * n ? n + k : 2 * n);
    memcpy(lean_float_array_cptr(out), lean_float_array_cptr(a), n * sizeof(double));
    lean_dec_ref(a);
    a = out;
  }
  memcpy(lean_float_array_cptr(a) + n, lean_float_array_cptr(b), k * sizeof(double));
  lean_sarray_set_size(a, n + k);
  return a;
}

/* The index of rounded keys (LMProofKv/Rounded.lean). */

/* `rows` key rows of `nkv` heads: a step and `hd` codes of 4 bits for each head. */
LEAN_EXPORT lean_obj_res lmproof_kv_round_keys(b_lean_obj_arg nkv_, b_lean_obj_arg hd_, b_lean_obj_arg rows_,
                                               b_lean_obj_arg k_) {
  size_t hd = lean_usize_of_nat(hd_), n = lean_usize_of_nat(rows_) * lean_usize_of_nat(nkv_);
  size_t half = (hd + 1) / 2, stride = 4 + half, ks = lean_sarray_size(k_);
  const double *K = lean_float_array_cptr(k_);
  lean_object *out = lean_alloc_sarray(1, n * stride, n * stride);
  uint8_t *y = lean_sarray_cptr(out);
  for (size_t r = 0; r < n; r++, y += stride) {
    double top = 0;
    for (size_t l = 0; l < hd; l++) {
      double v = fabs(at(K, ks, r * hd + l));
      if (top < v) top = v;
    }
    double d = top / 8;
    float f = (float)d;
    uint32_t bits;
    memcpy(&bits, &f, 4);
    for (int i = 0; i < 4; i++) y[i] = (uint8_t)(bits >> (8 * i));
    memset(y + 4, 0, half);
    for (size_t l = 0; l < 2 * half; l++) {
      double x = l < hd ? at(K, ks, r * hd + l) : 0, u = fabs(x) / d;
      int c = u >= 7 ? 7 : u > 0 ? (int)u : 0;
      c = x < 0 ? 7 - c : 8 + c;
      if (l < half) y[4 + l] |= (uint8_t)c;
      else y[4 + l - half] |= (uint8_t)(c << 4);
    }
  }
  return out;
}

/* The sum of q[l] * (2 c[l] - 15) over one row's codes; q has 2 * half numbers, and
 * `all` is their sum. Multiplying by the bare codes lets the compiler add the products
 * in pairs, 8 numbers at a time, and is twice as fast. */
static int64_t row_score(const int16_t *restrict q, int64_t all, const uint8_t *restrict b, size_t half) {
  int64_t sum = 0;
  for (size_t j = 0; j < half;) {
    /* So few that 32 bits hold the sum. */
    size_t stop = half - j > 1024 ? j + 1024 : half;
    int32_t s = 0, t = 0;
    for (; j < stop; j++) {
      int16_t lo = b[j] & 15, hi = b[j] >> 4;
      s += q[j] * lo;
      t += q[half + j] * hi;
    }
    sum += (int64_t)s + t;
  }
  return 2 * sum - 15 * all;
}

/* For each query head, the score of a block's best row. */
LEAN_EXPORT lean_obj_res lmproof_kv_best_rows(b_lean_obj_arg nh_, b_lean_obj_arg nkv_, b_lean_obj_arg hd_,
                                              b_lean_obj_arg rows_, b_lean_obj_arg q_, b_lean_obj_arg b_) {
  size_t nh = lean_usize_of_nat(nh_), nkv = lean_usize_of_nat(nkv_), hd = lean_usize_of_nat(hd_);
  size_t rows = lean_usize_of_nat(rows_), half = (hd + 1) / 2, stride = 4 + half;
  const uint8_t *qb = lean_sarray_cptr(q_), *b = lean_sarray_cptr(b_);
  lean_object *out = floats(nh);
  double *y = lean_float_array_cptr(out);
  int whole = lean_sarray_size(q_) >= 2 * nh * hd && lean_sarray_size(b_) >= rows * nkv * stride && nkv > 0 && nh % nkv == 0;
  /* One head of the query, with a zero after an odd number of entries. */
  lean_object *tmp = lean_alloc_sarray(1, 4 * half, 4 * half);
  int16_t *q = (int16_t *)lean_sarray_cptr(tmp);
  for (size_t h = 0; h < nh; h++) {
    double m = -1.0e300;
    if (whole) {
      const uint8_t *row = b + h / (nh / nkv) * stride;
      memset(q, 0, 4 * half);
      memcpy(q, qb + 2 * h * hd, 2 * hd);
      int64_t all = 0;
      for (size_t l = 0; l < hd; l++) all += q[l];
      for (size_t r = 0; r < rows; r++, row += nkv * stride) {
        float d;
        memcpy(&d, row, 4);
        double s = (double)row_score(q, all, row + 4, half) * (double)d;
        if (m < s) m = s;
      }
    }
    y[h] = m;
  }
  lean_dec_ref(tmp);
  return out;
}
