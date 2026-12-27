/*
 * kv_file.c: positional reads and writes for LMProofKv.Disk.
 *
 * Lean's file handles have no seek, and a block store reads from anywhere in
 * its file, so this binds pread, pwrite, fsync and ftruncate, and nothing else.
 *
 * `uncached` asks the system not to keep the file's pages in memory, so that a
 * read is a read of the drive: F_NOCACHE on macOS, and on Linux
 * POSIX_FADV_DONTNEED after each read and each sync (a page must be clean to be
 * dropped, so writes leave the cache at the next sync).
 */
#include <lean/lean.h>
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

typedef struct { int fd; int uncached; } kv_file;

static void kv_finalize(void *p) {
  kv_file *f = (kv_file *)p;
  if (f->fd >= 0) close(f->fd);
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
  f->uncached = uncached;
  return lean_io_result_mk_ok(lean_alloc_external(kv_class(), f));
}

/* Up to `len` bytes at `off`; fewer only at the end of the file. */
LEAN_EXPORT lean_obj_res lmproof_kv_pread(b_lean_obj_arg o, uint64_t off, size_t len) {
  kv_file *f = kv_of(o);
  lean_object *out = lean_alloc_sarray(1, 0, len);
  uint8_t *buf = lean_sarray_cptr(out);
  size_t got = 0;
  while (got < len) {
    ssize_t n = pread(f->fd, buf + got, len - got, (off_t)(off + got));
    if (n < 0) {
      if (errno == EINTR) continue;
      int e = errno;
      lean_dec_ref(out);
      return kv_fail("read", e);
    }
    if (n == 0) break;
    got += (size_t)n;
  }
  lean_sarray_set_size(out, got);
  kv_drop(f, (off_t)off, (off_t)len);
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
