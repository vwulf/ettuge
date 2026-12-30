"""The least and the most pods of an app at any moment, from `kubectl get pods --watch`.

Reads the watch's events, one JSON object after another, until its input ends or it is
told to stop, and prints `serving-least alive-most`. Counting begins once as many serve
as the first argument says.
"""
import json, signal, sys

want = int(sys.argv[1])
pods, least, most = {}, None, 0


def done(*_):
    print(least, most, flush=True)
    sys.exit(0)


signal.signal(signal.SIGTERM, done)
text, decoder = "", json.JSONDecoder()
for line in sys.stdin:
    text += line
    while text.strip():
        try:
            event, end = decoder.raw_decode(text.lstrip())
        except json.JSONDecodeError:
            break
        text = text.lstrip()[end:]
        pod, uid = event["object"], event["object"]["metadata"]["uid"]
        stopping = "deletionTimestamp" in pod["metadata"]
        if event["type"] == "DELETED" or stopping or pod["status"].get("phase") in ("Failed", "Succeeded"):
            pods.pop(uid, None)
        else:
            pods[uid] = any(c["type"] == "Ready" and c["status"] == "True" for c in pod["status"].get("conditions", []))
        serving = sum(pods.values())
        if least is None and serving >= want:
            least, most = serving, len(pods)
        if least is not None:
            least, most = min(least, serving), max(most, len(pods))
done()
