import LMProofExperts.Device
import LMProofExperts.Files
import Ele.Metal

/-!
# The model on the Mac's GPU

`Gpu.new` puts what stays in memory into buffers of the GPU and gives a `Device`: the same six steps as
`cpu`, in 32-bit floats, with 4-bit (or 8-bit) weights used as the file has them. `Gpu.expert` puts an expert
into a buffer, so a pool of these is memory of the GPU, which on a Mac is the same memory.

The CPU and the GPU meet once in a layer: `attend` waits for the router's logits. The experts that
the loop then hands over, and the next layer's attention, are sent together.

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

/* RMSNorm of a row of p[0] numbers, one SIMD group for each. p[1] is epsilon. */
kernel void norm(device const float *x [[buffer(0)]], device const float *w [[buffer(1)]], device float *y [[buffer(2)]],
                 constant uint *p [[buffer(3)]], uint row [[threadgroup_position_in_grid]],
                 uint lane [[thread_index_in_simdgroup]]) {
  const uint d = p[0];
  x += row * d; y += row * d;
  float s = 0;
  for (uint j = lane; j < d; j += 32) s += x[j] * x[j];
  const float inv = 1 / precise::sqrt(simd_sum(s) / float(d) + as_type<float>(p[1]));
  for (uint j = lane; j < d; j += 32) y[j] = x[j] * inv * w[j];
}

/* RoPE in place: a row has p[0] heads of 2 * p[1] numbers. The tables have a row for each row. */
kernel void rope(device float *x [[buffer(0)]], device const float *c [[buffer(1)]], device const float *s [[buffer(2)]],
                 constant uint *p [[buffer(3)]], uint row [[threadgroup_position_in_grid]],
                 uint lane [[thread_index_in_simdgroup]]) {
  const uint heads = p[0], half_ = p[1];
  x += row * heads * 2 * half_; c += row * half_; s += row * half_;
  for (uint k = lane; k < heads * half_; k += 32) {
    const uint i = k % half_, j = k / half_ * 2 * half_ + i;
    const float a = x[j], b = x[j + half_];
    x[j] = a * c[i] - b * s[i];
    x[j + half_] = b * c[i] + a * s[i];
  }
}

/* One head of one row against all keys up to its own position. SIMD group g of the TEAM ones takes every TEAM-th key.
   The softmax is taken as the scores come: sums so far are scaled down when a larger one does. */
