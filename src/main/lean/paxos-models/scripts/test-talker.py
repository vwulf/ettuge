#!/usr/bin/env python3
"""talker.py on a tiny Qwen3.5 with random weights: sharing the beginning and other agents' turns change no answer."""
import pathlib, sys
sys.path.insert(0, str(pathlib.Path(__file__).parent))
import mlx.core as mx, numpy as np
from mlx_lm.models import qwen3_5
import talker

mx.random.seed(1)
text = dict(model_type="qwen3_5_text", hidden_size=64, intermediate_size=128, num_hidden_layers=8, num_attention_heads=4, num_key_value_heads=2,
            head_dim=32, linear_key_head_dim=16, linear_value_head_dim=16, linear_num_key_heads=4, linear_num_value_heads=4,
            linear_conv_kernel_dim=4, full_attention_interval=4, vocab_size=300, rms_norm_eps=1e-6, tie_word_embeddings=True,
            max_position_embeddings=4096, rope_parameters=dict(type="default", mrope_section=[11, 11, 10], rope_theta=10000, partial_rotary_factor=0.25))
model = qwen3_5.Model(qwen3_5.ModelArgs.from_dict(dict(model_type="qwen3_5", text_config=text)))
mx.eval(model.parameters())


class Tok:
    eos_token_ids = {299}
    def encode(self, t, add_special_tokens=False): return [298] if t == "<|im_end|>" else list(t.encode())
    def decode(self, ids): return "".join(chr(0x4e00 + i) for i in ids)


def talk(first, system, lines, others):
    T = talker.Talker(model, Tok(), first)
    T.begin(1, system)
    T.begin(2, "somebody else")
    out = []
    for l in lines:
        out.append(T.answer(1, l, True))
        if others:
            T.answer(2, l, True)
            T.answer(1, "forget this", False)
    return out


lines = ["PREPARE 1", "ACCEPT 1 MANGO", "CHOSEN MANGO"]
plain = talk("", "The text that all share. You are 1.", lines, False)
assert plain == talk("", "The text that all share. You are 1.", lines, True)
assert plain == talk("The text that all share. ", "You are 1.", lines, True)
assert len(set(plain)) == 3, "the tiny model says the same to everything, so this shows nothing"

# A thought is as long as allowed, and is forgotten: asked again, the same thought and the same answer.
T = talker.Talker(model, Tok(), "", 5)
T.begin(1, "You are 1.")
a = T.answer(1, lines[0], False), T.thought
assert len(a[1]) == 5 and a == (T.answer(1, lines[0], False), T.thought)
print("talker: same answers")
