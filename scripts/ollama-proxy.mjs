import http from 'node:http';

// OpenClaw + qwen3:8b 的本地适配代理（零依赖，node:http）。
//
// 根因：qwen3 默认开启 thinking，把输出全放进 message.thinking，
// content 为空。OpenClaw 网关判「模型反复请求但没进展」，626 秒后中止
// 这一轮，元宝 bot 就会回 "This turn was interrupted because it stopped
// making progress. Please try again."。
//
// 这里对所有 /api/chat、/api/generate 强制注入 think:false，content 立即
// 有值。注意：不能再压 num_ctx —— agent 自带 36 个工具的 system prompt
// 超过 8192 token，压小会报 400「prompt is longer than the context length
// currently available to the model」。保持调用方给的 num_ctx（默认 32768）。
const TARGET = 'http://127.0.0.1:11434';
const PORT = 11435;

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
      // agent 一次带 36 个工具的 schema，CPU 上 32K prefill 要几分钟，
      // 网关会判 stalled 并中止。聊天场景不需要工具，直接拿掉。
      delete j.tools;
      delete j.tool_choice;
      j.options = j.options || {};
      j.options.num_ctx = 16384;
      if (j.options.num_predict && j.options.num_predict > 2048) {
        j.options.num_predict = 2048;
      }
      body = Buffer.from(JSON.stringify(j));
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
  console.log('ollama-proxy ready on ' + PORT + ' (think:false)');
});
