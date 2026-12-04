import http from 'node:http';
const TARGET = 'http://127.0.0.1:11434';
http.createServer(async (req, res) => {
  const chunks = [];
  for await (const c of req) chunks.push(c);
  let body = Buffer.concat(chunks);
  const url = String(req.url || '/');
  if (req.method === 'POST' && (url.startsWith('/api/chat') || url.startsWith('/api/generate'))) {
    try {
      const j = JSON.parse(body.toString('utf8'));
      j.think = false;
      j.options = j.options || {};
      if (!j.options.num_ctx || j.options.num_ctx > 8192) j.options.num_ctx = 8192;
      if (j.options.num_predict && j.options.num_predict > 1024) j.options.num_predict = 1024;
      body = Buffer.from(JSON.stringify(j));
    } catch (e) {}
  }
  const u = new URL(TARGET + url);
  const hd = Object.assign({}, req.headers, { host: u.host });
  hd['content-length'] = String(body.length);
  delete hd['transfer-encoding'];
  const p = http.request(u, { method: req.method, headers: hd }, r => {
    res.writeHead(r.statusCode || 502, r.headers);
    r.pipe(res);
  });
  p.on('error', e => { res.writeHead(502); res.end('proxy error: ' + String(e)); });
  p.end(req.method === 'GET' || req.method === 'HEAD' ? undefined : body);
}).listen(11435, '127.0.0.1', () => console.log('ollama-proxy ready on 11435'));
