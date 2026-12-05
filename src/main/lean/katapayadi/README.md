# katapayadi

The kaṭapayādi decoder in Lean 4 (core only, no Mathlib), checked against the
attested phrases collected for
[Kaṭapayādi phrases: do the number-words also mean something?](../../md/pl/katapayadi-phrases.md).

| File | What it holds |
|---|---|
| `Katapayadi/Decode.lean` | the decoder: syllables, the digit table, conjunct and direction variants, small checks |
| `Katapayadi/Phrases.lean` | the 114 phrases with printed values and the 72 mēḷakarta names, generated from `data/phrases.csv` |
| `Katapayadi/Checks.lean` | the decoder against the table: 111 of 114 match, and the 3 that don't are listed by name; the mēḷakarta rule counts (63 / 6 / 3) |
| `data/phrases.csv` | all 186 rows: source, date, what each encodes, printed and decoded values, plain reading, rating |
| `scripts/kp.py`, `scripts/run.py` | the original Python decoder and its check (`python3 -I scripts/run.py`) |
| `scripts/data.py`, `scripts/mela.py` | the Python tables the CSV was built from |
| `scripts/gen_phrases.py` | regenerates `Phrases.lean` from the CSV |

Build: `lake build`. Every check is a `#guard`, so a clean build means the decoder
agrees with every printed value except the three recorded in `knownDisagreements`.

**Known disagreements.** *ratnaughapuṣṭo* (printed −12402, decodes to 11402),
*jāyamānāndhalokena* (printed −1390528, decodes to 1390518) and *karaṅgā* (printed
3321, decodes to 321). The printed editions were not checked, so which side holds
the error is open. In the original data the first two rows stored the decoded value
in the printed column, which hid them from `run.py`; the CSV and `data.py` now hold
the printed values, and both checks report all three.
