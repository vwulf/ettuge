# Look It Up, or Say Nothing Fits

*Dec 29, 2026 · Vishwas*

> The paper is [Look It Up, or Say That Nothing Fits](lookup-paper.pdf) (PDF, draft), with the theorems, all the tables and what did not help. The code is in [`lmproof-search`](https://github.com/vwulf/ettuge/tree/1ec5cab2a6e86d9fba613c09e11ffbeadcaf3b87/src/main/lean/lmproof-search), Ele's [`Nearest`](https://github.com/vwulf/ettuge/blob/1ec5cab2a6e86d9fba613c09e11ffbeadcaf3b87/src/main/lean/ele/Ele/Nearest.lean), and EleAi's [`Lookup`](https://github.com/vwulf/ettuge/blob/1ec5cab2a6e86d9fba613c09e11ffbeadcaf3b87/src/main/lean/ele/EleAi/Lookup.lean). The lookup and the exact search are also sections of the [EleAi](eleai-paper.pdf) and [Ele](ele-paper.pdf) papers (PDFs, draft). The numbers are those of these commits. The rule for when nothing fits was updated on Dec 30, when a second reader was added, and section 5, among a million passages, was added the same day. On Jan 1, 2027, section 1 got the numbers of a second run, entirely in Lean.

## Summary {#summary}

A small model knows few facts, but it can read. Hand it the right passage and it answers well. Hand it the wrong one and it answers anyway.

**The problem** has three parts:

- Does a passage help a model that small at all?
- Can the right passage be found, on a CPU and in Lean?
- Can the program say where an answer is from, and say nothing when nothing fits?

**The approach.** First a quick test with the right passage handed over, before building anything. Then an exact search by words and by meaning, with two more small models that read what it found and score it. Then an answer type that cannot be built without a proof that its quotation stands in the passage.

**The result.** The right passage helps at every size, most of all the largest. Re-reading finds it far more often than keywords do when a question is reworded, 57% against 35%. With a least score, the program declines 87 to 93% of the questions that have no answer in its store, and most of its answers are right. The price is that it also declines most of the reworded questions that do have one. A second reader helps with that, a little. Among a million passages instead of a few thousand, the models give nearly as many right answers, but the program finds it harder to say that nothing fits.

## 1. Does the right passage help? {#s1}

The [test](https://github.com/vwulf/ettuge/tree/2f4e2f3bbef9d86640b537bd080e723c6379fca9/src/main/python/retrieval-test) asks SmolLM2-Instruct 319 questions: 199 from Wikipedia, 60 about pages of this site, which are newer than the models, and the same 60 in other words. It was first written in Python, with PyTorch. Then it was [written again in Lean](https://github.com/vwulf/ettuge/tree/9cbe7f7a939aa82864e3b76ce22553e750ec6b81/src/main/lean/retrieval-test), with no Python in it, and the models run on a Mac's GPU [through Apple's MLX](https://github.com/vwulf/ettuge/tree/9cbe7f7a939aa82864e3b76ce22553e750ec6b81/src/main/lean/lmproof-mlx). The share answered in Lean, with Python's in brackets:

| Questions | Model | No passage | Wrong passage | Right passage |
| --- | --- | --- | --- | --- |
| Wikipedia | 135M | 4% (5) | 4% (4) | **52%** (51) |
| | 360M | 6% (7) | 6% (6) | **62%** (61) |
| | 1.7B | 11% (12) | 9% (9) | **77%** (77) |
| this site | 135M | 3% (3) | 5% (5) | **60%** (58) |
| | 360M | 7% (7) | 3% (2) | **72%** (70) |
| | 1.7B | 7% (7) | 3% (5) | **87%** (87) |
| this site, reworded | 135M | 3% (3) | 0% (0) | **40%** (38) |
| | 360M | 0% (0) | 2% (2) | **60%** (58) |
| | 1.7B | 5% (5) | 3% (3) | **78%** (77) |

One caution: simply taking the sentence that shares the most words with the question already holds the answer for 81%, 82% and 47% of the three sets. Only the 1.7B model is well ahead of that, and only on the reworded questions. That is where a model earns its place.

**The second run gives the same answer.** Lean picks the same 319 questions and the same passages. Both runs gave 6,180 of the answers, including those from passages that a keyword search had found. Of those, 80% are the same word for word and 2% are judged differently. Both used the models' own 16-bit numbers, where the last digits depend on the order of the sums. In 32-bit floats the 135M model in Lean gives PyTorch's answer word for word for 637 of 638 prompts.

One hint from Python did not hold. Putting the best of five passages last seemed to help the 135M model on the reworded questions, 17% against 7%. In Lean it is 15% both ways, so that was chance.

In the sections below, the language model's answers are still those from PyTorch.

## 2. Finding it {#s2}

The search runs in Lean. *By words* is BM25, the usual keyword score. *By meaning* turns each passage into 384 numbers once, with a small encoder, and takes the passages closest to the question's numbers. The two lists are joined, and a re-reader with 23 million weights reads the question beside each of the best twenty and orders them. How often the right one of the site's 1,097 passages comes first:

| Search | In the page's wording | Reworded |
| --- | --- | --- |
| by words | 90% | 35% |
| by meaning | 55% | 28% |
| joined | 75% | 48% |
| re-read | 90% | **57%** |

Search by meaning alone is no better than keywords. It finds *other* passages, though, so the two together give the re-reader a better twenty to choose from. The re-reading is what makes the difference. With it, the 1.7B model answers 50% of the reworded questions from one passage, up from 32%, and still far from the 77% it reaches with the right one.

**Proved**: both searches return the true best of all passages by their score, about the code that runs, and that list is unique. An approximate index would be faster, but among a million passages, kept on the disk, both exact searches take 0.09 seconds together, and the reading after them takes 7.5 seconds. So there is nothing to gain.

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

Asked whether it knows an answer for certain, the 360M model says yes to all 150 questions, and is right on 14. So the re-reader decides. It has one weakness: when a question uses other words than its passage, it scores the right passage low.

A second reader makes up for some of that. It has 33 million weights and was trained for something else: to point at the words that answer a question, or at nothing. It reads the best five again, and the score is the first reader's plus a quarter of the second's. On tuning questions this pair puts the right passage first for 96% in the first wording and 54% reworded, against 89% and 41% for the re-reader alone. That is about what single models three times the size of the pair do, in a seventh of their time or less. Below a score of 5, nothing fits.

Each held-back question was then asked twice, with its passage in the store and with it taken out. For the 1.7B model:

| Questions | Readers and least score | In the store: right | declined | Taken out: answers anyway | Of its answers, right |
| --- | --- | --- | --- | --- | --- |
| Wikipedia (99) | none | 69% | 0% | 100% | 36% |
| | one reader, 4 | 48% | 38% | 11% | 67% |
| | two readers, 5 | 55% | 29% | 13% | 66% |
| this site (60) | none | 82% | 0% | 100% | 46% |
| | one reader, 4 | 75% | 20% | 10% | 89% |
| | two readers, 5 | 75% | 18% | 8% | 89% |
| this site, reworded (60) | none | 52% | 0% | 100% | 30% |
| | one reader, 4 | 8% | 87% | 2% | 5 of 9 |
| | two readers, 5 | 15% | 78% | 7% | 11 of 17 |

The gain is real but small. On Wikipedia the pair cites the right passage 9 points more often (95% interval 4 to 14). On the reworded questions the gain in citing, 7 points, is within what chance could do, and most of them are still declined.

Two other ideas did not help. Having the 1.7B model reword the question before the search found no more on the held-back questions. Reading the best forty instead of twenty finds more passages, but the ones it adds score too low to be cited. So what holds the reworded questions back is the readers' scores, not the search. A better reader, trained for hours and not minutes, is what is left to try.

## 5. Among a million passages {#s5}

A store of a thousand passages is easy to search. So the same questions were asked again among 972,535: the passages of both collections, and 969,361 from the most read articles of the English Wikipedia. The 1.7B model, with two readers and a least score of 5:

| Questions | Passages | Right | Own passage taken out: right | Taken out: other answers |
| --- | --- | --- | --- | --- |
| Wikipedia (99) | 3,174 | 56% | 1% | 12% |
| | 972,535 | **52%** | **22%** | 21% |
| this site (60) | 3,174 | 77% | 7% | 3% |
| | 972,535 | **73%** | 7% | 13% |
| this site, reworded (60) | 3,174 | 15% | 3% | 3% |
| | 972,535 | **15%** | 5% | 7% |

- **Right answers hold up.** With 300 times as many passages, none of the three models loses more than 4 points.
- **"Nothing fits" gets harder, and is less often true.** When a Wikipedia question's own passage is out, another often answers it. But this site's questions, asked among Wikipedia's passages only, still get a citation 15% of the time, though hardly any has an answer there. Asked which company acquired Modular, the readers pick Berkshire Hathaway and a maker of modular homes.
- **Vectors pay off for reworded questions.** On 79 reworded Wikipedia questions the passage put first holds an answer for 43% with both searches, against 20% with keywords only. For questions in the text's own words, keywords alone do as well.
- **It adds general knowledge.** Of 100 trivia questions, the models answer 12, 19 and 34% from memory. If they look first, and use memory only when nothing fits, it is 25, 32 and 48%.

## 6. Why not read everything? {#s6}

[λ-RLM](rlm-paper.pdf) splits a document, asks about each piece and joins the answers. Given a question's own page, which is a head start, that and reading the whole page at once were compared with one passage from the lookup. On the reworded questions, always answering, the 1.7B model gets 52% from 200 tokens of lookup, 50% from the whole page at 2,700 tokens, and 27% from λ-RLM's tree with a short prompt. The smaller models lose much more by reading everything. λ-RLM's own instructions are written for larger models, and these three don't follow them. Questions that need the whole document, such as a count or a summary, are λ-RLM's kind and not a lookup's.

## 7. What is proved and what is checked {#s7}

| Property | How it is known |
| --- | --- |
| The search returns the best passages by its score | proved |
| A quotation stands in a passage that was found | proved, and required to build a citation |
| How often the model is asked | proved |
| SmolLM2 in Lean answers as it does in PyTorch | tested in 32-bit floats, section 1 |
| The right passage is found; the answer is right | measured, sections 2, 4 and 5 |
| Rounding the encoder's numbers to 16 bits | measured: the first five changed for 1 question of 120 |

The 120 questions about this site were written by Claude and have not been checked by a person. The encoder and the re-reader were chosen after trying some on these same questions, so expect a little less on new ones. The least score was set on Wikipedia questions kept apart for tuning, but the rule for choosing it was settled after the held-back results had been seen. All the models were trained on English.

## Tool and computational resource disclosure {#tool-and-computational-resource-disclosure}

The Lean code, its proofs, the site's questions, the measurements and this page were written in sessions with Claude Opus 5.6 (Anthropic) in Claude Code, at the author's direction. Lean's kernel checks the proofs. Prose and measurements are not machine-checked.

## References {#references}

- Rajpurkar et al., [SQuAD: 100,000+ Questions for Machine Comprehension of Text](https://arxiv.org/abs/1606.05250): the Wikipedia questions.
- Joshi et al., [TriviaQA](https://arxiv.org/abs/1705.03551): the trivia questions.
- [Wikipedia passages with MiniLM vectors](https://huggingface.co/datasets/maloyan/wikipedia-22-12-en-embeddings-all-MiniLM-L6-v2): the large collection.
- Lewis et al., [Retrieval-Augmented Generation for Knowledge-Intensive NLP Tasks](https://arxiv.org/abs/2005.11401).
- Wang et al., [MiniLM](https://arxiv.org/abs/2002.10957): the family of the encoder and the re-reader.
- [SmolLM2](https://huggingface.co/HuggingFaceTB/SmolLM2-1.7B-Instruct): the models that answer.
