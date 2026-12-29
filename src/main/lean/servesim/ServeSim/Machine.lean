/-!
# How long a pass takes

A pass of the model takes the next token of every text that is being written, a piece of
a prompt, or both. Its time has two sides:

* **arithmetic**: each token needs its own, more of it the longer the text before it;
* **memory**: the weights are read once, however many tokens there are, and so are the
  keys and values of every text that takes part.

Every layer has two kinds of step. The products with the weights go over all tokens
together. Attention goes over each text's own keys and values. A GPU computes while it reads,
so each kind takes the longer of its two sides (the "roofline" picture of a machine), but one
kind waits for the other: arithmetic for a prompt does not hide the reading of other texts'
keys. The CPU loops of `lmproof-kv` wait for memory and then compute, so there all of it
adds up. `extra` is what every pass costs beside that, for the scheduler and for starting
work on a GPU. Core Lean only.
-/

namespace ServeSim

structure Model where
  /-- Bytes of weights that a pass reads. -/
  weights : Float
  /-- Bytes of keys and values for each token. -/
  kv : Float
  /-- Floating point operations for each token … -/
  flops : Float
  /-- … and for each token that it attends to. -/
  attend : Float
  deriving Inhabited

structure Machine where
  /-- Floating point operations per second, as they are reached and not as advertised. -/
  compute : Float
  /-- Bytes per second from memory, likewise. -/
  bandwidth : Float
  /-- Whether arithmetic and memory traffic overlap. -/
  overlap : Bool := true
  /-- Bytes of memory. -/
  memory : Float
  /-- Seconds for each pass, whatever is in it. -/
  extra : Float := 0
  deriving Inhabited

/-- What a pass has to do: `writes` are the lengths of the texts that get one more token;
`reads` are pieces of prompts, as the tokens before the piece and the tokens in it. -/
structure Work where
  writes : Array Nat := #[]
  reads : Array (Nat × Nat) := #[]

/-- Microseconds for a pass; 0 if there is nothing to do. -/
def passTime (m : Model) (g : Machine) (w : Work) : Nat :=
  if w.writes.isEmpty && w.reads.isEmpty then 0 else
  -- `n` tokens after `before` others attend to `before + 1`, …, `before + n`.
  let pieces := w.reads.foldl (init := (0.0, 0.0, 0.0)) fun (tokens, seen, rows) (before, n) =>
    let (b, k) := (before.toFloat, n.toFloat)
    (tokens + k, seen + k * b + k * (k + 1) / 2, rows + b + k)
  let (tokens, seen, rows) := w.writes.foldl (init := pieces) fun (tokens, seen, rows) len =>
    let l := len.toFloat
    (tokens + 1, seen + l, rows + l)
  let both := fun (flops bytes : Float) =>
    if g.overlap then max (flops / g.compute) (bytes / g.bandwidth) else flops / g.compute + bytes / g.bandwidth
  let s := both (tokens * m.flops) m.weights + both (seen * m.attend) (rows * m.kv) + g.extra
  (s * 1e6).ceil.toUInt64.toNat

/-- Llama 70B at 16 bits: 80 layers, 8 key heads of 128 numbers, width 8,192. A token
takes two operations a weight; attending to one other takes two for its key and two for
its value, over 64 heads of 128. -/
def llama70B : Model :=
  { weights := 140e9, kv := 80 * 8 * 128 * 2 * 2, flops := 140e9, attend := 80 * 4 * 8192 }

/-- `gpus` GPUs as one machine, at half of the advertised arithmetic and 60% of the
advertised bandwidth, with 3 ms for each pass beside them. These three are assumptions. -/
def ofGpus (gpus tera terabytes gigabytes : Float) : Machine :=
  { compute := 0.5 * gpus * tera * 1e12, bandwidth := 0.6 * gpus * terabytes * 1e12, memory := gpus * gigabytes * 1e9, extra := 0.003 }

/-- Eight H100s: 989 TFLOPS at 16 bits, 3.35 TB/s and 80 GB each. -/
def h100x8 : Machine := ofGpus 8 989 3.35 80

/-- Four A100s: 312 TFLOPS, 2.04 TB/s and 80 GB each. -/
def a100x4 : Machine := ofGpus 4 312 2.04 80

/-- SmolLM2-135M as `lmproof-kv` runs it, on 64-bit numbers. The output head (28 of 135
million weights) is left out of the arithmetic: a prompt needs it once. -/
def smol : Model :=
  { weights := 134.5e6 * 8, kv := 30 * 3 * 64 * 2 * 8, flops := 2 * 106.2e6, attend := 30 * 4 * 576 }

end ServeSim
