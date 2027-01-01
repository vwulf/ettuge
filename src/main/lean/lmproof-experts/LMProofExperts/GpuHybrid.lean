import LMProof.Qwen35

/-!
# Kernels for Qwen's two kinds of attention

`LMProofExperts.Hybrid` in Metal's language, in 32-bit floats. What they have to compute is the definitions there, but for rounding;
that is tested against the CPU (`lmproof-experts-check --gpu`), not proved.

The delta rule goes through a text one token after another, but each column of a head's state has nothing to do with the
others. So a SIMD group takes 32 columns of one head, and all groups run at the same time.

What a layer remembers is changed in place. So a step must run once: when a sweep stops, the raised flag keeps all
later layers from touching theirs.
-/

namespace LMProofExperts.Gpu

open LMProof

def hybridSource (c : Qwen35.Config) : String := s!"
#define KEYS {c.keyDim}
#define VALUES {c.valueDim}
#define CONV {c.convDim}
#define KERNEL {c.convK}
#define HEADS {c.vHeads}
#define REP {c.vHeads / c.kHeads}
#define DK {c.dk}
#define DV {c.dv}
" ++ "
#include <metal_stdlib>
using namespace metal;

inline float sigmoid(float x) { return 1 / (1 + precise::exp(-x)); }

/* Each row of p[0] numbers of x times a function of the same place in a row of z, which has rows p[1] apart, the first at p[2].
   p[3] = 0: the sigmoid; 1: silu; 2: the sigmoid takes the number's place. */
kernel void gate(device float *x [[buffer(0)]], device const float *z [[buffer(1)]], device const uint *halt [[buffer(2)]],
                 constant uint *p [[buffer(3)]], uint row [[threadgroup_position_in_grid]], uint lane [[thread_index_in_simdgroup]]) {
  if (*halt) return;
  x += row * p[0]; z += row * p[1] + p[2];
  for (uint j = lane; j < p[0]; j += 32) {
    const float s = sigmoid(z[j]);
    x[j] = p[3] == 2 ? s : x[j] * (p[3] == 1 ? z[j] * s : s);
  }
}

/* The convolution and silu, a column for each lane, on p[0] rows that follow those in `past`, which then has the last ones.
   If p[1], the text begins here, and zeros come before it. */
kernel void convolve(device const float *x [[buffer(0)]], device float *past [[buffer(1)]], device const float *w [[buffer(2)]],
                     device float *y [[buffer(3)]], device const uint *halt [[buffer(4)]], constant uint *p [[buffer(5)]],
                     uint at [[threadgroup_position_in_grid]], uint lane [[thread_index_in_simdgroup]]) {
  const uint ch = at * 32 + lane, n = p[0];
  if (*halt || ch >= CONV) return;
  float rows[KERNEL];  /* the last KERNEL inputs */
  for (uint k = 0; k + 1 < KERNEL; k++) rows[k + 1] = p[1] ? 0 : past[k * CONV + ch];
  for (uint t = 0; t < n; t++) {
    for (uint k = 0; k + 1 < KERNEL; k++) rows[k] = rows[k + 1];
    rows[KERNEL - 1] = x[t * CONV + ch];
    float s = 0;
    for (uint k = 0; k < KERNEL; k++) s += w[ch * KERNEL + k] * rows[k];
    y[t * CONV + ch] = s * sigmoid(s);
  }
  for (uint k = 0; k + 1 < KERNEL; k++) past[k * CONV + ch] = rows[k + 1];
}

/* The gated delta rule on p[0] rows. u has each row's queries, keys and values, S a DK x DV state for each head. Group at.x takes
   32 columns of head at.y. If p[1], the states are zeros. */
kernel void delta(device const float *u [[buffer(0)]], device const float *a [[buffer(1)]], device const float *b [[buffer(2)]],
                  device const float *rates [[buffer(3)]], device const float *bias [[buffer(4)]], device float *S [[buffer(5)]],
                  device float *y [[buffer(6)]], device const uint *halt [[buffer(7)]], constant uint *p [[buffer(8)]],
                  uint2 at [[threadgroup_position_in_grid]], uint lane [[thread_index_in_simdgroup]]) {
  if (*halt) return;
  const uint h = at.y, j = at.x * 32 + lane, n = p[0];
  const bool mine = j < DV;
  S += h * DK * DV + (mine ? j : 0);
  const float rate = precise::exp(rates[h]);
  for (uint t = 0; t < n; t++) {
    device const float *q = u + t * CONV + h / REP * DK, *k = q + KEYS, *v = u + t * CONV + 2 * KEYS + h * DV;
    float qq = 0, kk = 0;
    for (uint i = lane; i < DK; i += 32) { qq += q[i] * q[i]; kk += k[i] * k[i]; }
    qq = 1 / precise::sqrt(simd_sum(qq) + 1e-6f) / precise::sqrt(float(DK));
    kk = 1 / precise::sqrt(simd_sum(kk) + 1e-6f);
    const float keep = precise::exp(-rate * precise::log(1 + precise::exp(a[t * HEADS + h] + bias[h])));
    if (!mine) continue;
    const bool zero = p[1] && t == 0;
    float s = 0;
    if (!zero) for (uint i = 0; i < DK; i++) s += S[i * DV] * k[i];
    const float move = (v[j] - s * keep * kk) * sigmoid(b[t * HEADS + h]) * kk;
    float o = 0;
    for (uint i = 0; i < DK; i++) {
      const float next = (zero ? 0 : S[i * DV] * keep) + k[i] * move;
      S[i * DV] = next;
      o += next * q[i];
    }
    y[t * VALUES + h * DV + j] = o * qq;
  }
}
"

end LMProofExperts.Gpu
