---
name: lean-checkpoints
description: Write Lean code as a page with checkpoints a person can review and sign off. Use when writing or changing Lean that a human will validate (ports, numerics, proofs, fixtures), when asked for a checkpoint, a review page or a sign-off, or before handing Lean work over for review.
---

# Lean checkpoints

The goal is not a notebook. Agents write the code; Lean checks it; a person drops in
at the checkpoints, looks at the code and what Lean printed, re-runs or edits it if
they want, and signs it off or flags it. Signing off is recorded against a hash of
the checkpoint's code and output, so a later change shows up as "changed since
sign-off" until someone looks again.

## Writing a checkpoint

A checkpoint is a module doc whose first line is a heading starting `Checkpoint:`.
It runs until the next module-doc heading at the same level or above, or the next
checkpoint, or the end of the file.

```lean
/-! ## Checkpoint: Softmax rows sum to one
What to look at: the `#eval` prints one row; it should sum to one. -/

#eval (softmax 1 (v [1, 2, 3] : V 3)).toList      -- a value the reviewer reads
#guard Float.abs (counit (softmax 1 (v [1, 2, 3] : V 3)) - 1) < 1e-12   -- Lean checks it

theorem softmax_sum (x : Vec n ℝ) : counit (softmax 1 x) = 1 := by ...
#print axioms softmax_sum                          -- shows no `sorry` and which axioms
```

Rules that make a checkpoint worth a person's time:

- **One claim per checkpoint**, named in the title as a statement ("Tape gradients match finite differences"), not a topic ("Gradients").
- **Say what to look at** in the note under the heading: the value to eyeball, the expected range, the reference it should match.
- **Show a value and check it.** `#eval` gives the reviewer something to read; `#guard` (or a theorem) makes Lean enforce it. A checkpoint with only `#eval` is a question for the human; with only `#guard` it is a test. Both together is a checkpoint.
- **Theorems get `#print axioms`**, so the page shows they use no `sorry`.
- **Keep outputs small**: a few rows, a summary statistic, a shape. Long dumps are unreadable on a phone.
- **Fixtures are checkpoints.** When reproducing a reference (Python, a paper, a textbook), put the reference value beside the Lean value and `#guard` their difference.
- Headings are Markdown, so in a Verso literate page the checkpoint renders as an ordinary section; nothing extra is imported.

## Checking while you work

- The `lean-lsp` MCP server (lean-lsp-mcp) gives you the infoview: `lean_diagnostic_messages`, `lean_goal` at a line, `lean_hover_info`, `lean_run_code` for a scratch snippet, `lean_build`. Use it to read goals instead of guessing.
- After every edit to a `.lean` file the plugin's hook elaborates it (building imports first) and hands back any errors. Set `LEAN_CHECKPOINT_HOOK=off` to silence it in a big Mathlib file.
- `lean-checkpoint collect <file.lean>` runs Lean on the file and prints each checkpoint's result (`pass`, `warn` for `sorry` or warnings, `fail` for errors and failed `#guard`s) and review state. It exits 1 if anything fails.

## Handing over for review

Run `/lean-checkpoint:checkpoint <file.lean>...` (see that command): it collects the
checkpoints, publishes the review page and tells the person where it is. Do not
describe work as validated until its checkpoints pass; say which are still open
or flagged.

To let a person try other values, run `lean-checkpoint serve <file.lean>` on their
machine: the same page with cells they can edit and run. `/lean-checkpoint:checkpoint
edits` reads the edits they send back. Put the values worth varying in a `def` or an
`#eval` argument, so there is something to change.

## Reading reviews

`/lean-checkpoint:checkpoint sync` pulls sign-offs and flags from the review page into
`checkpoints.signoff.json` beside the package's lakefile. Treat a flag's note as a
review comment from the person: show it to them with your proposed fix before
changing code, unless the note asks for a specific change.
