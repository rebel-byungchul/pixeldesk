#!/bin/sh
# 작업 상태를 알려주는 훅을 CLI 설정에 넣고 뺀다: hooks.sh status|install|remove [claude|codex|agy] [설정 폴더]
# 다른 훅과 설정은 건드리지 않고, 고치기 전에 옆에 .pixeldesk-backup으로 복사해 둔다.
# 종료 코드: 0 성공(status는 설치됨), 1 설치 안 됨, 2 설정 파일을 읽을 수 없음, 3 jq 없음
set -u
PATH="/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin"
here=$(cd "$(dirname "$0")" && pwd)
support="$HOME/Library/Application Support/PixelDesk"
kind="${2:-claude}"
case "$kind" in
  claude) f="${3:-$HOME/.claude}/settings.json" ;;
  codex) f="${3:-$HOME/.codex}/hooks.json" ;;
  agy) f="${3:-$HOME/.gemini/config}/hooks.json" ;;
  *) echo "unknown CLI: $kind" >&2; exit 64 ;;
esac
command -v jq >/dev/null || exit 3
[ -L "$f" ] && f=$(readlink -f "$f")
new="$here/hooks.$kind.json"
if [ "$kind" = agy ]; then
  # agy는 훅 묶음마다 이름이 있다.
  ours=''; strip='del(.pixeldesk)'; add='. + $n[0]'; has='.pixeldesk == $n[0].pixeldesk'
else
  ours='def ours: (.command? // "") | contains("PixelDesk/hook.sh");'
  strip='if .hooks then .hooks |= with_entries(
    if any(.value[]?.hooks[]?; ours)
    then .value |= map(if any(.hooks[]?; ours) then .hooks |= map(select(ours | not)) | select(.hooks | length > 0) else . end)
         | select(.value | length > 0)
    else . end) | if .hooks == {} then del(.hooks) else . end else . end'
  # Codex는 순서로 승인을 기억하므로 항상 남의 훅 뒤에 붙인다.
  add='reduce ($n[0].hooks | to_entries[]) as $e (.; .hooks[$e.key] += $e.value)'
  has='. as $s | $n[0].hooks | keys | all(. as $k | any($s.hooks[$k][]?.hooks[]?; ours))'
fi

if [ -s "$f" ]; then jq -e 'type == "object" and ((.hooks // {}) | type == "object")' "$f" >/dev/null 2>&1 || exit 2; fi
installed() { [ -s "$f" ] && jq -e --slurpfile n "$new" "$ours $has" "$f" >/dev/null 2>&1; }

case "${1:-}" in
  status) installed; exit $(($? != 0)) ;;
  install)
    mkdir -p "$support" && { cmp -s "$here/hook.sh" "$support/hook.sh" || install -m 755 "$here/hook.sh" "$support/hook.sh"; } || exit 2
    installed && exit 0 # 다시 쓰면 순서가 바뀌어 Codex가 승인을 다시 물을 수 있다
    filter="$strip | $add" ;;
  remove) [ -s "$f" ] || exit 0; filter="$strip" ;;
  *) echo "usage: $0 status|install|remove [claude|codex|agy] [folder]" >&2; exit 64 ;;
esac

mkdir -p "$(dirname "$f")" || exit 2
tmp="$f.pixeldesk.$$"
trap 'rm -f "$tmp"' EXIT
if [ -s "$f" ]; then
  cp -p "$f" "$f.pixeldesk-backup" && cp -p "$f" "$tmp" || exit 2
  jq --slurpfile n "$new" "$ours $filter" "$f" > "$tmp" || exit 2
else
  (umask 077; echo '{}' | jq --slurpfile n "$new" "$ours $filter" > "$tmp") || exit 2
fi
mv -f "$tmp" "$f" || exit 2
