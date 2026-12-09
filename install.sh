#!/bin/sh
# Installs (or uninstalls) the agy-nohang plugin for Google Antigravity on macOS & Linux.
# Usage:
#   curl -fsSL https://raw.githubusercontent.com/SpolzerMod/agy-nohang/main/install.sh | sh
#   ./install.sh
#   ./install.sh --uninstall

set -eu

PLUGIN_NAME="agy-nohang"
REPO="${AGY_NOHANG_REPO:-SpolzerMod/agy-nohang}"
BRANCH="${AGY_NOHANG_BRANCH:-main}"
PLUGINS_ROOT="$HOME/.gemini/config/plugins"
TARGET_DIR="$PLUGINS_ROOT/$PLUGIN_NAME"

if [ "${1:-}" = "--uninstall" ] || [ "${1:-}" = "-u" ]; then
    if [ -d "$TARGET_DIR" ]; then
        rm -rf "$TARGET_DIR"
        printf '[OK] Uninstalled %s from %s\n' "$PLUGIN_NAME" "$TARGET_DIR"
    else
        printf '[INFO] %s is not installed at %s\n' "$PLUGIN_NAME" "$TARGET_DIR"
    fi
    exit 0
fi

TEMP_DIR=""
cleanup() {
    if [ -n "$TEMP_DIR" ] && [ -d "$TEMP_DIR" ]; then
        rm -rf "$TEMP_DIR"
    fi
}
trap cleanup EXIT INT TERM

SCRIPT_DIR=""
if [ -n "${0:-}" ] && [ -f "$0" ]; then
    SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
fi

if [ -n "$SCRIPT_DIR" ] && [ -f "$SCRIPT_DIR/plugin.json" ]; then
    SOURCE_DIR="$SCRIPT_DIR"
    printf '[INFO] Installing %s from local repository: %s\n' "$PLUGIN_NAME" "$SOURCE_DIR"
else
    TEMP_DIR=$(mktemp -d 2>/dev/null || mktemp -d -t agy-nohang)
    TAR_URL="https://github.com/$REPO/archive/refs/heads/$BRANCH.tar.gz"
    printf '[INFO] Downloading %s ...\n' "$TAR_URL"

    if command -v curl >/dev/null 2>&1; then
        curl -fsSL "$TAR_URL" | tar -xz -C "$TEMP_DIR"
    elif command -v wget >/dev/null 2>&1; then
        wget -qO- "$TAR_URL" | tar -xz -C "$TEMP_DIR"
    else
        printf '[ERROR] curl or wget is required to download %s\n' "$PLUGIN_NAME" >&2
        exit 1
    fi

    PLUGIN_JSON=$(find "$TEMP_DIR" -maxdepth 2 -name plugin.json -print | head -n 1)
    SOURCE_DIR=""
    if [ -n "$PLUGIN_JSON" ]; then
        SOURCE_DIR=$(dirname -- "$PLUGIN_JSON")
    fi
    if [ -z "$SOURCE_DIR" ] || [ ! -f "$SOURCE_DIR/plugin.json" ]; then
        printf '[ERROR] Downloaded archive does not contain plugin.json\n' >&2
        exit 1
    fi
fi

mkdir -p "$PLUGINS_ROOT"
rm -rf "$TARGET_DIR"
mkdir -p "$TARGET_DIR"

for item in plugin.json hooks.json README.md LICENSE rules hooks; do
    if [ -e "$SOURCE_DIR/$item" ]; then
        cp -R "$SOURCE_DIR/$item" "$TARGET_DIR/$item"
    fi
done

chmod +x "$TARGET_DIR/hooks/guard.sh" "$TARGET_DIR/hooks/watchdog.sh" 2>/dev/null || true

# Optimize hooks.json for native POSIX execution on macOS/Linux
cat > "$TARGET_DIR/hooks.json" <<'EOF'
{
  "agy-nohang-watchdog": {
    "enabled": true,
    "PreInvocation": [
      {
        "type": "command",
        "command": "sh ./hooks/guard.sh",
        "timeout": 10
      }
    ],
    "PostInvocation": [
      {
        "type": "command",
        "command": "sh ./hooks/guard.sh",
        "timeout": 10
      }
    ],
    "Stop": [
      {
        "type": "command",
        "command": "sh ./hooks/guard.sh",
        "timeout": 10
      }
    ]
  }
}
EOF

printf '\n[OK] Installed %s -> %s\n' "$PLUGIN_NAME" "$TARGET_DIR"
printf 'Antigravity discovers plugins automatically (no binary patches needed).\n'
printf 'Start a new turn or reload Antigravity to activate the rules and watchdog.\n'
