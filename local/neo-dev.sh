#!/usr/bin/env bash
# Start or stop the BrowserOS neo agent platform built from this checkout.
#
#   local/neo-dev.sh start    build if needed, launch, wait until MCP answers on :9200
#   local/neo-dev.sh stop     stop the server, cockpit and dev browser
#   local/neo-dev.sh status   show whether the MCP endpoint answers
#   local/neo-dev.sh logs     follow the log
#
# CLAW_SERVER_ULTRAFAST=1 turns on profile choice for agents (browser_profiles,
# browser_target). It only works in debug builds, which is what the dev watcher runs.
set -euo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
AGENT="$REPO/packages/browseros-agent"
LOG="$HOME/.browserclaw-dev/neo-dev.log"
MCP_URL="http://127.0.0.1:9200/mcp"

answers() {
  curl -s -m 3 -o /dev/null -w '%{http_code}' -X POST "$MCP_URL" \
    -H 'Content-Type: application/json' -H 'Accept: application/json, text/event-stream' \
    -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"neo-dev.sh","version":"0"}}}' \
    | grep -q '^200$'
}

case "${1:-}" in
  start)
    if answers; then echo "already running: $MCP_URL"; exit 0; fi
    mkdir -p "$(dirname "$LOG")"
    cd "$AGENT"
    CLAW_SERVER_ULTRAFAST=1 nohup bun run dev:claw:watch >"$LOG" 2>&1 &
    echo "starting (log: $LOG); the first Rust build takes a few minutes"
    for _ in $(seq 120); do
      if answers; then echo "ready: $MCP_URL"; exit 0; fi
      sleep 5
    done
    echo "not ready after 10 minutes; see $LOG" >&2
    exit 1
    ;;
  stop)
    cd "$AGENT" && bun run dev:stop
    ;;
  status)
    if answers; then echo "running: $MCP_URL"; else echo "not running"; exit 1; fi
    ;;
  logs)
    tail -f "$LOG"
    ;;
  *)
    echo "usage: $0 {start|stop|status|logs}" >&2
    exit 2
    ;;
esac
