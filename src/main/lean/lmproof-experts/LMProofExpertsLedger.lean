import Ledger
import LMProofExperts.Exact
import LMProofExperts.DeviceExact

/-! The claims of this package in the stack's ledger, checked as it builds:
[`../ledger`](../ledger). -/

area "lmproof-experts, a mixture of experts larger than memory"

claim "With the experts read as they are needed, a mixture-of-experts model gives the logits' rows and the KV cache it gives with all of them in memory, bit for bit, for any size of the pool, any rule for what to keep and any guesses" proved
    LMProofExperts.forwardM_eq LMProofExperts.serve_eq
claim "It writes the same text, and never keeps more experts than it was told" proved
    LMProofExperts.generateM_eq LMProofExperts.generate_same
claim "With every expert in memory, and none that all tokens go to, that is lmproof's mixture-of-experts layer" proved
    LMProofExperts.mixture_eq_layer
claim "The model's own files behave as the source that the proofs ask for, also when experts are read ahead by other threads; a file that was cut short, or lacks a tensor, is refused" tested
    exe "lmproof-experts/lmproof-experts-check"
claim "Fed whole, in pieces or token by token, a Mixtral on this path gives `Moe.logits`, bit for bit" tested
    exe "lmproof-experts/lmproof-experts-check"
claim "Qwen's two kinds of attention on this path, the gated delta rule and gated attention, give what lmproof's do for a whole text, bit for bit, whether the text comes whole or in pieces; and the logits of a small random Qwen mixture, in the layout of Qwen3.6's own files, are PyTorch's to 12 digits" tested
    exe "lmproof-experts/lmproof-experts-check"
claim "With weights of 4 bits, a pool of any size still gives the same logits and text, whether each expert lies together in the file or the experts are joined as in MLX's files" tested
    exe "lmproof-experts/lmproof-experts-check"
claim "The groups of 2, 4 and 8 bits made here have the codes, scales and biases that MLX makes of the same numbers" tested
    exe "lmproof-experts/lmproof-experts-check"
claim "Products with matrices of 2, 4 and 8 bytes, or of 2, 4 and 8 bits, a number in C equal their Lean definitions, and so does the making of the groups" tested
    exe "lmproof-experts/lmproof-experts-check"
claim "On any device, a GPU included, the model with its experts fetched through a pool is the same program as the model that has them all: the same calls in the same order, for any size of the pool, any rule for what to keep and any guesses. Asked layer by layer, nothing is assumed of the device. When it may run many layers at once, it has to do what it would have done one by one" proved
    LMProofExperts.Device.generateM_same LMProofExperts.Device.generate_same
claim "lmproof's own arithmetic, run as a device, does the same many layers at once as one by one" proved
    LMProofExperts.cpu_sweeps
claim "On lmproof's own arithmetic, the loop that drives a device writes the model's text" proved
    LMProofExperts.cpu_generate
claim "On a Mac's GPU, in 32-bit floats, products with weights of 4 and 8 bits and the logits of small models are the CPU's but for rounding, and pools of any size give the same bits, layer by layer or many layers at once" tested
    step "lmproof-experts-check.yml" "The GPU against the CPU, products and small models, with many memories"
