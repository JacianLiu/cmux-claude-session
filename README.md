# cmux Session Management

Automatically captures and manages Claude session IDs for cmux panes using stable layout coordinates.

## 核心设计

**问题**: cmux 的 surface ID 在重启后会变化，无法直接用于持久化映射。

**解决方案**: 使用布局树的稳定坐标作为 key：
```
stable_key = workspace_title:pane_index:index_in_pane
```

这三个维度在 cmux 重启后保持不变（前提是布局结构未改变）。

## 文件结构

```
~/.config/cmux/
├── bin/
│   ├── cmux-session-capture.sh    # SessionStart hook (自动运行)
│   ├── cmux-layout-changed.sh     # layout-change hook (自动注册)
│   ├── cmux-resume-session.sh     # 单 session 恢复工具
│   └── cmux-restore-claude.sh     # 批量恢复脚本
├── state/
│   └── claude_<hash>.json         # Session 映射文件
└── install.sh                     # 安装脚本
```

## 快速开始

### 1. 安装

```bash
cd ~/.config/cmux
bash install.sh
```

### 2. 正常使用

在 cmux pane 中启动 Claude，session 会自动被捕获：

```bash
claude
# SessionStart hook 自动触发，记录 session ID 和稳定坐标
```

### 3. cmux 重启后恢复

```bash
bash ~/.config/cmux/bin/cmux-restore-claude.sh
```

输出示例：
```
开始恢复 Claude Code sessions...

恢复: [风险大盘] pane:0 tab:0 -> session abc123de... (claude-sonnet-4-6)
恢复: [风险大盘] pane:1 tab:0 -> session def456gh... (claude-sonnet-4-6)

✓ 共恢复 2 个 Claude Code 会话
```

## 命令参考

### cmux-resume-session.sh

恢复当前 pane 的 session 或列出所有 sessions。

```bash
# 恢复当前 pane 的 session
bash ~/.config/cmux/bin/cmux-resume-session.sh

# 列出所有活跃 sessions
bash ~/.config/cmux/bin/cmux-resume-session.sh --list

# 交互式切换 (需要 fzf)
bash ~/.config/cmux/bin/cmux-resume-session.sh --switch
```

输出示例：
```
Active Claude Sessions:
=======================

Session: test-ses...
  Location: 风险大盘:0:0
  CWD: /Users/didi/test-project
  Model: claude-sonnet-4-6
  Age: 42s ago
```

### cmux-restore-claude.sh

批量恢复所有 sessions（cmux 重启后使用）。

```bash
bash ~/.config/cmux/bin/cmux-restore-claude.sh
```

## 工作原理

### 1. Session 捕获 + layout-change 注册 (SessionStart Hook)

当 Claude 启动或恢复时，SessionStart hook 触发：

```
Claude 启动/恢复
    ↓
SessionStart hook 触发 (startup / resume)
    ↓
JSON 通过 stdin 传递:
{
  "session_id": "abc123...",
  "cwd": "/Users/didi/projects",
  "source": "startup",
  "model": "claude-sonnet-4-6"
}
    ↓
读取 CMUX_SURFACE_ID 环境变量 (surface UUID，跨移动稳定)
    ↓
调用 cmux tree --json 获取布局树
    ↓
遍历树找到当前 surface，计算稳定坐标:
stable_key = "风险大盘:0:0"
    ↓
写入映射文件:
~/.config/cmux/state/claude_<hash>.json
    ↓
注册 cmux layout-change hook (幂等)
```

### 2. 实时布局感知 (layout-change Hook)

当用户调整 cmux 布局（新增/关闭 pane、拖拽 surface）时自动触发：

```
布局变化
    ↓
cmux layout-change hook 触发
    ↓
cmux-layout-changed.sh 执行:
  获取全量拓扑 (含 UUID)
  遍历所有状态文件
  用 surface UUID 锚定 → 查找新位置
  stable_key 变化则重命名文件 + 更新内容
    ↓
所有 session 的坐标自动修正
```

**关键设计**：`surface UUID` 跨 move/reorder 保持不变，作为稳定锚点；`stable_key` 是派生字段，随布局变化重算。

### 3. Session 恢复

cmux 重启后，运行恢复脚本：

```
遍历 cmux tree --json
    ↓
对每个 surface 计算稳定坐标
    ↓
查找对应的映射文件
    ↓
如果找到，执行:
cmux send --surface <ref> "cd <cwd> && claude --resume <session_id>"
```

### 4. 稳定坐标计算

```python
# 深度优先遍历布局树
for window in tree['windows']:
    for workspace in window['workspaces']:
        ws_title = workspace['title']  # 用户命名的，稳定
        for pane in workspace['panes']:
            pane_idx = pane['index']   # 布局位置，稳定
            for surface in pane['surfaces']:
                idx_in_pane = surface['index_in_pane']  # tab 序号，稳定
                stable_key = f"{ws_title}:{pane_idx}:{idx_in_pane}"
```

## 边界情况

### 1. Claude 主动退出后未关闭 surface

`crr` 运行时会向该 surface 发送 `claude --resume`，session 会被恢复。这是可接受的——用户若不需要直接 `/exit` 即可。

**原因**：Claude Code 没有"仅主动退出时触发"的 hook：
- `Stop` = 每次回复完成后触发（不是 session 结束）
- `SessionEnd` = 进程退出时触发，但 cmux force-quit 发出的 SIGHUP 也会触发它

