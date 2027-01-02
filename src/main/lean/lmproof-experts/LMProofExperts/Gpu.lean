import LMProofExperts.Device
import LMProofExperts.Files
import LMProofExperts.GpuHybrid
import Ele.Metal

/-!
# The model on the Mac's GPU

`Gpu.new` puts what stays in memory into buffers of the GPU and gives a `Device`: the same six steps as
`cpu`, in 32-bit floats, with 4-bit (or 8-bit) weights used as the file has them. `Gpu.expert` puts an expert
into a buffer, so a pool of these is memory of the GPU, which on a Mac is the same memory.

Asked layer by layer, the CPU and the GPU meet once in each: `attend` waits for the router's choice. The experts that
the loop then hands over, and the next layer's attention, are sent together.

With `sweep` they meet once for many layers. The GPU is given a table that says where each expert is. It chooses, looks them
up, and goes on. If one is not there it raises a flag, and everything that was sent after that does nothing.

The kernels are below, in Metal's language. What each has to compute is lmproof's definition for `Float`, but
for rounding. That is tested against the CPU (`lmproof-experts-check --gpu`), not proved. Sums
over a row run in 32 lanes at once, and always the same ones, so a run can be repeated bit for bit.
-/

namespace LMProofExperts.Gpu

open LMProof LMProof.Model
open Ele.Metal (Buffer Kernel words)

/-! ## Kernels -/

/-- Kernels that do not depend on how weights are stored. `p` are the constants. -/
def plainSource : String := "
#include <metal_stdlib>
using namespace metal;

/* RMSNorm of a row of p[0] numbers, one group of NORM SIMD groups for each. p[1] is epsilon. The rows of x are p[2] apart. */
#define NORM 8
kernel void norm(device const float *x [[buffer(0)]], device const float *w [[buffer(1)]], device float *y [[buffer(2)]],
                 device const uint *halt [[buffer(3)]], constant uint *p [[buffer(4)]],
                 uint row [[threadgroup_position_in_grid]], uint lane [[thread_index_in_simdgroup]],
                 uint g [[simdgroup_index_in_threadgroup]]) {
  threadgroup float sums[NORM];
  if (*halt) return;
  const uint d = p[0];
  x += row * p[2]; y += row * d;
  float s = 0;
  for (uint j = g * 32 + lane; j < d; j += NORM * 32) s += x[j] * x[j];
  s = simd_sum(s);
  if (lane == 0) sums[g] = s;
  threadgroup_barrier(mem_flags::mem_threadgroup);
  s = 0;
  for (uint i = 0; i < NORM; i++) s += sums[i];
  const float inv = 1 / precise::sqrt(s / float(d) + as_type<float>(p[1]));
  for (uint j = g * 32 + lane; j < d; j += NORM * 32) y[j] = x[j] * inv * w[j];
}

/* RoPE in place on the first 2 * p[1] numbers of each head. A row has p[0] heads of p[2] numbers. The tables have a row for each row. */
kernel void rope(device float *x [[buffer(0)]], device const float *c [[buffer(1)]], device const float *s [[buffer(2)]],
                 device const uint *halt [[buffer(3)]], constant uint *p [[buffer(4)]],
                 uint row [[threadgroup_position_in_grid]], uint lane [[thread_index_in_simdgroup]]) {
  if (*halt) return;
  const uint heads = p[0], half_ = p[1], wide = p[2];
  x += row * heads * wide; c += row * half_; s += row * half_;
  for (uint k = lane; k < heads * half_; k += 32) {
    const uint i = k % half_, j = k / half_ * wide + i;
    const float a = x[j], b = x[j + half_];
    x[j] = a * c[i] - b * s[i];
    x[j + half_] = b * c[i] + a * s[i];
  }
}

/* One head of one row against all keys up to its own position. SIMD group g of the TEAM ones takes every TEAM-th key.
   The softmax is taken as the scores come: sums so far are scaled down when a larger one does. */
#define TEAM 8
kernel void attend(device const float *q [[buffer(0)]], device const float *K [[buffer(1)]], device const float *V [[buffer(2)]],
                   device float *out [[buffer(3)]], device const uint *halt [[buffer(4)]], constant uint *p [[buffer(5)]],
                   uint2 at [[threadgroup_position_in_grid]], uint lane [[thread_index_in_simdgroup]],
                   uint g [[simdgroup_index_in_threadgroup]]) {
  threadgroup float sums[TEAM][HD], tops[TEAM], totals[TEAM];
  if (*halt) return;
  const uint heads = HEADS, shared = HEADS / KV, len = p[0] + at.y + 1, step = KV * HD;
  q += (at.y * heads + at.x) * HD; out += (at.y * heads + at.x) * HD;
  K += at.x / shared * HD + g * step; V += at.x / shared * HD + g * step;
  const float scale = 1 / precise::sqrt(float(HD));
  float mine[(HD + 31) / 32], sum[(HD + 31) / 32];
  for (uint l = lane, t = 0; l < HD; l += 32, t++) { mine[t] = q[l]; sum[t] = 0; }
  float z = 0, top = -INFINITY;
  for (uint j = g; j < len; j += TEAM, K += TEAM * step, V += TEAM * step) {
    float s = 0;
    for (uint l = lane, t = 0; l < HD; l += 32, t++) s += mine[t] * K[l];
    s = simd_sum(s) * scale;
    const float m = max(top, s), down = precise::exp(top - m), e = precise::exp(s - m);
    top = m;
    z = z * down + e;
    for (uint l = lane, t = 0; l < HD; l += 32, t++) sum[t] = sum[t] * down + e * V[l];
  }
  for (uint l = lane, t = 0; l < HD; l += 32, t++) sums[g][l] = sum[t];
  if (lane == 0) { tops[g] = top; totals[g] = z; }
  threadgroup_barrier(mem_flags::mem_threadgroup);
  if (g != 0) return;
  for (uint i = 0; i < TEAM; i++) top = max(top, tops[i]);
  z = 0;
  float weight[TEAM];
  for (uint i = 0; i < TEAM; i++) { weight[i] = precise::exp(tops[i] - top); z += weight[i] * totals[i]; }
  for (uint l = lane; l < HD; l += 32) {
    float y = 0;
    for (uint i = 0; i < TEAM; i++) y += weight[i] * sums[i][l];
    out[l] = y / z;
  }
}

