import Ledger
import TileProof.AgainstHlo
import TileProof.AttentionExact
import TileProof.AttentionHlo
import TileProof.BlockExact
import TileProof.Bounds
import TileProof.Exact
import TileProof.KernelsExact
import TileProof.Semantics
import TileProof.SoftmaxExact
import TileProof.SoftmaxModel

/-! The claims of this package in the stack's ledger, checked as it builds:
[`../ledger`](../ledger). -/

area "tileproof"

claim "The six kernels compute ProofFormer's block, for every shape and tile size, in exact arithmetic" proved
    TileProof.BlockExact.blockProgram_eq_spec
claim "The interpreter agrees with the references in `Float`" tested exe "tileproof/tileproof-check"
claim "Triton's compiler accepts every printed kernel and computes the same" tested
    step "tileproof-check.yml" exe "tileproof/tileproof-compile"
claim "The compiled kernels compute the same on an NVIDIA GPU (run by hand on one A100, Dec 31 2026)" tested
    exe "tileproof/tileproof-cuda"

paper "tileproof-paper"

result "Theorem 3.1" "In bounds" proved TileProof.offset_lt
result "Theorem 3.2" "Injective" proved TileProof.offset_inj
result "Theorem 3.3" "Covered once" proved TileProof.covered_once
result "Lemma 4.1" "What a masked load reads" proved TileProof.loadFrom_get
result "Lemma 4.2" "A write changes its own entry only" proved
    TileProof.MatOf.write_read_self TileProof.MatOf.write_read_other
result "Lemma 4.3" "Sequences of writes" proved TileProof.foldl_writes_read
result "Theorem 4.4" "Stores" proved TileProof.storeInto_read_mem TileProof.storeInto_read_not_mem
result "Theorem 13.1" "The linear kernels" proved
    TileProof.KernelsExact.linear_run TileProof.KernelsExact.linearBiasRelu_run
    TileProof.KernelsExact.linearBiasRes_run
result "Theorem 13.2" "The fused attention kernel" proved
    TileProof.AttentionExact.attentionRes_run TileProof.SoftmaxExact.row_inv TileProof.SoftmaxExact.attOut_eq
result "Theorem 13.3" "Fused attention is jaxproof's program" proved
    TileProof.AttentionHlo.attentionRes_eq_hlo
result "Theorem 13.4" "The six launches are ProofFormer's block" proved
    TileProof.BlockExact.blockProgram_eq_spec

paper "tileproof-proofs"

result "Lemma 3.1" "In bounds" proved TileProof.offset_lt
result "Lemma 3.2" "Distinct lanes, distinct entries" proved TileProof.offset_inj
result "Theorem 3.3" "The grid covers each row once" proved TileProof.covered_once
result "Lemma 4.1" "Tiles" proved TileProof.TileOf.get_ofFn TileProof.loadFrom_get
result "Lemma 4.2" "A write changes its own entry only" proved
    TileProof.MatOf.write_read_self TileProof.MatOf.write_read_other
result "Lemma 4.3" "A list of writes" proved TileProof.foldl_writes_read
result "Theorem 4.4" "Stores" proved TileProof.storeInto_read_mem TileProof.storeInto_read_not_mem
result "Theorem 4.5" "Loops cover each index once" proved TileProof.range_covers
result "Lemma 6.1" "Sums" proved
    TileProof.sumTo_succ TileProof.sumTo_congr TileProof.sumTo_add TileProof.sumTo_blocks
    TileProof.sumTo_trunc
result "Lemma 7.2" "Tile operations" proved
    TileProof.rep_ofFn TileProof.rep_zipWith TileProof.rep_zipWith_row TileProof.rep_dotT
    TileProof.AttentionExact.rep_dot TileProof.AttentionExact.rep_rowFold
    TileProof.AttentionExact.rep_maskCols
result "Lemma 8.1" "The loop leaves the blocked sum" proved
    TileProof.KernelsExact.step_exec TileProof.KernelsExact.loop_fold TileProof.KernelsExact.accLoop_exec
result "Lemma 8.2" "The blocked sum is the plain sum" proved TileProof.KernelsExact.blocked_eq_flat
result "Theorem 9.1" "A tiled grid" proved
    TileProof.KernelsExact.runGrid_eq TileProof.KernelsExact.grid_read TileProof.KernelsExact.runGrid_tiled
result "Theorem 10.1" "The linear kernels" proved
    TileProof.KernelsExact.linear_run TileProof.KernelsExact.linearBiasRelu_run
    TileProof.KernelsExact.linearBiasRes_run
result "Theorem 11.1" "The linear kernels are jaxproof's programs" proved
    TileProof.AgainstHlo.linear_eq_hlo TileProof.AgainstHlo.linearBiasRelu_eq_hlo
    TileProof.AgainstHlo.linearBiasRes_eq_hlo
result "Theorem 12.2" "A model" proved
    (native TileProof.SoftmaxModel.F4.model "for two facts about `Float` that Lean's logic cannot compute")
result "Lemma 13.1" "Loop invariants" proved TileProof.AttentionExact.loop_inv
result "Lemma 13.2" "One iteration" proved TileProof.AttentionExact.loop_step
result "Theorem 13.3" "The kernel computes the recurrence" proved
    TileProof.AttentionExact.program TileProof.AttentionExact.attentionRes_run
result "Lemma 14.1" "Maxima" proved
    TileProof.SoftmaxExact.max_fn TileProof.SoftmaxExact.max_fin_left TileProof.SoftmaxExact.foldl_max_fin
result "Lemma 14.2" "Rescaling" proved TileProof.SoftmaxExact.term_rescale
result "Theorem 14.3" "The invariant" proved TileProof.SoftmaxExact.row_inv
result "Theorem 14.4" "Online softmax is softmax" proved TileProof.SoftmaxExact.attOut_eq
result "Theorem 15.1" "Fused attention is jaxproof's program" proved
    TileProof.AttentionHlo.attentionRes_eq_hlo
result "Lemma 16.1" "One launch" proved
    TileProof.BlockExact.step_linear TileProof.BlockExact.step_attention TileProof.BlockExact.step_relu
    TileProof.BlockExact.step_res
result "Theorem 16.2" "The six launches are jaxproof's block" proved TileProof.BlockExact.block_eq_hlo
result "Theorem 16.3" "The six launches are ProofFormer's block" proved
    TileProof.BlockExact.block_eq_spec TileProof.BlockExact.blockProgram_eq_spec
