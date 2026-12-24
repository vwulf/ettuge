"""`lean-checkpoint serve`'s test: drive the server over the sample page.
Needs lean and lake on PATH, and the tool built. Standard library only."""
import json, os, re, subprocess, tempfile, threading, time, urllib.error, urllib.request

here = os.path.dirname(os.path.abspath(__file__))
sample = os.path.join(here, "sample", "Sample.lean")
before = open(sample, encoding="utf-8").read()
cache = tempfile.mkdtemp()
srv = subprocess.Popen(
    ["python3", os.path.join(here, "..", "serve", "server.py"), "--tool",
     os.path.join(here, "..", ".lake", "build", "bin", "lean-checkpoint"), sample, "--no-open", "--no-math"],
    stdout=subprocess.PIPE, text=True, env={**os.environ, "XDG_CACHE_HOME": cache})
try:
    url = next(m.group(0) for l in srv.stdout if (m := re.search(r"http://\S+", l)))
    base, token = url.split("/?t=")

    def call(path, body=None, tok=token, **hdr):
        r = urllib.request.Request(base + path, None if body is None else json.dumps(body).encode(), {"X-Live-Token": tok, **hdr})
        try:
            with urllib.request.urlopen(r, timeout=120) as f:
                return f.status, f.read().decode()
        except urllib.error.HTTPError as e:
            return e.code, e.read().decode()

    def ok(path, body):
        code, out = call(path, body)
        assert code == 200, out
        return json.loads(out)

    code, page = call("/?t=" + token)
    assert code == 200 and "window.LIVE=" in page
    assert call("/")[0] == 403, "the page needs the token"
    assert call("/?t=" + token, Host="evil.example")[0] == 403, "another host name is refused"
    report = json.JSONDecoder().raw_decode(page[page.index('id="report">') + len('id="report">'):])[0]
    f = report["files"][0]
    texts = ["\n".join(f["source"].split("\n")[c["codeStart"] - 1:c["codeEnd"]]) for c in f["checkpoints"]]
    assert call("/run", {"i": 0, "texts": texts}, tok="wrong")[0] == 403, "a wrong token is refused"

    said = lambda c: [(m["severity"], m["text"]) for m in c["messages"]]
    # As it is: the same results as collect.
    for i, c in enumerate(f["checkpoints"]):
        r = ok("/run", {"i": i, "texts": texts})["cells"][str(i)]
        assert [t for _, t in said(r)] == [m["text"].strip() for m in c["messages"]], (said(r), c["messages"])
    # A new value: the guard fails, on the right line; putting it back passes.
    edited = [texts[0].replace("triangle 100 = 5050", "triangle 100 = 5051")] + texts[1:]
    r = ok("/run", {"i": 0, "texts": edited})["cells"]["0"]
    bad = [m for m in r["messages"] if m["severity"] == "error"]
    want = next(n for n, l in enumerate(texts[0].split("\n"), 1) if "5050" in l)
    assert len(bad) == 1 and bad[0]["line"] == want, (bad, want)
    # A cell further down re-runs the edited one above it first.
    r = ok("/run", {"i": 2, "texts": [texts[0] + "\ndef added := 7", texts[1], "#eval added"]  + texts[3:]})["cells"]
    assert sorted(r) == ["0", "1", "2"] and said(r["2"]) == [("information", "7")], r
    # Trying something after a cell does not change what later cells see.
    r = ok("/try", {"i": 0, "texts": texts, "text": "def tried := triangle 4\n#eval tried"})["scratch"]
    assert said(r) == [("information", "10")], r
    r = ok("/run", {"i": 1, "texts": [texts[0], "#eval tried"] + texts[2:]})["cells"]["1"]
    assert said(r)[0][0] == "error", r
    # Stop ends a cell that never finishes, and the next run starts Lean again.
    threading.Timer(3, call, ("/stop", {})).start()
    t = time.time()
    code, out = call("/run", {"i": 0, "texts": ["partial def spin (n : Nat) : IO Unit := spin (n + 1)\n#eval spin 0"] + texts[1:]})
    assert code == 400 and "stopped" in out and time.time() - t < 30, out
    assert not [m for m in ok("/run", {"i": 0, "texts": texts})["cells"]["0"]["messages"] if m["severity"] == "error"]
    # Edits are sent as a diff that applies, and the file is untouched.
    sent = json.load(open(ok("/send", {"texts": edited, "note": "try 5051"})["saved"], encoding="utf-8"))
    assert sent["note"] == "try 5051" and "+#guard triangle 100 = 5051" in sent["diff"], sent
    assert call("/send", {"texts": texts, "note": ""})[0] == 400
    assert open(sample, encoding="utf-8").read() == before, "the file must not change"
    print("serve ok")
finally:
    srv.terminate()
    srv.wait(10)
