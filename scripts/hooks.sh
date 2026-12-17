#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
case "${1:-}" in
    install|remove|status) ;;
    *) echo "Usage: scripts/hooks.sh install|remove|status [codex|claude|grok|antigravity]" >&2; exit 2 ;;
esac
app="$PWD/out/Worklight.app/Contents"
if [[ ! -x "$app/MacOS/Worklight" || ! -x "$app/Helpers/worklight-hook" ]]; then
    scripts/build-app.sh >&2
fi
exec "$app/MacOS/Worklight" --hooks "$@"
