// ChickuuuX bridge server.
// Lives on the VPS (instabox) box. It:
//   - accepts POST /chat (and /api/chat) from the iOS app,
//   - forwards the prompt to the Chrome extension over a local WebSocket,
//   - streams the answer back as NDJSON lines: {"t":"..."}
import http from 'node:http';
import { randomUUID } from 'node:crypto';
import { WebSocketServer } from 'ws';

const PORT = Number(process.env.PORT || 3000);
const REQUEST_TIMEOUT_MS = 120_000;

const sockets = new Set(); // connected extension WebSockets
let current = null; // { id, res, timer, done }

function broadcast(obj) {
  const data = JSON.stringify(obj);
  for (const ws of sockets) {
    if (ws.readyState === ws.OPEN) ws.send(data);
  }
}

function finish(id, reason) {
  const c = current;
  if (!c || c.id !== id) return;
  current = null;
  clearTimeout(c.timer);
  if (c.res && !c.res.writableEnded) c.res.end();
  if (reason) console.error(`[bridge] ${id} ${reason}`);
}

const server = http.createServer((req, res) => {
  const url = (req.url || '').split('?')[0];

  if (req.method === 'GET' && url === '/health') {
    res.writeHead(200, { 'content-type': 'application/json' });
    res.end(JSON.stringify({ ok: true, browserReady: sockets.size > 0, busy: !!current }));
    return;
  }

  if (req.method === 'POST' && (url === '/chat' || url === '/api/chat')) {
    let body = '';
    req.on('data', (chunk) => {
      body += chunk;
      if (body.length > 1_000_000) req.destroy();
    });
    req.on('end', () => {
      let parsed = {};
      try {
        parsed = JSON.parse(body || '{}');
      } catch {
        res.writeHead(400, { 'content-type': 'application/json' });
        res.end(JSON.stringify({ error: 'Invalid JSON body.' }));
        return;
      }

      let text = '';
      if (Array.isArray(parsed.messages)) {
        const lastUser = [...parsed.messages]
          .reverse()
          .find((m) => m && m.role === 'user');
        if (lastUser) text = String(lastUser.text ?? lastUser.content ?? '').trim();
      }
      if (!text && typeof parsed.text === 'string') text = parsed.text.trim();
      if (!text) {
        res.writeHead(400, { 'content-type': 'application/json' });
        res.end(JSON.stringify({ error: 'No message text.' }));
        return;
      }
      if (current) {
        res.writeHead(429, { 'content-type': 'application/json' });
        res.end(JSON.stringify({ error: 'A request is already in flight.' }));
        return;
      }
      if (sockets.size === 0) {
        res.writeHead(503, { 'content-type': 'application/json' });
        res.end(JSON.stringify({ error: 'Browser bridge not connected.' }));
        return;
      }

      const id = randomUUID();
      res.writeHead(200, {
        'content-type': 'application/x-ndjson',
        'cache-control': 'no-cache',
        'x-accel-buffering': 'no',
        connection: 'keep-alive',
      });
      res.flushHeaders();

      current = {
        id,
        res,
        timer: setTimeout(() => {
          finish(id, 'timeout');
          broadcast({ type: 'cancel', id });
        }, REQUEST_TIMEOUT_MS),
      };
      res.on('close', () => {
        if (!res.writableEnded) {
          finish(id, 'client-disconnected');
          broadcast({ type: 'cancel', id });
        }
      });
      broadcast({ type: 'prompt', id, text });
    });
    return;
  }

  res.writeHead(404, { 'content-type': 'application/json' });
  res.end(JSON.stringify({ error: 'Not found.' }));
});

const wss = new WebSocketServer({ server, path: '/ws' });
wss.on('connection', (ws) => {
  sockets.add(ws);
  console.log(`[bridge] extension connected (${sockets.size})`);
  ws.on('close', () => {
    sockets.delete(ws);
    console.log(`[bridge] extension disconnected (${sockets.size})`);
  });
  ws.on('error', () => {});
  ws.on('message', (data) => {
    let msg;
    try {
      msg = JSON.parse(data.toString());
    } catch {
      return;
    }
    if (!current || msg.id !== current.id) return;
    if (msg.type === 'chunk') {
      const t = String(msg.text ?? '');
      if (t) current.res.write(JSON.stringify({ t }) + '\n');
    } else if (msg.type === 'done') {
      finish(current.id, 'done');
    } else if (msg.type === 'error') {
      finish(current.id, 'error: ' + String(msg.message || ''));
    }
  });
});

server.listen(PORT, '0.0.0.0', () => {
  console.log(`[bridge] listening on 0.0.0.0:${PORT}`);
});
