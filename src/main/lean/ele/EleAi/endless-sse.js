// An event stream that never ends: one `data: tick N` event every 100 ms. For `ele-ai
// leak-check`, which abandons it part way and checks that nothing is left open.
// /silent sends its headers and then nothing; /mute never answers at all.
//
//   FAKE_PORT=3916 node EleAi/endless-sse.js &
//   lake exe ele-ai leak-check http://127.0.0.1:3916/
const http = require('http');
http.createServer((req, res) => {
  if (req.url === '/mute') { req.on('close', () => console.error('mute closed')); return; }
  res.writeHead(200, { 'content-type': 'text/event-stream', 'cache-control': 'no-cache' });
  if (req.url === '/silent') { res.flushHeaders(); req.on('close', () => console.error('silent closed')); return; }
  let n = 0;
  const t = setInterval(() => res.write(`data: tick ${n++}\n\n`), 100);
  req.on('close', () => { clearInterval(t); console.error(`closed after ${n} ticks`); });
}).listen(Number(process.env.FAKE_PORT || 3916));
