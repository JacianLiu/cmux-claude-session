#!/bin/bash
# cmux-session-end.sh - Claude 退出时清理状态文件，防止误恢复

INPUT=$(cat)
SESSION_ID=$(echo "$INPUT" | jq -r '.session_id // empty')

STATE_DIR="$HOME/.config/cmux/state"
[[ -d "$STATE_DIR" ]] || exit 0
[[ -z "$SESSION_ID" ]] && exit 0

for f in "$STATE_DIR"/claude_*.json; do
    [[ -f "$f" ]] || continue
    sid=$(jq -r '.session_id // empty' "$f" 2>/dev/null)
    if [[ "$sid" == "$SESSION_ID" ]]; then
        rm -f "$f"
        break
    fi
done
