"""Record what Hugging Face's CLIPModel computes for TinyCLIP
(wkcn/TinyCLIP-ViT-8M-16-Text-3M-YFCC15M, MIT) on two pictures and three
captions, for Lean to match. Run by hand after scripts/fetch-tinyclip.sh:

    python3 -I scripts/make-clip-fixtures.py   # test/tinyclip.safetensors

Each picture is resized (shortest side 224, bicubic) and centre-cropped as
CLIPImageProcessor does, on 8-bit pixels; those 8-bit values are stored (as
F16, which holds them exactly) and Lean does the rest: rescale by 1/255 and
normalise with CLIP's per-channel mean and std. The captions' token ids come
from Hugging Face's tokenizer (Lean does not port CLIP's tokenizer yet). Then,
in float64: both towers' projected embeddings, the logits of every caption
against every picture, and the contrastive loss of the first two pairs (dog
picture with dog caption, car with car).

Hugging Face's eager CLIP attention takes its softmax in float32, so this uses
SDPA, which stays in float64.

Made with transformers 5.27.1, torch 2.16.0, Pillow.
"""
import numpy as np
import torch
from PIL import Image
from safetensors.numpy import save_file
from transformers import CLIPImageProcessor, CLIPModel, CLIPTokenizerFast

DIR = ".lake/tinyclip"
PICTURES = ["picsum_237_400x300.jpg", "car.png"]
CAPTIONS = ["a photo of a dog", "a photo of a car", "a photo of a cat"]
MEAN = np.array([0.48145466, 0.4578275, 0.40821073])
STD = np.array([0.26862954, 0.26130258, 0.27577711])


def pixels(path):
    img = Image.open(path).convert("RGB")
    w, h = img.size
    s = 224 / min(w, h)
    size = (224, int(h * s)) if w <= h else (int(w * s), 224)
    img = img.resize(size, Image.BICUBIC)
    left = (img.size[0] - 224) // 2
    top = (img.size[1] - 224) // 2
    img = img.crop((left, top, left + 224, top + 224))
    return np.asarray(img).astype(np.float64).transpose(2, 0, 1)


def main():
    u8 = np.stack([pixels(f"{DIR}/{p}") for p in PICTURES])
    pix = (u8 / 255 - MEAN[None, :, None, None]) / STD[None, :, None, None]
    proc = CLIPImageProcessor.from_pretrained(DIR)
    want = proc([Image.open(f"{DIR}/{p}").convert("RGB") for p in PICTURES], return_tensors="np")["pixel_values"]
    assert np.abs(want - pix).max() < 1e-5, np.abs(want - pix).max()
    tok = CLIPTokenizerFast.from_pretrained(DIR)
    ids = [tok(c)["input_ids"] for c in CAPTIONS]
    model = CLIPModel.from_pretrained(DIR, dtype=torch.float64, attn_implementation="sdpa").eval()
    x = torch.tensor(pix)
    with torch.no_grad():
        img = model.get_image_features(pixel_values=x).pooler_output
        txt = torch.cat([model.get_text_features(input_ids=torch.tensor([i])).pooler_output for i in ids])
        out = model(pixel_values=x, input_ids=torch.tensor(ids[:2]), return_loss=True)
    i_n = img / img.norm(dim=-1, keepdim=True)
    t_n = txt / txt.norm(dim=-1, keepdim=True)
    logits = model.logit_scale.exp().detach() * t_n @ i_n.T
    assert torch.allclose(logits[:2], out.logits_per_text, rtol=0, atol=1e-12)
    res = {
        "pixels": u8.astype(np.float16),
        "ids": np.array([t for i in ids for t in i], dtype=np.float64),
        "lens": np.array([len(i) for i in ids], dtype=np.float64),
        "image_embeds": img.numpy(),
        "text_embeds": txt.numpy(),
        "logits_per_text": logits.numpy(),
        "loss": out.loss.detach().numpy().reshape(1),
    }
    print("ids", ids, "| caption probabilities per picture", logits.T.softmax(-1).numpy().round(3),
          "| loss", out.loss.item())
    save_file({k: np.ascontiguousarray(v) for k, v in res.items()}, "test/tinyclip.safetensors",
              metadata={"made_by": "transformers 5.27.1, torch 2.16.0",
                        "revision": "a2a8c6eaa2549ad66eb7c31b85022bf58273a26c"})


if __name__ == "__main__":
    main()
