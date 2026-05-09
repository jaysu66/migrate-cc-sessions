# 故障排查

## 扫描结果为空

**症状**：`migrate.ps1 -Scan` 返回 `{"accounts": []}`

**可能原因和解决**：

1. **Claude 桌面版从未启动过**：检查 `%APPDATA%\Claude\claude-code-sessions` 是否存在。如果整个目录都没有，说明用户从未在桌面版用过 Claude Code。让用户先打开桌面版启动一个 CC 会话。

2. **路径不同（自定义安装）**：让用户自己运行 `dir "$env:APPDATA\Claude"` 确认 Claude 配置目录的实际位置。如果是非默认位置，需要修改脚本的 `$SESSIONS_BASE` 变量。

## 只扫描到一个账号

**症状**：明明换了新号，但脚本只看到一个账号目录（要么是旧的，要么是新的）。

**根本原因**：`claude-code-sessions/{containerId}/{accountId}/` 这个账号目录只在「该账号下首次启动 CC 会话」时才会被创建。仅仅在桌面版登录新账号是不够的。

**解决步骤**：
1. 让用户用新账号登录 Claude 桌面版
2. 在桌面版里随便启动一个新 CC 会话（点 "New Session" 或类似按钮）
3. 随便发一句话给 Claude（比如 "hi"），让它响应
4. 关闭那个 session
5. 回到当前对话，让用户重新触发 `/migrate-cc-sessions`

这样新账号的目录就会被创建，扫描就能看到两个账号。

## 复制完文件后会话不显示

**症状**：用户在桌面版新账号下打开 Claude Code，看不到迁移过来的会话列表。

**解释**：桌面版侧边栏显示的是有 `remoteSessionId (cse_*)` 的会话（即被 `/desktop` 同步过的）。仅复制本地文件不会让会话出现在侧边栏。

**解决**：要让会话出现在侧边栏，必须用新账号对每个会话执行 `/desktop`。这就是 skill 的第 5 步（批量 /desktop）的用途。

如果用户只想用 `claude --resume {sessionId}` 在 CLI 里打开会话，那不需要执行 `/desktop`，文件复制就够了。

## 旧账号的 bridge-state 残留

`bridge-state.json` 里旧账号的 entry（带 `cse_*` 的那些）封号后无法访问，但留着不会影响新账号工作。**不要删除这些 entry**，因为：
1. 如果用户以后能恢复旧账号，这些桥接还能用
2. 误删可能导致桌面版状态混乱

新账号执行 `/desktop` 后，会自动追加新的 entry（key 是 `{newAccountId}:{containerId}`），和旧 entry 共存。
