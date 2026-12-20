// A fake TypeSafe Jev endpoint for CI: answers POST /v1/systemone with a
// choice. It checks the request has kyo-ai's Decider shape (state as one user
// turn, one choice question, six described options) and picks Summarise when
// the request asks to summarise, else Search.
const http = require('http');
const port = Number(process.env.FAKE_PORT || 3930);
http.createServer((req, res) => {
  let body = '';
  req.on('data', c => body += c);
  req.on('end', () => {
    const send = (code, j) => { res.writeHead(code, {'content-type': 'application/json'}); res.end(JSON.stringify(j)); };
    if (req.url !== '/v1/systemone' || req.headers.authorization !== 'Bearer fake-typesafe') return send(401, {error: 'auth'});
    let p; try { p = JSON.parse(body); } catch { return send(400, {error: 'json'}); }
    const q = p.questions && p.questions.q1;
    if (!Array.isArray(p.state) || p.state.length !== 1 || p.state[0].role !== 'user' || !q || q.type !== 'choice'
        || Object.keys(q.criteria || {}).length !== 6) return send(400, {error: 'shape'});
    const st = JSON.parse(p.state[0].content);
    const choice = /summar/i.test(st.request || '') ? 'Summarise' : 'Search';
    const probabilities = Object.fromEntries(Object.keys(q.criteria).map(k => [k, k === choice ? 0.97 : 0.006]));
    process.stderr.write(`jev ${p.model}: ${choice}\n`);
    send(200, {model: 'fake-jev', answers: {q1: {type: 'choice', choice, confidence: 0.97, probabilities}}});
  });
}).listen(port, '127.0.0.1');
