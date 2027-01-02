---
license: apache-2.0
base_model: Qwen/Qwen3.5-4B-Base
base_model_relation: adapter
library_name: peft
tags: [lean4, theorem-proving, lora]
---
# Qwen3.5 4B, practised on Lean proofs

LoRA weights from three rounds of training on proofs that Lean accepted, run on December 31, 2026.
Code, method and full results: [`holes`](https://github.com/vwulf/ettuge/tree/master/src/main/lean/holes) in ettuge.

| Folder | Goes on top of | Learnt from | Code at commit |
|---|---|---|---|
| `first-own` | the base model | 259 of its own accepted proofs, on our packages | `62f09e9` |
| `first-removed` | the base model | the same and 962 proofs cut from our packages | `62f09e9` |
| `second-own` | `first-own` | 752 accepted proofs, on our packages | `1b45eb4` |
| `third-own` | `first-own`, then `second-own` | 1,131 accepted Mathlib proofs, and the 752 | `049c537` |

**A later round is not a model by itself.** It was trained on the earlier rounds merged into the base model, so
merge them in that order. Put on the bare base model, it gives a model that was never tested.
`merge.py` in the code above does it:

```sh
hf download Qwen/Qwen3.5-4B-Base --revision 1001bb4d826a52d1f399e183466143f4da7b741b --local-dir base
hf download THIS_REPO --local-dir rounds
python merge.py --model base --out second rounds/first-own rounds/second-own
python merge.py --model base --out third rounds/first-own rounds/second-own rounds/third-own
```

The result is an ordinary model folder, for vLLM or for converting to MLX. It continues text and was not trained to chat.

## Scores

Problems solved when shown the file alone. "A try" is the average over the tries.

| Model | Our 521 held-out problems | 1,000 unseen Mathlib problems, 8 tries |
|---|---|---|
| untrained | 60 in 4 tries (33.0 a try) | 334 (146.2 a try) |
| `first-own` | 84 in 4 tries; 96 in 8 (53.1 a try) | not run |
| `first-removed` | 88 in 4 tries | not run |
| `second-own` | 106 in 8 tries (66.6 a try) | 374 (235.2 a try) |
| `third-own` | 101 in 8 tries (70.1 a try) | 393 (257.9 a try) |

On our own code the third round made no difference that can be told from noise. On miniF2F (244 problems, 8 tries) training did not
help: untrained 105, second 103, third 102. The trained models often do not stop by themselves, because the examples had no end mark.

## In each folder

- `adapter_model.safetensors`, `adapter_config.json`: the weights, LoRA of rank 64. The weights are byte for byte those of the run.
- `examples.jsonl.gz`: what it learnt from. `learn.log`: the loss at each step.
- `before.jsonl.gz`, `after.jsonl.gz` and the same with `-verdicts`: the answers before and after the round, and the judge's verdicts.
- `times.jsonl`: the machine, the commit and how long each step took.

`SHA256SUMS` at the top has the checksum of every other file, this page apart.
