#!/bin/sh
# AGY NoHang — macOS & Linux background watchdog
# Detects stream/network/503 retries, >90s silence, and UI bridge deadlocks.

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
STATE_DIR="${1:-$(dirname -- "$SCRIPT_DIR")/.state}"
SILENT_SEC="${AGY_NOHANG_SILENT_SEC:-90}"
DEADLOCK_SEC="${AGY_NOHANG_DEADLOCK_SEC:-15}"
IDLE_EXIT_SEC="${AGY_NOHANG_IDLE_EXIT_SEC:-300}"

mkdir -p "$STATE_DIR" 2>/dev/null || true
PID_FILE="$STATE_DIR/watchdog.pid"
STATE_FILE="$STATE_DIR/state.json"
LOG_FILE="$STATE_DIR/watchdog.log"

echo "$$" > "$PID_FILE"

log_msg() {
    ts=$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null || echo "-")
    printf '[%s] %s\n' "$ts" "$1" >> "$LOG_FILE" 2>/dev/null || true
}

notify_user() {
    title="$1"
    body="$2"
    os_name=$(uname -s 2>/dev/null || echo "")

    if [ "$os_name" = "Darwin" ]; then
        if command -v osascript >/dev/null 2>&1; then
            osascript - "$title" "$body" <<'OSA' >/dev/null 2>&1 || true
on run argv
    display notification (item 2 of argv) with title (item 1 of argv) sound name "Basso"
end run
OSA
            log_msg "MACOS_NOTIFY: $title | $body"
            return
        fi
    elif command -v notify-send >/dev/null 2>&1; then
        notify-send -u critical -a "AGY NoHang" "$title" "$body" >/dev/null 2>&1 || true
        if command -v paplay >/dev/null 2>&1 && [ -f /usr/share/sounds/freedesktop/stereo/dialog-warning.oga ]; then
            paplay /usr/share/sounds/freedesktop/stereo/dialog-warning.oga >/dev/null 2>&1 &
        fi
        log_msg "LINUX_NOTIFY: $title | $body"
        return
    fi

    log_msg "ALERT (no GUI notifier): $title | $body"
}

if ! command -v python3 >/dev/null 2>&1; then
    log_msg "python3 not found; Unix watchdog requires python3 for transcript inspection."
    exit 0
fi

log_msg "Watchdog started (PID=$$, silent=${SILENT_SEC}s, deadlock=${DEADLOCK_SEC}s)"
LAST_ACTIVE=$(date +%s)

