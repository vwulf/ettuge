/*
 * ele_metal.c: Apple's Metal, for Ele.Metal: buffers, kernels compiled from
 * source at run time, and commands that run them on the GPU.
 *
 * Metal is an Objective-C interface. It is reached here from plain C, through the
 * Objective-C runtime's own C functions, and all of it is loaded with dlopen. So
 * building Ele needs no Apple headers, framework or link flags, the same file
 * builds everywhere, and on a machine without Metal only `ele_metal_open` fails.
 *
 * Ownership follows Cocoa's rule: what comes from new…, alloc or copy is ours to
 * release, anything else is retained if it is kept. Commands retain their
 * buffers until they are done (Metal's default), so Lean may drop one that is in use.
 */
#include <lean/lean.h>
#include <dlfcn.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef void *id;
typedef void *SEL;
typedef struct { unsigned long width, height, depth; } mtl_size;

static struct {
  void *send; /* objc_msgSend, cast to the message's own type at each call */
  SEL (*sel)(const char *);
  id (*cls)(const char *);
  void *(*push)(void);
  void (*pop)(void *);
  id (*create)(void);
} M;

#define SEND(ret, obj, name, ...) (((ret (*)(id, SEL, ##__VA_ARGS__))M.send)((obj), M.sel(name)
#define CALL0(ret, obj, name) SEND(ret, obj, name)))
#define CALL1(ret, obj, name, T1, a) SEND(ret, obj, name, T1), a))
#define CALL2(ret, obj, name, T1, a, T2, b) SEND(ret, obj, name, T1, T2), a, b))
#define CALL3(ret, obj, name, T1, a, T2, b, T3, c) SEND(ret, obj, name, T1, T2, T3), a, b, c))

static const char *load_error;
static char load_error_buf[256];
static pthread_once_t load_once = PTHREAD_ONCE_INIT;

static void load(void) {
  void *objc = dlopen("/usr/lib/libobjc.A.dylib", RTLD_NOW | RTLD_LOCAL);
  void *metal = objc ? dlopen("/System/Library/Frameworks/Metal.framework/Metal", RTLD_NOW | RTLD_LOCAL) : NULL;
  if (!metal) { load_error = "there is no Metal on this machine"; return; }
  /* Without it a command-line program is told that there is no default device. */
  dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_NOW | RTLD_LOCAL);
  dlopen("/System/Library/Frameworks/Foundation.framework/Foundation", RTLD_NOW | RTLD_LOCAL);
#define SYM(field, lib, name) \
  if (!(*(void **)&M.field = dlsym(lib, name))) { \
    snprintf(load_error_buf, sizeof load_error_buf, "Metal's libraries have no %s", name); \
    load_error = load_error_buf; return; }
  SYM(send, objc, "objc_msgSend")
  SYM(sel, objc, "sel_registerName")
  SYM(cls, objc, "objc_getClass")
  SYM(push, objc, "objc_autoreleasePoolPush")
  SYM(pop, objc, "objc_autoreleasePoolPop")
  SYM(create, metal, "MTLCreateSystemDefaultDevice")
#undef SYM
}

static lean_obj_res fail(const char *msg) {
  return lean_io_result_mk_error(lean_mk_io_user_error(lean_mk_string(msg)));
}

/* `what`, and what an NSError says. */
static lean_obj_res fail_with(const char *what, id err) {
  id text = err ? CALL0(id, err, "localizedDescription") : NULL;
  const char *s = text ? CALL0(const char *, text, "UTF8String") : NULL;
  size_t n = strlen(what) + (s ? strlen(s) : 0) + 3;
  char *msg = malloc(n);
  if (!msg) return fail(what);
  snprintf(msg, n, "%s%s%s", what, s ? ": " : "", s ? s : "");
  lean_obj_res r = fail(msg);
  free(msg);
  return r;
}

static void release(id x) { if (x) CALL0(void, x, "release"); }
static id retain(id x) { if (x) CALL0(id, x, "retain"); return x; }

/* ---- What Lean holds ---- */

typedef struct {
  id device, queue;
  pthread_mutex_t lock; /* over everything below */
  id cmd, enc;          /* being filled, or NULL */
  id *sent;             /* committed, and not known to be done */
  size_t nsent, room;
  double busy;          /* seconds that the GPU worked */
  /* Waits are numbered: how many have begun, and the last that is over. */
  uint64_t begun, over;
  int refs;             /* Lean's, and one for each ele_metal_slots */
  id kept;              /* buffers that stay in reach of the GPU between commands, or NULL before macOS 15 */
  pthread_mutex_t kept_lock;
} ele_metal;

