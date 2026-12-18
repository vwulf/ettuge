import Course.T
import Course.Random

/-!
# Classification metrics and cross-validation

`sklearn.metrics`' accuracy, precision, recall and F1 for 0/1 labels, from the
confusion counts, each a torch reduction over the label vectors; and k-fold
splits.
-/

namespace Course

structure Confusion where
  tp : Nat
  fp : Nat
  fn : Nat
  tn : Nat
  deriving Repr, BEq

namespace Confusion

/-- Counts for predicted and true labels (tensors of `0.0`/`1.0`, same size). -/
def of (pred truth : T) : Confusion :=
  let p := pred.reshape #[-1]; let t := truth.reshape #[-1]
  let count (x : T) : Nat := x.sum.item.round.toUInt64.toNat
  { tp := count (p * t), fp := count (p * (1.0 - t)),
    fn := count ((1.0 - p) * t), tn := count ((1.0 - p) * (1.0 - t)) }

def total (c : Confusion) : Nat := c.tp + c.fp + c.fn + c.tn
def accuracy (c : Confusion) : Float := (c.tp + c.tn).toFloat / c.total.toFloat
def precision (c : Confusion) : Float := c.tp.toFloat / (c.tp + c.fp).toFloat
def «recall» (c : Confusion) : Float := c.tp.toFloat / (c.tp + c.fn).toFloat
def f1 (c : Confusion) : Float := 2 * c.precision * c.«recall» / (c.precision + c.«recall»)

end Confusion

/-- `k` folds over `n` examples, shuffled by `MT.perm` with `seed`: for each
fold, the training and the held-out indices. -/
def kFold (n k : Nat) (seed : UInt32) : Array (Array Nat × Array Nat) :=
  let order := (MT.seed seed |>.perm n).1
  (Array.range k).map fun f =>
    let lo := f * n / k; let hi := (f + 1) * n / k
    (order.extract 0 lo ++ order.extract hi n, order.extract lo hi)

end Course
