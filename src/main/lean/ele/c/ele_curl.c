/*
 * ele_curl.c: Ele's native HTTP transport, a small binding to libcurl.
 *
 * libcurl is loaded at run time with dlopen, so building Ele needs no curl
 * headers and no link flags, and a machine without libcurl still runs every
 * program that does not make a request (`Ele.Http.Native.available` says
 * which). The few libcurl entry points and option numbers used are declared
 * below; they are part of libcurl's stable ABI (CURLOPT numbers never change).
 *
 * One transfer is one handle: an easy handle on its own multi handle, driven
 * only when Lean asks for more. Nothing runs in the background, so a stream
 * that is not read is not read from the network either (pull backpressure),
 * and at most one write callback's worth of body (16 KB, CURL_MAX_WRITE_SIZE,
 * more after decompression) is buffered.
 *
 *   ele_curl_open    start a request, return once the final status and headers are in
 *   ele_curl_status  the status code
 *   ele_curl_headers the header lines of the final response ("Name: value")
 *   ele_curl_read    the next chunk of the body as it arrives; empty at the end
 *   ele_curl_close   stop the transfer and free it (also done by the finalizer)
 *
 * A wait for the network ends early when the Lean task it runs in is cancelled
 * (`IO.cancel`), which is how an interrupted fiber leaves a request.
 *
 * Transport failures are raised as IO errors with libcurl's message.
 */
#include <lean/lean.h>
#include <dlfcn.h>
#include <pthread.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include <stdio.h>

/* ---- The part of libcurl's ABI that is used ---------------------------- */

typedef void CURL;
typedef void CURLM;
typedef int CURLcode;
typedef int CURLMcode;
struct curl_slist;
typedef long long curl_off_t;

typedef struct {
  int msg; /* CURLMSG_DONE = 1 */
  CURL *easy_handle;
  union { void *whatever; CURLcode result; } data;
} CURLMsg;

enum {
  OPT_WRITEDATA = 10001, OPT_URL = 10002, OPT_ERRORBUFFER = 10010,
  OPT_WRITEFUNCTION = 20011, OPT_USERAGENT = 10018, OPT_HTTPHEADER = 10023,
  OPT_HEADERDATA = 10029, OPT_CUSTOMREQUEST = 10036, OPT_NOBODY = 44,
  OPT_CAINFO = 10065, OPT_HEADERFUNCTION = 20079, OPT_NOSIGNAL = 99,
  OPT_ACCEPT_ENCODING = 10102, OPT_POSTFIELDSIZE_LARGE = 30120,
  OPT_TIMEOUT_MS = 155, OPT_CONNECTTIMEOUT_MS = 156, OPT_COPYPOSTFIELDS = 10165,
  OPT_SUPPRESS_CONNECT_HEADERS = 265
};
#define CURLMSG_DONE 1
#define CURL_GLOBAL_DEFAULT 3
#define CURL_ERROR_SIZE 256

static struct {
  CURLcode (*global_init)(long);
  CURL *(*easy_init)(void);
  CURLcode (*easy_setopt)(CURL *, int, ...);
  void (*easy_cleanup)(CURL *);
  const char *(*easy_strerror)(CURLcode);
  CURLM *(*multi_init)(void);
  CURLMcode (*multi_add_handle)(CURLM *, CURL *);
  CURLMcode (*multi_remove_handle)(CURLM *, CURL *);
  CURLMcode (*multi_perform)(CURLM *, int *);
  CURLMcode (*multi_poll)(CURLM *, void *, unsigned, int, int *);
  CURLMcode (*multi_wait)(CURLM *, void *, unsigned, int, int *);
  CURLMsg *(*multi_info_read)(CURLM *, int *);
  CURLMcode (*multi_cleanup)(CURLM *);
  const char *(*multi_strerror)(CURLMcode);
  struct curl_slist *(*slist_append)(struct curl_slist *, const char *);
  void (*slist_free_all)(struct curl_slist *);
  char *(*version)(void);
} C;

static pthread_once_t load_once = PTHREAD_ONCE_INIT;
static const char *load_error = NULL;
static char load_error_buf[512];

