# Cross-Machine Migration Notes

## What's portable vs what's account-bound

| Path | Portable? | Why |
|------|-----------|-----|
| `~/.claude/CLAUDE.md` | ✅ | Pure user instructions, machine-agnostic |
| `~/.claude/settings.json` | ✅ | Permissions, hooks, plugin enablement |
| `~/.claude/settings.local.json` | ✅ | Project/local overrides |
| `~/.claude/skills/` | ✅ | Skills are local files; node_modules excluded automatically |
| `~/.claude/memory/` | ✅ | Global auto-memory |
| `~/.claude/projects/` | ✅ but heavy | Per-project memory + image-cache + subagent transcripts |
| `~/.claude/agents/` | ✅ | Custom agent definitions |
| `~/.claude/teams/` | ✅ | Custom team definitions |
| `~/.claude/commands/` | ✅ | Custom slash commands |
| `~/.claude/plugins/` | ✅ | Plugin install state (re-installable, but speeds up first launch) |
| `~/.claude/scheduled-tasks/` | ✅ | Scheduled task state |
| `%APPDATA%\Claude\claude_desktop_config.json` | ✅ | Desktop UI preferences, trusted folders |
| `%APPDATA%\Claude\claude-code-sessions/` | ⚠️ partial | Session files are portable, but indexed by `accountId` — see below |
| `~/.claude/.credentials.json` | ❌ | OAuth tokens, machine-bound, regenerated on login |
| `~/.claude/.claude.json` | ❌ | Account UUID + cached features, regenerated on login |
| `%APPDATA%\Claude\config.json` | ❌ | Encrypted OAuth token cache, machine + account bound |
| `%APPDATA%\Claude\bridge-state.json` | ❌ | Per-account `/desktop` bridge IDs (server-side, account-bound) |

## Why we never ship `.credentials.json` or `.claude.json`

These files contain OAuth tokens and account identifiers tied to:
- The user's Anthropic account
- The device's encryption key (in some cases)

Copying them to another machine causes:
1. Login state confusion — Claude won't know it's a fresh device
2. Token revocation if Anthropic detects the same token from two devices
3. Possible account suspension on token mismatch

The correct flow is **always**: log in on the new machine, then import the rest.

## Sessions across machines — the special case

When you import `claude-code-sessions` on the new machine, the zip contains the source machine's directory structure:

```
appdata/claude-code-sessions/
└── {sourceContainerId}/
    └── {sourceAccountId}/
        ├── local_xxx.json
        └── ...
```

After import, the new machine's session base looks like:

```
%APPDATA%\Claude\claude-code-sessions\
├── {sourceContainerId}/         ← imported
│   └── {sourceAccountId}/
└── {newContainerId}/            ← created when user starts CC under their account
    └── {newAccountId}/
```

**To use the imported sessions under the new account on the new machine**, run Flow A (session migration) after the import — it'll copy files from the imported `{sourceAccountId}/` folder into the active `{newAccountId}/` folder.

## Backup safety

`-ImportConfig` ALWAYS backs up existing files before replacement, into:

```
%TEMP%\cc-import-backup-<yyyyMMdd-HHmmss>\
```

If something looks wrong after import:
1. Close Claude Code and Claude Desktop
2. Manually copy files from the backup folder back to their original locations
3. Reopen the apps

After confirming the import worked, delete the backup folder to free up space.

## Excluded directories

The export script excludes the following directories from any folder it copies (because they're install artifacts that the target machine will regenerate):

- `node_modules/`
- `.git/`
- `.venv/`
- `__pycache__/`
- `.pytest_cache/`
- `dist/`, `build/`, `target/`
- `.next/`, `.turbo/`

This typically reduces a `skills/` directory from hundreds of MB to under 10 MB.
