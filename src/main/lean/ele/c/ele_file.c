/*
 * ele_file.c: files read and written at a position, for Ele.RandomAccess.
 *
 * Lean's file handles have no seek, so this binds pread, pwrite, fsync,
 * ftruncate and fstat.
 *
 * `uncached` asks the system not to keep the file's pages in memory, so that a
 * read is a read of the drive: F_NOCACHE on macOS. On Linux reads go through a
 * second descriptor with O_DIRECT, which needs whole aligned pages, so they are
 * read into a buffer and the bytes asked for are copied out of it. A file system
 * without O_DIRECT gets ordinary reads, and POSIX_FADV_DONTNEED after each
 * (slower than O_DIRECT, by far). Writes are ordinary, and leave the cache at
 * the next sync.
 */
#if defined(__linux__) && !defined(_GNU_SOURCE)
#define _GNU_SOURCE /* O_DIRECT */
#endif
#include <lean/lean.h>
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

typedef struct {
  int fd;
  int direct; /* a descriptor for reading past the cache, or -1 */
  int uncached;
  char *path; /* for messages */
} ele_file;

#define ELE_PAGE 4096
#define ELE_LARGE (1 << 20)

static void ele_file_finalize(void *p) {
  ele_file *f = (ele_file *)p;
  if (f->fd >= 0) close(f->fd);
  if (f->direct >= 0) close(f->direct);
  free(f->path);
  free(f);
}
static void ele_file_foreach(void *p, b_lean_obj_arg fn) { (void)p; (void)fn; }

static lean_external_class *ele_file_class(void) {
  static lean_external_class *cls = NULL;
  lean_external_class *c = __atomic_load_n(&cls, __ATOMIC_ACQUIRE);
  if (!c) {
    /* Two threads may both register; either class works. */
    c = lean_register_external_class(ele_file_finalize, ele_file_foreach);
    __atomic_store_n(&cls, c, __ATOMIC_RELEASE);
  }
  return c;
}

static ele_file *ele_file_of(b_lean_obj_arg o) { return (ele_file *)lean_get_external_data(o); }

/* The system's error, as Lean's own file operations report it. */
static lean_obj_res ele_file_fail(const char *path, int err) {
  lean_object *name = lean_mk_string(path);
  lean_object *e = lean_decode_io_error(err, name);
  lean_dec_ref(name);
  return lean_io_result_mk_error(e);
}

static void ele_file_drop(ele_file *f, off_t off, off_t len) {
#if defined(__linux__)
  if (f->uncached) posix_fadvise(f->fd, off, len, POSIX_FADV_DONTNEED);
#else
  (void)f; (void)off; (void)len;
#endif
}

/* `mode` is RandomAccess.Mode: 0 read, 1 update, 2 create. */
LEAN_EXPORT lean_obj_res ele_file_open(b_lean_obj_arg path, uint8_t mode, uint8_t uncached) {
  const char *name = lean_string_cstr(path);
  /* A name with a NUL in it would open another file. */
  if (strlen(name) + 1 != lean_string_size(path)) return ele_file_fail(name, EINVAL);
  int flags = O_CLOEXEC | (mode == 0 ? O_RDONLY : O_RDWR) | (mode == 2 ? O_CREAT | O_TRUNC : 0);
  int fd = open(name, flags, 0600);
  if (fd < 0) return ele_file_fail(name, errno);
#if defined(__APPLE__)
  if (uncached) fcntl(fd, F_NOCACHE, 1);
#endif
  ele_file *f = (ele_file *)malloc(sizeof *f);
  char *copy = strdup(name);
  if (!f || !copy) { free(f); free(copy); close(fd); return ele_file_fail(name, ENOMEM); }
  f->fd = fd;
  f->direct = -1;
  f->uncached = uncached;
  f->path = copy;
#if defined(__linux__)
  if (uncached) {
    posix_fadvise(fd, 0, 0, POSIX_FADV_RANDOM);
    f->direct = open(name, O_RDONLY | O_CLOEXEC | O_DIRECT);
  }
#endif
  return lean_io_result_mk_ok(lean_alloc_external(ele_file_class(), f));
}

/* `len` bytes at `off`, fewer only at the end of the file: how many, or -1 with
 * the reason in `errno`. */
