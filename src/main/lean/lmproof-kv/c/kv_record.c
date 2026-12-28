/*
 * kv_record.c: the bytes of a record, for LMProofKv.Disk.
 *
 * The checksum and the conversion between floats and bytes, whose definitions
 * are in Disk.lean (checksumSpec, pushFloatsSpec, readFloatsSpec): Lean's loops
 * over single bytes take longer than the drive does. lmproof-kv-check compares
 * the two.
 */
#include <lean/lean.h>
#include <stdint.h>
#include <string.h>

/* The little-endian word at `o`; bytes past the end count as zero, as `get!` does. */
static inline uint64_t kv_word(const uint8_t *p, size_t size, size_t o) {
  uint64_t x = 0;
#if __BYTE_ORDER__ == __ORDER_LITTLE_ENDIAN__
  if (o <= size && size - o >= 8) {
    memcpy(&x, p + o, 8);
    return x;
  }
#endif
  size_t have = o < size ? (size - o < 8 ? size - o : 8) : 0;
  for (size_t k = 0; k < have; k++) x |= (uint64_t)p[o + k] << (8 * k);
  return x;
}

LEAN_EXPORT uint64_t lmproof_kv_checksum(b_lean_obj_arg bs, b_lean_obj_arg start, b_lean_obj_arg stop) {
  const uint8_t *p = lean_sarray_cptr(bs);
  size_t size = lean_sarray_size(bs), a = lean_usize_of_nat(start), b = lean_usize_of_nat(stop);
  uint64_t h = 0xcbf29ce484222325u;
  for (size_t o = a; o + 8 <= b; o += 8) h = (h ^ kv_word(p, size, o)) * 0x100000001b3u;
  return h;
}

LEAN_EXPORT lean_obj_res lmproof_kv_read_floats(b_lean_obj_arg bs, b_lean_obj_arg off, b_lean_obj_arg n) {
  const uint8_t *p = lean_sarray_cptr(bs);
  size_t size = lean_sarray_size(bs), o = lean_usize_of_nat(off), len = lean_usize_of_nat(n);
  lean_object *out = lean_alloc_sarray(sizeof(double), len, len);
  double *x = lean_float_array_cptr(out);
  for (size_t i = 0; i < len; i++) {
    uint64_t w = kv_word(p, size, o + 8 * i);
    memcpy(&x[i], &w, 8);
    if (x[i] != x[i]) x[i] = lean_float_of_bits(w);
  }
  return out;
}

LEAN_EXPORT lean_obj_res lmproof_kv_push_floats(lean_obj_arg bs, b_lean_obj_arg xs, b_lean_obj_arg n) {
  size_t size = lean_sarray_size(bs), len = lean_usize_of_nat(n), have = lean_sarray_size(xs);
  const double *x = lean_float_array_cptr(xs);
  size_t cap = lean_sarray_capacity(bs), need = size + 8 * len;
  if (!lean_is_exclusive(bs) || cap < need) {
    lean_object *out = lean_alloc_sarray(1, size, need > 2 * size ? need : 2 * size);
    memcpy(lean_sarray_cptr(out), lean_sarray_cptr(bs), size);
    lean_dec_ref(bs);
    bs = out;
  }
  uint8_t *p = lean_sarray_cptr(bs) + size;
  for (size_t i = 0; i < len; i++) {
    uint64_t w = 0;
    /* Lean's Float.toBits gives every NaN the same bits. */
    if (i < have && x[i] == x[i]) memcpy(&w, &x[i], 8);
    else if (i < have) w = lean_float_to_bits(x[i]);
    for (int k = 0; k < 8; k++) p[8 * i + k] = (uint8_t)(w >> (8 * k));
  }
  lean_sarray_set_size(bs, need);
  return bs;
}