static void load(void) {
  const char *override = getenv("ELE_LIBCURL");
  const char *names[] = {
    override,
#ifdef __APPLE__
    "/usr/lib/libcurl.4.dylib", "libcurl.4.dylib", "libcurl.dylib",
#endif
    "libcurl.so.4", "libcurl.so", "libcurl-gnutls.so.4" };
  void *lib = NULL;
  for (size_t i = 0; i < sizeof names / sizeof names[0] && !lib; i++)
    if (names[i] != NULL) lib = dlopen(names[i], RTLD_NOW | RTLD_LOCAL);
  if (!lib) {
    snprintf(load_error_buf, sizeof load_error_buf,
             "libcurl not found (tried libcurl.so.4, libcurl.4.dylib; set ELE_LIBCURL to its path): %s",
             dlerror());
    load_error = load_error_buf;
    return;
  }
#define SYM(field, name) \
  if (!(*(void **)&C.field = dlsym(lib, name))) { \
    snprintf(load_error_buf, sizeof load_error_buf, "libcurl has no %s", name); \
    load_error = load_error_buf; return; }
  SYM(global_init, "curl_global_init")
  SYM(easy_init, "curl_easy_init")
  SYM(easy_setopt, "curl_easy_setopt")
  SYM(easy_cleanup, "curl_easy_cleanup")
  SYM(easy_strerror, "curl_easy_strerror")
  SYM(multi_init, "curl_multi_init")
  SYM(multi_add_handle, "curl_multi_add_handle")
  SYM(multi_remove_handle, "curl_multi_remove_handle")
  SYM(multi_perform, "curl_multi_perform")
  SYM(multi_wait, "curl_multi_wait")
  SYM(multi_info_read, "curl_multi_info_read")
  SYM(multi_cleanup, "curl_multi_cleanup")
  SYM(multi_strerror, "curl_multi_strerror")
  SYM(slist_append, "curl_slist_append")
  SYM(slist_free_all, "curl_slist_free_all")
  SYM(version, "curl_version")
#undef SYM
  /* curl_multi_poll (7.66) wakes on its own; older libcurl falls back to wait. */
  *(void **)&C.multi_poll = dlsym(lib, "curl_multi_poll");
  if (C.global_init(CURL_GLOBAL_DEFAULT) != 0) load_error = "curl_global_init failed";
}

static lean_obj_res io_error(const char *msg) {
  return lean_io_result_mk_error(lean_mk_io_user_error(lean_mk_string(msg)));
}

static int ensure_loaded(void) {
  pthread_once(&load_once, load);
  return load_error == NULL;
}

/* ---- A transfer --------------------------------------------------------- */

typedef struct {
  CURLM *multi;
  CURL *easy;
  struct curl_slist *headers_out;
  char errbuf[CURL_ERROR_SIZE];
  /* The body received and not yet read. */
  char *buf; size_t len, cap;
  /* The header lines of the response being received. */
  char **hdrs; size_t nhdrs, caphdrs;
  unsigned status;
  int head_done;   /* the final status and headers are in */
  int done;        /* the transfer has ended */
  CURLcode result; /* how it ended */
} Transfer;

static void append(Transfer *t, const char *p, size_t n) {
  if (t->len + n > t->cap) {
    size_t cap = t->cap ? t->cap : 16384;
    while (cap < t->len + n) cap *= 2;
    t->buf = realloc(t->buf, cap);
    t->cap = cap;
  }
  memcpy(t->buf + t->len, p, n);
  t->len += n;
}

static size_t on_body(char *p, size_t size, size_t n, void *ud) {
  append((Transfer *)ud, p, size * n);
  return size * n;
}

static void clear_headers(Transfer *t) {
  for (size_t i = 0; i < t->nhdrs; i++) free(t->hdrs[i]);
  t->nhdrs = 0;
}

/* Header lines arrive one at a time: a status line, headers, a blank line.
   Informational answers (100 Continue, 103 Early Hints) come as blocks of
   their own before the final one and are dropped; so are trailers. */
static size_t on_header(char *p, size_t size, size_t n, void *ud) {
  Transfer *t = ud;
  size_t len = size * n;
  if (t->head_done) return len;
  while (len > 0 && (p[len - 1] == '\n' || p[len - 1] == '\r')) len--;
  if (len == 0) {
    if (t->status >= 200 || t->status == 0) t->head_done = t->status != 0;
    else clear_headers(t);  /* 1xx: wait for the next block */
    return size * n;
  }
  if (len >= 5 && memcmp(p, "HTTP/", 5) == 0) {
    clear_headers(t);
    const char *sp = memchr(p, ' ', len);
    t->status = sp ? (unsigned)strtoul(sp + 1, NULL, 10) : 0;
    return size * n;
  }
  if (t->nhdrs == t->caphdrs) {
    t->caphdrs = t->caphdrs ? t->caphdrs * 2 : 16;
    t->hdrs = realloc(t->hdrs, t->caphdrs * sizeof(char *));
  }
  char *line = malloc(len + 1);
  memcpy(line, p, len);
  line[len] = 0;
  t->hdrs[t->nhdrs++] = line;
  return size * n;
}

