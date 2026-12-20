// A fake speech server, for CI: OpenAI-compatible `/audio/speech` answers with raw PCM
// (every byte value 0–255, so text decoding would corrupt it), Gemini's `:generateContent`
// with the same bytes in Base64 JSON. With FAKE_429=1, the first request for each text gets
// a 429 with `retry-after: 1`, so retries are exercised too. Each request is logged as one
// JSON line.
//
//   FAKE_PORT=3940 node EleAi/fake-speech.js &
//   ELE_SPEECH_BASE_URL=http://127.0.0.1:3940/v1 lake exe ele-ai say --provider openai out.wav "Hello"
const http = require('http');
const pcm = Buffer.from([...Array(256).keys()]);
const seen = new Set();
http.createServer((req, res) => {
  let body = '';
  req.on('data', c => body += c);
  req.on('end', () => {
    const json = JSON.parse(body || '{}');
    const key = req.url + body;
    console.error(JSON.stringify({ url: req.url, auth: !!req.headers.authorization, ...json }));
    if (process.env.FAKE_429 === '1' && !seen.has(key)) {
      seen.add(key);
      res.writeHead(429, { 'retry-after': '1', 'content-type': 'application/json' });
      return res.end('{"error":{"message":"slow down"}}');
    }
    if (req.url.includes(':generateContent')) {
      res.writeHead(200, { 'content-type': 'application/json' });
      return res.end(JSON.stringify({ candidates: [{ content: { parts: [{ inlineData: { data: pcm.toString('base64') } }] } }] }));
    }
    res.writeHead(200, { 'content-type': 'audio/pcm' });
    res.end(pcm);
  });
}).listen(Number(process.env.FAKE_PORT || 3940));
