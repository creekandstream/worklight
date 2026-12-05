#!/bin/bash
# One offline snapshot of executable names and file modification times.
set -o pipefail

process_names() {
    local listing
    if listing=$(/bin/ps -ax -o comm= 2>/dev/null); then
        printf '%s\n' "$listing"
        return
    fi

    # The workspace sandbox can block ps. Use the macOS process API if
    # Command Line Tools Python is present. Read executable paths only.
    if [[ ! -x /Library/Developer/CommandLineTools/usr/bin/python3 ]]; then
        return 1
    fi
    /Library/Developer/CommandLineTools/usr/bin/python3 -I -B - 2>/dev/null <<'PY'
import ctypes
import sys

proc = ctypes.CDLL("/usr/lib/libproc.dylib")
capacity = proc.proc_listallpids(None, 0)
if capacity <= 0:
    sys.exit(1)
pids = (ctypes.c_int * (capacity + 32))()
count = proc.proc_listallpids(pids, ctypes.sizeof(pids))
if count <= 0:
    sys.exit(1)

def executable(pid):
    path = ctypes.create_string_buffer(4096)
    if proc.proc_pidpath(pid, path, len(path)) <= 0:
        return ""
    return path.value.decode(errors="replace") + "\n"

sys.stdout.writelines(map(executable, pids[:count]))
PY
}

process_counts=$(process_names | /usr/bin/awk '
    /\/Codex\.app\/Contents\// { count["codex_app"]++; next }
    /\/(ChatGPT|ChatGPT Classic)\.app\/Contents\// { count["chatgpt"]++; next }
    /\/Claude\.app\/Contents\// { count["claude_app"]++; next }
    /\/Grok Bot\.app\/Contents\// {
        if ($0 ~ /\/Grok Bot$/) count["grok_bot"]++
        else if ($0 ~ /\/Grok Bot Helper \(Renderer\)$/) count["grok_bot_renderer"]++
        else if ($0 ~ /\/Grok Bot Helper \(GPU\)$/) count["grok_bot_gpu"]++
        else if ($0 ~ /\/Grok Bot Helper$/) count["grok_bot_helper"]++
        next
    }
    /(^|\/)codex$/ { count["codex"]++; next }
    /(^|\/)claude$/ { count["claude"]++; next }
    /(^|\/)grok$/ { count["grok"]++; next }
    /(^|\/)grok-macos-x86_64$/ { count["grok_intel"]++ }
    END {
        print count["codex"]+0, count["codex_app"]+0, count["claude"]+0, count["grok"]+0,
              count["grok_intel"]+0, count["grok_bot"]+0, count["grok_bot_helper"]+0,
              count["grok_bot_renderer"]+0, count["grok_bot_gpu"]+0,
              count["claude_app"]+0, count["chatgpt"]+0
    }
')
if [[ $? -eq 0 ]]; then
    read -r codex_count codex_app_count claude_count grok_count grok_intel_count \
        grok_bot_count grok_helper_count grok_renderer_count grok_gpu_count \
        claude_app_count chatgpt_count <<< "$process_counts"
else
    codex_count=unknown codex_app_count=unknown claude_count=unknown grok_count=unknown
    grok_intel_count=unknown grok_bot_count=unknown grok_helper_count=unknown
    grok_renderer_count=unknown grok_gpu_count=unknown
    claude_app_count=unknown chatgpt_count=unknown
fi

app_installed() {
    [[ -d "/Applications/$1.app" || -d "$HOME/Applications/$1.app" ]]
}

yes_no() {
    if "$@"; then printf yes; else printf no; fi
}

codex_installed() {
    type -P codex >/dev/null || [[ -x "$HOME/.local/bin/codex" ]]
}

claude_installed() {
    type -P claude >/dev/null || [[ -x "$HOME/.local/bin/claude" ||
        -d /opt/homebrew/lib/node_modules/@anthropic-ai/claude-code ||
        -d /usr/local/lib/node_modules/@anthropic-ai/claude-code ||
        -d "$HOME/.local/node/lib/node_modules/@anthropic-ai/claude-code" ]]
}

grok_installed() {
    type -P grok >/dev/null || [[ -x "$HOME/.grok/bin/grok" ]]
}

chatgpt_installed() {
    app_installed ChatGPT || app_installed 'ChatGPT Classic'
}

newest_mtime() {
    local root=$1 depth=$2 newest
    shift 2
    if [[ ! -d "$root" ]]; then
        printf 'none'
        return
    fi
    # stat emits epoch seconds and never prints a filename.
    if newest=$(/usr/bin/find -P "$root" -maxdepth "$depth" \
        \( -type d \( -name '*super-ev-mcp-private*' -o -name 'node_modules' \) -prune \) -o \
        \( -type f \( "$@" \) ! -iname '*credential*' ! -iname '*secret*' \
        ! -iname '*auth*' ! -iname '*token*' ! -iname '*key*' \
        -exec /usr/bin/stat -f '%m' {} + \) 2>/dev/null |
        /usr/bin/awk '/^[0-9]+$/ && $1 > newest { newest = $1 } END { if (newest) print newest }'); then
        printf '%s' "${newest:-none}"
    else
        printf 'unknown'
    fi
}

printf 'Newest session-file mtime in Unix seconds\n'
printf 'Codex | CLI installed=%s desktop installed=%s | codex=%s Codex.app=%s | mtime=%s\n' \
    "$(yes_no codex_installed)" "$(yes_no app_installed Codex)" "$codex_count" "$codex_app_count" \
    "$(newest_mtime "$HOME/.codex/sessions" 4 -name 'rollout-*.jsonl')"
printf 'Claude Code | installed=%s | claude=%s | mtime=%s\n' \
    "$(yes_no claude_installed)" "$claude_count" \
    "$(newest_mtime "$HOME/.claude/projects" 4 -name '*.jsonl')"
printf 'Grok Build | installed=%s | grok=%s grok-macos-x86_64=%s | mtime=%s\n' \
    "$(yes_no grok_installed)" "$grok_count" "$grok_intel_count" \
    "$(newest_mtime "$HOME/.grok/sessions" 3 -name summary.json -o -name events.jsonl -o -name updates.jsonl)"
printf 'Grok Bot | installed=%s | Grok Bot=%s Grok Bot Helper=%s Grok Bot Helper (Renderer)=%s Grok Bot Helper (GPU)=%s | mtime=none (no verified task session file)\n' \
    "$(yes_no app_installed 'Grok Bot')" "$grok_bot_count" "$grok_helper_count" \
    "$grok_renderer_count" "$grok_gpu_count"
printf 'Claude Mac app | installed=%s | Claude.app=%s | mtime=none (no verified app session file)\n' \
    "$(yes_no app_installed Claude)" "$claude_app_count"
printf 'ChatGPT Mac app (dot) | installed=%s | ChatGPT.app/Classic=%s | mtime=none (no verified app session file)\n' \
    "$(yes_no chatgpt_installed)" "$chatgpt_count"