/* Row r gets the sum over j < p[1] of w[r][j] times row r * p[1] + j of y. Rows have p[0] numbers, 256 to a group. */
kernel void gather(device const float *y [[buffer(0)]], device const float *w [[buffer(1)]], device float *x [[buffer(2)]],
                   device const uint *halt [[buffer(3)]], constant uint *p [[buffer(4)]],
                   uint2 at [[threadgroup_position_in_grid]], uint lane [[thread_index_in_simdgroup]]) {
  if (*halt) return;
  const uint d = p[0], k = p[1], end = min(d, (at.x + 1) * 256);
  x += at.y * d; w += at.y * k; y += at.y * k * d;
  for (uint i = at.x * 256 + lane; i < end; i += 32) {
    float s = 0;
    for (uint j = 0; j < k; j++) s += w[j] * y[j * d + i];
    x[i] += s;
  }
}

/* For each row of the router's logits the TOP likeliest experts, the first one of equals, and their weights, which are
   divided by their sum if p[0]. With p[2], a layer's number + 1, that is raised if one has no place in the table's row for that
   layer, which starts at p[1]. */
kernel void choose(device const float *l [[buffer(0)]], device const uint *table [[buffer(1)]], device uint *ids [[buffer(2)]],
                   device float *w [[buffer(3)]], device uint *halt [[buffer(4)]], constant uint *p [[buffer(5)]],
                   uint row [[threadgroup_position_in_grid]], uint lane [[thread_index_in_simdgroup]]) {
  if (*halt) return;
  l += row * EXPERTS; ids += row * TOP; w += row * TOP;
  /* Every 32nd expert is this lane's. */
  float mine[(EXPERTS + 31) / 32], top = -INFINITY, z = 0, s = 0;
  bool taken[(EXPERTS + 31) / 32];
  for (uint e = lane, t = 0; e < EXPERTS; e += 32, t++) {
    mine[t] = isnan(l[e]) ? -INFINITY : l[e];
    taken[t] = false;
    top = max(top, mine[t]);
  }
  top = simd_max(top);
  for (uint e = lane, t = 0; e < EXPERTS; e += 32, t++) z += precise::exp(mine[t] - top);
  z = simd_sum(z);
  float weight[TOP];
  for (uint j = 0; j < TOP; j++) {
    float v = -INFINITY;
    uint best = 0xffffffff;
    for (uint e = lane, t = 0; e < EXPERTS; e += 32, t++)
      if (!taken[t] && (best == 0xffffffff || mine[t] > v)) { v = mine[t]; best = e; }
    v = simd_max(v);
    best = simd_min(best != 0xffffffff && mine[best / 32] == v ? best : 0xffffffff);
    if (best % 32 == lane) taken[best / 32] = true;
    weight[j] = precise::exp(v - top) / z;
    s += weight[j];
    if (lane == 0) {
      ids[j] = best;
      if (p[2] && table[p[1] + best] == 0xffffffff) *halt = p[2];
    }
  }
  if (lane == 0) for (uint j = 0; j < TOP; j++) w[j] = p[0] ? weight[j] / s : weight[j];
}
"

/-- Kernels for one way to store weights. Four rows of a matrix go to one SIMD group, whose lanes take eight weights
at a time, all of the same group. -/
def packedSource (bits size : Nat) (scale : Kind) : String :=
  let (type, number) := match scale with
    | .f16 => ("half", "float(v)")
    | .bf16 => ("ushort", "as_type<float>(uint(v) << 16)")
    | _ => ("float", "v")
  s!"
#define SIZE {size}
#define BITS {bits}
typedef {type} scale_t;
inline float number(scale_t v) \{ return {number}; }
" ++ "
#include <metal_stdlib>
using namespace metal;
#define ROWS 4

/* Codes j .. j + 7 of a row, which starts at `row`. */
inline void eight(device const uint *row, uint j, thread float4 &a, thread float4 &b) {
#if BITS == 4
  const uint w = row[j / 8];
  a = float4((uint4(w) >> uint4(0, 4, 8, 12)) & 15);
  b = float4((uint4(w) >> uint4(16, 20, 24, 28)) & 15);
#else
  a = float4((uint4(row[j / 4]) >> uint4(0, 8, 16, 24)) & 255);
  b = float4((uint4(row[j / 4 + 1]) >> uint4(0, 8, 16, 24)) & 255);
#endif
}

/* Rows first .. first + ROWS - 1 of a matrix with `in` columns, times x. */
inline float4 products(device const uint *codes, device const scale_t *scales, device const scale_t *biases,
                       device const float *x, uint in, uint out, uint first, uint lane) {
  float4 y = 0;
  for (uint j = lane * 8; j < in; j += 256) {
    const float4 u = *(device const packed_float4 *)(x + j), v = *(device const packed_float4 *)(x + j + 4);
    const float s = dot(u, float4(1)) + dot(v, float4(1));
    for (uint t = 0; t < ROWS && first + t < out; t++) {
      const uint row = first + t, g = row * (in / SIZE) + j / SIZE;
      float4 a, b;
      eight(codes + row * (in * BITS / 32), j, a, b);
      y[t] += number(scales[g]) * (dot(a, u) + dot(b, v)) + number(biases[g]) * s;
    }
  }
  return simd_sum(y);
}

