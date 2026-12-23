2000 Mathlib goals (1588 train, 412 test, split by module) and 227 of ettuge's.

| Tactic | closes (train) | mean ms | leaks caught |
| --- | --- | --- | --- |
| `rfl` | 20.2% | 7 | 2 |
| `trivial` | 20.4% | 8 | 2 |
| `simp` | 16.1% | 15 | 345 |
| `simp_all` | 17.9% | 16 | 367 |
| `norm_num` | 15.9% | 10 | 345 |
| `omega` | 0.0% | 3 | 0 |
| `linarith` | 0.0% | 5 | 2 |
| `nlinarith` | 0.0% | 6 | 2 |
| `positivity` | 0.1% | 1 | 1 |
| `ring` | 0.1% | 11 | 0 |
| `tauto` | 21.4% | 27 | 3 |
| `aesop` | 23.4% | 70 | 390 |
| `grind` | 2.6% | 54 | 0 |

Closed by some tactic: train 32.0%, test 29.4%, ettuge 10.1%.

Fixed order: `rfl`, `norm_num`, `simp_all`, `positivity`, `tauto`, `grind`, `aesop`, `trivial`, `simp`, `omega`, `linarith`, `nlinarith`, `ring`


### Mathlib, held-out modules

Over the goals some tactic closes; time is summed over the tactics tried.

| Chooser | first try works | tries | ms to proof | ms per goal, all goals |
| --- | --- | --- | --- | --- |
| fixed order | 54.5% | 2.15 | 21 | 174 |
| decision tree (depth 6) | 68.6% | 2.39 | 36 | 178 |
| TAMEV-Micro, zero-shot | 40.5% | 3.05 | 45 | 181 |
| TAMEV-Micro encoder, trained head | 67.8% | 2.23 | 32 | 177 |
| perfect (bound) | 100.0% | 1.00 | 12 | 171 |

### ettuge's proofs

Over the goals some tactic closes; time is summed over the tactics tried.

| Chooser | first try works | tries | ms to proof | ms per goal, all goals |
| --- | --- | --- | --- | --- |
| fixed order | 78.3% | 1.91 | 25 | 485 |
| decision tree (depth 6) | 78.3% | 2.17 | 34 | 486 |
| TAMEV-Micro, zero-shot | 34.8% | 2.74 | 31 | 486 |
| TAMEV-Micro encoder, trained head | 52.2% | 2.35 | 33 | 486 |
| perfect (bound) | 100.0% | 1.00 | 10 | 484 |
