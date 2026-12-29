"""A local server for one model with the part of OpenAI's chat API that EleAi uses, so that
Lean programs can be measured with the same weights and arithmetic as run.py.

    python3 serve.py MODEL_DIR [PORT]        # then ELE_AI_BASE_URL=http://127.0.0.1:PORT/v1

Greedy, one request at a time. When a tool call is required, the last tool's arguments are
filled in field by field: the model picks true or false, and writes strings up to the closing
quote. So a small model always calls the tool correctly, and what is measured is its reading.
"""
import json
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer

import torch
from transformers import AutoModelForCausalLM, AutoTokenizer

path, port = sys.argv[1], int(sys.argv[2]) if len(sys.argv) > 2 else 8080
tok = AutoTokenizer.from_pretrained(path)
model = AutoModelForCausalLM.from_pretrained(path, dtype=torch.bfloat16).eval()


def ids(text):
    return tok(text, return_tensors="pt", add_special_tokens=False).input_ids


def generate(text, limit, **kw):
    x = ids(text)
    y = model.generate(x, attention_mask=torch.ones_like(x), max_new_tokens=limit, do_sample=False,
                       repetition_penalty=1.0, pad_token_id=tok.eos_token_id, **kw)
    return x.shape[1], y[0, x.shape[1]:]


def fill(schema, text, used):
    """`text` with a value of `schema` written after it."""
    kind = schema.get("type")
    if kind == "object":
        for n, (name, s) in enumerate(schema["properties"].items()):
            text = fill(s, text + ("{" if n == 0 else ", ") + json.dumps(name) + ": ", used)
        return text + "}"
    if kind == "boolean":
        text = text.rstrip(" ")
        x = ids(text)
        p = model(x, logits_to_keep=1).logits[0, -1]
        used[0] += x.shape[1]
        used[1] += 1
        yes, no = (ids(w)[0, 0] for w in (" true", " false"))
        return text + (" true" if p[yes] > p[no] else " false")
    if kind == "string":
        n, y = generate(text + '"', 48, stop_strings=['"', "\n"], tokenizer=tok)
        used[0] += n
        used[1] += len(y)
        value = tok.decode(y, skip_special_tokens=True).split('"')[0].split("\n")[0]
        return text + json.dumps(value.replace("\\", ""), ensure_ascii=False)
    raise ValueError(f"no way to fill {schema}")


def complete(r):
    messages = [dict(role=m["role"], content=m["content"]) for m in r["messages"]]
    used = [0, 0]
    if r.get("tools") and r.get("tool_choice") == "required":
        f = r["tools"][-1]["function"]
        messages[-1]["content"] += "\n\nReply in JSON, by this schema: " + json.dumps(f["parameters"])
        start = tok.apply_chat_template(messages, tokenize=False, add_generation_prompt=True)
        args = fill(f["parameters"], start, used)[len(start):]
        message = dict(role="assistant", content="", tool_calls=[
            dict(id="call", type="function", function=dict(name=f["name"], arguments=args))])
    else:
        start = tok.apply_chat_template(messages, tokenize=False, add_generation_prompt=True)
        used[0], y = generate(start, r.get("max_tokens") or 256)
        used[1] = len(y)
        message = dict(role="assistant", content=tok.decode(y, skip_special_tokens=True))
    return dict(choices=[dict(index=0, message=message, finish_reason="stop")],
                usage=dict(prompt_tokens=used[0], completion_tokens=used[1]))


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def do_POST(self):
        try:
            with torch.inference_mode():
                code, body = 200, complete(json.loads(self.rfile.read(int(self.headers["Content-Length"]))))
        except (ValueError, KeyError) as e:
            code, body = 400, dict(error=dict(message=str(e)))
        body = json.dumps(body, ensure_ascii=False).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args):
        pass


print("ready", flush=True)
HTTPServer(("127.0.0.1", port), Handler).serve_forever()
