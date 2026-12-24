"""Reruns the three PyTorch bugs told in part 1. Usage: python part1_check.py [bce|sixth|lockers|lockers-compiled]"""
import sys
import torch
import torch.nn.functional as F

f64 = torch.float64
which = sys.argv[1] if len(sys.argv) > 1 else "all"
print("torch", torch.__version__)


def show(name, f):
    try:
        print(f"  {name}: {f()}")
    except Exception as e:
        print(f"  {name}: raises {type(e).__name__}: {str(e).splitlines()[0][:120]}")


if which in ("all", "bce"):
    print("binary cross entropy of 1.5, which is not a probability")

    def step(loss_fn):
        w = torch.tensor([1.5], dtype=f64, requires_grad=True)
        loss = loss_fn(w, torch.ones(1, dtype=f64))
        loss.backward()
        return f"loss {loss.item()}, gradient {w.grad.item()}"

    show("eager", lambda: step(F.binary_cross_entropy))
    show("compiled", lambda: step(torch.compile(lambda p, t: F.binary_cross_entropy(p, t))))

if which in ("all", "sixth"):
    print("gradient of hardsigmoid at 0, in float64 (should be 1/6)")

    def grad(f):
        x = torch.zeros(1, dtype=f64, requires_grad=True)
        f(x).backward()
        return f"{x.grad.item():.17f}"

    show("eager", lambda: grad(F.hardsigmoid))
    show("compiled", lambda: grad(torch.compile(lambda x: F.hardsigmoid(x))))

geometry = dict(kernel_size=(2, 2), stride=(2, 1), padding=(1, 1), dilation=(2, 2))
if which in ("all", "lockers"):
    print("max pooling, six entries, windows wholly in the padding")
    x = torch.randn(1, 1, 1, 6, dtype=f64)
    out, idx = F.max_pool2d(x, **geometry, return_indices=True)
    print("  values", out.flatten().tolist(), "indices", idx.flatten().tolist())
    # The result is the head of a longer row, so the stray writes stay in our own memory.
    row = torch.full((32,), -7.0, dtype=f64)
    torch.ops.aten.max_pool2d_with_indices_backward.grad_input(
        torch.arange(1.0, 7.0, dtype=f64).view(out.shape), x, [2, 2], [2, 1], [1, 1], [2, 2], False, idx,
        grad_input=row[:6].view(1, 1, 1, 6))
    print("  result", row[:6].tolist(), "beyond it", row[6:14].tolist())

if which in ("all", "lockers-compiled"):
    print("the same pooling, compiled")

    def pool():
        x = torch.randn(1, 1, 1, 6, dtype=f64, requires_grad=True)
        torch.compile(lambda q: F.max_pool2d(q, **geometry).sum())(x).backward()
        return x.grad.tolist()

    show("compiled", pool)
