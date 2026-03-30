#!/bin/bash
# cmux-restore-claude.sh - cmux 重启后批量恢复 Claude sessions
# 遍历布局树，根据稳定坐标恢复对应的 session

set -euo pipefail

STATE_DIR="$HOME/.config/cmux/state"

if [[ ! -d "$STATE_DIR" ]]; then
    echo "无状态文件"
    exit 0
fi

echo "开始恢复 Claude Code sessions..."
echo ""

cmux tree --json 2>/dev/null | python3 -c "
import json, sys, os, hashlib, subprocess, time

tree = json.load(sys.stdin)
state_dir = os.path.expanduser('~/.config/cmux/state')
restored = 0
skipped = 0

for win in tree.get('windows', []):
    for ws in win.get('workspaces', []):
        ws_title = ws.get('title', 'unnamed')
        for pane in ws.get('panes', []):
            pane_idx = pane.get('index', 0)
            for surf in pane.get('surfaces', []):
                idx_in_pane = surf.get('index_in_pane', 0)
                new_ref = surf.get('ref', '')

                # 计算稳定 key
                stable_key = f'{ws_title}:{pane_idx}:{idx_in_pane}'
                file_key = hashlib.md5(stable_key.encode()).hexdigest()[:16]
                state_file = os.path.join(state_dir, f'claude_{file_key}.json')

                if os.path.exists(state_file):
                    with open(state_file) as f:
                        state = json.load(f)
                    session_id = state.get('session_id', '')
                    cwd = state.get('cwd', '')
                    model = state.get('model', '')

                    if session_id:
                        print(f'恢复: [{ws_title}] pane:{pane_idx} tab:{idx_in_pane} -> session {session_id[:8]}... ({model})')
                        # 先 cd 到原目录，再 resume
                        if cwd and os.path.isdir(cwd):
                            cmd = f'cd {cwd} && claude --resume {session_id}'
                        else:
                            cmd = f'claude --resume {session_id}'
                        subprocess.run(['cmux', 'send', '--surface', new_ref, cmd + chr(10)])
                        restored += 1
                        time.sleep(1.5)
                else:
                    skipped += 1

print('')
print(f'✓ 共恢复 {restored} 个 Claude Code 会话')
if skipped > 0:
    print(f'  ({skipped} 个 surface 无历史 session)')
"