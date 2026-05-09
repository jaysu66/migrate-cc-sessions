---
name: migrate-cc-sessions
description: This skill should be used whenever the user wants to migrate Claude Code / Claude Desktop data — sessions, skills, settings, memory, agents, plugins, desktop config — between accounts or between machines on Windows. Triggers include "我的 Claude 账号被封了，怎么迁移", "新号怎么恢复以前的会话", "把 cc-switch 会话迁到新号", "migrate claude sessions to new account", "restore claude code after ban", "把所有配置迁到新电脑", "备份 Claude 配置", "claude code config backup", "transfer claude code to another computer", "export claude config", "import claude config". Use this even when the user phrases it loosely like "我换了新号要恢复会话" or "新电脑怎么把这些都同步过去" — that's exactly what this skill solves. The skill handles three distinct flows: same-machine account switch (sessions only), cross-machine full backup (export zip), cross-machine restore (import zip).
---

# Migrate Claude Code & Desktop Configuration

Two-axis migration:

| Axis | What changes | What this skill does |
|------|--------------|---------------------|
| **Account on same machine** | Only `claude-code-sessions/{accountId}/` is account-bound; everything else (CLAUDE.md / settings / skills / memory) is shared automatically | Use **Session Migration** flow |
| **New machine (any account)** | Everything in `~/.claude/` and `%APPDATA%\Claude\` lives on the old machine | Use **Full Export / Import** flow |

## Decide the flow first

Ask the user (`AskUserQuestion`) which scenario they're in:

1. **同一台电脑换 Anthropic 账号** → only sessions need migrating, jump to "Session Migration"
2. **要在新电脑/新系统重建配置** → run "Full Export" on old machine, then "Full Import" on new machine
3. **就是想备份一下** → run "Full Export"
4. **新电脑准备好了，要导入备份 zip** → run "Full Import"

If the user already named the scenario (e.g. "账号被封了" → flow 1; "换电脑" → flow 2), skip the question.

---

## Flow A — Session Migration (same machine, account switch)

This is the original use case. Pre-condition: user has logged into the new account on Claude Desktop and started at least one new CC session (so the new accountId folder exists).

### A1. Scan accounts

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\.claude\skills\migrate-cc-sessions\scripts\migrate.ps1" -Scan
```

Returns JSON with `accounts[]`, each having `accountId`, `containerId`, `sessionCount`, `lastActivity`, `recentTitles`, `topCwds`. Sorted by `lastActivity` descending.

### A2. Pick source account

Use `AskUserQuestion`. Each option shows:
- label: `账号 #N（XXX 个会话）`, with the most recently active marked `(Recommended)`
- description: last-active date + 3 recent titles + top project paths

Skip the question if only one account exists.

### A3. Determine target account

- If scan returned ≥2 accounts: target = next-most-recently-active (after the chosen source). Auto-select.
- If only 1 account exists: tell the user
  > 请用新账号登录 Claude 桌面版，启动一个新 CC 会话（随便发一句 "hi"），然后回来重新触发 `/migrate-cc-sessions`。
- **Never ask the user to type a UUID.**

### A4. Run the migration

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\.claude\skills\migrate-cc-sessions\scripts\migrate.ps1" -Migrate -SourceAccountId <src> -TargetAccountId <tgt>
```

If returns `error: "TARGET_NOT_INITIALIZED"`, surface the same instruction as A3 (start a session under the new account first).

### A5. About `/desktop` re-linking

After files are copied, surface this caveat:

> The migrated session files are now physically present in the new account folder. Whether they appear in Claude Desktop's sidebar depends on Desktop scanning local files. **Don't use `claude --resume` to batch-trigger `/desktop`** — `--resume` only finds server-side conversations, not migrated local files.

If the user wants the listing of migrated sessions for manual reference, call:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\.claude\skills\migrate-cc-sessions\scripts\migrate.ps1" -BatchDesktop -TargetAccountId <tgt>
```

This prints a numbered table; users can manually open Claude Desktop and run `/desktop` inside any specific session if needed.

---

