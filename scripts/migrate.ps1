# Claude Code Session Migration Script
# Called by migrate-cc-sessions skill
#
# Modes:
#   -Scan                                               Scan all accounts, output JSON
#   -Migrate -SourceAccountId X -TargetAccountId Y      Copy session files
#   -BatchDesktop -TargetAccountId Y [-Limit N]         Batch run /desktop

param(
    [switch]$Scan,
    [switch]$Migrate,
    [switch]$BatchDesktop,
    [string]$SourceAccountId = "",
    [string]$TargetAccountId = "",
    [int]$Limit = 0
)

$ErrorActionPreference = "Stop"
$SESSIONS_BASE = "$env:APPDATA\Claude\claude-code-sessions"
$BRIDGE_FILE = "$env:APPDATA\Claude\bridge-state.json"

# Force UTF-8 for stdout so Chinese titles/paths don't get mangled
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8

function Read-Utf8Json {
    param([string]$Path)
    $bytes = [System.IO.File]::ReadAllBytes($Path)
    $text = [System.Text.Encoding]::UTF8.GetString($bytes)
    return $text | ConvertFrom-Json
}

# ============================================================
# Helper: collect metadata for one account dir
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
# Mode: Scan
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
# Mode: Migrate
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

    # Find each account's existing container (they may differ — each account
    # gets its own container when first launched on the desktop)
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
        # Target dir doesn't exist — user hasn't started a session under the
        # new account yet. Tell them to do that first; do not silently create
        # a directory under the source's container, because a fresh login
        # creates its own container and our writes would not be picked up.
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
        if (Test-Path $dest) {
            $skipped++
            continue
        }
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
# Mode: BatchDesktop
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
        if (Test-Path $candidate) {
            $targetDir = $candidate
            break
        }
    }
    if (-not $targetDir) {
        Write-Error "Target account dir not found: $TargetAccountId"
        return
    }

    Write-Host "NOTE: claude --resume relies on server-side conversation lookup and cannot"
    Write-Host "find local-only sessions (including migrated ones). The automated /desktop"
    Write-Host "approach does not work for migrated sessions in this version of Claude Code."
    Write-Host ""
    Write-Host "Instead, sessions are listed below. Open Claude Desktop with your new"
    Write-Host "account to see if they appear in the sidebar. If they do, open each one"
    Write-Host "and optionally run /desktop inside it."
    Write-Host ""
    Write-Host "Alternatively, session files can be read directly from:"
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

    if ($Limit -gt 0) {
        $sessions = $sessions | Select-Object -First $Limit
    }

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

Write-Host "Usage:"
Write-Host "  -Scan"
Write-Host "  -Migrate -SourceAccountId X -TargetAccountId Y"
Write-Host "  -BatchDesktop -TargetAccountId Y [-Limit N]"
