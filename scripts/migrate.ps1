# Claude Code Configuration & Session Migration Script
# Called by migrate-cc-sessions skill
#
# Modes:
#   Session-level (single-machine, account switch):
#     -Scan                                              Scan all accounts on this machine, output JSON
#     -Migrate -SourceAccountId X -TargetAccountId Y     Copy session files between accounts
#     -BatchDesktop -TargetAccountId Y [-Limit N]        List sessions for manual /desktop
#
#   Full-config (zip-based, for cross-machine transfer):
#     -ScanConfig                                        Inventory of migratable config items
#     -ExportConfig -OutputZip <path> [-Items csv]       Export selected items to a zip
#     -ImportConfig -InputZip <path>                     Restore from a previously exported zip
#
#   Full-config (directory-based, no compression — useful for same-machine moves
#   or when the user already has the old config dir on disk):
#     -ExportConfig -OutputDir <path> [-Items csv]       Export selected items to a directory
#     -ImportConfig -InputDir <path>                     Restore directly from a config directory

param(
    [switch]$Scan,
    [switch]$Migrate,
    [switch]$BatchDesktop,
    [switch]$ScanConfig,
    [switch]$ExportConfig,
    [switch]$ImportConfig,
    [string]$SourceAccountId = "",
    [string]$TargetAccountId = "",
    [string]$OutputZip = "",
    [string]$OutputDir = "",
    [string]$InputZip = "",
    [string]$InputDir = "",
    [string]$Items = "",
    [int]$Limit = 0
)

$ErrorActionPreference = "Stop"
$SESSIONS_BASE = "$env:APPDATA\Claude\claude-code-sessions"
$BRIDGE_FILE = "$env:APPDATA\Claude\bridge-state.json"
$CLAUDE_HOME = "$env:USERPROFILE\.claude"
$DESKTOP_CFG = "$env:APPDATA\Claude\claude_desktop_config.json"

[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8

function Read-Utf8Json {
    param([string]$Path)
    $bytes = [System.IO.File]::ReadAllBytes($Path)
    # Strip UTF-8 BOM (EF BB BF) if present — ConvertFrom-Json chokes on it
    if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
        $bytes = $bytes[3..($bytes.Length - 1)]
    }
    $text = [System.Text.Encoding]::UTF8.GetString($bytes)
    return $text | ConvertFrom-Json
}

function Get-DirSize {
    param([string]$Path)
    if (-not (Test-Path $Path)) { return 0 }
    $sum = 0
    Get-ChildItem $Path -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object { $sum += $_.Length }
    return $sum
}

function Format-Size {
    param([long]$Bytes)
    if ($Bytes -eq 0) { return "0 B" }
    if ($Bytes -lt 1KB) { return "$Bytes B" }
    if ($Bytes -lt 1MB) { return "{0:N1} KB" -f ($Bytes / 1KB) }
    if ($Bytes -lt 1GB) { return "{0:N1} MB" -f ($Bytes / 1MB) }
    return "{0:N2} GB" -f ($Bytes / 1GB)
}

# Items registry — declarative description of what each migratable item is
$ITEM_REGISTRY = @{
    "claude_md"      = @{ Type = "file";    Path = "$CLAUDE_HOME\CLAUDE.md";              Label = "Global CLAUDE.md (user instructions)";       ZipPath = "claude/CLAUDE.md" }
    "settings"       = @{ Type = "file";    Path = "$CLAUDE_HOME\settings.json";          Label = "Global settings.json (permissions, hooks)";  ZipPath = "claude/settings.json" }
    "settings_local" = @{ Type = "file";    Path = "$CLAUDE_HOME\settings.local.json";    Label = "Local settings.local.json";                  ZipPath = "claude/settings.local.json" }
    "skills"         = @{ Type = "dir";     Path = "$CLAUDE_HOME\skills";                 Label = "Skills directory";                           ZipPath = "claude/skills" }
    "memory"         = @{ Type = "dir";     Path = "$CLAUDE_HOME\memory";                 Label = "Global auto-memory (~/.claude/memory)";      ZipPath = "claude/memory" }
    "projects"       = @{ Type = "dir";     Path = "$CLAUDE_HOME\projects";               Label = "Per-project memory + task state";            ZipPath = "claude/projects" }
    "plugins"        = @{ Type = "dir";     Path = "$CLAUDE_HOME\plugins";                Label = "Plugin install state";                       ZipPath = "claude/plugins" }
    "agents"         = @{ Type = "dir";     Path = "$CLAUDE_HOME\agents";                 Label = "Custom agents";                              ZipPath = "claude/agents" }
    "teams"          = @{ Type = "dir";     Path = "$CLAUDE_HOME\teams";                  Label = "Custom teams";                               ZipPath = "claude/teams" }
    "commands"       = @{ Type = "dir";     Path = "$CLAUDE_HOME\commands";               Label = "Custom slash commands";                      ZipPath = "claude/commands" }
    "scheduled_tasks" = @{ Type = "dir";    Path = "$CLAUDE_HOME\scheduled-tasks";        Label = "Scheduled tasks";                            ZipPath = "claude/scheduled-tasks" }
    "desktop_config" = @{ Type = "file";    Path = $DESKTOP_CFG;                          Label = "Claude Desktop preferences (UI, trusted dirs)"; ZipPath = "appdata/claude_desktop_config.json" }
    "sessions"       = @{ Type = "special"; Path = $SESSIONS_BASE;                        Label = "CC session conversation history";            ZipPath = "appdata/claude-code-sessions" }
}

