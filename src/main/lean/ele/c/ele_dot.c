/*
 * ele_dot.c: the dot product of two rows of 16-bit integers, for Ele.Vectors, and of
 * such a row with one of 4-bit numbers, for Ele.Rough (at the end).
 *
 * Its definition is `Ele.Vectors.dotLoop`, and the proofs are about that. The sum is of
 * whole numbers modulo 2^64, so the order of adding does not matter, and this must give
 * the same number for all bytes, places and lengths, also those past the end of a table.
 *
 * Each product is cut in two halves of 16 bits, which are added up apart in 32 bits.
 * That lets the compiler do several at once with any processor's vector instructions.
 */
#include <lean/lean.h>
#include <stdint.h>
#include <string.h>

#if defined(__BYTE_ORDER__) && __BYTE_ORDER__ != __ORDER_LITTLE_ENDIAN__
#error "the table's numbers are stored low byte first"
#endif

/* Rows may begin at any byte. */
typedef int16_t __attribute__((aligned(1), may_alias)) ele_i16;

#define ELE_BLOCK 16384 /* so many halves cannot overflow 32 bits */

static uint64_t ele_dot_inside(const ele_i16 *a, const ele_i16 *b, size_t n) {
  uint64_t sum = 0;
  while (n > 0) {
    size_t m = n < ELE_BLOCK ? n : ELE_BLOCK;
    int32_t low = 0, high = 0;
    for (size_t i = 0; i < m; i++) {
      int32_t x = (int32_t)a[i] * b[i];
      low += x & 0xffff;
      high += x >> 16;
    }
    sum += (uint64_t)((int64_t)high * 65536 + low);
    a += m; b += m; n -= m;
  }
  return sum;
}

/* `Vectors.entry`: a byte past the end counts as zero. */
static int64_t ele_dot_entry(const uint8_t *b, size_t size, size_t p) {
  unsigned low = 2 * p < size ? b[2 * p] : 0, high = 2 * p + 1 < size ? b[2 * p + 1] : 0;
  return (int16_t)(uint16_t)(low | high << 8);
}

/* dotLoop a b n p q 0 */
LEAN_EXPORT uint64_t ele_dot(b_lean_obj_arg a_, b_lean_obj_arg b_, b_lean_obj_arg n_, b_lean_obj_arg p_,
                             b_lean_obj_arg q_) {
  /* No table reaches a place that needs a big number. */
  if (!lean_is_scalar(p_) || !lean_is_scalar(q_)) return 0;
  size_t p = lean_unbox(p_), q = lean_unbox(q_), n = lean_is_scalar(n_) ? lean_unbox(n_) : SIZE_MAX;
  const uint8_t *a = lean_sarray_cptr(a_), *b = lean_sarray_cptr(b_);
  size_t as = lean_sarray_size(a_), bs = lean_sarray_size(b_);
  /* Whole numbers from there to the end, and with a last half one. */
  size_t in_a = p < as / 2 ? as / 2 - p : 0, in_b = q < bs / 2 ? bs / 2 - q : 0;
  if (n <= in_a && n <= in_b) return ele_dot_inside((const ele_i16 *)(a + 2 * p), (const ele_i16 *)(b + 2 * q), n);
  uint64_t sum = 0;
  for (size_t i = 0; i < n && i <= in_a && i <= in_b; i++)
    sum += (uint64_t)(ele_dot_entry(a, as, p + i) * ele_dot_entry(b, bs, q + i));
  return sum;
}

/* A row of 16-bit integers times one of 4-bit numbers from 0 to 15, two in a byte, the
 * first in the low half. The definition is `Ele.Vectors.roughFrom`. */
#define ELE_BYTES 64

LEAN_EXPORT uint64_t ele_rough(b_lean_obj_arg q_, b_lean_obj_arg c_, b_lean_obj_arg n_, b_lean_obj_arg p_,
                               b_lean_obj_arg at_) {
  if (!lean_is_scalar(p_) || !lean_is_scalar(at_)) return 0;
  size_t p = lean_unbox(p_), at = lean_unbox(at_), n = lean_is_scalar(n_) ? lean_unbox(n_) : SIZE_MAX;
  const uint8_t *q8 = lean_sarray_cptr(q_), *c = lean_sarray_cptr(c_);
  size_t qs = lean_sarray_size(q_), cs = lean_sarray_size(c_);
  size_t in_q = p < qs / 2 ? qs / 2 - p : 0, in_c = at < cs ? 2 * (cs - at) : 0;
  uint64_t sum = 0;
  size_t i = 0;
  if (n <= in_q && n <= in_c) {
    const ele_i16 *q = (const ele_i16 *)(q8 + 2 * p);
    const uint8_t *r = c + at;
    while (i + 2 <= n) {
      size_t m = (n - i) / 2 < ELE_BYTES ? (n - i) / 2 : ELE_BYTES;
      int16_t u[2 * ELE_BYTES];
      int32_t s = 0; /* 128 products of 19 bits */
      for (size_t j = 0; j < m; j++) {
        u[2 * j] = r[j] & 15;
        u[2 * j + 1] = r[j] >> 4;
      }
      for (size_t j = 0; j < 2 * m; j++) s += (int32_t)q[j] * u[j];
      sum += (uint64_t)(int64_t)s;
      q += 2 * m; r += m; i += 2 * m;
    }
  }
  for (; i < n && i <= in_q && i < in_c; i++) {
    uint8_t b = c[at + i / 2];
    sum += (uint64_t)(ele_dot_entry(q8, qs, p + i) * (i % 2 ? b >> 4 : b & 15));
  }
  return sum;
}
