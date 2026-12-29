import Ledger
import ServeSim

/-! The claims of this package in the stack's ledger, checked as it builds:
[`../ledger`](../ledger). -/

area "servesim, language model servers under traffic in virtual time"

claim "Every request gets exactly its tokens, and no server sets aside more memory than it has" tested
    exe "servesim/servesim"
claim "One machine with prompts of one length waits as an M/D/1 queue does, and every start is the one worked out by hand" tested
    exe "servesim/servesim"
claim "With three speeds taken from SmolLM2 on a CPU, the simulator predicts when a long prompt's first token comes and how long streams wait" tested
    exe "servesim/servesim"
claim "For a 70B model on 32 A100s, splitting keeps a tight promise for each token and chunks a tight one for the first, as a published study found" tested
    exe "servesim/servesim"
claim "The rates at which splitting beats chunking on real GPUs" open
    "the pass times are a roofline model with an assumed overhead for each pass, one length in the published comparison is chosen to fit, and the lengths of prompts and answers are partly assumed"
