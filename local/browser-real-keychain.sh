#!/usr/bin/env bash
# Launch the installed BrowserOS neo browser with the macOS Keychain switched back on.
#
# web-ext (the launcher WXT uses) always adds --use-mock-keychain and
# --password-store=basic. With a mock keychain Chromium cannot decrypt cookies and saved
# passwords that the real app stored, so a profile copied from the installed app would
# appear signed out. This wrapper drops those two flags and passes everything else on.
set -euo pipefail

BROWSER="/Applications/BrowserOS neo.app/Contents/MacOS/BrowserOS neo"

args=()
for arg in "$@"; do
  case "$arg" in
    --use-mock-keychain | --password-store=basic) ;;
    *) args+=("$arg") ;;
  esac
done

exec "$BROWSER" "${args[@]}"
