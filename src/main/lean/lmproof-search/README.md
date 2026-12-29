# lmproof-search: finding the passage that answers a question

A small language model knows few facts, but it can read. Handed the right passage, a
1.7B model answers 77 to 87% of questions about this site, and without it 5 to 7%
([`retrieval-test`](../../python/retrieval-test)). This package finds the passage.

| Step | What it does | Where |
|---|---|---|
| Pages to passages | plain paragraphs of 45 to 170 words | `LMProofSearch.Pages` |
| By words | BM25, the best 100 | `Ele.Keywords` |
| By meaning | an encoder turns each passage into 384 numbers once; the 100 closest to the question's | `LMProof.MiniLM.embed`, `Ele.Vectors` |
| Joined | the best 20 by their places in both lists | `Ele.Nearest.fuse` |
| Re-read | a second small model reads the question beside each of the 20 and puts them in order | `LMProof.MiniLM.judge` |

Everything runs in Lean on a CPU, with the inner loops of the two models in
[`lmproof-kv`](../lmproof-kv)'s C. The search itself is [Ele](../ele)'s and knows
nothing about texts.

    ../lmproof/scripts/fetch-minilm.sh      # both models, 182 MB
    lake build
    .lake/build/bin/lmproof-search index STORE page.md …
    .lake/build/bin/lmproof-search ask STORE "Which historian found …?"

## What is exact

`Store.byWords` and `Store.byMeaning` compare the question with every passage and return
the true best, which is proved about the code that runs (`Ele.Vectors.nearest_best`,
`Ele.Keywords.search_best`). There is one right answer (`Ele.Nearest.best_unique`), so a
faster index can be held to the same list.

The best by the encoder's numbers is not always the passage a person would pick. That
part is measured, below. So is the one rounding, to 16 bits a number: against 64-bit
floats, the first five changed for 1 question of 120.

## Does it find the right passage?

The 60 questions of the retrieval test, each in two wordings, among the site's 1,097
passages. How often the right passage comes first, and is among the first five:

| Search | First, page's wording | In five | First, reworded | In five |
|---|---|---|---|---|
| By words | 90% | 100% | 35% | 62% |
| By meaning | 55% | 73% | 28% | 63% |
| Joined | 75% | 93% | 48% | 73% |
| Re-read | 90% | 97% | **57%** | **80%** |

* **Search by meaning alone is no better than by words**, and worse when the question
  uses the page's own. It finds other passages, though, so the two together do better on
  reworded questions.
* **Re-reading makes the difference.** On reworded questions it puts the right passage
  first 22 points more often than keywords do (95% interval 10 to 33), and loses nothing
  that can be told apart from chance on the others.
* Most of that needs no vectors. Re-reading the best 20 by words alone gives 58% and 75%
  (in PyTorch). What the vectors add is a better 20 to choose from: the right passage is
  there for 87% of the reworded questions, against 77%.

The 199 Wikipedia questions of the same test (from SQuAD, among 2,067 passages) tell the
same story. Their writers had the passage in front of them, so keywords already do well:

| Search | First | In five |
|---|---|---|
| By words | 77% | 93% |
| By meaning | 59% | 84% |
| Joined | 76% | 93% |
| Re-read | **89%** | **97%** |

Re-reading is again the gain: 12 points more often first than keywords (95% interval 6 to 17).
No answers were written from these searches.

On the site's 60 questions, the share that a model then answers:

| Questions | Model | One passage, by words | One, re-read | Five, by words | Five, re-read | The right one |
|---|---|---|---|---|---|---|
| page's wording | 135M | 55% | 58% | 27% | 33% | 58% |
| | 360M | 67% | 70% | 58% | 53% | 70% |
| | 1.7B | 80% | 82% | 88% | 83% | 87% |
| reworded | 135M | 13% | 20% | 7% | 18% | 38% |
| | 360M | 22% | 42% | 25% | 35% | 58% |
| | 1.7B | 32% | 50% | 50% | 50% | 77% |

* **With one passage, the reworded questions gain 7, 20 and 18 points** (for 1.7B, 95%
  interval 7 to 30).
* With five, 1.7B gains nothing, although the right passage is among them more often
  (80% against 62%). So one well-chosen passage serves it as well as five by keyword, with a
  fifth of the reading, but not better.
* Even so, 1.7B stays 27 points below what it does with the right passage.

The questions were written by Claude and have not been checked by a person. The encoder
and the re-reader were chosen after trying some on these same questions, so expect a
little less on new ones. Among encoders of this kind (first, reworded, alone and joined):
bge-small 37% and 50%, gte-small 37% and 50%, e5-small 37% and 55%, multi-qa-MiniLM 28%
and 43%. The first three have twice the layers.

To repeat it, in `src/main/python/retrieval-test` after its own steps:

    lmproof-search answer STORE questions.json found.jsonl     # [{"id", "question"}, …] from items.json
    python3 found.py found.jsonl
    python3 run.py MODEL_DIR out.jsonl reread1,joined1 --found found.jsonl
    python3 run.py MODEL_DIR out.jsonl reread5 --found found.jsonl

## Speed

On four cores of a cloud machine:

| | |
|---|---|
| Turning a passage into a vector | 0.2 s each, 4 minutes for the site's 1,097. Once: indexing again reads only new ones |
| Answering a question | 5 s, nearly all of it re-reading 20 passages |
| The exact search in it | 2 ms for 1,000 passages, 120 ms for 50,000 (one core, `lmproof-search time`) |

So for a collection of this size a faster index would save nothing that anyone would notice.

## Not done

* Whether to look something up at all, naming the passage used, and saying that nothing
  fits (phase 4 of the roadmap).
* Fine-tuning any of the models on these pages.
* Other languages: both models were trained on English.
