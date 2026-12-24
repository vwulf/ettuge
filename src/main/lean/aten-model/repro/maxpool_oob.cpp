// libtorch's max_pool2d_with_indices_backward writes outside its result.
//
// With dilation, a pooling window can lie wholly in the padding. The forward
// then returns -inf for that window together with an index past the end of the
// input plane. Handed those indices, the backward kernel adds the gradient at
// that index without a bounds check, outside grad_input.
//
// To see the write without relying on a crash, grad_input is a view at the
// start of a larger buffer whose tail is filled with a guard value. The
// backward's out= variant writes into that view; anything that changes the
// tail was written out of bounds. Exit status 1 means the bug is present.
// Reported upstream: https://github.com/pytorch/pytorch/issues/211042
#include <torch/torch.h>
#include <cstdio>
#include <string>

static std::string show(const at::Tensor& t) {
    auto f = t.flatten().to(torch::kFloat64);
    std::string r = "[";
    for (int64_t i = 0; i < f.numel(); ++i) {
        char b[32];
        std::snprintf(b, sizeof b, "%s%g", i ? ", " : "", f[i].item<double>());
        r += b;
    }
    return r + "]";
}

int main() {
    auto f64 = torch::TensorOptions().dtype(torch::kFloat64);
    // N=1, C=1, H=1, W=6; kernel 2x2, stride 2x1, padding 1x1, dilation 2x2.
    auto x = torch::arange(1, 7, f64).reshape({1, 1, 1, 6});
    std::vector<int64_t> k{2, 2}, s{2, 1}, p{1, 1}, d{2, 2};
    auto [y, idx] = at::max_pool2d_with_indices(x, k, s, p, d, false);
    std::printf("output  %s\n", show(y).c_str());
    std::printf("indices %s\n", show(idx).c_str());

    const int64_t plane = 6, guard = 16;
    bool past = (idx >= plane).any().item<bool>();
    std::printf("indices past the plane of %lld: %s\n", (long long)plane, past ? "yes" : "no");

    auto buf = torch::full({plane + guard}, -7.0, f64);
    auto gradInput = buf.narrow(0, 0, plane).view({1, 1, 1, 6});
    gradInput.zero_();
    auto g = torch::ones_like(y);
    at::max_pool2d_with_indices_backward_out(gradInput, g, x, k, s, p, d, false, idx);

    auto tail = buf.narrow(0, plane, guard);
    auto changed = (tail != -7.0).nonzero().flatten();
    std::printf("grad_input %s\n", show(gradInput).c_str());
    std::printf("guard      %s\n", show(tail).c_str());
    if (changed.numel() > 0) {
        std::printf("FAIL: the backward wrote %lld entr%s past grad_input, at offsets",
                    (long long)changed.numel(), changed.numel() == 1 ? "y" : "ies");
        for (int64_t i = 0; i < changed.numel(); ++i)
            std::printf(" %lld", (long long)(plane + changed[i].item<int64_t>()));
        std::printf("\n");
        return 1;
    }
    std::printf("ok: nothing written past grad_input\n");
    return 0;
}
