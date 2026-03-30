#!/bin/bash
# cmux-session-capture.sh - SessionStart hook 调用
# 从 cmux tree 中提取稳定坐标，建立 session 映射

set -euo pipefail

# Read JSON input from stdin
INPUT=$(cat)

# Extract fields from JSON
SESSION_ID=$(echo "$INPUT" | jq -r '.session_id // empty')
CWD=$(echo "$INPUT" | jq -r '.cwd // empty')
SOURCE=$(echo "$INPUT" | jq -r '.source // empty')  # startup/resume/compact/clear
MODEL=$(echo "$INPUT" | jq -r '.model // empty')

# Only proceed if we have both CMUX_SURFACE_ID and SESSION_ID
if [[ -z "${CMUX_SURFACE_ID:-}" || -z "$SESSION_ID" ]]; then
    exit 0
fi

# State directory for session mappings
STATE_DIR="$HOME/.config/cmux/state"
mkdir -p "$STATE_DIR"

# 从 tree 中找到当前 surface 的稳定坐标
# 使用 "here": true 标记定位当前 surface
# stable_key = workspace_title:pane_index:index_in_pane
STABLE_KEY=$(cmux tree --json 2>/dev/null | python3 -c "
import json, sys

tree = json.load(sys.stdin)
for win in tree.get('windows', []):
    for ws in win.get('workspaces', []):
        ws_title = ws.get('title', 'unnamed')
        for pane in ws.get('panes', []):
            pane_idx = pane.get('index', 0)
            for surf in pane.get('surfaces', []):
                # 使用 here 字段定位当前 surface
                if surf.get('here', False):
                    idx_in_pane = surf.get('index_in_pane', 0)
                    print(f'{ws_title}:{pane_idx}:{idx_in_pane}')
                    sys.exit(0)
print('')
")

# 如果找不到稳定坐标，退出
if [[ -z "$STABLE_KEY" ]]; then
    exit 0
fi

# 用 stable_key 的 md5 做文件名，避免特殊字符问题
FILE_KEY=$(echo -n "$STABLE_KEY" | md5 | cut -c1-16)

# 注册 layout-change hook（幂等，多次调用只保留最新）
cmux set-hook layout-change "bash $HOME/.config/cmux/bin/cmux-layout-changed.sh" 2>/dev/null || true

# Write session mapping
MAPPING_FILE="$STATE_DIR/claude_${FILE_KEY}.json"
cat > "$MAPPING_FILE" <<EOF
{
  "session_id": "$SESSION_ID",
  "cwd": "$CWD",
  "stable_key": "$STABLE_KEY",
  "surface_ref": "$CMUX_SURFACE_ID",
  "source": "$SOURCE",
  "model": "$MODEL",
  "ts": $(date +%s)
}
EOF