# migrate-cc-sessions

A Claude Code skill for **migrating Claude Code / Claude Desktop data on Windows**:

- Sessions across accounts on the same machine (banned-account recovery)
- Full configuration backup / restore between machines (skills, memory, settings, agents, sessions, desktop config — all in one zip)

> Works with [Claude Code](https://claude.ai/code) (the official CLI). No manual UUID fiddling needed.

---

## Four flows in one skill

| Flow | When to use | What it does |
|------|-------------|--------------|
| **Session migration** | Same machine, switched Anthropic account (e.g. account banned) | Copies CC session files from old account folder to new account folder |
| **Full export — zip** | Want to back up or move to a new machine | Bundles `~/.claude/` + Desktop config + sessions into a single zip |
| **Full import — zip** | Just got a new machine, have an export zip | Restores everything from the zip with automatic backup of existing files |
| **Local restore — directory** | Have an old config folder on disk, want to apply it without zipping | Reads directly from a directory (produced by `-OutputDir`), skips compression round-trip |

---

## Prerequisites

| Requirement | Notes |
|-------------|-------|
| **Windows 10/11** | Storage paths are Windows-specific. macOS/Linux paths differ. |
| **Claude Desktop** installed and used at least once | So `%APPDATA%\Claude\` exists with the data we migrate |
| **Claude Code (`claude` CLI)** installed | For listing sessions and post-import sanity checks |
| **PowerShell 5.1+** | Ships with Windows 10/11 — no extra install |

---

## Install

### One-line install (recommended)

```powershell
git clone https://github.com/jaysu66/migrate-cc-sessions "$env:USERPROFILE\.claude\skills\migrate-cc-sessions"
```

Then restart Claude Code or open a new session. The skill auto-registers.

### Update an existing install

```powershell
cd "$env:USERPROFILE\.claude\skills\migrate-cc-sessions"
git pull
```

---

## Usage

In any Claude Code session, naturally describe what you want:

| Say this | Triggers |
|----------|----------|
| 我换了新 Claude 账号，把之前的会话恢复一下 | Flow A (sessions) |
| 帮我备份所有 Claude 配置，准备换电脑 | Flow B (export zip) |
| 我要把这个 zip 导入到新电脑的 Claude | Flow C (import zip) |
| 我有以前 Claude 配置文件夹，直接套用 | Flow D (local restore) |
| migrate claude code to new machine | Flow B → C |

The skill will ask which scenario you're in (if it can't tell from the request), then run the appropriate flow with interactive prompts.

---

## What gets migrated

### Always portable (in any flow)
- `~/.claude/CLAUDE.md` — your global instructions
- `~/.claude/settings.json` + `settings.local.json` — permissions, hooks, plugin toggles
- `~/.claude/skills/` — every skill you've written or installed (excluding `node_modules`)
- `~/.claude/memory/` — global auto-memory
- `~/.claude/agents/`, `teams/`, `commands/` — custom definitions
- `~/.claude/plugins/` — plugin install state (optional, large)
- `~/.claude/scheduled-tasks/` — your scheduled tasks
- `%APPDATA%\Claude\claude_desktop_config.json` — Desktop UI preferences, trusted folders
- `%APPDATA%\Claude\claude-code-sessions/` — CC conversation history

### Never copied (intentionally)
- `~/.claude/.credentials.json` — OAuth tokens (regenerated on login)
- `~/.claude/.claude.json` — account UUIDs and cached features (regenerated on login)
- `%APPDATA%\Claude\config.json` — encrypted token cache (machine + account bound)

### Excluded from directory exports
- `node_modules/`, `.git/`, `.venv/`, `__pycache__/`, `dist/`, `build/`, `.next/`, `.turbo/`, etc.

---

## Safety

- **Imports back up before replacing.** Old files go to `%TEMP%\cc-import-backup-<timestamp>\` — restorable if anything goes wrong
- **Sessions merge, not replace.** Existing sessions on the target are preserved; only new files are added
- **No UUIDs to memorize.** The skill scans available accounts and presents human-readable choices

---

## Known limitation: `claude --resume` after migration

In current Claude Code versions, `claude --resume <sessionId>` does **server-side** conversation lookup. Migrated session files exist locally but not on Anthropic's servers under the new account, so `claude --resume` returns "No conversation found" for them.

**Workaround**: open Claude Desktop with the new account; migrated sessions may appear in the sidebar (Desktop scans local files). Inside any specific session, you can still run `/desktop` manually to register a new server-side bridge.

The previous attempt to batch-trigger `/desktop` via `claude --resume <id> -p "/desktop"` is **disabled** as of v0.2 — it doesn't work and would silently fail. The `-BatchDesktop` mode now just lists migrated sessions for manual reference.

---

## Files

```
~/.claude/skills/migrate-cc-sessions/
├── SKILL.md                          # main skill flow (read by Claude on trigger)
├── scripts/
│   └── migrate.ps1                   # all 6 modes (Scan, Migrate, BatchDesktop, ScanConfig, ExportConfig, ImportConfig)
├── references/
│   ├── troubleshooting.md            # empty scan / single-account / sidebar issues
│   ├── desktop-batch-notes.md        # why claude --resume doesn't work
│   └── cross-machine-notes.md        # what's portable, what's not, why
└── README.md                         # this file
```

---

## License

MIT