#define TEAM 8
kernel void attend(device const float *q [[buffer(0)]], device const float *K [[buffer(1)]], device const float *V [[buffer(2)]],
                   device float *out [[buffer(3)]], constant uint *p [[buffer(4)]],
                   uint2 at [[threadgroup_position_in_grid]], uint lane [[thread_index_in_simdgroup]],
                   uint g [[simdgroup_index_in_threadgroup]]) {
  threadgroup float sums[TEAM][HD], tops[TEAM], totals[TEAM];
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

/* Row r gets the sum over j < p[1] of w[r][j] times row r * p[1] + j of y. Rows have p[0] numbers. */
kernel void gather(device const float *y [[buffer(0)]], device const float *w [[buffer(1)]], device float *x [[buffer(2)]],
                   constant uint *p [[buffer(3)]], uint row [[threadgroup_position_in_grid]],
                   uint lane [[thread_index_in_simdgroup]]) {
  const uint d = p[0], k = p[1];
  x += row * d; w += row * k; y += row * k * d;
  for (uint i = lane; i < d; i += 32) {
    float s = 0;
    for (uint j = 0; j < k; j++) s += w[j] * y[j * d + i];
    x[i] += s;
  }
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
                    constant uint *p [[buffer(5)]], uint2 at [[threadgroup_position_in_grid]],
                    uint lane [[thread_index_in_simdgroup]]) {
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

/-- How weights are stored: bits, the groups' size, and what a scale is. -/
abbrev Way := Nat × Nat × Kind

/-- The GPU, and the kernels made so far. -/
structure Gpu where
  dev : Ele.Metal.Device
  norm : Kernel
  rope : Kernel
  attend : Kernel
  gather : Kernel
  ways : IO.Ref (List (Way × PackedKernels))
  /-- Places for experts, by their size. -/
  slots : IO.Ref (List (Nat × Ele.Metal.Slots))

private def bad {α : Type} (msg : String) : IO α := throw (.userError msg)

/-- Kernels run in groups of 32 threads, which have to be one SIMD group. -/
private def compile (dev : Ele.Metal.Device) (source : String) (names : Array String) : IO (Array Kernel) := do
  let ks ← dev.compile source names
  for k in ks do
    if k.width != 32 then bad s!"this GPU runs {k.width} threads in step, and the kernels need 32"
  return ks

def Gpu.open (b : Model.Config) : IO Gpu := do
  let dev ← Ele.Metal.open'
  let sizes := s!"#define HEADS {b.nHeads}\n#define KV {b.nKv}\n#define HD {b.headDim}\n"
  match ← compile dev (sizes ++ plainSource) #["norm", "rope", "attend", "gather"] with
  | #[norm, rope, attend, gather] => return { dev, norm, rope, attend, gather, ways := ← IO.mkRef [], slots := ← IO.mkRef [] }
  | _ => bad "missing kernels"

/-- The kernels for a way to store weights, compiled when it is first met. -/
def Gpu.kernels (g : Gpu) (way : Way) : IO PackedKernels := do
  if let some ks := (← g.ways.get).lookup way then return ks
  let (bits, size, scale) := way
  match ← compile g.dev (packedSource bits size scale) #["product", "inner", "outer", "look_up"] with
  | #[product, inner, outer, lookUp] =>
    let ks : PackedKernels := { product, inner, outer, lookUp }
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

/-- A place for an expert of this many bytes. -/
def Gpu.place (g : Gpu) (size : Nat) : IO Buffer := do
  if let some s := (← g.slots.get).lookup size then return ← s.take
  let s ← g.dev.slots size.toUInt64 16
  g.slots.modify ((size, s) :: ·)
  s.take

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

def Gpu.expert (g : Gpu) (c : Config) (E : LMProofExperts.Expert) : IO Gpu.Expert := do
  let d := c.base.dModel
  let f := c.base.ffn
  match ← g.upload [(f, d, E.gate), (f, d, E.up), (d, f, E.down)] g.place with
  | [gate, up, down] =>
    if gate.way != up.way then bad "an expert's gate and up matrices are stored in different ways"
    return { gate, up, down }
  | _ => bad "missing matrices"

/-- `n` floats of 32 bits. -/
def Gpu.floats (g : Gpu) (n : Nat) : IO Buffer := g.dev.alloc (4 * n).toUInt64

def Gpu.vector (g : Gpu) (x : FloatArray) : IO Buffer := do
  let b ← g.floats x.size
  b.writeFloats 0 x
  return b

/-- Groups of four rows. -/
private def fours (n : Nat) : UInt64 := ((n + 3) / 4).toUInt64

/-- `y = A x`, or `y += A x`, for `n` rows. `x` and `y` are where they start. -/
def Gpu.product (g : Gpu) (A : Mat) (n : Nat) (x y : Buffer × Nat) (add := false) (ordered := true) : IO Unit :=
  g.dev.run A.kernels.product (A.args ++ #[x, y]) (words [A.cols.toUInt32, A.rows.toUInt32, if add then 1 else 0])
    (fours A.rows) n.toUInt64 32 ordered

def Gpu.rmsnorm (g : Gpu) (eps : Float) (n d : Nat) (x : Buffer × Nat) (w : Buffer) (y : Buffer × Nat)
    (ordered := true) : IO Unit :=
  g.dev.run g.norm #[x, (w, 0), y] (words [d.toUInt32, eps.toFloat32.toBits]) n.toUInt64 1 32 ordered

/-- How many rows' numbers fit in a kernel's constants. -/
def most : Nat := 500

/-- `xs` in pieces of at most `most`, each with where it starts. -/
def chunks {α : Type} (xs : Array α) : List (Nat × List α) :=
  (List.range ((xs.size + most - 1) / most)).map fun j => (j * most, (xs.extract (j * most) ((j + 1) * most)).toList)

/-! ## A layer -/

structure Block where
  attnNorm : Buffer
  q : Mat
  k : Mat
  v : Mat
  o : Mat
  /-- With `qkNorm`. -/
  qkNorm : Option (Buffer × Buffer)
  mlpNorm : Buffer
  router : Mat
  keys : Buffer
  values : Buffer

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
  /-- The router's logits, and the next one's. -/
  l : Buffer
  l' : Buffer

def Gpu.rows (g : Gpu) (c : Config) (n : Nat) : IO Rows := do
  let b := c.base
  return { n, x := ← g.floats (n * b.dModel), h := ← g.floats (n * b.dModel), q := ← g.floats (n * b.qDim)
           a := ← g.floats (n * b.qDim), inner := ← g.floats (n * c.topK * b.ffn)
           outer := ← g.floats (n * c.topK * b.dModel), weights := ← g.floats (n * c.topK)
           h' := ← g.floats (n * b.dModel)
           l := ← g.floats (n * c.experts), l' := ← g.floats (n * c.experts) }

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
      (fours E.gate.rows) part.length.toUInt64 32 (ordered := i == 0)
  for ((E, part), i) in calls.zipIdx do
    g.dev.run E.down.kernels.outer (E.down.args ++ #[(R.inner, 0), (R.outer, 0)])
      (words (E.down.cols.toUInt32 :: E.down.rows.toUInt32 :: part.flatMap fun (to, r) => [to.toUInt32, r.toUInt32]))
      (fours E.down.rows) part.length.toUInt64 32 (ordered := i == 0)

/-- How many experts are started together. -/
def together : Nat := 8

/-- Where a text is. -/
structure Place where
  /-- The position of the first of the present rows, and how many there are. -/
  pos : Nat := 0
  n : Nat := 0
  tables : Option (Buffer × Buffer) := none

/-- Put everything but the experts on the GPU: a device for texts of up to `room` tokens. -/
def Gpu.device (g : Gpu) (c : Config) (w : Weights) (room : Nat) : IO (Device IO Gpu.Expert) := do
  let b := c.base
  let d := b.dModel
  if c.topK > c.experts then bad s!"each token goes to {c.topK} of {c.experts} experts"
  let one := fun rows cols P => do
    match ← g.upload [(rows, cols, P)] with
    | [A] => return A
    | _ => bad "missing matrix"
  let mut made : Array Block := #[]
  for B in w.blocks do
    made := made.push {
      attnNorm := ← g.vector B.attnNorm
      q := ← one b.qDim d B.q, k := ← one b.kvDim d B.k, v := ← one b.kvDim d B.v, o := ← one d b.qDim B.o
      qkNorm := ← if c.qkNorm then (do pure (some (← g.vector B.qNorm, ← g.vector B.kNorm))) else pure none
      mlpNorm := ← g.vector B.mlpNorm, router := ← one c.experts d B.router
      keys := ← g.floats (room * b.kvDim), values := ← g.floats (room * b.kvDim) }
  let embed ← one b.vocab d w.embed
  let head ← one b.vocab d w.head
  let norm ← g.vector w.norm
  let last ← g.floats d
  let out ← g.floats b.vocab
  let place ← IO.mkRef ({} : Place)
  let rows ← IO.mkRef (← g.rows c 1)
  let jobs ← IO.mkRef (#[] : Array Job)
  let dev := g.dev
  let blocks := made
  let block := fun (i : Nat) => match blocks[i]? with
    | some B => (pure B : IO Block)
    | none => bad s!"there is no layer {i}"
  return {
    reset := do place.set {}; jobs.set #[]
    start := fun ids => do
      let p ← place.get
      let n := ids.size
      let pos := p.pos + p.n
      if pos + n > room then bad s!"the text has {pos + n} tokens, and there is room for {room}"
      if let some t := ids.find? (· ≥ b.vocab) then bad s!"there is no token {t}"
      -- New buffers, not new contents: commands on their way may still read the old ones.
      if n > (← rows.get).n then rows.set (← g.rows c n)
      let (cs, sn) := ropeTablesFrom b.ropeTheta pos n b.headDim
      place.set { pos, n, tables := some (← g.vector cs, ← g.vector sn) }
      let R ← rows.get
      for (at', part) in chunks ids do
        dev.run embed.kernels.lookUp (embed.args.push (R.x, 4 * at' * d)) (words (d.toUInt32 :: part.map (·.toUInt32)))
          part.length.toUInt64 1 32
    attend := fun i => do
      let { pos, n, tables := some (cs, sn) } ← place.get | bad "no tokens were given"
      let R ← rows.get
      let B ← block i
      let kvAt := 4 * pos * b.kvDim
      g.rmsnorm b.eps n d (R.x, 0) B.attnNorm (R.h, 0)
      g.product B.q n (R.h, 0) (R.q, 0)
      g.product B.k n (R.h, 0) (B.keys, kvAt) (ordered := false)
      g.product B.v n (R.h, 0) (B.values, kvAt) (ordered := false)
      if let some (qn, kn) := B.qkNorm then
        g.rmsnorm b.eps n b.qDim (R.q, 0) qn (R.q, 0)
        g.rmsnorm b.eps n b.kvDim (B.keys, kvAt) kn (B.keys, kvAt) (ordered := false)
      let turn := fun (x : Buffer × Nat) (heads : Nat) (ordered : Bool) =>
        dev.run g.rope #[x, (cs, 0), (sn, 0)] (words [heads.toUInt32, (b.headDim / 2).toUInt32]) n.toUInt64 1 32 ordered
      turn (R.q, 0) b.nHeads true
      turn (B.keys, kvAt) b.nKv false
      dev.run g.attend #[(R.q, 0), (B.keys, 0), (B.values, 0), (R.a, 0)] (words [pos.toUInt32]) b.nHeads.toUInt64 n.toUInt64 256
      g.product B.o n (R.a, 0) (R.x, 0) (add := true)
      let next := blocks[i + 1]?
      g.rmsnorm b.eps n d (R.x, 0) B.mlpNorm (R.h, 0)
      if let some N := next then g.rmsnorm b.eps n d (R.x, 0) N.mlpNorm (R.h', 0) (ordered := false)
      g.product B.router n (R.h, 0) (R.l, 0)
      if let some N := next then g.product N.router n (R.h', 0) (R.l', 0) (ordered := false)
      dev.wait
      let read := fun (l : Buffer) => l.readFloats 0 (n * c.experts).toUInt64
      return (← read R.l, ← if next.isSome then read R.l' else pure .empty)
    expert := fun e sel E => do
      let R ← rows.get
      let mut picks := #[]
      for r in Moe.routedTo sel e do
        let j := ((sel.getD r []).map (·.1)).idxOf e
        if r ≥ R.n || j ≥ c.topK then bad "an expert for no row"
        picks := picks.push (r * c.topK + j, r)
        R.weights.writeFloats (4 * (r * c.topK + j)).toUInt64 (.mk #[Moe.gate sel r e])
      jobs.modify (·.push { expert := E, picks })
      if (← jobs.get).size ≥ together then
        g.start R (← jobs.modifyGet fun js => (js, #[]))
    close := do
      let R ← rows.get
      g.start R (← jobs.modifyGet fun js => (js, #[]))
      dev.run g.gather #[(R.outer, 0), (R.weights, 0), (R.x, 0)] (words [d.toUInt32, c.topK.toUInt32]) (← place.get).n.toUInt64 1 32
    logits := fun r => do
      let R ← rows.get
      if r ≥ (← place.get).n then bad s!"there is no row {r}"
      g.rmsnorm b.eps 1 d (R.x, 4 * r * d) norm (last, 0)
      g.product head 1 (last, 0) (out, 0)
      dev.wait
      out.readFloats 0 b.vocab.toUInt64 }

end LMProofExperts.Gpu
