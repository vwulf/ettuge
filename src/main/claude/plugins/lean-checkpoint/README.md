# lean-checkpoint

A Claude Code plugin for a workflow where agents write Lean and a person drops in at
checkpoints to validate it. It is not a notebook: the code lives in ordinary Lean
files (Verso literate pages render them as usual), Lean does all the checking, and
the person reviews a page that shows each checkpoint's code next to what Lean
printed, then signs it off or flags it.

## Install

In this repository it is already on: `.claude/settings.json` registers the `ettuge`
marketplace and enables the plugin. Elsewhere:

```
/plugin marketplace add vwulf/ettuge --sparse .claude-plugin src/main/claude/plugins
/plugin install lean-checkpoint@ettuge
```

Needs Lean (`lake` on PATH, via elan) and, for the Lean language-server tools,
[uv](https://docs.astral.sh/uv/): the plugin starts `uvx lean-lsp-mcp`, and without
`uvx` on PATH the `lean-lsp` server does not start (the rest of the plugin works).
If you install uv after a session has tried to start the server, Claude Code
remembers the failure for up to 15 minutes ("Skipping connection (recent failure
cached …)") even though `claude mcp list` says Connected; wait, or edit the plugin
config to retry at once. Once connected, the first diagnostics call takes about 20s.

Installing it enables it for your user account, so the edit hook runs on `.lean`
edits in every project. A Claude Code session that was already open when you
installed it does not get the hook or the server: start a new one.

To update, refresh the marketplace and update every copy. Inside a project that
also enables the plugin (ettuge's `.claude/settings.json` does), the plain update
changes only the project's copy, and sessions can keep running the user copy's
old hook:

```
claude plugin marketplace update ettuge
claude plugin update lean-checkpoint@ettuge
claude plugin update lean-checkpoint@ettuge --scope user
```

Then restart open sessions.

`lean-checkpoint` is on PATH only inside Claude Code (from the plugin's `bin/`). In
a terminal, run it by its path in the installed plugin, for example
`~/.claude/plugins/cache/ettuge/lean-checkpoint/*/bin/lean-checkpoint`.

## What is in it

| Piece | What it does |
| --- | --- |
| `skills/lean-checkpoints` | How to write a checkpoint, what makes one worth reviewing, and the review loop |
| `commands/checkpoint.md` | `/lean-checkpoint:checkpoint <file.lean>...` checks the checkpoints and publishes the review page; `... sync` pulls sign-offs back |
| `hooks/` | After each edit to a `.lean` file, elaborates it (building imports first) and hands errors and failed `#guard`s back to Claude. `LEAN_CHECKPOINT_HOOK=off` silences it |
| `.mcp.json` | [lean-lsp-mcp](https://github.com/project-numina/lean-lsp-mcp): goals, hovers, diagnostics and snippets for the agent |
| `bin/lean-checkpoint` | The tool, built from `tool/` (core Lean) on first use into `~/.cache/lean-checkpoint` |
| `tool/page/review.html` | The review page template |

## Checkpoints

```lean
/-! ## Checkpoint: Softmax rows sum to one
What to look at: the `#eval` prints one row; it should sum to one. -/

#eval (softmax 1 (v [1, 2, 3] : V 3)).toList
#guard Float.abs (counit (softmax 1 (v [1, 2, 3] : V 3)) - 1) < 1e-12
```

A checkpoint is a module doc whose first line is a heading starting `Checkpoint:`. It
runs to the next heading at its level or above, the next checkpoint, or the end of
the file. Its result is `fail` on any error (a failed `#guard` is one), `warn` on a
warning such as `sorry`, else `pass`.

## Sign-off

Each checkpoint has a hash of its code and Lean's output. A sign-off is recorded
against that hash in `checkpoints.signoff.json` beside the package's lakefile, so a
later change to the code or its output shows as "changed since sign-off".

The review page (a claude.ai artifact) saves each Sign off or Flag, with a note, to
its own database; `/lean-checkpoint:checkpoint sync` copies them into the ledger and
treats flags as review comments. Opened as a local file, the page shows the
`lean-checkpoint signoff` command for each checkpoint instead of buttons.

## The tool

```
lean-checkpoint collect <file.lean>... [--name N] [--out report.json] [--html review.html]
                        [--no-build] [--no-math] [--workspace DIR] [--paper file.tex]...
lean-checkpoint serve <file.lean> [--name N] [--workspace DIR] [--paper file.tex]... [--no-math]
                        [--port N] [--no-open]
lean-checkpoint render <report.json> <review.html>
lean-checkpoint status <report.json>
lean-checkpoint ready <file.lean>
lean-checkpoint signoff <file.lean> <id> <hash> <approved|flagged> <reviewer> [--note T] [--date D]
lean-checkpoint set-artifact <file.lean> <name> <slug>
```

`collect` runs `lake lean <file> -- --json` in the file's package (or in `--workspace`,
for a package whose imports you build elsewhere, such as ProofFormer's core modules
without Mathlib) and exits 1 if anything fails. `tool/test/run.sh` is its test.

### The first run in a checkout

Lake clones all of a package's dependencies before it checks any file, even one that
uses none of them, so the first check in a new checkout or worktree can take minutes.
`collect` says so and shows Lake's progress, and if the file uses Mathlib it runs
`lake exe cache get` rather than letting Lake compile Mathlib from source. To do it
ahead of time, run `lake exe cache get` in the package. `ready` prints what is
missing and exits 3; the edit hook uses it to report that instead of downloading
out of sight.

### Trying other values: `serve`

`lean-checkpoint serve <file.lean>` opens the review page on your own machine with
each checkpoint's code in a cell you can edit. Shift+Enter runs a cell in place;
the box under it runs something extra, such as `#eval f 10`, without changing what
later cells see. It needs `python3` (standard library only) and runs until Ctrl-C.

One Lean process holds the state before each checkpoint, so a change re-runs only
its own cell, plus any changed cells above it. Imports load once. A cell takes as
long as its own code does. Cells below a change are marked out of date until you
run them, and Stop ends a cell that runs too long.

The Lean file is never written. "Send edits" saves a diff and your note under
`~/.cache/lean-checkpoint/edits/`; `/lean-checkpoint:checkpoint edits` has the agent
read it. Sign-off is about the code in the file, not about edits in the page.

Cells run any Lean, `IO` included, as you. The server therefore listens on 127.0.0.1
only and answers only requests that carry the random token in the address it prints.
Options set in the package's lakefile (`leanOptions`) are not applied to cells.

### The mathematics beside the Lean

Each checkpoint's page shows, beside its code, the mathematics of the theorems it
declares or inspects (`theorem`, `#check`, `#print axioms`, `#math`):

- **From the paper.** `--paper file.tex` (repeatable) reads a paper that links its
  results to the Lean with `\src{Module}{line}`-style macros (any two-argument
  `\newcommand` whose body builds a GitHub `/blob/<sha>/…` URL from a base macro,
  as the ettuge papers do). A theorem, proposition, lemma, corollary or definition
  environment that links into a declaration is shown as the paper states it: its
  title, prose and displayed formulas, typeset by KaTeX with the paper's own
  `\newcommand`s.
- **From Lean.** If the workspace has LeanTeX as a dependency, the file is
  elaborated once with `import LeanTeX.Index` added (in a scratch copy under
  `.lake/lean-checkpoint/`; the file itself is not changed) and each name's
  statement is typeset as LaTeX. With a paper match this sits under "The Lean
  statement, typeset"; instance binders are left out. Definitions in the
  checkpoint's own file, and bare signatures, are not repeated. `--no-math` skips
  this step.
