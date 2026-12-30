# lmproof-search: finding the passage that answers a question

A small language model knows few facts, but it can read. Handed the right passage, a
1.7B model answers 77 to 87% of questions about this site, and without it 5 to 7%
([`retrieval-test`](../../python/retrieval-test)). This package finds the passage.

| Step | What it does | Where |
|---|---|---|
| Pages to passages | plain paragraphs of 45 to 170 words | `LMProofSearch.Pages` |
| By words | BM25, the best 100 | `Ele.Keywords.OnDisk` |
| By meaning | an encoder turns each passage into 384 numbers once; the 100 closest to the question's | `LMProof.MiniLM.embed`, `Ele.Vectors`, `Ele.OnDisk` |
| Joined | the best 20 by their places in both lists | `Ele.Nearest.fuse` |
| Re-read | a second small model reads the question beside each of the 20 and puts them in order | `LMProof.MiniLM.judge` |
| Read twice | a third, trained to find answers, reads the best five again; both scores decide | `LMProof.MiniLM.margin`, `Store.readTwice` |

Everything runs in Lean on a CPU, with the inner loops of the three models in
[`lmproof-kv`](../lmproof-kv)'s C. The search itself is [Ele](../ele)'s and knows
nothing about texts.

    ../lmproof/scripts/fetch-minilm.sh      # the three models, 315 MB
    lake build
    .lake/build/bin/lmproof-search index STORE page.md …
    .lake/build/bin/lmproof-search ask STORE "Which historian found …?"      # the best passages
    .lake/build/bin/lmproof-search reply STORE "Which historian found …?"    # an answer and its source

## What is exact

`Store.byWords` and `Store.byMeaning` compare the question with every passage and return
the true best, which is proved about the code that runs (`Ele.Vectors.nearest_best`,
`Ele.Keywords.search_best`). Vectors and words stay on the disk, and searching them there is
proved to give the same lists (`Ele.Vectors.Layout.runMemory_skipping`,
`Ele.Keywords.runMemory_search`). There is one right answer (`Ele.Nearest.best_unique`), so a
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

