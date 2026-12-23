import LMProof.Bert

/-!
# The Fourier neural operator (A11)

An FNO (Li et al., 2020) maps a function on a grid to another: a pointwise
lifting MLP to `width` channels, blocks of a **spectral convolution** (keep the
lowest Fourier modes, multiply each by its own `width × width` complex matrix,
transform back) plus a pointwise linear skip, GELU between blocks, and a
pointwise projection MLP. `forward` is neuraloperator 0.3.0's `FNO` in 2-D, as
The Well trained it (`polymathic-ai/FNO-turbulent_radiative_layer_2D`):

* the spectral convolution is `rfftn` with `norm="forward"` (so the
  coefficients are the function's, not scaled by the grid), the rows'
  frequencies `−m₁/2 … m₁/2 − 1` and the columns' `0 … m₂/2` kept, a dense
  complex contraction, and `irfftn`, plus a bias;
* the skip is a 1 × 1 convolution without bias; no GELU after the last block;
* the MLPs are two 1 × 1 convolutions with GELU (erf) between.

Here the transforms are written as sums over the grid for the kept modes
only (`dftRows`, `dftCols`), in the separable order: columns, then rows. Since
only modes are kept, the cost is the grid times the modes.

**Discretisation invariance, proved.** With `norm="forward"` the
coefficients of a band-limited function do not depend on the grid it is
sampled on: over any field with a primitive `N`-th root of unity `ω` (the
complex numbers, `ω = e^{2πi/N}`), the coefficients of the `N` samples of
`Σ_{k<K} c_k ω^{kn}` are the `c_k` for every `N ≥ K` (`coef_sample`, from the
roots-of-unity sums `geom_root`). So a spectral layer maps the samples of a
band-limited function on any fine enough grid to the samples of one
function, the one with coefficients `w_k c_k` (`spectral_sample`): it is an
operator on functions, not on grids. Core Lean (`grind` over
`Lean.Grind.Field`); the axioms are `propext`, `Classical.choice` and
`Quot.sound`. In Float, `lmproof-fno` checks the same on two grids.
-/

namespace LMProof.Fno

open LMProof.Model

/-! ## Discretisation invariance, proved -/

section Proved

variable {R : Type} [Lean.Grind.Field R]

attribute [local instance] Lean.Grind.Semiring.natCast

/-- `f 0 + … + f (n − 1)`. -/
def sumR (n : Nat) (f : Nat → R) : R :=
  match n with
  | 0 => 0
  | n + 1 => sumR n f + f n

theorem sumR_congr (n : Nat) (f g : Nat → R) (h : ∀ i, i < n → f i = g i) : sumR n f = sumR n g := by
  induction n with
  | zero => rfl
  | succ n ih =>
    simp only [sumR]
    rw [ih (fun i hi => h i (by omega)), h n (by omega)]

theorem sumR_add (n : Nat) (f g : Nat → R) : sumR n (fun i => f i + g i) = sumR n f + sumR n g := by
  induction n with
  | zero => simp only [sumR]; grind
  | succ n ih => simp only [sumR]; rw [ih]; grind

theorem sumR_mul (n : Nat) (a : R) (f : Nat → R) : sumR n (fun i => a * f i) = a * sumR n f := by
  induction n with
  | zero => simp only [sumR]; grind
  | succ n ih => simp only [sumR]; rw [ih]; grind

theorem sumR_comm (n m : Nat) (f : Nat → Nat → R) :
    sumR n (fun i => sumR m (fun j => f i j)) = sumR m (fun j => sumR n (fun i => f i j)) := by
  induction n with
  | zero =>
    simp only [sumR]
    induction m with
    | zero => rfl
    | succ m ih => simp only [sumR]; rw [← ih]; grind
  | succ n ih =>
    simp only [sumR]
    rw [ih, ← sumR_add]

/-- A sum with one nonzero term. -/
theorem sumR_single (n j : Nat) (f : Nat → R) (hj : j < n) (h : ∀ i, i < n → i ≠ j → f i = 0) :
    sumR n f = f j := by
  induction n with
  | zero => omega
  | succ n ih =>
    simp only [sumR]
    by_cases hjn : j = n
    · subst hjn
      have : sumR j f = 0 := by
        have hz := sumR_congr j f (fun _ => 0) (fun i hi => h i (by omega) (by omega))
        rw [hz]
        clear hz h hj ih
        induction j with
        | zero => rfl
        | succ j ih => simp only [sumR]; rw [ih]; grind
      rw [this]; grind
    · rw [ih (by omega) (fun i hi hij => h i (by omega) hij), h n (by omega) (fun e => hjn e.symm)]
      grind

theorem pow_mul' (q : R) (a b : Nat) : q ^ (a * b) = (q ^ a) ^ b := by
  induction b with
  | zero => grind
  | succ b ih => rw [Nat.mul_succ]; grind

theorem one_pow' (n : Nat) : (1 : R) ^ n = 1 := by
  induction n with
  | zero => grind
  | succ n ih => grind

/-- The geometric sum: `(q − 1)(1 + q + … + q^(N−1)) = q^N − 1`. -/
theorem geom (q : R) (N : Nat) : (q - 1) * sumR N (fun n => q ^ n) = q ^ N - 1 := by
  induction N with
  | zero => simp only [sumR]; grind
  | succ N ih => simp only [sumR]; grind

/-- The sum of the `N` powers of a root of unity other than 1 is 0. -/
theorem geom_root (q : R) (N : Nat) (h1 : q ≠ 1) (hN : q ^ N = 1) : sumR N (fun n => q ^ n) = 0 := by
  have h := geom q N
  have hq : q - 1 ≠ 0 := fun e => h1 (by grind)
  grind

/-- `ω` is a primitive `N`-th root of unity. -/
structure Primitive (ω : R) (N : Nat) : Prop where
  pow_N : ω ^ N = 1
  pow_ne : ∀ d, 0 < d → d < N → ω ^ d ≠ 1

/-- The samples at `n = 0 … N − 1` of the trigonometric polynomial
`x ↦ Σ_{k < K} c_k e^{2πi k x}` on the grid `x = n / N`, with `ω = e^{2πi/N}`. -/
def sample (ω : R) (K : Nat) (c : Nat → R) (n : Nat) : R := sumR K (fun k => c k * ω ^ (k * n))

/-- The `j`-th Fourier coefficient of `N` samples, normalised as
`norm="forward"`: `(1/N) Σ_n f(n) ω^{−jn}`, with `ω^{−j} = ω^{N−j}`. -/
def coef (ω : R) (N : Nat) (f : Nat → R) (j : Nat) : R :=
  (N : R)⁻¹ * sumR N (fun n => f n * ω ^ ((N - j) * n))

/-- The coefficients of a band-limited function's samples are its own, on any
grid fine enough (`K ≤ N`). -/
theorem coef_sample (ω : R) (N K : Nat) (c : Nat → R) (hp : Primitive ω N) (hN : (N : R) ≠ 0)
    (hK : K ≤ N) (j : Nat) (hj : j < K) : coef ω N (sample ω K c) j = c j := by
  unfold coef sample
  -- Σ_n (Σ_k c_k ω^{kn}) ω^{(N−j)n} = Σ_k c_k Σ_n (ω^{k+N−j})^n
  have step : ∀ n, sumR K (fun k => c k * ω ^ (k * n)) * ω ^ ((N - j) * n) =
      sumR K (fun k => c k * (ω ^ (k + (N - j))) ^ n) := by
    intro n
    rw [Lean.Grind.CommSemiring.mul_comm, ← sumR_mul]
    apply sumR_congr
    intro k _
    rw [← pow_mul', Nat.add_mul]
    grind
  rw [sumR_congr N _ _ (fun n _ => step n), sumR_comm]
  have inner : ∀ k, sumR N (fun n => c k * (ω ^ (k + (N - j))) ^ n) =
      c k * sumR N (fun n => (ω ^ (k + (N - j))) ^ n) := fun k => sumR_mul N (c k) _
  rw [sumR_congr K _ _ (fun k _ => inner k)]
  rw [sumR_single K j _ hj]
  · -- the term k = j: ω^N = 1, so the inner sum is N
    have hjN : j + (N - j) = N := by omega
    rw [hjN, hp.pow_N]
    have hN1 : sumR N (fun n => (1 : R) ^ n) = (N : R) := by
      clear hjN hN hK hj step inner hp
      induction N with
      | zero => simp only [sumR]; grind
      | succ N ih => simp only [sumR]; rw [ih, one_pow']; grind
    rw [hN1]
    grind
  · intro k hk hkj
    have hne : ω ^ (k + (N - j)) ≠ 1 := by
      by_cases hlt : k < j
      · exact hp.pow_ne _ (by omega) (by omega)
      · have : k + (N - j) = (k - j) + N := by omega
        rw [this]
        intro e
        apply hp.pow_ne (k - j) (by omega) (by omega)
        have : ω ^ (k - j + N) = ω ^ (k - j) * ω ^ N := by grind
        rw [this, hp.pow_N] at e
        grind
    have hroot : (ω ^ (k + (N - j))) ^ N = 1 := by
      rw [← pow_mul', Nat.mul_comm, pow_mul', hp.pow_N, one_pow']
    rw [geom_root _ N hne hroot]
    grind

/-- A spectral layer on `N` samples: take the first `K` coefficients, multiply
coefficient `j` by `w j`, and synthesise back on the same grid. -/
def spectral (ω : R) (N K : Nat) (w : Nat → R) (f : Nat → R) (n : Nat) : R :=
  sumR K (fun j => w j * coef ω N f j * ω ^ (j * n))

/-- **Discretisation invariance.** On any grid fine enough, the spectral layer
of a band-limited function's samples is the samples of one function, the one
with coefficients `w_k c_k`: the layer is an operator on functions, not on
grids. -/
theorem spectral_sample (ω : R) (N K : Nat) (w c : Nat → R) (hp : Primitive ω N) (hN : (N : R) ≠ 0)
    (hK : K ≤ N) (n : Nat) :
    spectral ω N K w (sample ω K c) n = sample ω K (fun k => w k * c k) n := by
  unfold spectral
  conv => rhs; unfold sample
  apply sumR_congr
  intro j hj
  rw [coef_sample ω N K c hp hN hK j hj]

end Proved

/-- info: 'LMProof.Fno.spectral_sample' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms spectral_sample

/-! ## On Float: neuraloperator's FNO -/

structure Config where
  inC : Nat
  outC : Nat
  width : Nat
  liftC : Nat
  projC : Nat
  layers : Nat
  /-- Modes kept along the rows (even): frequencies `−m₁/2 … m₁/2 − 1`. -/
  m1 : Nat
  /-- Modes along the columns, as neuraloperator counts them: `m₂/2 + 1` kept. -/
  m2 : Nat
  deriving Repr

def Config.cols (c : Config) : Nat := c.m2 / 2 + 1

/-- A complex array, real and imaginary parts. -/
structure CArr where
  re : FloatArray
  im : FloatArray

def twoPi : Float := 6.283185307179586

/-- `cos` and `sin` of `2π k n / N`, the angle reduced mod `N` first. -/
def twiddle (k n N : Nat) : Float × Float :=
  let a := twoPi * ((k * n) % N).toFloat / N.toFloat
  (Float.cos a, Float.sin a)

/-- The row frequency of kept index `r` (`0 … m₁ − 1`): `r − m₁/2`, as an
index mod `N`. -/
def rowFreq (m1 N r : Nat) : Nat := (N + r - m1 / 2) % N

/-- `Z[c, n, b] = Σ_m x[c, n, m] e^{−2πi b m / M}` for `b < kc`: `x` is `C × N × M`. -/
def dftCols (C N M kc : Nat) (x : FloatArray) : CArr := Id.run do
  let mut re := FloatArray.emptyWithCapacity (C * N * kc)
  let mut im := FloatArray.emptyWithCapacity (C * N * kc)
  for c in [0:C] do
    for n in [0:N] do
      for b in [0:kc] do
        let mut sr := 0.0
        let mut si := 0.0
        for m in [0:M] do
          let (co, s) := twiddle b m M
          let v := x[(c * N + n) * M + m]!
          sr := sr + v * co
          si := si - v * s
        re := re.push sr
        im := im.push si
  return ⟨re, im⟩

/-- `X[c, r, b] = Σ_n Z[c, n, b] e^{−2πi f(r) n / N} · scale`, `f` = `rowFreq`. -/
def dftRows (C N kc m1 : Nat) (scale : Float) (z : CArr) : CArr := Id.run do
  let mut re := FloatArray.emptyWithCapacity (C * m1 * kc)
  let mut im := FloatArray.emptyWithCapacity (C * m1 * kc)
  for c in [0:C] do
    for r in [0:m1] do
      let f := rowFreq m1 N r
      for b in [0:kc] do
        let mut sr := 0.0
        let mut si := 0.0
        for n in [0:N] do
          let (co, s) := twiddle f n N
          let i := (c * N + n) * kc + b
          let zr := z.re[i]!
          let zi := z.im[i]!
          -- (zr + i zi)(co − i s)
          sr := sr + (zr * co + zi * s)
          si := si + (zi * co - zr * s)
        re := re.push (sr * scale)
        im := im.push (si * scale)
  return ⟨re, im⟩

/-- `Y[o, r, b] = Σ_i X[i, r, b] W[i, o, r, b]`, `W` stored `in × out × m₁ × kc × 2`. -/
def contract (Ci Co m1 kc : Nat) (x : CArr) (w : FloatArray) : CArr := Id.run do
  let mut re := FloatArray.emptyWithCapacity (Co * m1 * kc)
  let mut im := FloatArray.emptyWithCapacity (Co * m1 * kc)
  for o in [0:Co] do
    for r in [0:m1] do
      for b in [0:kc] do
        let mut sr := 0.0
        let mut si := 0.0
        for i in [0:Ci] do
          let xi := (i * m1 + r) * kc + b
          let wi := (((i * Co + o) * m1 + r) * kc + b) * 2
          let ar := x.re[xi]!
          let ai := x.im[xi]!
          let br := w[wi]!
          let bi := w[wi + 1]!
          sr := sr + (ar * br - ai * bi)
          si := si + (ar * bi + ai * br)
        re := re.push sr
        im := im.push si
  return ⟨re, im⟩

/-- The inverse: `U[c, n, b] = Σ_r Y[c, r, b] e^{2πi f(r) n / N}`, then
`out[c, n, m] = Re U[c, n, 0] + 2 Σ_{b ≥ 1} Re(U[c, n, b] e^{2πi b m / M})`
(`irfftn`, `norm="forward"`: no scaling; `kc ≤ M/2`). -/
def inverse (C N M m1 kc : Nat) (y : CArr) : FloatArray := Id.run do
  let mut out := FloatArray.emptyWithCapacity (C * N * M)
  for c in [0:C] do
    for n in [0:N] do
      let mut ur : Array Float := #[]
      let mut ui : Array Float := #[]
      for b in [0:kc] do
        let mut sr := 0.0
        let mut si := 0.0
        for r in [0:m1] do
          let (co, s) := twiddle (rowFreq m1 N r) n N
          let i := (c * m1 + r) * kc + b
          let yr := y.re[i]!
          let yi := y.im[i]!
          sr := sr + (yr * co - yi * s)
          si := si + (yr * s + yi * co)
        ur := ur.push sr
        ui := ui.push si
      for m in [0:M] do
        let mut acc := ur[0]!
        for b in [1:kc] do
          let (co, s) := twiddle b m M
          acc := acc + 2 * (ur[b]! * co - ui[b]! * s)
        out := out.push acc
  return out

/-- neuraloperator's `SpectralConv` on `Ci × N × M` input, without the bias. -/
def spectralConv (Ci Co N M m1 kc : Nat) (w x : FloatArray) : FloatArray :=
  let X := dftRows Ci N kc m1 (1 / (N * M).toFloat) (dftCols Ci N M kc x)
  inverse Co N M m1 kc (contract Ci Co m1 kc X w)

/-- A 1 × 1 convolution: `y[o, p] = Σ_i W[o, i] x[i, p] (+ b[o])` on `P` points. -/
def pointwise (Ci Co P : Nat) (w : FloatArray) (b : Option FloatArray) (x : FloatArray) : FloatArray := Id.run do
  let mut out := FloatArray.emptyWithCapacity (Co * P)
  for o in [0:Co] do
    for p in [0:P] do
      let mut s := 0.0
      for i in [0:Ci] do s := s + w[o * Ci + i]! * x[i * P + p]!
      out := out.push (match b with | some b => s + b[o]! | none => s)
  return out

/-- The FNO on a `inC × N × M` grid: `outC × N × M`. -/
def forward (c : Config) (w : String → FloatArray) (N M : Nat) (x : FloatArray) : FloatArray := Id.run do
  let P := N * M
  let kc := c.cols
  let mlp (nm : String) (i h o : Nat) (x : FloatArray) : FloatArray :=
    let h1 := Model.mapArr Bert.gelu (pointwise i h P (w s!"{nm}.fcs.0.weight") (some (w s!"{nm}.fcs.0.bias")) x)
    pointwise h o P (w s!"{nm}.fcs.1.weight") (some (w s!"{nm}.fcs.1.bias")) h1
  let mut h := mlp "lifting" c.inC c.liftC c.width x
  let bias := w "fno_blocks.convs.bias"
  let W := c.width
  for l in [0:c.layers] do
    let sk := pointwise W W P (w s!"fno_blocks.fno_skips.{l}.weight") none h
    let sp := spectralConv W W N M c.m1 kc (w s!"fno_blocks.convs.weight.{l}.tensor") h
    let y : FloatArray := ⟨(Array.range (W * P)).map fun i => (sp[i]! + bias[l * W + i / P]!) + sk[i]!⟩
    h := if l + 1 < c.layers then Model.mapArr Bert.gelu y else y
  return mlp "projection" W c.projC c.outC h

/-- Every weight the model reads, with its shape. -/
def Config.specs (c : Config) : Array (String × List Nat) := Id.run do
  let W := c.width
  let mut out := #[("lifting.fcs.0.weight", [c.liftC, c.inC, 1, 1]), ("lifting.fcs.0.bias", [c.liftC]),
    ("lifting.fcs.1.weight", [W, c.liftC, 1, 1]), ("lifting.fcs.1.bias", [W]),
    ("projection.fcs.0.weight", [c.projC, W, 1, 1]), ("projection.fcs.0.bias", [c.projC]),
    ("projection.fcs.1.weight", [c.outC, c.projC, 1, 1]), ("projection.fcs.1.bias", [c.outC]),
    ("fno_blocks.convs.bias", [c.layers, W, 1, 1])]
  for l in [0:c.layers] do
    out := out.push (s!"fno_blocks.convs.weight.{l}.tensor", [W, W, c.m1, c.cols, 2])
    out := out.push (s!"fno_blocks.fno_skips.{l}.weight", [W, W, 1, 1])
  return out

/-- The Well's FNO `config.json`: neuraloperator's defaults otherwise (4 blocks,
lifting and projection 256 wide). -/
def ofWell (j : Lean.Json) : Except String Config := do
  let nat (k : String) : Except String Nat := (j.getObjVal? k >>= Lean.Json.getNat?).mapError (s!"{k}: " ++ ·)
  if (← nat "n_spatial_dims") != 2 then throw "only 2-D FNOs are supported"
  return { inC := ← nat "dim_in", outC := ← nat "dim_out", width := ← nat "hidden_channels",
           liftC := 256, projC := 256, layers := 4, m1 := ← nat "modes1", m2 := ← nat "modes2" }

end LMProof.Fno
