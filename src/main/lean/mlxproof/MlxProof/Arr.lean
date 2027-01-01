import MlxProof.Raw

/-!
# Arrays with their shapes in the types

`Arr D t s` is an MLX array of dtype `t` and shape `s`, whose operations run on device `D`. The operations'
types are the rules for shapes, so a program that multiplies matrices that do not fit is not compiled, with
sizes that are known only when it runs as well as with numbers. Nothing converts a dtype unless `to` is written.

Whether the types say what MLX does is not taken on trust: the C side compares every result with its type,
and a difference is an error when something is read. So a wrong type here cannot become a wrong number.

What the types leave open is the *contents* of index arrays: MLX does not check that an index is in range. `take`
and `gather` say so.
-/

namespace MlxProof

/-- How many numbers an array of this shape has. -/
def numel (s : List Nat) : Nat := s.foldr (· * ·) 1

@[simp] theorem numel_nil : numel [] = 1 := rfl
@[simp] theorem numel_cons (n : Nat) (s : List Nat) : numel (n :: s) = n * numel s := rfl

structure Arr (D : Dev) (t : DType) (s : List Nat) where
  raw : Raw

instance {D : Dev} {t : DType} {s : List Nat} : Nonempty (Arr D t s) := ⟨⟨Classical.ofNonempty⟩⟩

/-- The result of an operation, told which shape to have. -/
def shaped {D : Dev} {t : DType} {s : List Nat} (f : List Nat → Raw) : Arr D t s := ⟨f s⟩

/-! ## Broadcasting -/

/-- Axis by axis: the same, or 1 and stretched. -/
inductive Stretch : List Nat → List Nat → Prop
  | nil : Stretch [] []
  | same (n : Nat) {s t : List Nat} : Stretch s t → Stretch (n :: s) (n :: t)
  | one (n : Nat) {s t : List Nat} : Stretch s t → Stretch (1 :: s) (n :: t)

/-- `Stretch`, found by Lean. -/
class Stretches (s t : List Nat) : Prop where
  rule : Stretch s t

/-- MLX's rule (NumPy's): shapes are compared from the right, and an axis that is missing or 1 is stretched. -/
class Broadcasts (s t : List Nat) : Prop where
  rule : ∃ lead rest, t = lead ++ rest ∧ Stretch s rest

instance : Stretches [] [] := ⟨.nil⟩
instance (n : Nat) (s t : List Nat) [h : Stretches s t] : Stretches (n :: s) (n :: t) := ⟨.same n h.rule⟩
instance (priority := low) (n : Nat) (s t : List Nat) [h : Stretches s t] : Stretches (1 :: s) (n :: t) := ⟨.one n h.rule⟩
instance (s : List Nat) : Broadcasts [] s := ⟨s, [], by simp, .nil⟩
instance (s t : List Nat) [h : Stretches s t] : Broadcasts s t := ⟨[], t, rfl, h.rule⟩
instance (priority := low) (n : Nat) (s t : List Nat) [h : Broadcasts s t] : Broadcasts s (n :: t) :=
  let ⟨l, r, e, f⟩ := h.rule; ⟨n :: l, r, by rw [e]; rfl, f⟩