1. The best passage must score 5 or more with the two readers
   ([below](#a-second-reader)). If not, nothing fits, and the model is not asked.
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

### What it does on held-back questions, with the re-reader alone

This was measured before there was a second reader. The least score, 4, was chosen on 200 tuning questions from Wikipedia, for the most right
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
  serves both kinds.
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

### A second reader

A question asked in other words than its passage gets a low score from the re-reader, so most
of those were refused. To find a better judge without looking at the held-back questions,
Claude put 79 of the Wikipedia tuning questions in other words
([`reworded.txt`](../../python/retrieval-test/reworded.txt)). They share 26% of their words
with their passage, against 75% before. How often each model puts the right passage first of
the 20 found (for the reworded ones it is among them for 76%), and how often it cites the
right one if it may cite a wrong one for 1 in 10 when the right one is taken out (first
wording):

| Model | Weights | Time | First, first wording | First, reworded | Cites, first wording | Cites, reworded |
|---|---|---|---|---|---|---|
| ms-marco-MiniLM-L6 (the re-reader) | 23M | 1 | 89% | 41% | 58% | 3% |
| ms-marco-MiniLM-L12 | 33M | 2 | 95% | 43% | 58% | 5% |
| mxbai-rerank-xsmall | 71M | 5 | 89% | 51% | 65% | 10% |
| mxbai-rerank-base | 184M | 19 | 90% | 58% | 44% | 15% |
| bge-reranker-base | 278M | 5 | 59% | 38% | 6% | 4% |
| gte-reranker-modernbert-base | 150M | 10 | 92% | 58% | 72% | 13% |
| minilm-uncased-squad2 (finds answers) | 33M | 2 | 81% | 47% | 33% | 3% |
| roberta-base-squad2 (finds answers) | 124M | 5 | 87% | 57% | 56% | 14% |
| **the pair: the re-reader, and minilm-uncased-squad2 on its best five** | 56M | 1.5 | 96% | 54% | 78% | 11% |

* **A larger re-reader helps, but costs 5 to 19 times the time.**
* **Two small models that were trained for different things do nearly as well.** The re-reader
  learned from what people click on. minilm-uncased-squad2 learned to point at an answer's
  words, or at nothing. The first's score plus a quarter of the second's margin puts the right
  passage first for 96% and 54%, and it cites about as many as the best large model does.
* The second only has to read the first's best five. Reading all 20 changes nothing.
* Training the small re-reader further on this machine did not help. After 15 minutes on
  8,000 questions, right passage against near misses, it put the right passage first for 28%
  of the reworded questions. After 15 more on passages in other words, starting afresh, for
  30%. Longer training, or learning from the large one's scores, was not tried.

With the pair, `reply` needs a score of 5: on the tuning questions it then cites no more
passages when the right one is out than the re-reader alone did from 4. On the held-back ones,
the best passage:

| Questions | | Right one cited | A wrong one | Right one taken out: cites another |
|---|---|---|---|---|
| Wikipedia (199) | re-reader alone, 4 | 61% | 3% | 12% |
| | the pair, 5 | **69%** | 4% | 10% |
| | the pair, 4.25 | 75% | 5% | 13% |
| ettuge, page's wording (60) | re-reader alone, 4 | 90% | 0% | 7% |
| | the pair, 5 | **93%** | 0% | 2% |
| | the pair, 4.25 | 95% | 0% | 3% |
| ettuge, reworded (60) | re-reader alone, 4 | 13% | 0% | 2% |
| | the pair, 5 | **20%** | 2% | 2% |
| | the pair, 4.25 | 25% | 3% | 3% |

And what 1.7B then answers:

| Questions | | In the store: right | wrong | nothing | Taken out: answers anyway | Of its answers, right |
|---|---|---|---|---|---|---|
| Wikipedia (99) | re-reader alone, 4 | 48% | 13% | 38% | 11% | 67% |
| | the pair, 5 | **55%** | 16% | 29% | 13% | 66% |
| | the pair, 4.25 | 59% | 16% | 25% | 17% | 65% |
| ettuge, page's wording (60) | re-reader alone, 4 | 75% | 5% | 20% | 10% | 89% |
| | the pair, 5 | 75% | 7% | 18% | 8% | 89% |
| | the pair, 4.25 | 77% | 7% | 17% | 12% | 88% |
| ettuge, reworded (60) | re-reader alone, 4 | 8% | 5% | 87% | 2% | 5 of 9 |
| | the pair, 5 | **15%** | 7% | 78% | 7% | 11 of 17 |
| | the pair, 4.25 | 17% | 12% | 72% | 10% | 12 of 23 |

* **The gain is real but small.** On Wikipedia the pair cites the right passage 9 points more
  often (95% interval 4 to 14). On the reworded questions the gain, 7 points, is within what
  chance could do (−2 to 15), and most of them are still refused.
* Answers when nothing fits change by +2, −2 and +5 points, also within chance. None of 100
  trivia questions gets a citation.
* 4.25 was tried first, as it gave the most right passages less wrong ones on the tuning
  questions. With it 1.7B answered more often when nothing fits, so the score was then set by
  the stricter rule above. The rule uses only the tuning questions, but it was chosen after
  the held-back ones had been seen.
* A quarter of the reworded questions fail before any of this, because the right passage is
  not among the 20 found.

The passages here were scored in PyTorch in 16-bit floats. Lean, run on the 60 reworded
questions, puts the same passage first for all 60, with scores within 0.06.

### Rewording the question first

A question in other words might find its passage if a model rewords it before the search. 1.7B
wrote each question in other words, guessed a sentence that answers it, and listed words that
an answering text may have. Each was searched beside the question, and everything found was
joined by rank. *Found* is how often the right passage is among those to be read, *first* how
often the pair then puts it first, *cited* how often it scores 5 or more:

| Searched with | Tuning, reworded (79): found | first | cited | ettuge, reworded (60, held back): found | first | cited |
|---|---|---|---|---|---|---|
| the question alone, best 20 | 76% | 54% | 11% | 87% | 67% | 20% |
| and in other words | 87% | 58% | 13% | 88% | 65% | 20% |
| and a guessed answer | 90% | 58% | 13% | 85% | 65% | 20% |
| and likely words | 85% | 56% | 13% | 83% | 63% | 20% |
| and all three | 89% | 58% | 13% | 88% | 65% | 20% |
| the question alone, best 40 | 91% | 59% | 13% | 95% | 68% | 20% |

* **It does not help, so it was not built.** On the held-back questions nothing changes that
  can be told from chance. On the tuning ones more is found, but reading 40 passages instead
  of 20 finds as much without asking a model.
* **Nor would 40 help `reply`**, for about 5 s more a question: what it adds scores too low
  to be cited. The two readers' scores are what holds the reworded questions back, not the
  search.
* Asking 1.7B whether the best passage answers the question, and adding that to the score,
  gives at most a few points on the tuning questions, which could be chance.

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

For the second reader, `reread.py` scores passages with any of the models above and compares
them (`score`, `compare`, `pick`, `held`, `pair`; its first lines say how). `reword.py` does the
same for rewording the question.

`signals.py` collects the signals of the first table.

## Speed

On four cores of a cloud machine:

| | |
|---|---|
| Turning a passage into a vector | 0.2 s each, 4 minutes for the site's 1,097. Once: indexing again reads only new ones |
| Answering a question | 7.5 s, nearly all of it reading: 20 passages once (5 s), five of them twice |
| The exact search in it | 1 ms for 1,000 passages |

So for a collection of this size a faster index would save nothing that anyone would notice.

### Larger collections

The vectors are not loaded. Each search reads them from the disk, a megabyte at a time on
all cores, and keeps nothing. On a million random rows (768 MB) on the same machine
(`lmproof-search time DIR 1000000`):

| | A question | Memory beside the program's own 75 MB |
|---|---|---|
| In memory, one core | 0.32 s | the table, 768 MB (twice that while it loads) |
| On the disk, through the system's cache | 0.06 s | 15 MB |
| On the disk, past the cache | 1.1 s | 15 MB |

Past the cache the search is as fast as the drive: reading the file and doing nothing with it
also took 1.1 s. This cloud drive gave 0.7 GB/s that day and 2.3 GB/s a few hours before.

The sum in each dot product runs in C (`ele_dot.c` in Ele). In plain Lean the search in memory
took 2.8 s.

### Texts and words

The passages' texts and the keyword index are on the disk too. The index has, for each word,
the passages that hold it, and a search reads those of the question's words. Before, every
passage's words were in memory and each search looked at all of them. With 100 of SQuAD's
questions, for the best 100 (`lmproof-search time-store STORE QUESTIONS.json memory`):

| | 224,482 passages | 1,000,000 passages |
|---|---|---|
| Memory with texts and words in memory, as before | 2,268 MB | 4,860 MB |
| **Memory with both on the disk** | 200 MB | **334 MB** |
| Keyword search before, one core | 500 ms | 1,200 ms |
| **Keyword search now, four cores** | 8 ms | **27 ms** |
| the same past the system's cache | 15 ms | 33 ms |
| Reading the best 20 texts | 0.1 ms | 0.1 ms |

* Memory is the highest that the program reached, with its own 75 MB. What still grows with the
  collection is the vectors' rough copy, 198 bytes a passage.
* The passages are Simple English Wikipedia's: the 224,482 that come with vectors in a public
  collection, and then more of its paragraphs, half as long, up to a million.
* Writing the texts and words of a million passages took 90 s and 495 MB of memory. The encoder,
  at 0.2 s a passage, takes far longer than that.
* A store that was made before has to be indexed again, vectors included.

### Skipping rows

The file holds a second, rough copy of each row, at 4 bits a number. It is loaded, 198 bytes a
row, and says how much the row can score at most. Rows that cannot be among the best are not
read (`Ele.Rough`). The answer is the same list, and that is proved
(`Layout.runMemory_skipping`). On 324,482 real passages of Wikipedia (249 MB, and 64 MB for the
copies), with 20 of SQuAD's questions, on the same four cores
(`lmproof-search time-table TABLE QUESTIONS`):

| | Rows read | Past the cache: every row | skipping | Through the cache: every row | skipping |
|---|---|---|---|---|---|
| The best 1 | 14 | 102 ms | **15 ms** | 18 ms | 12 ms |
| The best 10 | 173 | 102 ms | **22 ms** | 19 ms | 16 ms |
| The best 100 | 1,403 | 137 ms | **99 ms** | 56 ms | 39 ms |

* The drive gave 2.4 GB/s in this test, which favours reading everything. It also allows only
  about 17,000 separate reads a second, and that is most of the time for the best 100.
* With the table in the system's cache there is little to save: the rough score costs nearly as
  much arithmetic as the exact one.
* Making the copies takes about 25 s for a million rows, once.
* How much can be skipped depends on the vectors. Random ones, which are not alike in any
  way, are the hard case: of a million, 7,366 were read for the best 100, which took as
  long as reading them all (0.4 s). For the best 10 it was 0.12 s instead of 0.3 s.
* For more than a sixteenth of the rows, every row is read. A store made before this has no
  copies, and is searched as before.

### Why 4 bits


Published vector stores keep a small copy of each row in memory and read only the promising
rows in full. Most accept that a right answer is missed now and then. To stay exact, a copy has
to say how large a row's score could be at most. This was measured first
([`skip.py`](../../python/retrieval-test/skip.py)): the share of rows that would still have to
be read, for 200 of SQuAD's questions among 100,000 passages of Wikipedia:

| Small copy of a row | Memory for a million | For the best 1 | 10 | 100 |
|---|---|---|---|---|
| 1 bit a number | 56 MB | 45% | 97% | 100% |
| 2 bits | 104 MB | 1.1% | 13% | 54% |
| 3 bits | 152 MB | 0.04% | 0.7% | 5.5% |
| **4 bits** | 200 MB | 0.01% | 0.1% | **0.9%** |
| 8 bits | 392 MB | under 0.01% | 0.01% | 0.1% |
| the 128 directions in which the rows differ most | 258 MB | 0.2% | 2.3% | 15% |
| groups of rows, and each row's angle to its group's centre | 4 MB | 98% | 100% | 100% |
| 1 bit, RaBitQ's bound, which holds with high probability | 56 MB | 0.01% | 0.1% | 0.7% |

* **With 4 bits a number, 99% of the rows can be skipped with certainty**, also for the best
  100, which `joined` asks for. The copy takes a quarter of the table's memory.
* With 1 bit, certainty is worth nothing. RaBitQ's bound skips as much as 4 bits do, and lost
  0.6 to 1% of the right answers here.
* Among 10,000 passages less can be skipped: 4 bits then leave 8% for the best 100.

These bounds were computed in 32-bit floats, and the share counts only the rows that a search
which knew the answer's lowest score would read. The search above has to find that score first.

## Not done

* Most reworded questions are still refused, because the readers score their passages too low.
  What is left to try is a better reader: hours of training instead of minutes.
* Answers that need more than one passage, and models that ask for a search themselves.
* Fine-tuning any of the models on these pages.
* Other languages: all three models were trained on English.
