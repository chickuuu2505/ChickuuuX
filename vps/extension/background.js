// Service worker: keeps a WebSocket open to the local bridge server and
// relays prompts to the Gemini tab and streaming answers back to the bridge.
const WS_URL = 'ws://127.0.0.1:3000/ws';

let ws = null;
let reconnectTimer = null;

function connect() {
  if (ws && (ws.readyState === WebSocket.OPEN || ws.readyState === WebSocket.CONNECTING)) return;
  let socket;
  try {
    socket = new WebSocket(WS_URL);
  } catch {
    scheduleReconnect();
    return;
  }
  ws = socket;
  socket.onopen = () => {};
  socket.onmessage = async (event) => {
    let msg;
    try {
      msg = JSON.parse(event.data);
    } catch {
      return;
    }
    if (!msg) return;
    if (msg.type === 'prompt' || msg.type === 'cancel') {
      const tabs = await chrome.tabs.query({ url: 'https://gemini.google.com/*' });
      const tab = tabs.find((t) => t.id != null);
      if (!tab) {
        if (msg.type === 'prompt') send({ type: 'error', id: msg.id, message: 'gemini tab not open' });
        return;
      }
      chrome.tabs.sendMessage(tab.id, { type: msg.type, id: msg.id, text: msg.text }, () => {
        if (chrome.runtime.lastError && msg.type === 'prompt') {
          send({ type: 'error', id: msg.id, message: 'gemini tab not ready' });
        }
      });
    }
  };
  socket.onclose = () => {
    ws = null;
    scheduleReconnect();
  };
  socket.onerror = () => {
    try {
      socket.close();
    } catch {}
  };
}

function send(obj) {
  if (ws && ws.readyState === WebSocket.OPEN) {
    try {
      ws.send(JSON.stringify(obj));
    } catch {}
  }
}

function scheduleReconnect() {
  if (reconnectTimer) return;
  reconnectTimer = setTimeout(() => {
    reconnectTimer = null;
    connect();
  }, 2000);
}

chrome.runtime.onMessage.addListener((msg, sender, sendResponse) => {
  if (msg && (msg.type === 'chunk' || msg.type === 'done' || msg.type === 'error')) {
    send(msg);
  }
  return false;
});

chrome.runtime.onInstalled.addListener(connect);
chrome.runtime.onStartup.addListener(connect);
chrome.alarms.create('keepalive', { periodInMinutes: 0.5 });
chrome.alarms.onAlarm.addListener(() => connect());

connect();
