"""Record what Hugging Face's ViTForImageClassification computes for ViT-Tiny
(WinKawaks/vit-tiny-patch16-224, Apache 2.0) on one photo, for Lean to match.
Run by hand after scripts/fetch-vittiny.sh:

    python3 -I scripts/make-vit-fixtures.py   # test/vittiny.safetensors

The photo is resized to 224 x 224 as ViTImageProcessor does (PIL, bilinear,
on 8-bit pixels); those 8-bit values are stored (as F16, which holds them
exactly), so Lean needs no JPEG decoder and does the rest itself: rescale by
1/255 and normalise with mean 0.5, std 0.5. Then, in float64: the first four
tokens after the embeddings (class token and three patches), the final
class-token state, all 1000 logits and the top 5.

Hugging Face's eager ViT attention takes its softmax in float32, so this uses
SDPA, which stays in float64. The stored pixels are checked against
ViTImageProcessor's own output.

Made with transformers 5.27.1, torch 2.16.0, Pillow.
"""
import numpy as np
import torch
from PIL import Image
from safetensors.numpy import save_file
from transformers import ViTForImageClassification, ViTImageProcessor

DIR = ".lake/vittiny"
PHOTO = f"{DIR}/picsum_237_400x300.jpg"


def main():
    img = Image.open(PHOTO).convert("RGB")
    u8 = np.asarray(img.resize((224, 224), Image.BILINEAR)).astype(np.float64).transpose(2, 0, 1)
    pix = (u8 / 255 - 0.5) / 0.5
    proc = ViTImageProcessor(do_resize=True, size={"height": 224, "width": 224}, resample=Image.BILINEAR,
                             image_mean=[0.5] * 3, image_std=[0.5] * 3)
    want = proc(img, return_tensors="np")["pixel_values"][0]
    assert np.abs(want - pix).max() < 1e-6, np.abs(want - pix).max()
    model = ViTForImageClassification.from_pretrained(DIR, dtype=torch.float64, attn_implementation="sdpa").eval()
    x = torch.tensor(pix[None])
    with torch.no_grad():
        emb = model.vit.embeddings(x)
        out = model(x, output_hidden_states=True)
        cls = model.vit.layernorm(out.hidden_states[-1])[0, 0]
    l = out.logits[0]
    top5 = torch.topk(l, 5).indices
    res = {
        "pixels": u8.astype(np.float16),
        "embeddings": emb[0, :4].numpy(),
        "cls": cls.numpy(),
        "logits": l.numpy(),
        "top5": top5.numpy().astype(np.float64),
    }
    print("top 5", [model.config.id2label[i] for i in top5.tolist()])
    tensors = {k: np.ascontiguousarray(v) for k, v in res.items()}
    save_file(tensors, "test/vittiny.safetensors",
              metadata={"made_by": "transformers 5.27.1, torch 2.16.0",
                        "revision": "77d1485af66b34d4ed0fe95dbb0c60c7496f950b"})


if __name__ == "__main__":
    main()
