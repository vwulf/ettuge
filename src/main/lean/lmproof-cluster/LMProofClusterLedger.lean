import LMProofCluster
import Ledger

/-! The claims of this package in the stack's ledger, checked as it builds: [`../ledger`](../ledger). -/

open LMProofCluster

area "lmproof-cluster, two programs that share a small model"

claim "On a real cluster two programs with a collection each share one SmolLM2, served from Lean: each sees its own collection only and reaches the model only, and the model reaches nobody" tested
    step "lmproof-cluster-check.yml" "Two programs and a small model on a cluster"
claim "While the model's only copy is taken away and comes back, every question still gets the answer it got before" tested
    step "lmproof-cluster-check.yml" "Two programs and a small model on a cluster"
claim "A program answers only what its collection holds" open "it answers if a passage scores enough, and the quote it gives stands in the passage, but a small model can misread it"
claim "The model server gives each caller the answer that the model gives it alone" open "in float32 on 112 questions asked up to eight at a time, word for word; rounding differs with who else is there, so a tie could fall otherwise"