/* Places of one size, `per` of them to a buffer. A place that was given back is used again
   only when a wait that began after that is over: before, commands may still read it. */
typedef struct { id buffer; uint8_t *bytes; } ele_metal_slab;
typedef struct { size_t slab, slot; uint64_t since; } ele_metal_place;
typedef struct {
  ele_metal *device;
  size_t size, per;
  pthread_mutex_t lock; /* over everything below */
  ele_metal_slab *slabs;
  ele_metal_place *back; /* given back; room for every place */
  size_t nslabs, nback;
  int refs;              /* Lean's, and one for each place in use */
} ele_metal_slots;

/* All of an MTLBuffer, or a place in one: then `slots` is not NULL. */
typedef struct {
  id buffer;
  uint8_t *bytes;
  size_t start, size;
  ele_metal_slots *slots;
  ele_metal_place place;
} ele_metal_buffer;
typedef struct { id pipeline; size_t width, most; } ele_metal_kernel;

static void device_drop(ele_metal *d) {
  if (__atomic_sub_fetch(&d->refs, 1, __ATOMIC_ACQ_REL) > 0) return;
  void *pool = M.push();
  if (d->enc) CALL0(void, d->enc, "endEncoding");
  release(d->enc); release(d->cmd);
  for (size_t i = 0; i < d->nsent; i++) release(d->sent[i]);
  release(d->kept); release(d->queue); release(d->device);
  M.pop(pool);
  free(d->sent);
  pthread_mutex_destroy(&d->lock);
  pthread_mutex_destroy(&d->kept_lock);
  free(d);
}
/* Otherwise the system takes memory out of the GPU's reach when it has not been used for a moment, and to put gigabytes back
   takes a good part of a second. */
static void keep(ele_metal *d, id buffer, int yes) {
  if (!d->kept) return;
  void *pool = M.push();
  pthread_mutex_lock(&d->kept_lock);
  CALL1(void, d->kept, yes ? "addAllocation:" : "removeAllocation:", id, buffer);
  CALL0(void, d->kept, "commit");
  if (yes) CALL0(void, d->kept, "requestResidency");
  pthread_mutex_unlock(&d->kept_lock);
  M.pop(pool);
}
static void slots_drop(ele_metal_slots *s) {
  if (__atomic_sub_fetch(&s->refs, 1, __ATOMIC_ACQ_REL) > 0) return;
  for (size_t i = 0; i < s->nslabs; i++) keep(s->device, s->slabs[i].buffer, 0);
  for (size_t i = 0; i < s->nslabs; i++) release(s->slabs[i].buffer);
  device_drop(s->device);
  pthread_mutex_destroy(&s->lock);
  free(s->slabs);
  free(s->back);
  free(s);
}
static void device_finalize(void *p) { device_drop(p); }
static void slots_finalize(void *p) { slots_drop(p); }
static void buffer_finalize(void *p) {
  ele_metal_buffer *b = p;
  ele_metal_slots *s = b->slots;
  if (s) {
    b->place.since = __atomic_load_n(&s->device->begun, __ATOMIC_SEQ_CST) + 1; /* the first wait that will do */
    pthread_mutex_lock(&s->lock);
    s->back[s->nback++] = b->place;
    pthread_mutex_unlock(&s->lock);
    slots_drop(s);
  } else release(b->buffer);
  free(b);
}
static void kernel_finalize(void *p) { release(((ele_metal_kernel *)p)->pipeline); free(p); }
static void no_children(void *p, b_lean_obj_arg fn) { (void)p; (void)fn; }

static lean_external_class *device_class, *buffer_class, *kernel_class, *slots_class;
static pthread_once_t class_once = PTHREAD_ONCE_INIT;
static void register_classes(void) {
  device_class = lean_register_external_class(device_finalize, no_children);
  buffer_class = lean_register_external_class(buffer_finalize, no_children);
  slots_class = lean_register_external_class(slots_finalize, no_children);
  kernel_class = lean_register_external_class(kernel_finalize, no_children);
}

#define DEVICE(o) ((ele_metal *)lean_get_external_data(o))
#define BUFFER(o) ((ele_metal_buffer *)lean_get_external_data(o))
#define SLOTS(o) ((ele_metal_slots *)lean_get_external_data(o))
#define KERNEL(o) ((ele_metal_kernel *)lean_get_external_data(o))

