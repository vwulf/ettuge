# The Lean Stack (series)

Drafts, English only, not voiced:

| Part | Script | Length | Sources |
|---|---|---|---|
| 1 | [The rule that didn't match](lean-stack-1.txt) | about 18 min | A Lean Model of libtorch |
| 3 | [JAX takes notes](lean-stack-3.txt) | about 18 min | [jaxproof paper](https://vwulf.github.io/ettuge/FP/jaxproof-paper.pdf) |
| 4 | [Triton, and the bug a proof allowed](lean-stack-4.txt) | about 17 min | [tileproof paper](https://vwulf.github.io/ettuge/FP/tileproof-paper.pdf) |
| 6 | [Eleven papers, one page each](lean-stack-6.txt) | about 17 min | [lmproof paper](https://vwulf.github.io/ettuge/FP/lmproof-paper.pdf), sections 8 to 19 |

Parts 2, 5, 7 and 8 are not written yet.

Voices: Ravi (host, the layman), Nikhil Rao (type theorist) and Lakshmi Iyer (philosopher) return from *In Lean we trust*. Zoya Khan, who trains models in PyTorch, is new and is the sceptic. All four are fictional.

Source: [A Lean Model of libtorch, Step by Step](https://vwulf.github.io/ettuge/FP/aten-model-step-by-step).

## Description of part 1

PyTorch can run a model in two ways: one line at a time, or compiled. Both are supposed to give the same answer. Ravi, Nikhil and Lakshmi are joined by Zoya Khan, who trains models for a living and has not come to be converted, to look at three places where they didn't: a missing alarm, a one sixth that isn't quite one sixth, and six lockers that receive a note for locker ten. Along the way they ask what a test can tell you, what a proof can tell you, and who is employed to look at the space between two pieces of code.

The panelists are fictional, and the voices are AI-generated with EleTts.

## Checks for parts 3, 4 and 6

- `checks/part3_check.py` (JAX 0.12.2): a print inside a jitted function happens once in three calls and again for a new shape, a clock read inside it freezes, and an `if` on a traced value raises an error.
- `checks/part4_check.py` (Triton 3.9.0, CPU interpreter): with no mask the row sums are -17 and 87 where -10 and -12 are right; with the mask and zero padding both row maxima are 0; with minus infinity they are right. The online softmax gives the same answer with any shifts.
- `checks/part6_check.py`: the pixel, the "times ten plus sixteen" step, the turned molecule and the mixture of experts, in exact fractions.
- Other figures (27 operations, 500 blocks, 24 of 24, 53 kernels, 8 words, thirteen digits) are from the three papers. Author counts (26 for Mixtral, 34 for AlphaFold, 2 for Mamba) are from arXiv and the Nature paper.
- Clues for the finale: Ravi gets a chill at the function that is performed without being there (3), the water nobody has ever picked up (4), and the panel that never talks over itself (6).

## Part 1, checked on Dec 23, 2026

`checks/part1_check.py` reruns the three bugs, on the CPU, with PyTorch from PyPI.

| Story | PyTorch 2.15.0 | PyTorch 2.16.0 |
|---|---|---|
| Binary cross entropy of 1.5 | eager raises; compiled gives loss NaN and gradient 5e11 | both raise (fixed) |
| Hard sigmoid gradient in float64 | eager 0.16666667163…, compiled 0.16666666666… | the same |
| Max pooling wholly in the padding | eager writes 5 entries past its result; compiled raises | the same |

- The comment Nikhil quotes is in `torch/_decomp/decompositions.py` at v2.15.0, in `binary_cross_entropy`. The version in 2.16 replaces it with an assertion.
- The counts (304 operations, 58 rules, ten domains, 133 of 142 on the first run) are from the ettuge page.
- The thread of the series, a square whose two roads must meet, is planted in segment 1 and returns in segment 7.
- Clue for the finale: Zoya doesn't remember the journey to the studio, and Ravi always arrives just as the show begins.
