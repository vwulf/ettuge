"""Record what diffusers computes for Stable Diffusion 3's transformer (MMDiT)
and its flow-matching Euler sampler (A10), for Lean to match. Run by hand
after scripts/fetch-sd3tiny.sh:

    python3 -I scripts/make-dit-fixtures.py

Writes test/sd3-random.safetensors (a 3-layer SD3Transformer2DModel with
torch.manual_seed(0) weights, patch 2, so every kind of block is covered:
two joint blocks and the last, context-free one) and test/dit.safetensors
(inputs and outputs for that model and for hf-internal-testing/tiny-sd3-pipe).
Made with diffusers 0.43.0, torch 2.16.0. Everything runs in float64; the
timestep embedding (float32 in diffusers) is patched to float64.
"""
import math
import numpy as np
import torch
from safetensors.numpy import save_file
from diffusers import SD3Transformer2DModel, FlowMatchEulerDiscreteScheduler
from diffusers.models import embeddings

DIR = ".lake/sd3tiny"
REV = "309fbef85960712c84ff0793d3594951235fff9b"


def timestep_f64(timesteps, embedding_dim, flip_sin_to_cos=False, downscale_freq_shift=1, scale=1,
                 max_period=10000):
    half = embedding_dim // 2
    exponent = -math.log(max_period) * torch.arange(0, half, dtype=torch.float64)
    exponent = exponent / (half - downscale_freq_shift)
    emb = torch.exp(exponent)
    emb = timesteps[:, None].double() * emb[None, :]
    emb = scale * emb
    emb = torch.cat([torch.sin(emb), torch.cos(emb)], dim=-1)
    if flip_sin_to_cos:
        emb = torch.cat([emb[:, half:], emb[:, :half]], dim=-1)
    return emb


embeddings.get_timestep_embedding = timestep_f64


def run(model, name, out, g, H, Lc, steps=4, guidance=3.0):
    """One forward pass, then `steps` Euler steps from noise with
    classifier-free guidance, on the scheduler's sigmas."""
    c = model.config
    x = torch.randn(1, c.in_channels, H, H, generator=g, dtype=torch.float64)
    ctx = torch.randn(2, Lc, c.joint_attention_dim, generator=g, dtype=torch.float64)
    pooled = torch.randn(2, c.pooled_projection_dim, generator=g, dtype=torch.float64)
    sch = FlowMatchEulerDiscreteScheduler(num_train_timesteps=1000, shift=3.0)
    sch.set_timesteps(steps)
    sig = sch.sigmas.double()
    ts = sch.timesteps.double()
    with torch.no_grad():
        v0 = model(x, ctx[1:], pooled[1:], ts[:1]).sample
        lat = x.clone()
        for i in range(steps):
            both = model(lat.repeat(2, 1, 1, 1), ctx, pooled, ts[i].expand(2)).sample
            v = both[0:1] + guidance * (both[1:2] - both[0:1])
            lat = lat + (sig[i + 1] - sig[i]) * v
        # The conditional flow-matching loss at one sigma, as SD3 trains it:
        # x_s = (1 − s) x0 + s ε, target ε − x0.
        x0 = torch.randn(1, c.in_channels, H, H, generator=g, dtype=torch.float64)
        eps = torch.randn(1, c.in_channels, H, H, generator=g, dtype=torch.float64)
        s = 0.3
        xs = (1 - s) * x0 + s * eps
        pred = model(xs, ctx[1:], pooled[1:], torch.tensor([s * 1000], dtype=torch.float64)).sample
        loss = ((pred - (eps - x0)) ** 2).mean()
    for k, v in {"x": x, "ctx": ctx, "pooled": pooled, "sigmas": sig, "timesteps": ts, "v0": v0,
                 "sample": lat, "x0": x0, "eps": eps, "loss": loss.reshape(1)}.items():
        out[f"{name}.{k}"] = v.numpy().reshape(-1).astype(np.float64)


def main():
    out = {}
    g = torch.Generator().manual_seed(0)
    torch.manual_seed(0)
    rnd = SD3Transformer2DModel(sample_size=8, patch_size=2, in_channels=4, num_layers=3, attention_head_dim=8,
                                num_attention_heads=2, joint_attention_dim=12, caption_projection_dim=16,
                                pooled_projection_dim=10, out_channels=4, pos_embed_max_size=12)
    with torch.no_grad():
        for p in rnd.parameters():
            p.mul_(4.0)  # default init is small; larger weights exercise the nonlinearities
    sd = {k: v.detach().float().numpy() for k, v in rnd.state_dict().items()}
    save_file(sd, "test/sd3-random.safetensors", metadata={"made_by": "diffusers 0.43.0, torch 2.16.0, seed 0"})
    rnd = rnd.to(torch.float64).eval()
    run(rnd, "random", out, g, H=8, Lc=5)
    tiny = SD3Transformer2DModel.from_pretrained(DIR, torch_dtype=torch.float64).eval()
    run(tiny, "tiny", out, g, H=8, Lc=7)
    save_file(out, "test/dit.safetensors", metadata={"made_by": "diffusers 0.43.0, torch 2.16.0", "revision": REV})
    print({k: v.shape for k, v in out.items() if k.endswith("loss") or k.endswith("sigmas")})


if __name__ == "__main__":
    main()