# ============================================================
# Helper: collect metadata for one session-account dir
# ============================================================
function Get-AccountMeta {
    param([string]$ContainerId, [string]$AccountId)

    $dir = Join-Path $SESSIONS_BASE "$ContainerId\$AccountId"
    if (-not (Test-Path $dir)) { return $null }

    $files = Get-ChildItem $dir -Filter "local_*.json" -ErrorAction SilentlyContinue
    if (-not $files -or $files.Count -eq 0) { return $null }

    $sessions = @()
    foreach ($f in $files) {
        try {
            $data = Read-Utf8Json $f.FullName
            $sessions += [PSCustomObject]@{
                Title = $data.title
                LastActivity = $data.lastActivityAt
                Cwd = $data.cwd
            }
        } catch { continue }
    }

    if ($sessions.Count -eq 0) { return $null }

    $sorted = $sessions | Sort-Object -Property LastActivity -Descending
    $recentTitles = @($sorted | Select-Object -First 3 | ForEach-Object { $_.Title })
    $cwdGroups = $sessions | Group-Object -Property Cwd | Sort-Object Count -Descending | Select-Object -First 3
    $topCwds = @($cwdGroups | ForEach-Object { $_.Name })

    [PSCustomObject]@{
        accountId = $AccountId
        containerId = $ContainerId
        sessionCount = $sessions.Count
        lastActivity = ($sorted[0].LastActivity)
        recentTitles = $recentTitles
        topCwds = $topCwds
    }
}

# ============================================================
# Mode: Scan (existing — accounts in claude-code-sessions)
# ============================================================
if ($Scan) {
    if (-not (Test-Path $SESSIONS_BASE)) {
        Write-Output (@{ accounts = @(); error = "session base not found: $SESSIONS_BASE" } | ConvertTo-Json -Depth 5 -Compress)
        return
    }

    $results = @()
    $containers = Get-ChildItem $SESSIONS_BASE -Directory -ErrorAction SilentlyContinue
    foreach ($container in $containers) {
        $accountDirs = Get-ChildItem $container.FullName -Directory -ErrorAction SilentlyContinue
        foreach ($accountDir in $accountDirs) {
            $meta = Get-AccountMeta -ContainerId $container.Name -AccountId $accountDir.Name
            if ($meta) { $results += $meta }
        }
    }

    $sorted = $results | Sort-Object -Property lastActivity -Descending
    $output = @{ accounts = @($sorted) }
    Write-Output ($output | ConvertTo-Json -Depth 5)
    return
}

