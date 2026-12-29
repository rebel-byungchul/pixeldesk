#!/bin/sh
# Claude Code 훅: 세션별 상태(working/waiting/done)와 프로젝트 폴더 이름만 파일로 남긴다. 대화나 도구 내용은 저장하지 않는다.
# PixelDesk가 이 파일을 읽어 캐릭터 말풍선을 띄운다. 어떤 경우에도 Claude Code를 막지 않도록 항상 0으로 끝난다.
d="$HOME/Library/Application Support/PixelDesk/sessions"
PATH="/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin"
IFS="$(printf '\t')" read -r event id kind agent cwd <<EOF
$(jq -r '[.hook_event_name, .session_id, .notification_type // "-", .agent_id // "-", .cwd // "-"] | @tsv' 2>/dev/null)
EOF
case "$id" in ''|*[!A-Za-z0-9_-]*) exit 0 ;; esac
f="$d/$id"
cur=
[ -f "$f" ] && read -r cur < "$f"
# 전체 경로는 남기지 않는다. 작업 중 폴더를 옮겨도 이름이 바뀌지 않게 프로젝트 폴더를 먼저 쓴다.
p="${CLAUDE_PROJECT_DIR:-$cwd}"
if [ "$p" = "$HOME" ]; then name=home; else name="${p##*/}"; fi
new=
case "$event" in
  UserPromptSubmit) new=working ;;
  PreToolUse|PermissionRequest) new=waiting ;; # PreToolUse는 AskUserQuestion에만 연결한다
  PostToolUse|PostToolUseFailure)
    # 서브에이전트의 도구 사용은 승인 대기가 풀렸을 때만 반영한다
    if [ "$agent" = - ] || [ "$cur" = waiting ]; then new=working; fi ;;
  Stop|StopFailure) new=done ;;
  Notification)
    case "$kind" in
      permission_prompt|elicitation_dialog) new=waiting ;;
      idle_prompt) [ "$cur" = done ] || rm -f "$f" ;; # Esc로 중단하면 Stop이 오지 않는다
    esac ;;
  SessionEnd) rm -f "$f" ;;
esac
if [ -n "$new" ]; then
  mkdir -p "$d" && printf '%s\n%s' "$new" "$name" > "$d/.$id.$$" && mv -f "$d/.$id.$$" "$f"
fi 2>/dev/null
exit 0
