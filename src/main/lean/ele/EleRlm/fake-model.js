// A fake model for ele-rlm's end-to-end check, with no network or key. It speaks two wire
// formats: OpenAI-compatible chat completions (POST …/chat/completions) and Anthropic messages
// (POST …/messages), so the same run can go through either provider handler.
//
// It answers as a capable model would, by what it is asked: task detection says `search`; a
// Search leaf reports `found` when its text holds the needle; a call on combined evidence gives
// the code if the evidence has it. Each answer waits 300 ms, so parallel leaves show up as
// requests in flight at once (logged to stderr).
//
// FAKE_429_EVERY=k answers every k-th request with 429 and `retry-after: 1` instead, to check
// that clients retry, wait as asked, and log each retry. FAKE_MAX_INFLIGHT=n answers 429 to a
// request that would make more than n in flight, as a provider's concurrency limit does.
//
//   FAKE_PORT=3913 node EleRlm/fake-model.js &
//   ELE_AI_PROVIDER=local ELE_AI_BASE_URL=http://127.0.0.1:3913 lake exe ele-rlm
//   ELE_AI_PROVIDER=anthropic ANTHROPIC_API_KEY=x ANTHROPIC_BASE_URL=http://127.0.0.1:3913 lake exe ele-rlm
const http = require('http');
let n = 0, inflight = 0, maxInflight = 0, limited = 0;
const every = Number(process.env.FAKE_429_EVERY || 0);
const maxInflight429 = Number(process.env.FAKE_MAX_INFLIGHT || 0);

// The text of a message's content, whichever format it is in.
const text = c => typeof c === 'string' ? c
  : Array.isArray(c) ? c.map(b => b.text || (typeof b.content === 'string' ? b.content : '')).join('') : '';

http.createServer((req, res) => {
  let b = ''; req.on('data', d => b += d); req.on('end', () => {
    n++;
    if ((every > 0 && n % every === 0) || (maxInflight429 > 0 && inflight >= maxInflight429)) {
      limited++;
      res.writeHead(429, { 'content-type': 'application/json', 'retry-after': '1' });
      res.end(JSON.stringify({ error: { message: 'rate limited (fake)' } }));
      console.error(`#${n} 429 (limited=${limited})`);
      return;
    }
    inflight++; maxInflight = Math.max(maxInflight, inflight);
    const anthropic = req.url.endsWith('/messages');
    const j = JSON.parse(b);
    const sys = anthropic ? text(j.system || '')
      : j.messages.filter(m => m.role === 'system').map(m => text(m.content)).join('');
    const user = j.messages.filter(m => m.role === 'user').map(m => text(m.content)).pop() || '';
    const tools = j.tools || [];
    const tool = anthropic ? tools.find(t => t.name === 'result') : (tools.find(t => t.function.name === 'result') || {}).function;
    const params = tool ? (anthropic ? tool.input_schema : tool.parameters) : null;
    const schema = params ? params.properties.result : null;
    let answer;   // { call: args } or { text: string }
    if (schema && schema.enum) answer = { call: 'search' };
    else if (schema && schema.properties && schema.properties.found) answer = { call: user.includes('7319-ALPHA') ? { found: true, answer: 'The vault access code is 7319-ALPHA.' } : { found: false, answer: '' } };
    else if (sys.includes('You are combining partial results')) answer = { text: user.includes('7319-ALPHA') ? 'The code is 7319-ALPHA.' : 'unknown' };
    else answer = { text: 'read ' + user.length };
    const body = anthropic
      ? { content: answer.call !== undefined ? [{ type: 'tool_use', id: 'c' + n, name: 'result', input: { result: answer.call } }] : [{ type: 'text', text: answer.text }],
          stop_reason: answer.call !== undefined ? 'tool_use' : 'end_turn', usage: { input_tokens: 1, output_tokens: 1 } }
      : { choices: [{ message: answer.call !== undefined
            ? { role: 'assistant', content: null, tool_calls: [{ id: 'c' + n, type: 'function', function: { name: 'result', arguments: JSON.stringify({ result: answer.call }) } }] }
            : { role: 'assistant', content: answer.text },
          finish_reason: answer.call !== undefined ? 'tool_calls' : 'stop' }], usage: { prompt_tokens: 1, completion_tokens: 1 } };
    setTimeout(() => {
      inflight--;
      res.writeHead(200, { 'content-type': 'application/json' });
      res.end(JSON.stringify(body));
      console.error(`#${n} ${anthropic ? 'anthropic' : 'openai'} tools=${tools.length} user=${user.length} inflight-max=${maxInflight}`);
    }, 300);
  });
}).listen(Number(process.env.FAKE_PORT || 3913));