static void transfer_free(Transfer *t) {
  if (t->easy) {
    C.multi_remove_handle(t->multi, t->easy);
    C.easy_cleanup(t->easy);
    t->easy = NULL;
  }
  if (t->multi) { C.multi_cleanup(t->multi); t->multi = NULL; }
  if (t->headers_out) { C.slist_free_all(t->headers_out); t->headers_out = NULL; }
  clear_headers(t);
  free(t->hdrs); t->hdrs = NULL; t->caphdrs = 0;
  free(t->buf); t->buf = NULL; t->len = t->cap = 0;
  t->done = 1;
}

static void finalize(void *p) {
  Transfer *t = p;
  transfer_free(t);
  free(t);
}

static void foreach_noop(void *p, b_lean_obj_arg f) { (void)p; (void)f; }

static lean_external_class *transfer_class = NULL;
static pthread_once_t class_once = PTHREAD_ONCE_INIT;
static void register_class(void) {
  transfer_class = lean_register_external_class(finalize, foreach_noop);
}

static Transfer *get(b_lean_obj_arg h) { return (Transfer *)lean_get_external_data(h); }

/* The longest wait for the network between two looks at whether the task was
   cancelled. Data that arrives ends a wait at once. */
#define CANCEL_POLL_MS 50

/* Run the transfer until `want(t)` holds or it ends. Returns an error
   message, or NULL. */
static const char *drive(Transfer *t, int (*want)(Transfer *)) {
  while (!t->done && !want(t)) {
    int running = 0;
    CURLMcode mc = C.multi_perform(t->multi, &running);
    if (mc != 0) return C.multi_strerror(mc);
    int left;
    CURLMsg *m;
    while ((m = C.multi_info_read(t->multi, &left)) != NULL)
      if (m->msg == CURLMSG_DONE) { t->done = 1; t->result = m->data.result; }
    if (t->done || want(t)) break;
    /* Interrupted (Async.interrupt cancels the fiber's task): give up. */
    if (lean_io_check_canceled_core()) return "interrupted";
    mc = C.multi_poll ? C.multi_poll(t->multi, NULL, 0, CANCEL_POLL_MS, NULL)
                      : C.multi_wait(t->multi, NULL, 0, CANCEL_POLL_MS, NULL);
    if (mc != 0) return C.multi_strerror(mc);
  }
  return NULL;
}

static int want_head(Transfer *t) { return t->head_done; }
static int want_body(Transfer *t) { return t->len > 0; }

static const char *failure(Transfer *t) {
  return t->errbuf[0] ? t->errbuf : C.easy_strerror(t->result);
}

/* ---- Lean entry points -------------------------------------------------- */

LEAN_EXPORT lean_obj_res ele_curl_version(lean_obj_arg w) {
  (void)w;
  if (!ensure_loaded()) return io_error(load_error);
  return lean_io_result_mk_ok(lean_mk_string(C.version()));
}

