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
    .lake/build/bin/lmproof-search ask STORE "Which historian found …?"      # the best passages
    .lake/build/bin/lmproof-search reply STORE "Which historian found …?"    # an answer and its source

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

## Answering, with a source, or saying that nothing fits

`reply` hands the best passage to a language model and prints the answer with the sentence
it is from, or that nothing in the store answers the question. The rules around the model
are Ele's [`EleAi.Lookup`](../ele/EleAi/Lookup.lean):

1. The best passage must score 4 or more with the re-reader. If not, nothing fits, and the
   model is not asked.
2. At least half of the words that the answer adds to the question must be in the passage.
   If not, nothing fits either.

A citation cannot be made without its proofs: the passage is one that the search found, and
the quote stands in it letter for letter.

### Why the language model does not decide

On 100 Wikipedia questions set aside for tuning, each asked with its passage in the store
and again with it taken out, and 50 trivia questions that no passage answers. How well each
signal tells the right passage from the closest wrong one (50% is guessing):

| Signal | 135M | 360M | 1.7B |
|---|---|---|---|
| The re-reader's score (the same for all) | 88% | 88% | 88% |
| Asked "does the text answer the question?", how likely it finds *yes* | 54% | 53% | 77% |
| How likely it found the least likely word of its answer | 63% | 74% | 77% |

* **The re-reader, with 23 million weights, judges better than any of the three.** Adding the
  model's own two signals to its score raises 87% to 89% at best, so they are not used.
* Told that it may reply "not in the text", 1.7B does so for 42% of the wrong passages and
  also for 22% of the right ones. 360M does so for 16% of both, 135M for hardly any.
* **Nor does a model know what it knows.** Asked whether it knows an answer for certain, 360M
  says yes to all 150 questions, and 14 of its answers are right. 1.7B says yes to 32, and is
  right on 15. So `reply` always looks first. `replies --memory` adds what the model says
  unaided when nothing fits, marked as having no source.

### What it does on held-back questions

The least score, 4, was chosen on 200 tuning questions from Wikipedia, for the most right
passages less wrong ones, before the questions below were scored. Each was asked twice,
with its passage in the store and with it taken out, so that half of them have no answer
there. *Right* means that the answer holds an accepted one and so does the cited passage.

| Questions | Model | Rule | In the store: right | wrong | nothing | Taken out: answers anyway | Of its answers, right |
|---|---|---|---|---|---|---|---|
| Wikipedia (99) | 1.7B | none | 69% | 31% | 0% | 100% | 36% |
| | | score 4 | 48% | 13% | 38% | 11% | **67%** |
| ettuge, page's wording (60) | 1.7B | none | 82% | 18% | 0% | 100% | 46% |
| | | score 4 | 75% | 5% | 20% | 10% | **89%** |
| ettuge, reworded (60) | 1.7B | none | 52% | 48% | 0% | 100% | 30% |
| | | score 4 | 8% | 5% | 87% | 2% | 56% (5 of 9) |
| | | score 0 | 30% | 23% | 47% | 25% | 45% |

* **Where nothing fits it now says so for 89 to 98% of the questions**, against none before,
  and none of the 100 trivia questions got a citation.
* **The price is in the reworded questions.** The re-reader gives the right passage a lower
  score when the words differ, so a score that suits Wikipedia's questions refuses most of
  them. A lower one (`replies --least`) answers more and is wrong more often. No single score
  serves both kinds, and this is the next thing to improve.
* The rule about words catches less: of the 152 questions with a high enough score, it
  refused 17 answers of 1.7B, 14 of them wrong.
* Of 1.7B's 101 right answers with a source, the quoted sentence itself holds the answer for 99.
* Of the 34 answers counted wrong, 33 lack an accepted wording, and read by hand about 8 of
  those are right ("New York" for "New York City"), so the last column is a little low.

The smaller models, with score 4 (right in the store / answers anyway when taken out / of its
answers, right):

| Questions | 135M | 360M | 1.7B |
|---|---|---|---|
| Wikipedia | 29% / 11% / 44% | 44% / 12% / 60% | 48% / 11% / 67% |
| ettuge, page's wording | 47% / 8% / 60% | 60% / 10% / 82% | 75% / 10% / 89% |
| ettuge, reworded | 5% / 2% / 4 of 6 | 8% / 2% / 6 of 9 | 8% / 2% / 5 of 9 |
| the same three unaided, right | 5%, 3%, 3% | 7%, 7%, 0% | 12%, 7%, 5% |

So the smallest model with the store beats the largest without it on the first two sets. On
the reworded one, with score 4, no difference can be told.

### Against reading everything

λ-RLM ([`EleRlm`](../ele)) splits a document, asks about each piece and joins the answers. To
compare, each reworded question got the passages of its own page to read in full, 10,000
characters on average. That is a head start, as the lookup has to find the page too. Share
answered right, always answering:

| | Reads for a question | Calls | 135M | 360M | 1.7B |
|---|---|---|---|---|---|
| Lookup, no least score | 200 tokens, after a 5 s search | 1 | 22% | 40% | **52%** |
| The whole page at once | 2,700 tokens | 1 | 7% | 20% | 50% |
| λ-RLM's tree with the same short prompt, pieces of 1,000 tokens | 3,100 tokens | 5.1 | 8% | 13% | 27% |
| λ-RLM as it is | 6,000 to 7,500 tokens | 2 to 3 | 0% | 0% | 5% (of 21) |

* Reading everything costs a small model more than a dozen times the tokens and does no
  better at any size. 1.7B does as well with the right page as with the lookup.
* λ-RLM's own instructions are written for larger models. These three do not follow them:
  135M and 360M report "not found" for nearly every page, and 1.7B, stopped after 21
  questions, gives answers such as "1". With the short prompt the tree works, but it loses
  answers when the pieces' answers are joined.
* This says nothing against λ-RLM for questions that need the whole document, such as a
  count or a summary, which a lookup cannot answer.

### To repeat it

In `src/main/python/retrieval-test`, after the steps above:

    python3 more_items.py squad.parquet trivia.parquet     # the tuning and trivia questions
    lmproof-search answer STORE questions-ettuge.json found.jsonl      # and questions-squad.json
    python3 in_use.py questions found.jsonl …
    python3 serve.py MODEL_DIR 8080 &
    export ELE_AI_BASE_URL=http://127.0.0.1:8080/v1
    lmproof-search replies --least -1000000000 replies-in.jsonl out.jsonl
    python3 in_use.py score 1.7B=out.jsonl

`signals.py` collects the signals of the first table.

## Speed

On four cores of a cloud machine:

| | |
|---|---|
| Turning a passage into a vector | 0.2 s each, 4 minutes for the site's 1,097. Once: indexing again reads only new ones |
| Answering a question | 5 s, nearly all of it re-reading 20 passages |
| The exact search in it | 2 ms for 1,000 passages, 120 ms for 50,000 (one core, `lmproof-search time`) |

So for a collection of this size a faster index would save nothing that anyone would notice.

## Not done

* One score that suits both plain and reworded questions: a re-reader trained on reworded
  ones, or a larger one.
* Answers that need more than one passage, and models that ask for a search themselves.
* Fine-tuning any of the models on these pages.
* Other languages: both models were trained on English.
