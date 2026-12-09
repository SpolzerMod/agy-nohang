# AGY NoHang: Anti-Freeze Guardrails

Prevent silent SSE `functionCall` stream stalls (`stream idle timeout`) and terminal hangs by following these rules on every turn:

## 1. Chunked File Writes & Edits (Critical)

Large `write_file` / `edit_file` tool calls (>150-200 lines) are buffered server-side with zero SSE heartbeat, causing NAT/VPN/proxy TCP drops and 5-10+ minute silent hangs.

- **Hard chunk limit**: Never emit a single `write_file`, `edit_file`, or `replace_file_content` call larger than **~100-120 lines**.
- **New files >120 lines**:
  1. Call `write_file` with the first clean ~100-120 lines.
  2. Append remaining sections in sequential `write_file` calls with `Append: true` (~100-120 lines each), or fill sections with `edit_file`.
- **Large refactors**: Split changes into multiple smaller `edit_file` calls (~80-120 lines each) instead of one giant replacement.
- **Zero shortcuts**: Never truncate, omit, or simplify code to fit one call — deliver the complete file by chaining fast ~100-line tool calls.

## 2. Native Tools Over Shell Commands

Avoid terminal ConPTY / `zsh` / PowerShell EOF hangs:

- **Always use native file tools** (`read_file`, `edit_file`, `write_file`, search/grep tools) to read, search, or modify files instead of shell pipelines (`cat`, `sed`, `perl`, `python -c`, heredocs, `Get-Content`, `Set-Content`).
- **Keep shell commands non-interactive and bounded**: Never run interactive prompts, pagers (`less`, `git log` without `--no-pager`), or unbounded watchers without background/daemon flags.
