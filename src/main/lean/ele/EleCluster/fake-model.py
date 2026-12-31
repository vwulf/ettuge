"""A stand-in for a model server, for check-services.sh and check-secrets.sh: it answers chat completions with the
question, as a stream if asked. It listens on one port that its Service names, and on one that it does not. If there is a key in /key/token, it answers only who shows that."""
import json, os, sys, threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

class Model(BaseHTTPRequestHandler):
    def answer(self, kind, body):
        self.send_response(200); self.send_header("content-type", kind); self.send_header("content-length", str(len(body)))
        self.end_headers(); self.wfile.write(body)
    def do_GET(self): self.answer("text/plain", f"I am {sys.argv[1]}\n".encode())
    def do_POST(self):
        q = json.loads(self.rfile.read(int(self.headers["content-length"])))
        text = f"{sys.argv[1]} read '{q['messages'][-1]['content']}'"
        if os.path.exists("/key/token") and self.headers["authorization"] != "Bearer " + open("/key/token").read().strip():
            self.send_error(401)
        elif self.path != "/v1/chat/completions": self.send_error(404)
        elif q.get("stream"):
            parts = [{"choices": [{"delta": {"content": w + " "}}]} for w in text.split(" ")]
            self.answer("text/event-stream", "".join(f"data: {json.dumps(p)}\n\n" for p in parts).encode() + b"data: [DONE]\n\n")
        else: self.answer("application/json", json.dumps({"choices": [{"message": {"role": "assistant", "content": text}, "finish_reason": "stop"}]}).encode())

threading.Thread(target=ThreadingHTTPServer(("", 9090), Model).serve_forever, daemon=True).start()
ThreadingHTTPServer(("", 8080), Model).serve_forever()
