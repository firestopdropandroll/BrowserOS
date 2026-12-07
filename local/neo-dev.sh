#!/usr/bin/env bash
# Start or stop the BrowserOS neo agent platform built from this checkout.
#
#   local/neo-dev.sh start            launch, wait until MCP answers on :9200
#   local/neo-dev.sh stop             stop the server, cockpit and dev browser
#   local/neo-dev.sh status           show whether the MCP endpoint answers
#   local/neo-dev.sh logs             follow the log
#   local/neo-dev.sh import-profiles  copy the installed app's profiles into the dev profile
#
# Settings used by start:
#   CLAW_SERVER_ULTRAFAST=1       profile choice for agents (debug builds only)
#   BROWSEROS_DEV_PROFILE_DIR     kept browser profile, outside the temp folder macOS clears
#   BROWSEROS_DEV_BROWSER_BINARY  wrapper that keeps the real macOS Keychain, so copied
#                                 logins and saved passwords still decrypt
set -euo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
AGENT="$REPO/packages/browseros-agent"
DEV_HOME="$HOME/.browseros-neo-dev"
PROFILE="$DEV_HOME/profile"
LOG="$DEV_HOME/neo-dev.log"
MCP_URL="http://127.0.0.1:9200/mcp"
APP_PROFILE="$HOME/Library/Application Support/BrowserClaw"
APP_BINARY="/Applications/BrowserOS neo.app/Contents/MacOS/BrowserOS neo"

answers() {
  curl -s -m 3 -o /dev/null -w '%{http_code}' -X POST "$MCP_URL" \
    -H 'Content-Type: application/json' -H 'Accept: application/json, text/event-stream' \
    -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"neo-dev.sh","version":"0"}}}' \
    | grep -q '^200$'
}

# The installed app runs without --user-data-dir; dev and test browsers always pass one.
installed_app_running() {
  ps -axo command= | grep -F "$APP_BINARY" | grep -v -e '--user-data-dir' -e '--type=' -e grep >/dev/null
}

case "${1:-}" in
  start)
    if answers; then echo "already running: $MCP_URL"; exit 0; fi
    mkdir -p "$PROFILE"
    cd "$AGENT"
    CLAW_SERVER_ULTRAFAST=1 \
      BROWSEROS_DEV_PROFILE_DIR="$PROFILE" \
      BROWSEROS_DEV_BROWSER_BINARY="$REPO/local/browser-real-keychain.sh" \
      nohup bun run dev:claw:watch >"$LOG" 2>&1 &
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
  import-profiles)
    # Copying a running browser's databases can produce torn copies, so both must be closed.
    if installed_app_running; then
      echo "quit BrowserOS neo first (Cmd+Q), then run this again" >&2
      exit 1
    fi
    if answers; then
      echo "stop the dev setup first: $0 stop" >&2
      exit 1
    fi
    if [ -d "$PROFILE" ] && [ -n "$(ls -A "$PROFILE")" ]; then
      backup="$PROFILE.bak-$(date +%Y-%m-%dT%H-%M-%S)"
      mv "$PROFILE" "$backup"
      echo "old dev profile kept at $backup"
    fi
    mkdir -p "$PROFILE"
    # Caches, crash data and lock files are left out; Chromium rebuilds or recreates them.
    rsync -a \
      --exclude 'Singleton*' --exclude 'RunningChromeVersion' \
      --exclude 'Crashpad' --exclude 'CrashpadMetrics*' --exclude 'BrowserMetrics*' \
      --exclude 'Cache' --exclude 'Code Cache' --exclude 'GPUCache' --exclude 'DawnCache' \
      --exclude 'GPUPersistentCache' --exclude 'GraphiteDawnCache' \
      --exclude 'component_crx_cache' --exclude 'extensions_crx_cache' \
      "$APP_PROFILE/" "$PROFILE/"
    echo "copied $(du -sh "$PROFILE" | cut -f1) into $PROFILE"
    jq -r '.profile.info_cache | to_entries[] | "  \(.key): \(.value.name)"' "$PROFILE/Local State"
    ;;
  *)
    echo "usage: $0 {start|stop|status|logs|import-profiles}" >&2
    exit 2
    ;;
esac