/* y = W x for each row of x, or y += W x if p[2]. W has p[0] columns and p[1] rows. */
kernel void product(device const uint *codes [[buffer(0)]], device const scale_t *scales [[buffer(1)]],
                    device const scale_t *biases [[buffer(2)]], device const float *x [[buffer(3)]], device float *y [[buffer(4)]],
                    device const uint *halt [[buffer(5)]], constant uint *p [[buffer(6)]], uint2 at [[threadgroup_position_in_grid]],
                    uint lane [[thread_index_in_simdgroup]]) {
  if (*halt) return;
  const uint in = p[0], out = p[1], first = at.x * ROWS;
  const float4 r = products(codes, scales, biases, x + at.y * in, in, out, first, lane);
  if (lane < ROWS && first + lane < out) {
    device float *to = y + at.y * out + first + lane;
    *to = p[2] ? *to + r[lane] : r[lane];
  }
}

/* An expert's first half, silu(gate x) * (up x). Output row p[2 + 2 j] is for row p[3 + 2 j] of x. */
kernel void inner(device const uint *gc [[buffer(0)]], device const scale_t *gs [[buffer(1)]], device const scale_t *gb [[buffer(2)]],
                  device const uint *uc [[buffer(3)]], device const scale_t *us [[buffer(4)]], device const scale_t *ub [[buffer(5)]],
                  device const float *x [[buffer(6)]], device float *y [[buffer(7)]], constant uint *p [[buffer(8)]],
                  uint2 at [[threadgroup_position_in_grid]], uint lane [[thread_index_in_simdgroup]]) {
  const uint in = p[0], out = p[1], first = at.x * ROWS;
  x += p[3 + 2 * at.y] * in;
  const float4 g = products(gc, gs, gb, x, in, out, first, lane);
  const float4 u = products(uc, us, ub, x, in, out, first, lane);
  if (lane < ROWS && first + lane < out)
    y[p[2 + 2 * at.y] * out + first + lane] = g[lane] / (1 + precise::exp(-g[lane])) * u[lane];
}

/* Its second half: row p[2 + 2 j] of y is down times that row of x. */
kernel void outer(device const uint *codes [[buffer(0)]], device const scale_t *scales [[buffer(1)]],
                  device const scale_t *biases [[buffer(2)]], device const float *x [[buffer(3)]], device float *y [[buffer(4)]],
                  constant uint *p [[buffer(5)]], uint2 at [[threadgroup_position_in_grid]],
                  uint lane [[thread_index_in_simdgroup]]) {
  const uint in = p[0], out = p[1], first = at.x * ROWS, row = p[2 + 2 * at.y];
  const float4 r = products(codes, scales, biases, x + row * in, in, out, first, lane);
  if (lane < ROWS && first + lane < out) y[row * out + first + lane] = r[lane];
}

/* Where the expert is that was chosen as number j: PLACES of them to a buffer, each STEP bytes long. */
#define POOLS device const uchar *b0 [[buffer(0)]], device const uchar *b1 [[buffer(1)]], device const uchar *b2 [[buffer(2)]], \
  device const uchar *b3 [[buffer(3)]], device const uchar *b4 [[buffer(4)]], device const uchar *b5 [[buffer(5)]], \
  device const uchar *b6 [[buffer(6)]], device const uchar *b7 [[buffer(7)]], device const uint *table [[buffer(8)]], \
  device const uint *ids [[buffer(9)]]
inline device const uchar *place(uint at, uint places, uint step, device const uchar *b0, device const uchar *b1, device const uchar *b2,
    device const uchar *b3, device const uchar *b4, device const uchar *b5, device const uchar *b6, device const uchar *b7) {
  device const uchar *b;
  switch (at / places) {
    case 0: b = b0; break; case 1: b = b1; break; case 2: b = b2; break; case 3: b = b3; break;
    case 4: b = b4; break; case 5: b = b5; break; case 6: b = b6; break; default: b = b7;
  }
  return b + ulong(at % places) * step;
}

/* `inner` and `outer` for one row and all of its experts, found in the table's row that starts at p[2]. p[3] places to a buffer, of
   p[4] bytes; then where the matrices start in a place. */
kernel void inner_at(POOLS, device const float *x [[buffer(10)]], device float *y [[buffer(11)]], device const uint *halt [[buffer(12)]],
                     constant uint *p [[buffer(13)]], uint2 at [[threadgroup_position_in_grid]],
                     uint lane [[thread_index_in_simdgroup]]) {
  if (*halt) return;
  const uint in = p[0], out = p[1], first = at.x * ROWS;
  device const uchar *b = place(table[p[2] + ids[at.y]], p[3], p[4], b0, b1, b2, b3, b4, b5, b6, b7);
#define CODES(j) (device const uint *)(b + p[j])
#define SCALES(j) (device const scale_t *)(b + p[j])
  const float4 g = products(CODES(5), SCALES(6), SCALES(7), x, in, out, first, lane);
  const float4 u = products(CODES(8), SCALES(9), SCALES(10), x, in, out, first, lane);
  if (lane < ROWS && first + lane < out) y[at.y * out + first + lane] = g[lane] / (1 + precise::exp(-g[lane])) * u[lane];
}

kernel void outer_at(POOLS, device const float *x [[buffer(10)]], device float *y [[buffer(11)]], device const uint *halt [[buffer(12)]],
                     constant uint *p [[buffer(13)]], uint2 at [[threadgroup_position_in_grid]],
                     uint lane [[thread_index_in_simdgroup]]) {
  if (*halt) return;
  const uint in = p[0], out = p[1], first = at.x * ROWS;
  device const uchar *b = place(table[p[2] + ids[at.y]], p[3], p[4], b0, b1, b2, b3, b4, b5, b6, b7);
  const float4 r = products(CODES(5), SCALES(6), SCALES(7), x + at.y * in, in, out, first, lane);
  if (lane < ROWS && first + lane < out) y[at.y * out + first + lane] = r[lane];
}

