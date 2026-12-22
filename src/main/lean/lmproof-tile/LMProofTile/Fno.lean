import TileProof.Examples
import TileProof.Decoder
import LMProofTile.Ops
import LMProofTile.Bert
import LMProofTile.Mla
import LMProof.FnoLower
import LMProof.BackendCheck

/-!
# The Fourier neural operator (A11) as tileproof kernel launches

`fnoOps : Lower.FnoOps (Except String) FloatArray`: the spectral convolution
as matrix products with the DFT's matrices for the kept modes
(`Lower.dftTables`), in real arithmetic, with kernels the farm already has:

| Step | Kernel |
| --- | --- |
| the columns' transform, the rows', both inverses | `Examples.matmul` |
| the complex contraction, one product per kept mode | `Examples.matmul` |
| sums, differences, the `1/(N·M)` scale | `Decoder.addMat`, `Decoder.scaleMat` |

Reordering the axes between the products, and gathering each mode's weights,
are data movement on the host.
-/

namespace LMProof.Tile

open TileProof LMProof.Model LMProof.Lower

/-- `a` (`r × k`) times `b` (`k × c`). -/
def mm (r k c : Nat) (a b : FloatArray) : Except String FloatArray := do
  launch (Examples.matmul 16 16 16) [("a", ← matOf r k a), ("b", ← matOf k c b), ("out", Mat.zeros r c)] "out"

def addM (r c : Nat) (a b : FloatArray) : Except String FloatArray := do
  launch (Decoder.addMat 16 16) [("a", ← matOf r c a), ("b", ← matOf r c b), ("out", Mat.zeros r c)] "out"

def scaleM (r c : Nat) (k : Float) (a : FloatArray) : Except String FloatArray := do
  launch (Decoder.scaleMat 16 16) [("x", ← matOf r c a), ("out", Mat.zeros r c)] "out" [("k", k)]

def subM (r c : Nat) (a b : FloatArray) : Except String FloatArray := do
  addM r c a (← scaleM r c (-1) b)

/-- `[a][b][c] ↦ [b][a][c]` (data movement). -/
def swap01 (A B C : Nat) (x : FloatArray) : FloatArray := Id.run do
  let mut out := FloatArray.emptyWithCapacity (A * B * C)
  for b in [0:B] do
    for a in [0:A] do
      for c in [0:C] do out := out.push x[(a * B + b) * C + c]!
  return out

/-- The spectral convolution as launches (`Lower.FnoOps.spectral`). -/
def spectralConv (Ci Co N M m1 kc : Nat) (w x : FloatArray) : Except String FloatArray := do
  let t := dftTables N M m1 kc
  let cosCt := transposeArr M kc t.cosC
  let sinCt := transposeArr M kc t.sinC
  let cosRt := transposeArr N m1 t.cosR
  let sinRt := transposeArr N m1 t.sinR
  -- the columns: [kc][N][Ci]
  let xm := swap01 N M Ci x
  let zr ← mm kc M (N * Ci) cosCt xm
  let zi ← scaleM kc (N * Ci) (-1) (← mm kc M (N * Ci) sinCt xm)
  -- the rows: [m1][kc][Ci]
  let zr := swap01 kc N Ci zr
  let zi := swap01 kc N Ci zi
  let s := 1 / (N * M).toFloat
  let wd := kc * Ci
  let xr ← scaleM m1 wd s (← addM m1 wd (← mm m1 N wd cosRt zr) (← mm m1 N wd sinRt zi))
  let xi ← scaleM m1 wd s (← subM m1 wd (← mm m1 N wd cosRt zi) (← mm m1 N wd sinRt zr))
  -- the contraction, one mode at a time: [m1][kc][Co]
  let mut yr := FloatArray.emptyWithCapacity (m1 * kc * Co)
  let mut yi := FloatArray.emptyWithCapacity (m1 * kc * Co)
  for r in [0:m1] do
    for b in [0:kc] do
      let row (v : FloatArray) : FloatArray := ⟨v.data.extract ((r * kc + b) * Ci) ((r * kc + b + 1) * Ci)⟩
      let part (p : Nat) : FloatArray := ⟨(Array.range (Ci * Co)).map fun j =>
        w[((((j / Co) * Co + j % Co) * m1 + r) * kc + b) * 2 + p]!⟩
      let ar := row xr
      let ai := row xi
      let wr := part 0
      let wi := part 1
      let pr ← subM 1 Co (← mm 1 Ci Co ar wr) (← mm 1 Ci Co ai wi)
      let pi ← addM 1 Co (← mm 1 Ci Co ar wi) (← mm 1 Ci Co ai wr)
      yr := ⟨yr.data ++ pr.data⟩
      yi := ⟨yi.data ++ pi.data⟩
  -- the inverse rows: [N][kc][Co], then the columns: [M][N][Co]
  let wo := kc * Co
  let ur ← subM N wo (← mm N m1 wo t.cosR yr) (← mm N m1 wo t.sinR yi)
  let ui ← addM N wo (← mm N m1 wo t.cosR yi) (← mm N m1 wo t.sinR yr)
  let ur := swap01 N kc Co ur
  let ui := swap01 N kc Co ui
  let ic := transposeArr kc M t.invC
  let is := transposeArr kc M t.invS
  let o ← subM M (N * Co) (← mm M kc (N * Co) ic ur) (← mm M kc (N * Co) is ui)
  return swap01 M N Co o

instance fnoOps : Lower.FnoOps (Except String) FloatArray where
  spectral Ci Co N M m1 kc w x := spectralConv Ci Co N M m1 kc w x

/-- `Lower.forwardFno` as launches. -/
def fnoFwd : BackendCheck.FnoFwd := fun c pw N M x => do
  let get := fun nm => ((pw.find? (·.1 == nm)).map (·.2.2)).getD .empty
  IO.ofExcept (forwardFno (m := Except String) c get N M (transposeArr c.inC (N * M) x))

end LMProof.Tile
