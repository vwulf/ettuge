/*
 * kv_file.c: positional reads and writes for LMProofKv.Disk.
 *
 * Lean's file handles have no seek, and a block store reads from anywhere in
 * its file, so this binds pread, pwrite, fsync and ftruncate. It also has the
 * checksum and the conversion between floats and bytes, whose definitions are in
 * Disk.lean (checksumSpec, pushFloatsSpec, readFloatsSpec): Lean's loops over
 * single bytes take longer than the drive does.
 *
 * `uncached` asks the system not to keep the file's pages in memory, so that a
 * read is a read of the drive: F_NOCACHE on macOS. On Linux reads go through a
 * second descriptor with O_DIRECT, which needs whole aligned pages, so they are
 * read into a buffer and the record is copied out of it. A file system without
 * O_DIRECT gets ordinary reads, and POSIX_FADV_DONTNEED after each. Writes are
 * ordinary, and leave the cache at the next sync.
 */
#if defined(__linux__) && !defined(_GNU_SOURCE)
#define _GNU_SOURCE /* O_DIRECT */
#endif
#include <lean/lean.h>
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

typedef struct {
  int fd;
  int direct; /* a descriptor for reading past the cache, or -1 */
  int uncached;
} kv_file;

#define KV_PAGE 4096

static void kv_finalize(void *p) {
  kv_file *f = (kv_file *)p;
  if (f->fd >= 0) close(f->fd);
  if (f->direct >= 0) close(f->direct);
  free(f);
}
static void kv_foreach(void *p, b_lean_obj_arg fn) { (void)p; (void)fn; }

static lean_external_class *kv_class(void) {
  static lean_external_class *cls = NULL;
  lean_external_class *c = __atomic_load_n(&cls, __ATOMIC_ACQUIRE);
  if (!c) {
    /* Two threads may both register; either class works. */
    c = lean_register_external_class(kv_finalize, kv_foreach);
    __atomic_store_n(&cls, c, __ATOMIC_RELEASE);
  }
  return c;
}

static kv_file *kv_of(b_lean_obj_arg o) { return (kv_file *)lean_get_external_data(o); }

static lean_obj_res kv_fail(const char *what, int err) {
  char msg[256];
  snprintf(msg, sizeof msg, "kv file: %s: %s", what, strerror(err));
  return lean_io_result_mk_error(lean_mk_io_user_error(lean_mk_string(msg)));
}

static void kv_drop(kv_file *f, off_t off, off_t len) {
#if defined(__linux__)
  if (f->uncached) posix_fadvise(f->fd, off, len, POSIX_FADV_DONTNEED);
#else
  (void)f; (void)off; (void)len;
#endif
}

LEAN_EXPORT lean_obj_res lmproof_kv_open(b_lean_obj_arg path, uint8_t fresh, uint8_t uncached) {
  int flags = O_RDWR | O_CLOEXEC | (fresh ? O_CREAT | O_TRUNC : 0);
  int fd = open(lean_string_cstr(path), flags, 0600);
  if (fd < 0) return kv_fail("open", errno);
#if defined(__APPLE__)
  if (uncached) fcntl(fd, F_NOCACHE, 1);
#endif
  kv_file *f = (kv_file *)malloc(sizeof *f);
  if (!f) { close(fd); return kv_fail("open", ENOMEM); }
  f->fd = fd;
  f->direct = -1;
#if defined(__linux__)
  if (uncached) {
    posix_fadvise(fd, 0, 0, POSIX_FADV_RANDOM);
    f->direct = open(lean_string_cstr(path), O_RDONLY | O_CLOEXEC | O_DIRECT);
  }
#endif
  f->uncached = uncached;
  return lean_io_result_mk_ok(lean_alloc_external(kv_class(), f));
}

/* `len` bytes at `off`, fewer only at the end of the file: how many, or -1 with
 * the reason in `errno`. */