LEAN_EXPORT lean_obj_res ele_metal_open(void) {
  pthread_once(&load_once, load);
  if (load_error) return fail(load_error);
  pthread_once(&class_once, register_classes);
  void *pool = M.push();
  id device = M.create();
  id queue = device ? CALL0(id, device, "newCommandQueue") : NULL;
  id settings = M.cls("MTLResidencySetDescriptor") ? CALL0(id, M.cls("MTLResidencySetDescriptor"), "new") : NULL;
  id kept = queue && settings ? CALL2(id, device, "newResidencySetWithDescriptor:error:", id, settings, id *, NULL) : NULL;
  if (kept) CALL1(void, queue, "addResidencySet:", id, kept);
  release(settings);
  M.pop(pool);
  ele_metal *d = queue ? calloc(1, sizeof *d) : NULL;
  if (!d) { release(kept); release(queue); release(device); return fail("Metal has no GPU here"); }
  d->device = device;
  d->queue = queue;
  d->refs = 1;
  d->kept = kept;
  pthread_mutex_init(&d->kept_lock, NULL);
  pthread_mutex_init(&d->lock, NULL);
  return lean_io_result_mk_ok(lean_alloc_external(device_class, d));
}

LEAN_EXPORT lean_obj_res ele_metal_name(b_lean_obj_arg o) {
  void *pool = M.push();
  id s = CALL0(id, DEVICE(o)->device, "name");
  const char *c = s ? CALL0(const char *, s, "UTF8String") : NULL;
  lean_obj_res r = lean_mk_string(c ? c : "");
  M.pop(pool);
  return lean_io_result_mk_ok(r);
}

LEAN_EXPORT lean_obj_res ele_metal_room(b_lean_obj_arg o) {
  return lean_io_result_mk_ok(lean_box_uint64(CALL0(uint64_t, DEVICE(o)->device, "recommendedMaxWorkingSetSize")));
}

LEAN_EXPORT lean_obj_res ele_metal_longest(b_lean_obj_arg o) {
  return lean_io_result_mk_ok(lean_box_uint64(CALL0(unsigned long, DEVICE(o)->device, "maxBufferLength")));
}

/* ---- Buffers ---- */

static id new_buffer(ele_metal *d, size_t n, uint8_t **bytes) {
  void *pool = M.push();
  id b = CALL2(id, d->device, "newBufferWithLength:options:", unsigned long, n, unsigned long, 0 /* shared */);
  *bytes = b ? CALL0(void *, b, "contents") : NULL;
  M.pop(pool);
  if (b && !*bytes) { release(b); b = NULL; }
  return b;
}

static lean_obj_res no_room(size_t n) {
  char msg[80];
  snprintf(msg, sizeof msg, "Metal has no room for a buffer of %llu bytes", (unsigned long long)n);
  return fail(msg);
}

LEAN_EXPORT lean_obj_res ele_metal_alloc(b_lean_obj_arg o, uint64_t size) {
  size_t n = size ? size : 1; /* Metal has no empty buffers. */
  ele_metal_buffer *r = calloc(1, sizeof *r);
  if (r) r->buffer = new_buffer(DEVICE(o), n, &r->bytes);
  if (!r || !r->buffer) { free(r); return no_room(n); }
  r->size = size;
  return lean_io_result_mk_ok(lean_alloc_external(buffer_class, r));
}

LEAN_EXPORT lean_obj_res ele_metal_slots_new(b_lean_obj_arg o, uint64_t size, uint64_t per) {
  /* An offset has to be a multiple of 256 for some GPUs. */
  if (size == 0 || per == 0 || size > SIZE_MAX / 2 || (size + 255) / 256 * 256 > SIZE_MAX / per) return no_room(size);
  ele_metal_slots *s = calloc(1, sizeof *s);
  if (!s) return no_room(size);
  s->device = DEVICE(o);
  __atomic_add_fetch(&s->device->refs, 1, __ATOMIC_ACQ_REL);
  s->size = size;
  s->per = per;
  s->refs = 1;
  pthread_mutex_init(&s->lock, NULL);
  return lean_io_result_mk_ok(lean_alloc_external(slots_class, s));
}