# ============================================================
# Mode: Migrate (existing — copy session files between accounts)
# ============================================================
if ($Migrate) {
    if (-not $SourceAccountId -or -not $TargetAccountId) {
        Write-Error "Need -SourceAccountId and -TargetAccountId"
        return
    }
    if ($SourceAccountId -eq $TargetAccountId) {
        Write-Error "Source and target cannot be the same"
        return
    }

    $sourceContainer = $null
    $targetContainer = $null
    $containers = Get-ChildItem $SESSIONS_BASE -Directory
    foreach ($c in $containers) {
        if (Test-Path (Join-Path $c.FullName $SourceAccountId)) { $sourceContainer = $c.Name }
        if (Test-Path (Join-Path $c.FullName $TargetAccountId)) { $targetContainer = $c.Name }
    }
    if (-not $sourceContainer) {
        Write-Error "Source account not found: $SourceAccountId"
        return
    }
    if (-not $targetContainer) {
        $err = @{
            success = $false
            error = "TARGET_NOT_INITIALIZED"
            message = "Target account directory not found. The new account creates its own container only after launching a Claude Code session on the desktop. Please open Claude desktop with the new account, start any new CC session (e.g. type 'hi'), then re-run this skill."
        }
        Write-Output ($err | ConvertTo-Json -Compress)
        return
    }

    $sourceDir = Join-Path $SESSIONS_BASE "$sourceContainer\$SourceAccountId"
    $targetDir = Join-Path $SESSIONS_BASE "$targetContainer\$TargetAccountId"

    $files = Get-ChildItem $sourceDir -Filter "local_*.json"
    $copied = 0
    $skipped = 0
    foreach ($f in $files) {
        $dest = Join-Path $targetDir $f.Name
        if (Test-Path $dest) { $skipped++; continue }
        Copy-Item $f.FullName $dest
        $copied++
    }

    $scheduledSrc = Join-Path $sourceDir "scheduled-tasks.json"
    $scheduledTaskCopied = $false
    if (Test-Path $scheduledSrc) {
        $scheduledDst = Join-Path $targetDir "scheduled-tasks.json"
        if (-not (Test-Path $scheduledDst)) {
            Copy-Item $scheduledSrc $scheduledDst
            $scheduledTaskCopied = $true
        }
    }

    $result = @{
        success = $true
        copied = $copied
        skipped = $skipped
        scheduledTasksCopied = $scheduledTaskCopied
        sourceDir = $sourceDir
        targetDir = $targetDir
    }
    Write-Output ($result | ConvertTo-Json -Compress)
    return
}

# ============================================================
# Mode: BatchDesktop (fixed — list sessions, do not run claude --resume)
# ============================================================
if ($BatchDesktop) {
    if (-not $TargetAccountId) {
        Write-Error "Need -TargetAccountId"
        return
    }

    $targetDir = $null
    $containers = Get-ChildItem $SESSIONS_BASE -Directory
    foreach ($c in $containers) {
        $candidate = Join-Path $c.FullName $TargetAccountId
        if (Test-Path $candidate) { $targetDir = $candidate; break }
    }
    if (-not $targetDir) {
        Write-Error "Target account dir not found: $TargetAccountId"
        return
    }

    Write-Host "NOTE: claude --resume relies on server-side conversation lookup and cannot"
    Write-Host "find local-only sessions (including migrated ones). Listing sessions for"
    Write-Host "manual reference instead. Open Claude Desktop with your new account to see"
    Write-Host "if migrated sessions appear in the sidebar."
    Write-Host ""
    Write-Host "Session files location:"
    Write-Host "  $targetDir"
    Write-Host ""

    $files = Get-ChildItem $targetDir -Filter "local_*.json"
    $sessions = @()
    foreach ($f in $files) {
        try {
            $data = Read-Utf8Json $f.FullName
            $sid = if ($data.cliSessionId) { $data.cliSessionId } else { ($data.sessionId -replace "^local_", "") }
            $ts = [DateTimeOffset]::FromUnixTimeMilliseconds($data.lastActivityAt).LocalDateTime.ToString("yyyy-MM-dd HH:mm")
            $sessions += [PSCustomObject]@{
                SessionId = $sid
                Title = $data.title
                LastActivity = $data.lastActivityAt
                LastActivityStr = $ts
                Cwd = $data.cwd
            }
        } catch { continue }
    }
    $sessions = $sessions | Sort-Object -Property LastActivity -Descending
    if ($Limit -gt 0) { $sessions = $sessions | Select-Object -First $Limit }

    Write-Host ("{0,3}  {1,-50}  {2,-16}  {3}" -f "#", "Title", "Last Active", "Project")
    Write-Host ("{0,3}  {1,-50}  {2,-16}  {3}" -f "---", "---", "---", "---")
    $i = 0
    foreach ($s in $sessions) {
        $i++
        $title = if ($s.Title.Length -gt 48) { $s.Title.Substring(0, 48) } else { $s.Title }
        Write-Host ("{0,3}  {1,-50}  {2,-16}  {3}" -f $i, $title, $s.LastActivityStr, $s.Cwd)
    }
    Write-Host ""
    Write-Host "Total: $($sessions.Count) sessions in target account"

    $result = @{
        success = $true
        total = $sessions.Count
        message = "Batch /desktop via claude --resume is not supported for local-only sessions. Open Claude Desktop to access these sessions."
    }
    Write-Output ($result | ConvertTo-Json -Compress)
    return
}