/* Rows p[1], p[2], ... of a table with p[0] columns. */
kernel void look_up(device const uint *codes [[buffer(0)]], device const scale_t *scales [[buffer(1)]],
                    device const scale_t *biases [[buffer(2)]], device float *y [[buffer(3)]], constant uint *p [[buffer(4)]],
                    uint at [[threadgroup_position_in_grid]], uint lane [[thread_index_in_simdgroup]]) {
  const uint d = p[0], row = p[1 + at];
  for (uint j = lane * 8; j < d; j += 256) {
    const uint g = row * (d / SIZE) + j / SIZE;
    float4 a, b;
    eight(codes + row * (d * BITS / 32), j, a, b);
    *(device packed_float4 *)(y + at * d + j) = number(scales[g]) * a + number(biases[g]);
    *(device packed_float4 *)(y + at * d + j + 4) = number(scales[g]) * b + number(biases[g]);
  }
}
"

/-- The kernels for one way to store weights. -/
structure PackedKernels where
  product : Kernel
  inner : Kernel
  outer : Kernel
  lookUp : Kernel
  innerAt : Kernel
  outerAt : Kernel

/-- How weights are stored: bits, the groups' size, and what a scale is. -/
abbrev Way := Nat × Nat × Kind

/-- Where experts are: places of `size` bytes, `per` of them to one of Metal's buffers. -/
structure Slots where
  slots : Ele.Metal.Slots
  size : Nat
  per : Nat

/-- The kernels of Qwen's mixtures (`hybridSource`). -/
structure HybridKernels where
  gate : Kernel
  convolve : Kernel
  delta : Kernel

/-- The GPU, and the kernels made so far. -/
structure Gpu where
  dev : Ele.Metal.Device
  norm : Kernel
  rope : Kernel
  attend : Kernel
  gather : Kernel
  choose : Kernel
  hybrid : Option HybridKernels
  ways : IO.Ref (List (Way × PackedKernels))
  /-- For how many experts there should be room. -/
  places : Nat
  slots : IO.Ref (Option Slots)
  /-- 0, or the layer where a sweep could not go on, plus 1. -/
  halt : Buffer

private def bad {α : Type} (msg : String) : IO α := throw (.userError msg)

/-- Kernels run in groups of 32 threads, which have to be one SIMD group. -/
private def compile (dev : Ele.Metal.Device) (source : String) (names : Array String) : IO (Array Kernel) := do
  let ks ← dev.compile source names
  for k in ks do
    if k.width != 32 then bad s!"this GPU runs {k.width} threads in step, and the kernels need 32"
  return ks

/-- `places`: how many experts will be on the GPU at once, about. There may be more. -/
def Gpu.open (c : Config) (places : Nat := 512) : IO Gpu := do
  let b := c.base
  if c.topK > c.experts then bad s!"each token goes to {c.topK} of {c.experts} experts"
  let dev ← Ele.Metal.open'
  let sizes := s!"#define HEADS {b.nHeads}\n#define KV {b.nKv}\n#define HD {b.headDim}\n#define EXPERTS {c.experts}\n#define TOP {c.topK}\n"
  let hybrid ← c.hybrid.mapM fun y => do
    match ← compile dev (hybridSource y) #["gate", "convolve", "delta"] with
    | #[gate, convolve, delta] => pure ({ gate, convolve, delta } : HybridKernels)
    | _ => bad "missing kernels"
  match ← compile dev (sizes ++ plainSource) #["norm", "rope", "attend", "gather", "choose"] with
  | #[norm, rope, attend, gather, choose] =>
    return { dev, norm, rope, attend, gather, choose, hybrid, ways := ← IO.mkRef [], places, slots := ← IO.mkRef none, halt := ← dev.alloc 4 }
  | _ => bad "missing kernels"

/-- The kernels for a way to store weights, compiled when it is first met. -/
def Gpu.kernels (g : Gpu) (way : Way) : IO PackedKernels := do
  if let some ks := (← g.ways.get).lookup way then return ks
  let (bits, size, scale) := way
  match ← compile g.dev (packedSource bits size scale) #["product", "inner", "outer", "look_up", "inner_at", "outer_at"] with
  | #[product, inner, outer, lookUp, innerAt, outerAt] =>
    let ks : PackedKernels := { product, inner, outer, lookUp, innerAt, outerAt }
    g.ways.modify ((way, ks) :: ·)
    return ks
  | _ => bad "missing kernels"

/-! ## Matrices -/

/-- A matrix in a buffer: where its codes, scales and biases start. -/
structure Mat where
  buf : Buffer
  codes : Nat
  scales : Nat
  biases : Nat
  rows : Nat
  cols : Nat
  way : Way
  kernels : PackedKernels

def Mat.args (A : Mat) : Array (Buffer × Nat) := #[(A.buf, A.codes), (A.buf, A.scales), (A.buf, A.biases)]

private def round16 (n : Nat) : Nat := (n + 15) / 16 * 16

/-- A place for an expert of this many bytes. Seven buffers are enough for all that are expected, and a kernel can be given eight.
An expert of another size than the first gets a buffer of its own. -/
def Gpu.place (g : Gpu) (size : Nat) : IO Buffer := do
  let s ← match ← g.slots.get with
    | some s => pure s
    | none =>
      let per := max 1 (min ((g.places + 6) / 7) ((← g.dev.longest).toNat / (size + 256)))
      let s : Slots := { slots := ← g.dev.slots size.toUInt64 per.toUInt64, size, per }
      -- Another thread may have been faster.
      g.slots.modifyGet fun old => (old.getD s, some (old.getD s))
  if s.size == size then s.slots.take else g.dev.alloc size.toUInt64

