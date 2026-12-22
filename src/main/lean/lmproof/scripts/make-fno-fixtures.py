"""Record what neuraloperator computes for a Fourier neural operator (A11),
for Lean to match. Run by hand after scripts/fetch-fno.sh:

    python3 -I scripts/make-fno-fixtures.py

Writes test/fno-random.safetensors (a small random FNO with
torch.manual_seed(0): 3 blocks of 8 channels, 6 × 6 modes, 3 inputs, 2
outputs) and test/fno.safetensors (inputs and outputs for it, on a 16 × 20
grid, and for polymathic-ai/FNO-turbulent_radiative_layer_2D on a 32 × 48
grid). Made with neuraloperator 0.3.0 (the version The Well trained with),
torch 2.16.0, in float64: neuraloperator builds the spectral output in
complex64 whatever the input, so the script makes that complex128.
"""
import json
import sys
import types
import torch

# neuraloperator 0.3.0 imports wandb (logging) and torch_harmonics (spherical
# convolutions) at the top; neither is used by an FNO.
sys.modules.setdefault("wandb", types.ModuleType("wandb"))
_th = types.ModuleType("torch_harmonics")
_th.__path__ = []
_th.RealSHT = _th.InverseRealSHT = None
_the = types.ModuleType("torch_harmonics.examples")
_the.ShallowWaterSolver = None
sys.modules.setdefault("torch_harmonics", _th)
sys.modules.setdefault("torch_harmonics.examples", _the)
import neuralop.layers.spectral_convolution as sc
from neuralop.models import FNO
from safetensors.numpy import save_file
from safetensors.torch import load_file

torch.set_default_dtype(torch.float64)
# `out_dtype = torch.cfloat` in SpectralConv.forward: float64 all the way.
sc.torch = type("T", (), {k: getattr(torch, k) for k in dir(torch) if not k.startswith("__")})
sc.torch.cfloat = torch.cdouble

DIR = ".lake/fno"


def run(model, x):
    with torch.no_grad():
        return model(x)


def main():
    out = {}
    # A small random FNO: every part, modes smaller than the grid, an even and odd width.
    torch.manual_seed(0)
    small = FNO(n_modes=(6, 6), in_channels=3, out_channels=2, hidden_channels=8,
                lifting_channels=16, projection_channels=16, n_layers=3).double()
    # Make the spectral weights matter as much as the skips.
    with torch.no_grad():
        for p in small.fno_blocks.convs.weight:
            p.tensor.mul_(8.0)
    w = {k: v.double().contiguous().numpy() for k, v in small.state_dict().items()
         if not k.endswith("_metadata")}
    save_file(w, "test/fno-random.safetensors")
    x = torch.randn(1, 3, 16, 20)
    out["random.x"] = x.numpy()[0]
    out["random.y"] = run(small, x).numpy()[0]

    # The trained checkpoint.
    cfg = json.load(open(f"{DIR}/config.json"))
    big = FNO(n_modes=(cfg["modes1"], cfg["modes2"]), in_channels=cfg["dim_in"],
              out_channels=cfg["dim_out"], hidden_channels=cfg["hidden_channels"]).double()
    sd = {k.removeprefix("model."): v.double() for k, v in load_file(f"{DIR}/model.safetensors").items()}
    missing, unexpected = big.load_state_dict(sd, strict=False)
    missing = [k for k in missing if not k.endswith("_metadata")]
    assert not missing and not unexpected, (missing, unexpected)
    torch.manual_seed(1)
    x = torch.randn(1, cfg["dim_in"], 32, 48)
    out["trl.x"] = x.numpy()[0]
    out["trl.y"] = run(big, x).numpy()[0]
    save_file({k: v.copy() for k, v in out.items()}, "test/fno.safetensors")
    print({k: v.shape for k, v in out.items()})
    print("random state dict:", {k: tuple(v.shape) for k, v in w.items()})


if __name__ == "__main__":
    main()