# ============================================================
# Mode: ScanConfig — inventory of migratable items
# ============================================================
if ($ScanConfig) {
    $itemList = New-Object System.Collections.ArrayList
    foreach ($key in $ITEM_REGISTRY.Keys) {
        $entry = $ITEM_REGISTRY[$key]
        $itemPath = $entry.Path
        $itemType = $entry.Type
        $itemLabel = $entry.Label
        $itemExists = Test-Path $itemPath
        $itemSize = [long]0
        $itemExtra = @{}

        if ($itemExists) {
            if ($itemType -eq "dir") {
                $itemSize = Get-DirSize $itemPath
                $fileCount = (Get-ChildItem $itemPath -Recurse -File -ErrorAction SilentlyContinue | Measure-Object).Count
                $itemExtra["fileCount"] = $fileCount
            } elseif ($itemType -eq "file") {
                $itemSize = (Get-Item $itemPath).Length
            } elseif ($itemType -eq "special" -and $key -eq "sessions") {
                $itemSize = Get-DirSize $itemPath
                $accountCount = 0
                $sessionCount = 0
                Get-ChildItem $itemPath -Directory -ErrorAction SilentlyContinue | ForEach-Object {
                    Get-ChildItem $_.FullName -Directory -ErrorAction SilentlyContinue | ForEach-Object {
                        $accountCount++
                        $sessionCount += (Get-ChildItem $_.FullName -Filter "local_*.json" -ErrorAction SilentlyContinue | Measure-Object).Count
                    }
                }
                $itemExtra["accountCount"] = $accountCount
                $itemExtra["sessionCount"] = $sessionCount
            }
        }

        $itemSizeHuman = Format-Size $itemSize

        $entryDict = @{}
        $entryDict["key"] = $key
        $entryDict["label"] = $itemLabel
        $entryDict["type"] = $itemType
        $entryDict["path"] = $itemPath
        $entryDict["exists"] = $itemExists
        $entryDict["sizeBytes"] = $itemSize
        $entryDict["sizeHuman"] = $itemSizeHuman
        $entryDict["extra"] = $itemExtra

        [void]$itemList.Add($entryDict)
    }
    $payload = @{ items = $itemList.ToArray() }
    Write-Output ($payload | ConvertTo-Json -Depth 10)
    return
}

