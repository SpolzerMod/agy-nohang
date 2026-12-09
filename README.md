# agy-nohang

[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](./LICENSE)
![Platforms](https://img.shields.io/badge/platforms-Windows%20%7C%20macOS%20%7C%20Linux-lightgrey)

A lightweight plugin for Google Antigravity that helps prevent and catch the endless `Working...` / `Thinking...` hang.

Uses official Antigravity rules (`rules/AGENTS.md`) and lifecycle hooks (`hooks.json`) only. No binary patches, survives app updates, works across Antigravity App, IDE, and CLI.

---

## Why Antigravity hangs

Going through local `transcript.jsonl` logs across ~50 hangs showed four main causes:

| Cause | What happens | How `agy-nohang` handles it |
| :--- | :--- | :--- |
| **Large file edits (SSE stall)** | Text and thinking stream incrementally, but big `write_file` / `edit_file` calls (200+ lines) buffer server-side with 0 bytes / no keepalive for 30-120s. NAT/VPN/proxies drop the silent connection, and `language_server` waits its 5-10 min idle timeout before retrying silently (sometimes 8+ times). | `rules/AGENTS.md` keeps writes/edits around **100-120 lines** (chaining `Append: true` or small edits). |
| **Silent `503` / backend retries** | `503 No capacity`, `RESOURCE_EXHAUSTED`, or slow thinking queues sit for minutes with no UI hint. Hitting Stop + resending usually finishes in seconds. | Watchdog alerts immediately on real stream/`503` errors or **>90s** of silence. |
| **Stuck UI after `DONE`** | Model already wrote `PLANNER_RESPONSE` (`status: DONE`, no `tool_calls`) to `transcript.jsonl`, but `Working...` stays stuck until Stop or window reload. | Watchdog alerts after **15s** if the response is already `DONE` while UI hasn't cleared. |
| **Shell / ConPTY hangs** | File-editing shell one-liners and interactive commands tend to hang PowerShell (ConPTY) and `zsh`. | `rules/AGENTS.md` enforces native file tools (`read_file`/`edit_file`/`write_file`) and non-interactive commands. |

---

## Install

### Windows (Antigravity App / IDE)

**PowerShell (no `git` needed):**

```powershell
irm https://raw.githubusercontent.com/SpolzerMod/agy-nohang/main/install.ps1 | iex
```

**Or using `git` in Command Prompt (CMD):**

```cmd
git clone https://github.com/SpolzerMod/agy-nohang.git "%USERPROFILE%\.gemini\config\plugins\agy-nohang"
```

*(In PowerShell with `git`, use `"$HOME\.gemini\config\plugins\agy-nohang"` instead of `%USERPROFILE%`.)*

### macOS / Linux (Antigravity App / IDE)

**Using `git`:**

```sh
git clone https://github.com/SpolzerMod/agy-nohang.git ~/.gemini/config/plugins/agy-nohang
```

**Or without `git`:**

```sh
curl -fsSL https://raw.githubusercontent.com/SpolzerMod/agy-nohang/main/install.sh | sh
```

### Antigravity CLI (`agy`)

If you use the standalone `agy` CLI:

```sh
agy plugin install https://github.com/SpolzerMod/agy-nohang
```

<details>
<summary>Install for a single project only (workspace-scoped)</summary>

Run inside your project's root folder:

```sh
git clone https://github.com/SpolzerMod/agy-nohang.git .agents/plugins/agy-nohang
```

</details>

Antigravity discovers plugins in `~/.gemini/config/plugins/` automatically (check **Customizations > Installed**). Start a new turn or reload the window to activate.

> **Requirements:** Windows uses built-in PowerShell with native WinRT Toast notifications (zero extra dependencies). macOS (`osascript`) and Linux (`notify-send`) need `python3` for the background watchdog; the rules work everywhere regardless.

---

## Configuration (optional)

Adjust watchdog timeouts with environment variables before starting Antigravity:

| Variable | Default | Meaning |
| :--- | :---: | :--- |
| `AGY_NOHANG_SILENT_SEC` | `90` | Seconds of silence during an active turn before notifying |
| `AGY_NOHANG_DEADLOCK_SEC` | `15` | Seconds after a final `DONE` response before alerting stuck UI |
| `AGY_NOHANG_IDLE_EXIT_SEC` | `300` | Seconds of inactivity before the background watchdog exits |

**Watchdog logs:**
- Windows: `%USERPROFILE%\.gemini\antigravity\plugin_data\agy-nohang\watchdog.log`
- macOS / Linux: `~/.gemini/antigravity/plugin_data/agy-nohang/watchdog.log`

---

## Uninstall

- **Antigravity App:** open **Customizations > Installed**, select **AGY NoHang**, click **Uninstall** (or disable it)
- **Antigravity CLI:** `agy plugin uninstall agy-nohang`
- **Manual:** delete `%USERPROFILE%\.gemini\config\plugins\agy-nohang` (Windows) or `~/.gemini/config/plugins/agy-nohang` (macOS/Linux)

---

## Notes

- All hooks fail open (return `{}` with exit code `0`), so the plugin won't block Antigravity if anything fails.
- Error detection only inspects actual error fields in `transcript.jsonl`, so mentioning `503` or `stream idle timeout` in normal chat won't cause false alerts.

## License

[MIT](./LICENSE)
