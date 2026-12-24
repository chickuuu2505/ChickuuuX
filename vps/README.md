# ChickuuuX VPS bridge

Routes the iOS app's chat through the VPS's Chromium (logged into
`gemini.google.com`) instead of calling the Gemini API directly.

- **`bridge/`** — small Node server. Listens on `:3000`:
  - `POST /chat` (and `/api/chat`) — from the iOS app; streams the answer back
    as NDJSON lines `{"t":"…"}`.
  - `GET /health` — status.
  - `ws://…:3000/ws` — the Chrome extension connects here.
- **`extension/`** — a Manifest V3 Chrome extension loaded into the VPS
  Chromium. It types each prompt into Gemini, clicks send, and streams the
  answer back to the bridge.

## On the VPS

```sh
./start.sh          # install deps + run the bridge (background)
./start-browser.sh  # (re)start Chromium with the extension loaded
```

Publish the bridge so the phone can reach it:

```sh
instabox port publish chickuuux 3000 --name chickuuux-bridge
```

The printed HTTPS URL is what `Chat.swift` should use as `defaultServer`.
