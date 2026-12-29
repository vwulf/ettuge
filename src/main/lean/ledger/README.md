# ledger: what is proved, tested, trusted and open

The [Lean stack](../) has many proofs and many tests, and it is easy to take one for
the other. The ledger gives every claim one mark. The page made from it is
[The Ledger](https://vwulf.github.io/ettuge/FP/lean-ledger).

The ledger is Lean code. Each package has a file of its claims, such as
[`EleLedger.lean`](../ele/EleLedger.lean), which its build compiles:

```lean
area "Ele, fibers"

claim "Every program on the pure scheduler comes to a stop, and no fiber starves" proved
    Ele.Trace.traced_ends Ele.Trace.turn Ele.Trace.pass_none
claim "A timeout as a race of fibers ends by its deadline" tested exe "ele-props/ele-props"
claim "`Http` over TLS and real networks" open "the checks use plain HTTP to a server on the same machine"

paper "ele-paper"

result "Theorem 4.3" "Fusion" proved Ele.Pending.handle_bind
```

`proved` takes names, not strings, so the editor completes them and follows them. A
wrong name does not compile, and neither does a theorem whose proof uses `sorry` or an
axiom beyond Lean's three. Two exceptions are written out: `(by_def f)`, where the
definition itself is the evidence, and `(native t "why")`, where a proof also trusts
compiled code. The page shows the second kind.

The packages are built separately, and some need Mathlib, so no one file can import
them all. Each package's claims are therefore exported, and joined here:

| File | |
|---|---|
| `Ledger.lean`, `Ledger/Claim.lean` | the commands, and the data they record |
| `Export.lean` | writes a compiled ledger file's claims as JSON |
| `exported/` | those exports; each package's workflow checks that its own is current |
| `Main.lean` | joins the parts into the page, and checks what the packages cannot |

What `Main.lean` checks, by reading the files: each test that a claim names is there
and a workflow runs it, and every theorem, proposition, lemma and corollary of the
papers is listed under its number, with the title it has there.

## Changing it

After a change to a ledger file, in that package's directory:

    lake build
    lake env lean --run ../ledger/Export.lean EleLedger > ../ledger/exported/EleLedger.json

and then here, also after a change to a paper:

    lake exe ledger check         # what ledger-check.yml runs
    lake exe ledger page          # to read it: writes src/main/md/pl/lean-ledger.md

Do not commit the page. Git ignores it, and the site's build
([`pages.yml`](../../../../.github/workflows/pages.yml)) makes it from `exported/`. If a
merge says that the page was deleted here and changed there, delete it:
`git rm src/main/md/pl/lean-ledger.md`.

A new package needs its ledger file, its export, and the step in its workflow that
checks the export. It then comes last on the page; the list in `Main.lean` is only for
putting it elsewhere.

What this does not do: whether a theorem *says* what the claim says is for a reader to
judge. The history papers (Piṅgala, Mādhava, Bhāskara) and MiniLean are not in the
ledger yet.
