/*
 * experts_math.c: products with matrices whose numbers are 2, 4 or 8 bytes wide, as the
 * model's file has them. The definitions are in LMProofExperts/Packed.lean.
 *
 * Each sum adds the same products in the same order as its definition, so the results have
 * the same bits. What differs is that eight sums run side by side. Compiled without fused
 * multiply-add (-ffp-contract=off), which would round once where Lean rounds twice.
 */
#include <lean/lean.h>
#include <stdint.h>
#include <string.h>

typedef double v8 __attribute__((vector_size(64), aligned(8), may_alias));

/* A copy of each loop for each width of vector; the machine's own is taken at start-up. */
#if defined(__x86_64__) && defined(__GNUC__) && !defined(__clang__)
#define WIDE __attribute__((target_clones("arch=x86-64-v4", "arch=x86-64-v3", "default")))
#else
#define WIDE
#endif

static lean_object *floats(size_t n) { return lean_alloc_sarray(sizeof(double), n, n); }

/* LMProofExperts.Kind: 0 f64, 1 f32, 2 bf16. */
static size_t width(uint8_t kind) { return kind == 0 ? 8 : kind == 1 ? 4 : 2; }

static inline void widen(double *restrict y, const uint8_t *restrict b, size_t n, uint8_t kind) {
  if (kind == 0) memcpy(y, b, 8 * n);
  else if (kind == 1)
    for (size_t i = 0; i < n; i++) { float f; memcpy(&f, b + 4 * i, 4); y[i] = f; }
  else
    for (size_t i = 0; i < n; i++) {
      uint16_t h; memcpy(&h, b + 2 * i, 2);
      uint32_t u = (uint32_t)h << 16; float f; memcpy(&f, &u, 4); y[i] = f;
    }
}

/* The loader checks sizes, so too few bytes is a mistake in the program. */
static const uint8_t *there(b_lean_obj_arg bytes, size_t off, size_t n, uint8_t kind) {
  size_t size = lean_sarray_size(bytes);
  if (off > size || n > (size - off) / width(kind)) lean_internal_panic("lmproof_experts: too few bytes");
  return lean_sarray_cptr(bytes) + off;
}

WIDE static void widen_all(double *y, const uint8_t *b, size_t n, uint8_t kind) { widen(y, b, n, kind); }

LEAN_EXPORT lean_obj_res lmproof_experts_widen(uint8_t kind, b_lean_obj_arg bytes, b_lean_obj_arg off_, b_lean_obj_arg n_) {
  size_t n = lean_usize_of_nat(n_);
  const uint8_t *b = there(bytes, lean_usize_of_nat(off_), n, kind);
  lean_object *out = floats(n);
  widen_all(lean_float_array_cptr(out), b, n, kind);
  return out;
}

#define COLS 256 /* columns widened at a time */

/* y[r, c] = sum over l of x[r, l] * w[c, l]. Eight rows of w at a time: a stretch of their
 * columns is widened and interleaved, and then every row of x adds its products. */
WIDE static void product(double *restrict y, const double *restrict x, const uint8_t *restrict w, size_t n, size_t o,
                         size_t k, uint8_t kind) {
  double row[8][COLS] __attribute__((aligned(64)));
  v8 t[COLS] __attribute__((aligned(64)));
  size_t bytes = width(kind);
  for (size_t c = 0; c < o; c += 8) {
    size_t m = o - c < 8 ? o - c : 8;
    for (size_t r = 0; r < n; r++)
      for (size_t j = 0; j < m; j++) y[r * o + c + j] = 0;
    if (m < 8) memset(row, 0, sizeof row);
    for (size_t l0 = 0; l0 < k; l0 += COLS) {
      size_t len = k - l0 < COLS ? k - l0 : COLS;
      for (size_t j = 0; j < m; j++) widen(row[j], w + ((c + j) * k + l0) * bytes, len, kind);
      for (size_t l = 0; l < len; l++)
        t[l] = (v8){row[0][l], row[1][l], row[2][l], row[3][l], row[4][l], row[5][l], row[6][l], row[7][l]};
      for (size_t r = 0; r < n; r++) {
        const double *a = x + r * k + l0;
        double *z = y + r * o + c;
        v8 s = {0};
        memcpy(&s, z, m * sizeof(double));
        for (size_t l = 0; l < len; l++) s += a[l] * t[l];
        memcpy(z, &s, m * sizeof(double));
      }
    }
  }
}

LEAN_EXPORT lean_obj_res lmproof_experts_matnt(b_lean_obj_arg n_, b_lean_obj_arg o_, b_lean_obj_arg i_,
                                               b_lean_obj_arg x_, uint8_t kind, b_lean_obj_arg bytes,
                                               b_lean_obj_arg off_) {
  size_t n = lean_usize_of_nat(n_), o = lean_usize_of_nat(o_), k = lean_usize_of_nat(i_);
  const uint8_t *w = there(bytes, lean_usize_of_nat(off_), o * k, kind);
  if (lean_sarray_size(x_) < n * k) lean_internal_panic("lmproof_experts_matnt: too few rows");
  lean_object *out = floats(n * o);
  product(lean_float_array_cptr(out), lean_float_array_cptr(x_), w, n, o, k, kind);
  return out;
}

LEAN_EXPORT lean_obj_res lmproof_experts_embed(b_lean_obj_arg vocab_, b_lean_obj_arg d_, b_lean_obj_arg ids, uint8_t kind,
                                               b_lean_obj_arg bytes, b_lean_obj_arg off_) {
  size_t vocab = lean_usize_of_nat(vocab_), d = lean_usize_of_nat(d_), n = lean_array_size(ids);
  const uint8_t *w = there(bytes, lean_usize_of_nat(off_), vocab * d, kind);
  lean_object *out = floats(n * d);
  double *y = lean_float_array_cptr(out);
  for (size_t r = 0; r < n; r++) {
    b_lean_obj_res id = lean_array_get_core(ids, r);
    /* A token past the table has a row of zeros, as in the definition. */
    if (lean_is_scalar(id) && lean_unbox(id) < vocab) widen(y + r * d, w + lean_unbox(id) * d * width(kind), d, kind);
    else memset(y + r * d, 0, d * sizeof(double));
  }
  return out;
}
