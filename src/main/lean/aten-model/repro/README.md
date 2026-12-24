# libtorch: `max_pool2d_with_indices_backward` writes outside its result

Found by tier M7 of the aten-model check (see the README one level up). This is
a standalone C++ test against libtorch 2.15.0 on the CPU. It **fails while the
bug is present** (exit status 1). Reported upstream as
[pytorch/pytorch#211042](https://github.com/pytorch/pytorch/issues/211042).

```bash
(cd ../../torchproof && ./scripts/build-shim.sh)   # fetches libtorch, once
./run.sh
```

## What happens

With dilation, a pooling window can lie wholly in the padding. For a 1×1×1×6
input, kernel 2×2, stride 2×1, padding 1×1 and dilation 2×2, every output
window is in the padding along the height. libtorch's forward returns −∞ for
each, and indices `[7, 6, 7, 8, 9, 10]`: all past the end of the 6-entry
input plane. The aten-model's forward agrees with that bit for bit, so the
indices are what libtorch means to return.

Handed those indices, the CPU backward kernel adds each gradient at its index
without a bounds check, so it writes past the end of `grad_input`. The test
makes that visible without waiting for a crash: `grad_input` is the head of a
larger buffer whose tail holds a guard value, and it calls the `out=` variant.
After the call the guard has changed at offsets 6 to 10, and offset 7 has
received two gradients:

```
output  [-inf, -inf, -inf, -inf, -inf, -inf]
indices [7, 6, 7, 8, 9, 10]
indices past the plane of 6: yes
grad_input [0, 0, 0, 0, 0, 0]
guard      [-6, -5, -6, -6, -6, -7, -7, -7, -7, -7, -7, -7, -7, -7, -7, -7]
FAIL: the backward wrote 5 entries past grad_input, at offsets 6 7 8 9 10
```

With a freshly allocated `grad_input` the same writes land in whatever the
allocator put next. In the aten-model check that corrupted the heap: a later
tensor read aborted with "Cannot increase refcount after it reached zero"
(3 of 3 runs), and a 3,000-seed run segfaulted.

PyTorch's Python decomposition of the same backward (`scatter_add` into each
plane) raises "index out of bounds" on these indices instead.

## Possible fixes

Either the forward should not report an out-of-plane index for an all-padding
window, or the backward should bounds-check the indices it is given (or both).