static ssize_t kv_read(int fd, uint8_t *buf, size_t len, off_t off) {
  size_t got = 0;
  while (got < len) {
    ssize_t n = pread(fd, buf + got, len - got, off + (off_t)got);
    if (n < 0) {
      if (errno == EINTR) continue;
      return -1;
    }
    if (n == 0) break;
    got += (size_t)n;
  }
  return (ssize_t)got;
}

/* The same past the cache, through whole pages. */
static ssize_t kv_read_direct(int fd, uint8_t *buf, size_t len, off_t off) {
  size_t skip = (size_t)(off % KV_PAGE);
  size_t span = (skip + len + KV_PAGE - 1) / KV_PAGE * KV_PAGE;
  void *pages = NULL;
  int e = posix_memalign(&pages, KV_PAGE, span);
  if (e != 0) { errno = e; return -1; }
  ssize_t n = kv_read(fd, (uint8_t *)pages, span, off - (off_t)skip);
  size_t got = 0;
  if (n > (ssize_t)skip) {
    got = (size_t)n - skip < len ? (size_t)n - skip : len;
    memcpy(buf, (uint8_t *)pages + skip, got);
  }
  e = errno;
  free(pages);
  errno = e;
  return n < 0 ? -1 : (ssize_t)got;
}

LEAN_EXPORT lean_obj_res lmproof_kv_pread(b_lean_obj_arg o, uint64_t off, size_t len) {
  kv_file *f = kv_of(o);
  lean_object *out = lean_alloc_sarray(1, 0, len);
  uint8_t *buf = lean_sarray_cptr(out);
  /* If the direct read is refused, the ordinary one decides. */
  ssize_t got = f->direct >= 0 ? kv_read_direct(f->direct, buf, len, (off_t)off) : -1;
  if (got < 0) {
    got = kv_read(f->fd, buf, len, (off_t)off);
    if (got < 0) {
      int e = errno;
      lean_dec_ref(out);
      return kv_fail("read", e);
    }
    kv_drop(f, (off_t)off, (off_t)len);
  }
  lean_sarray_set_size(out, (size_t)got);
  return lean_io_result_mk_ok(out);
}

LEAN_EXPORT lean_obj_res lmproof_kv_pwrite(b_lean_obj_arg o, uint64_t off, b_lean_obj_arg bytes) {
  kv_file *f = kv_of(o);
  const uint8_t *buf = lean_sarray_cptr(bytes);
  size_t len = lean_sarray_size(bytes), put = 0;
  while (put < len) {
    ssize_t n = pwrite(f->fd, buf + put, len - put, (off_t)(off + put));
    if (n < 0) {
      if (errno == EINTR) continue;
      return kv_fail("write", errno);
    }
    put += (size_t)n;
  }
  return lean_io_result_mk_ok(lean_box(0));
}

/* On macOS fsync stops at the drive's own cache; F_FULLFSYNC goes through it. */
LEAN_EXPORT lean_obj_res lmproof_kv_sync(b_lean_obj_arg o) {
  kv_file *f = kv_of(o);
#if defined(__APPLE__)
  if (fcntl(f->fd, F_FULLFSYNC) != 0 && fsync(f->fd) != 0) return kv_fail("sync", errno);
#else
  if (fsync(f->fd) != 0) return kv_fail("sync", errno);
#endif
  kv_drop(f, 0, 0);
  return lean_io_result_mk_ok(lean_box(0));
}

LEAN_EXPORT lean_obj_res lmproof_kv_truncate(b_lean_obj_arg o, uint64_t len) {
  if (ftruncate(kv_of(o)->fd, (off_t)len) != 0) return kv_fail("truncate", errno);
  return lean_io_result_mk_ok(lean_box(0));
}

LEAN_EXPORT lean_obj_res lmproof_kv_size(b_lean_obj_arg o) {
  struct stat st;
  if (fstat(kv_of(o)->fd, &st) != 0) return kv_fail("stat", errno);
  return lean_io_result_mk_ok(lean_box_uint64((uint64_t)st.st_size));
}

/* ---- Records. The definitions are in Disk.lean; these give the same results. ---- */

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
