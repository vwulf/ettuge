# The Lean Stack, in eight parts

Eight panels on writing machine learning software, from GPU kernels to agents, in one language that can also prove things about it. One picture runs through all of them: a square with two roads that have to meet. Ravi (host, the layman), Nikhil Rao (type theorist) and Lakshmi Iyer (philosopher) return from [In Lean we trust](../no-magic/). Zoya Khan, who trains models in PyTorch, is new and is the sceptic. Arvind (compilers) and Tara (kernels) are guests in part 2.

Essays: [The Lean Stack: Effects to Tensors](https://vwulf.github.io/ettuge/Essays/lean-stack) and [Why the Lean Stack](https://vwulf.github.io/ettuge/FP/lean-stack-why).

| | English | ಎಲ್ಲರಕನ್ನಡ | Source |
|---|---|---|---|
| Part 1 script | [The rule that didn't match](lean-stack-1.txt) | [ಕೂಡದ ಕಟ್ಟಲೆ](lean-stack-1.kn.txt) | [A Lean Model of libtorch](https://vwulf.github.io/ettuge/FP/aten-model-step-by-step) |
| Part 2 script | [Everyone's layer was right](lean-stack-2.txt) | [ಎಲ್ಲರ ಹದಿಯೂ ಸರಿ](lean-stack-2.kn.txt) | [Why the Lean Stack](https://vwulf.github.io/ettuge/FP/lean-stack-why) |
| Part 3 script | [JAX takes notes](lean-stack-3.txt) | [JAX ಟಿಪ್ಪಣಿ ಬರೆದುಕೊಳ್ಳುತ್ತೆ](lean-stack-3.kn.txt) | [jaxproof paper](https://vwulf.github.io/ettuge/FP/jaxproof-paper.pdf) |
| Part 4 script | [Triton, and the bug a proof allowed](lean-stack-4.txt) | [Triton, ಮತ್ತೆ ನನ್ನಿಗೆಯ್ತ ಬಿಟ್ಟುಕೊಟ್ಟ ತಿಗಣೆ](lean-stack-4.kn.txt) | [tileproof paper](https://vwulf.github.io/ettuge/FP/tileproof-paper.pdf) |
| Part 5 script | [One sentence, no Python](lean-stack-5.txt) | [ಒಂದು ಸೊಲ್ಲು, Python ಇಲ್ಲ](lean-stack-5.kn.txt) | [lmproof paper](https://vwulf.github.io/ettuge/FP/lmproof-paper.pdf), sections 2 to 7, and [its shared core](https://vwulf.github.io/ettuge/FP/lmproof-core.pdf) |
| Part 6 script | [Eleven papers, one page each](lean-stack-6.txt) | [ಹನ್ನೊಂದು ಅರಿಮೆಬರಹ, ಒಂದೊಂದಕ್ಕೆ ಒಂದು ಹಾಳೆ](lean-stack-6.kn.txt) | [lmproof paper](https://vwulf.github.io/ettuge/FP/lmproof-paper.pdf), sections 8 to 19 |
| Part 7 script | [The agent that has to stop](lean-stack-7.txt) | [ನಿಲ್ಲಲೇಬೇಕಾದ ಗೆಯ್ಯಾಳು](lean-stack-7.kn.txt) | [EleAi](https://vwulf.github.io/ettuge/FP/eleai-paper.pdf), [Ele](https://vwulf.github.io/ettuge/FP/ele-paper.pdf) and [λ-RLM](https://vwulf.github.io/ettuge/FP/rlm-paper.pdf) papers |
| Part 8 script | [The play on the table](lean-stack-8.txt) | [ಮೇಜಿನ ಮೇಲಿನ ನಾಟಕ](lean-stack-8.kn.txt) | [EleTts paper](https://vwulf.github.io/ettuge/FP/eletts-paper.pdf) |
| Spotify | not voiced yet | not voiced yet | |

## Part 1: The rule that didn't match

PyTorch can run a model in two ways: one line at a time, or compiled. Both are supposed to give the same answer. Ravi, Nikhil and Lakshmi are joined by Zoya Khan, who trains models for a living and has not come to be converted, to look at three places where they didn't: a missing alarm, a one sixth that isn't quite one sixth, and six lockers that receive a note for locker ten. Along the way they ask what a test can tell you, what a proof can tell you, and who is employed to look at the space between two pieces of code.

## Part 2: Everyone's layer was right

A bridge over the Rhine met in the middle with a step of fifty-four centimetres, because of one minus sign between two good halves. Arvind, who writes compilers, and Tara, who writes kernels for graphics cards, join the panel to defend their layers. Nobody attacks them. The trouble is in the joins, and the question is whether one language, or one meaning, can look after the middle of the bridge. With the case for Lean, the bill for it, and category theory in dots and arrows.

## Part 3: JAX takes notes

Hire a cook who never lights the stove: the cook walks round the kitchen once, writes everything in a notebook, and from then on only the notebook is used. That cook is JAX. The panel finds out why a function says hello once in three calls, how a transformer block can be written once in Lean and taught to write its own notes, what is proved about those notes, and where the proof stops at the compiler's door.

## Part 4: Triton, and the bug a proof allowed

Minus five, minus three, minus two. Which is the biggest? The program said zero, and it came with a proof, and every word of the proof was true. A thousand tilers lay a floor on a graphics card, the last one hangs over the edge, and the panel learns the difference between a program that never steps outside and a program that is right.

## Part 5: One sentence, no Python

"Kannada is a Dravidian language spoken in". The panel rides with that sentence through a real language model, a small one with 134,515,008 numbers in it, from the scissors at the front to the guess at the back, all of it in Lean. At each station Zoya, the inspector, asks what is proved, what is tested, and against what.

## Part 6: Eleven papers, one page each

A big pile of eleven famous papers, and a small pile of eleven pages. For each paper somebody wrote the model in Lean, took the one property the idea stands or falls by, and proved it: a straight line from noise to a picture, time split in half, a molecule that can be turned. Then the harder question: is the page the paper, and why does it fit on a page at all?

## Part 7: The agent that has to stop

The sorcerer's apprentice knew the word for start and not the word for stop. An agent is a language model in a loop, and this one has a list on the door of what it may touch, a loop that walks down a number and has to end, and a tape that replays Monday on Tuesday. Trying to prove that it can't leave its folder is how a way out was found.

## Part 8: The play on the table

The last evening is supposed to be a holiday: a small Lean program called EleTts that turns a script into a radio show, with a proof that no line is ever lost, repeated or moved. Lakshmi would like to see such a script. There is one on the table.

From the ettuge pages "The Lean Stack": https://vwulf.github.io/ettuge/Essays/lean-stack and "Why the Lean Stack": https://vwulf.github.io/ettuge/FP/lean-stack-why
The panelists are fictional, and the voices are AI-generated with EleTts.

## ವಿವರ

### ಬಾಗ 1: ಕೂಡದ ಕಟ್ಟಲೆ

PyTorch ಒಂದು ಮಾದರಿಯನ್ನು ಎರಡು ಬಗೆಯಲ್ಲಿ ನಡೆಸಬಲ್ಲದು: ಒಂದೊಂದೇ ಸಾಲಾಗಿ, ಇಲ್ಲವೇ ಇಡಿಯಾಗಿ ತಿರುಗಿಸಿಕೊಂಡು. ಎರಡೂ ಒಂದೇ ಮಾರ್ನುಡಿ ಕೊಡಬೇಕು. ಕೊಡದ ಮೂರು ಎಡೆಗಳನ್ನು Ravi, Nikhil, Lakshmi ನೋಡುತ್ತಾರೆ, ಮಾದರಿಗಳನ್ನು ಪಳಗಿಸುವ Zoya Khan ಜೊತೆ: ಕಾಣೆಯಾದ ಒಂದು ಗಂಟೆ, ಸರಿಯಾಗಿ ಆರರಲ್ಲೊಂದು ಆಗಿರದ ಒಂದು ಆರರಲ್ಲೊಂದು, ಹತ್ತನೇ ಗೂಡಿಗೆ ಬಂದ ಚೀಟಿಯನ್ನು ಪಡೆದ ಆರು ಗೂಡುಗಳು. ಒರೆ ಏನು ಹೇಳಬಲ್ಲದು, ನನ್ನಿಗೆಯ್ತ ಏನು ಹೇಳಬಲ್ಲದು, ಎರಡು code ಗಳ ನಡುವಿನ ಎಡೆಯನ್ನು ನೋಡಿಕೊಳ್ಳುವವರು ಯಾರು?

### ಬಾಗ 2: ಎಲ್ಲರ ಹದಿಯೂ ಸರಿ

Rhine ಹೊಳೆಯ ಮೇಲಿನ ಒಂದು ಸೇತುವೆಯ ಎರಡು ಅರ್ದಗಳೂ ಸರಿಯಾಗಿದ್ದವು. ನಡುವೆ ಅಯ್ವತ್ನಾಲ್ಕು centimetre ಮೆಟ್ಟಿಲು ಉಳಿಯಿತು, ಒಂದು ಕಳೆಯುವ ಗುರುತಿನಿಂದ. ತಿರುಗಿಸುಕಗಳನ್ನು ಬರೆಯುವ Arvind, graphics card ನ ಕಿರುಗೆಯ್ಕಗಳನ್ನು ಬರೆಯುವ Tara ತಮ್ಮ ತಮ್ಮ ಹದಿಯ ಪರ ಮಾತಾಡಲು ಬರುತ್ತಾರೆ. ಯಾರೂ ಅವರ ಹದಿಯನ್ನು ತಪ್ಪು ಅನ್ನುವುದಿಲ್ಲ. ತೊಡಕು ಇರುವುದು ಸೇರುವೆಗಳಲ್ಲಿ. ಸೇತುವೆಯ ನಡುವನ್ನು ನೋಡಿಕೊಳ್ಳಲು ಬೇಕಾದದ್ದು ಒಂದೇ ನುಡಿಯಾ, ಒಂದೇ ಹುರುಳಾ? ಜೊತೆಗೆ ಜೋಡಣೆಯರಿಮೆ, ಚುಕ್ಕೆ ಮತ್ತು ಅಂಬುಗಳಲ್ಲಿ.

### ಬಾಗ 3: JAX ಟಿಪ್ಪಣಿ ಬರೆದುಕೊಳ್ಳುತ್ತೆ

ಒಲೆಯನ್ನೇ ಹಚ್ಚದ ಒಬ್ಬ ಅಡುಗೆಯವನು. ಅಡುಗೆಮನೆಯಲ್ಲಿ ಒಂದು ಸುತ್ತು ಹಾಕಿ ಎಲ್ಲವನ್ನೂ ಕಿರುಹೊತ್ತಗೆಯಲ್ಲಿ ಬರೆದುಕೊಳ್ಳುತ್ತಾನೆ. ಆಮೇಲೆ ಬಳಸುವುದು ಆ ಕಿರುಹೊತ್ತಗೆಯನ್ನು ಮಾತ್ರ. ಅವನ ಹೆಸರು JAX. ಮೂರು ಸಲ ಕರೆದರೂ ಒಂದೇ ಸಲ ನಮಸ್ಕಾರ ಹೇಳುವುದು ಯಾಕೆ, Lean ನಲ್ಲಿ ಒಂದೇ ಸಲ ಬರೆದ ದಿಮ್ಮಿ ತನ್ನ ಟಿಪ್ಪಣಿಯನ್ನು ತಾನೇ ಬರೆಯುವುದು ಹೇಗೆ, ಆ ಟಿಪ್ಪಣಿಯ ಬಗ್ಗೆ ನನ್ನಿಗೆಯ್ದಿರುವುದು ಏನು, ತಿರುಗಿಸುಕದ ಬಾಗಿಲಲ್ಲಿ ಆ ನನ್ನಿಗೆಯ್ತ ನಿಲ್ಲುವುದು ಎಲ್ಲಿ?

### ಬಾಗ 4: Triton, ಮತ್ತೆ ನನ್ನಿಗೆಯ್ತ ಬಿಟ್ಟುಕೊಟ್ಟ ತಿಗಣೆ

ಕಳೆ ಅಯ್ದು, ಕಳೆ ಮೂರು, ಕಳೆ ಎರಡು. ಎಲ್ಲಕ್ಕಿಂತ ದೊಡ್ಡದು ಯಾವುದು? ಹಮ್ಮುಗೆ ಸೊನ್ನೆ ಅಂದಿತು. ಅದರ ಜೊತೆ ಒಂದು ನನ್ನಿಗೆಯ್ತವೂ ಇತ್ತು, ಅದರ ಒಂದೊಂದು ಪದವೂ ದಿಟ. graphics card ನ ಮೇಲೆ ಸಾವಿರ ಹಾಸುಗರು ನೆಲ ಹಾಸುತ್ತಾರೆ, ಕೊನೆಯವರ ಹಂಚು ಅಂಚಿನಿಂದ ಹೊರಗೆ ಚಾಚುತ್ತೆ. ಎಂದೂ ಹೊರಗೆ ಕಾಲಿಡದ ಹಮ್ಮುಗೆಗೂ ಸರಿಯಾದ ಹಮ್ಮುಗೆಗೂ ಇರುವ ಬೇರೆತನ ಏನು ಅಂತ ಕೂಟಕ್ಕೆ ತಿಳಿಯುತ್ತೆ.

### ಬಾಗ 5: ಒಂದು ಸೊಲ್ಲು, Python ಇಲ್ಲ

ಕನ್ನಡದ ಬಗ್ಗೆ ಅರ್ದಕ್ಕೆ ನಿಂತ ಒಂದು ಇಂಗ್ಲಿಶ್ ಸೊಲ್ಲು. ಕೂಟ ಆ ಸೊಲ್ಲಿನ ಜೊತೆ ಒಂದು ದಿಟವಾದ ನುಡಿಮಾದರಿಯ ಒಳಗೆ ಹೋಗುತ್ತೆ, ಮುಂದಿನ ಕತ್ತರಿಯಿಂದ ಹಿಂದಿನ ಊಹೆಯವರೆಗೂ. ಎಲ್ಲವೂ Lean ನಲ್ಲಿ. ಒಂದೊಂದು ನಿಲ್ದಾಣದಲ್ಲೂ Zoya ಕೇಳುತ್ತಾರೆ: ನನ್ನಿಗೆಯ್ದಿರುವುದು ಯಾವುದು, ಒರೆಗೆ ಹಚ್ಚಿರುವುದು ಯಾವುದು, ಯಾವುದರ ಎದುರು?

### ಬಾಗ 6: ಹನ್ನೊಂದು ಅರಿಮೆಬರಹ, ಒಂದೊಂದಕ್ಕೆ ಒಂದು ಹಾಳೆ

ಹನ್ನೊಂದು ಹೆಸರಾಂತ ಅರಿಮೆಬರಹಗಳ ಒಂದು ದೊಡ್ಡ ರಾಶಿ, ಹನ್ನೊಂದು ಹಾಳೆಗಳ ಒಂದು ಸಣ್ಣ ರಾಶಿ. ಒಂದೊಂದು ಬರಹದ ಮಾದರಿಯನ್ನೂ Lean ನಲ್ಲಿ ಬರೆದು, ಅದರ ಹೊಳಹು ನಿಲ್ಲಲು ಬೇಕಾದ ಒಂದು ಗುಣವನ್ನು ನನ್ನಿಗೆಯ್ದಿದ್ದಾರೆ: ಗದ್ದಲದಿಂದ ತಿಟ್ಟಕ್ಕೆ ಒಂದು ನೇರ ಗೆರೆ, ಅರ್ದ ಮಾಡಬಲ್ಲ ಹೊತ್ತು, ತಿರುಗಿಸಬಲ್ಲ ಅಣುಕೂಟ. ಆಮೇಲೆ ಕಶ್ಟದ ಕೇಳ್ವಿ: ಆ ಹಾಳೆಯೇ ಅರಿಮೆಬರಹನಾ? ಅದು ಒಂದು ಹಾಳೆಯಲ್ಲಿ ಹಿಡಿಯುವುದಾದರೂ ಯಾಕೆ?

### ಬಾಗ 7: ನಿಲ್ಲಲೇಬೇಕಾದ ಗೆಯ್ಯಾಳು

ಪೊರಕೆಯನ್ನು ಎಬ್ಬಿಸುವ ಪದ ಗೊತ್ತಿತ್ತು, ನಿಲ್ಲಿಸುವ ಪದ ಗೊತ್ತಿರಲಿಲ್ಲ. ಗೆಯ್ಯಾಳು ಅಂದರೆ ಸುತ್ತಿನಲ್ಲಿ ಇಟ್ಟ ಒಂದು ನುಡಿಮಾದರಿ. ಈ ಗೆಯ್ಯಾಳಿನ ಬಾಗಿಲ ಮೇಲೆ ಅದು ಏನೇನು ಮುಟ್ಟಬಹುದು ಅನ್ನುವ ಪಟ್ಟಿ ಇದೆ, ಒಂದು ಎಣಿಕೆಯ ಮೇಲೆ ಇಳಿಯುತ್ತಾ ನಿಲ್ಲಲೇಬೇಕಾದ ಸುತ್ತು ಇದೆ, ಸೋಮವಾರವನ್ನು ಮಂಗಳವಾರ ತಿರುಗಿ ಆಡಿಸುವ ಸುರುಳಿ ಇದೆ. ಅದು ತನ್ನ ಕಡತಕೋಣೆಯಿಂದ ಹೊರಗೆ ಹೋಗಲಾರದು ಅಂತ ನನ್ನಿಗೆಯ್ಯಲು ಹೋದಾಗಲೇ ಒಂದು ಹೊರದಾರಿ ಸಿಕ್ಕಿತು.

### ಬಾಗ 8: ಮೇಜಿನ ಮೇಲಿನ ನಾಟಕ

ಕೊನೆಯ ಸಂಜೆ ರಜೆಯ ಹಾಗೆ ಇರಬೇಕಿತ್ತು: ಆಡುಬರಹವನ್ನು radio ಕಾರ್ಯಕ್ರಮ ಮಾಡುವ EleTts ಅನ್ನುವ ಒಂದು ಸಣ್ಣ Lean ಹಮ್ಮುಗೆ. ಒಂದು ಸಾಲೂ ಕಳೆದುಹೋಗುವುದಿಲ್ಲ, ಎರಡು ಸಲ ಬರುವುದಿಲ್ಲ, ಎಡೆ ಬದಲಾಗುವುದಿಲ್ಲ ಅಂತ ಅದರ ಬಗ್ಗೆ ನನ್ನಿಗೆಯ್ತ ಇದೆ. ಅಂತಹ ಒಂದು ಆಡುಬರಹವನ್ನು ನೋಡಬೇಕು ಅಂತ Lakshmi ಗೆ ಆಸೆ. ಮೇಜಿನ ಮೇಲೆ ಒಂದು ಇದೆ.

ಎತ್ತುಗೆ (ettuge) ತಾಣದ ಬರಹಗಳು "The Lean Stack": https://vwulf.github.io/ettuge/Essays/lean-stack ಮತ್ತು "Why the Lean Stack": https://vwulf.github.io/ettuge/FP/lean-stack-why
ಮಾತುಗಾರರು ಕಲ್ಪಿತರು. ದನಿಗಳನ್ನು EleTts ಬಳಸಿ AI ಯಿಂದ ಮಾಡಲಾಗಿದೆ.

## Notes

- Words coined for the Kannada scripts are on [Podcast Scripts](https://vwulf.github.io/ettuge/kannaDa/wordcoining/podcasts).
- How the facts in the scripts were checked, with programs to run them again: [checks](https://github.com/vwulf/ettuge/blob/master/src/main/podcasts/lean-stack/checks/README.md). It gives away the end of the series.