# ============================================================
# Mode: ExportConfig — package selected items into a zip
# ============================================================
if ($ExportConfig) {
    if (-not $OutputZip -and -not $OutputDir) {
        Write-Error "Need -OutputZip <path> or -OutputDir <path>"
        return
    }
    if ($OutputZip -and $OutputDir) {
        Write-Error "Specify only one of -OutputZip or -OutputDir, not both"
        return
    }

    # Default selection: high-value items. Excludes:
    # - plugins (large, re-installable from marketplace)
    # - projects (can be heavy due to image-cache, todos; user opts in if needed)
    $itemList = if ($Items) {
        $Items.Split(',') | ForEach-Object { $_.Trim() }
    } else {
        @("claude_md", "settings", "settings_local", "skills", "memory", "agents", "teams", "commands", "scheduled_tasks", "desktop_config", "sessions")
    }

    # Choose where to stage: temp folder for zip mode, OutputDir directly for dir mode
    if ($OutputDir) {
        if (Test-Path $OutputDir) {
            $existing = Get-ChildItem $OutputDir -Force -ErrorAction SilentlyContinue
            if ($existing) {
                Write-Error "OutputDir is not empty: $OutputDir. Refuse to overwrite — please pick a fresh path or empty it first."
                return
            }
        } else {
            New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null
        }
        $stagingDir = $OutputDir
    } else {
        $stagingDir = Join-Path $env:TEMP ("cc-export-" + [Guid]::NewGuid().ToString("N").Substring(0, 8))
        New-Item -ItemType Directory -Path $stagingDir -Force | Out-Null
    }

    $manifest = @{
        exportedAt = (Get-Date).ToString("o")
        sourceMachine = $env:COMPUTERNAME
        sourceUser = $env:USERNAME
        items = @()
    }

    $exported = @()
    $skippedItems = @()

    foreach ($key in $itemList) {
        if (-not $ITEM_REGISTRY.ContainsKey($key)) {
            $skippedItems += @{ key = $key; reason = "unknown item" }
            continue
        }
        $entry = $ITEM_REGISTRY[$key]
        if (-not (Test-Path $entry.Path)) {
            $skippedItems += @{ key = $key; reason = "path does not exist: $($entry.Path)" }
            continue
        }

        $destInStaging = Join-Path $stagingDir $entry.ZipPath
        $destParent = Split-Path $destInStaging -Parent
        if (-not (Test-Path $destParent)) { New-Item -ItemType Directory -Path $destParent -Force | Out-Null }

        if ($entry.Type -eq "dir" -or $entry.Type -eq "special") {
            # Use robocopy with exclusions to skip heavy install caches that can be
            # re-downloaded on the target machine (node_modules, .git, etc.).
            # robocopy exit codes 0-7 are success; 8+ are real errors.
            $excludeDirs = @("node_modules", ".git", ".venv", "__pycache__", ".pytest_cache", "dist", "build", "target", ".next", ".turbo")
            $excludeFiles = @("*.pyc", "*.log")
            $rcArgs = @($entry.Path, $destInStaging, "/E", "/NFL", "/NDL", "/NJH", "/NJS", "/NC", "/NS", "/NP")
            $rcArgs += @("/XD") + $excludeDirs
            $rcArgs += @("/XF") + $excludeFiles
            & robocopy @rcArgs | Out-Null
            if ($LASTEXITCODE -ge 8) {
                $skippedItems += @{ key = $key; reason = "robocopy failed with exit $LASTEXITCODE" }
                continue
            }
        } else {
            Copy-Item $entry.Path -Destination $destInStaging -Force
        }
        $exported += $key
        $manifest.items += @{ key = $key; zipPath = $entry.ZipPath; type = $entry.Type }
    }

    $manifestPath = Join-Path $stagingDir "manifest.json"
    $manifest | ConvertTo-Json -Depth 5 | Out-File -FilePath $manifestPath -Encoding utf8

    if ($OutputDir) {
        # Directory mode — staging IS the final output, nothing to compress
        $totalSize = Get-DirSize $OutputDir
        $result = @{
            success = $true
            outputDir = $OutputDir
            sizeBytes = $totalSize
            sizeHuman = Format-Size $totalSize
            exported = $exported
            skipped = $skippedItems
        }
    } else {
        if (Test-Path $OutputZip) { Remove-Item $OutputZip -Force }
        Compress-Archive -Path "$stagingDir\*" -DestinationPath $OutputZip -CompressionLevel Optimal
        Remove-Item $stagingDir -Recurse -Force

        $zipSize = (Get-Item $OutputZip).Length
        $result = @{
            success = $true
            outputZip = $OutputZip
            zipSize = $zipSize
            zipSizeHuman = Format-Size $zipSize
            exported = $exported
            skipped = $skippedItems
        }
    }
    Write-Output ($result | ConvertTo-Json -Depth 5 -Compress)
    return
}