## Flow B — Full Export (old machine)

Build a single zip containing everything the user wants to carry to a new machine.

### B1. Inventory what's available

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\.claude\skills\migrate-cc-sessions\scripts\migrate.ps1" -ScanConfig
```

Returns `items[]` with `key`, `label`, `path`, `exists`, `sizeHuman`, and item-specific `extra` info (file count, account count, session count for sessions).

### B2. Let the user pick what to include

Use `AskUserQuestion` with `multiSelect: true`. Build options from the scan, **only showing items where `exists: true`**. For each option:
- label: the `label` from the scan + size, e.g. `Skills directory (439.1 MB, 6914 files)`
- description: the `path`

Default-on (recommended) checkmarks:
- `claude_md`, `settings`, `settings_local` (always)
- `memory`, `agents`, `teams`, `commands`, `scheduled_tasks` (small, useful)
- `desktop_config` (UI prefs, trusted folders)
- `sessions` (CC conversation history)
- `skills` — recommend ON, but warn if size > 200 MB

Default-off (opt-in):
- `plugins` — re-installable from marketplace, usually not worth shipping
- `projects` — can be very heavy (image cache, subagent transcripts); ask if size > 100 MB

### B3. Pick output path

Default: `$env:USERPROFILE\Desktop\claude-config-<yyyyMMdd-HHmm>.zip`. Confirm with user.

### B4. Run export

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\.claude\skills\migrate-cc-sessions\scripts\migrate.ps1" -ExportConfig -OutputZip "<path>" -Items "<csv-of-keys>"
```

Returns `outputZip`, `zipSize`, `zipSizeHuman`, `exported[]`, `skipped[]`. Show user the zip path and size, tell them to copy it to the new machine.

The script automatically excludes `node_modules`, `.git`, `.venv`, `__pycache__`, `dist`, `build`, `target`, `.next`, `.turbo` from any directories — these are install artifacts that bloat the zip and can be regenerated on the target.

---

## Flow C — Full Import (new machine)

Pre-condition: user has the export zip from Flow B accessible on the new machine, and Claude Code + Claude Desktop are installed.

### C1. Locate the zip

Ask the user for the zip path. Verify it exists.

### C2. Run import

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\.claude\skills\migrate-cc-sessions\scripts\migrate.ps1" -ImportConfig -InputZip "<path>"
```

The script:
- Reads `manifest.json` from the zip
- For every existing target file/dir, **first backs it up** to `%TEMP%\cc-import-backup-<timestamp>\` (so a bad import doesn't wipe state)
- Replaces file items with the zipped version
- For `sessions`, **merges** (skip-if-exists) instead of replacing — preserves any local sessions

Returns `imported[]`, `skipped[]`, `backupDir`. Show the user the backup directory path so they can restore if needed.

### C3. After import

Tell the user:

1. Restart Claude Code (`claude` CLI) — picks up new skills, settings, CLAUDE.md, plugins
2. Restart Claude Desktop — picks up new desktop preferences
3. If they imported `sessions`, the conversation files are now under the previous account's folders. To use them under their new account on this machine, they may also need to run **Flow A (Session Migration)** to copy them to the active account's folder

---

## Things never to do

- **Don't** make users type or paste UUIDs — always detect via scan
- **Don't** overwrite without backing up — `-ImportConfig` always backs up first; preserve this behavior
- **Don't** copy `~/.claude/.credentials.json` or `~/.claude/.claude.json` — these are account-bound and must be regenerated by login on each machine. They're intentionally NOT in the registry
- **Don't** try to use `claude --resume {sessionId} -p "/desktop"` for batch desktop re-linking — it does not work in current Claude Code (`--resume` only finds server-side conversations, not local files)
- **Don't** push the import without showing the user the backup path — knowing where the rollback is enables trust

## Reference files

- `references/troubleshooting.md` — empty scan, only-one-account, sessions-not-in-sidebar
- `references/desktop-batch-notes.md` — why `claude --resume` doesn't work for migrated sessions
- `references/cross-machine-notes.md` — full export/import details, what's portable and why
