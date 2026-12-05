import http from 'node:http';

// OpenClaw + qwen3:8b 本地适配代理（零依赖 node:http）。
// 根因：网关把 36 个工具的 schema 拼进 system 消息，代理只删 j.tools
// 删不掉这段文本；CPU 上 16K~32K prefill 要几分钟，元宝侧先超时，
// 表现就是「发了消息没回」/ stalled / 服务器开小差。
// 这里在 HTTP 层把喂给模型的输入压成：短 system + 最近 6 轮纯文本。
const TARGET = 'http://127.0.0.1:11434';
const PORT = 11435;
const SYS = '你是 Rainbowcrr 助手。用中文简洁直接地回答，不调用工具，不输出思考过程。';

http.createServer(async (req, res) => {
  const chunks = [];
  for await (const c of req) chunks.push(c);
  let body = Buffer.concat(chunks);
  const url = String(req.url || '/');

  if (req.method === 'POST' &&
      (url.startsWith('/api/chat') || url.startsWith('/api/generate'))) {
    try {
      const j = JSON.parse(body.toString('utf8'));
      j.think = false;
      delete j.tools;
      delete j.tool_choice;

      if (url.startsWith('/api/chat') && Array.isArray(j.messages)) {
        const clean = j.messages.filter(m => m &&
          (m.role === 'user' || m.role === 'assistant') &&
          typeof m.content === 'string' && !m.tool_calls);
        j.messages = [{ role: 'system', content: SYS }].concat(clean.slice(-6));
      }

      j.options = j.options || {};
      const approx = JSON.stringify(j.messages || j.prompt || '').length;
      j.options.num_ctx = approx > 12000 ? 16384 : 8192;
      if (j.options.num_predict && j.options.num_predict > 1024) {
        j.options.num_predict = 1024;
      }
      if (!j.options.num_predict) j.options.num_predict = 512;
      body = Buffer.from(JSON.stringify(j));
      console.log('slim: msgs=' + (j.messages ? j.messages.length : 0) +
                  ' bytes=' + body.length + ' ctx=' + j.options.num_ctx);
    } catch (e) { /* 原样透传，不阻断请求 */ }
  }

  const u = new URL(TARGET + url);
  const hd = Object.assign({}, req.headers, { host: u.host });
  hd['content-length'] = String(body.length);
  delete hd['transfer-encoding'];

  const p = http.request(u, { method: req.method, headers: hd }, r => {
    res.writeHead(r.statusCode || 502, r.headers);
    r.pipe(res);
  });
  p.on('error', e => {
    res.writeHead(502);
    res.end('ollama-proxy error: ' + String(e));
  });
  p.end(req.method === 'GET' || req.method === 'HEAD' ? undefined : body);
}).listen(PORT, '127.0.0.1', () => {
  console.log('ollama-proxy ready on ' + PORT + ' (think:false + slim)');
});
