# LeanTeX, vendored

LaTeX pretty printer for Lean expressions, by Kyle Miller.

- `LeanTeX/` and `LeanTeX.lean`: from <https://github.com/kmill/LeanTeX> at `d66db45` (Lean v4.18.0-rc1).
- `madhava/LeanTeXMathlib/` and `madhava/LeanTeXMathlib.lean`: from <https://github.com/kmill/LeanTeX-mathlib> at `02f8d14`.

Both are Apache License 2.0 (see `LICENSE` here). Changes from upstream:

- `LeanTeX/Widget.lean` is left out (the infoview widget is not needed for static pages).
- Ported to Lean v4.36 / Mathlib v4.36 where the API changed (see `git log` of this folder).

Used by `Madhava/Math.lean` and `Pingala/Math.lean`, which define `#math` for the companion pages.
None of the proofs import it.

Additions here, not in upstream (opt-in, `import LeanTeX.Extra`):

- `LeanTeX/Extra.lean`: `mathOf c`, which gives a theorem's statement or a
  definition's equation lemmas as aligned LaTeX, and rules for `if`, lists,
  `%`, `⌊a/b⌋` on `Nat`, and constants by their last name component.
