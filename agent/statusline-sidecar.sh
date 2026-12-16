#!/bin/bash
# Claude Code 상태줄 입력(JSON)을 세션별 사이드카 파일로 남긴다 — 에이전트 usage.py 가 컨텍스트 링·5시간/7일 사용량을 여기서 읽는다.
#
# 쓰는 법: 상태줄 스크립트(~/.claude/settings.json 의 statusLine.command) 맨 앞에서 stdin 을 받아 이 스크립트에 넘긴다.
#   input=$(cat)
#   echo "$input" | /경로/agent/statusline-sidecar.sh
#   ... 원래 상태줄 그리기 ...
# 상태줄을 따로 쓰지 않으면 statusLine.command 를 이 스크립트로 두어도 된다(그때 상태줄은 빈 줄로 보인다).
#
# 필요: jq. 실패해도 조용히 끝난다(상태줄을 막지 않는다).
# 여러 계정을 쓰면 CLAUDE_AS_ACCOUNT 환경변수로 계정 이름을 붙인다(없으면 default).
input=$(cat)
sid=$(printf '%s' "$input" | jq -r '.session_id // empty' 2>/dev/null)
[ -n "$sid" ] || exit 0
dir="${CMR_STATUSLINE_DIR:-$HOME/Library/Caches/cmr-statusline}"
mkdir -p "$dir" 2>/dev/null || exit 0
printf '%s' "$input" | jq -c --arg acct "${CLAUDE_AS_ACCOUNT:-default}" --argjson at "$(date +%s)" \
    '{at:$at, account:$acct, sessionId:.session_id, model:(.model.id // null),
      window:(.context_window.context_window_size // null), usage:(.context_window.current_usage // null),
      usedPct:(.context_window.used_percentage // null), rate:(.rate_limits // null)}' \
    > "$dir/$sid.json.tmp" 2>/dev/null && mv -f "$dir/$sid.json.tmp" "$dir/$sid.json" 2>/dev/null
exit 0
