#!/usr/bin/env bash
# Start the ChickuuuX bridge server on the VPS.
set -e
cd "$(dirname "$0")/bridge"
if [ ! -d node_modules ]; then
  npm install --omit=dev --no-audit --no-fund >/dev/null 2>&1 || npm install >/dev/null 2>&1
fi
pkill -f 'node server.mjs' 2>/dev/null || true
sleep 1
nohup node server.mjs >/tmp/chickuuux-bridge.log 2>&1 &
echo "bridge started (log: /tmp/chickuuux-bridge.log)"
