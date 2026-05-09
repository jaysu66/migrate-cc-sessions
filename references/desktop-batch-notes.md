# 批量 /desktop 注意事项

## 工作原理

`/desktop` 是 Claude Code 的内置 slash command，作用是把当前 session 同步到 Claude 桌面版。它实际做的事：

1. 通过本地 IPC 通知正在运行的 Claude 桌面版进程
2. 桌面版调用 Anthropic API 创建一个 `remoteSessionId` (`cse_*`)
3. 把 mapping 写入 `%APPDATA%\Claude\bridge-state.json`
4. 桌面版侧边栏刷新，显示新会话

## 批量执行的限制

`claude --resume {sessionId} -p "/desktop"` 这种调用方式有两个致命问题：

1. **`claude --resume` 不认本地 session**（v2.1.126+）：`claude --resume` 通过服务端 API 查找会话，不是扫描本地 `claude-code-sessions` 目录。已迁移的 session 在服务端不存在（属于旧账号的 conversation），因此 `--resume` 返回 `No conversation found`。连目标账号自己创建的原始会话也无法通过 `--resume` 恢复——只有当前活跃进程的 session 可以被 resume。
2. `/desktop` 依赖 Claude 桌面版正在运行 — 如果桌面版没开，可能直接失败或退化为 no-op

**因此脚本采取保守策略**：
- 默认 `-Limit 20`（只处理最近活跃的 20 个），避免大量失败
- 每次调用之间 `Sleep 1` 秒，给桌面版处理时间
- 失败的 session 计入 `failed`，结束后报告

## 如果批量失败怎么办

如果 `migrate.ps1 -BatchDesktop` 的 `failed` 数很高，建议改用半手动方式：

1. 让用户先确保 Claude 桌面版正在前台运行
2. 列出待处理的 sessionId 列表
3. 让用户在桌面版里逐个点击"恢复 session"或用 `claude --resume {id}` 命令打开
4. 在每个 session 内手动输入 `/desktop` 回车

这种方式更可靠但需要人工介入。

## 验证桥接是否成功

迁移完成后，可以读取 `bridge-state.json` 确认新 accountId 下面有多少条 entry：

```powershell
$bridge = Get-Content "$env:APPDATA\Claude\bridge-state.json" | ConvertFrom-Json
$newAccountId = "<目标账号 ID>"
$bridge.PSObject.Properties | Where-Object { $_.Name -like "$newAccountId*" } | Measure-Object | Select-Object -Expand Count
```

这个数应该等于 `BatchDesktop` 报告的 `processed` 数。

## 替代方案：直接复制 bridge-state entry（不推荐）

理论上可以把旧账号的 bridge entry 改成新账号的 key：

```
{oldAccountId}:{containerId} → {newAccountId}:{containerId}
```

但 entry 里的 `remoteSessionId (cse_*)` 是绑死旧账号的，新账号无法访问那些服务端 session。所以这种方式只是"伪装"映射，实际打开还是会 401。**不要走这条路**。
