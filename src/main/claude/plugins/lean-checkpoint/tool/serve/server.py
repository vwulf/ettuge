"""`lean-checkpoint serve <file.lean>`: the review page with cells you can edit and run.

Collects the file's checkpoints as `collect` does, then serves the page on 127.0.0.1
with one Lean process behind it (Worker.lean). The process keeps the state before
each checkpoint, so a change re-runs only the cell it is in. The file is never written: "Send edits" saves a diff and a note
under ~/.cache/lean-checkpoint/edits/ and prints where, for the agent to read.

Cells run arbitrary Lean, so the server answers only this machine, only for its own
Host name, and only with the random token in the URL it prints. Standard library only.
"""
import argparse, datetime, difflib, json, os, secrets, signal, subprocess, sys, tempfile, threading, webbrowser
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HERE = os.path.dirname(os.path.abspath(__file__))


class Stopped(Exception):
    pass


class Kernel:
    """The Lean process, and which text each segment last ran with."""

    def __init__(self, cwd, module, file):
        self.cwd, self.module = cwd, module
        self.lock = threading.Lock()
        self.proc, self.ran = None, []
        lines = file["source"].split("\n")
        self.cps = file["checkpoints"]
        # What comes before each checkpoint's code: the header and any text between.
        self.before, end = [], 0
        for c in self.cps:
            self.before.append(lines[end:c["codeStart"] - 1])
            end = c["codeEnd"]
        self.original = ["\n".join(lines[c["codeStart"] - 1:c["codeEnd"]]) for c in self.cps]

    def start(self):
        if self.proc and self.proc.poll() is None:
            return
        self.ran = []
        self.proc = subprocess.Popen(
            ["lake", "env", "lean", "--run", os.path.join(HERE, "Worker.lean"), self.module],
            cwd=self.cwd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True,
            encoding="utf-8", start_new_session=True)

    def stop(self):
        p = self.proc
        if p and p.poll() is None:
            try:
                os.killpg(p.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            p.wait()

    def ask(self, **req):
        try:
            self.proc.stdin.write(json.dumps(req) + "\n")
            self.proc.stdin.flush()
            for line in self.proc.stdout:
                if line.startswith("@@LC "):
                    r = json.loads(line[5:])
                    if not r["ok"]:
                        raise RuntimeError(r["error"])
                    return r
        except (BrokenPipeError, ValueError):
            pass
        raise Stopped("Lean stopped. The next run starts it again.")

    def segment(self, i, text):
        """Run checkpoint i; messages are numbered from the first line of its code."""
        pre = self.before[i]
        r = self.ask(op="seg", i=i, text="\n".join(pre + [text]) + "\n")
        self.ran = self.ran[:i] + [text]
        for m in r["messages"]:
            m["line"] -= len(pre)
            m["endLine"] -= len(pre)
        return r

    def bring_up(self, i, texts):
        """Make the state before checkpoint i come from `texts`; returns what was re-run."""
        self.start()
        same = 0
        while same < min(i, len(self.ran)) and self.ran[same] == texts[same]:
            same += 1
        return {k: self.segment(k, texts[k]) for k in range(same, i)}

    def run(self, i, texts):
        with self.lock:
            out = self.bring_up(i, texts)
            out[i] = self.segment(i, texts[i])
            return out

    def scratch(self, i, texts, text):
        with self.lock:
            out = self.bring_up(i + 1, texts)
            return out, self.ask(op="try", i=i, text=text + "\n")

    def warm(self):
        """Run the file as it is, one cell per lock, so a person's run can go first."""
        try:
            for i in range(len(self.cps)):
                with self.lock:
                    if len(self.ran) == i:
                        self.start()
                        self.segment(i, self.original[i])
        except (Stopped, RuntimeError):
            pass


def save_edits(path, file, texts, note):
    """Write the person's edits as a diff of the file, with their note."""
    old = file["source"].split("\n")
    new, end = [], 0
    for c, t in zip(file["checkpoints"], texts):
        new += old[end:c["codeStart"] - 1] + t.split("\n")
        end = c["codeEnd"]
    new += old[end:]
    diff = "\n".join(difflib.unified_diff(old, new, "a/" + file["path"], "b/" + file["path"], lineterm=""))
    if not diff and not note.strip():
        raise ValueError("Nothing to send: no cell differs from the file, and there is no note.")
    d = os.path.join(os.environ.get("XDG_CACHE_HOME") or os.path.expanduser("~/.cache"), "lean-checkpoint", "edits")
    os.makedirs(d, exist_ok=True)
    now = datetime.datetime.now()
    out = os.path.join(d, f"{file['module']}-{now:%Y%m%d-%H%M%S-%f}.json")
    with open(out, "w", encoding="utf-8") as f:
        json.dump({"file": path, "at": now.astimezone().isoformat(timespec="seconds"), "note": note.strip(), "diff": diff}, f, indent=1, ensure_ascii=False)
    print(f"lean-checkpoint: edits sent: {out}", flush=True)
    return out


def package_dir(path):
    d = os.path.dirname(path)
    while not any(os.path.exists(os.path.join(d, f)) for f in ("lakefile.toml", "lakefile.lean")):
        if os.path.dirname(d) == d:
            sys.exit(f"lean-checkpoint: no lakefile above {path}")
        d = os.path.dirname(d)
    return d


def main():
    ap = argparse.ArgumentParser(prog="lean-checkpoint serve")
    ap.add_argument("--tool", required=True, help=argparse.SUPPRESS)
    ap.add_argument("file")
    ap.add_argument("--workspace")
    ap.add_argument("--name")
    ap.add_argument("--paper", action="append", default=[])
    ap.add_argument("--no-math", action="store_true")
    ap.add_argument("--port", type=int, default=0)
    ap.add_argument("--no-open", action="store_true")
    a = ap.parse_args()
    path = os.path.realpath(a.file)
    with tempfile.TemporaryDirectory() as tmp:
        rep, page = os.path.join(tmp, "report.json"), os.path.join(tmp, "page.html")
        cmd = [a.tool, "collect", path, "--out", rep, "--html", page]
        for k, v in (("--workspace", a.workspace), ("--name", a.name)):
            cmd += [k, v] if v else []
        for p in a.paper:
            cmd += ["--paper", p]
        cmd += ["--no-math"] if a.no_math else []
        subprocess.run(cmd)  # exits 1 when a checkpoint fails; the page still opens
        if not os.path.exists(page):
            sys.exit("lean-checkpoint: collect wrote no page")
        with open(rep, encoding="utf-8") as f:
            file = json.load(f)["files"][0]
        with open(page, encoding="utf-8") as f:
            html = f.read()
    if file["buildError"]:
        sys.exit("lean-checkpoint: the file's imports did not build, so there is nothing to run")
    if not file["checkpoints"]:
        sys.exit("lean-checkpoint: no checkpoints in this file")
    token = secrets.token_urlsafe(24)
    mark = '<script type="application/json" id="report">'
    html = html.replace(mark, f'<script>window.LIVE={json.dumps(token)}</script>\n{mark}', 1).encode()
    kernel = Kernel(os.path.realpath(a.workspace) if a.workspace else package_dir(path), file["module"], file)
    n = len(kernel.cps)

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def reply(self, code, body, kind="application/json"):
            self.send_response(code)
            self.send_header("Content-Type", kind + "; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            self.send_header("Referrer-Policy", "no-referrer")
            self.end_headers()
            self.wfile.write(body)

        def local(self):
            return self.headers.get("Host") in (f"127.0.0.1:{port}", f"localhost:{port}")

        def do_GET(self):
            if self.local() and secrets.compare_digest(self.path.encode(), f"/?t={token}".encode()):
                self.reply(200, html, "text/html")
            else:
                self.reply(403, b'{"error": "Open the address lean-checkpoint serve printed."}')

        def do_POST(self):
            if not self.local() or not secrets.compare_digest(self.headers.get("X-Live-Token", "").encode(), token.encode()):
                return self.reply(403, b'{"error": "wrong token"}')
            try:
                req = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))) or b"{}")
                if self.path == "/stop":
                    kernel.stop()
                    return self.reply(200, b"{}")
                texts = req["texts"]
                if len(texts) != n or not all(isinstance(t, str) for t in texts):
                    raise ValueError("bad request")
                if self.path == "/send":
                    return self.reply(200, json.dumps({"saved": save_edits(path, file, texts, str(req.get("note", "")))}).encode())
                i = int(req["i"])
                if not 0 <= i < n:
                    raise ValueError("bad request")
                if self.path == "/run":
                    out = {"cells": kernel.run(i, texts)}
                elif self.path == "/try":
                    cells, r = kernel.scratch(i, texts, str(req["text"]))
                    out = {"cells": cells, "scratch": r}
                else:
                    raise ValueError("no such path")
                self.reply(200, json.dumps(out).encode())
            except (Stopped, RuntimeError, ValueError, KeyError, TypeError) as e:
                self.reply(400, json.dumps({"error": str(e)}).encode())

    server = ThreadingHTTPServer(("127.0.0.1", a.port), Handler)
    server.daemon_threads = True
    port = server.server_address[1]
    url = f"http://127.0.0.1:{port}/?t={token}"
    threading.Thread(target=kernel.warm, daemon=True).start()
    print(f"lean-checkpoint serve: {url}\nEdits stay in the page; the file is not changed. Ctrl-C to stop.", flush=True)
    if not a.no_open:
        webbrowser.open(url)
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        kernel.stop()


main()
