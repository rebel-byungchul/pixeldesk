#!/bin/bash
# 임시 홈 폴더에서 테스트를 돌린다. 실제 로그인, 설정, 앱은 건드리지 않는다.
set -euo pipefail
cd "$(dirname "$0")"
T=$(mktemp -d "${TMPDIR:-/tmp}/pixeldesk-tests.XXXXXX")
# 테스트용 설정은 이름이 달라 실제 앱 설정과 섞이지 않는다.
trap 'rm -rf "$T"; defaults delete pixeldesk-tests >/dev/null 2>&1 || true' EXIT
mkdir "$T/home"

echo "Hook scripts"
bad=0
check() { if [ "$1" = "$2" ]; then echo "  ok   $3"; else echo "FAIL   $3 (got '$1', expected '$2')"; bad=1; fi; }
S="$T/home/.claude/settings.json"; D="$T/home/Library/Application Support/PixelDesk/sessions"
hooks() { local r=0; HOME="$T/home" ./hooks.sh "$1" || r=$?; echo $r; }
mkdir -p "$T/home/.claude"
echo '{"model":"x","hooks":{"Stop":[{"hooks":[{"type":"command","command":"mine"}]}]}}' > "$S"; cp "$S" "$T/before"
check "$(hooks status)" 1 "not installed at first"
check "$(hooks install)$(hooks install)$(hooks status)" 000 "install twice"
check "$(jq -c '[.hooks.Stop[].hooks[].command | contains("PixelDesk")]' "$S")" '[false,true]' "other hooks are kept, no duplicates"
check "$(hooks remove)$(jq -cS . "$S")" "0$(jq -cS . "$T/before")" "remove restores the settings"
echo '{broken' > "$S"; check "$(hooks install)$(cat "$S")" "2{broken" "broken settings are left alone"

unset CLAUDE_PROJECT_DIR
hook() { printf '%s' "$1" | HOME="$T/home" ./hook.sh; head -1 "$D/s1" 2>/dev/null || echo none; }
check "$(hook '{"hook_event_name":"UserPromptSubmit","session_id":"s1"}')" working "prompt"
check "$(hook '{"hook_event_name":"PermissionRequest","session_id":"s1"}')" waiting "permission"
check "$(hook '{"hook_event_name":"PostToolUse","session_id":"s1"}')" working "tool finished"
check "$(hook '{"hook_event_name":"Stop","session_id":"s1"}')" "done" "stop"
check "$(hook 'garbage')" "done" "garbage is ignored"
hook '{"hook_event_name":"Stop","session_id":"s1","cwd":"/secret/place/my app"}' >/dev/null
check "$(cat "$D/s1")" "$(printf 'done\nmy app\nclaude')" "only the folder name is stored"
export CLAUDE_PROJECT_DIR=/secret/place/project; hook '{"hook_event_name":"Stop","session_id":"s1","cwd":"/tmp"}' >/dev/null; unset CLAUDE_PROJECT_DIR
check "$(cat "$D/s1")" "$(printf 'done\nproject\nclaude')" "project folder wins over the current one"
hook '{"hook_event_name":"Stop","session_id":"../evil"}' >/dev/null; check "$(ls "$D/.." | grep -c evil || true)" 0 "unsafe session id"
check "$(hook '{"hook_event_name":"SessionEnd","session_id":"s1"}')" none "session end"

# Codex와 agy
at() { local k=$1; printf '%s' "$2" | HOME="$T/home" ./hook.sh "$k" >/dev/null; tr '\n' ' ' < "$D/s1" 2>/dev/null || echo none; }
c() { at codex "{\"hook_event_name\":\"$1\",\"session_id\":\"s1\",\"cwd\":\"/w/api\"}"; }
check "$(c UserPromptSubmit)/$(c PermissionRequest)/$(c PostToolUse)/$(c Stop)/$(c Interrupt)" "working api codex/waiting api codex/working api codex/done api codex/none" "Codex session"
g() { at agy "{\"hookEventName\":\"$1\",\"conversationId\":\"${2:-s1}\",\"rootConversationId\":\"s1\",\"cwd\":\"/w/web\",\"fullyIdle\":${3:-true}}"; }
check "$(g PreInvocation)/$(g Stop s1 false)/$(g Stop)" "working web agy/working web agy/done web agy" "agy session"
g PreInvocation s2 >/dev/null; check "$(ls "$D" | grep -c s2 || true)" 0 "agy subagents are not counted"
check "$(echo '{}' | HOME="$T/home" ./hook.sh codex)" "" "Codex gets no output, which it would add to the conversation"
rm -f "$D/s1"
X="$T/home/.codex/hooks.json"; mkdir -p "$T/home/.codex"
other() { jq -c '[.hooks.Stop[].hooks[].command | contains("PixelDesk")]' "$X"; }
k() { local r=0; HOME="$T/home" ./hooks.sh "$@" || r=$?; echo $r; }
echo '{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"mine"}]}]}}' > "$X"; cp "$X" "$T/before"
check "$(k status codex)$(k install codex)$(k status codex)$(other)" '100[false,true]' "Codex: ours goes last"
jq '.hooks.Stop += [{"hooks":[{"type":"command","command":"later"}]}]' "$X" > "$T/x" && cp "$T/x" "$X"; k install codex >/dev/null
check "$(cmp "$T/x" "$X" && echo same)" same "Codex: installing again changes nothing, so approvals stay"
cp "$T/before" "$X"; k install codex >/dev/null; check "$(k remove codex)$(jq -cS . "$X")" "0$(jq -cS . "$T/before")" "Codex: remove restores the file"
A="$T/home/.gemini/config/hooks.json"; mkdir -p "$(dirname "$A")"; echo '{"mine":{"Stop":[]}}' > "$A"
check "$(k status agy)$(k install agy)$(k status agy)$(jq -c keys "$A")$(k remove agy)$(jq -c . "$A")" '100["mine","pixeldesk"]0{"mine":{"Stop":[]}}' "agy: added next to others and removed"
check "$(k install codex "$T/own home")$(k status codex "$T/own home")" 00 "a separate login's folder"
check "$(k install nope)" 64 "unknown CLI"

swiftc -enable-bare-slash-regex $(ls Sources/*.swift | grep -v '/main.swift$') Tests/main.swift -o "$T/pixeldesk-tests"
CFFIXED_USER_HOME="$T/home" "$T/pixeldesk-tests" || bad=1
exit $bad
