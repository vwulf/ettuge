/-!
# Python's random numbers

The first run of this experiment picked its questions, and resampled them for its intervals, with Python's
`random`. To ask the same questions, this is the same generator (MT19937) with the three functions that it used.
-/

namespace RetrievalTest

/-- The state of Python's `random.Random`. -/
structure Random where
  mt : Array UInt32
  next : Nat
  deriving Inhabited

namespace Random

private def size : Nat := 624

private def plain (seed : UInt32) : Array UInt32 := Id.run do
  let mut mt := #[seed]
  for i in [1:size] do
    let x := mt[i - 1]!
    mt := mt.push ((1812433253 : UInt32) * (x ^^^ (x >>> 30)) + i.toUInt32)
  return mt

/-- `random.Random(seed)`. -/
def new (seed : UInt32) : Random := Id.run do
  let mut mt := plain 19650218
  let mut i := 1
  for _ in [0:size] do
    let x := mt[i - 1]!
    mt := mt.set! i ((mt[i]! ^^^ ((x ^^^ (x >>> 30)) * 1664525)) + seed)
    i := i + 1
    if i ≥ size then
      mt := mt.set! 0 mt[size - 1]!
      i := 1
  for _ in [1:size] do
    let x := mt[i - 1]!
    mt := mt.set! i ((mt[i]! ^^^ ((x ^^^ (x >>> 30)) * 1566083941)) - i.toUInt32)
    i := i + 1
    if i ≥ size then
      mt := mt.set! 0 mt[size - 1]!
      i := 1
  return { mt := mt.set! 0 0x80000000, next := size }

private def twist (mt : Array UInt32) : Array UInt32 := Id.run do
  let mut mt := mt
  for i in [0:size] do
    let y := (mt[i]! &&& 0x80000000) ||| (mt[(i + 1) % size]! &&& 0x7fffffff)
    mt := mt.set! i (mt[(i + 397) % size]! ^^^ (y >>> 1) ^^^ (if y &&& 1 == 1 then 0x9908b0df else 0))
  return mt

/-- 32 random bits. -/
def bits (r : Random) : UInt32 × Random :=
  let r := if r.next ≥ size then { mt := twist r.mt, next := 0 } else r
  let y := r.mt[r.next]!
  let y := y ^^^ (y >>> 11)
  let y := y ^^^ ((y <<< 7) &&& 0x9d2c5680)
  let y := y ^^^ ((y <<< 15) &&& 0xefc60000)
  (y ^^^ (y >>> 18), { r with next := r.next + 1 })

/-- `random()`: from 0 up to 1. -/
def float (r : Random) : Float × Random :=
  let (a, r) := r.bits
  let (b, r) := r.bits
  (((a >>> 5).toFloat * (67108864 : Float) + (b >>> 6).toFloat) / (9007199254740992 : Float), r)

/-- A whole number below `n`, for `n` from 1 to 2³² - 1: as many bits as `n` has, again until they are below it. -/
partial def below (r : Random) (n : Nat) : Nat × Random :=
  let (x, r) := r.bits
  let k := (x >>> (31 - n.log2).toUInt32).toNat
  if k < n then (k, r) else r.below n

/-- `shuffle(xs)` -/
def shuffle {α : Type} (r : Random) (xs : Array α) : Array α × Random := Id.run do
  let mut (r, xs) := (r, xs)
  for j in [1:xs.size] do
    let i := xs.size - j
    let (k, r') := r.below (i + 1)
    r := r'
    xs := xs.swapIfInBounds i k
  return (xs, r)

/-- `choices(xs, k=n)` -/
def choices {α : Type} [Inhabited α] (r : Random) (xs : Array α) (n : Nat) : Array α × Random := Id.run do
  let mut r := r
  let mut out := Array.emptyWithCapacity n
  for _ in [0:n] do
    let (x, r') := r.float
    r := r'
    out := out.push xs[(x * xs.size.toFloat).floor.toUInt64.toNat]!
  return (out, r)

-- What Python 3 gives.
#guard let r := new 0; let (a, r) := r.bits; let (b, r) := r.bits; (a, b, r.bits.1) == (3626764237, 1654615998, 3255389356)
#guard let (xs, r) := (new 0).shuffle (Array.range 10)
  xs == #[7, 8, 1, 5, 3, 4, 2, 0, 9, 6] && (r.shuffle (Array.range 700)).1.extract 0 6 == #[130, 316, 526, 30, 233, 258]
#guard let (xs, r) := (new 1).choices (Array.range 100) 8; xs == #[13, 84, 76, 25, 49, 44, 65, 78] && r.float.1 == 0.0938595867742349

end Random
end RetrievalTest
