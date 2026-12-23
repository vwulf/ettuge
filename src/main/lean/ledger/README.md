# ledger: what is proved, tested, trusted and open

The [Lean stack](../) has many proofs and many tests, and it is easy to take one for
the other. The ledger gives every claim one mark. The page it writes is
[The Ledger](https://vwulf.github.io/ettuge/FP/lean-ledger).

| File | |
|---|---|
| `claims.tsv` | the claims of the packages, written by hand: area, claim, mark, and the theorem or test behind it |
| `papers.tsv` | every theorem, proposition, lemma and corollary of the papers, with the Lean theorems behind it; written by `papers.py` |
| `papers.py` | follows each claim's links into the source at the pinned commit, and finds those declarations in today's code |
| `ledger.py` | checks the ledger and writes the page |

    python3 ledger.py check         # each proof and test exists, a workflow runs each test, the page is current
    python3 ledger.py lean ele      # a Lean file that checks the proofs in `ele`: there, and on the three standard axioms
    python3 ledger.py page          # write src/main/md/pl/lean-ledger.md
    python3 papers.py               # after a paper changed; needs the commits it links to

CI runs `check` for every change (`ledger-check.yml`). The workflow of each package has Lean
check its proofs.

One claim, tileproof's `F4` model, also trusts compiled code (`native_decide`); `NATIVE` in
`ledger.py` lists such exceptions, and the page says so beside the claim.

What this does not do: whether a theorem *says* what the claim says is for a reader to judge.
The history papers (Piṅgala, Mādhava, Bhāskara) and MiniLean are not in the ledger yet.
