// Content script on gemini.google.com. Types a prompt into the composer, sends it,
// and streams the assistant answer back to the background worker.
// Tuned for low latency (tight 25ms polling, immediate delta push) and reliability.
(() => {
  const send = (msg) => {
    try {
      chrome.runtime.sendMessage(msg);
    } catch {}
  };

  const wait = (ms) => new Promise((r) => setTimeout(r, ms));

  let busy = false;
  let activeId = null;
  let abort = false;
  let finishActive = null;

  function composer() {
    return (
      document.querySelector('div.ql-editor[contenteditable="true"][aria-label="Enter a prompt for Gemini"]') ||
      document.querySelector('.ql-editor[contenteditable="true"]') ||
      document.querySelector('rich-textarea div[contenteditable="true"]')
    );
  }

  function sendButton() {
    return (
      document.querySelector('button[aria-label="Send message"]') ||
      [...document.querySelectorAll('button')].find((b) =>
        /send message/i.test(b.getAttribute('aria-label') || '')
      )
    );
  }

  function responseCount() {
    return document.querySelectorAll('model-response').length;
  }

  function responseText(response) {
    const content =
      response.querySelector('message-content') || response.querySelector('.markdown');
    if (content) {
      const t = (content.innerText || '').trim();
      if (t) return t;
    }
    return (response.innerText || '').replace(/^Gemini said\s*/i, '').trim();
  }

  function isStreaming() {
    return [...document.querySelectorAll('button')].some((b) =>
      /stop|interrupt|pause/i.test(b.getAttribute('aria-label') || '')
    );
  }

  function composerText() {
    const ed = composer();
    return ed ? (ed.textContent || '').trim() : '';
  }

  function typeText(editor, text) {
    editor.focus();
    // Replace any existing content, then insert the new text.
    const sel = window.getSelection();
    const range = document.createRange();
    range.selectNodeContents(editor);
    sel.removeAllRanges();
    sel.addRange(range);
    document.execCommand('insertText', false, text);
    editor.dispatchEvent(new InputEvent('input', { bubbles: true, inputType: 'insertText', data: text }));
  }

  async function trySend(editor, startIndex) {
    let button = null;
    for (let i = 0; i < 120; i++) {
      button = sendButton();
      if (button) break;
      await wait(25);
    }
    if (!button) return false;

    const sent = () => {
      // Gemini clears the composer and/or starts a new response/stream when sent.
      return (
        !composerText() ||
        responseCount() > startIndex ||
        isStreaming()
      );
    };

    for (let attempt = 0; attempt < 3; attempt++) {
      button.click();
      for (let i = 0; i < 80; i++) {
        if (sent()) return true;
        await wait(25);
      }
      button = sendButton();
      if (!button) return false;
    }
    return false;
  }

  async function handlePrompt(id, text) {
    if (busy) {
      send({ type: 'error', id, message: 'busy' });
      return;
    }
    busy = true;
    activeId = id;
    abort = false;

    let interval = null;
    let safety = null;
    let lastText = '';
    let lastChange = Date.now();
    let startedAt = Date.now();
    let finished = false;

    const cleanup = () => {
      if (interval) clearInterval(interval);
      if (safety) clearTimeout(safety);
    };

    const finish = (err) => {
      if (finished) return;
      finished = true;
      cleanup();
      busy = false;
      activeId = null;
      finishActive = null;
      if (abort) return;
      if (err) send({ type: 'error', id, message: String(err) });
      else send({ type: 'done', id, text: lastText });
    };
    finishActive = finish;

    try {
      const editor = composer();
      if (!editor) throw new Error('composer not found');
      typeText(editor, text);

      const startIndex = responseCount();
      const sent = await trySend(editor, startIndex);
      if (!sent) throw new Error('could not send message');

      const read = () => {
        if (finished || abort) return;
        const responses = [...document.querySelectorAll('model-response')].slice(startIndex);
        let current = '';
        for (let i = responses.length - 1; i >= 0; i--) {
          const t = responseText(responses[i]);
          if (t) {
            current = t;
            break;
          }
        }
        const streaming = isStreaming();

        if (current && current !== lastText) {
          if (lastText && current.startsWith(lastText)) {
            const delta = current.slice(lastText.length);
            if (delta) send({ type: 'chunk', id, text: delta });
          } else if (!lastText) {
            send({ type: 'chunk', id, text: current });
          }
          lastText = current;
          lastChange = Date.now();
        }

        // Finished: text present, streaming stopped, and it held steady.
        if (current && !streaming && Date.now() - lastChange > 50) {
          finish();
          return;
        }
        // Stall guard: nothing captured after a long wait — stop so we never hang.
        if (!lastText && Date.now() - startedAt > 20000) {
          finish();
        }
      };

      interval = setInterval(read, 25);
      safety = setTimeout(() => finish(), 120000);
      read();
    } catch (e) {
      finish((e && e.message) || String(e));
    }
  }

  chrome.runtime.onMessage.addListener((msg, sender, sendResponse) => {
    if (msg && msg.type === 'prompt') {
      handlePrompt(msg.id, msg.text);
      sendResponse({ ack: true });
    } else if (msg && msg.type === 'cancel') {
      if (msg.id === activeId) {
        abort = true;
        if (finishActive) finishActive();
      }
      sendResponse({ ack: true });
    }
    return false;
  });
})();