两者都无法精确表示"用户主动退出"，因此不挂自动清理 hook，以确保 force-quit 后可恢复。

### 2. 布局改变（已自动处理）

当用户调整分屏布局时，`layout-change` hook 自动触发，用 surface UUID 重建所有 session 的稳定坐标和状态文件名，无需手动干预。

**hook 注册时机**：每次 Claude `SessionStart` 时注册（幂等，后注册的覆盖前者，handler 是全局脚本）。

### 3. Workspace 重命名

如果用户重命名了 workspace（"风险大盘" → "风控系统"），stable_key 会变化。

**结果**: 同上，安全退化。

### 4. 多个 Claude 实例在同一位置

如果同一个 pane 的同一个 tab 先后启动了多个 Claude session，后一个会覆盖前一个的映射。

**结果**: 只恢复最新的 session（符合预期）。

## 配置

### Claude Settings (`~/.claude/settings.json`)

Hook 配置在 `~/.claude/settings.json`，与 cmux wrapper 注入的 hooks **additively 合并**，无冲突：

```json
{
  "hooks": {
    "SessionStart": [
      {
        "matcher": "startup",
        "hooks": [{ "type": "command", "command": "bash ~/.config/cmux/bin/cmux-session-capture.sh" }]
      },
      {
        "matcher": "resume",
        "hooks": [{ "type": "command", "command": "bash ~/.config/cmux/bin/cmux-session-capture.sh" }]
      }
    ]
  }
}
```

> **说明**：cmux 本身通过 `--settings` 注入了 `SessionStart/Stop/SessionEnd/Notification` 等 hooks 用于 UI 状态显示。Claude Code 将两者 additively 合并，互不干扰。

### 环境变量

- `CMUX_SURFACE_ID`: cmux 自动注入到每个 pane 的环境变量
- 在 hook 脚本中通过 `$CMUX_SURFACE_ID` 访问

## 依赖

- `jq`: JSON 处理
- `python3`: 布局树遍历
- `cmux`: cmux CLI
- `fzf`: 交互式切换 (可选)

安装依赖：
```bash
brew install jq python3 fzf
```

## 故障排查

### Session 未被捕获

检查 `CMUX_SURFACE_ID` 是否设置：
```bash
echo $CMUX_SURFACE_ID
```

检查 hook 是否触发：
```bash
# 查看最近的映射文件
ls -lt ~/.config/cmux/state/ | head -5
```

### 恢复失败

查看映射文件内容：
```bash
cat ~/.config/cmux/state/claude_*.json | jq
```

检查 stable_key 是否正确：
```bash
cmux tree --json | jq '.windows[0].workspaces[0].panes[0].surfaces[0]'
```

### 手动清理

```bash
rm ~/.config/cmux/state/claude_*.json
```

## 高级用法

### 添加命令别名

在 `~/.zshrc` 或 `~/.bashrc` 中添加：

```bash
alias cmux-resume="bash ~/.config/cmux/bin/cmux-resume-session.sh"
alias cmux-restore="bash ~/.config/cmux/bin/cmux-restore-claude.sh"
```

之后可以直接使用：
```bash
cmux-resume --list
cmux-restore
```

### 自定义恢复逻辑

修改 `cmux-restore-claude.sh` 中的恢复命令：

```python
# 默认: cd 到原目录再 resume
cmd = f'cd {cwd} && claude --resume {session_id}'

# 自定义: 添加额外参数
cmd = f'cd {cwd} && claude --resume {session_id} --model claude-opus-4-6'
```

## 技术细节

### 为什么用 MD5 hash 做文件名？

stable_key 可能包含中文字符和特殊字符（如 "风险大盘:0:0"），直接做文件名在某些系统上可能有问题。MD5 hash 保证文件名始终是安全的 ASCII 字符。

### 为什么不用 CWD 做 key？

1. `cmux tree --json` 输出不包含 CWD 字段
2. 同一 CWD 可能有多个 Claude 实例
3. CWD 可能变化（用户 cd 到其他目录）

### 为什么用 surface UUID 作为锚点？

`surface UUID`（`CMUX_SURFACE_ID`）是 cmux 分配的持久标识符，跨 move/reorder/重排 操作保持不变。`stable_key` 和文件名都从当前布局动态派生，UUID 才是真正稳定的身份标识。

`cmux tree` 的短 ref（`surface:N`）是位置相关的，布局变化后会漂移，不能用于持久化。

## 对比其他方案

| 方案 | 优点 | 缺点 |
|------|------|------|
| **稳定坐标** (本方案) | 跨重启稳定，自动恢复 | 布局改变会失效 |
| Surface ID | 简单直接 | 重启后失效 |
| CWD | 语义清晰 | 同目录多实例冲突，tree 不提供 |
| 用户手动标记 | 完全可控 | 操作繁琐 |

## 未来改进

1. **模糊匹配 fallback**: 如果精确匹配失败，用 CWD 做模糊匹配并提示用户选择
2. ~~**布局变更检测**: 记录布局 hash，检测到变更时警告用户~~ ✅ 已实现（layout-change hook 自动修正）
3. **Session 过期清理**: 自动清理超过 N 天的映射文件
4. **多 workspace 支持**: 当前已支持，但可优化跨 workspace 恢复顺序

## 许可

MIT