# LeanTeX, vendored

LaTeX pretty printer for Lean expressions, by Kyle Miller.

- `LeanTeX/` and `LeanTeX.lean`: from <https://github.com/kmill/LeanTeX> at `d66db45` (Lean v4.18.0-rc1).
- `madhava/LeanTeXMathlib/` and `madhava/LeanTeXMathlib.lean`: from <https://github.com/kmill/LeanTeX-mathlib> at `02f8d14`.

Both are Apache License 2.0 (see `LICENSE` here). Changes from upstream:

- `LeanTeX/Widget.lean` is left out (the infoview widget is not needed for static pages).
- Ported to Lean v4.36 / Mathlib v4.36 where the API changed (see `git log` of this folder).

Used by `Madhava/Math.lean`, `Pingala/Math.lean` and No Magic's `NoMagicCompile/Math.lean`, which add rules for their own names; the commands are in `LeanTeX/Commands.lean`.
None of the proofs import it.

Additions here, not in upstream (opt-in, `import LeanTeX.Extra`):

- `LeanTeX/Extra.lean`: `mathOf c`, which gives a theorem's statement or a
  definition's equation lemmas as aligned LaTeX, and rules for `if`, lists,
  `%`, `⌊a/b⌋` on `Nat`, and constants by their last name component.
- `LeanTeX/Source.lean` (`import LeanTeX.Source`): `#source c`, which prints a
  declaration's source text as written, read from its file (this package, or the
  toolchain's own sources for core names), without leading comments. Meant to
  sit next to `#math`, so a page shows a function both as Lean and as math.
- `LeanTeX/Commands.lean` (`import LeanTeX.Commands`): the page commands
  `#math`, `#math_calc` and `#math_rules`, and `∧ ∨ ⊤ ⊥` as symbols. Shared by
  No Magic, Piṅgala and Mādhava; each project's `Math.lean` adds only rules for
  its own names.
- `LeanTeX/Index.lean` (`import LeanTeX.Index`): `#math_index`, which writes
  every theorem and definition of a library, rendered with `mathOf`, to a
  `math-index.js` file. `leantex.js` places each one under its declaration on
  the module pages. Run from a project's `scripts/math_index.lean` after the
  build, so the proof modules import nothing for it.