static ssize_t ele_file_read(int fd, uint8_t *buf, size_t len, off_t off) {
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
static ssize_t ele_file_read_direct(int fd, uint8_t *buf, size_t len, off_t off) {
  size_t skip = (size_t)(off % ELE_PAGE);
  size_t span = (skip + len + ELE_PAGE - 1) / ELE_PAGE * ELE_PAGE;
  void *pages = NULL;
  int e = posix_memalign(&pages, ELE_PAGE, span);
  if (e != 0) { errno = e; return -1; }
  ssize_t n = ele_file_read(fd, (uint8_t *)pages, span, off - (off_t)skip);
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

LEAN_EXPORT lean_obj_res ele_file_pread(b_lean_obj_arg o, uint64_t off, uint64_t len) {
  ele_file *f = ele_file_of(o);
  if (off > INT64_MAX) return ele_file_fail(f->path, EINVAL);
  /* No large buffer for more than there is: a length may come from a damaged
   * file. For a small one the extra call would cost more than the buffer. */
  if (len > ELE_LARGE) {
    struct stat st;
    if (fstat(f->fd, &st) != 0) return ele_file_fail(f->path, errno);
    if (S_ISREG(st.st_mode)) {
      uint64_t left = off < (uint64_t)st.st_size ? (uint64_t)st.st_size - off : 0;
      if (len > left) len = left;
    }
  }
  lean_object *out = lean_alloc_sarray(1, 0, len);
  if (len == 0) return lean_io_result_mk_ok(out);
  uint8_t *buf = lean_sarray_cptr(out);
  /* If the direct read is refused, the ordinary one decides. */
  ssize_t got = f->direct >= 0 ? ele_file_read_direct(f->direct, buf, len, (off_t)off) : -1;
  if (got < 0) {
    got = ele_file_read(f->fd, buf, len, (off_t)off);
    if (got < 0) {
      int e = errno;
      lean_dec_ref(out);
      return ele_file_fail(f->path, e);
    }
    ele_file_drop(f, (off_t)off, (off_t)len);
  }
  lean_sarray_set_size(out, (size_t)got);
  return lean_io_result_mk_ok(out);
}

LEAN_EXPORT lean_obj_res ele_file_pwrite(b_lean_obj_arg o, uint64_t off, b_lean_obj_arg bytes) {
  ele_file *f = ele_file_of(o);
  const uint8_t *buf = lean_sarray_cptr(bytes);
  size_t len = lean_sarray_size(bytes), put = 0;
  while (put < len) {
    ssize_t n = pwrite(f->fd, buf + put, len - put, (off_t)(off + put));
    if (n < 0) {
      if (errno == EINTR) continue;
      return ele_file_fail(f->path, errno);
    }
    if (n == 0) return ele_file_fail(f->path, EIO);
    put += (size_t)n;
  }
  return lean_io_result_mk_ok(lean_box(0));
}

/* On macOS fsync stops at the drive's own cache; F_FULLFSYNC goes through it. */
LEAN_EXPORT lean_obj_res ele_file_sync(b_lean_obj_arg o) {
  ele_file *f = ele_file_of(o);
#if defined(__APPLE__)
  if (fcntl(f->fd, F_FULLFSYNC) != 0 && fsync(f->fd) != 0) return ele_file_fail(f->path, errno);
#else
  if (fsync(f->fd) != 0) return ele_file_fail(f->path, errno);
#endif
  ele_file_drop(f, 0, 0);
  return lean_io_result_mk_ok(lean_box(0));
}

LEAN_EXPORT lean_obj_res ele_file_truncate(b_lean_obj_arg o, uint64_t len) {
  ele_file *f = ele_file_of(o);
  if (ftruncate(f->fd, (off_t)len) != 0) return ele_file_fail(f->path, errno);
  return lean_io_result_mk_ok(lean_box(0));
}

LEAN_EXPORT lean_obj_res ele_file_size(b_lean_obj_arg o) {
  ele_file *f = ele_file_of(o);
  struct stat st;
  if (fstat(f->fd, &st) != 0) return ele_file_fail(f->path, errno);
  return lean_io_result_mk_ok(lean_box_uint64((uint64_t)st.st_size));
}
