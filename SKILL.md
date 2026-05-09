---
name: migrate-cc-sessions
description: This skill should be used when the user wants to migrate Claude Code sessions from a banned, lost, or old Anthropic account to a new account on Windows. Triggers include "我的 Claude 账号被封了，怎么迁移会话", "新号怎么恢复以前的 session", "把旧账号的 cc-switch 会话迁到新号", "claude code 桌面 session 列表迁移", "batch /desktop", "migrate claude sessions to new account", "restore claude code sessions after ban". Also triggers when the user mentions cc-switch with intent to bulk-recover sessions on a fresh account. Use this skill even if the user just says "我换了新号要恢复会话" without naming the tool — that's exactly what this skill solves.
---

# Migrate Claude Code Sessions to New Account

把旧账号下的 CC session 文件批量复制到新账号目录，并可选地批量执行 `/desktop` 让会话出现在 Claude 桌面版侧边栏。

## 背景知识（为什么这样做）

Claude 桌面版的 CC session 数据分两层存储：

1. **本地 session 文件**（对话内容）：`%APPDATA%\Claude\claude-code-sessions\{containerId}\{accountId}\local_*.json` — 这是纯本地数据，复制文件即可迁移
2. **`/desktop` 桥接**：`%APPDATA%\Claude\bridge-state.json` 中的 `remoteSessionId: cse_*` — 服务端数据，旧账号封号后失效，必须用新账号重新执行 `/desktop` 重建

旧账号的对话文件在磁盘上完整保留（封号不影响本地文件），所以迁移核心就是：**复制文件到新账号目录 + 重建 desktop 桥接**。

`accountId` 是 Anthropic 账号的 UUID，无法从本地拿到对应邮箱（邮箱在加密 OAuth token 里）。所以需要让用户用「session 数量 + 最近活跃时间 + 会话标题预览 + 项目路径」来辨认账号。

## 执行流程

### 1. 扫描账号

运行扫描脚本，输出 JSON：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\.claude\skills\migrate-cc-sessions\scripts\migrate.ps1" -Scan
```

脚本会扫描 `%APPDATA%\Claude\claude-code-sessions` 下所有容器目录的所有账号目录，每个账号返回：
- `accountId`: UUID
- `sessionCount`: session 数量
- `lastActivity`: 最后活跃时间（毫秒时间戳）
- `recentTitles`: 最近 3 个 session 的标题
- `topCwds`: 最常出现的项目路径前 3 个
- `containerId`: 容器 ID（每个账号都在某个容器下）

### 2. 让用户选择源账号

用 `AskUserQuestion` 把账号列表展示成人类可读格式，**按 lastActivity 倒序，最近活跃的放第一个并标 "(Recommended)"**。

每个选项的 label 用 `账号 #N（XXX 个会话）`，description 用：
- `最后活跃 YYYY-MM-DD HH:MM`
- 最近会话："标题1" / "标题2" / "标题3"
- 项目路径：path1, path2

如果只有一个账号，跳过这步直接用它（但要明确告知用户选了哪个）。

### 3. 确定目标账号

目标账号是「用户刚用新号登录并启动过 CC 会话后产生的 accountId」。每个账号有独立的 `containerId`（首次启动 CC 时由桌面版创建），所以多账号会出现多个 container 目录，扫描会自动把它们全列出来。

检测策略（按优先级）：

1. **首选最近活跃的「非源账号」**：扫描结果已按 `lastActivity` 倒序，跳过用户选的源账号，下一个就是目标账号。这是最常见情况——用户已经在新号下启动过会话。
2. **如果扫描结果只有一个账号**（即用户选的源账号自己）：说明新账号目录还没被创建。**必须**让用户先做这一步：
   > 请用新账号登录 Claude 桌面版，**启动一个新的 CC 会话**（点 New Session 或类似按钮），随便发一句话（比如 "hi"）让 Claude 响应，然后回来重新触发 `/migrate-cc-sessions`。这一步会让系统创建新账号的目录，缺了它脚本无法工作。

3. **如果选完源账号后剩下 ≥2 个候选**：用 `AskUserQuestion` 让用户选目标账号，同样按最近活跃排序并标注 "(Recommended)"。

**绝对不要**让用户手动输入或粘贴 UUID — 用户对 UUID 没概念，全部由脚本检测和传递。

如果第 4 步的迁移脚本返回 `error: "TARGET_NOT_INITIALIZED"`，说明目标账号目录其实不存在（罕见），按上面第 2 条提示用户去新账号下启动一次会话。

### 4. 执行迁移

调用迁移脚本：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\.claude\skills\migrate-cc-sessions\scripts\migrate.ps1" -Migrate -SourceAccountId "<source-uuid>" -TargetAccountId "<target-uuid>"
```

脚本输出复制的文件数和跳过数（已存在的不覆盖）。把结果直接展示给用户。

### 5. 询问是否批量 /desktop

复制完文件后，用 `AskUserQuestion` 问用户是否要批量把会话同步到 Claude 桌面版侧边栏。说明：

- 这一步是可选的。只复制文件后，文件已在目标账号目录中，Claude Desktop 可能会在侧边栏直接显示它们
- 批量 `/desktop` 会让所有会话出现在 Claude 桌面版的侧边栏列表（就像之前那样）
- **注意**：`claude --resume`（v2.1.126+）通过服务端 API 查找会话，**无法识别仅存在本地的 session 文件**。因此 `-BatchDesktop` 不再尝试用 `claude --resume -p "/desktop"` 管道，而是列出已迁移的会话清单供手动参考
- 用户需要打开 Claude Desktop（用新账号登录），查看侧边栏是否出现迁移的会话。如果出现，可以在每个会话内手动输入 `/desktop` 创建桥接

如果用户同意，调用（仅列出会话，不自动执行 `/desktop`）：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\.claude\skills\migrate-cc-sessions\scripts\migrate.ps1" -BatchDesktop -TargetAccountId "<target-uuid>" -Limit 0
```

## 不要做的事

- **不要**让用户手动输入或粘贴 UUID — 用户对 UUID 没有概念，全部由脚本检测和传递
- **不要**直接覆盖目标账号目录里已有的同名文件（脚本默认 skip-if-exists，保护用户已有数据）
- **不要**修改 `bridge-state.json` 里旧账号的 entry — 旧 entry 不影响新账号工作，删了反而可能丢数据
- **不要**自动批量执行 `/desktop` 而不询问 — 这一步可能比较慢，用户应该自主决定

## 故障排查

如果用户报告"扫描结果为空"或"只看到一个账号"，参考 `references/troubleshooting.md`。

如果 `/desktop` 批量执行失败或卡住，参考 `references/desktop-batch-notes.md` — 这一步比较 tricky，因为 `/desktop` 是交互式命令。
