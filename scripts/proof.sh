#!/bin/bash
set -u
cd "$(dirname "$0")/.." || exit 1
has_platform_path=0
if xcrun --sdk macosx --show-sdk-platform-path >/dev/null 2>&1; then
    has_platform_path=1
fi
mkdir -p .build
export CLANG_MODULE_CACHE_PATH="$PWD/.build/clang-cache"
app="$PWD/out/Worklight.app"
bin="$app/Contents/MacOS/Worklight"
passed=0
skipped=0
failed=0
check() {
    local title=$1
    shift
    if "$@"; then
        echo "PASS $title"
        passed=$((passed + 1))
    else
        echo "FAIL $title"
        failed=$((failed + 1))
    fi
}
skip() {
    echo "SKIP $1"
    skipped=$((skipped + 1))
}
bundle() {
    local begin=$SECONDS
    scripts/build-app.sh && codesign --verify --strict "$app" &&
        [[ $(/usr/libexec/PlistBuddy -c 'Print :LSUIElement' "$app/Contents/Info.plist") == true ]] &&
        lipo "$bin" -verify_arch "$(uname -m)" && [[ $((SECONDS - begin)) -lt 600 ]] || return 1
    echo "Bundle built in $((SECONDS - begin)) seconds; $(stat -f %z "$bin") byte executable"
}
clt_tests() {
    local dir=.build/clt
    cat > "$dir/main.swift" <<'SWIFT'
import Foundation
var failed = false
for check in allChecks {
    do { try check.run(); print("PASS \(check.name)") } catch { print("FAIL \(check.name): \(error)"); failed = true }
}
exit(failed ? 1 : 0)
SWIFT
    swiftc -module-cache-path "$CLANG_MODULE_CACHE_PATH" -j 2 -I "$dir" -L "$dir" -lWorklightCore \
        Sources/Worklight/{AgentConnections,Glyphs,HookConfig,Options,UpdateCheck}.swift \
        $(ls Tests/WorklightCoreTests/*.swift | /usr/bin/grep -v WorklightTests.swift) "$dir/main.swift" -o "$dir/WorklightChecks" && "$dir/WorklightChecks"
}
simulate() {
    "$bin" --simulate Fixtures/approval.json >.build/approval-result.json || return 1
    /usr/bin/python3 -IB - <<'PY'
import json
from pathlib import Path
result = json.loads(Path(".build/approval-result.json").read_bytes())
rows = result["rows"]
assert result["title"] == "1 needs you"
assert len(result["alerts"]) == 1 and result["alerts"][0]["id"] == "first"
assert rows[0]["id"] == "first" and rows[0]["target"] == "codex resume first"
assert [(r["id"], r["state"], r["project"]) for r in rows if r["agent"] == "Codex"] == [
    ("first", "needs-you", "orchard"), ("second", "working", "orchard")]
assert len({r["agent"] for r in rows}) == 6
available = [r for r in rows if r["state"] == "app-open"]
assert available and all(r["action"] == "Available" for r in available)
print('1 needs you | first: codex resume first | second: working | 1 alert | 6 agents')
PY
}
network() {
    # Allow only the release check, read-only Gemini CLI quota, and public provider status feeds.
    local pattern='URLSes''sion|NSURLCon''nection|NWCon''nection|CFNet''work|\bcu''rl\b|\bwg''et\b|https?''://'
    local result matches update='Sources/Worklight/UpdateCheck.swift:' status='Sources/Worklight/ProviderStatusPoller.swift:'
    matches=$(/usr/bin/grep -ERH "$pattern" --exclude='.env' --exclude='*.pem' --exclude='*.key' \
        --exclude='token.json' --exclude='tokens.json' Sources scripts tools Package.swift)
    result=$?
    [[ $result == 0 || $result == 1 ]] || return 1
    /usr/bin/grep -Fxv \
        -e "${update}"'final class UpdateCheck: NSObject, URLSes''sionTaskDelegate {' \
        -e "${update}"'        let url = URL(string: "https:''//api.github.com/repos/creekandstream/worklight/releases/latest")!' \
        -e "${update}"'        let configuration = URLSes''sionConfiguration.ephemeral' \
        -e "${update}"'        let session = URLSes''sion(configuration: configuration, delegate: self, delegateQueue: nil)' \
        -e 'Sources/Worklight/GeminiQuota.swift:final class GeminiQuota: NSObject, URLSes''sionTaskDelegate {' \
        -e 'Sources/Worklight/GeminiQuota.swift:        let configuration = URLSes''sionConfiguration.ephemeral' \
        -e 'Sources/Worklight/GeminiQuota.swift:        let session = URLSes''sion(configuration: configuration, delegate: self, delegateQueue: nil)' \
        -e 'Sources/Worklight/GeminiQuota.swift:    private func request(_ method: String, body: [String: Any], token: String, session: URLSes''sion) -> Response? {' \
        -e 'Sources/Worklight/GeminiQuota.swift:        let endpoint = URL(string: "https:''//cloudcode-pa.googleapis.com/v1internal:" + method)!' \
        -e 'Sources/Worklight/GeminiQuota.swift:    func urlSession(_ session: URLSes''sion, task: URLSes''sionTask,' \
        -e "${status}"'final class ProviderStatusPoller: NSObject, URLSes''sionTaskDelegate {' \
        -e "${status}"'             endpoint: URL(string: "https:''//status.openai.com/api/v2/summary.json")!,' \
        -e "${status}"'             pageURL: "https:''//status.openai.com",' \
        -e "${status}"'             endpoint: URL(string: "https:''//status.claude.com/api/v2/summary.json")!,' \
        -e "${status}"'             pageURL: "https:''//status.claude.com",' \
        -e "${status}"'             endpoint: URL(string: "https:''//status.x.ai/api/v2/summary.json")!,' \
        -e "${status}"'             pageURL: "https:''//status.x.ai",' \
        -e "${status}"'             endpoint: URL(string: "https:''//status.cloud.google.com/incidents.json")!,' \
        -e "${status}"'             pageURL: "https:''//status.cloud.google.com",' \
        -e "${status}"'            let configuration = URLSes''sionConfiguration.ephemeral' \
        -e "${status}"'            let session = URLSes''sion(configuration: configuration, delegate: self, delegateQueue: nil)' \
        -e "${status}"'    func urlSession(_ session: URLSes''sion, task: URLSes''sionTask,' \
        -e "${update}"'    func urlSession(_ session: URLSes''sion, task: URLSes''sionTask,' \
        -e 'Sources/Worklight/Options.swift:    let supportURL = "https:''//ko-fi.com/creekandstream"' <<< "$matches"
    result=$?
    [[ $result == 1 || -z $matches ]]
}
playback_only() {
    local pattern='NSSound|AVAudioEngine|AVCapture|inputNode|AVFoundation' result
    /usr/bin/grep -ERl --include='*.swift' "$pattern" Sources
    result=$?
    [[ $result == 1 ]] || return 1
    /usr/bin/strings -a "$bin" > .build/audio-references.txt &&
        /usr/bin/nm -u "$bin" >> .build/audio-references.txt &&
        /usr/bin/otool -L "$bin" >> .build/audio-references.txt || return 1
    /usr/bin/grep -Eo "$pattern" .build/audio-references.txt
    result=$?
    [[ $result == 1 ]] && /usr/bin/grep -Fq 'AudioServicesPlaySystemSound' .build/audio-references.txt &&
        /usr/bin/grep -Fq 'AudioServicesCreateSystemSoundID' .build/audio-references.txt &&
        /usr/bin/grep -Fq 'AudioToolbox.framework' .build/audio-references.txt || return 1
    local info="$app/Contents/Info.plist"
    ! /usr/libexec/PlistBuddy -c 'Print :NSMicrophoneUsageDescription' "$info" >/dev/null 2>&1
}
version_metadata() {
    local info="$app/Contents/Info.plist" version=1.6
    [[ $(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$info") == "$version" ]] &&
        [[ $(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$info") == 7 ]] &&
        /usr/bin/grep -Fq "as? String ?? \"$version\"" Sources/Worklight/UpdateCheck.swift
}
public_remote() {
    local remotes urls url
    local allowed='^((https?|ssh)://(git@)?github\.com/|git@github\.com:)creekandstream/worklight(\.git)?/?$'
    remotes=$(git remote) || return 1
    [[ -z $remotes ]] && return 0
    [[ $remotes == origin ]] || return 1
    urls=$(git remote get-url --all origin) || return 1
    while IFS= read -r url; do
        [[ $url =~ $allowed ]] || return 1
    done <<< "$urls"
    urls=$(git remote get-url --push --all origin) || return 1
    while IFS= read -r url; do
        [[ $url =~ $allowed ]] || return 1
    done <<< "$urls"
}
hygiene() {
    local tag='(Co''dex)' file rc
    if git log --all --format=%B | /usr/bin/grep -Fq "$tag"; then return 1; fi
    while IFS= read -r -d '' file; do
        case "$file" in TASK-queue-*.md) continue ;; esac  # Queue input quotes the forbidden tag.
        [[ -e "$file" || -L "$file" ]] || continue  # Tracked files may be deleted in the working tree.
        /usr/bin/grep -Fq "$tag" "$file"
        rc=$?
        [[ $rc == 1 ]] || return 1
    done < <(git ls-files --cached --others --exclude-standard -z -- . ':!.env' ':!**/.env' ':!*.pem' ':!*.key' ':!token.json' ':!tokens.json' ':!**/token.json' ':!**/tokens.json')
}
no_machine_details() {
    # Keep literals split so the scan can include this script.
    local pattern='/Us''ers/|Mac''Book|22H''730|192\.168\.'
    local result
    git grep -IlE "$pattern" -- . ':!.env' ':!**/.env' ':!*.pem' ':!*.key' ':!token.json' ':!tokens.json' ':!**/token.json' ':!**/tokens.json'
    result=$?
    [[ $result == 1 ]]
}
check 'every check function is in allChecks' /usr/bin/python3 -IB scripts/check-registry.py
if [[ $has_platform_path == 1 ]]; then
    check 'swift build -c release' swift build -c release -j 2 --disable-sandbox --manifest-cache local
else
    skip 'swift build -c release (SwiftPM needs the Xcode platform path; Command Line Tools only; covered by the swiftc bundle build)'
fi
check 'ad-hoc bundle, LSUIElement, host architecture and build time' bundle
check 'playback-only source and binary' playback_only
check 'bundle and update fallback version agree' version_metadata
bundled_app_icon() {
    cmp Resources/AppIcon/AppIcon.icns "$app/Contents/Resources/AppIcon.icns" &&
        [[ $(/usr/libexec/PlistBuddy -c 'Print :CFBundleIconFile' "$app/Contents/Info.plist") == AppIcon ]] || return 1
    echo 'Bundled Contents/Resources/AppIcon.icns with CFBundleIconFile=AppIcon'
}
check 'app icon resource and bundle metadata' bundled_app_icon
brand_assets() {
    local file
    for file in Resources/Brand/worklight-logo-{128,256,512,1024}.png; do
        [[ -s "$file" ]] || return 1
        echo "$file ($(stat -f %z "$file") bytes)"
    done
}
check 'four brand logo PNG sizes' brand_assets
readme_tagline() {
    local result
    /usr/bin/grep -Eq 'Know when your AI (coding )?agents need you' README.md
    result=$?
    [[ $result == 1 ]]
}
check 'README contains no retired tagline' readme_tagline
provider_checksums() (
    cd Resources/ProviderIcons && shasum -a 256 -c SHA256SUMS
)
bundled_provider_pngs() {
    local name pixels file
    for name in codex claude grok grokbot antigravity; do
        for pixels in 18 36 54; do
            file="$name-$pixels.png"
            cmp "Resources/ProviderIcons/$file" "$app/Contents/Resources/ProviderIcons/$file" || return 1
            echo "Bundled $file"
        done
    done
}
check 'provider asset checksums' provider_checksums
check 'all fifteen provider PNGs in the app bundle' bundled_provider_pngs
if [[ $has_platform_path == 1 ]]; then
    check 'swift test' swift test -j 2 --disable-sandbox --manifest-cache local
else
    skip 'swift test (SwiftPM needs the Xcode platform path; Command Line Tools only; covered by the CLT unit checks)'
    check 'same unit checks via Command Line Tools' clt_tests
fi
check 'six-agent simulation and two-session acceptance' simulate
glyph_sheet() {
    local sheet=.debug/glyph-sheet.png
    mkdir -p .debug &&
        "$bin" --glyph-sheet "$sheet" &&
        [[ -s "$sheet" ]] || return 1
    echo "$sheet ($(stat -f %z "$sheet") bytes)"
}
check 'padded glyphs and 1x/2x PNG sheet with idle and provider marks' glyph_sheet
menu_sheets() {
    local file log=.build/menu-sheet.stderr
    local -a sheets
    sheets=(.build/menu-{light,dark}-{1,2}x.png .build/menubar-states-2x.png
        .build/pill-{running,needs-you,done}-{blue,black,light}.png .build/idle-{dark,light}{,-zoom}.png
        .build/pill-{codex-grok-running,needs-you,done,claude-codex-grok,antigravity}.png
        .build/split-{running-done,three,after-open}.png)
    rm -f "${sheets[@]}" || return 1
    if ! WORKLIGHT_DEBUG=1 "$bin" --menu-sheet .build 2>"$log" ||
        /usr/bin/grep -Fq 'using drawn' "$log"; then
        cat "$log" >&2
        return 1
    fi
    echo 'In-bundle menu renderer reported no provider glyph fallbacks'
    for file in "${sheets[@]}"; do
        [[ -s "$file" ]] || return 1
        echo "$file ($(stat -f %z "$file") bytes)"
    done
}
check 'menu width at most 320 pt, light/dark menu PNGs, and status previews with a yellow Available bulb' menu_sheets
no_mark_export() {
    local result
    /usr/bin/grep -Frl -- '--export-mark' Sources/Worklight/
    result=$?
    [[ $result == 1 ]]
}
check 'removed mark export flag' no_mark_export
check 'network source scan for release check, Gemini quota, and public provider status feeds' network
no_status_button_tint() {
    local result
    /usr/bin/grep -Frl 'contentTintColor' Sources/
    result=$?
    [[ $result == 1 ]]
}
check 'status button tint source scan' no_status_button_tint
check 'temporary HOME hook lifecycle and Antigravity states' /usr/bin/python3 -IB scripts/test-hooks.py "$bin"
session_exit() {
    /usr/bin/python3 -IB - "$bin" <<'PY'
import json
import select
import subprocess
import sys
import tempfile
import time
from pathlib import Path

sys.path.insert(0, "scripts")
from observe import process_info

with tempfile.TemporaryDirectory(prefix="worklight-exit-") as home:
    with subprocess.Popen(["/bin/sleep", "30"]) as agent:
        try:
            _, owner = process_info(agent.pid)
            hooks = Path(home) / "Library/Caches/Worklight/hooks"
            hooks.mkdir(parents=True)
            (hooks / ("a" * 64 + ".json")).write_text(json.dumps([{
                "id": "proof", "agent": "Claude Code", "event": "UserPromptSubmit",
                "project": "fixture", "at": time.time(), "owner": owner,
            }]))
            with subprocess.Popen([sys.argv[1], "--headless-exit-proof", home],
                                  stderr=subprocess.PIPE, bufsize=0) as app:
                try:
                    def expect(line, timeout):
                        assert select.select([app.stderr], [], [], timeout)[0], f"Timed out waiting for {line!r}"
                        assert app.stderr.readline() == line, f"Expected {line!r} from Worklight"

                    expect(b"working\n", 5)
                    start = time.monotonic()
                    agent.kill()
                    agent.wait(timeout=2)
                    expect(b"gone\n", max(0, start + 2 - time.monotonic()))
                    duration = time.monotonic() - start
                    assert duration < 2
                    print(f"Working row disappeared {duration:.3f} s after sleep was killed")
                finally:
                    app.terminate()
        finally:
            if agent.poll() is None:
                agent.kill()
PY
}
check 'working row disappears within 2 seconds of agent exit' session_exit
check '60-second headless idle CPU below 2% and no status item' /usr/bin/python3 -IB scripts/idle.py "$bin"
check 'product files and commit messages' hygiene
check 'no git remote or public Worklight origin only' public_remote
check 'no personal machine details in tracked text files' no_machine_details
if command -v gitleaks >/dev/null 2>&1; then
    check 'gitleaks working tree scan' gitleaks detect --no-banner --redact --no-git
else
    skip 'gitleaks working tree scan (gitleaks unavailable)'
fi
echo "Unverified live: Codex desktop, Claude Code, Claude Mac app, ChatGPT Mac app (dot), Antigravity CLI. Grok Build approval timing awaits the live checklist."
echo 'App: out/Worklight.app'
echo 'open out/Worklight.app'
echo 'Hook setup: Worklight → Settings → Providers → Connect agents'
echo "Proof: $passed PASS, $skipped SKIP, $failed FAIL"
[[ $failed == 0 ]]
