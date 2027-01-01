import MlxProof

/-!
`mlxproof-check [SEEDS]`: MLX from Lean, checked operation by operation. Exits non-zero on a failure.

1. **Meaning.** Every operation of `MlxProof.Arr` on random arrays against its definition, written out below in
   float64: on the CPU in float64 and float32, and on the GPU in float32 if there is one.
2. **Errors.** What MLX refuses, and a type that says something else than MLX does, is an error
   when the result is read, also when more was computed from it.
3. **Gradients.** `valueAndGrad` against the derivative worked out by hand.

That shapes which do not fit are not compiled is checked when this file is.
-/

open MlxProof

/-! ## Shapes that do not fit do not compile -/

section
variable (x y : Arr .cpu .f32 [2, 3]) (h : Arr .cpu .f16 [2, 3]) (n m : Nat) (z : Arr .cpu .f32 [n, m]) (g : Arr .gpu .f32 [2, 3])
example := x.matmul y.transpose
example := z.matmul z.transpose
example := x + h.to .f32
example := x + g.on .cpu
example := x.slice 1 1 (by decide)
example : Arr .cpu .f32 [4, 2, 3] := x.broadcast _
example (b : Arr .cpu .f32 [m]) : Arr .cpu .f32 [n, m] := z + b.broadcast _
example : True := by
  fail_if_success exact (fun _ => trivial) (x.matmul y)
  fail_if_success exact (fun _ => trivial) (z.matmul z)
  fail_if_success exact (fun _ => trivial) (x + h)
  fail_if_success exact (fun _ => trivial) (x + g)
  fail_if_success exact (fun _ => trivial) (x.slice 1 2 (by decide))
  fail_if_success exact (fun _ => trivial) (x.reshape [4, 2] (by decide))
  fail_if_success exact (fun _ => trivial) (x.broadcast [2, 4])
  fail_if_success exact (fun _ => trivial) (x.broadcast [3, 2])
  trivial
end

/-! ## Random numbers and comparing -/

structure Rng where
  state : UInt64

abbrev R := StateT Rng IO

def next : R UInt64 := modifyGet fun (g : Rng) =>
  let s := g.state * 6364136223846793005 + 1442695040888963407
  (s >>> 11, ⟨s⟩)

/-- Below `n`. -/
def below (n : Nat) : R Nat := return (← next).toNat % max n 1
/-- In `[-1, 1)`. -/
def unit : R Float := return 2 * ((← next).toFloat / 9007199254740992.0) - 1

def gen {α : Type} [Inhabited α] (n : Nat) (f : Nat → α) : Array α := (Array.range n).map f
def floatsOf (n : Nat) (f : Nat → Float) : FloatArray := ⟨gen n f⟩
def rand (n : Nat) : R FloatArray := return ⟨← (Array.range n).mapM fun _ => unit⟩
def randBelow (n k : Nat) : R (Array Nat) := (Array.range n).mapM fun _ => below k

def add (n : Nat) (f : Nat → Float) : Float := (List.range n).foldl (fun s i => s + f i) 0

/-- The largest difference, relative to the largest number (at least 1). -/
def apart (a b : FloatArray) : Float :=
  if a.size != b.size then 1e300 else
  let m := b.foldl (fun m v => max m v.abs) 1
  -- Not `max`: a NaN has to stay.
  (List.range a.size).foldl (fun w j => let d := (a[j]! - b[j]!).abs / m; if d ≤ w then w else d) 0

def sci (x : Float) : String :=
  if x == 0 then "0" else if x.isNaN then "NaN" else
  let e := (Float.floor (Float.log10 x.abs)).toInt64.toInt
  let m := (Float.round (x.abs / Float.pow 10 (Float.ofInt e) * 100)).toUInt64.toNat
  s!"{if x < 0 then "-" else ""}{m / 100}.{m / 10 % 10}{m % 10}e{e}"

/-- The worst difference so far of each operation. -/
abbrev Worst := Array (String × Float)

def Worst.see (w : Worst) (name : String) (d : Float) : Worst :=
  match w.findIdx? (·.1 == name) with
  | some i => w.modify i fun (n, v) => (n, if d ≤ v then v else d)
  | none => w.push (name, d)

/-- MLX's `exp` for float64 on the CPU is right to 7 digits only (0.32.4; the same from Python), and so is what uses it. -/
def coarse : List String := ["exp", "sigmoid", "silu", "logsumexp", "softmax"]