/* With the lock held: one more buffer, all of its places free. */
static int more(ele_metal_slots *s, size_t step) {
  ele_metal_slab *slabs = realloc(s->slabs, (s->nslabs + 1) * sizeof *slabs);
  if (slabs) s->slabs = slabs;
  ele_metal_place *back = realloc(s->back, (s->nslabs + 1) * s->per * sizeof *back);
  if (back) s->back = back;
  if (!slabs || !back) return 0;
  ele_metal_slab *t = &s->slabs[s->nslabs];
  if (!(t->buffer = new_buffer(s->device, step * s->per, &t->bytes))) return 0;
  for (size_t j = s->per; j-- > 0;) s->back[s->nback++] = (ele_metal_place){s->nslabs, j, 0};
  s->nslabs++;
  keep(s->device, t->buffer, 1);
  return 1;
}

LEAN_EXPORT lean_obj_res ele_metal_take(b_lean_obj_arg o) {
  ele_metal_slots *s = SLOTS(o);
  size_t step = (s->size + 255) / 256 * 256;
  ele_metal_buffer *r = calloc(1, sizeof *r);
  if (!r) return no_room(s->size);
  pthread_mutex_lock(&s->lock);
  /* A new place has since = 0, and the first wait may not have been. */
  uint64_t over = __atomic_load_n(&s->device->over, __ATOMIC_SEQ_CST);
  size_t i = s->nback;
  while (i > 0 && s->back[i - 1].since != 0 && s->back[i - 1].since > over) i--;
  if (i == 0) i = more(s, step) ? s->nback : 0;
  if (i > 0) {
    r->place = s->back[i - 1];
    s->back[i - 1] = s->back[--s->nback];
    ele_metal_slab *t = &s->slabs[r->place.slab];
    r->buffer = t->buffer;
    r->start = r->place.slot * step;
    r->bytes = t->bytes + r->start;
    r->size = s->size;
    r->slots = s;
    __atomic_add_fetch(&s->refs, 1, __ATOMIC_ACQ_REL);
  }
  pthread_mutex_unlock(&s->lock);
  if (i == 0) { free(r); return no_room(step * s->per); }
  return lean_io_result_mk_ok(lean_alloc_external(buffer_class, r));
}

/* All of the large buffer that has places i * per to (i + 1) * per - 1. */
LEAN_EXPORT lean_obj_res ele_metal_whole(b_lean_obj_arg o, uint64_t i) {
  ele_metal_slots *s = SLOTS(o);
  ele_metal_buffer *r = calloc(1, sizeof *r);
  if (!r) return fail("out of memory");
  pthread_mutex_lock(&s->lock);
  if (i < s->nslabs) {
    r->buffer = retain(s->slabs[i].buffer);
    r->bytes = s->slabs[i].bytes;
    r->size = (s->size + 255) / 256 * 256 * s->per;
  }
  pthread_mutex_unlock(&s->lock);
  if (!r->buffer) { free(r); return lean_io_result_mk_ok(lean_box(0)); }
  lean_object *some = lean_alloc_ctor(1, 1, 0);
  lean_ctor_set(some, 0, lean_alloc_external(buffer_class, r));
  return lean_io_result_mk_ok(some);
}

LEAN_EXPORT uint64_t ele_metal_place_of(b_lean_obj_arg b) {
  ele_metal_buffer *x = BUFFER(b);
  return x->slots ? x->place.slab * x->slots->per + x->place.slot : 0;
}

LEAN_EXPORT uint64_t ele_metal_size(b_lean_obj_arg b) { return BUFFER(b)->size; }

static int within(size_t off, size_t len, size_t size) { return off <= size && len <= size - off; }

LEAN_EXPORT lean_obj_res ele_metal_write(b_lean_obj_arg b, uint64_t off, b_lean_obj_arg src, uint64_t from, uint64_t len) {
  if (!within(off, len, BUFFER(b)->size) || !within(from, len, lean_sarray_size(src)))
    return fail("a write to a Metal buffer runs past an end");
  memcpy(BUFFER(b)->bytes + off, lean_sarray_cptr(src) + from, len);
  return lean_io_result_mk_ok(lean_box(0));
}

LEAN_EXPORT lean_obj_res ele_metal_write_floats(b_lean_obj_arg b, uint64_t off, b_lean_obj_arg src) {
  size_t n = lean_sarray_size(src);
  if (off % 4 || !within(off, 4 * n, BUFFER(b)->size)) return fail("a write to a Metal buffer runs past its end");
  const double *x = lean_float_array_cptr(src);
  float *y = (float *)(BUFFER(b)->bytes + off);
  for (size_t i = 0; i < n; i++) y[i] = (float)x[i];
  return lean_io_result_mk_ok(lean_box(0));
}

