#!/bin/sh
# Claude Code 설정(~/.claude/settings.json)에 PixelDesk 훅을 넣고 뺀다: hooks.sh status|install|remove
# 다른 훅과 설정은 건드리지 않고, 고치기 전에 settings.json.pixeldesk-backup으로 복사해 둔다.
# 종료 코드: 0 성공(status는 설치됨), 1 설치 안 됨, 2 설정 파일을 읽을 수 없음, 3 jq 없음
set -u
PATH="/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin"
here=$(cd "$(dirname "$0")" && pwd)
support="$HOME/Library/Application Support/PixelDesk"
f="$HOME/.claude/settings.json"
command -v jq >/dev/null || exit 3
[ -L "$f" ] && f=$(readlink -f "$f")
ours='def ours: (.command? // "") | contains("PixelDesk/hook.sh");'
strip='if .hooks then .hooks |= with_entries(
  if any(.value[]?.hooks[]?; ours)
  then .value |= map(if any(.hooks[]?; ours) then .hooks |= map(select(ours | not)) | select(.hooks | length > 0) else . end)
       | select(.value | length > 0)
  else . end) | if .hooks == {} then del(.hooks) else . end else . end'
new="$here/hooks.example.json"

if [ -s "$f" ]; then jq -e 'type == "object" and ((.hooks // {}) | type == "object")' "$f" >/dev/null 2>&1 || exit 2; fi

case "${1:-}" in
  status)
    [ -s "$f" ] || exit 1
    jq -e --slurpfile n "$new" "$ours"' . as $s | $n[0].hooks | keys | all(. as $k | any($s.hooks[$k][]?.hooks[]?; ours))' "$f" >/dev/null 2>&1 || exit 1
    exit 0 ;;
  install) filter="$strip"' | reduce ($n[0].hooks | to_entries[]) as $e (.; .hooks[$e.key] += $e.value)' ;;
  remove) [ -s "$f" ] || exit 0; filter="$strip" ;;
  *) echo "usage: $0 status|install|remove" >&2; exit 64 ;;
esac

mkdir -p "$(dirname "$f")" "$support" || exit 2
[ "$1" = install ] && { install -m 755 "$here/hook.sh" "$support/hook.sh" || exit 2; }
tmp="$f.pixeldesk.$$"
trap 'rm -f "$tmp"' EXIT
if [ -s "$f" ]; then
  cp -p "$f" "$f.pixeldesk-backup" && cp -p "$f" "$tmp" || exit 2
  jq --slurpfile n "$new" "$ours $filter" "$f" > "$tmp" || exit 2
else
  (umask 077; echo '{}' | jq --slurpfile n "$new" "$ours $filter" > "$tmp") || exit 2
fi
mv -f "$tmp" "$f" || exit 2
