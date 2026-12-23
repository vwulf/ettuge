// A model server whose streams are cut, for the check that ele-ai retries a cut stream only
// while none of its text has been shown. It speaks the OpenAI-compatible stream format.
//
//   /early/...  the first stream is cut after its opening event, before any text; later ones
//               answer "Hello from the second try."
//   /late/...   every stream is cut after "Hello "
//
//   FAKE_PORT=3950 node EleAi/cut-stream.js &
//   ELE_AI_BASE_URL=http://127.0.0.1:3950/early lake exe ele-ai ask --provider local --stream hi
const http = require('http');
let n = 0;
const event = delta => `data: ${JSON.stringify({ choices: [{ delta }] })}\n\n`;

http.createServer((req, res) => {
  req.resume();
  req.on('end', () => {
    n++;
    console.error(`#${n} ${req.url}`);
    res.writeHead(200, { 'content-type': 'text/event-stream' });
    res.write(event({ role: 'assistant' }));
    const late = req.url.startsWith('/late');
    if (late) res.write(event({ content: 'Hello ' }));
    // Cut: the connection drops with the body unfinished.
    if (late || n === 1) return void setTimeout(() => res.destroy(), 50);
    res.write(event({ content: 'Hello from ' }));
    res.write(event({ content: 'the second try.' }));
    res.end('data: [DONE]\n\n');
  });
}).listen(Number(process.env.FAKE_PORT || 3950));
