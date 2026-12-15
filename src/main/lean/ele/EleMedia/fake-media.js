// A fake YouTube Data API, Spotify Web API and streaming server, for ele-media's CI checks.
//
//   FAKE_PORT=3920 node EleMedia/fake-media.js
//
// /youtube/v3/channels, /youtube/v3/playlistItems (three pages of two videos; needs X-Goog-Api-Key: KEY)
// /accounts/api/token (Basic id:secret, form grant_type=client_credentials)
// /v1/episodes/:id, /v1/shows/:id, /v1/shows/:id/episodes (three pages via `next`; needs Bearer TOK)
// /split-sse  Server-Sent Events written in pieces that cut a UTF-8 character and a CRLF in two
// /ndjson     NDJSON values, one every 100 ms
// Every request is logged to stderr as "METHOD URL", so CI can count pages.
const http = require("http");
const port = Number(process.env.FAKE_PORT || 3920);

const videos = [1, 2, 3, 4, 5, 6].map((n) => ({
  snippet: { title: `ಉಪನ್ಯಾಸ ${n}`, publishedAt: `2024-01-0${n}T00:00:00Z`, resourceId: { videoId: `v${n}` } },
}));
const episodes = [6, 5, 4, 3, 2, 1].map((n) => ({
  id: `e${n}`, name: `Episode ${n}`, release_date: `2026-12-0${n}`, duration_ms: n * 61000,
}));

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

http.createServer(async (req, res) => {
  console.error(`${req.method} ${req.url}`);
  const url = new URL(req.url, `http://127.0.0.1:${port}`);
  const json = (code, body) => { res.writeHead(code, { "content-type": "application/json" }); res.end(JSON.stringify(body)); };
  let body = "";
  for await (const c of req) body += c;

  if (url.pathname.startsWith("/youtube/")) {
    if (req.headers["x-goog-api-key"] !== "KEY" || url.searchParams.has("key")) return json(403, { error: { code: 403, message: "bad key" } });
    if (url.pathname === "/youtube/v3/channels") {
      if (url.searchParams.get("forHandle") !== "@ettuge") return json(200, { items: [] });
      return json(200, { items: [{ id: "UC1", snippet: { title: "ettuge" }, contentDetails: { relatedPlaylists: { uploads: "UU1" } } }] });
    }
    if (url.pathname === "/youtube/v3/playlistItems") {
      const page = Number(url.searchParams.get("pageToken") || 0);
      const items = videos.slice(page * 2, page * 2 + 2);
      return json(200, page < 2 ? { items, nextPageToken: String(page + 1) } : { items });
    }
  }
  if (url.pathname === "/accounts/api/token") {
    const ok = req.method === "POST" && req.headers.authorization === "Basic " + Buffer.from("id:secret").toString("base64")
      && body === "grant_type=client_credentials";
    return ok ? json(200, { access_token: "TOK", token_type: "Bearer", expires_in: 3600 }) : json(400, { error: "invalid_client" });
  }
  if (url.pathname.startsWith("/v1/")) {
    if (req.headers.authorization !== "Bearer TOK") return json(401, { error: { status: 401 } });
    const show = { id: "S1", name: "ettuge radio", total_episodes: 6 };
    if (url.pathname === "/v1/episodes/e6") return json(200, { ...episodes[0], show });
    if (url.pathname === "/v1/shows/S1") return json(200, show);
    if (url.pathname === "/v1/shows/S1/episodes") {
      const offset = Number(url.searchParams.get("offset") || 0);
      const next = offset + 2 < episodes.length ? `http://127.0.0.1:${port}/v1/shows/S1/episodes?offset=${offset + 2}&limit=2` : null;
      return json(200, { items: episodes.slice(offset, offset + 2), next, total: episodes.length });
    }
  }
  if (url.pathname === "/split-sse") {
    res.writeHead(200, { "content-type": "text/event-stream" });
    const ele = Buffer.from("ಎಲೆ"); // three characters, nine bytes
    const pieces = [Buffer.from("data: "), ele.subarray(0, 1), ele.subarray(1, 5), ele.subarray(5),
                    Buffer.from("\r"), Buffer.from("\n\r\n"), Buffer.from("event: done\ndata: ok\n"), Buffer.from("\n")];
    for (const p of pieces) { res.write(p); await sleep(50); }
    return res.end();
  }
  if (url.pathname === "/ndjson") {
    res.writeHead(200, { "content-type": "application/x-ndjson" });
    for (let n = 1; n <= 3; n++) { res.write(JSON.stringify({ n }) + "\n"); await sleep(100); }
    return res.end();
  }
  json(404, { error: "not found" });
}).listen(port, "127.0.0.1", () => console.error(`fake media on ${port}`));
