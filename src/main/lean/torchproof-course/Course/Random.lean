/-!
# numpy's legacy random generator

`np.random.seed(s)` followed by `np.random.rand(...)` is MT19937 seeded with
`init_genrand(s)`, and each double is made from two 32-bit outputs `a`, `b` as
`((a >> 5) · 2²⁶ + (b >> 6)) / 2⁵³`. Reproducing it here means the CBOW
assignment's initial weights come from the seed, as in the notebook, instead of
from a file.
-/

namespace Course

/-- MT19937's state: 624 words and the position of the next one. -/
structure MT where
  key : Array UInt32
  pos : Nat

namespace MT

/-- `np.random.seed(s)` for an integer `s`. -/
def seed (s : UInt32) : MT := Id.run do
  let mut key : Array UInt32 := Array.mkEmpty 624
  let mut x := s
  for i in [0:624] do
    key := key.push x
    x := (1812433253 : UInt32) * (x ^^^ (x >>> 30)) + (i + 1).toUInt32
  return ⟨key, 624⟩

/-- Refill the 624 words. -/
def twist (k : Array UInt32) : Array UInt32 := Id.run do
  let mut k := k
  for i in [0:624] do
    let y := (k[i]! &&& 0x80000000) ||| (k[(i + 1) % 624]! &&& 0x7fffffff)
    let v := k[(i + 397) % 624]! ^^^ (y >>> 1) ^^^ (if y &&& 1 == 1 then 0x9908b0df else 0)
    k := k.set! i v
  return k

/-- The next 32-bit output. -/
def next (g : MT) : UInt32 × MT :=
  let g := if g.pos ≥ 624 then ⟨twist g.key, 0⟩ else g
  let y := g.key[g.pos]!
  let y := y ^^^ (y >>> 11)
  let y := y ^^^ ((y <<< 7) &&& 0x9d2c5680)
  let y := y ^^^ ((y <<< 15) &&& 0xefc60000)
  let y := y ^^^ (y >>> 18)
  (y, { g with pos := g.pos + 1 })

/-- `np.random.random_sample()`: a double in [0, 1) with 53 random bits. -/
def double (g : MT) : Float × MT :=
  let (a, g) := g.next
  let (b, g) := g.next
  (((a >>> 5).toFloat * 67108864.0 + (b >>> 6).toFloat) / 9007199254740992.0, g)

/-- `n` doubles, as `np.random.rand(n)` draws them. -/
def doubles (g : MT) (n : Nat) : Array Float × MT := Id.run do
  let mut g := g
  let mut out := Array.mkEmpty n
  for _ in [0:n] do
    let (x, g') := g.double
    out := out.push x
    g := g'
  return (out, g)

/-- A random permutation of `0 … n-1` (Fisher–Yates on `double`; not numpy's
`shuffle`, which draws differently). -/
def perm (g : MT) (n : Nat) : Array Nat × MT := Id.run do
  let mut a := Array.range n
  let mut g := g
  for i' in [0:n] do
    let i := n - 1 - i'
    let (u, g') := g.double
    g := g'
    let j := (u * (i + 1).toFloat).floor.toUInt64.toNat
    a := a.swapIfInBounds i j
  return (a, g)

end MT
end Course