/-! ## Every operation against its definition -/

section
variable (D : Dev) (t : DType)

/-- One random round; `fast` also runs what MLX has no float64 for. -/
def round (fast : Bool) (w : Worst) : R Worst := do
  let mut w := w
  let n := 1 + (← below 6)
  let m := 1 + (← below 40)
  let k := 1 + (← below 7)
  let xs ← rand (n * m)
  let ys ← rand (n * m)
  let x : Arr D t [n, m] := .ofFloats xs _
  let y : Arr D t [n, m] := .ofFloats ys _
  -- In 32 bits the numbers themselves are rounded: start from what MLX has.
  let xs ← x.floats
  let ys ← y.floats
  let near := fun (name : String) {s : List Nat} (got : Arr D t s) (want : FloatArray) (w : Worst) => do
    return w.see name (apart (← got.floats) want)
  let entry := fun f => floatsOf (n * m) fun j => f xs[j]! ys[j]!
  w ← near "neg" (-x) (entry fun a _ => -a) w
  w ← near "exp" x.exp (entry fun a _ => a.exp) w
  w ← near "log" (x.abs + .const 0.5).log (entry fun a _ => (a.abs + 0.5).log) w
  w ← near "sqrt" x.abs.sqrt (entry fun a _ => a.abs.sqrt) w
  w ← near "square" x.square (entry fun a _ => a * a) w
  w ← near "sigmoid" x.sigmoid (entry fun a _ => 1 / (1 + (-a).exp)) w
  w ← near "tanh" x.tanh (entry fun a _ => a.tanh) w
  w ← near "silu" x.silu (entry fun a _ => a / (1 + (-a).exp)) w
  w ← near "relu" x.relu (entry fun a _ => if a ≤ 0 then 0 else a) w
  w ← near "add" (x + y) (entry (· + ·)) w
  w ← near "sub" (x - y) (entry (· - ·)) w
  w ← near "mul" (x * y) (entry (· * ·)) w
  w ← near "div" (x / (y.square + .const 0.5)) (entry fun a b => a / (b * b + 0.5)) w
  w ← near "max" (max x y) (entry fun a b => if a ≤ b then b else a) w
  w ← near "min" (min x y) (entry fun a b => if a ≤ b then a else b) w
  -- Shapes.
  let at' := fun (i j : Nat) => xs[i * m + j]!
  w ← near "transpose" x.transpose (floatsOf (m * n) fun j => at' (j % n) (j / n)) w
  let b : Arr D t [m] := x.sum
  let bs ← b.floats
  w ← near "sum" b (floatsOf m fun j => add n fun i => at' i j) w
  w ← near "mean" x.mean (floatsOf m fun j => (add n fun i => at' i j) / n.toFloat) w
  w ← near "sumLast" (Arr.sumLast (s := [n]) x) (floatsOf n fun i => add m (at' i)) w
  w ← near "meanAll" x.meanAll (.mk #[(add (n * m) fun j => xs[j]!) / (n * m).toFloat]) w
  w ← near "logsumexp" (Arr.logsumexp (s := [n]) x) (floatsOf n fun i => (add m fun j => (at' i j).exp).log) w
  w ← near "softmax" (Arr.softmax (s := [n]) x) (floatsOf (n * m) fun j =>
    xs[j]!.exp / add m fun l => (at' (j / m) l).exp) w
  w ← near "broadcast" (b.broadcast [n, m]) (floatsOf (n * m) fun j => bs[j % m]!) w
  w ← near "broadcast" ((b.reshape [1, m]).broadcast [k, n, m]) (floatsOf (k * n * m) fun j => bs[j % m]!) w
  w ← near "reshape" (x.reshape [n, 1, m] (by simp)) xs w
  let r : Arr D t [n, m, 1] := x.reshape _ (by simp)
  w ← near "swap" r.swap (floatsOf (m * n) fun j => at' (j % n) (j / n)) w
  w ← near "sum₂" (Arr.sum₂ (s := [1]) r) (floatsOf n fun i => add m (at' i)) w
  let i ← below n
  let j ← below m
  if h : i + 1 ≤ n ∧ j + 1 ≤ m then
    let c := j + 1
    w ← near "slice" (x.slice i 1 h.1) (floatsOf m (at' i)) w
    w ← near "slice" (x.slice₂ 0 c (by omega)) (floatsOf (n * c) fun l => at' (l / c) (l % c)) w
    let row : Arr D t [1, m] := y.slice 0 1 (by omega)
    w ← near "update" (x.update row i h.1) (floatsOf (n * m) fun l => if l / m == i then ys[l % m]! else xs[l]!) w
    let col : Arr D t [n, 1] := y.slice₂ 0 1 (by omega)
    w ← near "update" (x.update₂ col j h.2) (floatsOf (n * m) fun l => if l % m == j then ys[l / m * m]! else xs[l]!) w
  w ← near "concat" (x.concat y) (floatsOf (2 * n * m) fun l => if l < n * m then xs[l]! else ys[l - n * m]!) w
  let zs ← (Arr.ofFloats (D := D) (t := t) (← rand (m * k)) [m, k]).floats
  let z : Arr D t [m, k] := .ofFloats zs _
  w ← near "matmul" (x.matmul z) (floatsOf (n * k) fun l => add m fun j => at' (l / k) j * zs[j * k + l % k]!) w
  -- By index.
  let same := fun (name : String) {s : List Nat} (got : Arr D .u32 s) (want : Array Nat) (w : Worst) => do
    return w.see name (if (← got.nats) == want then 0 else 1e300)
  let idx ← randBelow (k * 2) n
  let ix : Arr D .u32 [k, 2] := .ofNats idx _
  w ← same "nats" ix idx w
  w ← near "take" (x.take ix) (floatsOf (k * 2 * m) fun l => at' idx[l / m]! (l % m)) w
  let cols ← randBelow (n * k) m
  w ← near "takeAlong" (Arr.takeAlong (s := [n]) x (.ofNats cols [n, k])) (floatsOf (n * k) fun l => at' (l / k) cols[l]!) w
  let best := fun i => (List.range m).foldl (fun b j => if at' i j ≤ at' i b then b else j) 0
  w ← same "argmax" (Arr.argmax (s := [n]) x) (gen n best) w
  let order := fun i => (Array.range m).qsort fun a b => at' i a < at' i b
  w ← same "argsort" ((x.reshape [n, m]).take (.ofNats (D := D) #[0] []) |>.argsort) (order 0) w
  let k' := 1 + (← below m)
  if h : 0 < k' ∧ k' ≤ m then
    let got ← (x.topK k' h).nats
    let sets := gen n fun i => (got.extract (i * k') ((i + 1) * k')).qsort (· < ·)
    let want := gen n fun i => ((order i).extract (m - k') m).qsort (· < ·)
    w := w.see "topK" (if sets == want then 0 else 1e300)
  let ds := gen (k * 2) fun l => idx[l]! * 100 + l
  w ← same "floorDiv" ((Arr.ofNats ds [k, 2]).floorDiv (.ofNats (D := D) (gen (k * 2) fun _ => 7) _)) (ds.map (· / 7)) w
  if !fast then return w
  -- Kernels for transformers.
  let v ← (Arr.ofFloats (D := D) (t := t) (← rand m) [m]).floats
  w ← near "rmsNorm" (Arr.rmsNorm (s := [n]) x (.ofFloats v _) 1e-5) (floatsOf (n * m) fun l =>
    v[l % m]! * xs[l]! / ((add m fun j => at' (l / m) j * at' (l / m) j) / m.toFloat + 1e-5).sqrt) w
  let heads := 1 + (← below 3)
  let g := 1 + (← below 2)
  let half := 1 + (← below 8)
  let d := 2 * half
  let past ← below 9
  let q : Arr D t [1, heads * g, n, d] := .ofFloats (← rand (heads * g * n * d)) _
  let ks : Arr D t [1, heads, past + n, d] := .ofFloats (← rand (heads * (past + n) * d)) _
  let vs : Arr D t [1, heads, past + n, d] := .ofFloats (← rand (heads * (past + n) * d)) _
  let (qf, kf, vf) := (← q.floats, ← ks.floats, ← vs.floats)
  w ← near "rope" (q.rope 10000 past) (floatsOf qf.size fun l =>
    let (e, r) := (l % d, l / d % n)
    let i := e % half
    let a := (past + r).toFloat * Float.pow 10000 (-(i.toFloat / half.toFloat))
    let (u, u') := (qf[l / d * d + i]!, qf[l / d * d + i + half]!)
    if e < half then u * a.cos - u' * a.sin else u' * a.cos + u * a.sin) w
  for causal in [true, false] do
    let scale := 1 / d.toFloat.sqrt
    let len := past + n
    let key := fun (h r j e : Nat) => (h / g * len + j) * d + e + 0 * r
    let score := fun (h r j : Nat) => scale * add d fun e => qf[(h * n + r) * d + e]! * kf[key h r j e]!
    let sees := fun (r : Nat) => if causal then past + r + 1 else len
    let probs := gen (heads * g * n) fun l =>
      let e := gen (sees (l % n)) fun j => (score (l / n) (l % n) j).exp
      let z := e.foldl (· + ·) 0
      e.map (· / z)
    w ← near "attention" (q.attention ks vs scale causal) (floatsOf qf.size fun l =>
      let r := l / d
      add (sees (r % n)) fun j => probs[r]![j]! * vf[key (r / n) (r % n) j (l % d)]!) w
  -- Weights in groups.
  let bits := if (← below 2) == 0 then 4 else 8
  let size := 32
  let cols := size * (1 + (← below 3))
  let o := 1 + (← below 9)
  let E := 1 + (← below 4)
  let words := cols * bits / 32
  let codes ← randBelow (E * o * words) 4294967296
  let sc : Arr D t [E, o, cols / size] := .ofFloats (← rand (E * o * (cols / size))) _
  let bi : Arr D t [E, o, cols / size] := .ofFloats (← rand (E * o * (cols / size))) _
  let (sf, bf) := (← sc.floats, ← bi.floats)
  let W : QMat D t [E] o cols := { bits, size, codes := .ofNats codes _, scales := sc, biases := bi }
  let num := fun (e r c : Nat) =>
    let row := e * o + r
    let code := codes[row * words + c * bits / 32]! >>> (c * bits % 32) % 2 ^ bits
    sf[row * (cols / size) + c / size]! * code.toFloat + bf[row * (cols / size) + c / size]!
  let one : QMat D t [] o cols := { bits, size, codes := .ofNats (codes.extract 0 (o * words)) _
                                    scales := sc.take (.ofNats #[0] []), biases := bi.take (.ofNats #[0] []) }
  let us ← (Arr.ofFloats (D := D) (t := t) (← rand (n * cols)) [n, cols]).floats
  let u : Arr D t [n, cols] := .ofFloats us _
  w ← near "QMat.apply" (one.apply u) (floatsOf (n * o) fun l => add cols fun c => us[l / o * cols + c]! * num 0 (l % o) c) w
  let rs ← randBelow k o
  w ← near "QMat.rows" (one.rows (.ofNats rs [k])) (floatsOf (k * cols) fun l => num 0 rs[l / cols]! (l % cols)) w
  for sorted in [false, true] do
    let es ← randBelow n E
    let es := if sorted then es.qsort (· < ·) else es
    let got := W.gather (is := [n]) (r := 1) (u.reshape [n, 1, cols] (by simp)) (.ofNats es _) sorted
    w ← near "QMat.gather" got (floatsOf (n * o) fun l => add cols fun c => us[l / o * cols + c]! * num es[l / o]! (l % o) c) w
  return w

end

/-! ## Errors and gradients -/

/-- The message of what an action throws. -/
def thrown {α : Type} (x : IO α) : IO (Option String) := do
  try discard x; return none catch e => return some (toString e)

def errors : IO Bool := do
  let x : Arr .cpu .f32 [2, 3] := .ofFloats (floatsOf 6 (·.toFloat)) _
  let short : Arr .cpu .f32 [2, 3] := .ofFloats (floatsOf 5 (·.toFloat)) _
  -- A wrong type for what MLX does: the shape, and the dtype.
  let wrong : Arr .cpu .f32 [2, 3] := ⟨x.raw.transpose .cpu [1, 0] .f32 [2, 3]⟩
  let kind : Arr .cpu .f32 [2, 3] := ⟨x.raw.astype .cpu .f16 [2, 3] |>.check .f32 [2, 3]⟩
  -- What MLX itself refuses.
  let refused : Arr .cpu .f32 [2, 2] := ⟨x.raw.binary .cpu .matmul x.raw .f32 [2, 2]⟩
  let over : Arr .cpu .f32 [2, 3] := ⟨x.raw.slice .cpu [1, 0] .f32 [2, 3]⟩
  let huge : Arr .cpu .f32 [2 ^ 40, 3] := .full 0 _
  let few : Arr .cpu .f32 [2, 3] := .ofBytes (.mk (gen 30 fun _ => 0)) 8 _
  let bad : Arrs .cpu .f32 [[2, 3]] := (valueAndGrad (ss := [[2, 3]]) (fun (y, _) => (y + short).meanAll) (x, ())).2
  let mut ok := true
  for (what, got) in [("too few floats", ← thrown short.floats), ("a wrong shape in a type", ← thrown (wrong + x).exp.floats),
      ("a wrong dtype in a type", ← thrown kind.floats), ("shapes that MLX refuses", ← thrown (refused.exp + refused).floats),
      ("a slice over the end", ← thrown over.floats), ("a shape over 32 bits", ← thrown huge.eval),
      ("too few bytes", ← thrown few.floats), ("an error under a gradient", ← thrown bad.1.floats)] do
    IO.println s!"  {what}: {got.getD "FAIL: no error"}"
    ok := ok && got.isSome
  -- And nothing stays behind.
  return ok && (← thrown (x + x).floats).isNone

/-- The mean of `(w x + b - y)²`, whose gradient is `2 (w x + b - y) xᵀ / n m`, and that summed over rows for `b`. -/
def gradients (D : Dev) (t : DType) : R Float := do
  let (n, k, m) := (1 + (← below 5), 1 + (← below 5), 1 + (← below 5))
  let x : Arr D t [n, k] := .ofFloats (← rand (n * k)) _
  let y : Arr D t [n, m] := .ofFloats (← rand (n * m)) _
  let w : Arr D t [k, m] := .ofFloats (← rand (k * m)) _
  let b : Arr D t [m] := .ofFloats (← rand m) _
  let off := fun (w : Arr D t [k, m]) (b : Arr D t [m]) => x.matmul w + b.broadcast _ - y
  let (l, gw, gb, _) := valueAndGrad (ss := [[k, m], [m]]) (fun (w, b, _) => (off w b).square.meanAll) (w, b, ())
  let e := off w b * .const (2 / (n * m).toFloat)
  return max (apart (← l.floats) (← (off w b).square.meanAll.floats))
    (max (apart (← gw.floats) (← (x.transpose.matmul e).floats)) (apart (← gb.floats) (← e.sum.floats)))

def main (args : List String) : IO UInt32 := do
  let seeds := (args.head? >>= String.toNat?).getD 200
  let gpu ← hasGpu ()
  IO.println s!"MLX {← version ()}, {if gpu then "with a GPU" else "no GPU"}"
  let mut ok := true
  for (name, D, t, fast, tol) in [("CPU, float64", Dev.cpu, DType.f64, false, 1e-13), ("CPU, float32", .cpu, .f32, true, 1e-5)]
      ++ (if gpu then [("GPU, float32", Dev.gpu, DType.f32, true, 1e-5)] else []) do
    let mut w : Worst := #[]
    let mut g := 0.0
    for seed in [0:seeds] do
      let ((w', g'), _) ← (do return (← round D t fast w, ← gradients D t) : R _).run ⟨seed.toUInt64 * 2862933555777941757 + 29⟩
      w := w'
      g := max g g'
    let (exps, rest) := w.partition fun (n, _) => t == .f64 && coarse.contains n
    let far := rest.filter (fun (_, d) => !(d ≤ tol)) ++ exps.filter fun (_, d) => !(d ≤ 3e-7)
    let top := fun (w : Worst) => w.foldl (fun b c => if c.2 ≤ b.2 then b else c) ("none", 0)
    IO.println s!"{name}: {w.size} operations, {seeds} rounds, at most {sci (top rest).2} from their definitions ({(top rest).1}); gradients {sci g}: {far.isEmpty && g ≤ tol}"
    if !exps.isEmpty then IO.println s!"  but {", ".intercalate (exps.map (·.1)).toList}: {sci (top exps).2}"
    for (n, d) in far do IO.println s!"  FAIL {n}: {sci d}"
    ok := ok && far.isEmpty && g ≤ tol
  IO.println "Errors:"
  ok := (← errors) && ok
  IO.println (if ok then "all checks pass" else "FAIL")
  return if ok then 0 else 1
