# retrieval-test: does the right passage help a small model? Asked in Lean

[The experiment of Dec 28](../../python/retrieval-test) was written in Python, with PyTorch, because the models were too slow in
Lean then. This is the same experiment with no Python in it: the questions, the keyword search, the prompts, the models, the
scoring and the table. SmolLM2-Instruct runs on Apple's MLX, through [lmproof-mlx](../lmproof-mlx).

The 360M and 1.7B results are added here when the runs are done.

## Is it the same experiment?

Each step was compared with the Python's.

| Step | Where | Against the Python |
|---|---|---|
| Python's random numbers, which chose the questions | `RetrievalTest.Python` | the same numbers |
| SQuAD's and this site's questions, and the passages of every condition, by Ele's keyword search | `RetrievalTest.Questions` | the same 319 questions with the same passages in the same order |
| The prompt, and the likeliest token each time | `RetrievalTest.Ask`, `LMProofMlx.Llama` | in 32-bit floats, SmolLM2-135M gives PyTorch's answer word for word for 637 of 638 prompts, and 360M and 1.7B for 47 and 46 of 48 |
| Is an answer right? The table and its intervals | `RetrievalTest.Score`, `RetrievalTest.Table` | the same percentages and the same intervals, from the Python run's answers |
| What needs no model | `retrieval-test no-model` | the same percentages |

The published weights are 16-bit, and the Python's table is from arithmetic in those (bfloat16). There the last digits depend on
the order of the sums, so the two runs word many answers differently. PyTorch also answered 4 or 16 prompts at a time, filled up to
one length, and here each is answered alone.

What is the same is checked by `retrieval-test-check.yml` on every change, but for the models: the questions have to come out
byte for byte. The models are asked by hand, with `retrieval-test-run.yml`, on GitHub's Macs, which have a GPU.

## Running it

On a Mac, or on Linux, where MLX has no GPU and a slow matrix product: there, putting OpenBLAS in front with `LD_PRELOAD` made the 135M
model about ten times as fast.

```sh
../mlxproof/scripts/build-shim.sh && lake build
scripts/fetch.sh questions && scripts/fetch.sh 135M         # also 360M and 1.7B (3.4 GB)
B=.lake/build/bin/retrieval-test; D=.lake/retrieval
$B items $D/squad.json ../../python/retrieval-test/questions.txt $D/pages $D/items.json
$B ask $D/135M $D/items.json answers/135M.jsonl none,right,wrong,top1,top5,rev5,five --bf16
$B table $D/items.json 135M=answers/135M.jsonl
$B compare $D/items.json A.jsonl B.jsonl                    # two runs side by side
```

`ask` goes on where it was stopped. Questions and answers are in the Python's format, so each side can read the other's.

Still in Python: [`run.py`](../../python/retrieval-test/run.py), as the reference that PyTorch gives, and the later phases' scripts.