while true; do
    sleep 5

    CUR_PID=$(head -n 1 "$PID_FILE" 2>/dev/null | tr -dc '0-9')
    if [ -n "$CUR_PID" ] && [ "$CUR_PID" != "$$" ]; then
        log_msg "Replaced by PID=$CUR_PID, exiting."
        break
    fi

    NOW=$(date +%s)
    if [ ! -f "$STATE_FILE" ]; then
        if [ $((NOW - LAST_ACTIVE)) -gt "$IDLE_EXIT_SEC" ]; then break; fi
        continue
    fi

    ACTION=$(python3 - "$STATE_FILE" "$SILENT_SEC" "$DEADLOCK_SEC" <<'PY' 2>/dev/null || echo "IDLE"
import json, os, re, sys, time

state_file, silent_sec, deadlock_sec = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
ERR_RE = re.compile(
    r'stream idle timeout|unexpected EOF|wsarecv|wsasend|bad record MAC|'
    r'TLS handshake timeout|API error \(attempt|\b503\b|No capacity|'
    r'RESOURCE_EXHAUSTED|overloaded|UNAVAILABLE|connection reset|broken pipe',
    re.IGNORECASE,
)

def clean_err(msg):
    msg = re.sub(r'request failed:\s*Post\s+"[^"]+":\s*', '', msg or '')
    msg = re.sub(r'\s+', ' ', msg).strip()
    return (msg[:140] + '...') if len(msg) > 140 else (msg or 'Stream connection error')

def save_if_same(st):
    try:
        with open(state_file, 'r', encoding='utf-8') as f:
            fresh = json.load(f)
        if fresh.get('active') and fresh.get('startedAtEpoch') == st.get('startedAtEpoch'):
            with open(state_file, 'w', encoding='utf-8') as f:
                json.dump(st, f)
    except Exception:
        pass

try:
    with open(state_file, 'r', encoding='utf-8') as f:
        st = json.load(f)
except Exception:
    print("IDLE")
    sys.exit(0)

if not st.get('active'):
    print("IDLE")
    sys.exit(0)

now = int(time.time())
tp = st.get('transcriptPath') or ''
last_count = int(st.get('lastLineCount') or 0)

if tp and os.path.isfile(tp):
    try:
        with open(tp, 'r', encoding='utf-8', errors='replace') as f:
            lines = f.read().splitlines()
    except Exception:
        lines = []
    total = len(lines)
    if total > last_count:
        found_err = None
        last_obj = None
        for raw in lines[last_count:]:
            if not raw.strip():
                continue
            try:
                obj = json.loads(raw)
                last_obj = obj
                err_text = obj.get('error') or ''
                if not err_text and (obj.get('status') == 'ERROR' or 'ERROR' in str(obj.get('type') or '')):
                    err_text = str(obj.get('content') or '')
                if err_text and ERR_RE.search(str(err_text)):
                    found_err = str(err_text)
            except Exception:
                pass
        st['lastLineCount'] = total
        if found_err:
            st['notifiedSilent'] = True
            st['doneSeenAtEpoch'] = 0
            save_if_same(st)
            print("NOTIFY\tAGY NoHang: Stream Error / Retry\t" + clean_err(found_err) + " — Click Stop and retry.")
            sys.exit(0)
        elif (last_obj and last_obj.get('type') == 'PLANNER_RESPONSE'
              and last_obj.get('status') == 'DONE' and not last_obj.get('tool_calls')):
            if not st.get('doneSeenAtEpoch'):
                st['doneSeenAtEpoch'] = now
        else:
            st['doneSeenAtEpoch'] = 0
            st['notifiedDeadlock'] = False
            st['notifiedSilent'] = False
        save_if_same(st)
        print("ACTIVE")
        sys.exit(0)

done_at = int(st.get('doneSeenAtEpoch') or 0)
if done_at and not st.get('notifiedDeadlock'):
    stuck = now - done_at
    if stuck >= deadlock_sec:
        st['notifiedDeadlock'] = True
        save_if_same(st)
        print(f"NOTIFY\tAGY NoHang: UI Stuck on Working\tResponse is already DONE ({stuck}s ago). Click Stop or Reload Window.")
        sys.exit(0)

if not st.get('notifiedSilent') and not done_at:
    ref = int(st.get('startedAtEpoch') or now)
    if tp and os.path.isfile(tp):
        ref = max(ref, int(os.path.getmtime(tp)))
    silent = now - ref
    if silent >= silent_sec:
        st['notifiedSilent'] = True
        save_if_same(st)
        print(f"NOTIFY\tAGY NoHang: Silent for {silent}s\tStream or retry may be stalled (503 / idle timeout). Check window or click Stop.")
        sys.exit(0)

print("ACTIVE")
PY
)

    case "$ACTION" in
        IDLE)
            if [ $((NOW - LAST_ACTIVE)) -gt "$IDLE_EXIT_SEC" ]; then
                log_msg "Idle for ${IDLE_EXIT_SEC}s, exiting cleanly."
                break
            fi
            ;;
        NOTIFY*)
            LAST_ACTIVE="$NOW"
            TITLE=$(printf '%s' "$ACTION" | awk -F '\t' '{print $2}')
            BODY=$(printf '%s' "$ACTION" | awk -F '\t' '{print $3}')
            notify_user "$TITLE" "$BODY"
            ;;
        *)
            LAST_ACTIVE="$NOW"
            ;;
    esac
done