LEAN_EXPORT lean_obj_res ele_metal_read(b_lean_obj_arg b, uint64_t off, uint64_t len) {
  if (!within(off, len, BUFFER(b)->size)) return fail("a read of a Metal buffer runs past its end");
  lean_object *r = lean_alloc_sarray(1, len, len);
  memcpy(lean_sarray_cptr(r), BUFFER(b)->bytes + off, len);
  return lean_io_result_mk_ok(r);
}

LEAN_EXPORT lean_obj_res ele_metal_read_floats(b_lean_obj_arg b, uint64_t off, uint64_t n) {
  if (off % 4 || n > SIZE_MAX / 8 || !within(off, 4 * n, BUFFER(b)->size))
    return fail("a read of a Metal buffer runs past its end");
  lean_object *r = lean_alloc_sarray(8, n, n);
  double *y = lean_float_array_cptr(r);
  const float *x = (const float *)(BUFFER(b)->bytes + off);
  for (size_t i = 0; i < n; i++) y[i] = x[i];
  return lean_io_result_mk_ok(r);
}

/* ---- Kernels ---- */

static id string(const char *s) { return CALL1(id, M.cls("NSString"), "stringWithUTF8String:", const char *, s); }

LEAN_EXPORT lean_obj_res ele_metal_compile(b_lean_obj_arg o, b_lean_obj_arg source, b_lean_obj_arg names) {
  id device = DEVICE(o)->device;
  void *pool = M.push();
  id err = NULL;
  id options = CALL0(id, M.cls("MTLCompileOptions"), "new");
  /* No reordering of sums, and infinities and NaNs as they are. */
  CALL1(void, options, "setFastMathEnabled:", signed char, 0);
  id lib = CALL3(id, device, "newLibraryWithSource:options:error:", id, string(lean_string_cstr(source)), id, options, id *, &err);
  release(options);
  lean_obj_res bad = lib ? NULL : fail_with("the Metal source does not compile", err);
  size_t n = lean_array_size(names);
  lean_object *out = lean_mk_empty_array_with_capacity(lean_box(n));
  for (size_t i = 0; i < n && !bad; i++) {
    const char *name = lean_string_cstr(lean_array_get_core(names, i));
    id f = CALL1(id, lib, "newFunctionWithName:", id, string(name));
    if (!f) { bad = fail_with(name, NULL); break; }
    err = NULL;
    id p = CALL2(id, device, "newComputePipelineStateWithFunction:error:", id, f, id *, &err);
    release(f);
    ele_metal_kernel *k = p ? malloc(sizeof *k) : NULL;
    if (!k) { release(p); bad = fail_with(name, err); break; }
    k->pipeline = p;
    k->width = CALL0(unsigned long, p, "threadExecutionWidth");
    k->most = CALL0(unsigned long, p, "maxTotalThreadsPerThreadgroup");
    out = lean_array_push(out, lean_alloc_external(kernel_class, k));
  }
  release(lib);
  M.pop(pool);
  if (bad) { lean_dec_ref(out); return bad; }
  return lean_io_result_mk_ok(out);
}

LEAN_EXPORT uint64_t ele_metal_width(b_lean_obj_arg k) { return KERNEL(k)->width; }

/* ---- Commands ---- */