/-- Put matrices, each with its rows and columns, into one buffer. -/
def Gpu.upload (g : Gpu) (ms : List (Nat × Nat × Packed)) (alloc : Nat → IO Buffer := fun n => g.dev.alloc n.toUInt64) : IO (List Mat) := do
  let mut size := 0
  let mut parts : Array (Groups × Nat × Nat × Nat × Nat × Nat) := #[]
  for (rows, cols, P) in ms do
    let .grouped G := P | bad "the GPU runs only weights of 4 or 8 bits: make a copy with `--quantize`"
    if !([4, 8].contains G.bits) then bad s!"the GPU does not run weights of {G.bits} bits"
    if G.scale.kind == .f64 || G.scale.kind != G.bias.kind then bad "the GPU needs scales and biases of one kind, not float64"
    if G.size % 8 != 0 || cols % 8 != 0 then bad s!"the GPU needs groups and rows of a multiple of 8, not {G.size} and {cols}"
    let codes := size
    let scales := codes + round16 (rows * cols * G.bits / 8)
    let biases := scales + round16 (rows * cols / G.size * G.scale.kind.dtype.bytes)
    size := biases + round16 (rows * cols / G.size * G.bias.kind.dtype.bytes)
    parts := parts.push (G, rows, cols, codes, scales, biases)
  let buf ← alloc size
  parts.toList.mapM fun (G, rows, cols, codes, scales, biases) => do
    let put := fun (at' : Nat) (src : ByteArray) (off len : Nat) => buf.write at'.toUInt64 src off.toUInt64 len.toUInt64
    put codes G.bytes G.off (rows * cols * G.bits / 8)
    put scales G.scale.bytes G.scale.off (rows * cols / G.size * G.scale.kind.dtype.bytes)
    put biases G.bias.bytes G.bias.off (rows * cols / G.size * G.bias.kind.dtype.bytes)
    let way := (G.bits, G.size, G.scale.kind)
    return { buf, codes, scales, biases, rows, cols, way, kernels := ← g.kernels way }

/-- An expert in one buffer. -/
structure Expert where
  gate : Mat
  up : Mat
  down : Mat
  /-- Its place, if a kernel can find it by that. -/
  place : Option Nat

def Gpu.expert (g : Gpu) (c : Config) (E : LMProofExperts.Expert) : IO Gpu.Expert := do
  let d := c.base.dModel
  let f := c.base.ffn
  match ← g.upload [(f, d, E.gate), (f, d, E.up), (d, f, E.down)] g.place with
  | [gate, up, down] =>
    if gate.way != up.way then bad "an expert's gate and up matrices are stored in different ways"
    let slots ← g.slots.get
    let place := match slots with
      | some s => if s.size == gate.buf.size.toNat && gate.buf.place.toNat < 8 * s.per then some gate.buf.place.toNat else none
      | none => none
    return { gate, up, down, place }
  | _ => bad "missing matrices"

/-- `n` floats of 32 bits. -/
def Gpu.floats (g : Gpu) (n : Nat) : IO Buffer := g.dev.alloc (4 * n).toUInt64

def Gpu.vector (g : Gpu) (x : FloatArray) : IO Buffer := do
  let b ← g.floats x.size
  b.writeFloats 0 x
  return b

/-- Groups of four rows. -/
private def fours (n : Nat) : Nat := (n + 3) / 4

/-- Run a kernel that does nothing when the flag is up. -/
def Gpu.run (g : Gpu) (k : Kernel) (args : Array (Buffer × Nat)) (ps : List UInt32) (x y per : Nat) (ordered := true) : IO Unit :=
  g.dev.run k (args.push (g.halt, 0)) (words ps) x.toUInt64 y.toUInt64 per.toUInt64 ordered

/-- `y = A x`, or `y += A x`, for `n` rows. `x` and `y` are where they start. -/
def Gpu.product (g : Gpu) (A : Mat) (n : Nat) (x y : Buffer × Nat) (add := false) (ordered := true) : IO Unit :=
  g.run A.kernels.product (A.args ++ #[x, y]) [A.cols.toUInt32, A.rows.toUInt32, if add then 1 else 0]
    (fours A.rows) n 32 ordered

def Gpu.rmsnorm (g : Gpu) (eps : Float) (n d : Nat) (x : Buffer × Nat) (w : Buffer) (y : Buffer × Nat)
    (ordered := true) (apart : Nat := d) : IO Unit :=
  g.run g.norm #[x, (w, 0), y] [d.toUInt32, eps.toFloat32.toBits, apart.toUInt32] n 1 256 ordered

/-- How many rows' numbers fit in a kernel's constants. -/
def most : Nat := 500

/-- `xs` in pieces of at most `most`, each with where it starts. -/
def chunks {α : Type} (xs : Array α) : List (Nat × List α) :=
  (List.range ((xs.size + most - 1) / most)).map fun j => (j * most, (xs.extract (j * most) ((j + 1) * most)).toList)

/-! ## A layer -/

/-- A layer's attention, and what it remembers. -/
inductive Mixer where
  /-- The norms, with `qkNorm`, are for all heads of a row together. -/
  | attention (q k v o : Mat) (norms : Option (Buffer × Buffer)) (keys values : Buffer)
  | gated (q k v o : Mat) (qNorm kNorm : Buffer) (keys values : Buffer)
  | delta (qkv z b a o : Mat) (conv aLog dtBias norm : Buffer) (window states : Buffer)

structure Block where
  attnNorm : Buffer
  mixer : Mixer
  mlpNorm : Buffer
  router : Mat
  /-- The expert that every row goes to, and its gate. -/
  shared : Option (Mat × Mat × Mat × Mat)

/-- Buffers for up to `n` rows at a time. -/
structure Rows where
  n : Nat := 0
  x : Buffer
  /-- A normalised copy. -/
  h : Buffer
  q : Buffer
  a : Buffer
  /-- For the `j`-th expert of row `r`, in row `r · topK + j`: the inside of it, and what it gives. -/
  inner : Buffer
  outer : Buffer
  /-- And its weight. -/
  weights : Buffer
  /-- `h` as the next layer's router sees it. -/
  h' : Buffer
  /-- The router's logits, and what they choose. -/
  l : Buffer
  ids : Buffer
  chosen : Buffer
  /-- The same for the next layer's router. -/
  l' : Buffer
  ids' : Buffer
  chosen' : Buffer
  /-- For Qwen's layers: queries with their gates, or queries, keys and values; the same after the convolution; `z`, `a`, `b`;
  and for the expert that every row goes to, its two halves, what it gives, and its weight. -/
  wide : Buffer
  u : Buffer
  z : Buffer
  ra : Buffer
  rb : Buffer
  sg : Buffer
  su : Buffer
  so : Buffer
  sw : Buffer

def Gpu.rows (g : Gpu) (c : Config) (n : Nat) : IO Rows := do
  let b := c.base
  let (cd, vd, vh) := (c.hybrid.map fun y => (y.convDim, y.valueDim, y.vHeads)).getD (0, 0, 0)
  let some' := fun k => g.floats (max 1 (n * k))
  return { n, x := ← g.floats (n * b.dModel), h := ← g.floats (n * b.dModel), q := ← g.floats (n * b.qDim)
           a := ← g.floats (n * max b.qDim vd), inner := ← g.floats (n * c.topK * b.ffn)
           outer := ← g.floats (n * c.topK * b.dModel), weights := ← g.floats (n * c.topK)
           h' := ← g.floats (n * b.dModel)
           l := ← g.floats (n * c.experts), ids := ← g.floats (n * c.topK), chosen := ← g.floats (n * c.topK)
           l' := ← g.floats (n * c.experts), ids' := ← g.floats (n * c.topK), chosen' := ← g.floats (n * c.topK)
           wide := ← some' (if c.hybrid.isSome then max cd (2 * b.qDim) else 0), u := ← some' cd, z := ← some' vd
           ra := ← some' vh, rb := ← some' vh, sg := ← some' c.sharedFfn, su := ← some' c.sharedFfn
           so := ← some' (if c.sharedFfn == 0 then 0 else b.dModel), sw := ← some' 1 }

/-- An expert that was handed over: which rows of `inner` it fills, each with the row it is for. -/
structure Job where
  expert : Gpu.Expert
  picks : Array (Nat × Nat)

/-- Start these experts, all at the same time. -/
def Gpu.start (g : Gpu) (R : Rows) (jobs : Array Job) : IO Unit := do
  let calls := jobs.flatMap fun J => ((chunks J.picks).map fun (_, part) => (J.expert, part)).toArray
  for ((E, part), i) in calls.zipIdx do
    g.dev.run E.gate.kernels.inner (E.gate.args ++ E.up.args ++ #[(R.h, 0), (R.inner, 0)])
      (words (E.gate.cols.toUInt32 :: E.gate.rows.toUInt32 :: part.flatMap fun (to, r) => [to.toUInt32, r.toUInt32]))
      (fours E.gate.rows).toUInt64 part.length.toUInt64 32 (ordered := i == 0)
  for ((E, part), i) in calls.zipIdx do
    g.dev.run E.down.kernels.outer (E.down.args ++ #[(R.inner, 0), (R.outer, 0)])
      (words (E.down.cols.toUInt32 :: E.down.rows.toUInt32 :: part.flatMap fun (to, r) => [to.toUInt32, r.toUInt32]))
      (fours E.down.rows).toUInt64 part.length.toUInt64 32 (ordered := i == 0)

/-- How many experts are started together. -/
def together : Nat := 8

/-- Where a text is. -/
structure Place where
  /-- The position of the first of the present rows, and how many there are. -/
  pos : Nat := 0
  n : Nat := 0
  tables : Option (Buffer × Buffer) := none

/-- What `choose` left for `n` rows of `k` experts, from the `at'`-th row on. -/
def readChoice (ids weights : Buffer) (k at' n : Nat) : IO Choice := do
  let is ← ids.read (4 * at' * k).toUInt64 (4 * n * k).toUInt64
  let ws ← weights.readFloats (4 * at' * k).toUInt64 (n * k).toUInt64
  return (Array.range n).map fun r => (List.range k).map fun j =>
    let t := r * k + j
    ((is.get! (4 * t)).toNat + 256 * (is.get! (4 * t + 1)).toNat + 65536 * (is.get! (4 * t + 2)).toNat, ws[t]!)

/-- Put everything but the experts on the GPU: a device for texts of up to `room` tokens. -/
def Gpu.device (g : Gpu) (c : Config) (w : Weights) (room : Nat) : IO (Device IO Gpu.Expert) := do
  let b := c.base
  let d := b.dModel
  let k := c.topK
  let one := fun rows cols P => do
    match ← g.upload [(rows, cols, P)] with
    | [A] => return A
    | _ => bad "missing matrix"
  let mut made : Array Block := #[]
  for B in w.blocks do
    let cache := g.floats (room * b.kvDim)
    let mixer ← match B.mixer, c.hybrid with
      | .attention q k v o qn kn, _ => do
        let norms ← if c.qkNorm then (do pure (some (← g.vector qn, ← g.vector kn))) else pure none
        pure (Mixer.attention (← one b.qDim d q) (← one b.kvDim d k) (← one b.kvDim d v) (← one d b.qDim o) norms (← cache) (← cache))
      | .gated q k v o qn kn, _ => do
        pure (Mixer.gated (← one (2 * b.qDim) d q) (← one b.kvDim d k) (← one b.kvDim d v) (← one d b.qDim o)
          (← g.vector qn) (← g.vector kn) (← cache) (← cache))
      | .delta D, some y => do
        pure (Mixer.delta (← one y.convDim d D.qkv) (← one y.valueDim d D.z) (← one y.vHeads d D.b) (← one y.vHeads d D.a)
          (← one d y.valueDim D.o) (← g.vector D.conv) (← g.vector D.aLog) (← g.vector D.dtBias) (← g.vector D.norm)
          (← g.floats (max 1 ((y.convK - 1) * y.convDim))) (← g.floats (y.vHeads * y.dk * y.dv)))
      | .delta _, none => bad "a delta layer without its sizes"
    let shared ← B.shared.mapM fun S => do
      return (← one c.sharedFfn d S.expert.gate, ← one c.sharedFfn d S.expert.up, ← one d c.sharedFfn S.expert.down, ← one 1 d S.gate)
    made := made.push { attnNorm := ← g.vector B.attnNorm, mixer, shared
                        mlpNorm := ← g.vector B.mlpNorm, router := ← one c.experts d B.router }
  let embed ← one b.vocab d w.embed
  let head ← one b.vocab d w.head
  let norm ← g.vector w.norm
  let last ← g.floats d
  let out ← g.floats b.vocab
  let place ← IO.mkRef ({} : Place)
  let rows ← IO.mkRef (← g.rows c 1)
  let jobs ← IO.mkRef (#[] : Array Job)
  -- For sweeps: where the experts are, what each layer chose, and whether `out` has the logits already.
  let table ← g.floats (b.nLayers * c.experts)
  let ids ← g.floats (b.nLayers * k)
  let chosen ← g.floats (b.nLayers * k)
  let ready ← IO.mkRef false
  let blocks := made
  let block := fun (i : Nat) => match blocks[i]? with
    | some B => (pure B : IO Block)
    | none => bad s!"there is no layer {i}"
  let flag : UInt32 := if c.normTopK then 1 else 0
  let rotary := (c.hybrid.map (·.rotary)).getD b.headDim
  let gather := fun (R : Rows) (y : Buffer) (weights : Buffer × Nat) (n k : Nat) =>
    g.run g.gather #[(y, 0), weights, (R.x, 0)] [d.toUInt32, k.toUInt32] ((d + 255) / 256) n 32
  let hybrid : IO HybridKernels := match g.hybrid with
    | some H => pure H
    | none => bad "missing kernels"
  -- `gate` of `hybridSource`: rows of `w` numbers; those of `z` are `apart`, and begin at `from'`.
  let gate := fun (x z : Buffer) (rows w apart from' mode : Nat) (ordered : Bool) => do
    g.run (← hybrid).gate #[(x, 0), (z, 0)] [w.toUInt32, apart.toUInt32, from'.toUInt32, mode.toUInt32] rows 1 32 ordered
  -- RoPE, attention and the keys and values of `n` rows from position `pos`, when queries and keys are ready.
  let look := fun (R : Rows) (keys values : Buffer) => do
    let { pos, n, tables := some (cs, sn) } ← place.get | bad "no tokens were given"
    let turn := fun (x : Buffer × Nat) (heads : Nat) (ordered : Bool) =>
      g.run g.rope #[x, (cs, 0), (sn, 0)] [heads.toUInt32, (rotary / 2).toUInt32, b.headDim.toUInt32] n 1 32 ordered
    turn (R.q, 0) b.nHeads true
    turn (keys, 4 * pos * b.kvDim) b.nKv false
    g.run g.attend #[(R.q, 0), (keys, 0), (values, 0), (R.a, 0)] [pos.toUInt32] b.nHeads n 256
  -- The attention half of layer `i`, its router's logits, and the expert that every row goes to.
  let layer := fun (i : Nat) (R : Rows) => do
    let { pos, n, .. } ← place.get
    let B ← block i
    let kvAt := 4 * pos * b.kvDim
    g.rmsnorm b.eps n d (R.x, 0) B.attnNorm (R.h, 0)
    match B.mixer with
    | .attention q k v o norms keys values =>
      g.product q n (R.h, 0) (R.q, 0)
      g.product k n (R.h, 0) (keys, kvAt) (ordered := false)
      g.product v n (R.h, 0) (values, kvAt) (ordered := false)
      if let some (qn, kn) := norms then
        g.rmsnorm b.eps n b.qDim (R.q, 0) qn (R.q, 0)
        g.rmsnorm b.eps n b.kvDim (keys, kvAt) kn (keys, kvAt) (ordered := false)
      look R keys values
      g.product o n (R.a, 0) (R.x, 0) (add := true)
    | .gated q k v o qn kn keys values =>
      let hd := b.headDim
      g.product q n (R.h, 0) (R.wide, 0)
      g.product k n (R.h, 0) (keys, kvAt) (ordered := false)
      g.product v n (R.h, 0) (values, kvAt) (ordered := false)
      g.rmsnorm b.eps (n * b.nHeads) hd (R.wide, 0) qn (R.q, 0) (apart := 2 * hd)
      g.rmsnorm b.eps (n * b.nKv) hd (keys, kvAt) kn (keys, kvAt) (ordered := false)
      look R keys values
      gate R.a R.wide (n * b.nHeads) hd (2 * hd) hd 0 true
      g.product o n (R.a, 0) (R.x, 0) (add := true)
    | .delta qkv z bb a o conv aLog dtBias norm window states =>
      let some y := c.hybrid | bad "a delta layer without its sizes"
      let H ← hybrid
      let first := if pos == 0 then 1 else 0
      g.product qkv n (R.h, 0) (R.wide, 0)
      g.product z n (R.h, 0) (R.z, 0) (ordered := false)
      g.product a n (R.h, 0) (R.ra, 0) (ordered := false)
      g.product bb n (R.h, 0) (R.rb, 0) (ordered := false)
      g.run H.convolve #[(R.wide, 0), (window, 0), (conv, 0), (R.u, 0)] [n.toUInt32, first] ((y.convDim + 31) / 32) 1 32
      g.run H.delta #[(R.u, 0), (R.ra, 0), (R.rb, 0), (aLog, 0), (dtBias, 0), (states, 0), (R.a, 0)] [n.toUInt32, first]
        ((y.dv + 31) / 32) y.vHeads 32
      g.rmsnorm b.eps (n * y.vHeads) y.dv (R.a, 0) norm (R.a, 0)
      gate R.a R.z n y.valueDim y.valueDim 0 1 true
      g.product o n (R.a, 0) (R.x, 0) (add := true)
    g.rmsnorm b.eps n d (R.x, 0) B.mlpNorm (R.h, 0)
    g.product B.router n (R.h, 0) (R.l, 0)
    if let some (sg, su, so, sw) := B.shared then
      g.product sg n (R.h, 0) (R.sg, 0) (ordered := false)
      g.product su n (R.h, 0) (R.su, 0) (ordered := false)
      g.product sw n (R.h, 0) (R.sw, 0) (ordered := false)
      gate R.su R.sg n c.sharedFfn c.sharedFfn 0 1 true
      gate R.sw R.sw n 1 1 0 2 false
      g.product so n (R.su, 0) (R.so, 0)
      gather R R.so (R.sw, 0) n 1
  -- The logits after row `r`, into `out`.
  let final := fun (R : Rows) (r : Nat) => do
    g.rmsnorm b.eps 1 d (R.x, 4 * r * d) norm (last, 0)
    g.product head 1 (last, 0) (out, 0)
  let asked : Device IO Gpu.Expert := {
    reset := do place.set {}; jobs.set #[]; ready.set false
    start := fun ids => do
      let p ← place.get
      let n := ids.size
      let pos := p.pos + p.n
      if pos + n > room then bad s!"the text has {pos + n} tokens, and there is room for {room}"
      if let some t := ids.find? (· ≥ b.vocab) then bad s!"there is no token {t}"
      ready.set false
      -- New buffers, not new contents: commands on their way may still read the old ones.
      if n > (← rows.get).n then rows.set (← g.rows c n)
      let (cs, sn) := ropeTablesFrom b.ropeTheta pos n rotary
      place.set { pos, n, tables := some (← g.vector cs, ← g.vector sn) }
      let R ← rows.get
      for (at', part) in chunks ids do
        g.dev.run embed.kernels.lookUp (embed.args.push (R.x, 4 * at' * d)) (words (d.toUInt32 :: part.map (·.toUInt32)))
          part.length.toUInt64 1 32
    attend := fun i => do
      let { n, .. } ← place.get
      let R ← rows.get
      ready.set false
      layer i R
      let next := blocks[i + 1]?
      if let some N := next then
        g.rmsnorm b.eps n d (R.x, 0) N.mlpNorm (R.h', 0)
        g.product N.router n (R.h', 0) (R.l', 0)
      g.run g.choose #[(R.l, 0), (table, 0), (R.ids, 0), (R.chosen, 0)] [flag, 0, 0] n 1 32
      if next.isSome then
        g.run g.choose #[(R.l', 0), (table, 0), (R.ids', 0), (R.chosen', 0)] [flag, 0, 0] n 1 32 (ordered := false)
      g.dev.wait
      return (← readChoice R.ids R.chosen k 0 n, ← if next.isSome then readChoice R.ids' R.chosen' k 0 n else pure #[])
    expert := fun e sel E => do
      let R ← rows.get
      let mut picks := #[]
      for r in Moe.routedTo sel e do
        let j := ((sel.getD r []).map (·.1)).idxOf e
        if r ≥ R.n || j ≥ k then bad "an expert for no row"
        picks := picks.push (r * k + j, r)
        R.weights.writeFloats (4 * (r * k + j)).toUInt64 (.mk #[Moe.gate sel r e])
      jobs.modify (·.push { expert := E, picks })
      if (← jobs.get).size ≥ together then
        g.start R (← jobs.modifyGet fun js => (js, #[]))
    close := do
      let R ← rows.get
      ready.set false
      g.start R (← jobs.modifyGet fun js => (js, #[]))
      gather R R.outer (R.weights, 0) (← place.get).n k
    logits := fun r => do
      let R ← rows.get
      if r ≥ (← place.get).n then bad s!"there is no row {r}"
      if !(← ready.get) || r != 0 then
        ready.set false
        final R r
        g.dev.wait
      out.readFloats 0 b.vocab.toUInt64
    sweep := fun _ _ _ => return ([], none) }
  return { asked with
    sweep := fun i n T => do
      let step := asked.steps c T n i
      if (← place.get).n != 1 || n == 0 || i + n > b.nLayers then return ← step
      let some s ← g.slots.get | step
      let experts := (List.range n).flatMap fun j => (List.range c.experts).map (T (i + j) ·)
      -- All experts have to be stored alike, and where a kernel can find them.
      let some E := experts.findSome? id | step
      if !experts.all (fun x => x.all fun x => x.place.isSome && x.gate.way == E.gate.way && x.down.way == E.down.way) then return ← step
      table.write (4 * i * c.experts).toUInt64 (words (experts.map fun x => ((x.bind (·.place)).map (·.toUInt32)).getD 0xffffffff))
        0 (4 * n * c.experts).toUInt64
      let mut pools := #[]
      for t in [0:8] do pools := pools.push ((← s.slots.whole t.toUInt64).getD g.halt, 0)
      let R ← rows.get
      let at' := fun (A : Mat) => [A.codes.toUInt32, A.scales.toUInt32, A.biases.toUInt32]
      let sizes := [s.per.toUInt32, ((s.size + 255) / 256 * 256).toUInt32]
      for j in [i:i + n] do
        let row := (j * c.experts).toUInt32
        layer j R
        g.run g.choose #[(R.l, 0), (table, 0), (ids, 4 * j * k), (chosen, 4 * j * k)] [flag, row, (j + 1).toUInt32] 1 1 32
        g.run E.gate.kernels.innerAt (pools ++ #[(table, 0), (ids, 4 * j * k), (R.h, 0), (R.inner, 0)])
          ([E.gate.cols.toUInt32, E.gate.rows.toUInt32, row] ++ sizes ++ at' E.gate ++ at' E.up) (fours E.gate.rows) k 32
        g.run E.down.kernels.outerAt (pools ++ #[(table, 0), (ids, 4 * j * k), (R.inner, 0), (R.outer, 0)])
          ([E.down.cols.toUInt32, E.down.rows.toUInt32, row] ++ sizes ++ at' E.down) (fours E.down.rows) k 32
        gather R R.outer (chosen, 4 * j * k) 1 k
      if i + n == b.nLayers then final R 0
      g.dev.wait
      let stopped := ((← g.halt.read 0 4).get! 0).toNat
      g.halt.write 0 (words [0]) 0 4
      ready.set (stopped == 0 && i + n == b.nLayers)
      let over := if stopped == 0 then n else stopped - 1 - i
      let sels ← (List.range over).mapM fun j => readChoice ids chosen k (i + j) 1
      return (sels, ← if stopped == 0 then pure none else some <$> readChoice ids chosen k (stopped - 1) 1) }

end LMProofExperts.Gpu
