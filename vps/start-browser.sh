#!/usr/bin/env bash
# (Re)start Chromium on the VPS with the extension loaded.
set -e
EXT="$(cd "$(dirname "$0")/extension" && pwd)"
pkill -x chromium 2>/dev/null || true
sleep 2
nohup env DISPLAY=:1 chromium \
  --remote-debugging-port=9222 \
  --user-data-dir=/data/home/.config/chromium \
  --no-first-run --no-default-browser-check \
  --disable-dev-shm-usage --enable-remote-extensions --enable-gpu-rasterization \
  --load-extension="$EXT" \
  "https://gemini.google.com/" >/tmp/chromium-launch.log 2>&1 &
echo "chromium started (log: /tmp/chromium-launch.log)"