/* `args` are pairs of a buffer and an offset, bound from index 0; `consts` comes after them. */
LEAN_EXPORT lean_obj_res ele_metal_run(b_lean_obj_arg o, b_lean_obj_arg kernel, b_lean_obj_arg args, b_lean_obj_arg consts,
                                       uint64_t groups_x, uint64_t groups_y, uint64_t per_group,
                                       uint8_t ordered) {
  ele_metal *d = DEVICE(o);
  ele_metal_kernel *k = KERNEL(kernel);
  size_t n = lean_array_size(args), nc = lean_sarray_size(consts);
  if (groups_x == 0 || groups_y == 0) return lean_io_result_mk_ok(lean_box(0));
  if (per_group == 0 || per_group > k->most) return fail("too many threads in a group for this kernel");
  if (n > 30 || nc > 4096) return fail("too many arguments for a kernel");
  for (size_t i = 0; i < n; i++) {
    lean_object *a = lean_array_get_core(args, i), *off = lean_ctor_get(a, 1);
    if (!lean_is_scalar(off) || lean_unbox(off) >= BUFFER(lean_ctor_get(a, 0))->size)
      return fail("an offset past the end of a Metal buffer");
  }
  void *pool = M.push();
  pthread_mutex_lock(&d->lock);
  if (!d->enc) {
    d->cmd = retain(CALL0(id, d->queue, "commandBuffer"));
    d->enc = d->cmd ? retain(CALL1(id, d->cmd, "computeCommandEncoderWithDispatchType:", unsigned long, 1 /* concurrent */)) : NULL;
  }
  id e = d->enc;
  if (e) {
    if (ordered) CALL1(void, e, "memoryBarrierWithScope:", unsigned long, 1 /* buffers */);
    CALL1(void, e, "setComputePipelineState:", id, k->pipeline);
    for (size_t i = 0; i < n; i++) {
      lean_object *a = lean_array_get_core(args, i);
      CALL3(void, e, "setBuffer:offset:atIndex:", id, BUFFER(lean_ctor_get(a, 0))->buffer, unsigned long,
            BUFFER(lean_ctor_get(a, 0))->start + lean_unbox(lean_ctor_get(a, 1)), unsigned long, i);
    }
    if (nc) CALL3(void, e, "setBytes:length:atIndex:", const void *, lean_sarray_cptr(consts), unsigned long, nc, unsigned long, n);
    mtl_size groups = {groups_x, groups_y, 1}, each = {per_group, 1, 1};
    CALL2(void, e, "dispatchThreadgroups:threadsPerThreadgroup:", mtl_size, groups, mtl_size, each);
  }
  pthread_mutex_unlock(&d->lock);
  M.pop(pool);
  return e ? lean_io_result_mk_ok(lean_box(0)) : fail("Metal gave no command buffer");
}

/* With the lock held. False if there is no memory to remember the commands. */
static int commit(ele_metal *d) {
  if (!d->enc) return 1;
  if (d->nsent == d->room) {
    size_t room = d->room ? 2 * d->room : 16;
    id *sent = realloc(d->sent, room * sizeof *sent);
    if (!sent) return 0;
    d->sent = sent;
    d->room = room;
  }
  CALL0(void, d->enc, "endEncoding");
  release(d->enc);
  d->enc = NULL;
  CALL0(void, d->cmd, "commit");
  d->sent[d->nsent++] = d->cmd;
  d->cmd = NULL;
  return 1;
}

LEAN_EXPORT lean_obj_res ele_metal_commit(b_lean_obj_arg o) {
  ele_metal *d = DEVICE(o);
  void *pool = M.push();
  pthread_mutex_lock(&d->lock);
  int ok = commit(d);
  pthread_mutex_unlock(&d->lock);
  M.pop(pool);
  return ok ? lean_io_result_mk_ok(lean_box(0)) : fail("out of memory");
}

LEAN_EXPORT lean_obj_res ele_metal_wait(b_lean_obj_arg o) {
  ele_metal *d = DEVICE(o);
  lean_obj_res bad = NULL;
  void *pool = M.push();
  pthread_mutex_lock(&d->lock);
  uint64_t number = __atomic_add_fetch(&d->begun, 1, __ATOMIC_SEQ_CST);
  if (!commit(d)) bad = fail("out of memory");
  /* Commands of one queue run in the order they were committed. */
  if (d->nsent) CALL0(void, d->sent[d->nsent - 1], "waitUntilCompleted");
  for (size_t i = 0; i < d->nsent; i++) {
    id c = d->sent[i];
    CALL0(void, c, "waitUntilCompleted");
    if (!bad && CALL0(unsigned long, c, "status") == 5 /* error */)
      bad = fail_with("the GPU did not finish", CALL0(id, c, "error"));
    d->busy += CALL0(double, c, "GPUEndTime") - CALL0(double, c, "GPUStartTime");
    release(c);
  }
  d->nsent = 0;
  if (!d->enc) __atomic_store_n(&d->over, number, __ATOMIC_SEQ_CST);
  pthread_mutex_unlock(&d->lock);
  M.pop(pool);
  return bad ? bad : lean_io_result_mk_ok(lean_box(0));
}

LEAN_EXPORT lean_obj_res ele_metal_busy(b_lean_obj_arg o) {
  ele_metal *d = DEVICE(o);
  pthread_mutex_lock(&d->lock);
  double t = d->busy;
  pthread_mutex_unlock(&d->lock);
  return lean_io_result_mk_ok(lean_box_uint64((uint64_t)(t * 1e9)));
}
