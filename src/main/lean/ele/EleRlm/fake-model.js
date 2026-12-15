// A fake OpenAI-compatible model for ele-rlm's end-to-end check, with no network or key.
// It answers as a capable model would, by what it is asked: task detection says `search`;
// a Search leaf reports `found` when its text holds the needle; a call on combined evidence
// gives the code if the evidence has it. Each answer waits 300 ms, so parallel leaves show
// up as requests in flight at once (logged to stderr).
//
//   FAKE_PORT=3913 node EleRlm/fake-model.js &
//   ELE_AI_PROVIDER=local ELE_AI_BASE_URL=http://127.0.0.1:3913 lake exe ele-rlm
const http = require('http');
let n = 0, inflight = 0, maxInflight = 0;
http.createServer((req, res) => {
  let b = ''; req.on('data', d => b += d); req.on('end', () => {
    n++; inflight++; maxInflight = Math.max(maxInflight, inflight);
    const j = JSON.parse(b);
    const sys = j.messages.filter(m => m.role === 'system').map(m => m.content).join('');
    const user = j.messages.filter(m => m.role === 'user').map(m => m.content).pop() || '';
    const tool = (j.tools || []).find(t => t.function.name === 'result');
    const schema = tool ? tool.function.parameters.properties.result : null;
    let msg;
    const call = (args) => ({ role: 'assistant', content: null, tool_calls: [{ id: 'c' + n, type: 'function', function: { name: 'result', arguments: JSON.stringify({ result: args }) } }] });
    if (schema && schema.enum) msg = call('search');
    else if (schema && schema.properties && schema.properties.found) msg = call(user.includes('7319-ALPHA') ? { found: true, answer: 'The vault access code is 7319-ALPHA.' } : { found: false, answer: '' });
    else if (sys.includes('You are combining partial results')) msg = { role: 'assistant', content: user.includes('7319-ALPHA') ? 'The code is 7319-ALPHA.' : 'unknown' };
    else msg = { role: 'assistant', content: 'read ' + user.length };
    setTimeout(() => {
      inflight--;
      res.writeHead(200, { 'content-type': 'application/json' });
      res.end(JSON.stringify({ choices: [{ message: msg, finish_reason: msg.tool_calls ? 'tool_calls' : 'stop' }], usage: { prompt_tokens: 1, completion_tokens: 1 } }));
      console.error(`#${n} tools=${(j.tools||[]).length} user=${user.length} inflight-max=${maxInflight}`);
    }, 300);
  });
}).listen(Number(process.env.FAKE_PORT || 3913));
