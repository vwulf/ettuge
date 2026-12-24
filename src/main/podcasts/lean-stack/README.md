# The Lean Stack (series)

Eight parts, English only. Being voiced in order.

| Part | Script | Sources |
|---|---|---|
| 1 | [The rule that didn't match](lean-stack-1.txt) | [A Lean Model of libtorch](https://vwulf.github.io/ettuge/FP/aten-model-step-by-step) |
| 2 | [Everyone's layer was right](lean-stack-2.txt) | [Why the Lean Stack](https://vwulf.github.io/ettuge/FP/lean-stack-why) |
| 3 | [JAX takes notes](lean-stack-3.txt) | [jaxproof paper](https://vwulf.github.io/ettuge/FP/jaxproof-paper.pdf) |
| 4 | [Triton, and the bug a proof allowed](lean-stack-4.txt) | [tileproof paper](https://vwulf.github.io/ettuge/FP/tileproof-paper.pdf) |
| 5 | [One sentence, no Python](lean-stack-5.txt) | [lmproof paper](https://vwulf.github.io/ettuge/FP/lmproof-paper.pdf), sections 2 to 7, and [its shared core](https://vwulf.github.io/ettuge/FP/lmproof-core.pdf) |
| 6 | [Eleven papers, one page each](lean-stack-6.txt) | [lmproof paper](https://vwulf.github.io/ettuge/FP/lmproof-paper.pdf), sections 8 to 19 |
| 7 | [The agent that has to stop](lean-stack-7.txt) | [EleAi](https://vwulf.github.io/ettuge/FP/eleai-paper.pdf), [Ele](https://vwulf.github.io/ettuge/FP/ele-paper.pdf) and [λ-RLM](https://vwulf.github.io/ettuge/FP/rlm-paper.pdf) papers, Ele's README |
| 8 | [The play on the table](lean-stack-8.txt) | [EleTts paper](https://vwulf.github.io/ettuge/FP/eletts-paper.pdf) |

Voices: Ravi (host, the layman), Nikhil Rao (type theorist) and Lakshmi Iyer (philosopher) return from *In Lean we trust*. Zoya Khan, who trains models in PyTorch, is new and is the sceptic. Arvind (compilers) and Tara (kernels) are guests in part 2. All six are fictional.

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

## Checks for parts 2, 5, 7 and 8

- Part 2: the bridge at Laufenburg is from [ScienceDaily](https://www.sciencedaily.com/releases/2013/10/131002103036.htm) (27 cm between the two sea levels, 54 cm at the bridge) and [The Local](https://www.thelocal.com/20100903/29599) (the German side was lowered). The rest is from the ettuge page.
- `checks/part5_check.py`: the sentence through SmolLM2-135M in PyTorch: the eleven pieces, "the" at 40%, the 24 pieces that follow, and ಕನ್ನಡ in fifteen pieces. The Lean run gives the same 24 pieces (lmproof paper).
- `checks/part7_check.py`: four pieces, six calls, a ceiling of 48.
- `checks/part8_check.py`: how EleTts cuts each script, what the script says about itself, and how many lines Ravi has left when he asks. Run it after any edit to part 8.
- Part 8 says that part 1 was voiced over two days, twenty pieces and then twenty-six. Confirm this before part 8 is voiced.
- The page the panel finds is described by Google's voice catalogue: podcaster 7 is a podcast interviewer, 31, "crisp, eager"; podcaster 10 a radio host, 51, "crisp, eager"; storyteller 4 is 54, "brainstorming in a meeting".
- More clues: the engineers of part 2 say their last lines and are gone, with no sound of a door; in part 5 Ravi never knows what he will say until he has said it; in part 7 he wants to check what is on his own list.
