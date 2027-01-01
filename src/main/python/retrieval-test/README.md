# Does the right passage help a small model?

Roadmap 10, phase 1. Before building a vector store in Ele, this checks that small models can
use what it would find. SmolLM2-Instruct at 135M, 360M and 1.7B answers 319 questions, with no
passage, with the right one handed over, and with what keyword search finds.

**It does help, at every size.** Share of questions answered:

| Questions | Model | No passage | Wrong passage | Right passage |
|---|---|---|---|---|
| Wikipedia (199) | 135M | 5% | 4% | 51% |
| | 360M | 7% | 6% | 61% |
| | 1.7B | 12% | 9% | 77% |
| ettuge's pages (60) | 135M | 3% | 5% | 58% |
| | 360M | 7% | 2% | 70% |
| | 1.7B | 7% | 5% | 87% |
| the same 60, reworded | 135M | 3% | 0% | 38% |
| | 360M | 0% | 2% | 58% |
| | 1.7B | 5% | 3% | 77% |

The same experiment was later done again with no Python, in [Lean on Apple's MLX](../../lean/retrieval-test). The result is
the same. One hint below did not hold: on the reworded questions, putting the best passage last does not help 135M.

The smallest gain, 135M on the reworded questions, is 35 points, with a 95% interval of 22 to 48.
Larger models gain more, not less.

## The search is the weak part when the wording differs

The same questions with what keyword search (BM25) finds, among 2,067 Wikipedia passages or
1,097 paragraphs of this site:

| Questions | Search has it first / in five | Model | Right passage | First hit | First five |
|---|---|---|---|---|---|
| Wikipedia | 78% / 94% | 135M | 51% | 40% | 33% |
| | | 360M | 61% | 51% | 50% |
| | | 1.7B (99 of them) | 75% | 65% | 66% |
| ettuge | 90% / 100% | 135M | 58% | 55% | 27% |
| | | 360M | 70% | 67% | 58% |
| | | 1.7B | 87% | 80% | 88% |
| reworded | 35% / 62% | 135M | 38% | 13% | 7% |
| | | 360M | 58% | 22% | 25% |
| | | 1.7B | 77% | 32% | 50% |

* **Searching by meaning is what phase 2 has to add.** On questions in the page's own words
  keyword search is nearly enough. Reworded, it puts the right passage first for only 35%, and
  the 1.7B model falls from 77% to 32%.
* **How many passages to hand over depends on the model.** The 135M model does worse with five
  than with one. The 1.7B model does as well or better with five.
* Putting the best of the five last instead of first made no clear difference for 360M. For 135M
  it may help a little (7% to 17% on the reworded questions, 27% to 38% on the plain ones). It
  was not tried for 1.7B.

Phase 2 built that search, in Lean: [`lmproof-search`](../../lean/lmproof-search). On the
reworded questions it has the right passage first for 57%, and 1.7B with that one passage
answers 50%. `run.py --found` and `found.py` are the scripts for it. Phase 4, also there, has the
program say that nothing fits; its scripts are `more_items.py`, `signals.py`, `in_use.py` and
`serve.py`.

## What a model adds over no model

Taking the sentence of the right passage that shares the most words with the question, with no
model at all, holds the answer for 81% (Wikipedia), 82% (ettuge) and 47% (reworded). So:

* 135M and 360M do worse than that on questions in the page's words. A random stretch of 32
  tokens already holds the answer for 26%, 35% and 35%, so part of what 135M scores is copying,
  and on reworded questions (38%) it is hardly above chance.
* 1.7B is about level on questions in the page's words, and well ahead on reworded ones (77%
  against 47%). It is the size at which a model clearly earns its place.

## How it was done

* Wikipedia questions: SQuAD v1.1's validation set, spread evenly over its 48 articles, keeping
  those with an answer of at most three words. Some only make sense beside their passage, which
  lowers the score without one. One question that holds its own answer is left out.
* ettuge questions: `questions.txt`, written by Claude from the pages, 60 facts in two wordings.
  These pages are newer than the models. The questions were not reviewed by a person.
* Wrong passage: the closest one by keyword that does not hold the answer.
* An answer counts if it holds an accepted answer as whole words, in at most 32 tokens. Of 60
  scored answers read by hand, one was right by luck, and a few right ones were marked wrong
  ("the lungs" for "lung").
* Greedy decoding, one prompt, fixed before the runs. Weights in bfloat16. In 32-bit floats 135M
  scores within 2 points of the table, though a third of its answers are worded differently.
* Not tested: base models, fine-tuning, or saying that nothing fits (phase 4). Given a
  wrong passage the models almost always answer anyway: a word search finds about 11 of 957
  answers that say the text does not have it. The prompt did not invite them to.

## Running it

Needs torch, transformers, jinja2 and pyarrow. Model revisions: 135M `12fd25f7`, 360M
`a10cc151`, 1.7B `31b70e2e` of `HuggingFaceTB/SmolLM2-*-Instruct`.

    curl -L -o squad.parquet https://huggingface.co/datasets/rajpurkar/squad/resolve/main/plain_text/validation-00000-of-00001.parquet
    python3 items.py squad.parquet        # writes items.json (SQuAD's text is not in this repository)
    python3 baseline.py MODEL_DIR
    python3 run.py MODEL_DIR out-a.jsonl none,right,wrong
    python3 run.py MODEL_DIR out-b.jsonl top1
    python3 run.py MODEL_DIR out-c.jsonl top5,rev5,five   # add --half for the 1.7B
    python3 table.py 135M=out-a.jsonl,out-b.jsonl,out-c.jsonl

The parquet file used has SHA-256 `8c6646d3…f69f7`. `items.py` reads the site's pages, so editing
them can change the ettuge passages. The 1.7B model takes about 16 minutes for the first run on
4 cores, and 40 for the last.

`reworded.txt` has 79 of the Wikipedia tuning questions in other words, written by Claude, and
`skip.py` measures how many rows of a vector table a search could skip and still be sure of its
answer; the result is in [`lmproof-search`](../../lean/lmproof-search#larger-collections).

`reread.py` compares models that judge whether a passage answers a question. `reword.py` has a
model reword the question before the search, which did not help. The results are in
[`lmproof-search`](../../lean/lmproof-search#a-second-reader).

`bigger.py` asks all these questions again among 972,535 passages, most of them Wikipedia's. The
result is in [`lmproof-search`](../../lean/lmproof-search#among-a-million-passages), and its first
lines say how to run it. It needs pyarrow, torch and transformers, `items.json` and `extra.json`
(`more_items.py`), and the first four files of
[this data set](https://huggingface.co/datasets/maloyan/wikipedia-22-12-en-embeddings-all-MiniLM-L6-v2),
whose SHA-256 begin with `2747e17b`, `911401e7`, `29ba0843` and `78048e63`. The site's pages have
changed since the questions were written, so `items.py` and `bigger.py collect` stop on them. Take the
pages of that day: `git worktree add DIR de0e2648`, with this folder's scripts copied in.
