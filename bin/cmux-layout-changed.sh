#!/bin/bash
# cmux-layout-changed.sh - layout-change hook handler
# 用 surface UUID（稳定）重建 stable_key，更新状态文件名

STATE_DIR="$HOME/.config/cmux/state"

[[ -d "$STATE_DIR" ]] || exit 0

cmux --id-format uuids tree --json 2>/dev/null | python3 -c "
import json, sys, os, hashlib

tree = json.load(sys.stdin)
state_dir = os.path.expanduser('~/.config/cmux/state')

# Build map: surface_uuid -> new stable_key
uuid_map = {}
for win in tree.get('windows', []):
    for ws in win.get('workspaces', []):
        ws_title = ws.get('title', 'unnamed')
        for pane in ws.get('panes', []):
            pane_idx = pane.get('index', 0)
            for surf in pane.get('surfaces', []):
                uuid = surf.get('id', '')
                if uuid:
                    uuid_map[uuid] = f\"{ws_title}:{pane_idx}:{surf.get('index_in_pane', 0)}\"

updated = 0
for fname in os.listdir(state_dir):
    if not fname.startswith('claude_') or not fname.endswith('.json'):
        continue
    fpath = os.path.join(state_dir, fname)
    try:
        with open(fpath) as f:
            state = json.load(f)
    except Exception:
        continue

    uuid = state.get('surface_ref', '')
    if uuid not in uuid_map:
        continue  # surface 已关闭，跳过

    new_key = uuid_map[uuid]
    if new_key == state.get('stable_key', ''):
        continue  # 未变化

    state['stable_key'] = new_key
    new_fname = 'claude_' + hashlib.md5(new_key.encode()).hexdigest()[:16] + '.json'
    new_fpath = os.path.join(state_dir, new_fname)

    with open(new_fpath, 'w') as f:
        json.dump(state, f, indent=2, ensure_ascii=False)

    if new_fpath != fpath:
        os.remove(fpath)

    updated += 1

if updated:
    print(f'layout-change: updated {updated} session(s)', file=sys.stderr)
"