# ============================================================
# Mode: ImportConfig — restore from a previously exported zip
# ============================================================
if ($ImportConfig) {
    if (-not $InputZip -and -not $InputDir) {
        Write-Error "Need -InputZip <path> or -InputDir <path>"
        return
    }
    if ($InputZip -and $InputDir) {
        Write-Error "Specify only one of -InputZip or -InputDir, not both"
        return
    }
    if ($InputZip -and -not (Test-Path $InputZip)) {
        Write-Error "Input zip does not exist: $InputZip"
        return
    }
    if ($InputDir -and -not (Test-Path $InputDir)) {
        Write-Error "Input directory does not exist: $InputDir"
        return
    }

    # Either expand the zip into a staging dir, or read directly from the supplied dir
    $cleanupStaging = $false
    if ($InputDir) {
        $stagingDir = $InputDir
    } else {
        $stagingDir = Join-Path $env:TEMP ("cc-import-" + [Guid]::NewGuid().ToString("N").Substring(0, 8))
        New-Item -ItemType Directory -Path $stagingDir -Force | Out-Null
        Expand-Archive -Path $InputZip -DestinationPath $stagingDir -Force
        $cleanupStaging = $true
    }

    $manifestPath = Join-Path $stagingDir "manifest.json"
    if (-not (Test-Path $manifestPath)) {
        if ($cleanupStaging) { Remove-Item $stagingDir -Recurse -Force }
        $sourceLabel = if ($InputDir) { "directory" } else { "zip" }
        Write-Error "manifest.json not found inside the input $sourceLabel — not a valid export. Use ExportConfig to produce one."
        return
    }
    $manifest = Read-Utf8Json $manifestPath

    $imported = @()
    $skippedItems = @()

    # Backup current state to a timestamped folder before touching anything
    $backupRoot = Join-Path $env:TEMP ("cc-import-backup-" + (Get-Date).ToString("yyyyMMdd-HHmmss"))
    New-Item -ItemType Directory -Path $backupRoot -Force | Out-Null

    foreach ($it in $manifest.items) {
        $key = $it.key
        if (-not $ITEM_REGISTRY.ContainsKey($key)) {
            $skippedItems += @{ key = $key; reason = "unknown item key in manifest" }
            continue
        }
        $entry = $ITEM_REGISTRY[$key]
        $sourceInZip = Join-Path $stagingDir $entry.ZipPath
        if (-not (Test-Path $sourceInZip)) {
            $skippedItems += @{ key = $key; reason = "missing in zip: $($entry.ZipPath)" }
            continue
        }

        # Backup existing target if present
        if (Test-Path $entry.Path) {
            $backupName = $key + "_" + (Split-Path $entry.Path -Leaf)
            $backupDest = Join-Path $backupRoot $backupName
            if ($entry.Type -eq "dir" -or $entry.Type -eq "special") {
                Copy-Item $entry.Path -Destination $backupDest -Recurse -Force
            } else {
                Copy-Item $entry.Path -Destination $backupDest -Force
            }
        }

        # Sessions get special handling — merge instead of replace, preserve account-id structure
        if ($key -eq "sessions") {
            if (-not (Test-Path $entry.Path)) { New-Item -ItemType Directory -Path $entry.Path -Force | Out-Null }
            $merged = 0
            $sessSkipped = 0
            Get-ChildItem $sourceInZip -Directory -ErrorAction SilentlyContinue | ForEach-Object {
                $containerName = $_.Name
                $destContainer = Join-Path $entry.Path $containerName
                if (-not (Test-Path $destContainer)) { New-Item -ItemType Directory -Path $destContainer -Force | Out-Null }
                Get-ChildItem $_.FullName -Directory -ErrorAction SilentlyContinue | ForEach-Object {
                    $accountName = $_.Name
                    $destAccount = Join-Path $destContainer $accountName
                    if (-not (Test-Path $destAccount)) { New-Item -ItemType Directory -Path $destAccount -Force | Out-Null }
                    Get-ChildItem $_.FullName -File -ErrorAction SilentlyContinue | ForEach-Object {
                        $destFile = Join-Path $destAccount $_.Name
                        if (Test-Path $destFile) { $sessSkipped++ } else { Copy-Item $_.FullName $destFile; $merged++ }
                    }
                }
            }
            $imported += @{ key = $key; merged = $merged; skipped = $sessSkipped }
        } else {
            $destParent = Split-Path $entry.Path -Parent
            if (-not (Test-Path $destParent)) { New-Item -ItemType Directory -Path $destParent -Force | Out-Null }

            if ($entry.Type -eq "dir") {
                if (Test-Path $entry.Path) { Remove-Item $entry.Path -Recurse -Force }
                Copy-Item $sourceInZip -Destination $entry.Path -Recurse -Force
            } else {
                Copy-Item $sourceInZip -Destination $entry.Path -Force
            }
            $imported += @{ key = $key; replaced = $true }
        }
    }

    if ($cleanupStaging) { Remove-Item $stagingDir -Recurse -Force }

    $result = @{
        success = $true
        imported = $imported
        skipped = $skippedItems
        backupDir = $backupRoot
        message = "Old files (if any) were backed up to $backupRoot before being replaced. Delete this folder when you're confident the import worked."
    }
    Write-Output ($result | ConvertTo-Json -Depth 5 -Compress)
    return
}

Write-Host "Usage:"
Write-Host "  Session-level (single machine, account switch):"
Write-Host "    -Scan"
Write-Host "    -Migrate -SourceAccountId X -TargetAccountId Y"
Write-Host "    -BatchDesktop -TargetAccountId Y [-Limit N]"
Write-Host ""
Write-Host "  Full-config (export/import):"
Write-Host "    -ScanConfig"
Write-Host "    -ExportConfig -OutputZip <path> [-Items csv]    (zip mode, for cross-machine)"
Write-Host "    -ExportConfig -OutputDir <path> [-Items csv]    (directory mode, no compression)"
Write-Host "    -ImportConfig -InputZip <path>                  (restore from zip)"
Write-Host "    -ImportConfig -InputDir <path>                  (restore directly from directory)"
