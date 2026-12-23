"""Record what transformers computes for one block of ESMFold's folding
trunk (A13), for Lean to match. Run by hand after scripts/fetch-esmfold.sh:

    python3 -I scripts/make-evoformer-fixtures.py

Writes test/evoformer.safetensors: random sequence and pair states for 10
residues (seed 0) and `EsmFoldTriangularSelfAttentionBlock` of
biohub/esmfold_v1's first trunk block on them, with no mask. transformers
5.27.1, torch 2.16.0, float64.
"""
import types
import numpy as np
import torch
from transformers.models.esm.modeling_esmfold import EsmFoldTriangularSelfAttentionBlock
from safetensors.numpy import save_file
from safetensors.torch import load_file

torch.set_default_dtype(torch.float64)
cfg = types.SimpleNamespace(sequence_state_dim=1024, pairwise_state_dim=128, sequence_head_width=32,
                            pairwise_head_width=32, dropout=0.0)
block = EsmFoldTriangularSelfAttentionBlock(cfg)
block.load_state_dict({k: v.double() for k, v in load_file(".lake/esmfold/block0.safetensors").items()})
block.eval()

L = 10
g = torch.Generator().manual_seed(0)
s = torch.randn(1, L, 1024, generator=g)
z = torch.randn(1, L, L, 128, generator=g)
with torch.no_grad():
    s2, z2 = block(s, z)
f = lambda a: np.ascontiguousarray(a[0].numpy(), dtype=np.float64)
save_file({"s": f(s), "z": f(z), "s_out": f(s2), "z_out": f(z2)}, "test/evoformer.safetensors")
print("s_out", s2.flatten()[:3].tolist(), "z_out", z2.flatten()[:3].tolist())
