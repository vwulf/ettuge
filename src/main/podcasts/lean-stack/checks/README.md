# How the Lean Stack scripts were checked

This page gives away the end of the series, so the podcast page only links to it.

- **Part 8 gives away the end of the series.** Its description on the podcast page doesn't, and descriptions written for Spotify shouldn't either.
- Part 8 describes its own script: how it is cut into pieces, and how many lines Ravi has left. Run `part8_check.py` after any edit to it, in either language.
- The Kannada scripts have the same turns and the same pauses as the English. In part 8 the marmalade is ಉಪ್ಪಿನಕಾಯಿ (pickle), and Nikhil reads the header lines in English, because that is how they are written.

## Part 1, checked on Dec 23, 2026

`part1_check.py` reruns the three bugs, on the CPU, with PyTorch from PyPI.

| Story | PyTorch 2.15.0 | PyTorch 2.16.0 |
|---|---|---|
| Binary cross entropy of 1.5 | eager raises; compiled gives loss NaN and gradient 5e11 | both raise (fixed) |
| Hard sigmoid gradient in float64 | eager 0.16666667163…, compiled 0.16666666666… | the same |
| Max pooling wholly in the padding | eager writes 5 entries past its result; compiled raises | the same |

- The comment Nikhil quotes is in `torch/_decomp/decompositions.py` at v2.15.0, in `binary_cross_entropy`. The version in 2.16 replaces it with an assertion.
- The counts (304 operations, 58 rules, ten domains, 133 of 142 on the first run) are from the ettuge page.
- The thread of the series, a square whose two roads must meet, is planted in segment 1 and returns in segment 7.
- Clue for the finale: Zoya doesn't remember the journey to the studio, and Ravi always arrives just as the show begins.

## Checks for parts 3, 4 and 6

- `part3_check.py` (JAX 0.12.2): a print inside a jitted function happens once in three calls and again for a new shape, a clock read inside it freezes, and an `if` on a traced value raises an error.
- `part4_check.py` (Triton 3.9.0, CPU interpreter): with no mask the row sums are -17 and 87 where -10 and -12 are right; with the mask and zero padding both row maxima are 0; with minus infinity they are right. The online softmax gives the same answer with any shifts.
- `part6_check.py`: the pixel, the "times ten plus sixteen" step, the turned molecule and the mixture of experts, in exact fractions.
- Other figures (27 operations, 500 blocks, 24 of 24, 53 kernels, 8 words, thirteen digits) are from the three papers. Author counts (26 for Mixtral, 34 for AlphaFold, 2 for Mamba) are from arXiv and the Nature paper.
- Clues for the finale: Ravi gets a chill at the function that is performed without being there (3), the water nobody has ever picked up (4), and the panel that never talks over itself (6).

## Checks for parts 2, 5, 7 and 8

- Part 2: the bridge at Laufenburg is from [ScienceDaily](https://www.sciencedaily.com/releases/2013/10/131002103036.htm) (27 cm between the two sea levels, 54 cm at the bridge) and [The Local](https://www.thelocal.com/20100903/29599) (the German side was lowered). The rest is from the ettuge page.
- `part5_check.py`: the sentence through SmolLM2-135M in PyTorch: the eleven pieces, "the" at 40%, the 24 pieces that follow, and ಕನ್ನಡ in fifteen pieces. The Lean run gives the same 24 pieces (lmproof paper).
- `part7_check.py`: four pieces, six calls, a ceiling of 48.
- `part8_check.py`: how EleTts cuts each script, what the script says about itself, and how many lines Ravi has left when he asks. Run it after any edit to part 8.
- Part 8 says that part 1 was voiced over two days, twenty pieces and then twenty-six. Confirm this before part 8 is voiced.
- The page the panel finds is described by Google's voice catalogue: podcaster 7 is a podcast interviewer, 31, "crisp, eager"; podcaster 10 a radio host, 51, "crisp, eager"; storyteller 4 is 54, "brainstorming in a meeting".
- More clues: the engineers of part 2 say their last lines and are gone, with no sound of a door; in part 5 Ravi never knows what he will say until he has said it; in part 7 he wants to check what is on his own list.
