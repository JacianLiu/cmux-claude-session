#!/bin/bash
# install.sh - 安装 cmux session 管理系统

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_DIR="$HOME/.config/cmux"
BIN_DIR="$CONFIG_DIR/bin"
STATE_DIR="$CONFIG_DIR/state"
CLAUDE_SETTINGS="$HOME/.claude/settings.json"

echo "=== cmux Session Management Installer ==="
echo ""

# 1. 创建目录
echo "1. 创建目录..."
mkdir -p "$BIN_DIR"
mkdir -p "$STATE_DIR"

# 2. 复制脚本
echo "2. 安装脚本..."
if [[ "$SCRIPT_DIR" != "$CONFIG_DIR" ]]; then
    cp "$SCRIPT_DIR/bin/cmux-session-capture.sh" "$BIN_DIR/"
    cp "$SCRIPT_DIR/bin/cmux-session-end.sh" "$BIN_DIR/"
    cp "$SCRIPT_DIR/bin/cmux-layout-changed.sh" "$BIN_DIR/"
    cp "$SCRIPT_DIR/bin/cmux-resume-session.sh" "$BIN_DIR/"
    cp "$SCRIPT_DIR/bin/cmux-restore-claude.sh" "$BIN_DIR/"
else
    echo "  脚本已在 ${BIN_DIR}，跳过复制"
fi
chmod +x "$BIN_DIR"/*.sh

# 3. 配置 Claude hooks
echo "3. 配置 Claude hooks..."

mkdir -p "$(dirname "$CLAUDE_SETTINGS")"

if [[ ! -f "$CLAUDE_SETTINGS" ]]; then
    echo "  创建 $CLAUDE_SETTINGS"
    cat > "$CLAUDE_SETTINGS" <<'EOF'
{
  "hooks": {}
}
EOF
fi

# 使用 Python 幂等地合并 hooks，不破坏现有配置
python3 <<PYEOF
import json, sys

settings_path = '$CLAUDE_SETTINGS'

with open(settings_path, 'r') as f:
    settings = json.load(f)

hooks = settings.setdefault('hooks', {})

# 清理旧的 Stop/SessionEnd hook（如果存在）
session_end_cmd = 'bash ~/.config/cmux/bin/cmux-session-end.sh'
for event in ('Stop', 'SessionEnd'):
    if event in hooks:
        hooks[event] = [
            entry for entry in hooks[event]
            if not any(h.get('command') == session_end_cmd for h in entry.get('hooks', []))
        ]
        if not hooks[event]:
            del hooks[event]
            print(f'  移除旧 {event} hook')

# --- SessionStart: 捕获 session ---
session_start = hooks.setdefault('SessionStart', [])
capture_cmd = 'bash ~/.config/cmux/bin/cmux-session-capture.sh'
for matcher in ('startup', 'resume'):
    existing = next((e for e in session_start if e.get('matcher') == matcher), None)
    if existing is None:
        session_start.append({
            'matcher': matcher,
            'hooks': [{'type': 'command', 'command': capture_cmd}]
        })
        print(f'  添加 SessionStart/{matcher} hook')
    elif not any(h.get('command') == capture_cmd for h in existing.get('hooks', [])):
        existing.setdefault('hooks', []).append({'type': 'command', 'command': capture_cmd})
        print(f'  更新 SessionStart/{matcher} hook')
    else:
        print(f'  SessionStart/{matcher} hook 已存在，跳过')

with open(settings_path, 'w') as f:
    json.dump(settings, f, indent=2, ensure_ascii=False)
    f.write('\n')
PYEOF

# 4. 注册 cmux layout-change hook（需要 cmux 运行中）
echo "4. 注册 cmux layout-change hook..."
if cmux ping >/dev/null 2>&1; then
    cmux set-hook layout-change "bash $HOME/.config/cmux/bin/cmux-layout-changed.sh"
    echo "  已注册 layout-change hook"
else
    echo "  cmux 未运行，跳过（下次 Claude 启动时自动注册）"
fi

# 5. 写入别名到 ~/.zshrc
echo "5. 配置命令别名..."
ZSHRC="$HOME/.zshrc"
ALIAS_BLOCK='# cmux session aliases
alias cr="bash ~/.config/cmux/bin/cmux-resume-session.sh"
alias crr="bash ~/.config/cmux/bin/cmux-restore-claude.sh"'

if grep -q 'cmux session aliases' "$ZSHRC" 2>/dev/null; then
    echo "  别名已存在，跳过"
else
    printf '\n%s\n' "$ALIAS_BLOCK" >> "$ZSHRC"
    echo "  已写入 ~/.zshrc (cr / crr)"
    echo "  运行 source ~/.zshrc 或重开终端生效"
fi

# 6. 完成
echo "✓ 安装完成!"
echo ""
echo "文件位置:"
echo "  脚本:  $BIN_DIR"
echo "  状态:  $STATE_DIR"
echo "  配置:  $CLAUDE_SETTINGS"
echo ""
echo "使用方法:"
echo "  1. 在 cmux pane 中启动 Claude（session 自动捕获）"
echo "  2. cmux 重启/崩溃后恢复: crr"
echo "  3. 查看所有 sessions: cr --list"
echo ""
echo "详细文档: $SCRIPT_DIR/README.md"
