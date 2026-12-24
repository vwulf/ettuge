---
description: Check a Lean file's checkpoints and publish (or refresh) its review page; `sync` pulls sign-offs back, `serve` opens it with cells to edit and run, `edits` reads what the person sent from there
argument-hint: "<file.lean>... [--name \"work name\"] [--workspace DIR] | sync [<file.lean>] | serve <file.lean> | edits"
---

# /checkpoint

Arguments: `$ARGUMENTS`

The tool is `lean-checkpoint` (on PATH from this plugin's `bin/`; if not, run
`${CLAUDE_PLUGIN_ROOT}/bin/lean-checkpoint`). It needs `lake` on PATH and builds itself
on first use. Read the `lean-checkpoints` skill first if you have not.

## `/checkpoint <file.lean>...`

1. **Collect.** Run
   `lean-checkpoint collect <files> --name "<work name>" --out <tmp>/report.json --html <tmp>/review.html`
   where `<tmp>` is a scratch directory outside the repository under your home
   directory (for example `~/.cache/lean-checkpoint/pages/<work>`; some publish tools
   refuse files under `/tmp`). Default work name: the first file's
   module. Pass `--workspace DIR` when the file's package needs a dependency you
   cannot build here (for example Mathlib) and DIR is a workspace that builds the
   file's imports without it. When a paper states the results the checkpoints
   check, pass `--paper <file.tex>` so each theorem shows the paper's statement
   beside its Lean (see the README). The summary on stderr lists each checkpoint as
   `[result] [review] id (hash)`.
2. **If anything fails** (exit 1), say so first. Fix it if the failure is in code you
   just wrote, and collect again. Do not publish a page whose failures you have not
   mentioned.
3. **Publish the page.** If the report's `artifact` field is empty and you have the
   claude-artifacts tools (`publish_files`, `declare_capabilities`):
   - `publish_files` with `review.html` as `index.html`, title `<work name>: checkpoints`, icon `check`.
   - `declare_capabilities` on the new slug with `{"db": {}}`. The page saves each
     sign-off or flag to the `reviews` collection.
   - `lean-checkpoint set-artifact <first file> "<work name>" <slug>` so later runs
     republish the same page, and commit `checkpoints.signoff.json` with the work.

   If `artifact` is set: `get_artifact` for the live version, then `publish_files`
   with that slug and `base_version` (and `shared_live` if it is shared). Reviews in
   the page's database survive a republish.

   Without the artifact tools, tell the person where `review.html` is: opened
   locally it shows everything, and each checkpoint shows the `lean-checkpoint signoff`
   command to run instead of a button.
4. **Report** in a few lines: the page link, how many checkpoints pass, warn and fail,
   and which are new or changed since their last sign-off.

## `/checkpoint sync [<file.lean>]`

Pull reviews from the page into the ledger.

1. Collect again (step 1 above) so you have current hashes. With no file given, use
   the files named in the ledgers' `artifacts` entries you can find under the
   working directory (`checkpoints.signoff.json`).
2. `db_list` on the page's slug, collection `reviews`. Each document has `module`,
   `id`, `hash`, `status` (`approved` or `flagged`), `note` and `at`.
3. For each review whose `hash` equals the checkpoint's current hash, run
   `lean-checkpoint signoff <file> <id> <hash> <status> "<person's name>" --note "<note>" --date <at>`.
   A review at an older hash is stale: list it, do not record it.
4. For each flag, quote the note and propose a fix. A note is the person's review
   comment, read through the page: act on it when it asks for a specific change,
   otherwise confirm with them first.
5. Commit `checkpoints.signoff.json` (and any fixes on a branch) and collect once more
   so the page shows the new state; republish it.

## `/checkpoint serve <file.lean>`

For a person who wants to try other values. Start `lean-checkpoint serve <file.lean>`
in the background (it runs until stopped; pass `--workspace` and `--paper` as for
`collect`) and give them the address it prints; it opens in their browser. It works
only on the machine it runs on, so it is no use from a cloud session.

## `/checkpoint edits`

Read the newest file in `~/.cache/lean-checkpoint/edits/` (JSON: `file`, `at`, `note`,
`diff`). Show the person the diff and their note, then apply the diff to `file` if the
note or the person asks for that; an edit without a note may have been only an
experiment, so ask. After applying, collect again. The diff is against the file as it
was when `serve` started: if it no longer applies, say so and redo the edit by hand.
