# migrate-cc-sessions

A Claude Code skill for **bulk-migrating Claude Desktop / Claude Code sessions** from a banned or old Anthropic account to a new one — on Windows.

> Works with [Claude Code](https://claude.ai/code) (the official CLI). No manual UUID fiddling needed.

---

## What it does

Claude Desktop stores CC session conversation history **locally** in:

```
%APPDATA%\Claude\claude-code-sessions\{containerId}\{accountId}\local_*.json
```

When your Anthropic account is banned or you switch accounts, those 100+ session files stay on disk — they just live under the wrong `accountId` folder. This skill:

1. Scans all accounts with their session counts, last-active timestamps, and recent titles (so you can recognize them without knowing any UUID)
2. Lets you pick which account to migrate **from** (via interactive picker)
3. Auto-detects the new account as the migration target
4. Bulk-copies all local session files to the new account folder (instant — no uploads, no server)
5. Optionally batch-runs `/desktop` to re-link sessions to the Claude Desktop sidebar

---

## Prerequisites

| Requirement | Notes |
|-------------|-------|
| **Windows** | Session storage path is Windows-specific. macOS/Linux paths differ — script needs adaptation. |
| **Claude Desktop** installed | Sessions are in `%APPDATA%\Claude\...` |
| **Claude Code** (`claude` CLI) installed | Needed for optional `/desktop` re-linking |
| **PowerShell 5.1+** | Ships with Windows 10/11 — no extra install needed |

---

## Install

### Option 1 — Clone into Claude's skills directory (recommended)

```powershell
git clone https://github.com/jaysu66/migrate-cc-sessions "$env:USERPROFILE\.claude\skills\migrate-cc-sessions"
```

Then restart Claude Code (or open a new session) — the skill will appear automatically.

### Option 2 — Manual copy

Copy the `migrate-cc-sessions/` folder into `~/.claude/skills/` so the structure looks like:

```
~/.claude/skills/
└── migrate-cc-sessions/
    ├── SKILL.md
    ├── scripts/
    │   └── migrate.ps1
    └── references/
        ├── troubleshooting.md
        └── desktop-batch-notes.md
```

---

## Usage

After installing, **log in to your new Anthropic account** on Claude Desktop and start at least one new CC session (just type "hi") — this creates the new account's directory.

Then in any Claude Code session, say:

> 我换了新号，帮我迁移 session

or in English:

> Migrate my Claude Code sessions to the new account

Claude will:
1. Run the scan and show you a human-readable account list
2. Ask you to pick the source account (most-recently-active is recommended by default)
3. Auto-detect the target (your new account)
4. Copy all sessions over
5. Ask if you want to batch-sync to Claude Desktop sidebar via `/desktop`

---

## Important notes

- **Does not delete** any old files — pure copy
- **Does not overwrite** files that already exist in the target (safe to re-run)
- **Server-side `remoteSessionId`** (`cse_*`) from the old account stays dead — the bridge to Claude Desktop sidebar needs to be rebuilt per-session via `/desktop`; that's what the optional batch step is for
- **Organization UUID / Credential helper** fields in Claude Desktop third-party settings are not related to this — leave them empty

---

## Troubleshooting

See [`references/troubleshooting.md`](references/troubleshooting.md) for:
- "Scan shows empty results"
- "Only one account found" (new account not initialized yet)
- "Sessions don't appear in Desktop sidebar after migration"

---

## License

MIT