/-- Two shapes have the same number of entries, whatever the sizes are. -/
macro "same_numel" : tactic => `(tactic| first
  | rfl
  | (simp +zetaDelta [Nat.mul_assoc]; done)
  | (simp +zetaDelta [Nat.mul_assoc, Nat.mul_comm, Nat.mul_left_comm]; done))

namespace Arr
variable {D : Dev} {t : DType} {s : List Nat}

/-! ## In and out -/

/-- Row-major. There have to be `numel s` of them. -/
def ofFloats (xs : FloatArray) (s : List Nat) : Arr D t s := ⟨.ofFloats t xs s⟩
/-- Numbers as a file has them (little endian), from byte `off`. -/
def ofBytes (xs : ByteArray) (off : Nat) (s : List Nat) : Arr D t s := ⟨.ofBytes t xs off s⟩
def ofNats (xs : Array Nat) (s : List Nat) : Arr D .u32 s := ⟨.ofNats xs s⟩
/-- One number everywhere. -/
def full (v : Float) (s : List Nat) : Arr D t s := ⟨.full D t v s⟩
def scalar (v : Float) : Arr D t [] := full v []

/-- Compute it, and wait. -/
def eval (x : Arr D t s) : IO Unit := Raw.eval #[x.raw] false
/-- Row-major. -/
def floats (x : Arr D t s) : IO FloatArray := x.raw.floats
def nats (x : Arr D .u32 s) : IO (Array Nat) := x.raw.nats

/-! ## Entry by entry -/

def to (x : Arr D t s) (t' : DType) : Arr D t' s := ⟨x.raw.astype D t' s⟩
/-- Run what follows on another device. -/
def on (x : Arr D t s) (D' : Dev) : Arr D' t s := ⟨x.raw⟩

def unary (op : Raw.Unary) (x : Arr D t s) : Arr D t s := ⟨x.raw.unary D op t s⟩
def exp (x : Arr D t s) := x.unary .exp
def log (x : Arr D t s) := x.unary .log
def sqrt (x : Arr D t s) := x.unary .sqrt
def square (x : Arr D t s) := x.unary .square
def sigmoid (x : Arr D t s) := x.unary .sigmoid
def tanh (x : Arr D t s) := x.unary .tanh
def abs (x : Arr D t s) := x.unary .abs

def binary (op : Raw.Binary) (x y : Arr D t s) : Arr D t s := ⟨x.raw.binary D op y.raw t s⟩
instance : Neg (Arr D t s) := ⟨(·.unary .neg)⟩
instance : Add (Arr D t s) := ⟨binary .add⟩
instance : Sub (Arr D t s) := ⟨binary .sub⟩
instance : Mul (Arr D t s) := ⟨binary .mul⟩
/-- Real division, for floats. -/
instance : Div (Arr D t s) := ⟨binary .div⟩
instance : Max (Arr D t s) := ⟨binary .max⟩
instance : Min (Arr D t s) := ⟨binary .min⟩
/-- Division of whole numbers, rounded down. -/
def floorDiv (x y : Arr D t s) := binary .floorDiv x y

/-! ## Shapes -/

def broadcast (x : Arr D t s) (s' : List Nat) [Broadcasts s s'] : Arr D t s' := ⟨x.raw.broadcast D t s'⟩
/-- One number, wherever an array is wanted. -/
def const (v : Float) : Arr D t s := (scalar v).broadcast s

def relu (x : Arr D t s) : Arr D t s := max x (const 0)
/-- `x · sigmoid x` -/
def silu (x : Arr D t s) : Arr D t s := x * x.sigmoid

/-- The same numbers in the same order. -/
def reshape (x : Arr D t s) (s' : List Nat) (_h : numel s = numel s' := by same_numel) : Arr D t s' :=
  ⟨x.raw.reshape D t s'⟩

def transpose {n m : Nat} (x : Arr D t [n, m]) : Arr D t [m, n] := shaped (x.raw.transpose D [1, 0] t)
/-- Swap the first two axes. -/
def swap {n m : Nat} (x : Arr D t (n :: m :: s)) : Arr D t (m :: n :: s) :=
  shaped (x.raw.transpose D (1 :: 0 :: (List.range s.length).map (· + 2)) t)

/-- Entries `i` to `i + n` of the first axis. -/
def slice {m : Nat} (x : Arr D t (m :: s)) (i n : Nat) (_h : i + n ≤ m) : Arr D t (n :: s) :=
  shaped (x.raw.slice D (i :: s.map fun _ => 0) t)
/-- Put `y` in the place of entries `i` to `i + n`. -/
def update {m n : Nat} (x : Arr D t (m :: s)) (y : Arr D t (n :: s)) (i : Nat) (_h : i + n ≤ m) : Arr D t (m :: s) :=
  shaped (x.raw.sliceUpdate D y.raw (i :: s.map fun _ => 0) t)
/-- The same on the second axis. -/
def slice₂ {k m : Nat} (x : Arr D t (k :: m :: s)) (i n : Nat) (_h : i + n ≤ m) : Arr D t (k :: n :: s) :=
  shaped (x.raw.slice D (0 :: i :: s.map fun _ => 0) t)
@[inherit_doc slice₂]
def update₂ {k m n : Nat} (x : Arr D t (k :: m :: s)) (y : Arr D t (k :: n :: s)) (i : Nat) (_h : i + n ≤ m) :
    Arr D t (k :: m :: s) := shaped (x.raw.sliceUpdate D y.raw (0 :: i :: s.map fun _ => 0) t)

/-- One after the other, along the first axis. -/
def concat {n m : Nat} (x : Arr D t (n :: s)) (y : Arr D t (m :: s)) : Arr D t ((n + m) :: s) := shaped (x.raw.concat D y.raw t)

/-! ## Rows -/

/-- `x y` -/
def matmul {n k m : Nat} (x : Arr D t [n, k]) (y : Arr D t [k, m]) : Arr D t [n, m] := shaped (x.raw.binary D .matmul y.raw t)
/-- Over the last axis. -/
def softmax {n : Nat} (x : Arr D t (s ++ [n])) : Arr D t (s ++ [n]) := shaped (x.raw.softmax D t)

/-- Over the first axis. -/
def sum {n : Nat} (x : Arr D t (n :: s)) : Arr D t s := shaped (x.raw.reduce D .sum 0 t)
def mean {n : Nat} (x : Arr D t (n :: s)) : Arr D t s := shaped (x.raw.reduce D .mean 0 t)
/-- Over the second axis. -/
def sum₂ {k n : Nat} (x : Arr D t (k :: n :: s)) : Arr D t (k :: s) := shaped (x.raw.reduce D .sum 1 t)
/-- Over the last axis. -/
def sumLast {n : Nat} (x : Arr D t (s ++ [n])) : Arr D t s := shaped (x.raw.reduce D .sum s.length t)
/-- Where the largest number of each row is. -/
def argmax {n : Nat} (x : Arr D t (s ++ [n])) : Arr D .u32 s := shaped (x.raw.reduce D .argmax s.length .u32)
def logsumexp {n : Nat} (x : Arr D t (s ++ [n])) : Arr D t s := shaped (x.raw.reduce D .logsumexp s.length t)
/-- The mean of all numbers. -/
def meanAll (x : Arr D t s) : Arr D t [] := mean (x.reshape [numel s] (by simp))

/-! ## By index

MLX reads whatever is there if an index is too large. -/

/-- Entries of the first axis. Every index has to be below `m`. -/
def take {m : Nat} {is : List Nat} (x : Arr D t (m :: s)) (idx : Arr D .u32 is) : Arr D t (is ++ s) := shaped (x.raw.take D idx.raw t)
/-- From each row the numbers that the same row of `idx` names. Every index has to be below `m`. -/
def takeAlong {m k : Nat} (x : Arr D t (s ++ [m])) (idx : Arr D .u32 (s ++ [k])) : Arr D t (s ++ [k]) :=
  shaped (x.raw.takeAlong D idx.raw t)
/-- Where the `k` largest numbers of each row are, in no order. -/
def topK {n m : Nat} (x : Arr D t [n, m]) (k : Nat) (_h : 0 < k ∧ k ≤ m) : Arr D .u32 [n, k] :=
  shaped (((-x).raw.argpartition D k .u32 [n, m]).slice D [0, 0] .u32)
/-- The order that sorts, smallest first. -/
def argsort {n : Nat} (x : Arr D t [n]) : Arr D .u32 [n] := shaped (x.raw.argsort D .u32)

/-! ## MLX's kernels for transformers -/

/-- `w · x / √(mean x² + eps)` over the last axis. -/
def rmsNorm {n : Nat} (x : Arr D t (s ++ [n])) (w : Arr D t [n]) (eps : Float) : Arr D t (s ++ [n]) :=
  shaped (x.raw.rmsNorm D w.raw eps t)
/-- Turn each head's rows by their position, the first of which is `offset`. Number `i` is paired with `i + d / 2`. -/
def rope {b h n d : Nat} (x : Arr D t [b, h, n, d]) (base : Float) (offset : Nat) : Arr D t [b, h, n, d] :=
  shaped (x.raw.rope D d base offset t)
/-- `softmax (q kᵀ · scale) v`, with `g` query heads for each head of keys. With `causal` the last row sees every key, the one
before it all but the last, and so on. -/
def attention {b h g n m d : Nat} (q : Arr D t [b, h * g, n, d]) (k v : Arr D t [b, h, m, d]) (scale : Float) (causal : Bool) :
    Arr D t [b, h * g, n, d] := shaped (q.raw.attention D k.raw v.raw scale causal t)

end Arr

/-- Start computing these, and do not wait. -/
def evalLater (xs : Array Raw) : IO Unit := Raw.eval xs true

/-! ## Weights in groups -/

/-- Matrices of `o` rows and `i` columns, one for each index in `lead`, with `bits` bits a number, and a scale and a bias for
each `size` of them. A number is `scale · code + bias`. -/
structure QMat (D : Dev) (t : DType) (lead : List Nat) (o i : Nat) where
  bits : Nat
  size : Nat
  codes : Arr D .u32 (lead ++ [o, i * bits / 32])
  scales : Arr D t (lead ++ [o, i / size])
  biases : Arr D t (lead ++ [o, i / size])

namespace QMat
variable {D : Dev} {t : DType}

/-- `x Wᵀ`: every row through the matrix. -/
def apply {o i n : Nat} (W : QMat D t [] o i) (x : Arr D t [n, i]) : Arr D t [n, o] :=
  shaped (x.raw.qmatmul D W.codes.raw W.scales.raw W.biases.raw W.size W.bits t)

/-- At each place in `is`, `r` rows through the matrix that `idx` names there. Every index has to be below `E`.
`sorted` says that they do not decrease, which lets MLX run neighbours together. -/
def gather {o i r E : Nat} {is : List Nat} (W : QMat D t [E] o i) (x : Arr D t (is ++ [r, i])) (idx : Arr D .u32 is) (sorted := false) :
    Arr D t (is ++ [r, o]) :=
  shaped (x.raw.gatherQmm D W.codes.raw W.scales.raw W.biases.raw idx.raw sorted W.size W.bits t)

/-- Rows of the matrix, widened. Every index has to be below `o`. -/
def rows {o i n : Nat} (W : QMat D t [] o i) (idx : Arr D .u32 [n]) : Arr D t [n, i] :=
  shaped (.dequantize D (Arr.take (s := [i * W.bits / 32]) W.codes idx).raw (Arr.take (s := [i / W.size]) W.scales idx).raw
    (Arr.take (s := [i / W.size]) W.biases idx).raw W.size W.bits t)

def raws {lead : List Nat} {o i : Nat} (W : QMat D t lead o i) : Array Raw := #[W.codes.raw, W.scales.raw, W.biases.raw]

end QMat

/-! ## Gradients -/

/-- Several arrays, with their shapes. -/
def Arrs (D : Dev) (t : DType) : List (List Nat) → Type
  | [] => Unit
  | s :: ss => Arr D t s × Arrs D t ss

namespace Arrs
variable {D : Dev} {t : DType}

def raws : {ss : List (List Nat)} → Arrs D t ss → List Raw
  | [], _ => []
  | _ :: _, (x, xs) => x.raw :: raws xs

/-- Arrays of these shapes, checked. If there are too few, the rest are errors. -/
def ofRaws (error : Raw) : (ss : List (List Nat)) → List Raw → Arrs D t ss
  | [], _ => ()
  | s :: ss, l => (⟨(l.headD error).check t s⟩, ofRaws error ss l.tail)

end Arrs

/-- An error, for an array that is not there. -/
private def missing : Raw := .ofNats #[] [1]

/-- `f xs` and its gradient by each of `xs`, from MLX. -/
def valueAndGrad {D : Dev} {t : DType} {ss : List (List Nat)} (f : Arrs D t ss → Arr D t []) (xs : Arrs D t ss) :
    Arr D t [] × Arrs D t ss :=
  let out := (Raw.valueAndGrad D (fun l => (f (Arrs.ofRaws missing ss l.toList)).raw) xs.raws.toArray).toList
  let error := out.headD missing
  (⟨error.check t []⟩, Arrs.ofRaws error ss out.tail)

end MlxProof