LEAN_EXPORT lean_obj_res ele_curl_open(b_lean_obj_arg method, b_lean_obj_arg url,
                                       b_lean_obj_arg headers, b_lean_obj_arg body,
                                       uint64_t timeout_ms, lean_obj_arg w) {
  (void)w;
  if (!ensure_loaded()) return io_error(load_error);
  pthread_once(&class_once, register_class);
  Transfer *t = calloc(1, sizeof(Transfer));
  t->multi = C.multi_init();
  t->easy = C.easy_init();
  if (!t->multi || !t->easy) { transfer_free(t); free(t); return io_error("curl init failed"); }
  CURL *e = t->easy;
  const char *m = lean_string_cstr(method);
  C.easy_setopt(e, OPT_URL, lean_string_cstr(url));
  C.easy_setopt(e, OPT_NOSIGNAL, 1L);
  C.easy_setopt(e, OPT_SUPPRESS_CONNECT_HEADERS, 1L);
  C.easy_setopt(e, OPT_ACCEPT_ENCODING, "");  /* any encoding libcurl can decode */
  C.easy_setopt(e, OPT_USERAGENT, "ele/0.1 (libcurl)");
  C.easy_setopt(e, OPT_ERRORBUFFER, t->errbuf);
  C.easy_setopt(e, OPT_WRITEFUNCTION, on_body);
  C.easy_setopt(e, OPT_WRITEDATA, t);
  C.easy_setopt(e, OPT_HEADERFUNCTION, on_header);
  C.easy_setopt(e, OPT_HEADERDATA, t);
  /* The curl tool reads CURL_CA_BUNDLE; libcurl alone does not. */
  const char *ca = getenv("CURL_CA_BUNDLE");
  if (ca && *ca) C.easy_setopt(e, OPT_CAINFO, ca);
  if (timeout_ms > 0) C.easy_setopt(e, OPT_TIMEOUT_MS, (long)timeout_ms);
  // A server that is there accepts a call at once, however long it takes to answer. libcurl's own limit is five minutes.
  C.easy_setopt(e, OPT_CONNECTTIMEOUT_MS, 10000L);
  size_t nh = lean_array_size(headers);
  for (size_t i = 0; i < nh; i++)
    t->headers_out = C.slist_append(t->headers_out, lean_string_cstr(lean_array_get_core(headers, i)));
  if (t->headers_out) C.easy_setopt(e, OPT_HTTPHEADER, t->headers_out);
  size_t blen = lean_sarray_size(body);
  if (strcmp(m, "HEAD") == 0) {
    C.easy_setopt(e, OPT_NOBODY, 1L);
  } else {
    if (blen > 0 || strcmp(m, "POST") == 0) {
      C.easy_setopt(e, OPT_POSTFIELDSIZE_LARGE, (curl_off_t)blen);
      C.easy_setopt(e, OPT_COPYPOSTFIELDS, (const char *)lean_sarray_cptr(body));
    }
    if (strcmp(m, "GET") != 0 && strcmp(m, "POST") != 0)
      C.easy_setopt(e, OPT_CUSTOMREQUEST, m);
    else if (strcmp(m, "GET") == 0 && blen > 0)
      C.easy_setopt(e, OPT_CUSTOMREQUEST, m);
  }
  C.multi_add_handle(t->multi, e);
  lean_object *h = lean_alloc_external(transfer_class, t);
  const char *err = drive(t, want_head);
  if (err == NULL && !t->head_done) {
    err = (t->done && t->result != 0) ? failure(t) : "no response";
  }
  if (err != NULL) {
    lean_object *r = io_error(err);
    lean_dec(h);  /* the finalizer frees the transfer */
    return r;
  }
  return lean_io_result_mk_ok(h);
}

LEAN_EXPORT lean_obj_res ele_curl_status(b_lean_obj_arg h, lean_obj_arg w) {
  (void)w;
  return lean_io_result_mk_ok(lean_box_uint32(get(h)->status));
}

LEAN_EXPORT lean_obj_res ele_curl_headers(b_lean_obj_arg h, lean_obj_arg w) {
  (void)w;
  Transfer *t = get(h);
  lean_object *arr = lean_mk_empty_array();
  for (size_t i = 0; i < t->nhdrs; i++) arr = lean_array_push(arr, lean_mk_string(t->hdrs[i]));
  return lean_io_result_mk_ok(arr);
}

/* The next chunk of the body, at most `max` bytes; empty at its end. */
LEAN_EXPORT lean_obj_res ele_curl_read(b_lean_obj_arg h, size_t max, lean_obj_arg w) {
  (void)w;
  Transfer *t = get(h);
  if (t->easy == NULL && t->len == 0)
    return lean_io_result_mk_ok(lean_alloc_sarray(1, 0, 0));
  const char *err = drive(t, want_body);
  if (err != NULL) return io_error(err);
  if (t->len == 0) {
    if (t->done && t->result != 0) return io_error(failure(t));
    return lean_io_result_mk_ok(lean_alloc_sarray(1, 0, 0));
  }
  size_t n = (max == 0 || t->len < max) ? t->len : max;
  lean_object *out = lean_alloc_sarray(1, n, n);
  memcpy(lean_sarray_cptr(out), t->buf, n);
  memmove(t->buf, t->buf + n, t->len - n);
  t->len -= n;
  return lean_io_result_mk_ok(out);
}

LEAN_EXPORT lean_obj_res ele_curl_close(b_lean_obj_arg h, lean_obj_arg w) {
  (void)w;
  transfer_free(get(h));
  return lean_io_result_mk_ok(lean_box(0));
}
