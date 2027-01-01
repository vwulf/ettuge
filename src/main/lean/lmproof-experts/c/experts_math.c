/*
 * experts_math.c: products with matrices whose numbers are as the model's file has them: 2, 4
 * or 8 bytes wide, or 2, 4 or 8 bits, in groups with a scale and a bias. The definitions are in
 * LMProofExperts/Packed.lean.
 *
 * Each sum adds the same products in the same order as its definition, so the results have
 * the same bits. What differs is that eight sums run side by side. Compiled without fused
 * multiply-add (-ffp-contract=off), which would round once where Lean rounds twice.
 */
#include <lean/lean.h>
#include <math.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

typedef double v8 __attribute__((vector_size(64), aligned(8), may_alias));

/* A copy of each loop for each width of vector; the machine's own is taken at start-up. */
#if defined(__x86_64__) && defined(__GNUC__) && !defined(__clang__)
#define WIDE __attribute__((target_clones("arch=x86-64-v4", "arch=x86-64-v3", "default")))
#else
#define WIDE
#endif
/* These go into each of those copies, so they get its vectors. */
#define ALWAYS static inline __attribute__((always_inline))

static lean_object *floats(size_t n) { return lean_alloc_sarray(sizeof(double), n, n); }

/* LMProofExperts.Kind: 0 f64, 1 f32, 2 bf16, 3 f16. */
static size_t width(uint8_t kind) { return kind == 0 ? 8 : kind == 1 ? 4 : 2; }

ALWAYS double half(uint16_t h) {
  uint64_t sign = (uint64_t)(h >> 15) << 63, e = (h >> 10) & 31, m = h & 1023;
  double y;
  if (e == 0) { y = (double)m * 0x1p-24; return sign ? -y : y; }
  uint64_t u = sign | (e == 31 ? (uint64_t)2047 : e + 1008) << 52 | m << 42;
  memcpy(&y, &u, 8);
  return y;
}

