import Ledger

/-! The claims of this package in the stack's ledger, checked as it builds: [`../ledger`](../ledger). -/

area "retrieval-test, small models with the right passage"

claim "Every condition shows the model what it promises: the right passage holds an answer, the wrong ones do not, and every answer is counted by the same rule" tested
    exe "retrieval-test/retrieval-test"
