import Ledger

/-! The claims of this package in the stack's ledger, checked as it builds:
[`../ledger`](../ledger). The proofs behind the search are in Ele's. -/

area "lmproof-search, passages for a small model"

claim "The compiled search, dot products and file format do what their definitions say, and the encoder's loops in C give Lean's bits" tested
    exe "lmproof-search/lmproof-search"
claim "The search finds the right passage more often than keyword search" open
    "measured on 60 questions about this site in two wordings, which Claude wrote and nobody has checked"
