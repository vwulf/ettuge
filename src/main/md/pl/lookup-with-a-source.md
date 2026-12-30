# Look It Up, or Say Nothing Fits

*Dec 29, 2026 · Vishwas*

> The code is in [`lmproof-search`](https://github.com/vwulf/ettuge/tree/de0e2648a974646089452445ddf5fa8b06f9591f/src/main/lean/lmproof-search), Ele's [`Nearest`](https://github.com/vwulf/ettuge/blob/de0e2648a974646089452445ddf5fa8b06f9591f/src/main/lean/ele/Ele/Nearest.lean), and EleAi's [`Lookup`](https://github.com/vwulf/ettuge/blob/de0e2648a974646089452445ddf5fa8b06f9591f/src/main/lean/ele/EleAi/Lookup.lean). The lookup and the exact search are also sections of the [EleAi](eleai-paper.pdf) and [Ele](ele-paper.pdf) papers (PDFs, draft). The numbers are those of these commits. This work is still moving, so later versions will differ.

## Summary {#summary}

A small model knows few facts, but it can read. Hand it the right passage and it answers well. Hand it the wrong one and it answers anyway.

**The problem** has three parts:

- Does a passage help a model that small at all?
- Can the right passage be found, on a CPU and in Lean?
- Can the program say where an answer is from, and say nothing when nothing fits?

**The approach.** First a quick test with the right passage handed over, before building anything. Then an exact search by words and by meaning, with a second small model that re-reads the best twenty. Then an answer type that cannot be built without a proof that its quotation stands in the passage.

**The result.** The right passage helps at every size, most of all the largest. Re-reading finds it far more often than keywords do when a question is reworded, 57% against 35%. With a least score, the program declines 89 to 98% of the questions that have no answer in its store. The price is that it also declines most of the reworded questions that do have one.

## 1. Does the right passage help? {#s1}

The [test](https://github.com/vwulf/ettuge/tree/2f4e2f3bbef9d86640b537bd080e723c6379fca9/src/main/python/retrieval-test) asks SmolLM2-Instruct 319 questions: 199 from Wikipedia, 60 about pages of this site, which are newer than the models, and the same 60 in other words. The share answered:

| Questions | Model | No passage | Wrong passage | Right passage |
| --- | --- | --- | --- | --- |
| Wikipedia | 135M | 5% | 4% | 51% |
| | 1.7B | 12% | 9% | 77% |
| this site | 135M | 3% | 5% | 58% |
| | 1.7B | 7% | 5% | 87% |
| this site, reworded | 135M | 3% | 0% | 38% |
| | 1.7B | 5% | 3% | 77% |

One caution: simply taking the sentence that shares the most words with the question already holds the answer for 81%, 82% and 47% of the three sets. Only the 1.7B model is clearly better than that, and only on the reworded questions. That is where a model earns its place.

## 2. Finding it {#s2}

The search runs in Lean. *By words* is BM25, the usual keyword score. *By meaning* turns each passage into 384 numbers once, with a small encoder, and takes the passages closest to the question's numbers. The two lists are joined, and a re-reader with 23 million weights reads the question beside each of the best twenty and orders them. How often the right one of the site's 1,097 passages comes first:

| Search | In the page's wording | Reworded |
| --- | --- | --- |
| by words | 90% | 35% |
| by meaning | 55% | 28% |
| joined | 75% | 48% |
| re-read | 90% | **57%** |

Search by meaning alone is no better than keywords. It finds *other* passages, though, so the two together give the re-reader a better twenty to choose from. The re-reading is what makes the difference. With it, the 1.7B model answers 50% of the reworded questions from one passage, up from 32%, and still far from the 77% it reaches with the right one.

**Proved**: both searches return the true best of all passages by their score, about the code that runs, and that list is unique. An approximate index would be faster, but at 1,000 passages the exact search takes 2 ms of a 5 second answer, so there is nothing to gain yet.

## 3. Checkpoint: an answer that carries its proof {#s3}

In `EleAi.Lookup`, a citation is a structure with four proofs in it:

```lean
structure Cite (r : Rule) (question : String) (found : List Found) where
  answer : String
  hit    : Found
  quote  : String
  isFound : hit ∈ found
  enough  : r.least ≤ hit.score
  backed  : r.Backed question answer hit.passage.text
  inText  : quote.toList <:+: hit.passage.text.toList
```

The passage is one that the search found, it scored high enough, it has at least half of the words that the answer adds to the question, and the quotation stands in it letter for letter. A program that prints a `Cite` can't have made its source up. The other replies are `nothing` and, only if asked for, what the model says from memory, marked as having no source.

It is also proved that, beyond what the search asks, the model is asked at most once, or twice if it may answer from memory, and not at all when no passage scores high enough.

None of this says that the answer is *right*. The proofs are about the source, and the rest is measured.

## 4. Who decides that nothing fits? {#s4}

Not the language model. On questions set aside for tuning, each signal was asked to tell the right passage from the closest wrong one, where 50% is guessing:

| Signal | 135M | 360M | 1.7B |
| --- | --- | --- | --- |
| the re-reader's score | 88% | 88% | 88% |
| the model, asked whether the text answers the question | 54% | 53% | 77% |
| how sure the model was of its answer | 63% | 74% | 77% |

Asked whether it knows an answer for certain, the 360M model says yes to all 150 questions, and is right on 14. So the re-reader decides: below a score of 4, nothing fits.

Each held-back question was then asked twice, with its passage in the store and with it taken out. For the 1.7B model:

| Questions | Least score | In the store: right | declined | Taken out: answers anyway | Of its answers, right |
| --- | --- | --- | --- | --- | --- |
| Wikipedia (99) | none | 69% | 0% | 100% | 36% |
| | 4 | 48% | 38% | 11% | 67% |
| this site (60) | none | 82% | 0% | 100% | 46% |
| | 4 | 75% | 20% | 10% | 89% |
| this site, reworded (60) | none | 52% | 0% | 100% | 30% |
| | 4 | 8% | 87% | 2% | 5 of 9 |

The last row is the weak point. The re-reader scores the right passage lower when the words differ, so a score that suits one kind of question refuses the other. No single score serves both, and that is what comes next.

## 5. Why not read everything? {#s5}

[λ-RLM](rlm-paper.pdf) splits a document, asks about each piece and joins the answers. Given a question's own page, which is a head start, that and reading the whole page at once were compared with one passage from the lookup. On the reworded questions, always answering, the 1.7B model gets 52% from 200 tokens of lookup, 50% from the whole page at 2,700 tokens, and 27% from λ-RLM's tree with a short prompt. The smaller models lose much more by reading everything. λ-RLM's own instructions are written for larger models, and these three don't follow them. Questions that need the whole document, such as a count or a summary, are λ-RLM's kind and not a lookup's.

## 6. What is proved and what is checked {#s6}

| Property | How it is known |
| --- | --- |
| The search returns the best passages by its score | proved |
| A quotation stands in a passage that was found | proved, and required to build a citation |
| How often the model is asked | proved |
| The right passage is found; the answer is right | measured, sections 2 and 4 |
| Rounding the encoder's numbers to 16 bits | measured: the first five changed for 1 question of 120 |

The 120 questions about this site were written by Claude and have not been checked by a person. The encoder and the re-reader were chosen after trying some on these same questions, so expect a little less on new ones. Both were trained on English.

## Tool and computational resource disclosure {#tool-and-computational-resource-disclosure}

The Lean code, its proofs, the site's questions, the measurements and this page were written in sessions with Claude Opus 5.6 (Anthropic) in Claude Code, at the author's direction. Lean's kernel checks the proofs. Prose and measurements are not machine-checked.

## References {#references}

- Rajpurkar et al., [SQuAD: 100,000+ Questions for Machine Comprehension of Text](https://arxiv.org/abs/1606.05250): the Wikipedia questions.
- Lewis et al., [Retrieval-Augmented Generation for Knowledge-Intensive NLP Tasks](https://arxiv.org/abs/2005.11401).
- Wang et al., [MiniLM](https://arxiv.org/abs/2002.10957): the family of the encoder and the re-reader.
- [SmolLM2](https://huggingface.co/HuggingFaceTB/SmolLM2-1.7B-Instruct): the models that answer.
