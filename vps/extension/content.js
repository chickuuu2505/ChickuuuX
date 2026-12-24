// Content script on gemini.google.com. Types a prompt into the composer,
// clicks send, then streams the assistant answer back to the background worker.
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

  function newResponses(startIndex) {
    return [...document.querySelectorAll('model-response')].slice(startIndex);
  }

  function responseText(response) {
    const content =
      response.querySelector('message-content') || response.querySelector('.markdown') || response;
    return (content.innerText || '').trim();
  }

  function isStreaming() {
    return [...document.querySelectorAll('button')].some((b) =>
      /stop response/i.test(b.getAttribute('aria-label') || '')
    );
  }

  async function handlePrompt(id, text) {
    if (busy) {
      send({ type: 'error', id, message: 'busy' });
      return;
    }
    busy = true;
    activeId = id;
    abort = false;
    try {
      const editor = composer();
      if (!editor) throw new Error('composer not found');
      editor.focus();
      if (editor.textContent && editor.textContent.trim()) {
        editor.textContent = '';
        editor.dispatchEvent(new InputEvent('input', { bubbles: true, inputType: 'deleteContentBackward' }));
      }
      document.execCommand('insertText', false, text);
      editor.dispatchEvent(new InputEvent('input', { bubbles: true, inputType: 'insertText', data: text }));

      // Wait for the send button to appear.
      let button = null;
      for (let i = 0; i < 20; i++) {
        await wait(150);
        button = sendButton();
        if (button) break;
      }
      if (!button) throw new Error('send button not found');

      // Count responses that already exist so we only read the new one.
      const startIndex = document.querySelectorAll('model-response').length;
      button.click();

      let lastText = '';
      let stable = 0;
      const started = Date.now();
      while (Date.now() - started < 120000) {
        await wait(100);
        if (abort) return;
        const responses = newResponses(startIndex);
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
          } else if (current && !lastText) {
            send({ type: 'chunk', id, text: current });
          }
          lastText = current;
          stable = 0;
        } else if (current && current === lastText) {
          stable++;
        }

        // Finished: we have text, streaming has stopped, and it held steady.
        if (lastText && !streaming && stable >= 5) break;
        if (lastText && stable >= 40) break;
      }
      send({ type: 'done', id, text: lastText });
    } catch (e) {
      send({ type: 'error', id, message: String((e && e.message) || e) });
    } finally {
      busy = false;
      activeId = null;
    }
  }

  chrome.runtime.onMessage.addListener((msg, sender, sendResponse) => {
    if (msg && msg.type === 'prompt') {
      handlePrompt(msg.id, msg.text);
      sendResponse({ ack: true });
    } else if (msg && msg.type === 'cancel') {
      if (msg.id === activeId) abort = true;
      sendResponse({ ack: true });
    }
    return false;
  });
})();
