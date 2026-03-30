#!/bin/bash
# cmux-resume-session.sh - Resume Claude session in current cmux pane
# 使用稳定坐标查找 session

set -euo pipefail

STATE_DIR="$HOME/.config/cmux/state"

usage() {
    cat <<EOF
Usage: cmux-resume-session [OPTIONS]

Resume Claude session in current cmux pane.

Options:
    -l, --list      List all active sessions
    -s, --switch    Switch to session interactively (requires fzf)
    -h, --help      Show this help

Without options: Resume session for current pane if one exists.

Examples:
    cmux-resume-session              # Resume current pane's session
    cmux-resume-session --list       # Show all sessions
    cmux-resume-session --switch     # Interactively select and switch
EOF
}

list_sessions() {
    echo "Active Claude Sessions:"
    echo "======================="
    echo ""

    for file in "$STATE_DIR"/claude_*.json; do
        [[ -f "$file" ]] || continue

        SESSION_ID=$(jq -r '.session_id' "$file")
        STABLE_KEY=$(jq -r '.stable_key' "$file")
        CWD=$(jq -r '.cwd' "$file")
        MODEL=$(jq -r '.model' "$file")
        TS=$(jq -r '.ts' "$file")
        AGE=$(( $(date +%s) - TS ))

        echo "Session: ${SESSION_ID:0:8}..."
        echo "  Location: $STABLE_KEY"
        echo "  CWD: $CWD"
        echo "  Model: $MODEL"
        echo "  Age: ${AGE}s ago"
        echo ""
    done
}

switch_session() {
    if ! command -v fzf &>/dev/null; then
        echo "Error: fzf is required for interactive switching"
        echo "Install: brew install fzf"
        exit 1
    fi

    # Build session list for fzf
    SESSION_LIST=""
    for file in "$STATE_DIR"/claude_*.json; do
        [[ -f "$file" ]] || continue

        SESSION_ID=$(jq -r '.session_id' "$file")
        STABLE_KEY=$(jq -r '.stable_key' "$file")
        CWD=$(jq -r '.cwd' "$file")
        MODEL=$(jq -r '.model' "$file")

        SESSION_LIST="${SESSION_LIST}${SESSION_ID}|${STABLE_KEY}|${CWD}|${MODEL}"$'\n'
    done

    if [[ -z "$SESSION_LIST" ]]; then
        echo "No active sessions found"
        exit 1
    fi

    # Let user select
    SELECTION=$(echo "$SESSION_LIST" | fzf --delimiter='|' --with-nth=2.. \
        --preview='echo "Session: {1}"$'\n'"Location: {2}"$'\n'"CWD: {3}"$'\n'"Model: {4}"' \
        --header="Select session to resume")

    if [[ -n "$SELECTION" ]]; then
        SESSION_ID=$(echo "$SELECTION" | cut -d'|' -f1)
        claude --resume "$SESSION_ID"
    fi
}

resume_current_pane() {
    if [[ -z "${CMUX_SURFACE_ID:-}" ]]; then
        echo "Error: Not in a cmux pane (CMUX_SURFACE_ID not set)"
        exit 1
    fi

    # 计算当前 pane 的稳定坐标
    # 使用 "here": true 标记定位当前 surface
    STABLE_KEY=$(cmux tree --json 2>/dev/null | python3 -c "
import json, sys

tree = json.load(sys.stdin)
for win in tree.get('windows', []):
    for ws in win.get('workspaces', []):
        ws_title = ws.get('title', 'unnamed')
        for pane in ws.get('panes', []):
            pane_idx = pane.get('index', 0)
            for surf in pane.get('surfaces', []):
                if surf.get('here', False):
                    idx_in_pane = surf.get('index_in_pane', 0)
                    print(f'{ws_title}:{pane_idx}:{idx_in_pane}')
                    sys.exit(0)
print('')
")

    if [[ -z "$STABLE_KEY" ]]; then
        echo "Error: Could not determine stable location for current pane"
        exit 1
    fi

    FILE_KEY=$(echo -n "$STABLE_KEY" | md5 | cut -c1-16)
    MAPPING_FILE="$STATE_DIR/claude_${FILE_KEY}.json"

    if [[ ! -f "$MAPPING_FILE" ]]; then
        echo "No session found for current pane"
        echo "Location: $STABLE_KEY"
        exit 1
    fi

    SESSION_ID=$(jq -r '.session_id' "$MAPPING_FILE")
    CWD=$(jq -r '.cwd' "$MAPPING_FILE")

    echo "Resuming session: ${SESSION_ID:0:8}..."
    echo "Location: $STABLE_KEY"
    echo "CWD: $CWD"
    cd "$CWD"
    claude --resume "$SESSION_ID"
}

# Parse arguments
case "${1:-}" in
    -l|--list)
        list_sessions
        ;;
    -s|--switch)
        switch_session
        ;;
    -h|--help)
        usage
        ;;
    "")
        resume_current_pane
        ;;
    *)
        echo "Unknown option: $1"
        usage
        exit 1
        ;;
esac