ALWAYS void widen(double *restrict y, const uint8_t *restrict b, size_t n, uint8_t kind) {
  if (kind == 0) memcpy(y, b, 8 * n);
  else if (kind == 1)
    for (size_t i = 0; i < n; i++) { float f; memcpy(&f, b + 4 * i, 4); y[i] = f; }
  else if (kind == 3)
    for (size_t i = 0; i < n; i++) { uint16_t h; memcpy(&h, b + 2 * i, 2); y[i] = half(h); }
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

/* A matrix: plain numbers if bits is 0. */
typedef struct {
  const uint8_t *w, *scale, *bias;
  size_t bits, size;
  uint8_t kind, scale_kind, bias_kind;
} matrix;

static matrix plain(b_lean_obj_arg bytes, b_lean_obj_arg off, size_t n, uint8_t kind) {
  return (matrix){.w = there(bytes, lean_usize_of_nat(off), n, kind), .kind = kind};
}

static matrix groups(size_t n, b_lean_obj_arg bits_, b_lean_obj_arg size_, b_lean_obj_arg bytes, b_lean_obj_arg off_,
                     uint8_t sk, b_lean_obj_arg sb, b_lean_obj_arg so, uint8_t bk, b_lean_obj_arg bb, b_lean_obj_arg bo) {
  size_t bits = lean_usize_of_nat(bits_), size = lean_usize_of_nat(size_), off = lean_usize_of_nat(off_);
  if ((bits != 2 && bits != 4 && bits != 8) || size == 0) lean_internal_panic("lmproof_experts: bits must be 2, 4 or 8");
  size_t have = lean_sarray_size(bytes), g = n / size + (n % size != 0);
  if (off > have || n > (have - off) * (8 / bits)) lean_internal_panic("lmproof_experts: too few bytes");
  return (matrix){.w = lean_sarray_cptr(bytes) + off, .bits = bits, .size = size,
                  .scale = there(sb, lean_usize_of_nat(so), g, sk), .scale_kind = sk,
                  .bias = there(bb, lean_usize_of_nat(bo), g, bk), .bias_kind = bk};
}

/* Numbers j to j + n of m. */
ALWAYS void row_of(double *restrict y, const matrix *m, size_t j, size_t n) {
  if (m->bits == 0) { widen(y, m->w + j * width(m->kind), n, m->kind); return; }
  size_t bits = m->bits, per = 8 / bits, mask = (1u << bits) - 1;
  while (n > 0) {
    size_t g = j / m->size, len = (g + 1) * m->size - j;
    if (len > n) len = n;
    double s, z;
    widen(&s, m->scale + g * width(m->scale_kind), 1, m->scale_kind);
    widen(&z, m->bias + g * width(m->bias_kind), 1, m->bias_kind);
    if (bits == 4 && j % 2 == 0 && len % 2 == 0) {
      const uint8_t *b = m->w + j / 2;
      uint8_t c[64];
      for (size_t i0 = 0; i0 < len; i0 += 64) {
        size_t l = len - i0 < 64 ? len - i0 : 64;
        for (size_t i = 0; i < l / 2; i++) { c[2 * i] = b[i0 / 2 + i] & 15; c[2 * i + 1] = b[i0 / 2 + i] >> 4; }
        for (size_t i = 0; i < l; i++) y[i0 + i] = s * (double)(int32_t)c[i] + z;
      }
    } else
      for (size_t i = 0; i < len; i++)
        y[i] = s * (double)(int32_t)((m->w[(j + i) / per] >> ((j + i) % per * bits)) & mask) + z;
    y += len; j += len; n -= len;
  }
}

WIDE static void widen_all(double *y, matrix m, size_t n) { row_of(y, &m, 0, n); }

LEAN_EXPORT lean_obj_res lmproof_experts_widen(uint8_t kind, b_lean_obj_arg bytes, b_lean_obj_arg off, b_lean_obj_arg n_) {
  size_t n = lean_usize_of_nat(n_);
  matrix m = plain(bytes, off, n, kind);
  lean_object *out = floats(n);
  widen_all(lean_float_array_cptr(out), m, n);
  return out;
}

LEAN_EXPORT lean_obj_res lmproof_experts_widen_groups(b_lean_obj_arg bits, b_lean_obj_arg size, b_lean_obj_arg bytes,
                                                      b_lean_obj_arg off, uint8_t sk, b_lean_obj_arg sb, b_lean_obj_arg so,
                                                      uint8_t bk, b_lean_obj_arg bb, b_lean_obj_arg bo, b_lean_obj_arg n_) {
  size_t n = lean_usize_of_nat(n_);
  matrix m = groups(n, bits, size, bytes, off, sk, sb, so, bk, bb, bo);
  lean_object *out = floats(n);
  widen_all(lean_float_array_cptr(out), m, n);
  return out;
}

#define COLS 256 /* columns widened at a time */

typedef uint32_t u8x32 __attribute__((vector_size(32), aligned(4), may_alias));
typedef int32_t i8x32 __attribute__((vector_size(32), aligned(4), may_alias));

/* Whether `mixed` can do columns l0 to l0 + len of eight rows. */
ALWAYS int can_mix(const matrix *m, size_t k, size_t l0, size_t len) {
  return m->bits == 4 && m->size % 8 == 0 && k % m->size == 0 && l0 % m->size == 0 && len % m->size == 0;
}

/* t[l] = numbers l0 + l of rows c to c + 8, as `row_of` gives them. The next eight codes of a row are
 * one word of 32 bits, so a vector of eight rows' words has a column in each four bits. */
ALWAYS void mixed(v8 *restrict t, const matrix *m, size_t c, size_t k, size_t l0, size_t len) {
  size_t size = m->size, sw = width(m->scale_kind), bw = width(m->bias_kind);
  for (size_t at = 0; at < len; at += size) {
    double sd[8], zd[8];
    v8 s, z;
    for (size_t j = 0; j < 8; j++) {
      size_t g = ((c + j) * k + l0 + at) / size;
      widen(sd + j, m->scale + g * sw, 1, m->scale_kind);
      widen(zd + j, m->bias + g * bw, 1, m->bias_kind);
    }
    memcpy(&s, sd, 64); memcpy(&z, zd, 64);
    for (size_t l = at; l < at + size; l += 8) {
      const uint8_t *p = m->w + (c * k + l0 + l) / 2;
      uint32_t a[8];
      for (size_t j = 0; j < 8; j++) memcpy(a + j, p + j * (k / 2), 4);
      u8x32 words = {a[0], a[1], a[2], a[3], a[4], a[5], a[6], a[7]};
      for (int i = 0; i < 8; i++)
        t[l + i] = s * __builtin_convertvector((i8x32)((words >> (4 * i)) & 15), v8) + z;
    }
  }
}

/* y[r, c] = sum over l of x[r, l] * w[c, l]. Eight rows of w at a time: a stretch of their
 * columns is widened and interleaved, and then every row of x adds its products. */
WIDE static void product(double *restrict y, const double *restrict x, matrix w, size_t n, size_t o, size_t k) {
  double row[8][COLS] __attribute__((aligned(64)));
  v8 t[COLS] __attribute__((aligned(64)));
  for (size_t c = 0; c < o; c += 8) {
    size_t m = o - c < 8 ? o - c : 8;
    for (size_t r = 0; r < n; r++)
      for (size_t j = 0; j < m; j++) y[r * o + c + j] = 0;
    if (m < 8) memset(row, 0, sizeof row);
    for (size_t l0 = 0; l0 < k; l0 += COLS) {
      size_t len = k - l0 < COLS ? k - l0 : COLS;
      if (m == 8 && can_mix(&w, k, l0, len)) mixed(t, &w, c, k, l0, len);
      else {
        for (size_t j = 0; j < m; j++) row_of(row[j], &w, (c + j) * k + l0, len);
        for (size_t l = 0; l < len; l++)
          t[l] = (v8){row[0][l], row[1][l], row[2][l], row[3][l], row[4][l], row[5][l], row[6][l], row[7][l]};
      }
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

static lean_obj_res matnt(b_lean_obj_arg x, size_t n, size_t o, size_t k, matrix w) {
  if (lean_sarray_size(x) < n * k) lean_internal_panic("lmproof_experts_matnt: too few rows");
  lean_object *out = floats(n * o);
  product(lean_float_array_cptr(out), lean_float_array_cptr(x), w, n, o, k);
  return out;
}

LEAN_EXPORT lean_obj_res lmproof_experts_matnt(b_lean_obj_arg n, b_lean_obj_arg o_, b_lean_obj_arg i_, b_lean_obj_arg x,
                                               uint8_t kind, b_lean_obj_arg bytes, b_lean_obj_arg off) {
  size_t o = lean_usize_of_nat(o_), k = lean_usize_of_nat(i_);
  return matnt(x, lean_usize_of_nat(n), o, k, plain(bytes, off, o * k, kind));
}

LEAN_EXPORT lean_obj_res lmproof_experts_matnt_groups(b_lean_obj_arg n, b_lean_obj_arg o_, b_lean_obj_arg i_, b_lean_obj_arg x,
                                                      b_lean_obj_arg bits, b_lean_obj_arg size, b_lean_obj_arg bytes,
                                                      b_lean_obj_arg off, uint8_t sk, b_lean_obj_arg sb, b_lean_obj_arg so,
                                                      uint8_t bk, b_lean_obj_arg bb, b_lean_obj_arg bo) {
  size_t o = lean_usize_of_nat(o_), k = lean_usize_of_nat(i_);
  return matnt(x, lean_usize_of_nat(n), o, k, groups(o * k, bits, size, bytes, off, sk, sb, so, bk, bb, bo));
}

static lean_obj_res embed(size_t vocab, size_t d, b_lean_obj_arg ids, matrix w) {
  size_t n = lean_array_size(ids);
  lean_object *out = floats(n * d);
  double *y = lean_float_array_cptr(out);
  for (size_t r = 0; r < n; r++) {
    b_lean_obj_res id = lean_array_get_core(ids, r);
    /* A token past the table has a row of zeros, as in the definition. */
    if (lean_is_scalar(id) && lean_unbox(id) < vocab) row_of(y + r * d, &w, lean_unbox(id) * d, d);
    else memset(y + r * d, 0, d * sizeof(double));
  }
  return out;
}

LEAN_EXPORT lean_obj_res lmproof_experts_embed(b_lean_obj_arg vocab_, b_lean_obj_arg d_, b_lean_obj_arg ids, uint8_t kind,
                                               b_lean_obj_arg bytes, b_lean_obj_arg off) {
  size_t vocab = lean_usize_of_nat(vocab_), d = lean_usize_of_nat(d_);
  return embed(vocab, d, ids, plain(bytes, off, vocab * d, kind));
}

LEAN_EXPORT lean_obj_res lmproof_experts_embed_groups(b_lean_obj_arg vocab_, b_lean_obj_arg d_, b_lean_obj_arg ids,
                                                      b_lean_obj_arg bits, b_lean_obj_arg size, b_lean_obj_arg bytes,
                                                      b_lean_obj_arg off, uint8_t sk, b_lean_obj_arg sb, b_lean_obj_arg so,
                                                      uint8_t bk, b_lean_obj_arg bb, b_lean_obj_arg bo) {
  size_t vocab = lean_usize_of_nat(vocab_), d = lean_usize_of_nat(d_);
  return embed(vocab, d, ids, groups(vocab * d, bits, size, bytes, off, sk, sb, so, bk, bb, bo));
}

/* Making groups: LMProof.Quant.fit and code, in float32. */

static size_t put(uint8_t *y, float x, uint8_t kind) {
  uint32_t u; memcpy(&u, &x, 4);
  if (kind <= 1) { memcpy(y, &u, 4); return 4; }
  uint16_t h = (u & 0x7fffffff) > 0x7f800000 ? 0x7fc0 : (uint16_t)((u + 0x7fff + ((u >> 16) & 1)) >> 16);
  memcpy(y, &h, 2);
  return 2;
}

WIDE static void make_groups(uint8_t *y, matrix m, size_t n, size_t bits, size_t size, double *restrict wide,
                             float *restrict w) {
  size_t g = n / size, per = 8 / bits, bytes = m.kind <= 1 ? 4 : 2;
  uint8_t *scale = y + n * bits / 8, *bias = scale + g * bytes;
  float top = (float)((1u << bits) - 1);
  memset(y, 0, n * bits / 8);
  for (size_t i = 0; i < g; i++) {
    row_of(wide, &m, i * size, size);
    for (size_t j = 0; j < size; j++) w[j] = (float)wide[j];
    float lo = w[0], hi = w[0];
    for (size_t j = 1; j < size; j++) { lo = w[j] < lo ? w[j] : lo; hi = hi < w[j] ? w[j] : hi; }
    float s = (hi - lo) / top, z = 0;
    if (s < 1e-7f) s = 1e-7f;
    int low = (hi < 0 ? -hi : hi) < (lo < 0 ? -lo : lo);
    if (!low) s = -s;
    float edge = low ? lo : hi, q = rintf(edge / s);
    if (q < 0 || 0 < q) { s = edge / q; z = edge; }
    for (size_t j = 0; j < size; j++) {
      float c = rintf((w[j] - z) / s);
      c = c < 0 ? 0 : top < c ? top : c;
      w[j] = c;
    }
    for (size_t j = 0; j < size; j++) {
      size_t k = i * size + j;
      y[k / per] |= (uint8_t)((uint32_t)w[j] << (k % per * bits));
    }
    scale += put(scale, s, m.kind);
    bias += put(bias, z, m.kind);
  }
}

LEAN_EXPORT lean_obj_res lmproof_experts_quantize(b_lean_obj_arg bits_, b_lean_obj_arg size_, uint8_t kind, b_lean_obj_arg bytes,
                                                  b_lean_obj_arg off, b_lean_obj_arg n_) {
  size_t bits = lean_usize_of_nat(bits_), size = lean_usize_of_nat(size_), n = lean_usize_of_nat(n_);
  if ((bits != 2 && bits != 4 && bits != 8) || size == 0 || n % size != 0 || size * bits % 8 != 0)
    lean_internal_panic("lmproof_experts_quantize: groups must be whole, and fill whole bytes");
  matrix m = plain(bytes, off, n, kind);
  size_t len = n * bits / 8 + 2 * (n / size) * (kind <= 1 ? 4 : 2);
  lean_object *out = lean_alloc_sarray(1, len, len);
  double *wide = malloc(size * sizeof(double));
  float *w = malloc(size * sizeof(float));
  if (!wide || !w) lean_internal_panic_out_of_memory();
  make_groups(lean_sarray_cptr(out), m, n, bits, size, wide, w);
  free(wide); free(w);
  return out;
}

/* Qwen's delta rule: LMProofExperts/Hybrid.lean. */

static lean_obj_res pair(lean_object *a, lean_object *b) {
  lean_object *p = lean_alloc_ctor(0, 2, 0);
  lean_ctor_set(p, 0, a); lean_ctor_set(p, 1, b);
  return p;
}

static const double *at_least(b_lean_obj_arg x, size_t n, const char *what) {
  if (lean_sarray_size(x) < n) lean_internal_panic(what);
  return lean_float_array_cptr(x);
}

WIDE static void conv(double *restrict y, const double *restrict all, const double *restrict weight, size_t n, size_t w, size_t K) {
  for (size_t t = 0; t < n; t++) {
    double *z = y + t * w;
    memset(z, 0, w * sizeof(double));
    for (size_t k = 0; k < K; k++)
      for (size_t ch = 0; ch < w; ch++) z[ch] += weight[ch * K + k] * all[(t + k) * w + ch];
  }
}

LEAN_EXPORT lean_obj_res lmproof_experts_conv(b_lean_obj_arg n_, b_lean_obj_arg w_, b_lean_obj_arg K_, b_lean_obj_arg past,
                                              b_lean_obj_arg x, b_lean_obj_arg weight) {
  size_t n = lean_usize_of_nat(n_), w = lean_usize_of_nat(w_), K = lean_usize_of_nat(K_), had = lean_sarray_size(past);
  if (K == 0) lean_internal_panic("lmproof_experts_conv: no weights");
  const double *xs = at_least(x, n * w, "lmproof_experts_conv: too few rows");
  const double *ws = at_least(weight, w * K, "lmproof_experts_conv: too few weights");
  if (had != 0 && had != (K - 1) * w) lean_internal_panic("lmproof_experts_conv: a window of another size");
  double *all = malloc((n + K - 1) * w * sizeof(double) + 1);
  if (!all) lean_internal_panic_out_of_memory();
  if (had) memcpy(all, lean_float_array_cptr(past), had * sizeof(double));
  else memset(all, 0, (K - 1) * w * sizeof(double));
  memcpy(all + (K - 1) * w, xs, n * w * sizeof(double));
  lean_object *out = floats(n * w), *next = floats((K - 1) * w);
  conv(lean_float_array_cptr(out), all, ws, n, w, K);
  memcpy(lean_float_array_cptr(next), all + n * w, (K - 1) * w * sizeof(double));
  free(all);
  return pair(out, next);
}

/* One head's rule for one row: DeltaNet.deltaStep, a row of the state at a time, so all columns' sums run side by side. */
WIDE static void delta_step(double *restrict S, double *restrict out, double *restrict move, const double *restrict q,
                            const double *restrict k, const double *restrict v, double decay, double beta, size_t dk, size_t dv) {
  for (size_t j = 0; j < dv; j++) move[j] = 0;
  for (size_t i = 0; i < dk; i++)
    for (size_t j = 0; j < dv; j++) { S[i * dv + j] *= decay; move[j] += S[i * dv + j] * k[i]; }
  for (size_t j = 0; j < dv; j++) { move[j] = (v[j] - move[j]) * beta; out[j] = 0; }
  for (size_t i = 0; i < dk; i++)
    for (size_t j = 0; j < dv; j++) { S[i * dv + j] += k[i] * move[j]; out[j] += S[i * dv + j] * q[i]; }
}

LEAN_EXPORT lean_obj_res lmproof_experts_delta(b_lean_obj_arg n_, b_lean_obj_arg heads_, b_lean_obj_arg rep_, b_lean_obj_arg dk_,
                                               b_lean_obj_arg dv_, b_lean_obj_arg S, b_lean_obj_arg q, b_lean_obj_arg k,
                                               b_lean_obj_arg v, b_lean_obj_arg g, b_lean_obj_arg beta) {
  size_t n = lean_usize_of_nat(n_), heads = lean_usize_of_nat(heads_), rep = lean_usize_of_nat(rep_),
         dk = lean_usize_of_nat(dk_), dv = lean_usize_of_nat(dv_), size = heads * dk * dv, had = lean_sarray_size(S);
  const char *few = "lmproof_experts_delta: too few numbers";
  if (rep == 0 || heads % rep != 0) lean_internal_panic("lmproof_experts_delta: heads of values for no key");
  if (had != 0 && had != size) lean_internal_panic("lmproof_experts_delta: states of another size");
  size_t kd = heads / rep * dk;
  const double *qs = at_least(q, n * kd, few), *ks = at_least(k, n * kd, few), *vs = at_least(v, n * heads * dv, few),
               *gs = at_least(g, n * heads, few), *bs = at_least(beta, n * heads, few);
  lean_object *out = floats(n * heads * dv), *next = floats(size);
  double *y = lean_float_array_cptr(out), *s = lean_float_array_cptr(next), *move = malloc(dv * sizeof(double) + 1);
  if (!move) lean_internal_panic_out_of_memory();
  if (had) memcpy(s, lean_float_array_cptr(S), size * sizeof(double));
  else memset(s, 0, size * sizeof(double));
  for (size_t h = 0; h < heads; h++)
    for (size_t t = 0; t < n; t++) {
      size_t from = t * kd + h / rep * dk, at = t * heads + h;
      delta_step(s + h * dk * dv, y + at * dv, move, qs + from, ks + from, vs + at * dv, exp(gs[at]), bs[at], dk, dv);
    }
  free(move);
  return pair(out, next);
}
