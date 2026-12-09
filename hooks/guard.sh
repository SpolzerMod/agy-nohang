#!/bin/sh
# AGY NoHang — macOS & Linux lifecycle hook handler (PreInvocation / PostInvocation / Stop)

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
STATE_DIR="${PLUGIN_DATA:-$(dirname -- "$SCRIPT_DIR")/.state}"
mkdir -p "$STATE_DIR" 2>/dev/null || true

STATE_FILE="$STATE_DIR/state.json"
PID_FILE="$STATE_DIR/watchdog.pid"

RAW=$(cat 2>/dev/null || true)
if [ -z "$RAW" ]; then
    printf '{}\n'
    exit 0
fi

# Parse hook payload via python3 (fallback to simple sed/grep if python3 is unavailable)
if command -v python3 >/dev/null 2>&1; then
    PARSED=$(printf '%s' "$RAW" | python3 -c '
import json, sys, os
try:
    d = json.load(sys.stdin)
except Exception:
    sys.exit(0)
ev = d.get("hookEventName", "")
cid = d.get("conversationId", "")
tp = d.get("transcriptPath", "")
print(ev)
print(cid)
print(tp)
' 2>/dev/null || true)
    EVENT=$(printf '%s\n' "$PARSED" | sed -n '1p')
    CONV_ID=$(printf '%s\n' "$PARSED" | sed -n '2p')
    TRANSCRIPT=$(printf '%s\n' "$PARSED" | sed -n '3p')
else
    EVENT=$(printf '%s' "$RAW" | sed -n 's/.*"hookEventName"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')
    CONV_ID=$(printf '%s' "$RAW" | sed -n 's/.*"conversationId"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')
    TRANSCRIPT=$(printf '%s' "$RAW" | sed -n 's/.*"transcriptPath"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')
fi

NOW_EPOCH=$(date +%s 2>/dev/null || echo 0)

write_state() {
    if command -v python3 >/dev/null 2>&1; then
        python3 - "$STATE_FILE" "$1" "$NOW_EPOCH" "$CONV_ID" "$TRANSCRIPT" "${2:-0}" <<'PY' 2>/dev/null || true
import json, sys
path, active_s, ts_s, cid, tp, lc_s = sys.argv[1:7]
active = active_s == "1"
if active:
    obj = {
        "active": True,
        "startedAtEpoch": int(ts_s),
        "conversationId": cid,
        "transcriptPath": tp,
        "startLineCount": int(lc_s),
        "lastLineCount": int(lc_s),
        "notifiedSilent": False,
        "notifiedDeadlock": False,
        "doneSeenAtEpoch": 0,
    }
else:
    obj = {
        "active": False,
        "endedAtEpoch": int(ts_s),
        "conversationId": cid,
        "transcriptPath": tp,
    }
with open(path, "w", encoding="utf-8") as f:
    json.dump(obj, f)
PY
    fi
}

if [ "$EVENT" = "PreInvocation" ]; then
    LINE_COUNT=0
    if [ -n "$TRANSCRIPT" ] && [ -f "$TRANSCRIPT" ]; then
        LINE_COUNT=$(wc -l < "$TRANSCRIPT" 2>/dev/null | tr -d ' ' || echo 0)
    fi
    write_state 1 "$LINE_COUNT"

    RUNNING=0
    if [ -f "$PID_FILE" ]; then
        OLD_PID=$(head -n 1 "$PID_FILE" 2>/dev/null | tr -dc '0-9')
        if [ -n "$OLD_PID" ] && kill -0 "$OLD_PID" 2>/dev/null; then
            RUNNING=1
        fi
    fi

    if [ "$RUNNING" -eq 0 ]; then
        nohup sh "$SCRIPT_DIR/watchdog.sh" "$STATE_DIR" >/dev/null 2>&1 &
    fi
elif [ "$EVENT" = "PostInvocation" ] || [ "$EVENT" = "Stop" ]; then
    write_state 0 0
fi

printf '{}\n'
exit 0
