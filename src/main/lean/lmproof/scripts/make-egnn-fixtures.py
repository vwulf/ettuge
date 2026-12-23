"""Record what owkin's VN-EGNN computes (A12), for Lean to match. Run by
hand after scripts/fetch-egnn.sh, with a clone of owkin/apholo-egnn at
f668b794b886d1ea1726656f3e179da7bfb072d8 (MIT):

    python3 -I scripts/make-egnn-fixtures.py /path/to/apholo-egnn

Writes test/egnn.safetensors: a made-up protein of 32 residues (a noisy
helix of Cα atoms; random residue types; random stand-ins for the ESM-2 3B
embeddings, which would need a 3B-parameter model), its graph (each
residue's 10 nearest residues within 10 Å, and every residue to and from
each of 8 virtual nodes on a Fibonacci sphere, unrotated), and
`VNEGNN.forward` of owkin/apholo8-egnn on it, as `VNEGNNPredictor` calls it
(positions divided by 5). torch 2.16.0, torch_geometric 2.8.1, float64.
"""
import sys
import numpy as np
import torch

# torch_geometric 2.8.1 calls torch.jit.script at import, gone from torch 2.16.
if not hasattr(torch.jit, "script"):
    torch.jit.script = lambda f, *a, **k: f
sys.path.insert(0, sys.argv[1] + "/src")
from torch import nn
from torch_geometric.nn import MeanAggregation
from apholo8_egnn.model.vnegnn import VNEGNN
from apholo8_egnn.utils.grid import sample_fibonacci_grid
from safetensors.numpy import save_file
from safetensors.torch import load_file

torch.set_default_dtype(torch.float64)
N, K, D = 32, 8, 2560

model = VNEGNN(input_features=D + 21, node_features=100, edge_features=1, hidden_features=100,
               out_features=100, num_layers=5, dropout=0.1, residual=True, weight_share=False,
               norm_coords=True, norm_coors_scale_init=0.01, norm_feats=True,
               initialization_gain=1.0, act=nn.SiLU, node_aggr=MeanAggregation,
               cord_aggr=MeanAggregation)
model.load_state_dict({k: v.double() for k, v in load_file(".lake/egnn/model.safetensors").items()})
model.eval()

g = torch.Generator().manual_seed(0)
t = torch.arange(N, dtype=torch.float64)
# An α-helix: 3.6 residues a turn, 1.5 Å rise, radius 2.3 Å; plus noise.
ang = 2 * torch.pi * t / 3.6
pos = torch.stack([2.3 * torch.cos(ang), 2.3 * torch.sin(ang), 1.5 * t], 1)
pos = pos + 0.3 * torch.randn(N, 3, generator=g) + torch.tensor([4.0, -2.0, 7.0])
res = torch.randint(0, 21, (N,), generator=g)
esm = 0.3 * torch.randn(N, D, generator=g)
x_atom = torch.cat([torch.nn.functional.one_hot(res, 21).double(), esm], 1)
x_gn = torch.nn.functional.pad(esm.mean(0, keepdim=True).repeat(K, 1), (0, 21))

# Atom-atom edges, source j → target i: the 10 nearest j ≠ i within 10 Å.
dist = torch.cdist(pos, pos)
src, dst = [], []
for i in range(N):
    order = [j for j in torch.argsort(dist[i]).tolist() if j != i and dist[i, j] < 10.0][:10]
    src += order
    dst += [i] * len(order)
edge_aa = torch.tensor([src, dst])
src_a = torch.arange(N).repeat(K)
dst_v = torch.arange(K).repeat_interleave(N)
edge_ag = torch.stack([src_a, dst_v])
edge_ga = torch.stack([dst_v, src_a])
centroid = pos.mean(0)
radius = (pos - centroid).norm(dim=1).max().unsqueeze(0)
pos_gn = sample_fibonacci_grid(centroid, radius, K, random_rotations=False)

with torch.no_grad():
    seg, out_pos, out_x, conf = model(x_atom, pos / 5.0, x_gn, pos_gn / 5.0, edge_aa, edge_ag, edge_ga)
f = lambda a: np.ascontiguousarray(a.detach().numpy(), dtype=np.float64)
save_file({"x_atom": f(x_atom), "pos_atom": f(pos / 5.0), "x_gn": f(x_gn), "pos_gn": f(pos_gn / 5.0),
           "edge_aa": f(edge_aa.double()), "segmentation": f(seg), "pos_gn_out": f(out_pos),
           "x_gn_out": f(out_x), "confidence": f(conf)}, "test/egnn.safetensors")
print("edges", edge_aa.shape[1], "conf", conf.flatten().tolist())
